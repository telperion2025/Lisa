#!/usr/bin/env bash
# rom-probe.sh - boot a ProFile whose boot block calls the boot ROM's
# hard-disk read ($FE0090), floppy read ($FE0094) and checksum ($FE00BC)
# with chosen arguments, and print what each returned (stage 0b of
# docs/synthetic-roms.md, tests T1, T2 and T4; later the S3 entry-point
# test of a replacement ROM against the same expectations).
#
#   scripts/rom-probe.sh [lisarun options]     (e.g. --boot-rom H)
#
# Needs the m68k binutils (m68k-linux-gnu-as/ld, or M68K_PREFIX) and a
# floppy image for the floppy calls (FLOPPY, default
# build/disks/office-1.image, which scripts/install-office.sh unpacks).
#
# Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."
P=${M68K_PREFIX:-m68k-linux-gnu-}
OUT=build/rom-probe
mkdir -p "$OUT"
make -s build/lisarun
"${P}as" -m68000 -o "$OUT/probe.o" tests/rom-probe/probe.s
"${P}ld" -Ttext=0x20000 --oformat binary -o "$OUT/probe.bin" "$OUT/probe.o"
python3 -I - "$OUT/probe.bin" "$OUT/probe.img" <<'PY'
import sys
b = open(sys.argv[1], 'rb').read()
assert len(b) <= 512, 'boot block too big'
img = bytearray(532 * 9728)            # a 5 MB ProFile: 20-byte tag, 512 data bytes a block
img[4] = img[5] = 0xAA                 # the boot block's id
img[20:20 + len(b)] = b
open(sys.argv[2], 'wb').write(img)
PY
FLOPPY=${FLOPPY:-build/disks/office-1.image}
disk=()
[ -f "$FLOPPY" ] && disk=(--disk "$FLOPPY")
build/lisarun --model 2/5 --hd "$OUT/probe.img" "${disk[@]}" --boot-hd --fixed-clock \
  --steps 200000000 --dump 1000:200 "$@" > "$OUT/run.txt" 2>&1
python3 -I - "$OUT/run.txt" <<'PY'
import sys
mem = bytearray()
for line in open(sys.argv[1]):
    if len(line) > 8 and line[6] == ':' and line[:6].isalnum():
        mem += bytes(int(x, 16) for x in line[7:].split()[:16])
names = ['$90 block 1', '$90 block 9728 (past the end)', '$90 block $FFFFFF',
         '$94 drive $80 sector 0 track 0', '$94 sector 30', '$94 track 90', '$94 drive 0'] + \
        ['$BC ' + p for p in ('0000 0000 0000 0000', '0001 0000 0000 0000', '0000 0001 0000 0000',
                               '0000 0000 0000 0001', '8000 0000 0000 0000', '0000 8000 0000 0000',
                               '1234 5678 9ABC DEF0', 'FFFF FFFF FFFF FFFF')]
end = mem.find(b'PROB')
if end < 0:
    sys.exit('rom-probe: the probe did not finish (no end mark at $1000+)')
for i, n in enumerate(names):
    r = mem[20 * i:20 * i + 20]
    w = [int.from_bytes(r[k:k + 4], 'big') for k in range(0, 20, 4)]
    print('%-34s D0=%08X D2=%08X D3=%08X A0=%08X carry=%d' % (n, w[0], w[1], w[2], w[3], w[4] & 1))
PY
