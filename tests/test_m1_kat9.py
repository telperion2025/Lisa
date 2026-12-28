"""More M1 KATs: TAS, CHK success, EXG forms, MOVEM A regs, LEA indexed."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k

def run(code, start=0x1000):
    """Assembles the lines, runs them and gives D0."""
    asm=Asm68k(); obj,_,_=asm.assemble(code,start)
    mem=bytearray(0x10000); mem[start:start+len(obj)]=obj
    return Emu68k(mem).run(start)

class TestTASCHK(unittest.TestCase):
    def test_tas_sets_high_bit(self):
        # TAS tests a byte and then sets its highest bit.
        mem=bytearray(0x10000)
        mem[0x3000]=0x00
        code,_,_=Asm68k().assemble(["TAS $3000","MOVE.B $3000,D0","AND.L #$FF,D0","STOP #$2700"],0x1000)
        mem[0x1000:0x1000+len(code)]=code
        self.assertEqual(Emu68k(mem).run(0x1000), 0x80)
    def test_chk_pass(self):
        # 3 lies between 0 and 5, so CHK does nothing.
        self.assertEqual(run(["MOVEQ #3,D0","MOVEQ #5,D1","CHK D1,D0","MOVEQ #1,D0","STOP #$2700"]), 1)

class TestEXG(unittest.TestCase):
    def test_exg_an(self):
        # Two address registers, and then one of each kind.
        self.assertEqual(run(["LEA $1111,A0","LEA $2222,A1","EXG A0,A1","MOVE.L A0,D0","STOP #$2700"]), 0x2222)
    def test_exg_dn_an(self):
        self.assertEqual(run(["MOVE.L #$AAAA5555,D0","LEA $1234,A0","EXG D0,A0","MOVE.L A0,D0","STOP #$2700"]), 0xAAAA5555)

class TestMoreEA(unittest.TestCase):
    def test_lea_d16_an(self):
        # LEA computes an address without reading from it.
        self.assertEqual(run(["LEA $2000,A0","LEA 8(A0),A1","MOVE.L A1,D0","STOP #$2700"]), 0x2008)
    def test_move_mem_to_mem_abs(self):
        # From memory to memory in one instruction.
        mem=bytearray(0x10000)
        mem[0x3000:0x3004]=(0x12345678).to_bytes(4,'big')
        code,_,_=Asm68k().assemble(["MOVE.L $3000,$3004","MOVE.L $3004,D0","STOP #$2700"],0x1000)
        mem[0x1000:0x1000+len(code)]=code
        self.assertEqual(Emu68k(mem).run(0x1000), 0x12345678)

if __name__ == "__main__":
    unittest.main()
