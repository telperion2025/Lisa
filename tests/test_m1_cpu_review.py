"""Step 215 review of lisa_emu/core/cpu.py against the 68000 PRM.

A random differential (register-to-register and memory snippets, Python
core vs Musashi) found these, all fixed in the review; each case here is
compared with Musashi as in test_m1_differential_musashi.py.
"""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_m1_differential_musashi as diff  # noqa: E402

# Every case begins with the same values, made to meet edge cases: signs,
# digits that are not decimal, and 0.
SETUP = ["MOVE.L #$1234A5F9,D0", "MOVE.L #$CAFE0347,D1", "MOVE.L #$00000099,D2",
         "MOVE.L #$80000000,D3", "MOVE.L #$0000007F,D4", "LEA $8000,A0",
         "LEA $8010,A1"]


class TestCpuReview(unittest.TestCase):
    # Borrow the function that compares with Musashi, but not the tests of
    # that class.
    _compare = diff.TestMusashiDifferential._compare

    @classmethod
    def setUpClass(cls):
        cls.have = diff.ensure_harness()

    def run_case(self, body):
        """Runs the start values and then the case. Any difference from
        Musashi fails."""
        prog = SETUP + body + ["NOP"]
        self._compare(prog, steps=len(SETUP) + len(body))

    # ABCD/SBCD Dy,Dx wrote the whole register and set Z instead of clearing it.
    def test_abcd_keeps_upper_bytes(self):
        # $04 sets Z alone.
        self.run_case(["MOVE #4,CCR", "ABCD D1,D0"])

    def test_sbcd_keeps_upper_bytes(self):
        # $14 sets X and Z.
        self.run_case(["MOVE #$14,CCR", "SBCD D1,D0"])

    def test_bcd_invalid_digits(self):
        # A to F are not decimal digits, but the processor does something with
        # them all the same.
        self.run_case(["MOVE #0,CCR", "ABCD D0,D1", "SBCD D0,D2", "NBCD D0"])

    def test_abcd_memory(self):
        self.run_case(["MOVE.W D0,(A0)+", "MOVE.W D1,(A1)+", "MOVE #$14,CCR",
                       "ABCD -(A0),-(A1)", "SVS D6", "SEQ D7", "SBCD -(A0),-(A1)",
                       # SVS and SEQ turn a flag into a register, so that it
                       # is compared, too.
                       "MOVE.B (A1),D5"])

    def test_nbcd_z_sticky(self):
        # Z may only be cleared by these instructions and never set.
        self.run_case(["MOVE #4,CCR", "NBCD D3", "SEQ D5", "MOVE #4,CCR", "NBCD D2",
                       "SVS D6", "NBCD D0", "SVS D7"])

    # NEGX set Z on a zero result and had the wrong V.
    def test_negx_flags(self):
        self.run_case(["MOVEQ #0,D5", "MOVE #0,CCR", "NEGX.B D5", "SEQ D6",
                       "MOVE #$10,CCR", "NEGX.B D4", "SVS D7", "MOVE #4,CCR", "NEGX.L D3"])

    # MOVEM.W to registers did not sign-extend; -(An) stored the new An.
    def test_movem_word_sign_extends(self):
        self.run_case(["MOVE.L D1,(A0)", "MOVEM.W (A0),D5/A2"])

    def test_movem_predec_stores_old_an(self):
        self.run_case(["MOVEM.L A0-A1,-(A0)", "MOVE.L (A0),D5", "MOVE.L 4(A0),D6"])

    # CMPM read both operands before stepping and never set V.
    def test_cmpm_same_register(self):
        self.run_case(["MOVE.L #$01807F00,(A0)", "CMPM.B (A0)+,(A0)+", "SVS D5",
                       "CMPM.B (A0)+,(A0)+", "SVS D6"])


if __name__ == "__main__":
    unittest.main()
