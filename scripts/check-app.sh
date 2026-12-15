#!/bin/bash
# check-app.sh - the app's start-up (appdirs.pas), on any host, with SDL2's
# dummy video driver: no ROMs gives the message and exit 1; with ROMs a
# machine folder and its settings are made and the window runs.
#
#   scripts/check-app.sh [LISARUN]      (default build/lisarun; on a Mac,
#                                        build/Lisa.app/Contents/MacOS/lisarun)
set -euo pipefail
cd "$(dirname "$0")/.."
BIN=$(cd "$(dirname "${1:-build/lisarun}")" && pwd)/$(basename "${1:-build/lisarun}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export LISA_APP_DIR="$tmp/app" SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy
fail() { echo "check-app: FAIL: $*" >&2; exit 1; }

# no ROMs: the message, the ROMs folder made, exit 1 (from outside the
# source, so images/roms/lisa is not found)
set +e
out=$(cd "$tmp" && "$BIN" --app 2>&1)
rc=$?
set -e
[ $rc = 1 ] || fail "no ROMs: exit $rc, wanted 1"
echo "$out" | grep -q "ROM images are not installed" || fail "no ROMs: no message: $out"
[ -d "$LISA_APP_DIR/ROMs" ] || fail "no ROMs folder"
echo "no ROMs: message and exit 1"

# with ROMs: a Lisa 2/5 machine folder, and a window that keeps running
cp images/roms/lisa/*.bin "$LISA_APP_DIR/ROMs/"
set +e
# (no timeout(1) on macOS: run it in the background and stop it after 6 s;
# SDL turns the first TERM into a close, so KILL)
(cd "$tmp" && exec "$BIN" --app >"$tmp/run.log" 2>&1) &
pid=$!
for _ in 1 2 3 4 5 6; do sleep 1; kill -0 $pid 2>/dev/null || break; done
if kill -0 $pid 2>/dev/null; then
  kill -KILL $pid; wait $pid 2>/dev/null; rc=124
else
  wait $pid; rc=$?
fi
set -e
m="$LISA_APP_DIR/Machines/Lisa 2-5"
[ -f "$m/settings" ] || fail "no machine settings"
grep -q '^model = 2/5' "$m/settings" || fail "settings: $(cat "$m/settings")"
[ "$(cat "$LISA_APP_DIR/current")" = "Lisa 2-5" ] || fail "current machine"
if [ $rc != 124 ]; then
  if grep -q "SDL2 library not found" "$tmp/run.log"; then
    echo "with ROMs: machine folder made (no SDL2 here, so no window)"
    exit 0
  fi
  cat "$tmp/run.log" >&2
  fail "with ROMs: the window ended by itself (exit $rc)"
fi
echo "with ROMs: machine folder made, window running"
echo "check-app: ok"
