"""M1 KAT: ADDQ/SUBQ quick value and flags."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k

def run(code, start=0x1000):
    """Assembles the lines, runs them and gives D0."""
    asm = Asm68k()
    obj, _, _ = asm.assemble(code, start)
    mem = bytearray(0x10000)
    mem[start:start+len(obj)] = obj
    return Emu68k(mem).run(start)

class TestAddqSubq(unittest.TestCase):
    def test_addq_values(self):
        # In the opcode the number 8 is stored as 0.
        self.assertEqual(run(["MOVEQ #10,D0","ADDQ.L #1,D0","STOP #$2700"]), 11)
        self.assertEqual(run(["MOVEQ #10,D0","ADDQ.L #2,D0","STOP #$2700"]), 12)
        self.assertEqual(run(["MOVEQ #10,D0","ADDQ.L #8,D0","STOP #$2700"]), 18)
    def test_subq_values(self):
        self.assertEqual(run(["MOVEQ #10,D0","SUBQ.L #1,D0","STOP #$2700"]), 9)
        self.assertEqual(run(["MOVEQ #10,D0","SUBQ.L #8,D0","STOP #$2700"]), 2)
    def test_addq_overflow_flag(self):
        # The largest positive number plus 1 becomes negative: V must be set.
        d0 = run(["MOVE.L #$7FFFFFFF,D0","ADDQ.L #1,D0","BVS YES","MOVEQ #0,D0","BRA DONE","YES:","MOVEQ #1,D0","DONE:","STOP #$2700"])
        self.assertEqual(d0, 1)
    def test_subq_overflow_flag(self):
        # The smallest negative number less 1 becomes positive: V as well.
        d0 = run(["MOVE.L #$80000000,D0","SUBQ.L #1,D0","BVS YES","MOVEQ #0,D0","BRA DONE","YES:","MOVEQ #1,D0","DONE:","STOP #$2700"])
        self.assertEqual(d0, 1)

if __name__ == "__main__":
    unittest.main()
