"""More M1 KATs: BCD, ASL/ASR, MOVEP-like not tested, more flags."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k

def run(code, start=0x1000):
    """Assembles the lines, runs them and gives D0."""
    asm=Asm68k(); obj,_,_=asm.assemble(code,start)
    mem=bytearray(0x10000); mem[start:start+len(obj)]=obj
    return Emu68k(mem).run(start)

class TestBCD(unittest.TestCase):
    def test_abcd(self):
        # 09 + 01 = 10 BCD
        self.assertEqual(run(["MOVEQ #$09,D0","MOVEQ #$01,D1","ABCD D0,D1","MOVE.L D1,D0","AND.L #$FF,D0","STOP #$2700"]), 0x10)
    def test_sbcd(self):
        # 10 - 01 = 09 BCD
        self.assertEqual(run(["MOVEQ #$01,D0","MOVEQ #$10,D1","SBCD D0,D1","MOVE.L D1,D0","AND.L #$FF,D0","STOP #$2700"]), 0x09)
    def test_nbcd(self):
        # 0 - 1 in two decimal digits is 99, with a borrow.
        self.assertEqual(run(["MOVEQ #$01,D0","NBCD D0","MOVE.L D0,D1","AND.L #$FF,D0","STOP #$2700"]), 0x99)

class TestShifts(unittest.TestCase):
    def test_asl_v_flag(self):
        # shift 0x40000000 left by 1 -> 0x80000000, V set
        self.assertEqual(run([
            "MOVE.L #$40000000,D0","ASL.L #1,D0",
            "BVS YES","MOVEQ #0,D1","BRA DONE","YES:","MOVEQ #1,D1","DONE:",
            "MOVE.L D1,D0","STOP #$2700",
        ]), 1)
    def test_lsr_zero(self):
        # The only bit is shifted out, so the result is 0.
        self.assertEqual(run(["MOVEQ #1,D0","LSR.L #1,D0","BEQ YES","MOVEQ #0,D0","BRA DONE","YES:","MOVEQ #1,D0","DONE:","STOP #$2700"]), 1)
    def test_asr_sign_extend(self):
        # The sign stays while the bits move.
        self.assertEqual(run(["MOVE.L #$80000000,D0","ASR.L #1,D0","STOP #$2700"]), 0xC0000000)

if __name__ == "__main__":
    unittest.main()
