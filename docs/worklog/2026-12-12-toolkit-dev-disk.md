# 2026-12-12 - a ToolKit development disk

Groundwork for writing original native Office System applications: a
ProFile with the Office System 3.0, the Workshop 3.0 and the Lisa ToolKit
3.0, on which the Workshop compiles, links and installs a ToolKit tool.

## The disk

`scripts/install-toolkit-dev.sh` (about 4 minutes) makes
`build/toolkit-dev.img`:

1. the Office System (`install-office.sh`);
2. the Workshop installed over it with **Don't Erase**. The order matters.
   The Office System's installer replaces SYS1LIB, IOSPASLIB, SYS2LIB and
   the rest with packed copies (SYS1LIB.OBJ 126,976 bytes against the
   Workshop's 275,968) and its own 4,608-byte INTRINSIC.LIB. With the
   ToolKit's INTRINSIC.LIB on top of those the disk no longer starts up
   (double bus fault after about 570 blocks). Installed the other way
   round, the Workshop's full libraries stay and the Office System runs
   with them;
3. the five ToolKit disks, each by its own `*Install` exec file run from the
   Workshop with every default answer, then unmounted (FILE-MGR U, `TKn`);
4. `InstallTool.Obj` copied from Workshop disk 8 (`-LOWER-`), which
   `TK/MAKE` runs to put a built tool on the desktop;
5. Workshop Quit, then `Power_off`, so the disk is left clean.

The start-up shows the Environments window (Office System, Workshop).

## Building a tool

From the Workshop, `R` then `<TK/MAKE(BOXER)` compiles UPALETTE, UBOXER and
MBOXER, links `{T201}OBJ` and installs tool 201: Boxer and Boxer Paper
appear in the Internal Hard Disk window. The whole build takes under 300M
steps (about 30 s at turbo speed).

Double-clicking Boxer Paper tears off a new document ("Boxer Paper 12/12")
and leaves its name selected for typing; a further double-click on the new
document opens it, and Boxer starts with its own menus (Page Layout,
Arrangement, Shades, Splits, Debug: the debug ToolKit library):

![Boxer running](2026-12-12-boxer-running.png)

## Tools

- `scripts/lisafs.py` reads the volume: `ls` walks the catalog B-tree from
  the MDDF's root page (nodes are four pages chained by their tags' forward
  links; nonleaf records are a child page and a key, leaf records a 36-byte
  key and the entry), `get` copies a file out through its s-list entry and
  small file map, and `put`/`puttext` overwrite an existing file's data
  pages in place.
- `scripts/lisa-script.py` turns a short spec (`type`, `wait`, `insert`,
  `screen`, `ws`) into a lisarun input script.
- `install-workshop.sh` falls back to the bitsavers images of Workshop disks
  3-6 when the TOSEC zip is absent.
