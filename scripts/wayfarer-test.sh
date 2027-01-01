#!/usr/bin/env bash
# wayfarer-test.sh [DISK] - try Wayfarer against the helper and a test web site.
#
#   scripts/wayfarer-test.sh            (default build/wf.img, from tk-build.sh)
#
# Serves tests/wayfarer/ on 127.0.0.1:8099, starts scripts/wayfarer-helper.py
# on 127.0.0.1:8023, and on a copy of DISK with the modem on serial port B:
# starts the Office System, connects a Serial Cable to Serial B in
# Preferences, tears off Wayfarer Paper, opens it, types the test page's
# address and presses Return (Wayfarer dials the helper with ATDT), then
# clicks the test page's link to the second page and uses Browse > Go Back.
# The helper's log must show the requests. Screens: build/wftest-*.png.
#
# The mouse positions are those of the Office System 3.0 desktop as
# install-toolkit-dev.sh leaves it, in OS screen pixels (720 x 364).
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."
DISK=${1:-build/wf.img}
T=build/wftest
# Work on a copy.
cp "$DISK" $T.img; cp "${DISK%.img}.pram" $T.pram; chmod u+w $T.img $T.pram
rm -f $T-helper.log
python3 -I -m http.server 8099 --bind 127.0.0.1 --directory tests/wayfarer >/dev/null 2>&1 &
WWW=$!
# --cps 0: lisarun runs faster than a real Lisa, and its serial port keeps
# 9600 baud in emulated time anyway
python3 -I scripts/wayfarer-helper.py --cps 0 --log $T-helper.log &
HELPER=$!
trap 'kill $WWW $HELPER 2>/dev/null || true' EXIT
sleep 1
python3 -I scripts/lisa-script.py > $T.input <<EOS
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
# Internal Hard Disk, tear off Wayfarer Paper, open the new document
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
type ${ADDR:-127.0.0.1:8099/index.html}\n
wait ${PAGEWAIT:-250000000}
screen $T-page.pbm
wait 100000000
screen $T-page2.pbm
# click Second page, the second link on the page's first line
raw +@ mouseto ${LINKX:-110} ${LINKY:-89}
raw +300000 click
wait 200000000
screen $T-second.pbm
# Browse > Go Back
raw +@ mouseto 228 12
raw +300000 button down
wait 20000000
raw +@ mouseto 240 30
raw +300000 button up
wait 250000000
screen $T-back.pbm
EOS
# Run it.
build/lisarun --disk '' --no-forcing --hd $T.img --pram $T.pram --port-b modem \
    --input $T.input --steps ${STEPS:-1850000000} > $T.log 2>&1 || true
for f in open page page2 second back; do python3 -I scripts/pbm-to-png.py $T-$f.pbm || true; done
# The requests that have to be in the helper's log.
fail=0
for want in '< OPT w=544 img=1 bits=28000' '< GET 127.0.0.1:8099/index.html' '< LINK 2' '< BACK'; do
  if grep -q -- "$want" $T-helper.log; then echo "ok   $want"; else echo "FAIL $want"; fail=1; fi
done
[ $fail = 0 ] && echo "wayfarer-test: passed" || { echo "wayfarer-test: failed ($T-helper.log)"; exit 1; }
