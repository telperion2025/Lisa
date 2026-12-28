"""M1 known-answer tests (KATs) for core 68000 instructions.

Assemble with lisa_emu.tools.asm_m68k.Asm68k, execute with Emu68k,
assert registers/memory/flags. This is the M1 test pattern.
"""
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


class TestMoveAndALU(unittest.TestCase):
    def test_move_immediate_to_d0(self):
        emu, mem, d0 = run(["MOVE.L #$12345678, D0", "STOP #$2700"])
        self.assertEqual(d0, 0x12345678)

    def test_add_l(self):
        emu, mem, d0 = run([
            "MOVE.L #1, D0",
            "ADD.L #2, D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 3)

    def test_sub_l(self):
        emu, mem, d0 = run([
            "MOVE.L #10, D0",
            "SUB.L #3, D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 7)

    def test_and_l(self):
        emu, mem, d0 = run([
            # The bits that both numbers have.
            "MOVE.L #$FF00FF00, D0",
            "AND.L #$0F0F0F0F, D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 0x0F000F00)

    def test_or_l(self):
        emu, mem, d0 = run([
            # The bits that either number has.
            "MOVE.L #$F0F00000, D0",
            "OR.L #$00000F0F, D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 0xF0F00F0F)

    def test_not_l(self):
        emu, mem, d0 = run([
            "MOVE.L #0, D0",
            "NOT.L D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 0xFFFFFFFF)

    def test_clr_l(self):
        emu, mem, d0 = run([
            "MOVE.L #$FFFFFFFF, D0",
            "CLR.L D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 0)

    def test_neg_l(self):
        # 0 - 1 has all bits set.
        emu, mem, d0 = run([
            "MOVE.L #1, D0",
            "NEG.L D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 0xFFFFFFFF)


class TestControlFlow(unittest.TestCase):
    def test_bra_taken(self):
        emu, mem, d0 = run([
            # MOVEQ #2 must be jumped over.
            "MOVEQ #1, D0",
            "BRA SKIP",
            "MOVEQ #2, D0",
            "SKIP:",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 1)

    def test_beq_taken(self):
        emu, mem, d0 = run([
            # Equal numbers set Z, so BEQ jumps.
            "MOVEQ #5, D0",
            "CMP.L #5, D0",
            "BEQ YES",
            "MOVEQ #0, D0",
            "BRA DONE",
            "YES:",
            "MOVEQ #1, D0",
            "DONE:",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 1)

    def test_bne_not_taken(self):
        emu, mem, d0 = run([
            # With Z set BNE goes on with the next line.
            "MOVEQ #5, D0",
            "CMP.L #5, D0",
            "BNE YES",
            "MOVEQ #1, D0",
            "BRA DONE",
            "YES:",
            "MOVEQ #0, D0",
            "DONE:",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 1)

    def test_jsr_rts(self):
        # The subroutine comes back to the STOP after the call.
        emu, mem, d0 = run([
            "MOVEQ #0, D0",
            "JSR SUBR",
            "STOP #$2700",
            "SUBR:",
            "MOVEQ #42, D0",
            "RTS",
        ])
        self.assertEqual(d0, 42)


class TestMemory(unittest.TestCase):
    def test_move_to_memory_and_back(self):
        # D0 is cleared in between, so the value must come from memory.
        emu, mem, d0 = run([
            "MOVE.L #$DEADBEEF, D0",
            "MOVE.L D0, $3000",
            "CLR.L D0",
            "MOVE.L $3000, D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 0xDEADBEEF)

    def test_lea_addq(self):
        emu, mem, d0 = run([
            # On an address register the whole 32 bits are counted up.
            "LEA $2000, A0",
            "ADDQ.L #4, A0",
            "MOVE.L A0, D0",
            "STOP #$2700",
        ])
        self.assertEqual(d0, 0x2004)


if __name__ == "__main__":
    unittest.main()
