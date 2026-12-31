import plistlib
import struct
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))

import ipa_xal_callback_report as report


class XALCallbackStringReportTests(unittest.TestCase):
    def test_extracts_complete_printable_strings_between_binary_bytes(self):
        data = b"\x00ASWebAuthenticationSession\x00"
        matches = report.matching_strings(data)
        self.assertEqual(matches["items"][0]["string"], "ASWebAuthenticationSession")

    def test_finds_authentication_session_and_xal_redirect_strings(self):
        data = (
            b"prefix ASWebAuthenticationSession "
            b"ms-xal-000000004c17c01a://auth "
            b"callbackURLScheme suffix"
        )
        matches = report.matching_strings(data)
        rendered = [item["string"] for item in matches["items"]]
        self.assertTrue(any("ASWebAuthenticationSession" in item for item in rendered))
        self.assertTrue(any("ms-xal-000000004c17c01a" in item for item in rendered))
        self.assertTrue(any("callbackURLScheme" in item for item in rendered))

    def test_prioritizes_authentication_session_evidence(self):
        data = b"UIApplication openURL\x00ASWebAuthenticationSession"
        matches = report.matching_strings(data, limit=1)
        self.assertIn("ASWebAuthenticationSession", matches["items"][0]["tokens"])
        self.assertTrue(matches["truncated"])

    def test_reports_xal_framework_version_metadata(self):
        app_info = {
            "CFBundleExecutable": "minecraftpe",
            "CFBundleIdentifier": "com.mojang.minecraftpe",
            "CFBundleShortVersionString": "1.26.71",
            "CFBundleVersion": "1.26.71.01",
        }
        xal_info = {
            "CFBundleIdentifier": "com.microsoft.xal",
            "CFBundleShortVersionString": "1.0.0",
            "CFBundleVersion": "123",
        }
        with tempfile.TemporaryDirectory() as temporary:
            ipa_path = Path(temporary) / "minecraft.ipa"
            with zipfile.ZipFile(ipa_path, "w") as archive:
                archive.writestr("Payload/minecraftpe.app/Info.plist", plistlib.dumps(app_info))
                archive.writestr("Payload/minecraftpe.app/minecraftpe", b"not a Mach-O")
                archive.writestr(
                    "Payload/minecraftpe.app/Frameworks/Xal.framework/Info.plist",
                    plistlib.dumps(xal_info),
                )
                archive.writestr(
                    "Payload/minecraftpe.app/Frameworks/Xal.framework/Xal",
                    b"not a Mach-O",
                )
            result = report.build_report(ipa_path)
        self.assertEqual(result["xalFrameworkInfo"]["CFBundleVersion"], "123")
        self.assertEqual(result["xalFrameworkInfo"]["CFBundleIdentifier"], "com.microsoft.xal")

    def test_reports_signed_app_keychain_entitlements(self):
        entitlements = plistlib.dumps({
            "keychain-access-groups": ["com.microsoft.xal", "TEAM.com.mojang.minecraftpe"]
        })
        ident = b"minecraftpe\0"
        team = b"TEAM\0"
        code_directory = bytearray(52)
        struct.pack_into(">II", code_directory, 0, 0xFADE0C02, 52 + len(ident) + len(team))
        struct.pack_into(">I", code_directory, 8, 0x20200)
        struct.pack_into(">I", code_directory, 20, 52)
        struct.pack_into(">I", code_directory, 48, 52 + len(ident))
        code_directory.extend(ident + team)
        entitlement_blob = struct.pack(">II", 0xFADE7171, 8 + len(entitlements)) + entitlements
        code_directory_offset = 28
        entitlement_offset = code_directory_offset + len(code_directory)
        superblob_length = 12 + 16 + len(code_directory) + len(entitlement_blob)
        superblob = (
            struct.pack(">III", 0xFADE0CC0, superblob_length, 2)
            + struct.pack(">II", 0, code_directory_offset)
            + struct.pack(">II", 5, entitlement_offset)
            + code_directory
            + entitlement_blob
        )
        command = struct.pack("<IIII", 0x1D, 16, 48, len(superblob))
        header = struct.pack("<IiiIIIII", 0xFEEDFACF, 0x0100000C, 0, 2, 1, 16, 0, 0)
        executable = header + command + superblob
        app_info = {
            "CFBundleExecutable": "minecraftpe",
            "CFBundleIdentifier": "com.mojang.minecraftpe",
            "CFBundleShortVersionString": "1.26.71",
            "CFBundleVersion": "1.26.71.01",
        }
        with tempfile.TemporaryDirectory() as temporary:
            ipa_path = Path(temporary) / "signed.ipa"
            with zipfile.ZipFile(ipa_path, "w") as archive:
                archive.writestr("Payload/minecraftpe.app/Info.plist", plistlib.dumps(app_info))
                archive.writestr("Payload/minecraftpe.app/minecraftpe", executable)
                archive.writestr(
                    "Payload/minecraftpe.app/Frameworks/Xal.framework/Info.plist",
                    plistlib.dumps({"CFBundleVersion": "123"}),
                )
                archive.writestr(
                    "Payload/minecraftpe.app/Frameworks/Xal.framework/Xal",
                    b"not a Mach-O",
                )
            result = report.build_report(ipa_path)
        self.assertEqual(result["keychainAccessGroups"], ["com.microsoft.xal", "TEAM.com.mojang.minecraftpe"])
        self.assertEqual(result["signing"]["teamIdentifier"], "TEAM")

    def test_ignores_unrelated_printable_strings(self):
        self.assertEqual(report.matching_strings(b"hello world unrelated text")["items"], [])


if __name__ == "__main__":
    unittest.main()
