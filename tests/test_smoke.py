"""Smoke tests for the lisa_emu core and tools.

Assemble a small program with the assembler backend, execute it on the
Emu68k core, and disassemble the same bytes back to mnemonics.  This is
the round trip every known-answer test in the Lisa project will use.
"""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from lisa_emu import Asm68k, Emu68k, disassemble_68k
from lisa_emu.defs import (ext_to_float, float_to_ext, float_to_packed,
                           fp_cond, packed_to_float)

PROGRAM = [
    "MOVE.L #$12345678, D0",
    "ADD.L  #$11111111, D0",
    "MOVE.W D0, $2000",
    "LEA    $2000, A1",
    "ADDQ.L #4, A1",
    "STOP   #$2700",
]

# The disassembler writes long addresses in full, and without spaces after
# commas.
EXPECTED_TEXT = [
    "MOVE.L #$12345678,D0",
    "ADD.L #$11111111,D0",
    "MOVE.W D0,($00002000).L",
    "LEA ($00002000).L,A1",
    "ADDQ.L #4,A1",
    "STOP #$2700",
]


class TestCoreAndTools(unittest.TestCase):
    # The program is needed by all the tests, so it is assembled once.
    @classmethod
    def setUpClass(cls):
        asm = Asm68k()
        cls.code, cls.end, cls.labels = asm.assemble(PROGRAM, 0x1000)
        cls.mem = bytearray(0x10000)
        cls.mem[0x1000:0x1000 + len(cls.code)] = cls.code

    def test_assembler_length(self):
        self.assertEqual(len(self.code), 30)

    def test_execute(self):
        emu = Emu68k(self.mem)
        d0 = emu.run(0x1000)
        # The sum of the two numbers.
        self.assertEqual(d0, 0x23456789)
        # And its lower half in memory.
        self.assertEqual(bytes(self.mem[0x2000:0x2002]),
                         bytes([0x67, 0x89]))

    def test_disassemble_text(self):
        rows = disassemble_68k(self.mem, 0x1000, len(PROGRAM))
        for want, (_, _, got) in zip(EXPECTED_TEXT, rows):
            # Spaces do not matter.
            self.assertEqual(want.replace(" ", ""), got.replace(" ", ""))

    def test_disassemble_bytes_match_code(self):
        rows = disassemble_68k(self.mem, 0x1000, len(PROGRAM))
        self.assertEqual(b"".join(r[1] for r in rows), self.code)

    def test_lea_any_address_register(self):
        # regression: the decoder used to mask LEA with 0xFFC0, which
        # only matched "LEA ...,A0"; A1-A7 fell through to ".word".
        asm = Asm68k()
        for reg in range(8):
            code, _, _ = asm.assemble(["LEA $2000, A%d" % reg], 0)
            mem = bytearray(0x10000)
            mem[:len(code)] = code
            (addr, raw, text), = disassemble_68k(mem, 0, 1)
            self.assertIn("LEA", text, msg=code.hex())
            self.assertIn("A%d" % reg, text, msg=text)

    def test_fp_helpers(self):
        # These values can be stored without rounding.
        for v in (0.0, 1.5, -2.25, 1e30):
            raw = int.from_bytes(float_to_ext(v), "big")
            self.assertEqual(ext_to_float(raw), v)
        # packed-decimal default k=0 rounds to integer by design
        for v in (0.0, 2.0, -3.0):
            pk = int.from_bytes(float_to_packed(v), "big")
            self.assertEqual(packed_to_float(pk), v)
        # Condition 1 is equal and 2 is greater. Flag 4 is zero and 1 is not a
        # number.
        self.assertTrue(fp_cond(0x01, 0x04))    # EQ with Z set
        self.assertFalse(fp_cond(0x02, 0x01))   # OGT with NaN

    def test_asm68k_statics_delegate(self):
        self.assertEqual(Asm68k._ext_to_float(
            int.from_bytes(Asm68k._float_to_ext(3.75), "big")), 3.75)


if __name__ == "__main__":
    unittest.main()
