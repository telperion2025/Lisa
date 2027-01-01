#!/usr/bin/env bash
# wayfarer-video-test.sh [DISK] - play a video in Wayfarer.
#
#   scripts/wayfarer-video-test.sh                 (default build/wf.img)
#   SPEED=turbo scripts/wayfarer-video-test.sh     (lisarun --serial-speed turbo,
#                                                   Large Pictures and Video)
#
# Makes a 10-second test video with ffmpeg (a moving test pattern and a
# tone), serves it on 127.0.0.1:8099, runs scripts/wayfarer-helper.py (no
# sound: there is no one to hear it), and on a copy of DISK with the modem
# on serial port B: Office System, a Serial Cable on Serial B, Wayfarer
# Paper, the video's address, then a click on Play. The helper's log must
# show the video page, the Play link and frames that the Lisa drew and
# acknowledged. Screens: build/wfvid-*.png.
#
# YouTube itself is the same after yt-dlp has downloaded the video, which
# needs the internet; this test does not.
#
# Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
set -euo pipefail
cd "$(dirname "$0")/.."
DISK=${1:-build/wf.img}
SPEED=${SPEED:-lisa}
T=build/wfvid
# Work on a copy.
cp "$DISK" $T.img; cp "${DISK%.img}.pram" $T.pram; chmod u+w $T.img $T.pram
rm -rf $T-www $T-helper.log; mkdir -p $T-www
# Make the video.
ffmpeg -loglevel error -y -f lavfi -i "testsrc=size=320x240:rate=25:duration=10" \
    -f lavfi -i "sine=frequency=440:duration=10" -c:v libx264 -pix_fmt yuv420p -c:a aac \
    -shortest $T-www/clip.mp4
# Serve it, and start the helper. Both are stopped at the end.
python3 -I -m http.server 8099 --bind 127.0.0.1 --directory $T-www >/dev/null 2>&1 &
WWW=$!
HFLAGS="--cps 0 --no-audio"
python3 -I scripts/wayfarer-helper.py $HFLAGS --log $T-helper.log &
HELPER=$!
trap 'kill $WWW $HELPER 2>/dev/null || true' EXIT
sleep 1
BIG=""
if [ "$SPEED" = turbo ]; then
  # Browse > Large Pictures and Video, before asking for the page
  BIG="raw +@ mouseto 228 8
raw +300000 button down
wait 20000000
raw +@ mouseto 250 ${BIGY:-113}
wait 10000000
screen $T-menu.pbm
raw +300000 button up
wait 30000000"
fi
python3 -I scripts/lisa-script.py > $T.input <<EOS
raw 90000000 mouseto 548 224
raw +300000 click
wait 100000000
raw +@ mouseto 297 337
raw +300000 click
raw +250000 click
wait 80000000
raw +@ mouseto 607 119
raw +300000 click
wait 40000000
raw +@ mouseto 22 70
raw +300000 click
wait 40000000
raw +@ mouseto 22 104
raw +300000 click
wait 40000000
raw +@ mouseto 101 183
raw +300000 click
wait 40000000
raw +@ mouseto 100 5
raw +300000 button down
wait 20000000
raw +@ mouseto 150 38
raw +300000 button up
wait 60000000
raw +@ mouseto 660 340
raw +300000 click
raw +250000 click
wait 60000000
raw +@ mouseto 70 61
raw +300000 click
raw +250000 click
wait 60000000
raw +@ mouseto 35 52
raw +300000 click
raw +250000 click
wait 150000000
$BIG
type 127.0.0.1:8099/clip.mp4\n
wait ${PAGEWAIT:-200000000}
screen $T-page.pbm
# Play
raw +@ mouseto ${PLAYX:-30} ${PLAYY:-140}
raw +300000 click
wait 150000000
screen $T-play1.pbm
wait 150000000
screen $T-play2.pbm
wait 150000000
screen $T-play3.pbm
EOS
# Run it.
FLAGS=""
[ "$SPEED" = turbo ] && FLAGS="--serial-speed turbo"
build/lisarun --disk '' --no-forcing --hd $T.img --pram $T.pram --port-b modem $FLAGS ${LISAFLAGS:-} \
    --input $T.input --steps ${STEPS:-1800000000} > $T.log 2>&1 || true
for f in menu page play1 play2 play3; do python3 -I scripts/pbm-to-png.py $T-$f.pbm || true; done
cat $T-helper.log
# How many pictures the Lisa has drawn.
frames=$(sed -n 's/.*video: \([0-9]*\) frames drawn.*/\1/p' $T-helper.log | tail -1)
fail=0
for want in '< GET 127.0.0.1:8099/clip.mp4' '< LINK 1' 'video: '; do
  if grep -q -- "$want" $T-helper.log; then echo "ok   $want"; else echo "FAIL $want"; fail=1; fi
done
[ "${frames:-0}" -ge ${MINFRAMES:-20} ] && echo "ok   ${frames} frames drawn" || { echo "FAIL too few frames drawn"; fail=1; }
[ $fail = 0 ] && echo "wayfarer-video-test: passed" || { echo "wayfarer-video-test: failed ($T-helper.log)"; exit 1; }
