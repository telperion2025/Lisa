"""lisa_emu.tools.disasm — MC68000-family disassembler.

Extracted from the SOPHIE BASIC multi-architecture disassembler; only the
68000-family decoder and its tables are kept.  The coverage is practical
rather than exhaustive: heavily used families get a real decoder, others
fall back to ``.byte`` rows (2026-12-06).
"""
from __future__ import annotations

from .asm_m68k import (
    _B68,
    _BF68,
    _DB68,
    _M68K_CR,
    _M68K_FBCC,
    _M68K_FDBCC,
    _M68K_FP_FMT,
    _M68K_FP_IMM,
    _M68K_FP_NAME,
    _M68K_FP_OP,
    _M68K_FP_UNARY,
    _M68K_FSCC,
    _M68K_PMMU_CC,
    _TRAPCC,
)
from .asm_m68k import m68k_variant

# Effective-address classes (68000 PRM table 2-4), as sets of mode keys:
# 0-6 the register modes, 7-11 abs.W, abs.L, d16(PC), d8(PC,Xn), #imm.
def _ea_key(mode: int, reg: int) -> int:
    """One number for each addressing mode. -1 for the codes that do not
    exist."""
    return mode if mode < 7 else 7 + reg if reg <= 4 else -1


# The classes: everything; not an address register; memory; an address without
# counting; and the same for operands that can be changed, which leaves out
# PC-relative ones and immediate values.
_EA_ALL = frozenset(range(12))
_EA_DATA = _EA_ALL - {1}
_EA_MEM = _EA_ALL - {0, 1}
_EA_CTRL = frozenset({2, 5, 6, 7, 8, 9, 10})
_EA_ALT = frozenset({0, 1, 2, 3, 4, 5, 6, 7, 8})
_EA_DATA_ALT = _EA_ALT - {1}
_EA_MEM_ALT = _EA_ALT - {0, 1}
_EA_CTRL_ALT = frozenset({2, 5, 6, 7, 8})


def _ea_ok(op: int) -> bool:
    """False when the opcode's effective address is one no 68000-family
    CPU accepts (for example MOVEA.B, LEA (An)+ or ADDQ.B to An), so the
    word is shown as data. Only the common instruction classes are
    checked; anything else passes."""
    src = _ea_key((op >> 3) & 7, op & 7)
    size = (op >> 6) & 3
    line = op >> 12

    def ok(allowed: frozenset, byte_an: bool = True) -> bool:
        """Whether the source is in the class. A byte from an address register
        does not exist."""
        if src not in allowed:
            return False
        return not (src == 1 and not byte_an)

    # MOVE has two operands to check.
    if line in (1, 2, 3):                             # MOVE / MOVEA
        dst = _ea_key((op >> 6) & 7, (op >> 9) & 7)
        if line == 1:
            return ok(_EA_DATA) and dst in _EA_DATA_ALT
        return ok(_EA_ALL) and (dst in _EA_DATA_ALT or dst == 1)
    # The immediate instructions and those on single bits.
    if line == 0:
        if (op & 0xF138) == 0x0108:                   # MOVEP
            return True
        if (op & 0xF100) == 0x0100 or (op & 0xFF00) == 0x0800:
            kind = (op >> 6) & 3                      # BTST BCHG BCLR BSET
            if kind == 0:
                if (op & 0x0100) == 0:                # static BTST: no #imm
                    return ok(_EA_DATA - {11})
                return ok(_EA_DATA)
            return ok(_EA_DATA_ALT)
        if (op & 0xFF00) in (0x0000, 0x0200, 0x0400, 0x0600, 0x0A00, 0x0C00) and size != 3:
            if (op & 0xFF00) in (0x0000, 0x0200, 0x0A00) and (op & 0x3F) == 0x3C:
                return size in (0, 1)                 # to CCR / SR
            if (op & 0xFF00) == 0x0C00:               # CMPI (PC modes on 68020)
                return ok(_EA_DATA - {11})
            return ok(_EA_DATA_ALT)
        return True
    # The mixed instructions that start with 4.
    if line == 4:
        if (op & 0xF1C0) == 0x41C0:                   # LEA
            return ok(_EA_CTRL)
        if (op & 0xF1C0) in (0x4180, 0x4100):         # CHK.W / CHK.L
            return ok(_EA_DATA)
        if (op & 0xFF80) == 0x4C00:                   # MULx.L / DIVx.L (68020)
            return ok(_EA_DATA)
        if (op & 0xFF00) in (0x4000, 0x4200, 0x4400, 0x4600) and size != 3:
            return ok(_EA_DATA_ALT)                   # NEGX CLR NEG NOT
        if (op & 0xFF00) == 0x4A00 and size != 3:     # TST (68020: all)
            return ok(_EA_ALL, byte_an=size != 0)
        if (op & 0xFFC0) in (0x40C0, 0x42C0):         # MOVE from SR / CCR
            return ok(_EA_DATA_ALT)
        if (op & 0xFFC0) in (0x44C0, 0x46C0):         # MOVE to CCR / SR
            return ok(_EA_DATA)
        if (op & 0xFFC0) == 0x4800 and (op & 0x38) != 0x08:
            return ok(_EA_DATA_ALT)                   # NBCD (not LINK.L)
        if (op & 0xFFC0) == 0x4840 and (op & 0x38) not in (0x00, 0x08):
            return ok(_EA_CTRL)                       # PEA (not SWAP, BKPT)
        if (op & 0xFFC0) == 0x4AC0 and op not in (0x4AFC, 0x4AC8, 0x4ACC):
            return ok(_EA_DATA_ALT)                   # TAS
        if (op & 0xFF80) == 0x4880 and (op & 0x38) != 0:
            return ok(_EA_CTRL_ALT | {4})             # MOVEM to memory
        if (op & 0xFF80) == 0x4C80:
            return ok(_EA_CTRL | {3})                 # MOVEM to registers
        if (op & 0xFF80) == 0x4E80:                   # JSR / JMP
            return ok(_EA_CTRL)
        return True
    # ADDQ, Scc and DBcc.
    if line == 5:
        if size == 3:
            if (op & 0x38) in (0x08,):                # DBcc
                return True
            if (op & 0x3F) in (0x3A, 0x3B, 0x3C):     # TRAPcc (68020)
                return True
            return ok(_EA_DATA_ALT)                   # Scc
        return ok(_EA_ALT, byte_an=size != 0)         # ADDQ / SUBQ
    if line in (8, 0xC):                              # OR DIV SBCD / AND MUL ABCD EXG
        opmode = (op >> 6) & 7
        if opmode in (3, 7):
            return ok(_EA_DATA)
        if opmode < 3:
            return ok(_EA_DATA)
        if (op & 0x30) == 0:                          # SBCD ABCD EXG PACK UNPK
            mode = (op >> 3) & 7
            return not (line == 0xC and opmode == 6 and mode == 0)
        return ok(_EA_MEM_ALT)
    if line in (9, 0xB, 0xD):                         # SUB CMP EOR ADD
        opmode = (op >> 6) & 7
        if opmode in (3, 7):
            return ok(_EA_ALL)                        # SUBA CMPA ADDA
        if opmode < 3:
            return ok(_EA_ALL, byte_an=opmode != 0)
        if line == 0xB:
            if (op & 0x38) == 0x08:                   # CMPM
                return True
            return ok(_EA_DATA_ALT)                   # EOR
        if (op & 0x30) == 0:                          # SUBX ADDX
            return True
        return ok(_EA_MEM_ALT)
    if line == 0xE and (op & 0x08C0) == 0x00C0:       # memory shifts
        return ok(_EA_MEM_ALT)
    return True


def _dis68k(mem: bytearray, start: int, count: int,
            copro: str = "fpu") -> list[tuple[int, bytes, str]]:
    """Disassembles count bytes from start. Returns a list with the address,
    the bytes and the text of each instruction. copro says whose instructions
    the F-line holds."""
    out = []
    pc = start & 0xFFFFFF
    # The assembler's tables, turned round: from the code to the name.
    bnames = {v: k for k, v in _B68.items()}
    ccnames = ["T", "F", "HI", "LS", "CC", "CS", "NE", "EQ",
               "VC", "VS", "PL", "MI", "GE", "LT", "GT", "LE"]
    sizename = {0: "B", 1: "W", 2: "L"}
    pmmu_cc = {v: k for k, v in _M68K_PMMU_CC.items()}

    mem_len = len(mem)

    def get(addr: int) -> int:
        """One byte."""
        addr &= 0xFFFFFF
        return mem[addr] if addr < mem_len else 0   # past the buffer: zeros

    def word(addr: int) -> int:
        """A word, high byte first."""
        return (get(addr) << 8) | get(addr + 1)

    def long(addr: int) -> int:
        """A long."""
        return (word(addr) << 16) | word(addr + 2)

    def full_ea(base_name: str, at: int) -> tuple[str, int]:
        """The text of the 68020's long form of an indexed operand, with its
        optional displacements and the fetch from memory. Also returns the
        address after it."""
        ext = word(at)
        p = at + 2
        # These two bits leave out the base register and the index.
        bs = bool(ext & 0x0080)
        is_sup = bool(ext & 0x0040)
        # The base displacement, with its sign.
        bd_code = (ext >> 4) & 3
        bd = 0
        if bd_code == 2:
            bd = word(p)
            bd = bd - 0x10000 if bd & 0x8000 else bd
            p += 2
        elif bd_code == 3:
            bd = long(p)
            bd = bd - 0x100000000 if bd & 0x80000000 else bd
            p += 4
        # The outer displacement.
        od_code = ext & 3
        od = 0
        od_suffix = ""
        if od_code == 2:
            od = word(p)
            od = od - 0x10000 if od & 0x8000 else od
            od_suffix = ".W"
            p += 2
        elif od_code == 3:
            od = long(p)
            od = od - 0x100000000 if od & 0x80000000 else od
            od_suffix = ".L"
            p += 4
        # The index register with its size and factor.
        index = ""
        if not is_sup:
            ireg = (ext >> 12) & 7
            index = ("A" if ext & 0x8000 else "D") + str(ireg)
            index += ".L" if ext & 0x0800 else ".W"
            scale = (1, 2, 4, 8)[(ext >> 9) & 3]
            if scale != 1:
                index += "*%d" % scale
        base = "" if bs else base_name
        bdtext = "" if bd_code == 1 else str(bd)
        # Without a fetch from memory it is just a sum.
        i_is = ext & 7
        if i_is == 0:
            parts = [x for x in (bdtext, base, index) if x]
            return "(" + ",".join(parts) + ")", p
        # Index after the fetch, and then index before it.
        if i_is & 4:
            inner = [x for x in (bdtext, base) if x]
            tail = [x for x in (index,
                                (str(od) + od_suffix) if od_code != 1 else "")
                    if x]
            text = "([" + ",".join(inner) + "]"
            if tail:
                text += "," + ",".join(tail)
            return text + ")", p
        inner = [x for x in (bdtext, base, index) if x]
        text = "([" + ",".join(inner) + "]"
        if od_code != 1:
            text += "," + str(od) + od_suffix
        return text + ")", p

    def ea(mode: int, reg: int, at: int, size: int) -> tuple[str, int]:
        """The text of any operand, and the address after its extension words.
        size is needed for the length of an immediate value."""
        if mode == 0:
            return "D%d" % reg, at
        if mode == 1:
            return "A%d" % reg, at
        if mode == 2:
            return "(A%d)" % reg, at
        if mode == 3:
            return "(A%d)+" % reg, at
        if mode == 4:
            return "-(A%d)" % reg, at
        if mode == 5:
            d = word(at)
            d = d - 0x10000 if d & 0x8000 else d
            return "%d(A%d)" % (d, reg), at + 2
        # With an index. Bit 8 of the extension word marks the long form.
        if mode == 6:
            ext = word(at)
            if ext & 0x0100:
                return full_ea("A%d" % reg, at)
            d = ext & 0xFF
            d = d - 0x100 if d & 0x80 else d
            idx = (ext >> 12) & 7
            name = ("A" if ext & 0x8000 else "D") + str(idx)
            sz = "L" if ext & 0x0800 else "W"
            return "(%d,A%d,%s.%s)" % (d, reg, name, sz), at + 2
        # The modes without a register.
        if mode == 7:
            if reg == 0:
                v = word(at)
                return "($%04X).W" % v, at + 2
            if reg == 1:
                return "($%08X).L" % long(at), at + 4
            if reg == 2:
                d = word(at)
                d = d - 0x10000 if d & 0x8000 else d
                return "(%d,PC)" % d, at + 2
            if reg == 3:
                ext = word(at)
                if ext & 0x0100:
                    return full_ea("PC", at)
                d = ext & 0xFF
                d = d - 0x100 if d & 0x80 else d
                idx = (ext >> 12) & 7
                name = ("A" if ext & 0x8000 else "D") + str(idx)
                sz = "L" if ext & 0x0800 else "W"
                return "(%d,PC,%s.%s)" % (d, name, sz), at + 2
            # An immediate value: a byte sits in the low half of a word.
            if reg == 4:
                if size == 0:
                    return "#$%02X" % (word(at) & 0xFF), at + 2
                if size == 1:
                    return "#$%04X" % word(at), at + 2
                return "#$%08X" % long(at), at + 4
        return "?", at

    def masktext(mask: int, reverse: bool = False) -> str:
        """The register list of MOVEM. For -(An) the bits are the other way
        round."""
        parts = []
        for reg in range(16):
            bit = 15 - reg if reverse else reg
            if mask & (1 << bit):
                parts.append("D%d" % reg if reg < 8 else "A%d" % (reg - 8))
        return "/".join(parts)

    # One instruction in each round. p moves on over the extension words, and
    # at the end it is the address of the next one. The order of the tests
    # matters, because some opcodes are special cases of others.
    for _ in range(count):
        op = word(pc)
        p = (pc + 2) & 0xFFFFFF
        text = None
        # Two instructions of later or embedded processors.
        if op in (0x4AC8, 0x4ACC):
            text = "HALT" if op == 0x4AC8 else "PULSE"
        # First everything that starts with F: MMU, caches and FPU.
        elif (op & 0xFFC0) in (0xF100, 0xF140):
            ea_text, p = ea((op >> 3) & 7, op & 7, p, 2)
            text = "%s %s" % (
                "PSAVE" if (op & 0xFFC0) == 0xF100 else "PRESTORE",
                ea_text)
        elif op == 0xF800:
            p += 2
            value = word(p)
            p += 2
            text = "LPSTOP #$%04X" % value
        elif (op & 0xFFF8) in (0xF5C8, 0xF588):
            text = "%s (A%d)" % (
                "PLPAR" if (op & 0xFFF8) == 0xF5C8 else "PLPAW", op & 7)
        # The caches of the 68040.
        elif (op & 0xFF00) == 0xF400:
            cache = (op >> 6) & 3
            scope = (op >> 3) & 3
            reg = op & 7
            mn = "CPUSH" if op & 0x20 else "CINV"
            suffix = {1: "L", 2: "P", 3: "A"}.get(scope, "?")
            if scope == 3:
                text = "%s%s #%d" % (mn, suffix, cache)
            else:
                text = "%s%s #%d,(A%d)" % (mn, suffix, cache, reg)
        # The 68040's PFLUSH in its four forms.
        elif (op & 0xFFF8) in (0xF500, 0xF508, 0xF510, 0xF518):
            kind = op & 0xFFF8
            if kind == 0xF500:
                text = "PFLUSHN (A%d)" % (op & 7)
            elif kind == 0xF508:
                text = "PFLUSH (A%d)" % (op & 7)
            elif kind == 0xF510:
                text = "PFLUSHAN"
            else:
                text = "PFLUSHA"
        # The 68040's PTEST.
        elif (op & 0xFFF8) in (0xF548, 0xF568):
            text = "%s (A%d)" % (
                "PTESTW" if (op & 0xFFF8) == 0xF548 else "PTESTR",
                op & 7)
        # The MMU instructions of the 68030 and the 68851 share one opcode,
        # and the second word tells them apart.
        elif (op & 0xFF00) == 0xF000 and \
                    (op & 0xFFC0) not in (0xF040, 0xF080, 0xF0C0) and (
                        op == 0xF000 or ((op >> 3) & 7) in (2, 5, 6) or
                        (((op >> 3) & 7) == 7 and (op & 7) < 2)):
            cmd = word(p)
            p += 2
            if cmd == 0xA000:
                ea_text, p = ea((op >> 3) & 7, op & 7, p, 2)
                text = "PFLUSHR %s" % ea_text
            # PVALID.
            elif (cmd & 0xFFC0) == 0x2800 or \
                    (cmd & 0xFFF8) == 0x2C00:
                if (cmd & 0xFFC0) == 0x2800:
                    source = "VAL"
                else:
                    source = "A%d" % (cmd & 7)
                ea_text, p = ea((op >> 3) & 7, op & 7, p, 2)
                text = "PVALID %s,%s" % (source, ea_text)
            # PFLUSHS, with the function code in one of its four ways of
            # writing.
            elif (cmd & 0xFC00) in (0x3400, 0x3C00):
                fc = cmd & 0x1F
                mask = (cmd >> 5) & 7
                if fc & 0x10:
                    fc_text = "#%d" % (fc & 7)
                elif (fc & 0x18) == 0x08:
                    fc_text = "D%d" % (fc & 7)
                elif fc == 0:
                    fc_text = "SFC"
                elif fc == 1:
                    fc_text = "DFC"
                else:
                    fc_text = "#$%X" % fc
                if cmd & 0x0800:
                    ea_text, p = ea((op >> 3) & 7, op & 7, p, 2)
                    text = "PFLUSHS %s,#%d,%s" % (fc_text, mask, ea_text)
                else:
                    text = "PFLUSHS %s,#%d" % (fc_text, mask)
            # PLOAD and PFLUSH.
            elif (cmd & 0xE000) == 0x2000:
                def fc_text_of(value: int) -> str:
                    """The function code as text."""
                    if value & 0x10:
                        return "#%d" % (value & 7)
                    if (value & 0x18) == 0x08:
                        return "D%d" % (value & 7)
                    if value == 0:
                        return "SFC"
                    if value == 1:
                        return "DFC"
                    return "#$%X" % value

                mode = (cmd >> 10) & 7
                fc = cmd & 0x1F
                if mode == 0:
                    rw = (cmd >> 9) & 1
                    ea_text, p = ea((op >> 3) & 7, op & 7, p, 2)
                    text = "%s %s,%s" % (
                        "PLOADR" if rw else "PLOADW",
                        fc_text_of(fc), ea_text)
                elif mode in (4, 6):
                    mask = (cmd >> 5) & 7
                    if mode == 4:
                        text = "PFLUSH %s,#%d" % (
                            fc_text_of(fc), mask)
                    else:
                        ea_text, p = ea((op >> 3) & 7, op & 7, p, 2)
                        text = "PFLUSH %s,#%d,%s" % (
                            fc_text_of(fc), mask, ea_text)
                elif mode == 1:
                    text = "PFLUSHA"
            # PTEST with a level, which can put the address of the entry in a
            # register.
            elif (cmd & 0xC000) == 0x8000:
                level = (cmd >> 10) & 7
                rw = (cmd >> 9) & 1
                have_areg = bool(cmd & 0x100)
                areg = (cmd >> 5) & 7
                fc = cmd & 0x1F
                if fc & 0x10:
                    fc_text = "#%d" % (fc & 7)
                elif (fc & 0x18) == 0x08:
                    fc_text = "D%d" % (fc & 7)
                elif fc == 0:
                    fc_text = "SFC"
                elif fc == 1:
                    fc_text = "DFC"
                else:
                    fc_text = "#$%X" % fc
                ea_text, p = ea((op >> 3) & 7, op & 7, p, 2)
                text = "%s %s,%s,#%d%s" % (
                    "PTESTR" if rw else "PTESTW", fc_text,
                    ea_text, level,
                    ",A%d" % areg if have_areg else "")
            # Otherwise it is PMOVE.
            else:
                preg = (cmd >> 10) & 0x1F
                rw = (cmd >> 9) & 1
                fd = (cmd >> 8) & 1
                mmu_names = {0x10: "TC", 0x12: "SRP", 0x13: "CRP",
                             0x02: "TT0", 0x03: "TT1", 0x18: "MMUSR"}
                name = mmu_names.get(preg)
                if name is not None:
                    size = {"TC": 2, "SRP": 2, "CRP": 2, "TT0": 2,
                            "TT1": 2, "MMUSR": 1}.get(name, 2)
                    ea_text, p = ea((op >> 3) & 7, op & 7, p, size)
                    mn = "PMOVEFD" if fd else "PMOVE"
                    if rw:
                        text = "%s %s,%s" % (mn, name, ea_text)
                    else:
                        text = "%s %s,%s" % (mn, ea_text, name)
        # MOVE16, with two registers or with an address.
        if (op & 0xFFF8) == 0xF620:
            ay = (word(p) >> 12) & 7
            p += 2
            text = "MOVE16 (A%d)+,(A%d)+" % (op & 7, ay)
        elif (op & 0xFFF8) in (0xF600, 0xF608, 0xF610, 0xF618):
            kind = op & 0xFFF8
            ax = op & 7
            addr = long(p)
            p += 4
            if kind == 0xF600:
                text = "MOVE16 (A%d)+,($%08X).L" % (ax, addr)
            elif kind == 0xF608:
                text = "MOVE16 ($%08X).L,(A%d)+" % (addr, ax)
            elif kind == 0xF610:
                text = "MOVE16 (A%d),($%08X).L" % (ax, addr)
            else:
                text = "MOVE16 ($%08X).L,(A%d)" % (addr, ax)
        # The branches, loops, traps and sets of the 68851, whose codes would
        # belong to the FPU otherwise.
        if copro == "68851" and (op & 0xFFC0) in (0xF080, 0xF0C0):
            cond = op & 0xF
            d = long(p) if op & 0x40 else word(p)
            p += 4 if op & 0x40 else 2
            if d & (0x80000000 if op & 0x40 else 0x8000):
                d -= (0x100000000 if op & 0x40 else 0x10000)
            suffix = ".L" if op & 0x40 else ""
            text = "PB%s%s $%04X" % (
                pmmu_cc.get(cond, "??"), suffix,
                (pc + 2 + d) & 0xFFFFFF)
        elif copro == "68851" and (op & 0xFFF8) == 0xF048:
            dn = op & 7
            cond = word(p) & 0xF
            p += 2
            d = word(p)
            p += 2
            text = "PDB%s D%d,$%04X" % (
                pmmu_cc.get(cond, "??"), dn, (pc + 2 + d) & 0xFFFFFF)
        # The trap can carry a word or a long that means nothing to the
        # processor.
        elif copro == "68851" and op in (0xF07A, 0xF07B, 0xF07C):
            cond = word(p) & 0xF
            p += 2
            suffix = ""
            if op == 0xF07A:
                value = word(p)
                p += 2
                suffix = ".W #$%04X" % value
            elif op == 0xF07B:
                value = long(p)
                p += 4
                suffix = ".L #$%08X" % value
            text = "PTRAP%s%s" % (pmmu_cc.get(cond, "??"), suffix)
        elif copro == "68851" and (op & 0xFFC0) == 0xF040:
            cond = word(p) & 0xF
            p += 2
            dst, p = ea((op >> 3) & 7, op & 7, p, 0)
            text = "PS%s %s" % (pmmu_cc.get(cond, "??"), dst)
        # The FPU's loop.
        elif (op & 0xFFF8) == 0xF048:
            cc = word(p) & 0x1F
            p += 2
            d = word(p)
            d = d - 0x10000 if d & 0x8000 else d
            p += 2
            mn = {v: k for k, v in _M68K_FDBCC.items()}.get(cc, "FDB??")
            text = "%s D%d,$%04X" % (mn, op & 7, (pc + 4 + d) & 0xFFFFFF)
        # The FPU's set.
        elif (op & 0xFFC0) == 0xF040:
            cc = word(p) & 0x1F
            p += 2
            dst, p = ea((op >> 3) & 7, op & 7, p, 0)
            mn = {v: k for k, v in _M68K_FSCC.items()}.get(cc, "FS??")
            text = "%s %s" % (mn, dst)
        # The FPU's branch, with a word or a long.
        elif (op & 0xFFC0) in (0xF080, 0xF0C0):
            cc = op & 0x1F
            mn = {v: k for k, v in _M68K_FBCC.items()}.get(cc, "FB??")
            if op & 0x40:
                d = long(p)
                d = d - 0x100000000 if d & 0x80000000 else d
                p += 4
                text = "%s.L $%08X" % (mn, (pc + 2 + d) & 0xFFFFFFFFFF)
            else:
                d = word(p)
                d = d - 0x10000 if d & 0x8000 else d
                p += 2
                text = "%s $%04X" % (mn, (pc + 2 + d) & 0xFFFFFF)
        # All other FPU instructions. The upper three bits of the second word
        # say which class it is: 0 between registers, 2 from memory, 3 to
        # memory, 4 and 5 the control registers, 6 and 7 a register list.
        elif (op & 0xFFC0) == 0xF200:
            cmd = word(p)
            p = (p + 2) & 0xFFFFFF
            opclass = (cmd >> 13) & 7
            rx = (cmd >> 10) & 7
            ry = (cmd >> 7) & 7
            ext = cmd & 0x7F
            invfmt = {v: k for k, v in _M68K_FP_FMT.items()}
            suffix = invfmt.get(rx, "X")
            # FMOVEM of the data registers, whose list can be fixed or in a
            # data register.
            if opclass in (6, 7):
                store = opclass == 7
                mode_bits = (cmd >> 11) & 3
                dynamic = bool(mode_bits & 1)
                pre = not (mode_bits & 2)
                if dynamic:
                    listtext = "D%d" % ((cmd >> 4) & 7)
                else:
                    mask = cmd & 0xFF
                    parts = []
                    for n in range(8):
                        bit = (1 << n) if pre else (1 << (7 - n))
                        if mask & bit:
                            parts.append("FP%d" % n)
                    listtext = "/".join(parts) if parts else "#0"
                target, p = ea((op >> 3) & 7, op & 7, p, 2)
                if store:
                    text = "FMOVEM.X %s,%s" % (listtext, target)
                else:
                    text = "FMOVEM.X %s,%s" % (target, listtext)
            # FMOVEM of the control registers.
            elif opclass in (4, 5):
                store = opclass == 5
                list_bits = (cmd >> 10) & 7
                names = [(4, "FPCR"), (2, "FPSR"), (1, "FPIAR")]
                parts = [nm for bit, nm in reversed(names)
                         if list_bits & bit]
                listtext = "/".join(parts) if parts else "#0"
                target, p = ea((op >> 3) & 7, op & 7, p, 2)
                opname = "FMOVE" if len(parts) == 1 else "FMOVEM"
                if store:
                    text = "%s.L %s,%s" % (opname, listtext, target)
                else:
                    text = "%s.L %s,%s" % (opname, target, listtext)
            # A constant from the FPU's ROM.
            elif (cmd & 0xFC00) == 0x5C00:
                text = "FMOVECR #$%02X,FP%d" % (ext, ry)
            # FSINCOS has two registers for its results.
            elif opclass in (0, 2) and (cmd & 0x78) == 0x30:
                cosine = ry
                sine = ext & 7
                if opclass == 0:
                    src = "FP%d" % (op & 7)
                    suffix_txt = ""
                else:
                    fmt_name = suffix
                    # The operand is a value inside the instruction, as long
                    # as the format says.
                    if (op & 0x3F) == 0x3C:
                        isize = _M68K_FP_IMM.get(fmt_name, 4)
                        raw = 0
                        for i in range(isize):
                            raw = (raw << 8) | get(p + i)
                        p = (p + isize) & 0xFFFFFF
                        src = "#$%0*X" % (isize * 2, raw)
                    else:
                        size = 0 if fmt_name == "B" else (
                            1 if fmt_name == "W" else 2)
                        src, p = ea((op >> 3) & 7, op & 7, p, size)
                    suffix_txt = "." + fmt_name
                text = "FSINCOS%s %s,FP%d:FP%d" % (
                    suffix_txt, src, cosine, sine)
            # Arithmetic and moves.
            else:
                fmn = "FMOVE" if opclass == 3 else _M68K_FP_NAME.get(ext)
                if fmn is None:
                    text = ".word $%04X" % op
                elif opclass == 0:
                    if ext in {_M68K_FP_OP[x] for x in _M68K_FP_UNARY}:
                        text = "%s FP%d" % (fmn, ry)
                    else:
                        text = "%s FP%d,FP%d" % (fmn, rx, ry)
                # With an operand from memory or in the instruction.
                elif opclass == 2:
                    fmt_name = suffix
                    if (op & 0x3F) == 0x3C:
                        isize = _M68K_FP_IMM.get(fmt_name, 4)
                        raw = 0
                        for i in range(isize):
                            raw = (raw << 8) | get(p + i)
                        p = (p + isize) & 0xFFFFFF
                        if fmt_name == "B":
                            immtext = "#$%04X" % (raw & 0xFFFF)
                        elif fmt_name == "W":
                            immtext = "#$%04X" % (raw & 0xFFFF)
                        elif fmt_name == "L":
                            immtext = "#$%08X" % (raw & 0xFFFFFFFF)
                        elif fmt_name == "S":
                            immtext = "#$%08X" % (raw & 0xFFFFFFFF)
                        elif fmt_name in ("X", "P"):
                            immtext = "#$%024X" % raw
                        else:
                            immtext = "#$%016X" % raw
                        text = "%s.%s %s,FP%d" % (fmn, suffix, immtext, ry)
                    else:
                        size = 0 if fmt_name == "B" else (
                            1 if fmt_name == "W" else 2)
                        src, p = ea((op >> 3) & 7, op & 7, p, size)
                        text = "%s.%s %s,FP%d" % (fmn, suffix, src, ry)
                # To memory. Packed decimal has the number of digits in the
                # braces.
                elif opclass == 3:
                    fmt_name = suffix
                    size = 0 if fmt_name == "B" else (
                        1 if fmt_name == "W" else 2)
                    dst, p = ea((op >> 3) & 7, op & 7, p, size)
                    extra = ""
                    if fmt_name == "P" and ext:
                        k = ext - 0x80 if ext & 0x40 else ext
                        extra = "{#%d}" % k
                    text = "FMOVE.%s FP%d,%s%s" % (
                        suffix, ry, dst, extra)
                else:
                    text = ".word $%04X" % op
        # Now the processor's own instructions, first those with a fixed code.
        elif op == 0x4E71:
            text = "NOP"
        elif op == 0x4E75:
            text = "RTS"
        elif op == 0x4E77:
            text = "RTR"
        elif op == 0x4E73:
            text = "RTE"
        elif op == 0x4E70:
            text = "RESET"
        elif op == 0x4E76:
            text = "TRAPV"
        elif op == 0x4AFC:
            text = "ILLEGAL"
        # TRAPcc of the 68020.
        elif (op & 0xF0FF) in (0x50FA, 0x50FB, 0x50FC):
            kind = op & 0xFF
            cc = (op >> 8) & 0xF
            name = {v: k for k, v in _TRAPCC.items()}[cc]
            if kind == 0xFA:
                text = "%s.W #$%04X" % (name, word(p))
                p += 2
            elif kind == 0xFB:
                text = "%s.L #$%08X" % (name, long(p))
                p += 4
            else:
                text = name
        # CHK2 and CMP2, which only the second word tells apart.
        elif (op & 0xFFC0) in (0x00C0, 0x02C0, 0x04C0):
            size = 2 if op & 0x0400 else (1 if op & 0x0200 else 0)
            src, p = ea((op >> 3) & 7, op & 7, p, size)
            ext_chk = word(p)
            p += 2
            regcode = (ext_chk >> 12) & 0xF
            rname = "D%d" % regcode if regcode < 8 else "A%d" % (regcode - 8)
            name = "CHK2" if ext_chk & 0x0800 else "CMP2"
            text = "%s.%s %s,%s" % (name, sizename[size], src, rname)
        # The long multiplications and divisions.
        elif (op & 0xFFC0) in (0x4C00, 0x4C40):
            is_div = bool(op & 0x0040)
            src, p = ea((op >> 3) & 7, op & 7, p, 2)
            ext_md = word(p)
            p += 2
            dl = (ext_md >> 12) & 7
            dh = ext_md & 7
            signed = bool(ext_md & 0x0800)
            wide = bool(ext_md & 0x0400)
            name = ("DIV" if is_div else "MUL") + ("S" if signed else "U") + ".L"
            if is_div and not wide and dh != dl:
                name = "DIVSL.L" if signed else "DIVUL.L"
                dest = "D%d:D%d" % (dh, dl)
            elif wide:
                dest = "D%d:D%d" % (dh, dl)
            else:
                dest = "D%d" % dl
            text = "%s %s,%s" % (name, src, dest)
        # MOVEC, to or from a control register.
        elif op in (0x4E7A, 0x4E7B):
            ext_mc = word(p)
            p += 2
            regcode = (ext_mc >> 12) & 0xF
            crcode = ext_mc & 0xFFF
            rname = "D%d" % regcode if regcode < 8 else "A%d" % (regcode - 8)
            crname = {v: k for k, v in _M68K_CR.items()}.get(crcode, "$%03X" % crcode)
            if op == 0x4E7A:
                text = "MOVEC %s,%s" % (crname, rname)
            else:
                text = "MOVEC %s,%s" % (rname, crname)
        # CAS2 has two second words, one for each place in memory.
        elif op in (0x0CFC, 0x0EFC):
            size = 1 if op == 0x0CFC else 2
            ext1 = word(p)
            ext2 = word(p + 2)
            p += 4
            rn1, du1, dc1 = (ext1 >> 12) & 0xF, (ext1 >> 6) & 7, ext1 & 7
            rn2, du2, dc2 = (ext2 >> 12) & 0xF, (ext2 >> 6) & 7, ext2 & 7

            def rnname(code: int) -> str:
                """The name of a register from its four bits."""
                return "D%d" % code if code < 8 else "A%d" % (code - 8)

            text = "CAS2.%s D%d:D%d,D%d:D%d,(%s):(%s)" % (
                sizename[size], dc1, dc2, du1, du2,
                rnname(rn1), rnname(rn2))
        # CAS.
        elif (op & 0xFFC0) in (0x0AC0, 0x0CC0, 0x0EC0):
            size = 0 if (op & 0x0E00) == 0x0A00 else (
                1 if (op & 0x0E00) == 0x0C00 else 2)
            src, p = ea((op >> 3) & 7, op & 7, p, size)
            ext_cas = word(p)
            p += 2
            du = (ext_cas >> 6) & 7
            dc = ext_cas & 7
            text = "CAS.%s D%d,D%d,%s" % (sizename[size], dc, du, src)
        # MOVES (68010+) removed: mask incorrectly matched 68000 MOVE.B (0x1600).
        # CALLM and RTM of the 68020.
        elif (op & 0xFFC0) == 0x06C0:
            low = op & 0x003F
            if low <= 0x0F:
                reg = op & 7
                text = "RTM %s" % (("A%d" % reg) if low & 8 else ("D%d" % reg))
            else:
                src, p = ea((op >> 3) & 7, op & 7, p, 2)
                count = word(p)
                p += 2
                text = "CALLM #%d,%s" % (count & 0xFF, src)
        # ADDX and SUBX.
        elif (op & 0xF130) in (0xD100, 0x9100) and ((op >> 6) & 3) != 3:
            size = (op >> 6) & 3
            addx = (op & 0xF000) == 0xD000
            rx = (op >> 9) & 7
            ry = op & 7
            name = "ADDX" if addx else "SUBX"
            if op & 0x0008:
                text = "%s.%s -(A%d),-(A%d)" % (
                    name, sizename[size], ry, rx)
            else:
                text = "%s.%s D%d,D%d" % (name, sizename[size], ry, rx)
        # LINK with a long.
        elif (op & 0xFFF8) == 0x4808:
            disp = long(p)
            disp = disp - 0x100000000 if disp & 0x80000000 else disp
            p += 4
            text = "LINK.L A%d,#%d" % (op & 7, disp)
        # PACK and UNPK.
        elif (op & 0xF1F8) in (0x8140, 0x8148, 0x8180, 0x8188):
            dy = (op >> 9) & 7
            dx = op & 7
            adj = word(p)
            p += 2
            u = "UNPK" if (op & 0x0040) == 0 else "PACK"
            if op & 0x0008:
                text = "%s -(A%d),-(A%d),#$%04X" % (u, dx, dy, adj)
            else:
                text = "%s D%d,D%d,#$%04X" % (u, dx, dy, adj)
        elif (op & 0xFFF8) == 0x49C0:
            text = "EXTB.L D%d" % (op & 7)
        elif op == 0x4E72:
            text = "STOP #$%04X" % word(p)
            p += 2
        # TRAP has its number in the opcode.
        elif (op & 0xFFF0) == 0x4E40:
            text = "TRAP #%d" % (op & 0xF)
        elif (op & 0xFFF8) == 0x4E50:
            d = word(p)
            d = d - 0x10000 if d & 0x8000 else d
            text = "LINK A%d,#%d" % (op & 7, d)
            p += 2
        elif (op & 0xFFF8) == 0x4E58:
            text = "UNLK A%d" % (op & 7)
        elif (op & 0xFFF8) in (0x4E60, 0x4E68):
            text = ("MOVE A%d,USP" if (op & 0xFFF8) == 0x4E60
                    else "MOVE USP,A%d") % (op & 7)
        # MOVE from and to the status register.
        elif (op & 0xFFC0) in (0x40C0, 0x42C0, 0x44C0, 0x46C0):
            kind = op & 0xFFC0
            dst, p = ea((op >> 3) & 7, op & 7, p, 1)
            if kind == 0x40C0:
                text = "MOVE SR,%s" % dst
            elif kind == 0x42C0:
                text = "MOVE CCR,%s" % dst
            elif kind == 0x44C0:
                text = "MOVE %s,CCR" % dst
            else:
                text = "MOVE %s,SR" % dst
        # Logic with the status register.
        elif op in (0x003C, 0x007C, 0x023C, 0x027C, 0x0A3C, 0x0A7C):
            value = word(p)
            p += 2
            mn = {0x00: "ORI", 0x02: "ANDI", 0x0A: "EORI"}[(op >> 8) & 0xFF]
            target = "SR" if op & 0x0040 else "CCR"
            text = "%s #$%04X,%s" % (mn, value, target)
        # MOVEP.
        elif (op & 0xF138) == 0x0108:
            dn = (op >> 9) & 7
            an = op & 7
            disp = word(p)
            disp = disp - 0x10000 if disp & 0x8000 else disp
            p += 2
            opc = (op >> 6) & 7
            movesz = "L" if opc in (5, 7) else "W"
            if opc in (4, 5):
                text = "MOVEP.%s %d(A%d),D%d" % (movesz, disp, an, dn)
            else:
                text = "MOVEP.%s D%d,%d(A%d)" % (movesz, dn, disp, an)
        # CHK.
        elif (op & 0xF1C0) in (0x4100, 0x4180):
            chk_long = (op & 0xF1C0) == 0x4100
            dn = (op >> 9) & 7
            src, p = ea((op >> 3) & 7, op & 7, p, 2 if chk_long else 1)
            text = "%s %s,D%d" % ("CHK.L" if chk_long else "CHK.W", src, dn)
        elif (op & 0xFFF8) == 0x4848:
            text = "BKPT #%d" % (op & 7)
        elif op == 0x4E74:
            disp = word(p)
            disp = disp - 0x10000 if disp & 0x8000 else disp
            p += 2
            text = "RTD #%d" % disp
        # The bit fields. The second word has the offset, the width and
        # perhaps a register.
        elif (op & 0xFFC0) in _BF68.values():
            kind = op & 0xFFC0
            src, p = ea((op >> 3) & 7, op & 7, p, 2)
            ext = word(p)
            p += 2
            off = (ext >> 6) & 0x3F
            wid = ext & 0x3F
            dn = (ext >> 12) & 7

            def bfarg(code: int, is_width: bool) -> str:
                """The offset or the width: a register when bit 5 is set, and
                a width of 0 means 32."""
                if code & 0x20:
                    return "D%d" % (code & 7)
                value = code & 0x1F
                if is_width and value == 0:
                    return "32"
                return "%d" % value

            pair = "{%s:%s}" % (bfarg(off, False), bfarg(wid, True))
            name = {v: k for k, v in _BF68.items()}[kind]
            if kind in (0xE9C0, 0xEBC0, 0xEDC0):
                text = "%s %s%s,D%d" % (name, src, pair, dn)
            elif kind == 0xEFC0:
                text = "BFINS D%d,%s%s" % (dn, src, pair)
            else:
                text = "%s %s%s" % (name, src, pair)
        # MOVEQ has its value in the low byte, with a sign.
        elif (op & 0xF100) == 0x7000:
            dn = (op >> 9) & 7
            v = op & 0xFF
            if v & 0x80:
                v -= 256
            text = "MOVEQ #%d,D%d" % (v, dn)
        # MOVE. The destination has the register before the mode, and the
        # sizes have their own codes.
        elif (op & 0xF000) in (0x1000, 0x2000, 0x3000):
            size = {1: 0, 2: 2, 3: 1}[(op >> 12) & 3]
            smode, sreg = (op >> 3) & 7, op & 7
            dmode, dreg = (op >> 6) & 7, (op >> 9) & 7
            src, p = ea(smode, sreg, p, size)
            dst, p = ea(dmode, dreg, p, size)
            text = "%s.%s %s,%s" % ("MOVEA" if dmode == 1 else "MOVE",
                                    sizename[size], src, dst)
        # The instructions with an immediate value.
        elif (op & 0xFF00) in (0x0000, 0x0200, 0x0400, 0x0600,
                               0x0A00, 0x0C00):
            opn = op & 0xFF00
            size = (op >> 6) & 3
            mn = {0x0000: "ORI", 0x0200: "ANDI", 0x0400: "SUBI",
                  0x0600: "ADDI", 0x0A00: "EORI", 0x0C00: "CMPI"}[opn]
            if size == 2:
                imm = "#$%08X" % long(p)
                p += 4
            elif size == 1:
                imm = "#$%04X" % word(p)
                p += 2
            else:
                imm = "#$%02X" % (word(p) & 0xFF)
                p += 2
            dst, p = ea((op >> 3) & 7, op & 7, p, size)
            text = "%s.%s %s,%s" % (mn, sizename[size], imm, dst)
        # Arithmetic with an address register.
        elif (op & 0xF1C0) in (0xD0C0, 0xD1C0, 0x90C0, 0x91C0,
                               0xB0C0, 0xB1C0):
            opn = op & 0xF1C0
            mn = {0xD0C0: "ADDA", 0xD1C0: "ADDA", 0x90C0: "SUBA",
                  0x91C0: "SUBA", 0xB0C0: "CMPA", 0xB1C0: "CMPA"}[opn]
            sz = 2 if op & 0x100 else 1
            an = (op >> 9) & 7
            src, p = ea((op >> 3) & 7, op & 7, p, sz)
            text = "%s.%s %s,A%d" % (mn, sizename[sz], src, an)
        elif (op & 0xFF00) in (0x4000, 0x4400, 0x4600):
            mn = {0x4000: "NEGX", 0x4400: "NEG", 0x4600: "NOT"}[op & 0xFF00]
            size = (op >> 6) & 3
            dst, p = ea((op >> 3) & 7, op & 7, p, size)
            text = "%s.%s %s" % (mn, sizename[size], dst)
        # EXG, which has to come before AND.
        elif (op & 0xF1F8) in (0xC140, 0xC148, 0xC188):
            opn = op & 0xF1F8
            rx = (op >> 9) & 7
            ry = op & 7
            if opn == 0xC140:
                text = "EXG D%d,D%d" % (rx, ry)
            elif opn == 0xC148:
                text = "EXG A%d,A%d" % (rx, ry)
            else:
                text = "EXG D%d,A%d" % (rx, ry)
        # The short multiplications and divisions, which have to come before
        # AND and OR as well.
        elif (op & 0xF1C0) in (0x80C0, 0x81C0, 0xC0C0, 0xC1C0):
            opn = op & 0xF1C0
            mn = {0x80C0: "DIVU", 0x81C0: "DIVS",
                  0xC0C0: "MULU", 0xC1C0: "MULS"}[opn]
            dn = (op >> 9) & 7
            src, p = ea((op >> 3) & 7, op & 7, p, 1)
            text = "%s %s,D%d" % (mn, src, dn)
        # Decimal arithmetic, with registers and then with memory.
        elif (op & 0xF1F0) in (0xC100, 0x8100) and not (op & 0x08):
            mn = "ABCD" if (op & 0xF000) == 0xC000 else "SBCD"
            text = "%s D%d,D%d" % (mn, op & 7, (op >> 9) & 7)
        elif (op & 0xF1F8) in (0xC108, 0x8108):
            mn = "ABCD" if (op & 0xF000) == 0xC000 else "SBCD"
            text = "%s -(A%d),-(A%d)" % (mn, op & 7, (op >> 9) & 7)
        elif (op & 0xFFC0) == 0x4800:
            dst, p = ea((op >> 3) & 7, op & 7, p, 0)
            text = "NBCD %s" % dst
        # CMPM, before EOR.
        elif (op & 0xF138) == 0xB108:
            size = (op >> 6) & 3
            ax = (op >> 9) & 7
            ay = op & 7
            text = "CMPM.%s (A%d)+,(A%d)+" % (sizename[size], ay, ax)
        # The rest of the arithmetic and logic. Bit 8 says that the result
        # goes to the operand and not to the register.
        elif (op & 0xF000) in (0x8000, 0x9000, 0xB000, 0xC000, 0xD000):
            size = (op >> 6) & 3
            if size == 3:
                text = ".word $%04X" % op
            else:
                ea_mode, ea_reg = (op >> 3) & 7, op & 7
                dn = (op >> 9) & 7
                if (op & 0xF100) == 0xB100:
                    dst, p = ea(ea_mode, ea_reg, p, size)
                    text = "EOR.%s D%d,%s" % (sizename[size], dn, dst)
                elif (op & 0xF000) == 0xB000:
                    src, p = ea(ea_mode, ea_reg, p, size)
                    text = "CMP.%s %s,D%d" % (sizename[size], src, dn)
                elif op & 0x0100:
                    dst, p = ea(ea_mode, ea_reg, p, size)
                    text = "%s.%s D%d,%s" % (
                        {0x8000: "OR", 0x9000: "SUB", 0xC000: "AND",
                         0xD000: "ADD"}[op & 0xF000], sizename[size], dn, dst)
                else:
                    src, p = ea(ea_mode, ea_reg, p, size)
                    text = "%s.%s %s,D%d" % (
                        {0x8000: "OR", 0x9000: "SUB", 0xC000: "AND",
                         0xD000: "ADD"}[op & 0xF000], sizename[size], src, dn)
        # The byte and word instructions with one operand.
        elif op in (0x4AC8, 0x4ACC):
            text = "HALT" if op == 0x4AC8 else "PULSE"
        elif (op & 0xFFC0) == 0x4AC0:
            dst, p = ea((op >> 3) & 7, op & 7, p, 0)
            text = "TAS %s" % dst
        elif (op & 0xFF00) in (0x4200, 0x4A00) and (op & 0xC0) != 0xC0:
            mn = {0x4200: "CLR", 0x4A00: "TST"}[op & 0xFF00]
            size = (op >> 6) & 3
            dst, p = ea((op >> 3) & 7, op & 7, p, size)
            text = "%s.%s %s" % (mn, sizename[size], dst)
        # SWAP and PEA share an opcode; the mode decides.
        elif (op & 0xFFC0) == 0x4840:
            mode = (op >> 3) & 7
            if mode == 0:
                text = "SWAP D%d" % (op & 7)
            else:
                dst, p = ea(mode, op & 7, p, 2)
                text = "PEA %s" % dst
        elif (op & 0xFFF8) in (0x4880, 0x48C0):
            text = ("EXT.W" if (op & 0xFFF8) == 0x4880 else "EXT.L") + \
                " D%d" % (op & 7)
        # The tests from here to the shifts repeat cases that were handled
        # above and have no effect.
        elif (op & 0xF1F8) in (0xC140, 0xC148, 0xC188):
            opn = op & 0xF1F8
            rx = (op >> 9) & 7
            ry = op & 7
            if opn == 0xC140:
                text = "EXG D%d,D%d" % (rx, ry)
            elif opn == 0xC148:
                text = "EXG A%d,A%d" % (rx, ry)
            else:
                text = "EXG D%d,A%d" % (rx, ry)
        elif (op & 0xF1C0) in (0x80C0, 0x81C0, 0xC0C0, 0xC1C0):
            opn = op & 0xF1C0
            mn = {0x80C0: "DIVU", 0x81C0: "DIVS",
                  0xC0C0: "MULU", 0xC1C0: "MULS"}[opn]
            dn = (op >> 9) & 7
            src, p = ea((op >> 3) & 7, op & 7, p, 1)
            text = "%s %s,D%d" % (mn, src, dn)
        elif (op & 0xFFF8) in (0x4E50, 0x4E58):
            pass
        # Shifts and rotations: in memory by one place, or in a register by a
        # number or a register.
        elif (op & 0xF000) == 0xE000:
            if (op & 0x00C0) == 0x00C0:
                index = (op >> 8) & 7
                mn = ["ASR", "ASL", "LSR", "LSL", "ROXR", "ROXL",
                      "ROR", "ROL"][index]
                dst, p = ea((op >> 3) & 7, op & 7, p, 1)
                text = "%s.W %s" % (mn, dst)
            else:
                size = (op >> 6) & 3
                if size == 3:
                    text = ".word $%04X" % op
                else:
                    count = (op >> 9) & 7
                    ir = (op >> 5) & 1
                    direction = (op >> 8) & 1
                    typ = (op >> 3) & 3
                    mn = {0: "AS", 1: "LS", 2: "ROX", 3: "RO"}[typ] + \
                        ("L" if direction else "R")
                    if ir:
                        src = "D%d" % count
                    else:
                        src = "#%d" % (count if count else 8)
                    text = "%s.%s %s,D%d" % (mn, sizename[size], src,
                                              op & 7)
        # A single bit, whose number is in a register.
        elif (op & 0xF1C0) in (0x0100, 0x0140, 0x0180, 0x01C0):
            mn = {0x0100: "BTST", 0x0140: "BCHG",
                  0x0180: "BCLR", 0x01C0: "BSET"}[op & 0xF1C0]
            dst, p = ea((op >> 3) & 7, op & 7, p, 0)
            text = "%s D%d,%s" % (mn, (op >> 9) & 7, dst)
        # A single bit with a fixed number.
        elif (op & 0xFFC0) in (0x0800, 0x0840, 0x0880, 0x08C0):
            mn = {0x0800: "BTST", 0x0840: "BCHG",
                  0x0880: "BCLR", 0x08C0: "BSET"}[op & 0xFFC0]
            bit = word(p)
            p += 2
            dst, p = ea((op >> 3) & 7, op & 7, p, 0)
            text = "%s #%d,%s" % (mn, bit, dst)
        # Setting a byte from a condition.
        elif (op & 0xF0C0) == 0x50C0 and (op & 0xF0F8) != 0x50C8:
            cc = (op >> 8) & 0xF
            dst, p = ea((op >> 3) & 7, op & 7, p, 0)
            text = "S%s %s" % (ccnames[cc], dst)
        # The following also repeat earlier cases, down to MOVEM.
        elif op in (0x4AC8, 0x4ACC):
            text = "HALT" if op == 0x4AC8 else "PULSE"
        elif (op & 0xFFC0) == 0x4AC0:
            dst, p = ea((op >> 3) & 7, op & 7, p, 0)
            text = "TAS %s" % dst
        elif (op & 0xF1F0) in (0xC100, 0x8100) and not (op & 0x08):
            mn = "ABCD" if (op & 0xF000) == 0xC000 else "SBCD"
            text = "%s D%d,D%d" % (mn, op & 7, (op >> 9) & 7)
        elif (op & 0xF1F8) in (0xC108, 0x8108):
            mn = "ABCD" if (op & 0xF000) == 0xC000 else "SBCD"
            text = "%s -(A%d),-(A%d)" % (mn, op & 7, (op >> 9) & 7)
        elif (op & 0xFFC0) == 0x4800:
            dst, p = ea((op >> 3) & 7, op & 7, p, 0)
            text = "NBCD %s" % dst
        elif (op & 0xF138) == 0xB108:
            size = (op >> 6) & 3
            ax = (op >> 9) & 7
            ay = op & 7
            text = "CMPM.%s (A%d)+,(A%d)+" % (sizename[size], ay, ax)
        # MOVEM.
        elif (op & 0xFB80) == 0x4880:
            direction = bool(op & 0x0400)
            size = 2 if op & 0x40 else 1
            mask = word(p)
            p += 2
            reverse = ((op >> 3) & 7) == 4 and not direction
            regs = masktext(mask, reverse)
            if direction:
                src, p = ea((op >> 3) & 7, op & 7, p, size)
                text = "MOVEM.%s %s,%s" % (sizename[size], src, regs)
            else:
                text = "MOVEM.%s %s,%s" % (sizename[size], regs, "?")
                dst, p = ea((op >> 3) & 7, op & 7, p, size)
                text = "MOVEM.%s %s,%s" % (sizename[size], regs, dst)
        # LEA, and then the jumps.
        elif (op & 0xF1C0) == 0x41C0:
            an = (op >> 9) & 7
            src, p = ea((op >> 3) & 7, op & 7, p, 2)
            text = "LEA %s,A%d" % (src, an)
        elif (op & 0xFFC0) in (0x4EC0, 0x4E80):
            src, p = ea((op >> 3) & 7, op & 7, p, 2)
            text = ("JMP " if (op & 0xFFC0) == 0x4EC0 else "JSR ") + src
        # The branches. 0 and FF in the low byte announce a longer distance.
        elif (op & 0xF000) == 0x6000:
            cc = (op >> 8) & 0xF
            mn = bnames.get(cc, "B??")
            disp = op & 0xFF
            if disp == 0:
                d = word(p)
                d = d - 0x10000 if d & 0x8000 else d
                text = "%s.W $%04X" % (mn, (pc + 2 + d) & 0xFFFFFF)
                p += 2
            elif disp == 0xFF:
                d = long(p)
                if d & 0x80000000:
                    d -= 0x100000000
                text = "%s.L $%08X" % (mn, (pc + 2 + d) & 0xFFFFFFFFFF)
                p += 4
            else:
                d = disp - 0x100 if disp & 0x80 else disp
                text = "%s $%04X" % (mn, (pc + 2 + d) & 0xFFFFFF)
        # DBcc.
        elif (op & 0xF0F8) == 0x50C8:
            cc = (op >> 8) & 0xF
            mn = {v: k for k, v in _DB68.items()}.get(cc, "DB??")
            dn = op & 7
            d = word(p)
            d = d - 0x10000 if d & 0x8000 else d
            p += 2
            text = "%s D%d,$%04X" % (mn, dn, (pc + 2 + d) & 0xFFFFFF)
        # ADDQ and SUBQ, where 0 stands for 8.
        elif (op & 0xF000) == 0x5000:
            size = (op >> 6) & 3
            if size == 3:
                text = ".word $%04X" % op
            else:
                data = (op >> 9) & 7
                if data == 0:
                    data = 8
                direction = (op >> 8) & 1
                dst, p = ea((op >> 3) & 7, op & 7, p, size)
                if direction:
                    text = "SUBQ.%s #%d,%s" % (sizename[size], data, dst)
                else:
                    text = "ADDQ.%s #%d,%s" % (sizename[size], data, dst)
        # Nothing fits, or the operand is not one that this instruction can
        # have: show the word as data and go on after it.
        if text is None or (not text.startswith(".word") and not _ea_ok(op)):
            text = ".word $%04X" % op
            p = (pc + 2) & 0xFFFFFF
        out.append((pc, bytes(get(pc + k) for k in range(p - pc)),
                    text))
        pc = p & 0xFFFFFF
    return out


def disassemble_68k(mem: bytearray, start: int, count: int = 16,
                    cpu: str = "68000"
                    ) -> list[tuple[int, bytes, str]]:
    """Disassemble ``count`` 68000-family instructions from ``start``.

    Returns ``(address, raw_bytes, text)`` tuples.  ``cpu`` selects the
    coprocessor profile via the assembler backend's model parsing, e.g.
    ``"68020+68851"``.
    """
    _model, copro = m68k_variant(cpu)
    return _dis68k(mem, start, count, copro)
