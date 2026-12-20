# Apple's own diagnostics with the real ROMs (2026-12-20)

The ROMs and the diagnostic diskettes are Apple's and are not in this
repository; everything below was run on a Mac that has them, with
`--speed cycles` (`turbo` gives each instruction one E clock, so a test that
measures time must fail in it).

| Diskette | Model | Before | After |
|---|---|---|---|
| Burn-in diagnostics, P/N 889-4011-A (for the 2/10 board) | 2/10 | failed from the first VIA test on | a whole round with no error: ROM, VIA, MMU, shared RAM, serial, clock, error logic, video, memory |
| LisaTest 2.2, short test | 2/10 | CPU and I/O boards failed | CPU, memory and I/O boards passed |
| LisaTest 2.2, short test | 2/5 | CPU and I/O boards failed | CPU, memory and I/O boards passed |
| LisaTest 3.0 (077-0140), short test | 2/5 | I/O board failed | CPU, memory and I/O boards passed |
| LisaTest 1.0 (Twiggy) | Lisa 1 | Continue did nothing | CPU and I/O boards passed; the memory board fails because of where lisarun puts RAM (below) |

The burn-in disk's serial test needs loopback plugs: `--port-a loop --port-b
loop`. On a 2/5 that disk reports its VIA and clock tests as failed, as it
must: they are timed for the 2/10's faster VIAs. LisaTest ends with "a
failure has been found" even when all the boards pass; the error log that
comes on the diskette image already holds entries [S: the likely reason].

## What the tests showed

- **Video**: a frame is 379 lines, 60.0 Hz (we had 371, 61.3 Hz). The state
  PROM's last line repeats until video address bit 7 is set too. The status
  register shows the dot on the beam (bit 4).
- **Error logic**: DIAG1/DIAG2 force errors on writes, soft errors, the bus
  timeout bit, and one NMI until the error is cleared.
- **68000 timing**: each instruction ends on a 4-clock slot, with one slot
  more for CPU-board registers and fast VIAs. A VIA on the E clock
  holds the 68000 until that clock ends: LisaTest's 70-clock polling loop
  has to take 80.
- **6522**: the counter is loaded one clock after its high byte is written,
  and a free-running T1 repeats every N+2 clocks.
- **Floppy controller**: code the 68000 hands it works the DIS, DSKDIAG and
  FDIR lines at 2 MHz; the idle loop pulses DSKDIAG every 0.6 s,
  for longer on the Lisa 1; a called routine starts with the stack at $017C
  (Twiggy) or $01CB (Sony), not $01FF; with no hard
  disk the port reads not busy and not there. The Twiggy
  controller keeps its interrupt mask at $FCC089, not the Sony one's $FCC059:
  LisaTest on the Lisa 1 set it there and then never saw its floppy interrupt.
- **Clock**: the alarm (reset code $FC) and the clock modes.
- **Serial**: a loopback plug returns DTR and RTS as well as the data.

## RAM placement: still open

(Done later the same day: `2026-12-20-rom-s-and-ram-base.md`.)

lisarun puts 512K to 1.5M of RAM at physical address 0. LisaTest 1.0 expects
the first 512K board at $80000 and the second at $100000, and its memory
test fails without that. A trial build with RAM from $80000 gives "LisaTest
has verified that this system is working properly" on the Lisa 1; ROM H and
ROM C size it ($2A4 = $80000, $294 = $180000 with 1 MB), and the Office
System 3.0 starts on it, also with 512K. It changes every hand-off snapshot
and the replacement ROM has to size it too, so it is a change of its own.

## Install scripts that only seemed to work

A read-only disk image is a write-protected diskette, and the Workshop and
Office 1.0 installers do not start from one. `install-workshop.sh`,
`install-office1-lisa1.sh` and `check-environments.sh` now use writable
copies, and `install-workshop.sh` fails when nothing was written (it used to
end with status 0).

`make iotest` checks the emulation fixes without ROMs or diskettes.
