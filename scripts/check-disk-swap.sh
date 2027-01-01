#!/usr/bin/env bash
# check-disk-swap.sh - the M8 disk swapping and settings, end to end
# (make swapcheck; part of make test).
#
#   scripts/check-disk-swap.sh
#
# 1. Settings: a settings file is read and a flag overrides it
#    (lisarun --settings FILE --print-settings).
# 2. The Office System 3.0 installed from its five disks, swapped as the
#    installer ejects each one, with --save-floppies: the installer is
#    driven as scripts/install-office.sh drives it, then OK, Finished and Off,
#    so the OS turns the power off. Every disk the OS wrote to must be
#    saved back to its file as a good DC42 image (checksums recomputed);
#    the hard disk must then start up on its own (no floppy: lisarun's
#    boot forcing starts the hard disk) and turn off cleanly.
#
# Works on copies in build/swap; the TOSEC images are not touched.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

make -s build/lisarun build/disks/tosec/LisaOffice-Disk1of5.image
W=build/swap
rm -rf "$W"; mkdir -p "$W"
fail() { echo "check-disk-swap: FAIL: $*" >&2; exit 1; }

# 1. settings file, then a flag over it
printf '# test\nmodel = 2/10\nram = 2M\nspeed = cycles\n' > $W/m.settings
out=$(build/lisarun --settings $W/m.settings --ram 512K --print-settings)
grep -qx 'model = 2/10' <<<"$out" || fail "model from the file"
grep -qx 'ram = 512K' <<<"$out" || fail "--ram overrides the file"
grep -qx 'speed = cycles' <<<"$out" || fail "speed from the file"
echo "check-disk-swap: settings file read, flag overrides it"

# 2. install by swapping disks, saving them back
for d in 1 2 3 4 5; do cp build/disks/tosec/LisaOffice-Disk${d}of5.image $W/office-$d.image; done
{
  echo "25000000 mouseto 600 216"     # Install
  echo "+500000 click"
  echo "+20000000 mouseto 600 121"    # OK: the disk on the internal connector
  echo "+500000 click"
  echo "+15000000 mouseto 600 173"    # Continue: erase and initialize
  echo "+500000 click"
  echo "+80000000 mouseto 600 70"     # Don't Share
  echo "+500000 click"
  for d in 2 3 4 5 1; do
    echo "+1 insert $W/office-$d.image"
    echo "+1 mouseto 600 118"         # Continue
    echo "+500000 click"
  done
  echo "+40000000 mouseto 605 118"    # OK: "software has been installed"
  echo "+500000 click"
  echo "+10000000 mouseto 600 70"     # Finished
  echo "+500000 click"
  echo "+10000000 mouseto 600 70"     # Off
  echo "+500000 click"
} > $W/install.input
# The run has to end with the Lisa turning itself off.
log=$(build/lisarun --disk $W/office-1.image --hd $W/hd.img --save-floppies \
        --input $W/install.input --steps 1500000000 2>&1 | grep -v '^input:')
grep -q 'powered off by the OS' <<<"$log" || { echo "$log"; fail "the install did not end with the power off"; }
# Compare each disk with the original, and work out the two checksums of its
# DC42 file again.
python3 -I - "$W" <<'PY' || fail "floppy images not saved back as good DC42 images"
import struct, sys, os
w = sys.argv[1]
def cks(b):
    s = 0
    for i in range(0, len(b), 2):
        s = (s + (b[i] << 8 | b[i + 1])) & 0xffffffff
        s = ((s >> 1) | (s << 31)) & 0xffffffff
    return s
changed = 0
for d in range(1, 6):
    a = open(os.path.join(w, 'office-%d.image' % d), 'rb').read()
    o = open('build/disks/tosec/LisaOffice-Disk%dof5.image' % d, 'rb').read()
    dsize, tsize, dck, tck = struct.unpack('>IIII', a[64:80])
    ok = cks(a[84:84 + dsize]) == dck and cks(a[84 + dsize + 12:84 + dsize + tsize]) == tck
    print('disk %d: %s, %s' % (d, 'changed' if a != o else 'unchanged', 'checksums good' if ok else 'BAD CHECKSUMS'))
    if not ok: sys.exit(1)
    changed += a != o
if changed == 0:
    print('no disk was written back'); sys.exit(1)
PY
echo "check-disk-swap: installed by swapping five disks; disks saved back"

# The hard disk alone: start up, take a picture, and press the power button.
printf '60000000 screen %s\n+1 power\n' $W/desktop.pbm > $W/boot.input
log=$(build/lisarun --disk '' --hd $W/hd.img --input $W/boot.input --steps 300000000 2>&1 | grep -v '^input:')
grep -q 'powered off by the OS' <<<"$log" || { echo "$log"; fail "the hard disk did not start up and turn off"; }
echo "check-disk-swap: the hard disk starts up and turns off (screen: $W/desktop.pbm)"
