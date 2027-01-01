#!/usr/bin/env bash
# xenix.sh - SCO Xenix 3.0 (Microsoft/SCO, 1984) on the emulated Lisa 2/5.
#
#   scripts/xenix.sh install                 install Xenix on two ProFiles
#   scripts/xenix.sh start   [lisarun options] start up from the ProFile
#   scripts/xenix.sh check                   headless check, screens
#   scripts/xenix.sh serial                  port B login and lpr, headless
#   scripts/xenix.sh floppy  [lisarun options] the boot floppy in a window
#
# The machine is the one the XENIX Installation Guide describes for a Lisa
# 2/5: a 5 MB ProFile on the built-in parallel port for the root file
# system, and a second 5 MB ProFile on the upper port of a Dual Parallel
# Port card in slot 1 for /usr (the whole system, with the Development
# System, needs about 7 MB). Their images are build/xenix-hd.img and
# build/xenix-usr.img. The parameter memory starts run down
# (build/xenix.pram), so the boot ROM starts up from the ProFile with
# boot device 2, which Xenix's hard disk boot block expects. Starting up
# from the Boot floppy uses lisarun's boot forcing (on a real Lisa: Apple-
# Enter during the self-test and Apple-2 in the Startup From menu, as the
# guide says), since with a ProFile attached the ROM would start up from
# the ProFile.
#
# install: headless, about 5 minutes. Two start-ups, as the guide says:
#   1. from the Boot floppy: Return at "boot", then hdinit, y, 5: the
#      file system and the boot block go on the ProFile and Xenix shuts
#      down ("Disk initialization is complete").
#   2. from the ProFile: pf(0,0)xenix at "boot:", then the firsttime
#      program: /usr on the second ProFile (y, y), the seven Operating
#      System floppies, the four Development System floppies, no Text
#      Processing. Each floppy goes in when Xenix has ejected the last.
#   Fails unless the screen ends with "Xenix Installation complete".
#
# start: a live window starting up from the ProFiles, with the machine
#   preset install wrote (build/xenix-hd.img.settings). At "boot:" the
#   script presses Return; then type Apple-D (CONTROL-d) for the normal
#   start-up, Return to keep the date, and log in as root. Clear (Num Lock
#   on the host) is the ESCAPE key, Apple is CONTROL. /etc/haltsys shuts
#   Xenix down before you close the window.
#
# check: headless, about 3 minutes, on copies of the ProFiles. Logs in as
#   root, writes a file with ed and adds a line with vi, compiles and runs
#   hello.c with cc, shuts down with /etc/haltsys; starts up again, checks
#   the file and runs fsck on /usr and (read-only) on the root. Reads the
#   screens with scripts/screen-text.py --xenix; screens go to
#   build/xenix-*.png.
#
# serial: headless, about 5 minutes, on copies of the hard disks. The
#   setup a Xenix owner does once: /etc/ttys turns on a login on serial
#   port B (12tty0b: getty at 9600), and /dev/lp and /dev/slp are made
#   links to port A (tty0a), where the ImageWriter is, so /etc/rc starts
#   /etc/lpopen to hold the port open with its modes (newline as CR LF).
#   Then it starts up again with port B on a host pty (lisarun --port-b
#   pty:build/xenix-ttyb) and the printer on port A saving pages
#   (--printer build/xenix-print.pdf). scripts/serial-login.py logs in
#   as root on the pty and runs uname, tty and who there; on the console,
#   who lists root on both console and tty0b, and pr | lpr prints
#   /etc/motd and that list. Fails unless the pty login worked, tty0b is
#   in who, and lpr's pages came out (build/xenix-print.pdf; the serial
#   session in build/xenix-serial.log).
#
# WIDGET=1 scripts/xenix.sh MODE: the same on a Lisa 2/10, Xenix on its
#   internal 10 MB Widget alone (build/xenix-widget.img, hdinit size 10,
#   no second ProFile); check runs fsck on the root only.
#
# The disks are the bitsavers Xenix 3.0 release 1.0 images (bits/Apple/
# Lisa/xenix_3.0_rel1.0: Xenix_Sys_#7118 boot and os_01-07, Xenix_Dev_#50248
# dev_01-04), looked for in $XENIX_DISKS, images/disks/xenix_3.0_rel1.0
# and ~/mirrors/bitsavers-lisa/bits/xenix_3.0_rel1.0, and copied to
# build/xenix/.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."

# What to do, and the machine for it.
MODE=${1:-start}
[ $# -gt 0 ] && shift
make -s build/lisarun

OUT=build/xenix
HD=build/xenix-hd.img
USR=build/xenix-usr.img
PRAM=build/xenix.pram
SYS='Xenix_Sys_#7118'
DEV='Xenix_Dev_#50248'
MACHINE=(--model 2/5 --card-slot 1 --card-port upper --fixed-clock)
SIZE=5
if [ "${WIDGET:-}" = 1 ]; then
  HD=build/xenix-widget.img
  USR=
  PRAM=build/xenix-widget.pram
  MACHINE=(--model 2/10 --fixed-clock)
  SIZE=10
fi

# Find the floppies and work with copies.
mkdir -p "$OUT"
for dir in "${XENIX_DISKS:-}" images/disks/xenix_3.0_rel1.0 "$HOME/mirrors/bitsavers-lisa/bits/xenix_3.0_rel1.0"; do
  if [ -n "$dir" ] && [ -f "$dir/$SYS/boot.dc42" ] && [ -f "$dir/$DEV/dev_04.dc42" ]; then
    cp -f "$dir/$SYS/boot.dc42" "$OUT/boot.dc42"
    for i in 1 2 3 4 5 6 7; do cp -f "$dir/$SYS/os_0$i.dc42" "$OUT/"; done
    for i in 1 2 3 4; do cp -f "$dir/$DEV/dev_0$i.dc42" "$OUT/"; done
    # a read-only image is a write-protected floppy, and hdinit mounts its
    # Boot floppy to write on it
    chmod u+w "$OUT"/*.dc42
    break
  fi
done
if [ ! -f "$OUT/boot.dc42" ] || [ ! -f "$OUT/dev_04.dc42" ]; then
  echo "xenix.sh: no Xenix disks: set XENIX_DISKS to the xenix_3.0_rel1.0 folder" >&2
  exit 1
fi

# Typing: a key every 300000 steps (Xenix echoes as it reads, and faster
# typing runs ahead of its output). ctrl X is Apple-X, esc the Clear key.
type_text() { python3 -I scripts/lisa-type.py "$1" 300000; }
ctrl() {
  echo "+300000 key 7F down"
  python3 -I scripts/lisa-type.py "$1" | sed '1s/^+150000/+30000/'
  echo "+30000 key 7F up"
}
esc() { echo "+300000 key 20 down"; echo "+30000 key 20 up"; }
png() { python3 -I scripts/pbm-to-png.py "$@"; }
text() { python3 -I scripts/screen-text.py --xenix "$1"; }
expect() {                  # expect SCREEN.pbm TEXT: fail unless on screen
  if ! text "$1" | grep -qF -- "$2"; then
    text "$1" >&2
    echo "xenix.sh: \"$2\" not on the screen ($1)" >&2
    exit 1
  fi
}
login() {                   # boot: Return, CONTROL-d, keep the date, root
  echo "40000000 key 48 down"
  echo "+30000 key 48 up"
  echo "+120000000 screen $1-startup.pbm"
  ctrl d
  echo "+60000000 key 48 down"
  echo "+30000 key 48 up"
  echo "+150000000 screen $1-login.pbm"
  type_text $'root\n'
  echo "+60000000 key 48 down"        # TERM = (lisa)
  echo "+30000 key 48 up"
  echo "+30000000 screen $1-shell.pbm"
}
run() {                     # run INPUT STEPS [hd usr]: a headless run
  local force=--no-forcing
  [ -n "${DISK:-}" ] && force=     # from the floppy: the boot forcing
  local card=()
  [ -n "$USR" ] && card=(--card-hd "${4:-$USR}")
  build/lisarun "${MACHINE[@]}" $force --pram "$PRAM" --disk "${DISK:-}" \
    --hd "${3:-$HD}" ${card[@]+"${card[@]}"} --input "$1" --steps "$2" \
    ${XARGS[@]+"${XARGS[@]}"} 2>&1 | grep -v '^input:'
}

# Each mode in its turn.
case "$MODE" in
  install)
    rm -f "$HD" "$PRAM"
    [ -n "$USR" ] && rm -f "$USR"
    # 1. hdinit from the Boot floppy.
    {
      echo "60000000 key 48 down"       # boot: Return loads fd(2,0)xenix
      echo "+30000 key 48 up"
      echo "+150000000 screen build/xenix-bootfloppy.pbm"
      type_text $'hdinit\n'
      echo "+40000000 wait"
      type_text $'y\n'
      echo "+20000000 wait"
      type_text "$SIZE"$'\n'           # 5 MB ProFile or 10 MB Widget
      echo "+450000000 screen build/xenix-hdinit.pbm"
      echo "+1 end"
    } > build/xenix-hdinit.input
    DISK=$OUT/boot.dc42 run build/xenix-hdinit.input 900000000
    expect build/xenix-hdinit.pbm "Disk initialization complete."
    # 2. firsttime from the ProFile, with the floppies.
    {
      echo "40000000 wait"
      type_text $'pf(0,0)xenix\n'
      echo "+150000000 wait"
      if [ -n "$USR" ]; then
        type_text $'y\n'                # /usr on a second ProFile
        echo "+20000000 wait"
        type_text $'y\n'                # it is connected and ready
        echo "+150000000 wait"
      else
        type_text $'n\n'                # all on the Widget
        echo "+40000000 wait"
      fi
      type_text $'y\n'                  # install the Operating System
      for d in os_01 os_02 os_03 os_04 os_05 os_06 os_07; do
        echo "+1000000 insert $OUT/$d.dc42"
        echo "+30000000 wait"
        type_text $'y\n'
      done
      echo "+400000000 screen build/xenix-os.pbm"
      type_text $'n\n'                  # no more floppies
      echo "+60000000 wait"
      type_text $'y\n'                  # install the Development System
      echo "+60000000 wait"
      for d in dev_01 dev_02 dev_03 dev_04; do
        echo "+1000000 insert $OUT/$d.dc42"
        echo "+30000000 wait"
        type_text $'y\n'
      done
      echo "+400000000 screen build/xenix-dev.pbm"
      type_text $'n\n'
      echo "+100000000 wait"
      type_text $'n\n'                  # no Text Processing
      echo "+300000000 screen build/xenix-installed.pbm"
      echo "+1 end"
    } > build/xenix-install.input
    DISK= run build/xenix-install.input 9000000000
    png build/xenix-bootfloppy.pbm build/xenix-hdinit.pbm build/xenix-os.pbm \
      build/xenix-dev.pbm build/xenix-installed.pbm
    expect build/xenix-installed.pbm "Xenix Installation complete."
    # The machine preset: lisarun --window --hd build/xenix-hd.img reads
    # it (HD.settings), so the window starts the same machine.
    {
      if [ -n "$USR" ]; then
        echo "# Xenix 3.0 on a Lisa 2/5 (scripts/xenix.sh install)"
        echo "model = 2/5"
        echo "card-hd = $PWD/$USR"
        echo "card-slot = 1"
        echo "card-port = upper"
      else
        echo "# Xenix 3.0 on a Lisa 2/10 (WIDGET=1 scripts/xenix.sh install)"
        echo "model = 2/10"
      fi
      echo "hd = $PWD/$HD"
      echo "pram = $PWD/$PRAM"
      echo "clock = fixed"
      echo "speed = lisa"
    } > "$HD.settings"
    echo "xenix.sh: installed on $HD${USR:+ (root) and $USR (/usr)}; preset $HD.settings"
    ;;

  start)
    [ -f "$HD" ] || { echo "xenix.sh: no $HD: run scripts/xenix.sh install" >&2; exit 1; }
    # --speed lisa counts steps as the window does: boot: is up by 30M.
    printf '30000000 key 48 down\n+30000 key 48 up\n' > build/xenix-start.input
    exec build/lisarun --settings "$HD.settings" --no-forcing --disk '' \
      --input build/xenix-start.input --window "$@"
    ;;

  check)
    [ -f "$HD" ] || { echo "xenix.sh: no $HD: run scripts/xenix.sh install" >&2; exit 1; }
    cp "$HD" build/xenix-check-hd.img
    [ -n "$USR" ] && cp "$USR" build/xenix-check-usr.img
    # The first start-up: write with two editors, compile a program, and shut
    # down.
    {
      login build/xenix-check1
      type_text $'ed notes\n'
      type_text $'a\nWritten with ed on Xenix.\n.\nw\nq\n'
      echo "+40000000 wait"
      type_text $'vi notes\n'
      echo "+80000000 wait"
      type_text 'GoAnd this line with vi.'
      esc
      type_text $':wq\n'
      echo "+60000000 wait"
      type_text $'cat > hello.c\n'
      type_text $'main()\n{\n\tprintf("hello, world\\n");\n}\n'
      ctrl d
      echo "+20000000 wait"
      type_text $'cc -o hello hello.c; ./hello\n'
      echo "+300000000 screen build/xenix-hello.pbm"
      type_text $'/etc/haltsys\n'
      echo "+150000000 screen build/xenix-haltsys.pbm"
      echo "+1 end"
    } > build/xenix-check1.input
    DISK= run build/xenix-check1.input 2000000000 build/xenix-check-hd.img build/xenix-check-usr.img
    expect build/xenix-hello.pbm "hello, world"
    expect build/xenix-haltsys.pbm "Normal System Shutdown"
    # The second one: is the file still there, and are the file systems in
    # order?
    {
      login build/xenix-check2
      type_text $'cat notes\n'
      echo "+20000000 wait"
      if [ -n "$USR" ]; then
        type_text $'umount /dev/usr; fsck /dev/usr; fsck -n /dev/root\n'
      else
        type_text $'fsck -n /dev/root\n'
      fi
      echo "+250000000 screen build/xenix-fsck.pbm"
      echo "+1 end"
    } > build/xenix-check2.input
    DISK= run build/xenix-check2.input 2000000000 build/xenix-check-hd.img build/xenix-check-usr.img
    png build/xenix-hello.pbm build/xenix-haltsys.pbm build/xenix-fsck.pbm
    expect build/xenix-fsck.pbm "And this line with vi."
    passes=1; [ -n "$USR" ] && passes=2
    [ "$(text build/xenix-fsck.pbm | grep -c 'Phase 5 - Check Free List')" = "$passes" ] ||
      { text build/xenix-fsck.pbm >&2; echo "xenix.sh: fsck did not finish $passes time(s)" >&2; exit 1; }
    if text build/xenix-fsck.pbm | grep -q 'POSSIBLE\|UNREF\|BAD\|DUP\|FIX?'; then
      text build/xenix-fsck.pbm >&2; echo "xenix.sh: fsck found problems" >&2; exit 1
    fi
    echo "xenix.sh: check passed (ed, vi, cc, haltsys, fsck clean)"
    ;;

  serial)
    [ -f "$HD" ] || { echo "xenix.sh: no $HD: run scripts/xenix.sh install" >&2; exit 1; }
    cp "$HD" build/xenix-serial-hd.img
    [ -n "$USR" ] && cp "$USR" build/xenix-serial-usr.img
    # The first start-up only changes the settings.
    {
      login build/xenix-serial1
      type_text $'ed /etc/ttys\n'
      type_text $'/tty0b/s/^0/1/\nw\nq\n'
      echo "+20000000 wait"
      type_text $'ln /dev/tty0a /dev/lp; ln /dev/tty0a /dev/slp\n'
      type_text $'cat /etc/ttys; ls -l /dev/lp /dev/slp\n'
      echo "+40000000 screen build/xenix-serial-setup.pbm"
      type_text $'/etc/haltsys\n'
      echo "+150000000 screen build/xenix-serial-halt.pbm"
      echo "+1 end"
    } > build/xenix-serial1.input
    DISK= run build/xenix-serial1.input 1500000000 build/xenix-serial-hd.img build/xenix-serial-usr.img
    expect build/xenix-serial-setup.pbm "12tty0b"
    expect build/xenix-serial-halt.pbm "Normal System Shutdown"
    # The second one prints, while somebody else logs in over the serial port.
    {
      login build/xenix-serial2
      echo "+700000000 wait"
      type_text $'who > /tmp/who; cat /tmp/who\n'
      echo "+20000000 wait"
      type_text $'pr -h "Xenix on the Lisa" /etc/motd /tmp/who | lpr\n'
      echo "+600000000 screen build/xenix-serial-who.pbm"
      echo "+1 end"
    } > build/xenix-serial2.input
    LINK=build/xenix-ttyb
    rm -f "$LINK" build/xenix-print*.png build/xenix-print.pdf
    python3 -I scripts/serial-login.py "$LINK" root 'uname -a; tty; who' 600 \
      > build/xenix-serial.log 2>&1 &
    pid=$!
    # If lisarun fails, set -e ends the script here: stop the login too.
    trap 'kill "$pid" 2>/dev/null || true' EXIT
    XARGS=(--port-b "pty:$LINK" --printer build/xenix-print.pdf)
    DISK= run build/xenix-serial2.input 2000000000 build/xenix-serial-hd.img build/xenix-serial-usr.img \
      | tee build/xenix-serial-run.log
    XARGS=()
    wait "$pid" || true
    trap - EXIT
    png build/xenix-serial-setup.pbm build/xenix-serial-who.pbm
    cat build/xenix-serial.log
    grep -q '^/dev/tty0b' build/xenix-serial.log ||
      { echo "xenix.sh: no login on port B (build/xenix-serial.log)" >&2; exit 1; }
    expect build/xenix-serial-who.pbm "tty0b"
    grep -q '^printer: .*page' build/xenix-serial-run.log ||
      { echo "xenix.sh: lpr printed nothing" >&2; exit 1; }
    echo "xenix.sh: serial passed (root on tty0b through $LINK; lpr to build/xenix-print.pdf)"
    ;;

  floppy)
    rm -f build/xenix-floppy-hd.img
    printf '60000000 key 48 down\n+30000 key 48 up\n' > build/xenix-floppy.input
    exec build/lisarun "${MACHINE[@]}" --pram "$PRAM" --disk "$OUT/boot.dc42" \
      --hd build/xenix-floppy-hd.img --input build/xenix-floppy.input --window "$@"
    ;;

  *)
    echo "usage: scripts/xenix.sh install|start|check|serial|floppy" >&2
    exit 2
    ;;
esac
