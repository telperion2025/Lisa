# Provenance and license notes for docs/manuals

All files in this directory are text captures of public preservation
archives, kept with their sources and license status noted in each
file's header comment. Policy (per repo README and the Pre-1990
Emulation Campaign ROM/disk policy, 2026-11-28):

- ROM and disk images and historical documentation may be stored in-repo
  purely for the purposes of development (boot, regression and
  acceptance testing) and historical research.
- Unless informed otherwise all such material is presumed to be
  abandonware; a rights-holder who objects can open an issue and the
  item will be removed promptly.
- The one exception in the whole repo: the Computer History Museum's
  Lisa OS 3.1 source release (Apple Academic License Agreement) is
  read as documentation only and is never stored or redistributed here.
  All notes derived from it are written in our own words.

| File | Source | Type |
|---|---|---|
| lisa-boot-rom-asm-listing-intro.txt | archive.org applelisadocsandmedia_dtc (DTC collection) | Apple internal ROM listing intro, OCR text |
| lisa-hardware-reference-manual-jul81-excerpt.txt | bitsavers apple/lisa/hardware (1981) | Apple internal hardware manual, OCR text excerpt |
| cs460-lisa-hardware-info-excerpt.txt | archive.org applelisadocsandmedia_dtc | university course notes, OCR text excerpt |
| apple-lisa-faq-extract.md | lisafaq.sunder.net | community FAQ, captured text |
| tosec-disk-inventory.txt | archive.org TOSEC item | disk-set inventory |

Binary originals (PDFs, ROM dumps, disk images) are fetched on demand by
scripts/fetch-resources.sh into git-ignored local paths or, per policy,
into images/ when needed for committed regression material.
