# Lisa ROM binaries (development/test use)

Binary ROM dumps stored for emulator development/regression testing per repo policy
(presumed abandonware; remove on rights-holder request).

Original files are kept in `../lisa_rom_collection/` (filenames preserved).
Symlinks here provide descriptive names.

## Lisa boot ROMs (68000, 16-bit bus, Hi/Lo byte-split pairs)

| Descriptive name | Original | Size | MD5 | Notes |
|---|---|---:|---|---|
| `lisa2_boot_hi_H.bin` | `3410175H.BIN` | 8192 | `00f1238dd6a0a045a8d92f3c824008b6` | Lisa 2 Boot ROM Hi (H rev) |
| `lisa2_boot_lo_H.bin` | `3410176H.BIN` | 8192 | `77ef43cc3bee73d4536da29bdf6d64f6` | Lisa 2 Boot ROM Lo (H rev) |
| `lisa2_boot_hi_F_old.bin` | `3410175F.BIN` | 8192 | `572c442ace30f575c2aad0fac0b22b23` | Lisa 2 Boot ROM Hi (F rev, old) |
| `lisa2_boot_lo_F_old.bin` | `3410176F.BIN` | 8192 | `cf96a9b2cabc25ead7f44aa248c81a0d` | Lisa 2 Boot ROM Lo (F rev, old) |
| `macxl_boot_hi_A.bin` | `3410347A.BIN` | 8192 | `90b9a859f1fef8fcb4ccac3ed04163f9` | Mac XL Boot ROM Hi |
| `macxl_boot_lo_A.bin` | `3410346A.BIN` | 8192 | `eb9eabf3ef0e5a1cda68c71181425b54` | Mac XL Boot ROM Lo |

To form a 16KB linear boot ROM image for emulation, interleave Hi/Lo by byte (Hi=odd bytes, Lo=even bytes) — confirm endianness against LisaEm/ROM layout before use.

## Disk / controller / peripheral ROMs

| Descriptive name | Original | Size | MD5 | Notes |
|---|---|---:|---|---|
| `lisa2_10_disk_rom_281D.bin` | `3410281D.BIN` | 4096 | `a254970b49a534280258a2ed42269aa4` | Lisa 2/10 Disk ROM |
| `lisa2_5_disk_rom_290B.bin` | `3410290B.BIN` | 4096 | `3d9b27a255dc78feb4ec06670b11b3fa` | Lisa 2/5 Disk ROM |
| `lisa_parallel_interface_193A.bin` | `3410193A.BIN` | 2048 | `d3030dc75cc91891259373257e39d288` | Lisa Parallel Interface Card |
| `widget10_controller_288A.bin` | `3410288A.BIN` | 2048 | `9a10331308781c6e56b40fb51f071f15` | Widget-10 Controller Z8 piggyback |
| `widget10_controller_289D.bin` | `3410289D.BIN` | 8192 | `2709b135c4c36454eaf7821eb9bf742d` | Widget-10 Controller |
| `profile_5mb_rwsz8_0080B.bin` | `3410080B.BIN` | 2048 | `bd4df30e9ea432a547295b26a2cc4d28` | ProFile 5MB RW-Z8 |
| `sun_xl_diskrom_800k_3A.bin` | `3418003A.BIN` | 4096 | `f95908934da6460a67abc26c2f0d1553` | Sun Mac XL Disk ROM 800k (from 2/5) |
| `sun_xl_diskrom_800k_3B.bin` | `3418003B.BIN` | 4096 | `13944bf14dddc63f06c9af1e1a6f6a26` | Sun Mac XL Disk ROM 800k (from Sun XL) |
| `sun_xl_diskrom_800k_3C.bin` | `3418003C.BIN` | 4096 | `4887cfa723fd2a951da32e775cbd60af` | Sun Mac XL Disk ROM 800k (from Goodwill XL) |
| `sun_scsi_8007.bin` | `3418007.BIN` | 4096 | `095feddbc51228a9748bf8b94e270347` | Sun SCSI Card |
| `sun_mfm_filef.bin` | `SUNFILEF.BIN` | 16384 | `f6fb2834d9dc5eac6d8bebd2c4721fbd` | Sun MFM controller for Lisa |

## Still missing (needed for emulator milestones)

- **I/O board ROM (6504 firmware)** — required for I/O board/M2+ bring-up; not present.
- **Lisa 1 boot ROM** pair — not present (only Lisa 2 / Mac XL boot ROM pairs here).
- **Video-state/serial-number ROM** — if required; not identified. [TBD]
