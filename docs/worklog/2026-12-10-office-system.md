# 2026-12-10: Lisa Office System on the ProFile

## Result

The Lisa Office System 3.0 installs onto an empty 5 MB ProFile and starts
up from it to the desktop. No emulator source changed for this; the work
from the ProFile and ROM self-test milestones was enough.

- Installer run: 3852 diskette sectors read, 14088 ProFile blocks written,
  ending at "The Lisa Office System software has been installed"
  (`2026-12-10-office-installed.png`).
- Start-up with `--no-forcing`: the ROM finds the ProFile, boots it, and
  the Office System reaches its desktop with Preferences, Wastebasket,
  Clipboard and the Internal Hard Disk (`2026-12-10-office-desktop.png`).
- Opening the hard disk shows Empty Folders, Clock and Calculator. The Clock
  desk accessory shows the emulated COPS time, 8:55 pm 12/10/87
  (`2026-12-10-office-clock.png`).

## Disks

TOSEC "LisaOffice (1984)(Apple)(Disk N of 5)". The installer boots from
disk 1 and asks for disks 2, 3, 4, 5 and then 1 again.

## Script

`scripts/install-office.sh` unpacks the disks to `build/disks/`, runs the
installer with a scripted input file (Install, OK, Continue, Don't Share,
then a Continue click after each disk swap), and then boots the ProFile
image without any boot-forcing hooks, saving `build/office-desktop.pbm`.
The clicks use relative step counts (`+N`) so they follow the installer
even if timing shifts.

An earlier version filtered the script with `grep -v screen`, which also
dropped the relative waits, so every click fired at once and nothing was
installed. The script is now written out explicitly.

## Next

TOSEC also has LisaWrite, LisaCalc, LisaDraw, LisaGraph, LisaProject,
LisaList and LisaTerminal. Installing them onto the same ProFile would be
the natural next step.
