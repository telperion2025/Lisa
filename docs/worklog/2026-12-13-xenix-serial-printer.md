# 2026-12-13: Xenix logins on serial port B and printing (913, 915)

Andrew asked for the two open Xenix steps. Both work, on the Lisa 2/10
with Xenix on its Widget (`WIDGET=1`) and the same way on the 2/5.

```
WIDGET=1 scripts/xenix.sh install   # once, about 5 minutes
WIDGET=1 scripts/xenix.sh serial    # about 5 minutes, headless
```

## Setup in Xenix (done once by `serial`, as an owner would)

Read from the installed system [C]:

- `/etc/ttys` lists `12console`, `12tty01`, `12tty02`, `02tty0a` and
  `02tty0b`. The first character turns a getty on (1) or off (0) and the
  second is getty's speed code (2: 9600). `tty0a` and `tty0b` are serial
  ports A and B. `serial` changes `02tty0b` to `12tty0b` with ed.
- `kill -1 1` does not reread `/etc/ttys` here: it takes Xenix to single
  user ("Type CONTROL-d to proceed"). So `serial` shuts down with
  `/etc/haltsys` and starts up again.
- Printing: `/bin/lpr` queues jobs in `/usr/spool/lpd`, and `/usr/lib/lpd`
  writes them to `/dev/lp` (from `strings /usr/lib/lpd`), with a banner
  page (`/etc/default/lpd`: `BANNERS=1`). `/etc/rc` starts
  `/etc/lpopen > /dev/lp &` when `/dev/slp` exists, which holds the port
  open with its modes, so newlines go out as CR LF. Neither device exists
  after install. The Lisa's ImageWriter is on serial port A (lisarun
  `--printer`), so `serial` links both to port A:
  `ln /dev/tty0a /dev/lp; ln /dev/tty0a /dev/slp`.

## The check

The second start-up runs with `--port-b pty:build/xenix-ttyb` and
`--printer build/xenix-print.pdf`.

- `scripts/serial-login.py` (new) opens the pty's slave, sends Return
  until `login:` comes, logs in as root, answers the TERM prompt and runs
  `uname -a; tty; who`. It gets back `/dev/tty0b` and
  `root tty0b`. The session is in `build/xenix-serial.log`.
- On the console, `who` lists root on both console and tty0b
  (`2026-12-13-xenix-who-tty0b.png`).
- `pr -h "Xenix on the Lisa" /etc/motd /tmp/who | lpr` prints three
  pages into the PDF: lpd's banner page and the two listings
  (`2026-12-13-xenix-lpr-banner.png`, `2026-12-13-xenix-lpr-listing.png`).

## The ImageWriter now draws text

The renderer (`pascal/src/imagewriter.pas` and its Python twin
`scripts/imagewriter-to-png.py`) only drew dot graphics, because the
Office System prints everything that way. Xenix sends plain text, so
characters 32-126 are now drawn. Each one uses ten rows of eight dots,
1/72 inch apart, from `pascal/src/iwfont.inc`. That font was generated
from `scripts/xenix-font.txt`, the console glyphs read off the screen, so
it is not the ImageWriter's own font [TBD]. A character cell is eight dots
wide at the pitch set by ESC n/N/E/e/q/Q/p/P. Before any pitch code it is
12 characters an inch [TBD: the printer's factory setting].
`tests/test_m8_printer.py` checks that the two renderers draw text the
same, dot for dot. The Office System's graphics output is unchanged.

## Follow-ups from the review

- ESC c (reset) puts the pitch, the line feed, the margin and the feed
  direction back to their power-on settings in both renderers, so text
  after a reset is 12 characters an inch again. The Office System's
  driver ends every job with ESC c (`LibPr-cidev`, CiDevClose).
- ESC R nnn c draws c nnn times instead of being skipped.
- The Office driver also has a text path (`CiPrText`), with European
  letters sent by switching the country with ESC Z / ESC D. Any Office
  text now comes out in the Xenix console font, and the country switch
  is not followed, so those letters print as `[ \ ] {` [TBD].
- `tests/test_m8_printer.py` now checks that text lines stay in their
  band and that ESC N gives 10 characters an inch, and has tests for
  ESC R and ESC c (both fail on the renderers before this change).
- `xenix.sh serial` stops `serial-login.py` if lisarun fails.
