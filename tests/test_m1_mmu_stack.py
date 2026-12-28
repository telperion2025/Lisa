"""MMU stack-segment limit semantics (OS LDASM evidence)."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import LisaMMU, LisaBusError

class TestStackLimit(unittest.TestCase):
    def test_stack_top_pages_valid(self):
        """A 4-page stack as OS LDASM programs it: SLIM length = pages - 1,
        origin moved to origin + pages - $100, so pages $FC-$FF are valid and
        page $FC lands on the intended physical base."""
        mmu = LisaMMU(setup=False, context=0)
        base_page = 0x80                          # physical $10000
        sorg = (base_page + 4 - 0x100) & 0xFFF    # $F84
        mmu.set_regs(0, 0, sorg=sorg, slim=0x0603)
        self.assertEqual(mmu.translate(0x01F800), 0x010000)  # page $FC, first byte
        self.assertEqual(mmu.translate(0x01FFFF), 0x0107FF)  # page $FF, last byte
        with self.assertRaises(LisaBusError):
            mmu.translate(0x01F7FF)                          # page $FB
        with self.assertRaises(LisaBusError):
            mmu.translate(0x000000)                          # page 0

    def test_stack_full_segment(self):
        mmu = LisaMMU(setup=False, context=0)
        # stack limit 0xFF => 256 pages (full 128KB)
        mmu.set_regs(0, 0, sorg=0x0000, slim=0x06FF)
        self.assertEqual(mmu.translate(0x01FFFF), 0x01FFFF)  # last byte of segment

    def test_nonstack_twos_complement_unchanged(self):
        mmu = LisaMMU(setup=False, context=0)
        # RW type $7, limit 0xFF => 1 page
        # The same length has the other meaning for ordinary memory: one page.
        mmu.set_regs(0, 0, sorg=0x0000, slim=0x07FF)
        self.assertEqual(mmu.translate(0x0001FF), 0x0001FF)
        with self.assertRaises(LisaBusError):
            mmu.translate(0x000200)

if __name__ == "__main__":
    unittest.main()
