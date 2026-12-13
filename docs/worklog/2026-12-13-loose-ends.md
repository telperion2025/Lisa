# 2026-12-13: loose ends in M0 to M6 and M8 settings and disks

Andrew asked to deal with the loose ends: the unfinished steps in M0 to
M6, the M8 settings and disk steps and Xenix. Releases, Carthage, the
real-world use steps and final checks were left out. This note lists
what was done, how it was checked and what is still open.

## Settings (856, 857)

- Serial ports A and B take `off`, `modem`, `tcp:HOST:PORT`,
  `exec:COMMAND`, `pty`, `pty:LINK` (a host pty, with an optional symlink
  to its slave) and `file:PATH` (`pascal/src/seriallink.pas`). lisarun
  prints the pty's name at start-up. The window's port setting cycles
  none, modem, pty, loop. `pascal/tests/scclinktest.pas` TestPtyFileOff
  writes through the pty and reads it back on the slave side.
- The printer takes a `.png` or `.pdf` file name and draws the ImageWriter
  pages at exit (`pascal/src/imagewriter.pas`, the Pascal twin of
  `scripts/imagewriter-to-png.py`). `tests/test_m8_printer.py` checks them
  dot for dot against the Python render, and the PDF's structure. The
  Office System daily check's printout, "Hello from the emulated Lisa",
  comes out the same both ways (`2026-12-13-printer-pdf-page.png`).

## ROMs (401, 417)

- `LoadRomPair` refuses a missing boot ROM half or one that is not 8192
  bytes, and lisarun warns when the boot ROM fails its own checksum (RM248.K
  ROMTST: add each word, rotate left one, add the last word, result 0
  [C]). ROMs B, F, H and 3A pass; the C and D dumps fail (bad dumps).
- The I/O ROM is now loaded per model (`TFloppyCtl.LoadIoRom`): 4096
  bytes, its reset vector inside $1000-$1FFF, and the reset copy loop
  (`LDA table,X / STA $10,X`) is found to take the shared-RAM defaults from
  the ROM itself [C]. The ROM id's top bit must match the drive (Twiggy
  for 40/52, Sony for 88/A8). `pascal/tests/fdctest.pas` IoRomTests.

## Debug console (414)

`lisarun --debug` stops at power-on with a prompt: `s [N]` step, `r [N]`
run, `b ADDR` breakpoint, `d ADDR` disassemble, `x` registers, `m ADDR
[LEN]` memory, `screen FILE`, `q`. Control-C stops a run and returns to
the prompt (`pascal/src/debugcon.pas`, `tests/test_m2_debugcon.py`). Save
and restore of the machine state (415) is not done; the console's `save`
and `load` say so.

## Video (397)

The Lisa has no inverse-video or palette hardware: the video latch's top
bit drives the LED, not an inverse bit [C, hardware manual; Q2 in
`docs/research/hardware-notes.md`]. Nothing more to model.

## M0 (5, 13, 15, 16)

- `docs/research/hardware-notes.md` section 7a maps what the Lisa OS boot
  unit touches in hardware, from LDEQU, LDASM, starasm and STARTUP [C].
  Section 8 (slots) was rewritten from the source: slots at $FC0000,
  $FC4000 and $FC8000; slot 1 interrupts at level 5, slot 2 at 4, slot 3
  at 3 [C].
- Q1 to Q8: Q1, Q2 (for the emulator), Q3, Q5, Q6, Q7 and Q8 are closed;
  Q4's timing part moved to M5 steps 695 and 708.
- LisaEm is built locally as the differential runner (arcanebyte's
  LisaEm, plus a second build with `--with-tracelog
  --with-trace-on-start`). Step 14 (granny-smith) is still open.

## LisaEm comparison (424)

`scripts/lisaem-diff.py` streams a LisaEm trace log and a `lisarun
--trace`, lines up the PCs, and resyncs after a divergence on 8 matching
PCs. ROM H POST, Lisa 2/10, 1 MB, no disk:

- 5,654,364 instructions matched, 36 divergences.
- Divergence 1 (FE0162) and 36 (FE0E3E): LisaEm powers on with MMU
  segment 127 already set and takes the ROM's warm-start path (D7 bit 30);
  lisarun cold-starts. The values are random on a real power-on (RM248.K
  BEGIN2), so this is not a lisarun fault.
- The other 34 are polling loops that go round a different number of
  times (timing), and resync.

The floppy boot comparison (481, 532) was tried: LisaEm's trace build runs
too slowly here to get past POST in ten minutes (5.8M instructions), so
those steps stay open.

## Disks (867, 868, 871, 878) and write protect (483)

- 867: `scripts/xdnd-drop.py` drops a file onto lisarun's window by XDND
  under Xvfb. Two drops started MacWorks XL 3.0 and then its System Disk
  to the Finder (`2026-12-13-drop-macworks-boot.png`,
  `2026-12-13-drop-macworks-finder.png`).
- 868: `scripts/check-twiggy-swaps.sh` starts the Lisa 1's Office System
  from its ProFile, puts LisaWrite and LisaDraw in the upper and lower
  Twiggy drives, presses both eject buttons (the OS puts both away), and
  puts in LisaGraph and LisaProject (`2026-12-13-twiggy-both-drives.png`,
  `2026-12-13-twiggy-swapped.png`).
- 871: in the live window under Xvfb, with no input script: lisarun
  `--model 2/5 --double-sided --speed lisa --window` with the MacWorks Plus
  1.0 boot disk and a new ProFile. MacWorks Plus loaded and ejected its
  disk; the 800K installer disk was dropped onto the window
  (`scripts/xdnd-drop.py`); then, with xdotool clicks in the window, the
  disk opened, MW+Install, Internal Hard Disk, Continue: "Installation
  Complete!" (`2026-12-13-window-macworks-plus-complete.png`). The System
  Folder was dragged to MW+ HardDisk, Special > Shut Down turned the Lisa
  off (the window's menu, `2026-12-13-window-macworks-plus-off.png`), and
  Start up again with no floppy brought up the Finder from the hard disk
  (`2026-12-13-window-macworks-plus-hd.png`). The clicks work at lisa
  speed if each press waits for the pointer to arrive (about a second).
- 878: `scripts/check-initialize-duplicate.sh` initializes a blank
  floppy in the Office System, duplicates a LisaWrite document and drags
  it onto the floppy; the floppy's window lists it and the text is in the
  image (`2026-12-13-blank-disk-initialized.png`,
  `2026-12-13-duplicate-on-blank-disk.png`).
- 483: the Sony write-protect handling was already covered by
  `pascal/tests/swaptest.pas` (a protected disk refuses writes and
  formats, and is not saved).

## Packaging and docs (795-798, 800, 801)

`pyproject.toml` (lisa-emu 0.1.0) and the `lisa-emu` command (`run`,
`rom-trace`, `disasm`, `--version`; `lisa_emu/cli.py`), run instructions
for macOS and Linux (`docs/running.md`), a Quick start in the README and a
NOTICE with the abandonware policy. `tests/test_m6_packaging.py`.

## Rechecked

`make test` (317 passed, step 818), check-office-daily, check-lisa1-roms, check-models (all
models and the Lisa 1 to 2/5 upgrade), `macworks.sh install` and `check`,
install-office, install-office-apps and install-office1-lisa1 all pass.

## Still open in M0 to M6

- 14 granny-smith as a second runner; 233 map RAM model; 250 MMU
  comparison against LisaEm.
- 389 line-rate video refresh, 415 save and restore state, 428 frame-zero
  profile, 430 screenshot comparison.
- LisaEm floppy, desktop and Twiggy comparisons (481, 532-534, 675-677,
  696, 706, 707): need a faster LisaEm trace (a PC-only trace patch, or a
  run on the Mac).
- Timing and budgets: 484, 495, 597, 695, 708; notes 496, 598, 709; Widget
  error 84 (585), cold format study (586), DC42 hard disks (587),
  relocation sanity (596).
- M6: golden-session format (794), Raspberry Pi (799), docs and review
  passes (802-810), tag and announcement (816, 817, need Andrew), green
  runs (818-823) and the interim push steps.
- Xenix: 913 second login on port B (the pty link is now there) and 915
  printing.
- Stacks: dragging parts, deleting cards, saving and reopening a stack.
