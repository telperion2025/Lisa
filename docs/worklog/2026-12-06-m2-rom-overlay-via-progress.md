# 2026-12-06 — M2 ROM overlay / VIA decode / boot progress (critical path)

## Context
- Continuing M2 ROM boot bring-up on ROM H (`lisa2_boot_lo/hi_H.bin`) along critical path.
- Baseline before this pass: `57020fe` (Bcc/DBcc/bitop + VIA scaffold).

## Bugs found and fixed

1. **ROM mirror overwrote low RAM (bootstrap blocker)**
   - Symptom (no-bootstrap path): after MMU memory test, execution hit `op=0xFFFF` at
     logical/physical `0x00632` and spiraled into bus-error vector `0x0/0x4` (A7 decremented,
     `pc` ended at `0x5` with `MMU invalid segment ctx=1 seg=0x7f addr=0xfee006`).
   - Root cause: `Machine` copied ROM image into bus at `0x000000` for MMU-off alias, and
     memory test wrote patterns to low physical addresses (e.g. `0x07E8-0x0800`, and MMU test
     wrote `0x0670+`), corrupting ROM bytes in RAM and (in write-protect variant) preventing
     RAM readback.
   - Fix: added `Emu68k.rom_write_protect` ranges and `Emu68k.rom_overlays`
     (`(start,end,data)` read overlay). `Machine.load_rom()` marks real ROM range
     write-protected. `Machine.mirror_rom()` now installs a ROM read overlay and seeds RAM
     with ROM bytes (for reset vectors/default data) but does NOT write-protect the alias.
     CPU `_read()` returns ROM overlay for reads in overlay range; `_write()` keeps writes
     to underlying RAM (except explicit write-protected ROM ranges).
   - Limitation/TBD: overlay currently returns ROM for all reads in overlay range (code/data).
     This preserves ROM code/data but means low-RAM tests in 0-0x3FFF observe ROM, not RAM.
     Needs a proper ROM/RAM overlay-disable model (hardware-controlled).

2. **VIA2 decode stride wrong (blocked FE2DC6 poll)**
   - Symptom: ROM polled VIA2 IFR at logical `0xFCDD9B` (`MOVE.B 26(A0),D0`, A0=`0xFCDD81`)
     forever.
   - Root cause: VIA decode assumed stride 8 for VIA2 like VIA1. ROM H evidence shows VIA2
     stride 2 (`reg = delta/2`, reg13 IFR at base+26).
   - Fix: `LisaIO._decode_via()` now supports per-base stride; VIA1 stride 8, VIA2 stride 2.
     Added provisional VIA2 IFR bit1 (`CA2`) default and VIA1 IRB bit1 default (documented
     TBD) to unblock observed ROM waits.

3. **Unknown I/O read stub**
   - Kept unknown I/O reads returning `0x00` (not `0xFF`) because `0xFF` caused false-positive
     poll loops (e.g. `TST.B (0xFCC001)` became non-zero and trapped ROM in FE1E20 loop).
   - Still provisional; real device models required.

## Evidence / progress
- No-bootstrap ROM H path now reaches `init_vars` (`FE066C`), `store_vars` (`FE0680`),
  `memtest` (`FE30D6`), `post_mem` (`FE0886`), and display setup (`FE3290` seen in 20M-step run)
  before settling in display loop around `FE30A6-30AE`.
- Bootstrap-seg126 path remains useful; both paths now avoid prior low-RAM corruption crash.
- MMU translation evidence remains: seg127 `sorg=0 slim=0x0F00` maps logical ROM to physical
  0; this is why overlay/read-write separation matters.

## Tests
- `python3 -m py_compile lisa_emu/core/cpu.py lisa_emu/core/via.py lisa_emu/machine.py`
- `python3 tests/test_m2_rom_boot_trace.py` (pass)
- `python3 tests/test_m2_rom_mmu_program.py` (pass)
- `python3 tests/test_m2_cpu_fixes.py` (pass)
- `python3 tests/test_m1_differential_musashi.py` (pass)

## Next critical-path blockers
- Proper ROM/RAM overlay disable model (physical 0 ROM overlay vs RAM writes/readback).
- Identify remaining ROM H polled devices/flags (COPS/VIA1/VIA2/SCC/Z8530 timing/IRQs).
- Memory sizing path still depends on unresolved MMU/physical-map semantics.
- Continue M1 differential CPU coverage (Musashi harness).
