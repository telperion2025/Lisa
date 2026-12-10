# Lisa ROM binaries (development/test use)

Binary ROM dumps stored for emulator development/regression testing per repo policy
(presumed abandonware; remove on rights-holder request).

Original files are kept in `../lisa_rom_collection/` (filenames preserved).
Symlinks here provide descriptive names.

## CPU boot ROMs (68000, 16-bit bus, Hi/Lo byte-split pairs, 8KB+8KB=16KB)

| Descriptive name | Original | Size | MD5 | Notes |
|---|---|---:|---|---|
| `lisa1_boot_hi_B.bin` | `341-0175-B.BIN` | 8192 | `a36b613e9a6ccee4989b0ad44862a0f3` | Lisa 1 Boot ROM Hi (B, very rare/dev) |
| `lisa1_boot_lo_B.bin` | `341-0176-B.BIN` | 8192 | `f21e217e4baf82b1ab81a0850920e0ec` | Lisa 1 Boot ROM Lo (B) |
| `lisa1_boot_hi_C.bin` | `341-0175-C.bin` | 8192 | `96ada37d74640deeb113132a45292192` | Lisa 1 Boot ROM Hi (C, rare) |
| `lisa1_boot_lo_C.bin` | `341-0176-C.bin` | 8192 | `78d11098a4800858945e852ff65c30e3` | Lisa 1 Boot ROM Lo (C) |
| `lisa1_boot_hi_D.bin` | `341-0175-D.bin` | 8192 | `6daf686ecadf6ae4b3dfdc268967aede` | Lisa 1 Boot ROM Hi (D, somewhat common) |
| `lisa1_boot_lo_D.bin` | `341-0176-D.bin` | 8192 | `72dc10a4ea72d4089fa0497e03f3d462` | Lisa 1 Boot ROM Lo (D) |
| `lisa2_boot_hi_D.bin` | `341-0175-D.bin` (copy) | 8192 | `6daf686ecadf6ae4b3dfdc268967aede` | Boot ROM Hi (D); same bytes as `lisa1_boot_hi_D.bin` |
| `lisa2_boot_lo_D.bin` | `341-0176-D.bin` (copy) | 8192 | `72dc10a4ea72d4089fa0497e03f3d462` | Boot ROM Lo (D); same bytes as `lisa1_boot_lo_D.bin` |
| `lisa2_boot_hi_F.bin` | `3410175F.BIN` (copy) | 8192 | `572c442ace30f575c2aad0fac0b22b23` | Lisa 2 Boot ROM Hi (F); same bytes as `_F_old` |
| `lisa2_boot_lo_F.bin` | `3410176F.BIN` (copy) | 8192 | `cf96a9b2cabc25ead7f44aa248c81a0d` | Lisa 2 Boot ROM Lo (F); same bytes as `_F_old` |
| `lisa2_boot_hi_F_old.bin` | `3410175F.BIN` | 8192 | `572c442ace30f575c2aad0fac0b22b23` | Lisa 2 Boot ROM Hi (F, old) |
| `lisa2_boot_lo_F_old.bin` | `3410176F.BIN` | 8192 | `cf96a9b2cabc25ead7f44aa248c81a0d` | Lisa 2 Boot ROM Lo (F, old) |
| `lisa2_boot_hi_H.bin` | `3410175H.BIN` | 8192 | `00f1238dd6a0a045a8d92f3c824008b6` | Lisa 2 Boot ROM Hi (H, latest LOS ROM) |
| `lisa2_boot_lo_H.bin` | `3410176H.BIN` | 8192 | `77ef43cc3bee73d4536da29bdf6d64f6` | Lisa 2 Boot ROM Lo (H) |
| `macxl_boot_hi_A.bin` | `3410347A.BIN` | 8192 | `90b9a859f1fef8fcb4ccac3ed04163f9` | Mac XL Boot ROM Hi (3A screen-mod) |
| `macxl_boot_lo_A.bin` | `3410346A.BIN` | 8192 | `eb9eabf3ef0e5a1cda68c71181425b54` | Mac XL Boot ROM Lo (3A screen-mod) |

Part 341-0175 is always the Hi chip and 341-0176 the Lo chip. Verified for
revisions D, F and H: `interleave_rom_pairs(lo, hi)` in `lisa_emu/machine.py`
then yields the reset vector SSP=$000480, PC=$FE00F6; swapping the pair gives an
invalid PC. (The D/F copies added in 32d6349 had Hi and Lo swapped; fixed.)

To form a 16KB linear boot ROM image for emulation, interleave Hi/Lo by byte (Hi=even/high-order bytes of each 16-bit word, Lo=odd/low-order bytes), as `interleave_rom_pairs` does.

## I/O board / floppy controller / peripheral ROMs

| Descriptive name | Original | Size | MD5 | Notes |
|---|---|---:|---|---|
| `lisa1_io_rom_twiggy_0138D.bin` | `341-0138-D.bin` | 4096 | `7670c2c78004770e2192d4a6dd2daaea` | Lisa 1 Twiggy I/O ROM (341-0138-D, 6504 FDC program) |
| `lisa1_io_rom_twiggy_0138E.bin` | `341-0138-E.bin` | 4096 | `7670c2c78004770e2192d4a6dd2daaea` | Lisa 1 Twiggy I/O ROM (341-0138-E; identical hash to D) |
| `lisa1_io_rom_twiggy_0138F.bin` | `341-0138-F.BIN` | 4096 | `e2575260568a7fd992310e5807217bd2` | Lisa 1 Twiggy I/O ROM (341-0138-F) |
| `lisa2_5_disk_rom_290B.bin` | `3410290B.BIN` | 4096 | `3d9b27a255dc78feb4ec06670b11b3fa` | Lisa 2/5 I/O ROM A8 (part 341-0290B per LisaFAQ; 2732 4KB EPROM) |
| `lisa2_10_disk_rom_281D.bin` | `3410281D.BIN` | 4096 | `a254970b49a534280258a2ed42269aa4` | Lisa 2/10 I/O ROM 88 candidate (service part 341-0281D; LisaFAQ lists 341-0261D). Binary has "C83APPLE"+JMP signature and reset vector $1432 matching IO_ROM_88 listing (Dec 83); checksum bytes differ (80 FF vs 00 00 in listing). **Likely ROM 88** [S] — confirm by full byte diff against assembled listing. |
| `lisa_io_board_28L22_U48.bin` | `342-0172A_IO_28L22_U48.BIN` | 256 | `e1c0cc2e06d8086733605fab34ec34f0` | Lisa I/O board 28L22 PROM (U48) |
| `lisa_parallel_interface_193A.bin` | `3410193A.BIN` | 2048 | `d3030dc75cc91891259373257e39d288` | Lisa Parallel Interface Card |
| `widget10_controller_288A.bin` | `3410288A.BIN` | 2048 | `9a10331308781c6e56b40fb51f071f15` | Widget-10 Controller Z8 piggyback |
| `widget10_controller_289D.bin` | `3410289D.BIN` | 8192 | `2709b135c4c36454eaf7821eb9bf742d` | Widget-10 Controller |
| `profile_5mb_rwsz8_0080B.bin` | `3410080B.BIN` | 2048 | `bd4df30e9ea432a547295b26a2cc4d28` | ProFile 5MB RW-Z8 |
| `sun_xl_diskrom_800k_3A.bin` | `3418003A.BIN` | 4096 | `f95908934da6460a67abc26c2f0d1553` | Sun Mac XL Disk ROM 800k (from 2/5) |
| `sun_xl_diskrom_800k_3B.bin` | `3418003B.BIN` | 4096 | `13944bf14dddc63f06c9af1e1a6f6a26` | Sun Mac XL Disk ROM 800k (from Sun XL) |
| `sun_xl_diskrom_800k_3C.bin` | `3418003C.BIN` | 4096 | `4887cfa723fd2a951da32e775cbd60af` | Sun Mac XL Disk ROM 800k (from Goodwill XL) |
| `sun_scsi_8007.bin` | `3418007.BIN` | 4096 | `095feddbc51228a9748bf8b94e270347` | Sun SCSI Card |
| `sun_mfm_filef.bin` | `SUNFILEF.BIN` | 16384 | `f6fb2834d9dc5eac6d8bebd2c4721fbd` | Sun MFM controller for Lisa |

## Also stored in `../lisa_rom_collection/` (sources/supporting)

- `COP421-HZT_LisaIO.zip` — COP421 MCU dump (Lisa I/O keyboard/controller), from bitsavers.
- `Lisa_IO_ROM_88_Sources.zip` — I/O ROM 88 source (bitsavers).
- `REV_H_BOOT_SOURCE_1.IMAGE`, `REV_H_BOOT_SOURCE_2.IMAGE` — Rev H boot source disk images (bitsavers).

## Still missing / acquisition notes

- **Lisa 2/10 I/O ROM 88 (part 341-0261D)** — not on critical path (M3 uses I/O ROM A8 = 341-0290B, already present). 341-0281D is likely ROM 88 (service replacement part number per Apple service lit; reset vector $1432 matches ROM 88 listing). Do a full byte diff against `docs/manuals/pdf/IO_ROM_88_Listing_Dec83.pdf` / I/O ROM 88 sources to confirm. If a true 341-0261D dump is wanted, ask LisaList/68kMLA/AppleFritter (owners can read 2732 EPROMs). Also check MAME Lisa driver ROM set.
- **Lisa 1 I/O ROM version "40"** — 341-0138 D/E/F are Lisa 1 Twiggy I/O ROMs (6504 FDC program) and likely satisfy this; confirm by M5 Twiggy bring-up / MAME naming.
- **Video-state PROM (256x8, MMI 6309-J)** — contents needed, but physical dump not required: video-timing state machine is reconstructable via LisaEm differential + HW manual (M2). Serial number is per-machine and should be synthetic in emulation. Screen-mod variant can defer to M6. Community dump welcome (normal variant). See lisaprom / RolandJuno/Lisa-PROM projects.
- **Lisa 1 boot ROM A/E/G** — very rare/dev-only; fine to leave (B/C/D/F/H/3A coverage is sufficient).
