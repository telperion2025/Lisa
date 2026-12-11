# 2026-12-11: The double-sided 800K drive and MacWorks Plus

## Result

- **`lisarun --double-sided` fits a double-sided 800K Sony drive**, as Sun
  Remarketing's 800K upgrade did. The I/O ROM learns how many heads the
  drive has in ChkDrv and keeps it in `NoSides` (6504 $0A). Validate then
  takes side 1 only when it is 2. The controller now sets 2 for this
  drive and 1 for the Lisa 2's own 400K drive. The flag goes through
  ArgParse and does not go with `--lisa1`. A 400K disk still works in
  the 800K drive. An 800K image in the 400K drive gets a warning, since
  only its first side can be read.
- **800K images are read in the Mac's order.** Image block =
  2·Σspt(earlier tracks) + side·spt(track) + sector, so each cylinder's
  side 0 comes before its side 1. DiskCopy and Mac 800K disks use this
  order. Before, side 1 started after all 800 blocks of side 0.
  One-sided images are unchanged. `make fdctest` has new checks:
  - the mapping (side 1 track 0 = block 12; last block = 1599);
  - `NoSides` = 2;
  - a side-1 read of an 800K image, and a side-1 write to its last block.
- **The floppy RAM repeats at $FCC800-$FCCFFF.** A11 is not decoded
  [S]. MacWorks Plus 1.0 depends on this. Before a write, it copies the
  sector into the shared buffer with A0 as the pointer, which leaves A0
  at $FCC800, and then starts the command with `move.b #$81,1(a0)`, that
  is, at $FCC801. Before this fix the go byte was lost, and MacWorks
  waited forever for FDIR (`btst #4,$FCDD81`) at the Happy Mac.
- **MacWorks Plus 1.0 installs and runs** (`scripts/macworks-plus.sh`):
  - The 1988 boot disk (`macworksplus_boot_1988_400k.dc42`) loads and
    ejects itself.
  - The 800K installer disk (`macworksplus_install.dc42`, HFS
    "MW+ INSTALLER") then starts up to the Finder. Its window shows
    749K in disk, which is both sides.
  - MW+Install v1.0 offers Internal Hard Disk
    (`2026-12-11-macworks-plus-installer.png`) and, after Continue,
    reports Installation Complete (`2026-12-11-macworks-plus-complete.png`).
  - The installer disk's System Folder is dragged to the new
    "MW+ HardDisk", and the Mac is shut down.
  - The Lisa then starts up from the ProFile (`--boot-hd`) straight to
    the Finder with MW+ HardDisk (`2026-12-11-macworks-plus-hd.png`:
    591K in disk, 4,000K available).
- The MacWorks Plus 1.1h disk mounts the 800K installer disk as well.
  MW+Install refuses to run under it, though ("may only be run in the
  MacWorks Plus environment"), so the script uses the 1988 1.0 disk.

## Scripts

```
scripts/macworks-plus.sh floppy    # window: boot disk, then the installer disk
scripts/macworks-plus.sh install   # headless, ~2 min: MacWorks Plus on build/macworks-plus-hd.img
scripts/macworks-plus.sh start     # window: start up from that ProFile
```

The disks are bitsavers' `bits/Apple/Lisa/macworksPlus` images, looked
for in `$MACWORKS_DISKS`, `images/disks/macworks_plus` and the bitsavers
mirror.

## How MacWorks Plus finds the second side

The driver checks the drive queue entry for an HFS volume ($4244 'BD').
An HFS disk is mapped as 1600 blocks, both sides; anything else is
mapped as 800 blocks, one side. In both cases block numbers become
(track, side, sector) through its own zone table. That table is what
needs the controller to take side 1 (`NoSides` = 2) and the image to be
in cylinder order.

## Checks

- `make fdctest`: all checks passed (with the new 800K checks).
- pytest: 235 passed, 6 skipped.
- `scripts/macworks.sh install` and `check` (MacWorks XL 3.0): pass.
- `scripts/install-office.sh` (Office System 3.0): installs and boots.
- `scripts/macworks-plus.sh install`: ends with "powered off by the OS".
  The ProFile then starts up to the Finder.
- The live window was not tried here (no display in the container).
