# Lisa BSD: our own BSD-style Unix for the Lisa (draft)

Status: draft design, roadmap M9-LisaBSD (steps 921-941). Nothing is built
yet. This replaces the UniPlus milestone: no complete Lisa UniPlus floppy set
is available, and a Unix of our own can be kept, changed and shipped with the
emulator, which UniSoft's could not.

## What it is

Lisa BSD is an original Unix kernel written in Pascal for the Lisa's 68000
and its segment MMU, with a userland built from BSD-licensed C sources. It boots from a
ProFile or the Widget like the Office System and Xenix do, through the Lisa
boot ROM, so it runs on the emulator and would run on a real Lisa 2. It needs
no emulator changes: it uses only the hardware lisarun already models.

It is not a port of NetBSD, OpenBSD or FreeBSD. Those need a paged MMU (a
68020 with a 68851, or a 68030 or later) and far more than 2 MB of memory.
The Lisa has a 68000 and segment registers, which is the shape of a PDP-11
with memory management, so the right model is the classic swapping Unix of
V7 and 2.11BSD, with the 4.4BSD system call interface and tools on top.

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

- `lisabsd/sys/`: the kernel, in Free Pascal (the same compiler as lisarun),
  cross-compiled for the `m68k-embedded` target with `-Cp68000`, plus a little
  68000 assembly for traps, context switch and the boot block. Units follow
  the classic kernel split: `proc`, `sched`, `swap`, `trap`, `sysent`, `bio`,
  `ffs`, `tty`, and one unit per device driver.
- The system call interface is the 4.4BSD one (numbers, argument layout and
  `errno` values), declared once in Pascal and generated as a C header, so C
  programs see an ordinary BSD kernel.
- `lisabsd/boot/`: the ProFile boot block and second-stage loader.
- `lisabsd/lib/`, `lisabsd/bin/`, `lisabsd/usr.bin/`: libc and the tools.
- `scripts/lisabsd-mkroot.py`: builds a Berkeley fast file system root disk
  image on the host, so no install floppies are needed.
- `lisarun --install lisabsd`: writes that image to a ProFile or Widget file.

## Sources and licences

- Kernel: written here, under this repository's licence. 2.11BSD and the
  Lions commentary on V6 are read for design only; no code is copied from
  them, which keeps the AT&T-era licence questions out of the tree.
- Userland and libc: 4.4BSD-Lite2 (1995), which is BSD-licensed and free of
  AT&T code. Where Lite2 lacks a tool, it is written here or taken from a
  BSD-licensed later release, with the source recorded in ACKNOWLEDGEMENTS.md.
- Every imported file keeps its copyright header; `third_party/` holds the
  licence texts.

## Choices

1. **Language of the kernel: Pascal** (decided 2026-12-12). It is the Lisa's
   own systems language and what lisarun is written in. The userland stays in
   C, built with gcc `-m68000`, so the BSD tools need no rewriting; the two
   meet only at the system call trap.
2. **Native compiler.** The first target is programs cross-compiled on the
   host. A C compiler running on the Lisa itself is after the 1024.
3. **Graphics.** Lisa BSD starts as a text console. A windowing layer on the
   Lisa's bitmap screen is also after the 1024.
