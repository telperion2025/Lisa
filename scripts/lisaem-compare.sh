#!/usr/bin/env bash
# lisaem-compare.sh - run the same start-up in lisarun and in LisaEm and
# compare the instruction traces (scripts/lisaem-diff.py).
#
#   scripts/lisaem-compare.sh NAME STEPS [options]
#
#   --hd FILE        raw ProFile image (copied; LisaEm gets a DC42 copy)
#   --floppy FILE    diskette image (copied) in the Sony drive, or the
#                    lower Twiggy drive (drive 2) with --lisa1
#   --lisa1          Lisa 1: ROM H with I/O ROM 40, two Twiggy drives
#   --ram KB         RAM (default 1024)
#   --menu KEY       when LisaEm puts up the ROM's Startup From menu,
#                    press Apple-KEY there (Lisa 2/5: 3 the ProFile, 2 the
#                    Sony; Lisa 1: 2 the lower Twiggy): see below
#   --menu-after S   seconds of host time before that (default 1)
#   --lisarun-input FILE  lisarun's input script instead of the one --menu
#                    makes
#
# Both machines start from power-on with the same boot ROM (H), I/O ROM
# ($A8 for a Lisa 2/5, $40 for a Lisa 1) and disks, and run STEPS
# instructions. lisarun runs with --no-forcing (no boot forcing) and
# --floppy-timing drive. LisaEm is a local build with a PC-only trace
# (LISAEM_CPU_TRACE_MODE=pc: one "C/PPPPPPPP (" line per instruction, the
# format lisaem-diff.py reads) at full speed (LISAEM_THROTTLE=512, a local
# patch: the throttle setting did not take), under Xvfb, with
# LISAEM_NO_DIALOGS; LISAEM_LISAEM names the binary.
#
# LisaEm's COPS sends its keyboard reset bytes ($80, keyboard ID) after the
# boot ROM has started listening for keys, so the ROM takes the $80 for a
# key pressed at power-on and puts up its Startup From menu; --menu picks
# the drive there (Apple-KEY, raw key codes through LISAEM_KEYBOARD_FILE).
# lisarun starts up from a ProFile directly; with no hard disk it shows
# the same menu, and gets the same keys at step 15M (LISARUN_MENU_STEP).
# The menu is one divergence in the comparison; lisaem-diff.py steps over
# it (--anchor-skip).
#
# The comparison is of the MMU context and the PC of every instruction
# (lisaem-diff.py --mmu-context), so it checks the translated fetches too.
#
# Output in build/lisaem-compare/NAME/: lisarun.pc, lisaem.txt (the traces;
# deleted after the comparison unless KEEP=1), diff.txt, lisarun.png and
# lisaem.png (the screens at the end).
#
# LisaEm is GPL v3: this runs it and reads its output, never its code.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

# The name of the comparison, how many steps, and the options.
NAME=$1; STEPS=$2; shift 2
HD=; FLOPPY=; LISA1=0; RAM=1024; MENU=; MENU_AFTER=1; LR_INPUT=
while [ $# -gt 0 ]; do
  case $1 in
    --hd) HD=$2; shift 2;;
    --floppy) FLOPPY=$2; shift 2;;
    --lisa1) LISA1=1; shift;;
    --ram) RAM=$2; shift 2;;
    --menu) MENU=$2; shift 2;;
    --menu-after) MENU_AFTER=$2; shift 2;;
    --lisarun-input) LR_INPUT=$2; shift 2;;
    *) echo "unknown option $1" >&2; exit 2;;
  esac
done
# LisaEm itself, and the folder for the results.
LISAEM=${LISAEM_LISAEM:-/tmp/ext/lisaem/bin/lisaem}
[ -x "$LISAEM" ] || { echo "no LisaEm at $LISAEM (set LISAEM_LISAEM)" >&2; exit 2; }
OUT=build/lisaem-compare/$NAME
rm -rf "$OUT"; mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
make -s build/lisarun

# The boot ROM as one 16 KB file, high byte first (LisaEm's ROMFILE).
python3 - "$OUT/boot.rom" <<'EOF'
import sys
lo = open('images/roms/lisa/lisa2_boot_lo_H.bin', 'rb').read()
hi = open('images/roms/lisa/lisa2_boot_hi_H.bin', 'rb').read()
open(sys.argv[1], 'wb').write(bytes(b for pair in zip(hi, lo) for b in pair))
EOF

# Put lisarun's options together.
LR_ARGS=(--ram "$((RAM / 1024))M" --no-forcing --floppy-timing drive --steps "$STEPS"
         --screen "$OUT/lisarun.pbm" --trace)
# Element 1 of the list is the memory size.
[ "$RAM" = 1536 ] && LR_ARGS[1]=1.5M
[ "$RAM" = 512 ] && LR_ARGS[1]=512K
if [ "$LISA1" = 1 ]; then
  LR_ARGS+=(--model lisa1 --boot-rom H); IOROM=40
else
  LR_ARGS+=(--model 2/5); IOROM=a8
fi
PARALLEL=NOTHING; HDPATH=none   # LisaEm puts in a ProFile when the path is shorter than 4
if [ -n "$HD" ]; then
  cp "$HD" "$OUT/lisarun-hd.img"; chmod u+w "$OUT/lisarun-hd.img"
  LR_ARGS+=(--hd "$OUT/lisarun-hd.img")
  python3 scripts/hd-image.py to-dc42 "$HD" "$OUT/lisaem-hd.dc42" >/dev/null
  PARALLEL=PROFILE; HDPATH=$OUT/lisaem-hd.dc42
fi
if [ -n "$FLOPPY" ]; then
  cp "$FLOPPY" "$OUT/lisarun-floppy.img"; cp "$FLOPPY" "$OUT/lisaem-floppy.img"
  chmod u+w "$OUT"/*-floppy.img
  if [ "$LISA1" = 1 ]; then   # LisaEm's Lisa 1 has its diskette in the lower drive
    LR_ARGS+=(--disk '' --disk2 "$OUT/lisarun-floppy.img")
  else
    LR_ARGS+=(--disk "$OUT/lisarun-floppy.img")
  fi
else
  LR_ARGS+=(--disk '')
fi

# With no hard disk lisarun's ROM puts up the Startup From menu too (no
# start-up device in parameter memory): press the same keys there.
if [ -n "$LR_INPUT" ]; then
  cp "$LR_INPUT" "$OUT/lisarun-input.txt"
  LR_ARGS+=(--input "$OUT/lisarun-input.txt")
elif [ -n "$MENU" ] && [ -z "$HD" ]; then
  case $MENU in 1) K=74;; 2) K=71;; 3) K=72;; esac
  printf '%s key 7F down\n+30000 key %s down\n+30000 key %s up\n+30000 key 7F up\n' \
    "${LISARUN_MENU_STEP:-15000000}" "$K" "$K" > "$OUT/lisarun-input.txt"
  LR_ARGS+=(--input "$OUT/lisarun-input.txt")
fi
echo "lisarun: ${LR_ARGS[*]}"
# Run lisarun, and keep only the PC, the status register and the MMU's state
# of each line.
build/lisarun "${LR_ARGS[@]}" 2>"$OUT/lisarun.log" | cut -d' ' -f1,19,20,21 > "$OUT/lisarun.pc"
tail -3 "$OUT/lisarun.log"
python3 -c "
import sys; from PIL import Image; Image.open(sys.argv[1]).save(sys.argv[2])" "$OUT/lisarun.pbm" "$OUT/lisarun.png" 2>/dev/null || true

# LisaEm's settings: the same machine.
cat > "$OUT/lisaem.conf" <<EOF
throttle=512
ROMFILE=$OUT/boot.rom
MemoryKB=$RAM
cheatromtests=0
ioromver=$IOROM
doublesided=0
no_warn_xl_rom=1
[parallelport]
parallelport=$PARALLEL
path=$HDPATH
[cardslot1]
slot1=empty
[cardslot2]
slot2=empty
[cardslot3]
slot3=empty
[seriala]
connecta=NOTHING
[serialb]
connectb=NOTHING
EOF

# A display of its own that nobody sees.
DISP=:$((90 + RANDOM % 100))
Xvfb "$DISP" -screen 0 1280x1024x24 >/dev/null 2>&1 &
XPID=$!
sleep 2
: > "$OUT/keys.bin"
# Run LisaEm on it, with its trace.
(
  export DISPLAY=$DISP LISAEM_NO_DIALOGS=1 LISAEM_SCREEN_DUMP=$OUT/lisaem.png
  export LISAEM_THROTTLE=512 LISAEM_CPU_TRACE=$OUT/lisaem.txt LISAEM_CPU_TRACE_MODE=pc LISAEM_CPU_TRACE_MAX=$STEPS
  export LISAEM_KEYBOARD_FILE=$OUT/keys.bin
  [ -n "$FLOPPY" ] && export LISAEM_FLOPPY_AT=0,$OUT/lisaem-floppy.img
  exec "$LISAEM" -p -c "$OUT/lisaem.conf" < /dev/null > "$OUT/lisaem.log" 2>&1
) &
LPID=$!
if [ -n "$MENU" ]; then
  # Apple ($7F) down, the digit down and up, Apple up; ^A sends a raw code
  case $MENU in 1) K=74;; 2) K=71;; 3) K=72;; *) echo "--menu 1, 2 or 3" >&2; exit 2;; esac
  ( sleep "$MENU_AFTER"
    printf "\\x01\\xff\\x01\\x$(printf %x $((0x$K | 0x80)))\\x01\\x$K\\x01\\x7f" >> "$OUT/keys.bin" ) &
fi
# LisaEm closes its trace after STEPS lines and keeps running: wait for
# the file to stop growing.
last=-1; same=0
while kill -0 $LPID 2>/dev/null; do
  sleep 5
  size=$(stat -c %s "$OUT/lisaem.txt" 2>/dev/null || echo 0)
  if [ "$size" = "$last" ]; then same=$((same + 1)); else same=0; fi
  last=$size
  [ $same -ge 3 ] && break
done
sleep 2
# Stop only what was started here.
kill $LPID 2>/dev/null || true; pkill -P $LPID 2>/dev/null || true
kill $XPID 2>/dev/null || true
wait 2>/dev/null || true

# Compare the two traces.
python3 scripts/lisaem-diff.py "$OUT/lisaem.txt" "$OUT/lisarun.pc" \
  --mmu-context --max-divergences 1000000 --print 400 --anchor-skip 5000 > "$OUT/diff.txt"
tail -3 "$OUT/diff.txt"
echo "lisarun steps: $(wc -l < "$OUT/lisarun.pc"); LisaEm instructions: $(grep -c '^[0-9]/' "$OUT/lisaem.txt")"
[ "${KEEP:-0}" = 1 ] || rm -f "$OUT/lisaem.txt" "$OUT/lisarun.pc"
