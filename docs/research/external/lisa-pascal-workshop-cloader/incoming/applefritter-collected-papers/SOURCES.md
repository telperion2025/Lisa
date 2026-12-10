# Applefritter “Apple Lisa Collected Papers” retrieved references

- **Root index:** https://www.applefritter.com/content/apple-lisa-collected-papers
- **Retrieved:** 2026-12-10
- **Root scratch saved elsewhere in research scans; retrieved PDFs + extracted text stored here.**

Artifacts retrieved from `https://www.applefritter.com/files/2018/09/10/...`, with `pdftotext -layout` output `.txt`:

## Pascal Workshop / Lisa Pascal

- `LisaReviewWorkshopDTC.pdf` / `.txt` — **Lisa Workshop Review**, `/content/lisa-workshop-review`, `LisaReviewWorkshopDTC.pdf`
- `LisaReviewPascalDTC.pdf` / `.txt` — **Lisa Pascal Review**, `/content/lisa-pascal-review`, `LisaReviewPascalDTC.pdf`
- `LisaWSUserGuideIntro.pdf` / `.txt` — **Lisa Workshop User’s Guide (Introduction)**, `/content/lisa-workshop-user%E2%80%99s-guide-introduction`, `LisaWSUserGuideIntro.pdf`
- `LisaWSHaynesMemo.pdf` / `.txt` — **Lisa Workshop A4 Release Memo**, `/content/lisa-workshop-a4-release-memo`, `LisaWSHaynesMemo.pdf`
- `LisaEnvironments.pdf` / `.txt` — **Development Environments on the Lisa**, `/content/development-environments-lisa`, `LisaEnvironments.pdf`
- `LisaDevelopEnvironments.pdf` / `.txt` — **Lisa Development Environment Charts**, `/content/lisa-development-environment-charts`, `LisaDevelopEnvironments.pdf`

## Lisa OS + boot + drivers + memory

- `LisaBootROMListing.pdf` / `.txt` — **Lisa Boot ROM Listing**, `/content/lisa-boot-rom-listing`, `LisaBootROMListing.pdf`
- `LisaBootROMInfo.pdf` / `.txt` — **Lisa Boot ROM Information**, `/content/lisa-boot-rom-information`, `LisaBootROMInfo.pdf`
- `LisaBootROMAsmListIntro.pdf` / `.txt` — **Lisa Boot ROM Modification History**, `/content/lisa-boot-rom-modification-history`, `LisaBootROMAsmListIntro.pdf`
- `LisaBootROMStartupTests.pdf` / `.txt` — **Lisa Boot ROM Automatic Startup Tests**, `/content/lisa-boot-rom-automatic-startup-tests`, `LisaBootROMStartupTests.pdf`
- `LisaOpSysIntro.pdf` / `.txt` — **Lisa Operating System Reference Manual (Introduction)**, `/content/lisa-operating-system-reference-manual-introduction`, `LisaOpSysIntro.pdf`
- `LisaDeviceDriverManual.pdf` / `.txt` — **Lisa Device Drivers Manual**, `/content/lisa-device-drivers-manual`, `LisaDeviceDriverManual.pdf`
- `LisaMemMgrMalloy.pdf` / `.txt` — **Lisa Development Memo: Standard Memory Storage Manager**, `LisaMemMgrMalloy.pdf`
- `LisaFilerInterface.pdf` / `.txt` — **Lisa Development Memo: Integrating with the Filer (Desktop Manager)**, `LisaFilerInterface.pdf`
- `LisaMemMgrTesler.pdf` / `.txt` — **Lisa Development Memo: Memory Usage Standards**, `LisaMemMgrTesler.pdf`
- `LisaMemoPerformance.pdf` / `.txt` — **Lisa Development Memo: Software Performance Checklist**, `LisaMemoPerformance.pdf`

## Scan result

Scanned extracted text + raw PDF + PDF-rendered text for matching `CLOADER`, `CLOAD`,
`CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `CLOAD_DEB`, `CLOADER.TEXT`, `CLOADER.PAS`,
`CLOADER.ASM`, `CLOADER.OBJ`, `BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`,
`FILLBUF`, `FIND_POS`, `GETBYTE`, `GETWORD`, `GETLONG`, `LOADSYS`, `LOADSEG`,
`LOADCODE`, `FINDMAIN`, `LOAD_UNP`, `LOAD_LLD`, `SYSTEM.LLD`, `SYSTEM.UNPACK`,
`SYSTEM.OS`, `SYSTEM.BT`, `SYSTEM.BT_*`, `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, `X+8`,
`D5+8`, called-address production, called routine prologue, `X`, `D4`, `D5`, `D6`,
`D7`, `FINDSPAR sorg/slim`, `sorg`, `slim`, `sorg*512`, `FE1D76`, `FE1D76 block`,
`D1`, `A1`, `A2`, disk `block`, `block_to_address`, `address_to_block`, output
offset, scratch output, symbol maps, linker maps, assembly listings, `CLOADER`
reference traces, `SYSTEM.LLD` source, Pascal Workshop source disks.

No matching **`CLOAD*`**. Real Lisa OS `SYSTEM.LLD`, `SYSTEM.OS`, `SYSTEM.UNPACK`,
`SYSTEM.BT_*`, `SYSTEM.DEBUG`, `SYSTEM.DEBUG2`, `SYSTEM.LLD`, `SYSTEM.OS`,
`SYSTEM.UNPACK`, `SYSTEM.BT`, `FILLBUF`, `FIND_POS`, `GETBYTE`, `GETWORD`,
`GETLONG`, `LOADSYS`, `LOADSEG`, `LOADCODE`, `FINDSPARE`, `ALLOC_OP`, `FINDPOS`,
`GetBytes`, `FindSync`, `GetBits`, `FindSparse`, `FillBufr`, `LoadSeg`, `LoadSys`,
`LoadCode`, `FindMain`, etc. name collisions inspected separately; don’t misreport.
**Incidental boot-ROM `GetBytes`, `GetBits`, `FindSync`, Lisa OS `FILLBUF`, etc.
aren't Pascal Workshop `CLOADER`.** No source conclusion drawn from raw PDF `X+8`
substring false positives; extracted text has no match.