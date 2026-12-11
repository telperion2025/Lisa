# 2026-12-10: the Lisa 1 and its Twiggy drives

Goal: roadmap M5, a Lisa 1 with its two Twiggy (FileWare) drives running
Lisa 1 software.

Result: `lisarun --lisa1` is a Lisa 1. It boots the Lisa Office System 1.0
from its Twiggy diskette, installs it from the two Twiggies onto a blank
ProFile, and starts up from that ProFile to the Office System 1.0
desktop. A Twiggy put in a drive there mounts, and its window opens.

![Office System 1.0 started up from its Twiggy diskette](2026-12-10-lisa1-twiggy-installer.png)

![The Office System 1.0 desktop, from the ProFile it installed](2026-12-10-lisa1-office1-desktop.png)

![A LisaWrite Twiggy opened on the desktop](2026-12-10-lisa1-twiggy-window.png)

## Disk images

The bitsavers Lisa tree (`bits/Apple/Lisa/twiggy`, `office_1.0`,
`workshop_1.0`, `monitor`) has DiskCopy 4.2 images of Twiggy disks: 1702
blocks with 12-byte tags, encoding byte $54. Used here:

- `t001_Office_System_I.dc42`, `t008_Office_System_II.dc42`: the Office
  System 1.0 diskettes.
- `t046_Lisa_Write.dc42` (LisaWrite Master) and the other application
  disks.
- `office_1.0/los1.0_noTools.img`: an Office System 1.0 ProFile, kept in
  the OS's logical block order (see below).

The images are not in the repository; they come from a bitsavers mirror
(`scripts/mirror-bitsavers-lisa.sh --bits`).

The block order inside an image is physical: side 0 tracks 0-45, then
side 1 tracks 0-45. The tags show it: under this order every file's pages
are consecutive (1414 of 1414 pairs on t001, 1387 of 1387 on Workshop 1.0
disk 1), and the OS's sparing table ($4AFC) sits at side 1 track 23
sectors 0 and 13, where LDTWIG looks for it. Under the OS's own block
numbering (side 1's tracks counted from 45 down, track 23 skipped) the
pages are not consecutive.

## The controller

The Lisa 1's 6504 runs I/O ROM 40 (341-0138). Its interface to the 68000
is the one the Lisa 2's Sony controller kept: ROM 88's own VAR.Text still
lists the upper and lower drives, and the OS's Sony driver is Dave Offen's
Twiggy driver, changed. `pascal/src/floppyctl.pas` gained a Twiggy mode
(`Twiggy := True`) with what differs, from the boot ROM (RM248.B
TWGBOOT/TWGREAD, RM248.E equates), the OS Twiggy driver
(OS/source-twiggy.text) and its assembly (OS/source-mover.text):

- two drives, $00 (upper) and $80 (lower), each with its own disk;
- IST bits 0-3 for the upper drive and 4-7 for the lower, IMSK bit 3 and
  bit 7, FDIR on either;
- 46 tracks a side, two sides, 22 down to 15 sectors a track
  (`sonydisk.pas` knows both geometries; `TSonyImage.Twiggy`);
- $25/$27 flag a disk in each drive, $30 holds the last command (the OS
  interrupt handler reads it back), $0B the self-test result;
- $18 is the ROM id $40 (341-0138-D/E; `--io-rom F` gives -F's $52). It is
  positive, so the boot ROM sets SYSTYPE 0 and takes the Lisa 1 paths.
  The parameter table at $10-$1D is the one in the 341-0138-D binary.

As with the Sony, the controller ROM is not run: a sector moves straight
between the image and the shared RAM, after a placeholder delay.

`pascal/tests/fdctest.pas` checks the Twiggy mode too: the geometry, ROM
id, both drives, per-drive interrupts and masks, reads on each drive,
write and read back on side 1 track 45, parameter errors, the last
command at $30, eject and insert.

## The expansion slots

Office System 1.0 then waited forever polling $FC2001 (slot 1). The OS
looks for cards by touching a slot and catching the bus error, as the
boot ROM's RDSLOTS does; the emulator read 0 there. With the full I/O
model an access to $FC0000-$FCBFFF is now a bus error (no card answers).
Accesses there in MMU setup mode are still the SORG/SLIM registers. With
`--no-fdc` slots read 0 as in the Python reference, so lockstep is
unchanged.

## lisarun

- `--lisa1`: the Twiggy controller. `--disk` goes in the upper drive,
  `--disk2` in the lower; the default Workshop disk is dropped.
- The boot forcing starts up from drive 1 (boot id 0), or drive 2 if only
  `--disk2` is given; `--boot-hd` uses boot id 2, the ProFile on a Lisa 1
  (id 0 is the upper Twiggy there).
- `--boot-rom REV` loads another boot ROM pair (B and C are the
  `lisa1_boot_*` files). The forcing hooks are at ROM H's addresses, so
  another ROM runs with `--no-forcing`.
- Input scripts: `insert-upper` and `insert-lower` put a disk in one
  Lisa 1 drive, waiting until the drive is empty.

## Boot ROMs

- **H** (Lisa 2's last ROM) still carries the Twiggy code (TWIGGY = 1 in
  the RM248 source) and runs the Lisa 1 board: everything above uses it.
- **B** (Lisa 1) passes its checksum and self-tests, and with no
  parameter memory boots the upper Twiggy on its own, to the same
  Office System 1.0 screen.
- **C** and **D**: the dumps fail the ROM's own checksum (C hangs in its
  checksum loop, D halts at $FE00C8). The bytes are bad, not the
  emulator: H, F and B sum to 0 with the same routine. Good dumps are
  needed.

## Office System 1.0

- From Twiggy: `build/lisarun --lisa1 --disk t001_Office_System_I.dc42`
  reaches the installer ("This diskette is used to repair the Lisa Office
  System startup ProFile..."); with `--hd FILE` it offers Install.
- `scripts/install-office1-lisa1.sh TWIGGY_DIR` installs from t001 and
  t008 onto a blank ProFile (about 3,000 Twiggy sectors read, 120
  written; 12,300 ProFile blocks written), shuts down, and starts up from
  the ProFile with `--boot-hd` to the Environments window and the
  desktop. About 90 seconds in all.
- The bitsavers ProFile image boots too, after conversion: it keeps
  blocks in the OS's logical order with each block's data before its
  tag, while `lisarun` keeps the order the drive is asked for (the OS
  remaps the low 4 bits, LDPROF `intertabl`) with the tag first.
  `scripts/profile-logical-to-raw.py` converts it. Inserting the
  LisaWrite Twiggy on its desktop mounts it ("1312 blocks free out of
  1643").

## Checks

- `make test`: 100,000 CPU vectors and the per-line runs, fdctest (Sony
  and Twiggy), profiletest, Python 235 passed / 6 skipped.
- `make lockstep STEPS=8000000`: identical.
- `scripts/install-office.sh` (Lisa 2, Office System 3.0 from the TOSEC
  disks): installs and boots to the desktop as before.

## Open

- The installer's "another diskette with documents and/or tools" step
  ejects the LisaWrite Twiggy at once without copying; not yet looked at.
  (2026-12-11-lisalist-lisa1-extras.md: it copies when the disk is put in
  the lower drive at that prompt; master tool disks are still open.)
- Bit-level Twiggy timing and the real controller ROM (a 6504 core with
  341-0138) [TBD]; where that ROM keeps IMSK, and its drive type byte.
- Good dumps of boot ROMs C and D.
- The Lisa 1's other differences (its I/O board's slow VIA timers, the
  Lisa 1 power supply and keyboard) are not modelled; Office System 1.0
  has not needed them so far.
