"""ROM-like MMU setup pattern (multiple segments)."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k, LisaMMU

class TestROMMMUPattern(unittest.TestCase):
    def test_program_multiple_segments_via_cpu(self):
        mmu = LisaMMU(setup=True, context=0)
        # Like ROM H before it touches I/O: seg0 = memory (identity) and
        # seg126 = I/O space (SORG 0). In setup mode only A14-set addresses
        # are translated, so code runs at 0x5000 (A14 set).
        mmu.set_regs(0, 0, sorg=0x000, slim=0x0700)
        mmu.set_regs(0, 126, sorg=0x000, slim=0x0900)
        mem = bytearray(0x40000)
        # physical data at 0x10000 (will be mapped by seg1)
        mem[0x10020:0x10024] = (0x01020304).to_bytes(4,'big')
        code,_,_=Asm68k().assemble([
            "TST.B $00FCE010",          # setup on
            # seg0: SORG=0, SLIM=0700 (identity)
            "MOVE.W #$0700,$00008000",
            "MOVE.W #$0000,$00008008",
            # seg1: SORG=0x0080 (0x10000 phys), SLIM=0700
            "MOVE.W #$0700,$00028000",
            "MOVE.W #$0080,$00028008",
            "TST.B $00FCE012",          # setup off
            "MOVE.L $020020,D0",        # seg1 offset 0x20
            "STOP #$2700",
        ],0x5000)
        mem[0x5000:0x5000+len(code)]=code
        # The data segment works through the registers that the program wrote.
        self.assertEqual(Emu68k(mem, lisa_mmu=mmu).run(0x5000), 0x01020304)

if __name__ == "__main__":
    unittest.main()
