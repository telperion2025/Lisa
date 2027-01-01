#!/usr/bin/env python3
"""pycpuvec.py - run the Musashi single-instruction vectors (made by
build/musashi_vectors, the ones make cputest checks the Pascal core with)
through the Python reference core, lisa_emu/core/cpu.py.

    python3 -I scripts/pycpuvec.py VECTORS.bin [MAX] [--show N]

Emu68k.run() starts from fixed registers, so each vector is entered
through a short preamble (MOVE.L/MOVEA.L immediates, MOVE USP, MOVE SR,
JMP) placed away from the vector's addresses; the state is read by the
trace callback before the instruction after the one under test. Memory is
the vectors' model: every byte not written holds mem_hash(addr). Compared:
D0-D7, A0-A6, the active A7, SR and PC, and every byte Musashi wrote.
Differences are grouped by opcode line and, where Musashi took an
exception (its PC is that vector's handler), by exception; the Python
core does not model address errors or the 68000's illegal-instruction
exception for 68020+ opcodes (docs/m1-cpu-coverage.md).

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
import struct
import sys
from collections import Counter
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from lisa_emu import Emu68k  # noqa: E402

# The layout of a record: the state before, the instruction, the state after,
# and up to 96 writes.
MAXW = 96
REC_IN = 4 * 19 + 12
REC_OUT = 4 * 19 + 4 + MAXW * 8 + 4
REC = REC_IN + REC_OUT

# What every byte of memory holds before it is written: a hash of its address,
# worked out for all 16 MB at once.
addr = np.arange(1 << 24, dtype=np.uint64)
HASH = \
    (((addr * np.uint64(0x9E3779B1)) & np.uint64(0xFFFFFFFF)) >> np.uint64(24)).astype(np.uint8).tobytes()
del addr


def _vec(n):
    """The address that exception vector n leads to in this memory."""
    b = HASH[4 * n:4 * n + 4]
    return int.from_bytes(b, "big") & 0xFFFFFF


# The names of the exceptions, and which vector belongs to a handler's
# address, so that an exception can be told from the PC.
EXC_NAME = {2: "buserr", 3: "adrerr", 4: "illegal", 5: "zerodiv", 6: "chk",
            7: "trapv", 8: "priv", 9: "trace", 10: "lineA", 11: "lineF"}
VECTOR_OF = {}
for _n in list(range(2, 12)) + list(range(32, 48)):
    VECTOR_OF.setdefault(_vec(_n), _n)
for _n in range(32, 48):
    EXC_NAME[_n] = "trap"


def preamble(d, a, usp, ssp, sr, pc):
    """The instructions that load all registers and jump to the test, and how
    many there are."""
    w = []
    for i in range(8):                       # MOVE.L #imm,Dn
        w += [0x203C | (i << 9), d[i] >> 16, d[i] & 0xFFFF]
    w += [0x207C, usp >> 16, usp & 0xFFFF, 0x4E60]   # MOVEA.L #usp,A0; MOVE A0,USP
    for i in range(7):                       # MOVEA.L #imm,An
        w += [0x207C | (i << 9), a[i] >> 16, a[i] & 0xFFFF]
    w += [0x2E7C, ssp >> 16, ssp & 0xFFFF]   # MOVEA.L #ssp,A7
    w += [0x46FC, sr]                        # MOVE #sr,SR
    w += [0x4EF9, pc >> 16, pc & 0xFFFF]     # JMP pc
    return b"".join(struct.pack(">H", x) for x in w), 8 + 2 + 7 + 1 + 1 + 1


def main():
    """Runs all vectors and counts what differs."""
    path = sys.argv[1]
    limit = int(sys.argv[2]) if len(sys.argv) > 2 and sys.argv[2].isdigit() else None
    show = None
    if "--show" in sys.argv:
        show = {int(x) for x in sys.argv[sys.argv.index("--show") + 1].split(",")}
    data = Path(path).read_bytes()
    n = len(data) // REC
    if limit:
        n = min(n, limit)
    mem = bytearray(HASH)
    emu = Emu68k(mem)
    # Notice every write, so that memory can be put right afterwards.
    written = set()
    orig_write = emu._write

    def rec_write(a, n_, v):
        """Writes like the original, and remembers the addresses."""
        for k in range(n_):
            written.add((a + k) & 0xFFFFFF)
        orig_write(a, n_, v)
    emu._write = rec_write

    ok = bad = skipped = 0
    fails = Counter()
    examples = {}
    for r in range(n):
        # Take the record apart.
        rec = data[r * REC:(r + 1) * REC]
        vin = struct.unpack_from("<19I", rec, 0)
        code = struct.unpack_from("<6H", rec, 76)
        out = struct.unpack_from("<20I", rec, REC_IN)
        nw = out[19]
        pairs = struct.unpack_from("<%dI" % (2 * MAXW), rec, REC_IN + 80)
        d, a = list(vin[0:8]), list(vin[8:15])
        usp, ssp, sr, pc = vin[15], vin[16], vin[17], vin[18]
        op = code[0]
        # The preamble goes 4 MB away from the instruction, so that the two do
        # not touch.
        pre_at = (pc + 0x400000) & 0xFFFFFE
        pre, npre = preamble(d, a, usp, ssp, sr, pc)
        if nw > MAXW:
            skipped += 1
            continue
        cbytes = b"".join(struct.pack(">H", c) for c in code)
        mem[pc:pc + 12] = cbytes
        mem[pre_at:pre_at + len(pre)] = pre
        written.clear()
        states = []

        def cb(p, o, cpu, states=states):
            """Notes the state before each instruction. The one after the
            preamble and the test is the result."""
            states.append((p & 0xFFFFFF, cpu.sr & 0xFFFF, list(cpu.d), list(cpu.a)))
        try:
            emu.run(pre_at, max_steps=npre + 2, trace_cb=cb, ssp=0x10000)
        except Exception as e:  # noqa: BLE001 - a crash is a failure to report
            states.append(("crash", repr(e)[:80]))
        got = states[npre + 1] if len(states) > npre + 1 else None
        # Compare in this order: registers, stack pointer, status register, PC
        # and memory. The first difference counts.
        exp_regs = list(out[0:15])
        exp_sr, exp_pc = out[17] & 0xFFFF, out[18] & 0xFFFFFF
        exp_a7 = out[16] if exp_sr & 0x2000 else out[15]
        why = None
        if got is None or got[0] == "crash":
            why = "no state" if got is None else "crash"
            if states and states[-1][0] == "crash":
                why = "crash"
        else:
            p, s, gd, ga = got
            if gd != exp_regs[0:8] or [x & 0xFFFFFFFF for x in ga[0:7]] != exp_regs[8:15]:
                why = "regs"
            elif (ga[7] & 0xFFFFFF) != (exp_a7 & 0xFFFFFF):
                why = "a7"
            elif s != exp_sr:
                why = "sr"
            elif p != exp_pc:
                why = "pc"
            else:
                for k in range(min(nw, MAXW)):
                    wa, wv = pairs[2 * k], pairs[2 * k + 1]
                    if mem[wa] != wv:
                        why = "write"
                        break
        # restore memory
        for wa in written:
            mem[wa] = HASH[wa]
        mem[pc:pc + 12] = HASH[pc:pc + 12]
        mem[pre_at:pre_at + len(pre)] = HASH[pre_at:pre_at + len(pre)]
        if why and show is not None and r in show:
            print(f"vector {r} op {op:04X} {why}: in d={[hex(x) for x in d]} a={[hex(x) for x in a]} usp={usp:x} ssp={ssp:x} sr={sr:04x} pc={pc:x} code={[hex(c) for c in code]}")
            print("   expected", [hex(x) for x in exp_regs], "a7", hex(exp_a7), "sr", hex(exp_sr), "pc", hex(exp_pc), "writes", [(hex(pairs[2*k]), pairs[2*k+1]) for k in range(min(nw, 8))])
            print("   got     ", got if got is None or got[0] == "crash" else ([hex(x) for x in got[2]] + [hex(x) for x in got[3]], hex(got[1]), hex(got[0])), states[-1] if states and states[-1][0] == "crash" else "")
        # Count it by the first digit of the opcode and the kind.
        if why:
            bad += 1
            exc = VECTOR_OF.get(exp_pc)
            if exc is not None:
                why = why + "/" + EXC_NAME.get(exc, "vec%d" % exc)
            key = (op >> 12, why)
            fails[key] += 1
            examples.setdefault(key, (r, op, why))
        else:
            ok += 1
    print(f"{n} vectors: {ok} match, {bad} differ, {skipped} skipped")
    for (line, why), c in sorted(fails.items()):
        r, op, _ = examples[(line, why)]
        print(f"  line {line:X} {why:<6} {c:6d}  e.g. vector {r} op {op:04X}")
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
