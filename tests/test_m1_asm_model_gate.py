"""M1 step 206: assembler model gating.

``Asm68k()`` with no model accepts the whole 68000 family (the KAT files
rely on that).  A named model is strict: ``Asm68k("68000")`` rejects
every 68010+ opcode and addressing form, and each later model accepts
exactly what it adds.  Gated programs still assemble with the model that
introduced them, so the gate is not just rejecting everything.
"""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from lisa_emu import Asm68k, AsmError

# (source line, first model that runs it)
NEWER = [
    ("MOVEC VBR,D0", "68010"),
    ("MOVEC D0,VBR", "68010"),
    ("MOVES.L (A0),D0", "68010"),
    ("RTD #4", "68010"),
    ("BKPT #1", "68010"),
    ("MOVE CCR,D0", "68010"),
    ("EXTB.L D0", "68020"),
    ("MULU.L D1,D0", "68020"),
    ("MULS.L D1,D2:D0", "68020"),
    ("DIVU.L D1,D0", "68020"),
    ("DIVSL.L D1,D2:D0", "68020"),
    ("CHK2.L (A0),D0", "68020"),
    ("CMP2.W (A0),D0", "68020"),
    ("CAS.L D0,D1,(A0)", "68020"),
    ("PACK D0,D1,#0", "68020"),
    ("UNPK D0,D1,#0", "68020"),
    ("TRAPEQ", "68020"),
    ("BFEXTU D0{0:8},D1", "68020"),
    ("LINK.L A6,#-8", "68020"),
    ("CHK.L D1,D0", "68020"),
    ("BRA.L L", "68020"),
    ("BSR.L L", "68020"),
    ("MOVE.L ([4,A0,D1.L*4]),D0", "68020"),
    ("MOVE.L ([4,A0],D1.L,8),D0", "68020"),
    ("FADD.X FP1,FP0", "68020"),
    ("FMOVEM.X FP0-FP7,-(A7)", "68020"),
    ("PMOVE TC,(A0)", "68030"),
    ("PFLUSHA", "68030"),
    ("MOVE16 (A0)+,(A1)+", "68040"),
    ("CINVA DC", "68040"),
    ("CPUSHA BC", "68040"),
    ("LPSTOP #$2700", "68060"),
]

# What a 68000 runs, the Lisa's whole instruction set: must assemble on
# every model, strict or not.
PLAIN_68000 = [
    "MOVE.L #$12345678,D0", "MOVE SR,D0", "MOVE D0,SR", "MOVE D0,CCR",
    "MOVE A0,USP", "MOVE USP,A1", "MULU D1,D0", "DIVS (A0),D0",
    "LINK A6,#-8", "CHK D1,D0", "BRA.W L", "BSR L",
    "MOVE.L 4(A0,D1.L),D0", "MOVE.L 4(PC,D1.W),D0", "MOVEP.W D0,0(A0)",
    "TAS (A0)", "ABCD D0,D1", "RTR", "RTE", "TRAPV", "STOP #$2700",
    "MOVEM.L D0-D7/A0-A6,-(A7)", "EXT.L D0", "LEA $FE0000,A0",
]

# All models by name, and how much each can do. A 68008 is a 68000 with a
# narrow bus.
MODELS = ["68000", "68008", "68010", "68020", "68030", "68040", "68060"]
LEVEL = {m: i for i, m in enumerate(
    ["68000", "68010", "68020", "68030", "68040", "68060"])}
LEVEL["68008"] = 0


def assemble(line, model):
    """Assembles one line. L is a label for the branches to go to."""
    asm = Asm68k() if model is None else Asm68k(model)
    obj, _, _ = asm.assemble([line, "L:", "NOP"], 0x1000)
    return obj


class TestModelGate(unittest.TestCase):
    def test_68000_rejects_every_newer_form(self):
        for line, _ in NEWER:
            # Neither may take a newer instruction.
            for model in ("68000", "68008"):
                with self.subTest(line=line, model=model):
                    with self.assertRaises(AsmError):
                        assemble(line, model)

    def test_each_model_accepts_what_it_adds(self):
        for line, first in NEWER:
            for model in MODELS:
                with self.subTest(line=line, model=model):
                    # From the first model on that has it, a line must be
                    # accepted, and refused before.
                    if LEVEL[model] >= LEVEL[first]:
                        assemble(line, model)
                    else:
                        with self.assertRaises(AsmError):
                            assemble(line, model)

    def test_default_is_whole_family(self):
        # Without a name everything is allowed.
        for line, _ in NEWER:
            with self.subTest(line=line):
                self.assertTrue(assemble(line, None))

    def test_68000_program_assembles_on_every_model(self):
        for line in PLAIN_68000:
            # The bytes must be the same for each model.
            ref = assemble(line, None)
            for model in MODELS:
                with self.subTest(line=line, model=model):
                    self.assertEqual(assemble(line, model), ref)

    def test_message_names_the_cpu(self):
        # The message says from which processor on the line works.
        with self.assertRaisesRegex(AsmError, "68010"):
            assemble("MOVEC VBR,D0", "68000")
        with self.assertRaisesRegex(AsmError, "68020"):
            assemble("MOVE.L ([4,A0],D1.L*8),D0", "68010")


if __name__ == "__main__":
    unittest.main()
