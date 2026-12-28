"""Two-pass assembler driver shared by the lisa_emu assembler backends.

Backend modules provide ``_size`` and ``_encode`` hooks; this module owns
label collection, directive sizing, the two passes, and the per-instruction
state used by variable-width CPUs such as the 65816.
"""
from __future__ import annotations

import copy
import re
from typing import Any, Literal, cast

from ..defs import AsmError





def _clean(line: str) -> str:
    """A source line without its comment, which starts at a semicolon."""
    return line.split(";", 1)[0].rstrip()


def _split_operands(text: str) -> list[str]:
    """Cuts the operands at the commas, but not at those inside brackets of
    any kind, so that "8(A0,D1.W)" stays one operand."""
    out: list[str] = []
    depth = 0
    cur = ""
    for ch in text:
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        if ch == "," and depth == 0:
            out.append(cur.strip())
            cur = ""
        else:
            cur += ch
    if cur.strip():
        out.append(cur.strip())
    return out


# A name with a colon at the start of the line, and what follows it.
_LABEL_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_{}$%]*):\s*(.*)$")


def _int_value(expr: str, labels: dict[str, int]) -> int:
    """The value of a simple expression: a label, a label plus or minus a
    number, or a number: $ or & and 0x for hexadecimal, % for binary,
    otherwise decimal. A # in front is ignored. Labels are kept in
    capitals."""
    s = expr.strip()
    if s.startswith("#"):
        s = s[1:].strip()
    if not s:
        raise AsmError("missing operand")
    if s.upper() in labels:
        return labels[s.upper()]
    # label +/- decimal offset
    m = re.fullmatch(r"([A-Za-z_][A-Za-z0-9_]*)([+-]\d+)?", s)
    if m:
        base = labels.get(m.group(1).upper())
        if base is None:
            raise AsmError("undefined label %r" % m.group(1))
        if m.group(2):
            return base + int(m.group(2))
        return base
    try:
        if s.startswith("$") or s.startswith("&"):
            return int(s[1:], 16)
        if s.lower().startswith("0x"):
            return int(s, 16)
        if s.startswith("%"):
            return int(s[1:], 2)
        return int(s, 0)
    except ValueError:
        raise AsmError("bad operand %r" % expr) from None


def _word(v: int) -> bytes:
    """Two bytes, the low one first."""
    return bytes([v & 0xFF, (v >> 8) & 0xFF])


def _be16(v: int) -> bytes:
    """Two bytes, the high one first, as the 68000 has them."""
    return bytes([(v >> 8) & 0xFF, v & 0xFF])


def _combine_index(ops: list[str], allow_indirect: bool = False) -> list[str]:
    """Fold ``addr,X`` / ``addr,Y`` split by the generic operand parser."""
    if len(ops) == 2 and ops[1].upper() in ("X", "Y"):
        if not allow_indirect or not ops[0].startswith("("):
            return [ops[0] + "," + ops[1]]
    return ops


def _m6800_mode(op: str) -> str:
    """Which addressing mode of an 8-bit processor of the 6800 family an
    operand is."""
    s = op.strip()
    if s.startswith("#"):
        return "imm"
    if s.upper().endswith(",X"):
        return "idx"
    try:
        v = _int_value(s, {})
        if 0 <= v <= 0xFF:
            return "dir"
    except AsmError:
        pass
    return "ext"






class _AnyLabels(dict):
    """Placeholder labels used while sizing, before label values exist."""

    def __contains__(self, key: object) -> bool:
        """Every possible name counts as known."""
        return bool(re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", str(key)))

    def __getitem__(self, key: object) -> int:
        """Its value does not matter as long as only the length is wanted."""
        return 0

    def get(self, key: object, default: object = None) -> int:
        """The same for the other way of asking."""
        return 0


# The data directives under their several names, and how many bytes one value
# takes.
_DATA_WIDTHS = {
    "DB": 1, ".BYTE": 1, "BYTE": 1,
    "DW": 2, ".WORD": 2, "WORD": 2,
    "DD": 4, ".DWORD": 4, "DWORD": 4,
    "DL": 4, ".LONG": 4, "LONG": 4,
}


class Assembler:
    """Two-pass assembler driver shared by all CPU backends."""

    # A backend is a subclass that says how long an instruction is and what
    # bytes it becomes. The first pass finds out where every label is, and the
    # second then knows all of them, so that a jump can go forwards too.
    endian: str = "little"              # of the data directives

    def _initial_state(self) -> Any:
        """What a backend has to remember from one line to the next. None
        here."""
        return None

    def _normalize(self, mn: str, ops: list[str], state: Any) -> list[str]:
        """A chance to bring the operands into another form first."""
        return ops

    def _before_size(self, mn: str, ops: list[str], state: Any,
                     labels: dict[str, int]) -> Any:
        """A chance to change the state before a line is measured."""
        return state

    def _size(self, mn: str, ops: list[str]) -> int:
        """The length of an instruction in bytes. Every backend has its
        own."""
        raise NotImplementedError

    def _encode(self, mn: str, ops: list[str], pc: int,
                labels: dict[str, int]) -> bytes:
        """The bytes of an instruction. Every backend has its own."""
        raise NotImplementedError

    def _line_size(self, mn: str, ops: list[str], state: Any) -> int:
        """Like _size, for backends that need the state."""
        return self._size(mn, ops)

    def _line_encode(self, mn: str, ops: list[str], pc: int,
                     labels: dict[str, int], state: Any) -> bytes:
        """Like _encode, for backends that need the state."""
        return self._encode(mn, ops, pc, labels)

    def _data_size(self, mn: str, ops: list[str]) -> int | None:
        """The length of a data directive, or None when it is not one."""
        width = _DATA_WIDTHS.get(mn)
        return None if width is None else width * len(ops)

    def _data_bytes(self, mn: str, ops: list[str],
                    labels: dict[str, int]) -> bytes | None:
        """The bytes of a data directive, or None when it is not one."""
        width = _DATA_WIDTHS.get(mn)
        if width is None:
            return None
        mask = (1 << (8 * width)) - 1
        return b"".join(
            (_int_value(x, labels) & mask).to_bytes(
                width, cast(Literal["little", "big"], self.endian))
            for x in ops)

    def assemble(self, lines: list[str], origin: int) -> tuple[bytes, int, dict]:
        """Assembles a list of lines for the address origin. Returns the
        bytes, the length, and the labels with their addresses. An error
        carries the number and the text of the line it is about."""
        labels: dict[str, int] = {}
        pc = origin
        parsed: list[tuple[int, str, list[str], Any, str, int]] = []
        state = self._initial_state()
        for idx, raw in enumerate(lines):
            # The first pass: labels, and the length of each line.
            line = _clean(raw).strip()
            if not line or line.upper().startswith("OPT"):
                continue
            m = _LABEL_RE.match(line)
            if m:
                labels[m.group(1).upper()] = pc
                line = m.group(2).strip()
                if not line:
                    continue
            parts = line.split(None, 1)
            mn = parts[0].upper()
            ops = _split_operands(parts[1]) if len(parts) > 1 else []
            ops = self._normalize(mn, ops, state)
            state = self._before_size(mn, ops, state, labels)
            # The second pass has to see the state as it was at this line.
            saved = copy.copy(state)
            try:
                dsize = self._data_size(mn, ops)
                size = dsize if dsize is not None else \
                    self._line_size(mn, ops, saved)
            except AsmError as e:
                if e.index is None:
                    e.index = idx
                    e.source = line
                raise
            parsed.append((pc, mn, ops, saved, line, idx))
            pc += size
        # The second pass: the bytes.
        out = bytearray()
        for pc, mn, ops, saved, source, idx in parsed:
            try:
                data = self._data_bytes(mn, ops, labels)
                if data is not None:
                    out.extend(data)
                else:
                    out.extend(self._line_encode(mn, ops, pc, labels, saved))
            except AsmError as e:
                if e.index is None:
                    e.index = idx
                    e.source = source
                raise
        return bytes(out), origin + len(out), labels
