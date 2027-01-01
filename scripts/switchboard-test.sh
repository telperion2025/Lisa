#!/usr/bin/env bash
# switchboard-test.sh [DISK] - try Switchboard against the VT100 test server.
#
#   scripts/switchboard-test.sh            (default build/sw.img, from tk-build.sh)
#
# On a copy of DISK, with the modem on serial port B: start the Office
# System, connect a Serial Cable to Serial B in Preferences (without it the
# OS has no driver on the port and OPEN fails with 946), tear off
# Switchboard Paper, open it, dial ATDT 127.0.0.1:2323 and type a line.
# scripts/vt-test-server.py answers; its log must show the telnet options,
# the terminal type, the window size, the cursor report and the line.
# Screens: build/swtest-open.png, -page.png, -typed.png.
#
# The mouse positions are those of the Office System 3.0 desktop as
# install-toolkit-dev.sh leaves it, in OS screen pixels (720 x 364).
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."
DISK=${1:-build/sw.img}
T=build/swtest
# Work on a copy.
cp "$DISK" $T.img; cp "${DISK%.img}.pram" $T.pram; chmod u+w $T.img $T.pram
# The server that the Lisa will call. It is stopped at the end.
python3 -I scripts/vt-test-server.py 2323 --log $T-vt.log 2>/dev/null &
SERVER=$!
trap 'kill $SERVER 2>/dev/null || true' EXIT
sleep 1
# What happens on the Lisa, written for scripts/lisa-script.py.
python3 -I scripts/lisa-script.py > $T.input <<EOF
# the Environments window: Office System is the default; Start
raw 90000000 mouseto 548 224
raw +300000 click
wait 100000000
# Preferences: OK to the note about slot 2, Connect Devices, Serial B
# Connector, Serial Cable, then File/Print > Set Aside Preferences
raw +@ mouseto 297 337
raw +300000 click
raw +250000 click
wait 80000000
raw +@ mouseto 607 119
raw +300000 click
wait 40000000
raw +@ mouseto 22 70
raw +300000 click
wait 40000000
raw +@ mouseto 22 104
raw +300000 click
wait 40000000
raw +@ mouseto 101 183
raw +300000 click
wait 40000000
raw +@ mouseto 100 5
raw +300000 button down
wait 20000000
raw +@ mouseto 150 38
raw +300000 button up
wait 60000000
# Internal Hard Disk, tear off Switchboard Paper, open the new document
raw +@ mouseto 660 340
raw +300000 click
raw +250000 click
wait 60000000
raw +@ mouseto 70 61
raw +300000 click
raw +250000 click
wait 60000000
raw +@ mouseto 35 52
raw +300000 click
raw +250000 click
wait 150000000
screen $T-open.pbm
type ATDT 127.0.0.1:2323\n
wait 150000000
screen $T-page.pbm
type hello lisa\n
wait 40000000
screen $T-typed.pbm
EOF
build/lisarun --disk '' --no-forcing --hd $T.img --pram $T.pram --port-b modem \
    --input $T.input --steps 1050000000 > $T.log 2>&1 || true
for f in open page typed; do python3 -I scripts/pbm-to-png.py $T-$f.pbm; done
# Everything that a good terminal answers has to be in the server's log.
fail=0
for want in 'WILL TTYPE' 'WILL NAWS' 'NAWS 80x24' 'DO ECHO' 'DO SGA' 'TTYPE VT100' 'CPR 9;19' 'LINE hello lisa'; do
  if grep -qx "$want" $T-vt.log; then echo "ok   $want"; else echo "FAIL $want"; fail=1; fi
done
[ $fail = 0 ] && echo "switchboard-test: passed" || { echo "switchboard-test: failed ($T-vt.log)"; exit 1; }
