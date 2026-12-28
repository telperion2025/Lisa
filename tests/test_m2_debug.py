import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k
from lisa_emu.machine import Machine

class TestDebug(unittest.TestCase):
    def test_breakpoint(self):
        m=Machine('lisa2')
        code,_,_=Asm68k().assemble(["MOVEQ #1,D0","MOVEQ #2,D0","STOP #$2700"],0x1000)
        m.bus[0x1000:0x1000+len(code)]=code
        # The run stops before the second instruction, and says why.
        recs=m.run_trace(0x1000, max_steps=10, breakpoints={0x1002})
        self.assertEqual(recs[-1]['event'], 'breakpoint')

    def test_mmu_dump(self):
        m=Machine('lisa2', use_mmu=True)
        m.mmu.set_regs(0, 1, sorg=0x123, slim=0x0700)
        d=m.mmu_dump(0, 2)
        # The dump names the registers of each segment.
        self.assertEqual(d[1]['sorg'], 0x123)

if __name__ == '__main__':
    unittest.main()
