# 2026-12-10: the boot ROM's self-tests, the clock and the cursor

Goal: clear the three open issues from the ProFile work: the ROM's CPU
error 42 without the boot shortcuts, the clock reading zero, and the
cursor stuck at the top left.

Result: with `--no-forcing` the boot ROM now passes all its self-tests
and starts up from the ProFile on its own (or, with no hard disk, puts up
its Startup From menu, from which Apple-2 boots the floppy). The clock runs
from the host's time, and the cursor follows the mouse.

![The ROM's Startup From menu (no hard disk)](2026-12-10-rom-startup-menu.png)

![The Workshop's Time command](2026-12-10-workshop-clock.png)

## The self-tests

Each fix uncovered the next test (error codes from RM248.E):

1. **42, video** (RM248.S VIDTST). The test waits at most 3,572 polls of
   the status register for the vertical retrace, "about 20 ms". At one E
   clock per instruction the polls took only 7,144 E clocks, less than a
   16.7 ms frame (8,490). On the 68000 an I/O access waits for the E clock
   (VIAs) or for the board's wait states, so every I/O access now costs one
   more E clock (`TLisaIO.PendingTicks`).
2. **42 again, serial number** (RDSERN, same test). The ROM syncs to the
   retrace and reads 56 + 56 words at $FE8000; bit 15 of each is one bit
   of the video PROM's serial number, with a sync byte $FF and a checksum.
   `lisaio` serves a 112-bit stream that restarts when the retrace
   interrupt is enabled. The number is made up [TBD]: all-zero data with
   the checksum nibbles 2, 2. The last data bit before each sync must be 0,
   or the ROM finds the sync one bit early.
3. **43, parity** (PARTST). The ROM writes a word with write-wrong-parity
   on ($FCE006), turns checking on ($FCE01E) and reads it back. It expects
   an NMI, status bit 1 low, and the word's physical address >> 5 at
   $FCF000. `lisaio` now keeps the words written with wrong parity and
   raises level 7 (taken whatever the mask) on reading one. $FCE01C turns
   checking off and clears the error.
4. **55, serial port A** (SCCTEST). The ROM writes all 256 values to WR2
   through channel A and reads them back, then sends 256 bytes through
   channel B in local loopback. `pascal/src/scc.pas` is a Z8530 at that
   level: register pointer, WR2, WR9 reset, WR14 loopback, RR0, RR2.

With no drive on the parallel port, OCD now reads 1 (cable open), so the
ROM doesn't wait for a ProFile that isn't there.

## The clock

The COPS answered every clock read with 1984, day 1, 00:00. It now keeps a
running clock (year 0-15 from 1980, day, hour, minute, second, tenth) that
advances on emulated time, and takes the set-clock commands ($2x with the
s bit, $1n nibbles in the order aaaaa y ddd hh mm ss t; manual p.36).

- `lisarun` sets it from the host's local time. The Lisa calendar only
  spans 1980-1995 (LibHW TIMERS), so a later year shows as the latest year
  in that span with the same calendar: 2026 shows as 1987. The earliest
  match, 1981, made the Workshop shell call the date invalid and ask for
  one at startup.
- `--fixed-clock` keeps 1984 day 1 for repeatable runs; `--clock
  YYYY-MM-DD[THH:MM]` sets a date.

## The cursor

LibHW moves the drawn cursor in its vertical retrace handler, which ends
with one long write to $FCE018 (clear and re-enable). Before long I/O
accesses became two word cycles (the ProFile change), that write left the
interrupt disabled after the first frame, so the cursor never moved. With
that change in, the cursor follows `mouseto` in the installer.

## Other changes

- `scripts/install-workshop.sh` uses relative steps with wider gaps (the
  I/O wait states slow the boot: the installer now appears by 20M steps,
  not 15M), and starts the result up with `--no-forcing`.

## Checks

- `make test`: CPU vectors, fdctest, profiletest, Python 235 passed / 6
  skipped. `make lockstep STEPS=8000000`: identical (all of this is off
  with `--no-fdc`).
- `scripts/install-workshop.sh`: install as before (15,236 blocks written),
  then the ROM starts up from the ProFile with no shortcuts.

## Open

- The serial number is invented; the alarm, power off and the speaker are
  not modelled; the SCC has no timing, interrupts or outside connection.
- Instruction timing is still one E clock per instruction plus one per I/O
  access, not real 68000 cycle counts.
