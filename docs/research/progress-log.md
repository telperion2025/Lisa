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

## 2026-04-08 (session cont.)

- 400-block load did NOT fix the zero-walk: v38 still becomes `0x10881A0C` at trap6 #512.
- Traced cause: after RTE#511, boot code runs `0x07F520` (clears/restores vectors, then JMP (A0)=0x08075A) and later calls memcpy `0x07F780` with dest=`0x12`, count=`0x176`, src=`0xC87D0008` (bogus 32-bit pointer from A5-relative globals). The bad source pointer causes garbage copy over low vectors; next trap6 vectors to 0x881A0C (zero RAM) and linear walk follows.
- Root issue: boot image A5/globals base (and/or relocation/base assumptions) is wrong for our current boot-handoff state. Need to determine correct A5/globals/relocation for Workshop boot image (ROM sets A5-related state; our stub bypasses/guesses).
- `8e98e2e` pushed (400-block load + log).

- Vector table installed by boot image (memcpy 0x7F780, count=0x10E, src=0x7CB48, dst=0x8): vec38(TRAP#6)=0x10881A0C, vec39=0x1A3618A2 etc. Source contains ASCII "Hardware Interface 9.3, Oct  28, 1983 Copyright 1983, Apple Computer Inc." near start. These are 32-bit addresses/values as copied; v38 target 0x881A0C is zero in current identity-mapped RAM (image loaded at 0x020000/0x7F000 only). Need to determine intended base/relocation for this boot runtime (possibly different load base than 0x7F000).

- Insight: 512 TRAP#6 calls are building the MMU map the boot runtime needs; our snapshot/restore preserves execution but discards that map. Removing restore reintroduces v38/stack remap crash (FF0018). Next step: keep MMU programming but also mirror low-memory/stack pages to remapped physical locations (or selectively restore only segs that break stack/vectors while preserving runtime-needed mappings).

- Attempted no-restore+segment-mirror (copy old->new phys for changed low segs, mark ROM-overlay dirty). Result regressed to ROM menu at trap6#2 (even with dirty-bit fix). Pure restore remains the stable baseline; need deeper MMU coherence strategy.

- Likely reason mirror diverged: copied `mem[]` backing bytes, but source range overlapped ROM overlay (0x0000-0x3FFF) where effective reads come from ROM when not dirty. Mirror must copy effective bytes (ROM if overlay-clean, RAM if dirty) and mark destination dirty appropriately.

- Added safe capture of handler-programmed "desired" MMU state before restore (no apply). Applying desired MMU at vector-install hook did not change outcome (0x2C3Fxx zero-walk, trap6=512); desired seg44 is invalid/identity in captured state (logical 0x881A0C -> phys 0x1A0C). Reverted apply hook; kept capture.

- v38 target 0x881A0C matches boot image offset 0x1A0C (base 0x880000): offset 0x1A0C contains valid 68k code. Tried mirroring image to 0x880000 during stub; caused early boot corruption (0x20000 garbled, 0x880000 zeros) - likely stub/translation side effect; needs careful debug.
