# 2026-12-11: master tool disks, the first copy and the serial number

Follow-up to the open item in `2026-12-11-lisalist-lisa1-extras.md`: on
the Lisa 1, the Office System 1.0 installer stalled after Copy at "The
Lisa is about to make the first copy of LisaDraw", and the next key or
click stopped the copy with "The complete contents of the diskette could
not be copied".

**Result:** fixed. The emulated Lisa had serial number 0. It now has a
non-zero one (01234567 unless `lisarun --serial` gives another), and
LisaDraw Master installs onto the ProFile from the Lisa 1 installer.
After a start-up from the ProFile, LisaDraw, LisaDraw Paper and LisaDraw
Examples are there, and a sheet torn off LisaDraw Paper opens in
LisaDraw.

![The ProFile after installing LisaWrite and LisaDraw, listed by date](2026-12-11-lisa1-lisadraw-installed.png)

![LisaDraw running on the Lisa 1, from the copy on the ProFile](2026-12-11-lisa1-lisadraw-running.png)

## Cause

The "idle" after Copy was not a wait for the hardware. A trace of the
stall shows the desktop process in the alert manager's button loop:
drawing an alert's buttons, then polling the keyboard queue
(LibHW KeybdEvent, TRAP 5 call 58) and yielding, until an event in the
alert's folder arrives. The alert it was waiting on was drawn again over
the first one, with the same text, so the screen did not change.

The 3.x source shows why it asks twice (`APPS/APDM/APDM-DOC.TEXT`,
DeflowerMasterTool, and its caller): after Copy it stamps each `obj` file
of the tool with `Protect(err, path, TRUE, machineNum)`, where
`machineNum` comes from `Get_Serial_No`, and then looks the tool up
again. A master whose `machine_ID` is 0 is a first copy still to be made.
`Get_Serial_No` returns the number the loader read with `SERNUM` from the
video state PROM (`OS/source-SERNUM.TEXT`, `source-LOADER.TEXT`). The
emulator's PROM stream decoded to 0 (all-zero digits with a matching
checksum), so the stamp was 0 and the tool was still an untouched master:
the desktop asked again, and the next key press counted as the answer
to that second alert, which cancels the copy.

With serial number 0 Office 1.0 does not even write the stamps: the 5
writes to the LisaDraw disk seen before only came after the key press.
With a non-zero number, 54 sectors are written to the LisaDraw disk right
after Copy, about 1100 are read from it, and the installer then asks for
another diskette.

## The serial number

`lisaio.pas` `InitSerial` now builds the 112-bit stream from an 8-digit
number, as `SERNUM` reads it: two halves of 6 data bytes and the sync
byte `$FF`; nibbles 12-19 are the BCD digits (the number is digits 1-3
times 65536 plus digits 4-8; only 16 bits of the second part are kept);
nibbles 20-22 are a BCD checksum, the sum of nibbles 0-19 plus nibble 23.
The default, digits 012 and 34567, is made up [TBD: a real machine's
number]. The boot ROM's own check (RDSERN) is the same sum with the sync
nibbles counted, so the self-tests still pass.

`lisarun --serial N` (0-99999999) sets it. A hard disk whose master tools
were copied by an earlier lisarun has them stamped for machine 0, so
`--serial 0` keeps such a disk as it was.

`pascal/tests/serialtest.pas` (`make serialtest`, part of `make test`)
reads the stream as `SERNUM` does and checks the default, 0, 99965535 and
10000001.

Ruled out on the way: the VIA shift register (LibHW from 1984 reads SR in
mode 010 to set IFR bit 2 and later enables it "to cause interrupt
immediately"; the emulator does not model that, but Office 1.0 does not
use it here), the length of the click on Copy, and holding the button.

## Scripts

`scripts/install-office1-lisa1.sh` takes a master tool disk as
`master:PATH` and clicks Copy when the installer asks. The start-up from
the ProFile is now in two runs: the first saves the desktop, and the
script finds the ProFile icon by its label (the desktop places it
differently depending on what was installed: 660,342 with no extras,
660,299 with LisaWrite and LisaDraw, 690,318 before), then the second
opens it there, makes the window full size and lists it by date
(View, Chronological), because the desktop puts a master tool's icons
outside the window. When the last extra is a master tool, it tears off a
sheet of its stationery and opens it (`build/office1-tool.pbm`).

## Checks

- `scripts/install-office1-lisa1.sh ~/tw build/office1-hd.img
  ~/tw/t046_Lisa_Write.dc42 master:$HOME/tw/t021_Lisa_Draw.dc42`:
  installs both, powers off, starts up from the ProFile, LisaDraw opens,
  powers off.
- The same with no extras: passes.
- Lisa 2: `scripts/install-office.sh`, `scripts/install-office-apps.sh`
  (all seven tools, six of them first copies of masters) and
  `scripts/check-office-daily.sh` pass with the new serial number.
- `make test`: CPU vectors, fdctest, profiletest, serialtest and the
  Python tests pass.
