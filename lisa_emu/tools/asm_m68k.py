"""m68k backend for the SOPHIE inline assembler."""
from __future__ import annotations

import re
import struct

from ..defs import (AsmError, _BF68, _M68K_FP_FMT, _M68K_FP_IMM,
                    _M68K_FP_SIZE, _M68K_MMU_REGS, ext_to_float, float_to_ext, float_to_packed, fp_cond,
                    packed_to_float)
from .asm_common import Assembler, _AnyLabels, _int_value

# ---------------------------------------------------------------------------
# 68000 family
# ---------------------------------------------------------------------------

# Names and their codes: the registers, the sizes, and the conditions of
# branches, loops and traps. Several conditions have two names.
_D68 = {"D%d" % i: i for i in range(8)}
_A68 = {"A%d" % i: i for i in range(8)}
_A68["SP"] = 7
_S68 = {"B": 0, "W": 1, "L": 2}
_B68 = {
    "BRA": 0, "BSR": 1, "BHI": 2, "BLS": 3, "BCC": 4, "BHS": 4,
    "BCS": 5, "BLO": 5, "BNE": 6, "BEQ": 7, "BVC": 8, "BVS": 9,
    "BPL": 10, "BMI": 11, "BGE": 12, "BLT": 13, "BGT": 14, "BLE": 15,
}
_DB68 = {
    "DBT": 0, "DBF": 1, "DBRA": 1, "DBHI": 2, "DBLS": 3,
    "DBCC": 4, "DBHS": 4, "DBCS": 5, "DBLO": 5, "DBNE": 6,
    "DBEQ": 7, "DBVC": 8, "DBVS": 9, "DBPL": 10, "DBMI": 11,
    "DBGE": 12, "DBLT": 13, "DBGT": 14, "DBLE": 15,
}
_TRAPCC = {
    "TRAPT": 0, "TRAPF": 1, "TRAPHI": 2, "TRAPLS": 3,
    "TRAPCC": 4, "TRAPCS": 5, "TRAPNE": 6, "TRAPEQ": 7,
    "TRAPVC": 8, "TRAPVS": 9, "TRAPPL": 10, "TRAPMI": 11,
    "TRAPGE": 12, "TRAPLT": 13, "TRAPGT": 14, "TRAPLE": 15,
}
# The control registers that MOVEC reaches, by the names Motorola gives them.
_M68K_CR = {
    "SFC": 0x000, "DFC": 0x001, "CACR": 0x002,
    "TC": 0x003, "ITT0": 0x004, "ITT1": 0x005,
    "DTT0": 0x006, "DTT1": 0x007, "BUSCR": 0x008,
    "CAAR": 0x802, "USP": 0x800, "VBR": 0x801,
    "MSP": 0x803, "ISP": 0x804, "URP": 0x805,
    "SRP": 0x806, "MMUSR": 0x807, "PCR": 0x808,
}
# The FPU's control registers as bits of FMOVEM's list, and the caches of the
# 68040.
_M68K_FP_CTRL = {"FPIAR": 1, "FPSR": 2, "FPCR": 4}
_M68K_CACHE = {"DC": 1, "IC": 2, "BC": 3}
# The conditions of the 68851, and the instructions that can be made with
# each.
_M68K_PMMU_CC = {
    "BS": 0, "BC": 1, "LS": 2, "LC": 3, "SS": 4, "SC": 5,
    "AS": 6, "AC": 7, "WS": 8, "WC": 9, "IS": 10, "IC": 11,
    "GS": 12, "GC": 13, "CS": 14, "CC": 15,
}
_M68K_PBCC = {"PB" + k: v for k, v in _M68K_PMMU_CC.items()}
_M68K_PDBCC = {"PDB" + k: v for k, v in _M68K_PMMU_CC.items()}
_M68K_PSCC = {"PS" + k: v for k, v in _M68K_PMMU_CC.items()}
_M68K_PTRAPCC = {"PTRAP" + k: v for k, v in _M68K_PMMU_CC.items()}
# The models that can be chosen, and their place in the family.
_M68K_MODELS = {"68000", "68008", "68010", "68020", "68030",
                "68040", "68060"}
_M68K_LEVEL = {"68000": 0, "68008": 0, "68010": 1, "68020": 2,
               "68030": 3, "68040": 4, "68060": 5}
# Mnemonics that need a minimum CPU model.  The generic ``68000`` selector
# stays permissive (it is the whole family), while the explicit model
# selectors enforce these gates.
_M68K_MIN_LEVEL = {
    "MOVEC": 1, "MOVES": 1, "BKPT": 1, "RTD": 1,
    "CHK2": 2, "CMP2": 2, "CAS": 2, "CAS2": 2, "PACK": 2, "UNPK": 2,
    "EXTB": 2, "CALLM": 2, "RTM": 2, "MOVE16": 4,
    "CINVA": 4, "CINVL": 4, "CINVP": 4,
    "CPUSHA": 4, "CPUSHL": 4, "CPUSHP": 4,
    "PMOVE": 3, "PMOVEFD": 3, "PLOADR": 3, "PLOADW": 3,
    "PFLUSH": 3, "PFLUSHA": 3, "PFLUSHN": 3, "PFLUSHAN": 3,
    "PFLUSHR": 3, "PFLUSHS": 3, "PTESTR": 3, "PTESTW": 3,
    "PSAVE": 3, "PRESTORE": 3, "PVALID": 3,
    "LPSTOP": 5, "PLPAR": 5, "PLPAW": 5, "HALT": 5, "PULSE": 5,
}
# what only the separate MMU chip has
_M68K_68851_ONLY = ({"PB" + k for k in _M68K_PMMU_CC} |
                    {"PDB" + k for k in _M68K_PMMU_CC} |
                    {"PS" + k for k in _M68K_PMMU_CC} |
                    {"PTRAP" + k for k in _M68K_PMMU_CC})

# 68030/68851 MMU status bits.
# 68040/68060 MMU status bits.




def m68k_variant(name: str) -> tuple[str, str]:
    """Splits a processor's name into the model and what sits behind the
    F-line: "68020+68851" and "68020P" both mean the MMU chip. A name that is
    not known counts as a 68000."""
    key = name.strip().upper()
    copro = "fpu"
    model = key
    if "+68851" in key:
        model = key.split("+", 1)[0]
        copro = "68851"
    elif len(key) > 1 and key.endswith("P") and key[:-1] in _M68K_MODELS:
        model = key[:-1]
        copro = "68851"
    if model not in _M68K_MODELS:
        model = "68000"
    return model, copro

# The FPU's operations: the number that goes into the second word.
_M68K_FP_OP = {
    "FMOVE": 0x00, "FINT": 0x01, "FINTRZ": 0x03, "FSQRT": 0x04,
    "FLOGNP1": 0x06, "FETOXM1": 0x08, "FTANH": 0x09, "FATAN": 0x0A,
    "FSINH": 0x02, "FASIN": 0x0C, "FATANH": 0x0D, "FSIN": 0x0E,
    "FTAN": 0x0F, "FETOX": 0x10, "FTWOTOX": 0x11, "FTENTOX": 0x12,
    "FLOGN": 0x14, "FLOG10": 0x15, "FLOG2": 0x16, "FABS": 0x18,
    "FCOSH": 0x19, "FNEG": 0x1A, "FACOS": 0x1C, "FCOS": 0x1D,
    "FGETEXP": 0x1E, "FGETMAN": 0x1F, "FDIV": 0x20, "FMOD": 0x21,
    "FADD": 0x22, "FMUL": 0x23, "FSGLDIV": 0x24, "FREM": 0x25,
    "FSCALE": 0x26, "FSGLMUL": 0x27, "FSUB": 0x28, "FCMP": 0x38,
    "FTST": 0x3A,
}
_M68K_FP_UNARY = {                      # those with a single operand
    "FINT", "FINTRZ", "FSQRT", "FLOGNP1", "FETOXM1", "FTANH",
    "FATAN", "FSINH", "FASIN", "FATANH", "FSIN", "FTAN", "FETOX",
    "FTWOTOX", "FTENTOX", "FLOGN", "FLOG10", "FLOG2", "FABS",
    "FCOSH", "FNEG", "FACOS", "FCOS", "FGETEXP", "FGETMAN", "FTST",
}
_M68K_FP_NAME = {v: k for k, v in _M68K_FP_OP.items()}
# The FPU's conditions. The second half are those that raise an exception for
# "not a number".
_M68K_FP_CC = {
    "F": 0x00, "EQ": 0x01, "OGT": 0x02, "OGE": 0x03, "OLT": 0x04,
    "OLE": 0x05, "OGL": 0x06, "OR": 0x07, "UN": 0x08, "UEQ": 0x09,
    "UGT": 0x0A, "UGE": 0x0B, "ULT": 0x0C, "ULE": 0x0D, "NE": 0x0E,
    "T": 0x0F, "SF": 0x10, "SEQ": 0x11, "GT": 0x12, "GE": 0x13,
    "LT": 0x14, "LE": 0x15, "GL": 0x16, "GLE": 0x17, "NGLE": 0x18,
    "NGL": 0x19, "NLE": 0x1A, "NLT": 0x1B, "NGE": 0x1C, "NGT": 0x1D,
    "SNE": 0x1E, "ST": 0x1F,
}
_M68K_FBCC = {"FB" + k: v for k, v in _M68K_FP_CC.items()}
_M68K_FSCC = {"FS" + k: v for k, v in _M68K_FP_CC.items()}
_M68K_FDBCC = {"FDB" + k: v for k, v in _M68K_FP_CC.items()}
_M68K_FP_EXTRA = ({"FMOVEM", "FMOVECR", "FSINCOS"} |
                  set(_M68K_FBCC) | set(_M68K_FSCC) | set(_M68K_FDBCC))


# The backend for the whole family. _size works out how long an instruction is
# and _encode its bytes. Both take the operands through the same helpers, so
# that the two passes cannot disagree about an addressing mode.
class Asm68k(Assembler):
    @staticmethod
    def _fp_cond(cc, fpcc):
        return fp_cond(cc, fpcc)


    @staticmethod
    def _ext_to_float(raw):
        return ext_to_float(raw)


    @staticmethod
    def _float_to_ext(value):
        return float_to_ext(value)


    @staticmethod
    def _packed_to_float(raw):
        return packed_to_float(raw)


    @staticmethod
    def _float_to_packed(value, k):
        return float_to_packed(value, k)

    endian = "big"

    def __init__(self, model: str | None = None, copro: str = "fpu") -> None:
        """Without a model everything is accepted. With one, only what that
        processor knows, and copro says whether the F-line belongs to the FPU
        or to the 68851."""
        # No model: the whole 68000 family is accepted, as the KAT files
        # and tools have always assumed.  Any named model, "68000"
        # included, is strict and rejects what that CPU cannot run.
        self.strict = model is not None
        self.model = model if model is not None else "68000"
        self.copro = copro

    def _split(self, mn: str) -> tuple[str, int]:
        """Cuts "MOVE.L" into the name and the code of the size. Word is the
        size when none is given."""
        if "." in mn:
            base, suf = mn.split(".", 1)
            if suf not in _S68:
                raise AsmError("bad 68000 size %r" % suf)
            return base, _S68[suf]
        return mn, _S68["W"]

    def _gate(self, base: str, size: int,
              ops: list[str] | None = None) -> None:
        """Reject instructions newer than the selected CPU model.

        ``Asm68k()`` with no model keeps the historical permissive
        whole-family behaviour; every explicit model selector, ``68000``
        and ``68008`` included, is strict.
        """
        if not self.strict:
            return
        level = _M68K_LEVEL.get(self.model, 0)
        # Start from the table, then look at the cases that depend on more
        # than the name.
        need = _M68K_MIN_LEVEL.get(base)
        if base in _B68 and size == 2:
            need = 2          # Bcc.L / BSR.L: 32-bit displacement
        if base in ("LINK", "CHK") and size == 2:
            need = 2          # LINK.L, CHK.L
        if base == "MOVE" and ops and ops[0].strip().upper() == "CCR":
            need = 1          # MOVE from CCR
        if base in _TRAPCC or base in _BF68:
            need = 2
        if base in ("MULU", "MULS", "DIVU", "DIVS") and size == 2:
            need = 2
        if base in ("DIVUL", "DIVSL"):
            need = 2
        if base in _M68K_68851_ONLY or base in (
                # Only the separate MMU chip has these.
                "PSAVE", "PRESTORE", "PFLUSHR", "PFLUSHS", "PVALID"):
            if self.copro != "68851":
                raise AsmError("%s needs a 68851 PMMU" % base)
            need = 2
        if base in ("PMOVE", "PMOVEFD", "PLOADR", "PLOADW",
                    # The MMU instructions that a 68030 shares with the 68851.
                    "PFLUSH", "PFLUSHA", "PFLUSHN", "PFLUSHAN",
                    "PTESTR", "PTESTW"):
            need = 2 if self.copro == "68851" else 3
        if need is not None and level < need:
            names = {1: "68010", 2: "68020", 3: "68030",
                     4: "68040", 5: "68060"}
            raise AsmError("%s needs a %s or later" %
                           (base, names[need]))

    def _need(self, need: int, what: str) -> None:
        """Strict models: reject an addressing form newer than the CPU."""
        if self.strict and _M68K_LEVEL.get(self.model, 0) < need:
            names = {1: "68010", 2: "68020", 3: "68030",
                     4: "68040", 5: "68060"}
            raise AsmError("%s needs a %s or later" % (what, names[need]))

    def _is_dn(self, op: str) -> bool:
        """Whether an operand is a data register."""
        return op.strip().upper() in _D68

    def _is_reg(self, op: str) -> bool:
        """Whether an operand is a data or an address register."""
        u = op.strip().upper()
        return u in _D68 or u in _A68

    def _bfield(self, spec: str, labels: dict) -> tuple[str, int, int]:
        """Cuts "ea{offset:width}" apart. A register in one of the two fields
        sets bit 5 of its code, and a width of 32 is written as 0."""
        m = re.fullmatch(
            r"(.+)\{\s*([^:}]+?)\s*:\s*([^}]+?)\s*\}", spec.strip())
        if not m:
            raise AsmError("68000 bit field needs {offset:width}")
        target = m.group(1).strip()
        codes = []
        for pos, text in enumerate((m.group(2), m.group(3))):
            item = text.strip().lstrip("#")
            if item.upper() in _D68:
                codes.append(0x20 | _D68[item.upper()])
                continue
            value = _int_value(item, labels)
            if pos == 1 and value == 32:
                codes.append(0)
            elif 0 <= value <= 31:
                codes.append(value)
            else:
                raise AsmError("68000 bit field offset/width out of range")
        return target, codes[0], codes[1]

    def _regmask(self, spec: str, reverse: bool = False) -> int:
        """The register list of MOVEM, such as "D0-D3/A6", as 16 bits with D0
        in bit 0. For -(An) the list is the other way round."""
        mask = 0
        for item in spec.split("/"):
            part = item.strip().upper()
            m = re.fullmatch(r"([DA])([0-7])-([DA])([0-7])", part)
            if m:
                if m.group(1) != m.group(3):
                    raise AsmError("bad 68000 register range")
                start, end = int(m.group(2)), int(m.group(4))
                if start > end:
                    start, end = end, start
                for n in range(start, end + 1):
                    bit = n if m.group(1) == "D" else 8 + n
                    if reverse:
                        bit = 15 - bit
                    mask |= 1 << bit
            elif re.fullmatch(r"[DA][0-7]", part):
                n = int(part[1])
                bit = n if part[0] == "D" else 8 + n
                if reverse:
                    bit = 15 - bit
                mask |= 1 << bit
            else:
                raise AsmError("bad 68000 register list")
        return mask

    def _disp_parts(self, text: str, labels: dict,
                    default_long: bool = False) -> tuple[int, bytes]:
        """A base or outer displacement of the 68020's long form. Returns the
        code for its size (1 none, 2 word, 3 long) and its bytes. Without a
        suffix the size follows from the value."""
        t = text.strip()
        if not t:
            return 1, b""
        suffix = None
        m = re.fullmatch(r"(.+)\.([WL])", t, re.I)
        if m:
            t = m.group(1).strip()
            suffix = m.group(2).upper()
        v = _int_value(t, labels)
        if suffix == "W":
            return 2, (v & 0xFFFF).to_bytes(2, "big")
        if suffix == "L":
            return 3, (v & 0xFFFFFFFF).to_bytes(4, "big")
        if default_long or not -32768 <= v <= 32767:
            return 3, (v & 0xFFFFFFFF).to_bytes(4, "big")
        return 2, (v & 0xFFFF).to_bytes(2, "big")

    def _index_bits(self, text: str) -> int:
        """The part of an extension word that describes the index register:
        its kind, its number, word or long, and the factor."""
        t = text.strip().upper()
        scale = 1
        if "*" in t:
            t, scale_s = t.split("*", 1)
            scale = int(scale_s)
            if scale != 1:
                self._need(2, "scaled index")
        long_index = 0
        if t.endswith(".W"):
            t = t[:-2]
        elif t.endswith(".L"):
            t = t[:-2]
            long_index = 1
        if t in _D68:
            addr = 0
            reg = _D68[t]
        elif t in _A68:
            addr = 1
            reg = _A68[t]
        else:
            raise AsmError("bad 68000 index register")
        if scale not in (1, 2, 4, 8):
            raise AsmError("bad 68000 index scale")
        scale_bits = {1: 0, 2: 1, 4: 2, 8: 3}[scale]
        return (addr << 15) | (reg << 12) | (long_index << 11) | \
            (scale_bits << 9)

    def _full_ea(self, spec: str,
                 labels: dict) -> tuple[int, bytes] | None:
        """The 68020's memory indirect forms, ([bd,An,Xn],od) and
        ([bd,An],Xn,od), also with PC. Returns the mode bits and the
        extension, or None when the operand is something else."""
        s = spec.strip()
        if "[" not in s:
            return None
        m = re.fullmatch(r"\((.*)\)", s)
        if not m:
            return None
        content = m.group(1).strip()
        if "[" not in content:
            return None
        self._need(2, "memory indirect addressing")
        # What is inside the square brackets and what comes after them.
        close = content.index("]")
        left = content[1:close].strip()
        right = content[close + 1:].strip()
        parts = [p.strip() for p in left.split(",")] if left else []
        if len(parts) < 2:
            return None
        bd_s = parts[0]
        base_s = parts[1].upper()
        idx_s = parts[2] if len(parts) > 2 else ""
        if base_s not in _A68 and base_s != "PC":
            return None
        # An index inside the brackets is added before the address is fetched
        # from memory, one behind them after.
        right_parts = [p.strip() for p in right.lstrip(",").split(",")] \
            if right else []
        post = False
        if idx_s:
            index = idx_s
            od_s = right_parts[1] if len(right_parts) > 1 else (
                right_parts[0] if right_parts else "")
            if right_parts and re.fullmatch(
                    r"[DA][0-7](?:\.[WL])?(?:\*[1248])?",
                    right_parts[0], re.I):
                od_s = right_parts[1] if len(right_parts) > 1 else ""
        elif right_parts and re.fullmatch(
                r"[DA][0-7](?:\.[WL])?(?:\*[1248])?",
                right_parts[0], re.I):
            index = right_parts[0]
            post = True
            od_s = right_parts[1] if len(right_parts) > 1 else ""
        else:
            index = ""
            od_s = right_parts[0] if right_parts else ""
        bd_code, bd_bytes = self._disp_parts(bd_s, labels)
        od_code, od_bytes = self._disp_parts(od_s, labels, True)
        idxbits = self._index_bits(index) if index else 0
        # The low three bits say how the indirection is done and how long the
        # outer displacement is.
        if index:
            is_sup = 0
            i_is = (4 + od_code) if post else od_code
        else:
            is_sup = 1
            i_is = od_code
        # Bit 8 marks the long form of the extension word.
        ext = idxbits | 0x0100 | (is_sup << 6) | (bd_code << 4) | i_is
        mode = 0x3B if base_s == "PC" else (0x30 | _A68[base_s])
        return mode, ext.to_bytes(2, "big") + bd_bytes + od_bytes

    def _ea(self, spec: str, size: int,
            labels: dict) -> tuple[int, bytes]:
        """Any operand. Returns the six bits of mode and register, and the
        extension words. The forms are tried one after the other."""
        full = self._full_ea(spec, labels)
        if full is not None:
            return full
        s = spec.strip()
        # An immediate value. A byte takes a whole word too.
        if s.startswith("#"):
            v = _int_value(s[1:], labels)
            if size == 2:
                return 0x3C, (v & 0xFFFFFFFF).to_bytes(4, "big")
            return 0x3C, (v & 0xFFFF).to_bytes(2, "big")
        # A register by itself.
        u = s.upper()
        if u in _D68:
            return _D68[u], b""
        if u in _A68:
            return 0x08 | _A68[u], b""
        # An absolute address in brackets with its size.
        m = re.fullmatch(r"\(\s*(\$[0-9A-Fa-f]+|0x[0-9A-Fa-f]+)\s*\)"
                         r"\.([WL])", s, re.I)
        if m:
            value = _int_value(m.group(1), labels)
            if m.group(2).upper() == "W":
                return 0x38, (value & 0xFFFF).to_bytes(2, "big")
            return 0x39, (value & 0xFFFFFFFF).to_bytes(4, "big")
        # Before and after counting, and plain indirect.
        m = re.fullmatch(r"-\(\s*(A[0-7]|SP)\s*\)", s, re.I)
        if m:
            return 0x20 | _A68[m.group(1).upper()], b""
        m = re.fullmatch(r"\(\s*(A[0-7]|SP)\s*\)\+", s, re.I)
        if m:
            return 0x18 | _A68[m.group(1).upper()], b""
        m = re.fullmatch(r"\(\s*(A[0-7]|SP)\s*\)", s, re.I)
        if m:
            return 0x10 | _A68[m.group(1).upper()], b""
        # With a displacement, in the old and the new notation.
        m = (re.fullmatch(r"([^,()]+)\(\s*(A[0-7]|SP|PC)\s*\)", s, re.I) or
             re.fullmatch(r"\(\s*([^,]+)\s*,\s*(A[0-7]|SP|PC)\s*\)", s, re.I))
        if m:
            # d16(An), and d16(PC) with the displacement as written (from
            # the extension word's address), as d8(PC,Xn) and the
            # disassembler's "(d,PC)" have it.
            d = _int_value(m.group(1), labels) & 0xFFFF
            base = m.group(2).upper()
            mode = 0x3A if base == "PC" else 0x28 | _A68[base]
            return mode, d.to_bytes(2, "big")
        # With a displacement and an index, in both notations.
        m = re.fullmatch(
            r"(?:\(\s*([^,]+)\s*,\s*(A[0-7]|SP|PC)\s*,\s*"
            r"(D[0-7]|A[0-7])(?:\.([WL]))?\s*\)|"
            r"([^,()]+)\(\s*(A[0-7]|SP|PC)\s*,\s*"
            r"(D[0-7]|A[0-7])(?:\.([WL]))?\s*\))",
            s, re.I)
        if m:
            disp_s = m.group(1) if m.group(1) is not None else m.group(5)
            base_s = m.group(2) if m.group(2) is not None else m.group(6)
            idx_s = m.group(3) if m.group(3) is not None else m.group(7)
            sz_s = m.group(4) if m.group(4) is not None else m.group(8)
            # The short form of the extension word has only a byte for the
            # displacement.
            d = _int_value(disp_s, labels)
            if not -128 <= d <= 127:
                raise AsmError("68000 index displacement out of range")
            idx = idx_s.upper()
            ext = ((1 if idx.startswith("A") else 0) << 15) | \
                ((int(idx[1]) & 7) << 12)
            if sz_s and sz_s.upper() == "L":
                ext |= 1 << 11
            ext |= d & 0xFF
            base = base_s.upper()
            if base == "PC":
                return 0x3B, ext.to_bytes(2, "big")
            return 0x30 | _A68[base], ext.to_bytes(2, "big")
        # Whatever is left is an absolute address, always written as a long.
        v = _int_value(s, labels)
        return 0x39, (v & 0xFFFFFFFF).to_bytes(4, "big")

    def _mmu_fc(self, text: str, labels: dict) -> int:
        """The function code of an MMU instruction: SFC, DFC, a number or a
        data register."""
        u = text.strip().upper()
        if u in ("SFC", "DFC"):
            return 0 if u == "SFC" else 1
        if u.startswith("#"):
            return 0x10 | (_int_value(u[1:], labels) & 7)
        if u in _D68:
            return 0x08 | _D68[u]
        raise AsmError("bad 68000 function code")

    def _mmu_ea(self, spec: str, size: int,
                labels: dict) -> tuple[int, bytes]:
        """An operand of an MMU instruction. Only those that name a place in
        memory that can be written are allowed."""
        ea, ext = self._ea(spec, 2 if size >= 4 else 1, labels)
        mode = (ea >> 3) & 7
        reg = ea & 7
        if mode in (0, 1, 3, 4) or (mode == 7 and reg >= 2):
            raise AsmError("bad 68000 MMU effective address")
        return ea, ext

    @staticmethod
    def _fp_reg(name: str) -> int:
        """The number of a floating point register."""
        m = re.fullmatch(r"FP([0-7])", name.strip(), re.I)
        if not m:
            raise AsmError("68000 FPU register expected")
        return int(m.group(1))

    def _fp_split(self, mn: str) -> tuple[str, str | None]:
        """Cuts an FPU instruction into its name and the letter of its format,
        if there is one."""
        parts = mn.upper().split(".", 1)
        base = parts[0]
        suffix = parts[1] if len(parts) > 1 else None
        if suffix is not None and suffix not in _M68K_FP_SIZE:
            raise AsmError("bad 68000 FPU format %r" % suffix)
        return base, suffix

    def _fp_regmask(self, spec: str, pre: bool = False) -> int:
        """The list of floating point registers for FMOVEM, as eight bits. The
        order depends on the direction, as with MOVEM."""
        mask = 0
        for item in spec.split("/"):
            part = item.strip().upper()
            m = re.fullmatch(r"FP([0-7])\s*-\s*FP([0-7])", part)
            regs: tuple[int, ...] | range
            if m:
                start, end = int(m.group(1)), int(m.group(2))
                if start > end:
                    start, end = end, start
                regs = range(start, end + 1)
            else:
                regs = (self._fp_reg(part),)
            for n in regs:
                mask |= 1 << (n if pre else 7 - n)
        return mask & 0xFF

    @staticmethod
    def _fp_ctrl_list(spec: str) -> int:
        """The control registers FPCR, FPSR and FPIAR as the three bits of the
        instruction."""
        mask = 0
        for item in spec.split("/"):
            part = item.strip().upper()
            if part not in _M68K_FP_CTRL:
                raise AsmError("68000 FPU control register expected")
            mask |= _M68K_FP_CTRL[part]
        return mask

    @staticmethod
    def _fp_is_ctrl(spec: str) -> bool:
        """Whether an operand names one or more control registers."""
        return any(x.strip().upper() in _M68K_FP_CTRL
                   for x in spec.split("/"))

    @staticmethod
    def _fp_is_list(spec: str) -> bool:
        """Whether an operand can be the register list of FMOVEM: FP
        registers, or a data register that holds the list."""
        u = spec.strip().upper()
        return u.startswith("FP") or re.fullmatch(r"D[0-7]", u) is not None

    def _fp_encode_movem(self, mn: str, ops: list[str], pc: int,
                         labels: dict) -> bytes:
        """FMOVEM, for the control registers or the data registers. Every FPU
        instruction starts with a word that holds F2 and the operand, and a
        second word that says what to do."""
        base, suffix = self._fp_split(mn)
        if len(ops) != 2:
            raise AsmError("68000 FMOVEM needs two operands")
        src, dst = ops
        control = (self._fp_is_ctrl(src) or self._fp_is_ctrl(dst))
        if suffix is None:
            suffix = "L" if control else "X"
        # First the control registers.
        if control:
            if suffix != "L":
                raise AsmError("68000 FMOVEM control registers need .L")
            if self._fp_is_ctrl(src):
                list_bits = self._fp_ctrl_list(src)
                ea_text, store = dst, True
            else:
                list_bits = self._fp_ctrl_list(dst)
                ea_text, store = src, False
            ea, ext = self._ea(ea_text, 2, labels)
            cmd = (0xA000 if store else 0x8000) | (list_bits << 10)
            return (0xF200 | ea).to_bytes(2, "big") + \
                cmd.to_bytes(2, "big") + ext
        # Then the data registers, always in the extended format.
        if suffix != "X":
            raise AsmError("68000 FMOVEM data registers need .X")
        if self._fp_is_list(src):
            list_spec, ea_text, store = src, dst, True
        elif self._fp_is_list(dst):
            list_spec, ea_text, store = dst, src, False
        else:
            raise AsmError("68000 FMOVEM needs a register list or Dn")
        pre = bool(re.fullmatch(r"-\(\s*(A[0-7]|SP)\s*\)",
                                ea_text.strip(), re.I))
        post = bool(re.fullmatch(r"\(\s*(A[0-7]|SP)\s*\)\+",
                                 ea_text.strip(), re.I))
        if pre and not store:
            raise AsmError("68000 FMOVEM predecrement must store")
        if post and store:
            raise AsmError("68000 FMOVEM postincrement must load")
        # Two bits of mode: the first says whether the list runs backwards for
        # -(An), the second whether it is in a data register.
        mode = 0 if pre else 2
        dynamic = False
        dreg = _D68.get(list_spec.strip().upper())
        if dreg is not None:
            dynamic = True
            list_field = (dreg << 4) & 0x70
        else:
            list_field = self._fp_regmask(list_spec, pre)
        if dynamic:
            mode |= 1
        cmd = 0xC000 | (0x2000 if store else 0) | (mode << 11) | list_field
        ea, ext = self._ea(ea_text, 2, labels)
        return (0xF200 | ea).to_bytes(2, "big") + \
            cmd.to_bytes(2, "big") + ext

    def _fp_encode_movecr(self, mn: str, ops: list[str], pc: int,
                          labels: dict) -> bytes:
        """FMOVECR loads one of the constants in the FPU's ROM."""
        if len(ops) != 2:
            raise AsmError("68000 FMOVECR needs two operands")
        offset = _int_value(ops[0].lstrip("#"), labels)
        if not 0 <= offset <= 0x7F:
            raise AsmError("68000 FMOVECR offset out of range")
        n = self._fp_reg(ops[1])
        cmd = 0x5C00 | (n << 7) | offset
        return b"\xF2\x00" + cmd.to_bytes(2, "big")

    def _fp_encode_bcc(self, mn: str, ops: list[str], pc: int,
                       labels: dict) -> bytes:
        """The branches on an FPU condition, with a word or a long as the
        distance, which counts from the word after the instruction."""
        base, suffix = self._fp_split(mn)
        cc = _M68K_FBCC[base]
        if len(ops) != 1:
            raise AsmError("68000 FBcc needs one target")
        off = _int_value(ops[0], labels) - (pc + 2)
        if suffix == "L":
            return (0xF0C0 | cc).to_bytes(2, "big") + \
                (off & 0xFFFFFFFF).to_bytes(4, "big")
        if not -32768 <= off <= 32767:
            raise AsmError("68000 FBcc branch out of range")
        return (0xF080 | cc).to_bytes(2, "big") + \
            (off & 0xFFFF).to_bytes(2, "big")

    def _fp_encode_scc(self, mn: str, ops: list[str], pc: int,
                       labels: dict) -> bytes:
        """Sets a byte to all ones or to zero after an FPU condition."""
        base, _ = self._fp_split(mn)
        cc = _M68K_FSCC[base]
        if len(ops) != 1:
            raise AsmError("68000 FScc needs one operand")
        ea, ext = self._ea(ops[0], 0, labels)
        if (ea >> 3) & 7 == 1:
            raise AsmError("68000 FScc cannot write an address register")
        return (0xF040 | ea).to_bytes(2, "big") + \
            cc.to_bytes(2, "big") + ext

    def _fp_encode_dbcc(self, mn: str, ops: list[str], pc: int,
                        labels: dict) -> bytes:
        """The loop instruction with an FPU condition: the condition, then the
        distance from the condition word."""
        base, _ = self._fp_split(mn)
        cc = _M68K_FDBCC[base]
        if len(ops) != 2:
            raise AsmError("68000 FDBcc needs Dn and a target")
        dn = _D68.get(ops[0].strip().upper())
        if dn is None:
            raise AsmError("68000 FDBcc needs a data register")
        off = _int_value(ops[1], labels) - (pc + 2)
        if not -32768 <= off <= 32767:
            raise AsmError("68000 FDBcc branch out of range")
        return (0xF048 | dn).to_bytes(2, "big") + \
            cc.to_bytes(2, "big") + (off & 0xFFFF).to_bytes(2, "big")

    def _fp_encode_sincos(self, mn: str, ops: list[str], pc: int,
                          labels: dict) -> bytes:
        """FSINCOS gives two results at once, so that its second word has two
        registers."""
        base, suffix = self._fp_split(mn)
        if len(ops) != 2:
            raise AsmError("68000 FSINCOS needs source and FPc:FPs")
        m = re.fullmatch(r"\s*FP([0-7])\s*:\s*FP([0-7])\s*",
                         ops[1], re.I)
        if not m:
            raise AsmError("68000 FSINCOS destination must be FPc:FPs")
        cosine, sine = int(m.group(1)), int(m.group(2))
        # The source is a register, a value in the instruction, or memory.
        src = ops[0]
        field = (cosine << 7) | 0x30 | sine
        if src.strip().upper().startswith("FP") and not src.startswith("#"):
            source = _D68.get("D" + src.strip().upper()[2:])
            if source is None:
                raise AsmError("bad 68000 FSINCOS register")
            return (0xF200 | source).to_bytes(2, "big") + \
                field.to_bytes(2, "big")
        if suffix is None:
            raise AsmError("68000 FSINCOS memory operand needs a format")
        fmt = _M68K_FP_FMT[suffix]
        if src.startswith("#"):
            return b"\xF2\x3C" + \
                (0x4000 | (fmt << 10) | field).to_bytes(2, "big") + \
                self._fp_imm(src, suffix, labels)
        ea, ext = self._ea(src, 2, labels)
        cmd = 0x4000 | (fmt << 10) | field
        return (0xF200 | ea).to_bytes(2, "big") + \
            cmd.to_bytes(2, "big") + ext






    def _fp_imm(self, raw: str, fmt: str, labels: dict) -> bytes:
        """The bytes of a value that is part of the instruction. A hexadecimal
        number gives the bits themselves; otherwise it is converted to the
        format."""
        text = raw.lstrip("#").strip()
        if fmt in ("B", "W", "L"):
            value = _int_value(text, labels)
            size = _M68K_FP_IMM[fmt]
            return (value & ((1 << (8 * size)) - 1)).to_bytes(size, "big")
        if text.startswith("$") or text.lower().startswith("0x"):
            value = _int_value(text, labels)
            size = _M68K_FP_IMM[fmt]
            return (value & ((1 << (8 * size)) - 1)).to_bytes(size, "big")
        if fmt == "S":
            return struct.pack(">f", float(text))
        if fmt == "D":
            return struct.pack(">d", float(text))
        if fmt == "P":
            return self._float_to_packed(float(text))
        raise AsmError("68000 FPU extended immediates are not modelled")

    def _fp_size(self, mn: str, ops: list[str]) -> int:
        """The length of an FPU instruction: the two words, and whatever the
        operand needs. The cases are in the same order as in _fp_encode."""
        base, suffix = self._fp_split(mn)
        if base == "FMOVEM":
            if self._fp_is_ctrl(ops[0]) or self._fp_is_ctrl(ops[1]):
                ea_text = ops[1] if self._fp_is_ctrl(ops[0]) else ops[0]
            else:
                listish = (ops[0].strip().upper().startswith("FP") or
                           re.fullmatch(r"D[0-7]", ops[0].strip(), re.I))
                ea_text = ops[1] if listish else ops[0]
            _, ext = self._ea(ea_text, 2, _AnyLabels())
            return 4 + len(ext)
        if base == "FMOVECR":
            return 4
        if base in _M68K_FBCC:
            return 6 if suffix == "L" else 4
        if base in _M68K_FSCC:
            _, ext = self._ea(ops[0], 0, _AnyLabels())
            return 2 + len(ext)
        if base in _M68K_FDBCC:
            return 6
        if base == "FSINCOS":
            src = ops[0]
            if src.strip().upper().startswith("FP") and not src.startswith("#"):
                return 4
            if src.startswith("#"):
                return 4 + _M68K_FP_IMM.get(suffix or "", 4)
            _, ext = self._ea(src, 2, _AnyLabels())
            return 4 + len(ext)
        if base == "FMOVE" and (self._fp_is_ctrl(ops[0]) or
                                self._fp_is_ctrl(ops[1])):
            ea_text = ops[1] if self._fp_is_ctrl(ops[0]) else ops[0]
            _, ext = self._ea(ea_text, 2, _AnyLabels())
            return 4 + len(ext)
        if base not in _M68K_FP_OP:
            raise AsmError("unknown 68000 FPU instruction %s" % mn)
        if base in _M68K_FP_UNARY:
            if len(ops) == 1:
                return 4
        if len(ops) != 2:
            raise AsmError("68000 FPU instruction needs two operands")
        src, dst = ops
        if src.upper().startswith("FP") and dst.upper().startswith("FP"):
            return 4
        if suffix is None:
            raise AsmError("68000 FPU memory operand needs a format suffix")
        if dst.upper().startswith("FP"):
            if src.startswith("#"):
                return 4 + _M68K_FP_IMM.get(suffix or "", 4)
            _, ext = self._ea(src, 2, _AnyLabels())
            return 4 + len(ext)
        if src.upper().startswith("FP"):
            # The factor in braces belongs to packed decimal and is not part
            # of the address.
            dst_text = re.sub(r"\s*\{\s*#?\s*-?\d+\s*\}\s*$", "", dst)
            _, ext = self._ea(dst_text, 2, _AnyLabels())
            return 4 + len(ext)
        raise AsmError("bad 68000 FPU operands")

    def _fp_encode_ctrl(self, ops: list[str], labels: dict) -> bytes:
        """FMOVE to or from a control register, encoded like an FMOVEM of
        one."""
        if self._fp_is_ctrl(ops[0]):
            list_bits = self._fp_ctrl_list(ops[0])
            ea_text, store = ops[1], True
        else:
            list_bits = self._fp_ctrl_list(ops[1])
            ea_text, store = ops[0], False
        ea, ext = self._ea(ea_text, 2, labels)
        cmd = (0xA000 if store else 0x8000) | (list_bits << 10)
        return (0xF200 | ea).to_bytes(2, "big") + \
            cmd.to_bytes(2, "big") + ext

    def _fp_encode(self, mn: str, ops: list[str], pc: int,
                   labels: dict) -> bytes:
        """The bytes of an FPU instruction. The special ones first, then the
        common form: register to register, memory to register, and FMOVE to
        memory."""
        base, suffix = self._fp_split(mn)
        if base == "FMOVEM":
            return self._fp_encode_movem(mn, ops, pc, labels)
        if base == "FMOVECR":
            return self._fp_encode_movecr(mn, ops, pc, labels)
        if base in _M68K_FBCC:
            return self._fp_encode_bcc(mn, ops, pc, labels)
        if base in _M68K_FSCC:
            return self._fp_encode_scc(mn, ops, pc, labels)
        if base in _M68K_FDBCC:
            return self._fp_encode_dbcc(mn, ops, pc, labels)
        if base == "FSINCOS":
            return self._fp_encode_sincos(mn, ops, pc, labels)
        if base == "FMOVE" and (self._fp_is_ctrl(ops[0]) or
                                self._fp_is_ctrl(ops[1])):
            return self._fp_encode_ctrl(ops, labels)
        extcode = _M68K_FP_OP[base]
        # With one operand it is both source and result.
        if base in _M68K_FP_UNARY:
            if len(ops) == 1:
                n = self._fp_reg(ops[0])
                cmd = (n << 10) | (n << 7) | extcode
                return b"\xF2\x00" + cmd.to_bytes(2, "big")
        if len(ops) != 2:
            raise AsmError("68000 FPU instruction needs two operands")
        src, dst = ops
        # From register to register.
        if src.upper().startswith("FP") and dst.upper().startswith("FP"):
            m = self._fp_reg(src)
            n = self._fp_reg(dst)
            cmd = (m << 10) | (n << 7) | extcode
            return b"\xF2\x00" + cmd.to_bytes(2, "big")
        if suffix is None:
            raise AsmError("68000 FPU memory operand needs a format suffix")
        fmt = _M68K_FP_FMT[suffix]
        # From memory or a value.
        if dst.upper().startswith("FP"):
            n = self._fp_reg(dst)
            if src.startswith("#"):
                cmd = 0x4000 | (fmt << 10) | (n << 7) | extcode
                return b"\xF2\x3C" + cmd.to_bytes(2, "big") + \
                    self._fp_imm(src, suffix, labels)
            ea, ext = self._ea(src, 2, labels)
            cmd = 0x4000 | (fmt << 10) | (n << 7) | extcode
            return (0xF200 | ea).to_bytes(2, "big") + \
                cmd.to_bytes(2, "big") + ext
        # To memory. The packed format takes a number of digits, the k factor.
        if src.upper().startswith("FP"):
            if base != "FMOVE":
                raise AsmError("only FMOVE writes an FP register to memory")
            m = self._fp_reg(src)
            k = 0
            dst_text = dst
            km = re.fullmatch(r"(.+?)\s*\{\s*#?\s*(-?\d+)\s*\}\s*",
                              dst_text)
            if km:
                dst_text = km.group(1)
                k = int(km.group(2))
            ea, ext = self._ea(dst_text, 2, labels)
            cmd = 0x6000 | (fmt << 10) | (m << 7)
            if suffix == "P":
                cmd |= (k & 0x7F)
            return (0xF200 | ea).to_bytes(2, "big") + \
                cmd.to_bytes(2, "big") + ext
        raise AsmError("bad 68000 FPU operands")

    def _size(self, mn: str, ops: list[str]) -> int:
        """The length of an instruction. The operands are encoded with labels
        that all count as known, and the extension words are counted."""
        rawbase = mn.upper().split(".", 1)[0]
        # The FPU's instructions have their own function.
        if rawbase in _M68K_FP_OP or rawbase in _M68K_FP_EXTRA:
            self._need(2, "%s (68881/68882 coprocessor)" % rawbase)
            return self._fp_size(mn, ops)
        base, size = self._split(mn)
        self._gate(base, size, ops)
        # Always one word.
        if base in ("NOP", "RTS", "RTR", "TRAP", "MOVEQ",
                    "HALT", "PULSE", "PLPAR", "PLPAW"):
            return 2
        if base == "LPSTOP":
            return 6
        if base == "MOVEP":
            return 4
        if base == "BKPT":
            return 2
        if base == "RTD":
            return 4
        if base == "EXTB":
            return 2
        if base == "MOVEC":
            return 4
        if base in _TRAPCC:
            return 2 if not ops else (4 if size == 1 else 6)
        # From here on an instruction word, often a second word, and what the
        # operand needs.
        if base in ("CHK2", "CMP2"):
            _, es = self._ea(ops[0], size, _AnyLabels())
            return 4 + len(es)
        if base == "CAS":
            _, es = self._ea(ops[2], size, _AnyLabels())
            return 4 + len(es)
        if base == "CAS2":
            return 6
        if base == "MOVES":
            if self._is_reg(ops[0]):
                _, es = self._ea(ops[1], size, _AnyLabels())
            else:
                _, es = self._ea(ops[0], size, _AnyLabels())
            return 4 + len(es)
        if base in ("PACK", "UNPK"):
            return 4
        if base in _BF68:
            spec = ops[1] if base == "BFINS" else ops[0]
            target, _, _ = self._bfield(spec, _AnyLabels())
            _, es = self._ea(target, 2, _AnyLabels())
            return 4 + len(es)
        # CHK reads a word operand.
        if base == "CHK":
            _, es = self._ea(ops[0], 1, _AnyLabels())
            return 2 + len(es)
        # MOVE to and from the status register and the user stack pointer.
        if base == "MOVE" and any(
                o.strip().upper() in ("SR", "CCR", "USP") for o in ops):
            if "USP" in (o.strip().upper() for o in ops):
                return 2
            if ops[1].strip().upper() in ("SR", "CCR"):
                _, es = self._ea(ops[0], 1, _AnyLabels())
            else:
                _, es = self._ea(ops[1], 1, _AnyLabels())
            return 2 + len(es)
        if base in ("ANDI", "ORI", "EORI") and \
                ops[1].strip().upper() in ("CCR", "SR"):
            return 4
        # MOVE is the only one with two full operands.
        if base in ("MOVE", "MOVEA"):
            _, es = self._ea(ops[0], size, _AnyLabels())
            _, ed = self._ea(ops[1], size, _AnyLabels())
            return 2 + len(es) + len(ed)
        if base in ("ADDQ", "SUBQ"):
            _, es = self._ea(ops[1], size, _AnyLabels())
            return 2 + len(es)
        if base in ("ADDX", "SUBX", "RTM"):
            return 2
        if base == "CALLM":
            _, es = self._ea(ops[1], 2, _AnyLabels())
            return 4 + len(es)
        # One operand is a register; only the other one counts.
        if base in ("ADD", "SUB", "CMP", "AND", "OR", "EOR"):
            if self._is_dn(ops[1]) or base == "CMP":
                _, es = self._ea(ops[0], size, _AnyLabels())
                return 2 + len(es)
            _, ed = self._ea(ops[1], size, _AnyLabels())
            return 2 + len(ed)
        # One operand.
        if base in ("CLR", "INC", "DEC", "TST"):
            _, es = self._ea(ops[0], size, _AnyLabels())
            return 2 + len(es)
        if base in ("LEA", "JMP", "JSR"):
            _, es = self._ea(ops[0], size, _AnyLabels())
            return 2 + len(es)
        # The branches: the size says how long the distance is.
        if base in _B68:
            if mn.upper().endswith(".W"):
                return 4
            if mn.upper().endswith(".L"):
                return 6
            return 2
        if base in _DB68:
            return 4
        # The immediate value and then the operand.
        if base in ("ADDI", "SUBI", "CMPI", "ANDI", "ORI", "EORI"):
            _, es = self._ea(ops[1], size, _AnyLabels())
            return 2 + (4 if size == 2 else 2) + len(es)
        if base in ("ADDA", "SUBA", "CMPA"):
            _, es = self._ea(ops[0], size, _AnyLabels())
            return 2 + len(es)
        if base in ("NEG", "NEGX", "NOT"):
            _, es = self._ea(ops[0], size, _AnyLabels())
            return 2 + len(es)
        if base in ("SWAP", "EXT", "EXG", "UNLK", "TRAPV", "RESET",
                    "RTE", "ILLEGAL", "ABCD", "SBCD", "NBCD", "CMPM"):
            return 2
        # The long forms have a second word that names the registers.
        if base in ("MULU", "MULS", "DIVU", "DIVS", "DIVUL", "DIVSL"):
            if size == 2:
                _, es = self._ea(ops[0], 2, _AnyLabels())
                return 4 + len(es)
            _, es = self._ea(ops[0], 1, _AnyLabels())
            return 2 + len(es)
        if base == "LINK":
            return 6 if size == 2 else 4
        if base == "STOP":
            return 4
        if base == "PEA":
            _, es = self._ea(ops[0], 2, _AnyLabels())
            return 2 + len(es)
        # The shifts: with one operand they work on memory.
        if base in ("ASL", "ASR", "LSL", "LSR", "ROL", "ROR",
                    "ROXL", "ROXR"):
            if len(ops) == 1:
                _, es = self._ea(ops[0], 1, _AnyLabels())
                return 2 + len(es)
            return 2
        # The bit number can be a register or a value in a second word.
        if base in ("BTST", "BCHG", "BCLR", "BSET"):
            _, es = self._ea(ops[1], 0, _AnyLabels())
            return (4 if ops[0].startswith("#") else 2) + len(es)
        # Set by a condition, and TAS.
        if base in ("ST", "SF", "SHI", "SLS", "SCC", "SCS", "SNE",
                    "SEQ", "SVC", "SVS", "SPL", "SMI", "SGE", "SLT",
                    "SGT", "SLE", "TAS"):
            _, es = self._ea(ops[0], 0, _AnyLabels())
            return 2 + len(es)
        # The register list is on the side that starts with a register name.
        if base == "MOVEM":
            ea = ops[1] if ops[0].upper().startswith(("D", "A")) else ops[0]
            _, es = self._ea(ea, size, _AnyLabels())
            return 4 + len(es)
        # The form with two (An)+ has a second word; the others have a long
        # address.
        if base == "MOVE16":
            if ops[0].strip().startswith("(") and \
                    ops[1].strip().startswith("(") and \
                    ops[0].strip().endswith("+") and \
                    ops[1].strip().endswith("+"):
                return 4
            return 6
        # The 68851's own branches, loops, sets and traps.
        if self.copro == "68851":
            if base in _M68K_PBCC:
                return 6 if size == 2 else 4
            if base in _M68K_PDBCC:
                return 6
            if base in _M68K_PSCC:
                _, es = self._ea(ops[0], 0, _AnyLabels())
                return 4 + len(es)
            if base in _M68K_PTRAPCC:
                return 4 if not ops else (6 if size == 1 else 8)
        # The MMU instructions: the operand that is in memory counts.
        if base in ("PSAVE", "PRESTORE"):
            _, es = self._mmu_ea(ops[0], 4, _AnyLabels())
            return 2 + len(es)
        if base in ("PFLUSHR", "PVALID"):
            _, es = self._mmu_ea(ops[1] if base == "PVALID" else ops[0],
                                 4, _AnyLabels())
            return 4 + len(es)
        if base == "PFLUSHS" and len(ops) in (2, 3):
            if len(ops) == 3:
                _, es = self._mmu_ea(ops[2], 4, _AnyLabels())
                return 4 + len(es)
            return 4
        if base == "PFLUSH" and len(ops) in (2, 3):
            if len(ops) == 3:
                _, es = self._mmu_ea(ops[2], 4, _AnyLabels())
                return 4 + len(es)
            return 4
        if base in ("PTESTR", "PTESTW") and len(ops) >= 3:
            _, es = self._mmu_ea(ops[1], 4, _AnyLabels())
            return 4 + len(es)
        # The 68040 encodes its cache and MMU instructions in one word.
        if base in ("CINVA", "CINVL", "CINVP", "CPUSHA", "CPUSHL",
                    "CPUSHP", "PFLUSHA", "PFLUSHAN", "PFLUSH",
                    "PFLUSHN", "PTESTR", "PTESTW"):
            return 2
        # PMOVE moves between one of the MMU's registers and memory. The
        # register gives the size.
        if base in ("PMOVE", "PMOVEFD"):
            op0 = ops[0].strip().upper()
            op1 = ops[1].strip().upper()
            name = op1 if op1 in _M68K_MMU_REGS else op0
            if name not in _M68K_MMU_REGS:
                raise AsmError("68000 PMOVE needs an MMU register")
            size = _M68K_MMU_REGS[name][1]
            ea_text = ops[0] if op1 in _M68K_MMU_REGS else ops[1]
            _, es = self._mmu_ea(ea_text, size, _AnyLabels())
            return 4 + len(es)
        if base in ("PLOADR", "PLOADW"):
            _, es = self._mmu_ea(ops[1], 4, _AnyLabels())
            return 4 + len(es)
        raise AsmError("unknown 68000 instruction %s" % mn)

    def _encode(self, mn: str, ops: list[str], pc: int,
                labels: dict) -> bytes:
        """The bytes of an instruction, one case after another. A word is put
        together from the opcode with the numbers of the registers and the
        operand's six bits. pc is the address of the instruction."""
        rawbase = mn.upper().split(".", 1)[0]
        if rawbase in _M68K_FP_OP or rawbase in _M68K_FP_EXTRA:
            self._need(2, "%s (68881/68882 coprocessor)" % rawbase)
            return self._fp_encode(mn, ops, pc, labels)
        base, size = self._split(mn)
        self._gate(base, size, ops)
        # Those without operands have a fixed code.
        if base == "NOP":
            return b"\x4E\x71"
        if base == "HALT":
            return b"\x4A\xC8"
        if base == "PULSE":
            return b"\x4A\xCC"
        if base == "LPSTOP":
            value = _int_value(ops[0].lstrip("#"), labels) & 0xFFFF
            return b"\xF8\x00\x01\xC0" + value.to_bytes(2, "big")
        # PLPA: only the address in a register.
        if base in ("PLPAR", "PLPAW"):
            m = re.fullmatch(r"\(\s*(A[0-7]|SP)\s*\)",
                             ops[0].strip(), re.I)
            if not m:
                raise AsmError("68000 PLPA needs (An)")
            areg = _A68[m.group(1).upper()]
            word = (0xF5C8 if base == "PLPAR" else 0xF588) | areg
            return word.to_bytes(2, "big")
        if base == "RTS":
            return b"\x4E\x75"
        if base == "RTR":
            return b"\x4E\x77"
        # The number of the trap is in the low four bits.
        if base == "TRAP":
            v = _int_value(ops[0], labels)
            if not 0 <= v <= 15:
                raise AsmError("68000 TRAP vector out of range")
            return (0x4E40 | v).to_bytes(2, "big")
        # MOVEQ has its value in the low byte.
        if base == "MOVEQ":
            dn = _D68.get(ops[1].strip().upper())
            if dn is None:
                raise AsmError("68000 MOVEQ needs a data register")
            v = _int_value(ops[0], labels)
            if not -128 <= v <= 127:
                raise AsmError("68000 MOVEQ immediate out of range")
            return (0x7000 | (dn << 9) | (v & 0xFF)).to_bytes(2, "big")
        # MOVEP: every second byte of memory, for 8-bit chips on a 16-bit bus.
        if base == "MOVEP":
            if size not in (1, 2):
                raise AsmError("68000 MOVEP needs .W or .L")
            mem_re = re.compile(r"(.+)\(\s*(A[0-7]|SP)\s*\)", re.I)
            m0 = mem_re.fullmatch(ops[0].strip())
            m1 = mem_re.fullmatch(ops[1].strip())
            if m0 and ops[1].strip().upper() in _D68:
                disp = _int_value(m0.group(1), labels) & 0xFFFF
                an_reg = _A68[m0.group(2).upper()]
                dn_reg = _D68[ops[1].strip().upper()]
                to_reg = True
            elif m1 and ops[0].strip().upper() in _D68:
                disp = _int_value(m1.group(1), labels) & 0xFFFF
                an_reg = _A68[m1.group(2).upper()]
                dn_reg = _D68[ops[0].strip().upper()]
                to_reg = False
            else:
                raise AsmError("68000 MOVEP needs d16(An),Dn or Dn,d16(An)")
            # The code depends on the size and on the direction.
            opbits = {(1, True): 0x0108, (2, True): 0x0148,
                      (1, False): 0x0188, (2, False): 0x01C8}[(size, to_reg)]
            word = opbits | (dn_reg << 9) | an_reg
            return word.to_bytes(2, "big") + disp.to_bytes(2, "big")
        if base == "EXTB":
            if size != 2:
                raise AsmError("68000 EXTB needs .L")
            dn_extb = _D68.get(ops[0].strip().upper())
            if dn_extb is None:
                raise AsmError("68000 EXTB needs a data register")
            return (0x49C0 | dn_extb).to_bytes(2, "big")
        # PACK and UNPK: two registers or two addresses that count down, and
        # the number to add.
        if base in ("PACK", "UNPK"):
            m0 = re.fullmatch(r"-\(\s*(A[0-7]|SP)\s*\)", ops[0].strip(), re.I)
            m1 = re.fullmatch(r"-\(\s*(A[0-7]|SP)\s*\)", ops[1].strip(), re.I)
            adj = _int_value(ops[2].lstrip("#"), labels) & 0xFFFF
            if m0 and m1:
                ax = _A68[m0.group(1).upper()]
                ay = _A68[m1.group(1).upper()]
                baseop = 0x8148 if base == "PACK" else 0x8188
                word = baseop | (ay << 9) | ax
            else:
                dx = _D68.get(ops[0].strip().upper())
                dy = _D68.get(ops[1].strip().upper())
                if dx is None or dy is None:
                    raise AsmError("68000 PACK/UNPK needs Dx,Dy or -(Ax),-(Ay)")
                baseop = 0x8140 if base == "PACK" else 0x8180
                word = baseop | (dy << 9) | dx
            return word.to_bytes(2, "big") + adj.to_bytes(2, "big")
        # TRAPcc has no operand, or a word or long that is only there for the
        # handler to read.
        if base in _TRAPCC:
            cc = _TRAPCC[base]
            if not ops:
                return (0x50FC | (cc << 8)).to_bytes(2, "big")
            if size == 1:
                value = _int_value(ops[0].lstrip("#"), labels) & 0xFFFF
                return (0x50FA | (cc << 8)).to_bytes(2, "big") + \
                    value.to_bytes(2, "big")
            if size == 2:
                value = _int_value(ops[0].lstrip("#"), labels) & 0xFFFFFFFF
                return (0x50FB | (cc << 8)).to_bytes(2, "big") + \
                    value.to_bytes(4, "big")
            raise AsmError("68000 TRAPcc needs .W or .L")
        # CHK2 and CMP2 compare a register with a pair of bounds in memory. A
        # bit in the second word tells them apart.
        if base in ("CHK2", "CMP2"):
            rname = ops[1].strip().upper()
            if rname in _D68:
                regcode = _D68[rname]
            elif rname in _A68:
                regcode = 8 + _A68[rname]
            else:
                raise AsmError("68000 CHK2/CMP2 needs a register")
            ea, ext = self._ea(ops[0], size, labels)
            sizebits = {0: 0x0000, 1: 0x0200, 2: 0x0400}[size]
            word = 0x00C0 | sizebits | ea
            extword = (regcode << 12) | (0x0800 if base == "CHK2" else 0)
            return word.to_bytes(2, "big") + ext + \
                extword.to_bytes(2, "big")
        # CAS: compare and swap, with both data registers in the second word.
        if base == "CAS":
            dc = _D68.get(ops[0].strip().upper())
            du = _D68.get(ops[1].strip().upper())
            if dc is None or du is None:
                raise AsmError("68000 CAS needs two data registers")
            ea, ext = self._ea(ops[2], size, labels)
            baseop = {0: 0x0AC0, 1: 0x0CC0, 2: 0x0EC0}[size]
            extword = (du << 6) | dc
            return (baseop | ea).to_bytes(2, "big") + ext + \
                extword.to_bytes(2, "big")
        # CAS2 does it with two places in memory at once, so that there are
        # two such words.
        if base == "CAS2":
            if size not in (1, 2):
                raise AsmError("68000 CAS2 needs .W or .L")
            m = re.fullmatch(
                r"([DA][0-7]):([DA][0-7]),"
                r"([DA][0-7]):([DA][0-7]),"
                r"\(([DA][0-7])\):\(([DA][0-7])\)",
                ",".join(ops).replace(" ", "").upper())
            if not m:
                raise AsmError(
                    "68000 CAS2 needs Dc1:Dc2,Du1:Du2,(Rn1):(Rn2)")
            def rc(name: str) -> int:
                """The four bits that name any register: 0 to 7 data, 8 to 15
                address."""
                return _D68[name] if name.startswith("D") else 8 + _A68[name]
            dc1, dc2, du1, du2, rn1, rn2 = (rc(m.group(i))
                                              for i in range(1, 7))
            ext1 = (rn1 << 12) | (du1 << 6) | dc1
            ext2 = (rn2 << 12) | (du2 << 6) | dc2
            opcode = 0x0CFC if size == 1 else 0x0EFC
            return opcode.to_bytes(2, "big") + ext1.to_bytes(2, "big") + \
                ext2.to_bytes(2, "big")
        # MOVEC: one side is a control register, the other a normal one.
        if base == "MOVEC":
            a = ops[0].strip().upper()
            b = ops[1].strip().upper()
            if a in _M68K_CR:
                rname, to_reg = b, True
            elif b in _M68K_CR:
                rname, to_reg = a, False
            else:
                raise AsmError("68000 MOVEC needs a control register")
            if rname in _D68:
                regcode = _D68[rname]
            elif rname in _A68:
                regcode = 8 + _A68[rname]
            else:
                raise AsmError("68000 MOVEC needs a data/address register")
            ext_mc = (regcode << 12) | _M68K_CR[a if a in _M68K_CR else b]
            opcode = 0x4E7A if to_reg else 0x4E7B
            return opcode.to_bytes(2, "big") + ext_mc.to_bytes(2, "big")
        # MOVES reaches memory with the function code from SFC or DFC.
        if base == "MOVES":
            if self._is_reg(ops[0]):
                rname = ops[0].strip().upper()
                ea_spec = ops[1]
                to_reg = False
            elif self._is_reg(ops[1]):
                rname = ops[1].strip().upper()
                ea_spec = ops[0]
                to_reg = True
            else:
                raise AsmError("68000 MOVES needs a register and an EA")
            if rname in _D68:
                regcode = _D68[rname]
            else:
                regcode = 8 + _A68[rname]
            ea_ms, ext_ms = self._ea(ea_spec, size, labels)
            sizebits = {0: 0x0000, 1: 0x0040, 2: 0x0080}[size]
            opcode = 0x0E00 + sizebits + (0 if to_reg else 0x0800) + ea_ms
            return opcode.to_bytes(2, "big") + ext_ms + \
                (regcode << 12).to_bytes(2, "big")
        if base == "BKPT":
            vec = _int_value(ops[0].lstrip("#"), labels)
            if not 0 <= vec <= 7:
                raise AsmError("68000 BKPT vector out of range")
            return (0x4848 | vec).to_bytes(2, "big")
        if base == "RTD":
            disp = _int_value(ops[0].lstrip("#"), labels) & 0xFFFF
            return b"\x4E\x74" + disp.to_bytes(2, "big")
        # The bit fields. Most have one operand; the others a data register as
        # well, on the left or on the right.
        if base in _BF68:
            if base == "BFINS":
                dn_bf = _D68.get(ops[0].strip().upper())
                if dn_bf is None:
                    raise AsmError("68000 BFINS needs a data register")
                target, off, wid = self._bfield(ops[1], labels)
            else:
                target, off, wid = self._bfield(ops[0], labels)
                dn_bf = 0
                if base in ("BFEXTU", "BFEXTS", "BFFFO"):
                    dn_bf = _D68.get(ops[1].strip().upper())
                    if dn_bf is None:
                        raise AsmError("68000 bit field needs a data register")
            ea, ext = self._ea(target, 2, labels)
            # Register, offset and width share the second word.
            extword = (dn_bf << 12) | (off << 6) | wid
            return (_BF68[base] | ea).to_bytes(2, "big") + ext + \
                extword.to_bytes(2, "big")
        # CHK stops the program when a register is outside 0 to a limit.
        if base == "CHK":
            if size not in (1, 2):
                raise AsmError("68000 CHK needs .W or .L")
            dn_chk = _D68.get(ops[1].strip().upper())
            if dn_chk is None:
                raise AsmError("68000 CHK needs a data register")
            ea, ext = self._ea(ops[0], size, labels)
            baseop = 0x4180 if size == 1 else 0x4100
            return (baseop | (dn_chk << 9) | ea).to_bytes(2, "big") + ext
        # MOVE with the status register or the user stack pointer.
        if base == "MOVE" and any(
                o.strip().upper() in ("SR", "CCR", "USP") for o in ops):
            src = ops[0].strip().upper()
            dst = ops[1].strip().upper()
            if src in _A68 or src == "SP":
                if dst != "USP":
                    raise AsmError("68000 MOVE to USP needs an address register")
                return (0x4E60 | _A68[src]).to_bytes(2, "big")
            if dst in _A68 or dst == "SP":
                if src != "USP":
                    raise AsmError("68000 MOVE from USP needs an address register")
                return (0x4E68 | _A68[dst]).to_bytes(2, "big")
            if src in ("SR", "CCR"):
                ea, ext = self._ea(ops[1], 1, labels)
                word = 0x40C0 if src == "SR" else 0x42C0
            elif dst in ("SR", "CCR"):
                ea, ext = self._ea(ops[0], 1, labels)
                word = 0x46C0 if dst == "SR" else 0x44C0
            else:
                raise AsmError("68000 MOVE SR/CCR/USP operand error")
            return (word | ea).to_bytes(2, "big") + ext
        # Logic on the status register or its low byte.
        if base in ("ANDI", "ORI", "EORI") and \
                ops[1].strip().upper() in ("CCR", "SR"):
            status_ops = {
                "ORI": (0x003C, 0x007C), "ANDI": (0x023C, 0x027C),
                "EORI": (0x0A3C, 0x0A7C),
            }
            word = status_ops[base][0 if ops[1].strip().upper() == "CCR" else 1]
            value = _int_value(ops[0], labels)
            return word.to_bytes(2, "big") + (value & 0xFFFF).to_bytes(2, "big")
        # MOVE has the destination first, and there the register comes before
        # the mode, the other way round from the source.
        if base in ("MOVE", "MOVEA"):
            src_ea, src_ext = self._ea(ops[0], size, labels)
            dst_ea, dst_ext = self._ea(ops[1], size, labels)
            if base == "MOVEA" and (dst_ea >> 3) != 1:
                raise AsmError("68000 MOVEA needs an address register")
            # MOVE's own size codes, unlike all others
            size_bits = {0: 1, 1: 3, 2: 2}[size]
            word = (size_bits << 12) | ((dst_ea & 7) << 9) | \
                (((dst_ea >> 3) & 7) << 6) | (((src_ea >> 3) & 7) << 3) | \
                (src_ea & 7)
            return word.to_bytes(2, "big") + src_ext + dst_ext
        # ADDQ and SUBQ: 1 to 8, with 8 stored as 0.
        if base in ("ADDQ", "SUBQ"):
            v = _int_value(ops[0], labels)
            if not 1 <= v <= 8:
                raise AsmError("68000 ADDQ/SUBQ immediate out of range")
            ea, ext = self._ea(ops[1], size, labels)
            word = (0x5000 if base == "ADDQ" else 0x5100) | \
                ((v & 7) << 9) | (size << 6) | ea
            return word.to_bytes(2, "big") + ext
        # CALLM and RTM exist on the 68020 only.
        if base == "RTM":
            reg = ops[0].strip().upper()
            if reg in _D68:
                return (0x06C0 | _D68[reg]).to_bytes(2, "big")
            if reg in _A68:
                return (0x06C0 | 8 | _A68[reg]).to_bytes(2, "big")
            raise AsmError("68000 RTM needs Dn or An")
        if base == "CALLM":
            count = _int_value(ops[0].lstrip("#"), labels) & 0xFF
            ea, ext = self._ea(ops[1], 2, labels)
            return (0x06C0 | ea).to_bytes(2, "big") + ext + \
                count.to_bytes(2, "big")
        # ADDX and SUBX: two registers, or two addresses that count down.
        if base in ("ADDX", "SUBX"):
            baseop = 0xD100 if base == "ADDX" else 0x9100
            if size == 3:
                raise AsmError("bad 68000 ADDX/SUBX size")
            m0 = re.fullmatch(r"-\(\s*(A[0-7]|SP)\s*\)", ops[0].strip(), re.I)
            m1 = re.fullmatch(r"-\(\s*(A[0-7]|SP)\s*\)", ops[1].strip(), re.I)
            if m0 and m1:
                ay = _A68[m0.group(1).upper()]
                ax = _A68[m1.group(1).upper()]
                return (baseop | 0x0008 | (size << 6) | (ax << 9) | ay
                        ).to_bytes(2, "big")
            dy = _D68.get(ops[0].strip().upper())
            dx = _D68.get(ops[1].strip().upper())
            if dy is None or dx is None:
                raise AsmError("68000 ADDX/SUBX needs Dn,Dn or -(Ay),-(Ax)")
            return (baseop | (size << 6) | (dx << 9) | dy).to_bytes(2, "big")
        # The arithmetic and logic with one data register. Bit 8 says that the
        # result goes to the other operand.
        if base in ("ADD", "SUB", "CMP", "AND", "OR", "EOR"):
            baseop = {"OR": 0x8000, "SUB": 0x9000, "CMP": 0xB000,
                      "EOR": 0xB100, "AND": 0xC000, "ADD": 0xD000}[base]
            # EOR has only the form that writes to the operand.
            if base == "EOR":
                dn = _D68[ops[0].strip().upper()]
                ea, ext = self._ea(ops[1], size, labels)
                word = baseop | (dn << 9) | (size << 6) | ea
                return word.to_bytes(2, "big") + ext
            if base == "CMP" or self._is_dn(ops[1]):
                ea, ext = self._ea(ops[0], size, labels)
                dn = _D68[ops[1].strip().upper()]
                word = baseop | (dn << 9) | (size << 6) | ea
            else:
                dn = _D68[ops[0].strip().upper()]
                ea, ext = self._ea(ops[1], size, labels)
                word = baseop | 0x0100 | (dn << 9) | (size << 6) | ea
            return word.to_bytes(2, "big") + ext
        # INC and DEC are not Motorola's; they stand for ADDQ and SUBQ with 1.
        if base in ("CLR", "INC", "DEC", "TST"):
            baseop = {"CLR": 0x4200, "INC": 0x5200,
                      "DEC": 0x5300, "TST": 0x4A00}[base]
            ea, ext = self._ea(ops[0], size, labels)
            return (baseop | (size << 6) | ea).to_bytes(2, "big") + ext
        # LEA puts the address itself into a register.
        if base == "LEA":
            an = _A68.get(ops[1].strip().upper())
            if an is None:
                raise AsmError("68000 LEA needs an address register")
            ea, ext = self._ea(ops[0], size, labels)
            return (0x41C0 | (an << 9) | ea).to_bytes(2, "big") + ext
        if base in ("JMP", "JSR"):
            ea, ext = self._ea(ops[0], size, labels)
            word = (0x4EC0 if base == "JMP" else 0x4E80) | ea
            return word.to_bytes(2, "big") + ext
        # The immediate value comes before the operand's extension words.
        if base in ("ADDI", "SUBI", "CMPI", "ANDI", "ORI", "EORI"):
            opmap = {"ORI": 0x0000, "ANDI": 0x0200, "SUBI": 0x0400,
                     "ADDI": 0x0600, "EORI": 0x0A00, "CMPI": 0x0C00}
            ea, ext = self._ea(ops[1], size, labels)
            value = _int_value(ops[0].lstrip("#"), labels)
            imm = (value & 0xFFFFFFFF).to_bytes(4, "big") if size == 2 \
                else (value & 0xFFFF).to_bytes(2, "big")
            return (opmap[base] | (size << 6) | ea).to_bytes(2, "big") + \
                imm + ext
        # To an address register, always all 32 bits of it.
        if base in ("ADDA", "SUBA", "CMPA"):
            if size == 0:
                raise AsmError("68000 ADDA/SUBA/CMPA need .W or .L")
            an = _A68.get(ops[1].strip().upper())
            if an is None:
                raise AsmError("68000 address-register destination expected")
            opmap = {"ADDA": 0xD000, "SUBA": 0x9000, "CMPA": 0xB000}
            ea, ext = self._ea(ops[0], size, labels)
            word = opmap[base] | (an << 9) | ((size - 1) << 8) | 0xC0 | ea
            return word.to_bytes(2, "big") + ext
        # One operand, which is changed in place.
        if base in ("NEG", "NEGX", "NOT"):
            opmap = {"NEGX": 0x4000, "NEG": 0x4400, "NOT": 0x4600}
            ea, ext = self._ea(ops[0], size, labels)
            return (opmap[base] | (size << 6) | ea).to_bytes(2, "big") + ext
        # Exchange the halves of a register.
        if base == "SWAP":
            return (0x4840 | _D68[ops[0].strip().upper()]).to_bytes(2, "big")
        # Extend the sign from byte to word or from word to long.
        if base == "EXT":
            dn = _D68.get(ops[0].strip().upper())
            if dn is None:
                raise AsmError("68000 EXT needs a data register")
            return ((0x4880 if size == 1 else 0x48C0) | dn).to_bytes(2, "big")
        # Exchange two registers. The mode bits say of which kinds.
        if base == "EXG":
            x = ops[0].strip().upper()
            y = ops[1].strip().upper()
            if x in _D68 and y in _D68:
                word = 0xC140 | (_D68[x] << 9) | _D68[y]
            elif x in _A68 and y in _A68:
                word = 0xC148 | (_A68[x] << 9) | _A68[y]
            elif x in _D68 and y in _A68:
                word = 0xC188 | (_D68[x] << 9) | _A68[y]
            elif x in _A68 and y in _D68:
                word = 0xC188 | (_D68[y] << 9) | _A68[x]
            else:
                raise AsmError("bad 68000 EXG operands")
            return word.to_bytes(2, "big")
        # The long divisions of the 68020 with a remainder of its own.
        if base in ("DIVUL", "DIVSL"):
            if size != 2:
                raise AsmError("68000 DIVUL/DIVSL need .L")
            spec = ops[1].strip().upper()
            if ":" not in spec:
                raise AsmError("68000 DIVUL/DIVSL need Dr:Dq")
            dr_s, dq_s = spec.split(":", 1)
            dr = _D68.get(dr_s)
            dq = _D68.get(dq_s)
            if dr is None or dq is None:
                raise AsmError("68000 DIVUL/DIVSL need data registers")
            signed = 0x0800 if base == "DIVSL" else 0
            ea, ext = self._ea(ops[0], 2, labels)
            extword = (dq << 12) | signed | dr
            return (0x4C40 | ea).to_bytes(2, "big") + ext + \
                extword.to_bytes(2, "big")
        # The long multiplications and divisions. With two registers the
        # product or the dividend has 64 bits, which is what 0400 says.
        if base in ("MULU", "MULS", "DIVU", "DIVS") and size == 2:
            signed = 0x0800 if base in ("MULS", "DIVS") else 0
            ea, ext = self._ea(ops[0], 2, labels)
            if base in ("MULU", "MULS"):
                spec = ops[1].strip().upper()
                if ":" in spec:
                    hi_s, lo_s = spec.split(":", 1)
                    hi = _D68.get(hi_s)
                    lo = _D68.get(lo_s)
                    if hi is None or lo is None:
                        raise AsmError("68000 MUL.L needs Dh:Dl")
                    extword = (lo << 12) | signed | 0x0400 | hi
                else:
                    lo = _D68.get(spec)
                    if lo is None:
                        raise AsmError("68000 MUL.L needs a data register")
                    extword = (lo << 12) | signed
                return (0x4C00 | ea).to_bytes(2, "big") + ext + \
                    extword.to_bytes(2, "big")
            # Division: remainder and quotient.
            spec = ops[1].strip().upper()
            if ":" in spec:
                dr_s, dq_s = spec.split(":", 1)
                dr = _D68.get(dr_s)
                dq = _D68.get(dq_s)
                if dr is None or dq is None:
                    raise AsmError("68000 DIV.L needs Dr:Dq")
                extword = (dq << 12) | signed | 0x0400 | dr
            else:
                dq = _D68.get(spec)
                if dq is None:
                    raise AsmError("68000 DIV.L needs a data register")
                extword = (dq << 12) | signed
            return (0x4C40 | ea).to_bytes(2, "big") + ext + \
                extword.to_bytes(2, "big")
        # The short forms that every model has.
        if base in ("MULU", "MULS", "DIVU", "DIVS"):
            dn = _D68.get(ops[1].strip().upper())
            if dn is None:
                raise AsmError("68000 MUL/DIV needs a data register")
            opmap = {"DIVU": 0x80C0, "DIVS": 0x81C0,
                     "MULU": 0xC0C0, "MULS": 0xC1C0}
            ea, ext = self._ea(ops[0], 1, labels)
            return (opmap[base] | (dn << 9) | ea).to_bytes(2, "big") + ext
        # LINK makes a stack frame.
        if base == "LINK":
            an_link = _A68.get(ops[0].strip().upper())
            if an_link is None:
                raise AsmError("68000 LINK needs an address register")
            disp_link = _int_value(ops[1].lstrip("#"), labels)
            if size == 2:
                return (0x4808 | an_link).to_bytes(2, "big") + \
                    (disp_link & 0xFFFFFFFF).to_bytes(4, "big")
            return (0x4E50 | an_link).to_bytes(2, "big") + \
                (disp_link & 0xFFFF).to_bytes(2, "big")
        if base == "UNLK":
            an = _A68.get(ops[0].strip().upper())
            if an is None:
                raise AsmError("68000 UNLK needs an address register")
            return (0x4E58 | an).to_bytes(2, "big")
        if base == "PEA":
            ea, ext = self._ea(ops[0], 2, labels)
            return (0x4840 | ea).to_bytes(2, "big") + ext
        # Shifts and rotations. In memory always a word and by one place.
        if base in ("ASL", "ASR", "LSL", "LSR", "ROL", "ROR",
                    "ROXL", "ROXR"):
            if len(ops) == 1:
                ea, ext = self._ea(ops[0], 1, labels)
                index = {"ASR": 0, "ASL": 1, "LSR": 2, "LSL": 3,
                         "ROXR": 4, "ROXL": 5, "ROR": 6, "ROL": 7}[base]
                return (0xE0C0 | (index << 8) | ea).to_bytes(2, "big") + ext
            src = ops[0].strip()
            dn = _D68.get(ops[1].strip().upper())
            if dn is None:
                raise AsmError("68000 shift needs a data register")
            # The count is a number from 1 to 8 or a data register.
            if src.startswith("#"):
                count = _int_value(src[1:], labels)
                if not 1 <= count <= 8:
                    raise AsmError("68000 shift count out of range")
                field = count & 7
                ir = 0
            else:
                reg_shift = _D68.get(src.upper())
                if reg_shift is None:
                    raise AsmError("bad 68000 shift count")
                field = reg_shift
                ir = 1
            # The kind: arithmetic, logical, through X, or a plain rotation.
            if base.startswith("ROX"):
                typ = 2
            elif base.startswith("RO"):
                typ = 3
            elif base.startswith("LS"):
                typ = 1
            else:
                typ = 0
            direction = 1 if base.endswith("L") else 0
            word = (0xE000 | (field << 9) | (direction << 8) |
                    (size << 6) | (ir << 5) | (typ << 3) | dn)
            return word.to_bytes(2, "big")
        # One bit. A fixed bit number is in a second word, otherwise it is in
        # a data register.
        if base in ("BTST", "BCHG", "BCLR", "BSET"):
            opmap = {"BTST": 0x0100, "BCHG": 0x0140,
                     "BCLR": 0x0180, "BSET": 0x01C0}
            if ops[0].startswith("#"):
                bit = _int_value(ops[0][1:], labels) & 0xFF
                ea, ext = self._ea(ops[1], 0, labels)
                static = {"BTST": 0x0800, "BCHG": 0x0840,
                          "BCLR": 0x0880, "BSET": 0x08C0}[base]
                return (static | ea).to_bytes(2, "big") + \
                    (bit & 0xFFFF).to_bytes(2, "big") + ext
            dn = _D68.get(ops[0].strip().upper())
            if dn is None:
                raise AsmError("68000 bit op needs Dn or #n")
            ea, ext = self._ea(ops[1], 0, labels)
            return (opmap[base] | (dn << 9) | ea).to_bytes(2, "big") + ext
        # Sets a byte to all ones or to zero, from a condition.
        if base in ("ST", "SF", "SHI", "SLS", "SCC", "SCS", "SNE",
                    "SEQ", "SVC", "SVS", "SPL", "SMI", "SGE", "SLT",
                    "SGT", "SLE"):
            cond = {"ST": 0, "SF": 1, "SHI": 2, "SLS": 3, "SCC": 4,
                    "SCS": 5, "SNE": 6, "SEQ": 7, "SVC": 8, "SVS": 9,
                    "SPL": 10, "SMI": 11, "SGE": 12, "SLT": 13,
                    "SGT": 14, "SLE": 15}[base]
            ea, ext = self._ea(ops[0], 0, labels)
            return (0x50C0 | (cond << 8) | ea).to_bytes(2, "big") + ext
        if base == "TAS":
            ea, ext = self._ea(ops[0], 0, labels)
            return (0x4AC0 | ea).to_bytes(2, "big") + ext
        if base == "TRAPV":
            return b"\x4E\x76"
        if base == "RESET":
            return b"\x4E\x70"
        if base == "RTE":
            return b"\x4E\x73"
        if base == "ILLEGAL":
            return b"\x4A\xFC"
        # STOP loads the status register and waits for an interrupt.
        if base == "STOP":
            return b"\x4E\x72" + \
                (_int_value(ops[0].lstrip("#"), labels) & 0xFFFF).to_bytes(2, "big")
        # Decimal arithmetic on registers or on addresses that count down.
        if base in ("ABCD", "SBCD"):
            bcdop = 0xC100 if base == "ABCD" else 0x8100
            if ops[0].upper().startswith("-("):
                ay = _A68[ops[0].strip().upper()[2:-1]]
                ax = _A68[ops[1].strip().upper()[2:-1]]
                return (bcdop | 0x08 | (ax << 9) | ay).to_bytes(2, "big")
            dy = _D68[ops[0].strip().upper()]
            dx = _D68[ops[1].strip().upper()]
            return (bcdop | (dx << 9) | dy).to_bytes(2, "big")
        if base == "NBCD":
            ea, ext = self._ea(ops[0], 0, labels)
            return (0x4800 | ea).to_bytes(2, "big") + ext
        # Compare two places in memory and count both addresses up.
        if base == "CMPM":
            ay = _A68[ops[0].strip().upper()[1:-2]]
            ax = _A68[ops[1].strip().upper()[1:-2]]
            return (0xB108 | (size << 6) | (ax << 9) | ay).to_bytes(2, "big")
        # MOVEM: work out on which side the register list is.
        if base == "MOVEM":
            if ops[0].upper().startswith(("D", "A")) and \
                    not ops[0].startswith("(") and not ops[0].startswith("-"):
                regs = ops[0]
                ea_text = ops[1]
                direction = 0
            else:
                regs = ops[1]
                ea_text = ops[0]
                direction = 1
            reverse = ea_text.strip().startswith("-(")
            mask = self._regmask(regs, reverse)
            ea, ext = self._ea(ea_text, size, labels)
            word = ((0x4C80 if direction else 0x4880) |
                    (1 if size == 2 else 0) << 6 | ea)
            return word.to_bytes(2, "big") + mask.to_bytes(2, "big") + ext
        # MOVE16 copies a line of sixteen bytes. There are five forms.
        if base == "MOVE16":
            src, dst = ops[0].strip(), ops[1].strip()

            def move16_abs(text: str) -> int:
                """The value of an absolute address, with or without
                brackets."""
                m = re.fullmatch(
                    r"\(\s*(\$[0-9A-Fa-f]+|0x[0-9A-Fa-f]+)\s*\)\.L",
                    text.strip(), re.I)
                return _int_value(m.group(1) if m else text, labels)

            post_s = re.fullmatch(r"\(\s*(A[0-7])\s*\)\+", src, re.I)
            post_d = re.fullmatch(r"\(\s*(A[0-7])\s*\)\+", dst, re.I)
            ind_s = re.fullmatch(r"\(\s*(A[0-7])\s*\)", src, re.I)
            ind_d = re.fullmatch(r"\(\s*(A[0-7])\s*\)", dst, re.I)
            if post_s and post_d:
                ax = _A68[post_s.group(1).upper()]
                ay = _A68[post_d.group(1).upper()]
                return (0xF620 | ax).to_bytes(2, "big") + \
                    (0x8000 | (ay << 12)).to_bytes(2, "big")
            if post_s:
                ax = _A68[post_s.group(1).upper()]
                addr = move16_abs(dst)
                return (0xF600 | ax).to_bytes(2, "big") + \
                    (addr & 0xFFFFFFFF).to_bytes(4, "big")
            if post_d:
                ay = _A68[post_d.group(1).upper()]
                addr = move16_abs(src)
                return (0xF608 | ay).to_bytes(2, "big") + \
                    (addr & 0xFFFFFFFF).to_bytes(4, "big")
            if ind_s:
                ax = _A68[ind_s.group(1).upper()]
                addr = move16_abs(dst)
                return (0xF610 | ax).to_bytes(2, "big") + \
                    (addr & 0xFFFFFFFF).to_bytes(4, "big")
            if ind_d:
                ay = _A68[ind_d.group(1).upper()]
                addr = move16_abs(src)
                return (0xF618 | ay).to_bytes(2, "big") + \
                    (addr & 0xFFFFFFFF).to_bytes(4, "big")
            raise AsmError("bad 68000 MOVE16 operands")
        # The caches of the 68040: which one, and whether a line, a page or
        # all.
        if base in ("CINVA", "CINVL", "CINVP",
                    "CPUSHA", "CPUSHL", "CPUSHP"):
            if base.endswith("A"):
                if len(ops) != 1:
                    raise AsmError("68000 cache-all needs one selector")
                cache_reg = 0
            else:
                if len(ops) != 2:
                    raise AsmError("68000 cache line/page needs cache,(An)")
                m = re.fullmatch(r"\(\s*(A[0-7]|SP)\s*\)",
                                 ops[1].strip(), re.I)
                if not m:
                    raise AsmError("68000 cache line/page needs (An)")
                cache_reg = _A68[m.group(1).upper()]
            ctext = ops[0].strip()
            if ctext.startswith("#"):
                cache_sel = _int_value(ctext[1:], labels)
            else:
                cache_sel = _M68K_CACHE.get(ctext.upper(), -1)
            if not 0 <= cache_sel <= 3:
                raise AsmError("bad 68000 cache selector")
            scope_bits = {"A": 3, "L": 1, "P": 2}[base[-1]]
            cache_opb = 0xF400 if base.startswith("CINV") else 0xF420
            return (cache_opb | (cache_sel << 6) |
                    (scope_bits << 3) | cache_reg).to_bytes(2, "big")
        # The 68851's own instructions with a condition.
        if self.copro == "68851":
            # A branch.
            if base in _M68K_PBCC:
                if len(ops) != 1:
                    raise AsmError("68000 PBcc needs one target")
                cond = _M68K_PBCC[base]
                off = _int_value(ops[0], labels) - (pc + 2)
                if size == 2:
                    return (0xF0C0 | cond).to_bytes(2, "big") + \
                        (off & 0xFFFFFFFF).to_bytes(4, "big")
                if not -32768 <= off <= 32767:
                    raise AsmError("68000 PBcc out of range")
                return (0xF080 | cond).to_bytes(2, "big") + \
                    (off & 0xFFFF).to_bytes(2, "big")
            # A loop.
            if base in _M68K_PDBCC:
                if len(ops) != 2:
                    raise AsmError("68000 PDBcc needs Dn,label")
                dn = _D68.get(ops[0].strip().upper())
                if dn is None:
                    raise AsmError("68000 PDBcc needs a data register")
                off = _int_value(ops[1], labels) - (pc + 2)
                if not -32768 <= off <= 32767:
                    raise AsmError("68000 PDBcc out of range")
                return (0xF048 | dn).to_bytes(2, "big") + \
                    _M68K_PDBCC[base].to_bytes(2, "big") + \
                    (off & 0xFFFF).to_bytes(2, "big")
            # Setting a byte.
            if base in _M68K_PSCC:
                if len(ops) != 1:
                    raise AsmError("68000 PScc needs one EA")
                ea, ext = self._ea(ops[0], 0, labels)
                if (ea >> 3) & 7 == 1:
                    raise AsmError("68000 PScc cannot write an Aregister")
                return (0xF040 | ea).to_bytes(2, "big") + \
                    _M68K_PSCC[base].to_bytes(2, "big") + ext
            # A trap, with an operand of no, two or four bytes.
            if base in _M68K_PTRAPCC:
                cond = _M68K_PTRAPCC[base]
                if not ops:
                    return (0xF07C).to_bytes(2, "big") + \
                        cond.to_bytes(2, "big")
                if size == 1:
                    value = _int_value(ops[0].lstrip("#"), labels) & 0xFFFF
                    return b"\xF0\x7A" + cond.to_bytes(2, "big") + \
                        value.to_bytes(2, "big")
                if size == 2:
                    value = _int_value(ops[0].lstrip("#"), labels) & 0xFFFFFFFF
                    return b"\xF0\x7B" + cond.to_bytes(2, "big") + \
                        value.to_bytes(4, "big")
                raise AsmError("68000 PTRAPcc needs .W or .L")
        # Save or restore the state of the MMU chip.
        if base in ("PSAVE", "PRESTORE"):
            if len(ops) != 1:
                raise AsmError("68000 PSAVE/PRESTORE needs one EA")
            ea, ext = self._mmu_ea(ops[0], 4, labels)
            opb = 0xF100 if base == "PSAVE" else 0xF140
            return (opb | ea).to_bytes(2, "big") + ext
        # PFLUSHR takes a root pointer from memory and clears what belongs to
        # it.
        if base == "PFLUSHR":
            if len(ops) != 1:
                raise AsmError("68000 PFLUSHR needs one EA")
            ea, ext = self._mmu_ea(ops[0], 4, labels)
            return (0xF000 | ea).to_bytes(2, "big") + \
                b"\xA0\x00" + ext
        # PFLUSHS clears shared entries as well.
        if base == "PFLUSHS" and len(ops) in (2, 3):
            fc = self._mmu_fc(ops[0], labels)
            mask = _int_value(ops[1].lstrip("#"), labels)
            if not 0 <= mask <= 7:
                raise AsmError("bad 68000 PFLUSHS mask")
            if len(ops) == 3:
                ea, ext = self._mmu_ea(ops[2], 4, labels)
                cmd = 0x3C00 | (mask << 5) | fc
                return (0xF000 | ea).to_bytes(2, "big") + \
                    cmd.to_bytes(2, "big") + ext
            return b"\xF0\x00" + (0x3400 | (mask << 5) | fc).to_bytes(
                2, "big")
        # PVALID checks the access level of a pointer against VAL or a
        # register.
        if base == "PVALID":
            if len(ops) != 2:
                raise AsmError("68000 PVALID needs VAL/An,<ea>")
            source = ops[0].strip().upper()
            if source in _A68:
                cmd = 0x2C00 | _A68[source]
            elif source == "VAL":
                cmd = 0x2800
            else:
                raise AsmError("bad 68000 PVALID source")
            ea, ext = self._mmu_ea(ops[1], 4, labels)
            return (0xF000 | ea).to_bytes(2, "big") + \
                cmd.to_bytes(2, "big") + ext
        # PFLUSH as the 68851 and the 68030 have it, with a function code, a
        # mask and perhaps an address.
        if base == "PFLUSH" and len(ops) in (2, 3):
            fc = self._mmu_fc(ops[0], labels)
            mask = _int_value(ops[1].lstrip("#"), labels)
            if not 0 <= mask <= 7:
                raise AsmError("bad 68000 PFLUSH mask")
            if len(ops) == 3:
                ea, ext = self._mmu_ea(ops[2], 4, labels)
                cmd = 0x3800 | (mask << 5) | fc
                return (0xF000 | ea).to_bytes(2, "big") + \
                    cmd.to_bytes(2, "big") + ext
            cmd = 0x3000 | (mask << 5) | fc
            return b"\xF0\x00" + cmd.to_bytes(2, "big")
        # PFLUSH as the 68040 has it.
        if base in ("PFLUSHA", "PFLUSHAN", "PFLUSH", "PFLUSHN"):
            if base in ("PFLUSHA", "PFLUSHAN"):
                if ops:
                    raise AsmError("68000 PFLUSH-all takes no operands")
                flush_word = 0xF518 if base == "PFLUSHA" else 0xF510
                return flush_word.to_bytes(2, "big")
            if len(ops) != 1:
                raise AsmError("68000 PFLUSH needs (An)")
            m = re.fullmatch(r"\(\s*(A[0-7]|SP)\s*\)",
                             ops[0].strip(), re.I)
            if not m:
                raise AsmError("68000 PFLUSH needs (An)")
            cache_reg = _A68[m.group(1).upper()]
            flush_word = (0xF508 if base == "PFLUSH" else 0xF500) | \
                cache_reg
            return flush_word.to_bytes(2, "big")
        # PTEST: with a level it is the 68030's form, which looks up the
        # tables, and otherwise the 68040's.
        if base in ("PTESTR", "PTESTW"):
            if len(ops) >= 3:
                fc = self._mmu_fc(ops[0], labels)
                level = _int_value(ops[2].lstrip("#"), labels)
                if not 0 <= level <= 7:
                    raise AsmError("bad 68000 PTEST level")
                ea, ext = self._mmu_ea(ops[1], 4, labels)
                areg = -1
                if len(ops) == 4:
                    areg_name = ops[3].strip().upper()
                    if areg_name not in _A68:
                        raise AsmError("bad 68000 PTEST address register")
                    areg = _A68[areg_name]
                cmd = 0x8000 | (level << 10) | \
                    ((1 if base == "PTESTR" else 0) << 9)
                if areg >= 0:
                    cmd |= 0x100 | (areg << 5)
                cmd |= fc
                return (0xF000 | ea).to_bytes(2, "big") + \
                    cmd.to_bytes(2, "big") + ext
            if len(ops) != 1:
                raise AsmError("68000 PTEST needs (An) or fc,<ea>,#level[,An]")
            m = re.fullmatch(r"\(\s*(A[0-7]|SP)\s*\)",
                             ops[0].strip(), re.I)
            if not m:
                raise AsmError("68000 PTEST needs (An)")
            cache_reg = _A68[m.group(1).upper()]
            ptest_word = (0xF568 if base == "PTESTR" else 0xF548) | \
                cache_reg
            return ptest_word.to_bytes(2, "big")
        # PMOVE between a register of the MMU and memory. The FD form does not
        # clear the translation cache.
        if base in ("PMOVE", "PMOVEFD"):
            if len(ops) != 2:
                raise AsmError("68000 PMOVE needs two operands")
            op0 = ops[0].strip().upper()
            op1 = ops[1].strip().upper()
            if op1 in _M68K_MMU_REGS:
                mmu, size = _M68K_MMU_REGS[op1]
                read = False
                ea_text = ops[0]
            elif op0 in _M68K_MMU_REGS:
                mmu, size = _M68K_MMU_REGS[op0]
                read = True
                ea_text = ops[1]
            else:
                raise AsmError("68000 PMOVE needs an MMU register")
            ea, ext = self._mmu_ea(ea_text, size, labels)
            fd = 1 if base == "PMOVEFD" else 0
            if read and fd:
                raise AsmError("PMOVEFD is only valid for writes")
            if fd and mmu == 0x18:
                raise AsmError("PMOVEFD cannot target MMUSR")
            cmd = (mmu << 10) | ((1 if read else 0) << 9) | (fd << 8)
            return (0xF000 | ea).to_bytes(2, "big") + \
                cmd.to_bytes(2, "big") + ext
        # PLOAD fills an entry of the translation cache in advance.
        if base in ("PLOADR", "PLOADW"):
            if len(ops) != 2:
                raise AsmError("68000 PLOAD needs fc,<ea>")
            fc_text = ops[0].strip().upper()
            if fc_text in ("SFC", "DFC"):
                fc = 0 if fc_text == "SFC" else 1
            elif fc_text.startswith("#"):
                fc = 0x10 | (_int_value(fc_text[1:], labels) & 7)
            elif fc_text in _D68:
                fc = 0x08 | _D68[fc_text]
            else:
                raise AsmError("bad 68000 PLOAD function code")
            ea, ext = self._mmu_ea(ops[1], 4, labels)
            cmd = 0x2000 | ((1 if base == "PLOADR" else 0) << 9) | fc
            return (0xF000 | ea).to_bytes(2, "big") + \
                cmd.to_bytes(2, "big") + ext
        # The branches. The distance counts from the word after the opcode. A
        # byte is part of the opcode; FF there announces a long, and 00 a
        # word.
        if base in _B68:
            cc = _B68[base]
            off = _int_value(ops[0], labels) - (pc + 2)
            upper = mn.upper()
            if upper.endswith(".W"):
                if not -32768 <= off <= 32767:
                    raise AsmError("68000 branch out of range")
                return (0x6000 | (cc << 8)).to_bytes(2, "big") + \
                    (off & 0xFFFF).to_bytes(2, "big")
            if upper.endswith(".L"):
                return (0x6000 | (cc << 8) | 0xFF).to_bytes(2, "big") + \
                    (off & 0xFFFFFFFF).to_bytes(4, "big")
            if not -128 <= off <= 127:
                raise AsmError("68000 branch out of range")
            return ((0x6000 | (cc << 8) | (off & 0xFF))).to_bytes(2, "big")
        # The loop instruction: count a register down and branch.
        if base in _DB68:
            dn = _D68.get(ops[0].strip().upper())
            if dn is None:
                raise AsmError("68000 DBcc needs a data register")
            off = _int_value(ops[1], labels) - (pc + 2)
            if not -32768 <= off <= 32767:
                raise AsmError("68000 DBcc out of range")
            word = 0x50C8 | (_DB68[base] << 8) | dn
            return word.to_bytes(2, "big") + (off & 0xFFFF).to_bytes(2, "big")
        raise AsmError("unknown 68000 instruction %s" % mn)



