"""More M1 KATs: RTE/RTR/NOP/RESET/STOP behavior and more."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k

def run(code, start=0x1000):
    """Assembles the lines, runs them and gives D0."""
    asm=Asm68k(); obj,_,_=asm.assemble(code,start)
    mem=bytearray(0x10000); mem[start:start+len(obj)]=obj
    return Emu68k(mem).run(start)

class TestExceptionReturn(unittest.TestCase):
    def test_rte(self):
        mem=bytearray(0x10000)
        # frame at 0x0FF0: SR=0x0000, PC=0x2000
        mem[0x0FF0:0x0FF2]=(0x0000).to_bytes(2,'big')
        mem[0x0FF2:0x0FF6]=(0x00002000).to_bytes(4,'big')
        code,_,_=Asm68k().assemble(["MOVEQ #55,D0","STOP #$2700"],0x2000)
        mem[0x2000:0x2000+len(code)]=code
        # The stack pointer is set to the frame, and RTE goes on where the
        # frame says.
        code2,_,_=Asm68k().assemble(["LEA $0FF0,A7","RTE"],0x1000)
        mem[0x1000:0x1000+len(code2)]=code2
        self.assertEqual(Emu68k(mem).run(0x1000), 55)

    def test_rtr(self):
        mem=bytearray(0x10000)
        # RTR pops CCR (word) then PC (long)
        mem[0x0FF0:0x0FF2]=(0x0004).to_bytes(2,'big') # Z flag set
        mem[0x0FF2:0x0FF6]=(0x00002000).to_bytes(4,'big')
        # handler: if Z set return 1
        code,_,_=Asm68k().assemble(["BEQ YES","MOVEQ #0,D0","BRA DONE","YES:","MOVEQ #1,D0","DONE:","STOP #$2700"],0x2000)
        mem[0x2000:0x2000+len(code)]=code
        code2,_,_=Asm68k().assemble(["LEA $0FF0,A7","RTR"],0x1000)
        mem[0x1000:0x1000+len(code2)]=code2
        self.assertEqual(Emu68k(mem).run(0x1000), 1)

class TestMisc(unittest.TestCase):
    def test_nop(self):
        # NOP does nothing but take time.
        self.assertEqual(run(["NOP","MOVEQ #7,D0","STOP #$2700"]), 7)
    def test_trapv_not_taken(self):
        # V clear => TRAPV does nothing
        self.assertEqual(run(["MOVEQ #1,D0","ADDQ.L #1,D0","TRAPV","STOP #$2700"]), 2)
    def test_move_ccr(self):
        # $04 is the Z bit.
        self.assertEqual(run(["MOVE #$04,CCR","BEQ YES","MOVEQ #0,D0","BRA DONE","YES:","MOVEQ #1,D0","DONE:","STOP #$2700"]), 1)
    def test_swap_roundtrip(self):
        # Swapped twice is as before.
        self.assertEqual(run(["MOVE.L #$AABBCCDD,D0","SWAP D0","SWAP D0","STOP #$2700"]), 0xAABBCCDD)

if __name__ == "__main__":
    unittest.main()
