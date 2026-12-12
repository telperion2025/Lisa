# Carthage: a Pascal Unix for the Lisa (draft)

Carthage is a Unix written in Pascal: a PUNIX, and Carthage was the Punic
city.

Status: draft design, roadmap M9-Carthage (steps 921-941). Nothing is built
yet. This replaces the UniPlus milestone: no complete Lisa UniPlus floppy set
is available, and a Unix of our own can be kept, changed and shipped with the
emulator, which UniSoft's could not.

## What it is

Carthage is a BSD-style Unix written entirely in Pascal: the kernel, the
runtime library, the shell and the tools. It runs on the Lisa's 68000 and its
segment MMU, and boots from a ProFile or the Widget like the Office System and
Xenix do, through the Lisa boot ROM, so it runs on the emulator and would run
on a real Lisa 2. It needs no emulator changes: it uses only the hardware
lisarun already models.

Pascal is the Lisa's own systems language (the Lisa OS and the Office System
were written in it) and what lisarun is written in, so one language and one
compiler, Free Pascal, covers the emulator and everything that runs inside it.

It is not a port of NetBSD, OpenBSD or FreeBSD. Those need a paged MMU (a
68020 with a 68851, or a 68030 or later) and far more than 2 MB of memory.
The Lisa has a 68000 and segment registers, which is the shape of a PDP-11
with memory management, so the right model is the classic swapping Unix of
V7 and 2.11BSD, with the 4.4BSD system call interface and commands.

## Hardware rules that shape the kernel

- **Swapping, not paging.** A 68000 cannot restart an instruction after a bus
  error, so a missing page cannot be fetched and retried. A process is either
  wholly in memory or wholly swapped out to the hard disk.
- **Segments.** The MMU maps the 16 MB logical space as 128 segments of
  128 KB, each with an origin (SORG, 512-byte units), a limit (SLIM) and an
  access code (read-only, read-write, stack, I/O, invalid). Physical memory is
  at most 2 MB (docs/worklog/2026-12-10-mmu-hardware-rules.md).
- **Contexts.** The MMU holds four sets of segment registers. Context 0 is the
  kernel; contexts 1-3 hold the three most recently run processes, and a switch
  to any other process reloads a context's registers. A process gets text,
  data and stack segments; text is read-only and shared between processes
  running the same program.
- **Devices.** Console on the 720x364 screen (a fixed-width font, 90x40 text),
  keyboard and mouse through the COPS, clock from the COPS and the VIA timers,
  ProFile and Widget through the parallel port, serial A and B on the Z8530,
  and the ImageWriter on a serial port. All of these already work in lisarun
  under the Office System and Xenix.

## Layout

Everything is built by Free Pascal on the host, cross-compiling for the
`m68k-embedded` target with `-Cp68000`.

- `carthage/sys/`: the kernel, plus a little 68000 assembly for traps, context
  switch and the boot block. Units follow the classic kernel split: `proc`,
  `sched`, `swap`, `trap`, `sysent`, `bio`, `ffs`, `tty`, and one unit per
  device driver.
- `carthage/boot/`: the ProFile boot block and second-stage loader.
- `carthage/rtl/`: the Carthage runtime library, a Free Pascal `system` unit
  and a `unix` unit for this target, so ordinary Free Pascal programs
  (`WriteLn`, files, the heap, `ParamStr`) build for Carthage unchanged. It
  takes the place of libc.
- `carthage/bin/`, `carthage/usr.bin/`, `carthage/sbin/`: `init`, `getty`,
  `login`, the shell (`psh`, with pipes, redirection and job control) and the
  commands, each a Pascal program.
- `scripts/carthage-mkroot`: builds a Berkeley fast file system root disk
  image on the host, so no install floppies are needed.
- `lisarun --install carthage`: writes that image to a ProFile or Widget file.

The system call interface is the 4.4BSD one (numbers, argument layout and
`errno` values), declared once in `carthage/sys/sysent.pas` and shared by the
kernel and the runtime library.

## Sources and licences

- All code is written here, in Pascal, under this repository's licence.
- 4.4BSD-Lite2 (BSD-licensed) is the reference for what each command and
  system call does: its manual pages, options and output formats. Where a
  routine is translated from it rather than written fresh, the file keeps the
  Berkeley copyright notice, and ACKNOWLEDGEMENTS.md says so.
- 2.11BSD and the Lions commentary on V6 are read for design only; no code is
  taken from them, which keeps the AT&T-era licence questions out of the tree.

## Choices

1. **All Pascal** (decided 2026-12-12): kernel, runtime library, shell and
   commands. No C compiler is needed to build or run Carthage.
2. **The shell** is our own Bourne-style shell with csh-style job control,
   not a translation of `sh` or `csh`.
3. **Native compiler.** The first target is programs cross-compiled on the
   host. A Pascal compiler running on the Lisa itself is after the 1024.
4. **Graphics.** Carthage starts as a text console. A windowing layer on the
   Lisa's bitmap screen is also after the 1024.
