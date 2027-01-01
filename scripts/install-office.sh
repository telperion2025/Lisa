#!/usr/bin/env bash
# install-office.sh - install the Lisa Office System 3.0 (7/7) onto an
# emulated 5 MB ProFile, then start it up through the boot ROM.
#
#   scripts/install-office.sh [HD_IMAGE]      (default build/office-hd.img)
#
# The five diskettes are the TOSEC "LisaOffice (1984)(Apple)(Disk N of 5)"
# images in images/disks, unpacked to build/disks. The installer is driven
# by a lisarun input script: Install, OK (the disk on the internal
# connector), Continue (erase), Don't Share, then disks 2-5 and disk 1
# again as the installer ejects each one. It ends with "The Lisa Office
# System software has been installed".
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

HD=${1:-build/office-hd.img}
# MODEL=2/5, 2/10 (the Widget) or lisa1 picks lisarun --model; empty keeps
# lisarun's own machine. RAM=512K..2M sets the memory.
MODEL_ARGS=()
[ -n "${MODEL:-}" ] && MODEL_ARGS+=(--model "$MODEL")
[ -n "${RAM:-}" ] && MODEL_ARGS+=(--ram "$RAM")
SHOT=${SHOT:-build/office-desktop.pbm}
TOSEC=images/disks/Apple_Lisa_TOSEC_2012_04_23.zip
OUT=build/disks

make -s build/lisarun
mkdir -p "$OUT"
# Take the five diskettes out of the TOSEC set.
python3 -I - "$TOSEC" "$OUT" <<'PY'
import io, os, sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
for n in z.namelist():
    for d in range(1, 6):
        if n.endswith('LisaOffice (1984)(Apple)(Disk %d of 5).zip' % d):
            inner = zipfile.ZipFile(io.BytesIO(z.read(n)))
            m = [x for x in inner.namelist() if x.endswith('.image')][0]
            open(os.path.join(sys.argv[2], 'office-%d.image' % d), 'wb').write(inner.read(m))
PY

# What to click, and when. The numbers are steps after the event before.
TAG=$(basename "$HD" .img)
SCRIPT=build/install-$TAG.input
{
  echo "25000000 mouseto 600 216"     # Install
  echo "+500000 click"
  echo "+20000000 mouseto 600 121"    # OK: the disk on the internal connector
  echo "+500000 click"
  echo "+15000000 mouseto 600 173"    # Continue: erase and initialize
  echo "+500000 click"
  echo "+80000000 mouseto 600 70"     # Don't Share (no MacWorks part)
  echo "+500000 click"
  for d in 2 3 4 5 1; do
    echo "+1 insert $OUT/office-$d.image"
    echo "+1 mouseto 600 118"         # Continue
    echo "+500000 click"
  done
  echo "+40000000 screen build/$TAG-install-done.pbm"
} > "$SCRIPT"

# Start with an empty disk, and run the installer.
rm -f "$HD"
build/lisarun ${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"} --disk "$OUT/office-1.image" --hd "$HD" --input "$SCRIPT" --steps 1000000000 2>&1 | grep -v '^input:'
echo "installed onto $HD; starting up from it (boot ROM, no shortcuts):"
# Then press the power button, so that the OS shuts down and leaves the
# ProFile clean (otherwise the next start-up offers to check the disk).
printf '60000000 screen %s\n+1 power\n' "$SHOT" > build/boot-$TAG.input
build/lisarun ${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"} --disk '' --hd "$HD" --no-forcing --input build/boot-$TAG.input --steps 200000000 2>&1 | grep -v '^input:'
