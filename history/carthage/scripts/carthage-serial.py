#!/usr/bin/env python3
"""carthage-serial.py - a terminal on Carthage's serial port B, for
lisarun --port-b exec: (scripts/carthage.sh serial).

    carthage-serial.py LOG

Runs in the pseudo-terminal lisarun gives it: waits for the login
prompt, logs in as lisa, runs echo and ps, logs out and waits for the
next login prompt. Everything the Lisa sends goes to LOG.

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
import os
import select
import sys
import time
import tty

tty.setraw(0)   # the pty must not echo what the Lisa sends back to it
log = open(sys.argv[1] if len(sys.argv) > 1 else "carthage-serial.log", "wb")
buf = b""


def readuntil(pat, timeout=600):
    """Reads from the Lisa until pat has come or the time is up. What comes
    after pat stays in buf. Returns whether it came."""
    global buf
    end = time.time() + timeout
    while pat not in buf and time.time() < end:
        r, _, _ = select.select([0], [], [], 1)
        if r:
            d = os.read(0, 1024)
            if not d:
                break
            log.write(d)
            log.flush()
            buf += d
    ok = pat in buf
    buf = buf[buf.find(pat) + len(pat):] if ok else b""
    return ok


def send(s):
    """Types s one character at a time, as a person at a terminal would."""
    for ch in s.encode():
        os.write(1, bytes([ch]))
        time.sleep(0.02)


# Log in, run a line that shows the user, the machine and the processes, and
# log out again.
if readuntil(b"login: "):
    send("lisa\r")
    if readuntil(b"$ "):
        send("echo serial $USER on `hostname`; ps\r")
        readuntil(b"$ ")
        send("exit\r")
        readuntil(b"login: ", 120)
# Give the last characters time to arrive.
time.sleep(2)
log.close()
