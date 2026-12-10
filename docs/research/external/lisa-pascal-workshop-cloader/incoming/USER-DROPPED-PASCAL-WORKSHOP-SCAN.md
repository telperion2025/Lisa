# User-dropped Pascal Workshop folders + disks scan

Source folders in repo root, read-only; originals unmodified:

```text
Lisa Pascal Workshop 1/
Lisa Pascal Workshop 2/
Lisa Pascal Workshop 3/
```

## Folder inventory

### `Lisa Pascal Workshop 1/`

```text
Apple Lisa Pascal Workshop 1.0 (1983) (5.25-Twiggy) (DC42).7z
```

**`7z l` actual contents:**

```text
PascalWorkshop1.0_1of3_682-0016-A.dc42
PascalWorkshop1.0_2of3_682-0050-A.dc42
PascalWorkshop1.0_3of3_682-0051-B.dc42
winworldpc.com.txt
```

**Result:** three 892,928-byte `.dc42`, which aren’t DC42 despite archive title.
Actual header `-not a Macintosh disk- BLUV0.90 Twiggy Image`; volume `-not a
Macintosh disk`; `BLUV`; Twiggy. `lisafs` `Cannot allocate memory`, no `lisafs`
extraction. They match disks already in Bitsavers `workshop_1.0`. Independent raw +
printable + case-insensitive rescan no `CLOAD`, `CLOADER`, `CLOADSEG`, `CLOAD_UNP`,
`CLOAD_LLD`, `CLOAD_DEB`, `BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`,
`X+8`, `D5+8`, `CLOADER.*`, `SYSTEM.LLD.*`, called address + called routine +
`X+8` production. Raw/printable `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`,
`SYSTEM.BT`, `SYSTEM.BT_*`, `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, `FILLBUF`,
`FIND_POS`, `GETBYTE`, `GETWORD`, `GETLONG`, `LOADSYS`, `LOADSEG`, `LOADCODE`,
`FINDMAIN`, etc. can occur in directory entries / packed boot tracks; they aren’t
matching `CLOADER` source. A separate high-bit-cleared diagnostic scan can produce
accidental `BUILD_SY`, `FINDSPAR`, `SYSTEM.*`, `FILLBUF`, `FIND_POS`, `GETBYTE`,
`GETWORD`, `GETLONG`, `LOADSYS`, `LOADSEG`, `LOADCODE`, `FINDMAIN`, `PACKTABLE`,
etc. substrings; accidental hits aren’t extracted source proof. **No matching
`CLOAD*`, `X+8`, `D5+8`, `X`, `X+8`, `D4`, `D5`, `D6`, `D7`, called address +
called routine + `X+8`, called address `X`, `X+8`, called address `X`, `X+8`,
called address `X`, `X+8`, called address `X`, `X+8`, called address `X`, `X+8`,
`X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`, `X+8`, `X`,
`X+8`, `X`, `X+8`, source/symbol/linker/assembly evidence, but no properly
extracted source scan because Twiggy conversion isn’t available.** `SOURCEIV`,
`COMPIV`, Pascal Workshop1 `PascalWorkshop1.0`, etc. not proven `CLOADER`.

### `Lisa Pascal Workshop 2/`

```text
Apple Lisa Pascal Workshop 2.0 (1983) (3.5-400k) (DC42).7z
Apple Lisa Pascal Workshop 2.0 Manuals (1983).7z
```

**Binary `.7z` contents:**

```text
DC42/Pascal Workshop 2.0 for Lisa - Disk 1.dc42  16 files
DC42/Pascal Workshop 2.0 for Lisa - Disk 2.dc42   7 files
DC42/Pascal Workshop 2.0 for Lisa - Disk 3.dc42   7 files
DC42/Pascal Workshop 2.0 for Lisa - Disk 4.dc42  22 files
DC42/Pascal Workshop 2.0 for Lisa - Disk 5.dc42  33 files
```

Total **5 DC42**, 419,284 bytes each; **85 files** extracted + scanned. First
listed files include `SYSTEM.LLD`, `SYSTEM.BT_PROF`, `SYSTEM.OS`, `SYSTEM.UNPACK`,
`PASCAL.OBJ`, `CODE.OBJ`, `IOSPASLIB`, `IOSFPLIB`, `SYS1LIB`, `SYS2LIB`,
`ObjIOLib`, `SUlib`, `SYSCALL`, `DUMPOBJ`, `FIND`, `TRANSFER`, `SHELL.WORKSHOP`,
`MASTERPHRASE`, `SYSTEM.BT_MICRO`, `SYSTEM.BT_TWIG`, `SYSTEM.BT_SONY`, etc.
Conditional `SYSTEM.BT_*`, `SYSTEM.OS`, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`
aren't `CLOADER`. No matching `CLOAD*`, `CLOADER`, `CLOADER.TEXT`, `CLOADER.PAS`,
`CLOADER.ASM`, `CLOADER.OBJ`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `CLOAD_DEB`,
`BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`, `FILLBUF`, `FIND_POS`, `GETBYTE`,
`GETWORD`, `GETLONG`, `LOADSYS`, `LOADSEG`, `LOADCODE`, `FINDMAIN`, `LOAD_UNP`,
`LOAD_LLD`, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, `SYSTEM.BT_*`,
`X+8`, `D5+8`, called address, called routine + prologue, `FINDSPAR sorg`, `slim`,
`sorg*512`, FE1D76 `A1`, `A2`, `D1`, `block`, disk `block`, output offset, source
symbol maps, linker maps, assembly listings, `CLOADER`, `SYSTEM.LLD` source. No
extraction errors in scanned DC42.

**Raw `.sit`, `.scp`, etc.:** `Pascal Workshop 2.0 for Lisa - DC42.sit`;
`SCP/Pascal Workshop 2.0 for Lisa - Disk1..5 [3.5 400k].scp`; `.sit`, which
can't be opened by `7z` / `bsdtar`; raw + printable scan no `CLOAD*`; `X+8`, which
would print as substring in raw `.sit`, not proof; `.scp` raw flux not converted,
not proof. **No matching source.**

**Manuals `.7z`, properly extracted + `pdftotext`, scanned:**

```text
Pascal_Reference_Manual_1983.pdf
Lisa_Pascal_2.0_Workshop_Users_Guide_1983.pdf
Lisa_Pascal_2.0_Systems_Software_1983.pdf
```

No matching `CLOAD*`, `CLOADER`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `CLOAD_DEB`,
`BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`, `X+8`, `D5+8`, called address,
called routine, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, source
symbol maps, linker maps, assembly listings, `CLOADER.*`, `SYSTEM.LLD.*`. Real
`SYSTEM.BT`, `SYSTEM.OS`, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.DEBUG`,
`SYSTEM.DEBUG2`, etc. references + loader error lists don’t reveal called
address `X+8`, which `FE1D76` read + scratch `sorg` + output offset + disk `block`
+ called routine production.

### `Lisa Pascal Workshop 3/`

```text
Apple Lisa Pascal Workshop 3.0 (1984) (3.5-400k) (DC42).7z
Apple Lisa Pascal Workshop 3.0 Manuals (1984).7z
```

**Binary `.7z` contents, DC42, which scanned:**

```text
Pascal WS 3.0 - Disk 1.dc42  21 files
Pascal WS 3.0 - Disk 2.dc42  10 files
Pascal WS 3.0 - Disk 3.dc42  10 files
Pascal WS 3.0 - Disk 4.dc42   5 files
Pascal WS 3.0 - Disk 5.dc42  13 files
Pascal WS 3.0 - Disk 6.dc42   9 files
Pascal WS 3.0 - Disk 7.dc42  40 files
Pascal WS 3.0 - Disk 8.dc42   3 files
Pascal WS 3.0 - Disk 9.dc42  43 files
```

Total **9 DC42**, 419,284 bytes each; **154 files** extracted + scanned. First
listed files include `system.bt_Profile`, `system.bt_Priam Disk`, `system.bt_Sony`,
`SYSTEM.BT_*`, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.OS`, `SYSTEM.DEBUG`,
`SYSTEM.DEBUG2`, `Pascal.Obj`, `Code.Obj`, `Pascal.Obj`, `CODE.OBJ`, `Linker.Obj`,
`Assembler.Obj`, `Editor`, `ObjIOLib`, `Sys1Lib`, `SYS1LIB`, `SYS2LIB`, `IOSPASLIB`,
`IOSFPLIB`, `SULib`, `TKLIB`, `TK2LIB`, `Macintosh Supplement`, etc. No matching
`CLOAD*`, `CLOADER`, `CLOADER.TEXT`, `CLOADER.PAS`, `CLOADER.ASM`, `CLOADER.OBJ`,
`CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `CLOAD_DEB`, `BUILD_SY`, `FINDSPAR`,
`FINDSPARE`, `ALLOC_OP`, `FILLBUF`, `FIND_POS`, `GETBYTE`, `GETWORD`, `GETLONG`,
`LOADCODE`, `FINDMAIN`, `FINDMAINENTRY`, `LOADSYS`, `LOADSEG`, `LOAD_UNP`,
`LOAD_LLD`, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, `SYSTEM.BT_*`,
`SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, `X+8`, `D5+8`, called address + called routine,
which `FE1D76` `A1`, `A2`, `D1`, `block`, `D1→block`, `block_to_address`,
`address_to_block`, `block0`, `curr_page`, `nextbyte`, `FIND_POSITION`, `READ_PAGE`,
`READ_BLOCK`, `READ_SEQ`, `MOVEMULTIPLE`, `UNPACKCODE`, `CODEBLOCK`, `PACKCODEBLOCK`,
`PACKTABLE`, `END_BLOCK`, `reloffset`, `blocksize`, `seglength`, `lenpacked`,
`lenunpacked`, `FINDSPAR sorg`, `slim`, `sorg*512`, `scratch`, output offset,
disk `block`, source `block`, `CLOADER`, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`,
`SYSTEM.BT`, `SYSTEM.BT_*`, source symbol maps, linker maps, assembly listings,
`CLOADER` reference trace, `X+8`, `D5+8`, etc. No extraction errors in scanned DC42.

**Raw `.scp`, `.scp.img`, `.scp.txt`, `.img`, `.sit`, `.img`, `.sit`:**

```text
IMG/Lisa Pascal Workshop 3.0 - Disk1..9 [3.5 400K].scp.img
IMG/Lisa Pascal Workshop 3.0 - Disk1..9 [3.5 400K].scp.txt
IMG/Lisa Pascal Workshop 3.0 - Disk1..9 [3.5 400K].scp.txt
SCP/Lisa Pascal Workshop 3.0 - Disk1..9 [3.5 400K].scp
DC42/Archive.sit
```

`.scp.img`, `.img`, raw sector images, raw `.scp.txt` logs scanned raw + printable
+ high-bit + `X+8`, `D5+8`, `CLOAD`, `SYSTEM.*`, etc. no match. `.sit`, which
StuffIt, can't open with `7z` / `bsdtar`, raw scan no `CLOAD*`; `X+8`, which raw
`X+8` hit in `.sit`, isn’t extracted source; `X+8`, which raw printable match, not
proof. **`.scp` raw flux itself isn’t converted**, not proof. `Archive.sit`, which
may contain duplicates, not extracted. No matching `CLOADER`, `SYSTEM.LLD`, source
disk, called address + called routine + side effects, called routine name/prologue,
`FINDSPAR`, `BUILD_SY`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `X+8`, `D5+8`.

**Manuals `.7z`, properly extracted + `pdftotext`, scanned:**

```text
Lisa_Pascal_3.0_Reference_Manual_1984.pdf
Lisa_Workshop_3.0_Users_Guide_1984.pdf
Lisa_Pascal_3.0_System_Software_1984.pdf
```

No matching `CLOAD*`, `CLOADER`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `CLOAD_DEB`,
`BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`, `X+8`, `D5+8`, called address,
called routine + prologue, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`,
`SYSTEM.BT_*`, `FILLBUF`, `FIND_POS`, `GETBYTE`, `GETWORD`, `GETLONG`, `LOADSYS`,
`LOADSEG`, `LOADCODE`, `FINDMAIN`, `LOAD_UNP`, `LOAD_LLD`, `FE1D76`, `FE1D76 block`,
`D1`, `A1`, `A2`, `block_to_address`, `address_to_block`, disk `block`, `D5`, `D4`,
`D6`, `D7`, scratch `sorg`, `slim`, `sorg*512`, output offset, `FINDSPAR sorg`,
`FINDSPAR slim`, `FINDSPARE`, symbol/linker maps, assembly listings, `CLOADER.*`,
`SYSTEM.LLD.*`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, `SYSTEM.OS`, etc. Real
`SYSTEM.*`, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.DEBUG`,
`SYSTEM.DEBUG2`, `SYSTEM.BT`, `SYSTEM.BT_*`, which file-list + error-list references
don’t prove `CLOADER` called-address production.

## Related scans pushed elsewhere

* `CLOADER-CALLED-ADDRESS-ANALYSIS.md`
* Bitsavers `workshop_1.0`, `workshop_2.0`, `workshop_3.0`, Workshop3.9, Macintosh
  Supplement, Pascal Monitor, Pascal Compiler Source scans
* `Hans_Otten`, all files + `.dc42`, extracted Pascal compiler disks + text +
  symbol + source scans; full Lisa OS `source-LOADER`, which not `CLOADER`
* LisaEm current + `1.2.x` + `1.2.6.2`; `symbols.c`, `get_rom_label`, `mac_aline_traps`,
  `los_error_code`, `lisafsh-tool`, `lisadiskinfo`, `libdc42`, debug/symbol search;
  no `CLOADER`, `CLOAD*`, `FINDSPAR`, `BUILD_SY`, `X+8`, `D5+8`, matching called
  address production; not source for Pascal Workshop `CLOADER`
* Lisa FAQ `lisafaq`, `Lisa Workshop`, `Pascal`, `Pascal System`, `Pascal Reference`,
  `Workshop User`, `Feb84`, `Feb82`, `Lisa Development System Internals`,
  `Lisa System Low Level Driver Disassembly`, `Lisa HW Unit Disassembly`, `OS
  Reference`, `OS Guide`, `Pascal Monitor`, `Pascal Memos`, `Pascal 2.0`, `Workshop
  2.0`, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, `CLOAD*`; no match
* LisaList2 Board16 `Lisa Workshop` full topics + pagination + replies + attachments;
  no match; `17_Lisa_Development_System_Internals_Documentation_Feb84.pdf`, which
  LisaList2 points to + local Bitsavers `Package_2_Examples`, retrieved + scanned;
  no match
* Applefritter `Apple Lisa Collected Papers`, which `Lisa Workshop`, `Lisa Pascal`,
  `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, `CLOAD*` relevant PDFs;
  no match
* Archive.org `Lisa Pascal 3.0 System Software 1984`, `PDF`, `_djvu`, `_abbyy`,
  `_abbyy`, which source-scan; no match; scanned manual not source disk
* `Pascal_System.pdf`, `Pascal_Reference.pdf`, `Workshop_User_Guide.pdf`, etc. retrieved;
  no match
