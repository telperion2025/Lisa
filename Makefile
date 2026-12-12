# Free Pascal build for the Lisa emulator (see docs/pascal-port-spec.md).
SHELL    := /bin/bash
FPC      ?= fpc
FPCFLAGS ?= -O3 -Mobjfpc
MUSASHI  := third_party/musashi
SRC      := pascal/src
P2P      := third_party/python_to_pascal
PASCAL   := $(FPC) $(FPCFLAGS) -FUbuild -FEbuild -Fu$(SRC) -Fu$(P2P)

.PHONY: all test swaptest swapcheck cputest fdctest profiletest serialtest viatest schedtest videotest gcrtest disktest hdtest twiggytest cpuexc bench lockstep clean

all: build/lisarun build/cpuvec build/cpubench build/fdctest build/profiletest build/serialtest build/viatest build/schedtest build/videotest build/gcrtest build/disktest build/hdtest build/twiggytest build/swaptest build/cpuexc build/musashi_dasm build/musashi_vectors build/musashi_vectors_exc

build:
	mkdir -p build

build/lisarun: pascal/lisarun.pas $(wildcard $(SRC)/*.pas) $(wildcard $(P2P)/*.pas) | build
	$(PASCAL) $<

build/cpuvec: pascal/tests/cpuvec.pas $(SRC)/m68k.pas | build
	$(PASCAL) $<

build/fdctest: pascal/tests/fdctest.pas $(SRC)/floppyctl.pas $(SRC)/sonydisk.pas $(SRC)/cpu6504.pas | build
	$(PASCAL) $<

build/profiletest: pascal/tests/profiletest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $<

build/serialtest: pascal/tests/serialtest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $<

build/viatest: pascal/tests/viatest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $<

build/schedtest: pascal/tests/schedtest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $<

build/videotest: pascal/tests/videotest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $<

build/gcrtest: pascal/tests/gcrtest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $<

build/disktest: pascal/tests/disktest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $<

build/hdtest: pascal/tests/hdtest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $<

build/twiggytest: pascal/tests/twiggytest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $<

build/swaptest: pascal/tests/swaptest.pas $(wildcard $(SRC)/*.pas) | build
	$(PASCAL) $<

build/cpuexc: pascal/tests/cpuexc.pas $(SRC)/m68k.pas | build
	$(PASCAL) $<

# The TOSEC disk set, one DC42 image per diskette (M3 tests and boot checks).
build/disks/tosec/LisaOffice-Disk1of5.image: images/disks/Apple_Lisa_TOSEC_2012_04_23.zip scripts/unpack-tosec.py
	python3 -I scripts/unpack-tosec.py $< build/disks/tosec

build/cpubench: pascal/tests/cpubench.pas $(SRC)/m68k.pas | build
	$(PASCAL) $<

# Musashi with its trace and address-error emulation on, as the Pascal
# core has them; the _exc build also starts vectors traced and with odd
# address registers.
MUSASHI_SRC := $(MUSASHI)/m68kcpu.c $(MUSASHI)/m68kops.c $(MUSASHI)/softfloat/softfloat.c
MUSASHI_EXC := -DM68K_EMULATE_TRACE=M68K_OPT_ON -DM68K_EMULATE_ADDRESS_ERROR=M68K_OPT_ON

# m68kops.c/.h are generated (and git-ignored), so a fresh clone makes them here.
$(MUSASHI)/m68kops.c $(MUSASHI)/m68kops.h &: $(MUSASHI)/m68kmake.c $(MUSASHI)/m68k_in.c | build
	$(CC) -O2 -o build/m68kmake $(MUSASHI)/m68kmake.c
	build/m68kmake $(MUSASHI) $(MUSASHI)/m68k_in.c || { rm -f $(MUSASHI)/m68kops.[ch]; exit 1; }
build/musashi_vectors: pascal/tests/musashi_vectors.c $(MUSASHI)/m68kops.c | build
	$(CC) -O2 -I$(MUSASHI) $(MUSASHI_EXC) -o $@ $< $(MUSASHI_SRC) -lm

build/musashi_dasm: pascal/tests/musashi_dasm.c $(MUSASHI)/m68kops.c | build
	$(CC) -O2 -I$(MUSASHI) -o $@ $< $(MUSASHI_SRC) $(MUSASHI)/m68kdasm.c -lm

build/musashi_vectors_exc: pascal/tests/musashi_vectors.c $(MUSASHI)/m68kops.c | build
	$(CC) -O2 -I$(MUSASHI) $(MUSASHI_EXC) -DVECTORS_EXC -o $@ $< $(MUSASHI_SRC) -lm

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

profiletest: build/profiletest
	build/profiletest

# Serial number: read from the video state PROM as the OS's SERNUM does.
serialtest: build/serialtest
	build/serialtest

# The 6522 VIA, the scheduling of E clocks, and the screen (M2 units).
viatest: build/viatest
	build/viatest

schedtest: build/schedtest
	build/schedtest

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

test: cputest fdctest profiletest serialtest viatest schedtest videotest gcrtest disktest hdtest twiggytest swaptest swapcheck build/musashi_dasm
	python3 -m pytest tests -q -p no:cacheprovider

# Boot trace compared step by step with the Python reference
# (make lockstep STEPS=8000000 for the full run, about 2.5 minutes).
STEPS ?= 3000000
lockstep: build/lisarun
	python3 pascal/tests/lockstep.py --steps $(STEPS)

bench: build/cpubench
	build/cpubench

clean:
	rm -rf build
