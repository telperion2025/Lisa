#!/usr/bin/env bash
# synth-rom-check.sh - the replacement boot ROM's own checks and edge cases
# (docs/synthetic-roms.md, stages 2-3), headless, about a minute. Needs
# the ROM built (make synth-rom) and the m68k binutils.
#
#   scripts/synth-rom-check.sh
#
# A test boot block (tests/synth-rom/bootcheck.s) on a Sony floppy and on
# a ProFile checks the hand-off and reads block 1 back through the ROM's
# own $FE0094 or $FE0090; it leaves $600D at $1000 and the start-up device
# at $1003. The cases: which device the ROM starts up from (a floppy, a
# hard disk, both, lisarun's forcing, the keys Apple-2 and Apple-3, a
# disk with no boot block passed over), each memory size's low-memory
# fields and screen, the Lisa 1 and the Mac XL builds, the start-up menu
# with no disk and a disk inserted while it waits, an exception in a boot
# block, a Widget, and the similarity check of both images.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -uo pipefail
cd "$(dirname "$0")/.."
P=${M68K_PREFIX:-m68k-linux-gnu-}
L=${LISARUN:-build/lisarun}
C=build/synth-check
mkdir -p $C
[ -n "${LISARUN:-}" ] || make -s build/lisarun || exit 1
[ -f build/synth/synth_boot_hi.bin ] || roms/synth/build.sh || exit 1
# Assemble the test boot blocks and put them on disks.
for b in bootcheck trap cardprobe restart monitor; do
  "${P}as" -m68000 -o $C/$b.o tests/synth-rom/$b.s || exit 1
  "${P}ld" -e 0x20000 -Ttext=0x20000 --oformat binary -o $C/$b.bin $C/$b.o || exit 1
done
python3 -I tests/synth-rom/mkdisks.py $C/bootcheck.bin $C || exit 1
python3 -I tests/synth-rom/mkdisks.py $C/trap.bin $C/trap || exit 1
python3 -I tests/synth-rom/mkdisks.py $C/cardprobe.bin $C/card || exit 1
for b in restart monitor; do python3 -I tests/synth-rom/mkdisks.py $C/$b.bin $C/$b || exit 1; done

# Count what fails.
FAILS=0
ok()   { echo "  ok: $1"; }
bad()  { echo "  FAIL: $1"; FAILS=$((FAILS + 1)); }
dumpw() { grep "^$2" "$1" | head -1 | cut -d' ' -f2- | xargs; }   # dumpw OUT ADDR: the dumped bytes
# has SCREEN [XL] TEXT...: the screen shows each TEXT in the ROM's font
has() {
  local f=$1 rom=synth_boot; shift
  [ "$1" = XL ] && { rom=synth_xl_boot; shift; }
  python3 -I scripts/pbm-to-png.py "$f" >/dev/null
  python3 -I tests/synth-rom/screen-has.py "$f" build/synth/$rom.bin build/synth/$rom.map.json "$@"
}

# boot NAME EXPECT-DEVICE lisarun-args...: the boot block must report good
# and the device byte EXPECT
boot() {
  local n=$1 want=$2; shift 2
  $L --boot-rom S --fixed-clock --steps ${STEPS:-25000000} --dump 1000:4 --screen $C/$n.pbm "$@" > $C/$n.out 2> $C/$n.err
  local got; got=$(dumpw $C/$n.out 001000:)
  if [ "$got" = "60 0D 00 $want" ]; then ok "$n: started from device $want, block 1 read back"
  else bad "$n: \$1000 = '$got', wanted 60 0D 00 $want ($C/$n.out)"; fi
}

# The device's number is what the ROM leaves for the system: 00, 01 or 02.
echo "start-up device"
boot sony 01 --model 2/5 --disk $C/sony.dc42
boot profile-2_5 00 --model 2/5 --disk '' --hd $C/profile.img
boot profile-rundown 02 --model 2/5 --disk '' --hd $C/profile.img --pram $C/none.pram
boot widget-2_10 00 --model 2/10 --disk '' --hd $C/profile.img
boot both 01 --model 2/5 --disk $C/sony.dc42 --hd $C/profile.img
boot forced-hd 00 --model 2/5 --disk $C/sony.dc42 --hd $C/profile.img --boot-hd
boot noboot-floppy 00 --model 2/5 --disk $C/sony-noboot.dc42 --hd $C/profile.img
boot noboot-hd 01 --model 2/5 --disk $C/sony.dc42 --hd $C/profile-noboot.img --boot-hd
boot macxl 02 --model macxl --disk '' --hd $C/profile.img
boot lisa1-profile 02 --model lisa1 --disk '' --hd $C/profile.img
# keys held at power-on, with no forcing: Apple-3 the hard disk, Apple-2 the floppy
rm -f $C/none.pram
# parameter memory's start-up device (byte 4's high nibble, checksum good):
# 1 the floppy, with no forcing
python3 -I - $C/floppy.pram <<'PY'
import sys
pm = bytearray(80)                 # 6504 $B0-$FF: the ROM's 16 bytes, then the 64
pm[16 + 4] = 0x10
s = 0
for i in range(0, 62, 2):
    s = (s + (pm[16 + i] << 8 | pm[16 + i + 1])) & 0xFFFF
    s = ((s << 1) | (s >> 15)) & 0xFFFF
w = (-s) & 0xFFFF
pm[16 + 62], pm[16 + 63] = w >> 8, w & 0xFF
open(sys.argv[1], 'wb').write(pm)
PY
cp $C/floppy.pram $C/floppy-run.pram
boot pram-floppy 01 --model 2/5 --disk $C/sony.dc42 --hd $C/profile.img --no-forcing --pram $C/floppy-run.pram
printf '+300000 key 7F down\n+20000 key 72 down\n+20000 key 72 up\n+20000 key 7F up\n' > $C/apple3.input
printf '+300000 key 7F down\n+20000 key 71 down\n+20000 key 71 up\n+20000 key 7F up\n' > $C/apple2.input
boot key-apple3 00 --model 2/5 --disk $C/sony.dc42 --hd $C/profile.img --no-forcing --input $C/apple3.input
boot key-apple2 01 --model 2/5 --disk $C/sony.dc42 --hd $C/profile.img --boot-hd --input $C/apple2.input

# Low memory after the start: where the screen is, the end of memory, its
# start and its size.
echo "memory sizes"
# size, first byte (RAM starts at $80000 unless 2 MB is fitted), latch
for m in 2/5:512K:00080000:00080000:1F 2/5:1M:00100000:00080000:2F 2/10:1.5M:00180000:00080000:3F macxl:2M:00200000:00000000:3F; do
  IFS=: read -r model ram size base latch <<<"$m"
  n=mem-${model//\//_}-$ram
  $L --boot-rom S --model $model --ram $ram --disk '' --steps 14000000 --dump 110:4 --dump 294:4 \
    --dump 2A4:8 --dump 2AC:4 --screen $C/$n.pbm > $C/$n.out 2> $C/$n.err
  scr=$(printf '%08X' $((0x$size - 0x8000)))
  end=$(printf '%08X' $((0x$size + 0x$base)))
  # Eight digits as four bytes with spaces between them.
  spaced() { echo "$1" | sed 's/../& /g;s/ $//'; }
  got="$(dumpw $C/$n.out 000110:) / $(dumpw $C/$n.out 000294:) / $(dumpw $C/$n.out 0002A4:)"
  want="$(spaced $scr) / $(spaced $end) / $(spaced $base) $(spaced $size)"
  if [ "$got" = "$want" ] && grep -q "latch $latch" $C/$n.err; then ok "$model $ram: screen, memory size, first byte, real size, latch $latch"
  else bad "$model $ram: $got, wanted $want, latch $latch ($C/$n.out)"; fi
done

echo "screens"
$L --boot-rom S --model 2/5 --disk '' --steps 14000000 --screen $C/menu.pbm > $C/menu.out 2> $C/menu.err
for w in "Lisa 2/5" "memory 1024 K" "Start up from:" "Apple-2" "(empty)" "Apple-3" "(none)"; do
  has $C/menu.pbm "$w" >/dev/null && ok "menu shows '$w'" || bad "menu lacks '$w' ($C/menu.png)"
done
$L --boot-rom S --model macxl --disk '' --steps 14000000 --screen $C/menu-xl.pbm > $C/menu-xl.out 2> $C/menu-xl.err
has $C/menu-xl.pbm XL "Macintosh XL" "Start up from:" >/dev/null && ok "the Mac XL build names the Macintosh XL" || bad "Mac XL banner ($C/menu-xl.png)"
grep -q "frame buffer at 178000" $C/menu-xl.err && ok "the Mac XL screen at the top of its 1 MB (from \$80000)" || bad "Mac XL screen ($C/menu-xl.out)"
$L --boot-rom S --model lisa1 --disk '' --steps 14000000 --screen $C/menu-l1.pbm > $C/menu-l1.out 2> $C/menu-l1.err
has $C/menu-l1.pbm "the upper floppy drive" "the lower floppy drive" "Lisa 1" >/dev/null && ok "the Lisa 1 menu lists two floppy drives" || bad "Lisa 1 menu ($C/menu-l1.png)"
$L --boot-rom S --model 2/5 --disk '' --hd $C/profile-noboot.img --boot-hd --steps 14000000 --screen $C/noboot.pbm > $C/noboot.out 2> $C/noboot.err
has $C/noboot.pbm "The hard disk has no start-up program." >/dev/null && ok "a hard disk with no boot block is reported" || bad "no-boot-block message ($C/noboot.png)"
# a key in the menu: Apple-3 starts up from the hard disk once it is there
printf '+9000000 key 74 down\n+20000 key 74 up\n' > $C/menu-key.input
$L --boot-rom S --model 2/5 --disk '' --steps 25000000 --dump 1000:4 --input $C/menu-key.input \
  --no-forcing --hd $C/profile-noboot.img > $C/menu-key.out 2> $C/menu-key.err
t=$(dumpw $C/menu-key.out 001000:)
[ "$t" != "60 0D 00 02" ] && ok "the menu's 1 key retries the hard disk (no boot block: stays in the menu)" || bad "menu key ($C/menu-key.out)"

# the mouse: a click on the hard disk's line reads it again
cp -f $C/profile-noboot.img $C/menu-click.img
for x in "40 miss" "80 hit"; do
  printf '13000000 move -40 %s\n+300000 screen %s\n+300000 click\n' ${x% *} $C/menu-${x#* }.pbm > $C/menu-click.input
  $L --boot-rom S --model 2/5 --disk '' --steps 20000000 --input $C/menu-click.input \
    --no-forcing --hd $C/menu-click.img > $C/menu-${x#* }.out 2> $C/menu-${x#* }.err
done
grep -q "^profile: 1 blocks read" $C/menu-miss.err && grep -q "^profile: 2 blocks read" $C/menu-hit.err &&
  ok "a click on the hard disk's line reads it, one above the lines does not" ||
  bad "menu clicks ($C/menu-hit.err, $C/menu-miss.err)"
cmp -s $C/menu-hit.pbm $C/menu-miss.pbm && bad "the pointer does not move ($C/menu-hit.pbm)" || ok "the pointer moves"

# the power button in the menu turns the Lisa off
echo "13000000 power" > $C/menu-power.input
$L --boot-rom S --model 2/5 --disk '' --no-forcing --steps 20000000 --input $C/menu-power.input \
  > $C/menu-power.out 2> $C/menu-power.err
grep -q '^powered off by the OS' $C/menu-power.err && ok "the power button turns the Lisa off at the menu" ||
  bad "power button at the menu ($C/menu-power.err)"

# a floppy put in while the menu waits starts up
cp -f $C/sony.dc42 $C/menu-insert.dc42
echo "13000000 insert $C/menu-insert.dc42" > $C/menu-insert.input
$L --boot-rom S --model 2/5 --disk '' --no-forcing --steps 30000000 --input $C/menu-insert.input \
  --dump 1000:4 > $C/menu-insert.out 2> $C/menu-insert.err
[ "$(dumpw $C/menu-insert.out 001000:)" = "60 0D 00 01" ] && ok "a floppy inserted at the menu starts up" ||
  bad "floppy inserted at the menu ($C/menu-insert.out)"

echo "self-test"
# a ROM with one bit wrong says so and waits in the menu. (The other parts
# need a machine with a fault in it: worklog 2026-12-20.)
mkdir -p $C/badrom/build/synth
cp -f build/synth/synth_boot_*.bin $C/badrom/build/synth/
python3 -I -c 'import sys; p=sys.argv[1]; b=bytearray(open(p,"rb").read()); b[0x1800]^=4; open(p,"wb").write(b)' \
  $C/badrom/build/synth/synth_boot_hi.bin
case $L in /*) LA=$L ;; *) LA=$PWD/$L ;; esac
(cd $C/badrom && "$LA" --boot-rom S --model 2/5 --disk '' --hd ../profile.img --no-forcing --steps 16000000 \
  --screen ../badrom.pbm > ../badrom.out 2> ../badrom.err)
has $C/badrom.pbm "Self-test failed: ROM" "Start up from:" >/dev/null && grep -q "^profile: 0 blocks read" $C/badrom.err &&
  ok "a ROM with a wrong bit is reported, and nothing starts up" || bad "self-test ($C/badrom.png)"

echo "exceptions"
boot_trap() {
  $L --boot-rom S --model 2/5 --disk '' --hd $C/trap/profile.img --steps 16000000 --screen $C/trap.pbm \
    --sound $C/trap.wav > $C/trap.out 2> $C/trap.err
  if has $C/trap.pbm "stopped with exception 3" "address" "Start up from:" >/dev/null
  then ok "an address error in a boot block is shown, then the menu"
  else bad "exception screen ($C/trap.png)"; fi
  # the beep ($FE00B8): about 0.15 s on the speaker
  grep -Eq "^sound: 0\.1[0-9] s sounding" $C/trap.err && ok "the error beeps" || bad "no beep ($C/trap.err)"
}
boot_trap

echo "restart and monitor from software (the caller's MMU map, not setup mode)"
$L --boot-rom S --model 2/5 --disk '' --hd $C/restart/profile.img --steps 40000000 > $C/restart.out 2> $C/restart.err
n=$(sed -n 's/^profile: \([0-9]*\) blocks read.*/\1/p' $C/restart.err)
[ "${n:-0}" -ge 3 ] && ok "\$FE0080 restarts and boots again ($n boot block reads)" || bad "restart: $n block reads ($C/restart.err)"
$L --boot-rom S --model 2/5 --disk '' --hd $C/monitor/profile.img --steps 16000000 --screen $C/monitor.pbm > $C/monitor.out 2> $C/monitor.err
has $C/monitor.pbm "The system stopped." "Remapped message 42" "Start up from:" >/dev/null &&
  ok "\$FE0084 shows a message from a remapped segment, then the menu" || bad "monitor screen ($C/monitor.png)"

echo "the Dual Parallel Port card"
# the replacement card ROM's start-up code, called by the boot ROM, leaves
# both VIAs quiet (as ROM H with Apple's card ROM leaves them): DDRB DDRA
# ACR PCR IER ORA-no-handshake ORB of each, the second with a drive attached
for slot in 1 2 3; do
  rm -f $C/card/c2.img
  $L --boot-rom S --model 2/5 --fixed-clock --steps 25000000 --disk '' --hd $C/card/profile.img \
    --card-hd $C/card/c2.img --card-slot $slot --dump 1000:22 > $C/card$slot.out 2> $C/card$slot.err
  got="$(dumpw $C/card$slot.out 001000:)"
  if [ $slot = 1 ]; then
    [ "$got" = "00 00 00 00 80 00 03 FF 00 00 00 00 80 00 1E FF" ] && grep -q "^001020: 60 0D" $C/card$slot.out &&
      ok "slot 1: the card's VIAs quiet at the hand-off, then the ProFile start-up" ||
      bad "slot 1: card VIAs '$got' ($C/card$slot.out)"
  else
    # the probe looks at slot 1 only, so with the card elsewhere it stops
    # at a bus error; the hand-off itself is what counts
    grep -q "^profile: 1 blocks read" $C/card$slot.err &&
      ok "slot $slot: the card's start-up code runs and the ProFile starts up" ||
      bad "slot $slot: no start-up ($C/card$slot.err)"
  fi
done

echo "similarity (docs/synthetic-roms.md section 9)"
for p in synth_boot synth_xl_boot; do
  if python3 scripts/rom-similarity.py build/synth/$p.bin --map build/synth/$p.map.json \
       --report build/synth/$p.similarity.txt > /dev/null; then ok "$p passes"
  else bad "$p fails the similarity check (build/synth/$p.similarity.txt)"; fi
done
if python3 scripts/rom-similarity.py build/synth/synth_card.bin \
     --report build/synth/synth_card.similarity.txt > /dev/null; then ok "synth_card passes"
else bad "synth_card fails the similarity check (build/synth/synth_card.similarity.txt)"; fi

if [ $FAILS = 0 ]; then echo "synth-rom-check: all passed"; else echo "synth-rom-check: $FAILS failed"; exit 1; fi
