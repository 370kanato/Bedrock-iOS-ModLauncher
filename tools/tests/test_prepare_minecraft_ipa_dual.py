import sys
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))

import prepare_minecraft_ipa_dual as packager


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
