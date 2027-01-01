#!/usr/bin/env bash
# carthage.sh - Carthage, the Pascal Unix (docs/carthage.md), on the
# emulated Lisa.
#
#   scripts/carthage.sh install [MODEL]           build, then a fresh disk
#   scripts/carthage.sh start   [MODEL] [lisarun options]   a live window
#   scripts/carthage.sh check   [MODEL ...]       headless regression
#   scripts/carthage.sh serial                    port B login, headless
#   scripts/carthage.sh edge                      edge tests over port B, headless
#
# MODEL is 2/5 (a 5 MB ProFile, the default), 2/10 (the internal 10 MB
# Widget) or macxl (a Macintosh XL with the Screen Kit and a Widget).
#
# install: make carthage (the kernel, the runtime library and the
#   commands, cross-compiled; make carthage-tools first, once), then
#   lisarun --install carthage, which writes the root disk image to
#   build/carthage-MODEL.img and the machine preset beside it
#   (build/carthage-MODEL.img.settings). A disk made before is made
#   afresh.
#
# start: a live window starting up from that disk with its preset. Log
#   in as root or lisa (no passwords until you set one with passwd). The
#   Clear key is ESCAPE (for vi), Apple is CONTROL. poweroff shuts down
#   and turns the Lisa off; reboot starts again.
#
# check: headless, under a minute for all three models (the default), each
#   on a fresh disk (build/carthage-check-MODEL.img). The first start-up
#   logs in as root and runs uname, hello, a pipe, ls and df, writes a
#   file, and powers off; the second starts up from the same disk, where
#   /etc/rc's fsck -p must find it clean, and logs in again to read the
#   file back. The third logs in as root to leave a file in /tmp, then as
#   lisa, who must be refused writing /etc/motd, linking or symlinking
#   into /etc, moving /etc/group and removing root's file from the
#   sticky /tmp, while still able to make, move and remove her own
#   file there. Reads the screens with scripts/screen-text.py --carthage
#   (build/carthage-check-*.png) and fails unless each shows what it
#   should.
#
# serial: headless, about 2 minutes, a Lisa 2/5 with a terminal on port
#   B (scripts/carthage-serial.py through lisarun --port-b exec:): it
#   logs in as lisa there and runs echo and ps; the session goes to
#   build/carthage-serial.log. Fails unless the shell answered.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

# The first word says what to do. The rest is for that task.
MODE=${1:-start}
[ $# -gt 0 ] && shift
make -s build/lisarun

# A short name for the model, for the file names.
slug() { case "$1" in 2/5) echo 25;; 2/10) echo 210;; macxl) echo macxl;;
  *) echo "carthage.sh: model is 2/5, 2/10 or macxl, not $1" >&2; exit 2;; esac; }

# key events that type TEXT, the first FIRST steps after the start
type_script() { python3 -I scripts/lisa-type.py "$2" 60000 |
  awk -v g="$1" 'NR==1{sub(/^\+[0-9]+/,"+" g)}1'; }

# Build the system, and show the end of the log when that fails.
build_carthage() {
  make -s carthage >build/carthage-build.log 2>&1 ||
    { tail -20 build/carthage-build.log; echo "carthage.sh: make carthage failed (build/carthage-build.log)" >&2; exit 1; }
}

# The text on a screen, and the screens as PNG files.
text() { python3 -I scripts/screen-text.py --carthage "$1"; }
png() { for f in "$@"; do python3 -I scripts/pbm-to-png.py "$f" >/dev/null; done; }

FAILS=0
expect() {   # expect SCREEN.pbm TEXT...: each TEXT on the screen
  local f=$1; shift
  local t; t=$(text "$f")
  for want in "$@"; do
    if grep -qF -- "$want" <<<"$t"; then echo "  ok: $want"
    else echo "  MISSING: $want"; FAILS=$((FAILS + 1)); fi
  done
}

case "$MODE" in
  install)
    MODEL=${1:-2/5}
    HD=build/carthage-$(slug "$MODEL").img
    build_carthage
    build/lisarun --model "$MODEL" --hd "$HD" --install carthage
    ;;

  start)
    MODEL=2/5
    if [ $# -gt 0 ] && [ "${1#-}" = "$1" ]; then MODEL=$1; shift; fi
    HD=build/carthage-$(slug "$MODEL").img
    [ -f "$HD" ] || { echo "carthage.sh: no $HD: run scripts/carthage.sh install $MODEL" >&2; exit 1; }
    exec build/lisarun --settings "$HD.settings" --disk '' --boot-hd --window "$@"
    ;;

  check)
    # All three models, when none is named.
    [ $# -gt 0 ] || set -- 2/5 2/10 macxl
    build_carthage
    for MODEL in "$@"; do
      S=$(slug "$MODEL")
      HD=build/carthage-check-$S.img
      rm -f "$HD" "$HD.settings"
      echo "carthage.sh check: $MODEL"
      build/lisarun --model "$MODEL" --hd "$HD" --install carthage | tail -1
      # The name that uname should print on this model.
      case "$MODEL" in
        2/5) NAME="Apple Lisa m68k";; 2/10) NAME="Apple Lisa 2/10 m68k";;
        macxl) NAME="Macintosh XL m68k";;
      esac
      # The login prompt is up by about 30M steps; each line waits for
      # the one before it to finish.
      { type_script 40000000 'root
'
        type_script 3000000 'uname -a; hello; echo pipes | cat | wc -c
'
        type_script 6000000 'ls /bin | wc -l; df | tail -1
'
        type_script 6000000 'echo carthage-check-file > /root/check; sync; poweroff
'; } > build/carthage-check-1.input
      build/lisarun --model "$MODEL" --hd "$HD" --disk '' --boot-hd --steps 100000000 \
        --input build/carthage-check-1.input --screen "build/carthage-check-$S-1.pbm" >"build/carthage-check-$S-1.log" 2>&1
      # Look at the first start-up. The six is the length of "pipes" with its
      # line end.
      png "build/carthage-check-$S-1.pbm"
      expect "build/carthage-check-$S-1.pbm" "Carthage: multi-user" "login: root" \
        "Carthage lisa 0.1 $NAME" "Hello, world, from Carthage." "      6" \
        "/dev/rhd0" "Powering off."
      # The second start-up, from the same disk.
      { type_script 40000000 'root
'
        type_script 3000000 'cat /root/check; fsck -n; echo fsck $?; sync; poweroff
'; } > build/carthage-check-2.input
      build/lisarun --model "$MODEL" --hd "$HD" --disk '' --boot-hd --steps 80000000 \
        --input build/carthage-check-2.input --screen "build/carthage-check-$S-2.pbm" >"build/carthage-check-$S-2.log" 2>&1
      png "build/carthage-check-$S-2.pbm"
      expect "build/carthage-check-$S-2.pbm" "/dev/rhd0: clean" "login: root" \
        "carthage-check-file" "fsck 0"
      # an ordinary user may not change what root owns ($D-N is printed
      # only when the attempt N fails, as it should)
      { type_script 40000000 'root
'
        type_script 3000000 'echo r > /tmp/rootf; sync; exit
'
        type_script 6000000 'lisa
'
        type_script 3000000 'D=refused; A=allowed; echo x > /etc/motd || echo $D-1; ln /etc/passwd /etc/l || echo $D-2
'
        type_script 3000000 'ln -s x /etc/s || echo $D-3; mv /etc/group /tmp/g || echo $D-4; rm /tmp/rootf || echo $D-5
'
        type_script 3000000 'echo ok > /tmp/mine && mv /tmp/mine /tmp/m2 && rm /tmp/m2 && echo $A-tmp
'; } > build/carthage-check-3.input
      build/lisarun --model "$MODEL" --hd "$HD" --disk '' --boot-hd --steps 90000000 \
        --input build/carthage-check-3.input --screen "build/carthage-check-$S-3.pbm" >"build/carthage-check-$S-3.log" 2>&1
      png "build/carthage-check-$S-3.pbm"
      expect "build/carthage-check-$S-3.pbm" "login: lisa" "refused-1" "refused-2" \
        "refused-3" "refused-4" "refused-5" "allowed-tmp"
    done
    if [ "$FAILS" -gt 0 ]; then echo "carthage.sh check: $FAILS missing"; exit 1; fi
    echo "carthage.sh check: all passed"
    ;;

  serial)
    build_carthage
    HD=build/carthage-check-serial.img
    rm -f "$HD" "$HD.settings" build/carthage-serial.log
    build/lisarun --model 2/5 --hd "$HD" --install carthage | tail -1
    build/lisarun --model 2/5 --hd "$HD" --disk '' --boot-hd --steps 120000000 \
      --port-b "exec:python3 -I scripts/carthage-serial.py build/carthage-serial.log" \
      --screen build/carthage-serial.pbm >build/carthage-serial.run.log 2>&1
    if grep -q "serial lisa on lisa" build/carthage-serial.log; then
      echo "carthage.sh serial: port B login worked (build/carthage-serial.log)"
    else
      echo "carthage.sh serial: no port B login (build/carthage-serial.log)"; exit 1
    fi
    ;;

  edge)
    # edge tests over port B (scripts/carthage-edge.py): a glob of 120
    # names, a 100-character name, a full disk, fsck; about 5 minutes
    build_carthage
    HD=build/carthage-check-edge.img
    rm -f "$HD" "$HD.settings" build/carthage-edge.log
    build/lisarun --model 2/5 --hd "$HD" --install carthage | tail -1
    build/lisarun --model 2/5 --hd "$HD" --disk '' --boot-hd --steps 8000000000 \
      --port-b "exec:python3 -I scripts/carthage-edge.py build/carthage-edge.log" \
      >build/carthage-edge.run.log 2>&1
    FAILS=0
    for want in "long-names 1" "sh: too many arguments" "rm-rc=1" "left 0" \
                "sh: echo: write error" "echo-rc=1" "fsck-rc=0"; do
      if tr -d '\r' < build/carthage-edge.log | grep -qF -- "$want"; then echo "  ok: $want"
      else echo "  MISSING: $want"; FAILS=$((FAILS + 1)); fi
    done
    if [ "$FAILS" -gt 0 ]; then echo "carthage.sh edge: $FAILS missing (build/carthage-edge.log)"; exit 1; fi
    echo "carthage.sh edge: all passed"
    ;;

  *)
    echo "usage: scripts/carthage.sh install|start|check|serial|edge" >&2; exit 2;;
esac
