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

`make scclinktest` (30 checks): the modem's commands, a TCP call both
ways with telnet bytes passing unchanged, the far end hanging up (NO
CARRIER, carrier off), a refused call, a command in a pseudo-terminal,
the loopback plug, receive and zero count interrupts, DTR and the
receiver holding bytes back.

## The Lisa side: Switchboard (written, not yet compiled)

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

## Not yet done: building it

This session had no network route to bitsavers or archive.org, so there
were no ROMs or disks: Switchboard is written to the ToolKit's interfaces
as Darkroom and the Clock sample use them, but it has not been through
the Pascal compiler. In a session with the disks (the "Apple Lisa
emulation" cloud environment allows bitsavers.org and archive.org):

1. `scripts/install-toolkit-dev.sh`, as for Darkroom.
2. Placeholders: in the Workshop's FILE-MGR copy UBOXER2 to USWBD2,
   UBOXER to USWBD, PBOXER to PSWBD, MBOXER to MSWBD and XBOXER to XSWBD
   (UBOXER2 is 68K, enough for USWBD2's 43K), quit and power off; that is
   `build/switchboard-base.img`.
3. `scripts/tk-build.sh apps/switchboard SWBD build/switchboard-base.img build/sw.img`,
   then `scripts/lisafs.py get build/sw.img ERRORS.TEXT` for the
   compiler's complaints. Likely spots: the Syscall unit's names (`dctype`,
   `e_name`, `pathname`, `sequential`), `thePort^.txFont`, `DrawLText`'s
   pointer argument, string building with `CONCAT`.
4. Try it: `scripts/vt-test-server.py --log /tmp/vt.log &`, then
   `build/lisarun --window --hd build/sw.img --port-b modem`; tear off
   Switchboard Paper, open it, type `ATDT 127.0.0.1:2323`. The server
   draws a test page (frame, bold, underline, inverse, erase, insert and
   delete line in a scrolling region, cursor report) and the log should
   read WILL TTYPE, WILL NAWS, NAWS 80x24, DO ECHO, DO SGA, TTYPE VT100,
   CPR 9;19, then each line typed.
5. ssh: `ATDS me@my-mac.local` with Remote Login on in the Mac's Sharing
   settings.
