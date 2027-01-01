#!/usr/bin/env bash
# check-tosec-boots.sh - start a Lisa 2/5 from each diskette of the TOSEC
# Apple Lisa set, headless, and check what happens: the M3 "boot test"
# steps of the roadmap.
#
#   scripts/check-tosec-boots.sh [NAME ...]   (default: all 30 disks)
#
# NAME is an image in build/disks/tosec (scripts/unpack-tosec.py makes
# them), without .image. Each disk is started with the boot ROM's own
# start-up (the forcing picks the floppy), 60 million steps, no hard disk.
#
# The startup disks are the first diskette of each installer (Office
# System, both masterings, and the Workshop) and LisaTest's first: the
# boot ROM reads the boot block, the loader on the disk loads the
# system, and the run ends with the CPU in the system's code (not the
# ROM's) after hundreds of sectors read. Every other diskette has the
# same boot block but no system to load: the loader gives up and the boot
# ROM shows its startup-disk alert (a diskette icon, Continue and Startup
# From...), ending in the ROM after a few dozen sectors. That is what a
# real Lisa does with them [C: Lisa Office System owner's guide; the
# Workshop and Office System install guides start from disk 1 only].
#
# Also compares the boot blocks (block 0, data and tag) of the Office
# System disk 1s of the two masterings and of the Workshop disk 1s
# (TOSEC and bitsavers 688-0036, when present).
#
# Screens go to build/tosec-boot/NAME.png, logs to build/tosec-boot/NAME.log;
# a table of the results to build/tosec-boot/results.txt.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

[ -n "${LISARUN_NOBUILD:-}" ] || make -s build/lisarun
[ -f build/disks/tosec/LisaOffice-Disk1of5.image ] || python3 -I scripts/unpack-tosec.py >/dev/null
OUT=build/tosec-boot
mkdir -p "$OUT"
BITS=${BITSAVERS:-$HOME/mirrors/bitsavers-lisa/bits}

# The four disks that a Lisa can start from.
STARTUP=" LisaOffice-Disk1of5 LisaOfficeSystem-Disk1of5 LisaWorkShop-Disk1of9 LisaTest-Disk1of2 "

# The disks given, or all of them.
if [ $# -gt 0 ]; then
  NAMES=("$@")
else
  NAMES=()
  for f in build/disks/tosec/*.image; do NAMES+=("$(basename "$f" .image)"); done
fi

fail=0
: > "$OUT/results.txt"
printf '%-28s %-10s %8s %8s  %s\n' DISK EXPECT SECTORS PC RESULT | tee -a "$OUT/results.txt"
# One start for each disk.
for n in "${NAMES[@]}"; do
  img=build/disks/tosec/$n.image
  [ -f "$img" ] || { echo "no $img" >&2; exit 1; }
  ${LISARUN:-build/lisarun} --model 2/5 --disk "$img" --fixed-clock --steps 60000000 \
    --screen "$OUT/$n.pbm" > "$OUT/$n.log" 2>&1 || true
  python3 scripts/pbm-to-png.py "$OUT/$n.pbm" "$OUT/$n.png" >/dev/null 2>&1 || true
  # How many sectors were read, and where the processor was at the end.
  sectors=$(sed -n 's/^floppy controller: [0-9]* commands, \([0-9]*\) sectors read.*/\1/p' "$OUT/$n.log")
  pc=$(sed -n 's/.* PC=\([0-9A-F]*\) .*/\1/p' "$OUT/$n.log" | tail -1)
  case "$STARTUP" in *" $n "*) expect=startup ;; *) expect=no-system ;; esac
  inrom=no; [ "${pc:0:2}" = FE ] && inrom=yes
  # Judge it: a startup disk has to leave the ROM, and the others have to stay
  # in it.
  if grep -q -i 'halt\|unhandled exception' "$OUT/$n.log"; then
    result="FAIL: halted"
  elif [ "$expect" = startup ]; then
    if [ "$inrom" = no ] && [ "${sectors:-0}" -ge 200 ]; then result=ok; else result="FAIL: did not start"; fi
  else
    if [ "$inrom" = yes ] && [ "${sectors:-0}" -ge 1 ] && [ "${sectors:-0}" -lt 200 ]; then result=ok
    else result="FAIL: expected the startup-disk alert"; fi
  fi
  [ "$result" = ok ] || fail=1
  printf '%-28s %-10s %8s %8s  %s\n' "$n" "$expect" "${sectors:-?}" "${pc:-?}" "$result" | tee -a "$OUT/results.txt"
done

# Boot block comparisons: block 0's 512 bytes and its 12-byte tag.
python3 -I - "$BITS" <<'PY' | tee -a "$OUT/results.txt"
import hashlib, os, sys
bits = sys.argv[1]
def boot(path):
    d = open(path, 'rb').read()
    ds = int.from_bytes(d[64:68], 'big')
    return d[84:84 + 512], d[84 + ds:84 + ds + 12]
def compare(title, paths):
    paths = [p for p in paths if os.path.exists(p)]
    blocks = [boot(p) for p in paths]
    same_code = len({b for b, _ in blocks}) == 1
    print('%s: %d disks, boot block code %s (md5 %s)' % (
        title, len(paths), 'identical' if same_code else 'DIFFERS',
        ', '.join(hashlib.md5(b).hexdigest()[:12] for b, _ in blocks)))
    for p, (_, t) in zip(paths, blocks):
        print('  %-48s tag %s' % (os.path.basename(p), t.hex()))
    return same_code
t = 'build/disks/tosec/'
ok = compare('Office System disk 1s', [t + 'LisaOffice-Disk1of5.image', t + 'LisaOfficeSystem-Disk1of5.image'])
ok &= compare('Workshop disk 1s', [t + 'LisaWorkShop-Disk1of9.image',
              os.path.join(bits, 'workshop_3.0/688-0036_Pascal_Workshop_3.0_1.dc42')])
sys.exit(0 if ok else 1)
PY
[ $fail = 0 ] || { echo "check-tosec-boots: FAILED" >&2; exit 1; }
echo "check-tosec-boots: passed (build/tosec-boot/results.txt)"
