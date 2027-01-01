#!/usr/bin/env bash
# install-office-apps.sh - copy the Lisa Office System applications onto a
# ProFile that already has the Office System (scripts/install-office.sh),
# then shut the Lisa down from the power button.
#
#   scripts/install-office-apps.sh [OFFICE_HD] [APPS_HD]
#       (defaults build/office-hd.img and build/apps-hd.img)
#
# The diskettes are the TOSEC "LisaWrite (Disk 1 of 2)", "LisaCalc",
# "LisaDraw", "LisaGraph", "LisaList", "LisaTerminal" and "LisaProject"
# images, unpacked to build/disks/app-*.image. For each one the desktop is
# driven by a lisarun input script: insert the disk and open it, copy the
# tool to the hard disk, move its stationery pad to the hard disk, and
# eject the disk (Housekeeping, Eject Micro Diskette).
#
# On the Lisa, dragging an icon to another disk moves it. A master copy of
# a tool can't be moved, so the tool is duplicated (File/Print, Duplicate)
# and the duplicate is dragged across; the desktop then asks to make the
# first copy, which ties the tool to this Lisa's serial number, and the
# script clicks Copy. The LisaWrite tool on this diskette is not a master,
# so it is simply moved. LisaGuide is not installed: it runs only by
# starting up from its own diskette.
#
# OFFICE_HD must have been shut down cleanly (the power button, or closing
# the lisarun window once and letting the OS turn the power off): if not,
# the OS stops at start-up to offer a disk check and the script's clicks go
# astray. The script checks that the Lisa powered off at the end.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

# The disk to start from, the disk to make, and the diskettes.
SRC=${1:-build/office-hd.img}
HD=${2:-build/apps-hd.img}
TOSEC=images/disks/Apple_Lisa_TOSEC_2012_04_23.zip
OUT=build/disks

[ -f "$SRC" ] || { echo "no $SRC: run scripts/install-office.sh first" >&2; exit 1; }
make -s build/lisarun
mkdir -p "$OUT"
# Take the applications out of the TOSEC set.
python3 -I - "$TOSEC" "$OUT" <<'PY'
import io, os, re, sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
for n in z.namelist():
    m = re.search(r'Applications/Lisa(Write|Calc|Draw|Graph|Project|List|Terminal)'
                  r' \(1984\)\(Apple\)(?:\(Disk (\d) of 2\))?\.zip$', n)
    if not m:
        continue
    name = m.group(1).lower() + ('-' + m.group(2) if m.group(2) else '')
    inner = zipfile.ZipFile(io.BytesIO(z.read(n)))
    image = [x for x in inner.namelist() if x.endswith('.image')][0]
    open(os.path.join(sys.argv[2], 'app-%s.image' % name), 'wb').write(inner.read(image))
PY

HDX=668; HDY=340            # the Internal Hard Disk icon
SCRIPT=build/install-apps.input

drag() {                    # drag from $1,$2 to the hard disk
  echo "+1 mouseto $1 $2"
  echo "+200000 button down"
  echo "+300000 mouseto $HDX $HDY"
  echo "+300000 button up"
}
open_disk() {               # insert a disk and open its window
  echo "+1 insert $OUT/app-$1.image"
  echo "+30000000 mouseto 659 297"
  echo "+300000 click"
  echo "+150000 click"
  echo "+40000000 mouseto 0 0"
}
eject() {                   # Housekeeping, Eject Micro Diskette
  echo "+1 mouseto 240 8"
  echo "+200000 button down"
  echo "+300000 mouseto 260 22"
  echo "+300000 button up"
}
copy_tool() {               # duplicate a master tool at $1,$2, drag the copy
  echo "+1 mouseto $1 $2"
  echo "+300000 click"
  echo "+3000000 mouseto 100 8"
  echo "+200000 button down"
  echo "+300000 mouseto 100 97"   # File/Print, Duplicate
  echo "+300000 button up"
  echo "+60000000 mouseto 0 0"
  drag $(($1 + 22)) $(($2 + 17))
  echo "+30000000 mouseto 607 160" # Copy: make the first copy
  echo "+300000 click"
  echo "+100000000 mouseto 0 0"
}
# app, tool x y, stationery x y (from each diskette's own window layout)
APPS="calc 220 215 341 215
draw 214 195 334 195
graph 222 200 343 200
list 215 208 338 208
terminal 208 195 330 195"

{
  echo "60000000 mouseto 0 0"
  # LisaWrite: the tool is moved, then its stationery.
  open_disk write-1
  drag 480 270
  echo "+60000000 mouseto 0 0"
  drag 366 228
  echo "+30000000 mouseto 0 0"
  eject
  # The other applications are all done in the same way.
  echo "$APPS" | while read -r app tx ty px py; do
    open_disk "$app"
    copy_tool "$tx" "$ty"
    drag "$px" "$py"
    echo "+30000000 mouseto 0 0"
    eject
  done
  # LisaProject opens its examples folder over the disk window: set that
  # aside (File/Print, Set Aside) first.
  echo "+1 insert $OUT/app-project.image"
  echo "+30000000 mouseto 300 152"
  echo "+300000 click"
  echo "+10000000 mouseto 100 8"
  echo "+200000 button down"
  echo "+300000 mouseto 100 37"
  echo "+300000 button up"
  echo "+40000000 mouseto 0 0"
  copy_tool 214 195
  drag 341 195
  echo "+30000000 mouseto 0 0"
  eject
  # Show the hard disk, then shut down.
  echo "+20000000 mouseto $HDX $HDY"
  echo "+300000 click"
  echo "+150000 click"
  echo "+40000000 screen build/apps-installed.pbm"
  echo "+1 power"
} > "$SCRIPT"

# Work on a copy, and check at the end that the Lisa turned off cleanly.
cp "$SRC" "$HD"
LOG=build/install-apps.log
build/lisarun --disk '' --hd "$HD" --no-forcing --input "$SCRIPT" --steps 4000000000 2>&1 | grep -v '^input:' | tee "$LOG"
if ! grep -q '^powered off by the OS' "$LOG"; then
  echo "install-office-apps: the Lisa did not shut down at the end, so the clicks went astray" >&2
  echo "  (most often: $SRC was not shut down cleanly, and the OS stopped to offer a disk check)." >&2
  echo "  Run scripts/install-office.sh again for a clean $SRC, then this script." >&2
  exit 1
fi
echo "applications installed onto $HD (build/apps-installed.pbm)"
