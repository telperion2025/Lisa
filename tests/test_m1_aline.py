import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k

class TestALineFLine(unittest.TestCase):
    def test_a_line_traps_vector_10(self):
        mem=bytearray(0x10000)
        # The address of the handler belongs into vector 10, at $28.
        mem[10*4:10*4+4]=(0x2000).to_bytes(4,'big')
        # An opcode that begins with $A is not an instruction.
        mem[0x1000]=0xA5; mem[0x1001]=0x5A
        # The handler puts 99 into D0, which shows that it was reached.
        code,_,_=Asm68k().assemble(["MOVEQ #99,D0","STOP #$2700"],0x2000)
        mem[0x2000:0x2000+len(code)]=code
        self.assertEqual(Emu68k(mem).run(0x1000), 99)

if __name__ == '__main__':
    unittest.main()
