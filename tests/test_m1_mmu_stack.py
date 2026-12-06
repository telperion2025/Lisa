"""MMU stack-segment limit semantics (OS LDASM evidence)."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import LisaMMU, LisaBusError

class TestStackLimit(unittest.TestCase):
    def test_stack_linear_limit(self):
        mmu = LisaMMU(setup=False, context=0)
        # type $6 (stack), limit byte 0x03 means pages 0..3 valid (4 pages)
        mmu.set_regs(0, 0, sorg=0x0000, slim=0x0603)
        # page 0 offset 0
        self.assertEqual(mmu.translate(0x000000), 0x000000)
        # page 3 last byte
        self.assertEqual(mmu.translate(0x0007FF), 0x0007FF)
        # page 4 should fault
        with self.assertRaises(LisaBusError):
            mmu.translate(0x000800)

    def test_stack_full_segment(self):
        mmu = LisaMMU(setup=False, context=0)
        # stack limit 0xFF => 256 pages (full 128KB)
        mmu.set_regs(0, 0, sorg=0x0000, slim=0x06FF)
        self.assertEqual(mmu.translate(0x01FFFF), 0x01FFFF)  # last byte of segment

    def test_nonstack_twos_complement_unchanged(self):
        mmu = LisaMMU(setup=False, context=0)
        # RW type $7, limit 0xFF => 1 page
        mmu.set_regs(0, 0, sorg=0x0000, slim=0x07FF)
        self.assertEqual(mmu.translate(0x0001FF), 0x0001FF)
        with self.assertRaises(LisaBusError):
            mmu.translate(0x000200)

if __name__ == "__main__":
    unittest.main()
