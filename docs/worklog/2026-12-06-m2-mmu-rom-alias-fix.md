# 2026-12-06 — M2 critical fix: MMU ROM alias + overlay stack corruption

## Problem
ROM H boot reached display routines but then appeared "stuck" in FE30xx blit loop.
Trace showed repeated calls with corrupted return addresses (RA values like 0x72024841),
meaning stack reads were returning ROM overlay bytes instead of RAM-written return addresses.

## Root causes
1. ROM overlay at physical 0x0000-0x3FFF returned ROM for all reads, so stack data reads
   (e.g. BSR return addresses at 0x47C) returned ROM bytes.
2. Seg127 (type 0xF/SPLMT, SORG=0) was mapped by MMU to physical 0x0000+offset, aliasing
   ROM onto low RAM. This created ROM/RAM conflicts (memory test corruption / stack alias).

## Fix
- CPU ROM overlay: fetches return ROM; data reads return RAM when overlay byte is dirty,
  else ROM. Writes mark dirty bitmap.
- MMU: for type 0xF (SPLMT) segments, add 0xFE0000 to base (SORG*512+offset+0xFE0000).
  [TBD] evidence-based hypothesis: Lisa ROM physically at 0xFE0000; seg127 SORG=0 maps to ROM.
- Machine: allocate overlay dirty bitmap.

## Result
- Return addresses now valid (e.g. FE2624, FE2C7A).
- ROM H reaches ROM interactive menu/input loop (FE2C46/FE2D38 input poll, draws via FE300E).
  Boot no longer crashes or runs on corrupted stack.
- Tests: test_m2_rom_boot_trace, test_m2_rom_mmu_program, test_m2_cpu_fixes,
  test_m1_differential_musashi all pass.

## Next
- Identify FE2D38 input source (COPS/keyboard/VIA) and provide minimal input/device model.
- Re-evaluate physical-0 overlay necessity now that MMU maps ROM to 0xFE0000.
- Continue boot past ROM menu to disk bootstrap (M3 boundary).
