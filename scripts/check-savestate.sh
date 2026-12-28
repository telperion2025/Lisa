#!/usr/bin/env bash
# check-savestate.sh - save and restore the machine state (step 415) on
# real software: a run stopped part way and continued from its saved state
# (lisarun --save-state, then --load-state) must end exactly as the run
# that was not stopped: the same registers, screen and hard disk image.
#   1. the Office System starting up from the ProFile on a Lisa 2/5
#      (build/apps-hd.img, from install-office.sh and install-office-apps.sh),
#      split at three points while the OS is reading the hard disk;
#   2. the Office System 1.0 Twiggy installer on a Lisa 1;
#   3. MacWorks XL 3.0 starting from its floppy on a Macintosh XL.
# Any that lacks its disk image is skipped.
set -euo pipefail
cd "$(dirname "$0")/.."
make -s build/lisarun
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
BITS=${BITS:-$HOME/mirrors/bitsavers-lisa/bits}
fail=0

# The run without a stop is the reference. The other one stops at SPLIT, and a
# new lisarun goes on from there.
# round SPLIT TOTAL HD|- lisarun options...
round() {
  local split=$1 total=$2 hd=$3; shift 3
  local hdargs=() hdb=() hdc=()
  if [ "$hd" != - ]; then
    cp "$hd" "$W/a.img"; cp "$hd" "$W/b.img"; cp "$hd" "$W/c.img"
    hdargs=(--hd "$W/a.img"); hdb=(--hd "$W/b.img"); hdc=(--hd "$W/c.img")
  fi
  build/lisarun --fixed-clock "$@" "${hdargs[@]}" --steps "$split" --save-state "$W/s.state" 2>/dev/null
  local r1 r2
  # The last registers of both runs.
  r1=$(build/lisarun --fixed-clock "$@" "${hdb[@]}" --steps "$total" --screen "$W/ref.pbm" 2>&1 | grep -o 'PC=.*ctx=[0-9]')
  r2=$(build/lisarun --fixed-clock "$@" "${hdc[@]}" --load-state "$W/s.state" --steps $((total - split)) \
       --screen "$W/got.pbm" 2>&1 | grep -o 'PC=.*ctx=[0-9]')
  # Registers, screen and disk have to be the same.
  if [ "$r1" = "$r2" ] && cmp -s "$W/ref.pbm" "$W/got.pbm" && { [ "$hd" = - ] || cmp -s "$W/b.img" "$W/c.img"; }; then
    echo "ok    split at $split of $total ($*): $r2"
  else
    echo "FAIL  split at $split of $total ($*): $r1 / $r2"
    fail=1
  fi
}

# The three systems, as far as their disks are there.
if [ -f build/apps-hd.img ]; then
  for s in 15000000 20000000 25000000; do
    round $s 60000000 build/apps-hd.img --model 2/5 --disk '' --no-forcing
  done
else
  echo "skip  Office System: no build/apps-hd.img"
fi
if [ -f "$BITS/twiggy/t001_Office_System_I.dc42" ]; then
  round 6000000 30000000 - --model lisa1 --disk "$BITS/twiggy/t001_Office_System_I.dc42"
else
  echo "skip  Lisa 1: no Office System 1.0 Twiggy"
fi
if [ -f "$BITS/macworks_xl/MacWorksXL_3.0_May1985.dc42" ]; then
  round 6000000 30000000 - --model macxl --disk "$BITS/macworks_xl/MacWorksXL_3.0_May1985.dc42"
else
  echo "skip  Mac XL: no MacWorks XL disk"
fi
exit $fail
