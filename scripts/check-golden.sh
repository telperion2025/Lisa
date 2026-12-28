#!/usr/bin/env bash
# check-golden.sh - run every golden session (tests/golden/*.session) and
# compare its screens with the recordings (scripts/golden-session.py).
# Sessions whose disk images are missing are skipped; the Office System
# one needs build/apps-hd.img (scripts/install-office.sh, then
# scripts/install-office-apps.sh). After a deliberate change to what the
# emulator draws: scripts/golden-session.py record tests/golden/NAME.session
# Build the emulator if necessary, and check them all.
set -euo pipefail
cd "$(dirname "$0")/.."
make -s build/lisarun
python3 scripts/golden-session.py check tests/golden/*.session
