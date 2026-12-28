"""More M1 KATs: MOVEM predec, CMPM, NEGX/ADDQ byte, MOVE USP not tested, misc."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k

def run(code, start=0x1000):
    """Assembles the lines, runs them and gives D0."""
    asm=Asm68k(); obj,_,_=asm.assemble(code,start)
    mem=bytearray(0x10000); mem[start:start+len(obj)]=obj
    return Emu68k(mem).run(start)

class TestMovemStack(unittest.TestCase):
    def test_movem_predec_postinc(self):
        # push D0-D2 / A0, pop back
        # On the way to the stack the registers are stored in the opposite
        # order, so that they come back into their own places.
        self.assertEqual(run([
            "LEA $4000,A7",
            "MOVE.L #1,D0","MOVE.L #2,D1","MOVE.L #3,D2","LEA $7777,A0",
            "MOVEM.L D0-D2/A0,-(A7)",
            "CLR.L D0","CLR.L D1","CLR.L D2","SUBA.L A0,A0",
            "MOVEM.L (A7)+,D0-D2/A0",
            "ADD.L D1,D0","ADD.L D2,D0","ADD.L A0,D0",
            "STOP #$2700",
        ]), 1+2+3+0x7777)

class TestMoreOps(unittest.TestCase):
    def test_cmpm_b(self):
        # Both bytes are 5, so Z is set and BEQ jumps.
        self.assertEqual(run([
            "LEA $3000,A0","LEA $3001,A1",
            "MOVE.B #5,$3000","MOVE.B #5,$3001",
            "CMPM.B (A0)+,(A1)+",
            "BEQ YES","MOVEQ #0,D0","BRA DONE","YES:","MOVEQ #1,D0","DONE:","STOP #$2700",
        ]), 1)
    def test_negx(self):
        # NEGX with X=0 acts like NEG
        self.assertEqual(run(["MOVEQ #1,D0","NEGX.L D0","STOP #$2700"]), 0xFFFFFFFF)
    def test_addx(self):
        # ADDX D1,D0
        self.assertEqual(run(["MOVEQ #1,D0","MOVEQ #2,D1","ADDX.L D1,D0","STOP #$2700"]), 3)
    def test_subx(self):
        # X is 0 here, so SUBX is like SUB.
        self.assertEqual(run(["MOVEQ #5,D0","MOVEQ #2,D1","SUBX.L D1,D0","STOP #$2700"]), 3)
    def test_clr_mem(self):
        mem=bytearray(0x10000)
        # Something other than 0 has to be there first.
        mem[0x3000:0x3004]=b'\x11\x22\x33\x44'
        code,_,_=Asm68k().assemble(["CLR.L $3000","MOVE.L $3000,D0","STOP #$2700"],0x1000)
        mem[0x1000:0x1000+len(code)]=code
        self.assertEqual(Emu68k(mem).run(0x1000), 0)
    def test_not_mem(self):
        mem=bytearray(0x10000)
        # Each bit of the word is turned over.
        mem[0x3000:0x3002]=b'\x00\xff'
        code,_,_=Asm68k().assemble(["NOT.W $3000","MOVE.W $3000,D0","AND.L #$FFFF,D0","STOP #$2700"],0x1000)
        mem[0x1000:0x1000+len(code)]=code
        self.assertEqual(Emu68k(mem).run(0x1000), 0xFF00)

class TestRox(unittest.TestCase):
    def test_roxl(self):
        # Rotation through X, which is 0 at first and so comes in as 0.
        self.assertEqual(run(["MOVE.L #1,D0","ROXL.L #1,D0","STOP #$2700"]), 2)
    def test_roxr(self):
        self.assertEqual(run(["MOVE.L #2,D0","ROXR.L #1,D0","STOP #$2700"]), 1)


class TestPCRelative(unittest.TestCase):
    def test_d16_pc(self):
        mem=bytearray(0x10000)
        # MOVE.L 6(PC),D0 at 0x1000 ; disp from PC+2 (0x1002) => data at 0x1008
        # The program is written as bytes here: MOVE.L, then STOP, then the
        # value.
        mem[0x1000]=0x20; mem[0x1001]=0x3A; mem[0x1002]=0x00; mem[0x1003]=0x06
        mem[0x1004]=0x4E; mem[0x1005]=0x72; mem[0x1006]=0x27; mem[0x1007]=0x00
        mem[0x1008:0x100C]=(0xAABBCCDD).to_bytes(4,'big')
        self.assertEqual(Emu68k(mem).run(0x1000), 0xAABBCCDD)

    def test_d8_pc_xn(self):
        # MOVE.L 2(PC,D1.L),D0
        code,_,_=Asm68k().assemble(["MOVEQ #4,D1","MOVE.L 2(PC,D1.L),D0","STOP #$2700"],0x1000)
        mem=bytearray(0x10000); mem[0x1000:0x1000+len(code)]=code
        # base is ext word addr 0x1004, +2 +D1(4) = 0x100A
        mem[0x100A:0x100E]=(0x11223344).to_bytes(4,'big')
        self.assertEqual(Emu68k(mem).run(0x1000), 0x11223344)

if __name__ == "__main__":
    unittest.main()
