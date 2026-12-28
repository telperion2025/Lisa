# Free Pascal build for the Lisa emulator (see docs/pascal-port-spec.md).
# The recipes use bash. The compiler and its switches can be changed from the
# command line, for example make FPC=/usr/bin/fpc.
SHELL    := /bin/bash
FPC      ?= fpc
FPCFLAGS ?= -O3 -Mobjfpc
# Where things are: the reference 68000 core, the emulator's units, and the
# Pascal units that stand in for Python's library.
MUSASHI  := third_party/musashi
SRC      := pascal/src
P2P      := third_party/python_to_pascal
# Each program keeps its compiled units in its own folder, so make -j can
# build several at once without two compilers writing the same .ppu file
# (or, on macOS, the same ppaslink.sh); the program is then moved to build/.
PASCAL    = mkdir -p build/units/$(notdir $@) && $(FPC) $(FPCFLAGS) -FUbuild/units/$(notdir $@) -FEbuild/units/$(notdir $@) -Fu$(SRC) -Fu$(P2P)

# These are names of tasks and not files, so that make runs them each time.
.PHONY: app dmg appcheck all check test mmutest swaptest swapcheck envcheck carthage-tools carthage carthage-check synth-rom synth-rom-check cputest fdctest profiletest serialtest scclinktest viatest iotest schedtest videotest gcrtest disktest hdtest twiggytest cpuexc bench lockstep clean

# Everything that is compiled from Pascal and C: the emulator, the test
# programs, and the programs that make test data from Musashi.
all: build/lisarun build/cpuvec build/cpubench build/fdctest build/profiletest build/serialtest build/scclinktest build/viatest build/iotest build/mmutest build/schedtest build/videotest build/gcrtest build/disktest build/hdtest build/twiggytest build/swaptest build/iwtest build/cpuexc build/musashi_dasm build/musashi_vectors build/musashi_vectors_exc

build:
	mkdir -p build

# The emulator. It is built again when any of its units changes. $< is the
# program's source and $@ the file to make.
build/lisarun: pascal/lisarun.pas $(wildcard $(SRC)/*.pas) $(wildcard $(P2P)/*.pas) | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

# The test programs. Each has the units that it uses behind the colon; all are
# built in the same way.
build/cpuvec: pascal/tests/cpuvec.pas $(SRC)/m68k.pas | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

build/fdctest: pascal/tests/fdctest.pas $(SRC)/floppyctl.pas $(SRC)/sonydisk.pas $(SRC)/cpu6504.pas | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

build/profiletest: pascal/tests/profiletest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

build/iwtest: pascal/tests/iwtest.pas $(SRC)/imagewriter.pas | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

build/serialtest: pascal/tests/serialtest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

build/scclinktest: pascal/tests/scclinktest.pas $(SRC)/scc.pas $(SRC)/seriallink.pas | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

build/viatest: pascal/tests/viatest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

build/iotest: pascal/tests/iotest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

build/mmutest: pascal/tests/mmutest.pas $(SRC)/lisammu.pas $(SRC)/m68k.pas | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

build/schedtest: pascal/tests/schedtest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

build/videotest: pascal/tests/videotest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

build/gcrtest: pascal/tests/gcrtest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

build/disktest: pascal/tests/disktest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

build/hdtest: pascal/tests/hdtest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

build/twiggytest: pascal/tests/twiggytest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

build/swaptest: pascal/tests/swaptest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

build/cpuexc: pascal/tests/cpuexc.pas $(SRC)/m68k.pas | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

# The TOSEC disk set, one DC42 image per diskette (M3 tests and boot checks).
build/disks/tosec/LisaOffice-Disk1of5.image: images/disks/Apple_Lisa_TOSEC_2012_04_23.zip scripts/unpack-tosec.py
	python3 -I scripts/unpack-tosec.py $< build/disks/tosec

# Measures the speed of the processor core.
build/cpubench: pascal/tests/cpubench.pas $(SRC)/m68k.pas | build
	$(PASCAL) $< && mv -f build/units/$(notdir $@)/$(notdir $@) $@

# Musashi with its trace and address-error emulation on, as the Pascal
# core has them; the _exc build also starts vectors traced and with odd
# address registers.
# m68kops.c/h are generated by Musashi's m68kmake and not kept in git, so a
# fresh clone generates them into build/musashi.
MUSASHI_GEN := build/musashi/m68kops.c
MUSASHI_SRC := $(MUSASHI)/m68kcpu.c $(MUSASHI_GEN) $(MUSASHI)/softfloat/softfloat.c
MUSASHI_INC := -I$(MUSASHI) -Ibuild/musashi
MUSASHI_EXC := -DM68K_EMULATE_TRACE=M68K_OPT_ON -DM68K_EMULATE_ADDRESS_ERROR=M68K_OPT_ON
$(MUSASHI_GEN): $(MUSASHI)/m68kmake.c $(MUSASHI)/m68k_in.c | build
	mkdir -p build/musashi
	$(CC) -O2 -o build/musashi/m68kmake $(MUSASHI)/m68kmake.c
	build/musashi/m68kmake build/musashi $(MUSASHI)/m68k_in.c

# The reference core in three forms: one writes test vectors, one
# disassembles, and one writes vectors with exceptions.
build/musashi_vectors: pascal/tests/musashi_vectors.c $(MUSASHI_GEN) | build
	$(CC) -O2 $(MUSASHI_INC) $(MUSASHI_EXC) -o $@ $< $(MUSASHI_SRC) -lm

build/musashi_dasm: pascal/tests/musashi_dasm.c $(MUSASHI_GEN) | build
	$(CC) -O2 $(MUSASHI_INC) -o $@ $< $(MUSASHI_SRC) $(MUSASHI)/m68kdasm.c -lm

build/musashi_vectors_exc: pascal/tests/musashi_vectors.c $(MUSASHI_GEN) | build
	$(CC) -O2 $(MUSASHI_INC) $(MUSASHI_EXC) -DVECTORS_EXC -o $@ $< $(MUSASHI_SRC) -lm

# CPU check: random vectors over all opcodes, then 20,000 per instruction line.
cputest: build/cpuvec build/cpuexc build/musashi_vectors build/musashi_vectors_exc
	build/musashi_vectors build/vec_all.bin 100000 1 && build/cpuvec build/vec_all.bin
	build/musashi_vectors_exc build/vec_exc.bin 100000 2 && build/cpuvec build/vec_exc.bin 5
	@set -o pipefail; for L in 0 1 2 3 4 5 6 7 8 9 A B C D E F; do \
	  lo=$$((16#$${L}000)); \
	  build/musashi_vectors build/vec_line.bin 20000 $$((7+lo)) $$lo $$((lo+4095)) && \
	  printf "line %s: " $$L && build/cpuvec build/vec_line.bin 5 | tail -1 || exit 1; \
	  build/musashi_vectors_exc build/vec_line.bin 10000 $$((9+lo)) $$lo $$((lo+4095)) && \
	  printf "line %s, traced/odd: " $$L && build/cpuvec build/vec_line.bin 5 | tail -1 || exit 1; \
	done
	build/cpuexc

# Floppy controller: commands through the shared RAM against a test image.
fdctest: build/fdctest
	build/fdctest

# ProFile and Widget: commands, blocks and the spare table.
profiletest: build/profiletest
	build/profiletest

# Serial number: read from the video state PROM as the OS's SERNUM does.
serialtest: build/serialtest
	build/serialtest

# The serial ports' host links: the modem, TCP, a pseudo-terminal.
scclinktest: build/scclinktest
	build/scclinktest

# The 6522 VIA, the scheduling of E clocks, and the screen (M2 units).
viatest: build/viatest
	build/viatest

# What Apple's burn-in diagnostics measure: errors, video bit, alarm, 6504.
iotest: build/iotest
	build/iotest

# The MMU's access control, supervisor-only segments and setup decode (M1).
mmutest: build/mmutest
	build/mmutest

# The order in which timed events run.
schedtest: build/schedtest
	build/schedtest

# The screen's memory and its timing.
videotest: build/videotest
	build/videotest

# Sony GCR codec, DC42 images and sector maps (M3); ProFile and Widget (M4).
gcrtest: build/gcrtest build/disks/tosec/LisaOffice-Disk1of5.image
	build/gcrtest

disktest: build/disktest build/disks/tosec/LisaOffice-Disk1of5.image
	build/disktest

hdtest: build/hdtest
	build/hdtest

# The Lisa 1 controller's two Twiggy drives (M5).
twiggytest: build/twiggytest
	build/twiggytest

# Settings files and floppy swapping (M8 units), then the Office System
# installed by swapping its five disks, saving them back (M8 regression).
swaptest: build/swaptest
	build/swaptest

swapcheck: build/lisarun build/disks/tosec/LisaOffice-Disk1of5.image
	scripts/check-disk-swap.sh

# The Office System and the Workshop on one hard disk, the Environments
# window choosing between them (about 3 minutes; not in make test).
envcheck: build/lisarun
	scripts/check-environments.sh

# Carthage, the Pascal Unix (docs/carthage.md). carthage-tools builds the
# Free Pascal cross compiler for the 68000 once (build/carthage-tools/);
# carthage builds the boot block, kernel, runtime library, commands and
# the root disk image (build/carthage/carthage.img); carthage-check boots
# it on the Lisa 2/5, 2/10 and Macintosh XL and logs in (under a minute;
# not in make test).
carthage-tools:
	scripts/carthage-tools.sh

# Builds the whole Carthage system and its disk image.
carthage:
	scripts/carthage-build.sh

carthage-check: build/lisarun
	scripts/carthage.sh check

# The replacement boot ROM S and card ROM (roms/synth, docs/synthetic-roms.md)
# into build/synth; needs make carthage-tools. synth-rom-check runs its own
# checks (scripts/synth-rom-check.sh).
# Builds the replacement ROMs from their sources.
synth-rom:
	roms/synth/build.sh

synth-rom-check: build/lisarun synth-rom
	scripts/synth-rom-check.sh

# Everything in make test that needs no disk images (the TOSEC zip is not
# kept in git): what CI runs on each push and pull request.
check: build/lisarun cputest mmutest fdctest profiletest serialtest scclinktest viatest iotest schedtest videotest hdtest twiggytest swaptest build/musashi_dasm build/iwtest
	python3 -m pytest tests -q -p no:cacheprovider

test: build/lisarun cputest mmutest fdctest profiletest serialtest scclinktest viatest iotest schedtest videotest gcrtest disktest hdtest twiggytest swaptest swapcheck build/musashi_dasm build/iwtest
	python3 -m pytest tests -q -p no:cacheprovider

# Boot trace compared step by step with the Python reference
# (make lockstep STEPS=8000000 for the full run, about 2.5 minutes).
STEPS ?= 3000000
lockstep: build/lisarun
	python3 pascal/tests/lockstep.py --steps $(STEPS)

# How fast the processor core runs on this computer.
bench: build/cpubench
	build/cpubench

# The Mac app (docs/mac-app.md): build/Lisa.app and build/Lisa-VERSION.dmg,
# on a Mac, with ROM S inside (needs make synth-rom, or SYNTH_DIR). make app
# WITH_ROMS=1 puts Apple's ROMs in it too (your own copy only).
app:
	scripts/make-mac-app.sh

# The disk image is made together with the app.
dmg: app

# The app's start-up without a window: its folders, a new machine, the ROM
# message (any host).
appcheck: build/lisarun
	scripts/check-app.sh

# Takes everything away that was built, the cross compiler and disk images in
# build/ included.
clean:
	rm -rf build
