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
        # IFR/IER minimal model (6522). Bits: 0=CA2 1=CA1 2=SR 3=CB2 4=CB1 5=T2 6=T1 7=IRQ
        self.ifr = 0
        self.ier = 0
        # Optional input byte queue (used to model COPS->VIA2 serial/parallel byte delivery).
        # When non-empty, the next byte is surfaced in IRA and IFR bit 1 (CA1) is asserted.
        self.input_queue: list[int] = []

    def _refresh_input_queue(self) -> None:
        # [TBD] Real COPS uses SIO/handshake lines (lisacop.txt says "so goes to ca1").
        # This is a minimal byte-delivery shim for ROM polling loops.
        if self.input_queue and not (self.ifr & 0x02):
            self.ira_in = self.input_queue.pop(0) & 0xFF
            self.ifr |= 0x02  # CA1 pending

    def read(self, reg: int) -> int:
        reg &= 0xF
        if reg == 0:  # ORB/IRB
            v = (self.orb & self.ddr_b) | (self.irb_in & (~self.ddr_b & 0xFF))
            # Reading port B clears CB1/CB2 flags in real 6522 (TBD: PCR modes).
            self.ifr &= ~0x18
            return v
        if reg == 1:  # ORA/IRA
            # Direct data queue mode (used for Profile/parallel byte reads via VIA1 reg1).
            # [TBD] Real hardware uses handshakes; this is a minimal bring-up shim.
            if getattr(self, "direct_input", False) and self.input_queue:
                return self.input_queue.pop(0) & 0xFF
            self._refresh_input_queue()
            # [TBD] Lisa COPS data is read by ROM H at VIA2 reg1. DDRA is observed
            # as 0xFF (output) in ROM init, but COPS is an external source; real
            # wiring needs schematic confirmation. For queued COPS bytes, return
            # the latched input regardless of DDR.
            if self.input_queue is not None and (self.ifr & 0x02):
                v = self.ira_in & 0xFF
            else:
                v = (self.ora & self.ddr_a) | (self.ira_in & (~self.ddr_a & 0xFF))
            # Reading port A clears CA1/CA2 flags in real 6522 (TBD: PCR modes).
            self.ifr &= ~0x03
            self._refresh_input_queue()
            return v
        if reg == 2:
            return self.ddr_b
        if reg == 3:
            return self.ddr_a
        if reg == 13:  # IFR
            self._refresh_input_queue()
            v = self.ifr & 0x7F
            if v & self.ier & 0x7F:
                v |= 0x80
            return v
        if reg == 14:  # IER
            return (self.ier & 0x7F) | 0x80
        return self.regs[reg] & 0xFF

    def write(self, reg: int, value: int) -> None:
        reg &= 0xF
        value &= 0xFF
        self.regs[reg] = value
        if reg == 0:
            self.orb = value
            self.ifr &= ~0x18  # CB1/CB2 cleared by port B write (TBD)
        elif reg == 1:
            self.ora = value
            self.ifr &= ~0x03  # CA1/CA2 cleared by port A write (TBD)
        elif reg == 2:
            self.ddr_b = value
        elif reg == 3:
            self.ddr_a = value
        elif reg == 13:  # IFR write clears bits written as 1
            self.ifr &= ~(value & 0x7F)
        elif reg == 14:  # IER set/clear
            if value & 0x80:
                self.ier |= value & 0x7F
            else:
                self.ier &= ~(value & 0x7F)


class LisaIO:
    """Minimal Lisa IO dispatch for discovered physical addresses."""

    def __init__(self):
        self.via1 = VIA6522("VIA1")
        self.via2 = VIA6522("VIA2")
        # [TBD] Provisional input defaults so ROM POST can progress past
        # hardware-wait loops. Bit meanings need confirmation from schematics.
        # ROM H polls VIA1 IRB bit 6 (phys 0xD901, logical 0xFCD901).
        # ROM H polls VIA1 IRB bit 1 (phys 0xD901, FE2138 COPS/comm wait) in some
        # phases, but FE20FC waits for bit 1 to clear. Use bit 6 only by default;
        # specific boot paths may need dynamic status.
        self.via1.irb_in = 0x40
        self.via2.irb_in = 0x10
        self.log = []
        self.log_limit = 500

    def push_cops_byte(self, value: int) -> None:
        """Queue a byte as if delivered by COPS to VIA2 IRA (CA1 asserted). [TBD]"""
        self.via2.input_queue.append(value & 0xFF)

    def push_cops_bytes(self, values) -> None:
        for v in values:
            self.push_cops_byte(v)

    def _decode_via(self, phys: int):
        # ROM-observed VIA1 access: logical 0xFCD901 -> phys 0xD901 with SORG=0, stride 8.
        # ROM-observed VIA2 access: logical 0xFCDD81 -> phys 0xDD81 with SORG=0, stride 2
        # (FE2DC6: MOVE.B 26(A0),D0 reads IFR reg13 as base+26 = base+13*2).
        # OS source names: VIA1=IOSpace+0x0DC01, VIA2=0xFCD801 (logical); physical mapping
        # depends on SORG/window. Support observed windows; [TBD] confirm full decode.
        for base, via, stride in (
            (0x000D901, self.via1, 8), (0x00FCD901, self.via1, 8),
            (0x000DD01, self.via1, 8), (0x00FCDD01, self.via1, 8),
            (0x000DD81, self.via2, 2), (0x00FCDD81, self.via2, 2),
            (0x000D981, self.via2, 2), (0x00FCD981, self.via2, 2),  # [TBD] alt base
        ):
            delta = phys - base
            if 0 <= delta <= 15 * stride and delta % stride == 0:
                return via, delta // stride
        return None, None

    def _is_io_space(self, phys: int) -> bool:
        # [TBD] With seg126 SORG=0, logical 0xFCxxxx maps to physical 0x0Cxxxx.
        # Treat 0x0C000-0x0FFFF as Lisa I/O window to avoid RAM aliasing.
        # Also include 0xCC000-0xCFFFF for IWM/FDC access (logical FCC000 with
        # SORG=0 maps to phys CC000). [TBD confirm real decode/window]
        # Do NOT blanket-catch 0xFC0000-0xFFFFFF: that range includes ROM
        # (0xFE0000) and control-port/MMU decode handled elsewhere.
        return (0x000C000 <= phys <= 0x000FFFF) or (0x0CC000 <= phys <= 0x0CFFFF)

    def read(self, phys: int, n: int):
        via, reg = self._decode_via(phys)
        if via is not None:
            v = via.read(reg)
            if len(self.log) < self.log_limit:
                self.log.append(("R", hex(phys), via.name, reg, hex(v)))
            return v
        if self._is_io_space(phys):
            # [TBD] Minimal IWM/FDC bring-up stub: Workshop 3.0 bootloader polls
            # logical 0xFCC000 (phys 0x0CC000 with SORG=0) and fails on 0x00.
            # Return 0x5F (0x1F + bit6) as permissive "ready/no-error" placeholder
            # until a real IWM/6504 state machine is modeled. Covers 0xCC000-0xCDFFF
            # (observed bootloader polls FCD901 bit 6 via logical FCCxxx window).
            # FCD902 returns 0x00 (no pending command) so 0x8800AE-style polls exit.
            # [TBD] CDD81 polled by 8800CE path; return bit7-set after a few reads
            # to simulate completion. Crude.
            if 0x0CC000 <= phys <= 0x0CDFFF:
                if phys == 0x0CD902:
                    v = 0x00
                elif phys == 0x0CDD81:
                    n = getattr(self, '_cdd81_polls', 0)
                    self._cdd81_polls = n + 1
                    v = 0x5F if (n % 8) < 4 else 0xDF
                else:
                    v = 0x5F
                if len(self.log) < self.log_limit:
                    self.log.append(("R", hex(phys), "IWM", None, hex(v)))
                return v
            # [TBD] Unknown IO reads default to 0x00; specific device models
            # must replace this (0xFF caused false-positive ROM poll loops).
            # Exception: slot/card signature scan space (0xC100-0xC1FF) returns 0xFF
            # as open-bus/no-card so all-zero checksum false-positives are avoided.
            v = 0xFF if 0x000C100 <= phys <= 0x000C1FF else 0x00
            if len(self.log) < self.log_limit:
                self.log.append(("R", hex(phys), "IO", None, hex(v)))
            return v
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
