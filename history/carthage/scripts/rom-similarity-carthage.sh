#!/bin/sh
# rom-similarity-carthage.sh - the tuning run of the ROM similarity check
# (docs/synthetic-roms.md section 9): Carthage's kernel, written in this
# project without Apple's code, must pass scripts/rom-similarity.py. Its
# keyboard tables are exempted, as the replacement ROM's will be: the order
# of the Lisa keyboard's key codes is set by the hardware, so every keycode
# table matches Apple's.
#
#   scripts/rom-similarity-carthage.sh     (after make carthage)
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -e
cd "$(dirname "$0")/.."
K=build/carthage/sys/kernel.bin
[ -f "$K" ] || { echo "no $K: run make carthage first" >&2; exit 2; }
# Find the keyboard tables in the kernel and write them down as an exception.
python3 - "$K" > build/carthage-similarity-map.json <<'PY'
import json, sys
k = open(sys.argv[1], "rb").read()
lo, hi = k.find(b"90uijk[]"), k.find(b"()UIJK{}")
assert lo > 0 and hi > lo, "keyboard tables not found"
print(json.dumps({"exceptions": [[lo - 0x40, hi + 0x40, "keyboard tables"]]}))
PY
python3 scripts/rom-similarity.py "$K" --map build/carthage-similarity-map.json \
    --report build/carthage-similarity.txt
