# Free Pascal build for the Lisa emulator (see docs/pascal-port-spec.md).
SHELL    := /bin/bash
FPC      ?= fpc
FPCFLAGS ?= -O3 -Mobjfpc
MUSASHI  := third_party/musashi
SRC      := pascal/src
P2P      := third_party/python_to_pascal
PASCAL   := $(FPC) $(FPCFLAGS) -FUbuild -FEbuild -Fu$(SRC) -Fu$(P2P)

.PHONY: all test cputest fdctest profiletest serialtest bench lockstep clean

all: build/lisarun build/cpuvec build/cpubench build/fdctest build/profiletest build/serialtest build/musashi_vectors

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

build/cpubench: pascal/tests/cpubench.pas $(SRC)/m68k.pas | build
	$(PASCAL) $<

build/musashi_vectors: pascal/tests/musashi_vectors.c | build
	$(CC) -O2 -I$(MUSASHI) -o $@ $< $(MUSASHI)/m68kcpu.c $(MUSASHI)/m68kops.c $(MUSASHI)/softfloat/softfloat.c -lm

# CPU check: random vectors over all opcodes, then 20,000 per instruction line.
cputest: build/cpuvec build/musashi_vectors
	build/musashi_vectors build/vec_all.bin 100000 1 && build/cpuvec build/vec_all.bin
	@for L in 0 1 2 3 4 5 6 7 8 9 A B C D E F; do \
	  lo=$$((16#$${L}000)); \
	  build/musashi_vectors build/vec_line.bin 20000 $$((7+lo)) $$lo $$((lo+4095)) && \
	  printf "line %s: " $$L && build/cpuvec build/vec_line.bin 5 | tail -1 || exit 1; \
	done

# Floppy controller: commands through the shared RAM against a test image.
fdctest: build/fdctest
	build/fdctest

profiletest: build/profiletest
	build/profiletest

# Serial number: read from the video state PROM as the OS's SERNUM does.
serialtest: build/serialtest
	build/serialtest

test: cputest fdctest profiletest serialtest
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
