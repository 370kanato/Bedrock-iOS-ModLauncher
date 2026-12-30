#!/usr/bin/env python3
"""Unit tests for the dependency-free indirect-branch decoder helpers."""
import unittest

from trace_minecraft_indirect_branches import (
    adrp_page, add_imm64, branch_register, ldr_uimm64, mov_register,
)


class IndirectBranchDecoderTests(unittest.TestCase):
    def test_decodes_blr_and_br_registers(self):
        self.assertEqual(branch_register(0xD63F0200), ("blr", 16))  # blr x16
        self.assertEqual(branch_register(0xD61F0220), ("br", 17))   # br x17
        self.assertIsNone(branch_register(0xD65F03C0))              # ret

    def test_decodes_adrp_page_and_destination(self):
        self.assertEqual(adrp_page(0x90000010, 0x1000), (0x1000, 16))

    def test_decodes_add_immediate_register_flow(self):
        word = 0x91000000 | (0x30 << 10) | (16 << 5) | 17
        self.assertEqual(add_imm64(word), (16, 17, 0x30))

    def test_decodes_pointer_load_slot_offset(self):
        word = 0xF9400000 | (4 << 10) | (17 << 5) | 16
        self.assertEqual(ldr_uimm64(word), (17, 16, 0x20))

    def test_decodes_register_move(self):
        # ORR X17, XZR, X16 (the MOV X17, X16 alias).
        word = 0xAA1003F1
        self.assertEqual(mov_register(word), (16, 17))


if __name__ == "__main__":
    unittest.main()
