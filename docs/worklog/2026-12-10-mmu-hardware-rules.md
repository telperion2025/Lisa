# 2026-12-10 — MMU follows the confirmed hardware rules; CLOADER stall explained

## Finding: the CLOADER "called address" stall was an emulator artifact
- The Workshop 3.0 loader's TRAP #6 handler maps seg $29 to SORG $19 / SLIM $5EB
  (read-only code). `0x520408` then lands on physical `$3608`, which holds code.
- The `07F418`/`A840DA` snapshot/restore stub reverted every TRAP #6 handler
  call (514 of them), putting seg $29 back to invalid. The invalid-segment
  bring-up fallback then sent `0x520408` to physical `$5608` (zeros).
- So `CLOADER-CALLED-ADDRESS-ANALYSIS.md` and the called-address scans in
  `docs/research/progress-log.md` were chasing a stub side effect, not missing
  loader source.

## Root cause: MMU model contradicted hardware-notes [C]
- `lisa_mmu.py` used 16-bit SORG and 24-bit physical addresses. The notes confirm
  12 significant SORG bits and a 21-bit (2 MB) physical memory bus.
- With the hardware rules, the loader's seg $54 = SORG $FFF4 puts logical
  `$A84000` at physical `$2800` (the "0x2800 alias" removed in 09a4ec4). The
  loader copies its handler there, so that mapping is correct.
- Setup mode passed every address through. The notes say A14 clear = map off
  (A15 set = MMU registers); so A14-set addresses (e.g. `$A84000`) must still be
  translated in setup mode.

## Code
- `lisa_emu/lisa_mmu.py`: 12-bit SORG; memory wraps at 2 MB; I/O segments
  ($0900) -> `$FC0000 + (SORG<<9) + offset`; special ($0F00) -> `$FE0000+`;
  setup mode decodes A14/A15. Removed the A84000, 0x880000 and FCD shims
  (`bringup` now only keeps the invalid-segment fallback).
- `lisa_emu/core/via.py`: LisaIO claims only `$FC0000-$FDFFFF` (it used to
  claim RAM at `$C000-$FFFF` and `$CC000-$CFFFF`). IWM placeholder limited to
  `$FCD000-$FCDFFF`; `$FCC05F` must read 0x00 or the loader ejects the disk.
- `lisa_emu/core/cpu.py`: removed the `$E0xx` alias for the MMU control ports
  (RAM at `$E010` must not turn setup on).
- `lisa_emu/machine.py`: removed `install_io_segment_map_stub`, the A84000
  seeding (it copied ROM bytes FE2800-FE3FFF), and the MMU snapshot/restore.

## Tests
- New `tests/test_m1_mmu_hw.py` (8 tests; 6 fail on the old MMU).
- Setup-mode tests now map seg 0 + seg 126 and run code at `$5000` (A14 set),
  as the ROM does; `test_setup_passthrough` replaced by setup-decode tests.
- `python3 -m pytest -q`: 233 passed.

## Boot trace status (cloader_trace, Workshop 3.0 disk 1)
- Before: stalled at step ~348k on the jump into zeros at `0x520408`.
- Now: the loader's first TRAP #6 runs its real handler from physical `$2800`
  and remaps seg 0 to physical `$2000`. The second TRAP #6 fetches its vector
  from physical `$2098`, which was never written (it reads the ROM-at-0
  overlay, `0xFF0018`), and the run crashes at step ~473k. CLOAD_LLD is not
  reached any more.
- Without the ROM-at-0 overlay (`mirror_rom`) the vector reads 0 and the ROM
  restarts into its boot-menu wait loop (FE2DC6).
- Next blocker [S]: the ROM's memory sizing. ROM H's "lowest RAM" global
  (`0x2A4`) is `$2000`; on hardware the ROM maps seg 0 there before writing
  vectors, so they would be at physical `$2000` when the loader remaps seg 0.
  Here the memtest skip (`FE3128/FE3136`) and globals fixups stand in for
  sizing and leave seg 0 at SORG 0. `mirror_rom` should also go: setup mode
  now serves the ROM where the hardware does.
