# 2026-12-06 — M3 start: Sony/DC42 disk image scaffold

## Scope (roadmap M3, started)
- 474 (partial): Sony 400K/800K geometry constants grounded in SONYASM.
- 475: DC42 (DiskCopy 4.2) parser.
- 476: raw 400K/800K image reader.
- 479: block <-> (side,track,sector) mapping model.

## Evidence
- `images/source/Lisa_Source/LISA_OS/OS/SOURCE-SONYASM.TEXT.unix.txt` CONVERT/FNDBLK and
  SNYENDT/SNYENDB zone table (tracks 0-15=12 spt, 16-31=11, 32-47=10, 48-63=9, 64-79=8).
- TOSEC Lisa Office System Disk 1 image (`.image`) is DC42: 84-byte header + 409600 data + 9600 tags = 419284 bytes.

## Code
- `lisa_emu/io/sony_disk.py`: geometry constants, `block_to_address`/`address_to_block`,
  `parse_dc42`/`load_dc42`, `parse_raw_400k`/`load_sony_image`, `SonyDisk` block/sector read scaffold.
- `lisa_emu/machine.py`: `insert_floppy()` scaffold.

## Tests
- `PYTHONPATH=. python3 tests/test_m3_sony_dc42.py` (3 tests, pass) — geometry round-trip + real TOSEC DC42 parse.

## Not done / next
- 477/478 GCR decode/encode (needs I/O ROM/controller-side bitstream tables/timing).
- 480 IWM read/write handshakes.
- 481+ boot block / OS loader path (depends on M2 I/O board + ROM POST progress).
- DC42 checksum validation (TODO).
- 800K/two-sided real-image test (TOSEC set here appears 400K single-sided).
