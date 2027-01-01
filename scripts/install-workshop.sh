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
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

# The disk to make, and the diskettes for it.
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
# Take disks 3 to 6 out of the TOSEC set.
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

# Work on writable copies of disks 1 and 2: a read-only image is a
# write-protected diskette, which the installer can't start from.
cp -f "$WS/688-0036_Pascal_Workshop_3.0_1.dc42" "$OUT/workshop-1.image"
cp -f "$WS/688-0037_Pascal_Workshop_3.0_2.dc42" "$OUT/workshop-2.image"
chmod u+w "$OUT"/workshop-[1-6].image

# What to click, and when.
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
    echo "+1 insert $OUT/workshop-$d.image"
    echo "+1 mouseto 600 118"         # Continue
    echo "+500000 click"
  done
  echo "+40000000 mouseto 607 117"    # OK: minimal Workshop installed
  echo "+500000 click"
  echo "+20000000 screen build/$TAG-install-done.pbm"
} > "$SCRIPT"

# Install. The number of blocks written shows whether it worked.
rm -f "$HD"
build/lisarun ${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"} --disk "$OUT/workshop-1.image" --hd "$HD" --input "$SCRIPT" --steps 1400000000 2>&1 | grep -v '^input:' |
  tee "build/install-$TAG.log"
written=$(sed -n 's/^profile: .* read, \([0-9]*\) written.*/\1/p' "build/install-$TAG.log")
[ "${written:-0}" -gt 1000 ] || {
  echo "install-workshop: the installer wrote ${written:-0} blocks to $HD; it did not install" >&2; exit 1; }
echo "installed onto $HD; starting up from it (boot ROM, no shortcuts):"
# Start from the new disk and take a picture.
printf '60000000 screen build/%s-boot.pbm\n' "$TAG" > build/boot-$TAG.input
build/lisarun ${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"} --disk '' --hd "$HD" --no-forcing --input build/boot-$TAG.input --steps 60000000 2>&1 | grep -v '^input:'
