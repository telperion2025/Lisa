"""MMU boot-pattern test (RM248-inspired)."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k, LisaMMU

class TestBootPattern(unittest.TestCase):
    def test_rm248_like_mmu_setup(self):
        # Simulate ROM: setup on, program seg0 identity, setup off, execute
        mmu = LisaMMU(setup=True, context=0)
        # Like ROM H before it touches I/O: seg0 = memory (identity) and
        # seg126 = I/O space (SORG 0). In setup mode only A14-set addresses
        # are translated, so code runs at 0x5000 (A14 set).
        mmu.set_regs(0, 0, sorg=0x000, slim=0x0700)
        mmu.set_regs(0, 126, sorg=0x000, slim=0x0900)
        mem = bytearray(0x10000)
        # The value that the program reads at the end.
        mem[0x0500] = 0x00
        mem[0x0501] = 0x00
        mem[0x0502] = 0x00
        mem[0x0503] = 0x2A
        code,_,_ = Asm68k().assemble([
            "TST.B $00FCE010",      # setup on
            "MOVE.W #$0700, $00008000", # SLIM seg0
            "MOVE.W #$0000, $00008008", # SORG seg0 (identity)
            "TST.B $00FCE012",      # setup off
            "MOVE.L $0500, D0",
            "STOP #$2700",
        ], 0x5000)
        mem[0x5000:0x5000+len(code)] = code
        emu = Emu68k(mem, lisa_mmu=mmu)
        # It came through the map the program made itself.
        self.assertEqual(emu.run(0x5000), 0x2A)

    def test_context_switch_via_ports(self):
        mmu = LisaMMU(setup=True, context=0)
        # Like ROM H before it touches I/O: seg0 = memory (identity) and
        # seg126 = I/O space (SORG 0). In setup mode only A14-set addresses
        # are translated, so code runs at 0x5000 (A14 set).
        for ctx in (0, 1):  # code keeps running after the switch to ctx 1
            mmu.set_regs(ctx, 0, sorg=0x000, slim=0x0700)
            mmu.set_regs(ctx, 126, sorg=0x000, slim=0x0900)
        mem = bytearray(0x10000)
        code,_,_ = Asm68k().assemble([
            "TST.B $00FCE00A",      # SEG1 on  -> context 1
            "TST.B $00FCE012",      # setup off
            "MOVEQ #1, D0",
            "STOP #$2700",
        ], 0x5000)
        mem[0x5000:0x5000+len(code)] = code
        emu = Emu68k(mem, lisa_mmu=mmu)
        result = emu.run(0x5000)
        self.assertEqual(result, 1)
        # Reading the port alone made the change.
        self.assertEqual(mmu.context, 1)

if __name__ == "__main__":
    unittest.main()
