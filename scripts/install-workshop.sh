#!/usr/bin/env bash
# install-workshop.sh - install the Lisa Workshop 3.0 onto an emulated 5 MB
# ProFile, then boot it from the hard disk.
#
#   scripts/install-workshop.sh [HD_IMAGE]      (default build/workshop-hd.img)
#
# Disks 1 and 2 are the bitsavers images that lisarun boots by default
# (~/mirrors/bitsavers-lisa/bits/workshop_3.0); disks 3-6 come from the TOSEC
# set in images/disks (Lisa WorkShop (1984)(Apple)(Disk N of 9)), unpacked to
# build/disks. The installer is driven by a lisarun input script: Install,
# OK (the disk on the internal connector), Continue (erase), Don't Share,
# then each diskette as the installer ejects the last one, then disk 1 again.
#
# Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

HD=${1:-build/workshop-hd.img}
# MODEL=2/5 or 2/10 picks lisarun --model (see install-office.sh).
MODEL_ARGS=()
[ -n "${MODEL:-}" ] && MODEL_ARGS+=(--model "$MODEL")
TAG=$(basename "$HD" .img)
WS="${LISA_BITS:-$HOME/mirrors/bitsavers-lisa/bits}/workshop_3.0"
TOSEC=images/disks/Apple_Lisa_TOSEC_2012_04_23.zip
OUT=build/disks

make -s build/lisarun
mkdir -p "$OUT"
if [ ! -f "$TOSEC" ]; then
  # No TOSEC set: the bitsavers images of disks 3-6 are the same 3.0 set.
  for d in 3 4 5 6; do
    cp -f "$WS"/688-00*_Pascal_Workshop_3.0_$d.dc42 "$OUT/workshop-$d.image"
  done
else
python3 -I - "$TOSEC" "$OUT" <<'EOF'
import io, os, sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
for n in z.namelist():
    for d in range(3, 7):
        if n.endswith('Lisa WorkShop (1984)(Apple)(Disk %d of 9).zip' % d):
            inner = zipfile.ZipFile(io.BytesIO(z.read(n)))
            m = [x for x in inner.namelist() if x.endswith('.image')][0]
            open(os.path.join(sys.argv[2], 'workshop-%d.image' % d), 'wb').write(inner.read(m))
EOF
fi

SCRIPT=build/install-$TAG.input
{
  echo "25000000 mouseto 600 208"     # Install
  echo "+500000 click"
  echo "+20000000 mouseto 600 121"    # OK: the disk on the internal connector
  echo "+500000 click"
  echo "+15000000 mouseto 600 173"    # Continue: erase and initialize
  echo "+500000 click"
  echo "+80000000 mouseto 600 70"     # Don't Share (no MacWorks part)
  echo "+500000 click"
  for d in 2 3 4 5 6 1; do
    case $d in
      1) f="$WS/688-0036_Pascal_Workshop_3.0_1.dc42" ;;
      2) f="$WS/688-0037_Pascal_Workshop_3.0_2.dc42" ;;
      *) f="$OUT/workshop-$d.image" ;;
    esac
    echo "+1 insert $f"
    echo "+1 mouseto 600 118"         # Continue
    echo "+500000 click"
  done
  echo "+40000000 mouseto 607 117"    # OK: minimal Workshop installed
  echo "+500000 click"
  echo "+20000000 screen build/$TAG-install-done.pbm"
} > "$SCRIPT"

rm -f "$HD"
build/lisarun ${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"} --hd "$HD" --input "$SCRIPT" --steps 1400000000 2>&1 | grep -v '^input:'
echo "installed onto $HD; starting up from it (boot ROM, no shortcuts):"
printf '60000000 screen build/%s-boot.pbm\n' "$TAG" > build/boot-$TAG.input
build/lisarun ${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"} --disk '' --hd "$HD" --no-forcing --input build/boot-$TAG.input --steps 60000000 2>&1 | grep -v '^input:'
