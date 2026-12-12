#!/usr/bin/env python3
"""bench-mmu.py - cost of a Lisa MMU lookup in the Python reference model
(roadmap step 253): LisaMMU.translate as it is (a list of 4 x 128
SegmentReg objects), against the same lookup through a dict keyed by
(context, segment) and through one flat list of (SORG, SLIM) tuples.

    python3 -I scripts/bench-mmu.py [N]

The Pascal core's lookup (an array, pascal/src/lisammu.pas) is timed by
build/mmutest --bench.

Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import LisaMMU  # noqa: E402

N = int(sys.argv[1]) if len(sys.argv) > 1 else 300000
ADDRS = [(i * 4099) & 0xFFFFFE for i in range(N)]


def timed(name, fn):
    t0 = time.perf_counter()
    total = 0
    for a in ADDRS:
        total += fn(a)
    dt = time.perf_counter() - t0
    print(f"{name:<34} {dt * 1e9 / N:8.1f} ns/lookup  (checksum {total & 0xFFFFFFFF:08x})")
    return dt


mmu = LisaMMU(setup=False)
for seg in range(128):
    mmu.set_regs(0, seg, sorg=seg * 0x100, slim=0x0700)

as_dict = {(c, s): mmu.get_regs(c, s) for c in range(4) for s in range(128)}
as_flat = [mmu.get_regs(c, s) for c in range(4) for s in range(128)]


def core(sorg, slim, a):
    # The memory-segment path of LisaMMU.translate, without the checks
    # that do not depend on how the maps are stored.
    limit = slim & 0xFF
    page = (a >> 9) & 0xFF
    if limit and page >= (-limit) & 0xFF:
        raise RuntimeError
    return (((sorg & 0xFFF) << 9) + (a & 0x1FFFF)) & 0x1FFFFF


def by_dict(a):
    sorg, slim = as_dict[(0, (a >> 17) & 0x7F)]
    return core(sorg, slim, a)


def by_flat(a):
    sorg, slim = as_flat[(a >> 17) & 0x7F]
    return core(sorg, slim, a)


def by_objects(a):
    r = mmu.contexts[0][(a >> 17) & 0x7F]
    return core(r.sorg, r.slim, a)


print(f"{N} lookups, all 128 segments mapped read/write")
timed("LisaMMU.translate (whole call)", lambda a: mmu.translate(a, supervisor=True))
timed("lookup: list of SegmentReg (now)", by_objects)
timed("lookup: dict[(ctx, seg)]", by_dict)
timed("lookup: flat list ctx*128+seg", by_flat)
