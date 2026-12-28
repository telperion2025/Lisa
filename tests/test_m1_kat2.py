"""More M1 KATs: shifts, DBcc, MUL/DIV, bit ops, CMP/flag basics."""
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


class TestShiftRotate(unittest.TestCase):
    def test_lsl_l(self):
        # Shift 4 places to the left: times 16.
        _, _, d0 = run(["MOVE.L #1, D0", "LSL.L #4, D0", "STOP #$2700"])
        self.assertEqual(d0, 16)

    def test_lsr_l(self):
        _, _, d0 = run(["MOVE.L #$80, D0", "LSR.L #4, D0", "STOP #$2700"])
        self.assertEqual(d0, 8)

    def test_asr_l_negative(self):
        # The sign bit is copied into the places that become free.
        _, _, d0 = run(["MOVE.L #$80000000, D0", "ASR.L #4, D0", "STOP #$2700"])
        self.assertEqual(d0, 0xF8000000)

    def test_rol_l(self):
        # Rotated: the bit that falls out comes in at the other end.
        _, _, d0 = run(["MOVE.L #$80000001, D0", "ROL.L #1, D0", "STOP #$2700"])
        self.assertEqual(d0, 0x00000003)

    def test_ror_l(self):
        _, _, d0 = run(["MOVE.L #$80000001, D0", "ROR.L #1, D0", "STOP #$2700"])
        self.assertEqual(d0, 0xC0000000)


class TestMulDiv(unittest.TestCase):
    def test_mulu(self):
        _, _, d0 = run(["MOVE.L #7, D0", "MULU #6, D0", "STOP #$2700"])
        self.assertEqual(d0, 42)

    def test_muls(self):
        # Signed: -3 times 6.
        _, _, d0 = run([
            "MOVEQ #-3, D0",
            "MULS #6, D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, (-18) & 0xFFFFFFFF)

    def test_divu(self):
        _, _, d0 = run(["MOVE.L #42, D0", "DIVU #6, D0", "STOP #$2700"])
        # quotient in low word, remainder in high word
        self.assertEqual(d0 & 0xFFFF, 7)
        self.assertEqual((d0 >> 16) & 0xFFFF, 0)

    def test_divs(self):
        # 42 divided by -6 is -7. The divisor is written as an unsigned word.
        _, _, d0 = run([
            "MOVE.L #42, D0",
            "DIVS #$FFFA, D0",  # -6
            "STOP #$2700",
        ])
        self.assertEqual(d0 & 0xFFFF, (-7) & 0xFFFF)


class TestBitOps(unittest.TestCase):
    def test_btst_set(self):
        # BTST bit 3 of 0b1000 -> Z should be clear; we observe by BNE
        _, _, d0 = run([
            "MOVEQ #8, D1",
            "BTST #3, D1",
            "BNE BITSET",
            "MOVEQ #0, D0",
            "BRA DONE",
            "BITSET:",
            "MOVEQ #1, D0",
            "DONE:",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 1)

    def test_bset(self):
        # On a register BSET takes bit numbers up to 31.
        _, _, d0 = run([
            "MOVEQ #0, D0",
            "BSET #5, D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 0x20)

    def test_bclr(self):
        # Only the lowest bit is cleared.
        _, _, d0 = run([
            "MOVEQ #-1, D0",
            "BCLR #0, D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 0xFFFFFFFE)


class TestDBcc(unittest.TestCase):
    def test_dbf_loops(self):
        _, _, d0 = run([
            "MOVEQ #0, D0",
            "MOVEQ #4, D1",
            "LOOP:",
            "ADDQ.L #1, D0",
            "DBF D1, LOOP",
            "STOP #$2700",
        ])
        # DBF runs until D1 goes -1: 5 iterations
        self.assertEqual(d0, 5)


class TestSwapExt(unittest.TestCase):
    def test_swap(self):
        # The two halves change places.
        _, _, d0 = run(["MOVE.L #$12345678, D0", "SWAP D0", "STOP #$2700"])
        self.assertEqual(d0, 0x56781234)

    def test_ext_w(self):
        _, _, d0 = run(["MOVE.L #$000000FF, D0", "EXT.W D0", "STOP #$2700"])
        self.assertEqual(d0, 0x0000FFFF)  # EXT.W keeps the high word

    def test_ext_l(self):
        # Here bit 15 is the sign, and it fills the upper half.
        _, _, d0 = run(["MOVE.L #$00008000, D0", "EXT.L D0", "STOP #$2700"])
        self.assertEqual(d0, 0xFFFF8000)


if __name__ == "__main__":
    unittest.main()
