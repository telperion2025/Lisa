"""Trace Lisa boot ROM execution (M2 debug scaffold).

Usage:
  python3 -m lisa_emu.tools.rom_boot_trace --lo images/roms/lisa/lisa2_boot_lo_H.bin --hi images/roms/lisa/lisa2_boot_hi_H.bin --base 0xFE0000 --steps 50
"""
from __future__ import annotations

import argparse
from pathlib import Path

from lisa_emu.machine import Machine


def main() -> int:
    """Loads the two halves of a boot ROM, runs the number of steps, and
    prints a line for each with the registers that matter most."""
    ap = argparse.ArgumentParser()
    ap.add_argument('--lo', required=True)
    ap.add_argument('--hi', required=True)
    ap.add_argument('--base', default='0xFE0000')
    ap.add_argument('--steps', type=int, default=50)
    ap.add_argument('--model', default='lisa2')
    ap.add_argument('--bootstrap-seg126', action='store_true',
                    help='Preload seg126 sorg=0 slim=0x0901 (observed ROM H expectation)')
    ap.add_argument('--cops-bytes', default='',
                    help='Hex bytes to pre-queue as COPS->VIA2 input (e.g. "00,00,00,80,24")')
    args = ap.parse_args()

    base = int(args.base, 0)
    m = Machine(args.model, use_mmu=True)
    m.mmu.setup = True
    # The first descriptor that the ROM would write by itself.
    if args.bootstrap_seg126:
        m.mmu.set_regs(0, 126, sorg=0x0000, slim=0x0901)
    img = m.load_boot_rom_pair(args.lo, args.hi, base=base)
    # mirror ROM at 0 for reset vectors and ROM-data aliasing (MMU-off).
    # [TBD] refine with proper ROM/RAM overlay model.
    m.mirror_rom(img, addr=0)
    ssp, pc = m.reset_vectors()

    # Bytes that the keyboard processor should appear to have sent.
    if args.cops_bytes.strip():
        raw = args.cops_bytes.replace(',', ' ').replace('0x', ' ').split()
        m.io.push_cops_bytes(int(x, 16) for x in raw)
        print(f"COPS queued bytes: {[hex(b) for b in m.io.via2.input_queue]}")
    print(f"ROM={Path(args.lo).name}+{Path(args.hi).name} base={base:#x} SSP={ssp:#x} PC={pc:#x}")

    # Run, and then print what was collected.
    records = m.run_trace(pc, max_steps=args.steps, ssp=ssp)
    for i, r in enumerate(records):
        if 'event' in r:
            print(f"--- {r['event']}: {r['reason']}: {r['detail']}")
            continue
        setup = r.get('mmu_setup')
        ctx = r.get('mmu_ctx')
        mmu = f" mmu={int(setup)}/{ctx}" if setup is not None else ""
        print(f"{i:4d} {r['pc']:06x} {r['op']:04x}  {r['text']:<40} A7={r['a7']:06x} D0={r['d0']:08x} SR={r['sr']:04x}{mmu}")
    # What the program did with the hardware, the last 200 entries.
    if m.io.log:
        print('--- IO LOG ---')
        for e in m.io.log[-200:]:
            print(e)
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
