# 2026-12-11: Lisa 2 models (M7)

## Result

- **Model presets: `lisarun --model lisa1|2/5|2/10|macxl`**, with
  `--ram 512K|1M|1.5M|2M`. Each one is checked against the Lisa FAQ
  (table below) and booted by `scripts/check-models.sh`. Without
  `--model` lisarun makes the machine it always made, so existing disk
  images and scripts are unchanged.
- **Lisa 2/5:** Office System 3.0 installs to and boots from the external
  ProFile (`MODEL=2/5 scripts/install-office.sh`); Workshop 3.0 boots to
  its command line (`MODEL=2/5 scripts/install-workshop.sh`); MacWorks XL
  installs to the ProFile and starts up to the Finder, a Note Pad page
  survives Shut Down and the Calculator works
  (`MODEL=2/5 scripts/macworks.sh install`, then `check`;
  `2026-12-11-lisa2-5-macworks.png`).
- **Lisa 2/10:** the internal 10 MB Widget. Office System 3.0 formats it,
  installs (24,073 blocks written) and boots to the desktop with its
  "Internal Hard Disk" icon (`2026-12-11-lisa2-10-widget-desktop.png`).
- **Macintosh XL:** the 2/10 with the Screen Kit's boot ROM 3A. MacWorks
  XL installs to the Widget (`WIDGET=1 scripts/macworks.sh install`) and
  starts up to the Finder; Note Pad text survives Shut Down.
- **Second ProFile:** Apple's Dual Parallel Port card in an expansion
  slot (`--card-hd FILE`, `--card-slot 1-3`, `--card-port upper|lower`).
  The Office System offers to initialize a blank ProFile on it ("slot 1,
  connector 2"); after Initialize and a restart both ProFiles are on the
  desktop (`2026-12-11-lisa2-5-two-profiles.png`). Works on the 2/5 and
  the 2/10.
- **Memory:** the boot ROM's memory test sizes 512K, 1M, 1.5M and 2M on
  every model: `$2A8` (LisaFAQ 3.15.2) reads $00080000 to $00200000.
  The Office System boots with 512K and with 2M.

## No hard disk, and memory size

- **A Lisa 2 with no hard disk** (`check-models.sh floppy`): the Office
  System 3.0 diskette starts, and Install says "There are no usable disks
  attached to the Lisa"; its Off button turns the Lisa off. The Office
  System never ran from diskettes alone (LisaFAQ 3.3.1: most
  configurations are unusable without a hard disk; MacWorks XL made a
  Lisa without one usable). MacWorks XL does: its two diskettes start up
  to the Finder on a 2/5 with no hard disk, which shuts down from Special.
  Roadmap step 839 was reworded to this.
- **Memory size in the Office System** (`check-models.sh ram`): nothing
  in the Office System shows it; Preferences only sets the start-up memory
  test (APPS/APPW prefmain). The OS takes the size from the boot ROM
  (LOADER: `l_physicalmem`) and it shows in how much it pages: starting
  up to the desktop reads 5,422 ProFile blocks with 512K and 1,232 with
  1M, 1.5M or 2M; tearing off and opening a LisaWrite document, 5,662
  against 1,392. LisaWrite still runs with 512K. Roadmap step 841 was
  reworded to this.

## The Lisa 1 to Lisa 2 upgrade

The conversion swapped the Twiggies for a Sony drive, the I/O ROM 40 for
A8 and some chips, and came with release 2.0 of the Lisa software, which
the owner installed over the old one on the ProFile ("Conversion to the
Lisa 2", Byte, December 1984, p. A112). `check-models.sh upgrade` does
the same with the Lisa 1's ProFile and parameter memory:

1. Started on `--model 2/5`, the Lisa 1's Office System 1.0 does not
   start: the boot ROM reads its boot block and stops with error 75.
2. The Office System 3.0 installer, Install, OK (the ProFile), **Don't
   Erase**, then diskettes 2-5 and 1: "The Lisa Office System software has
   been installed".
3. The ProFile starts up to the desktop, the Lisa 1's volume "ProFile"
   with its Calculator, Clock and Empty Folders still there
   (`2026-12-11-lisa1-upgraded-desktop.png`).

The parameter memory has to go along, as it does in a real Lisa, whose
battery keeps it. Without `--pram` the update still installs, but its
first start-up stops with OS error 10738 (STARTUP's `stup_find_boot`:
the OS finds no configuration entry for its boot device in parameter
memory).

## The models against the Lisa FAQ

| FAQ | What it says | Emulator |
|---|---|---|
| 3.3.1 | Lisa 1: two Twiggies, ProFile external | `lisa1`: I/O ROM 40, two Twiggies |
| 3.3.1 | Lisa 2 (2/5): one 400K Sony, external ProFile | `2/5`: one Sony, ProFile on the built-in parallel port |
| 3.3.1, 3.3.2 | Lisa 2/10: internal 10 MB Widget; the parallel port is routed inside | `2/10`: Widget on the parallel port, no external ProFile |
| 3.3.1 | Mac XL: a 2/10 with the screen kit | `macxl`: as `2/10`, boot ROM 3A, 608x431 |
| 3.14.5 | I/O ROM A8 Lisa 2 (341-0290-B), 88 Lisa 2/10, 40 Lisa 1; the 2/10 VIAs run faster | `SonyRomId` A8 / 88; `FastVias` on 2/10 and Mac XL |
| 3.14.5 | Boot ROM H latest; 3A the screen kit's, does not run the Lisa OS | H on lisa1/2/5/2/10, 3A on macxl |
| 3.15.2 | memory size at $2A8, 512K to 2M | `--ram`, `check-models.sh memory` |
| 3.5.1.1 | Dual Parallel Port card | `TParallelCard` (ROM 341-0193-A) |

The boot ROM's SETTYPE (RM248) agrees: it reads the I/O ROM id at
$FCC031 and sets SYSTYPE ($2AF) to 0 (Lisa 1), 1 (2/5, slow timers) or 3
(2/10 and Mac XL). `check-models.sh memory` checks all 16 model and
memory pairs.

## How the pieces work

- **I/O ROM id.** The Sony controller's 6504 ROM is the same code in the
  A8 and 88 dumps, only the IWM sits at $08xx on A8 and $04xx on 88; the
  write-protect routine the emulator stands in for is at $1320 (A8) or
  $1302 (88). MacWorks XL calls it on the 2/5.
- **2/10 VIA timers.** On the 2/10 the VIAs are clocked at CPU/4 (1.27
  MHz), 2.5 times the E clock. LIBHW's DRIVERS sets VIA1 T1 to $27CA per
  20 ms on the slow machines and $637B on the 88 one, which is what the
  extra 5 VIA ticks per 2 E clocks give.
- **The Widget** (profile.pas, `MakeWidget`): 19,456 blocks of 532 bytes.
  Differences from the ProFile, from the OS source (PROFILEASM): its
  status block names it "Widget-10" with byte 14 set and the block
  count, which is how the OS tells it from a ProFile. Its native commands
  start with a byte whose high nibble is the type and low nibble the
  length, and end with a check byte: $26 reads or writes several blocks
  in one command (answered $22 per block read, $23 per block written,
  $27 after the last), $12 $0D reads the spare table and $13 $01 $05 runs
  a diagnostic. The OS finishes a request only from the interrupt
  (IODONE), so the drive stays busy for those non-I/O commands long
  enough for the OS to wait for the interrupt; otherwise Office's format
  never ends ("erasing and initializing" forever).
- **Dual Parallel Port card** (lisaio.pas `TParallelCard`): in slot n at
  $FC0000+$4000n, its 2 KB ROM (id $E002) at odd bytes from base+1, VIA
  0 at base+$2000 and VIA 1 at base+$2800, a ProFile on each port, PB7
  resetting the drive, interrupts at the slot's level. The Office
  System's own default configuration (fresh parameter memory) has
  "Expansion Slot 1, 2 Port Card" and its upper connector, so those are
  the defaults; the FAQ's slot 2 lower connector did not match what the
  Office System 3.0 Preferences showed.

## Checks

- `scripts/check-models.sh` (all: memory, 2/5, 2/10, macxl, card, floppy, ram, lisa1,
  upgrade): each start-up has to read at least 200 blocks from its hard
  disk and be turned off by the OS, so a boot ROM error screen fails.
- `make fdctest` (6504 ROM A8 and 88), `tests/test_machine.py`
  (`TestModelsAgainstLisaFAQ`).

## Open

- **846** is the checkpoint after this lands on main.
