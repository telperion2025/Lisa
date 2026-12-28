"""DIVU, DIVS and their long forms: when the quotient fits, and its sign.

A quotient that does not fit sets V and leaves the register as it is. An
unsigned quotient has the whole range of its size, and a signed one only half
of it on either side of zero.
"""
import unittest

from lisa_emu import Asm68k, Emu68k

START = 0x1000
V, Z, N = 2, 4, 8


def divide(op, dividend, divisor, high=0):
    """Runs one divide instruction with the dividend in D0, the divisor in D1
    and D2 as the high half or the remainder. Gives D0, D2 and the flags N, Z
    and V, as they are before the STOP."""
    obj, _, _ = Asm68k().assemble([
        f"MOVE.L #${dividend & 0xFFFFFFFF:X},D0",
        f"MOVE.L #${divisor & 0xFFFFFFFF:X},D1",
        f"MOVE.L #${high & 0xFFFFFFFF:X},D2",
        # No flags are left over from the MOVEs.
        "MOVE #0,CCR",
        op,
        "STOP #$2700",
    ], START)
    mem = bytearray(0x10000)
    mem[START:START + len(obj)] = obj
    seen = {}

    def note(pc, opcode, cpu):
        seen['state'] = (cpu.d[0], cpu.d[2], cpu.sr & (N | Z | V))

    Emu68k(mem).run(START, trace_cb=note)
    return seen['state']


class TestWordDivide(unittest.TestCase):
    def check(self, op, cases):
        for dividend, divisor, d0, flags in cases:
            with self.subTest(op=op, dividend=hex(dividend), divisor=hex(divisor)):
                got = divide(op, dividend, divisor)
                self.assertEqual((hex(got[0]), got[2]), (hex(d0), flags))

    def test_divu(self):
        self.check("DIVU D1,D0", [
            (32767, 1, 0x00007FFF, 0),
            # Above the signed range, but it fits.
            (32768, 1, 0x00008000, N),
            (40000, 1, 0x00009C40, N),
            (0x0001FFFF, 2, 0x0001FFFF, N),
            (0xFFFEFFFF, 0xFFFF, 0xFFFEFFFF, N),
            # One more does not fit.
            (0x00010000, 1, 0x00010000, V),
        ])

    def test_divs(self):
        self.check("DIVS D1,D0", [
            (42, -6, 0x0000FFF9, N),
            (-42, 6, 0x0000FFF9, N),
            (-42, -6, 0x00000007, 0),
            # Towards zero, and the remainder has the dividend's sign.
            (-7, 2, 0xFFFFFFFD, N),
            (7, -2, 0x0001FFFD, N),
            (-1, 2, 0xFFFF0000, Z),
            # The ends of the range.
            (32767, 1, 0x00007FFF, 0),
            (-32768, 1, 0x00008000, N),
            (32768, 1, 0x00008000, V),
            (-32769, 1, 0xFFFF7FFF, V),
        ])


class TestLongDivide(unittest.TestCase):
    def test_divu_l(self):
        # The 68020's form with a 32-bit dividend and a remainder in D2.
        self.assertEqual(divide("DIVUL.L D1,D2:D0", 0xFFFFFFFF, 1), (0xFFFFFFFF, 0, N))
        self.assertEqual(divide("DIVUL.L D1,D2:D0", 0x80000001, 1), (0x80000001, 0, N))

    def test_divu_l_wide(self):
        # A 64-bit dividend. $1FFFFFFFF / 2 is $FFFFFFFF, remainder 1.
        self.assertEqual(divide("DIVU.L D1,D2:D0", 0xFFFFFFFF, 2, high=1), (0xFFFFFFFF, 1, N))
        # $100000000 does not fit.
        self.assertEqual(divide("DIVU.L D1,D2:D0", 0, 1, high=1), (0, 1, V))

    def test_divs_l(self):
        self.assertEqual(divide("DIVSL.L D1,D2:D0", -7, 2), (0xFFFFFFFD, 0xFFFFFFFF, N))
        # The one signed quotient that does not fit.
        self.assertEqual(divide("DIVSL.L D1,D2:D0", 0x80000000, -1), (0x80000000, 0, V))


if __name__ == '__main__':
    unittest.main()
