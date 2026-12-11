# 2026-12-11: the Office System for everyday use

## Result

- **Save, close, reopen.** A document in each of the seven applications
  is torn off its stationery pad, saved and closed with File/Print, Save &
  Put Away, and opened again after the Lisa has been powered off and
  started up again (`2026-12-11-apps-reopened.png`: LisaDraw and LisaGraph
  with the text typed into them; LisaList, LisaProject and LisaTerminal
  as saved). LisaWrite and LisaCalc keep their typed text and numbers.
- **Two applications at once.** A LisaWrite document is set aside,
  LisaCalc Paper is opened and typed into, and the LisaWrite document is
  opened again: the Desk menu then ticks both as open
  (`2026-12-11-two-apps.png`), and each comes back with its contents.
- **Power off with documents open.** Pressing the power button with
  both open saves them and turns the Lisa off cleanly; at the next
  start-up the desktop reopens the LisaWrite document as it was left
  (`2026-12-11-reopened-after-power-off.png`).
- **Printing.** File/Print, Print As Is sends the LisaWrite document to
  the "Imagewriter / || DMP" on serial port A. With `lisarun --printer
  FILE` the page arrives as ImageWriter dot graphics in FILE, and
  `scripts/imagewriter-to-png.py` draws it (`2026-12-11-printed-page.png`,
  the top of the page). Without a printer the job waits in the queue
  (File/Print, Monitor the Printer shows "Waiting"), as on a Lisa with
  nothing plugged in; nothing crashes either way.

`scripts/check-office-daily.sh` repeats the LisaWrite, LisaCalc and
printing checks on a copy of `build/apps-hd.img` in three start-ups
(about 900M steps, 80 seconds).

## Emulator changes

- SCC interrupts (`scc.pas`, `lisaio.pas`). Before, a print job sat at
  "Waiting" for good: the SCC raised no interrupts, and the OS's serial
  driver (LISA_OS/OS rsASM, rs232) sends each byte from the transmit
  interrupt. Now a byte written to a data register finishes sending 520
  E clocks later (about one character at 9600 baud) and then, if WR1
  enables it, sets the channel's transmit interrupt pending until WR0
  "reset Tx int pending" ($28). Looped-back receive bytes interrupt when
  WR1 enables receive interrupts. WR9 MIE gates them, and the SCC is
  interrupt level 6. RSINT (source-mover) reads RR2 through channel B;
  it now gets the vector modified by the highest pending source (status
  low) instead of always "none". RR3 shows the pending bits. WR9 is now
  shared by both channels, as on the chip. The delay matters: the driver
  writes the byte, then marks that it awaits the interrupt, and its
  handler lowers the mask to 5 while it sends the next byte.
- A printer on port A (`--printer FILE`). The Office System opens port
  A with hardware handshake on DSR, which the Lisa wires to RR0 bit 4
  (rs232 `xmtrr0 := $10`). With a printer attached that bit reads 1 and
  every byte sent on channel A goes to FILE. Without one it stays 0.
- External/status interrupts are still not raised: no line ever changes.
  Receiving from outside the machine is not modelled.

## Notes for scripts

- A menu choice needs the button held over the item for a while when
  the system is busy (for instance just after typing into LisaCalc):
  `check-office-daily.sh` holds it for 3M steps. With 300k steps the
  choice was sometimes lost and the document never opened.
- A torn-off document lands over its stationery pad, at the pad's top
  left (LisaWrite Paper 12/10 at 30,60). Its name carries the date,
  so it changes from day to day; its place doesn't.
- LisaList and LisaProject want a selection before typing ("Before
  typing, make a selection"); clicking a LisaList column title at
  60,76 did not make one in these runs, so the LisaList document was
  saved empty. Worth a look in a later session. (Resolved in
  2026-12-11-lisalist-lisa1-extras.md: 60,76 is not a title cell.)

## Checks

- `make test`: CPU vectors 0 failed, fdctest and profiletest passed,
  Python 235 passed and 6 skipped.
- `scripts/install-office.sh` installs and starts up as before (same
  ProFile block counts), and the apps image boots and runs the checks
  above.
- `make lockstep` was not run here: it needs the Workshop disk under
  `~/mirrors`. It runs with `--no-fdc`, which leaves the SCC out.
