# Acknowledgements

This emulator has its own code, but it has not been written in isolation.
It builds on decades of work by people who documented, preserved and emulated
the Apple Lisa. This page credits that work and states plainly where this
project has referred to other people's emulators.

This is **not a clean-room implementation**. The source of other emulators
has been consulted, as set out below, and Musashi's source is included in
this repository as a test reference.

## Other emulators

The project's rule is that no code is copied from other emulators and that
they serve mainly as differential references (run them and compare
behaviour). Their source has nonetheless been read, as recorded here.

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
(`docs/research/progress-log.md`). No MAME code has been copied into this
repository.

### Musashi

Musashi, the 68000 CPU core by Karl Stenerud (MIT-style licence; copyright
1998-2002 Karl Stenerud), is included in `third_party/musashi/`
with its licence. It is built into a small test harness
(`third_party/musashi/harness.c`) and used by
`tests/test_m1_differential_musashi.py` to compare this project's CPU core
against it instruction by instruction. It is a test reference only; the
emulator itself does not use it.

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

Where a fact in this repository comes from a particular source, the research
notes under `docs/research/` and `docs/manuals/PROVENANCE.md` record it.
