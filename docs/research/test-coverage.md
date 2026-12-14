# Test-suite coverage review (roadmap step 810)

What `make test` checks for each part of lisarun, and what only the
longer `scripts/check-*.sh` runs (which need the Lisa's software and take
minutes) reach. Reviewed 2026-12-14: `make test` runs the Pascal unit
tests below and 340 Python tests (61 files).

## Pascal units

| Unit | Lines | Pascal tests (`make test`) | Python tests and check scripts |
|---|---|---|---|
| m68k | 1717 | cpuvec (260,000 random vectors against Musashi), cpuexc, mmutest, schedtest, cpubench | test_m1_* |
| lisammu | 131 | mmutest | test_m1_mmu*, check-relocation.sh |
| lisabus | 483 | schedtest, videotest | test_m4_reloc_check, test_m2_savestate |
| lisaio | 1238 | viatest, videotest, schedtest, serialtest, hdtest, profiletest | test_m2_*, golden sessions |
| videotiming | 152 | schedtest (line rate, the PROM's states) | golden sessions |
| videoframe | 70 | videotest | golden sessions |
| floppyctl | 932 | fdctest (incl. drive timing), twiggytest, disktest, schedtest, swaptest | test_m3_floppy_timing |
| sonydisk, gcr | 395, 284 | disktest, gcrtest, fdctest, twiggytest | test_m3_sony_dc42 |
| cpu6504 | 403 | fdctest (IoRomTests run 6504 code from the I/O ROM) | |
| profile | 642 | hdtest (incl. DC42), profiletest | test_m4_hd_dc42, golden office session |
| scc, seriallink | 432, 666 | scclinktest, serialtest | check-xenix scripts |
| cops | 363 | swaptest | test_m2_cops_via2_queue, golden sessions (mouse) |
| imagewriter | 420 | iwtest | test_m8_printer (both renderers, European letters) |
| machine, savestate | 526, 116 | schedtest, swaptest | test_m2_savestate, check-savestate.sh |
| inputscript, osmouse | 340, 129 | swaptest | golden sessions, every check script |
| hdinstall, settings | 260, 363 | swaptest | check-models.sh, install scripts |
| debugcon | 272 | | test_m2_debugcon, test_m2_savestate |
| speaker | 153 | | test_m2_speaker_sound (new) |
| bringup | 314 | | test_m2_* (ROM bring-up paths) |
| display, winmenu, sdl2lib | 757, 1088, 275 | | none in `make test`: they need a display. scripts/xdnd-drop.py and the window scripts (macworks.sh floppy, xenix.sh) drive them under Xvfb |

## What only the long checks reach

- Whole operating systems: check-office-daily.sh, check-models.sh,
  check-golden.sh (the Office and MacWorks sessions), check-relocation.sh,
  check-savestate.sh, check-stacks.sh, the Xenix and MacWorks scripts.
- The window (display, winmenu, sdl2lib): no automatic test.

## Gaps found and closed in this review

- The speaker had no test: `tests/test_m2_speaker_sound.py`.
- `--reloc-check`, `--floppy-timing`: new tests with the features.
- The differential runs against LisaEm and granny-smith
  (`scripts/lisaem-compare.sh`, `scripts/check-granny-smith.sh`) need
  those emulators built, so they are not in `make test`;
  `tests/test_lisaem_diff.py` checks the trace comparison itself.

## Gaps left [TBD]

- The window code has no test in `make test`; a headless Xvfb test of
  the menus would need Xvfb in the test environment.
- The serial ports' host links (pty, TCP) are tested by scclinktest
  through a pty only.
