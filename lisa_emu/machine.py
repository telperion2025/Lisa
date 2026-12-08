"""lisa_emu.machine — per-model machine configuration and assembly.

Selects between the Lisa 1 (1983, Twiggy floppies) and the Lisa 2 /
Macintosh XL (1984-85, Sony 3.5" floppy; 2/10 with internal Widget disk),
per docs/design-spec.md section 3.

Confidence marks: [C] confirmed, [S] strong secondary evidence,
[TBD] to verify against the Lisa OS 3.1 source before implementation.

The Machine owns the physical address space and wires the CPU core to
it.  Peripherals (video, I/O board, floppy, hard disk) attach as
region handlers; the Lisa MMU will slot between the CPU and the physical
bus behind Emu68k's ``_translate`` seam (M1).  Until each peripheral is
implemented (M2-M5), its regions raise on access so no silent
misbehaviour slips in.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path

from .core.cpu import Emu68k
from .core.scheduler import Scheduler
from .core.video import Video
from .core.via import LisaIO
from .lisa_mmu import LisaMMU

VIDEO_WIDTH = 720          # [C]
VIDEO_HEIGHT = 364         # [C]
VIDEO_REFRESH_HZ = 60.0    # [S] exact field rate TBD
CPU_HZ = 5_000_000         # [C] 5 MHz 68000

# Physical map regions [S] — layout details to be confirmed from the
# Lisa OS 3.1 source's boot and MMU setup routines (M0 deliverable:
# docs/hardware-notes.md).  Sizes are placeholders until then; the
# constants exist so tests can fail loudly on change.
RAM_MIN_BYTES = 512 * 1024    # [C] 512 KB minimum configuration
RAM_MAX_BYTES = 2 * 1024 * 1024   # [C] 2 MB maximum
VIDEO_BUFFER_BYTES = 32 * 1024    # [S] ~32 KB frame buffer; exact
                                  # packing (90 visible bytes of 104?)
                                  # TBD

# Lisa physical I/O/ROM window (high physical space). [S/TBD]
# Boot ROM is commonly mapped in the top of physical space; exact base
# depends on model/ROM set and MMU setup. We load at an explicit base.
DEFAULT_BOOT_ROM_BASE = 0x00FC0000


@dataclass(frozen=True)
class FloppyConfig:
    kind: str            # "twiggy" | "sony" [C]
    capacity_bytes: int  # [C] 871 KB Twiggy, 400 KB Sony DD
    count: int


@dataclass(frozen=True)
class HardDiskConfig:
    kind: str            # "profile" | "widget" | "none" [C]
    capacity_bytes: int
    internal: bool       # Widget internal, Profile external [C]


@dataclass(frozen=True)
class MachineModel:
    name: str                       # canonical key: "lisa1", "lisa2", "lisa2/10", "macxl"
    display_name: str
    default_ram_bytes: int
    max_ram_bytes: int
    floppy: FloppyConfig
    hard_disk: HardDiskConfig
    aliases: tuple[str, ...] = field(default_factory=tuple)


LISA_MODELS: dict[str, MachineModel] = {
    # Lisa 1, January 1983: two Twiggy (FileWare) 5.25" drives,
    # external 5 MB ProFile. [C]
    "lisa1": MachineModel(
        name="lisa1",
        display_name="Apple Lisa 1",
        default_ram_bytes=1024 * 1024,
        max_ram_bytes=RAM_MAX_BYTES,
        floppy=FloppyConfig("twiggy", 871 * 1024, 2),
        hard_disk=HardDiskConfig("profile", 5 * 1024 * 1024, internal=False),
        aliases=("lisa", "lisa-1"),
    ),
    # Lisa 2, January 1984: one 400 KB Sony 3.5" drive, external
    # ProFile. [C]
    "lisa2": MachineModel(
        name="lisa2",
        display_name="Apple Lisa 2",
        default_ram_bytes=1024 * 1024,
        max_ram_bytes=RAM_MAX_BYTES,
        floppy=FloppyConfig("sony", 400 * 1024, 1),
        hard_disk=HardDiskConfig("profile", 5 * 1024 * 1024, internal=False),
        aliases=("lisa-2", "lisa2/5"),
    ),
    # Lisa 2/10: same as Lisa 2 with the internal 10 MB Widget. [C]
    "lisa2/10": MachineModel(
        name="lisa2/10",
        display_name="Apple Lisa 2/10",
        default_ram_bytes=1024 * 1024,
        max_ram_bytes=RAM_MAX_BYTES,
        floppy=FloppyConfig("sony", 400 * 1024, 1),
        hard_disk=HardDiskConfig("widget", 10 * 1024 * 1024, internal=True),
        aliases=("lisa2-10",),
    ),
    # Macintosh XL, January 1985: rebranded Lisa 2/10 sold with
    # MacWorks; commonly 512 KB configurations. [S]
    "macxl": MachineModel(
        name="macxl",
        display_name="Apple Macintosh XL",
        default_ram_bytes=512 * 1024,
        max_ram_bytes=RAM_MAX_BYTES,
        floppy=FloppyConfig("sony", 400 * 1024, 1),
        hard_disk=HardDiskConfig("widget", 10 * 1024 * 1024, internal=True),
        aliases=("mac-xl", "macintosh-xl"),
    ),
}


def get_model(name: str) -> MachineModel:
    """Look up a machine model by canonical name or alias."""
    key = name.strip().lower()
    for model in LISA_MODELS.values():
        if key == model.name or key in model.aliases:
            return model
    raise KeyError("unknown Lisa model %r (choose from %s)"
                   % (name, ", ".join(sorted(LISA_MODELS))))


def interleave_rom_pairs(lo: bytes, hi: bytes) -> bytes:
    """Interleave lo/hi ROM byte pairs into 16-bit big-endian words."""
    if len(lo) != len(hi):
        raise ValueError("ROM pair size mismatch: %d vs %d" % (len(lo), len(hi)))
    out = bytearray(len(lo) * 2)
    for i, (l, h) in enumerate(zip(lo, hi)):
        out[i * 2] = h
        out[i * 2 + 1] = l
    return bytes(out)


class Machine:
    """A configured Lisa: CPU core + physical memory + peripheral hooks.

    The physical address space is a flat bus of RAM plus reserved
    regions for peripherals.  Until the Lisa MMU lands (M1) the CPU
    runs untranslated against this physical bus.  Peripheral regions
    are unimplemented stubs that raise on access: any touch of an
    unmapped area is a bug or an unimplemented device, never silent
    success.
    """

    def __init__(self, model: str | MachineModel = "lisa2",
                 ram_bytes: int | None = None,
                 use_mmu: bool = False) -> None:
        self.model = model if isinstance(model, MachineModel) else get_model(model)
        if ram_bytes is None:
            ram_bytes = self.model.default_ram_bytes
        if not (RAM_MIN_BYTES <= ram_bytes <= self.model.max_ram_bytes
                and ram_bytes % RAM_MIN_BYTES == 0):
            raise ValueError("RAM must be a multiple of %d KB between %d and %d"
                             % (RAM_MIN_BYTES // 1024, RAM_MIN_BYTES // 1024,
                                self.model.max_ram_bytes // 1024))
        self.ram_bytes = ram_bytes
        # Flat 24-bit physical address space (16MB). RAM at 0 for ram_bytes.
        # ROM/IO are loaded/mapped at explicit physical addresses. [TBD] refine
        # per Lisa physical map as M2/M3 evidence lands.
        self.phys_size = 0x1000000
        self.bus = bytearray(self.phys_size)
        self.mmu = LisaMMU() if use_mmu else None
        self.cpu = Emu68k(self.bus, model="68000", lisa_mmu=self.mmu)
        self.video = Video()
        self.io = LisaIO()
        self.cpu.io = self.io
        self.scheduler = Scheduler(CPU_HZ)
        self.rom_base: int | None = None
        self.rom_size: int = 0
        self.floppy = None  # SonyDisk / controller (M3 scaffold)
        self.profile = None  # ProFile/Widget drive (M4 scaffold)
        self.twiggy = None   # TwiggyController (M5 scaffold)

    # -- peripheral attachment points (M2+) --------------------------
    # video: VideoDevice(self, VIDEO_WIDTH, VIDEO_HEIGHT, VIDEO_BUFFER_BYTES)
    # io_board: IOBoard(6504 ROM, VIAs, SCC)           [S]
    # floppy: TwiggyController / SonyController        [C] kinds
    # hard_disk: ProFileController / WidgetController  [C] kinds
    # lisa_mmu: installs behind cpu._translate seam    [S]

    @property
    def cpu_hz(self) -> int:
        return CPU_HZ

    def attach(self, device) -> None:  # pragma: no cover - placeholder API
        raise NotImplementedError("peripheral attachment lands with M2+")

    def load_rom(self, data: bytes, base: int = DEFAULT_BOOT_ROM_BASE) -> None:
        """Load ROM bytes into physical bus at base.

        Mirrors the image every len(data) bytes up to 0x1000000 (or until a
        non-ROM-mapped gap is reached) so common 16KB ROM decode mirrors
        (e.g. FE0000/FE4000/FE8000/FEC000) work. [TBD] exact decode window.
        """
        if len(data) == 0:
            raise ValueError("empty ROM")
        end = base + len(data)
        if base < 0 or end > len(self.bus):
            raise ValueError("ROM does not fit in bus: base=%#x size=%#x bus=%#x" % (base, len(data), len(self.bus)))
        # Primary copy + mirrors (every len(data) from base to end of 24-bit space).
        self.rom_base = base
        self.rom_size = len(data)
        off = base
        while off + len(data) <= len(self.bus):
            self.bus[off:off+len(data)] = data
            self.cpu.rom_write_protect.append((off & 0xFFFFFF, (off + len(data) - 1) & 0xFFFFFF))
            off += len(data)

    def load_boot_rom_pair(self, lo_path: str | Path, hi_path: str | Path,
                           base: int = DEFAULT_BOOT_ROM_BASE) -> bytes:
        """Load interleaved lo/hi boot ROM pair (68000 16-bit bus). Returns image."""
        lo = Path(lo_path).read_bytes()
        hi = Path(hi_path).read_bytes()
        image = interleave_rom_pairs(lo, hi)
        self.load_rom(image, base=base)
        return image

    def insert_floppy(self, path: str | Path):
        """Load a Sony DC42/raw disk image (M3 scaffold)."""
        from .io.sony_disk import SonyDisk, load_sony_image
        disk = SonyDisk(load_sony_image(path))
        self.floppy = disk
        return disk

    def mirror_rom(self, image: bytes, addr: int = 0) -> None:
        """Add a ROM read overlay at addr (reads return ROM, writes go to RAM).

        Used for MMU-off boot-ROM aliasing at physical 0 while keeping low RAM
        writable. [TBD] refine with proper hardware ROM/RAM overlay model.
        """
        end = addr + len(image)
        if addr < 0 or end > len(self.bus):
            raise ValueError("ROM mirror does not fit")
        start = addr & 0xFFFFFF
        end_addr = (end - 1) & 0xFFFFFF
        self.cpu.rom_overlays.append((start, end_addr, bytes(image)))
        self.cpu.rom_overlay_dirty.setdefault(start, bytearray(len(image)))
        # Seed RAM with ROM image so data reads (vectors, constants) see ROM
        # defaults, but RAM remains writable for workspace/stack/MMU tests.
        self.bus[addr:end] = image

    def read_long_phys(self, addr: int) -> int:
        a = addr & 0xFFFFFF
        return int.from_bytes(self.bus[a:a+4], "big")

    def reset_vectors(self) -> tuple[int, int]:
        """Return (SSP, PC) from 68000 vector table at physical 0."""
        return self.read_long_phys(0), self.read_long_phys(4)

    def step(self, pc: int | None = None) -> int:
        """Execute one instruction starting at pc (or current cpu.pc if we had it).

        M2 scaffold: uses Emu68k.run() is not step-wise, so this is a minimal
        single-instruction helper by running a copy? No - that would be wrong.
        Instead we execute via a tiny harness: place STOP after next instruction
        is not practical. For now, expose disassembly+run helpers; true
        single-step lands with CPU execution refactor.
        """
        raise NotImplementedError("single-step CPU execution not yet implemented; use trace_run()")

    def trace_run(self, pc: int, max_instructions: int = 100) -> list[dict]:
        """Trace execution by disassembling current PC and running in small windows.

        This is a debug scaffold (M2). It is not cycle-accurate single-stepping;
        it uses disassemble+observe pattern. For now it returns the disassembly
        of the next instructions from pc without executing them when execution
        control is unavailable.
        """
        from .tools.disasm import disassemble_68k
        rows = disassemble_68k(self.bus, pc & 0xFFFFFF, max_instructions)
        out = []
        for addr, raw, text in rows:
            out.append({"pc": addr, "bytes": raw.hex(), "text": text})
        return out

    def run_trace(self, pc: int, max_steps: int = 100, ssp: int | None = None,
                  breakpoints: set[int] | None = None) -> list[dict]:
        """Execute with trace_cb and return structured per-instruction records."""
        from .tools.disasm import disassemble_68k
        records: list[dict] = []
        bps = {b & 0xFFFFFF for b in (breakpoints or set())}
        def cb(pc, op, cpu):
            pc24 = pc & 0xFFFFFF
            if pc24 in bps and records:
                raise StopIteration(f"breakpoint {pc24:#x}")
            row = disassemble_68k(self.bus, pc24, 1)
            text = row[0][2] if row else f".word ${op:04X}"
            rec = {
                "pc": pc24,
                "op": op,
                "text": text,
                "d0": cpu.d[0],
                "a7": cpu.a[7],
                "sr": getattr(cpu, "sr", 0),
            }
            if cpu.lisa_mmu is not None:
                rec["mmu_setup"] = cpu.lisa_mmu.setup
                rec["mmu_ctx"] = cpu.lisa_mmu.context
            records.append(rec)
        try:
            self.cpu.run(pc & 0xFFFFFF, max_steps=max_steps, trace_cb=cb, ssp=ssp)
        except StopIteration as e:
            records.append({"event": "breakpoint", "detail": str(e)})
        except Exception as e:
            records.append({"event": "stop", "reason": type(e).__name__, "detail": str(e)})
        return records

    def mmu_dump(self, context: int = 0, limit: int = 16) -> list[dict]:
        if self.mmu is None:
            return []
        out = []
        for seg in range(min(128, limit)):
            sorg, slim = self.mmu.get_regs(context, seg)
            out.append({"seg": seg, "sorg": sorg, "slim": slim})
        return out

    def install_profile_boot_stub(self) -> None:
        """Bring-up hook [TBD]: satisfy ROM H Profile boot read (FE1F70) using
        an inserted Profile/Widget block image. Returns success for reads and
        copies 512-byte blocks into A1; real VIA/parallel protocol not modeled."""
        def hook_fe1f70(cpu, pc, op, d, a, f):
            drv = getattr(self, "profile", None)
            img = getattr(drv, "image", None)
            if img is None:
                return None
            buf = a[1] & 0xFFFFFF
            block = d[1] & 0xFFFFFFFF
            data = img.read_block(block)
            if len(data) < 512:
                data = data + bytes(512 - len(data))
            for i, b in enumerate(data[:512]):
                phys = cpu._translate((buf + i) & 0xFFFFFF, True, False)
                cpu.mem[phys & 0xFFFFFF] = b
                for start, bm in cpu.rom_overlay_dirty.items():
                    p = phys & 0xFFFFFF
                    if start <= p < start + len(bm):
                        bm[p - start] = 1
            d[0] = 0
            f[0] = 0; f[1] = 1; f[2] = 0; f[3] = 0  # Z, no C
            sp = a[7] & 0xFFFFFF
            ret = cpu._read(sp, 4) & 0xFFFFFFFF
            a[7] = (a[7] + 4) & 0xFFFFFFFF
            return ret
        if not hasattr(self.cpu, "pc_hooks") or self.cpu.pc_hooks is None:
            self.cpu.pc_hooks = {}
        self.cpu.pc_hooks[0xFE1F70] = hook_fe1f70

    def install_io_segment_map_stub(self) -> None:
        """Bring-up hack [TBD]: map IO logical segments to physical IO window.

        ROM/boot paths observed running with MMU setup=False and only segs
        0/0x7E/0x7F mapped, leaving 0xFCxxxx (IWM/VIA/IO) unmapped and causing
        bus faults. With SORG=0, logical 0xFCxxxx maps to physical 0x0Cxxxx
        (Lisa I/O window used by ROM/VIA decode). Real mapping should come
        from ROM MMU init.
        """
        if self.mmu is None:
            return
        for ctx in range(4):
            # Identity-map RAM segments for bring-up (ROM POST may not have
            # initialized them in this flow). [TBD] Wide range prevents logical
            # 0x80000+ bootloader buffers from aliasing to low physical memory.
            # Do NOT map 0x700-0x7FF: those are ROM/IO/MMIO window segments.
            for seg in range(0, 0x700):
                # Keep legacy SORG=0 for low segs (bring-up compat) [TBD]; use
                # identity SORG=seg for higher segs to avoid low-mem aliasing.
                sorg = 0x0000 if seg < 0x8 else seg
                self.mmu.set_regs(ctx, seg, sorg=sorg, slim=0x0700)
            # Map logical 0xFC0000-0xFFFFFF (IO/MMIO window) to physical
            # 0x0C0000-0x0FFFFF so LisaIO/VIA/IWM decode sees expected phys addrs.
            # segno = logical >> 9; phys = (sorg<<9)+off => sorg = segno-0x7800.
            # [TBD] real ROM MMU init should establish this.
            for seg in range(0x7E00, 0x8000):
                self.mmu.set_regs(ctx, seg, sorg=seg - 0x7800, slim=0x0700)

    def install_boot_globals_sanity_stub(self) -> None:
        """Bring-up hack [TBD]: ensure minimal ROM zero-page globals are sane.

        ROM H initializes memory globals around FE0680-FE06A0:
          0x2A4=A2, 0x294=A3, 0x2A8=A3-A2 (RAM size), 0x0110=(A3-A2)-0x80000.
        FE152E compares 0x2A8 to 0x00080000. Memtest-skip/incomplete POST can
        leave these unset/garbage (observed 0x2A8=0x780060da), causing loaded
        boot code to fail environment checks. Force coherent 1MB defaults.
        """
        def _set_long(cpu, addr, value):
            for i, b in enumerate(int(value).to_bytes(4, 'big')):
                phys = cpu._translate((addr + i) & 0xFFFFFF, True, False)
                cpu.mem[phys & 0xFFFFFF] = b
                for start, bm in cpu.rom_overlay_dirty.items():
                    p = phys & 0xFFFFFF
                    if start <= p < start + len(bm):
                        bm[p - start] = 1

        def _get_long(cpu, addr):
            phys = cpu._translate(addr, False, False)
            return (cpu.mem[phys] << 24) | (cpu.mem[phys+1] << 16) | (cpu.mem[phys+2] << 8) | cpu.mem[phys+3]

        def fixup(cpu, pc, op, d, a, f):
            cur = _get_long(cpu, 0x02A8)
            if cur < 0x00080000 or cur > 0x00F00000:
                _set_long(cpu, 0x02A8, 0x00100000)  # 1MB RAM [TBD]
                _set_long(cpu, 0x0110, 0x00080000)  # size - 512KB
            return None  # execute original instruction

        def fixup_boot_entry(cpu, pc, op, d, a, f):
            # Also apply at floppy-boot entry when ROM POST didn't initialize.
            cur = _get_long(cpu, 0x02A8)
            if cur < 0x00080000 or cur > 0x00F00000:
                _set_long(cpu, 0x02A4, 0x00002000)
                _set_long(cpu, 0x0294, 0x00100000)
                _set_long(cpu, 0x02A8, 0x000FE000)
                _set_long(cpu, 0x0110, 0x0007E000)
                _set_long(cpu, 0x0260, 0x000002B0)
            return None

        def fixup_vectors_init(cpu, pc, op, d, a, f):
            # FE06AC vector-init runs on observed POST path, but FE0680-06A6
            # (which sets 2A4/294/2A8/0110/1B0/260) may not. [TBD]
            cur = _get_long(cpu, 0x02A8)
            if cur < 0x00080000 or cur > 0x00F00000:
                _set_long(cpu, 0x02A4, 0x00002000)
                _set_long(cpu, 0x0294, 0x00100000)
                _set_long(cpu, 0x02A8, 0x000FE000)
                _set_long(cpu, 0x0110, 0x0007E000)
                _set_long(cpu, 0x0260, 0x000002B0)
            return None

        if not hasattr(self.cpu, "pc_hooks") or self.cpu.pc_hooks is None:
            self.cpu.pc_hooks = {}
        # Hook after globals are stored (FE069A stores 0x1B0; FE069E stores 0x260)
        self.cpu.pc_hooks[0xFE069E] = fixup
        # Also guard at the comparison point
        self.cpu.pc_hooks[0xFE152E] = fixup
        # Observed POST path calls FE06AC without FE0680 globals init.
        self.cpu.pc_hooks.setdefault(0xFE06AC, fixup_vectors_init)
        # FE0886 uses 0x110/0x2A8 before FE06AC on observed path.
        self.cpu.pc_hooks.setdefault(0xFE0886, fixup_vectors_init)
        # Boot-entry fallback (ROM POST path may not have run). [TBD]
        self.cpu.pc_hooks.setdefault(0xFE1B9A, fixup_boot_entry)

        def hook_iwm_handshake_poll(cpu2, pc2, op2, d2, a2, f2):
            # [TBD] Workshop bootloader IWM/VIA handshake poll body (7F0B8).
            # Routine: TST.B 1(A0); BEQ done; read FCD901 wait bit6; loop.
            # Real 6504/IWM protocol not modeled. Skip poll to "reg1 == 0" exit.
            # Hook at TST instruction (after MOVEM push) so stack stays balanced
            # for both BSR and fall-through entries.
            return (pc2 + 0x10) & 0xFFFFFFFF  # -> 7F0C8 MOVEM.L (A7)+,D0/A1
        if not hasattr(self.cpu, "pc_hooks") or self.cpu.pc_hooks is None:
            self.cpu.pc_hooks = {}
        # Hook poll-test instruction, not routine entry (entry may be fallen into).
        # Only 7F0B8: A84000 logical maps to a different module at phys 0x2800.
        self.cpu.pc_hooks.setdefault(0x07F0B8, hook_iwm_handshake_poll)

        # [TBD] A84000 boot module lives at physical 0x2800 (observed when MMU
        # setup is off). Mirror to 0x44000 (SORG=0x0200 path) and also to
        # physical 0xA84000 so MMU identity override can map logical A84000
        # there without corrupting the 0x2800 handler copy via data writes.
        if self.mmu is not None:
            # Mirror boot module to expected physical locations.
            src = self.cpu.mem[0x2800:0x2800 + 0x4000]
            self.cpu.mem[0x44000:0x44000 + 0x4000] = src
            self.cpu.mem[0x2800:0x2800 + 0x4000] = src
            self.cpu.mem[0xA84000:0xA84000 + 0x4000] = src
            src_phys_page = 0x2800 >> 9    # 0x14
            dst_log_page = 0xA84000 >> 9   # 0x5420
            for ctx in range(4):
                for i in range(0x4000 // 0x200):  # 32KB
                    self.mmu.set_regs(ctx, dst_log_page + i, sorg=src_phys_page + i, slim=0x0FFF)

        def _snap_mmu():
            if self.mmu is None: return None
            return (self.mmu.setup, self.mmu.context, [[(s.sorg, s.slim) for s in ctx] for ctx in self.mmu.contexts])

        def _restore_mmu(snap):
            if self.mmu is None or snap is None: return
            setup, ctx, regs = snap
            for ci, cregs in enumerate(regs):
                for si, (sorg, slim) in enumerate(cregs):
                    s = self.mmu.contexts[ci][si]
                    s.sorg, s.slim = sorg, slim
            self.mmu.setup = setup
            self.mmu.context = ctx


        def hook_a84000_pre(cpu2, pc2, op2, d2, a2, f2):
            # [TBD] Snapshot MMU seg regs before A84000 handler; handler
            # progressively rewrites seg mappings (breaks stack/low mem).
            self._a84000_mmu_snap = _snap_mmu()
            return None

        def hook_a84000_rte(cpu2, pc2, op2, d2, a2, f2):
            # [TBD] Preserve RTE frame across MMU restore. Also capture the
            # handler-programmed MMU state ("desired") before restoring, so it can
            # be applied later at boot-runtime handoff.
            snap = getattr(self, '_a84000_mmu_snap', None)
            if snap is not None:
                sp = cpu2.a[7] & 0xFFFFFF
                # Capture programmed MMU state before restore.
                self._a84000_mmu_desired = _snap_mmu()
                frame_cur = bytes(cpu2._read(sp + i, 1) for i in range(8))
                frame_phys = bytes(self.cpu.mem[(sp + i) & 0xFFFFFF] for i in range(8))
                frame = frame_phys if (frame_cur[:6] == b'\x00'*6 and frame_phys[:6] != b'\x00'*6) else frame_cur
                _restore_mmu(snap)
                for i, b in enumerate(frame):
                    cpu2._write(sp + i, 1, b)
            return None  # execute RTE

        # Snapshot on TRAP#6 entry (07F418) before handler runs.
        # Keep existing hook? none now. Also hook vector entry A84000.
        self.cpu.pc_hooks.setdefault(0x07F418, hook_a84000_pre)
        self.cpu.pc_hooks.setdefault(0xA840DA, hook_a84000_rte)

    def install_rom_lowmem_write_guard(self) -> None:
        """Bring-up guard [TBD]: prevent ROM memory-pattern loops from wrapping
        24-bit addresses into the low stack/vector page (0x0000-0x0FFF).

        FE325A/FE326A write bit patterns using (A1 + D0.w) addressing; when A1 is
        near top of 24-bit space this wraps into low RAM and corrupts the stack.
        Real hardware also wraps on 24-bit bus, so this indicates a stack/context
        mismatch in bring-up; guard preserves control flow for debugging.
        """
        def _guard(cpu, d, a, beq_target, loop_pc):
            a1 = a[1] & 0xFFFFFFFF
            d0 = d[0] & 0xFFFFFFFF
            addr24 = (a1 + (d0 & 0xFFFF)) & 0xFFFFFF
            if addr24 < 0x1000:
                d[1] = (d[1] & 0xFFFF0000) | ((d[1] - 1) & 0xFFFF)
                if (d[1] & 0xFFFF) == 0:
                    return beq_target
                d[0] = (d[0] + 0x5A) & 0xFFFFFFFF
                return loop_pc
            return None
        if not hasattr(self.cpu, "pc_hooks") or self.cpu.pc_hooks is None:
            self.cpu.pc_hooks = {}
        self.cpu.pc_hooks[0xFE325A] = lambda cpu,pc,op,d,a,f: _guard(cpu,d,a,0xFE3268,0xFE325A)
        self.cpu.pc_hooks[0xFE326A] = lambda cpu,pc,op,d,a,f: _guard(cpu,d,a,0xFE3278,0xFE326A)

    def install_rom_memtest_skip(self) -> None:
        """Bring-up hook [TBD]: fast-skip ROM H memory test/fill routine.

        Entries: FE3128 (write+add $0110), FE312E (EOR+add $0110), FE3136 (no add).
        The real routine fills/tests memory in 0x5A-byte strides and can walk the
        full 24-bit address space (destructive wrap). Bootloader/ROM uses it for
        memory sizing; we preserve register side effects but skip memory writes.
        """
        def _rts(cpu):
            sp = cpu.a[7] & 0xFFFFFF
            ret = cpu._read(sp, 4) & 0xFFFFFFFF
            cpu.a[7] = (cpu.a[7] + 4) & 0xFFFFFFFF
            return ret

        def _read_long_phys(cpu, addr):
            a = addr & 0xFFFFFF
            return (cpu.mem[a] << 24) | (cpu.mem[(a+1)&0xFFFFFF] << 16) | (cpu.mem[(a+2)&0xFFFFFF] << 8) | cpu.mem[(a+3)&0xFFFFFF]

        def _skip(cpu, d, a, f, add_0110: bool):
            a1 = a[1] & 0xFFFFFFFF
            d0 = d[0] & 0xFFFFFFFF
            d1_count = d[1] & 0xFFFF  # DEC.W / DB-style count
            step = 0x5A
            if add_0110:
                a1 = (a1 + _read_long_phys(cpu, 0x0110)) & 0xFFFFFFFF
            d0w = d0 & 0xFFFF
            d3 = (step - d0w) & 0xFFFFFFFF
            total = (d1_count * step) & 0xFFFFFFFF
            a1_end = (a1 + total) & 0xFFFFFFFF
            # A2 is saved/restored by the real routine; preserve it.
            a[1] = a1_end
            d[1] = d[1] & 0xFFFF0000  # D1.w = 0
            d[3] = d3
            # Z set (D1.w became 0), others cleared (approx)
            f[0] = 0; f[1] = 1; f[2] = 0; f[3] = 0
            return _rts(cpu)

        def hook_3128(cpu, pc, op, d, a, f):  # write + add $0110
            return _skip(cpu, d, a, f, True)
        def hook_312e(cpu, pc, op, d, a, f):  # eor + add $0110
            return _skip(cpu, d, a, f, True)
        def hook_3136(cpu, pc, op, d, a, f):  # no add $0110 (enters after ADDA.L)
            return _skip(cpu, d, a, f, False)

        if not hasattr(self.cpu, "pc_hooks") or self.cpu.pc_hooks is None:
            self.cpu.pc_hooks = {}
        self.cpu.pc_hooks[0xFE3128] = hook_3128
        self.cpu.pc_hooks[0xFE312E] = hook_312e
        self.cpu.pc_hooks[0xFE3136] = hook_3136

    def install_floppy_boot_stub(self) -> None:
        """Bring-up hook [TBD]: satisfy ROM H floppy boot read (FE1D70) using an
        inserted Sony/400K DC42 image. Copies 512 bytes into A1. Real IWM/6504
        protocol not modeled; block mapping is provisional."""
        def hook_fe1d70(cpu, pc, op, d, a, f):
            disk = getattr(self, "floppy", None)
            if disk is None or not hasattr(disk, "read_block"):
                # Bring-up fallback: allow Profile image to serve floppy-path reads.
                prof = getattr(self, "profile", None)
                disk = getattr(prof, "image", None) if prof is not None else None
            if disk is None or not hasattr(disk, "read_block"):
                return None
            buf_a1 = a[1] & 0xFFFFFF
            buf_a2 = a[2] & 0xFFFFFF
            # [TBD] ROM floppy boot read passes sector/track in D1 (e.g. 0x8000ssTT
            # where ss=sector, TT=track/side encoding). D0 not used as block here.
            d1 = d[1] & 0xFFFFFFFF
            sector = (d1 >> 8) & 0xFF
            track = d1 & 0xFF
            side = 0
            try:
                from .io.sony_disk import address_to_block
                src = getattr(disk, "image", disk)
                sides = getattr(src, "sides", 1)
                block = address_to_block(side, track, sector, sides=sides)
                data = disk.read_block(block)
                try:
                    tag = src.read_tag(block)
                except Exception:
                    try:
                        tag = disk.read_tag(block)
                    except Exception:
                        tag = b"\x00" * 12
            except Exception:
                # Fallback to linear block if mapping fails.
                try:
                    block = d[0] & 0xFFFF
                    data = disk.read_block(block)
                    try:
                        tag = disk.read_tag(block)
                    except Exception:
                        tag = b"\x00" * 12
                except Exception:
                    # [TBD] return read error (C=1) instead of letting ROM loop hang.
                    f[0] = 0; f[1] = 0; f[2] = 0; f[3] = 1
                    d[0] = 0xFFFFFFFF
                    return _rts(cpu)
            if len(data) < 512:
                data = data + bytes(512 - len(data))
            if len(tag) < 12:
                tag = tag + bytes(12 - len(tag))
            # FE1D70 copies 12-byte tag/header to A1, then 512-byte data to A2.
            for i, b in enumerate(tag[:12]):
                phys = cpu._translate((buf_a1 + i) & 0xFFFFFF, True, False)
                cpu.mem[phys & 0xFFFFFF] = b
                for start, bm in cpu.rom_overlay_dirty.items():
                    p = phys & 0xFFFFFF
                    if start <= p < start + len(bm):
                        bm[p - start] = 1
            for i, b in enumerate(data[:512]):
                phys = cpu._translate((buf_a2 + i) & 0xFFFFFF, True, False)
                cpu.mem[phys & 0xFFFFFF] = b
                for start, bm in cpu.rom_overlay_dirty.items():
                    p = phys & 0xFFFFFF
                    if start <= p < start + len(bm):
                        bm[p - start] = 1
            d[0] = 0
            f[0] = 0; f[1] = 1; f[2] = 0; f[3] = 0
            sp = a[7] & 0xFFFFFF
            ret = cpu._read(sp, 4) & 0xFFFFFFFF
            a[7] = (a[7] + 4) & 0xFFFFFFFF
            return ret

        def _rts(cpu):
            sp = cpu.a[7] & 0xFFFFFF
            ret = cpu._read(sp, 4) & 0xFFFFFFFF
            cpu.a[7] = (cpu.a[7] + 4) & 0xFFFFFFFF
            return ret

        def hook_fe2132(cpu, pc, op, d, a, f):
            # [TBD] ROM H Profile/parallel wait-for-ready: waits for VIA1 IRB bit 1 set.
            # Real hardware uses handshakes; stub reports ready immediately.
            d[0] = 0
            f[0] = 0; f[1] = 1; f[2] = 0; f[3] = 0
            return _rts(cpu)

        def hook_fe1a36(cpu, pc, op, d, a, f):
            # [TBD] ROM H device probe/handshake (Profile/parallel path). Real
            # protocol requires VIA/port handshake + device response byte.
            # Stub: report success so boot selection can advance to read path.
            d[0] = 0
            f[0] = 0; f[1] = 1; f[2] = 0; f[3] = 0
            return _rts(cpu)

        def _floppy_disk():
            floppy = getattr(self, "floppy", None)
            disk = getattr(floppy, "disk", None) or floppy
            if disk is None or not hasattr(disk, "read_block"):
                prof = getattr(self, "profile", None)
                disk = getattr(prof, "image", None) if prof is not None else None
            if disk is None or not hasattr(disk, "read_block"):
                return None
            return disk

        def _read_floppy_block0(disk):
            try:
                from .io.sony_disk import address_to_block
                src = getattr(disk, "image", disk)
                sides = getattr(src, "sides", 1)
                block = address_to_block(0, 0, 0, sides=sides)
                data = disk.read_block(block)
                try:
                    tag = src.read_tag(block)
                except Exception:
                    try:
                        tag = disk.read_tag(block)
                    except Exception:
                        tag = b"\x00" * 12
            except Exception:
                try:
                    data = disk.read_block(0); tag = b"\x00" * 12
                except Exception:
                    return None
            if len(data) < 512: data = data + bytes(512-len(data))
            if len(tag) < 12: tag = tag + bytes(12-len(tag))
            return tag[:12], data[:512]

        def _write_buf(cpu, buf, payload):
            for i,b in enumerate(payload):
                phys = cpu._translate((buf+i)&0xFFFFFF, True, False); cpu.mem[phys]=b
                for start,bm in cpu.rom_overlay_dirty.items():
                    p=phys&0xFFFFFF
                    if start<=p<start+len(bm): bm[p-start]=1

        def hook_fe1b9a(cpu, pc, op, d, a, f):
            # [TBD] ROM H floppy probe/boot-read path.
            # ROM-native probe mode: report success/failure via RTS + flags/D3 so
            # FE18F8 device scan can continue normally. The old bring-up shortcut
            # (jump to FE1C6C) derailed clean FE18F8 scan callers.
            # Boot-block load is deferred to FE1C82 one-shot hook (below).
            try:
                phys_2a8 = cpu._translate(0x02A8, False, False)
                cur = (cpu.mem[phys_2a8] << 24) | (cpu.mem[phys_2a8+1] << 16) | (cpu.mem[phys_2a8+2] << 8) | cpu.mem[phys_2a8+3]
                if cur < 0x00080000 or cur > 0x00F00000:
                    for addr, val in ((0x02A4,0x00002000),(0x0294,0x00100000),(0x02A8,0x000FE000),(0x0110,0x0007E000),(0x0260,0x000002B0)):
                        for i,b in enumerate(int(val).to_bytes(4,'big')):
                            phys = cpu._translate((addr+i)&0xFFFFFF, True, False); cpu.mem[phys&0xFFFFFF]=b
                            for start,bm in cpu.rom_overlay_dirty.items():
                                p=phys&0xFFFFFF
                                if start<=p<start+len(bm): bm[p-start]=1
            except Exception:
                pass
            disk = _floppy_disk()
            if disk is None:
                f[0] = 0; f[1] = 0; f[2] = 0; f[3] = 1  # C=1 fail
                d[0] = 0
                return _rts(cpu)
            blk = _read_floppy_block0(disk)
            if blk is None:
                f[0] = 0; f[1] = 0; f[2] = 0; f[3] = 1
                d[0] = 0
                return _rts(cpu)
            tag, data = blk
            # signature check on tag (same as old bring-up)
            if (tag[4] << 8 | tag[5]) != 0xAAAA:
                f[0]=0; f[1]=0; f[2]=0; f[3]=1
                d[0] = 0
                return _rts(cpu)
            # Success (probe/read ok). D3 is used by FE18F8 scan. [TBD exact value]
            d[3] = (d[3] & 0xFFFFFF00) | 0x01
            d[6] = (d[6] & 0xFFFFFFFF)
            f[0]=0; f[1]=0; f[2]=0; f[3]=0  # C=0 success
            return _rts(cpu)

        def hook_fe1e04(cpu, pc, op, d, a, f):
            # [TBD] Controller wait/handshake used by floppy boot path.
            d[0] = 0
            f[0] = 0; f[1] = 1; f[2] = 0; f[3] = 0
            return _rts(cpu)

        def hook_fe1e72(cpu, pc, op, d, a, f):
            # [TBD] Controller wait/handshake used by floppy boot path.
            d[0] = 0
            f[0] = 0; f[1] = 1; f[2] = 0; f[3] = 0
            return _rts(cpu)

        def hook_fe1c82(cpu2, pc2, op2, d2, a2, f2):
            # [TBD] One-shot boot-block load just before ROM JMP (A2).
            # Reseed minimal globals; ROM/boot path may have corrupted them.
            # Always reseed here (bring-up): observed 0x2A8=0x200000 causes
            # relocation to 0x100000 and later runaway; 0xFE000 -> 0x7F000 works.
            try:
                for addr, val in ((0x02A4,0x00002000),(0x0294,0x00100000),(0x02A8,0x000FE000),(0x0110,0x0007E000),(0x0260,0x000002B0)):
                    for i,b in enumerate(int(val).to_bytes(4,'big')):
                        phys = cpu2._translate((addr+i)&0xFFFFFF, True, False); cpu2.mem[phys&0xFFFFFF]=b
                        for start,bm in cpu2.rom_overlay_dirty.items():
                            p=phys&0xFFFFFF
                            if start<=p<start+len(bm): bm[p-start]=1
            except Exception:
                pass
            disk = _floppy_disk()
            if disk is None:
                return None
            blk = _read_floppy_block0(disk)
            if blk is None:
                return None
            tag, data = blk
            _write_buf(cpu2, 0x01FFF4, tag[:12])
            # [TBD] Load enough boot blocks (ROM would read multiple sectors).
            # Workshop boot needs >80 blocks (vector table at 0x7CB48 observed).
            nblocks = min(400, getattr(disk, 'block_count', 400))
            for i in range(nblocks):
                try:
                    _data = disk.read_block(i)
                except Exception:
                    _data = None
                if _data is None:
                    break
                _write_buf(cpu2, 0x00020000 + i * 512, bytes(_data)[:512])
                # Also mirror to 0x7F000 (bootloader executes there in this path).
                _write_buf(cpu2, 0x0007F000 + i * 512, bytes(_data)[:512])
                # [TBD] Mirror to physical 0x880000 so runtime vector v38
                # (0x881A0C = base+0x1A0C) can resolve to boot-image code.
                # Write directly to physical memory (bypass MMU translation):
                # at this point MMU is active (setup=False) with bootloader-programmed
                # SORG mappings; translating logical 0x880000 aliases to low physical
                # RAM (e.g. 0x8800) and corrupts 0x20000.
                base880 = 0x00880000 + i * 512
                for j, b in enumerate(bytes(_data)[:512]):
                    cpu2.mem[(base880 + j) & 0xFFFFFF] = b
            try:
                del cpu2.pc_hooks[0xFE1C82]
            except Exception:
                pass
            # Skip ROM MOVEM/BSRs; JMP (A2) at FE1C96. Boot block computes its
            # own relocation base from 0x2A8. [TBD]
            return 0x00FE1C96

        if not hasattr(self.cpu, "pc_hooks") or self.cpu.pc_hooks is None:
            self.cpu.pc_hooks = {}
        self.cpu.pc_hooks[0xFE1D70] = hook_fe1d70
        self.cpu.pc_hooks[0xFE1D76] = hook_fe1d70
        # [TBD] Profile/parallel handshake stubs for boot-probe bring-up.
        # FE2132 waits for VIA1 IRB bit 1 set (ready); real handshake not modeled.
        self.cpu.pc_hooks.setdefault(0xFE2132, hook_fe2132)
        self.cpu.pc_hooks.setdefault(0xFE2122, hook_fe2132)
        self.cpu.pc_hooks.setdefault(0xFE211A, hook_fe2132)
        self.cpu.pc_hooks.setdefault(0xFE1A36, hook_fe1a36)
        self.cpu.pc_hooks.setdefault(0xFE1B9A, hook_fe1b9a)
        self.cpu.pc_hooks.setdefault(0xFE1E04, hook_fe1e04)
        self.cpu.pc_hooks.setdefault(0xFE1E72, hook_fe1e72)
        # Install FE1C82 one-shot at setup time (ROM-native FE1B9A no longer does).
        self.cpu.pc_hooks.setdefault(0xFE1C82, hook_fe1c82)

        # [TBD] Workshop boot-runtime I/O poll/wrapper/error-check shims.
        # The 0x88xxxx runtime polls FCD901/FCD902 (IWM/FDC status) via 0x8800AE
        # and wrapper 0x8800CE; incomplete IWM/VIA state causes A6+5 error flag and
        # bailout to ROM FE0084 (error handler 0x8806E8). These are evidence-based
        # bring-up shims; they may need refinement once IWM/6504 semantics exist.
        def hook_8800ae(cpu3, pc3, op3, d3, a3, f3):
            sp = cpu3.a[7] & 0xFFFFFF
            ret = cpu3._read(sp, 4) & 0xFFFFFFFF
            cpu3.a[7] = (cpu3.a[7] + 4) & 0xFFFFFFFF
            return ret
        self.cpu.pc_hooks[0x8800AE] = hook_8800ae
        self.cpu.pc_hooks[0x7F00AE] = hook_8800ae
        # [TBD] Workshop boot-runtime floppy I/O wrapper at 0x8800CE.
        # Real routine programs FCC000/FCD901 and sets A6+5/A6+8 status; our IWM
        # stub is incomplete so it reports error. Shim: mark done/no-error and RTS.
        def hook_8800ce(cpu3, pc3, op3, d3, a3, f3):
            a6 = cpu3.a[6] & 0xFFFFFF
            for off, val in ((5, 0), (8, 1)):  # A6+5=error, A6+8=done
                phys = cpu3._translate((a6 + off) & 0xFFFFFF, True, False)
                cpu3.mem[phys & 0xFFFFFF] = val & 0xFF
                for start, bm in cpu3.rom_overlay_dirty.items():
                    p = phys & 0xFFFFFF
                    if start <= p < start + len(bm):
                        bm[p - start] = 1
            sp = cpu3.a[7] & 0xFFFFFF
            ret = cpu3._read(sp, 4) & 0xFFFFFFFF
            cpu3.a[7] = (cpu3.a[7] + 4) & 0xFFFFFFFF
            return ret
        self.cpu.pc_hooks[0x8800CE] = hook_8800ce
        self.cpu.pc_hooks[0x7F00CE] = hook_8800ce

        # [TBD] 880CF8 is a fatal boot-error reporter (does I/O then JMP FE0084).
        # For bring-up, skip the fatal report and return to caller as if handled.
        # Caller pushes 1 word arg; 880CF8 normally cleans it (ADDQ #2,A7) before JMP(A0).
        def hook_880cf8(cpu3, pc3, op3, d3, a3, f3):
            sp = cpu3.a[7] & 0xFFFFFF
            ret = cpu3._read(sp, 4) & 0xFFFFFFFF
            # pop return addr + 1 word caller arg
            cpu3.a[7] = (cpu3.a[7] + 6) & 0xFFFFFFFF
            return ret
        self.cpu.pc_hooks[0x880CF8] = hook_880cf8
        self.cpu.pc_hooks[0x7F0CF8] = hook_880cf8

        # [TBD] Workshop boot-runtime post-I/O validation expects A5-relative
        # globals (DB56/DB5A) to reflect a successful read. Our 8800CE shim
        # skips real I/O so DB56 stays -1. Patch stack value so the store at
        # 882544 writes a sane DB56 (1 < DB5A).
        def hook_882544(cpu3, pc3, op3, d3, a3, f3):
            sp = cpu3.a[7] & 0xFFFFFF
            # MOVE.L (A7)+,$DB56(A5) will pop this; make it 1
            val = 1
            for i,b in enumerate(((val>>24)&0xFF,(val>>16)&0xFF,(val>>8)&0xFF,val&0xFF)):
                phys = cpu3._translate((sp+i) & 0xFFFFFF, True, False)
                cpu3.mem[phys & 0xFFFFFF] = b
                for start, bm in cpu3.rom_overlay_dirty.items():
                    p = phys & 0xFFFFFF
                    if start <= p < start + len(bm):
                        bm[p - start] = 1
            return None  # execute original instruction
        self.cpu.pc_hooks[0x882544] = hook_882544
        self.cpu.pc_hooks[0x7F2544] = hook_882544

        # [TBD] Boot runtime stores I/O results through frame pointers that are
        # uninitialized because 880CF8/fake I/O skipped real setup. Guard the
        # store at 881360 (MOVE.W D0,(A0)) when A0 is an obviously bad pointer.
        def hook_881360(cpu3, pc3, op3, d3, a3, f3):
            a0 = cpu3.a[0] & 0xFFFFFF
            if a0 >= 0x900000 or a0 < 0x2000:
                return (pc3 + 2) & 0xFFFFFF  # skip store
            return None
        self.cpu.pc_hooks[0x881360] = hook_881360
        self.cpu.pc_hooks[0x7F1360] = hook_881360

        # [TBD] Bootloader copy loop at 20581A copies (A2)+ -> (A1)+ until A2>D0.
        # When source/end pointers are bogus (uninitialized), it loops forever and
        # trashes memory. Bail out by forcing A2 past D0.
        def hook_20581a(cpu3, pc3, op3, d3, a3, f3):
            a2 = cpu3.a[2] & 0xFFFFFFFF
            d0 = cpu3.d[0] & 0xFFFFFFFF
            # if pointers look bogus/high, force loop exit
            if a2 > 0x00FFFFFF or d0 > 0x00FFFFFF:
                cpu3.a[2] = (d0 + 4) & 0xFFFFFFFF
            return None
        self.cpu.pc_hooks[0x20581A] = hook_20581a

        # [TBD] 882926 is 32-bit signed divide (D0/D1). Uninitialized disk
        # parameter structs can pass divisor=0 (observed $8(A3)=0 at 881356).
        # Patch divisor to 0x200 (plausible block size) instead of returning 0
        # to avoid both traps and zero-result loops.
        def hook_882926(cpu3, pc3, op3, d3, a3, f3):
            if (cpu3.d[1] & 0xFFFFFFFF) == 0:
                cpu3.d[1] = 0x200
            return None
        self.cpu.pc_hooks[0x882926] = hook_882926
        self.cpu.pc_hooks[0x7F2926] = hook_882926

        # [TBD] 880E40 uses -4(A5) as a table pointer and writes divide results.
        # Observed -4(A5)=0xA840DC which aliases MMU handler (A84000->phys 0x2800)
        # and corrupts it. Redirect to scratch RAM.
        def hook_880e40(cpu3, pc3, op3, d3, a3, f3):
            a5 = cpu3.a[5] & 0xFFFFFF
            ptr_addr = (a5 - 4) & 0xFFFFFF
            ptr = cpu3._read(ptr_addr, 4) & 0xFFFFFFFF
            if 0x00A84000 <= ptr <= 0x00A87FFF:
                val = 0x00090000
                for i,b in enumerate(((val>>24)&0xFF,(val>>16)&0xFF,(val>>8)&0xFF,val&0xFF)):
                    phys = cpu3._translate((ptr_addr+i) & 0xFFFFFF, True, False)
                    cpu3.mem[phys & 0xFFFFFF] = b
                    for start, bm in cpu3.rom_overlay_dirty.items():
                        p = phys & 0xFFFFFF
                        if start <= p < start + len(bm):
                            bm[p - start] = 1
            return None
        self.cpu.pc_hooks[0x880E40] = hook_880e40
        self.cpu.pc_hooks[0x7F0E40] = hook_880e40

        # [TBD] Also fix A5-4 when in bootloader range (881A0C is hot).
        def hook_fix_a5_table_ptr(cpu3, pc3, op3, d3, a3, f3):
            a5 = cpu3.a[5] & 0xFFFFFF
            if 0x70000 <= a5 <= 0x80000:
                ptr_addr = (a5 - 4) & 0xFFFFFF
                ptr = cpu3._read(ptr_addr, 4) & 0xFFFFFFFF
                if 0x00A84000 <= ptr <= 0x00A87FFF:
                    val = 0x00090000
                    for i,b in enumerate(((val>>24)&0xFF,(val>>16)&0xFF,(val>>8)&0xFF,val&0xFF)):
                        phys = cpu3._translate((ptr_addr+i) & 0xFFFFFF, True, False)
                        cpu3.mem[phys & 0xFFFFFF] = b
            return None
        # Don't override if something else is there; just setdefault
        self.cpu.pc_hooks.setdefault(0x881A0C, hook_fix_a5_table_ptr)
        self.cpu.pc_hooks.setdefault(0x7F1A0C, hook_fix_a5_table_ptr)

    def install_floppy_boot_shortcut(self) -> None:
        """Bring-up shortcut [TBD]: force FE1B9A to boot floppy immediately.

        Bypasses ROM device-scan/menu path (non-ROM-native). Use only when a
        direct boot shortcut is needed; prefer ROM-native FE1B9A + FE1C82 hooks.
        """
        if not hasattr(self.cpu, "pc_hooks") or self.cpu.pc_hooks is None:
            self.cpu.pc_hooks = {}
        def _rts(cpu):
            sp = cpu.a[7] & 0xFFFFFF
            ret = cpu._read(sp, 4) & 0xFFFFFFFF
            cpu.a[7] = (cpu.a[7] + 4) & 0xFFFFFFFF
            return ret
        def hook(cpu, pc, op, d, a, f):
            floppy = getattr(self, "floppy", None)
            disk = getattr(floppy, "disk", None) or floppy
            if disk is None or not hasattr(disk, "read_block"):
                f[0]=0; f[1]=0; f[2]=0; f[3]=1
                return _rts(cpu)
            # ensure FE1C82 one-shot exists
            self.install_floppy_boot_stub() if 0xFE1C82 not in cpu.pc_hooks else None
            d[6] = (d[6] + 1) & 0xFFFFFFFF
            cpu.a[7] = (cpu.a[7] + 4) & 0xFFFFFFFF
            f[0]=0; f[1]=1; f[2]=0; f[3]=0
            return 0xFE1C6C
        self.cpu.pc_hooks[0xFE1B9A] = hook

    def dump_mem(self, addr: int, length: int = 64) -> bytes:
        a = addr & 0xFFFFFF
        end = min(len(self.bus), a + max(0, length))
        return bytes(self.bus[a:end])
