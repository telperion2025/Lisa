# 2026-12-10 — The floppy controller, and the boot gets to the OS

The last entry (`2026-12-10-boot-waits-for-interrupt.md`) ended with the
Workshop 3.0 boot polling a request record that only the floppy controller
could complete. This entry adds that controller to the Pascal emulator.

## What the controller is

On a Lisa 2 the Sony drive is run by a 6504 on the I/O board. The 68000
talks to it only through the 6504's RAM, which it sees as the odd bytes of
$FCC000-$FCC7FF. Two Apple sources describe the interface and agree:

- The controller ROM's own source, "ROM 88" (the Sony ROM, id $88), in
  `images/roms/lisa_rom_collection/Lisa_IO_ROM_88_Sources.zip`. `VAR.text`
  maps the RAM and lists the commands and error codes; `CMD.Text` and
  `LOOP.Text` are the command loop, validation and interrupt logic. (The
  files use CR line endings.)
- The OS's Sony code: `OS/SOURCE-SONYASM.TEXT` (driver) and
  `OS/source-ldmicro.text.unix.txt` (LDSONY, the boot loader's driver).

The details are in `docs/research/hardware-notes.md` §5.

## What was built

`pascal/src/floppyctl.pas` does what the 6504 firmware does with each
command, without running the firmware: no 6504 core, no IWM, no GCR. A
read copies the 12-byte tag and 512 data bytes from the DC42 image into the
RAM buffer; a write copies them back into the image in memory (the file is
not changed). It keeps the firmware's validation order and error codes, IST
and IMSK, FDIR (level 1 and VIA2 PB4), DSKDIAG (VIA1 PB6), the ROM id and
shared parameters at reset, and the $84/$88/$89 cases. Timing is a
placeholder [TBD]: a command is taken after 16 E clocks and a disk command
finishes 2,000 E clocks later.

`pascal/tests/fdctest.pas` (`make fdctest`, part of `make test`) drives it
through the shared RAM as the 68000 does: reset state, handshake, enable,
read, write and read back, parameter errors, pending-interrupt error,
seek, unclamp, wait-in-ROM restart and drop dead.

`lisarun` gains `--fdc-log` (each command), `--no-fdc` and `--screen
FILE.pbm` (the frame buffer the video latch at $FCE800 points to, 720x364).

## Result

With the controller in place, none of the 24 floppy bring-up stubs is
needed: the boot ROM reads the boot blocks itself (no FE1D76/FE1C82 hooks),
and the Workshop loader's I/O works without the 8800CE wrapper and the
other loader shims. `lisarun` now installs them only with `--no-fdc`. The
COPS boot-forcing hooks are still needed (the ROM does not choose the
floppy without a keyboard model).

    build/lisarun --steps 100000000 --fdc-log

- 856K steps: the ROM enables the drive ($86) and reads the boot track.
- 2.4M-7.1M steps: the OS mounts the disk: 376 sectors read, 33 written
  (tracks 2-3 and 6: the file system's catalogue and MDDF), all without
  error. The old poll of $CC5FE0 now completes.
- 7.16M steps: the OS disables and re-enables the drive and ejects the
  disk (unclamp).
- 9.5M steps: it sends $89 to the controller and resets the machine. The
  run ends back in the boot ROM.

The OS source explains the end: `GiveUpGhost` in `OS/source-fsinit.text`
sends `goaway` ($89, "place twiggy ROM in a known state"), blanks the
screen through the pointer at $110 and, for `reset_machine`, forces a double
address error. It is reached from `FS_Shutdown`, after the root process
(`OS/source-PMSPROCS.TEXT`) gets an event asking for shutdown. So the OS
starts, mounts the boot disk, and then something asks it to shut down
before the Workshop shell draws anything (the screen still shows the ROM's
boot picture, `2026-12-10-boot-screen.png`, until it is blanked).

## Lockstep

Python has no controller, so `make lockstep` now runs `lisarun --no-fdc`,
which keeps the old placeholders and stubs. The first 8,000,000 steps
still match.

## Build fixes

On Linux, `make cputest` failed twice before any test ran: the Musashi
harness needs `-lm`, and the per-line loop uses bash arithmetic
(`$((16#...))`) that `/bin/sh` (dash) rejects. The Makefile now links
with `-lm` and sets `SHELL := /bin/bash`. `make test` passes: 260,000
Musashi vectors with no failures, fdctest, and 235 Python tests (6
skipped).

## Next

1. Find what asks the OS to shut down: break on the root process's
   `Wait_Event_Chn` return and read the event (shell exit, an OSQuit
   emergency, or a COPS event such as the power key from the COPS stub).
2. Real timing for the controller and the 68000 (cycle counts).
3. A 6504 core running the controller ROM (`lisa2_5_disk_rom_290B.bin`)
   with an IWM and GCR model would replace this unit; the shared-RAM
   behaviour here is the reference it must match.
