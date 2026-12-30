import plistlib
import struct
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[2] / "Tools"
sys.path.insert(0, str(TOOLS))

import summarize_ipa_identity as inspector


class IPASummaryTests(unittest.TestCase):
    @staticmethod
    def make_superblob():
        identifier = b"com.mojang.minecraftpe\0"
        team = b"ABCDE12345\0"
        code_directory_length = (52 + len(identifier) + len(team) + 3) & ~3
        code_directory = bytearray(code_directory_length)
        struct.pack_into(">I", code_directory, 0, inspector.CSMAGIC_CODEDIRECTORY)
        struct.pack_into(">I", code_directory, 4, code_directory_length)
        struct.pack_into(">I", code_directory, 8, 0x20200)
        struct.pack_into(">I", code_directory, 20, 52)
        struct.pack_into(">I", code_directory, 48, 52 + len(identifier))
        code_directory[52:52 + len(identifier)] = identifier
        team_offset = 52 + len(identifier)
        code_directory[team_offset:team_offset + len(team)] = team

        entitlements = {
            "application-identifier": "ABCDE12345.com.mojang.minecraftpe",
            "keychain-access-groups": ["ABCDE12345.com.mojang.minecraftpe"],
            "get-task-allow": False,
        }
        payload = plistlib.dumps(entitlements, fmt=plistlib.FMT_XML)
        entitlement_blob = struct.pack(
            ">II", inspector.CSMAGIC_EMBEDDED_ENTITLEMENTS, len(payload) + 8
        ) + payload
        entitlement_blob += b"\0" * ((-len(entitlement_blob)) % 4)

        code_offset = 28
        entitlement_offset = code_offset + len(code_directory)
        total_length = entitlement_offset + len(entitlement_blob)
        header = struct.pack(">III", inspector.CSMAGIC_EMBEDDED_SIGNATURE, total_length, 2)
        index = struct.pack(">IIII", 0, code_offset, 5, entitlement_offset)
        return header + index + code_directory + entitlement_blob

    def test_parses_bundle_identity_entitlements_and_team(self):
        report = inspector.parse_superblob(self.make_superblob())
        self.assertEqual(report["codeDirectoryIdentifier"], "com.mojang.minecraftpe")
        self.assertEqual(report["teamIdentifier"], "ABCDE12345")
        self.assertEqual(
            report["selectedEntitlements"]["keychain-access-groups"],
            ["ABCDE12345.com.mojang.minecraftpe"],
        )
        self.assertFalse(report["selectedEntitlements"]["get-task-allow"])

    def test_inspects_ipa_without_extracting_executable(self):
        info = {
            "CFBundleIdentifier": "com.mojang.minecraftpe",
            "CFBundleExecutable": "Minecraft",
            "CFBundleShortVersionString": "1.26.71",
            "CFBundleVersion": "1.26.71.01",
            "CFBundleURLTypes": [{"CFBundleURLSchemes": ["minecraft", "xbox-live"]}],
            "LSApplicationQueriesSchemes": ["minecraft", "ms-xal"],
        }
        executable = struct.pack(
            "<IiiIIIII", 0xFEEDFACF, 0x0100000C, 0, 2, 0, 0, 0, 0
        )
        with tempfile.TemporaryDirectory() as directory:
            ipa = Path(directory) / "test.ipa"
            with zipfile.ZipFile(ipa, "w") as archive:
                archive.writestr("Payload/Minecraft.app/Info.plist", plistlib.dumps(info))
                archive.writestr("Payload/Minecraft.app/Minecraft", executable)
                archive.writestr("Payload/Minecraft.app/embedded.mobileprovision", b"profile")
            report = inspector.inspect_ipa(ipa)

        self.assertEqual(report["bundleIdentifier"], "com.mojang.minecraftpe")
        self.assertEqual(report["shortVersion"], "1.26.71")
        self.assertEqual(report["buildVersion"], "1.26.71.01")
        self.assertEqual(report["infoPlist"]["CFBundleURLSchemes"], ["minecraft", "xbox-live"])
        self.assertEqual(report["infoPlist"]["LSApplicationQueriesSchemes"], ["minecraft", "ms-xal"])
        self.assertTrue(report["infoPlist"]["embeddedProvisioningProfilePresent"])
        self.assertIsNone(report["machO"]["embeddedSignature"])


if __name__ == "__main__":
    unittest.main()
