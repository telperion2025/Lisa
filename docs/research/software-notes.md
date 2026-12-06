# Apple Lisa — Software Research Notes (M0 deliverable)

Status: M0, compiled 2026-12-06. Marks as per house convention.

## 1. Operating systems the Lisa runs [C]

- **Lisa Office System** (LOS), versions 1.0 → 3.1. The Office System
  presents the document-oriented GUI with the seven bundled apps ("7/7"):
  LisaWrite, LisaCalc, LisaDraw, LisaGraph, LisaProject, LisaList,
  LisaTerminal [C].
- **Lisa Workshop** — the text-based development environment (Pascal,
  assembler, BLANKENSHIP...); the TOSEC set carries it as 9 disks [C].
- **MacWorks / MacWorks XL** — Macintosh-emulating environment for the
  Mac XL (and 2/10) [C].
- **LisaTest** (diagnostics, 2 disks), **LisaGuide** (the interactive
  tutorial) [C from TOSEC inventory].
- Environments are selected at boot via the Environments window
  (LisaFAQ 4.2) [C].
- The OS core is Unix-like in several respects: cooperative multitasking,
  software virtual memory via the MMU, device-as-file/named-pipe device
  model (LisaFAQ) [S].

## 2. Lisa OS source availability [C]

- The Computer History Museum recovered the Lisa OS **and** application
  source; announced 2018, released January 2023 (Lisa's 40th) as
  **Lisa OS 3.1** under the **Apple Academic License Agreement**
  (source-reading license, *not* redistribution).
- Consequences (spec §2): the OS source is our hardware ground truth;
  it is used as documentation, never committed to this repo.
- ROM/disk *images* (runtime binaries) are treated as presumptive
  abandonware under the campaign ROM policy and may live in the repo for
  development testing.

## 3. Development image set (TOSEC 2012-04-23) [C]

The Internet Archive item "TOSEC: Apple Lisa (2012-04-23)" holds the
complete disk-software set (32 files, ~5.9 MB compressed):

- Lisa Office System (1984) Disks 1–5 of 5
- LisaOffice (1984) Disks 1–5 of 5 (alternate mastering)
- Lisa WorkShop (1984) Disks 1–9 of 9
- LisaWrite (2 disks), LisaCalc, LisaDraw, LisaGraph, LisaProject,
  LisaList, LisaTerminal
- LisaTest (2 disks), LisaGuide
- plus MacWorks and utility images in the parent archive

Use: M3/M4 boot ladder acceptance media (Office System desktop, Workshop
prompt). Exact URLs in resource-catalog.md.

## 4. Disk image formats [S]

- LisaEm (the reference differential emulator) uses **DC42** (DiskCopy
  4.2) images and ships tools to copy boot sectors between images; its
  README documents `dc42-copy-boot-loader` etc. We will accept raw dumps
  and DC42 for Sony 400 KB media [S].
- ProFile/Widget hard-disk image format: raw 5 MB/10 MB images are
  standard; exact on-disk structures TBD from the OS driver source [TBD].

## 5. Software milestones mapping

| Spec milestone | Software needed |
|---|---|
| M2 frame zero | boot ROM only |
| M3 boot block | boot ROM + Sony boot disk (Office System disk 1 or Workshop 1) |
| M4 Office System | TOSEC Office System set + Profile/Widget image |
| M5 Lisa 1 | Twiggy-mastered Lisa 1 disks (rare; TOSEC is Lisa 2-era) — hunt during M5 |
| M6 Mac XL | MacWorks XL disks (TOSEC) |
