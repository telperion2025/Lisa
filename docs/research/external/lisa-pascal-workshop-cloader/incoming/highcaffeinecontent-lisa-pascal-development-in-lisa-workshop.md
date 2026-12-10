# Lisa Pascal Development in Lisa Workshop

- **Source URL:** https://www.highcaffeinecontent.com/blog/20140527-Lisa-Pascal-Development-in-Lisa-Workshop
- **Retrieved:** 2026-12-10
- **Original publication date:** May 27, 2014
- **Author:** Steven Troughton-Smith / High Caffeine Content

## Content

Tonight’s project: learn how to write code that runs on Apple’s LisaOS. In this piece, I am using Lisa Office System 3.1, with Workshop 3.0.

**Getting Started**

Lisa’s development environment is Workshop, though insert the disks into your running Lisa/emulator and you’ll find they can’t be read by the OS - this is no mistake: you have to boot from the Workshop disk 1 and install it to your hard disk, effectively creating a dual-boot environment.

Boot into Workshop, and you’re greeted with a text-based UI. Virtually everything you do in this environment works like this (except for the text editor, thankfully).

Pressing a letter on the keyboard will open the corresponding named option onscreen. Open Edit with ‘E’.

**The Sample App**

Write a simple Hello World Pascal app. In Edit’s File menu, choose Tear Off Stationery, and hit enter. Save & Continue, name it `LisaTest`; `.TEXT` extension is automatically added. Sample app uses QuickDraw to display text.

**Compiling**

Press `P`. Type the name of the file (extension automatically implied), give it nothing for a list file, leave output file `.OBJ`.

**Linking**

Press hidden `L`. Need input OBJ + libraries. Lisa Pascal 3.0 Reference Manual has complete listing + description of all Workshop files + libraries appendix. Example libraries: `sys1lib`, `iospaslib`, `qd/support`. `qd/support` QuickDraw interface not installed on hard disk by default; copy all files from disks 7-9 using FILE-MGR. Copy syntax `-#13-` → `=`; replace `13` with inserted disk number. Eject disks in Editor.

Linker input + output name, don’t overwrite compiled Pascal OBJ.

**Running**

Press `R`, app name `LisaTestApp`, `.OBJ` implied.

**Installing**

Copy `LisaTestApp.OBJ` to `{T*}Obj`, replace `*` with unused high Tool number, e.g. `{T1337}Obj`. Use `InstallTool`, chosen Tool ID. Reboot into Lisa Office System; installed tool icon. Office System installed tool needs boilerplate windows/menus etc.

**Related tutorials**

- Lisa Toolkit Self-Paced Training, Apple 1984: http://www.bitsavers.org/pdf/apple/lisa/toolkit_3.0/Package_2_Examples/04_Lisa_Toolkit_Self-Paced_Training.pdf
- `steventroughtonsmith/LisaOSToolKitSample`: https://github.com/steventroughtonsmith/LisaOSToolKitSample
- Lisa Em: https://lisa.sunder.net

**No matching evidence found in article:** `CLOADER`, `CLOADSEG`, `CLOAD_UNP`, `CLOAD_LLD`, `CLOAD_DEB`, `BUILD_SY`, `FINDSPAR`, `FINDSPARE`, `ALLOC_OP`, `X+8`, `D5+8`, `SYSTEM.LLD`, `SYSTEM.UNPACK`, `SYSTEM.OS`, `SYSTEM.BT`, called-address production, `CLOADER` source, `SYSTEM.LLD` source, called routine prologue, scratch `sorg`, `slim`, `sorg*512`, `FE1D76`, `FILLBUF`, `FIND_POS`, `GETBYTE`, `GETWORD`, `GETLONG`, `memcpy`, disk `block`, output offset, linker maps, symbol maps.
