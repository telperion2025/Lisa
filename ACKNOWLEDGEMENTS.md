# Acknowledgements

This emulator has its own code, but it has not been written in isolation.
It builds on decades of work by people who documented, preserved and emulated
the Apple Lisa. This page credits that work and states plainly where this
project has referred to other people's emulators.

This is **not a clean-room implementation**. The source of other emulators
has been consulted, as set out below, and Musashi's source is included in
this repository as a test reference.

## Other emulators

Other emulators are used openly as references: their source is read and
their behaviour compared against this project's, with the aim of doing
better than them. The rules are in `docs/handoff-opencode.md` (house rule 3):
no wrappers, behaviour learned only from them is marked suspected until
confirmed from Apple sources or hardware, and any adapted code keeps its
original copyright notice. No LisaEm code is copied: it is GPL v3 and this project is MIT-licensed.
Every use is recorded here.

### LisaEm

LisaEm by Ray Arachelian (https://lisaem.sunder.net,
https://github.com/rayarachelian/lisaem; GNU GPL v3) is the long-standing
Lisa emulator, and this project owes it a real debt.

- **Documentation:** LisaEm's project notes
  (https://lisa.sunder.net/LisaProjectDocs.txt) were read for how its COPS,
  VIA and video-state code is organized (`docs/research/cops-input.md`).
- **Fork features:** the descriptions of pull requests #74 and #85 in the
  arcanebyte/lisaem fork (tracing and scripted keyboard/mouse input) were read
  to plan differential tests.
- **Source:** on 2026-12-09 and 2026-12-10, copies of the LisaEm source
  (`rayarachelian/lisaem`, `lisaem-1.2.x` and `lisaem-1.2.6.2`) were cloned and
  searched by keyword for the names of the Pascal Workshop loader's routines
  and for ROM addresses (`CLOAD_LLD`, `FINDSPAR`, `FE1D76` and similar), while
  trying to identify the Workshop boot loader
  (`docs/research/progress-log.md`,
  `docs/research/external/lisa-pascal-workshop-cloader/SOURCES.md`).
- No LisaEm code has been copied into this repository.

### MAME

MAME's Apple Lisa driver (https://github.com/mamedev/mame,
`src/mame/apple/lisa*`; BSD-3-Clause; copyright holders Raphael Nabet and
Olivier Galibert) and the rest of the MAME source were cloned on 2026-12-10
and searched by keyword in the same search for the Workshop loader
(`docs/research/progress-log.md`). On 2026-12-10 its MMU
(`src/mame/apple/lisammu.cpp`) was read for the stack-segment limit rule,
which the Lisa OS loader source then confirmed, and its `lisa.cpp` and
`lisavideo.cpp` were read for the VIA addresses, interrupt levels, VIA clock
and status register bits (see `docs/research/hardware-notes.md`). No MAME code has been copied into this
repository.

### Musashi

Musashi, the 68000 CPU core by Karl Stenerud (MIT-style licence; copyright
1998-2002 Karl Stenerud), is included in `third_party/musashi/`
with its licence. It is built into a small test harness
(`third_party/musashi/harness.c`) and used by
`tests/test_m1_differential_musashi.py` to compare this project's CPU core
against it instruction by instruction, and `pascal/tests/musashi_vectors.c`
links it to generate the random test vectors that check the Free Pascal
68000 core. It is a test reference only; the emulator itself does not use it.

### python_to_pascal

`pascal/lisarun.pas` reads its command line with ArgParse, a Free Pascal
translation of CPython's `argparse` from the project owner's
[python_to_pascal](https://github.com/telperion2025/python_to_pascal)
repository, copied unchanged into `third_party/python_to_pascal/` with its
shared-types unit PyTypes. ArgParse is derived from CPython (Copyright (c)
Python Software Foundation) and stays under the PSF License Version 2; its
licence text and change summary are kept alongside it.

### font8x8

The window's menu (`pascal/src/winmenu.pas`) draws its text with the 8x8
font in `pascal/src/font8x8.inc`, taken from Daniel Hepper's
`font8x8_basic.h` (https://github.com/dhepper/font8x8), which is public
domain; it comes from Marcel Sondaar's `font8_8.asm` and IBM's public
domain VGA fonts.

### Free Pascal run-time library (Carthage)

Carthage, our former Pascal Unix, is kept in `history/carthage`. Its
`system` unit (`history/carthage/carthage/rtl/system.pp`) is Free Pascal 3.2.2's
system unit for embedded targets (`rtl/embedded/system.pp`), changed for
Carthage (the changes are marked "Carthage"), and `rtldefs.inc`,
`sysosh.inc` and `systhrd.inc` beside it are Free Pascal's embedded
target files. They keep their Free Pascal copyright notices and stay
under the Free Pascal run-time library licence: the GNU Library General
Public License with the static linking exception, in
`history/carthage/carthage/rtl/COPYING.FPC`, which lets Carthage's programs link them
whatever the programs' own licence. The rest of Carthage (kernel, boot
block, runtime additions, shell and commands) is written here under this
repository's MIT licence. The Free Pascal compiler itself is fetched and
built on the host by `scripts/m68k-tools.sh` and is not in the
repository.

## Documentation and preservation

- **Apple Computer**, for the Lisa hardware manuals, the boot ROM source
  listing (RM248), the Lisa OS and Pascal Workshop software, and the MMU
  patent (US 4,926,316).
- **Computer History Museum**, for the 2023 release of the Lisa OS source.
- **bitsavers.org**, for scans of manuals, listings and disk images.
- **Ray Arachelian's LisaFAQ** (https://lisafaq.sunder.net), for its
  hardware and software notes.
- **Hans Otten**, for the Lisa Pascal source and documentation archive.
- The **TOSEC** project, for the catalogued Apple Lisa disk image set.
- **Microsoft and The Santa Cruz Operation**, for Xenix 3.0 for the Lisa 2,
  and bitsavers.org for its disks and its Installation Guide, which
  `scripts/xenix.sh` follows.
- LisaEm's `patchxenix.c`, read for the X/ProFile patches it
  describes (not needed here, and nothing taken from it).

Where a fact in this repository comes from a particular source, the research
notes under `docs/research/` and `docs/manuals/PROVENANCE.md` record it.
