"""More M1 KATs: ROR/ROL byte, EXT, MOVE SR/CCR, LINK/UNLK nested."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k

def run(code, start=0x1000):
    asm=Asm68k(); obj,_,_=asm.assemble(code,start)
    mem=bytearray(0x10000); mem[start:start+len(obj)]=obj
    return Emu68k(mem).run(start)

class TestMore(unittest.TestCase):
    def test_ror_b(self):
        self.assertEqual(run(["MOVE.B #$81,D0","ROR.B #1,D0","AND.L #$FF,D0","STOP #$2700"]), 0xC0)
    def test_rol_b(self):
        self.assertEqual(run(["MOVE.B #$81,D0","ROL.B #1,D0","AND.L #$FF,D0","STOP #$2700"]), 0x03)
    def test_extb_is_extw(self):
        # EXT.W sign extends byte to word
        self.assertEqual(run(["MOVE.L #$00000080,D0","EXT.W D0","AND.L #$FFFF,D0","STOP #$2700"]), 0xFF80)
    def test_move_from_sr(self):
        # MOVE SR,D0 (supervisor)
        self.assertEqual(run(["MOVE SR,D0","AND.L #$2000,D0","STOP #$2700"]), 0x2000)
    def test_link_unlk_chain(self):
        self.assertEqual(run([
            "LEA $3000,A6","LEA $4000,A7",
            "LINK A6,#-4","MOVE.L #$11,-4(A6)",
            "LINK A6,#-4","MOVE.L #$22,-4(A6)",
            "MOVE.L -4(A6),D0",
            "UNLK A6","UNLK A6","STOP #$2700",
        ]), 0x22)

if __name__ == "__main__":
    unittest.main()
