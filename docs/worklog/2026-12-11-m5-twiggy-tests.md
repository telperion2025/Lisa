# 2026-12-11: M5 Twiggy unit tests and the Lisa 1 boot ROMs

## Twiggy controller (`make twiggytest`, 371 checks)

`pascal/tests/twiggytest.pas` drives the Lisa 1 floppy controller
(`floppyctl.pas` with `Twiggy = True`) through its shared RAM, as the
OS Twiggy driver does (`OS/source-twiggy.text`), with two pattern disks
in the upper ($00) and lower ($80) drives.

- **Sectors 4-32:** 29 addresses spread over both drives, both sides,
  all eight zones (22 down to 15 sectors a track) and the first, middle
  and last sector of a track. Each is read and checked against the
  image block at that address with its tag, read again without checksum
  (RWTS 7), written with a new pattern and tag, read back, and found in
  the image with the blocks either side and the other disk untouched.
- **Commands 4-32:** the $80 handshake and the copy of the command at
  $30; $83 seek and its track and side errors; $85, $86 and $87 on the
  two drives' IST and IMSK bits; DSKDIAG while busy; write and read
  without checksum; the disk id and counters; verify, format track,
  verify track and format, with their confirmation and parameter
  errors; unclamp, clamp and the insert interrupt of the lower drive
  (IST $90); unknown RWTS commands and go bytes (error 1); a disk command
  while an interrupt is pending (error 9); every track's last sector and
  the one past it; bad drive numbers; $88 wait in ROM then $69 $96;
  calling $1FFB; the alive counter; and $89, after which nothing is
  taken until a reset.

One fault found: a whole-disk format (RWTS 3) on a Twiggy cleared only
side 0. The OS formats a Twiggy with one command at head 0, cylinder 0
and then writes its bad block directory (`source-twiggy.text`,
format1_st to format4_st), so the command now clears both sides, as it
already did for a double-sided Sony.

## Boot ROMs on the Lisa 1 (`scripts/check-lisa1-roms.sh`)

The Lisa 1 with the Office System 1.0 Twiggy (`t001`), each ROM
unforced:

| ROM | Sectors read | Result |
|---|---|---|
| H (Lisa 2) | 844 | Office System 1.0 installer |
| B (Lisa 1) | 844 | the same |
| F (Lisa 2) | 844 | the same |
| C (Lisa 1) | 0 | stops in its own checksum loop |
| D (Lisa 1/2) | 0 | halts at $FE00C8 |

ROM F still carries the Twiggy boot code, so it is the third variant
that loads and boots a Lisa 1. C and D remain bad dumps (they fail the
checksum routine that H, F and B pass), so "ROM variant 4" stays open
until a good dump turns up. `lisa2_boot_*_F_old` is the same bytes as F.
