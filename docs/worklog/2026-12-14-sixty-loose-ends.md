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

## Differential runs against LisaEm and granny-smith (14, 250, 481, 532-534, 675-677)

Andrew allowed building both emulators in the container (decision card,
2026-12-14).

granny-smith (pappadf/granny-smith, MIT) builds headless with `make -f
Makefile.headless` once the m68k binutils are installed. It identifies
our ROM H (id 3F7B), and `scripts/check-granny-smith.sh` starts the
Office System from build/office-hd.img, the same raw ProFile image
lisarun uses, to the 7/7 desktop in 120M cycles (about 6 s). Its menu bar
is the same as lisarun's pixel for pixel
(`2026-12-14-granny-smith-desktop.png`): step 14.

LisaEm (arcanebyte's fork, GPL v3: run, never copied) was rebuilt with
three local changes, kept in /tmp/ext/lisaem and not in this repository:
a PC-only trace (`LISAEM_CPU_TRACE_MODE=pc`, one `C/PPPPPPPP (` line per
instruction, the form `scripts/lisaem-diff.py` reads), `LISAEM_THROTTLE`
(the throttle setting did not take, so it ran at a real Lisa's speed),
and no wx assert dialog under `LISAEM_NO_DIALOGS`. It then traces about
9M instructions a second under Xvfb. Two things had to be found first:
`LISAEM_CLOSE_STDIN` makes LisaEm's DC42 code take fd 0 for a failed
open, and a Lisa 2/5 is I/O ROM $A8 there ($88 is a 2/10).

`scripts/lisaem-compare.sh NAME STEPS` runs one start-up in both, from
power-on with the same ROM H, I/O ROM and disk images, and compares the
traces. lisarun runs with `--no-forcing --floppy-timing drive`. The
comparison is of the MMU context (0 setup, 1 supervisor, 2-4 user
contexts 1-3) and the PC of every instruction (`lisaem-diff.py
--mmu-context`). lisaem-diff now widens its resync window up to 8M
instructions, and can step over a long detour on one side
(`--anchor-skip`).

LisaEm always puts up the ROM's Startup From menu: its COPS sends the
keyboard reset bytes ($80, then the keyboard ID) after the ROM has begun
listening for keys at FE11EA, so the ROM takes $80 for a key held at
power-on (D7 bit 29, FE1232). The script presses Apple-3 (ProFile) or
Apple-2 (Sony) there through `LISAEM_KEYBOARD_FILE`. lisarun goes
straight to the ProFile; with only a diskette it shows the same menu (no
start-up device in parameter memory), and its input script presses the
same keys.

150M instructions each:

| Run | Disks | Matched | Read (LisaEm / lisarun) | Divergences | Took > 64 instructions |
|---|---|---|---|---|---|
| desk1 | ProFile, Office System 3.0, 1 MB | 139,145,865 | 150.0M / 144.5M | 82,198 | 1,915 |
| desk2 | the same, 1.5 MB (PC only) | 139,122,519 | 150.0M / 147.6M | 81,327 | 3,226 |
| desk3 | the same, 512 KB | 130,656,653 | 150.0M / 141.7M | 127,353 | 10,315 |
| boot1 | Office System 3.0 disk 1 (Sony) | 111,168,676 | 125.8M / 131.6M | 106,475 | 24,178 |
| boot2 | Workshop 3.0 disk 1 (Sony) | 112,899,274 | 129.4M / 133.3M | 80,342 | 13,793 |
| boot3 | Xenix 3.0 boot diskette (Sony) | 143,282,531 | 150.0M / 149.3M | 236 | 65 |

(lisarun's trace has fewer lines than steps when the CPU waits in STOP.)
Every run resynchronised to the end of the shorter trace. All of them end
on the same screen in both: the desktop for desk1-3
(`2026-12-14-lisaem-vs-lisarun-desktop.png`), the Office System and
Workshop installers' first dialog and Xenix's `boot` prompt
(`2026-12-14-lisaem-vs-lisarun-floppy-boots.png`). Every resync needs 8
instructions in a row with the same context and PC on both sides, so no
run went on in a different context. What the divergences are:

- FE0E3E (4.3M lisarun steps, once a run): LisaEm powers on with MMU
  segment 127 set and takes the ROM's warm-start path, which skips a
  pass of the memory test; lisarun starts cold (as found on 2026-12-13).
- FE2CBE / FE2DD0 and the one jump (LisaEm 8-11M instructions): LisaEm's
  Startup From menu, waiting for the key.
- FE1E4C and FE1F7C (65K-517K lisarun steps, many times in boot1 and
  boot2): the ROM waiting for the floppy controller. lisarun's drive
  timing is slower than LisaEm's (lisarun: 57.9-59.7 s of drive time per
  boot). The Xenix boot reads 46 sectors, so boot3 has almost none.
- FE3154 (31K): the ROM waiting for the COPS.
- The rest, about 99% of them: a polling loop or a delay going round a
  different number of times, an interrupt taken a few instructions
  apart, in the OS (52xxxx, 2Exxxx, F8xxxx) as in the ROM; the largest
  is 21.8K instructions (desk3).

So the instruction stream through the boot ROM, the Sony read path (481),
the loader, the OS's start-up and the desktop agrees with LisaEm's,
context by context (250); the differences are timing.

## Twiggy against LisaEm (696, 706, 707)

LisaEm's Lisa 1 (I/O ROM $40) has its diskette in the lower drive, so
lisarun gets Office System 1.0 (t001) in drive 2 as well. With no
start-up device in parameter memory lisarun asks for a diskette in drive
1, and `scripts/lisaem-lisa1-drive2.input` presses Apple-3 (Startup
From) and then Apple-2 there; LisaEm goes through its own menu. The two
take different paths through the menus, so `lisaem-diff.py --sync-pc
020000` starts the comparison where each first runs the boot block the
ROM loaded from the Twiggy, at $20000.

- tw1, 1 MB: the power-on test and menus match 24.7M instructions (529
  divergences, all timing) before the two leave their menus at different
  times. From the boot block on, 2,246,033 of LisaEm's first 2,311,016
  instructions match lisarun's (1,145 divergences, 760 within 64
  instructions; 340 of them the ROM's Twiggy wait loop at FE1E4C, where
  lisarun's drive timing waits up to 164K steps longer).
- tw2, 1.5 MB: the menus match 22.6M instructions (524 divergences);
  from the boot block on, 2,250,769 of LisaEm's first 2,311,014 match
  (1,147 divergences, 762 within 64 instructions), and they part at the
  same place.
- In both, LisaEm's OS then goes to $2614A8 and stops with error 10707, "Cannot
  initialize the File System volume" (Lisa Pascal 3.0 System Software,
  error list), while lisarun's goes on to the Office System 1.0
  installer, which asks for a ProFile
  (`2026-12-14-lisaem-vs-lisarun-twiggy.png`). The diskette is the
  bitsavers dump that lisarun has installed from before (2026-12-10). Its
  DC42 tag checksum does not match (scripts/hd-image.py info), which
  LisaEm's mount may trip on; why LisaEm fails was not looked into
  further. It is LisaEm's Twiggy support that stops, not lisarun.

## Still open

- 799 Raspberry Pi: there is no Pi here.
- 808, 809: full code read-throughs. Only the code changed in this
  campaign was read through.
- 816, 817: the release tag and announcement are Andrew's.
- Green runs 2-6 passed (339 tests each); seven pushes tick seven interim-push steps (M3 5-8, M4 9-11). M4 12, M5 5-6 and M6 3-6 stay open.
