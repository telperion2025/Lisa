#!/usr/bin/env bash
# rom-probe.sh - boot a ProFile whose boot block calls the boot ROM's
# hard-disk read ($FE0090), floppy read ($FE0094) and checksum ($FE00BC)
# and the no-op entries with chosen arguments, and check what each returned
# against docs/synthetic-roms-spec.md (scripts/rom-probe-check.py; stage 0b of
# docs/synthetic-roms.md, tests T1, T2 and T4; later the S3 entry-point
# test of a replacement ROM against the same expectations).
#
#   scripts/rom-probe.sh [lisarun options]     (e.g. --boot-rom H)
#
# Needs the m68k binutils (m68k-linux-gnu-as/ld, or M68K_PREFIX) and a
# floppy image for the floppy calls (FLOPPY, default
# build/disks/office-1.image, which scripts/install-office.sh unpacks).
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."
P=${M68K_PREFIX:-m68k-linux-gnu-}
OUT=build/rom-probe
mkdir -p "$OUT"
make -s build/lisarun
# Assemble and link the boot block's program.
"${P}as" -m68000 -o "$OUT/probe.o" tests/rom-probe/probe.s
"${P}ld" -Ttext=0x20000 --oformat binary -o "$OUT/probe.bin" "$OUT/probe.o"
# Make a ProFile image with it: the program in blocks 0 to 3 and a pattern in
# block 10.
python3 -I - "$OUT/probe.bin" "$OUT/probe.img" <<'PY'
import sys
b = open(sys.argv[1], 'rb').read()
assert len(b) <= 4 * 512, 'probe too big for blocks 0-3'
img = bytearray(532 * 9728)            # a 5 MB ProFile: 20-byte header, 512 data bytes a block
img[4] = img[5] = 0xAA                 # the boot block's id
for n in range(4):
    img[532 * n + 20:532 * n + 20 + 512] = b[512 * n:512 * (n + 1)].ljust(512, b'\0')
img[4] = img[5] = 0xAA
blk = 532 * 10                         # block 10: the pattern rom-probe-check.py expects
img[blk:blk + 20] = bytes((0x40 + i) & 0xFF for i in range(20))
img[blk + 20:blk + 532] = bytes((i * 7 + 3) & 0xFF for i in range(512))
open(sys.argv[2], 'wb').write(img)
PY
FLOPPY=${FLOPPY:-build/disks/office-1.image}
disk=()
[ -f "$FLOPPY" ] && disk=(--disk "$FLOPPY")
# Run it and print the memory where the results are, and then compare them.
build/lisarun --model 2/5 --hd "$OUT/probe.img" "${disk[@]}" --boot-hd --fixed-clock \
  --steps 200000000 --dump 1000:3200 "$@" > "$OUT/run.txt" 2>&1
python3 scripts/rom-probe-check.py "$OUT/run.txt" "$OUT/probe.bin"
