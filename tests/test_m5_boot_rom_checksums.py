"""M5: the boot ROM dumps against the ROM's own checksum.

Every boot ROM checks itself at power-on (RM248, and in ROM D at $FE0194):
the words from $FE0000 are added and rotated left one bit, each in turn,
and the last word is added without the rotate; the sum must be 0. Dumps
B, F and H pass. The C and D dumps in images/roms/lisa do not, so they
are bad dumps (MAME lists Lisa boot ROMs C and D as NO_DUMP), and step 782
"ROM variant 4 loads" stays open until a good C or D dump turns up.
"""
import sys
import unittest
from pathlib import Path

ROMS = Path(__file__).resolve().parents[1] / "images" / "roms" / "lisa"


def rom(rev):
    pre = "lisa1" if rev in "BCD" else "lisa2"
    hi = (ROMS / f"{pre}_boot_hi_{rev}.bin").read_bytes()
    lo = (ROMS / f"{pre}_boot_lo_{rev}.bin").read_bytes()
    return bytes(b for pair in zip(hi, lo) for b in pair)


def rom_sum(data):
    s = 0
    for i in range(0, len(data) - 2, 2):
        s = (s + (data[i] << 8 | data[i + 1])) & 0xFFFF
        s = ((s << 1) | (s >> 15)) & 0xFFFF
    return (s + (data[-2] << 8 | data[-1])) & 0xFFFF


class TestBootRomChecksums(unittest.TestCase):
    def test_good_dumps_sum_to_zero(self):
        for rev in "BFH":
            with self.subTest(rev=rev):
                self.assertEqual(rom_sum(rom(rev)), 0)

    def test_c_and_d_dumps_are_bad(self):
        self.assertEqual(rom_sum(rom("C")), 0x564E)
        self.assertEqual(rom_sum(rom("D")), 0xF3C7)


if __name__ == "__main__":
    unittest.main()
