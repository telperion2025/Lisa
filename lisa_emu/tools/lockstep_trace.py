"""Per-step boot trace for lockstep comparison with the Free Pascal port.

Builds the same machine as `cloader_trace` (ROM H, Workshop 3.0 disk, the
floppy boot stubs, the loader IWM poll stub, the COPS ready-line shim and the
three boot-forcing hooks), without its observation hooks, and prints one
line per step before the step runs:

    <pc:6> <op:4> d0..d7 a0..a7 (8 hex digits each) <sr:4> <ctx> <setup>

`build/lisarun --trace` prints the same lines; `pascal/tests/lockstep.py`
(`make lockstep`) runs both and reports the first difference.

    PYTHONPATH=. python3 -m lisa_emu.tools.lockstep_trace --steps 100000
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

from ..io.sony_disk import SonyDisk, load_sony_image
from ..machine import Machine

ROM_DIR = Path("images/roms/lisa")
DEFAULT_DISK = Path.home() / "mirrors/bitsavers-lisa/bits/workshop_3.0/688-0036_Pascal_Workshop_3.0_1.dc42"


def build_machine(disk_path: str | Path = DEFAULT_DISK, forcing: bool = True) -> tuple[Machine, int, int]:
    """Builds the Lisa for the comparison. Returns it with the stack pointer
    and the address to start at. forcing puts in the hooks that go straight to
    booting from the floppy."""
    m = Machine("lisa2", use_mmu=True)
    m.mmu.setup = True
    img = m.load_boot_rom_pair(ROM_DIR / "lisa2_boot_lo_H.bin",
                               ROM_DIR / "lisa2_boot_hi_H.bin", base=0xFE0000)
    m.mirror_rom(img, addr=0)
    ssp, pc = m.reset_vectors()
    if disk_path:
        m.floppy = SonyDisk(load_sony_image(disk_path))
    m.install_profile_boot_stub()
    m.install_floppy_boot_stub()
    m.install_loader_iwm_poll_stub()
    if forcing:
        m.io.via2.cops_ready_stub = True  # [TBD] until COPS is modeled
        hooks = m.cpu.pc_hooks
        # Skip a test in the ROM by giving the answer 1.
        hooks[0xFE0AE2] = lambda cpu, pc_, op, d, a, f: d.__setitem__(0, 1)
        forced = {"done": False}

        def force_boot(cpu, pc_, op, d, a, f):
            """Once: go to the ROM's boot code instead of the startup menu."""
            if forced["done"]:
                return None
            forced["done"] = True
            return 0x00FE16E6

        def force_floppy_sel(cpu, pc_, op, d, a, f):
            """Choose the floppy drive as the startup device."""
            cpu.d[0] = (cpu.d[0] & 0xFFFFFF00) | 1
            cpu.mem[0x01B3] = 1
            return None

        hooks[0xFE2DC6] = force_boot
        hooks[0xFE1754] = force_floppy_sel
    return m, ssp, pc


def main() -> int:
    """The command line."""
    ap = argparse.ArgumentParser()
    ap.add_argument("--steps", type=int, default=8_000_000)
    ap.add_argument("--disk", default=str(DEFAULT_DISK))
    ap.add_argument("--no-forcing", action="store_true")
    args = ap.parse_args()

    # The lines are collected and written in blocks, because writing each one
    # would cost more time than the emulation.
    m, ssp, pc = build_machine(args.disk, forcing=not args.no_forcing)
    mmu = m.mmu
    out = sys.stdout
    buf: list[str] = []
    fmt = "%06X %04X " + " ".join(["%08X"] * 16) + " %04X %d %d"

    def cb(pc_, op, cpu):
        """Runs before every instruction and adds its line."""
        d = cpu.d
        a = cpu.a
        buf.append(fmt % (pc_ & 0xFFFFFF, op,
                          d[0] & 0xFFFFFFFF, d[1] & 0xFFFFFFFF, d[2] & 0xFFFFFFFF, d[3] & 0xFFFFFFFF,
                          d[4] & 0xFFFFFFFF, d[5] & 0xFFFFFFFF, d[6] & 0xFFFFFFFF, d[7] & 0xFFFFFFFF,
                          a[0] & 0xFFFFFFFF, a[1] & 0xFFFFFFFF, a[2] & 0xFFFFFFFF, a[3] & 0xFFFFFFFF,
                          a[4] & 0xFFFFFFFF, a[5] & 0xFFFFFFFF, a[6] & 0xFFFFFFFF, a[7] & 0xFFFFFFFF,
                          cpu.sr & 0xFFFF, mmu.context & 3, int(mmu.setup)))
        if len(buf) >= 4096:
            out.write("\n".join(buf))
            out.write("\n")
            buf.clear()

    # Say at the end why it stopped, but not in the output that is compared.
    reason = "step limit"
    try:
        m.cpu.run(pc, max_steps=args.steps, trace_cb=cb, ssp=ssp)
        reason = "returned"
    # The reader has seen enough and closed the pipe.
    except BrokenPipeError:
        return 0
    except Exception as e:  # report and stop, as run_trace does
        reason = f"{type(e).__name__}: {e}"
    try:
        if buf:
            out.write("\n".join(buf))
            out.write("\n")
        out.flush()
    except BrokenPipeError:
        return 0
    print(f"python stopped: {reason}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
