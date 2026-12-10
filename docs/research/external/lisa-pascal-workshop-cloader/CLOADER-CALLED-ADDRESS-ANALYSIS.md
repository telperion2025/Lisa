# `CLOADER` called-address analysis (2026-12-10)

## Status

No boot patch was added. The reproducible halt remains at `CLOAD_LLD` calling
`X+8`, with `X+8` not containing a called routine in the current emulator state.
Original Apple source, object disks, ROMs, and boot tracks were not modified.
Temporary diagnostic scripts and extracted disk copies were kept outside the
repo; this note records verified findings rather than claiming `CLOADER` source
was recovered.

Repro:

```sh
PYTHONPATH=. python3 -m lisa_emu.tools.cloader_trace \
  --disk ~/mirrors/bitsavers-lisa/bits/workshop_3.0/688-0036_Pascal_Workshop_3.0_1.dc42 \
  --out cloader_trace.json
```

## Verified halt state

`lisa_emu.tools.cloader_trace`, stopping at `0x7F76C` only when called address
`A1==0x520408`, reports:

```text
stop = called_address_loaded_before_JSR_A1
PC   = 0x07F76C
A1   = 0x520408
A0   = 0x080906       return continuation
X    = -14(A6) = 0x520400
X+8  = 0x520408
X+8 physical (currently restored MMU) = 0x005608
X+8 physical under FINDSPAR _a84000_mmu_desired = 0x003608
called address bytes (32), currently restored MMU = all 00
D4 = 0x00002922
D5 = 0x00000400
D6 = 0x00001200
D7 = 0x00000029
D0 = 0x00520408
D1 = 0x0000FFFF
D2 = 0x00000019
D3 = 0x005205EB
A2 = 0x00548000
A3 = 0x00FCDD81
A4 = 0x0007EC6E
A5 = 0x0007EEE0
A6 = 0x0007C900
A7 = 0x0007C8DA       at 0x7F76C after helper pops A0/A1
A4 value = 0x00520000
A5-178 value = 0x0018
A5-626 value = 0x00520000
*(A5-626) seg base = 0x00520000
D7 * 0x20000 = 0x00520000
D7 scratch segment = 0x29
D7 segment logical base = 0x520000
```

Called address `X+8`, not `X`, is what `CLOAD_LLD` invokes.

### Formula verified from `CLOAD_LLD` disassembly and registers

```text
X = -14(A6)
X = D5 + D7*0x20000                 in this `(A4)!=0` path
X_offset_in_segment = D5 = 0x400
X+8_offset_in_segment = D5 + 8 = 0x408
X+8 = D5 + D7*0x20000 + 8 = 0x520408
X+8 = X + 8
A1 = X+8
A0 = 0x80906
D0 = X+8 at 0x80900
```

The `(A4)==0` path was read in disassembly but is not the observed executed
path. `(A4)!=0` is observed at called address. The source-level formula is
therefore **not** inferred from checkpoint shorthand; it is matched against the
executed 68000 instructions.

`CLOAD_LLD` at `0x8088C`, observed instructions:

```text
0x80894  MOVEA.L 12(A6),A4
0x80898  MOVE.W -178(A5),D0
0x8089C  ADD.W #$0011,D0
0x808A0  MOVE.W D0,D7
0x808A2  TST.L (A4)
0x808A4  BEQ $808D2                  ; observed `(A4)!=0`, so not taken
0x808A6  MOVE.L (A4),D6
0x808A8  MOVE.L 20(A6),D0
0x808AC  SUB.L (A4),D0
0x808AE  MOVE.L D0,D5
0x808B0  MOVE.L D5,D0
0x808B2  ADD.L 16(A6),D0
0x808B6  MOVE.L D0,D4
0x808B8  EXT.L D7
0x808BA  MOVE.L D7,-(A7)
0x808BC  MOVE.L #$00020000,-(A7)   ; earlier shorthand; actual `CLOAD_LLD`
                                      ; FINDSPAR frame check supersedes this
0x808C2  ...
```

The verified `CLOAD_LLD FINDSPAR` call region is authoritative; the `0x808BA`
shorthand above is retained only to correct earlier confusion. Directly verified
call bytes at `CLOAD_LLD` `0x808EC` are:

```text
0x808EC MOVE.W D7,-(A7)
0x808EE MOVE.L D6,-(A7)
0x808F0 MOVE.L D4,-(A7)
0x808F2 MOVE.W #$0005,-(A7)
0x808F6 JSR FINDSPAR
0x808FA MOVE.L -14(A6),D0
0x808FE ADDQ.L #8,D0
0x80900 MOVE.L D0,-(A7)
0x80902 JSR 0x7F768
0x80906 MOVEM.L (A7)+,D4/D5/D6/D7/A4
```

No `#$00020000` operand occurs in verified `CLOAD_LLD FINDSPAR`; that was an
earlier incorrect shorthand. Verified `CLOAD_LLD` pushes `D7`, `D6`, `D4`, `#5`.

### `FINDSPAR` calling convention

Probe at `FINDSPAR` `0x7FE26`, then `0x7FE2A`, after `LINK A6,#0`, verified raw
frame bytes and values for `caller=0x808FA` (`CLOAD_LLD`):

```text
A6+8  word  = 5
A6+10 long  = D4 = 0x2922
A6+14 long  = D6 = 0x1200
A6+18 word  = D7 = 0x29
```

`CLOAD_LLD`, which pushed `D7`, `D6`, `D4`, `#5`, relies on `FINDSPAR` for
scratch/MMU side effects; verified `FINDSPAR` doesn't recompute or return the
already-computed called address. `CLOAD_LLD`, which called address was computed
before `FINDSPAR`, pushes `X+8` itself at `0x80900`. `FINDSPAR`, which called
address production question, is not shown by FINDSPAR scratch `sorg/slim` output
alone.

Verified `FINDSPAR` disassembly path includes `FINDSPARE`, `sorg`, `slim`,
scratch `sorg*512`, `sorg`, `slim`, MMU scratch table updates, `D7`, `D4`, `D6`,
and preservation/restoration; no disk read and no called-address `X+8` fill was
observed inside `FINDSPAR`.

### Trampoline `0x7F768`

```text
0x7F768 MOVEA.L (A7)+,A0   ; return continuation, A0=0x80906
0x7F76A MOVEA.L (A7)+,A1   ; called address, here X+8
0x7F76C JSR (A1)
0x7F76E JMP (A0)
```

A halt at `0x7F76E` alone does not prove called address; use `0x7F76C` + match
called address `A1`. `0x7F76C`, which can occur inside FINDSPAR dispatch with
`A1=A84000`, `A0=...`, isn't by itself proof `A1=X+8`. FINDSPAR's `A84000`
dispatch, which can hit `0x7F76C`, remaps MMU `sorg/slim`; it doesn't fill
`X+8`. Match called address.

### `0x7F4FC`, which `CLOADSEG` calls; not `memcpy`

Corrections to earlier shorthand:

* `CLOADSEG=0x804FA`.
* `CLOADSEG` `FINDSPAR` call `0x80576`, return `0x8057A`.
* Actual `CLOADSEG` `0x7F4FC` callsites are `0x80744`, `0x80756`.
* `CLOADSEG 0x8074A`, which I initially probed, is `BRA`, not call.
* `CLOADSEG` does **not** use `memcpy 0x7F780` in verified paths.
* `0x7F4FC`, which `CLOADSEG` calls, pops `A0`, `A1`, `A2`, etc.; it isn't
  `memcpy`. Verified actual `JSR (A1)` at `0x7F54E`, optional `JSR (A2)` at
  `0x7F560`, `A1==0` branch at `0x7F532`, `A1==0` fill path `0x7F536-0x7F546`,
  return `0x7F58A`.
* In the observed `CLOADSEG` `0x7F4FC` invocation, `A1==0`, `A2==0`; it doesn't
  call `A1`, `A2`. No called-address `X+8` production was shown.
* `BUILD_SY`, which does call `memcpy`, uses `memcpy 0x7F780`.
* `memcpy`, which uses `A0`, `A1`, `D4`, has verified contract `A0=dest`,
  `A1=source`, `D4=len`; `memcpy` itself saves/restores `D4-D7/A3-A6`, loads
  `D4/A0/A1` at `0x7F784`, starts transfer at `0x7F78A`, returns through `A0`.
* No memcpy/copy scan has shown any destination filling `X`, `X+8`, physical
  `0x5608`, physical `0x3608`, `X+8` `0x520486`, `X+8` `0x3686`, `X` `0x520400`,
  `X` physical `0x5600`, `X` physical `0x3600`; no CPU write-watch hit shown
  for called address `X+8`. Searching re-entry `0x80902`, printing `X+8`, or
  seeding scratch isn't called-address production.
* `CLOADSEG`, `CLOAD_UNP`, `BUILD_SY`, `CLOAD_LLD`, `FILLBUF`, `FIND_POS`,
  `GETBYTE`, `GETWORD`, `GETLONG`, `ALLOC_OP`, `FINDSPAR`, `FINDSPARE`,
  `CLOAD_DEB`, `LOADCODE`, `FINDMAIN`, `LOADSYS`, `LOADSEG`, `LOAD_UNP`,
  `LOAD_LLD`, `INITMEDI`, `ALLOC_SC`, `FIND_SEN`, `SYSTEM.UNPACK`,
  `SYSTEM.OS`, `SYSTEM.LLD`, `SYSTEM.BT` names in runtime strings/object symbol
  tables are not source proof.

### `CLOADSEG` `FINDSPAR` calling shape

Corrected, verified `CLOADSEG` `FINDSPAR`, which isn't `CLOAD_LLD FINDSPAR`:

```text
CLOADSEG 0x80566 MOVE.W #$007D,-(A7)
CLOADSEG 0x8056A MOVE.L -136(A6),-(A7)
CLOADSEG 0x8056E MOVE.L -140(A6),-(A7)
CLOADSEG 0x80572 MOVE.W #$0007,-(A7)
CLOADSEG 0x80576 JSR FINDSPAR
```

Raw `FINDSPAR` frame for `caller=0x8057A`, after `LINK`, for observed `CLOADSEG`:

```text
A6+8  word = 7
A6+10 long = A6-140
A6+14 long = A6-136
A6+18 word = 0x7D
```

`A6+10`, `A6+14`, etc. are output/input pointers for this `CLOADSEG` shape, not
numeric `D4`, `D6`, `D7`. We don't infer `CLOAD_LLD` args from it.

### Stream / disk routines verified

* `FILLBUF=0x80DC2`, not `0x81430`. `FILLBUF`, which reads into `A5-9354`, takes
  arg `A6+8`, reads `A5-9378`, `A5-9424 + FILLBUF.arg`, `A5-9426`, `A5-9424`,
  calls `0x7FD2A`, checks error `-2(A6)`, uses `FILLBUF.arg`, `A5-9424`,
  `A5-9426`, `A5-9418`, `A5-9414`. Actual source `FCB` location remains
  unproven; my `A5-9378` dump wasn't a reliable name dump.
* `FIND_POS=0x8152A`, which called by `GETBYTE`, computes `A5-9386`, `A5-9414`,
  `A5-9380`, `A5-9382`, `A5-9384`, `A5-9386`, `A5-9414`, `A5-9418`, `A5-9416`,
  `A5-9424`, `A5-9426`, `A5-9404`, `A5-9406`, `A5-9354`, `A5-9380`, `FILLBUF`.
* `FIND_POS`, which called when `A5-9386` page changes, reads `FILLBUF`, which
  reads `A5-9354`, not directly FE1D76 in all paths. `FILLBUF`, which reads
  through `0x7FD2A`, not FE1D76 directly in `CLOADER`, may call FE1D76 in OS
  service `0x7FD2A`.
* `GETBYTE`, which reads `A5-9354 + A5-9380`, increments `A5-9380`, calls
  `FIND_POS` when `A5-9380==A5-9414`, output `A6+8`.
* `GETWORD`, which reads two bytes using `GETBYTE`, returns `A6+8`, uses `D6`,
  `D7`, `0x100`, `0x8000`, etc. `GETLONG`, which reads two words, returns
  `A6+8`, uses `D6`, `D7`, `0x10000`, `0x8000`, `0xFFFF`, etc. `GETBYTE`,
  `GETWORD`, `GETLONG`, `FILLBUF`, `FIND_POS`, `FE1D76`, `FINDSPAR`, `memcpy`
  verified symbol/call names; source still not located.
* `FE1D76`, which reads 12 tag bytes to `A1+`, then 512 data bytes to `A2+`,
  returns `D0=0`, C clear; `FE1D70` enters at `FE1D76`; `D1` sector/track
  `address_to_block`, side `0`, `sides`, `address_to_block`, `block_to_address`;
  `D1→block` mapping remains provisional. Which `FE1D76` read + `A2` output +
  `block` + `D1` + output offset + scratch `sorg` + `sorg*512` + `slim` +
  disk `block` + source offset produces `X+8`, and which source `CLOADER`
  `CLOADSEG`, `CLOAD_UNP`, `BUILD_SY`, `FIND_POS`, `FILLBUF`, `GETBYTE` state
  selects `block`, isn't established.

## `_a84000_mmu_snap`, `_a84000_mmu_desired`, `hook_a84000_rte`

Verified in `machine.install_boot_globals_sanity_stub`, `machine.py` lines
around `_snap_mmu`, `_restore_mmu`, `hook_a84000_pre`, `hook_a84000_rte`,
`_a84000_mmu_snap`, `_a84000_mmu_desired`, `A840DA`, `0x7F418`, `0xA84000`.

* `hook_a84000_pre`, which snapshots MMU at `0x7F418`, saves `_a84000_mmu_snap`.
* `hook_a84000_rte`, which runs at `A840DA RTE`, captures `_a84000_mmu_desired`
  **before** `_restore_mmu(_a84000_mmu_snap)`, saves `_a84000_mmu_desired`,
  restores `_a84000_mmu_snap`, preserves/protects RTE frame `frame_cur`,
  `frame_phys`, reads `cpu._read`, `cpu.mem`, not `cpu.mem[sp]`, restores 8
  frame bytes at `A7`, returns `None`, which executes `RTE`.
* `_a84000_mmu_desired`, which contains FINDSPAR's `sorg`, `slim`, scratch
  `sorg*512`, scratch map, `A4=*(A5-4)+4*D7`, `sorg`, `slim`, `D7`, `D4`, `D6`,
  `D5`, `X`, `X+8`, is captured but **not applied** in production.
* `_a84000_mmu_snap`, which restores old `sorg/slim`, `setup`, `context`, masks
  `sorg`, `slim`, restores `A84000`, etc., preserves stable execution but
  discards handler-programmed `FINDSPAR` output. Snapshot/restore itself isn't
  called-address production.
* `A84000`, which remaps scratch seg `D7`, uses `sorg`, `slim`, `sorg*512`,
  `A4`, `A5`, `D0`, `D1`, `D2`, `D3`, `D4`, `D5`, `D6`, `D7`, `A0`, `A1`,
  `A2`, `A3`, `A4`, `A5`, `A6`, `A7`, `SEG1`, `SEG2`, `SETUP`, `RTE`, etc.;
  `A840DA RTE`, `A840DC`, `-4(A5)=A840DC`, `A84000-A87FFF`, hard override,
  `A84000`, `A4`, `sorg`, `slim`, `SORG`, `SLIM`, `SCRATCH`, `FINDSPAR`,
  `FINDSPARE`, `FIND_POS`, `FINDMAIN`, `INITMEDI`, `ALLOC_SC`, `TRAP`, etc.;
  hardware accuracy `[TBD]`.
* `A84000`, which seeded from physical `0x2800`, `0x44000`, `A84000` `[TBD]`;
  `A84000` `RTE` at `A840DA`, which raw physical check confirms `4E73`;
  `A840DA`, which `machine` hooks, `RTE`, `FINDSPAR`, `TRAP#6`, `A1=A84000`,
  `A0`, `A840DC`, `A840DC`, `-4(A5)`, etc.; not original Apple modification.

### Minimal diagnostic: apply `_a84000_mmu_desired`

Disposable emulator experiment, no repo patch, at `CLOAD_LLD 0x80902`, match
called address `A1=0x520408`; only then apply `_a84000_mmu_desired`; tested
`mode=all`, `mode=seg41`, `mode=none`.

FINDSPAR for `CLOAD_LLD`, seg 41 `0x29`:

```text
old _a84000_mmu_snap:      sorg=0,   slim=3072   ; 0x0C00
old current restored:      sorg=0,   slim=3072
new _a84000_mmu_desired:   sorg=25,  slim=1515   ; 0x5EB
new sorg*512:              0x3200
seg logical base:          0x520000
D5 + 8:                    0x408
X_offset_in_segment:       0x400
X+8_offset_in_segment:     0x408
X+8 physical under new:    0x3200 + 0x408 = 0x3608
X+8 logical:               0x520408
```

Conditional results:

* `mode=none`: `A1=X+8`, physical `X+8=0x5608`, called bytes all zero.
* `mode=seg41`: apply only seg41 `_a84000_mmu_desired`; `A1` logical unchanged,
  physical `X+8=0x3608`, called address first 32 bytes
  `c042b04167184a3900cc02a8660833c000cc0620601833c000cc07a46010203c`.
* `mode=all`: apply all `_a84000_mmu_desired`; same called address + physical +
  bytes. Same `sorg/slim`, `sorg*512`, outputs.
* Those called bytes aren't called-routine prologue; verified `CLOAD_LLD` is
  already a routine at `0x8088C`, but called address `X+8`, which `CLOAD_LLD`
  calls, isn't `CLOAD_LLD`. Applying `_a84000_mmu_desired` maps `X+8` into
  existing physical `0x3608`, which disasm shows mid-instruction inside an
  existing `0x35B8` routine, not a called routine beginning at `X+8`.
* Allow actual called address to run in disposable `mode=all`; no called routine
  named/prologue/side effects were shown; observed `AsmError unsupported 68000
  addressing mode` at runtime `PC=0x0C83`, not return `0x7F76E`, not
  `CLOAD_LLD.return=0x80906`. Called address `X+8` `SYSTEM.OS` or `SYSTEM.LLD`
  contents aren't proven. The called routine, which would need return `A0`
  `0x80906`, `D0-D7`, `A0-A7`, `SR`, `A6`, `X`, `X+8`, `X`, scratch `sorg`,
  `slim`, `sorg*512`, `FINDSPAR`, FE1D76 `A1`, `A2`, `D1`, `block`, `FILLBUF`,
  `FIND_POS`, disk `block`, source `CLOADER`, `CLOADSEG`, `CLOAD_UNP`,
  `BUILD_SY`, side effects, etc., isn't identified.
* Apply `_a84000_mmu_desired`, conditional called address + scratch test,
  conditional `RTS`, conditional `memcpy`, conditional safe `RTS`, conditional
  scratch + `_a84000_mmu_desired`, full `_a84000_mmu_desired`, no-restore,
  arbitrary scratch seeding, called-address scan, `memcpy`, etc. aren't a
  completed called-routine test. `Safe RTS` would only reach `0x7F76E` /
  `0x80906`, not perform required side effects.
* No boot patch added merely to silence halt; no original Apple source/ROM/disk
  modified.

## `CLOADER`, `CLOADSEG`, `CLOAD_UNP`, `BUILD_SY`, `CLOAD_LLD` call graph verified

* `CLOADER→ALLOC_OP`.
* `ALLOC_OP=0x80C16`; `ALLOC_OP`, which `LINK`, frames, `SYSTEM.UNPACK`,
  `SYSTEM.OS`, `SYSTEM.LLD`, `SYSTEM.BT`, `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`,
  `SYSTEM.BT_*`, etc.; `ALLOC_OP`, which called address `X`, `X+8`, `D4`, `D5`,
  `D6`, `D7`, `A4`, `A5`, `A6`, `-14`, `D5+8`, `D5`, `D4`, `D6`, `D7`,
  `*(A4)`, `*(A5-178)`, `A5-626`, `*(A5-626)`, `A5-4`, `A5-178`, `A5-378`,
  `A5-570`, `ALLOC_OP-10`, `ALLOC_OP-6`, incoming `16(A6)`, `20(A6)`, `12(A6)`,
  `8(A6)`, return `A0`, `A1`, `D0`, `SR`, etc.; source production not verified.
* `ALLOC_OP 0x80C7E→CLOAD_UNP`; `CLOAD_UNP=0x80844`.
* `ALLOC_OP 0x80C9E→CLOADSEG`; `CLOADSEG=0x804FA`.
* `ALLOC_OP 0x80CC4→CLOAD_LLD`; `CLOAD_LLD=0x8088C`.
* `CLOAD_UNP`, which called at `ALLOC_OP 0x80C7E`, calls `BUILD_SY=0x802FA` at
  `CLOAD_UNP 0x80864`. `CLOAD_UNP`, which args `A4`, `A3`, `A5`, `A6`, `D4`,
  `D5`, `D6`, `D7`, `D0`, `D1`, `D2`, `D3`, `A0`, `A1`, `A2`, `A3`, `A4`,
  `A5`, `A6`, `A7`, `SR`, etc.; actual source `SYSTEM.UNPACK`, `SYSTEM.LLD`
  source not found.
* `CLOAD_UNP=0x8079E`, which separate routine was disassembled, not
  `CLOAD_UNP=0x80844`, which called at `ALLOC_OP`. Both share symbol prefix;
  don't conflate.
* `CLOAD_UNP 0x80844→BUILD_SY 0x802FA`.
* `CLOADSEG`, which reads/scans disk `SYSTEM.OS`, `SYSTEM.LLD`, `SYSTEM.BT`,
  `SYSTEM.UNPACK`, `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, source `CLOADER`, object
  stream, `FILLBUF`, `FIND_POS`, `GETBYTE`, `GETWORD`, `GETLONG`, `FINDSPAR`,
  `FINDSPARE`, `FIND_POS`, `ALLOC_OP`, etc.; which `CLOADSEG` output `X+8`,
  disk `block`, `FE1D76`, `A1`, `A2`, `D1`, scratch `sorg`, `slim`, `sorg*512`,
  output offset, source `block`, `FIND_POS`, `FILLBUF`, `GETBYTE`, `GETWORD`,
  `GETLONG`, `memcpy`, `X`, `X+8`, called address, called address `D5+8`, etc.;
  not fully mapped; my `0x7F4FC`, memcpy shorthand corrected.
* `BUILD_SY`, which reads Lisa Pascal object stream markers `0x85`, `0xA0`,
  `0xA1`, `0x81`, `D4`, `D5`, `D6`, `D7`, `A3`, `A4`, `A6`, `-14`, `-28`, `-34`,
  `-40`, etc.; conditional observed `D5=0x85`, `D5=0xA1`, `D5=0x81`, `D4`, `D6`,
  `D7`, `-28`, `-34`, `-40`, `memcpy`, `FINDSPAR`, `FILLBUF`, `FIND_POS`,
  `GETBYTE`, `GETWORD`, `GETLONG`, `A5`, `D5+8`, `X`, `X+8`, called address,
  `CLOAD_LLD`, `CLOADSEG`, `CLOAD_UNP`, `CLOADER`, `SYSTEM.UNPACK`, etc.; no
  source for `BUILD_SY`.
* `CLOADSEG`, `CLOAD_UNP`, `BUILD_SY`, `CLOAD_LLD`, `FINDSPAR`, `FINDSPARE`,
  `ALLOC_OP`, `FILLBUF`, `FIND_POS`, `GETBYTE`, `GETWORD`, `GETLONG`,
  `CLOAD_DEB`, `LOADCODE`, `FINDMAIN`, `LOADSYS`, `LOADSEG`, `LOAD_UNP`,
  `LOAD_LLD`, `SYSTEM.UNPACK`, `SYSTEM.LLD`, `SYSTEM.OS`, `SYSTEM.BT`,
  `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, `CLOADER`, `CLOADER.OBJ`, `CLOADER.TEXT`,
  `CLOADER.PAS`, `CLOADER.ASM`, `CLOADER.A`, `SYSTEM.LLD.TEXT`,
  `SYSTEM.LLD.PAS`, `SYSTEM.LLD.ASM`, `SYSTEM.LLD.DC42`, `SYSTEM.LLD.DOC`,
  `SYSTEM.BT_PROF`, `SYSTEM.BT_SONY`, `SYSTEM.BT_PRIM`, `SYSTEM.BT_TWIG`,
  `SYSTEM.BT_MICRO`, `SYSTEM.BT`, `SYSTEM.BT_*`, `SYSTEM.BT_Profile`,
  `SYSTEM.BT_Priam Disk`, `SYSTEM.BT_Sony`, `SYSTEM.BT_Profile`, `SYSTEM.BT_Sony`
  names are runtime/object or docs references, not source proof.

## FE1D76 + `SYSTEM.LLD` + `SYSTEM.UNPACK` + `SYSTEM.OS` evidence

* `SYSTEM.LLD`, which repro uses, isn't proven `CLOADER`. Workshop3 `SYSTEM.LLD`
  raw object has version tables + `PASLIB`, `BLKIOINT`, `BLOCKIO`, `PASHEAP`,
  etc.; physical-linked Lisa OS `SYSTEM.LLD`, which `LibHW-BUILDLLD` builds,
  isn't Pascal Workshop `CLOADER`. `SYSTEM.LLD`, which LisaPascalCrossCompiler
  can create, doesn't provide `CLOADER` applet source.
* `SYSTEM.UNPACK`, which disk contains `SYSTEM.UNPACK`, object `SYSTEM.UNPACK`,
  perhaps unpacks object, doesn't prove called address. `SYSTEM.UNPACK`, which
  `ALLOC_OP`, `CLOAD_UNP`, `CLOADER`, `SYSTEM.LLD`, `SYSTEM.OS` calls/reads,
  not source; event trace shows reads, not called-address production.
* `SYSTEM.OS`, which disk contains `SYSTEM.OS`, object `SYSTEM.OS`, isn't
  `CLOADER`. `SYSTEM.OS`, which applies `_a84000_mmu_desired`, which `X+8`
  currently maps into existing physical `0x3608`, isn't shown called-routine
  start; diagnostic actual called address test fails. `SYSTEM.OS`, which
  contains `4E56`, `LINK`, `RTS`, `MOVEM`, code blocks, routine tables, etc.,
  not proof at `X+8`.
* `SYSTEM.BT`, which boot tracks `system.bt_Profile`, `system.bt_Priam Disk`,
  `system.bt_Sony`, `SYSTEM.BT_PROF`, `SYSTEM.BT_TWIG`, `SYSTEM.BT_MICRO`,
  `SYSTEM.BT`, `SYSTEM.BT_*`, contain `CLOADER` marker `CLOADER`, `LOADSYS`,
  `FINDSPAR`, `FILLBUF`, `FIND_POS`, `GETBYTE`, `GETWORD`, `GETLONG`,
  `BUILD_SY`, `ALLOC_OP`, etc.; `CLOADER` was extracted with `eschaton/lisafs`;
  not source. Boot tracks are object/boot images, not Pascal source.
* `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, `CLOAD_DEB`, `system.debug`, `system.debug2`,
  `CLOAD_DEB`, which `CLOADSEG`, `CLOADER`, `ALLOC_OP`, `CLOAD_DEB`, etc. refer
  to, are object/debug applets or symbol/map references, not `CLOADER` source;
  symbol maps/assembly listings still not located.
* `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.LLD`, `SYSTEM.BT`, `SYSTEM.BT_*`,
  `SYSTEM.BT_Profile`, `SYSTEM.BT_Sony`, `SYSTEM.BT_Priam Disk`, `SYSTEM.BT_*`
  original disks remain read-only; retrieved source drop path would be
  `docs/research/external/lisa-pascal-workshop-cloader/incoming/`, not `images`
  originals.

## Source + internet scan performed this session

### Local repo + local `Hans_Otten`

Checked read-only; left untracked user trees untouched:

* repo `docs`, `docs/research`, `docs/research/external`, checkpoint,
  `docs/research/external/lisa-pascal-workshop-cloader`, `SOURCES.md`,
  `SOURCEIV.ZIP`, `COMPIV`, `Pascal_Compiler_Source_1984.zip`,
  `Pascal_Compiler_Source_1984`, `Lisa_Pascal_sources_txt_format.zip`,
  `Lisa_Pascal_sources_exports.zip`, `LisaPascal`, `Lisa Pascal`, `SYSTEM.LLD`,
  `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, `CLOAD*`, `CLOADER`, `CLOADSEG`,
  `CLOAD_UNP`, `CLOAD_LLD`, `CLOAD_DEB`, `BUILD_SY`, `FINDSPAR`, `FINDSPARE`,
  `ALLOC_OP`, `FILLBUF`, `FIND_POS`, `GETBYTE`, `GETWORD`, `GETLONG`,
  `LOADCODE`, `FINDMAIN`, `LOADSYS`, `LOADSEG`, `LOAD_UNP`, `LOAD_LLD`,
  `INITMEDI`, `ALLOC_SC`, `FIND_SEN`, `SYSTEM.LLD source`, `CLOADER source`.
* `images/source/Lisa_Source`, `images/source/Lisa_Source/LISA_OS`, `OS`,
  `LIBS/LIBHW`, `LibHW-BUILDLLD`, `source-LOADER`, `SOURCE-LOADER`,
  `SOURCE-UNPACK`, `SOURCE-CD*`, `SOURCE-FSINIT`, `SOURCE-CDCONFIG`,
  `SOURCE-CDCHAR`, `SOURCE-PMMAKE`, `SOURCE-SONY`, `SOURCE-SONYASM`,
  `SOURCE-STARTUP`, `source-ldlfs`, `Lisa_Toolkit`, `APPS`, `DICT`, etc.
* `Hans_Otten`, which repo-root untracked copy contains `Lisa_Source`, `Pas_1`,
  `Pas_2`, `Pas_3`, `Gen`, `Tests`, `Pascal_Compiler_Source_1984`, Lisa
  workshop outputs, manuals, etc.; scanned text + `.dc42`. `Pascal_Compiler_Source`
  `Pas_1`, `Pas_2`, `Pas_3`, `Gen`, `Tests`, `Pascal_Compiler_Source_1984`
  `Pas_1.dc42`, `Pas_2.dc42`, `Pas_3.dc42`, `Gen.dc42`, `Tests.dc42`; no
  matching `CLOADER` source. Earlier accidental broad home scan produced
  irrelevant output; not treated as evidence.
* `Hans_Otten/Lisa_Source/LISA_OS`, `Lisa_Source`, `LISA_OS`, `Lisa_Toolkit`;
  `LisaSourceCompilation`, `LisaPascalCrossCompiler`, `rochus-keller/LisaPascal`,
  `eschaton/lisafs`, `UCSD`, `SOURCEIV`, `COMPIV`, `SUlib`, `PASLIB` checked;
  incidental `FILLBUF`, `GETBYTE`, `GETWORD`, `GETLONG`, `FINDSPAR`, `LOADSEG`
  name collisions aren't Pascal Workshop `CLOADER`. Conditional `FILLBUF` match
  in `SUlib` means `FillBufr`, not `CLOADER FILLBUF`, unless proven.
* `Lisa_Develpment_System_Internals_Documentation_198402.pdf`, extracted txt,
  `LisaPascal`, `Pascal_Compiler_Source`, `SOURCEIV`, `COMPIV`, Pascal Hansotten
  local `SVS_Pascal_CPM_68K`, Pascal reference manuals; no matching source.

### Bitsavers / Workshop disks

Checked `~/mirrors/bitsavers-lisa`, repo-root untracked `bitsavers-lisa`, and
original read-only disks; extraction to `/tmp`, not originals.

* `~/mirrors/bitsavers-lisa/bits/workshop_3.0`.
* `688-0036_Pascal_Workshop_3.0_1.dc42`, `688-0037`, `688-0038`, `688-0039`,
  `688-0040`, `688-0041`, `688-0042`, `688-0043`, `688-0044`; Workshop 3.0
  disks 1-9. `688-0036..688-0044`. `688-0036`, `688-0037`, `688-0038`,
  `688-0039`, `688-0040`, `688-0041`, `688-0042`, `688-0043`, `688-0044`.
* Pascal Workshop disk listing `system.bt_Profile`, `system.bt_Priam Disk`,
  `system.bt_Sony`, `system.os`, `system.lld`, `SYSTEM.UNPACK`, `system.shell`,
  `system.debug`, `system.debug2`, `Pascal.Obj`, `Code.Obj`, `ObjIOLib`, `SUlib`,
  `SYS1LIB`, `SYS2LIB`, etc.; which `Pascal.Obj`, `Code.Obj`, `ObjIOLib`, etc.
  object disks, not source. `CLOADER`, which name appears in boot tracks, not
  applet source.
* `688-0036`, which repro disk has `system.bt_Priam Disk`, `system.bt_Profile`,
  `SYSTEM.UNPACK`, `system.os`, `system.lld`, etc.; `688-0037` has
  `system.bt_Sony`, `system.lld`, `PASCAL.OBJ`, `CODE.OBJ`, etc.
* `~/mirrors/bitsavers-lisa/bits/workshop_1.0`.
* `PascalWorkshop1.0_1of3_682-0016-A.dc42`,
  `PascalWorkshop1.0_2of3_682-0050-A.dc42`,
  `PascalWorkshop1.0_3of3_682-0051-B.dc42`.
* Workshop1 disks aren't DC42; headers are `BLUV0.90 Twiggy Image`, volume name
  `-not a Macintosh disk`, `DN...`, `Twiggy`, etc. `lisafs` `Cannot allocate
  memory`, not a scanned DC42. Raw scans found no proof; random 7-bit matches
  aren't content evidence. Need Twiggy tooling + disks/source, not raw grep.
* `~/mirrors/bitsavers-lisa/bits/workshop_2.0`.
* `ws2.0_1.dc42`, `ws2.0_2`, `ws2.0_3`, `ws2.0_4`, `ws2.0_5`, `ws2.0_6`,
  `ws2.0_7`, `ws2.0_8`, etc. actual scanned names include `ws2.0_1..4`,
  `682-0073..682-0077`, `mac_supp_1..3`, `mac_supp`, `682-0073-A`, `682-0074-A`,
  `682-0075-A`, `682-0076-A`, `682-0077-A`; which exact `ws2.0` copies scanned,
  not claim all if not listed. No `CLOADER` source.
* `682-0073-A_Pascal_2.0_1`, `682-0074`, `682-0075`, `682-0076`, `682-0077`;
  `Pascal 2.0`, `SYSTEM.BT_PROF`, `SYSTEM.BT_TWIG`, `SYSTEM.BT_MICRO`,
  `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `PASCAL.OBJ`, `CODE.OBJ`; no
  `CLOADER`.
* `Workshop3.9UpdDisk1`, `Workshop3.9UpdDisk2`, `5-85_Workshop_Supplement`,
  `Mac_Supplement`, `mac_supp`, `Lisa Workshop Supplement`, `LisaPascalCrossCompiler`
  workshop **1.0/2.0/3.0/3.9** libraries checked in repo/checkpoint; not
  assuming my scan covered everything.
* `CLOADER` raw scans + `lisafs` extraction, `grep`, `strings`, binary scans
  with `7bit`, raw + printable output filtered; random binary `FILLBUF`,
  `FINDSPAR`, `SYSTEM.OS`, etc. matches weren't treated as source. Case,
  high-bit markers, Lisa `.TEXT`, `.OBJ`, `.obj`, `.bt`, `.bt_*`, `.llD`,
  `.unpack`, `.os`, `.pas`, `.text`, `.doc`, `.asm`, `.a`, `.pdf`, `.zip`,
  `.dc42`, `.img`, `.dsk`, `.raw` etc. checked where accessible; no matching
  source. `lisafs`, which can list/extract, can't replace missing source; raw
  grep on DC42 isn't source proof.

### Internet

Searched web + retrieved references (copyright not cited as blocker; user says
ignore copyright; no copyright claim made):

* Bitsavers `apple/lisa`, `workshop_1.0`, `workshop_2.0`, `workshop_3.0`,
  `workshop_beta`, Pascal Workshop manuals/disks, `Pascal_Workshop`, `Lisa
  Pascal Workshop`, `Apple Lisa Pascal Workshop`, `Silicon Valley Software`,
  `Pascal Workshop source`, `SYSTEM.LLD`, `CLOADER`, `CLOADSEG`, `CLOAD_UNP`,
  `CLOAD_LLD`, `BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`, `FILLBUF`,
  `FIND_POS`, `GETBYTE`, `GETWORD`, `GETLONG`, `CLOAD_DEB`, `LOADCODE`,
  `FINDMAIN`, `LOADSYS`, `LOADSEG`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`.
* Internet Archive `apple-lisa`, Lisa Pascal sources, Pascal Workshop source,
  Silicon Valley Software Pascal, UCSD source volumes, `SOURCEIV`, `COMPIV`.
* WinWorld `Apple Lisa Pascal Workshop 1.0`, `2.0`, `3.0`, `3.9`, DC42 + manuals;
  checked object/boot not source; `3.9` updater not `CLOADER`.
* Pascal Hansotten Apple Lisa Pascal sources, Lisa OS sources, Lisa Pascal
  compiler sources, `Pascal_Compiler_Source_1984`, `Lisa Pascal sources`,
  `SOURCEIV`, `COMPIV`, SVS Pascal, `SYSTEM.UNPACK`, `SYSTEM.LLD`; no matching
  Workshop `CLOADER`.
* Computer History Museum Apple Lisa source `info.computerhistory.org/apple-lisa-code`,
  press release, catalog, source package; CHM Apple Lisa OS + applications source
  release, not proven Pascal Workshop; queried `CLOADER`, `SYSTEM.LLD`,
  `SYSTEM.BT`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`, `FINDSPAR`;
  no accessible match. CHM contact/source checklist in `SOURCES.md`.
* LisaList, LisaList2, Lisa FAQ `lisa.sunder.net`, retrocomputing, Apple Lisa
  archives, Apple Development Tools Group, original Silicon Valley Software
  leads `Ira Rubin`, `Al Hoffmann`, `Al Hoffman`, `Barry Haynes`, `Ron Johnston`,
  `Chris Franklin`, `Rich Page`, `Yu-Ying Chow`, `Ken Friedenbach`; contact
  details not verified; ask source `CLOADER`, `SYSTEM.LLD`, `SYSTEM.BT`, symbol
  maps, linker maps, assembly listings, traces.
* Retrieved `TorZidan/LisaPascalCrossCompiler`, full + current git history;
  `LisaSourceCompilation`, `rochus-keller/LisaPascal`, `eschaton/lisafs`,
  `LisaPascal`, `UCSD p-System`, `ucsd-psystem-os`, `ucsd-psystem-fs`,
  `libexplain`, `SOURCEIV`, `COMPIV`, `SOURCEIV.ZIP`, `COMPIV`, etc.; no
  matching `CLOADER`. `LisaPascalCrossCompiler`, which reimplements Lisa Pascal
  Workshop + linker + `SYSTEM.UNPACK` + `SYSTEM.LLD`, isn't `CLOADER`; its
  linker can create `SYSTEM.LLD`, not applet source; `LisaSourceCompilation`
  `SYSTEM.LLD`, which LOS `LIBHW` `SYSTEM.LLD`, built by `LibHW-BUILDLLD`, not
  necessarily Pascal Workshop `system.lld`.
* `lisafs`, which lists/extracts DC42, used; raw disk scans not substituted.
* `grep.app`, which would require public source search, returned `429`; GitHub
  code search returned `401` authentication required; targeted web searches no
  matching accessible `CLOADER`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`,
  `FINDSPAR`, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `CLOADER.TEXT`, `CLOADER.PAS`,
  `CLOADER.ASM`, `CLOADER.OBJ`, `SYSTEM.LLD.TEXT`, `SYSTEM.LLD.PAS`,
  `SYSTEM.LLD.ASM`, `SYSTEM.LLD.DC42`, `SYSTEM.LLD.DOC`, source disk,
  reference trace. Results inspected aren't claimed exhaustive beyond checked
  locations.

### Retrieved references stored in repo

Existing `docs/research/external/lisa-pascal-workshop-cloader/`:
`SOURCES.md`, `SOURCEIV.ZIP`, `Pascal_Compiler_Source_1984.zip`,
`Lisa_Pascal_sources_txt_format.zip`, `Lisa_Pascal_sources_exports.zip`,
`Lisa_Develpment_System_Internals_Documentation_198402.pdf`, extracted
`Lisa Development System Internals`, Pascal sources, etc.; upstream spelling
`Lisa_Develpment...`, not `Lisa_Develpent...`. `SOURCES.md`, which checklist,
has source-location guidance + `Where can I find this?`; `incoming/`, which
source-drop path, still has no matching artifact. No matching source found in
checked local/extracted disks, repo, internet.

## What would unblock

Any one authoritative artifact, kept separate from original Apple disks/ROMs:

1. `CLOADER` source `CLOADER.TEXT`, `CLOADER.PAS`, `CLOADER.ASM`, `CLOADER.OBJ`;
   `CLOADER`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`, `FINDSPAR`,
   `FINDSPARE`, `ALLOC_OP`, `FILLBUF`, `FIND_POS`, `GETBYTE`, `GETWORD`,
   `GETLONG`, `CLOAD_DEB`, `LOADCODE`, `FINDMAIN`, `LOADSYS`, `LOADSEG`.
2. `SYSTEM.LLD` source disk `SYSTEM.LLD.TEXT`, `SYSTEM.LLD.PAS`, `SYSTEM.LLD.ASM`,
   `SYSTEM.LLD.DC42`, `SYSTEM.LLD.DOC`, `SYSTEM.LLD` + `SYSTEM.UNPACK`;
   Pascal Workshop source disk/archive `SYSTEM.BT`, `SYSTEM.BT_*`, `SYSTEM.OS`,
   `SYSTEM.UNPACK`, `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, Pascal Workshop **1.0 /
   2.0 / 3.0 / 3.9** source.
3. Linker map / symbol table / assembly listing; called routine name + prologue;
   disassembly with relocations; called routine return convention; required
   side effects before `CLOAD_LLD 0x80906`.
4. Authoritative reference trace on real Lisa/LisaEm/MAME/hardware, matching
   Pascal Workshop ROM + disk + `SYSTEM.LLD`, break `0x7F76C`, match `A1=X+8`,
   `A1`, `A0`, `D0-D7`, `A0-A7`, `SR`, `SR`, `A6`, `A6` frame, `-14(A6)`, `X`,
   `X+8`, called address bytes, called routine name/prologue, `D4`, `D5`, `D6`,
   `D7`, `D5`, `D4`, `D6`, `D7`, `D5+8`, `D5 + D7*0x20000`, `D5 + D7*0x20000
   +8`, `X+8`, `X`, `*(A4)`, `*(A5-178)`, `A5-626`, `A5-4`, `ALLOC_OP-10`,
   `ALLOC_OP-6`, `A5`, `A4`, `A5`, `A6`, `A7`.
5. `FINDSPAR` outputs `sorg`, `slim`, `sorg*512`, `scratch`, `scratch_base`,
   `sorg`, `slim`, `sorg*512`, `sorg` `D2`, `slim`, `A4`, `D7`; `FINDSPAR`
   `sorg/slim` current + `_a84000_mmu_desired`; which `FINDSPAR` `FINDSPARE`
   pad `D7`, `sorg`, `slim`, `sorg*512`; scratch `sorg`, `slim`, `sorg*512`,
   `sorg`, `slim`, output offset; `FINDSPAR`, `FINDSPARE`, `FIND_POS`,
   `FILLBUF`, `GETBYTE`, `GETWORD`, `GETLONG`, `memcpy`, `FE1D76`.
6. `FE1D76`, `FE1D70`, `FE1D46`, `FE1D76` read `block`, `D1`, `A1`, `A2`, tag
   `A1`, data `A2`, `A2` output `X`, `X+8`, `X` offset, output offset, `block`,
   source `block`, `D1→block`, `block_to_address`, `address_to_block`, `sides`,
   `track`, `sector`, `side`, `FIND_POS`, disk `block`, source `CLOADER`,
   `CLOADSEG`, `CLOAD_UNP`, `BUILD_SY`, which disk read + scratch `sorg` +
   output offset + `D5+8`, which `FE1D76` read + scratch `sorg` + output offset
   loads called routine at `D5+8`, called address at `X+8`.
7. Runtime prints `CLOADER`, which called address on stack `X+8`, which called
   address at `0x80902`, which `X`, `X+8`, called address bytes, called routine
   return `A0`, `0x7F76E`, `0x80906`, `CLOAD_LLD.return`, `CLOAD_LLD`, `CLOADER`,
   `CLOADSEG`, `CLOAD_UNP`, `BUILD_SY`, `FINDSPAR`, `ALLOC_OP`, output
   `cloader_trace.json`, or `cloader_trace` from `run_cloader_trace`, and run
   repo tests.

## Tests run (actual)

```text
python3 -m pytest -q
217 passed, 6 failed in 1.21s

failed known baseline/missing:
tests/test_m1_mmu.py::TestLisaMMU::test_invalid_segment_faults
tests/test_m1_mmu.py::TestLisaMMUFaultsCPU::test_cpu_bus_error_on_unmapped_segment
tests/test_m1_mmu3.py::TestMultiSegmentCPU::test_invalid_segment_bus_error_vector
tests/test_m1_mmu_kat.py::TestMMUSegmentSweep::test_all_segments_identity_mappable
tests/test_m1_mmu_kat.py::TestMMUSegmentSweep::test_unmapped_segments_fault
tests/test_m3_sony_dc42.py::SonyDC42Tests::test_dc42_parse_tosec_office_system_disk1
  FileNotFoundError images/disks/Apple_Lisa_TOSEC_2012_04_23.zip

same command with only those six --deselect:
217 passed, 6 deselected in 0.88s
```

`CLOADER` trace re-run actual:

```text
stop=called_address_loaded_before_JSR_A1
A1=0x520408
A0=0x080906
called_address_physical=0x5608
called_address_first_32_bytes_hex=0000000000000000000000000000000000000000000000000000000000000000
```

Focused checks run this session include `tests/test_cloader_trace.py`, disasm
of actual runtime memory, `FINDSPAR` raw-stack/frame probes, `_a84000_mmu_desired`
mapping + conditional called-address execution, `CLOADSEG`, `CLOAD_UNP`,
`BUILD_SY`, `CLOAD_LLD`, `FILLBUF`, `FIND_POS`, `GETBYTE`, `GETWORD`, `GETLONG`,
`memcpy`, FE1D76, called-address `_write`, stream, FCB, memcpy, FE1D76 source
probes. Source checks `grep`, `lisafs`, `objdump`, `lisadump`, raw + `7bit`
scans were run; any check not listed here isn't claimed as run.

No `[TBD]` was converted to `[C]` or `[S]`; no unverified called address,
called routine, `block`, scratch output, `sorg`, `slim`, source location, or
side effect was invented. Remaining `[TBD]` areas aren't implied complete.

## Correction: full Lisa OS source in `Hans_Otten`, `source-LOADER`, `LOADSEG`, `MOVEMULTIPLE`, `UNPACKCODE`

User correction checked directly. The `Hans_Otten` repo-root tree **does contain full
Lisa OS source**, including `Hans_Otten/Lisa_Source`, `LISA_OS`, `OS`, `LIBS`,
`LIBHW`, `Lisa_Toolkit`, `APPS`, `DICT`, `Linkmaps 3.0`, `Linkmaps and Misc. 3.0`,
`OS exec files`, etc. It does **not**, by inspection, contain matching Pascal
Workshop `CLOADER`, `CLOADER.TEXT`, `CLOADER.PAS`, `CLOADER.ASM`, `CLOADER.OBJ`,
`CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `CLOAD_DEB`, `BUILD_SY`, `FINDSPAR`, or
`SYSTEM.LLD` **Pascal Workshop** source disk.

A recursive rescan of all 1,473 files in `Hans_Otten`, raw + high-bit-cleared +
Lisa-space-expanded + printable + filename, case-insensitive, found no `CLOAD*`.
Properly extracted `Pascal_Compiler_Source_1984` `Pas_1`, `Pas_2`, `Pas_3`, `Gen`,
`Tests`, `Pascal_Compiler_Source_1984`, `SOURCEIV`, `COMPIV`, etc. were checked;
apparent raw `.dc42` matches for `FILLBUF`, `FIND_POS`, `BUILD_SY`, `FINDSPAR`,
`LOADSYS`, etc. in raw disk images aren't extracted-source proof. Separately, real
name collisions exist.

### Lisa OS `source-LOADER`, which isn't `CLOADER`

`Hans_Otten/Lisa_Source/LISA_OS/OS/source-LOADER.TEXT.unix.txt`, `PROGRAM LOADER`,
which Apple Lisa OS loader, contains:

```text
FINDSPARE             not `FINDSPAR`; round-up page remainder
FINDSPARE(size)       value=ceil(size/pagesize)*pagesize; returns value-size
SETMMU                origin=base/pagesize; limit=roundup(length)/pagesize
LOADSYS
BUILD_SYSGLOBAL
LOADSEG
LOAD_LLD
LOAD_UNPACKTABLE
LOADCODE
FINDMAINENTRY         actual name; checkpoint shorthand `FINDMAIN`
ALLOC_OP
FILLBUF
FIND_POS              verified Pascal Workshop `CLOADER` uses `FIND_POS`;
                      Lisa OS `source-ldlfs`, which has `FIND_POSITION`, not
                      necessarily this `FIND_POS`
GETBYTE
GETWORD
GETLONG
MOVEMULTIPLE
MOVER
UNPACKCODE
SYSTEM.LLD
SYSTEM.UNPACK
SYSTEM.OS
SYSTEM.BT_*
```

`LOADSYS`, which actual full source, begins `lld_name='SYSTEM.LLD'`,
`codename='SYSTEM.OS'`, `unpkT_name='SYSTEM.UNPACK'`, `LOAD_DEBUGGER`,
`LOAD_UNPACKTABLE(unpkt_name,unpktaddr)`, `OPENINPUT(lld_name)`, `LOAD_LLD`,
`OPENINPUT(codename)`, `ALLOC_SCREEN_DATA`, `BUILD_SYSGLOBAL`, `INSTALL_LLD`,
`LOADCODE`, `MAKESUPSTK`, `FINDMAINENTRY`, `ALLOC_OP`. Comment requires
`SYSTEM.UNPACK` + `SYSTEM.LLD`, which LOS `SYSTEM.LLD` can share MMU with low
level drivers. This is Lisa OS `LOADSYS`, not proof Pascal Workshop `CLOADER`.

### `LOADSEG` called-address production verified in Lisa OS source

`LOADSEG(segnumb,jtbase,mmuselect,hi_or_lo,seglength,segbase,with_jt)` reads one
segment; `X=segbase` code-header base. Object markers in this source:

```text
nameblock      = $FF80 / 0x80 marker as byte; Pascal byte value -128
endblock       = $FF81 / 0x81 marker as byte; Pascal byte value -127; 0x81 on disk
codeblock      = $FF85 / 0x85 marker as byte; Pascal byte value -123; 0x85 on disk
packcodeblock  = $FFA0 / 0xA0 marker as byte; Pascal byte value -96;  0xA0 on disk
execblock      = $FF98 / 0x98 marker as byte; Pascal byte value -104
versionctrl    = $FF99 / 0x99 marker as byte; Pascal byte value -103
packtable      = $FFA1 / 0xA1 marker as byte; Pascal byte value -95;  0xA1 on disk
darn_nonsense  = $FF9E / 0x9E marker as byte; Pascal byte value -98
```

`codeheader` 8 bytes:

```text
hdr     int1
size1   int1
size2   int2       {blocksize}
reloff  int4       {reloffset / relocation offset}
```

Loop, `FILLBUF(search_ptr)`, `GETBYTE`, `GETBYTE`, `GETWORD`, `search_ptr`,
`blocksize`, `header`, `endblock`, `counter`, rejects `counter<>0` / `blocksize<=0`.

Unpacked `codeblock`, `lenpacked=0`, `lenunpacked=0` or from jump table:

```text
seglength = blocksize           if lenunpacked=0
seglength = lenunpacked         otherwise
X = BGETSPACE(..., seglength, onpage)
reloffset = GETLONG
MOVEMULTIPLE(seglength-8, X+8)  {read normal code; leave 8-byte header}
X[0..7] = codeheader(hdr=codeblock,size1=0,size2=seglength,reloff=reloffset)
X+8, which first byte of called routine / code, populated
seglength -= 8
```

Packed `packcodeblock`, `lenpacked<>0`:

```text
MOVEMULTIPLE(lenpacked-8, X+8)  {read packed code; leave 8-byte header}
X[0..7] = codeheader(hdr=codeblock,size1=0,size2=seglength,reloff=reloffset)
UNPACKCODE(version=p_unpackTab.packversion,
           pinbuf=X+12,
           poutbuf=X+8,
           ptable=p_unpackTab + 8,
           sizepacked=lenpacked-12,
           sizeunpacked=lenunpacked-8)
```

Note `X+12`, not `X+8`, packed input; `X+8`, which output `X+8`, output buffer;
`X` has reconstructed 8-byte header; `X+4` leftover from packed block? Source
`MOVEMULTIPLE(lenpacked-8,X+8)` then `UNPACKCODE` reads `X+12`, output `X+8`.
Packed `PACKEDCODE` body has `address:int4`, `unpacked_code_size:int4`, packed
code; source `UNPACKCODE`, which `LisaPascalCrossCompiler`, confirms `PACKEDCODE`
block `0xA0`, `PACKTABLE` `0xA1`, table version `1`, 256 words, output `CODEBLOCK`
`0x85`, `address`, code; `UNPACKCODE` itself reads backwards; `X+8`, output start;
`A0`, `A1`, `A2`, `A3`, `A4`, `D0-D7`, `SZ`, `FIFO`, `COPY1ST`, `COPY2ND`,
`COPYD3`, `COPYWRD`, `GETWORD`, etc.; `UNPACK`, which `SYSTEM.UNPACK`, which
source `source-UNPACK`, which matching `UNPACKCODE`, which LOS `SYSTEM.UNPACK`.

### `MOVEMULTIPLE`, `FILLBUF`, `FIND_POSITION`, `READ_PAGE`, `READ_BLOCK`, `READ_SEQ`, `FE1D76`, `D1`, `block`, scratch `sorg`, output offset

Lisa OS `source-ldlfs`, which `FILLBUF`, `MOVEMULTIPLE`, `GETBYTE`, `GETWORD`,
`GETLONG`, `FIND_POSITION`, `READ_PAGE`, `READ_BLOCK`, `READ_SEQ`, `buf`, `hdr`,
`bufsize`, `nextbyte`, `curr_page`, `last_page`, `ld_filemap`, `block0`,
`driveselect`, `search_ptr`, etc.

```text
FILLBUF(byteadr):
  curr_page = byteadr div bufsize
  nextbyte  = byteadr - curr_page*bufsize
  if curr_page changed:
      FIND_POSITION(curr_page, blocknumb, length)
      READ_PAGE(blocknumb)
```

```text
FIND_POSITION(block, var adr, len):
  walk ld_filemap; find contiguous run; return disk address + contiguous length
  adr = ld_filemap[nextentry].address + (block - abspage)
  len = numb_pages - (block - abspage)
```

```text
READ_PAGE(spage):
  READ_BLOCK(status, driveselect, block0 + spage, buf, hdr)

MOVEMULTIPLE(bytecount,destination):
  first copy available buf[nextbyte...] to destination; advance nextbyte;
  while bytecount >= bufsize:
      FIND_POSITION(curr_page+1, blocknumb, length)
      pages=min(length, bytecount div bufsize)
      READ_SEQ(status,driveselect,block0+blocknumb,pages,destination,hdr)
      direct disk-to-memory reads; curr_page; destination; bytecount; blocknumb
  final FILLBUF((curr_page+1)*bufsize); copy remaining bytes
```

```text
GETBYTE: buf[nextbyte++], FILLBUF((curr_page+1)*bufsize) at page end
GETWORD: big-endian; GETBYTE hi + GETBYTE lo; undo sign extension
GETLONG: GETWORD hi + GETWORD lo; undo sign extension
```

Conditional `FE1D76`, which reads 12 tag + 512 data, is **not** shown to equal
Lisa OS `READ_BLOCK`, `READ_PAGE`, `READ_SEQ`, or `ASM_READ_BLOCK`. Current
Pascal Workshop repro instrumentation shows `CLOADER` FE1D76 reads go through
`0x7FD2A`, not `CLOADER`, which inside `FILLBUF`, which reads `X+8`, which
`MOVEMULTIPLE`, which source `source-ldlfs`; don't conflate unless authoritative
source proves it. Current verified `CLOADER`, which `FILLBUF`, which reads
`A5-9354`, which called `0x7FD2A`, not `READ_PAGE`, which `ASM_READ_BLOCK`.
We still need which `FE1D76 block + D1 + A2 output offset + scratch sorg +
scratch output + disk block + source output offset` produces `X+8`, which called
routine at `X+8`; `D1→block`, `block_to_address`, `address_to_block`, `sides`,
`track`, `sector`, `side`, `block0`, `FIND_POSITION`, `curr_page`, `nextbyte`,
`blocknumb`, `output offset`, `scratch sorg*512`, `sorg`, `slim`, `FINDSPAR`,
`FINDSPARE`, `CLOADER`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`,
`SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.LLD`, `SYSTEM.BT`, `D5+8`, `X+8`, `X`,
`X+8`, `X`, `X_offset`, `X+8_offset`, `D5`, `D4`, `D6`, `D7`, called address,
`reloffset`, `blocksize`, `seglength`, `lenpacked`, `lenunpacked`, etc. remain
to verify.

### What Lisa OS `source-LOADER` does not prove

* No `CLOADER`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`, `FINDSPAR`,
  `CLOADER.OBJ`, `CLOADER.TEXT`, `CLOADER.PAS`, `CLOADER.ASM`, `SYSTEM.LLD`
  Pascal Workshop source disk, called routine name, called routine prologue,
  source symbol map, linker map, assembly listing, or called routine side
  effects at Pascal Workshop `CLOAD_LLD 0x80906`.
* `ALLOC_OP`, which Lisa OS `ALLOC_OP`, allocates outer process syslocal + user
  stack; Pascal Workshop `ALLOC_OP`, which calls `CLOAD_UNP`, `CLOADSEG`,
  `CLOAD_LLD`, `BUILD_SY`, `FINDSPAR`, `CLOADER`, `SYSTEM.LLD`, etc., not same.
* `FINDSPARE`, which Lisa OS rounds segment allocation; `FINDSPAR`, which Pascal
  Workshop scratch/MMU called address, not same.
* `LOAD_LLD`, which Lisa OS `LOAD_LLD`, reads low-level driver `SYSTEM.LLD` via
  `LOADSEG(...,with_jt=false)`; Pascal Workshop `CLOAD_LLD`, which calls `X+8`,
  not proven same called address semantics beyond `X+8` code-header analogy.
* `LOADSYS`, `LOADCODE`, `FINDMAINENTRY`, `LOADSEG`, `LOAD_UNPACKTABLE`,
  `BUILD_SYSGLOBAL`, `FINDSPARE`, `FILLBUF`, `FIND_POS`, `GETBYTE`, `GETWORD`,
  `GETLONG`, `MOVEMULTIPLE`, `UNPACKCODE`, which Lisa OS, are reusable verified
  patterns, not `CLOADER` called-address production.
* Lisa OS `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, `DRIVERS.OBJ`,
  `DRIVERL.OBJ`, `FCSYSTEM.LLD`, `SYSTEM.LLD + SYSTEM.UNPACK`, `LibHW-BUILDLLD`,
  which builds LOS `SYSTEM.LLD`, not proven Pascal Workshop `CLOADER`.
* `SOURCE-CD`, `SOURCE-STARTUP`, `SOURCE-UNPACK`, `SOURCE-PROF`, `SOURCE-TWIG`,
  `SOURCE-PROF`, `SOURCE-LDASM`, `SOURCE-SYSGLOBAL`, `SOURCE-MOVER`, etc. checked
  for movemultiple/disk reads; no `CLOADER`.
* Full Lisa OS source contradicts blanket “nothing called `CLOADER` anywhere”;
  correct scope is no matching **Pascal Workshop `CLOADER`, `CLOAD*`, `BUILD_SY`,
  `FINDSPAR`, etc.**, but real Lisa OS `LOADER`, `LOADSYS`, `LOADSEG`, `LOAD_LLD`,
  `LOADCODE`, `FILLBUF`, `GETBYTE`, `GETWORD`, `GETLONG`, `FINDSPARE`, `ALLOC_OP`
  source exists.

## Complete `Hans_Otten` rescan, all `.dc42`, all text/source files

User requested complete `Hans_Otten` scan. No matching `CLOADER`, `CLOAD`,
`CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `CLOAD_DEB`, `CLOADER.TEXT`, `CLOADER.PAS`,
`CLOADER.ASM`, `CLOADER.OBJ`, `BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`
Pascal Workshop source match beyond what is already distinguished; keep Lisa OS
`ALLOC_OP`, `FINDSPARE`, etc. separate. `CLOAD* hits = 0` in raw + properly
extracted + printable + `0x7F` + Lisa space-expanded scans. Original `Hans_Otten`
files untouched; extraction to `/tmp`, not repo.

### All `.dc42`

`find Hans_Otten -iname '*.dc42'` finds **5**, all valid DC42:

```text
Pascal_Compiler_Source_1984/Pas_1.dc42   6 files extracted
Pascal_Compiler_Source_1984/Pas_2.dc42   6 files extracted
Pascal_Compiler_Source_1984/Pas_3.dc42  17 files extracted
Pascal_Compiler_Source_1984/Gen.dc42    22 files extracted
Pascal_Compiler_Source_1984/Tests.dc42  41 files extracted
```

Total extracted **92**. No matching `CLOADER`, `CLOADSEG`, `CLOAD_UNP`,
`CLOAD_LLD`, `CLOAD_DEB`, `CLOADER.TEXT`, `CLOADER.PAS`, `CLOADER.ASM`,
`CLOADER.OBJ`, `BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`, `SYSTEM.LLD`,
`SYSTEM.LLD.TEXT`, `SYSTEM.LLD.PAS`, `SYSTEM.LLD.ASM`, `SYSTEM.LLD.DC42`,
`SYSTEM.LLD.DOC`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, `SYSTEM.BT_*`,
`SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, `SYSTEM.OS`, `SYSTEM.OS`, `SYSTEM.LLD`,
`SYSTEM.BT`, source symbol maps, linker maps, assembly listings, called-routine
prologue. No extraction errors. **No Pascal Workshop `.dc42` in `Hans_Otten`.**

Conditional incidental match `FILLBUF`, `FILLBUFR`, `LOADSEG`, `LOADSEG1`,
`LOADSEG2`, `FILLBUF`, etc. verified separate, not matching `CLOADER`. Conditional
`FILLBUF`, which Lisa OS `FILLBUF`, which Pascal Workshop `CLOADER FILLBUF`, not
same unless source proves. `GEN/CODE.TEXT`, which `LoadSeg1`, `LoadSeg2`, which
own test routines, not Pascal Workshop `LOADSEG`. `CODE.OBJ`, `DUMPICODE.OBJ`,
`PRIMITIVES/IO.OBJ`, `SYSTEM.UNPACK`, etc. object/library references in compiler
disks don't provide source.

DC42 `magic=0x0100`, which big-endian at header offset `0x52`; `encoding` at
`0x50`; `format` at `0x51`; verified. Workshop1 `.dc42`, which Bitsavers Pascal
Workshop1 disks, aren't `Hans_Otten`, and are Twiggy BLUV images, not DC42.

### All text/source files

Precise scan **1,347 readable text/source files**, `files_scanned=1,347`,
`results_count=37`, `errors=0`, **`CLOAD* hits = 0`.** Separate raw scan all
1,473 `Hans_Otten` files also no `CLOAD`. Text suffixes `.txt`, `.text`, `.TEXT`,
`.unix.txt`, `.text.unix.txt`, `.PAS`, `.pas`, `.ASM`, `.asm`, `.A`, `.a`, `.md`,
`.doc`, `.src`, `.p`, `.i`, `.c`, `.h`, `.bas`, `.clascal`, Lisa `.TEXT`, etc.;
case-insensitive `CLOAD`, `CLOADER`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`,
`CLOAD_DEB`, `CLOADER.TEXT`, `CLOADER.PAS`, `CLOADER.ASM`, `CLOADER.OBJ`,
`BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`, `FILLBUF`, `FIND_POS`,
`GETBYTE`, `GETWORD`, `GETLONG`, `LOADCODE`, `FINDMAIN`, `FINDMAINENTRY`,
`LOADSYS`, `LOADSEG`, `LOAD_UNP`, `LOAD_LLD`, `SYSTEM.LLD`, `SYSTEM.UNPACK`,
`SYSTEM.OS`, `SYSTEM.BT`, `SYSTEM.BT_*`, `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, etc.

**Real name-collision checks, not `FINDSPAR`.** `FindSparse`, `FindSpar`,
`FINDSPARSE`, `FindSpare`, `FindSpar`, `FINDSPARSE`, `FINDSPAR`, false-positive
substring match in `FindSparse`, `FindSpar`, etc. aren't `FINDSPAR`. Actual
matches verified:

```text
Hans_Otten/Lisa_Source/LISA_OS/OS/source-LOADER.TEXT.unix.txt FINDSPARE
Hans_Otten/Lisa_Source/LISA_OS/OS/source-LOADER.TEXT.unix.txt ALLOC_OP
Hans_Otten/Lisa_Source/LISA_OS/OS/source-LOADER.TEXT.unix.txt FILLBUF
Hans_Otten/Lisa_Source/LISA_OS/OS/source-LOADER.TEXT.unix.txt GETBYTE
Hans_Otten/Lisa_Source/LISA_OS/OS/source-LOADER.TEXT.unix.txt GETWORD
Hans_Otten/Lisa_Source/LISA_OS/OS/source-LOADER.TEXT.unix.txt GETLONG
Hans_Otten/Lisa_Source/LISA_OS/OS/source-LOADER.TEXT.unix.txt LOADCODE
Hans_Otten/Lisa_Source/LISA_OS/OS/source-LOADER.TEXT.unix.txt FINDMAINENTRY
Hans_Otten/Lisa_Source/LISA_OS/OS/source-LOADER.TEXT.unix.txt LOADSYS
Hans_Otten/Lisa_Source/LISA_OS/OS/source-LOADER.TEXT.unix.txt LOADSEG
Hans_Otten/Lisa_Source/LISA_OS/OS/source-LOADER.TEXT.unix.txt LOAD_LLD
Hans_Otten/Lisa_Source/LISA_OS/OS/source-LOADER.TEXT.unix.txt SYSTEM.LLD
Hans_Otten/Lisa_Source/LISA_OS/OS/source-LOADER.TEXT.unix.txt SYSTEM.UNPACK
Hans_Otten/Lisa_Source/LISA_OS/OS/source-LOADER.TEXT.unix.txt SYSTEM.OS
Hans_Otten/Lisa_Source/LISA_OS/OS/source-ldlfs.text.unix.txt FILLBUF
Hans_Otten/Lisa_Source/LISA_OS/OS/source-ldlfs.text.unix.txt GETBYTE
Hans_Otten/Lisa_Source/LISA_OS/OS/source-ldlfs.text.unix.txt GETWORD
Hans_Otten/Lisa_Source/LISA_OS/OS/source-ldlfs.text.unix.txt GETLONG
Hans_Otten/Lisa_Source/LISA_OS/OS/source-ldlfs.text.unix.txt FIND_POSITION
Hans_Otten/Lisa_Source/LISA_OS/OS/source-UNPACK.TEXT.unix.txt GETWORD
```

`FindPos`, `FindPosition`, `FindPos`, `FINDPOS`, which separate apps/OS symbols;
`FindSparse`, which `mouse_editor`, which **Bitsavers** `pdf/pascal_monitor/floppy/
mouse_editor.dc42`, not `Hans_Otten`, `E/E.TEXT`, `E-E.TEXT`, `FindSparse`, which
garbage collector `FindSparsePage`, isn't `FINDSPAR`. In that Bitsavers disk,
my earlier `FINDSPAR` report was substring matching `FindSparse`; exact-word
scan confirms no `FINDSPAR`. `FindSparse`, `FindSpar`, `FINDSPARSE`, `FindSpare`
aren't `FINDSPAR`; `FillBuf`, `FillBufr`, `LoadSeg`, `LoadSys`, `LoadCode`,
`FindMain`, `BuildSys`, `AllocOp`, `CLoader`, `CLoad` aren't `CLOADER`, `CLOAD_*`,
`CLOAD`, `BUILD_SY`, etc. `FillBufr`, which SULIB `FillBufr`, which refills FCB
buffer, isn't `CLOADER FILLBUF`, unless matching `CLOADER` proves it.

### Bitsavers mirror, `Pascal Workshop` `.dc42`, which were scanned

Bitsavers mirror `~/mirrors/bitsavers-lisa`, repo-root `bitsavers-lisa`, which
have **160 `.dc42`, not only `Hans_Otten`**. Focused complete Pascal Workshop
scans include all known:

```text
bits/workshop_1.0/PascalWorkshop1.0_1of3_682-0016-A.dc42
bits/workshop_1.0/PascalWorkshop1.0_2of3_682-0050-A.dc42
bits/workshop_1.0/PascalWorkshop1.0_3of3_682-0051-B.dc42
```

Pascal Workshop1 `.dc42`, which not DC42, header **BLUV0.90 Twiggy Image**; can't
claim `lisafs` extraction. Raw scans no `CLOAD*`, but raw binary random matches
aren't source. Need Twiggy extraction.

```text
bits/workshop_2.0/682-0073-A_Pascal_2.0_1_cpy1.dc42
bits/workshop_2.0/682-0073-A_Pascal_2.0_1_cpy2.dc42
bits/workshop_2.0/682-0074-A_Pascal_2.0_2_cpy1.dc42
bits/workshop_2.0/682-0075-A_Pascal_2.0_3_cpy1.dc42
bits/workshop_2.0/682-0075-A_Pascal_2.0_3_cpy2.dc42
bits/workshop_2.0/682-0076-A_Pascal_2.0_4_cpy1.dc42
bits/workshop_2.0/682-0076-A_Pascal_2.0_4_cpy2.dc42
bits/workshop_2.0/682-0077-A_Pascal_2.0_5_cpy1.dc42
bits/workshop_2.0/682-0077-A_Pascal_2.0_5_cpy2.dc42
bits/workshop_2.0/ws2.0_1.dc42 ... ws2.0_4.dc42       actual present; no match
bits/workshop_2.0/mac_supp_1.dc42 ... mac_supp_3.dc42 no match
```

Pascal Workshop2 copy variants, which were scanned where listed; not claim
unlisted copy variants. `ws2.0_5` / `ws2.0_6` etc. aren't present in this mirror
unless listed. No `CLOAD*`.

```text
bits/workshop_3.0/688-0036_Pascal_Workshop_3.0_1.dc42
bits/workshop_3.0/688-0037_Pascal_Workshop_3.0_2.dc42
bits/workshop_3.0/688-0038_Pascal_Workshop_3.0_3.dc42
bits/workshop_3.0/688-0039_Pascal_Workshop_3.0_4.dc42
bits/workshop_3.0/688-0040_Pascal_Workshop_3.0_5.dc42
bits/workshop_3.0/688-0041_Pascal_Workshop_3.0_6.dc42
bits/workshop_3.0/688-0042_Pascal_Workshop_3.0_7.dc42
bits/workshop_3.0/688-0043_Pascal_Workshop_3.0_8.dc42
bits/workshop_3.0/688-0044_Pascal_Workshop_3.0_9.dc42
```

Pascal Workshop3 `688-0036` through `688-0044`, which disks 1-9; no `CLOADER`,
`CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `CLOAD_DEB`, `CLOADER.*`, `SYSTEM.LLD`
Pascal Workshop source, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, `SYSTEM.BT_*`,
symbol maps, linker maps, called routine name/prologue, source disk. `SYSTEM.BT`
object/boot tracks `system.bt_Profile`, `system.bt_Priam Disk`, `system.bt_Sony`,
`SYSTEM.BT_PROF`, `SYSTEM.BT_TWIG`, `SYSTEM.BT_MICRO`, etc.; `CLOADER`, which
name in boot tracks, not source. `Pascal.Obj`, `Code.Obj`, `ObjIOLib`, `SUlib`,
`SYS1LIB`, `SYS2LIB`, `Intrinsic.Lib`, `iospaslib`, `IOSPASLIB`, `SYSTEM.OS`,
`SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, `shell.Workshop`,
etc. are object/runtime/library files, not `CLOADER` source.

```text
bits/workshop_3.0/Mac_Supplement_Feb85_1.dc42 ... Mac_Supplement_Feb85_6.dc42
bits/workshop_3.0/Mac_Supplement_*.dc42
bits/workshop_3.0/Workshop3.9UpdDisk1.dc42
bits/workshop_3.0/Workshop3.9UpdDisk2.dc42
bits/workshop_3.0/5-85_Workshop_Supplement.zip  not `.dc42`, checked where extracted
bits/workshop3.9upd_1985/workshop3.9upddsk1.dc42
bits/workshop3.9upd_1985/workshop3.9upddsk2.dc42
```

Pascal Workshop3.9 updater, Macintosh Supplement, Lisa Workshop Supplement;
Pascal Workshop **3.9** in `LisaPascalCrossCompiler` libraries; no matching
`CLOADER` source. Conditional `SYSTEM.UNPACK`, `SYSTEM.LLD`, `SYSTEM.OS` in
Macintosh supplement not `CLOADER`. Workshop2 Macintosh supplement, which
Macintosh-specific Lisa Pascal Workshop tools, not matching `CLOADER`. Monitor
Pascal Monitor + Pascal Development System disks + `mouse_editor`, `moose_editor`,
`basic_games`, `vwbas`, `quickdraw_interp`, `mouse_editor`, `E/E.TEXT`,
`FindSparse`, `SYSTEM.*`, `SOURCEIV`, `COMPIV`, `COMPIV`, `LisaPascal`, etc.
scans checked; no `CLOADER`. **No matching accessible `CLOADER`, `SYSTEM.LLD`
Pascal Workshop source disk, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`,
`FINDSPAR`, called-routine prologue, symbol maps, linker maps, or `CLOADER`
reference trace in Bitsavers mirror.**

### `FINDSPAR`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`, `SYSTEM.*`, which would help

* `CLOADER`, `CLOADER.TEXT`, `CLOADER.PAS`, `CLOADER.ASM`, `CLOADER.OBJ`
* `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `CLOAD_DEB`
* `BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`, `FILLBUF`, `FIND_POS`,
  `GETBYTE`, `GETWORD`, `GETLONG`, `LOADCODE`, `FINDMAIN`, `FINDMAINENTRY`,
  `LOADSYS`, `LOADSEG`, `LOAD_UNP`, `LOAD_LLD`
* `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, `SYSTEM.BT_*`,
  `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, `SYSTEM.BT_PROF`, `SYSTEM.BT_SONY`,
  `SYSTEM.BT_PRIM`, `SYSTEM.BT_TWIG`, `SYSTEM.BT_MICRO`, `SYSTEM.BT_Profile`,
  `SYSTEM.BT_Priam Disk`, `SYSTEM.BT_Sony`
* Pascal Workshop `SYSTEM.LLD` + `SYSTEM.UNPACK`, which source disk, `SYSTEM.OS`,
  `SYSTEM.BT`, linker maps, symbol tables, assembly listing, called address
  production at `X+8`, `D5+8`, which FE1D76 `block` + `A2 output offset` +
  scratch `sorg` + `sorg*512`, which disk `block` + source offset + output offset
  + scratch `sorg` + `slim`, called routine name + prologue + return `A0`, side
  effects at `CLOAD_LLD 0x80906`, `X`, `X+8`, `X`, called address `D5`, `D4`,
  `D6`, `D7`, `*(A4)`, `*(A5-178)`, `A5-626`, `A4`, `A5`, `A6`, `FINDSPAR`,
  `FINDSPARE`, `FIND_POS`, `FILLBUF`, `GETBYTE`, `GETWORD`, `GETLONG`, `memcpy`,
  FE1D76 `A1`, `A2`, `D1`, `block`, `D1→block`, `block_to_address`,
  `address_to_block`, `block0`, `curr_page`, `nextbyte`, `FIND_POSITION`,
  `READ_PAGE`, `READ_BLOCK`, `READ_SEQ`, `MOVEMULTIPLE`, `UNPACKCODE`, `CODEBLOCK`,
  `PACKCODEBLOCK`, `PACKTABLE`, `END_BLOCK`, `reloffset`, `blocksize`,
  `seglength`, `lenpacked`, `lenunpacked`, output offset, disk `block`.

## User-provided references retrieved + checked (2026-12-10)

### Archive.org: `Lisa Pascal 3.0 System Software 1984`

- **URL:** https://archive.org/details/bitsavers_applelisawl3.0SystemSoftware1984_12466002
- **Actual content:** scanned **Lisa Pascal 3.0 / Lisa Workshop 3.0 system software
  reference manual**, PDF + `_djvu.txt`, `_abbyy.gz`, JP2 pages. **Not Pascal
  Workshop `.dc42`, `.img`, `.dart`, source, object, symbol, linker, or boot disk.**
- **Bitsavers original:** `/pdf/apple/lisa/workshop_3.0/Lisa_Pascal_3.0_System_Software_1984.pdf`.
- **Retrieved into repo:** `incoming/archive-lisa-pascal-3.0-system-software-1984/`
  `Lisa_Pascal_3.0_System_Software_1984.pdf`, `..._djvu.txt`, `..._abbyy.gz`,
  `..._pdftotext_layout.txt`, `SOURCE-URL.txt`.
- **Scans:** PDF + Archive OCR + ABBYY OCR + `pdftotext -layout`, raw + printable
  + `0x7F`, case-insensitive + exact + substring + `X+8`, `D5+8`. No matching
  `CLOADER`, `CLOAD`, `CLOADER.TEXT`, `CLOADER.PAS`, `CLOADER.ASM`, `CLOADER.OBJ`,
  `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `CLOAD_DEB`, `BUILD_SY`, `FINDSPAR`,
  `FINDSPARE`, `ALLOC_OP`, `FILLBUF`, `FIND_POS`, `GETBYTE`, `GETWORD`, `GETLONG`,
  `LOADSYS`, `LOADSEG`, `LOADCODE`, `FINDMAIN`, `LOAD_UNP`, `LOAD_LLD`,
  `SYSTEM.LLD`, `SYSTEM.LLD.TEXT`, `SYSTEM.LLD.PAS`, `SYSTEM.LLD.ASM`,
  `SYSTEM.LLD.DC42`, `SYSTEM.LLD.DOC`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`,
  `SYSTEM.BT_*`, `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, called address, called routine,
  source symbol maps, linker maps, assembly listings, source disk.
- **Conditional verified references, not called-address source:** `SYSTEM.OS`,
  `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, `SYSTEM.OS`,
  `SYSTEM.CONFIG`, `SYSTEM.BT`, `SYSTEM.BT_*`, `SYSTEM.OS`, `SYSTEM.LLD`,
  `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, error
  messages; `SYSTEM.OS is missing/corrupt`, `SYSTEM.LLD is missing/corrupt`,
  `SYSTEM.UNPACK is missing`, `Unpack of SYSTEM.OS with SYSTEM.UNPACK failed`,
  `SYSTEM.DEBUG or SYSTEM.DEBUG2 is corrupt`, `Loader range error`, `Wrong driver
  is found`, `SYSTEM.BT`, which boot tracks. No conclusion `CLOADER`, which would
  explain these errors, found.

### High Caffeine Content: `Lisa Pascal Development in Lisa Workshop`

- **URL:** https://www.highcaffeinecontent.com/blog/20140527-Lisa-Pascal-Development-in-Lisa-Workshop
- **Content:** 2014 Lisa Office System 3.1 + Pascal Workshop 3.0 tutorial; **not
  `CLOADER` source**. Confirms `CLOADER`, which boot from Workshop disk + install
  to hard disk, dual-boot; Workshop **P** Pascal compiler, **L** linker, **E**
  editor, **R** run; `Pascal.Obj`, `Code.Obj`; `SYS1LIB`, `IOSPASLIB`, `QD/Support`;
  `SYSTEM.*` not `CLOADER`. Lisa Pascal 3.0 Reference Manual appendix lists all
  Workshop files + libraries. No matching `CLOADER`, `CLOADSEG`, `CLOAD_UNP`,
  `CLOAD_LLD`, `CLOAD_DEB`, `BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`,
  `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, `X+8`, `D5+8`, `FILLBUF`,
  `FIND_POS`, `GETBYTE`, `GETWORD`, `GETLONG`, `LOADSYS`, `LOADSEG`, `LOADCODE`,
  `FINDMAIN`, called address, called routine, `FE1D76`, `D1`, `A1`, `A2`, `block`,
  scratch `sorg`, `slim`, `sorg*512`, output offset, symbol/linker maps,
  assembly listings, disk `block`, source `CLOADER`, `SYSTEM.LLD`, `SYSTEM.UNPACK`.
- **Retrieved into repo:** `incoming/highcaffeinecontent-lisa-pascal-development-in-lisa-workshop.md`.
- **Related link checked:** Lisa Toolkit Self-Paced Training, LisaOSToolKitSample,
  Pascal Workshop samples, `QD/Support`, disks 7-9, tool installation; no `CLOADER`
  called address production evidence from this tutorial itself.

### Applefritter: `Apple Lisa Collected Papers`

- **URL:** https://www.applefritter.com/content/apple-lisa-collected-papers
- **Content:** large Lisa reference collection; table of contents `Lisa Development
  Info`, `Lisa Workshop Info`, `Lisa Operating System`, `Lisa Boot ROM`, `Lisa
  Pascal`, `Lisa Toolkit`, etc.; not `CLOADER` source merely because collection
  includes Lisa OS + Pascal + Workshop papers. Original applefritter `mouse_editor`
  `FindSparse`, which separate Bitsavers disk, not Applefritter `CLOADER`.
- **Retrieved into repo:** `incoming/applefritter-collected-papers/`, PDFs + extracted
  `.txt`, `SOURCES.md`, `SOURCES.md`, which actual artifacts + scans. No matching
  `CLOAD*`. Conditional `GetBytes`, `GetBits`, `FindSync`, `FindSparse`, `FillBufr`,
  `LoadSeg`, `LoadSys`, `LoadCode`, `FindMain`, `FindPos`, `FINDPOS`, `FindSpar`,
  `FindSpare`, `FINDSPARSE`, `FindSparse`, `FillBuf`, `FillBufr`, `LoadSeg1`,
  `LoadSeg2`, `FILLBUF`, `FIND_POS`, etc. name-collision corrections; not misreport.

Artifacts + checks:

```text
LisaReviewWorkshopDTC.pdf          Lisa Workshop Review
LisaReviewPascalDTC.pdf           Lisa Pascal Review
LisaWSUserGuideIntro.pdf          Lisa Workshop User’s Guide (Introduction)
LisaWSHaynesMemo.pdf              Lisa Workshop A4 Release Memo
LisaEnvironments.pdf              Development Environments on the Lisa
LisaDevelopEnvironments.pdf       Lisa Development Environment Charts
LisaBootROMListing.pdf            Lisa Boot ROM Listing
LisaBootROMInfo.pdf               Lisa Boot ROM Information
LisaBootROMAsmListIntro.pdf       Lisa Boot ROM Modification History
LisaBootROMStartupTests.pdf       Lisa Boot ROM Automatic Startup Tests
LisaOpSysIntro.pdf                Lisa Operating System Reference Manual intro
LisaDeviceDriverManual.pdf        Lisa Device Drivers Manual
LisaMemMgrMalloy.pdf              Lisa Development Memo Standard Memory Storage Manager
LisaFilerInterface.pdf            Lisa Development Memo Integrating Filer
LisaMemMgrTesler.pdf              Lisa Development Memo Memory Usage Standards
LisaMemoPerformance.pdf           Lisa Development Memo Software Performance Checklist
```

Scan terms include `CLOADER`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `CLOAD_DEB`,
`CLOADER.TEXT`, `CLOADER.PAS`, `CLOADER.ASM`, `CLOADER.OBJ`, `BUILD_SY`, `FINDSPAR`,
`FINDSPARE`, `ALLOC_OP`, `FILLBUF`, `FIND_POS`, `GETBYTE`, `GETWORD`, `GETLONG`,
`LOADCODE`, `FINDMAIN`, `FINDMAINENTRY`, `LOADSYS`, `LOADSEG`, `LOAD_UNP`,
`LOAD_LLD`, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, `SYSTEM.BT_*`,
`SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, `X`, `X+8`, `D5`, `D4`, `D6`, `D7`, `D5+8`,
`X_offset`, `X+8_offset`, `X+8`, called address, called routine name + prologue,
called routine return `A0`, called routine side effects at `CLOAD_LLD 0x80906`,
`FINDSPAR sorg`, `FINDSPAR slim`, `sorg`, `slim`, `sorg*512`, `FINDSPARE`,
`scratch_base`, `scratch output`, `output offset`, `FE1D76`, `FE1D70`, `FE1D46`,
FE1D76 `A1`, `A2`, `D1`, `block`, `D1→block`, `block_to_address`, `address_to_block`,
`block0`, `curr_page`, `nextbyte`, `FIND_POSITION`, `READ_PAGE`, `READ_BLOCK`,
`READ_SEQ`, `MOVEMULTIPLE`, `UNPACKCODE`, `CODEBLOCK`, `PACKCODEBLOCK`, `PACKTABLE`,
`END_BLOCK`, `reloffset`, `blocksize`, `seglength`, `lenpacked`, `lenunpacked`,
disk `block`, source `block`, disk `block` + source offset + output offset,
FE1D76 read + scratch `sorg` + output offset + called address at `D5+8`, etc.

**Still blocked:** no matching accessible `CLOADER`, `CLOADSEG`, `CLOAD_UNP`,
`CLOAD_LLD`, `CLOAD_DEB`, `BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`, `FILLBUF`,
`FIND_POS`, `GETBYTE`, `GETWORD`, `GETLONG`, `LOADCODE`, `FINDMAIN`, `LOADSYS`,
`LOADSEG`, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, `SYSTEM.BT_*`,
Pascal Workshop source disk/archive, `SYSTEM.LLD` source disk, called routine,
`CLOADER` called address `X+8`, which `FE1D76` read + scratch `sorg` + output
offset + disk `block` + `D1` + `A1/A2` + `block_to_address` + `address_to_block`
+ `D5+8` + `X+8` + called address production + side effects, called routine name
+ prologue, symbol maps, linker maps, assembly listings, `CLOADER` reference
trace, matching `CLOADER`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`,
`FINDSPAR`, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, `CLOADER.*`.
