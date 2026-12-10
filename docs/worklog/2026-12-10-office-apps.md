# 2026-12-10: the Office System applications

## Result

LisaWrite, LisaCalc, LisaDraw, LisaGraph, LisaList, LisaTerminal and
LisaProject install from their TOSEC diskettes onto the Office System
ProFile, with their stationery pads, and each one opens a new document.
LisaWrite and LisaCalc take typed text (`2026-12-10-apps-lisawrite.png`,
`2026-12-10-apps-lisacalc.png`); the others open with their own menus and
windows (`2026-12-10-apps-draw-graph-list-project.png`,
`2026-12-10-apps-lisaterminal.png`). The hard disk afterwards:
`2026-12-10-apps-installed.png`.

LisaGuide is not installed: inserted at the desktop it says it runs only by
starting up from its own diskette.

## Emulator changes

- Bus error frames for TST (`m68k.pas`). Lisa Pascal starts each procedure
  with a stack probe, `TST.W -n(A7)`. When the probe falls below the stack
  segment's limit, the OS's BUS_ERR handler grows the stack and re-runs the
  probe after backing the pushed PC up by 2, so on the 68000 the pushed PC
  is the word after the opcode. We pushed the PC after the displacement,
  so the OS resumed in the middle of the instruction (the displacement
  $DEC8 ran as `ADDA.W A0,A7`), and the desktop died with "technical
  difficulties" 1033/21 (bus error) the first time a copy needed a deeper
  stack. The pushed PC for a data fault in a TST is now the opcode + 2.
- Power off (`cops.pas`, `machine.pas`). A COPS command `$2x` with the set
  (bit 3) and p (bit 2) bits clear turns the power off (LibHW MACHINE
  PowerDown sends $20 or $21, PowerCycle $23). The run stops there, so the
  ProFile image is saved after a clean shutdown and the next start-up does
  not offer to check the disk.
- Input scripts take a `power` event (the soft power button).
- `scripts/lisa-type.py` prints key events that type a string (Final US
  layout, LIBHW LEGENDS.TEXT). Keys are held for 30000 steps; holding them
  for 400000 made the OS repeat each one.

## How tools are installed

On the Lisa, dragging an icon to another disk moves it. A tool that is a
master copy can't be moved ("This is the master copy of LisaCalc. It cannot
be moved to a different disk"), so the script duplicates it (File/Print,
Duplicate) and drags the duplicate to the hard disk. The desktop then asks
to make the first copy, which ties the tool to this Lisa's serial number,
and the script clicks Copy. The LisaWrite tool on the TOSEC disk is not a
master and is moved as it is. The stationery pads are moved too; a new
document comes from File/Print, Tear Off Stationery, then Open.

`scripts/install-office-apps.sh` does all of this on a copy of
`build/office-hd.img` (about 2.1G steps, three minutes) and powers the Lisa
off at the end. `scripts/install-office.sh` now also powers off after its
start-up, so its image is clean.

## Checks

- `make test`: CPU vectors 0 failed, fdctest, profiletest, Python 235
  passed and 6 skipped.
- `make lockstep STEPS=8000000`: traces identical.
