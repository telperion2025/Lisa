# 2026-12-06 — M4/M5 scaffolds (unblocked start)

## M4 (Profile/Widget) started
- Added `lisa_emu/io/profile.py`: raw 512-byte block image (`BlockDeviceImage`), `load_raw_block_image`, `ProFileDrive` scaffold.
- Partial command constants grounded in `SOURCE-PROFILEASM.TEXT.unix.txt` (`read/write/read spare/write spare` opcodes noted; full command field map TBD).
- `Machine.profile` slot added.
- Test: `tests/test_m4_profile_image.py` (pass).

## M5 (Twiggy) started
- Added `lisa_emu/io/twiggy.py`: dual-drive `TwiggyController`/`TwiggyDrive` insert/eject scaffold; media geometry/command set explicitly TBD.
- `Machine.twiggy` slot added.
- Test: `tests/test_m5_twiggy_scaffold.py` (pass).

## Blockers
- M4 full protocol/boot needs M2 I/O + parallel-port/VIA handshake + ROM POST progress.
- M5 needs Twiggy command/timing/encoding evidence, rare media images, Lisa 1 ROM path.
