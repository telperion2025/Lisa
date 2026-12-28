import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k
from lisa_emu.machine import Machine

class TestTraceAPI(unittest.TestCase):
    def test_run_trace_records(self):
        m = Machine('lisa2')
        code,_,_ = Asm68k().assemble(["MOVEQ #1,D0","ADDQ.L #2,D0","STOP #$2700"],0x1000)
        m.bus[0x1000:0x1000+len(code)] = code
        recs = m.run_trace(0x1000, max_steps=10, ssp=0x2000)
        self.assertEqual(recs[0]['pc'], 0x1000)
        # The first record shows the machine before the first instruction.
        self.assertEqual(recs[0]['a7'], 0x2000)
        self.assertTrue(any(r.get('text','').startswith('ADDQ') for r in recs if 'text' in r))

if __name__ == '__main__':
    unittest.main()
