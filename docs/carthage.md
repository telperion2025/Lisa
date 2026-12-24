# Carthage: a Pascal Unix for the Lisa

Carthage is a Unix written in Pascal: a PUNIX, and Carthage was the Punic
city.

Status: Carthage 0.1 boots multi-user on the Lisa 2/5, the Lisa 2/10 and the
Macintosh XL, with logins on the console and serial port B (roadmap
M9-Carthage, steps 921-941; the worklog is
docs/worklog/2026-12-14-carthage.md). It replaces the UniPlus milestone: no
complete Lisa UniPlus floppy set is available, and a Unix of our own can be
kept, changed and shipped with the emulator, which UniSoft's could not.

## Running it

    make carthage-tools                  # once: the 68000 cross compiler
    scripts/carthage.sh install          # make carthage, then a fresh disk
    scripts/carthage.sh start            # a window; log in as root or lisa

`install` and `start` take a model, `2/5` (a 5 MB ProFile, the default),
`2/10` (the internal Widget) or `macxl`. `lisarun --install carthage --hd FILE`
writes the disk on its own (sized for the model's drive) and the machine
preset `FILE.settings` beside it. `make carthage-check` (or
`scripts/carthage.sh check`) is the regression test: on each model it boots,
logs in, runs a few commands, powers off, boots again and checks that the
file system was left clean. `scripts/carthage.sh serial` logs in on port B.
In the window the Clear key is ESCAPE (for vi) and Apple is CONTROL;
`poweroff` shuts down and turns the Lisa off.

The commands: `cat chmod clear cp date df echo ed env false grep head hello
hostname kill ln login lpr ls mkdir more mv passwd ps pwd rm rmdir sh sleep
stty sync tail tee touch true uname vi wc` in /bin, and `fsck getty init
reboot` (with `halt` and `poweroff`) in /sbin. `sh` is a Bourne-style
shell with pipes, redirection, `if`/`while`/`for`, command substitution,
globbing and job control (^Z, `jobs`, `fg`, `bg`). `lpr` prints on the
ImageWriter on port A (`lisarun --printer FILE.pdf`).

Limits in 0.1: 20 processes, 64 open files, 28 disk buffers; a process's
text, data and stack are one block of physical memory (about 250 KB at most
on a 1 MB Lisa), so text is not shared; the clock reads the COPS and is
taken as UTC; there is no networking, no C compiler and no native Pascal
compiler.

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
  at most 2 MB (docs/worklog/2026-12-10-mmu-hardware-rules.md), and starts
  at $80000 when less than 2 MB is fitted: the kernel sees it from 0. A
  disk installed before 2026-12-20 has a kernel that does not know this and
  stops with `panic: no init` on such a Lisa. Start it with `--ram 2M` to
  copy files off, then install afresh.
- **Contexts.** The MMU holds four sets of segment registers. Context 0 is the
  kernel; contexts 1-3 hold the three most recently run processes, and a switch
  to any other process reloads a context's registers. A process gets text,
  data and stack segments in one block of physical memory; text is
  read-only (sharing it between processes is for later).
- **Devices.** Console on the 720x364 screen (a fixed-width font, 90x40 text;
  76x47 on the Macintosh XL's 608x431, found from the boot ROM's version),
  keyboard and mouse through the COPS, clock from the COPS and the VIA timers,
  ProFile and Widget through the parallel port, serial A and B on the Z8530,
  and the ImageWriter on a serial port. All of these already work in lisarun
  under the Office System and Xenix.

## Layout

Everything is built by Free Pascal on the host, cross-compiling for the
`m68k-embedded` target with `-Cp68000` (`scripts/carthage-tools.sh` builds
the compiler; `scripts/carthage-build.sh`, run by `make carthage`, builds
the rest into `build/carthage/`).

- `carthage/boot/boot.s`: the boot block. The boot ROM loads it from block 0
  of the ProFile or Widget; it reads the disk label at offset $1E0 and loads
  the kernel from the blocks after it to $30000.
- `carthage/sys/`: the kernel. `locore.s` (traps, interrupts, context
  switch, copying), `machdep` (MMU, COPS, VIA), `kern` (processes, memory
  and swap maps, the scheduler and swapping), `traps` (exceptions, the
  clock, system call dispatch), `sysent` and `sysent.inc` (the 4.4BSD
  system call numbers and constants, shared with the runtime library),
  `sysproc` and `sysfile` (the calls), `bio` (the buffer cache), `hd` (the
  ProFile and Widget driver, ProFile commands on both), `ffs` and `fs.inc`
  (the Berkeley fast file system, 1 KB blocks), `file_` (open files and
  pipes), `tty` (terminals with termios, process groups and job control;
  serial output driven by the Z8530's transmit interrupt), `cons` (the
  screen and keyboard), `dev` (the device switch: console, ttya, ttyb,
  mem/null/zero, rhd0, tty, lp).
- `carthage/rtl/`: the runtime library: Free Pascal's embedded `system`
  unit changed for Carthage (the heap over `break`, files over the system
  calls, `ParamStr` from exec's stack), `crt0.s` and `m68kmath.s` (32-bit
  multiply and divide with MULU and DIVU, in place of the RTL's bit-at-a-
  time ones).
- `carthage/lib/`: `cunix` (the system calls and the C library's share of
  helpers, written in Pascal), `cpwd` (passwd and group files, password
  hashes), `cregex` (ed-style regular expressions).
- `carthage/cmd/`: each command one Pascal program.
- `carthage/etc/` and `carthage/proto`: the root file system's
  configuration files and the list of what goes where.
- `carthage/tools/mkroot.pas`: a host program that builds the root disk
  image (boot block, label, kernel, file system, swap area) from the proto
  list, converting each ELF program to Carthage's a.out format.
- `lisarun --install carthage`: writes that image to a ProFile or Widget file.

## Sources and licences

- All code is written here, in Pascal (and a little 68000 assembly), under
  this repository's licence, except the Free Pascal run-time library files
  in `carthage/rtl/`, which keep their LGPL-with-linking-exception licence
  (`carthage/rtl/COPYING.FPC`, ACKNOWLEDGEMENTS.md).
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
