import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from lisa_emu.machine import Machine
from lisa_emu.tools.disasm import disassemble_68k

class TestROMBootTrace(unittest.TestCase):
    def test_lisa2_rom_h_enters_checksum_loop(self):
        root = Path(__file__).resolve().parents[1]
        lo = root / 'images/roms/lisa/lisa2_boot_lo_H.bin'
        hi = root / 'images/roms/lisa/lisa2_boot_hi_H.bin'
        if not lo.exists() or not hi.exists():
            self.skipTest('ROM not present')
        m = Machine('lisa2', use_mmu=True)
        m.mmu.setup = True
        img = m.load_boot_rom_pair(lo, hi, base=0x00FE0000)
        m.mirror_rom(img, addr=0)  # ROM alias at 0 for vectors/MMU-off reads
        # The first two longs of the ROM: the stack pointer and the start
        # address.
        ssp, pc = m.reset_vectors()
        self.assertEqual(pc, 0xFE00F6)
        # The text of the first 20 instructions.
        seen = []
        def cb(pc, op, cpu):
            if len(seen) < 20:
                row = disassemble_68k(m.bus, pc, 1)
                seen.append(row[0][2] if row else '')
        try:
            m.cpu.run(pc, max_steps=20, trace_cb=cb)
        except Exception:
            # How the run ends does not matter here.
            pass
        # Should take the mismatch path and enter ROM checksum loop
        self.assertIn('MOVE.W ($00FC8000).L,D0', seen[0])
        self.assertTrue(any('ROL.W' in s for s in seen))
        self.assertTrue(any('CMPA.L' in s for s in seen))

if __name__ == '__main__':
    unittest.main()
