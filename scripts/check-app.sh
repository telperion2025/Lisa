#!/bin/bash
# check-app.sh - the app's start-up (appdirs.pas), on any host, with SDL2's
# dummy video driver:
#   1. a first start with no Apple ROMs: the built-in ROM S, a Lisa 2/5
#      machine folder made, the window running (no ROM message);
#   2. Apple's ROMs chosen but not there: a note, ROM S instead, running;
#   3. Apple's ROMs chosen and there: running on them;
#   4. no ROM at all (LISA_SYNTH_DIR=none): the message and exit 1.
#
#   scripts/check-app.sh [LISARUN]      (default build/lisarun, beside
#       build/synth; on a Mac, build/Lisa.app/Contents/MacOS/lisarun)
set -euo pipefail
cd "$(dirname "$0")/.."
BIN=$(cd "$(dirname "${1:-build/lisarun}")" && pwd)/$(basename "${1:-build/lisarun}")
# Everything happens in a temporary folder, which is removed at the end.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# LISA_APPLE_ROMS=none: Apple's ROMs only from the app's ROM folder, not
# this checkout's images/roms/lisa
export LISA_APP_DIR="$tmp/app" SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy LISA_APPLE_ROMS=none
fail() { echo "check-app: FAIL: $*" >&2; cat "$tmp/run.log" >&2 2>/dev/null || true; exit 1; }

# runs the app for up to 6 s (no timeout(1) on macOS; SDL turns the first
# TERM into a close, so KILL); rc 124 = still running, as it should be
run_app() {
  (cd "$tmp" && exec "$BIN" --app >"$tmp/run.log" 2>&1) &
  local pid=$!
  for _ in 1 2 3 4 5 6; do sleep 1; kill -0 $pid 2>/dev/null || break; done
  if kill -0 $pid 2>/dev/null; then
    kill -KILL $pid; wait $pid 2>/dev/null || true; rc=124
  else
    set +e; wait $pid; rc=$?; set -e
  fi
}
# Without the SDL2 library no window can open; then only the folders are
# checked.
nosdl() { grep -q "SDL2 library not found" "$tmp/run.log"; }

# Start, and look at what was made.
# 1. first start
run_app
m="$LISA_APP_DIR/Machines/Lisa 2-5"
[ -f "$m/settings" ] || fail "no machine settings"
grep -q '^model = 2/5' "$m/settings" || fail "settings: $(cat "$m/settings")"
[ "$(cat "$LISA_APP_DIR/current")" = "Lisa 2-5" ] || fail "current machine"
grep -q "ROM images are not installed" "$tmp/run.log" && fail "the old no-ROM message"
if [ $rc = 124 ]; then echo "1. first start: ROM S, machine folder made, window running"
elif nosdl; then echo "1. first start: machine folder made (no SDL2 here, so no window)"; exit 0
else fail "first start: the window ended by itself (exit $rc)"; fi

# 2. Apple's chosen, not there
echo apple > "$LISA_APP_DIR/rom-set"
run_app
[ $rc = 124 ] || fail "Apple's ROMs missing: exit $rc"
grep -q "starts on the built-in ROM S" "$tmp/run.log" || fail "Apple's ROMs missing: no note"
[ "$(cat "$LISA_APP_DIR/rom-set")" = synthetic ] || fail "rom-set not back to synthetic"
echo "2. Apple's ROMs chosen but missing: a note, ROM S, running"

# 3. Apple's chosen and there (a source checkout with them)
if [ -f images/roms/lisa/lisa2_boot_hi_H.bin ]; then
  cp images/roms/lisa/*.bin "$LISA_APP_DIR/ROMs/"
  echo apple > "$LISA_APP_DIR/rom-set"
  run_app
  [ $rc = 124 ] || fail "Apple's ROMs: exit $rc"
  grep -q "starts on the built-in" "$tmp/run.log" && fail "Apple's ROMs there but not used"
  echo "3. Apple's ROMs: running on them"
  rm -f "$LISA_APP_DIR"/ROMs/*.bin
fi

# 4. no ROM at all
echo synthetic > "$LISA_APP_DIR/rom-set"
LISA_SYNTH_DIR=none run_app
[ $rc = 1 ] || fail "no ROM: exit $rc, wanted 1"
grep -q "no built-in ROM" "$tmp/run.log" || fail "no ROM: no message"
echo "4. no ROM at all: message and exit 1"
echo "check-app: ok"
