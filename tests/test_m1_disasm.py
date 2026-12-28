"""M1 disassembler round-trip tests.

Assemble -> disassemble -> reassemble -> compare bytes.
"""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from lisa_emu import Asm68k, disassemble_68k


def roundtrip(lines, start=0x1000):
    """Assembles the lines, disassembles the bytes and assembles that text
    again. Gives both sets of bytes, the text, and the bytes of the
    disassembler's rows."""
    asm = Asm68k()
    code, _, _ = asm.assemble(lines, start)
    mem = bytearray(max(0x20000, start + len(code) + 16))
    mem[start:start+len(code)] = code
    rows = disassemble_68k(mem, start, len(lines))
    dis_texts = [text for _, _, text in rows]
    dis_bytes = b"".join(raw for _, raw, _ in rows)
    # reassemble disassembled text
    code2, _, _ = asm.assemble(dis_texts, start)
    return code, dis_bytes, dis_texts, code2


class TestDisasmRoundTrip(unittest.TestCase):
    def assertRoundTrip(self, lines, start=0x1000):
        """Both sets of bytes must be those of the first pass."""
        code, dis_bytes, dis_texts, code2 = roundtrip(lines, start)
        self.assertEqual(code, dis_bytes, f"disasm bytes mismatch: {dis_texts}")
        self.assertEqual(code, code2, f"reasm mismatch: {dis_texts}")

    def test_move_and_alu(self):
        # Moves, and arithmetic with registers and with numbers in the code.
        self.assertRoundTrip([
            "MOVE.L #$12345678,D0",
            "MOVE.W D0,D1",
            "ADD.L D1,D0",
            "SUB.L #3,D0",
            "AND.L #$FF,D0",
            "OR.L D2,D0",
            "NOT.L D0",
            "CLR.L D0",
            "NEG.L D0",
        ])

    def test_control_flow(self):
        # The targets are absolute, so that they do not depend on where the
        # text stands.
        self.assertRoundTrip([
            "BRA $1010",
            "BEQ $1010",
            "BNE $1010",
            "JSR $2000",
            "RTS",
            "NOP",
        ])

    def test_addr_modes(self):
        # One line for each way to address memory.
        self.assertRoundTrip([
            "MOVE.L (A0),D0",
            "MOVE.L (A0)+,D0",
            "MOVE.L -(A0),D0",
            "MOVE.L 8(A0),D0",
            "MOVE.L $3000,D0",
            "LEA $2000,A0",
        ])

    def test_shift_mul_div(self):
        # Shifts by a number, and the instructions that change the size of a
        # value.
        self.assertRoundTrip([
            "LSL.L #4,D0",
            "LSR.L #1,D1",
            "ASR.L #2,D2",
            "ROL.L #1,D3",
            "ROR.L #1,D4",
            "SWAP D0",
            "EXT.W D0",
            "EXT.L D0",
        ])



class TestDisasm24Bit(unittest.TestCase):
    def test_disasm_above_64k(self):
        # The address of a row must keep more than 16 bits.
        asm = Asm68k()
        code, _, _ = asm.assemble(["MOVE.L #1,D0", "RTS"], 0x20000)
        mem = bytearray(0x20010)
        mem[0x20000:0x20000+len(code)] = code
        rows = disassemble_68k(mem, 0x20000, 2)
        self.assertEqual(rows[0][0], 0x20000)
        self.assertIn("MOVE.L", rows[0][2])
        self.assertEqual(rows[1][2], "RTS")


if __name__ == "__main__":
    unittest.main()
