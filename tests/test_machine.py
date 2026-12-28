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
        # The short names lead to the same machine, and an unknown name is an
        # error.
        self.assertEqual(get_model("lisa-1").name, "lisa1")
        self.assertEqual(get_model("mac-xl").name, "macxl")
        with self.assertRaises(KeyError):
            get_model("lisa3")

    def test_models_differ_in_floppy_kind(self):
        kinds = {LISA_MODELS[k].floppy.kind for k in ("lisa1", "lisa2")}
        self.assertEqual(kinds, {"twiggy", "sony"})


class TestModelsAgainstLisaFAQ(unittest.TestCase):
    """Each model's configuration as the Lisa FAQ (lisafaq.sunder.net,
    sections 3.3.1, 3.3.2, 3.8.2, 3.14.5, 3.15.2) gives it; roadmap steps
    700 (Lisa 1), 833 (Lisa 2/5), 584/837 (Lisa 2/10) and 792 (Mac XL)."""

    def test_lisa1(self):
        # 3.3.2: two 860KB Twiggies; 3.8.2/3.14.5: I/O ROM 40
        m = get_model("lisa1")
        self.assertEqual((m.floppy.kind, m.floppy.count), ("twiggy", 2))
        # The number of the I/O ROM tells the software which board this is.
        self.assertEqual(m.io_rom_id, 0x40)
        self.assertFalse(m.io_rom_id & 0x80)      # positive id: a Lisa 1 board
        self.assertFalse(m.fast_vias)

    def test_lisa2_5(self):
        # 3.3.1/3.3.2: one 400K Sony, external parallel port, 5 MB ProFile
        # (the "2/5"); 3.14.5: I/O ROM A8, boot ROM H
        m = get_model("lisa2/5")
        self.assertEqual(m.name, "lisa2")
        self.assertEqual((m.floppy.kind, m.floppy.count), ("sony", 1))
        self.assertEqual(m.floppy.capacity_bytes, 400 * 1024)
        self.assertEqual((m.hard_disk.kind, m.hard_disk.internal), ("profile", False))
        self.assertEqual(m.hard_disk.capacity_bytes, 5 * 1024 * 1024)
        self.assertEqual((m.boot_rom, m.io_rom_id), ("H", 0xA8))
        self.assertTrue(m.io_rom_id & 0x20)       # RM248.S SLOTMR: slow timers
        self.assertFalse(m.fast_vias)

    def test_lisa2_10(self):
        # 3.3.1/3.3.2: internal 10 MB Widget, the parallel port routed inside;
        # 3.14.5: I/O ROM 88, VIAs clocked at a higher rate
        m = get_model("lisa2/10")
        self.assertEqual((m.floppy.kind, m.floppy.count), ("sony", 1))
        self.assertEqual((m.hard_disk.kind, m.hard_disk.internal), ("widget", True))
        self.assertEqual(m.hard_disk.capacity_bytes, 10 * 1024 * 1024)
        self.assertEqual((m.boot_rom, m.io_rom_id), ("H", 0x88))
        self.assertFalse(m.io_rom_id & 0x60)      # SETTYPE: neither timer bit, type 3
        self.assertTrue(m.fast_vias)

    def test_macxl(self):
        # 3.3.1: same as the 2/10, with the screen kit: 608x432, ROM 3A
        m, ten = get_model("macxl"), get_model("lisa2/10")
        self.assertEqual(m.floppy, ten.floppy)
        self.assertEqual(m.hard_disk, ten.hard_disk)
        self.assertEqual((m.io_rom_id, m.fast_vias), (ten.io_rom_id, ten.fast_vias))
        self.assertEqual(m.boot_rom, "3A")
        self.assertEqual(m.screen[0], 608)
        self.assertIn(m.screen[1], (431, 432))    # FAQ says 432; the kit shows 431 lines

    def test_memory(self):
        # 3.3.1/3.15.2: two slots, 512K to 2 MB
        self.assertEqual(RAM_MIN_BYTES, 512 * 1024)
        self.assertEqual(RAM_MAX_BYTES, 2 * 1024 * 1024)
        for m in LISA_MODELS.values():
            self.assertEqual(m.max_ram_bytes, RAM_MAX_BYTES)


class TestMachine(unittest.TestCase):
    def test_defaults_and_cpu(self):
        for name in ("lisa1", "lisa2", "lisa2/10", "macxl"):
            m = Machine(name)
            self.assertIsInstance(m.cpu, Emu68k)
            self.assertEqual(m.cpu_hz, CPU_HZ)
            self.assertGreaterEqual(m.ram_bytes, RAM_MIN_BYTES)
            self.assertLessEqual(m.ram_bytes, RAM_MAX_BYTES)

    def test_ram_validation(self):
        # Memory outside the limits is refused.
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
        # $1006 is the address after the STOP: the program ended there.
        self.assertEqual(m.cpu.pc, 0x1006)


if __name__ == "__main__":
    unittest.main()
