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
- SORG: physical base page number (units of 512 bytes). Stored as 16-bit word.
  physical = ((SORG & 0xFFFF) << 9) | (logical_offset & 0x1FF).
  (HW manual summarizes 12 significant bits; 16-bit storage is needed for
  24-bit physical I/O mappings and matches word-sized MMU register writes.)
- SLIM: bits 0-7 length in two's complement pages; bits 8-11 access/control;
  bits 12-15 don't care.
  Length $00 => full segment (any access allowed). $FF => 1 page (512 bytes).
- Setup bit disables normal translation and exposes special I/O/MMU register space.
- Context selected by SEG1/SEG2 bits (supervisor defaults to context 0 per manual).

This is an initial M1 implementation; access-control bit semantics and
fault-status behavior are still being refined against ROM/OS evidence.
"""
from __future__ import annotations

from dataclasses import dataclass, field

ADDR_MASK_24 = 0xFFFFFF
SEG_SHIFT = 17
SEG_MASK = 0x7F
OFFSET_MASK = 0x1FFFF
PAGE_SHIFT = 9
DISP_MASK = 0x1FF
SORG_MASK = 0xFFFF  # 16-bit register; effective bits depend on physical bus width
SLIM_LEN_MASK = 0x00FF
SLIM_TYPE_MASK = 0x0F00
SLIM_TYPE_SHIFT = 8

# Access/type field values observed in RM248 (partial map).
SLIM_TYPE_RW = 0x7        # MEMLMT $0700: read/write memory
SLIM_TYPE_STACK = 0x6     # STKLMT $0600: stack segment (OS LDASM mmustack)
SLIM_TYPE_IO = 0x9        # IOLMT  $0900: I/O space
SLIM_TYPE_SPECIAL_IO = 0xF  # SPLMT $0F00: special I/O / ROM space
SLIM_TYPE_INVALID = 0xC   # INVPAG $0C00: invalid page / not present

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
    sorg: int = 0  # 12-bit
    slim: int = 0  # 12-bit used (len+type)


@dataclass
class LisaMMU:
    """4-context x 128-segment Lisa MMU."""

    contexts: list[list[SegmentReg]] = field(
        default_factory=lambda: [[SegmentReg() for _ in range(128)] for _ in range(4)]
    )
    setup: bool = True  # power-on: setup set (map disabled)
    context: int = 0
    supervisor: bool = True
    # [TBD] Bring-up shims (see translate): non-hardware mappings that let the
    # boot path run before MMU setup is fully modeled. Off by default so the
    # MMU behaves like real hardware; Machine turns them on for booting.
    bringup: bool = False

    def current_context(self) -> int:
        # Manual: supervisor mode defaults to context 0; setting context bits
        # can select requested context. We model an explicit context value.
        return self.context & 3

    def get_regs(self, context: int, segment: int) -> tuple[int, int]:
        seg = self.contexts[context & 3][segment & SEG_MASK]
        return seg.sorg & SORG_MASK, seg.slim & 0x0FFF

    def set_regs(self, context: int, segment: int, sorg: int, slim: int) -> None:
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
        # [TBD] Bring-up: keep A84000 boot-module range stable while the handler
        # remaps its own seg 0x54 during MMU setup. Identity-map logical->physical
        # A84000. The module is seeded in RAM by machine setup; bootloader may
        # patch it. Data slots in this range are module-owned (not handler code
        # corruption per se), but unresolved A5/global init can still trash it.
        if self.bringup and 0xA84000 <= logical_addr <= 0xA87FFF:
            return 0xA84000 + (logical_addr & 0x3FFF)
        # [TBD] Bring-up: Workshop boot runtime is loaded at physical 0x880000
        # (image base) and v38/entry points expect logical 0x881A0C etc.
        # Bootloader MMU setup leaves seg 0x440+ mapped to SORG=0 (phys low RAM),
        # so force identity mapping for this loaded range when MMU is active.
        if self.bringup and not self.setup and 0x00880000 <= logical_addr <= 0x008BFFFF:
            return logical_addr
        # [TBD] Bring-up: force IWM/FDC logical window mapping when MMU is active.
        # Snapshot-restore clobbers IO seg map, leaving logical 0xFCD901 mapped to
        # RAM. Narrowly map FCD000-FCDFFF only (IWM/FDC range) to avoid breaking
        # MMU control/VIA/other IO.
        if self.bringup and not self.setup and 0x00FCD000 <= logical_addr <= 0x00FCDFFF:
            return 0x000C0000 + (logical_addr - 0x00FC0000)
        if self.setup:
            # Setup mode: special decode handled by bus; pass-through for now.
            return logical_addr

        # Manual: supervisor defaults to context 0 on reset, but context bits
        # can select requested context. We honor explicit context selection.
        ctx = self.current_context()
        segno = (logical_addr >> SEG_SHIFT) & SEG_MASK
        offset = logical_addr & OFFSET_MASK
        page = (offset >> PAGE_SHIFT) & 0xFF
        disp = offset & DISP_MASK
        sorg, slim = self.get_regs(ctx, segno)
        limit = slim & SLIM_LEN_MASK
        type_field = (slim & SLIM_TYPE_MASK) >> SLIM_TYPE_SHIFT

        # Limit check.
        # OS LDASM (source-LDASM.TEXT.unix.txt): for non-stack segments the
        # limit byte is 2's complement of page count ($00 = full segment,
        # $FF = 1 page). For stack segments (type $600) the limit is stored
        # as linear (page_count-1) and the origin is pre-adjusted by the OS.
        if type_field == SLIM_TYPE_STACK:
            # Stack: linear limit (pages-1). Valid when page <= limit.
            if page > limit:
                raise LisaBusError(
                    f"MMU stack limit fault: ctx={ctx} seg={segno:#x} page={page:#x} limit={limit:#x} addr={logical_addr:#x}")
        else:
            # Non-stack: 2's complement. $00 means full segment.
            if limit != 0x00:
                max_pages = (-limit) & 0xFF  # two's complement magnitude
                if page >= max_pages:
                    raise LisaBusError(
                        f"MMU limit fault: ctx={ctx} seg={segno:#x} page={page:#x} limit={limit:#x} addr={logical_addr:#x}")

        if type_field == SLIM_TYPE_INVALID:
            if not self.bringup:
                # Real hardware: access to an invalid segment is a bus error.
                raise LisaBusError(
                    f"MMU invalid segment: ctx={ctx} seg={segno:#x} addr={logical_addr:#x}")
            # [TBD] Bring-up fallback: identity-map invalid segments so boot/OS
            # code can run before full MMU init is modeled.
            base = ((segno & 0xFFF) << PAGE_SHIFT)
            phys = (base + offset) & 0xFFFFFF
            return phys

        # SORG provides the base page number (units of 512 bytes). The
        # physical address is (SORG*512 + offset). Lisa physical bus is 24-bit.
        # We keep the full 16-bit SORG value.
        #
        # [TBD] ROM H sets seg127 (type 0xF, SPLMT) SORG=0 and expects code at
        # logical 0xFE00F6 to execute from ROM. Lisa ROM is physically at 0xFE0000.
        # Mapping type 0xF with SORG=0 to 0xFE0000+offset fits observed behavior.
        # This also avoids aliasing ROM onto physical 0 RAM (which broke stack/mem).
        base = ((sorg & 0xFFFF) << PAGE_SHIFT)
        if type_field == SLIM_TYPE_SPECIAL_IO:
            base = (base + 0xFE0000) & 0xFFFFFF
        phys = (base + offset) & 0xFFFFFF
        return phys
