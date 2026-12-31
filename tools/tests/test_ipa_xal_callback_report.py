import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Tools"))

import ipa_xal_callback_report as report


class XALCallbackStringReportTests(unittest.TestCase):
    def test_extracts_complete_printable_strings_between_binary_bytes(self):
        data = b"\\x00ASWebAuthenticationSession\\x00"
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

    def test_ignores_unrelated_printable_strings(self):
        self.assertEqual(report.matching_strings(b"hello world unrelated text")["items"], [])


if __name__ == "__main__":
    unittest.main()
