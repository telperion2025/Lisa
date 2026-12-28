"""M1 steps 248/249/384: the whole KAT suite run through the Lisa MMU.

Every CPU known-answer test module is run three ways, each with its own
assertions unchanged:

- flat: as written, the CPU on a plain bytearray (the baseline);
- identity: every access translated by a LisaMMU (setup off) whose 128
  segments map logical = physical in all four contexts (step 248);
- scrambled: the segments the test's memory covers land at shuffled,
  512-byte-aligned origins in a 2 MB physical RAM filled with a poison
  byte, every other segment is invalid (step 249).

In the scrambled run the test's own bytearray is the logical view: it is
copied into the physical windows before each ``run`` and read back from
them afterwards, so each test's memory assertions check the bytes where
the MMU put them. After every run the physical RAM outside the windows
must still be all poison: no access went anywhere the map did not send it.
"""
import importlib
import random
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
sys.path.insert(0, str(Path(__file__).resolve().parent))

from lisa_emu import Emu68k, LisaMMU

# The CPU KAT modules: each builds its own Emu68k over a flat bytearray.
KAT_MODULES = sorted(
    [p.stem for p in Path(__file__).parent.glob("test_m1_kat*.py")
     if p.stem != "test_m1_kat_through_mmu"]
    + ["test_m1_cpu", "test_m1_exceptions", "test_m1_aline",
       "test_m1_addq_an", "test_m1_addq_subq",
       "test_m1_a7_byte_predec_postinc", "test_m2_cpu_fixes"])

SEG = 0x20000          # 128 KB segment
PHYS_SIZE = 0x200000   # 2 MB: the Lisa's physical RAM bus
POISON = 0xA5
RW = 0x0700            # SLIM: read/write memory, full length
INVALID = 0x0C00


class FlatEmu(Emu68k):
    """The baseline: plain Emu68k, recording memory after each run."""

    runs = 0
    finals: list = []

    def run(self, *args, **kw):
        # Counted, so that the test can tell that this class was really used.
        type(self).runs += 1
        try:
            return super().run(*args, **kw)
        finally:
            # A copy of the memory, even when the run ended with an error.
            type(self).finals.append(bytes(self.mem))


def identity_mmu() -> LisaMMU:
    # All 128 segments, each to its own address, in all four contexts.
    mmu = LisaMMU(setup=False, context=0)
    for ctx in range(4):
        for seg in range(128):
            mmu.set_regs(ctx, seg, (seg * SEG) >> 9, RW)
    return mmu


class IdentityEmu(Emu68k):
    """Emu68k with every access through an identity-mapped LisaMMU."""

    runs = 0

    def __init__(self, mem, *args, lisa_mmu=None, **kw):
        # A test that brings its own MMU keeps it.
        super().__init__(mem, *args, lisa_mmu=lisa_mmu or identity_mmu(),
                         **kw)

    def run(self, *args, **kw):
        type(self).runs += 1
        return super().run(*args, **kw)


class ScrambledEmu(Emu68k):
    """Emu68k whose logical memory lives at shuffled physical origins."""

    runs = 0
    finals: list = []
    rng = random.Random(0x11CA)  # fixed start value: the same places in every run

    def __init__(self, mem, *args, lisa_mmu=None, **kw):
        self.logical = mem
        # How many segments the memory takes, rounded up.
        nseg = max(1, -(-len(mem) // SEG))
        # Distinct, non-overlapping windows: pick nseg of the 2 MB's
        # eight 256 KB slots in random order, then start each window a
        # random number of 512-byte pages into its slot.
        slots = self.rng.sample(range(PHYS_SIZE // (2 * SEG)), nseg)
        self.windows = []
        mmu = LisaMMU(setup=False, context=0)
        for ctx in range(4):
            for seg in range(128):
                mmu.set_regs(ctx, seg, 0, INVALID)
        for seg, slot in enumerate(slots):
            base = slot * 2 * SEG + self.rng.randrange(1, SEG >> 9) * 512
            # A segment that stayed at its place would test nothing.
            assert base != seg * SEG
            self.windows.append(base)
            for ctx in range(4):
                mmu.set_regs(ctx, seg, base >> 9, RW)
        self.phys = bytearray([POISON]) * PHYS_SIZE
        super().__init__(self.phys, *args, lisa_mmu=mmu, **kw)

    def _spans(self):
        # The parts of the memory: where each begins in the test's view, where
        # it really lies, and how long it is.
        for seg, base in enumerate(self.windows):
            lo = seg * SEG
            n = min(SEG, len(self.logical) - lo)
            yield lo, base, n

    def run(self, *args, **kw):
        type(self).runs += 1
        for lo, base, n in self._spans():
            # Put the test's memory at its real places.
            self.phys[base:base + n] = self.logical[lo:lo + n]
        try:
            return super().run(*args, **kw)
        finally:
            # Read it back, and paint over these places in a copy. Then only
            # poison may be left.
            inside = bytearray(self.phys)
            for lo, base, n in self._spans():
                self.logical[lo:lo + n] = self.phys[base:base + n]
                inside[base:base + n] = bytes([POISON]) * n
            type(self).finals.append(bytes(self.logical))
            stray = inside.count(POISON) != PHYS_SIZE
            if stray:
                bad = next(i for i, b in enumerate(inside) if b != POISON)
                raise AssertionError(
                    "write outside the mapped windows at physical $%06X"
                    % bad)


def run_suite(emu_class):
    """Run every KAT module with Emu68k replaced; return the result."""
    suite = unittest.TestSuite()
    patched = []
    # Put the other class in place of Emu68k in every test module.
    for name in KAT_MODULES:
        mod = importlib.import_module(name)
        if hasattr(mod, "Emu68k"):
            patched.append((mod, mod.Emu68k))
            mod.Emu68k = emu_class
        suite.addTests(unittest.defaultTestLoader.loadTestsFromModule(mod))
    try:
        result = unittest.TestResult()
        suite.run(result)
    finally:
        # And the right one back, whatever happened.
        for mod, orig in patched:
            mod.Emu68k = orig
    return suite.countTestCases(), result


def describe(result):
    # One line about each failed test.
    lines = []
    for test, tb in result.failures + result.errors:
        lines.append("%s\n%s" % (test.id(), tb.strip().splitlines()[-1]))
    return "\n".join(lines)


class TestKATSuiteThroughMMU(unittest.TestCase):
    def check(self, emu_class):
        emu_class.runs = 0
        count, result = run_suite(emu_class)
        # If the tests were not found, this would pass without having tested
        # anything.
        self.assertGreaterEqual(count, 130)
        self.assertGreater(emu_class.runs, 100,
                           "too few CPU runs went through the MMU")
        self.assertTrue(result.wasSuccessful(), describe(result))
        return count

    def test_flat_baseline(self):
        self.check(FlatEmu)

    def test_identity_maps(self):
        self.check(IdentityEmu)

    def test_scrambled_maps(self):
        self.check(ScrambledEmu)

    def test_scrambled_memory_matches_flat(self):
        # Byte for byte, every run's memory read back through the
        # scrambled windows equals the same run on flat memory.
        FlatEmu.finals, ScrambledEmu.finals = [], []
        run_suite(FlatEmu)
        run_suite(ScrambledEmu)
        self.assertEqual(len(FlatEmu.finals), len(ScrambledEmu.finals))
        for i, (flat, mapped) in enumerate(
                zip(FlatEmu.finals, ScrambledEmu.finals)):
            self.assertEqual(flat, mapped, "run %d differs" % i)

    def test_scrambled_windows_really_move(self):
        emu = ScrambledEmu(bytearray(0x10000))
        # No window begins on a segment's boundary, and with three segments
        # each has a slot of its own.
        self.assertTrue(all(base % SEG for base in emu.windows))
        emu = ScrambledEmu(bytearray(3 * SEG))
        self.assertEqual(len(set(b // (2 * SEG) for b in emu.windows)), 3)


if __name__ == "__main__":
    unittest.main()
