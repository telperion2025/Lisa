# 2026-12-10: ROM H memory sizing runs for real

## What changed

- **Missing RAM stores nothing.** Main memory is 2 MB of sockets; only
  `Machine.ram_bytes` (from physical 0) is populated. Writes above it are
  lost and reads return all ones (`Emu68k.unpopulated_ram`). ROM H's MEMSIZ
  (write/readback of `$A55A` at 128 KB steps, RM248.K) now finds the real size.
  On a 1 MB machine: MINMEM=0, MAXMEM=TOTLMEM=$100000, SCRNBASE=$F8000;
  RSTMMU maps context 0 segments 0..7 to SORG 0, $100 .. $700.
- **Stubs removed** (the ROM computes these itself now):
  `install_rom_memtest_skip` (FE3128/FE312E/FE3136),
  `install_rom_lowmem_write_guard` (FE325A/FE326A), the globals fixups in
  `install_boot_globals_sanity_stub` (FE069E/FE152E/FE06AC/FE0886/FE1B9A),
  and the globals reseed in the FE1C82 boot-block hook. The forced values were
  wrong (MINMEM=$2000, TOTLMEM $FE000 vs $100000). What was left of the
  globals stub, the Workshop loader IWM poll skip at 7F0B8, is now
  `install_loader_iwm_poll_stub`.
- **CPU fix:** BTST/BCHG/BCLR/BSET on a data register used a byte operand, so
  bit numbers 8..31 always read as clear. Dn is a 32-bit operand. The loader's
  MMU handler tests `BTST #9,D2` / `#10,D2` to choose SEG1/SEG2.
- **MMU fix:** supervisor accesses translate through context 0 (patent, manual);
  SEG1/SEG2 only pick the context for user accesses and register access. Before,
  ROM H's MMUTST2 took a bus error on `TST.B $FCE008` through context 3 and
  restarted, which set an MMU error bit in D7 that happened to lead to the boot
  menu. The loader programs contexts 1..3 while its own code must keep running
  through context 0.
- **Bring-up shim (opt-in):** `VIA6522.cops_ready_stub` toggles the COPS ready
  line (VIA2 PB6) so ROM H's COPS command handshake completes. Off by default;
  `cloader_trace` turns it on. Without it the COPS test fails, the ROM sets loop
  mode (D7 bit 31) and retries forever.

## Where the boot stands

The Workshop 3.0 loader runs from physical $80000, makes 514 calls to its
TRAP #6 MMU handler (now at physical $800, segment $54 SORG $FFE4), and then
reports a disk error: at loader $80D08 it reads a status byte of 6 from the
6504 floppy controller's shared RAM ($FCC0xx), adds $29E4 (error 10730) and
jumps back into the ROM, which ends in the boot menu loop at FE2DC6.

Next blocker: a model of the 6504/IWM floppy controller's shared-RAM command
interface, to replace the FE1C82 bulk preload and the FE1D70/FE1D76 read stubs.
