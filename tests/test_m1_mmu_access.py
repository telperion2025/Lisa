"""M1 MMU: access control and the encodings RM248 B/G/M/S and the Lisa OS
rely on (roadmap steps 235, 237, 239-241, 245, 255).

Evidence and line references: docs/worklog/2026-12-12-m1-mmu-verification.md.
"""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from lisa_emu import Asm68k, Emu68k, LisaMMU, LisaBusError

ADR128K = 0x00020000   # RM248.E: MMU register step per segment
PAG128K = 0x0100       # RM248.E: SORG step per segment (128 KB in pages)
MEMLMT, IOLMT, IOLMT_ROM4K, SPLMT, INVPAG = 0x0700, 0x0900, 0x0800, 0x0F00, 0x0C00


# SLIM values from the ROM's listing: memory, I/O, I/O in some versions, the
# special segment, and no access.
def rstmmu(mmu, low_phys, high_phys, ctx=0):
    """RM248.K RSTMMU: map segments 0.. contiguously over real memory from
    low_phys, the rest of 0-125 invalid; 126 I/O and 127 special left as
    INITMMU set them."""
    # Segments are given out as long as there is memory.
    page, top, seg = low_phys >> 9, high_phys >> 9, 0
    while page != top:
        mmu.set_regs(ctx, seg, sorg=page, slim=MEMLMT)
        page += PAG128K
        seg += 1
    while seg < 126:
        mmu.set_regs(ctx, seg, sorg=0, slim=INVPAG)
        seg += 1
    mmu.set_regs(ctx, 126, sorg=0, slim=IOLMT)
    mmu.set_regs(ctx, 127, sorg=0, slim=SPLMT)


def do_an_mmu(origin, access, length, byte0_page=0):
    """The OS's SMT entry -> (SORG, SLIM), as OS/source-LDASM DO_AN_MMU
    programs them (access is the SMT nibble: 5 RO, 6 stack, 7 RW, 8 I/O,
    $C absent, $F special)."""
    access <<= 8
    # Stacks grow down from the end of the segment, so their origin and length
    # are computed in another way.
    if access == 0x600:
        if length == 0:
            length = 0x100
        origin = origin + length - 0x100
        length -= 1
    else:
        # Everything else has the length as a negative number of pages.
        length = (-length) & 0xFF
    # The code for memory gets the offset of the first byte of RAM. I/O does
    # not.
    if access <= 0x700:
        origin += byte0_page
    return origin & 0xFFFF, (access | (length & 0xFF)) & 0xFFFF


class TestAccessControl(unittest.TestCase):
    """SLIM bits 11-8 [C: manual Jul81 table; OS mmureadonly=5, mmustack=6,
    mmureadwrite=7, mmuio=8, mmuabsent=$C, mmuspecial=$F]."""

    def test_read_only_segment_reads_but_write_faults(self):
        mmu = LisaMMU(setup=False)
        # Code 5: read only.
        mmu.set_regs(0, 3, sorg=0x040, slim=0x0500)
        self.assertEqual(mmu.translate(0x060010), 0x8010)
        with self.assertRaises(LisaBusError):
            mmu.translate(0x060010, write=True)

    def test_read_write_segment_takes_writes(self):
        mmu = LisaMMU(setup=False)
        # Code 7: read and write.
        mmu.set_regs(0, 3, sorg=0x040, slim=0x0700)
        self.assertEqual(mmu.translate(0x060010, write=True), 0x8010)

    def test_read_only_stack_uses_the_stack_limit_and_faults_writes(self):
        mmu = LisaMMU(setup=False)
        mmu.set_regs(0, 4, sorg=0x100, slim=0x0401)  # top 2 pages
        self.assertEqual(mmu.translate((4 << 17) + 0x1FE00), (0x100 << 9) + 0x1FE00)
        self.assertEqual(mmu.translate((4 << 17) + 0x1FC00), (0x100 << 9) + 0x1FC00)
        with self.assertRaises(LisaBusError):
            mmu.translate((4 << 17) + 0x1FA00)     # below the stack
        with self.assertRaises(LisaBusError):
            mmu.translate((4 << 17) + 0x1FE00, write=True)

    def test_io_access_codes_8_and_9_both_reach_io_space(self):
        # RM248.E: IOLMT $0900 (ROM4K builds: $0800); OS LOADER mmuio = 8.
        # Bit 8 makes no difference here, and neither does the length.
        for slim in (IOLMT, IOLMT_ROM4K, 0x0901):
            mmu = LisaMMU(setup=False)
            mmu.set_regs(0, 126, sorg=0, slim=slim)
            self.assertEqual(mmu.translate(0xFCD901), 0xFCD901, hex(slim))
            self.assertEqual(mmu.translate(0xFCD901, write=True), 0xFCD901)

    def test_unlisted_access_codes_are_invalid(self):
        # All the codes that are not in the manual's table.
        for code in (0x0, 0x1, 0x2, 0x3, 0xA, 0xB, 0xC, 0xD, 0xE):
            mmu = LisaMMU(setup=False)
            mmu.set_regs(0, 9, sorg=0x010, slim=code << 8)
            with self.assertRaises(LisaBusError, msg=hex(code)):
                mmu.translate(9 << 17)


class TestSupervisorOnlySegments(unittest.TestCase):
    """Step 245. The Lisa has no supervisor bit in SLIM: a segment is
    supervisor-only when context 0 maps it and the user contexts do not
    (manual: supervisor accesses switch to context 0; OS MMPRIM maps system
    segments only in domain 0)."""

    def setUp(self):
        # Context 1 is a user's, 0 is the system's.
        self.mmu = LisaMMU(setup=False, context=1)
        self.mmu.set_regs(0, 0x66, sorg=0x200, slim=MEMLMT)   # sysglobmmu 102
        self.mmu.set_regs(1, 0x66, sorg=0, slim=INVPAG)

    def test_supervisor_reaches_the_segment(self):
        self.assertEqual(self.mmu.translate(0x66 << 17, supervisor=True), 0x200 << 9)
        self.assertEqual(self.mmu.translate(0x66 << 17, write=True, supervisor=True),
                         0x200 << 9)

    def test_user_mode_faults(self):
        # Neither reading nor writing is allowed.
        for write in (False, True):
            with self.assertRaises(LisaBusError):
                self.mmu.translate(0x66 << 17, write=write, supervisor=False)

    def test_user_mode_access_takes_the_bus_error_vector(self):
        mmu = LisaMMU(setup=False, context=1)
        for ctx in (0, 1):   # code, vectors and stack in segment 0 everywhere
            mmu.set_regs(ctx, 0, sorg=0, slim=MEMLMT)
        mmu.set_regs(0, 0x66, sorg=0x200, slim=MEMLMT)
        mmu.set_regs(1, 0x66, sorg=0, slim=INVPAG)
        mem = bytearray(0x80000)
        mem[0x40000:0x40004] = (0x12345678).to_bytes(4, "big")
        code, _, _ = Asm68k().assemble([
            "MOVE.L $CC0000,D1",   # supervisor: context 0 -> $12345678
            "LEA $3000,A0",
            "MOVE.L A0,USP",
            "ANDI #$DFFF,SR",      # user mode, context 1
            "MOVE.L $CC0000,D0",   # faults: segment $66 invalid in context 1
            "MOVEQ #0,D0",
            "STOP #$2700",
        ], 0x1000)
        mem[0x1000:0x1000 + len(code)] = code
        handler, _, _ = Asm68k().assemble(["MOVE.L D1,D0", "STOP #$2700"], 0x2000)
        mem[0x2000:0x2000 + len(handler)] = handler
        mem[0x08:0x0C] = (0x2000).to_bytes(4, "big")   # bus error vector
        emu = Emu68k(mem, lisa_mmu=mmu)
        # The handler gives back what supervisor mode had read, and the 0 is
        # never reached.
        self.assertEqual(emu.run(0x1000, ssp=0x7000), 0x12345678)


class TestSegmentZeroSweep(unittest.TestCase):
    """Step 255: segment 0 maps and faults like the other 127."""

    def test_segment_0_maps(self):
        mmu = LisaMMU(setup=False)
        mmu.set_regs(0, 0, sorg=0x123, slim=MEMLMT)
        self.assertEqual(mmu.translate(0x000000), 0x123 << 9)
        self.assertEqual(mmu.translate(0x01FFFF), (0x123 << 9) + 0x1FFFF)

    def test_segment_0_faults_invalid_and_past_its_limit(self):
        mmu = LisaMMU(setup=False)
        # No access at all, then only the first page.
        mmu.set_regs(0, 0, sorg=0, slim=INVPAG)
        for off in (0, 0x200, 0x1FFFF):
            with self.assertRaises(LisaBusError):
                mmu.translate(off)
        mmu.set_regs(0, 0, sorg=0x10, slim=0x07FF)       # one page
        self.assertEqual(mmu.translate(0x1FF), 0x21FF)
        with self.assertRaises(LisaBusError):
            mmu.translate(0x200)

    def test_cpu_fault_in_segment_0_takes_the_bus_error_vector(self):
        mmu = LisaMMU(setup=False)
        # Vectors, code and stack live in segment 1; segment 0 holds only the
        # vector page (one page), so data past it faults.
        mmu.set_regs(0, 0, sorg=0, slim=0x07FF)
        mmu.set_regs(0, 1, sorg=0x100, slim=MEMLMT)
        mem = bytearray(0x80000)
        code, _, _ = Asm68k().assemble([
            "MOVEQ #1,D0",
            "MOVE.L $0400,D2",   # segment 0, page 2: past the limit
            "MOVEQ #0,D0",
            "STOP #$2700",
        ], 0x21000)
        mem[0x21000:0x21000 + len(code)] = code
        handler, _, _ = Asm68k().assemble(["MOVEQ #55,D0", "STOP #$2700"], 0x22000)
        mem[0x22000:0x22000 + len(handler)] = handler
        mem[0x08:0x0C] = (0x22000).to_bytes(4, "big")
        emu = Emu68k(mem, lisa_mmu=mmu)
        self.assertEqual(emu.run(0x21000, ssp=0x30000), 55)


class TestRM248Encodings(unittest.TestCase):
    """What RM248.B, .G, .M and .S assume of the MMU."""

    def setUp(self):
        # After setup, 1 MB of memory begins at segment 0.
        self.mmu = LisaMMU(setup=False)
        rstmmu(self.mmu, 0x000000, 0x100000)   # 1 MB from physical 0

    def test_B_boot_header_and_entry_cross_segments_0_and_1(self):
        # B TWGBOOT loads the header at TWGHDR $1FFE8/$1FFF4 and enters at
        # BTENTRY $20002; RDIOSLT loads slot ROM code at ADR128K-4.
        # The addresses have to be the same after translation, across the end
        # of a segment.
        for logical in (0x1FFE8, 0x1FFF4, ADR128K - 4, 0x20002):
            self.assertEqual(self.mmu.translate(logical, write=True), logical)

    def test_B_slots_and_disk_memory_reach_io_space(self):
        # B: SLOT1L-3L $FC0001/$FC4001/$FC8001, DISKMEM $FCC001, via seg 126.
        for logical in (0xFC0001, 0xFC4001, 0xFC8001, 0xFCC001):
            self.assertEqual(self.mmu.translate(logical, write=True), logical)

    def test_B_loads_land_above_low_memory_when_ram_starts_higher(self):
        # RSTMMU with lowest RAM at $80000 (MINMEM) shifts every load.
        mmu = LisaMMU(setup=False)
        rstmmu(mmu, 0x080000, 0x180000)
        self.assertEqual(mmu.translate(0x20002), 0x0A0002)
        with self.assertRaises(LisaBusError):
            mmu.translate(8 << 17)              # past real memory: INVPAG

    def test_M_setup_on_keeps_running_the_rom(self):
        # M DORESET / MMUTSTE1: TST.B SETUPON then BRA from ROM code; with
        # setup on, ROM addresses (A14, A15 clear) reach the boot ROM.
        self.mmu.setup = True
        for pc in (0xFE0000, 0xFE00F6, 0xFE3FFE):
            self.assertEqual(self.mmu.translate(pc), pc)
        # SETUPON/SETUPOFF ($FCE010/12) have A14 set, so they still go
        # through segment 126 to I/O space while setup is on.
        self.assertEqual(self.mmu.translate(0x00FCE012), 0x00FCE012)

    def test_S_serial_number_address_is_the_seg_127_register(self):
        # S RDSERN reads Snum $FE8000 ("special I/O segment 127", E): with
        # setup on, A15 set and A14 clear select the MMU registers.
        self.mmu.setup = True
        self.assertEqual(self.mmu.translate(0xFE8000), 0xFE8000)
        self.assertEqual(self.mmu.read_reg(0xFE8000), SPLMT)

    def test_S_parity_test_physical_address_and_latch(self):
        # S PARTST: physical = logical $300 + MINMEM; MEALTCH << 5 gives the
        # physical address back, so the latch holds A20-A5 of a 21-bit bus.
        mmu = LisaMMU(setup=False)
        rstmmu(mmu, 0x080000, 0x180000)
        # The address is moved by the start of memory.
        phys = mmu.translate(0x300, write=True)
        self.assertEqual(phys, 0x300 + 0x080000)
        latch = (phys >> 5) & 0xFFFF
        self.assertEqual(latch << 5, phys)
        # The highest address that the latch can hold.
        self.assertEqual(((0x1FFFE0 >> 5) & 0xFFFF) << 5, 0x1FFFE0)

    def test_G_desklmt_is_a_screen_offset_not_a_slim(self):
        # G uses DESKLMT (32760) as a frame-buffer bound; the only other MMU
        # reference in G is the "2 - MMU" test menu text. 32760 is not a
        # limit-register value, so nothing in G constrains the model.
        self.assertGreater(32760, 0x0FFF)


class TestLisaOSMMUSetup(unittest.TestCase):
    """Step 241: OS/source-LDASM DO_AN_MMU and INITMMUTIL, OS/source-LOADER
    BOOTINIT, through the model."""

    def test_initmmutil_mmucodemmu_segment(self):
        # mmuseglen = $DB + mmureadwrite: 16 KB + 5 pages, read/write; the
        # utility runs at mmusegorg + bit_14 with SORG = page - $4000/$200.
        util_phys, byte0 = 0x7800, 0
        sorg = ((util_phys + byte0) >> 9) - (0x4000 >> 9)
        mmu = LisaMMU(setup=False)
        # The utility's segment is number 84.
        mmu.set_regs(0, 84, sorg=sorg & 0xFFFF, slim=0x07DB)
        base = 84 << 17
        self.assertEqual(mmu.translate(base + 0x4000), util_phys)
        self.assertEqual(mmu.translate(base + 36 * 512 + 0x1FF, write=True),
                         ((sorg & 0xFFF) << 9) + 36 * 512 + 0x1FF)
        with self.assertRaises(LisaBusError):
            # One page past the length.
            mmu.translate(base + 37 * 512)

    def test_do_an_mmu_read_write_and_read_only(self):
        mmu = LisaMMU(setup=False)
        sorg, slim = do_an_mmu(origin=0x300, access=7, length=4, byte0_page=0x40)
        self.assertEqual(slim, 0x07FC)
        mmu.set_regs(0, 20, sorg=sorg, slim=slim)
        # The last page is allowed, and the one after it is not.
        self.assertEqual(mmu.translate((20 << 17) + 3 * 512, write=True),
                         (0x340 << 9) + 3 * 512)
        with self.assertRaises(LisaBusError):
            mmu.translate((20 << 17) + 4 * 512)
        sorg, slim = do_an_mmu(origin=0x300, access=5, length=4, byte0_page=0x40)
        mmu.set_regs(0, 21, sorg=sorg, slim=slim)
        self.assertEqual(mmu.translate(21 << 17), 0x340 << 9)
        with self.assertRaises(LisaBusError):
            # The same as read only, which refuses the write.
            mmu.translate(21 << 17, write=True)

    def test_do_an_mmu_stack_segment(self):
        # L pages at origin O: logical pages $100-L..$FF reach O..O+L-1.
        mmu = LisaMMU(setup=False)
        sorg, slim = do_an_mmu(origin=0x400, access=6, length=3)
        self.assertEqual(slim, 0x0602)
        mmu.set_regs(0, 123, sorg=sorg, slim=slim)
        # The last word of the stack, then its lowest page, and one page too
        # low.
        top = (123 << 17) + 0x1FFFE
        self.assertEqual(mmu.translate(top, write=True), (0x400 << 9) + 3 * 512 - 2)
        self.assertEqual(mmu.translate((123 << 17) + 0xFD * 512), 0x400 << 9)
        with self.assertRaises(LisaBusError):
            mmu.translate((123 << 17) + 0xFC * 512)

    def test_do_an_mmu_128k_stack(self):
        sorg, slim = do_an_mmu(origin=0x400, access=6, length=0)
        mmu = LisaMMU(setup=False)
        mmu.set_regs(0, 123, sorg=sorg, slim=slim)
        # With length 0 the whole segment is the stack.
        self.assertEqual(mmu.translate(123 << 17), 0x400 << 9)

    def test_bootinit_iospace_absent_and_prom(self):
        # LOADER BOOTINIT: iospacemmu access mmuio (8), limit 0, origin 0;
        # promreserved mmuspecial; the rest mmuabsent. I/O and special get
        # no byte-0 offset (access > mmunotmem).
        mmu = LisaMMU(setup=False)
        for seg, acc in ((126, 8), (127, 0xF), (90, 0xC)):
            # The three kinds of segment: I/O, ROM and nothing.
            sorg, slim = do_an_mmu(origin=0, access=acc, length=0, byte0_page=0x40)
            self.assertEqual(sorg, 0)
            mmu.set_regs(0, seg, sorg=sorg, slim=slim)
        self.assertEqual(mmu.translate(0xFCDD81), 0xFCDD81)
        self.assertEqual(mmu.translate(0xFE3FFC), 0xFE3FFC)   # VERSN_PROM
        with self.assertRaises(LisaBusError):
            mmu.translate(90 << 17)

    def test_domain_programming_uses_the_selected_context(self):
        # DO_AN_MMU selects the target domain with SEG1/SEG2, then writes
        # SLIM/SORG with setup on while still in supervisor mode.
        mmu = LisaMMU(setup=True, context=2)
        mmu.write_reg((5 << 17) | 0x8000, 0x07FE)
        mmu.write_reg((5 << 17) | 0x8008, 0x0123)
        # Context 2 was changed and context 0 was not.
        self.assertEqual(mmu.get_regs(2, 5), (0x0123, 0x07FE))
        self.assertEqual(mmu.get_regs(0, 5), (0, 0))


if __name__ == "__main__":
    unittest.main()
