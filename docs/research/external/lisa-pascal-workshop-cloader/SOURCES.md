# Source checklist: Pascal Workshop / `CLOADER` (`CLOAD_LLD`, `CLOAD_UNP`, `FINDSPAR`, `ALLOC_OP`, `BUILD_SY`)

Purpose: record what was checked while tracing Pascal Workshop 3.0 `SYSTEM.LLD`
`CLOADER` at runtime, which references were retrieved, and which source checks
were negative. No Apple original code/ROM image is modified.

## Primary evidence in this repo

- `docs/research/progress-log.md` — session logs, corrections, instrumentation.
- `docs/research/rom-disasm/lisa2_boot_H_FE0000.asm` — ROM H disassembly.
- `lisa_emu/machine.py`, `lisa_emu/core/cpu.py`, `lisa_emu/lisa_mmu.py`.
- `lisa_emu/io/sony_disk.py`.
- `images/source/Lisa_Source/LISA_OS/OS/source-LOADER.TEXT.unix.txt` —
  Lisa OS loader, **not** Pascal Workshop `CLOADER`. It contains
  `FINDSPARE`, `ALLOC_OP`, `LOAD_LLD`, `BUILD_SYSGLOBAL`, `INITMEDIA`, but not
  `FINDSPAR`, `CLOAD_LLD`, `CLOAD_UNP`, `BUILD_SY`, or `CLOADER`.
- `images/source/Lisa_Source/LISA_OS/OS/SOURCE-SONYASM.TEXT.unix.txt` —
  Sony block/track/sector `CONVERT`, used to verify Sony mapping approach.
- Local disk reproduction: Lisa Pascal Workshop 3.0 disk 1,
  `~/mirrors/bitsavers-lisa/bits/workshop_3.0/688-0036_Pascal_Workshop_3.0_1.dc42`
  (original image; not modified).
- Additional local Pascal Workshop 3.0 disks 2-9 + supplements in
  `~/mirrors/bitsavers-lisa/bits/workshop_3.0/` (checked; no plain `CLOADER`
  match).
- Local bitsavers mirror `~/mirrors/bitsavers-lisa`, especially
  `Lisa_Hardware_Manual_Sep82`, Pascal Workshop manuals, Lisa source.

## Retrieved external references stored here

- `Lisa_Develpment_System_Internals_Documentation_198402.pdf`
  (sic `Lisa_Develpment...`, original upstream filename; Apple Lisa
  Development System Internals Documentation, February 1984)
  + `Lisa_Develpment_System_Internals_Documentation_198402.txt`
  extracted with `pdftotext -layout`.
  Source URL:
  `http://pascal.hansotten.com/uploads/lisa/Lisa_Develpment_System_Internals_Documentation_198402.pdf`
  Source search for `CLOAD`, `CLOADER`, `ALLOC_OP`, `FINDSPAR`, `BUILD_SY`,
  `SYSTEM.LLD`: no match.
- `Pascal_Compiler_Source_1984.zip`
  Source URL:
  `http://pascal.hansotten.com/uploads/lisa/Pascal_Compiler_Source_1984.zip`
  Contains Lisa Pascal `Pas_1.dc42`, `Pas_2.dc42`, `Pas_3.dc42`, `Gen.dc42`,
  `Tests.dc42`; no plain `CLOADER` match in direct scan; Lisa disk extraction
  not completed.
- `Lisa_Pascal_sources_txt_format.zip`
  Source URL:
  `http://pascal.hansotten.com/uploads/lisa/Lisa%20Pascal%20sources%20txt%20format.zip`
  Contains Lisa Pascal source-text extracts; checked the extracted source tree
  for `CLOADER`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`, `FINDSPAR`, `ALLOC_OP`;
  no match. (Negative scan, not proof no source exists inside DC42-only disks.)
- Also retrieved in scratch `/tmp` but not committed: `lisa-source.zip`
  (`http://pascal.hansotten.com/uploads/lisa/lisa-source.zip`); it mirrors
  `images/source/Lisa_Source`, no `CLOADER` match.
- `Lisa_Pascal_sources_exports.zip` (also stored here), retrieved from
  `http://pascal.hansotten.com/uploads/lisa/Lisa%20Pascal%20sources%20exports.zip`;
  contains Applesauce-extracted `Pas_2`, `Pas_3`, `Tests` source disks; checked
  for `CLOAD`, `CLOADER`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`, `FINDSPAR`,
  `ALLOC_OP`, `FINDSPARE`; no match.
- `Pascal Reference Manual`, `Lisa Pascal 3.0 Reference Manual`, SVS Pascal
  CP/M-68K references were listed on source page; `Lisa Pascal sources txt
  format`, `Pascal Compiler Source`, and Lisa internals were retrieved/checked.

## External source checklist (checked, no `CLOADER` source match unless noted)

### Apple / Lisa

- `images/source/Lisa_Source`, `LISA_OS`, `APPS`, `Lisa_Toolkit`, `DICT`.
- Retrieved Lisa Pascal source tree `lisa-source.zip`.
- Retrieved Pascal compiler source `Pascal_Compiler_Source_1984.zip`.
- Retrieved Pascal source text `Lisa Pascal sources txt format.zip`.
- `Pascal_Workshop`, `CLOADER`, `SYSTEM.LLD`, `CLOAD_UNP`, `CLOAD_LLD`,
  `ALLOC_OP`, `FINDSPAR`, `BUILD_SY` searches in local repo/mirrors.
- Apple Lisa Development System Internals Documentation (PDF + extracted text).
- Pascal Workshop 1.0/2.0/3.0 manuals in local bitsavers mirror.
- Lisa Pascal 3.0 reference / Lisa Pascal reference manuals listed by source
  site (documentation, no runtime `CLOADER` source match).

### UCSD Pascal p-System

- UCSD Pascal 1.5 source package `UCSD-Pascal-p-system` / `UCSD PASCAL 1.5
  sources.zip`; no match.
- `jdykstra/ucsd-psystem-os`; no match.
- UCSD Pascal II.0 listing PDF + OCR (`UCSD_PASCAL_II.0_Listing...`);
  `pdftotext -layout`; no `CLOAD_UNP`, `CLOAD_LLD`, `ALLOC_OP`, `FINDSPAR`,
  `CLOADER`. Stock UCSD Pascal II listing does not include this `CLOADER`.
- UCSD Pascal IV.0/IV.13 listing references; no match.
- **`SOURCEIV.ZIP`** (also stored here) retrieved from complete UCSD
  Yahoo-archive `files.zip`, which was found linked by `messages.zip`; listed
  description is “Source code for IV.13 and some IV.2 named disks.” Contains
  UCSD `.VOL` source/compiler disks including `IV13COMP`, `P401_1F`, `P4021FA`,
  `P403_1F`, `P404_1F`, `P404_1FA`, `P405_1F`, `P405_2F`, `P406_1F`, `P4211FA`,
  `421_2f`, `P422_1F`, `P42232FA`, `P423_1F`, `P424_1F`, `P4001FA`, `P42232FA`.
  Checked raw `.VOL`s + read-only extraction of directory/file contents; no
  `CLOADER`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`, `FINDSPAR`, `ALLOC_OP`,
  `FINDSPARE`, or `CLOAD` match. Source search note: extraction was verified
  on `IV13COMP` + other SOURCEIV volumes; no repo scratch extractor committed.
- **68000 UCSD Pascal** disks + extracted `files.zip`, `68k_ucsd_dsks.zip`
  links were found; complete `files.zip` download succeeded; `SOURCEIV.ZIP`
  was extracted from it. Separate 68000 UCSD disks + `68k_ucsd_dsks.zip` not
  checked. No match in `SOURCEIV`; no match in other `.VOL`s in `files.zip`.
- `ucsd-psystem-fs` cloned; build blocked by missing `libexplain`; disk
  extraction not completed.
- LisaEm reference cloned `/tmp/lisaem-ref`; no `CLOAD_LLD` / `CLOAD_UNP` /
  `ALLOC_OP` / `FINDSPAR` match.

### Pascal Workshop vs UCSD

Pascal Workshop 3.0 runtime `CLOADER` in `SYSTEM.LLD` uses names
`CLOAD_UNP`, `CLOAD_LLD`, `ALLOC_OP`, `FINDSPAR`, `BUILD_SY`, `INITMEDI`,
`ALLOC_SC`; these are runtime name markers read from loaded RAM. No matching
source has yet been located in checked UCSD or Lisa Pascal source packages.

## Additional repo + source-path checks

- **`TorZidan/LisaPascalCrossCompiler`**, retrieved + checked current + full git
  history: byte-for-byte Lisa Pascal Workshop tools reimplementation in Python;
  `Pascal.Obj` source passes + `Code.Obj`, `lisalinker`, `SYSTEM.UNPACK`, libs
  for Workshop **1.0/2.0/3.0/3.9**, `SYSTEM.LLD` physical-link notes. No
  `CLOADER`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`, `FINDSPAR`,
  `ALLOC_OP`, `FILLBUF`, `FIND_POS`, `CLOADER.TEXT`, `SYSTEM.LLD` source;
  git log `-S` checks no match. Its linker can create `SYSTEM.LLD`, but doesn't
  provide `CLOADER` applet source.
- **`alexthecat123/LisaSourceCompilation`** checked references + repo contents.
  `SYSTEM.LLD` in LOS is physically linked LIBHW low-level driver + `iospaslib`;
  `LibHW-BUILDLLD.TEXT` builds `system.lld` (not `CLOADER`); `SYSTEM.BT_*`
  boot tracks referenced for boot process; `SYSTEM.UNPACK`, `SYSTEM.OS`,
  `SYSTEM.CD_*`, `SYSTEM.CONFIG`, `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, `SYSTEM.LLD`,
  `SYSTEM.SHELL`, `SYSTEM.IUDirectory`, `INTRINSIC.LIB` listed. No `CLOADER`.
- **`images/source/Lisa_Source/LISA_OS/LIBS/LIBHW/LibHW-BUILDLLD.TEXT`**
  `$EXEC` script checked; builds `SYSTEM.LLD`, not `CLOADER`; uses
  `LibHW/DrvrMain`, `LibHW/drivers`, `iospaslib`, `LibHW/drvrmain`.
- In repo Lisa OS source, `SYSTEM.BT`, `SYSTEM.BT_`, `SYSTEM.BT_*`, `LIBHW`,
  `SYSTEM.LLD`, `SOURCE/LOADER`, `SOURCE-LOADER`, `SOURCE-UNPACK`,
  `SOURCE-CD*`, `SOURCE-FSINIT`, `SOURCE-CDCONFIG`, `SOURCE-CDCHAR` checked;
  separate Lisa OS `FINDSPARE`, `LOAD_LLD`, `BUILD_SYSGLOBAL`, `ALLOC_OP`,
  `INITMEDIA`, `FILLBUF` name collisions aren't Pascal Workshop `CLOADER`.
- **Who to ask:** `TorZidan/LisaPascalCrossCompiler` maintainer, `eschaton`
  (`lisafs`), `stepleton`, **LisaList / LisaList2**, **Computer History Museum
  Apple Lisa source curators**, original **Silicon Valley Software** Pascal
  Workshop developers (**Ira Rubin**, **Al Hoffman**, **Barry Haynes**,
  **Yu-Ying Chow**, etc. names appear in retrospectives; verify current contact
  before outreach), Apple Lisa Pascal Workshop distributors; specifically ask
  for `CLOADER.TEXT`, `SYSTEM.LLD.TEXT`, `SYSTEM.BT`, Pascal Workshop source
  disk, linker maps, `CLOAD_DEB`, `system.debug`, `system.debug2`, release
  **1.0/2.0/3.0/3.9**. No contact address verified.

## Full Pascal Workshop disk extraction

Using `eschaton/lisafs` (read-only Lisa filesystem tool retrieved for reference,
not committed):

- Pascal Workshop 3.0 disks `688-0036_Pascal_Workshop_3.0_1.dc42` ...
  `688-0044_Pascal_Workshop_3.0_9.dc42` extracted + checked.
- `system.lld` = `SYSTEM.LLD`, **object** not source; does not contain
  `CLOADER`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`, `FINDSPAR`.
- `SYSTEM.UNPACK`, `system.os`, `system.shell`, `system.debug`, `system.debug2`,
  `Pascal.Obj`, `Code.Obj`, `PasLibCall.Obj`, `SUlib.Obj`, `Intrinsic.Lib`
  checked; no matching source.
- `system.bt_Profile`, `system.bt_Priam Disk`, `system.bt_Sony` contain
  **boot-track object/runtime** name markers `CLOADER`, `CLOADSEG`, `CLOAD_DEB`,
  `CLOAD_UNP`, `CLOAD_LLD`, `BUILD_SY`, `FINDSPAR`, `FIND_POS`, `FILLBUF`,
  `GETBYTE`, `GETWORD`, `GETLONG`, `ALLOC_OP`, `ALLOC_SC`, `FIND_SEN`,
  `FINDMAIN`, `LOADCODE`, `LOADSYS`, `LOADER`, `LOADSEG`, `LOAD_DEB`,
  `LOAD_UNP`, `LOAD_LLD`, `INITMEDI`. No `CLOADER` source.
- `SUlib.Obj` has `FILLBUF`, not `CLOADER`.
- Pascal Workshop 1.0 disks listed in local mirror; `lisafs` list/extract not
  completed (`Cannot allocate memory`); raw scans checked what was available.
- Pascal Workshop 2.0 / 3.0 internet disks references found; Pascal Workshop
  2.0 WinWorld download attempt timed out. Pascal Workshop 3.0 local disks are
  what was extracted above.
- Additional internet searches for exact routine names, `SYSTEM.LLD`, `CLOADER`,
  Apple Lisa Pascal Workshop, UCSD p-System `CLOADSEG`, `CLOAD_UNP`,
  `CLOAD_LLD`, `BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`, `FILLBUF`,
  `FIND_POS`, `SOURCEIV`, `COMPIV`, source listings, reference traces: no
  accessible match. Copyright restrictions ignored; availability is the issue.

## Current evidence status

**Confirmed runtime, not yet source-confirmed:** instruction-level disassembly,
call graph, address derivation, called target `0x520408` unloaded, no writes,
which FE1D76 reads are correct per currently selected block.

**Confirmed code contradictions/rulings:**
- `CLOAD_UNP` calls `BUILD_SY`, not `CLOAD_LLD`.
- `FINDSPAR` calls `FINDSPARE`, adds returned pad to `FINDSPAR`-local `D7`
  (caller `D7` saved/restored); `FINDSPARE` returns `round_up(x,512)-x`.
  `FINDSPAR` also programs scratch/MMU table entries; it does not recompute
  current called address.
- `CLOAD_LLD` calls `FINDSPAR` **after** computing current called address;
  current called address is `-14(A6)+8`, pushed by `0x80900`, consumed by
  `JSR 0x7F768` at `0x80902`.
- FE1D76 reads 12 tag bytes to `A1+`, 512 data bytes to `A2+`.
- Safe called `RTS` proves trampoline only; does not prove required called
  routine side effects.
- Copying arbitrary disk blocks to `0x520400` did not match; bypassing called
  routine only moved failure.
- CPU A7 byte predec/postinc bug found + fixed independently of boot blocker.
- A84000 “corruption” claim from session re-examined; previous bad `-4(A5)`
  scratch redirects removed.
- `8800CE` shim stack contract corrected but isn't on current halt path.

**Still missing:** which `CLOADER` stage should reserve/fill `D7*0x20000`
scratch space and load called code at `-14(A6)+8`, or corrected disk read /
CLOAD_UNP→BUILD_SY→CLOAD_LLD input selection. Obtain original `CLOADER` source
or extract actual `SYSTEM.LLD` source disk.
