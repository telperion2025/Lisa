import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from lisa_emu.lisa_mmu import LisaMMU, LisaBusError, SETUP_SET, SETUP_RESET


class TestLisaMMU(unittest.TestCase):
    def test_setup_passthrough(self):
        mmu = LisaMMU()  # setup=True by default
        self.assertEqual(mmu.translate(0x012345), 0x012345)

    def test_origin_example_from_manual(self):
        # Manual: origin $000200 has SORG11..SORG0 = $001.
        mmu = LisaMMU(setup=False)
        mmu.set_regs(context=0, segment=0, sorg=0x001, slim=0x0700)  # RW, full
        self.assertEqual(mmu.translate(0x000000), 0x000200)
        self.assertEqual(mmu.translate(0x000123), 0x000323)

    def test_segment_selects_register(self):
        mmu = LisaMMU(setup=False)
        # segment 1 (A23..A17 = 1) => logical base 0x20000
        mmu.set_regs(context=0, segment=1, sorg=0x010, slim=0x0700)
        self.assertEqual(mmu.translate(0x020000), 0x002000)  # 0x10*512
        self.assertEqual(mmu.translate(0x0201FF), 0x0021FF)

    def test_full_length_allows_all_pages(self):
        mmu = LisaMMU(setup=False)
        mmu.set_regs(0, 0, sorg=0x000, slim=0x0700)  # len $00 = full
        self.assertEqual(mmu.translate(0x000000), 0x000000)
        self.assertEqual(mmu.translate(0x01FFFF), 0x01FFFF)  # last byte in segment

    def test_limit_ff_allows_only_first_page(self):
        mmu = LisaMMU(setup=False)
        mmu.set_regs(0, 0, sorg=0x000, slim=0x07FF)  # len $FF = 512 bytes
        self.assertEqual(mmu.translate(0x0001FF), 0x0001FF)  # page 0 ok
        with self.assertRaises(LisaBusError):
            mmu.translate(0x000200)  # page 1 faults

    def test_invalid_segment_faults(self):
        mmu = LisaMMU(setup=False)
        mmu.set_regs(0, 2, sorg=0x000, slim=0x0C00)  # invalid page
        with self.assertRaises(LisaBusError):
            mmu.translate(0x040000)  # segment 2

    def test_context_selection(self):
        mmu = LisaMMU(setup=False, context=1)
        mmu.set_regs(context=0, segment=0, sorg=0x000, slim=0x0700)
        mmu.set_regs(context=1, segment=0, sorg=0x100, slim=0x0700)
        self.assertEqual(mmu.translate(0x000010), 0x020010)  # 0x100*512 + 0x10

    def test_register_read_write_roundtrip(self):
        mmu = LisaMMU()
        mmu.write_reg(0x00008000, 0x0705)  # seg0 SLIM
        mmu.write_reg(0x00008008, 0x00AB)  # seg0 SORG
        self.assertEqual(mmu.read_reg(0x00008000) & 0x0FFF, 0x0705)
        self.assertEqual(mmu.read_reg(0x00008008) & 0x0FFF, 0x00AB)

    def test_register_address_uses_segment(self):
        mmu = LisaMMU()
        # segment 126 = 0x7E => addr base 0x7E<<17 = 0xFC0000, +0x8000 => 0xFC8000
        mmu.write_reg(0x00FC8000, 0x0900)
        mmu.write_reg(0x00FC8008, 0x0000)
        sorg, slim = mmu.get_regs(mmu.current_context(), 126)
        self.assertEqual(slim, 0x0900)
        self.assertEqual(sorg, 0x0000)


if __name__ == "__main__":
    unittest.main()
