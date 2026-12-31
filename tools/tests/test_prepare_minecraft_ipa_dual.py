import stat
import struct
import sys
import unittest
import unittest.mock
import zipfile
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))

import prepare_minecraft_ipa_dual as packager




class MinecraftXALIdentityTests(unittest.TestCase):
    def test_requires_exact_minecraft_xal_callback_scheme(self):
        plist = {
            "CFBundleURLTypes": [
                {"CFBundleURLSchemes": ["minecraft", "ms-xal-000000004c17c01a"]}
            ]
        }
        packager.validate_minecraft_xal_redirect(plist)

    def test_rejects_missing_or_different_xal_client_scheme(self):
        for scheme in ("ms-xal-000000004c17c01b", "msauth.com.mojang.minecraftpe"):
            with self.subTest(scheme=scheme):
                with self.assertRaisesRegex(packager.PrepareError, "exact-build XAL callback scheme"):
                    packager.validate_minecraft_xal_redirect({
                        "CFBundleURLTypes": [{"CFBundleURLSchemes": [scheme]}]
                    })


class CanonicalExecutableFingerprintTests(unittest.TestCase):
    @staticmethod
    def make_signed_executable(signature_size=32, mutate_code=False, mutate_load_command=False, linkedit_vm_size=0x4000, signature_byte=0xAA):
        signature_offset = 0x180
        data = bytearray(signature_offset + signature_size)
        struct.pack_into(
            "<IiiIIIII", data, 0,
            0xFEEDFACF, 0x0100000C, 0, 2, 2, 88, 0, 0
        )
        # __LINKEDIT segment_command_64
        struct.pack_into("<II", data, 32, packager.LC_SEGMENT_64, 72)
        data[40:56] = b"__LINKEDIT" + b"\0" * 6
        struct.pack_into("<Q", data, 64, linkedit_vm_size)  # vmsize
        struct.pack_into("<Q", data, 72, 0x100)   # fileoff
        struct.pack_into("<Q", data, 80, len(data) - 0x100)  # filesize
        # LC_CODE_SIGNATURE
        struct.pack_into("<IIII", data, 104, packager.LC_CODE_SIGNATURE, 16,
                         signature_offset, signature_size)
        data[0x100:signature_offset] = bytes((index * 7) & 0xff for index in range(0x80))
        data[signature_offset:] = bytes([signature_byte]) * signature_size
        if mutate_code:
            data[0x140] ^= 0x01
        if mutate_load_command:
            data[56] ^= 0x01  # __LINKEDIT vmaddr field inside LC_SEGMENT_64
        return bytes(data)

    def test_canonical_fingerprint_metadata_includes_schema_version(self):
        metadata = packager.canonical_executable_fingerprint_metadata(
            self.make_signed_executable()
        )
        self.assertEqual(
            metadata["BeModCanonicalExecutableFingerprintVersion"],
            packager.CANONICAL_EXECUTABLE_FINGERPRINT_VERSION,
        )
        self.assertEqual(len(metadata["BeModCanonicalExecutableSHA256"]), 64)

    def test_signature_payload_and_signing_size_fields_do_not_change_identity(self):
        first = self.make_signed_executable(signature_size=32)
        resigned = self.make_signed_executable(signature_size=96)
        self.assertEqual(
            packager.canonical_executable_sha256(first),
            packager.canonical_executable_sha256(resigned)
        )

    def test_signature_payload_changes_do_not_change_identity(self):
        first = self.make_signed_executable(signature_byte=0xAA)
        resigned = self.make_signed_executable(signature_byte=0x55)
        self.assertEqual(
            packager.canonical_executable_sha256(first),
            packager.canonical_executable_sha256(resigned)
        )

    def test_executable_byte_tampering_changes_identity(self):
        original = self.make_signed_executable()
        tampered = self.make_signed_executable(mutate_code=True)
        self.assertNotEqual(
            packager.canonical_executable_sha256(original),
            packager.canonical_executable_sha256(tampered)
        )

    def test_load_command_tampering_changes_identity(self):
        original = self.make_signed_executable()
        tampered = self.make_signed_executable(mutate_load_command=True)
        self.assertNotEqual(
            packager.canonical_executable_sha256(original),
            packager.canonical_executable_sha256(tampered)
        )

    def test_rejects_extended_code_signature_command(self):
        image = bytearray(self.make_signed_executable())
        struct.pack_into("<I", image, 20, 96)
        struct.pack_into("<I", image, 108, 24)
        with self.assertRaisesRegex(packager.PrepareError, "duplicate/malformed LC_CODE_SIGNATURE"):
            packager.canonical_executable_sha256(bytes(image))

    def test_rejects_duplicate_code_signature_command(self):
        image = bytearray(self.make_signed_executable())
        struct.pack_into("<I", image, 16, 3)
        struct.pack_into("<I", image, 20, 104)
        struct.pack_into("<IIII", image, 120, packager.LC_CODE_SIGNATURE, 16, 0x180, 32)
        with self.assertRaisesRegex(packager.PrepareError, "duplicate/malformed LC_CODE_SIGNATURE"):
            packager.canonical_executable_sha256(bytes(image))

    def test_linkedit_virtual_size_remains_covered_by_identity(self):
        original = self.make_signed_executable(linkedit_vm_size=0x4000)
        tampered = self.make_signed_executable(linkedit_vm_size=0x8000)
        self.assertNotEqual(
            packager.canonical_executable_sha256(original),
            packager.canonical_executable_sha256(tampered)
        )

    def test_rejects_signature_range_that_does_not_end_at_eof(self):
        image = bytearray(self.make_signed_executable())
        image[108:112] = struct.pack("<I", 8)
        with self.assertRaisesRegex(packager.PrepareError, "end of the executable"):
            packager.canonical_executable_sha256(bytes(image))


class MachOInstallNameTests(unittest.TestCase):
    @staticmethod
    def make_dylib(name, platform=2):
        encoded = name.encode("utf-8") + b"\0"
        id_size = (24 + len(encoded) + 7) & ~7
        id_command = struct.pack(
            "<IIIIII", packager.LC_ID_DYLIB, id_size, 24, 0, 0, 0
        ) + encoded
        id_command += b"\0" * (id_size - len(id_command))
        platform_command = struct.pack(
            "<IIIIII", packager.LC_BUILD_VERSION, 24, platform, 0x000F0000, 0x001B0000, 0
        )
        commands = id_command + platform_command
        header = struct.pack(
            "<IiiIIIII", 0xFEEDFACF, 0x0100000C, 0, 6, 2, len(commands), 0, 0
        )
        return header + commands

    def test_reads_framework_install_name_and_device_platform(self):
        info = packager.macho_info(self.make_dylib("@rpath/Example.framework/Example"))
        self.assertEqual(info["install_name"], "@rpath/Example.framework/Example")
        self.assertEqual(info["platforms"], [2])

    def test_rejects_simulator_platform_for_device_framework(self):
        info = packager.macho_info(
            self.make_dylib("@rpath/Example.framework/Example", platform=7)
        )
        with self.assertRaisesRegex(packager.PrepareError, "iOS device platform"):
            packager.validate_ios_device_framework(info, "Example")

    def test_rejects_framework_without_platform_metadata(self):
        with self.assertRaisesRegex(packager.PrepareError, "iOS device platform"):
            packager.validate_ios_device_framework({"platforms": []}, "Example")

    def test_missing_lc_id_dylib_has_no_install_name(self):
        header = struct.pack(
            "<IiiIIIII", 0xFEEDFACF, 0x0100000C, 0, 6, 0, 0, 0, 0
        )
        info = packager.macho_info(header)
        self.assertIsNone(info["install_name"])



class MinimumOSVersionTests(unittest.TestCase):
    def test_accepts_valid_supported_minimum(self):
        packager.validate_minimum_os_version({"MinimumOSVersion": "15.0"}, "Example")

    def test_rejects_missing_or_malformed_minimum(self):
        for plist in ({}, {"MinimumOSVersion": ""}, {"MinimumOSVersion": "15..0"}, {"MinimumOSVersion": "27.2.1.0"}):
            with self.subTest(plist=plist):
                with self.assertRaisesRegex(packager.PrepareError, "invalid .* MinimumOSVersion"):
                    packager.validate_minimum_os_version(plist, "Example")

    def test_rejects_minimum_newer_than_target_device(self):
        with self.assertRaisesRegex(packager.PrepareError, "newer than target device"):
            packager.validate_minimum_os_version({"MinimumOSVersion": "27.3"}, "Example")


class ArchivePathSafetyTests(unittest.TestCase):
    def test_rejects_case_insensitive_path_collisions(self):
        entries = [zipfile.ZipInfo("Payload/Game.app/Frameworks"),
                   zipfile.ZipInfo("Payload/Game.app/frameworks")]
        with self.assertRaisesRegex(packager.PrepareError, "case-insensitive"):
            packager.validate_zip_member_set(entries, "test IPA")

    def test_rejects_regular_file_used_as_parent_directory(self):
        entries = [zipfile.ZipInfo("Payload/Game.app/Frameworks"),
                   zipfile.ZipInfo("Payload/Game.app/Frameworks/BeMod.framework/Info.plist")]
        with self.assertRaisesRegex(packager.PrepareError, "file used as a parent"):
            packager.validate_zip_member_set(entries, "test IPA")

    def test_rejects_special_file_entry_types(self):
        entry = zipfile.ZipInfo("Payload/Game.app/device-node")
        entry.external_attr = (stat.S_IFCHR | 0o600) << 16
        with self.assertRaisesRegex(packager.PrepareError, "special ZIP entry type"):
            packager.safe_member(entry)

    def test_rejects_directory_without_directory_path_marker(self):
        entry = zipfile.ZipInfo("Payload/Game.app/Frameworks")
        entry.external_attr = (stat.S_IFDIR | 0o755) << 16
        with self.assertRaisesRegex(packager.PrepareError, "missing its trailing slash"):
            packager.safe_member(entry)

    def test_rejects_archive_with_too_many_entries(self):
        entries = [zipfile.ZipInfo("one"), zipfile.ZipInfo("two")]
        with unittest.mock.patch.object(packager, "MAX_ARCHIVE_ENTRIES", 1):
            with self.assertRaisesRegex(packager.PrepareError, "too many ZIP entries"):
                packager.validate_zip_member_set(entries, "test IPA")


class MinecraftVersionMetadataTests(unittest.TestCase):
    def test_accepts_exact_bundle_build_version(self):
        packager.validate_minecraft_version_metadata(
            {"CFBundleShortVersionString": "1.26.71",
             "CFBundleVersion": "1.26.71.01"},
            "1.26.71.01",
        )

    def test_accepts_exact_short_version(self):
        packager.validate_minecraft_version_metadata(
            {"CFBundleShortVersionString": "1.26.71",
             "CFBundleVersion": "1.26.71.01"},
            "1.26.71",
        )

    def test_rejects_caller_supplied_version_for_another_binary(self):
        with self.assertRaisesRegex(
            packager.PrepareError, "does not match source IPA bundle version"
        ):
            packager.validate_minecraft_version_metadata(
                {"CFBundleShortVersionString": "1.26.71",
                 "CFBundleVersion": "1.26.71.01"},
                "1.26.70.01",
            )

    def test_missing_version_keeps_runtime_identity_unconfigured(self):
        packager.validate_minecraft_version_metadata(
            {"CFBundleShortVersionString": "1.26.71",
             "CFBundleVersion": "1.26.71.01"},
            None,
        )

class AtomicOutputTests(unittest.TestCase):
    def test_publishes_verified_temporary_file(self):
        import tempfile
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            temporary = root / "verified.ipa.tmp"
            output = root / "BeMod.ipa"
            temporary.write_bytes(b"verified archive")

            packager.commit_output_atomically(temporary, output)

            self.assertEqual(output.read_bytes(), b"verified archive")
            self.assertFalse(temporary.exists())

    def test_refuses_to_overwrite_existing_destination(self):
        import tempfile
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            temporary = root / "verified.ipa.tmp"
            output = root / "BeMod.ipa"
            temporary.write_bytes(b"new archive")
            output.write_bytes(b"preserve existing")

            with self.assertRaises(FileExistsError):
                packager.commit_output_atomically(temporary, output)

            self.assertEqual(output.read_bytes(), b"preserve existing")
            self.assertEqual(temporary.read_bytes(), b"new archive")


class ModMenuLinkageTests(unittest.TestCase):
    def test_accepts_bootstrap_dependency_and_frameworks_runpath(self):
        packager.validate_modmenu_linkage({
            "dylibs": [packager.BOOTSTRAP_INSTALL_NAME],
            "rpaths": [packager.MODMENU_BOOTSTRAP_RPATH],
        })

    def test_rejects_missing_bootstrap_dependency(self):
        with self.assertRaisesRegex(packager.PrepareError, "does not link against"):
            packager.validate_modmenu_linkage({
                "dylibs": [],
                "rpaths": [packager.MODMENU_BOOTSTRAP_RPATH],
            })

    def test_rejects_unresolvable_bootstrap_runpath(self):
        with self.assertRaisesRegex(packager.PrepareError, "missing @loader_path/.."):
            packager.validate_modmenu_linkage({
                "dylibs": [packager.BOOTSTRAP_INSTALL_NAME],
                "rpaths": [],
            })



if __name__ == "__main__":
    unittest.main()
