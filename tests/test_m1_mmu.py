import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from lisa_emu.lisa_mmu import LisaMMU, LisaBusError


class TestLisaMMU(unittest.TestCase):
    def test_setup_a14_clear_reaches_boot_rom(self):
        mmu = LisaMMU()  # setup=True by default
        # A14 and A15 clear: map off, 16 KB boot ROM at $FE0000.
        # Whatever the upper bits are, the low 14 select a place in the ROM.
        self.assertEqual(mmu.translate(0x000008), 0xFE0008)
        self.assertEqual(mmu.translate(0xFE00F6), 0xFE00F6)
        self.assertEqual(mmu.translate(0x7A3FFF), 0xFE3FFF)

    def test_setup_a15_selects_mmu_registers(self):
        mmu = LisaMMU()
        # A14 clear, A15 set: MMU register window, left untranslated for the CPU.
        self.assertEqual(mmu.translate(0x028008), 0x028008)

    def test_setup_a14_set_is_translated(self):
        mmu = LisaMMU()
        mmu.set_regs(0, 0x54, sorg=0xFFF4, slim=0x0700)
        # A14 set: normal translation even in setup mode.
        self.assertEqual(mmu.translate(0xA84000), 0x002800)

    def test_origin_example_from_manual(self):
        # Manual: origin $000200 has SORG11..SORG0 = $001.
        mmu = LisaMMU(setup=False)
        mmu.set_regs(context=0, segment=0, sorg=0x001, slim=0x0700)  # RW, full
        self.assertEqual(mmu.translate(0x000000), 0x000200)
        self.assertEqual(mmu.translate(0x000123), 0x000323)

    # The offset is kept.
    def test_segment_selects_register(self):
        mmu = LisaMMU(setup=False)
        # segment 1 (A23..A17 = 1) => logical base 0x20000
        mmu.set_regs(context=0, segment=1, sorg=0x010, slim=0x0700)
        self.assertEqual(mmu.translate(0x020000), 0x002000)  # 0x10*512
        # And the last byte of its first page.
        self.assertEqual(mmu.translate(0x0201FF), 0x0021FF)

    def test_full_length_allows_all_pages(self):
        mmu = LisaMMU(setup=False)
        mmu.set_regs(0, 0, sorg=0x000, slim=0x0700)  # len $00 = full
        self.assertEqual(mmu.translate(0x000000), 0x000000)
        self.assertEqual(mmu.translate(0x01FFFF), 0x01FFFF)  # last byte in segment

    def test_limit_ff_allows_only_first_page(self):
        mmu = LisaMMU(setup=False)
        mmu.set_regs(0, 0, sorg=0x000, slim=0x07FF)  # len $FF = 512 bytes
        self.assertEqual(mmu.translate(0x0001FF), 0x0001FF)  # page 0 ok
        with self.assertRaises(LisaBusError):
            mmu.translate(0x000200)  # page 1 faults

    def test_invalid_segment_faults(self):
        mmu = LisaMMU(setup=False)
        mmu.set_regs(0, 2, sorg=0x000, slim=0x0C00)  # invalid page
        with self.assertRaises(LisaBusError):
            mmu.translate(0x040000)  # segment 2

    def test_context_selection(self):
        mmu = LisaMMU(setup=False, context=1)
        mmu.set_regs(context=0, segment=0, sorg=0x000, slim=0x0700)
        mmu.set_regs(context=1, segment=0, sorg=0x100, slim=0x0700)
        self.assertEqual(mmu.translate(0x000010), 0x020010)  # 0x100*512 + 0x10

    # The length is counted as a negative number of pages, so $FF is one page.
    def test_register_read_write_roundtrip(self):
        mmu = LisaMMU()
        # Bit 3 of the address chooses between the two registers of a segment.
        mmu.write_reg(0x00008000, 0x0705)  # seg0 SLIM
        mmu.write_reg(0x00008008, 0x00AB)  # seg0 SORG
        self.assertEqual(mmu.read_reg(0x00008000) & 0x0FFF, 0x0705)
        self.assertEqual(mmu.read_reg(0x00008008) & 0x0FFF, 0x00AB)

    def test_register_address_uses_segment(self):
        mmu = LisaMMU()
        # segment 126 = 0x7E => addr base 0x7E<<17 = 0xFC0000, +0x8000 => 0xFC8000
        mmu.write_reg(0x00FC8000, 0x0900)
        mmu.write_reg(0x00FC8008, 0x0000)
        # What was written through the addresses must be in the registers.
        sorg, slim = mmu.get_regs(mmu.current_context(), 126)
        self.assertEqual(slim, 0x0900)
        self.assertEqual(sorg, 0x0000)



from lisa_emu import Asm68k, Emu68k


class TestLisaMMUCPUIntegration(unittest.TestCase):
    def test_cpu_executes_with_identity_mapped_mmu(self):
        mmu = LisaMMU(setup=False)
        # Identity map segment 0 (0x000000-0x01FFFF): SORG=0, SLIM RW full
        mmu.set_regs(context=0, segment=0, sorg=0x000, slim=0x0700)
        mem = bytearray(0x20000)
        code, _, _ = Asm68k().assemble([
            "MOVE.L #$12345678, D0",
            "STOP #$2700",
        ], 0x1000)
        mem[0x1000:0x1000+len(code)] = code
        # Without the right translation the opcode would not even be found.
        emu = Emu68k(mem, lisa_mmu=mmu)
        self.assertEqual(emu.run(0x1000), 0x12345678)

    def test_cpu_translated_data_access(self):
        # Map logical segment 0 to physical base 0x00400 (SORG=2 => 2*512=0x400)
        # So logical 0x0000 maps to physical 0x0400.
        mmu = LisaMMU(setup=False)
        mmu.set_regs(context=0, segment=0, sorg=0x002, slim=0x0700)
        mem = bytearray(0x10000)
        # Put data at physical 0x0400+0x200 = 0x0600
        mem[0x0600] = 0xDE
        mem[0x0601] = 0xAD
        mem[0x0602] = 0xBE
        mem[0x0603] = 0xEF
        # Code at logical 0x1000 => physical 0x1400
        code, _, _ = Asm68k().assemble([
            "MOVE.L $0200, D0",   # logical 0x0200 -> physical 0x0600
            "STOP #$2700",
        ], 0x1000)
        phys_code = 0x0400 + 0x1000
        mem[phys_code:phys_code+len(code)] = code
        emu = Emu68k(mem, lisa_mmu=mmu)
        self.assertEqual(emu.run(0x1000), 0xDEADBEEF)

    def test_cpu_turns_setup_off_via_control_port(self):
        # Start in setup mode (passthrough). Code disables setup, then reads
        # from a mapped location.
        mmu = LisaMMU(setup=True, context=0)
        # Like ROM H before it touches I/O: seg0 = memory (identity) and
        # seg126 = I/O space (SORG 0). In setup mode only A14-set addresses
        # are translated, so code runs at 0x5000 (A14 set).
        mmu.set_regs(context=0, segment=0, sorg=0x000, slim=0x0700)
        mmu.set_regs(context=0, segment=126, sorg=0x000, slim=0x0900)
        mem = bytearray(0x10000)
        mem[0x0200] = 0xCA
        mem[0x0201] = 0xFE
        mem[0x0202] = 0xBA
        mem[0x0203] = 0xBE
        # Code: read setup-reset port (disables MMU setup), then load value
        # Use TST.B $00FCE012 to turn setup off.
        code, _, _ = Asm68k().assemble([
            "TST.B $00FCE012",   # setup off
            "MOVE.L $0200, D0",
            "STOP #$2700",
        ], 0x5000)
        mem[0x5000:0x5000+len(code)] = code
        emu = Emu68k(mem, lisa_mmu=mmu)
        result = emu.run(0x5000)
        self.assertFalse(mmu.setup)
        self.assertEqual(result, 0xCAFEBABE)

    def test_cpu_writes_mmu_registers_in_setup_mode(self):
        # Use CPU to program SORG/SLIM like ROM/OS does.
        mmu = LisaMMU(setup=True, context=0)
        # Like ROM H before it touches I/O: seg0 = memory (identity) and
        # seg126 = I/O space (SORG 0). In setup mode only A14-set addresses
        # are translated, so code runs at 0x5000 (A14 set).
        mmu.set_regs(context=0, segment=0, sorg=0x000, slim=0x0700)
        mmu.set_regs(context=0, segment=126, sorg=0x000, slim=0x0900)
        mem = bytearray(0x20000)
        # Program segment 0: SLIM=0x0700, SORG=0x0002 (map to phys 0x400)
        # Then turn setup off and read through translation.
        mem[0x0400] = 0x11
        mem[0x0401] = 0x22
        mem[0x0402] = 0x33
        mem[0x0403] = 0x44
        code, _, _ = Asm68k().assemble([
            # set setup on (already on, but be explicit)
            "TST.B $00FCE010",
            # write SLIM for segment 0 at 0x00008000 (seg0*0x20000 + 0x8000)
            "MOVE.W #$0700, D0",
            "MOVE.W D0, $00008000",
            # write SORG for segment 0 at 0x00008008
            "MOVE.W #$0002, D0",
            "MOVE.W D0, $00008008",
            # setup off
            "TST.B $00FCE012",
            # now logical 0x0000 should map to physical 0x0400
            "MOVE.L $0000, D0",
            "STOP #$2700",
        ], 0x5000)
        # Code at logical 0x5000 (A14 set) is translated through seg0 even in
        # setup mode: identity at first, then SORG=2 => physical 0x5400 as
        # soon as the SORG write lands.
        mem[0x5000:0x5000+len(code)] = code
        mem[0x5400:0x5400+len(code)] = code
        emu = Emu68k(mem, lisa_mmu=mmu)
        result = emu.run(0x5000)
        sorg, slim = mmu.get_regs(0, 0)
        self.assertEqual(slim, 0x0700)
        self.assertEqual(sorg, 0x0002)
        self.assertEqual(result, 0x11223344)


class TestLisaMMUFaultsCPU(unittest.TestCase):
    def test_cpu_bus_error_on_unmapped_segment(self):
        mmu = LisaMMU(setup=False)
        # only segment 0 mapped
        mmu.set_regs(context=0, segment=0, sorg=0x000, slim=0x0700)
        # segment 1 explicitly invalid
        mmu.set_regs(context=0, segment=1, sorg=0x000, slim=0x0C00)
        mem = bytearray(0x40000)
        # vector 2 (bus error) -> handler at 0x2000
        mem[2*4:2*4+4] = (0x2000).to_bytes(4, 'big')
        code, _, _ = Asm68k().assemble([
            "MOVE.L $020000, D0",  # segment 1 logical
            "STOP #$2700",
        ], 0x1000)
        mem[0x1000:0x1000+len(code)] = code
        handler, _, _ = Asm68k().assemble(["MOVEQ #77, D0", "STOP #$2700"], 0x2000)
        mem[0x2000:0x2000+len(handler)] = handler
        emu = Emu68k(mem, lisa_mmu=mmu)
        # The handler was reached, and nothing after the faulty access was
        # run.
        d0 = emu.run(0x1000)
        self.assertEqual(d0, 77)


if __name__ == "__main__":
    unittest.main()
