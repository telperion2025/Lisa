"""More M1 KATs: EOR/ADDA/SUBA/CMPA/MOVEA/TST/Bcc/Scc/DBcc/shift-reg."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k

def run(code, start=0x1000):
    """Assembles the lines, runs them and gives D0."""
    asm=Asm68k(); obj,_,_=asm.assemble(code,start)
    mem=bytearray(0x10000); mem[start:start+len(obj)]=obj
    return Emu68k(mem).run(start)

class TestMoreALU(unittest.TestCase):
    def test_eor(self):
        self.assertEqual(run(["MOVE.L #$FF00FF00,D0","MOVE.L #$0F0F0F0F,D1","EOR.L D1,D0","STOP #$2700"]), 0xF00FF00F)
    def test_adda(self):
        # The forms for address registers: they do not change the condition
        # codes, apart from CMPA.
        self.assertEqual(run(["LEA $1000,A0","ADDA.L #$20,A0","MOVE.L A0,D0","STOP #$2700"]), 0x1020)
    def test_suba(self):
        self.assertEqual(run(["LEA $1000,A0","SUBA.L #$10,A0","MOVE.L A0,D0","STOP #$2700"]), 0x0FF0)
    def test_cmpa_bne(self):
        self.assertEqual(run(["LEA $1000,A0","CMPA.L #$1000,A0","BNE NO","MOVEQ #1,D0","BRA DONE","NO:","MOVEQ #0,D0","DONE:","STOP #$2700"]), 1)
    def test_movea(self):
        self.assertEqual(run(["MOVEA.L #$1234,A0","MOVE.L A0,D0","STOP #$2700"]), 0x1234)
    def test_tst_negative(self):
        # The highest bit makes the number negative: N is set.
        self.assertEqual(run(["MOVE.L #$80000000,D0","TST.L D0","BMI YES","MOVEQ #0,D0","BRA DONE","YES:","MOVEQ #1,D0","DONE:","STOP #$2700"]), 1)
    def test_eori(self):
        self.assertEqual(run(["MOVE.L #$FFFF0000,D0","EORI.L #$00FF00FF,D0","STOP #$2700"]), 0xFF0000FF)
    def test_ori(self):
        self.assertEqual(run(["MOVEQ #0,D0","ORI.L #$1234,D0","STOP #$2700"]), 0x1234)
    def test_andi(self):
        self.assertEqual(run(["MOVE.L #$FFFFFFFF,D0","ANDI.L #$00FF00FF,D0","STOP #$2700"]), 0x00FF00FF)

class TestBccScc(unittest.TestCase):
    def test_bgt_taken(self):
        # Signed comparisons: greater than, and less or equal.
        self.assertEqual(run(["MOVEQ #5,D0","CMP.L #1,D0","BGT YES","MOVEQ #0,D0","BRA DONE","YES:","MOVEQ #1,D0","DONE:","STOP #$2700"]), 1)
    def test_ble_taken(self):
        self.assertEqual(run(["MOVEQ #1,D0","CMP.L #5,D0","BLE YES","MOVEQ #0,D0","BRA DONE","YES:","MOVEQ #1,D0","DONE:","STOP #$2700"]), 1)
    def test_bcs_bcc(self):
        # 0xFFFFFFFF + 1 sets carry
        self.assertEqual(run(["MOVE.L #$FFFFFFFF,D0","ADD.L #1,D0","BCS YES","MOVEQ #0,D0","BRA DONE","YES:","MOVEQ #1,D0","DONE:","STOP #$2700"]), 1)
    def test_sne_seq(self):
        # SEQ sets byte to FF when equal
        self.assertEqual(run(["MOVEQ #5,D0","CMP.L #5,D0","SEQ D0","AND.L #$FF,D0","STOP #$2700"]), 0xFF)

class TestShiftReg(unittest.TestCase):
    def test_lsl_by_register(self):
        # The number of places can come from a register.
        self.assertEqual(run(["MOVEQ #1,D0","MOVEQ #3,D1","LSL.L D1,D0","STOP #$2700"]), 8)
    def test_lsr_by_register(self):
        self.assertEqual(run(["MOVEQ #16,D0","MOVEQ #2,D1","LSR.L D1,D0","STOP #$2700"]), 4)
    def test_asl_by_register(self):
        self.assertEqual(run(["MOVEQ #1,D0","MOVEQ #4,D1","ASL.L D1,D0","STOP #$2700"]), 16)

if __name__ == "__main__":
    unittest.main()
