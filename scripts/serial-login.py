#!/usr/bin/env python3
"""serial-login.py - log in to the emulated Lisa over a serial port.

    scripts/serial-login.py LINK USER COMMAND [TIMEOUT]

LINK is the host end of a serial port, as lisarun --port-b pty:LINK makes
it (a symlink to the pty's slave). Waits for LINK, sends Return until a
"login:" prompt comes, logs in as USER (no password), waits for the
shell's prompt, runs COMMAND, and prints everything the Lisa sent. Exits 0
when the command's output came back and the shell prompted again, 1 if
not by TIMEOUT seconds (default 300).

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
import os
import select
import sys
import termios
import time
import tty


def main():
    """Logs in, runs the command and prints what comes back."""
    link, user, command = sys.argv[1:4]
    timeout = float(sys.argv[4]) if len(sys.argv) > 4 else 300.0
    end = time.time() + timeout
    # lisarun makes the link when it starts, which can take a moment.
    while not os.path.exists(link):
        if time.time() > end:
            sys.exit('serial-login: no %s' % link)
        time.sleep(0.5)
    fd = os.open(link, os.O_RDWR | os.O_NOCTTY)
    tty.setraw(fd)
    # Forget what came before.
    termios.tcflush(fd, termios.TCIFLUSH)
    seen = bytearray()

    def read_for(secs):
        """Reads and prints for so many seconds."""
        stop = time.time() + secs
        while time.time() < stop:
            r, _, _ = select.select([fd], [], [], 0.2)
            if r:
                try:
                    data = os.read(fd, 4096)
                except OSError:
                    return
                seen.extend(data)
                sys.stdout.write(data.decode('latin-1').replace('\r', ''))
                sys.stdout.flush()

    def send(s):
        """Types a text."""
        for ch in s.encode():
            try:
                os.write(fd, bytes([ch]))
            except OSError:         # lisarun has ended
                sys.exit('\nserial-login: the link closed')
            time.sleep(0.05)        # one key at a time, as a person types

    def wait_for(token, nudge=None, every=5.0, start=None):
        """Waits until token comes. nudge is typed again and again while
        nothing comes, to wake up the login program."""
        if start is None:
            start = len(seen)
        last = 0.0
        while time.time() < end:
            if token in seen[start:]:
                return True
            if nudge is not None and time.time() - last > every:
                send(nudge)
                last = time.time()
            read_for(0.5)
        return False

    if not wait_for(b'login:', nudge='\r', every=8.0):
        sys.exit('\nserial-login: no login prompt')
    send(user + '\r')
    mark = len(seen)
    while time.time() < end:        # TERM = (...): Return keeps it
        read_for(0.5)
        if b'TERM' in seen[mark:]:
            send('\r')
            break
        if b'# ' in seen[mark:] or b'$ ' in seen[mark:]:
            break
    if not wait_for(b'# ', start=mark):
        sys.exit('\nserial-login: no shell prompt')
    read_for(3)
    # From here on, only what the command prints counts.
    mark = len(seen)
    send(command + '\r')
    if not wait_for(b'# '):
        sys.exit('\nserial-login: the command did not finish')
    read_for(2)
    print('\nserial-login: done (%d bytes after the command)' % (len(seen) - mark))


if __name__ == '__main__':
    main()
