#!/usr/bin/env python3
"""carthage-edge.py - edge tests for Carthage over serial port B, for
lisarun --port-b exec: (scripts/carthage.sh edge).

    carthage-edge.py LOG

Logs in as root and runs commands at the edges: a glob of 120 names, a
100-character file name, a full disk, then fsck. Each command ends with
a marker; everything the Lisa sends goes to LOG, which carthage.sh
checks for the expected lines.

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
import os
import select
import sys
import time
import tty

# Standard input and output are the serial line. In raw mode nothing is echoed
# and no character is treated specially.
tty.setraw(0)
log = open(sys.argv[1] if len(sys.argv) > 1 else "carthage-edge.log", "wb")
buf = b""

COMMANDS = [
    # a long name: the file system takes 255 characters, ls showed 63
    'touch /tmp/' + 'n' * 100 + '; echo long-names `ls -l /tmp | grep -c nnnn`',
    # 120 names: more than 64 arguments is refused, not cut short
    'cd /tmp; for a in 0 1 2 3 4 5 6 7 8 9 10 11; do for b in 0 1 2 3 4 5 6 7 8 9;'
    ' do touch f$a$b; done; done; cd /',
    'rm /tmp/f*; echo rm-rc=$?',
    'for f in /tmp/f*; do rm $f; done; echo left `ls /tmp | grep -c f`',
    # a full disk: echo reports the failed write
    'while true; do cat /bin/sh >> /tmp/big || break; done',
    'echo after-full > /tmp/af; echo echo-rc=$?',
    'rm /tmp/big /tmp/af /tmp/nnnn*; fsck -n; echo fsck-rc=$?',
]


def readuntil(pat, timeout=900):
    """Reads from the Lisa until pat has come or the time is up. What comes
    after pat stays in buf for the next call. Returns whether it came."""
    global buf
    end = time.time() + timeout
    while pat not in buf and time.time() < end:
        r, _, _ = select.select([0], [], [], 1)
        if r:
            d = os.read(0, 4096)
            if not d:
                break
            log.write(d)
            log.flush()
            buf += d
    ok = pat in buf
    buf = buf[buf.find(pat) + len(pat):] if ok else b""
    return ok


def send(s):
    """Types s, slowly enough for the Lisa's serial driver."""
    for ch in s.encode():
        os.write(1, bytes([ch]))
        time.sleep(0.004)


# Log in, run each command with a marker behind it, and wait for the marker.
# The marker with a line end is the output, not the echo of the command.
if readuntil(b"login: "):
    send("root\r")
    readuntil(b"# ")
    for c in COMMANDS:
        send(c + "; echo @@DONE@@\r")
        if not readuntil(b"@@DONE@@\r\n", 600):
            break
        readuntil(b"# ", 120)
    # Shut down properly, so that the disk is in order for the next test.
    send("sync; poweroff\r")
    readuntil(b"Powering off", 300)
time.sleep(2)
log.close()
