# 2026-12-11: M3 Sony GCR, DC42 and boot tests

## GCR codec (`make gcrtest`, 44 checks; `tests/test_m3_gcr.py`)

`pascal/src/gcr.pas` and `lisa_emu/io/gcr.py` encode and decode the
Sony's 6-and-2 GCR fields as the I/O ROM 88 source does
(`Lisa_IO_ROM_88_Sources.zip`): the Nibl table, which matches the first
64 bytes of disk controller ROMs 290B, 281D, 0138 and 3A; address fields
D5 AA 96, track, sector, side, format ($02 one-sided, $22 two-sided),
checksum, DE AA; data fields D5 AA AD, sector, 699 codes for 524 bytes,
the three-byte running checksum, DE AA; and the 2:1 interleave.

The controller still hands the 68000 whole sectors, so nothing in the
boot path uses the codec yet; it is there for write tests and for a
bit-level floppy later. Vectors 1-8: the ROM table, address fields, four
fixture sectors shared with the Python test (`tests/fixtures/gcr_vectors.txt`),
corruption caught by checksum and marks, whole-disk round trips of the
TOSEC Office disk 1 and an 800K pattern disk, and the interleave.

## DC42 images (`make disktest`, 48 checks)

`TSonyImage` now checks the DC42 data and tag checksums, and can save:
`SaveToFile` writes to `<name>.saving` and renames, recomputes both
checksums, and keeps the original name bytes and any trailer, so an
unchanged TOSEC image saves byte-identical. The tests read every header
field of 400K, 800K and Twiggy images, check that every sector of
400K, 800K and Twiggy disks maps to exactly one offset through the
floppy controller, and write blocks back through the controller and
read them after a save.

## Boot tests (`scripts/check-tosec-boots.sh`)

`scripts/unpack-tosec.py` unpacks the 30 TOSEC diskettes to
`build/disks/tosec/`. The check boots each one on a `--model 2/5` with
ROM H for 60M steps:

- The four startup disks (LisaOffice and LisaOfficeSystem disk 1,
  Workshop disk 1, LisaTest disk 1) leave the ROM and read over 200
  sectors: the two Office installers, the Workshop installer and the
  LisaTest menu.
- The other 26 are read (1-199 sectors) and the ROM stops at its
  "not a startup disk" alert, as on a real Lisa.
- The boot blocks of the two Office System disk 1 masterings carry the
  same code; the TOSEC Workshop disk 1 is identical, tags included, to
  bitsavers' 688-0036.

All 30 pass.
