"""Reproducible `CLOADER` called-address trace for Lisa Pascal Workshop.

Stops when `CLOAD_LLD → 0x7F768` has loaded `A1=called_address`
(default `0x520408`); records called address bytes, registers/frame/globals,
`FINDSPAR`, FE1D76 reads, memcpy, MMU scratch. Does not patch boot path.

    PYTHONPATH=. python3 -m lisa_emu.tools.cloader_trace \
      --disk ~/mirrors/bitsavers-lisa/bits/workshop_3.0/688-0036_Pascal_Workshop_3.0_1.dc42 \
      --out cloader_trace.json
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path
from typing import Any

from ..io.sony_disk import address_to_block, load_sony_image, SonyDisk
from ..machine import Machine

ROM_DIR = Path("images/roms/lisa")
DEFAULT_DISK = Path.home() / "mirrors/bitsavers-lisa/bits/workshop_3.0/688-0036_Pascal_Workshop_3.0_1.dc42"

CLOAD_LLD = 0x8088C
FINDSPAR = 0x7FE26
FINDSPAR_RET = 0x808FA
TRAMPOLINE = 0x7F768
TRAMPOLINE_CALLED = TRAMPOLINE + 4      # 0x7F76C JSR (A1), A1 already loaded
CALLED_ADDRESS_PUSH = 0x80900           # CLOAD_LLD MOVE.L D0,-(A7)
CALLED_ADDRESS_CALL = 0x80902           # CLOAD_LLD JSR 0x7F768
CALLED_ADDRESS_RET = 0x80906


def m24(v: int) -> int:
    return v & 0xFFFFFF


def r8(cpu, addr: int) -> int:
    try:
        return cpu._read(m24(addr), 1) & 0xFF
    except Exception:
        return 0


def r16(cpu, addr: int) -> int:
    try:
        return cpu._read(m24(addr), 2) & 0xFFFF
    except Exception:
        return 0


def r32(cpu, addr: int) -> int:
    try:
        return cpu._read(m24(addr), 4) & 0xFFFFFFFF
    except Exception:
        return 0


def translate(cpu, addr: int, write: bool = False, fetch: bool = False) -> int:
    try:
        return m24(cpu._translate(m24(addr), write, fetch))
    except Exception:
        return m24(addr)


def mem_phys(m: Machine, phys: int, n: int) -> list[int]:
    p = m24(phys)
    return [m.cpu.mem[(p + i) & 0xFFFFFF] for i in range(n)]


def hx(v: int, bits: int = 32) -> str:
    width = bits // 4
    return f"0x{v & ((1 << bits) - 1):0{width}X}"


def regs(cpu) -> dict[str, Any]:
    d = [x & 0xFFFFFFFF for x in getattr(cpu, "d", [0] * 8)]
    a = [x & 0xFFFFFFFF for x in getattr(cpu, "a", [0] * 8)]
    return {
        "D": {f"D{i}": hx(x) for i, x in enumerate(d)},
        "A": {f"A{i}": hx(x, 24) for i, x in enumerate(a)},
        "A7_SP": hx(a[7], 24),
        "SR": hx(getattr(cpu, "sr", 0), 16),
        "PC": hx(getattr(cpu, "pc", 0), 24),
    }


def frame(cpu) -> dict[str, Any]:
    a6 = m24(cpu.a[6])
    out: dict[str, Any] = {"A6": hx(a6, 24)}
    for off in (-48, -40, -34, -32, -28, -26, -24, -22, -20, -18, -16, -14, -12, -10, -8, -7, -6, -4, -2, 8, 12, 14, 16, 18, 20, 22, 24, 28, 32, 34):
        addr = m24(a6 + off)
        out[str(off)] = {
            "addr": hx(addr, 24),
            "byte": hx(r8(cpu, addr), 8),
            "word": hx(r16(cpu, addr), 16),
            "long": hx(r32(cpu, addr)),
        }
    return out


def globals_snapshot(cpu) -> dict[str, Any]:
    a5 = m24(cpu.a[5])
    a4 = r32(cpu, a5 - 626) & 0xFFFFFF
    out: dict[str, Any] = {"A5": hx(a5, 24)}

    def word(name: str, addr: int) -> None:
        out[name] = {"addr": hx(addr & 0xFFFFFF, 24), "value": hx(r16(cpu, addr), 16)}

    def long(name: str, addr: int) -> None:
        out[name] = {"addr": hx(addr & 0xFFFFFF, 24), "value": hx(r32(cpu, addr))}

    long("*0x7EC6E", 0x7EC6E)
    word("*(A5-178)", a5 - 178)
    long("A5-4", a5 - 4)
    long("A5-626", a5 - 626)
    long("*A4_pointed_by_A5-626", a4)
    long("A5-378", a5 - 378)
    long("A5-570", a5 - 570)
    # Packed-stream state.
    long("A5-9354", a5 - 9354)
    word("A5-9380", a5 - 9380)
    long("A5-9386", a5 - 9386)
    word("A5-9414", a5 - 9414)
    long("A5-9384", a5 - 9384)
    long("A5-9382", a5 - 9382)
    long("A5-9416", a5 - 9416)
    long("A5-9418", a5 - 9418)
    return out


def mmu_tuple(mmu) -> tuple[bool, int, list[list[tuple[int, int]]]] | None:
    if mmu is None:
        return None
    return (
        bool(mmu.setup),
        int(getattr(mmu, "context", 0)),
        [[(s.sorg, s.slim) for s in ctx] for ctx in mmu.contexts],
    )


def mmu_diff(snap_before, snap_after) -> list[dict[str, Any]]:
    if not snap_before or not snap_after:
        return []
    out = []
    for ci, (old_ctx, new_ctx) in enumerate(zip(snap_before[2], snap_after[2])):
        for segno, (old, new) in enumerate(zip(old_ctx, new_ctx)):
            if old != new:
                out.append({
                    "context": ci,
                    "seg": segno,
                    "seg_logical_base": hx(segno << 17, 24),
                    "old_sorg_slim": list(old),
                    "new_sorg_slim": list(new),
                    "sorg": new[0],
                    "slim": new[1],
                    "sorg_times_512": hx(new[0] * 512, 24),
                })
    return out


def called_address_snapshot(m: Machine, cpu, called_address: int) -> dict[str, Any]:
    logical = m24(called_address)
    physical = translate(cpu, logical, False, True)
    called_bytes = mem_phys(m, physical, 32)
    pre_bytes = mem_phys(m, physical - 32, 32)
    segno = (logical >> 17) & 0x7F
    offset_in_seg = logical & 0x1FFFF
    mmu = m.mmu
    sreg = mmu.contexts[mmu.current_context()][segno] if mmu else None
    sorg = sreg.sorg if sreg else 0
    slim = sreg.slim if sreg else None
    scratch_base = (sorg * 512) & 0xFFFFFF
    a6 = m24(cpu.a[6])
    minus14 = r32(cpu, a6 - 14)
    d5 = cpu.d[5] & 0xFFFFFFFF
    d7 = cpu.d[7] & 0xFFFFFFFF
    printable = "".join(chr(x & 0x7F) if chr(x & 0x7F).isprintable() else "." for x in called_bytes)

    return {
        "A1_called_address": hx(logical, 24),
        "A1_called_address_physical": hx(physical, 24),
        "A0_return_continuation": hx(m24(cpu.a[0]), 24),
        "called_address_first_32_bytes_hex": bytes(called_bytes).hex(),
        "called_address_first_32_bytes_printable": printable,
        "called_address_pre32_bytes_hex": bytes(pre_bytes).hex(),
        "called_address_first_32_bytes_all_zero": called_bytes == [0] * 32,
        "called_routine_name": None,  # no reliable name marker at called address verified
        "called_routine_name_before_called_address": None,  # printable scan alone isn't verified
        "D4": hx(cpu.d[4] & 0xFFFFFFFF),
        "D5": hx(d5),
        "D6": hx(cpu.d[6] & 0xFFFFFFFF),
        "D7": hx(d7),
        "D5_plus_8": hx(d5 + 8, 24),
        "D7_times_0x20000": hx(d7 * 0x20000),
        "-14(A6)": hx(minus14),
        "-14(A6)_plus_8": hx(minus14 + 8, 24),
        "A1_matches_-14(A6)+8": m24(minus14 + 8) == logical,
        "called_address_offset_in_segment": hx(offset_in_seg, 24),
        "called_address_offset_X": hx(offset_in_seg, 24),
        "D5_plus_8_matches_A1_offset": m24(d5 + 8) == m24(logical - (d7 * 0x20000)),
        "segno": segno,
        "seg_logical_base": hx(segno << 17, 24),
        "sorg": sorg,
        "slim": slim,
        "sorg_times_512": hx(scratch_base, 24),
        "FINDSPAR_sorg_slim": {"sorg": sorg, "slim": slim, "sorg_times_512": hx(scratch_base, 24)},
        "scratch_base_physical": hx(scratch_base, 24),
        "physical_equals_scratch_base_plus_called_address_offset_in_segment": physical == ((scratch_base + offset_in_seg) & 0xFFFFFF),
    }


def run_cloader_trace(
    disk_path: str | Path = DEFAULT_DISK,
    called_address: int = 0x520408,
    max_steps: int = 8_000_000,
    include_events: bool = True,
) -> dict[str, Any]:
    called_address &= 0xFFFFFF
    m = Machine("lisa2", use_mmu=True)
    m.mmu.setup = True
    img = m.load_boot_rom_pair(
        str(ROM_DIR / "lisa2_boot_lo_H.bin"),
        str(ROM_DIR / "lisa2_boot_hi_H.bin"),
        base=0xFE0000,
    )
    m.mirror_rom(img, addr=0)
    ssp, pc = m.reset_vectors()
    m.floppy = SonyDisk(load_sony_image(disk_path))

    m.install_profile_boot_stub()
    m.install_floppy_boot_stub()
    m.install_rom_memtest_skip()
    m.install_rom_lowmem_write_guard()
    m.install_io_segment_map_stub()
    m.install_boot_globals_sanity_stub()

    hooks = m.cpu.pc_hooks if m.cpu.pc_hooks is not None else {}
    m.cpu.pc_hooks = hooks
    hooks[0xFE0AE2] = lambda cpu, pc_, op, d, a, f: d.__setitem__(0, 1)
    forced = {"done": False}

    def force_boot(cpu, pc_, op, d, a, f):
        if forced["done"]:
            return None
        forced["done"] = True
        return 0x00FE16E6

    hooks[0xFE2DC6] = force_boot

    def force_floppy_sel(cpu, pc_, op, d, a, f):
        cpu.d[0] = (cpu.d[0] & 0xFFFFFF00) | 1
        cpu.mem[0x01B3] = 1
        return None

    hooks[0xFE1754] = force_floppy_sel

    events: list[dict[str, Any]] = []
    findspar_calls: list[dict[str, Any]] = []
    findspar_diffs: list[dict[str, Any]] = []
    fe1d76_reads: list[dict[str, Any]] = []
    memcpy_calls: list[dict[str, Any]] = []
    called_address_events: list[dict[str, Any]] = []

    def emit(kind: str, **data: Any) -> None:
        if include_events:
            events.append({"kind": kind, **data})

    def h_checkpoint(name: str):
        def h(cpu, pc_, op, d, a, f):
            emit(name, regs=regs(cpu), frame=frame(cpu), globals=globals_snapshot(cpu))
            return None
        return h

    hooks[CLOAD_LLD] = h_checkpoint("CLOAD_LLD.entry")
    hooks[0x808A6] = h_checkpoint("CLOAD_LLD.0x808A6")
    hooks[0x808CC] = h_checkpoint("CLOAD_LLD.0x808CC")
    hooks[0x808EC] = h_checkpoint("CLOAD_LLD.0x808EC")
    hooks[CALLED_ADDRESS_PUSH] = h_checkpoint("CLOAD_LLD.before_push_called_address")

    def h_called_address_call(cpu, pc_, op, d, a, f):
        sp = m24(cpu.a[7])
        called_on_stack = r32(cpu, sp) & 0xFFFFFFFF
        rec = {
            "called_address_on_stack": hx(called_on_stack, 24),
            "regs": regs(cpu),
            "frame": frame(cpu),
            "globals": globals_snapshot(cpu),
        }
        called_address_events.append(rec)
        emit("CLOAD_LLD.before_call", **rec)
        return None

    hooks[CALLED_ADDRESS_CALL] = h_called_address_call
    hooks[CALLED_ADDRESS_RET] = h_checkpoint("CLOAD_LLD.return")

    fsp = {"for_cload_llD": False, "snap_before": None}
    existing_findspar_hook = hooks.get(FINDSPAR)

    def h_findspar(cpu, pc_, op, d, a, f):
        sp = m24(cpu.a[7])
        ret = r32(cpu, sp) & 0xFFFFFFFF
        fsp["for_cload_llD"] = ret == FINDSPAR_RET
        fsp["snap_before"] = mmu_tuple(m.mmu)
        rec = {
            "return_address": hx(ret),
            "regs": regs(cpu),
            "frame": frame(cpu),
            "globals": globals_snapshot(cpu),
        }
        findspar_calls.append(rec)
        emit("FINDSPAR.entry", **rec)
        result = existing_findspar_hook(cpu, pc_, op, d, a, f) if existing_findspar_hook else None
        return result

    hooks[FINDSPAR] = h_findspar
    hooks[TRAMPOLINE] = h_checkpoint("trampoline.entry")
    hooks[TRAMPOLINE + 2] = h_checkpoint("trampoline.before_A1_load")  # actual `0x7F76A`
    hooks[TRAMPOLINE_CALLED] = h_checkpoint("trampoline.before_JSR_A1")

    existing_rte = hooks.get(0xA840DA)

    def h_rte(cpu, pc_, op, d, a, f):
        result = existing_rte(cpu, pc_, op, d, a, f) if existing_rte else None
        if fsp.get("for_cload_llD"):
            diffs = mmu_diff(fsp.get("snap_before"), getattr(m, "_a84000_mmu_desired", None))
            findspar_diffs.extend(diffs)
            emit("FINDSPAR.mmu_diff", diffs=diffs)
            fsp["for_cload_llD"] = False
        return result

    hooks[0xA840DA] = h_rte

    old_fe1d76 = hooks.get(0xFE1D76)
    find_pos = {"active": False, "arg": None}
    hooks[0x8152A] = lambda cpu, pc_, op, d, a, f: find_pos.update(active=True, arg=r32(cpu, m24(cpu.a[6]) + 8)) or None
    hooks[0x815A6] = lambda cpu, pc_, op, d, a, f: find_pos.update(active=False) or None

    def h_fe1d76(cpu, pc_, op, d, a, f):
        a1 = m24(cpu.a[1])
        a2 = m24(cpu.a[2])
        d1 = cpu.d[1] & 0xFFFFFFFF
        sector = (d1 >> 8) & 0xFF
        track = d1 & 0xFF
        try:
            src = getattr(m.floppy, "image", m.floppy)
            sides = getattr(src, "sides", 1)
            block: int | str = address_to_block(0, track, sector, sides=sides)
        except Exception as e:
            block = f"err:{e}"
        rec = {
            "a1": hx(a1, 24),
            "a1_phys": hx(translate(cpu, a1), 24),
            "a2": hx(a2, 24),
            "a2_phys": hx(translate(cpu, a2), 24),
            "d1": hx(d1),
            "d1_sector": sector,
            "d1_track": track,
            "d1_side": 0,
            "block": block,
            "find_pos_active": find_pos["active"],
            "find_pos_arg": find_pos.get("arg"),
        }
        fe1d76_reads.append(rec)
        emit("FE1D76.read", **rec)
        result = old_fe1d76(cpu, pc_, op, d, a, f) if old_fe1d76 else None
        return result

    hooks[0xFE1D76] = h_fe1d76
    hooks[0xFE1D70] = h_fe1d76

    def h_memcpy(cpu, pc_, op, d, a, f):
        a0 = m24(a[0])
        a1 = m24(a[1])
        ln = d[4] & 0xFFFFFFFF
        rec = {
            "dest": hx(a0, 24),
            "source": hx(a1, 24),
            "len": ln,
            "dest_phys": hx(translate(cpu, a0, True, False), 24),
            "source_phys": hx(translate(cpu, a1), 24),
            "dest_intersects_called_address": a0 <= called_address < a0 + ln,
        }
        memcpy_calls.append(rec)
        emit("memcpy.loaded", **rec)
        return None

    hooks[0x7F78A] = h_memcpy

    stop: dict[str, Any] = {"reason": "step_limit"}
    last_pc = [0]

    def trace_cb(pc_, op, cpu):
        p = m24(pc_)
        last_pc[0] = p
        if p == TRAMPOLINE_CALLED:
            a1 = m24(cpu.a[1])
            a0 = m24(cpu.a[0])
            if a1 == called_address:
                stop.clear()
                stop.update({
                    "reason": "called_address_loaded_before_JSR_A1",
                    "pc": hx(p, 24),
                    "A1": hx(a1, 24),
                    "A0": hx(a0, 24),
                })
                emit("called_address_match", regs=regs(cpu))
                raise StopIteration

    try:
        m.cpu.run(pc & 0xFFFFFF, max_steps=max_steps, trace_cb=trace_cb, ssp=ssp)
    except StopIteration:
        pass
    except Exception as e:
        stop["reason"] = "error"
        stop["error"] = str(e)

    called_snapshot = called_address_snapshot(m, m.cpu, called_address)
    stop["last_pc"] = hx(last_pc[0], 24)
    return {
        "repro": {
            "machine": "lisa2",
            "rom": ["images/roms/lisa/lisa2_boot_lo_H.bin", "images/roms/lisa/lisa2_boot_hi_H.bin"],
            "disk": str(disk_path),
            "called_address_target": hx(called_address, 24),
            "max_steps": max_steps,
            "bring_up": "Pascal Workshop ROM-native forced-floppy; current [TBD] stubs; no boot patching",
        },
        "stop": stop,
        "called_address_snapshot_at_end": called_snapshot,
        "called_address_snapshot_at_call": called_snapshot if stop.get("reason") == "called_address_loaded_before_JSR_A1" else None,
        "called_address_events_tail": called_address_events[-5:],
        "registers_at_end": regs(m.cpu),
        "frame_at_end": frame(m.cpu),
        "globals_at_end": globals_snapshot(m.cpu),
        "findspar_calls_tail": findspar_calls[-20:],
        "findspar_scratch_mmu_diffs": findspar_diffs,
        "findspar_sorg_slim": called_snapshot.get("FINDSPAR_sorg_slim"),
        "fe1d76_reads_count": len(fe1d76_reads),
        "fe1d76_reads_tail": fe1d76_reads[-100:],
        "memcpy_calls_count": len(memcpy_calls),
        "memcpy_calls_tail": memcpy_calls[-50:],
        "events": events if include_events else [],
    }


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--disk", type=Path, default=DEFAULT_DISK)
    ap.add_argument("--called-address", type=lambda s: int(s, 0), default=0x520408)
    ap.add_argument("--max-steps", type=int, default=8_000_000)
    ap.add_argument("--out", type=Path, default=Path("cloader_trace.json"))
    ap.add_argument("--no-events", action="store_true")
    ns = ap.parse_args(argv)
    result = run_cloader_trace(ns.disk, ns.called_address, ns.max_steps, not ns.no_events)
    ns.out.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n")
    print(f"wrote {ns.out}")
    print(f"stop={result['stop']}")
    print(f"called_address={result['called_address_snapshot_at_end']['A1_called_address']}")
    print(f"called_address_physical={result['called_address_snapshot_at_end']['A1_called_address_physical']}")
    print(f"called_address_first_32_bytes_hex={result['called_address_snapshot_at_end']['called_address_first_32_bytes_hex']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
