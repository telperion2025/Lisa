# 2026-12-10: keyboard and mouse, and the Workshop installed on a ProFile

Goal: mouse and keyboard input, then a hard disk to install the Workshop
onto. Result: the Workshop 3.0 installer, driven by scripted mouse clicks
and disk swaps, initializes an emulated 5 MB ProFile and installs onto it;
the Lisa then starts up from the ProFile to the Workshop command line, and
typed keys work there.

![The installer: choose the disk, then the end of the install](2026-12-10-workshop-install.png)

![Started up from the ProFile](2026-12-10-workshop-hd-boot.png)

![FILE-MGR, List, on the ProFile](2026-12-10-workshop-hd-files.png)

## Keyboard and mouse: the COPS (`pascal/src/cops.pas`)

Modelled at the bytes on the keyboard VIA's port A, from the hardware
manual (pp.26-36) and LibHW's COPS code (`LIBHW-DRIVERS`: COPSCMD writes a
command to port A without handshake, waits for CRDY on PB6 to read 1 then
0, and pulses DDRA to output; the interrupt reads port A on CA1).

- Power-on sends the reset code with keyboard id $BF (US) and "mouse
  plugged". Commands: port on/off, read clock (answers $80 $Ex and 5 clock
  bytes, all zero: the Workshop's dates read 01/01/84), mouse on/off and
  interval, NMI key and LEDs (taken, ignored).
- Key codes are drrr nnnn (hardware manual p.33); mouse motion is $00 dx dy,
  split into packets of at most 127.
- `inputscript.pas` reads a script for `lisarun --input`: `key`, `move`,
  `mouseto x y` (closed loop: reads the OS's own MousX/MousY, found by
  LibHW MouseLocation's code), `button`, `click`, `screen`, and now
  `insert` (waits for the OS to eject, lets it put up its prompt, then
  inserts). Steps written `+N` count from the previous event. Re-inserted
  diskettes keep what the OS wrote to them (`TLisaMachine.Disks`).

## The ProFile (`pascal/src/profile.pas`)

From the boot ROM (RM248.B) and the OS driver (OS/SOURCE-PROFILEASM); the
interface is written up in `docs/research/hardware-notes.md` §6.

- Port B: OCD, BSY (also CA1, with PCR bit 0 choosing the edge; the OS
  waits for it by interrupt), ENBL, DIR, CMD. The drive answers each CMD
  with a response byte and BSY, takes the host's $55, does the work and
  releases BSY. Command bytes and block data go through register 1,
  handshake bytes through register 15.
- Block $FFFFFF returns the status block (name PROFILE, drive type 0,
  9728 blocks). The image is raw 532-byte blocks; `lisarun --hd FILE`
  creates it blank if missing and saves it after the run.
- `--hd-log` prints each handshake and block; `--boot-hd` makes the boot
  forcing start up from the hard disk (boot id 0, PROBOOT) instead of the
  floppy.

### What it took

1. The OS addresses the parallel VIA at $FCD801 and the keyboard VIA at
   $FCDC01 (source-PROFILE), the ROM at $FCD901 and $FCDD81. With the full
   I/O model on, odd addresses $FCD800-$FCDBFF are the parallel VIA
   (stride 8) and $FCDC00-$FCDFFF the keyboard VIA (stride 2).
2. The OS's PROF_INIT and the ROM's PROINIT both do read-modify-writes of
   ORB before DDRB is set, which briefly asserts CMD if undriven lines read
   0. The model treats ENBL/DIR/CMD as pulled up while they are inputs, and
   a CMD released before the drive answers cancels the answer [TBD: real
   ProFile behaviour].
3. Booting from the ProFile, the OS loader waited forever for the vertical
   retrace: it clears and re-enables the retrace interrupt with one long
   write to $FCE018, which on the 68000 is two word cycles ($FCE018 and
   $FCE01A). Long I/O accesses are now two word accesses (full I/O model
   only; the Python reference makes one).
4. The loader then entered LisaBug ("Level 7 Interrupt"): it does so when
   the word at $10000 is not -1 (source-LOADER, debug mode "via boot
   prom"). The boot forcing skips the memory tests that would leave -1
   there, so it now writes -1 [TBD: the tests' last pattern].

## Installing

`scripts/install-workshop.sh` does the whole install and then boots the
result (about 80 s for 1G steps, then 60M steps to the Workshop prompt).
Disks 1 and 2 are the bitsavers images; disks 3-6 are the TOSEC "Lisa
WorkShop (1984)(Apple)(Disk N of 9)" images, which are the same 3.0 set
(volume names "Workshop Pascal N 3.00"). The installer asks for disks 2-6
and then disk 1 again, and ends with "The minimal Lisa Workshop Pascal
System software has been installed". The ProFile then holds 15,236
written blocks; booting from it reads 1,112.

## Checks

- `make test`: CPU vectors, fdctest, the new profiletest (handshake, write
  and read back block 5, status block, image file), Python 235 passed /
  6 skipped.
- `make lockstep STEPS=8000000`: traces identical for 8M lines.
- The floppy boot without `--hd` still reaches the installer at 16M steps.

## Open

- The ROM's own boot (without the forcing hooks) stops at CPU error 42,
  the video test: the retrace must come within its 20 ms timeout, which
  our instruction timing (one E clock per instruction) makes too short.
- The clock reads zero; the drawn cursor sits at the top left although
  MousX/MousY move.
- ProFile timing and error statuses are not modelled.
