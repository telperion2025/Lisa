# 2026-12-14: The sixty loose ends

The roadmap steps still open in M0-M6 after 2026-12-13, and the Mac XL
step from M8 (890). The roadmap now stands at the count in
docs/roadmap-1024.md; the steps still open are listed at the end.

## Save and restore the machine state (415)

`lisarun --save-state FILE` saves the whole machine at the end of a run,
and `--load-state FILE` starts from it instead of power-on. The debugger's
`save` and `load` commands now work too. Each device has one `SyncState`
routine used both ways (pascal/src/savestate.pas), so saving and loading
cannot drift apart. The file is zlib-compressed with a magic word and a
version. It holds the CPU, RAM, MMU, the I/O board (VIAs, COPS, SCC,
floppy controller, parallel cards), the ProFile or Widget with all its
blocks, and every floppy inserted so far. What is plugged into the serial
ports and the window are not in it. A state saved with a hard disk loads
only with `--hd` given, and the other way round.

`scripts/check-savestate.sh` splits runs in two and checks that the
second half from the saved state ends byte for byte like an unbroken run:
the Office System on a ProFile (split at 15M, 20M and 25M of 60M steps),
Office System 1.0 on a Lisa 1's Twiggy, and MacWorks XL on a Mac XL.
`tests/test_m2_savestate.py` does short versions of the same.

## Golden sessions and screenshot comparison (794, 430)

A golden session (`tests/golden/*.session`) is a lisarun run with its
machine, disks, input and named screen checkpoints, each with the SHA-256
of its screen. `scripts/golden-session.py check` replays it. When a
screen differs it reports the number of dots changed and writes a
picture of them. `record` writes the expect lines and keeps the screens
beside the session. The sessions cover ROM H on a 2/5 (self-test, start-up
menu, pointer moves, booting from the hard disk), ROM 3A on a Mac XL, ROM
H on a Lisa 1 with a Twiggy, the Widget error 84, the Office desktop,
MacWorks XL, Office System 1.0, and two Mac XL disk sessions (below).
The golden sessions caught a real bug during this work: the video
interrupt stopped on the Mac XL after the line-rate change.

## Video timing at line rate (389)

The video state PROM (341-0229-A, images/roms/lisa/video) drives the
Lisa's video timing. It has 20,776 states of 16 dots, 56 states a line,
371 lines with 364 shown, and vertical retrace from line 364, which gives
61.29 Hz (MAME's lisavideo.cpp reads it the same way).
pascal/src/videotiming.pas builds the frame from the PROM. lisaio.pas now
counts half-states, raises the retrace interrupt at line 364, and shows
the composite sync bit in the status register. The Mac XL keeps its plain
table. schedtest checks the line count, the address of each line and
the interrupt rate.

## Hard disks (585, 586, 587)

- 585: `tests/golden/rom-h-2-10-widget-error-84.session` shows ROM H's
  error 84 on a Lisa 2/10 with a blank Widget: the boot block's file id
  is not $AAAA (RM248.B PROBOOT, BADHDR).
- 586: docs/research/hd-cold-format.md follows the cold-format path
  through the OS source: Initialize, NEWVOLUME, the Widget's format
  command and its spare table, and what the volume looks like afterwards.
- 587: lisarun opens LisaEm's DC42 hard disk images as well as its own
  raw ones, and saves a DC42 image as DC42. The 512-byte data and 20-byte
  tags are kept apart, and LisaEm's 5:1 sector order is followed.
  `scripts/hd-image.py` converts between the two forms. The Office System
  hard disk converted to DC42 starts up to the same desktop and writes the
  same bytes.

## Memory relocation under the MMU (596)

`lisarun --reloc-check` watches every MMU register write. Each time the
OS leaves setup mode with a process context selected, that context's map
must hold together:

- every RAM segment lies inside the RAM fitted (the MMU adds modulo
  2 MB, which stack segments use);
- no two writable segments share bytes unless they are one segment;
- no process writes to an empty RAM socket.

It also counts segments that move to a new place. `scripts/check-relocation.sh`
runs the everyday Office session (three start-ups: documents saved and
printed, two applications at once) this way:

| Start-up | Maps checked | Past the RAM | Overlaps | Empty-socket writes | Moves to a new place |
|---|---|---|---|---|---|
| 1 | 6,733 | 0 | 1 | 0 | 332 (3,354 KB) |
| 2 | 11,839 | 0 | 0 | 0 | 578 (6,202 KB) |
| 3 | 26,779 | 0 | 0 | 0 | 134 (1,432 KB) |

The one overlap is a process's 4-page segment 118 inside the top of its
stack segment 123, whose origin $FFC wraps round the 2 MB bus. It is listed
but does not fail the check, because it is not known whether the OS
means it [TBD: compare with LisaEm]. The bytes at a new place mostly
differ from the old place at the moment of the remap. That is expected:
a new place is also how a new process appears, and the OS writes into
the stack and system data of a process that is not running. So the byte
counts are only for reading.

## The MMU's map RAM (233)

The step said "maps held in main RAM". The Lisa's maps are held in the
MMU's own register RAM: 4 contexts × 128 SORG/SLIM pairs, which lisammu.pas
models. The copy in main memory is the OS's segment map table, which is
software (docs/worklog/2026-12-12-m1-mmu-verification.md, section 8). The
step is reworded to say this and ticked.

## Frame zero (428)

`scripts/frame-zero-profile.py` runs from power-on to ROM H's start-up
menu in windows of a million steps. For each window it prints the host
time, the Lisa time and the boot ROM loop the CPU was busiest in. On a
Lisa 2/5 with 1 MB:

- 12M steps take 25.06 s of Lisa time and 1.05 s on this host (23.8x a
  real Lisa);
- 9 of the 12 windows (about 18 s of Lisa time) are the RAM test at
  $FE0EC0-$FE0F06;
- the start-up screen comes after the RAM test, at about 10M steps.

The budget is that frame zero comes up faster than on a real Lisa, and
it does by more than 20 times.

## Floppy and Twiggy drive timing (484, 695) and budgets (495, 708)

`lisarun --floppy-timing drive` gives each floppy command the time the
drive takes (hardware-notes section 6a):

- motor on: 395 ms;
- 13 ms a step, then 20 ms of settling, or 150 ms when the speed class
  changes;
- the wait for the sector to come round, under the 2:1 interleave;
- 750 ms to eject;
- the motor turns off after 6 s with no command.

The delays come from the shared parameters the I/O ROM copies to the
6504's RAM. A sector passes the head every 12.7 ms on a Sony and every
12.5 ms on a Twiggy (218-320 rpm, MAME). The status byte MtrOn follows
the motor. The default, `fast`, keeps the old fixed 4 ms a command.
fdctest checks the motor-on delay, reading a track in order (about two
turns), a seek across the disk and the motor-off timeout.

Start-ups with both timings read the same sectors. The time is when the
OS sent its last start-up disk command (100M steps):

| Disk | Machine | fast | drive | drive time |
|---|---|---|---|---|
| Workshop 3.0 disk 1 | Lisa 2/5, Sony | 35.4 s | 90.6 s | 57.7 s, 721 sectors |
| Office System 1.0 t001 | Lisa 1, Twiggy | 40.1 s | 99.1 s | 62.3 s, 891 sectors |

On this host either run takes 10-13 s for 100M steps, so the budget
(faster than the real drive) holds by the same 20x as the rest of the
machine.

## Desktop interactivity (597)

`scripts/desktop-latency.py` starts the Office System on a 2/5 and times
three actions until the screen first changes and until it settles:

| Action | First change | Settled |
|---|---|---|
| Pull down File/Print | 161 ms Lisa, 10.6 ms host | 443 ms, 29.3 ms |
| Click the Calculator icon | 40 ms, 2.7 ms | 40 ms, 2.7 ms |
| Double-click the Clock | 403 ms, 26.6 ms | (its seconds keep ticking) |

The budget is 100 ms on the host for the first change, and it holds.

## The Mac XL with 400K and 800K Mac disks (890)

Two golden sessions on a Macintosh XL:

- 400K disk: MacWorks XL 3.0 starts from its boot disk, and the MacWorks
  System Disk (400K, MFS) goes in. Font/DA Mover, an application on that
  disk, opens from the Finder and lists the System file's fonts
  (`2026-12-14-macxl-400k-font-da-mover.png`).
- 800K disk: with the double-sided drive, MacWorks Plus starts from its
  1988 boot disk. The 800K installer disk (HFS, 749K in disk) goes in, its
  window opens, and MW+Install runs (`2026-12-14-macxl-800k-mw-install.png`).

golden-session.py gained `insert` lines, for disks the input puts in
later.

Seen once, not chased: a second run that reused a boot disk MacWorks Plus
had written to, with its saved parameter memory, came up at the Startup
From menu. The sessions always use fresh copies.

## European letters on the ImageWriter

The Office System's ImageWriter driver prints a European letter by
switching the printer's country (switch 1 bits 0-2) with ESC D and ESC Z,
sending one of # @ [ \ ] ` and $7B-$7E, then switching back to the US
(LibPr-cidev, CiEuropeanOut). Both renderers (imagewriter.pas and
imagewriter-to-png.py) now follow the switches. The national sets hold
every letter the driver uses, plus the rest of each country's ISO 646
set [TBD: check against the printer's manual]. The glyphs are the console
font's letters with accents (`scripts/make-iwfont.py` generates
iwfont.inc and adds them to xenix-font.txt). `tests/test_m8_printer.py`
sends each of the driver's 24 letters the driver's way and checks both
renderers (`2026-12-14-imagewriter-european.png`).

## Stacks

`scripts/check-stacks.sh` tries the features that had been written but
not exercised:

- Stacks Paper is torn off and a new button made, then dragged 100 dots
  right and 50 down and resized from its corner
  (`2026-12-14-stacks-move-resize.png`);
- three cards are made and one deleted, and the message box reports 2;
- the stack is saved and put away, and the Lisa powered off;
- after a restart the stack reopens on card 2; on card 1 the button is
  where it was left, and the message box gives `2 270 140 158 47` (cards,
  left, top, width, height) (`2026-12-14-stacks-reopened.png`).

This found `the width` and `the height` of a part missing from Patter,
although they are documented; they are now added. The ToolKit
development disk was rebuilt from scratch for this
(`scripts/install-toolkit-dev.sh`). `tk-placeholders.sh` now takes its own
copy list, because Stacks' units need larger placeholder files.

## M6 passes (802-807, 810)

- Docs: docs/running.md covers save states, drive timing, the
  relocation check, golden sessions and the profiling scripts.
  design-spec.md's risks and milestone checklist have their confidence
  marks updated. progress-log.md has this campaign.
- Lint: lisarun and the test programs build with no warnings or notes
  of ours (left: FPC's "not inlined" notes on its own Unix calls, and a
  few uninitialised-variable warnings in older test programs). The
  Python tests are pyflakes-clean.
- Performance: cpubench runs 28M instructions a second, and the whole
  machine about 20x a real Lisa, so no optimisation pass on decoding or
  the MMU lookup was needed.
- Coverage: docs/research/test-coverage.md maps every unit to its tests.
  The speaker had none and now has one.

## Still open

- 14, 250, 481, 532-534, 675-677, 696, 706-707: the LisaEm trace
  comparisons and granny-smith (pappadf/granny-smith, MIT, now runs Lisa
  OS) as a second runner. Building them in the container needs
  permission.
- 799 Raspberry Pi: there is no Pi here.
- 808, 809: full code read-throughs. Only the code changed in this
  campaign was read through.
- 816, 817: the release tag and announcement are Andrew's.
- Green runs 2-6 passed (339 tests each); seven pushes tick seven interim-push steps (M3 5-8, M4 9-11). M4 12, M5 5-6 and M6 3-6 stay open.
