#!/usr/bin/env python3
"""Regression checks for ARM64 register-31 interpretation in the decoder."""
import unittest

from disassemble_minecraft_lifecycle import decode


class PairLoadStoreDecoderTests(unittest.TestCase):
    def test_stp_preindexed_uses_sp_as_base_register(self):
        # stp x29, x30, [sp, #-16]!
        self.assertEqual(
            decode(0xA9BF7BFD, 0x1000),
            "stp x29, x30, [sp, #-16] (mode=3)",
        )

    def test_ldp_postindexed_uses_sp_as_base_register(self):
        # ldp x29, x30, [sp], #16
        self.assertEqual(
            decode(0xA8C17BFD, 0x1000),
            "ldp x29, x30, [sp, #16] (mode=1)",
        )

    def test_ldaxr_decodes_atomic_acquire_load(self):
        self.assertEqual(decode(0xC85FFD09, 0x1000), "ldaxr x9, [x8]")

    def test_stlxr_decodes_atomic_release_store(self):
        self.assertEqual(decode(0xC80BFD0A, 0x1000), "stlxr w11, x10, [x8]")


if __name__ == "__main__":
    unittest.main()
