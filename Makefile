# Free Pascal build for the Lisa emulator (see docs/pascal-port-spec.md).
FPC      ?= fpc
FPCFLAGS ?= -O3 -Mobjfpc
MUSASHI  := third_party/musashi
SRC      := pascal/src
PASCAL   := $(FPC) $(FPCFLAGS) -FUbuild -FEbuild -Fu$(SRC)

.PHONY: all test cputest bench clean

all: build/cpuvec build/cpubench build/musashi_vectors

build:
	mkdir -p build

build/cpuvec: pascal/tests/cpuvec.pas $(SRC)/m68k.pas | build
	$(PASCAL) $<

build/cpubench: pascal/tests/cpubench.pas $(SRC)/m68k.pas | build
	$(PASCAL) $<

build/musashi_vectors: pascal/tests/musashi_vectors.c | build
	$(CC) -O2 -I$(MUSASHI) -o $@ $< $(MUSASHI)/m68kcpu.c $(MUSASHI)/m68kops.c $(MUSASHI)/softfloat/softfloat.c

# CPU check: random vectors over all opcodes, then 20,000 per instruction line.
cputest: build/cpuvec build/musashi_vectors
	build/musashi_vectors build/vec_all.bin 100000 1 && build/cpuvec build/vec_all.bin
	@for L in 0 1 2 3 4 5 6 7 8 9 A B C D E F; do \
	  lo=$$((16#$${L}000)); \
	  build/musashi_vectors build/vec_line.bin 20000 $$((7+lo)) $$lo $$((lo+4095)) && \
	  printf "line %s: " $$L && build/cpuvec build/vec_line.bin 5 | tail -1 || exit 1; \
	done

test: cputest
	python3 -m pytest tests -q -p no:cacheprovider

bench: build/cpubench
	build/cpubench

clean:
	rm -rf build
