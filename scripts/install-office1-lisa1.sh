#!/usr/bin/env bash
# install-office1-lisa1.sh - on an emulated Lisa 1, install the Lisa Office
# System 1.0 from its two Twiggy diskettes onto a blank 5 MB ProFile, then
# start it up from the ProFile.
#
#   scripts/install-office1-lisa1.sh TWIGGY_DIR [HD_IMAGE]
#
# TWIGGY_DIR holds the bitsavers Twiggy images (bits/Apple/Lisa/twiggy):
# t001_Office_System_I.dc42 and t008_Office_System_II.dc42. HD_IMAGE
# defaults to build/office1-hd.img.
#
# The machine boots disk 1 from the upper drive (the boot forcing starts up
# from drive 1 on a Lisa 1). The script clicks Install, puts disk 2 in the
# lower drive when the installer asks for it and clicks Continue, OK at
# "The startup software has been installed", and Done when it asks for
# more diskettes, Finished in the installer's menu and Off, which shuts
# the Lisa down and leaves the ProFile clean. Then it starts the Lisa up
# from the ProFile and clicks
# Start in the Environments window.
#
# Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

TW=${1:?usage: scripts/install-office1-lisa1.sh TWIGGY_DIR [HD_IMAGE]}
HD=${2:-build/office1-hd.img}
make -s build/lisarun

SCRIPT=build/install-office1.input
cat > "$SCRIPT" <<EOF
250000000 mouseto 600 180
+500000 click
+60000000 insert-lower $TW/t008_Office_System_II.dc42
+1 mouseto 600 118
+500000 click
+80000000 mouseto 603 118
+500000 click
+30000000 mouseto 600 70
+500000 click
+40000000 mouseto 600 70
+500000 click
+30000000 screen build/office1-install-done.pbm
+1 mouseto 600 70
+500000 click
EOF
rm -f "$HD"
build/lisarun --lisa1 --disk "$TW/t001_Office_System_I.dc42" --hd "$HD" --input "$SCRIPT" \
  --steps 600000000 --fixed-clock 2>&1 | grep -v '^input:'

echo "installed onto $HD; starting up from it:"
cat > build/boot-office1.input <<'EOF'
200000000 mouseto 548 223
+500000 click
+150000000 screen build/office1-desktop.pbm
EOF
build/lisarun --lisa1 --hd "$HD" --boot-hd --input build/boot-office1.input \
  --steps 360000000 --fixed-clock 2>&1 | grep -v '^input:'
