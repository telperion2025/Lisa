# Switchboard: a terminal for the Lisa, and a modem on its serial port

Switchboard is the second of the original native Lisa apps (after
Darkroom): a VT100 terminal for the Office System, for logging in to a
Mac or any other computer through the Lisa's serial port. As on a real
Lisa in 1984, the Lisa only ever talks to a serial port; what is on the
other end of the cable is the emulator's business.

## The emulator side: what is plugged into the serial ports (done, tested)

`lisarun --port-b SPEC` (and `--port-a`, settings keys `port-b` and
`port-a`; the window's menu toggles a modem on and off) plugs a host
device into the Z8530 (`pascal/src/seriallink.pas`):

| SPEC | What it is |
|---|---|
| `modem` | a Hayes-style modem that dials out over the internet, like the WiFi modems people use with old computers today |
| `tcp:HOST:PORT` | a null-modem cable straight to a TCP port |
| `exec:COMMAND` | a cable to COMMAND, run in a pseudo-terminal with TERM=vt100, 80 x 24 (`exec:ssh me@mac.local`, `exec:bash -l`) |
| `loop` | a loopback plug |

The modem's commands:

| Command | What it does |
|---|---|
| `ATDT host[:port]` | a TCP call, port 23 (telnet) by default. The bytes pass unchanged, so the Lisa speaks telnet itself |
| `ATDS [user@]host[:port]` (or `ATD ssh user@host`) | ssh to the host, run by the host's own `ssh` in a pseudo-terminal: the modem is a terminal server that does the encryption, which no 68000 could. Password and host-key prompts appear on the Lisa's screen |
| `ATH`, `ATZ`, `ATE0`/`ATE1`, `ATI`, `AT` | hang up, reset, echo off/on, information, OK |
| `+++` (a second's quiet either side) | back to command mode; `ATO` returns to the call |

Answers are `OK`, `CONNECT 9600`, `NO CARRIER` and `ERROR`. A dial string
may only hold the characters of a host name, user name and port, so
nothing typed on the Lisa reaches the host's shell as anything else.

In the SCC (`scc.pas`): bytes from the link arrive one character time
apart (about 9600 baud) while the receiver is on, the receive FIFO is
empty and DTR is on (the OS's RS-232 driver drops DTR when its type-ahead
buffer is full, so nothing is lost); DCD shows the carrier; RR3 shows
receive interrupts; and the zero count external/status interrupt, which
the OS's `RESTORE` asks for when a transmit interrupt was lost, is
modelled (LISA_OS `source-rsASM`, `RESTORE` and `MODEM`). Port B's DSR
reads ready through CTS, as the driver expects (`xmtzrr0 = $20`).

`make scclinktest` (32 checks): the modem's commands, a TCP call both
ways with telnet bytes passing unchanged, the far end hanging up (NO
CARRIER, carrier off), a refused call, a command in a pseudo-terminal,
the loopback plug, receive and zero count interrupts, DTR and the
receiver holding bytes back.

## The Lisa side: Switchboard (built and tested)

Sources: `apps/switchboard/` (USWBD, USWBD2, MSWBD, PSWBD, XSWBD; about
1,300 lines of Clascal on the ToolKit 3.0). Tool number 211.

- **The serial port** is opened through the OS as LisaTerminal does
  (`MOUNT '#10#2'`, `OPEN '-#10#2-xxx'`, `DEVICE_CONTROL`): 8 bits with no
  parity and bit 7 kept (telnet needs byte 255), 9600 baud, reads that do
  not wait, DTR handshake on a 2K type-ahead buffer. Reads happen in the
  window's `IdleContinue`, which the ToolKit calls whenever no event is
  waiting. Connection > Use Serial Port A / B, Open Serial Port Again.
- **The screen** is 80 x 24 with 96 lines of history above it, scrolled
  with the panel's scroll bar, kept in the document (so it is there when
  the document is opened again). Text is Modern 12 pitch (`p12Tile`).
- **VT100**: cursor movement and addressing (CUU/CUD/CUF/CUB, CUP, HVP,
  CHA, VPA, CNL, CPL), erase in display and line, insert and delete lines
  and characters, scrolling regions (DECSTBM), index and reverse index,
  save and restore cursor, bold, underline and inverse (SGR 0, 1, 4, 7,
  22, 24, 27; colours ignored), the cursor key mode, autowrap and cursor
  visibility (DECCKM, DECAWM, DECTCEM), cursor position and device status
  reports, device attributes (as a VT100 with AVO). UTF-8 characters show
  as `?`.
- **Telnet** (RFC 854) is done on the Lisa: it answers DO TTYPE with
  WILL and sends VT100 when asked, DO NAWS with its size (80 x 24),
  accepts WILL ECHO and WILL SGA, refuses the rest, and doubles byte 255.
  It is on for a call dialled with ATDT and off for ATDS (Switchboard
  watches the line typed and the modem's CONNECT and NO CARRIER), or
  forced on or off from the Connection menu.
- **Keys**: Apple and a letter is Control (Apple-C is Control-C), as in
  this project's Xenix; Clear is Escape; the arrow keys send VT100 cursor
  keys; Backspace sends Delete (or Control-H, a menu choice); Return sends
  CR, CR NUL in telnet, or CR LF. Terminal > Apple Key Is Control can be
  turned off to get the menus' Apple keys back.
- Terminal > Clear Screen, Reset Terminal, Local Echo; Connection > Hang Up
  sends `+++` and `ATH` with the guard times.

## Building it (done on the Mac, 2026-12-12)

1. `scripts/install-toolkit-dev.sh`, as for Darkroom. The Workshop and
   ToolKit disks must be writable files: lisarun write-protects a
   read-only image, and the Workshop's installer then stops with 10707
   ("Cannot initialize the File System volume"). An rsync mirror of
   bitsavers keeps them read-only, so `LISA_BITS=folder` points the
   scripts at writable copies.
2. `scripts/tk-placeholders.sh SWBD build/toolkit-dev.img build/switchboard-base.img`
   copies UBOXER2, UBOXER, PBOXER, MBOXER and XBOXER to the five SWBD
   names in the Workshop's FILE-MGR, then powers off (about 40 s).
3. `scripts/tk-build.sh apps/switchboard SWBD build/switchboard-base.img build/sw.img`
   (about 3 minutes): "Compilation complete - no errors found. 2250
   lines", `{T211}OBJ` linked, and "Switchboard" installed.

What the compiler and the first runs needed:

- **`ClosePort`** is QuickDraw's (error 100, declared twice; then 124 at
  each call): the procedure is now `ShutPort`.
- **Error 813**, unsafe use of a handle, for every `SELF.curRow :=
  Clamp(...)`: a function's result goes to a local first, as Darkroom
  found.
- **Range error in `DrawRange`** (the debug ToolKit checks ranges, and
  stops in LisaBug): `WHILE (c < swCols) AND (scr.attrs[row, c] = a)`
  reads column 80, because Lisa Pascal evaluates both sides of AND. The
  loop tests the end first now.
- **The window showed the history**, not the screen: it scrolled only
  far enough to show the screen's top line. It now keeps the cursor's
  line in view whenever the far end writes or the cursor moves, as a
  terminal does, and leaves the scroll bar alone otherwise.
- "The serial port is not open" was said at every key; now at Return.

And one in the emulator: **the Lisa would not start with the modem
plugged in** (boot ROM error 56, RS-232 port B). The ROM's self-test puts
channel B in local loopback (WR14 bit 4) and sends 256 bytes (RM248.S
SETSCC, LPTEST); the SCC still passed them to the modem and took the
modem's echo into the receiver. In local loopback the receiver now hears
only its own transmitter and the link is cut off; `scclinktest` checks it
with a modem attached (2 new checks).

## Setting up the Lisa: Preferences

The OS loads a serial driver only for a port with a device connected, so
on a fresh Office System `OPEN '-#10#2-xxx'` fails with 946 ("Pathname
invalid or no such device"), as LisaTerminal would. In Preferences:
Connect Devices, Serial B Connector, **Serial Cable** (LisaTerminal's
check wants driver 32 on port B; the modem driver is for port A only).
Switchboard reports the error code on its screen if the port will not
open, and Connection > Open Serial Port Again retries.

## Tested

`scripts/switchboard-test.sh` does the whole run on a copy of
`build/sw.img` with `--port-b modem` and `scripts/vt-test-server.py`
(about 3 minutes): Office System, Preferences as above, Internal Hard
Disk, tear off Switchboard Paper, open it, `ATDT 127.0.0.1:2323`, type
`hello lisa`. Passed:

    ok   WILL TTYPE
    ok   WILL NAWS
    ok   NAWS 80x24
    ok   DO ECHO
    ok   DO SGA
    ok   TTYPE VT100
    ok   CPR 9;19
    ok   LINE hello lisa

![Switchboard opened, the port open](2026-12-12-switchboard-start.png)

![The VT100 test page over telnet, and a typed line](2026-12-12-switchboard-telnet.png)

The test page draws as it should: bold, underlined, inverse and bold
inverse text, the erase to end of line, and the scrolling region with
"region line 3" deleted and a line inserted at the top.

Not tested: **ssh** (`ATDS`), because Remote Login is off on the Mac it
was tested on; the modem runs ssh in a pseudo-terminal, which `scclinktest`'s exec checks cover.

## Still to do

- The default window (the ToolKit's 10, 40, 640, 290) shows about 19 of
  the 24 lines and 76 of the 80 columns; the scroll bars reach the rest,
  and the window can be made larger. A larger stationery rectangle at
  install time (XSWBD) would show it all.
- Hang Up (+++ ATH) and the Terminal menu's settings have not been tried
  on the Lisa.
- It is built against the debug ToolKit (a Debug menu, and LisaBug on a
  range error), as TK/MAKE does by default.
