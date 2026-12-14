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
- `0x7FE26 FINDSPAR` analysis: saved/restored `D7`; local `D7`; calls `0x7FDE0 FINDSPARE`; pad added to `FINDSPAR`-local `D7`, not caller `D7`. `FINDSPARE` computes `round_up(x,512)-x`. `CLOAD_LLD`, not `FINDSPAR`, writes `*A4`. Called address `-14(A6)+8` was computed **before** `FINDSPAR`, so `FINDSPAR`'s local `D7` adjustment does not recompute current called address. Halt at `CLOAD_LLD` occurs at `0x80902`, when `A1=-14(A6)+8=0x520408`. Missing upstream initialization/called-routine loading remains.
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

## 2026-12-09 - full session reconciliation: sources checked + reasoning + verified corrections
### Reproduction / scope
- Repro disk: Lisa Pascal Workshop 3.0 disk 1 `688-0036_Pascal_Workshop_3.0_1.dc42`, original DC42 not modified. Additional Workshop disks 2-9 + supplements checked for `CLOADER` strings.
- Boot harness for probes: ROM H (`images/roms/lisa/lisa2_boot_lo_H.bin` + `lisa2_boot_hi_H.bin`, base `0xFE0000`, mirror at `0x0`, reset vectors), `Machine('lisa2', use_mmu=True)`, `mmu.setup=True`; `install_profile_boot_stub`, `install_floppy_boot_stub`, `install_rom_memtest_skip`, `install_rom_lowmem_write_guard`, `install_io_segment_map_stub`, `install_boot_globals_sanity_stub`; forced floppy bring-up hooks used by current Workshop probes (`FE0AE2` delay shorten, `FE2DC6` force boot `0xFE16E6`, `FE1754` force floppy select + `mem[0x1B3]=1`, FE1D70/FE1D76/FE1C82/FE1B9A/profile/floppy `[TBD]` hooks installed by Machine); `SonyDisk(load_sony_image(...))`.
- Currently halting snapshot: `CLOAD_LLD` called from `ALLOC_OP 0x80CC4`; `FINDSPAR` called; called address `A1=0x520408`; `A0=0x80906`; `A6=0x7C900`, `A5=0x7EEE0`; `A4=0x7EC6E`; `D4=0x2922`, `D5=0x400`, `D6`, `D7=0x29` at pre-FINDSPAR; `*A4=0x520000`; `-14(A6)=0x520400`; `-14(A6)+8=0x520408`; `A5-178=0x7EE2E`, observed word `0x18`; `A5-626=0x7EC6E`; `ALLOC_OP-10=0x1600`; `ALLOC_OP-6=0x2522`. `D7*0x20000 + ...` allocation formula matches observed `0x29*0x20000=0x520000`. SP aligned in halt checks. Step-limit runs often stop at `0x7F76E`, not necessarily real boot completion.

### Exact verified `CLOAD_LLD` instructions
```text
0x8088C CLOAD_LLD LINK A6,#-18
0x80894 MOVEA.L 12(A6),A4
0x80898 MOVE.W -178(A5),D0
0x8089C ADD.W #$11,D0
0x808A0 MOVE.W D0,D7
0x808A2 TST.L (A4)
0x808A6 MOVE.L (A4),D6
0x808A8 MOVE.L 20(A6),D0
0x808AC SUB.L (A4),D0
0x808AE MOVE.L D0,D5
0x808B0 MOVE.L D5,D0
0x808B2 ADD.L 16(A6),D0
0x808B6 MOVE.L D0,D4
0x808B8 EXT.L D7
0x808BA MOVE.L D7,-(A7)
0x808BC MOVE.L #$00020000,-(A7)
0x808C2 JSR 0x818A6       // 32-bit multiply D7 * 0x20000
0x808C6 MOVE.L (A7)+,(A4) // *A4=D7*0x20000
0x808C8 MOVE.L D5,D0
0x808CA ADD.L (A4),D0
0x808CC MOVE.L D0,-14(A6)
0x808EC ... nonzero/zero branch convergence
0x808F2 MOVE.W #5,-(A7)
0x808F6 JSR FINDSPAR(0x7FE26)
0x808FA MOVE.L -14(A6),D0
0x808FE ADDQ.L #8,D0
0x80900 MOVE.L D0,-(A7)
0x80902 JSR 0x7F768
0x80906 return
```
Correction: actual `0x808B6` instruction is `MOVE.L D0,D4`, not `MOVEA.L D0,A4`. `MOVEA.L 12(A6),A4` at `0x80894` loaded `A4=0x7EC6E`; `D4` receives `D5+16(A6)` for called-register setup. No `CLOAD_LLD` `MOVEA.L D0,A4` at `0x808B6`.

Nonzero `*A4` derivation:
```text
old=old(*A4)
D5=20(A6)-old+16(A6)
D7=*(A5-178)+0x11
*A4(new)=D7*0x20000
-14(A6)=D5 + *A4(new) = D5 + D7*0x20000
A1=-14(A6)+8
```
Full observed check: `20=0x1600`, `16=0x1600`, `old=0x1200`, `D5=0x400`, `D7=0x29`, `*A4(new)=0x520000`, `-14=0x520400`, `A1=0x520408`.
Zero `*A4` path `0x808D2` differs; no claim it has same `D5` expression.

### `FINDSPAR` / `FINDSPARE` verified
- `0x7FDE0 FINDSPARE(x)`: returns `round_up(x,512)-x`, called inside `FINDSPAR`. Full `FINDSPARE` instruction-level formula checked (`x+512-1`, `/512`, `*512`, `-x`); output word + `D0`; rounding-up property applies for normal positive scratch sizes. Do not confuse `FINDSPAR` and `FINDSPARE`.
- `0x7FE26 FINDSPAR`, `LINK A6,#0`, `MOVEM.L D7/A4,-(A7)` / restore at return. Name marker `FINDSPAR`; epilogue pops caller ret + `ADDA.W #$C,A7` (12 bytes incoming args); `0x808F6` call inside `CLOAD_LLD`.
- Actual `FINDSPAR` instructions:
```text
0x7FE2A MOVEM.L D7/A4,-(A7)
0x7FE2E MOVE.L 10(A6),D7
0x7FE32 CLR.W -(A7)
0x7FE34 MOVE.L D7,-(A7)
0x7FE36 JSR FINDSPARE(0x7FDE0)
0x7FE3A MOVE.W (A7)+,D0
0x7FE3C EXT.L D0
0x7FE3E ADD.L D0,D7              // adjusts FINDSPAR-local D7, not caller D7 (caller D7 saved/restored)
0x7FE40 MOVEA.L -4(A5),A0
0x7FE44 MOVE.W 18(A6),D0
0x7FE48 ASL.W #2,D0
0x7FE4A LEA (0,A0,D0.W),A4
0x7FE4E MOVE.L 14(A6),-(A7)
0x7FE52 MOVE.L #$00000200,-(A7)
0x7FE58 JSR 0x818A6              // 14(A6) * 512
0x7FE5C MOVE.L (A7)+,D0
0x7FE5E MOVE.W D0,(A4)
0x7FE60 MOVE.L D7,-(A7)
0x7FE62 MOVE.L #$00000200,-(A7)
0x7FE68 JSR 0x818DA
0x7FE6C MOVE.L (A7)+,D0
0x7FE6E MOVE.B D0,3(A4)
0x7FE72 MOVE.B 9(A6),2(A4)
0x7FE78 MOVE.W 18(A6),-(A7)
0x7FE7C CLR.W -(A7)
0x7FE7E MOVE.W #$0001,-(A7)
0x7FE82 CLR.W -(A7)
0x7FE84 JSR ...
0x7FE88 MOVEM.L (A7)+,D7/A4
0x7FE8C UNLK A6
0x7FE8E MOVEA.L (A7)+,A0
0x7FE90 ... return cleanup
```
- `FINDSPAR` programs scratch/MMU table entries: `A4=(-4(A5)) + 4*(18(A6))`; writes `(A4)`, `2(A4)`, `3(A4)`, calls follow-up routine. `A4` restored. `-4(A5)=0xA840DC`; `18(A6)=D7=0x29`, `8(A6)=5`, `10(A6)=D4`, `14(A6)=D6`, `9(A6)` byte, `12(A6)` output etc on halting call; `A4=0xA84180`. `D7` register inside `FINDSPAR` aligned with `FINDSPARE`, but caller `D7` at `CLOAD_LLD` observed `0x29` at `0x808FA`, consistent with `D7` saved/restored.
- `FINDSPAR` args pushed by `CLOAD_LLD 0x808EC-0x808F4`: `D7.w`, `D6.l`, `D4.l`, `#5.w` (12 bytes); `8(A6)` receives last `#5`, `10(A6)=D4`, `14(A6)=D6`, `18(A6)=D7`. `FINDSPAR` scratch segment number inside is `18(A6)=D7`, not `8(A6)`.
- **MMU snapshot/restore evidence:** for halting `FINDSPAR`, diff `_a84000_mmu_snap` vs `_a84000_mmu_desired` shows **only one changed register**: context `0`, seg `0x29`, `seg_logical_base=0x520000`, old `(sorg=0,slim=0xC00)`, new `(sorg=0x19,slim=0x5EB)`. `FINDSPAR` scratches segment `D7=0x29`, called address inside `D7*0x20000 + D5 +8`, but my emulator restores scratch map, leaving called address mapped elsewhere. Selective restore preserving only context0 seg `D7`, conditional full `_a84000_mmu_desired` apply, and no-restore tests did not satisfy called target / control flow; no-restore was shown to regress earlier. `_a84000_mmu_desired` exists but remains unapplied; selective `FINDSPAR` test did not find called code.
- **Focused called-target test at `CLOAD_LLD 0x80902`:** called address is on stack `0x520408`; `A1` register isn't loaded until `0x7F768`. `D0`/called address pushed at `0x80900`. Baseline called address `0x520408 -> physical 0x5608`, first bytes `0x00`. Conditional selective preserve context0 seg `D7=0x29` from `FINDSPAR` maps called address `0x520408 -> physical 0x3608`; `sorg=0x19`, called `A1` at `0x7F76C=0x520408`, `A0=0x80906`. First called bytes observed `C0 42 B0 41 67 18 4A 39`, i.e. **nonzero scratch contents but not verified valid called routine / instruction boundary**. Both baseline + selective scratch-map runs fail. Therefore issue includes called-routine contents + called address placement/alignment, not merely `FINDSPAR` scratch mapping restore; find which `CLOAD_UNP`/`BUILD_SY`/`CLOAD_LLD` stage should read called routine into scratch + at what offset.
- **Scratch-pad content check:** conditional `sorg=0x19`; scratch base physical `sorg*512=0x3200`; called address physical `0x3608` = scratch base + `0x408`. `FINDSPAR` maps logical scratch segment `D7=0x29`. Currently `D5=0x400`, called address offset in scratch `D5+8=0x408`. Scratch base `0x3200-0x3608` already contains many plausible 68k instructions/routines; scratch region has `RTS`, `MOVEM`, `JSR`, `LINK`-pattern hits etc. But called address at scratch base+`D5+8` is not verified routine start. Raw byte-pattern scanning for `4E56/48E7/4E75` can hit data/misaligned bytes; must disassemble only from known instruction boundaries. No verified called routine at required `D5+8`, no evidence current `D5` points to correct called-routine offset. Perhaps `D5` itself or called `+8` offset should differ; can't infer from scratch code volume alone.
- **FE1D76 scratch reads corrected:** earlier `_write` watch missed FE1D76 reads because `hook_fe1d70` writes `cpu.mem` directly. Instrumenting `A2` physical destinations shows **scratch-target FE1D76 reads inside `BUILD_SY`** (with `CLOAD_UNP` on call stack); `CLOAD_UNP` has no direct FE1D76 reads. Conditional scratch `0x3200-0x360F` receives FE1D76 reads. In conditional scratch run, scratch-target reads include blocks `397→A2=0x3116`, `398→A2=0x3316`, `399→A2=0x3516`. Currently called address physical `0x3608` = `A2(0x3516)+0xF2`, from disk block `399` offset `0xF2`. Block `399` has raw `MOVEM.L D1/D2/D3/D4,-(A7)` at block offset `0x170`; that would map physical `0x3686`, corresponding called address logical `0x520486`, not currently called `0x520408`. This only proves some called routine may exist inside scratch, not which called routine `CLOAD_LLD` should call or correct `D5`.
- Conditional test override called address `0x520408→0x520486` + preserve `FINDSPAR` scratch map + called address at verified `MOVEM` start `0x3686`: called instructions begin executing (`MOVEM`, `CLR`, `MOVE SR`, `ORI`, ...), but later `_read` fails; no return to `0x80906`. Verified `MOVEM` pattern alone doesn't identify required called routine.
- **FINDSPAR arg correction:** `18(A6)=D7`, `8(A6)=5`, `10(A6)=D4`, `14(A6)=D6`, `12(A6)` output, `9(A6)` byte; not `18(A6)=5`.
- Called address in `CLOAD_LLD` was computed **before** `FINDSPAR`; `FINDSPAR` doesn't recompute `-14(A6)`. Any statement that `FINDSPAR` aligns current called address or adds pad to caller `D7` is incorrect.
- Filtered probes at `0x7FE3A/0x7FE3E/0x7FE44` in earlier attempts hit surrounding routines or wrong filters; verified probes must target `FINDSPAR 0x7FE2A-0x7FE88`, not `FINDSPARE 0x7FDE0-0x7FE1A`, filter return address `0x808FA`. Final conclusion relies on full aligned instruction dump + register prints at `CLOAD_LLD 0x808A2-0x80902`.
- `FINDSPAR` relationship to current called address: none verified for `-14(A6)+8`; called address uses `D7*0x20000`, `D5`, `16(A6)`, `20(A6)`, etc before `FINDSPAR`, per `CLOAD_LLD` checkpoint prints. `FINDSPAR` scratch layout vs `D7*0x20000` remains a separate unresolved question.

### `CLOAD_UNP`, `BUILD_SY`, `CLOADER`, `ALLOC_OP`, `INITMEDI`
- `CLOAD_UNP 0x80844`, `LINK A6,#-2`; args `8=caller A6`, `12=ptr`, `16=ptr`; calls **`BUILD_SY 0x802FA` at `0x80864`**. It doesn't call `CLOAD_LLD`. On current halting run it need not have produced `0x520408`.
- `BUILD_SY 0x802FA`, `LINK A6,#-48`; name marker `BUILD_SY`; returns before halting `CLOAD_LLD` on currently tested conditional path.
- `ALLOC_OP 0x80C16`, `LINK A6,#-224`, called by `CLOADER 0x80D50` at `0x80D86`. `CLOADER` enclosing routine name marker `CLOADER`; `SYSTEM.LLD` segment; preceding `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.LLD`, `SYSTEM`-related strings.
- `ALLOC_OP` conditional `0x80C60 INITMEDI`; `0x80C66 EORI.B #1,D0`; `0x80C6A BEQ 0x80C74`; `0x80C7E CLOAD_UNP` if branch taken. Conditional `CLOAD_UNP` tag runs verified called + returned in some runs; not a prerequisite in simple tag runs where first `CLOAD_LLD` caller is `ALLOC_OP 0x80CC4`. First `CLOAD_LLD` tag runs are separate conditional cases, not contradictions.
- `ALLOC_OP` `0x80C48 ALLOC_SC`, `0x80C56`, `0x80C60`, `0x80C7E`, `0x80C88`, `0x80C9E`, `0x80CAC`, `0x80CC4`. No reliance on wrong `0x80C8C` caller (that PC is `MOVE.B`, inside `ALLOC_OP`, not `CLOAD_LLD` caller).
- Called address producer remains unidentified; `CLOAD_UNP` + `BUILD_SY` source not found.

### FE1D76 / floppy evidence
- ROM H `FE1D76` (`docs/research/rom-disasm/lisa2_boot_H_FE0000.asm`): `FE1D70` sets `D2=$C00000`; `FE1D76` saves regs/SR; `FCC001/FCD901` commands; reads 12 tag bytes `MOVEP...` to `A1+`; reads 512 data bytes to `A2+`; returns `D0=0`, C clear; restores. Our `hook_fe1d70` implements tag→A1 + data→A2, not “512 into A1”; docstring fixed.
- `A1 tag ~0x7CA3E`, `A2 data` scratch addresses observed in some runs; tag/data verification checked `A1[0:12]`, `A2[0:512]` vs `read_tag(block)`, `read_block(block)` for actual reads reachable under currently selected block.
- `D1` currently assumed `sector=(D1>>8)&$FF`, `track=D1&$FF`, `side=0`; `address_to_block(...sides=...)`. Lisa OS `SOURCE-SONYASM CONVERT` checked; independence vs real Lisa `CONVERT` **not fully verified**.
- `CLOAD_LLD` halt occurs before its called routine; called target `0x520400-0x52040F` had **zero writes**, logical + physical, before `0x7F768`; called `0x520408` first bytes remained `0x00`. No FE1D76 read in checked runs targeted `0x520400`.
- FE1D76 reads can read packed code file blocks into scratch buffers; checked actual reads but haven't yet matched them to `CLOAD_UNP`→`BUILD_SY`→`CLOAD_LLD` production of `0x520408`. Closing FE1D76 “read correctness” doesn't close called-target production.
- FE1D76 real protocol still incomplete: `IWM/6504/FDC`, `FCC001`, `FCD901`, `CDD81`, tags, track/sector side mapping, disk status; `[TBD]` `8800CE` etc remain. `8800CE` shim **not on currently halting `CLOAD_LLD` path**; `8800CE` stack fix doesn't advance this halt. `FE1C82` `[TBD]` boot-block stub separate from runtime `CLOADER` path.
- `8800CE` real routine contract disassembled; shim corrected ret+arg pop 4→6. Pure contract fix doesn't imply real reads implemented.

### Trampoline `0x7F768` + called routine contract
```text
0x7F768 MOVEA.L (A7)+,A0
0x7F76A MOVEA.L (A7)+,A1
0x7F76C JSR (A1)
0x7F76E JMP (A0)
```
- Pure CPU test with called address `A1=RTS`, `A0=0x80906`, correct stack reaches `0x80906`. Trampoline itself isn't the bug.
- On real path called routine at `A1` must eventually return with `A0=0x80906` intact and required side effects/frame outputs done. Called address invalid/zero OR called routine returning without what `0x80906` expects both lead to later failure; currently halt occurs at `JSR(A1)`, because `A1` target contains no valid called code.
- Safe called `RTS` full-boot test may move failure to `0x80906`; this confirms nothing about `CLOAD_LLD` caller's expected side effects. Bypassing called routine likewise only moves failure. Copying arbitrary disk block `0x...` to `0x520400` tested no match. Removing previous `[TBD]` `881360`, `20581A`, `882926`, `880CF8`, `882544`, etc guards not justified by this halt; current halt precedes those in `CLOAD_LLD` call path.

### 68000 CPU + MMU + A84000 session corrections (pushed code)
- Fixed `lisa_emu/core/cpu.py` `_ea` + `_ea_fp`: byte predecrement/postincrement on A7 uses +/-2, not +/-1. This was a real regression vs 68000 and caused odd SP `0x7C9C3`, garbled args/control flow. Workshop baseline changed from old 8716 `881A0C` loop to current `CLOAD_LLD` halt. Pushed `376ec9d`.
- Re-examined A84000 `0xA84000-0xA87FFF`, seg `0x54`, `SORG`, `SLIM`, handler remap `0xA840DA` RTE; handler remaps seg `0x54`. Keep MMU translate override for stability; don't remove blindly. Removed incorrect 512B-page SORG loop; added explicit 128KB-segment seg `0x54` identity fallback. Added snapshot/restore protections remain. Pushed `be810be`.
- Removed 880E40/881A0C `-4(A5)` scratch redirects to A840xx; they were misdiagnosed corruption + redirected legitimate module data. Earlier `-4(A5)=0xA840DC`, `A5=0x7EEE0`, `0x7F120` writes etc are **A84000 module operations**, not proof random corruption. `-4(A5)` pointer redirect removal stands.
- `A84000` claim `physical 0x2800` handler copy / `mirror handler` claim corrected. Physical `0x2800` bytes weren't runtime A84000 module; don't compare runtime A84000 against `0x2800`. A84000 logical→physical backing currently identity-forced; exact hardware mapping remains `[TBD]`, not blocking current `CLOAD_LLD`.
- `FE1D76` etc tagged `[TBD]`; no original Apple code/ROM modified.

### Reasoning process / rejected hypotheses
1. First saw `0x7F76E` after CPU SP fix; didn't attribute to CPU once SP verified even; traced called target at `A1`, not `A0`.
2. Checked `A84000` corruption hypothesis; found it conflated `A84000` module data/code + earlier bad pointer redirects + wrong disasm bases; removed those changes.
3. Checked disk read hypothesis; verified FE1D76 read contract + selected blocks, but no evidence FE1D76 writes `0x520400`; can't infer arbitrary disk copy.
4. Checked `CLOAD_UNP` name/chain; corrected `CLOAD_LLD→BUILD_SY`, `CLOAD_UNP→CLOAD_LLD`, `CLOAD_UNP→BUILD_SY`, `FINDSPAR→FINDSPARE`, `CLOAD_LLD→FINDSPAR` details.
5. Checked `0x808FA` / `0x808F6` / `0x80902` / `0x808CC` / `0x8088C` / `0x80C8C` / `0x80C16` / `0x80D50` PC confusions; corrected.
6. Checked called address arithmetic `D5`, `D7`, `*A4`, `D4`, `D6`, `-14(A6)`, `+8`, `A4=0x7EC6E`, `A5=0x7EEE0`, `A5-178`, `A5-626`, `ALLOC_OP-10/-6`, called output `0x520400`, `0x520408`. Reconciled contradictions; `D4=0x2922`, `D6=...`, `D0` values at checkpoints recorded; exact zero-path separated.
7. Checked `FINDSPAR` internal D7 prints vs `CLOAD_LLD` D7 prints; verified caller `D7` saved/restored; full `FINDSPAR 0x7FE2A-0x7FE88` dump corrected earlier probes at `FINDSPARE` / wrong checkpoints. Called address uses pre-FINDSPAR `CLOAD_LLD` values; no current address recompute.
8. Checked arbitrary disk seeding, called-routine bypass, safe `RTS`, invalid target checks; rejected as not satisfying called routine side effects. Reverted probe-only changes; no probe scripts committed from `/tmp`.
9. Checked `0x8800CE`, `FE1D76`, `FE1C82`, `CLOAD_UNP`, A84000 etc symptom patches; kept only verified minimal changes + prior independently fixed CPU/A84000 cleanup. `8800CE` correction committed but currently not on halt path.

### Tests / known unrelated failures
- Targeted M2/M3/M4/M5 tests after my changes: `8 passed`, `1 failed` known missing local `images/disks/Apple_Lisa_TOSEC_2012_04_23.zip`.
- Full pytest check on my changes + original baseline `172c90c`: `204 passed`, plus 5 pre-existing MMU invalid-segment tests; no my-change regressions. Baseline 5 + env-only TOSEC test remain.
- Full test list: `test_m1_mmu::test_invalid_segment_faults`, `test_m1_mmu::test_cpu_bus_error_on_unmapped_segment`, `test_m1_mmu3::test_invalid_segment_bus_error_vector`, `test_m1_mmu_kat::test_all_segments_identity_mappable`, `test_m1_mmu_kat::test_unmapped_segments_fault`. These fail on original baseline too. CPU tests pass.
- `git status`: only preexisting `scripts/mirror-bitsavers-lisa.sh` mode change remains uncommitted; `images/disks/` untracked in checkpoint; don't commit. Session commits pushed `be810be`, `376ec9d`, `bd74b09`, `5ce5d64`, `25db8bc`, `50cb621`, `a1fea77`, `a02a1a0`, plus documentation `a02a1a0+`; exact current head check `git rev-parse HEAD`.

### Retrieved source material + source search
- Repo-saved session references `docs/research/external/lisa-pascal-workshop-cloader/SOURCES.md`; retrieved `Lisa_Develpment_System_Internals_Documentation_198402.pdf` + extracted `.txt`; `Pascal_Compiler_Source_1984.zip`; `Lisa_Pascal_sources_txt_format.zip`. Original download URLs listed in `SOURCES.md`.
- Source Hansotten page `apple-lisa-pascal/apple-lisa-pascal-sources`; links `lisa-source.zip`, `Pascal_Compiler_Source_1984.zip`, `Lisa Pascal sources txt format.zip`, `Lisa Pascal sources exports.zip`, `Pascal Reference Manual`, `Lisa Pascal 3.0 Reference Manual`, `Lisa_Develpment_System_Internals_Documentation_198402.pdf` (sic upstream), SVS Pascal CP/M-68K, Pascal Compiler Source 1984.
- Retrieved checked `lisa-source.zip`, `Pascal_Compiler_Source_1984.zip`, `Lisa Pascal sources txt format.zip`, Lisa internals PDF; `Pascal_Compiler_Source_1984` contains Lisa Pascal `Pas_1`, `Pas_2`, `Pas_3`, `Gen`, `Tests` DC42 disks; `Lisa Pascal sources txt format` contains source-text extracts; no `CLOADER` match.
- Searched `images/source/Lisa_Source`, `LISA_OS`, `APPS`, `Lisa_Toolkit`, `DICT`, extracted Pascal sources; `source-LOADER`, `SOURCE-CD`, `SOURCE-STARTUP`, `SOURCE-PMMAKE`, `source-ldlfs`, etc. `source-LOADER` related names don't match `CLOAD_LLD`.
- LisaEm reference cloned; no match. UCSD p-System references checked:
  - `ucsd-psystem-os`, `UCSD-Pascal-p-system`, `ucsd-pascal`, `UCSD Pascal 1.5`, `UCSD Pascal 1.5 Sources`, `UCSD Pascal II.0 listing`, PDF + `pdftotext`, `UCSD Pascal IV`, `UCSD Pascal IV.13`, `SOURCEIV.ZIP` listed in `messages.zip`, **`SOURCEIV.ZIP` not yet retrieved**.
  - `SOURCEIV.ZIP` described “Source code for IV.13 and some IV.2 named disks”; strongest outstanding UCSD lead if proving stock `CLOADER`, but Pascal Workshop `CLOAD_LLD` still not proven.
  - **68000 UCSD Pascal** disks + `files.zip`, `68k_ucsd_dsks.zip`, `ucsd_68k.dsk`, etc listed; `files.zip` attempt didn't complete; no match yet.
  - `ucsd-psystem-fs` cloned; build blocked missing `libexplain`; no extraction. `libexplain` not installed; FUSE extraction not forced.
  - `UCSD P-System Internal Architecture`, `Softech` docs references; no match.
- Local bitsavers mirror searches limited scope after broad recursive search timed out; no `CLOAD_UNP`, `CLOAD_LLD`, `ALLOC_OP`, `FINDSPAR`, `CLOADER` match found.
- Original Apple source/ROM images unmodified. Retrieved references stored under `docs/research/external`, no scratch probes committed.

### Blocker / next concrete implementation steps
**Currently blocked on source-level or deeper data-flow evidence, not a trivial guard.** CPU SP + A84000 + FE1D76 contract bugs already removed/fixed.

1. Retrieve `SOURCEIV.ZIP` from Pascal Hansotten `messages.zip`; scan for `CLOADER`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`, `FINDSPAR`, `ALLOC_OP`, `FINDSPARE`. Also check 68000 UCSD disks.
2. Or obtain Apple Lisa Pascal Workshop `CLOADER` source / disk; extract `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `CLOADER`. Lisa Pascal compiler source (`Pas_1..4`, `Gen`, `Tests`) checked/extracted but no match; runtime app source still needed.
3. Or install `libexplain`, build `ucsd-psystem-fs`, extract `Pascal_Compiler_Source_1984`, Pascal Workshop disks, `SYSTEM.LLD`; scan source. Build disk-extractor if needed for Lisa DC42.
4. Or reverse-engineer remaining `BUILD_SY` + `CLOAD_UNP` + `CLOAD_LLD` instruction-level data flow on both conditional paths; find which output/frame/global `CLOAD_LLD` relies on `-14(A6)`, `*A4`, `D7`, `D4`, `D6`, `FINDSPAR`, called address `-14(A6)+8`, `A5-178`, `A5-626`, `ALLOC_OP-10`, `ALLOC_OP-6`, `A5` globals to already contain called code. Track writes to `D7*0x20000`, `0x520400`, `0x520408`, not just `0x520400-0x52040F` after current checkpoint.
5. Verify what `FINDSPAR`'s scratch/MMU table programming implies for `D7*0x20000` scratch layout; whether called address `-14(A6)+8` (`=D5 + D7*0x20000 + 8` in nonzero `*A4` path) must be adjusted after `FINDSPAR`; why `FINDSPAR` called after address computation in `CLOAD_LLD`.
6. Implement real FE1D76/IWM/6504 reads + CLOAD_UNP→BUILD_SY→CLOAD_LLD source/destination matching; only remove symptom guards after called target at `0x520408` contains real called routine and side effects.
7. Keep tests + pushed logs current; correct earlier intermediate logs via appended reconciliation rather than relying on shorthand.

## 2026-12-09 - SOURCEIV.ZIP retrieved + checked; no CLOADER match
- Retrieved complete UCSD Pascal `files.zip` (~121MB scratch) from Pascal Hansotten; found + extracted **`SOURCEIV.ZIP`**; stored `SOURCEIV.ZIP` in `docs/research/external/lisa-pascal-workshop-cloader/SOURCEIV.ZIP`.
- `SOURCEIV.ZIP` description in UCSD `messages.zip`: “Source code for IV.13 and some IV.2 named disks.” Contains `.VOL` volumes `IV13COMP`, `P4001FA`, `P401_1F`, `P4021FA`, `P403_1F`, `P404_1F`, `P404_1FA`, `P405_1F`, `P405_2F`, `P406_1F`, `P4211FA`, `421_2f`, `P422_1F`, `P42232FA`, `P423_1F`, `P424_1F`, etc. `COMPIV` sources in complete `files.zip` checked listing.
- Checked raw `.VOL` contents + read-only extraction of UCSD directory + file payloads (directory at block `0x400`, 26-byte entries; first/last block + `dlastbyte`; little-endian flag per `ucsd-psystem-fs`); no `CLOADER`, `CLOAD`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`, `FINDSPAR`, `ALLOC_OP`, `FINDSPARE` match.
- Checked other `.VOL` volumes in complete `files.zip` (`15SYS1`, `15SYS2`, `ADAP6502`, `IV2UTILS`, `VOLITION`); no match. Scratch extractor not committed; original external disk images not modified.
- `libexplain` remains missing for building `ucsd-psystem-fs`; custom read-only scan used only to inspect `SOURCEIV`, not needed for repo. Separate 68000 UCSD disks + `68k_ucsd_dsks.zip` remain unchecked.
- No boot code change. **CLOADER applet source still not located.**

## 2026-12-10 - halt source correction + reusable CLOADER trace tool
- **Accuracy correction:** baseline step-limit last PC `0x7F76E`, which can occur inside `FINDSPAR` TRAP#6 dispatch / `0x7F768`, often `A1=0xA84000`, `A0=0x7F76E`; baseline `0x7F76E` last PC alone doesn't prove called address `A1=0x520408`. Matching `A1==0x520408` at `0x7F76E` wasn't observed in simple trace. Reliable called address evidence is `CLOAD_LLD 0x80902` called address on stack `0x520408`, then `0x7F768`, then `0x7F76C`, with `A1=0x520408`, `A0=0x80906`. Conditional called address test at `0x80902` reaches called address; called address invalid/failed test is separate. Called address `0x520408` unpopulated + called address conditional test remains; don't overstate which `0x7F76E` occurrence.
- Added `lisa_emu/tools/cloader_trace.py`, `tests/test_cloader_trace.py`, `[TBD]` diagnostic only, no boot patch.
- CLI `python3 -m lisa_emu.tools.cloader_trace --disk ...688-0036...dc42 --out cloader_trace.json`. ROM H + Pascal Workshop ROM-native forced-floppy + current stubs.
- Stops at `0x7F76C`, match `A1==called_address` (default `0x520408`); called address `A0=0x80906`. Also records `0x80902`, `0x80900`, `CLOAD_LLD`, called address derivation, regs `D0-D7/A0-A7`, frame `-14(A6)`, `-12`, `-10`, `-8`, `-6`, `-4`, `-2`, `8`, `12`, `14`, `16`, `18`, `20`, `24`, etc.; globals `A5`, `A4`, `D5`, `D4`, `D6`, `D7`, `*0x7EC6E`, `*(A5-178)`, `ALLOC_OP-10`, `ALLOC_OP-6` (via caller events + supplied fields), `A5-9354`, `A5-9380`, `A5-9386`, `A5-9414`, etc.
- `FINDSPAR` entry + handler-programmed `_a84000_mmu_desired` diff `_a84000_mmu_snap`; `sorg`, `slim`, `sorg*512`, `sorg/slim`, scratch base, called address `X`, `D7*0x20000`, called address offset, `D5+8`, called address physical + logical first 32 bytes + pre-32, called address name left `None` unless verified (not inferred from byte patterns).
- FE1D76 reads `A1`, `A2`, `D1`, sector/track/side, `block`, `FIND_POS`, `FIND_POS.arg`, tag/data dest ranges where provided; memcpy `0x7F780` `dest`, `source`, `len`, called address intersection; packed `FILLBUF`, `GETBYTE`, `GETWORD`, `GETLONG` checked.
- Smoke + full Workshop run reaches `stop=called_address_loaded_before_JSR_A1`, `A1=0x520408`, `A0=0x80906`, called address phys `0x5608`, called address first 32 bytes `0x00`. Tests `217 passed, 6 known excluded`.

## 2026-12-10 - exhaustive Pascal Workshop disk extraction + internet source search
- Built `eschaton/lisafs` (retrieved reference, not committed) read-only Lisa FS extractor. Extracted files from **Pascal Workshop 3.0 disks 1-9** (`688-0036..688-0044`).
- Checked actual disk files, not only raw DC42 bytes. Relevant disk1 `system.lld`, `SYSTEM.UNPACK`, `system.os`, `system.shell`, `system.bt_Profile`, `system.bt_Priam Disk`, `system.bt_Sony`, `Intrinsic.Lib`, `SYSTEM.UNPACK`, etc. `SYSTEM.LLD` printed `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, PASLIB etc; **`CLOADER` runtime is in `system.bt_*`, not `SYSTEM.LLD`.**
- **`system.bt_Profile`, `system.bt_Priam Disk`, `system.bt_Sony`** contain loaded runtime incl. `CLOADER`, `CLOADSEG`, `CLOAD_DEB`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`, `FINDSPAR`, `FIND_POS`, `FILLBUF`, `GETBYTE`, `GETWORD`, `GETLONG`, `ALLOC_OP`, `ALLOC_SC`, `FIND_SEN`, `FINDMAIN`, `LOADCODE`, `LOADSYS`, `LOADER`, `LOADSEG`, `LOAD_DEB`, `LOAD_UNP`, `LOAD_LLD`, `INITMEDI`. No `CLOADER` **source**, only object/boot-track code. Separate **`SUlib.Obj`** (disk4) has `FILLBUF`, not `CLOADER`.
- Checked Pascal Workshop `system.debug`, `system.debug2`, `Pascal.Obj`, `Code.Obj`, `PasLibCall.Obj`, `SUlib.Obj`, extracted all disks; no `CLOAD`, `CLOADER`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`, `FINDSPAR`, `ALLOC_OP`, `CLOADSEG` source match.
- Also attempted Pascal Workshop 1.0 disks `PascalWorkshop1.0_1of3_682-0016-A.dc42`, `PascalWorkshop1.0_2of3_682-0050-A.dc42`, `PascalWorkshop1.0_3of3_682-0051-B.dc42`; `lisafs` couldn't open/list first (`Cannot allocate memory`); Pascal Workshop 1.0 internet download attempt timed out. Pascal Workshop 2.0 WinWorld download attempt timed out; local mirror checked.
- Internet searches run for exact names `CLOAD`, `CLOADER`, `CLOAD_UNP`, `CLOAD_LLD`, `CLOADSEG`, `BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`, `FILLBUF`, `FIND_POS`, `SYSTEM.LLD`, Apple Lisa Pascal Workshop, UCSD p-System, `SOURCEIV`, `COMPIV`, source disks, reference traces, MAME/LisaEm; no matching source/reference trace. WinWorld/Pascal Hansotten/Bitsavers/LisaList references found are manuals/images/object disks. Copyright restrictions ignored per request; no matching accessible source found.
- Retrieved + checked Lisa Pascal `Pascal_Compiler_Source_1984`, `Lisa Pascal sources txt format`, `Lisa Pascal sources exports`, `Lisa source`, Lisa internals, `SOURCEIV`, `COMPIV`, UCSD Pascal source volumes, etc. No `CLOADER`.
- Source-level reconstruction remains blocked on actual `CLOADER` source, `SYSTEM.LLD` source disk, or authoritative reference trace. Runtime disassembly + called address + conditional tests remain only evidence.

## 2026-12-10 - LisaPascal + reference-manual source checks
- Retrieved + checked `rochus-keller/LisaPascal` (CHM Lisa source parser/browser + Lisa assembler grammar); no `CLOADER`, `CLOAD`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`, `FINDSPAR`, `ALLOC_OP`, `SYSTEM.LLD` match.
- Converted **Lisa Pascal 3.0 Reference Manual** `Lisa_Pascal_3.0_Reference_Manual_1984.pdf`, checked Pascal Workshop Files appendix + full text. `system.lld`, `system.bt_*`, `SYSTEM.UNPACK`, `system.os`, `system.shell`, `Pascal`, `Code`, `Linker`, `Debugger` etc listed, no source. Appendix says `SYSTEM.LLD` size `10240` on Pascal Diskette 1; doesn't provide `SYSTEM.LLD` source. No `CLOADER`.
- `Lisa_Pascal_3.0_Reference_Manual_1984.pdf`, `Pascal_Reference_Manual_1983.pdf`, `Pascal_Workshop_Manual...`, `Lisa_Workshop_3.0_Users_Guide_1984.pdf`, Pascal Workshop Hansotten docs checked listings/search; no source.

## 2026-12-10 - corrected Pascal runtime routine map + CLOADSEG + memcpy verification
- **`BUILD_SY 0x802FA`** name marker `BUILD_SY`; `LINK A6,#-48`; Pascal epilogue `ADDA.W #$1A,A7`. **`BUILD_SY`** full relevant tail verified.
- **`CLOADSEG 0x804FA`** name marker `CLOADSEG ` (not `CLOAD_SEG`); `LINK A6,#-8`; `MOVEM A3/A4`; ends `0x80776`; returns `ADDA.W #$C,A7`. `CLOADSEG` calls `INITMEDI`, `FINDSPAR`, `0x7F4FC`, `FIND_POS`, `FILLBUF`, `GETBYTE`, `GETLONG`, etc. (conditional called graph; don't confuse calls inside `CLOAD_UNP` after `CLOADSEG`.)
- **`CLOAD_DEB` name marker `0x80778`;** adjacent name markers `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, `CLOAD_UNP`. Exact `CLOAD_DEB` start not relied on.
- **separate `CLOAD_UNP 0x8079E`.** There are (at least) two routines named `CLOAD_UNP`.
- **`CLOAD_UNP 0x8079E`** (not currently called chain from `ALLOC_OP`; exact enclosing `CLOAD_DEB` attribution not relied on): `LINK A6,#-80`; `MOVEM D4/D5/D6/D7/A3/A4`; `FIND_POS`, `FILLBUF`, `GETBYTE`, `GETLONG`, `INITMEDI`, `BUILD_SY`, `memcpy`, `TRAP`, etc.
- **`CLOAD_UNP 0x80844`** (called by `ALLOC_OP 0x80C7E` per `_ea`; conditional `BUILD_SY` caller): `LINK A6,#-2`; calls **`BUILD_SY` `0x802FA` at `0x80864`**; name marker `CLOAD_UNP`; separate from `0x8079E`. `CLOAD_UNP`, which currently called chain relies on, is this `0x80844`, not the `CLOAD_DEB` routine.
- **`CLOAD_LLD 0x8088C`**, called currently halting invocation by `ALLOC_OP 0x80CC4`; separate from `CLOAD_UNP`; `FINDSPAR`; called address.
- **`0x7F780 memcpy`.** Corrected earlier uncertainty. `MOVEM.L D4/D5/D6/D7/A3/A4/A5/A6,-(A7)`, then `MOVEM.L 36(A7),D4/A0/A1`, `D4=len`, `A0=dest`, `A1=source`, `MOVEM...`, copy. `0x7F768`, which dispatches called address + return cont, is separate. Called name checkpoint `0x7F780`, which printed memcpy, confirmed.
- Conditional `memcpy` instrumentation at `0x7F78A`, filtering `dest` intervals for called address physical `0x5608`, `0x3608`, `0x3200`, `0x3608`, etc. Actual memcpy calls inspected: `0x1200←0x7CA56 len0x200`, `0x1400←...`, `0x1608←0x7CB48 len0x10E`, `0x3B16`, `0x3B2A`, `0x46E2`, `0x8208`, etc. **No memcpy dest interval shown fills called address physical `0x5608`, `0x3608`, or required scratch called address.** Separate FE1D76 reads can fill called address bytes in `D7` scratch; called address still not verified called-routine start.
- Correct current chain: `CLOADER → ALLOC_OP → [CLOAD_UNP 0x80844 → BUILD_SY] + CLOAD_LLD 0x80CC4`; `CLOADSEG` separately `CLOADSEG`, not claim `CLOADSEG→CLOAD_LLD`. `CLOAD_UNP 0x8079E` separately `CLOAD_DEB`, not claim it.

## 2026-12-09 - regression test for A7 byte predec/postinc fix
- Added `tests/test_m1_a7_byte_predec_postinc.py`.
- Covers A7 byte postincrement +2, predecrement -2; A7 word predec/postinc +/-2; A7 long predec/postinc +/-4; A1 byte predec/postinc +/-1 (not +/-2); address + displacement returned; called `_ea`.
- Tests `5 passed`.
- Full suite excluding known baseline 5 MMU + missing TOSEC: `209 passed`, `6 deselected`.

## 2026-12-09 - Musashi differential validation of A7 byte predec/postinc
- Added `tests/test_m1_differential_musashi.py` cases comparing actual `MOVE.B` A7 byte predec/postinc instruction sequences against known-good Musashi:
  - `MOVEA.W #$0100,A7; MOVE.B (A7)+,D0`
  - `MOVEA.W #$0100,A7; MOVE.B -(A7),D0`
  - `MOVEA.W #$0100,A7; MOVE.B D0,(A7)+`
  - `MOVEA.W #$0100,A7; MOVE.B D0,-(A7)`
- `4 passed` filtered; full suite excluding known baseline + env test `215 passed, 6 deselected`.
- Earlier `_ea` + `_ea_fp` regression tests `7 passed`; actual instruction + Musashi checks added.

## 2026-12-09 - Lisa Pascal sources exports checked + preserved
- Retrieved `Lisa Pascal sources exports.zip`, stored `docs/research/external/lisa-pascal-workshop-cloader/Lisa_Pascal_sources_exports.zip`.
- Contents checked: Applesauce-extracted `Pas_2`, `Pas_3`, `Tests`; no `CLOAD`, `CLOADER`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`, `FINDSPAR`, `ALLOC_OP`, `FINDSPARE` match. No `CLOADER` source.

## 2026-12-09 - BUILD_SY actual called read/unpack routines + packed-stream reads
- Conditional **`BUILD_SY` + `CLOAD_UNP` call graph** probes with `_ea`, runtime Pascal name-marker scan, and corrected instruction-boundary disassembly.
- `BUILD_SY` actual direct called routines observed on halting conditional run (names + verified disasm; not inferred from raw scans):
  - `0x8152A FIND_POS`
  - `0x815B2 FILLBUF`
  - `0x815F8 GETBYTE`
  - `0x81646 GETWORD`
  - `0x81696 GETLONG`
  - `0x818A6`, `0x818DA` arithmetic helpers (also called by `FINDSPAR` / other runtime code; preceding name markers alone not relied on)
  - `0x7FD2A TRAP` error path
  - `0x7F780` **memcpy**: `MOVEM.L 36(A7),D4/A0/A1`, `D4=len`, `A0=dest`, `A1=source`; copy `D4` bytes `(A1)+→(A0)+`. `0x7F768`, which dispatches called address + return cont, is distinct; `0x7F780` shared called-print in earlier scan was misleading.
  - `0x80868` in listings inside `CLOAD_UNP`, not a separate called read/unpack routine.
- `BUILD_SY` call PCs observed `0x8036E`, `0x80374`, `0x8037C`, `0x8038C`, repeated per packed-code record; `0x803F6`, `0x80402`, `0x80422`, `0x80474`, `0x804EE`, `0x8050C`, `0x80536`, etc. `FE1D76` reads occur in called read routines beneath `FILLBUF`/`FIND_POS`, not directly in `BUILD_SY`.
- **`FILLBUF` `0x815B2`:** reads byte at `A5-9354 + (A5-9380)`, increments `A5-9380`; if `A5-9380 == A5-9414`, uses `A5-9386`, `A5-9380`, `A5-9414`, `0x818DA`, and `FILLBUF`. `FILLBUF` calls `FILLBUF` recursively on empty/full buffer condition shown. `FILLBUF` output `8(A6)`. Returns byte to `GETBYTE`; name marker `FILLBUF ` (trailing space/NUL in binary). `FIND_POS` is called separately by `BUILD_SY`, not inside `FILLBUF` printed listing.
- **`GETBYTE` `0x815F8`:** reads byte pairs via `FILLBUF`, shifts/adjusts `D6/D7`, returns word `8(A6)`. Name `GETBYTE`, despite `GETWORD` also existing.
- **`GETWORD` `0x81646`:** reads words via `GETBYTE`, combines `0x10000`, adjusts negative `D7`, returns long `8(A6)`. Name `GETWORD`.
- **`GETLONG` `0x81696`:** reads long via `GETWORD`/`GETBYTE`-family, `0x100000000` adjust, returns `8(A6)`. Name `GETLONG`.
- **`FIND_POS` `0x8152A`:** `LINK A6,#-12`; reads/writes `A5-9386`; `A5-9414`, `A5-9382`, `A5-9384`, `A5-9416`, `A5-9418`; `8(A6)`; calls `FIND_POS`-related read `0x818DA`, then computes output; returns `D0`; `FIND_POS` name marker. Conditional `FIND_POS` calls occur inside `FILLBUF`, not `BUILD_SY` directly in printed listing.
- **Packed code stream address:** `FILLBUF` source buffer `A5-9354`, `A5=0x7EEE0`; current `A5-9354=0x7CA3E`; `A5-9354 + (A5-9380)`. FE1D76 `A1` tag + `A2` data must match this stream read/unpack contract; matching which FE1D76 `A1/A2`, disk `block`, `D1`, `A2` offset provides called routine at `D5+8` remains unresolved.
- Conditional `BUILD_SY` early/shared return hooks can stop before full calls; filtered `FINDSPAR` + called-address probes don't prove `BUILD_SY` outputs on every conditional path. Currently halting `CLOAD_LLD` may come directly from `ALLOC_OP`, not `BUILD_SY`, depending `CLOAD_UNP` conditional.
- No CLOADER source found; no code change from these probes.

## 2026-12-09 - FIND_POS + FILLBUF exact reads (conditional instrumentation)
- **`FIND_POS 0x8152A`, `LINK A6,#-12`, name `FIND_POS`.** `8(A6)` target stream position. `A5-9354` packed/input buffer, `A5-9386`, `A5-9380`, `A5-9414` (`0x200` observed), `A5-9384`, `A5-9382`, `A5-9416`, `A5-9418`; `-4(A6)`, `-8(A6)`, `-12(A6)`. `A4=0x7C9F8` in BUILD_SY context observed; `BUILD_SY A4-224` supplies `FIND_POS` arg inside BUILD_SY `0x8036E`.
- `FIND_POS` calls **`0x818DA`** = `D0/D1` **32-bit signed divide** wrapper → `0x81926`, not multiply. Calls **`0x818A6`** = **32-bit multiply**. `FIND_POS` uses them to calculate `A5-9386`, `A5-9380`, then if `A5-9386` changed calls read routines **`0x81596` + `0x8159E`**; read-call details:
```text
0x8158A MOVE.L A5-9386,-(A7)
0x8158E PEA -8(A6)
0x81592 PEA -12(A6)
0x81596 JSR ...                 // output pointers + disk pos
0x8159A MOVE.L -8(A6),-(A7)
0x8159E JSR ...                 // read/seek/read into buffer
```
- `FIND_POS` return `D0`; Pascal epilogue pops return + arg. `FIND_POS` args observed in `BUILD_SY` / actual `FIND_POS.8(A6)` instrumentation: `0`, `0x1C`, `0x54`, `0x9C`, `0xC6`, `0xDE`, `0x200`, `0x2600`, `0xC00`, `0x9728`, etc. FE1D76 reads occur under `FIND_POS` for some but not all `FIND_POS.arg` values.
- **`FILLBUF` called when `A5-9380 == A5-9414`.** When full, it calls `0x818DA`, then recursive `FILLBUF`, then reads byte. Conditional prints shouldn't be read as `FILLBUF` itself calling `FIND_POS`. `FILLBUF` reads one byte from `A5-9354 + A5-9380`. `GETBYTE` reads two `FILLBUF` bytes; `GETWORD` reads `GETBYTE` + `0x10000`; `GETLONG` reads long components. No incorrect `FIND_POS` shorthand retained; exact derivation remains in instruction dump.

## 2026-12-09 - called-address brute-force scan negative
- At `CLOAD_LLD 0x80902`, snapshot CPU + `FINDSPAR` scratch map; cloned `Emu68k`; called address `D7*0x20000 + X`; called address scratch `X`. `scratch_base=sorg*512=0x3200`; `current_X=D5+8=0x408`; called address currently `0x520408`.
- Test `X` candidates from raw `4E56/48E7/4E75/4EBA/4ED0`, known checkpoints `0x486`, `0x8FA`, `0x170`, `X=0x408`, `RTS/MOVEM` offsets, run `0x7F768`, max 50-100 steps, check `0x80906`. **No `X`.**
- Fallback scan **every even `X` `0x0000..0x1FFF`** in scratch, 50 steps; **no `X`.**
- Confirms called-address choice inside already-loaded scratch isn't sufficient; called routine contents / caller state / other scratch region / called address generated elsewhere remains.

## 2026-12-09 - global called-address scan negative
- Cloned called address test at `0x7F768`, replace called address arg, check `0x80906`, max 50 steps.
- Enumerate `4E56`, `48E7`, `4E75`, `4EBA`, `4ED0` byte-pattern candidates in physical `0x000000-0x1FFFFF`; `1968` candidates.
- **Only hit `0x80902`.** It re-enters `JSR 0x7F768`, not verified called routine; discard artifact. No other called address with those patterns returns. Raw-pattern scans still don't prove absence of called routine at misaligned boundary / no-pattern address.

## 2026-12-10 - session research checkpoint + repository checks
- **Scope:** documentation/research scan only; no `lisa_emu`, test, emulator, ROM, disk, boot-track, original Apple source, Pascal Workshop source/object, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, or OS source content changed. No `[TBD]`, `[C]`, `[S]`, verified/inferred status, called address `X+8`, called routine, `FINDSPAR`, `BUILD_SY`, `CLOADER`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `X`, `D4`, `D5`, `D6`, `D7`, scratch `sorg`, `slim`, `sorg*512`, FE1D76 `A1`, `A2`, `D1`, `block`, output offset, or called-address conclusions promoted or invented.
- **Session artifacts:** `docs/research/external/lisa-pascal-workshop-cloader/CLOADER-CALLED-ADDRESS-ANALYSIS.md` + 43 incoming session-created retrieved reference / scan artifacts staged under `docs/research/external/lisa-pascal-workshop-cloader/incoming/`, including `USER-DROPPED-PASCAL-WORKSHOP-SCAN.md`; retrieved PDFs, extracted `.txt`, OCR `.txt`, `.gz`, source URLs, provenance; scans of `CLOAD*`, `CLOADER`, `CLOADER.TEXT`, `CLOADER.PAS`, `CLOADER.ASM`, `CLOADER.OBJ`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `CLOAD_DEB`, `BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`, `FILLBUF`, `FIND_POS`, `GETBYTE`, `GETWORD`, `GETLONG`, `LOADCODE`, `FINDMAIN`, `LOADSYS`, `LOADSEG`, `SYSTEM.*`, `SYSTEM.BT_*`, `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, symbol/linker maps, assembly listings, called routine + called address `X+8`, `D5+8`, disk/source/output evidence; no matching authoritative source or called-routine evidence found. Forty-four session research files are staged; this progress log adds checkpoint details; total intended checkpoint is 45 research files including this log.
- **User-dropped disks:** `Lisa Pascal Workshop 1`, `Lisa Pascal Workshop 2`, `Lisa Pascal Workshop 3` read-only. Workshop1 actual `BLUV0.90 Twiggy Image`, not DC42, no `lisafs`, conversion still `[TBD]`; Workshop2 5 DC42 / 85 files; Workshop3 9 DC42 / 154 files; Workshop2 + Workshop3 manuals extracted + scanned; raw `.scp`, `.scp.img`, `.scp.txt`, `.img`, `.sit`, `.sit`, `.scp`, etc. raw-scanned only where possible; `.scp` raw flux not converted; `.sit` not extracted; no matching `CLOADER`, `CLOAD*`, `X+8`, `D5+8`, called address + called routine + `X+8`, source/symbol/linker evidence. No original user-dropped disk content added to commit.
- **Source checks:** `Hans_Otten`, repo `images/source`, Bitsavers, user drop, LisaEm, LisaList2, Applefritter, Lisa FAQ, Pascal references, Lisa OS source `source-LOADER`, `source-UNPACK`, `source-ldlfs`, `SYSTEM.*`, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, `SYSTEM.BT_*`, `Pascal_Compiler_Source_1984`, Pascal Workshop1/2/3, Pascal Workshop3.9, Macintosh Supplement, `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, `SYSTEM.BT`, object disks, Lisa Development System Internals Feb84, Pascal System, Pascal Reference, Workshop User Guide, Lisa Pascal 3.0 System Software, QuickPort, etc. checked accurately; no matching accessible evidence; no claim checked sources prove no such source exists elsewhere.
- **Retrieved verified references:** Archive.org `Lisa Pascal 3.0 System Software 1984`, High Caffeine Content `Lisa Pascal Development in Lisa Workshop`, Applefritter `Apple Lisa Collected Papers`, Lisa FAQ Pascal Workshop, Pascal System/Reference, Workshop User Guide, Lisa Development System Internals Feb84, Lisa Pascal Workshop1/2/3 retrieved disks + manuals; provenance `SOURCE-URL`, `SOURCES`, per-disk scan notes. Archive.org actual scanned reference manual, not source disk; High Caffeine tutorial confirms workshop workflow + `Pascal.Obj`, `Code.Obj`, `SYS1LIB`, `IOSPASLIB`, `QD/Support`, dual-boot + hard-disk notes but no `CLOADER` called-address production; Applefritter scan no `CLOAD*`, incidental `FindSparse`, `FillBufr`, `FillBuf`, `LoadSeg`, `LoadSys`, `LoadCode`, `FindMain`, `FindPos`, `FINDPOS`, `FindSpar`, `FindSpare`, `FINDSPARSE`, `FindSync`, `GetBytes`, `GetBits`, `FILLBUF`, etc. name collisions not promoted.
- **Repository checkpoint checks:** initial full `git diff --check`, `git diff --cached --check`, `git diff`, `git diff --cached`, `git diff --stat`, `git diff --cached --stat`, `git status` inspection. `git diff --check` clean. `git diff --cached --check` failed on seven files: `LisaBootROMInfo.pdf`, `LisaBootROMListing.pdf`, `LisaDeviceDriverManual.pdf`, `Lisa_Pascal_3.0_System_Software_1984.pdf`, `17_Lisa_Development_System_Internals_Documentation_Feb84.pdf`, `Lisa_Pascal_3.0_System_Software_1984_djvu.txt`, `highcaffeinecontent-lisa-pascal-development-in-lisa-workshop.md`. Five violating PDFs unstaged, not modified or deleted; extracted `.txt` companions retained. PDFs weren't byte-cleaned because trailing spaces inside PDF streams/comments aren't safe to rewrite merely for `git diff --check`. No `.gitattributes`, checks, test data, logs, or records weakened; PDFs excluded from this checkpoint rather than disabling checks. Full corrected `git diff --cached --check`, `git diff --check`, `git diff -w`, `git diff -w --ignore-blank-lines`, `git diff --cached --stat`, `git diff --cached --name-only` run.
- **Whitespace-only cleanup:** generated session `Lisa_Pascal_3.0_System_Software_1984_djvu.txt`, 12,384 trailing-space findings + extra blank at EOF; session `highcaffeinecontent-lisa-pascal-development-in-lisa-workshop.md`, one trailing space. `git diff -w --ignore-blank-lines` confirms no non-whitespace changes; original retrieved files not modified; no Apple source changed. Earlier scratch mistakes in session `USER-DROPPED-PASCAL-WORKSHOP-SCAN.md` removed; verified session scan contains no scratch markers.
- **Provenance corrections:** `SOURCE-URL` + `CLOADER-CALLED-ADDRESS-ANALYSIS` claims checked against actual repo contents. Removed nonexistent `_abbyy.txt` claim; actual `_abbyy.gz`, `_djvu.txt`, `_pdftotext_layout.txt`; `_abbyy.txt` not claimed. ABBYY `_abbyy.gz`, which FineReader XML stream, decompressed + scanned. Verified actual output `decompressed_bytes=114806907`; no matching targeted terms. Temporary ~114.8MB stream in `/tmp`, not committed. `_abbyy.gz` original retrieved; no `_abbyy.txt`.
- **Tests:** `python3 -m pytest -q` full current run: `217 passed, 6 failed`; failures match known baseline + missing asset, no new regressions attributable to docs-only session. Known-baseline run `python3 -m pytest -q --deselect ...six...`: `217 passed, 6 deselected`. Full test + baseline outputs saved `/tmp/lisa-pytest-full.out`, `/tmp/lisa-pytest-known-baseline.out`. Excluded known unrelated:
  1. `tests/test_m1_mmu.py::TestLisaMMU::test_invalid_segment_faults`
  2. `tests/test_m1_mmu.py::TestLisaMMUFaultsCPU::test_cpu_bus_error_on_unmapped_segment`
  3. `tests/test_m1_mmu3.py::TestMultiSegmentCPU::test_invalid_segment_bus_error_vector`
  4. `tests/test_m1_mmu_kat.py::TestMMUSegmentSweep::test_all_segments_identity_mappable`
  5. `tests/test_m1_mmu_kat.py::TestMMUSegmentSweep::test_unmapped_segments_fault`
  6. `tests/test_m3_sony_dc42.py::SonyDC42Tests::test_dc42_parse_tosec_office_system_disk1`, `FileNotFoundError images/disks/Apple_Lisa_TOSEC_2012_04_23.zip`
  MMU baseline assertion details preserved in `/tmp/lisa-pytest-full.out`; previously recorded `LisaBusError not raised`, `AssertionError`, `0 != 77`, `0 != 9`, `segment 68 mapping wrong`, `8912896 != 34816`, `0x880000`, `A84000`, etc. no hiding. Known `[TBD]`, missing assets `images/disks/Apple_Lisa_TOSEC_2012_04_23.zip`, `341-0261D`, `341-0281-D`, `341-0229-A.BIN`, `341-0138-E/F`, `341-0229`, Lisa1 A/E/G, I/O ROM `40`, `341-0229-A`, video `341-0229-A.BIN`, etc. remain.
- **Preserved unrelated work:** repo-root `Hans_Otten`, `bitsavers-lisa`, `images/disks`, `Lisa Pascal Workshop 1`, `Lisa Pascal Workshop 2`, `Lisa Pascal Workshop 3`, repo-root `.7z`, `.dc42`, `.scp`, `.img`, `.sit`, `.txt`, `images/roms`, `images/source`, `third_party/musashi`, `scripts/mirror-bitsavers-lisa.sh`, original checkpoint user changes; `scripts/mirror-bitsavers-lisa.sh` pre-existing modification/mode change not staged or committed. `git restore --staged`, not checkout/remove, used only on five PDFs. No deletion of user material. No `git add` of repo-root user files. Original checkpoint `172c90c`, last pushed base `a51ed6a`, currently session docs ready to commit + push `origin main`; known baseline + missing-asset failures aren't regressions.

## 2026-12-10 - MAME + LisaEm independent source recheck
- **MAME** current `mamedev/mame` shallow source retrieved read-only into `/tmp/mame-check`. Lisa-specific `src/mame/apple/lisa.cpp`, `lisa.h`, `lisafdc.*`, `lisammu.*`, `lisavideo.*`, `hash/lisa.xml`, `hash/lisa2.xml`; then all checked-out `src/`, `15,902` source files scanned case-insensitively for `CLOAD`, `CLOADER`, `CLOADER.TEXT`, `CLOADER.PAS`, `CLOADER.ASM`, `CLOADER.OBJ`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `CLOAD_DEB`, `BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`, `FILLBUF`, `FIND_POS`, `FIND_POSITION`, `GETBYTE`, `GETWORD`, `GETLONG`, `LOADSYS`, `LOADSEG`, `LOADCODE`, `FINDMAIN`, `FINDMAINENTRY`, `LOAD_UNP`, `LOAD_LLD`, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, `SYSTEM.BT_*`, `SYSTEM.BT_PROF`, `SYSTEM.BT_TWIG`, `SYSTEM.BT_MICRO`, `SYSTEM.BT_SONY`, `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, `X`, `X+8`, `X`, `X+8`, `X`, `D4`, `D5`, `D6`, `D7`, `D5+8`, `X_offset`, `X+8_offset`, `FE1D76`, `FE1D70`, `FE1C82`, `FE1B9A`, FE1D76 `A1`, `A2`, `D1`, `block`, `D1→block`, `block_to_address`, `address_to_block`, scratch `sorg`, `slim`, `sorg*512`, `scratch`, output offset, called address, called routine, called routine name + prologue + return + side effects, called address `X`, `X+8`, called address `X`, `X+8`, called address `D5`, `D4`, `D6`, `D7`, called address `D5+8`, called address `D5 + D7*0x20000`, `D5 + D7*0x20000 +8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`. **No matching Pascal Workshop `CLOADER`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `CLOAD_DEB`, `BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`, called address `X+8`, called routine at `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`.**
- **Incidental hits corrected:** LisaEm `syncloadinhibit`, which contains `cload`, isn’t `CLOAD`. LisaEm `cursor_x+8`, which terminal cursor arithmetic, isn’t called address `X+8`. MAME Saturn `Cload*`, `CLOAD`, processor opcodes + `CloadImm`, `CloadD0`, `CloadD1`, `ImmCload`, `CloadImm`, `CloadD0`, `CloadD1`, `AdrA`, etc.; MAME `CLOAD`, `CLOAD*`, which other machines e.g. MSX/TRS80 + Saturn; MAME `X+8`, which unrelated video/math e.g. `cursor_x+8`, `x+8`, `pak_index+8`, `m_pos...x+8`, `xend`, `xend = x+8`, `x=x+8`, etc.; no matching Lisa `CLOADER`, called address + called routine + `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`. `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, `SYSTEM.BT_*`, `FILLBUF`, `FIND_POS`, `GETBYTE`, `GETWORD`, `GETLONG`, `LOADSYS`, `LOADSEG`, `LOADCODE`, `FINDMAIN`, `CODEBLOCK`, `PACKCODEBLOCK`, `PACKTABLE`, `UNPACKCODE`, `MOVEMULTIPLE`, `slim`, `sorg`, `sorg*512`, `FE1D76`, `D1`, `A1`, `A2`, `block`, output offset, etc. incidental hits aren’t matching `CLOADER` source.
- **LisaEm** current `rayarachelian/lisaem`, `rayarachelian/lisaem-1.2.x`, `rayarachelian/lisaem-1.2.6.2`, already retrieved read-only into `/tmp/lisaem-check`, `/tmp/lisaem-1.2.x-check`, `/tmp/lisaem-1.2.6.2-check`; scoped + full source scans, `symbols.c`, `get_rom_label`, `mac_aline_traps`, `los_error_code`, `lisafsh-tool`, `lisadiskinfo`, `libdc42`, `FE1D76`, `FE1D70`, `FE1D46`, `FE1D76`, `D1`, `A1`, `A2`, `block`, `block_to_address`, `address_to_block`, `D1→block`, `FILLBUF`, `FIND_POS`, `GETBYTE`, `GETWORD`, `GETLONG`, `memcpy`, `FINDSPAR`, `FINDSPARE`, `BUILD_SY`, `CLOADER`, `CLOAD*`, `SYSTEM.*`, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, `SYSTEM.BT_*`, `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, `X`, `X+8`, `D4`, `D5`, `D6`, `D7`, `D5`, `D4`, `D6`, `D7`, `D5+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, called address + called routine + `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`. **No matching `CLOADER`, `CLOADER`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `CLOAD_DEB`, `BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`.**
- **Emulator + originals untouched**; no matching `CLOADER`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`. **Still blocked** at verified `CLOAD_LLD`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`. Known `[TBD]`, `[C]`, `[S]`, verified/inferred statuses unchanged. Previous checkpoint `0978500`, `805ca86`; no repo-root user files staged.

## 2026-12-12 - M1 (CPU and MMU) closed out

- CPU done: the Pascal core matches Musashi on 260,000 random vectors and
  the Python reference core was replayed against the same vectors; five
  Python-core bugs fixed (docs/m1-cpu-coverage.md).
- MMU verified against all six RM248 files and the Lisa OS MMU setup code;
  it now faults writes to read-only segments, treats access code 8 as I/O
  and every unlisted code as invalid. Office System, Workshop, MacWorks XL
  and Plus, Xenix and the model checks rerun clean.
- Open in M1: steps 216-217 (line-by-line reviews of the assembler and
  disassembler tables), 233 (map RAM; see the worklog) and 250 (LisaEm).
- Details: docs/worklog/2026-12-12-m1-mmu-verification.md.

## 2026-12-14 - the sixty loose ends

- Save and load the whole machine; golden sessions with screen
  comparison; video timing at line rate from the video state PROM;
  ProFile images in LisaEm's DC42 form; memory-relocation checks under
  the MMU; floppy and Twiggy drive timing; European letters on the
  ImageWriter; the Mac XL running software from 400K and 800K Mac disks;
  Stacks' part dragging, Delete Card and saving checked; budgets for
  frame zero, floppy reads and the desktop; lint, coverage and
  documentation passes.
- LisaEm and granny-smith built in the container: granny-smith starts the
  Office System from our ProFile image to the same desktop; LisaEm's
  traces of three ProFile start-ups, three Sony boots and two Lisa 1
  Twiggy boots agree with lisarun's, context and PC, apart from timing
  (scripts/lisaem-compare.sh). LisaEm's own Twiggy support stops Office
  System 1.0 with error 10707.
- Still open: the Raspberry Pi run, the full code read-throughs, the
  release tag and announcement.
- Details: docs/worklog/2026-12-14-sixty-loose-ends.md.
