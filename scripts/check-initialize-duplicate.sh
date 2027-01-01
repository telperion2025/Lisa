#!/usr/bin/env bash
# check-initialize-duplicate.sh - the Office System initializes a blank
# floppy image and a duplicated document is copied onto it (roadmap
# step 878).
#
#   scripts/check-initialize-duplicate.sh [DAILY_HD]   (default build/daily-hd.img)
#
# Starts from the hard disk scripts/check-office-daily.sh leaves (its
# LisaWrite document open at start-up), on a copy. A blank 400K DC42
# image, as the window's "New blank 400K disk" makes it, is inserted; the
# Office System says it is not in Lisa format and the script clicks
# Initialize. The LisaWrite document is saved and put away, Duplicated
# (File/Print, Duplicate) and the copy dragged onto the Diskette icon;
# the Diskette is opened (build/initdup-diskette.pbm) and the power
# turned off, which saves the floppy. The check: the document's text is
# in the floppy image, whose DC42 checksums are good.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."
SRC=${1:-build/daily-hd.img}
[ -f "$SRC" ] || { echo "no $SRC: run scripts/check-office-daily.sh first" >&2; exit 1; }
make -s build/lisarun
HD=build/initdup-hd.img
FD=build/initdup-blank.dc42
cp "$SRC" "$HD"
# A blank image: DC42's header, and nothing but zeros behind it.
python3 -I - "$FD" <<'PY'
import struct, sys
name = b'blank 400K'
hdr = bytes([len(name)]) + name.ljust(63, b'\0') + struct.pack('>IIII', 409600, 9600, 0, 0) + bytes([0, 2]) + b'\x01\x00'
open(sys.argv[1], 'wb').write(hdr + bytes(409600 + 9600))
PY
# Pulls down the menu at X and chooses the line at Y.
menu() { echo "+1 mouseto $1 8"; echo "+1000000 button down"; echo "+300000 mouseto $1 $2"; echo "+3000000 button up"; }
# The session: each line says how many steps after the last event something
# happens.
{
  echo "60000000 mouseto 0 0"
  echo "+1 insert $FD"
  echo "+60000000 mouseto 598 290"     # not in Lisa format: Initialize
  echo "+300000 click"
  echo "+150000000 screen build/initdup-initialized.pbm"
  echo "+1 mouseto 300 100"            # the open LisaWrite document
  echo "+300000 click"
  echo "+80000000 mouseto 0 0"
  menu 100 67                          # File/Print, Save & Put Away
  echo "+60000000 mouseto 0 0"
  menu 100 98                          # File/Print, Duplicate
  echo "+60000000 mouseto 62 68"       # the copy, selected
  echo "+1000000 button down"
  echo "+1000000 mouseto 62 200"
  echo "+1000000 mouseto 60 335"       # onto the Diskette icon
  echo "+2000000 button up"
  echo "+150000000 mouseto 60 335"
  echo "+300000 click"
  echo "+3000000 mouseto 0 0"
  menu 100 82                          # File/Print, Open the Diskette
  echo "+150000000 screen build/initdup-diskette.pbm"
  echo "+1 power"
} > build/initdup.input
# Run it. The floppy is saved when the Lisa turns itself off.
build/lisarun --disk '' --hd "$HD" --no-forcing --input build/initdup.input \
  --steps 1500000000 --save-floppies 2>&1 | grep -v '^input:' > build/initdup.log
# Look for the text of the document on the floppy, and check the sum.
python3 -I - "$FD" <<'PY'
import struct, sys
d = open(sys.argv[1], 'rb').read()
size, tsize, dsum, tsum = struct.unpack('>IIII', d[64:80])
def cs(b):
    s = 0
    for i in range(0, len(b), 2):
        s = (s + (b[i] << 8 | b[i + 1])) & 0xFFFFFFFF
        s = ((s >> 1) | (s << 31)) & 0xFFFFFFFF
    return s
data = d[84:84 + size]
if cs(data) != dsum:
    sys.exit('check-initialize-duplicate: the floppy image data checksum is bad')
if b'Hello from the emulated Lisa' not in data:
    sys.exit('check-initialize-duplicate: the duplicated document is not on the floppy')
print('check-initialize-duplicate: initialized, and the duplicate is on the floppy (build/initdup-diskette.pbm)')
PY
