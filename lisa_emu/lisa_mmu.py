"""Lisa MMU — segment-based logical-to-physical translation.

Grounded in:
- Apple Lisa Hardware Reference Manual (Jul 1981) excerpt (manuals/)
- RM248 boot ROM listing / source (images/roms, docs/research/)
- Lisa OS 3.1 source (images/source/Lisa_Source/LISA_OS/), esp.
  LIBHW/libhw-MACHINE.TEXT.unix.txt and OS/source-LDASM.TEXT.unix.txt

Model (verified [C/S], see docs/research/hardware-notes.md):
- 24-bit logical address: segment = A23..A17 (7 bits, 128 segments),
  offset = A16..A0 (17 bits). Offset = page(8 bits) + displacement(9 bits).
- 4 contexts. Each segment register set has SORG (origin) and SLIM (limit/access).
- SORG: physical base page number (units of 512 bytes). Written as a 16-bit
  word, but only the low 12 bits are significant [C, hardware-notes Q1].
- Address spaces after translation (SLIM access type):
  - memory types: physical = ((SORG & 0xFFF) << 9) + offset, wrapped to the
    21-bit (2 MB) main-memory bus [C, hardware-notes]. So a "negative" origin
    such as SORG $FF4 wraps to low memory (seg $54 with SORG $FF4 maps logical
    $A84000 to physical $002800, as the Workshop loader relies on).
  - I/O ($0900): I/O space, returned as IO_SPACE_BASE + (SORG << 9) + offset,
    i.e. $FCxxxx, the same addresses setup mode passes through.
  - special I/O ($0F00): ROM/special space at $FE0000 + (SORG << 9) + offset.
- SLIM: bits 0-7 length in two's complement pages; bits 8-11 access/control;
  bits 12-15 don't care.
  Length $00 => full segment (any access allowed). $FF => 1 page (512 bytes).
- Setup mode [C, hardware-notes]: addresses with A14 clear are "map off" (A15
  set = MMU registers, A15 clear = 16 KB boot ROM); addresses with A14 set are
  still translated through the current context.
- Context selected by SEG1/SEG2 bits for user accesses and register access;
  supervisor accesses always translate through context 0 (patent, manual).

Access control (SLIM bits 11-8) follows the manual's table and the OS
constants: $4/$5 read-only memory (stack/normal; a write is a bus error),
$6/$7 read/write memory (stack/normal), $8/$9 I/O space, $F special I/O,
anything else invalid. Verified against RM248 B/E/G/K/M/S and the Lisa OS
MMU setup code in docs/worklog/2026-12-12-m1-mmu-verification.md.
"""
from __future__ import annotations

from dataclasses import dataclass, field

ADDR_MASK_24 = 0xFFFFFF
SEG_SHIFT = 17
SEG_MASK = 0x7F
OFFSET_MASK = 0x1FFFF
PAGE_SHIFT = 9
DISP_MASK = 0x1FF
SORG_MASK = 0xFFFF  # register storage (word writes read back unchanged)
SORG_SIGNIFICANT = 0x0FFF  # bits the hardware uses for translation [C]
PHYS_MEM_MASK = 0x1FFFFF   # 21-bit (2 MB) main-memory physical bus [C]
IO_SPACE_BASE = 0xFC0000   # where I/O-space accesses appear on the emulated bus
IO_SPACE_MASK = 0x03FFFF
SPECIAL_SPACE_BASE = 0xFE0000
# Setup mode decode [C, hardware-notes "MMU register address map"]:
SETUP_MAPPED_BIT = 0x4000   # A14 set: normal translation even in setup mode
SETUP_MMU_REG_BIT = 0x8000  # A14 clear + A15 set: MMU SORG/SLIM registers
BOOT_ROM_MASK = 0x3FFF      # A14/A15 clear: 16 KB boot ROM
SLIM_LEN_MASK = 0x00FF
SLIM_TYPE_MASK = 0x0F00
SLIM_TYPE_SHIFT = 8

# Access control field, SLIM bits 11-8 [C: hardware manual Jul81 "ACCESS
# CONTROL BITS" table; OS MMPRIM/LOADER constants mmureadonly=5,
# mmustack=6, mmureadwrite=7, mmuio=8, mmuabsent=$C, mmuspecial=$F; RM248.E
# MEMLMT $0700, IOLMT $0900 (ROM4K builds: $0800), SPLMT $0F00, INVPAG
# $0C00]. Bit 8 clear marks a stack segment; every value not listed is
# "page invalid (segment not present)".
SLIM_TYPE_RO_STACK = 0x4  # main memory, read only, stack
SLIM_TYPE_RO = 0x5        # main memory, read only (OS code segments)
SLIM_TYPE_STACK = 0x6     # main memory, read/write, stack (OS mmustack)
SLIM_TYPE_RW = 0x7        # MEMLMT $0700: read/write memory
SLIM_TYPE_IO = 0x9        # IOLMT  $0900: I/O space
SLIM_TYPE_IO_ALT = 0x8    # OS mmuio $800 and ROM4K IOLMT $0800: I/O space
SLIM_TYPE_SPECIAL_IO = 0xF  # SPLMT $0F00: special I/O / ROM space
SLIM_TYPE_INVALID = 0xC   # INVPAG $0C00: invalid page / not present
MEMORY_TYPES = (SLIM_TYPE_RO_STACK, SLIM_TYPE_RO, SLIM_TYPE_STACK, SLIM_TYPE_RW)
STACK_TYPES = (SLIM_TYPE_RO_STACK, SLIM_TYPE_STACK)
READ_ONLY_TYPES = (SLIM_TYPE_RO_STACK, SLIM_TYPE_RO)
IO_TYPES = (SLIM_TYPE_IO_ALT, SLIM_TYPE_IO)

# MMU register / control port addresses (I/O space, 24-bit physical).
SETUP_SET = 0x00FCE010
SETUP_RESET = 0x00FCE012
SEG1_OFF = 0x00FCE008
SEG1_ON = 0x00FCE00A
SEG2_OFF = 0x00FCE00C
SEG2_ON = 0x00FCE00E


class LisaBusError(Exception):
    """Bus error from MMU translation/access fault."""


@dataclass
class SegmentReg:
    """What the MMU holds for one segment: where it begins (SORG) and how long
    it is and what may be done with it (SLIM)."""
    sorg: int = 0  # 12-bit
    slim: int = 0  # 12-bit used (len+type)


@dataclass
class LisaMMU:
    """4-context x 128-segment Lisa MMU."""

    # Four complete sets of 128 registers, so that the system can change from
    # one program to another by changing two bits.
    contexts: list[list[SegmentReg]] = field(
        default_factory=lambda: [[SegmentReg() for _ in range(128)] for _ in range(4)]
    )
    setup: bool = True  # power-on: setup set (map disabled)
    context: int = 0                    # 0 to 3, from the SEG1 and SEG2 ports
    supervisor: bool = True
    # [TBD] Bring-up fallback (see translate): pass invalid segments through
    # instead of raising a bus error, until the CPU's bus-error stack frame is
    # complete. Off by default so the MMU behaves like real hardware; Machine
    # turns it on for booting.
    bringup: bool = False

    def current_context(self) -> int:
        # Context selected by SEG1/SEG2: used for user-mode translation and
        # for setup-mode register access. translate() uses context 0 for
        # supervisor accesses regardless.
        return self.context & 3

    def get_regs(self, context: int, segment: int) -> tuple[int, int]:
        """The two registers of one segment, (SORG, SLIM)."""
        seg = self.contexts[context & 3][segment & SEG_MASK]
        return seg.sorg & SORG_MASK, seg.slim & 0x0FFF

    def set_regs(self, context: int, segment: int, sorg: int, slim: int) -> None:
        """Sets both registers. Bits that the hardware does not have are
        dropped."""
        seg = self.contexts[context & 3][segment & SEG_MASK]
        seg.sorg = sorg & SORG_MASK
        seg.slim = slim & 0x0FFF

    def read_reg(self, phys_addr: int) -> int:
        """Read MMU SORG/SLIM register when in setup/special space."""
        seg = (phys_addr >> SEG_SHIFT) & SEG_MASK
        is_sorg = bool(phys_addr & 0x8)
        sorg, slim = self.get_regs(self.current_context(), seg)
        return sorg if is_sorg else slim

    def write_reg(self, phys_addr: int, value: int) -> None:
        """Writes one register in setup mode. The address says which: the
        segment in its top bits, and SORG or SLIM in bit 3. The context is the
        current one."""
        seg = (phys_addr >> SEG_SHIFT) & SEG_MASK
        is_sorg = bool(phys_addr & 0x8)
        sorg, slim = self.get_regs(self.current_context(), seg)
        if is_sorg:
            sorg = value & SORG_MASK
        else:
            slim = value & 0x0FFF
        self.set_regs(self.current_context(), seg, sorg, slim)

    def translate(self, logical_addr: int, write: bool = False,
                  supervisor: bool = False) -> int:
        """Translate logical 24-bit address to physical 24-bit address.

        Raises LisaBusError on limit/access faults.
        """
        logical_addr &= ADDR_MASK_24
        if self.setup and not logical_addr & SETUP_MAPPED_BIT:
            # Setup mode, A14 clear: map off [C, hardware-notes]. A15 set
            # selects the MMU registers (seg in A23-A17, A3 = SORG/SLIM),
            # decoded by the CPU from this untranslated address; A15 clear
            # reaches the 16 KB boot ROM.
            if logical_addr & SETUP_MMU_REG_BIT:
                return logical_addr
            return SPECIAL_SPACE_BASE + (logical_addr & BOOT_ROM_MASK)
        # Otherwise (setup off, or setup on with A14 set) translate normally.

        # Supervisor accesses always translate through context 0 [C: patent
        # 4,926,316 "Context 0 is selected by the CPU during the supervisory
        # mode"; Hardware Manual Sep82]. SEG1/SEG2 pick the context used for
        # user-mode accesses and for setup-mode register access (read_reg/
        # write_reg), so the OS can program context 1-3 while its own code
        # keeps running through context 0 (the Workshop loader relies on it).
        ctx = 0 if supervisor else self.current_context()
        segno = (logical_addr >> SEG_SHIFT) & SEG_MASK
        # Of the 17 bits within the segment, the upper 8 are the page.
        offset = logical_addr & OFFSET_MASK
        page = (offset >> PAGE_SHIFT) & 0xFF
        sorg, slim = self.get_regs(ctx, segno)
        limit = slim & SLIM_LEN_MASK
        type_field = (slim & SLIM_TYPE_MASK) >> SLIM_TYPE_SHIFT

        # Limit check.
        # OS LDASM (source-LDASM.TEXT.unix.txt): for non-stack segments the
        # limit byte is 2's complement of page count ($00 = full segment,
        # $FF = 1 page). For a stack segment (type $600) of L pages the OS
        # stores L-1 and moves the origin to origin + L - $100, so the valid
        # pages are the top L of the segment: page >= $FF - limit [C]
        # (MAME lisammu.cpp agrees [S]). Stacks grow down from the top.
        if type_field in STACK_TYPES:
            if page < 0xFF - limit:
                raise LisaBusError(
                    f"MMU stack limit fault: ctx={ctx} seg={segno:#x} page={page:#x} limit={limit:#x} addr={logical_addr:#x}")
        else:
            # Non-stack: 2's complement. $00 means full segment.
            if limit != 0x00:
                max_pages = (-limit) & 0xFF  # two's complement magnitude
                if page >= max_pages:
                    raise LisaBusError(
                        f"MMU limit fault: ctx={ctx} seg={segno:#x} page={page:#x} limit={limit:#x} addr={logical_addr:#x}")

        if (type_field not in MEMORY_TYPES and type_field not in IO_TYPES
                and type_field != SLIM_TYPE_SPECIAL_IO):
            # $C and every other unlisted code: page invalid (segment not
            # present) [C, manual "any other"].
            if not self.bringup:
                # Real hardware: access to an invalid segment is a bus error.
                raise LisaBusError(
                    f"MMU invalid segment: ctx={ctx} seg={segno:#x} addr={logical_addr:#x}")
            # [TBD] Bring-up fallback: identity-map invalid segments so boot/OS
            # code can run before full MMU init is modeled.
            base = ((segno & 0xFFF) << PAGE_SHIFT)
            phys = (base + offset) & 0xFFFFFF
            return phys

        if write and type_field in READ_ONLY_TYPES:
            # Read-only segment written: bus error [S: the manual lists
            # read-only access codes; the OS maps code mmureadonly and its
            # VALID_ADDR (EXCEPASM) refuses writes there].
            raise LisaBusError(
                f"MMU write to read-only segment: ctx={ctx} seg={segno:#x} addr={logical_addr:#x}")

        # SORG gives the base page number (units of 512 bytes); only its low
        # 12 bits are wired [C]. Where the result lands depends on the space.
        base = (sorg & SORG_SIGNIFICANT) << PAGE_SHIFT
        if type_field in IO_TYPES:
            # I/O space: SORG=0 on seg $7E puts logical $FCD901 at $FCD901.
            return IO_SPACE_BASE + ((base + offset) & IO_SPACE_MASK)
        if type_field == SLIM_TYPE_SPECIAL_IO:
            # ROM H maps seg $7F (SPLMT) with SORG=0 and runs from $FE00F6.
            return (SPECIAL_SPACE_BASE + base + offset) & ADDR_MASK_24
        # Main memory: 21-bit physical bus, so origins wrap within 2 MB.
        return (base + offset) & PHYS_MEM_MASK
