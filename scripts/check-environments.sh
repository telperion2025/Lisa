#!/usr/bin/env bash
# check-environments.sh - the Office System and the Workshop on one hard
# disk, with the Environments window to choose between them, as on a real
# Lisa (docs/worklog/2026-12-12-environments.md).
#
#   scripts/check-environments.sh [HD_IMAGE]   (default build/environments-hd.img)
#
# 1. lisarun --install office+workshop builds the hard disk: the Office
#    System installer onto a blank ProFile (Erase), then the Workshop
#    installer onto the same disk with Don't Erase.
# 2. Start-up: the Environments window lists the Office System and the
#    Workshop. Workshop, Set Default, Start: the Workshop shell.
# 3. E starts the Workshop's editor; Exit Editor returns to the shell.
# 4. Quit, Y, Another_shell: back to the Environments window. Office
#    System, Start: the Office System desktop. Power off from there.
# 5. Start-up again: the default, the Workshop, starts with no window.
#
# MODEL=2/10 runs it on the Lisa 2/10's Widget. The diskettes are unpacked
# into build/disks as scripts/install-office.sh and install-workshop.sh
# do (the TOSEC set in images/disks; Workshop disks 1 and 2 from
# ~/mirrors/bitsavers-lisa/bits/workshop_3.0). Screens go to
# build/environments-*.png. Stops at the first check that fails.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

# The hard disk to make, and where the diskettes come from.
HD=${1:-build/environments-hd.img}
MODEL_ARGS=()
[ -n "${MODEL:-}" ] && MODEL_ARGS+=(--model "$MODEL")
WS="$HOME/mirrors/bitsavers-lisa/bits/workshop_3.0"
TOSEC=images/disks/Apple_Lisa_TOSEC_2012_04_23.zip
OUT=build/disks
PRAM=build/environments.pram

# Helpers: stop with a message, make PNG files, type a text, and read a
# screen.
fail() { echo "check-environments: $*" >&2; exit 1; }
png() { python3 -I scripts/pbm-to-png.py "$@" >/dev/null; }
type_text() { python3 -I scripts/lisa-type.py "$1"; }
text() { python3 -I scripts/screen-text.py "$1" 2>/dev/null || true; }
run() {                     # run NAME [lisarun options]: script on stdin
  local name=$1; shift
  cat > "build/environments-$name.input"
  build/lisarun ${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"} --disk '' --hd "$HD" --pram "$PRAM" \
    --no-forcing --fixed-clock --input "build/environments-$name.input" "$@" 2>&1 |
    grep -v '^input:' > "build/environments-$name.log"
}

make -s build/lisarun
mkdir -p "$OUT"
# Take the diskettes out of the TOSEC set.
python3 -I - "$TOSEC" "$OUT" <<'PY'
import io, os, sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
want = {'LisaOffice (1984)(Apple)(Disk %d of 5).zip' % d: 'office-%d.image' % d for d in range(1, 6)}
want.update({'Lisa WorkShop (1984)(Apple)(Disk %d of 9).zip' % d: 'workshop-%d.image' % d for d in range(3, 7)})
for n in z.namelist():
    for k, v in want.items():
        if n.endswith(k) and not os.path.exists(os.path.join(sys.argv[2], v)):
            inner = zipfile.ZipFile(io.BytesIO(z.read(n)))
            m = [x for x in inner.namelist() if x.endswith('.image')][0]
            open(os.path.join(sys.argv[2], v), 'wb').write(inner.read(m))
PY
for f in 688-0036_Pascal_Workshop_3.0_1.dc42 688-0037_Pascal_Workshop_3.0_2.dc42; do
  [ -e "$OUT/$f" ] || cp "$WS/$f" "$OUT/"
  chmod u+w "$OUT/$f"   # a read-only image is a write-protected diskette, which the installer can't start from
done

# The installation, which lisarun does by itself. Its messages show how it
# went.
echo "== 1. lisarun --install office+workshop onto $HD"
rm -f "$HD" "$PRAM"
build/lisarun ${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"} --install office+workshop --install-disks "$OUT" \
  --hd "$HD" 2>&1 | grep -v '^input:' > build/environments-install.log ||
  fail "the install failed (build/environments-install.log)"
grep -q 'install: the Office System installed onto' build/environments-install.log ||
  fail "the Office System was not installed (build/environments-install.log)"
grep -q 'install: the Workshop installed onto' build/environments-install.log ||
  fail "the Workshop was not installed (build/environments-install.log)"
grep -q "the Workshop onto .*Don't Erase" build/environments-install.log ||
  fail "the Workshop was not installed with Don't Erase"
echo "ok: both installed; the Workshop with Don't Erase"

echo "== 2-4. the Environments window, the Workshop and its editor, the Office System"
# Everything in one start-up. The numbers are steps after the event before.
{
  echo "70000000 screen build/environments-window.pbm"
  echo "+1 mouseto 147 143"            # Workshop
  echo "+500000 click"
  echo "+5000000 mouseto 549 124"      # Set Default
  echo "+500000 click"
  echo "+20000000 screen build/environments-set-default.pbm"
  echo "+1 mouseto 548 224"            # Start
  echo "+500000 click"
  echo "+80000000 screen build/environments-workshop.pbm"
  type_text 'E'                        # Edit
  echo "+60000000 screen build/environments-editor.pbm"
  echo "+1 mouseto 112 8"              # File menu: Exit Editor
  echo "+1 button down"
  echo "+2000000 mouseto 140 203"
  echo "+1000000 button up"
  echo "+40000000 screen build/environments-editor-exit.pbm"
  type_text 'Q'                        # Quit
  echo "+30000000 wait"
  type_text 'Y'                        # Are you SURE...? Y
  echo "+30000000 wait"
  type_text 'A'                        # Another_shell
  echo "+40000000 screen build/environments-back.pbm"
  echo "+1 mouseto 147 124"            # Office System
  echo "+500000 click"
  echo "+1 mouseto 548 224"            # Start
  echo "+500000 click"
  echo "+100000000 screen build/environments-office.pbm"
  echo "+1 power"
} | run session --steps 900000000
png build/environments-{window,set-default,workshop,editor,editor-exit,back,office}.pbm
grep -q '^powered off by the OS' build/environments-session.log ||
  fail "the Office System did not turn the power off (build/environments-session.log)"
# Look at the screens: count the black dots in the places where something
# should be.
python3 -I - <<'PY' || fail "a screen is not as expected (build/environments-*.png)"
import sys
def pbm(path):
    data = open(path, 'rb').read()
    parts = data.split(b'\n', 2)
    w, h = map(int, parts[1].split())
    return w, h, parts[2]
def black(path, x0, y0, x1, y1):
    w, h, bits = pbm(path)
    n = 0
    for y in range(y0, y1):
        for x in range(x0, x1):
            if bits[y * (w // 8) + x // 8] & (0x80 >> (x % 8)):
                n += 1
    return n
# The Environments window: the Office System's box filled at first, the
# Workshop's after Set Default and again on coming back
assert black('build/environments-window.pbm', 141, 120, 155, 129) > 60, 'Office System chosen at first'
assert black('build/environments-window.pbm', 141, 140, 155, 149) < 60, 'Workshop not chosen at first'
assert black('build/environments-back.pbm', 141, 140, 155, 149) > 60, 'Workshop chosen on return'
# the Workshop's prompt line, the editor's menu bar and the desktop's
for name in ('workshop', 'editor-exit'):
    assert black('build/environments-%s.pbm' % name, 0, 18, 640, 30) > 300, name + ': no Workshop prompt'
assert black('build/environments-editor.pbm', 0, 0, 720, 15) > 150, 'editor: no menu bar'
assert black('build/environments-office.pbm', 0, 0, 720, 15) > 300, 'office: no menu bar'
PY
echo "ok: the Environments window lists both; Set Default; the Workshop and its editor; back to the window; the Office System desktop"

# Once more with the same disk and parameter memory.
echo "== 5. start-up again: the default, the Workshop, starts on its own"
printf '90000000 screen build/environments-default.pbm\n' | run default --steps 90000000
png build/environments-default.pbm
python3 -I - <<'PY' || fail "the Workshop did not start as the default (build/environments-default.png)"
data = open('build/environments-default.pbm', 'rb').read().split(b'\n', 2)[2]
row = lambda y: sum(bin(b).count('1') for b in data[y * 90:(y + 1) * 90])
assert sum(row(y) for y in range(18, 30)) > 300
assert sum(row(y) for y in range(30, 60)) < 50   # no Environments window frame
PY
echo "ok: the Workshop starts as the default (build/environments-default.png)"
echo "check-environments: all checks passed"
