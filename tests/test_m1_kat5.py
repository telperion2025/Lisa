"""More M1 KATs: MOVEM, PEA/LINK/UNLK, EXG, d8(An,Xn), nested BSR."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k

def run(code, start=0x1000):
    """Assembles the lines, runs them and gives D0."""
    asm=Asm68k(); obj,_,_=asm.assemble(code,start)
    mem=bytearray(0x10000); mem[start:start+len(obj)]=obj
    return Emu68k(mem).run(start)

class TestMovemPeaLink(unittest.TestCase):
    def test_movem_to_mem_and_back(self):
        # Three registers to memory and back.
        self.assertEqual(run([
            "MOVE.L #$11111111,D0","MOVE.L #$22222222,D1","MOVE.L #$33333333,D2",
            "LEA $3000,A0","MOVEM.L D0-D2,(A0)",
            "CLR.L D0","CLR.L D1","CLR.L D2",
            "MOVEM.L (A0),D0-D2",
            "ADD.L D1,D0","ADD.L D2,D0","STOP #$2700",
        ]), 0x66666666)
    def test_pea(self):
        # PEA pushes the address itself, not what is there.
        self.assertEqual(run([
            "LEA $12345678,A0","PEA (A0)","MOVE.L (A7)+,D0","STOP #$2700",
        ]), 0x12345678)
    def test_link_unlk(self):
        # LINK A6,#-4 allocates local, UNLK restores
        self.assertEqual(run([
            "MOVEA.L #$2000,A6","LEA $3000,A7",
            "LINK A6,#-4",
            "MOVE.L #$AABBCCDD,-4(A6)",
            "MOVE.L -4(A6),D0",
            "UNLK A6",
            "STOP #$2700",
        ]), 0xAABBCCDD)

class TestExgIndexed(unittest.TestCase):
    def test_exg_dn(self):
        # Afterwards D0 holds what was in D1.
        self.assertEqual(run([
            "MOVE.L #$AAAA0000,D0","MOVE.L #$0000BBBB,D1",
            "EXG D0,D1","STOP #$2700",
        ]), 0x0000BBBB)
    def test_d8_an_indexed(self):
        # MOVE.L 2(A0,D1.L),D0
        # 2 + 3000 + 2 is the address that was written with 4(A0).
        self.assertEqual(run([
            "LEA $3000,A0","MOVEQ #2,D1",
            "MOVE.L #$DEAD0001,4(A0)",
            "MOVE.L 2(A0,D1.L),D0","STOP #$2700",
        ]), 0xDEAD0001)

class TestNestedSubroutine(unittest.TestCase):
    def test_nested_bsr(self):
        # Two calls inside each other, which add 1 and 2.
        self.assertEqual(run([
            "MOVEQ #0,D0","BSR OUTER","STOP #$2700",
            "OUTER:","ADDQ.L #1,D0","BSR INNER","RTS",
            "INNER:","ADDQ.L #2,D0","RTS",
        ]), 3)
    def test_dbf_countdown(self):
        # The loop runs one time more than the counter says.
        self.assertEqual(run([
            "MOVEQ #0,D0","MOVEQ #9,D1",
            "LOOP:","ADDQ.L #1,D0","DBF D1,LOOP","STOP #$2700",
        ]), 10)

if __name__ == "__main__":
    unittest.main()
