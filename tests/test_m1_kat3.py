"""More M1 KATs: addr modes, MOVEM, MOVEQ/cc flags, JMP."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from lisa_emu import Asm68k, Emu68k


def run(code, mem_size=0x10000, start=0x1000):
    """Assembles and runs a program. Gives the emulator, the memory and D0."""
    asm = Asm68k()
    obj, _, _ = asm.assemble(code, start)
    mem = bytearray(mem_size)
    mem[start:start+len(obj)] = obj
    emu = Emu68k(mem)
    d0 = emu.run(start)
    return emu, mem, d0


class TestAddressModes(unittest.TestCase):
    def test_indirect_an(self):
        _, mem, d0 = run([
            "LEA $3000, A0",
            "MOVE.L #$11223344, (A0)",
            "MOVE.L (A0), D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 0x11223344)

    def test_postinc(self):
        # A long moves the address up by 4, after the access.
        _, _, d0 = run([
            "LEA $3000, A0",
            "MOVE.L #$AABBCCDD, (A0)+",
            "MOVE.L A0, D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 0x3004)

    def test_predec(self):
        # Or down by 4, before the access.
        _, _, d0 = run([
            "LEA $3004, A0",
            "MOVE.L #$AABBCCDD, -(A0)",
            "MOVE.L A0, D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 0x3000)

    def test_displacement_an(self):
        # The distance is added for this access only.
        _, mem, d0 = run([
            "LEA $3000, A0",
            "MOVE.L #$01020304, 8(A0)",
            "MOVE.L 8(A0), D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 0x01020304)

    def test_absolute_word_long(self):
        _, mem, d0 = run([
            "MOVE.L #$55AA55AA, $00003000",
            "MOVE.L $00003000, D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 0x55AA55AA)


class TestMoveqAndCC(unittest.TestCase):
    def test_moveq_negative(self):
        # MOVEQ fills the register with the sign.
        _, _, d0 = run(["MOVEQ #-1, D0", "STOP #$2700"])
        self.assertEqual(d0, 0xFFFFFFFF)

    def test_tst_sets_z(self):
        # TST only sets the condition codes.
        _, _, d0 = run([
            "CLR.L D1",
            "TST.L D1",
            "BEQ ISZ",
            "MOVEQ #0, D0",
            "BRA DONE",
            "ISZ:",
            "MOVEQ #1, D0",
            "DONE:",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 1)

    def test_cmp_blt_signed(self):
        # Signed, -1 is less than 1.
        _, _, d0 = run([
            "MOVEQ #-1, D0",
            "CMP.L #1, D0",
            "BLT YES",
            "MOVEQ #0, D0",
            "BRA DONE",
            "YES:",
            "MOVEQ #1, D0",
            "DONE:",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 1)


class TestJmpMovem(unittest.TestCase):
    def test_jmp_indirect(self):
        # The jump goes to the address in A0.
        _, _, d0 = run([
            "LEA TARGET, A0",
            "JMP (A0)",
            "MOVEQ #0, D0",
            "BRA DONE",
            "TARGET:",
            "MOVEQ #9, D0",
            "DONE:",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 9)

    def test_movem_push_pop(self):
        # Two registers are written with one instruction, and read back the
        # same way.
        _, _, d0 = run([
            "MOVE.L #$11111111, D1",
            "MOVE.L #$22222222, D2",
            "LEA $4000, A0",
            "MOVEM.L D1-D2, (A0)",
            "CLR.L D1",
            "CLR.L D2",
            "MOVEM.L (A0), D1-D2",
            "MOVE.L D1, D0",
            "ADD.L D2, D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 0x33333333)


if __name__ == "__main__":
    unittest.main()
