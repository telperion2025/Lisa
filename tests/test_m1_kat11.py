"""More M1 KATs: immediate ALU, byte/word shifts, DBcc, MOVE byte/word."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k

def run(code, start=0x1000):
    """Assembles the lines, runs them and gives D0."""
    asm=Asm68k(); obj,_,_=asm.assemble(code,start)
    mem=bytearray(0x10000); mem[start:start+len(obj)]=obj
    return Emu68k(mem).run(start)

class TestImmediateALU(unittest.TestCase):
    def test_addi(self):
        # The immediate forms ADDI, SUBI, CMPI and EORI have opcodes of their
        # own.
        self.assertEqual(run(["MOVE.L #10,D0","ADDI.L #5,D0","STOP #$2700"]), 15)
    def test_subi(self):
        self.assertEqual(run(["MOVE.L #10,D0","SUBI.L #3,D0","STOP #$2700"]), 7)
    def test_cmpi_beq(self):
        self.assertEqual(run(["MOVEQ #7,D0","CMPI.L #7,D0","BEQ YES","MOVEQ #0,D0","BRA DONE","YES:","MOVEQ #1,D0","DONE:","STOP #$2700"]), 1)
    def test_eori(self):
        self.assertEqual(run(["MOVEQ #$0F,D0","EORI.B #$FF,D0","AND.L #$FF,D0","STOP #$2700"]), 0xF0)

class TestByteWordOps(unittest.TestCase):
    def test_move_b(self):
        # A byte or a word goes into the low part of D0. The rest is masked
        # out, as it does not matter here.
        self.assertEqual(run(["MOVE.B #$7F,D0","AND.L #$FF,D0","STOP #$2700"]), 0x7F)
    def test_move_w(self):
        self.assertEqual(run(["MOVE.W #$1234,D0","AND.L #$FFFF,D0","STOP #$2700"]), 0x1234)
    def test_lsl_b(self):
        self.assertEqual(run(["MOVEQ #1,D0","LSL.B #3,D0","AND.L #$FF,D0","STOP #$2700"]), 8)
    def test_asr_b(self):
        # An arithmetic shift keeps the sign: $80 becomes $C0.
        self.assertEqual(run(["MOVE.B #$80,D0","ASR.B #1,D0","AND.L #$FF,D0","STOP #$2700"]), 0xC0)

class TestDBcc(unittest.TestCase):
    def test_dbeq(self):
        # loop while not equal, exit when equal
        # D0 reaches 2 before the counter runs out, so the condition ends the
        # loop.
        self.assertEqual(run([
            "MOVEQ #0,D0","MOVEQ #3,D1",
            "LOOP:","ADDQ.L #1,D0","CMP.L #2,D0","DBEQ D1,LOOP","STOP #$2700"
        ]), 2)

if __name__ == "__main__":
    unittest.main()
