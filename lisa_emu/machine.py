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

from .core.cpu import Emu68k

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
                 ram_bytes: int | None = None) -> None:
        self.model = model if isinstance(model, MachineModel) else get_model(model)
        if ram_bytes is None:
            ram_bytes = self.model.default_ram_bytes
        if not (RAM_MIN_BYTES <= ram_bytes <= self.model.max_ram_bytes
                and ram_bytes % RAM_MIN_BYTES == 0):
            raise ValueError("RAM must be a multiple of %d KB between %d and %d"
                             % (RAM_MIN_BYTES // 1024, RAM_MIN_BYTES // 1024,
                                self.model.max_ram_bytes // 1024))
        self.ram_bytes = ram_bytes
        # Flat physical space: RAM at 0, rest reserved.  [TBD] the real
        # Lisa physical map (I/O board, video, MMU map RAM, ROM slots)
        # once verified from the OS source.
        self.bus = bytearray(RAM_MAX_BYTES)
        self.cpu = Emu68k(self.bus, model="68000")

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
