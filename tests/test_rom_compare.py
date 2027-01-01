"""scripts/rom-compare.py, the hand-off comparison (test S2 of
docs/synthetic-roms.md): a golden snapshot matches itself, and a change to
any interface field is caught.

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE)."""
import importlib.util
import io
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# The name of the script has a dash in it, so a plain import does not work.
spec = importlib.util.spec_from_file_location(
    "rom_compare", os.path.join(ROOT, "scripts", "rom-compare.py"))
rc = importlib.util.module_from_spec(spec)
sys.modules["rom_compare"] = rc
spec.loader.exec_module(rc)
GOLDEN = os.path.join(ROOT, "tests", "rom-golden")


def load(name):
    """Reads one of the stored snapshots."""
    return rc.parse(os.path.join(GOLDEN, name + ".snap"))


def check(g, n):
    """Compares two of them. Gives the result and the report."""
    out = io.StringIO()
    return rc.compare(g, n, out), out.getvalue()


class TestRomCompare(unittest.TestCase):
    def test_every_golden_matches_itself(self):
        for f in sorted(os.listdir(GOLDEN)):
            g = load(f[:-5])
            ok, report = check(g, load(f[:-5]))
            self.assertTrue(ok, f + "\n" + report)

    def test_memory_size_is_caught(self):
        ok, report = check(load("H-2_5-profile"), load("H-2_5-profile-512K"))
        self.assertFalse(ok)
        # These depend on the memory size, and have to match.
        for field in ("$110 prom_screen", "$294 prom_memsize", "$2A8 prom_realsize"):
            self.assertIn("MUST " + field, report)

    def test_registers_vectors_and_bootdev_are_caught(self):
        # Change one thing at a time in a fresh copy.
        g = load("H-2_5-profile")
        for change in ("A2", "vector", "bootdev", "sr"):
            n = load("H-2_5-profile")
            if change == "A2":
                n["regs"]["A2"] = 0x20200
            elif change == "vector":
                # Vector 2, the bus error.
                n["mem"][8:12] = (0x1000).to_bytes(4, "big")
            elif change == "bootdev":
                n["mem"][0x1B3] = 1
            else:
                n["sr"] = 0x2700
            ok, report = check(g, n)
            self.assertFalse(ok, change)

    def test_free_areas_only_noted(self):
        g = load("H-2_5-profile")
        n = load("H-2_5-profile")
        # Places that nothing relies on.
        n["mem"][0x1C0:0x1D0] = bytes(16)
        n["mem"][0x2B0] = 0x55
        ok, report = check(g, n)
        self.assertTrue(ok, report)

    def test_card_call_stack_is_free(self):
        g = load("H-2_5-card-call")
        n = load("H-2_5-card-call")
        # Another stack pointer is only noted here, because the card's code
        # gets its own.
        n["ssp"] = 0xFFBC
        ok, report = check(g, n)
        self.assertTrue(ok, report)
        self.assertIn("NOTE SSP", report)

    def test_card_call_checks_its_own_registers(self):
        g = load("H-2_5-card-call")
        n = load("H-2_5-card-call")
        # But this register is part of the interface.
        n["regs"]["D1"] = 0
        ok, _ = check(g, n)
        self.assertFalse(ok)


if __name__ == "__main__":
    unittest.main()
