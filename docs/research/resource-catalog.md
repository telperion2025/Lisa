# Lisa Resource Catalog (M0)

Everything found during the 2026-12-06 research pass, with access notes.
Binaries (ROMs, disk images, PDFs) are fetched with
`scripts/fetch-resources.sh`; they are stored in-repo only for development
use under the campaign abandonware policy (see README). Text extracts we
could capture directly are in `docs/manuals/`.

## 1. Boot ROM — source and dumps [C]

Internet Archive item **applelisadocsandmedia_dtc** ("Apple Lisa Document
and Media Collection"), folder
`APPLE SYSTEM INFO - LISA/LCP Lisa Boot ROM/`:

- `Lisa Boot ROM Asm Listing` (778.5 KB) — full assembly listing
- `Lisa Boot ROM RM248.B.TEXT`, `.E.TEXT`, `.G.TEXT`, `.K.TEXT`,
  `.M.TEXT`, `.S.TEXT` (68–91 KB each) — the actual ROM source files
- `LisaBootROMInfo.pdf` (341.6 KB) — ROM information document
- `LisaBootROMAsmListIntro.pdf` (40.1 KB) — listing intro (text extract
  captured in `docs/manuals/lisa-boot-rom-asm-listing-intro.txt`)
- `Lisa Boot ROM XCover` / `XEnd` (12.4 KB each)

Base URL:
`https://archive.org/download/applelisadocsandmedia_dtc/APPLE SYSTEM INFO - LISA/LCP Lisa Boot ROM/`

ROM **binary dumps**: the "LisaEm Original ROM Package" at Macintosh
Repository (https://www.macintoshrepository.org/74470-lisaem-original-rom-package)
collects the standard emulator ROM set (boot ROM + I/O ROM variants).
LisaEm's own distribution (github.com/rayarachelian/lisaem) documents
which ROMs it needs.

## 2. Lisa OS and application disks [C]

- **TOSEC: Apple Lisa (2012-04-23)** — 32 disk images, complete Office
  System 7/7, Workshop, LisaTest, LisaGuide:
  `https://archive.org/download/Apple_Lisa_TOSEC_2012_04_23/Apple_Lisa_TOSEC_2012_04_23.zip`
  (inventory list captured in `docs/manuals/tosec-disk-inventory.txt`)
- **Apple Lisa Software** — alternative disk set:
  `https://archive.org/download/lisa-software/Lisa Software.zip`
- **Mac GUI download**: Apple Lisa Software Disk Images
  (macgui.com/downloads/?file_id=34886)
- **Lisa OS 3.1 source** (CHM release, January 2023): project owner directed this is
  public domain and may be committed to the repo. Direct archive URL seen in public
  metadata: `https://d1yx3ys82bpsa0.cloudfront.net/source/lisa-source.zip` (also
  distributed via CHM form: https://info.computerhistory.org/apple-lisa-code).
  Original CHM distribution was under Apple Academic License Agreement; owner
  direction overrides the earlier "do not commit" note.

## 3. Hardware documentation (bitsavers tree + mirrors) [C]

Canonical tree: `bitsavers.org/pdf/apple/lisa/` (blocks automated
access). Working mirrors used for this research:

- **decromancer mirror**: `https://archive.decromancer.ca/bitsavers.org/pdf/apple/lisa/`
- **CHM mirror**: `bitsavers.computerhistory.org/pdf/apple/lisa/`
- **archive.org bitstreams**: e.g.
  `https://archive.org/details/bitsavers_applelisahReferenceManualJul81_5868842`

Key documents (with archive.org full-text mirrors):

| Document | Where |
|---|---|
| Lisa Hardware Reference Manual (Jul 1981) | bitsavers `hardware/Lisa_Hardware_Reference_Manual_Jul81.pdf`; extract in `docs/manuals/` |
| Lisa Hardware Manual (Sep 1982) | bitsavers `hardware/Lisa_Hardware_Manual_Sep82.pdf` |
| Lisa Owners Guide (1983) | archive.org `bitsavers_applelisaorsGuide1983_10448859` |
| Lisa Operating System Reference Manual (Mar 1982) | archive.org `bitsavers_applelisaomReferenceManualMar82_3644041` |
| Lisa Device Driver Manual | in DTC item `LCP Lisa Operating System/Lisa Device Driver Manual/` |
| Lisa service/schematics | DTC item `LCP Lisa Hardware/Lisa Schematics/`, bitsavers `hardware/` board photos |
| Lisa 1→2 upgrade manual (9.4 MB) | DTC item `LCP Lisa Hardware/Lisa1to2Upgrade.pdf` |
| CS460 Lisa hardware course notes | DTC item `LCP Lisa Hardware/LisaHardwareInfoCS460.pdf`; extract in `docs/manuals/` |
| Lisa patents | DTC item `LCP Lisa Hardware/Lisa Patents/`; bitsavers `_patent.pdf` |

## 4. Reference emulators (read, run and compare; not dependencies) [C]

Local clones (outside the repo): `~/mirrors/emulators/` holds `lisaem`
(and the identical `lisaem-ref`), `lisaem-1.2.x` (identical to
`lisaem-1.2.6.2`) and `mame`. Rules: house rule 3 in
`docs/handoff-opencode.md`.

- **LisaEm** — https://github.com/rayarachelian/lisaem (GPL v3; wxWidgets;
  the canonical Lisa emulator; read and compare, never copy code: this project is MIT)
- **MAME** — https://github.com/mamedev/mame, `src/mame/apple/lisa*`
  (BSD-3-Clause; may be adapted with its notice kept)
- **granny-smith** — https://github.com/pappadf/granny-smith (browser
  Lisa 2 → PowerMac emulator; boots Lisa OS)

## 5. General references [C]

- LisaFAQ: https://lisafaq.sunder.net/single.html (extract captured;
  the single-page FAQ truncated at ~32 KB, browse the multi-page version
  for section 3.16+ details)
- Wikipedia: https://en.wikipedia.org/wiki/Apple_Lisa (full article
  captured during research)
- ArchiveOS: https://archiveos.org/lisaos/ (blocked automated access
  during this pass)

## 6. Wanted / community acquisition notes (not blocking)

- **341-0261D (I/O ROM 88, Lisa 2/10)**: not on critical path (M3 uses A8 / 341-0290B). Repo has 341-0281D which is likely ROM 88 (service part number; reset vector $1432 matches IO_ROM_88 listing). Confirm via byte diff against `docs/manuals/pdf/IO_ROM_88_Listing_Dec83.pdf` and `images/roms/lisa_rom_collection/Lisa_IO_ROM_88_Sources.zip`. For a true 0261D dump: ask LisaList/68kMLA/AppleFritter (owners can read 2732 EPROMs); check MAME Lisa driver ROM set.
- **Video-state PROM (MMI 6309-J, 256x8)**: contents needed, but no specific physical dump required. Video-timing state machine reconstructable via LisaEm differential + HW manual (M2). Serial number should be synthetic in emulation. Screen-mod variant defer to M6. Community dump welcome (normal variant). Refs: LisaFAQ 3.14.5, Michael Engel lisaprom, RolandJuno/Lisa-PROM.
- **Lisa 1 I/O ROM "40"**: 341-0138 D/E/F likely cover this (Twiggy 6504 FDC ROMs); confirm during M5.

## 7. License and storage policy summary

- Apple CHM source (Lisa OS 3.1 + apps): stored in repo per project owner direction
  (owner states public domain; original CHM distribution was under Apple Academic
  License Agreement). Hardware notes should still be written in our own words where possible.
- ROM dumps and disk images: presumed abandonware; may be stored in-repo
  for development and regression testing; removed promptly on
  rights-holder request (README NOTICE).
- bitsavers/archive.org documents: public preservation archives; text
  extracts kept with provenance headers in `docs/manuals/PROVENANCE.md`.


## vintagecomputer.ca (2026-12-06 check)

Source: https://vintagecomputer.ca/files/Apple/Lisa/

Directories present: `firmware/`, `schematics/`, `SunRemarketing/`, `Testing/`, `Twiggy/`.
- `schematics/` and `Testing/` were empty at time of check.
- `firmware/Lisa1/` contained `CPU-U13D-341-0175-REVB-AM2764DC.bin`, `CPU-U14D-341-0176-REVB-AM2764DC.bin`, `IO-341-0138-REVF-D2732A.bin` (SHA1: `a6fa3047...`, `f46d3a53...`, `872211d2...`) — all identical to ROMs already in `images/roms/lisa_rom_collection/`.
- `Twiggy/Twiggy-5.25-final.zip` contained 3D-print STL/3MF case files (not emulator-useful).
- `SunRemarketing/` contained MacWorks Plus hard disk install instructions and Sun Remarketing catalogs (historical/marketing; not stored).
