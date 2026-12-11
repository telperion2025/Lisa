#!/usr/bin/env bash
# check-models.sh - boot each Lisa model preset (lisarun --model) and check
# it, headless. The regression for the M7 "Lisa 2 models" milestone.
#
#   scripts/check-models.sh [CHECK ...]    (default: all of them)
#
# CHECK is one of:
#   memory  every model with 512K, 1M, 1.5M and 2M: the boot ROM's self-test
#           sizes the memory and finds the I/O board; the script reads the
#           ROM's low-memory globals (RM248.E) after it: the memory size at
#           $2A8 (LisaFAQ 3.15.2), the I/O ROM id at $2A1 and the system
#           type at $2AF (RM248.S SETTYPE: 0 Lisa 1, 1 Lisa 2/5, 3 Lisa 2/10
#           and Macintosh XL).
#   lisa1   the Lisa 1 starts the Office System 1.0 from its ProFile
#           (build/office1-hd.img, made by install-office1-lisa1.sh).
#   2/5     the Lisa 2/5 starts the Office System 3.0 from the external
#           ProFile (build/office-2_5.img, install-office.sh MODEL=2/5).
#   2/10    the Lisa 2/10 starts it from the internal Widget
#           (build/office-2_10.img, install-office.sh MODEL=2/10).
#   macxl   the Macintosh XL starts MacWorks XL from its Widget to the
#           Finder and shuts down (build/macworks-widget.img, macworks.sh
#           with WIDGET=1).
#   card    a Lisa 2/5 with a Dual Parallel Port card in slot 1 and a blank
#           ProFile on its upper port: the Office System offers to
#           initialize it, the script clicks Initialize and turns the Lisa
#           off; at the next start-up both ProFiles are on the desktop.
#   upgrade the Lisa 1 to Lisa 2 upgrade (the ROM swap): the Lisa 1's
#           ProFile and parameter memory go to a Lisa 2/5 (I/O ROM 40
#           changed for A8, the Twiggies for a Sony drive). The Lisa 1's
#           Office System 1.0 does not start there: the boot ROM reads the
#           ProFile's boot block and stops with error 75, as the upgrade
#           needed the Lisa 2's release 2.0 software (Byte 12/1984, p.
#           A112). The check asserts that stop.
#
# A hard disk image that is missing is made first with its install script
# (a few minutes each; the Lisa 1's needs the Twiggy images in TWIGGY_DIR,
# default ~/mirrors/bitsavers-lisa/bits/twiggy). Each start-up runs on a
# copy, so the images stay as installed. Screens go to build/models-*.png.
# The script stops at the first check that fails.
#
# Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

TWIGGY_DIR=${TWIGGY_DIR:-$HOME/mirrors/bitsavers-lisa/bits/twiggy}
CHECKS=("$@")
[ ${#CHECKS[@]} -eq 0 ] && CHECKS=(memory 2/5 2/10 macxl card lisa1 upgrade)
make -s build/lisarun
mkdir -p build

fail() { echo "check-models: $*" >&2; exit 1; }
png() { python3 -I scripts/pbm-to-png.py "$@" >/dev/null; }
need() {                    # need IMAGE: make it if it is missing
  [ -f "$1" ] && return
  echo "== making $1"
  case $1 in
    build/office-2_5.img) MODEL=2/5 scripts/install-office.sh "$1" >/dev/null ;;
    build/office-2_10.img) MODEL=2/10 scripts/install-office.sh "$1" >/dev/null ;;
    build/macworks-widget.img) WIDGET=1 scripts/macworks.sh install >/dev/null ;;
    build/office1-hd.img) scripts/install-office1-lisa1.sh "$TWIGGY_DIR" "$1" >/dev/null ;;
  esac
  [ -f "$1" ] || fail "could not make $1"
}
run() {                     # run NAME [lisarun options]: script on stdin
  local name=$1; shift
  cat > "build/models-$name.input"
  build/lisarun --input "build/models-$name.input" "$@" 2>&1 | grep -v '^input:' \
    > "build/models-$name.log"
}
powered_off() {             # powered_off NAME
  grep -q '^powered off by the OS' "build/models-$1.log" ||
    fail "$1: the start-up did not end with the OS turning the power off (build/models-$1.log)"
}
reads() {                   # reads NAME MIN: the ProFile/Widget read >= MIN blocks
  local n
  n=$(sed -n 's/^profile: \([0-9]*\) blocks read.*/\1/p' "build/models-$1.log" | head -1)
  [ -n "$n" ] && [ "$n" -ge "$2" ] ||
    fail "$1: the hard disk gave ${n:-no} blocks, not the >= $2 an OS start-up reads (build/models-$1.log)"
}
office() {                  # office NAME MODEL IMAGE: start up, screen, power off
  need "$3"
  cp "$3" "build/models-$1.img"
  printf '70000000 screen build/models-%s.pbm\n+1 power\n' "$1" |
    run "$1" --model "$2" --disk '' --hd "build/models-$1.img" --no-forcing \
      --fixed-clock --steps 300000000
  powered_off "$1"
  reads "$1" 200
  png "build/models-$1.pbm"
  echo "ok: $2 starts the Office System from its hard disk (build/models-$1.png)"
}

for check in "${CHECKS[@]}"; do
  case $check in
    memory)
      for model in lisa1 2/5 2/10 macxl; do
        case $model in
          lisa1) want_rom=40; want_type=00 ;;
          2/5) want_rom=A8; want_type=01 ;;
          *) want_rom=88; want_type=03 ;;
        esac
        for ram in 512K 1M 1.5M 2M; do
          case $ram in
            512K) want_size="00 08" ;; 1M) want_size="00 10" ;;
            1.5M) want_size="00 18" ;; 2M) want_size="00 20" ;;
          esac
          line=$(build/lisarun --model "$model" --ram "$ram" --disk '' --no-forcing \
                   --fixed-clock --steps 30000000 --dump 2A0:10 2>/dev/null | tail -1)
          # 0002A0: 00 <IOROM> .. .. .. .. .. .. <$2A8: size, 4 bytes> .. .. .. <SYSTYPE>
          read -r _ _ rom _ _ _ _ _ _ s0 s1 s2 s3 _ _ _ type <<< "$line"
          [ "$rom" = "$want_rom" ] && [ "$type" = "$want_type" ] &&
            [ "$s0 $s1" = "$want_size" ] && [ "$s2 $s3" = "00 00" ] ||
            fail "memory: $model $ram: ROM globals $line (want I/O ROM $want_rom, type $want_type, size $want_size 00 00)"
          echo "ok: $model $ram: memory size \$$s0$s1$s2$s3, I/O ROM $rom, system type $type"
        done
      done
      ;;
    2/5) office 2_5 2/5 build/office-2_5.img ;;
    2/10) office 2_10 2/10 build/office-2_10.img ;;
    macxl)
      need build/macworks-widget.img
      cp build/macworks-widget.img build/models-macxl.img
      cp -f build/macworks-widget.pram build/models-macxl.pram 2>/dev/null || rm -f build/models-macxl.pram
      {
        echo "60000000 screen build/models-macxl.pbm"
        echo "+1 mouseto 183 8"             # Special > Shut Down
        echo "+1000000 button down"
        echo "+300000 mouseto 183 123"
        echo "+3000000 button up"
      } | run macxl --model macxl --pram build/models-macxl.pram --disk '' \
            --hd build/models-macxl.img --fixed-clock --steps 200000000
      powered_off macxl
      reads macxl 200
      png build/models-macxl.pbm
      echo "ok: macxl starts MacWorks XL from its Widget to the Finder (build/models-macxl.png)"
      ;;
    card)
      need build/office-2_5.img
      cp build/office-2_5.img build/models-card.img
      rm -f build/models-card2.img build/models-card.pram
      {
        echo "80000000 mouseto 598 303"     # not in Lisa format: Initialize
        echo "+300000 click"
        echo "+60000000 power"
      } | run card-init --model 2/5 --disk '' --hd build/models-card.img \
            --card-hd build/models-card2.img --pram build/models-card.pram \
            --no-forcing --fixed-clock --steps 300000000
      powered_off card-init
      printf '70000000 screen build/models-card.pbm\n+1 power\n' |
        run card --model 2/5 --disk '' --hd build/models-card.img \
          --card-hd build/models-card2.img --pram build/models-card.pram \
          --no-forcing --fixed-clock --steps 300000000
      powered_off card
      reads card 200
      grep -Eq '^slot 1 port 1 profile: [1-9][0-9]* blocks read' build/models-card.log ||
        fail "card: the Office System did not read the ProFile on the card"
      png build/models-card.pbm
      echo "ok: 2/5 with a second ProFile on a Dual Parallel Port card (build/models-card.png)"
      ;;
    lisa1|upgrade)
      need build/office1-hd.img
      # the Lisa 1 starts up from the ProFile with the boot forcing (its
      # ROM would look at the Twiggies first); the 2/5 does it on its own
      model=lisa1; start=(--boot-hd)
      [ "$check" = upgrade ] && { model=2/5; start=(--no-forcing); }
      cp build/office1-hd.img "build/models-$check.img"
      # the Lisa 1's battery-backed parameter memory goes along
      [ "$check" = upgrade ] && [ -f build/models-lisa1.pram ] &&
        cp build/models-lisa1.pram build/models-upgrade.pram
      {
        echo "200000000 mouseto 548 223"   # Environments window: Start
        echo "+500000 click"
        echo "+150000000 screen build/models-$check.pbm"
        echo "+1 power"
      } | run "$check" --model "$model" --hd "build/models-$check.img" --disk '' \
            --pram "build/models-$check.pram" "${start[@]}" --fixed-clock --steps 700000000
      png "build/models-$check.pbm"
      if [ "$check" = lisa1 ]; then
        powered_off lisa1
        reads lisa1 200
        echo "ok: lisa1 starts the Office System 1.0 from its ProFile (build/models-lisa1.png)"
      else
        n=$(sed -n 's/^profile: \([0-9]*\) blocks read.*/\1/p' build/models-upgrade.log | head -1)
        [ "${n:-0}" -ge 1 ] && [ "$n" -lt 10 ] ||
          fail "upgrade: want the boot ROM to read the boot block and stop, got ${n:-no} blocks"
        echo "ok: upgrade: the Lisa 1's Office 1.0 ProFile stops at the 2/5's boot ROM ($n block read; needs Lisa 2 software) (build/models-upgrade.png)"
      fi
      ;;
    *) fail "no such check: $check" ;;
  esac
done
echo "check-models: all passed"
