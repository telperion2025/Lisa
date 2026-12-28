import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Asm68k, Emu68k

def run(prog, start=0x1000):
    """Assembles the lines, runs them and gives D0."""
    asm = Asm68k(); obj,_,_ = asm.assemble(prog, start)
    mem = bytearray(0x10000); mem[start:start+len(obj)] = obj
    return Emu68k(mem).run(start)

class TestBccDisplacement(unittest.TestCase):
    def test_bne_w_taken_target(self):
        # BNE.W should branch relative to extension word (pc+2), not pc+4.
        # If off by +2, this lands on MOVEQ #2 instead of MOVEQ #1.
        self.assertEqual(run([
            "MOVEQ #0,D0",
            # D0 is 0, so BNE does not jump, and goes on after its extension
            # word.
            "TST.L D0",
            "BNE.W SKIP",
            "MOVEQ #1,D0",
            "BRA.W DONE",
            "SKIP:",
            "MOVEQ #2,D0",
            "DONE:",
            "STOP #$2700",
        ]), 1)

    def test_dbf_loop_count(self):
        # One round more than the counter.
        self.assertEqual(run([
            "MOVEQ #0,D0","MOVEQ #9,D1",
            "LOOP:","ADDQ.L #1,D0","DBF D1,LOOP","STOP #$2700",
        ]), 10)

class TestBitOpsDynamic(unittest.TestCase):
    def test_btst_dn_indirect(self):
        # bit 6 of 0x40 is set => Z=0 => SNE sets D0.b to 0xFF
        self.assertEqual(run([
            "MOVEQ #6,D4","LEA $2000,A1","MOVE.B #$40,$2000","BTST D4,(A1)","SNE D0","STOP #$2700",
        ]), 0x000000FF)

    def test_bset_dn_indirect(self):
        # The bit number comes from D2, and the byte is in memory.
        self.assertEqual(run([
            "MOVEQ #3,D2","LEA $2000,A1","CLR.B $2000","BSET D2,(A1)","MOVEQ #0,D0","MOVE.B $2000,D0","STOP #$2700",
        ]), 0x00000008)

if __name__ == '__main__':
    unittest.main()
