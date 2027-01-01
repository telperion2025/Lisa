#!/usr/bin/env bash
# check-granny-smith.sh - start the Lisa Office System in granny-smith, the
# second differential runner (step 14), from the same boot ROM and ProFile
# image lisarun uses, and save the screen.
#
#   scripts/check-granny-smith.sh [PROFILE_IMAGE] [CYCLES]
#
# PROFILE_IMAGE defaults to build/office-hd.img (raw 532-byte blocks, as
# lisarun keeps them; scripts/install-office.sh makes it), CYCLES to
# 120000000. GS_HEADLESS names granny-smith's headless build (default
# /tmp/ext/granny-smith/build/headless/gs-headless; pappadf/granny-smith,
# MIT, built with `make -f Makefile.headless`, which needs the m68k
# binutils). The Lisa is a Lisa 2 with 1 MB and ROM H; the parameter
# memory says start up from the ProFile (granny-smith's pram_init(2), as
# its own Lisa tests do). The screen goes to build/granny-smith/screen.png;
# the script fails unless the run reaches the Office System's desktop,
# which it checks by comparing the menu bar with lisarun's
# (tests/golden data is not used: the two draw the same pixels).
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

HD=${1:-build/office-hd.img}
CYCLES=${2:-120000000}
GS=${GS_HEADLESS:-/tmp/ext/granny-smith/build/headless/gs-headless}
[ -x "$GS" ] || { echo "no granny-smith at $GS (set GS_HEADLESS)" >&2; exit 2; }
[ -f "$HD" ] || { echo "no $HD" >&2; exit 2; }
OUT=$(pwd)/build/granny-smith
mkdir -p "$OUT"

# granny-smith wants the ROM in one file: the high and the low bytes taken in
# turn.
python3 - "$OUT/lisa2H.rom" <<'EOF'
import sys
lo = open('images/roms/lisa/lisa2_boot_lo_H.bin', 'rb').read()
hi = open('images/roms/lisa/lisa2_boot_hi_H.bin', 'rb').read()
open(sys.argv[1], 'wb').write(bytes(b for pair in zip(hi, lo) for b in pair))
EOF
cp "$HD" "$OUT/profile.img"; chmod u+w "$OUT/profile.img"
# Its run is described by a small Lua script.
cat > "$OUT/boot.lua" <<EOF
machine.disk.insert("$OUT/profile.img")
assert(machine.disk.pram_init(2, false), "pram_init failed")
machine.scheduler.run($CYCLES)
machine.screen.save("$OUT/screen.png")
quit()
EOF
"$GS" rom="$OUT/lisa2H.rom" model=lisa ram=1024 script="$OUT/boot.lua" > "$OUT/run.log" 2>&1
grep -E "^ROM:|Screenshot" "$OUT/run.log"

# lisarun's desktop for the same image, and the menu bar compared.
cp "$HD" "$OUT/lisarun-hd.img"; chmod u+w "$OUT/lisarun-hd.img"
make -s build/lisarun
build/lisarun --model 2/5 --ram 1M --hd "$OUT/lisarun-hd.img" --disk '' \
  --steps 150000000 --screen "$OUT/lisarun.pbm" > /dev/null 2>&1
# Compare the menu bars dot by dot.
python3 - "$OUT/screen.png" "$OUT/lisarun.pbm" <<'EOF'
import sys
from PIL import Image
gs = Image.open(sys.argv[1]).convert('1')
lr = Image.open(sys.argv[2]).convert('1')
box = (0, 0, 400, 16)          # the menu bar: Desk, File/Print, Edit, Housekeeping
a, b = gs.crop(box).tobytes(), lr.crop(box).tobytes()
diff = sum(bin(x ^ y).count('1') for x, y in zip(a, b))
print('menu bar: %d pixels differ between granny-smith and lisarun' % diff)
sys.exit(0 if diff == 0 else 1)
EOF
