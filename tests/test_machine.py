"""Tests for the per-model machine configuration (Lisa 1 and Lisa 2).

Per docs/design-spec.md section 3, both the Lisa 1 and the Lisa 2 /
Macintosh XL are in scope; these tests pin the differences between the
models so no later change accidentally collapses them.
"""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from lisa_emu.core.cpu import Emu68k
from lisa_emu.machine import (
    LISA_MODELS,
    CPU_HZ,
    RAM_MAX_BYTES,
    RAM_MIN_BYTES,
    Machine,
    get_model,
)


class TestModels(unittest.TestCase):
    def test_both_model_families_exist(self):
        # Lisa 1 (Twiggy) and Lisa 2 family (Sony) must both be present
        self.assertIn("lisa1", LISA_MODELS)
        self.assertIn("lisa2", LISA_MODELS)
        self.assertIn("lisa2/10", LISA_MODELS)
        self.assertIn("macxl", LISA_MODELS)

    def test_lisa1_has_two_twiggy_drives(self):
        m = get_model("lisa1")
        self.assertEqual(m.floppy.kind, "twiggy")
        self.assertEqual(m.floppy.count, 2)
        self.assertEqual(m.hard_disk.kind, "profile")
        self.assertFalse(m.hard_disk.internal)

    def test_lisa2_has_one_sony_drive(self):
        m = get_model("lisa2")
        self.assertEqual(m.floppy.kind, "sony")
        self.assertEqual(m.floppy.count, 1)
        self.assertEqual(m.hard_disk.kind, "profile")
        self.assertFalse(m.hard_disk.internal)

    def test_lisa2_10_has_internal_widget(self):
        m = get_model("lisa2/10")
        self.assertEqual(m.hard_disk.kind, "widget")
        self.assertTrue(m.hard_disk.internal)

    def test_aliases_resolve(self):
        self.assertEqual(get_model("lisa-1").name, "lisa1")
        self.assertEqual(get_model("mac-xl").name, "macxl")
        with self.assertRaises(KeyError):
            get_model("lisa3")

    def test_models_differ_in_floppy_kind(self):
        kinds = {LISA_MODELS[k].floppy.kind for k in ("lisa1", "lisa2")}
        self.assertEqual(kinds, {"twiggy", "sony"})


class TestMachine(unittest.TestCase):
    def test_defaults_and_cpu(self):
        for name in ("lisa1", "lisa2", "lisa2/10", "macxl"):
            m = Machine(name)
            self.assertIsInstance(m.cpu, Emu68k)
            self.assertEqual(m.cpu_hz, CPU_HZ)
            self.assertGreaterEqual(m.ram_bytes, RAM_MIN_BYTES)
            self.assertLessEqual(m.ram_bytes, RAM_MAX_BYTES)

    def test_ram_validation(self):
        with self.assertRaises(ValueError):
            Machine("lisa2", ram_bytes=256 * 1024)   # below minimum
        with self.assertRaises(ValueError):
            Machine("lisa2", ram_bytes=4 * 1024 * 1024)   # above maximum
        m = Machine("lisa2", ram_bytes=2 * 1024 * 1024)
        self.assertEqual(m.ram_bytes, 2 * 1024 * 1024)

    def test_cpu_executes_on_machine_bus(self):
        from lisa_emu import Asm68k
        asm = Asm68k()
        code, _, _ = asm.assemble(
            ["MOVE.L #$DEADBEEF, D0", "STOP #$2700"], 0x1000)
        m = Machine("lisa2")
        m.bus[0x1000:0x1000 + len(code)] = code
        # On a machine STOP waits for an interrupt (none is enabled at
        # SR $2700), so the run ends at the step limit with the CPU stopped.
        from lisa_emu.defs import AsmError
        with self.assertRaises(AsmError):
            m.cpu.run(0x1000, max_steps=50)
        self.assertEqual(m.cpu.d[0], 0xDEADBEEF)
        self.assertEqual(m.cpu.pc, 0x1006)


if __name__ == "__main__":
    unittest.main()
