# Progress Log

## 2026-04-08 (session)

### Fixes committed/pushed
- `227f762` fix: stabilize A84000 TRAP#6 MMU handler and boot block loading
  - `lisa_emu/core/cpu.py`, `lisa_emu/tools/disasm.py`: removed bogus 68010 `MOVES` decode mask that mis-decoded 68000 `MOVE.B` (`0x16xx`) opcodes (corrupted A84000 handler).
  - `lisa_emu/lisa_mmu.py`: force-map logical `0xA84000-0xA87FFF` to physical `0x2800+offset` (`[TBD]`) so handler can remap seg 0x54/setup without unmapping its own code.
  - `lisa_emu/machine.py`: mirror A84000 boot module to phys `0x44000`; preserve RTE frame across MMU snapshot/restore (handler remapped seg3; frame pushed under identity mapping). Load 80 floppy boot blocks (was 1) and mirror to `0x020000` and `0x7F000`.

### Runtime findings (ROM H + Workshop 3.0 Pascal 1.dc42, forced floppy path)
- Boot reaches ROM-native FE1B9A/FE1C82 handoff and executes bootloader.
- A84000 TRAP#6 MMU-setup handler now returns correctly (512 calls observed) instead of crashing.
- Bootloader routine `0x07F520` intentionally clears vector table then restores `v38` and jumps to continuation.
- Bootloader memcpy routine `0x07F780` copies `0x10E` bytes from `0x7CB48` to `0x000008` (installs boot runtime vectors). This overwrote `v38` with `0x10881A0C` in a run where only 80 blocks were loaded (source was zeroed beyond loaded range) causing jump to zero RAM.
- Follow-up fix (this session, pending validation): load 400 blocks instead of 80 in `install_floppy_boot_stub()` so vector/runtime data at `0x7CB48+` is present. `[TBD]` proper ROM-driven multi-sector load.

### Tests
- `PYTHONPATH=. python3 -m pytest -q tests/test_m2_rom_boot_trace.py tests/test_m2_cops_via2_queue.py tests/test_m3_sony_dc42.py tests/test_m4_profile_image.py tests/test_m5_twiggy_scaffold.py`
- Result: `8 passed, 1 failed` (only env-missing local TOSEC zip for `test_m3_sony_dc42.py`).

### Known blockers / TBD
- Boot image installs its own trap/vector/runtime pointers assuming a memory layout not fully reproduced.
- MMU/overlay/SPLMT semantics still provisional.
- Real IWM/6504/Profile/VIA handshakes still stubbed.
