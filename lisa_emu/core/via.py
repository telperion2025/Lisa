"""Minimal VIA6522 stub (M2/M3 scaffold)."""
from __future__ import annotations

class VIA6522:
    def __init__(self, name: str = "VIA"):
        self.name = name
        self.regs = [0] * 16
        self.ddr_a = 0
        self.ddr_b = 0
        self.orb = 0
        self.ora = 0
        self.irb_in = 0
        self.ira_in = 0

    def read(self, reg: int) -> int:
        reg &= 0xF
        if reg == 0:  # ORB/IRB
            return (self.orb & self.ddr_b) | (self.irb_in & (~self.ddr_b & 0xFF))
        if reg == 1:  # ORA/IRA
            return (self.ora & self.ddr_a) | (self.ira_in & (~self.ddr_a & 0xFF))
        if reg == 2:
            return self.ddr_b
        if reg == 3:
            return self.ddr_a
        return self.regs[reg] & 0xFF

    def write(self, reg: int, value: int) -> None:
        reg &= 0xF
        value &= 0xFF
        self.regs[reg] = value
        if reg == 0:
            self.orb = value
        elif reg == 1:
            self.ora = value
        elif reg == 2:
            self.ddr_b = value
        elif reg == 3:
            self.ddr_a = value


class LisaIO:
    """Minimal Lisa IO dispatch for discovered physical addresses."""

    def __init__(self):
        self.via1 = VIA6522("VIA1")
        self.via2 = VIA6522("VIA2")
        # [TBD] Provisional input defaults so ROM POST can progress past
        # hardware-wait loops. Bit meanings need confirmation from schematics.
        # ROM H polls VIA1 IRB bit 6 (phys 0xD901, logical 0xFCD901).
        self.via1.irb_in = 0x40
        self.log = []
        self.log_limit = 500

    def _decode_via(self, phys: int):
        # ROM-observed VIA access: logical 0xFCD901 -> phys 0xD901 with SORG=0, stride 8
        # OS source: VIA1=IOSpace+(D101|D801)=0xFCDD01, VIA2=0xFCDD81 (logical).
        # With SORG=0 these become phys 0xDD01/0xDD81. Support both windows.
        for base, via in ((0x000D901, self.via1), (0x00FCD901, self.via1),
                          (0x000DD01, self.via1), (0x00FCDD01, self.via1),
                          (0x000DD81, self.via2), (0x00FCDD81, self.via2)):
            delta = phys - base
            if 0 <= delta <= 15*8 and delta % 8 == 0:
                return via, delta // 8
        return None, None

    def _is_io_space(self, phys: int) -> bool:
        # [TBD] With seg126 SORG=0, logical 0xFCxxxx maps to physical 0x0Cxxxx.
        # Treat 0x0C000-0x0FFFF as Lisa I/O window to avoid RAM aliasing.
        # Do NOT blanket-catch 0xFC0000-0xFFFFFF: that range includes ROM
        # (0xFE0000) and control-port/MMU decode handled elsewhere.
        return 0x000C000 <= phys <= 0x000FFFF

    def read(self, phys: int, n: int):
        via, reg = self._decode_via(phys)
        if via is not None:
            v = via.read(reg)
            if len(self.log) < self.log_limit:
                self.log.append(("R", hex(phys), via.name, reg, hex(v)))
            return v
        if self._is_io_space(phys):
            if len(self.log) < self.log_limit:
                self.log.append(("R", hex(phys), "IO", None, "0x0"))
            return 0
        return None

    def write(self, phys: int, n: int, value: int) -> bool:
        via, reg = self._decode_via(phys)
        if via is not None:
            via.write(reg, value)
            if len(self.log) < self.log_limit:
                self.log.append(("W", hex(phys), via.name, reg, hex(value & 0xFF)))
            return True
        if self._is_io_space(phys):
            if len(self.log) < self.log_limit:
                self.log.append(("W", hex(phys), "IO", None, hex(value & 0xFF)))
            return True
        return False
