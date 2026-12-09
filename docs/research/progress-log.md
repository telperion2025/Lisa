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

## 2026-04-08 (continued) - 0x880000 mirror debug (no 0x20000 corruption; runtime bails to ROM FE0084)

### What was tested
- Reproduced "mirror to 0x880000 in FE1C82 stub corrupts 0x20000" claim.
- Patched FE1C82 (script-level) to also mirror 400 boot blocks to `0x00880000`.
- Ran ROM-native Workshop 3.0 forced-floppy boot path (ROM H, MMU on, IO-seg map stub, IWM 0x5F stub, boot-globals/memtest/lowmem stubs).

### Findings
- **No 0x20000 corruption observed.** Before/after mirror, `phys 0x20000` and `0x7F000` retained boot block 0 bytes; `0x880000` got identical bytes; translation of 0x880000 was identity (MMU setup=false at hook time).
- With mirror present, boot completes 512 TRAP#6 A84000 MMU-setup calls as before, then execution reaches `0x881A0C` (v38 target, `base+0x1A0C`) twice (`A5=0x7EEE0`, `A7=0x7C8C4/0x7C890`, SR=0x2700) instead of walking zero RAM.
- The 0x88xxxx runtime then takes a failure/error path and returns to ROM monitor/menu: `0x880722 -> 0xFE0084` (ROM) -> ROM menu loop (`FE2DC6`).
- Failure path detail: runtime polls I/O via 0x8800AE/0x8800CE wrappers (accesses `0xFCC000/0xFCD901`, which MMU IO-seg map translates to physical `0x0CC000/0x0CD901` inside IWM-stub range). It calls ROM floppy-read service `FE0094` (jumps to FE1D76) 3x; FE1D76 hook returns success (as intended). Later wrapper sets completion but leaves error flag nonzero at frame `A6+5` (`0x880d10 TST.B 5(A6)` / `0x880d14 BEQ` not taken), then branches to error handler `0x8806E8 -> 0x880700 -> 0x880722 JMP $00FE0084`.
- `0x88071A` compares `D3 = word[$00FE3FFC]` (ROM H has `0x0248`) to `#$0202`; for ROM H it takes the non-"OS BOOT FAILED" message path but still jumps to `FE0084` (common ROM bailout entry).
- Conclusion: mirror is safe/necessary for v38 resolution; the real blocker is boot-runtime I/O/poll semantics (FCD901/VIA/IWM/controller status expectations) causing a controlled ROM bailout, not memory corruption.

### Code change (kept, [TBD])
- `lisa_emu/machine.py` (`FE1C82` stub): added mirror of loaded boot blocks to `0x00880000` in addition to `0x20000`/`0x7F000`.

### Tests
- `PYTHONPATH=. python3 -m pytest -q tests/test_m2_rom_boot_trace.py tests/test_m2_cops_via2_queue.py tests/test_m3_sony_dc42.py tests/test_m4_profile_image.py tests/test_m5_twiggy_scaffold.py` -> `8 passed, 1 failed` (same env-only missing local TOSEC zip).

### Follow-up: corruption root cause fixed; runtime still bails (I/O status)
- Root cause of 0x20000 corruption when mirroring to 0x880000: FE1C82 hook ran with MMU active (setup=False) and bootloader-programmed SORG mappings; logical 0x880000 translated to physical 0x8800 (seg 0x400 SORG=0), so _write_buf wrote into low RAM and later blocks overwrote 0x20000. Fix: write 0x880000 mirror directly to physical memory (`cpu2.mem[...]`), bypassing MMU translation.
- Added [TBD] MMU translate identity override for logical 0x00880000-0x008BFFFF when MMU active, so v38 logical 0x881A0C resolves to physical 0x881A0C (bootloader MMU left SORG=0 for seg 0x440+).
- Tried MMU translate override for logical 0xFCC000-0xFCFFFF -> phys 0x0CC000-0x0CFFFF to counter snapshot-restore clobber of IO seg map; reverted (broke early boot/MMU/control flow). IO-seg-map clobber remains a blocker for runtime FCD901 status reads.
- Added [TBD] boot-runtime shims (0x8800AE poll RTS, 0x8800CE wrapper done/no-error, 0x880D14 force no-error branch); hooks did not prevent bailout in current path (need to confirm hook dispatch/firing at 0x88xxxx PCs and/or find the actual failing branch). Boot still reaches 0x881A0C twice then bails to FE0084/ROM menu.
- Added narrow MMU translate override for logical 0xFCD000-0xFCDFFF -> physical 0x0CD000-0x0CDFFF when MMU active (safe for early boot; fixes FCD901 RAM-alias symptom). Bailout to FE0084 still occurs; 0x88xxxx hook dispatch/path needs further confirmation.
- Fixed CPU hook dispatch to mask PC to 24-bit (`pc & 0xFFFFFF`); observed 0x88xxxx PCs were dispatched as 0x1088xxxx, preventing 0x8800AE/0x8800CE/0x880D14 hooks from firing. After fix hooks fire and boot no longer bails to FE0084/menu; it reaches 0x881A0C twice then runs much further and loops at 0xEE7BD4-0xEE7C20 (A0=0xAE0000,A1=0xA84000, SP=0x7C7FE) until step limit. New loop needs investigation.
- Workshop boot with 8800AE+8800CE(success)+880CF8(fatal-error skip, [TBD]) + 882544 DB56 patch: reaches 881A0C 228 times, no FE0084/menu, then takes bad pointer A0=0xA90000 from frame (88135C MOVEA.L $FF30(A6),A0) and goes off into garbage (BA0112 / then linear zero-walk to FD03FE unsupported-mode). Missing real floppy I/O side effects leave function/table pointers uninitialized; need state-correct I/O emulation or targeted pointer/init shims.
- Added [TBD] guards for uninitialized-pointer fallout after 880CF8 skip: 881360 skips MOVE.W D0,(A0) when A0 is bogus (saw E2000F/A90000 frame pointers), 20581A bails bogus copy loop (A2/D0=0x74205xxx). With these, Workshop boot reaches 881A0C 8716 times and executes 0x200000 boot code; after bailing 20581A it falls into zero-fill walk around 0x204Dxx (uninitialized control flow/pointers, not a real loop). Real fix is state-correct floppy I/O/setup side effects.
- RE notes: 8812FA (LINK A6,#-$30, UNLK; MOVEA.L (A7)+,A0; ADDA.W #$1A,A7; JMP (A0)) is Pascal-style, called at 881AA0 with args (long A6+8, byte #1, EA) and returns byte result consumed by MOVE.B (A7)+,D0; EORI.B #1,D0; BEQ success. It calls 8828DA (32-bit signed divide, D0/D1 in/out) at 881356 and stores quotient to (*$18(A6)); bad frame pointer caused BA0112/zero-walk. To remove 880CF8 skip safely, need to emulate 8812FA's result+side effects or fix upstream I/O state feeding it.
- Runtime-probed 8812FA contract (2 calls): entry SP points to retaddr (0x10881aa4) + 0x1A bytes args; exit epilogue pops retaddr then ADDA.W #$1A,A7 so caller sees SP=entry+0x1E and does MOVE.B (A7)+,D0 for boolean result. Shimming entry to return 1 is mechanically possible but skips 8812FA side effects (divide/store through frame pointers), reproducing uninitialized-state bugs; proper fix is valid upstream inputs/state.
- After 20581A bail, execution eventually jumps from low-memory 0x10054 (op 0xA500) into zero-filled 0x202032 and walks zeros; indicates severe control-flow corruption from uninitialized bootloader state (not a simple missing wait loop). Further progress requires real I/O/setup state reconstruction.
- Observed 8812FA->8828DA divide-by-zero input ($8(A3)=0, A3=0x81F6 uninitialized struct) at 881356. Added [TBD] 882926 divisor==0 guard (returns 0/0) to prevent trap chaos; boot now loops around 880E4E/8828DA/882926 (5433 881A0C hits) instead of later zero-walk, confirming uninitialized disk-parameter structs as blocker.
- 880E40 uses A5-relative table ptr at -4(A5)=0xA840DC (A5=0x7EEE0) and writes divide results into it; with current MMU override (A84000-A87FFF -> physical 0x2800+off) this aliases low RAM/handler area, risking corruption. Boot-param struct at 0x81F6 is all-zero/uninitialized (computed from frame local), confirming missing boot init/I/O side effects.
- Confirmed A84000 handler corruption (246 bytes in first 0x100) during Workshop boot due to bogus A5 globals/pointers writing into A840xx; switched MMU override to identity-map A84000->A84000 and mirrored handler there, redirected -4(A5) when pointing at A84000 range to scratch. Corruption persists (other pointers), so boot still degrades into 880E4E/8828DA/882926 loop / bad control flow. Need proper A5/global init.
- Instrumented IWM/FDC IO during Workshop boot: saw CDD81 polling loop (0x5F forever) after 8800CE command sequence to FCD901/CDD8x regs. Added [TBD] CDD81 completion stub (0x5F/0xDF toggle) in via.py; real 8800CE routine now progresses past poll without 8800CE shim (2465 881A0C hits) but still hits uninitialized-struct divide loop.
- Web/mirror research: found 341-0229-A video state PROM in local mirror and added to images/roms/lisa/video/ (original). Mirror also has Lisa boot ROM D/F variants and 341-0138-E/F I/O ROMs; no 341-0261D, no 341-0281-D, no boot A/E/G. Bitsavers web fetch blocked (403) but local mirror has Sep82 hardware manual/text.
- Boot global watch: -4(A5) (0x7EEDC) set to 0xA840DC by boot code (0x7FFE4/7FFEA path) and used as writable table by 880E40; A840DC is inside MMU handler code, so writes corrupt handler. MMU mapping/meaning of A84000 module needs real RE.

## 2026-04-08 (continued) - A84000 mapping cleanup / misdiagnosed corruption
- Rechecked A84000 MMU-setup module: physical 0x2800 ROM/boot bytes do not match runtime module opcodes at logical 0xA84000 (bootloader seeds/uses module in RAM; A84000 is both code+data slots). The earlier "246 bytes corrupted in first 0x100" report came from comparing against stale 0x2800 bytes while also redirecting A5 pointers; not proof of random corruption.
- Code cleanup (`[TBD]`): removed broken 512B-page SORG loop for A84000 seg regs in `install_io_segment_map_stub` (model mismatch with 7-bit/128KB `translate()`); added explicit seg 0x54 identity mapping (`sorg=0x5400`, `slim=0x0700`) as fallback; kept A84000 MMU translate override because handler remaps its own seg 0x54 during execution and snapshot/restore only applies on RTE.
- Removed 880E40/881A0C `-4(A5)` pointer redirects to scratch RAM (they redirected legitimate A84000-module data pointers). Kept 8800AE/8800CE/880CF8/882544/881360/20581A/882926 bring-up guards.
- Workshop 3.0 ROM-native forced-floppy probe (ROM H, MMU on, same stubs as before): back to stable baseline `881A0C=8716`, `A84000=511`, `880E40=8715`, last PC `0x204D8E` at 8M-step limit. No regression.
- Remaining real blocker unchanged: uninitialized bootloader A5 globals / disk-param struct (`0x81F6` zeroed) and incomplete IWM/6504/FDC protocol side effects; 880CF8/8800CE guards still mask required state init.

## 2026-04-08 (continued) - 68000 A7 byte predec/postinc fix; new boot halt
- Found and fixed a real 68000 CPU core bug in `lisa_emu/core/cpu.py`: byte-size predecrement/postincrement on A7 used +/-1 instead of +/-2, violating 68000 stack word-alignment. This produced odd SP (observed at 0x7FFCA, SP=0x7C9C3) and garbled bootloader stack/args. Fixed in both `_ea()` and `_ea_fp()`.
- After fix, Workshop 3.0 ROM-native forced-floppy probe (same setup) no longer enters the old 8716-hit 881A0C/880E40 uninitialized loop; it halts at `0x7F76E` (`JMP (A0)` self-loop) with even SP `0x7C8DE`. A84000 hits 514.
- Halt path: `0x808FA` pushes `14(A6)+8` (value `0x520408`, from uninitialized frame field) then JSRs trampoline `0x7F768` which pops continuation `0x80906` and calls A1=`0x520408` (garbage). After return it JMPs (A0) -> self-loop. Root cause remains uninitialized bootloader frame/A5-global state from skipped/incomplete floppy I/O setup.
- Tests unchanged: 8 passed, 1 failed (missing local TOSEC zip).
- Traced new 0x7F76E halt: 8088C (A6=0x7C900, A5=0x7EEE0) computes buffer ptr as D5 + D7*0x20000 = 0x400 + 0x29*0x20000 = 0x520400 (D7 from A5-178=0x18; args from 80CC4 caller). It stores 0x520408 on stack and calls trampoline 0x7F768; JSR (A1=0x520408) executes unloaded RAM (zeros) and returns badly, then JMP(A0) self-loops. Indicates missing disk/code load into that buffer (boot I/O/setup side effects not performed).
- Fixed 8800CE shim stack contract [TBD]: real routine pops return into A1, consumes 1 word arg, JMP(A1); shim now pops 6 bytes (ret+arg) instead of 4. (8800CE not on this halt path, but contract was wrong.)

## 2026-12-09 - FE1D76 real read contract; called target not populated by FE1D76
- Re-examined ROM H `FE1D76` (real floppy read, `docs/research/rom-disasm/lisa2_boot_H_FE0000.asm`): after programming FCD901/FCC001, it reads 12-byte tag/header to `A1+`, then 512-byte data to `A2+`, returns D0=0 / C clear. `FE1D70` sets D2=$C00000 then falls into `FE1D76`.
- `lisa_emu/machine.py` `hook_fe1d70` already implements tag->A1 + data->A2 correctly; block mapping from D1 (`sector=(D1>>8)&$FF`, `track=D1&$FF`, `side=0`, `address_to_block(..., sides=...)`) remains provisional. Fixed docstring (was incorrectly "Copies 512 bytes into A1").
- Memory write watch to logical/physical `0x520400-0x52040F`: **no writes** on Workshop path before `0x7F768`. At trampoline `A1=0x520408`, first 8 bytes at logical/physical target are zero. Called target address inside `0x520400` region was not populated by FE1D76; FE1D76 calls in this run read other buffers (A1 tag ~0x7CA3E, A2 data elsewhere) and disk directory/file blocks.
- Pure CPU test: `0x7F768` trampoline itself works. If called `A1` contains `RTS`, returns to `A0=0x80906`. Called target invalid/unloaded or called routine not returning properly causes `0x7F76E` self-loop; bypassing called routine only moves failure to `0x80906`. Copying arbitrary disk blocks to `0x520400` does not match.
- Correction to earlier note: `0x808F6` calls `0x7FE26`; `0x7FE26` returns to `0x808FA`. `0x808F6` does not itself directly call `0x7FE42`. Boot-image disassembly address prints with wrong base were corrected; runtime probes are authoritative.
- `0x7FE26` analysis: uses `D7`; computes/calls `0x7FDE0` (multiply-related); writes `(A4)`; returns. Halt at `0x8088C` occurs in caller chain after `0x7FE26`, when `0x808FA` calls `0x7F768` with `A1=-14(A6)+8=0x520408`. Missing upstream initialization/called-routine loading remains.
- Full test suite check on my changes + original baseline `172c90c`: my CPU tests are not regressions; 5 MMU invalid-segment tests already fail on baseline. Known env-only test missing `images/disks/Apple_Lisa_TOSEC_2012_04_23.zip`.

## 2026-12-09 - precise 8088C derivation + corrected A5 offsets
- `A5=0x7EEE0`. Correct addresses: `-4(A5)=0x7EEDC`, `-178(A5)=A5-0xB2=0x7EE2E`, `-378(A5)=A5-0x17A=0x7ED66`, `-570(A5)=A5-0x23A=0x7ECA6`, `-626(A5)=A5-0x272=0x7EC6E`.
- Caller `0x80C8C` sets `D7.w = *(A5-178) + 0x11` at `0x80C9C-0x80CB2`; observed `*(A5-178)=0x18`, `D7=0x29`. Caller at `0x80CBE/CC4` passes `12(A6)=A5-626=0x7EC6E`, `14(A6)=0x2522`, `16(A6)=0x1600`, `20(A6)=0x1600` to `0x8088C`.
- Inside `0x8088C`, `A4=*12(A6)=0x7EC6E`. `*A4` observed `0x1200`, then at `0x808C6` set to `D7 * 0x20000 = 0x520000`. `D5 = 20(A6) - old(*A4) + 16(A6)`; observed `D5=0x400`.
- `-14(A6) = D5 + *A4(new) = 0x400 + 0x520000 = 0x520400`. `0x808FA` pushes `-14(A6)+8 = 0x520408`. Full check: `-14(A6)=20+16 - old(*A4) + D7*0x20000 = 0x1600 + 0x1600 - 0x1200 + 0x520000 = 0x520400`.
- Confirmed writes instrumentation on correct globals: `*0x7EC6E: 0 -> 0x1200 -> 0x520000`; `*0x7EE2E=0x18`. `*0x7EC6E` is accumulator `A4`, not directly `D7`. Called target is `D7*0x20000 + 20 +16 - old + 8` after `0x808FA`.
- FE1D76 read verification on actual Workshop calls: for calls reachable under current mapping, post-call `A1[0:12]==read_tag(block)` and `A2[0:512]==read_block(block)`. But FE1D76 does not target `0x520400/0x520408`, and it does not populate called target. Whether `D1->block` mapping matches real Lisa `CONVERT` beyond my inverse tests remains unverified.

## 2026-12-09 - actual CLOADER chain + routine names (CLOAD_UNP/CLOAD_LLD/ALLOC_OP/FINDSPAR)
- Corrected runtime disassembly (must start at real instruction boundary; runtime probes + raw name strings are authoritative).
- Routine names from preceding Pascal name markers:
  - `0x80C16 ALLOC_OP` (name bytes first-letter-high-bit + `LLOC_OP`, NUL; `LINK A6,#-224`)
  - `0x80844 CLOAD_UNP` (`LINK A6,#-2`; calls `CLOAD_LLD` at `0x80864`; called conditionally from `ALLOC_OP 0x80C7E`; returns success on current path)
  - `0x8088C CLOAD_LLD` (`LINK A6,#-18`; name `CLOAD_LLD`, NUL; Pascal epilogue at `0x80906`; currently halting invocation called from `ALLOC_OP 0x80CC4`, not `CLOAD_UNP`, on Workshop path)
  - `0x7FE26 FINDSPAR` (name `FINDSPAR`; `LINK A6,#0`; called from `CLOAD_LLD 0x808F6`; returns to `CLOAD_LLD 0x808FA`)
  - `0x80596 ALLOC_SC`
  - `0x81430 INITMEDI` (preceding name marker)
  - enclosing `0x80D50` caller routine in `SYSTEM.LLD` code segment named `CLOADER`, called `ALLOC_OP` at `0x80D86`.
  - preceding `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.LLD` strings in `CLOADER` segment.
- Correct full chain on halt: `CLOADER → ALLOC_OP → CLOAD_LLD(0x80CC4) → FINDSPAR → CLOAD_LLD 0x808FA → 0x7F768 → A1=0x520408`. `CLOAD_UNP` also ran first and returned success; on this path it does not necessarily produce `0x520408`.
- `CLOAD_UNP` FE1D76 reads in current run: reads packed code file blocks into scratch/tag/data buffers; verified read correctness per currently selected `block`, but none target `0x520400`. `CLOAD_UNP` output fields `ALLOC_OP-10=0x1600`, `ALLOC_OP-6=0x2522`; halting `CLOAD_LLD` args: `A4 base=0x7EC6E`, `14=ALLOC_OP-6=0x2522`, `16=ALLOC_OP-10=0x1600`, `A5-626=0x7EC6E`, plus `ALLOC_OP A6`.
- `CLOAD_LLD` frame/address derivation earlier (`D7`, `*A4`, `D5`, `FINDSPAR`, called address `0x520408`, called address `-14(A6)+8`) remains valid for currently halting `CLOAD_LLD`, with `CLOAD_LLD` not `CLOAD_UNP`.

## 2026-12-09 - corrected CLOAD_LLD PCs around FINDSPAR -> trampoline
- `CLOAD_LLD 0x808F6` calls `FINDSPAR`.
- `CLOAD_LLD 0x808FA` = `MOVE.L -14(A6),D0`; `0x808FE` = `ADDQ.L #8,D0`; `0x80900` = `MOVE.L D0,-(A7)`.
- **`CLOAD_LLD 0x80902` = `JSR 0x7F768`.** `0x80906` is `A0`/return continuation for trampoline. Called address pushed is `-14(A6)+8=0x520408`.
- `CLOAD_LLD` called target check should refer to `CLOAD_LLD 0x80902`, not `0x808FA`.

## 2026-12-09 - CLOAD_UNP calls BUILD_SY, not CLOAD_LLD
- `CLOAD_UNP 0x80864` actual `_ea` target is `0x802FA BUILD_SY`, not `CLOAD_LLD`. `BUILD_SY` has `LINK A6,#-48`; preceding name marker `BUILD_SY\0\0`.
- Therefore `CLOAD_UNP` is a conditional wrapper that calls `BUILD_SY`; it does not itself call `CLOAD_LLD`. `BUILD_SY` may perform its own reads/setup; on current conditional Workshop run it returns before the halting `CLOAD_LLD`.
- Conditional at `ALLOC_OP 0x80C66/0x80C6A` after `INITMEDI`: `EORI.B #1,D0`; `BEQ 0x80C74`; when `INITMEDI` returned success, `CLOAD_UNP` at `0x80C7E` was called in current run.
- Simple tag runs that first `CLOAD_LLD` comes from `ALLOC_OP 0x80CC4`, not `CLOAD_UNP`, depend on earlier `CLOAD_UNP` having already run; current `CLOAD_LLD` still is halting on `0x520408`.
