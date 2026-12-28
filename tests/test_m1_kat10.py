"""More M1 KATs: ABCD/SBCD memory, ANDI to CCR, EORI to CCR, ORI to CCR, BCHG."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k

def run(code, start=0x1000):
    """Assembles the lines, runs them and gives D0."""
    asm=Asm68k(); obj,_,_=asm.assemble(code,start)
    mem=bytearray(0x10000); mem[start:start+len(obj)]=obj
    return Emu68k(mem).run(start)

class TestBCDMemory(unittest.TestCase):
    def test_abcd_mem(self):
        # 9 + 1 is $10 in decimal digits. The addresses count down before use,
        # so the digits lie below them.
        mem=bytearray(0x10000)
        mem[0x2FFF]=0x09; mem[0x3FFF]=0x01
        code,_,_=Asm68k().assemble(["LEA $3000,A0","LEA $4000,A1","ABCD -(A0),-(A1)","MOVE.B $3FFF,D0","AND.L #$FF,D0","STOP #$2700"],0x1000)
        mem[0x1000:0x1000+len(code)]=code
        self.assertEqual(Emu68k(mem).run(0x1000), 0x10)

class TestCCRImmediate(unittest.TestCase):
    def test_ori_ccr(self):
        # Bit 2 of the condition codes is Z.
        self.assertEqual(run(["ORI #$04,CCR","BEQ YES","MOVEQ #0,D0","BRA DONE","YES:","MOVEQ #1,D0","DONE:","STOP #$2700"]), 1)
    def test_andi_ccr(self):
        # set Z then clear it via ANDI
        # $FB clears just that bit.
        self.assertEqual(run(["MOVE #$04,CCR","ANDI #$FB,CCR","BEQ YES","MOVEQ #1,D0","BRA DONE","YES:","MOVEQ #0,D0","DONE:","STOP #$2700"]), 1)
    def test_eori_ccr(self):
        # Turning it over sets it, because it was 0.
        self.assertEqual(run(["MOVE #$00,CCR","EORI #$04,CCR","BEQ YES","MOVEQ #0,D0","BRA DONE","YES:","MOVEQ #1,D0","DONE:","STOP #$2700"]), 1)

class TestBitMem(unittest.TestCase):
    def test_bchg_memory(self):
        mem=bytearray(0x10000)
        # Bit 7 of a zero byte turned over gives $80. In memory a bit number
        # counts within the byte.
        mem[0x3000]=0x00
        code,_,_=Asm68k().assemble(["BCHG #7,$3000","MOVE.B $3000,D0","AND.L #$FF,D0","STOP #$2700"],0x1000)
        mem[0x1000:0x1000+len(code)]=code
        self.assertEqual(Emu68k(mem).run(0x1000), 0x80)

if __name__ == "__main__":
    unittest.main()
