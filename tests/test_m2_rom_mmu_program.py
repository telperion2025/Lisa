import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu.machine import Machine

class TestROMMMUProgramming(unittest.TestCase):
    def test_rom_h_programs_mmu_regs(self):
        root = Path(__file__).resolve().parents[1]
        lo = root / 'images/roms/lisa/lisa2_boot_lo_H.bin'
        hi = root / 'images/roms/lisa/lisa2_boot_hi_H.bin'
        if not lo.exists() or not hi.exists():
            self.skipTest('ROM not present')
        m = Machine('lisa2', use_mmu=True)
        m.mmu.setup = True
        # Preload seg126 as ROM expects (observed entry check).
        m.mmu.set_regs(0, 126, sorg=0x0000, slim=0x0901)
        img = m.load_boot_rom_pair(lo, hi, base=0x00FE0000)
        m.mirror_rom(img, addr=0)  # ROM alias at 0 for vectors/MMU-off reads
        ssp, pc = m.reset_vectors()
        # Execute through MMU programming + setup-off.
        m.run_trace(pc, max_steps=12, ssp=ssp)
        # Segment 0 is memory now, segment 127 the special one, and setup is
        # off.
        self.assertEqual(m.mmu.get_regs(0, 0), (0x0000, 0x0700))
        self.assertEqual(m.mmu.get_regs(0, 127), (0x0000, 0x0F00))
        self.assertFalse(m.mmu.setup)

if __name__ == '__main__':
    unittest.main()
