"""M1 assembler and disassembler cross-checks.

- Every KAT fixture (each program the M1 known-answer tests assemble with
  Asm68k for the 68000) round-trips: disassemble_68k turns its bytes back
  into text that reassembles to the same bytes.
- Musashi's disassembler, an independent decoder (build/musashi_dasm,
  from pascal/tests/musashi_dasm.c), reads each fixture instruction as the
  same instruction (mnemonic) and the same length.
- Every opcode word Musashi's 68040 decoder calls illegal is shown as a
  ``.word`` row, except encodings of 68020+ and 68851 instructions with
  operands this disassembler does not check; and every 68000 instruction
  Musashi's 68000 decoder knows is decoded.
- Fuzz: random opcode and extension words never make the disassembler
  raise, and its rows always cover the bytes exactly.
"""
import importlib
import io
import random
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "tests"))

from lisa_emu import Asm68k, disassemble_68k
from lisa_emu.tools import asm_m68k

DASM = ROOT / "build" / "musashi_dasm"
KAT_MODULES = sorted(p.stem for p in (ROOT / "tests").glob("test_m1_kat*.py")) + [
    "test_m1_exceptions", "test_m1_cpu", "test_m1_addq_an", "test_m1_addq_subq",
    "test_m1_a7_byte_predec_postinc", "test_m1_aline", "test_m2_cpu_fixes"]
# 68020+, 68040/60 and 68851 instructions whose operand forms are not
# checked: Musashi's 68040 decoder rejects some encodings of them.
FAMILY_EXTRAS = {"BFCHG", "BFCLR", "BFSET", "BFINS", "BFTST", "BFEXTU", "BFEXTS",
                 "BFFFO", "CALLM", "RTM", "CAS", "CAS2", "CMP2", "CHK2", "PSAVE",
                 "PRESTORE", "PTESTW", "PTESTR", "PLPAW", "PLPAR", "HALT", "PULSE",
                 "ILLEGAL"}
# The two disassemblers write the size of a branch in different ways, and use
# different names for the same condition.
_BRANCHES = {"bra", "bsr", "bhi", "bls", "bcc", "bcs", "bne", "beq", "bvc", "bvs",
             "bpl", "bmi", "bge", "blt", "bgt", "ble", "bhs", "blo"}
_ALIASES = {"blo": "bcs", "bhs": "bcc"}

# The collected programs. They are kept, because running all those tests takes
# a while.
_fixtures = None


def kat_fixtures():
    """(lines, start, bytes) of every program the KAT modules assemble."""
    global _fixtures
    if _fixtures is not None:
        return _fixtures
    progs = []
    # Put a function in place of the assembler that notes every program, then
    # run the tests.
    orig = asm_m68k.Asm68k.assemble

    def record(self, lines, origin=0, *a, **k):
        result = orig(self, lines, origin, *a, **k)
        if getattr(self, "model", "68000") == "68000" and not isinstance(lines, str):
            progs.append((list(lines), origin, bytes(result[0])))
        return result

    asm_m68k.Asm68k.assemble = record
    try:
        suite = unittest.TestSuite()
        for name in KAT_MODULES:
            suite.addTests(unittest.defaultTestLoader.loadTestsFromModule(importlib.import_module(name)))
        # The results of these tests do not matter here, so nothing is shown.
        unittest.TextTestRunner(stream=io.StringIO()).run(suite)
    finally:
        asm_m68k.Asm68k.assemble = orig
    _fixtures = progs
    return progs


def split(code, start):
    """Our disassembly of code, as (address, length, text) rows."""
    # Leave some space after the code, as the disassembler may look beyond it.
    mem = bytearray(max(0x20000, start + len(code) + 64))
    mem[start:start + len(code)] = code
    rows, done = [], 0
    for addr, raw, text in disassemble_68k(mem, start, len(code) // 2 + 1):
        if done >= len(code):
            break
        rows.append((addr, len(raw), text))
        done += len(raw)
    return rows


def musashi(requests, cpu="68000"):
    """Musashi's (length, text) for each (address, bytes) request."""
    # 22 bytes are as long as an instruction can get.
    inp = "".join("%x %s\n" % (a, (b + bytes(22))[:22].hex()) for a, b in requests)
    out = subprocess.run([str(DASM), cpu], input=inp, capture_output=True, text=True, check=True)
    res = []
    for line in out.stdout.splitlines():
        n, text = line.split("\t", 1)
        res.append((int(n), text))
    return res


def norm(mnemonic):
    """Makes the names of an instruction comparable: small letters, no size
    where it is written differently, and one name for each condition."""
    m = mnemonic.lower()
    base = m.split(".")[0]
    if base in _BRANCHES:
        m = base
    if base in ("mulu", "muls", "divu", "divs"):
        m = base
    return _ALIASES.get(m, m)


class TestKatFixtures(unittest.TestCase):
    def test_fixtures_collected(self):
        # Without fixtures the other tests would pass without testing
        # anything.
        self.assertGreater(len(kat_fixtures()), 100)

    def test_every_fixture_round_trips(self):
        for lines, start, code in kat_fixtures():
            rows = split(code, start)
            texts = [t for _, _, t in rows]
            # Assemble our own text again.
            again, _, _ = Asm68k().assemble(texts, start)
            self.assertEqual(bytes(again), code, "%s -> %s" % (lines, texts))

    @unittest.skipUnless(DASM.exists(), "build/musashi_dasm not built (make build/musashi_dasm)")
    def test_musashi_reads_every_fixture_the_same(self):
        # Ask Musashi about all instructions at once: starting it for each
        # would take long.
        requests, ours = [], []
        for lines, start, code in kat_fixtures():
            for addr, n, text in split(code, start):
                off = addr - start
                requests.append((addr, code[off:off + n]))
                ours.append((n, text, lines))
        theirs = musashi(requests)
        self.assertEqual(len(theirs), len(ours))
        checked = 0
        for (n1, t1, lines), (n2, t2) in zip(ours, theirs):
            # Our text says that it is no instruction, so there is nothing to
            # compare.
            if t1.startswith(".word") or t1 == "ILLEGAL":
                continue
            self.assertFalse(t2.startswith("dc.w"), "Musashi rejects %s (%s)" % (t1, lines))
            self.assertEqual(n1, n2, "length of %s: Musashi %s" % (t1, t2))
            self.assertEqual(norm(t1.split()[0]), norm(t2.split()[0]), "%s vs Musashi %s" % (t1, t2))
            checked += 1
        # Be sure that not everything was skipped.
        self.assertGreater(checked, 500)


@unittest.skipUnless(DASM.exists(), "build/musashi_dasm not built (make build/musashi_dasm)")
class TestOpcodeSpace(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # Every opcode with random extension words. A fixed start value makes
        # every run the same.
        rnd = random.Random(1)
        mem = bytearray(0x20000)
        cls.ours, cls.requests = {}, []
        for op in range(0x10000):
            ext = bytes(rnd.getrandbits(8) for _ in range(20))
            mem[0x1000:0x1002] = op.to_bytes(2, "big")
            mem[0x1002:0x1016] = ext
            cls.ours[op] = disassemble_68k(mem, 0x1000, 1)[0][2]
            cls.requests.append((0x1000, op.to_bytes(2, "big") + ext))

    def test_unknown_opcodes_fall_back_to_word(self):
        # What Musashi rejects must not look like an instruction here, except
        # in the families above.
        theirs = musashi(self.requests, "68040")
        wrong = [(op, self.ours[op]) for op, (_, t) in enumerate(theirs)
                 if t.startswith("dc.w") and not self.ours[op].startswith(".word")
                 and self.ours[op].split()[0].split(".")[0] not in FAMILY_EXTRAS]
        self.assertEqual(wrong[:20], [], "%d opcodes Musashi rejects are decoded" % len(wrong))

    def test_every_68000_instruction_is_decoded(self):
        # And what it knows on a 68000 must not be missing here.
        theirs = musashi(self.requests, "68000")
        missing = [(op, t) for op, (_, t) in enumerate(theirs)
                   if not t.startswith("dc.w") and self.ours[op].startswith(".word")
                   and (op & 0xF000) != 0xF000]   # Musashi decodes PMMU F-line ops even as a 68000
        self.assertEqual(missing, [])


class TestWholeOpcodeSpaceRoundTrip(unittest.TestCase):
    """Step 216/217 review: every opcode word, with fixed extension words,
    that the disassembler decodes and Asm68k('68000') accepts reassembles
    to the same bytes. The rest are .word rows or 68010+ forms the 68000
    model refuses; d16(PC) was the one 68000 mode the assembler lacked."""

    def test_every_68000_opcode_round_trips(self):
        asm = Asm68k("68000")
        ext = bytes.fromhex("00120034005600780000")
        mem = bytearray(0x2000)
        ok, wrong = 0, []
        for op in range(0x10000):
            mem[0x1000:0x1002] = op.to_bytes(2, "big")
            mem[0x1002:0x100C] = ext
            _, raw, text = disassemble_68k(mem, 0x1000, 1)[0]
            if text.startswith(".word"):  # not an instruction
                continue
            try:
                obj = bytes(asm.assemble([text], 0x1000)[0])
            except Exception as e:
                # Floating point and later processors are refused on purpose.
                if (op & 0xF000) == 0xF000 or "or later" in str(e):
                    continue
                wrong.append((hex(op), text, str(e)))
                continue
            if obj != bytes(raw):
                wrong.append((hex(op), text, bytes(raw).hex(), obj.hex()))
            else:
                ok += 1
        self.assertEqual(wrong[:20], [])
        self.assertGreater(ok, 45000)


class TestFuzz(unittest.TestCase):
    def test_random_words_never_crash(self):
        rnd = random.Random(7)
        for _ in range(3000):
            # An even address anywhere in the memory, with random bytes.
            start = rnd.randrange(0, 0x1FF00) & ~1
            mem = bytearray(rnd.getrandbits(8) for _ in range(0x100))
            big = bytearray(0x20000)
            big[start:start + 0x100] = mem[: 0x20000 - start]
            rows = disassemble_68k(big, start, 16)
            pc = start
            for addr, raw, text in rows:
                # Each row begins where the last ended.
                self.assertEqual(addr, pc)
                # A length is 2 to 22 bytes, and even.
                self.assertTrue(2 <= len(raw) <= 22 and len(raw) % 2 == 0, (text, raw.hex()))
                self.assertTrue(text)
                pc = (pc + len(raw)) & 0xFFFFFF

    def test_every_opcode_with_zero_and_ones_extensions(self):
        for fill in (0x00, 0xFF):
            mem = bytearray([fill]) * 0x40
            for op in range(0x10000):
                mem[0:2] = op.to_bytes(2, "big")
                rows = disassemble_68k(mem, 0, 1)
                self.assertEqual(rows[0][0], 0)
                self.assertTrue(2 <= len(rows[0][1]) <= 22)


if __name__ == "__main__":
    unittest.main()
