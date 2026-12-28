"""ADDQ/SUBQ to address register should not affect CCR (68000 rule)."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k

def run(code, start=0x1000):
    """Assembles the lines, runs them and gives D0."""
    asm=Asm68k(); obj,_,_=asm.assemble(code,start)
    mem=bytearray(0x10000); mem[start:start+len(obj)]=obj
    return Emu68k(mem).run(start)

class TestAddqAn(unittest.TestCase):
    def test_addq_an_preserves_ccr(self):
        # D0 is 1 at the end if BEQ was taken, and 0 if not.
        # Z was set before; ADDQ.L to An must not clear it
        self.assertEqual(run([
            "MOVEQ #0,D0",      # sets Z
            "LEA $1000,A0",
            "ADDQ.L #1,A0",
            "BEQ YES",
            "MOVEQ #0,D0","BRA DONE",
            "YES:","MOVEQ #1,D0",
            "DONE:","STOP #$2700",
        ]), 1)

    def test_subq_an_preserves_ccr(self):
        self.assertEqual(run([
            "MOVEQ #0,D0",
            "LEA $1000,A0",
            "SUBQ.L #1,A0",
            "BEQ YES",
            "MOVEQ #0,D0","BRA DONE",
            "YES:","MOVEQ #1,D0",
            "DONE:","STOP #$2700",
        ]), 1)

    def test_addq_an_result(self):
        # The value must be right, too.
        self.assertEqual(run(["LEA $1000,A0","ADDQ.L #8,A0","MOVE.L A0,D0","STOP #$2700"]), 0x1008)

if __name__ == "__main__":
    unittest.main()
