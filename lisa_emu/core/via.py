"""VIA 6522 model (ports, interrupt flags, timers) and Lisa I/O dispatch.

Kept step-for-step identical to pascal/src/lisaio.pas for lockstep checks.
Devices advance one E clock per CPU instruction [TBD: real 68000 cycle
counts]; see LisaIO.tick_irq.
"""
from __future__ import annotations


class VIA6522:
    """One 6522: two 8-bit ports, two timers, a shift register and the
    interrupt flags. read() and write() take the register number, 0 to 15;
    tick() is one cycle of its clock."""
    def __init__(self, name: str = "VIA"):
        self.name = name
        self.regs = [0] * 16
        # The data direction registers: a 1 makes that line of the port an
        # output.
        self.ddr_a = 0
        self.ddr_b = 0
        # What was written to the ports, and what comes in from outside.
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
        # Opt-in bring-up shim (see read reg 0). Off by default.
        self.cops_ready_stub = False
        self._cops_polls = 0
        # Timers (6522 data sheet). T1: counter + latch, IFR bit 6, one-shot
        # or free-running (ACR bit 6). T2: one-shot, IFR bit 5 (pulse
        # counting, ACR bit 5, is not modelled).
        self.t1_counter = 0xFFFF
        self.t1_latch = 0xFFFF
        self.t1_armed = False
        self.t2_counter = 0xFFFF
        self.t2_latch_lo = 0
        self.t2_armed = False
        # The auxiliary control register (timer and shift modes) and the
        # peripheral control register (what the lines CA1 to CB2 do).
        self.acr = 0
        self.pcr = 0
        # Shift register, as TVIA6522 in pascal/src/lisaio.pas: a read or
        # write of the SR starts 8 shifts in the modes other than 000 and
        # 100; IFR bit 2 is set after the eighth. Only the timing and the
        # flag matter here (no CB1/CB2 lines; shifting in takes 1s).
        self.sr = 0
        self.sr_count = 0
        self.sr_phase = False
        self.sr_bits = 0
        self.sr_running = False

    def _port_a_access(self) -> None:
        # Port A access clears CA1's flag, and CA2's unless CA2 is an
        # independent input (PCR bits 3-1 = 001 or 011) [C, 6522 data sheet].
        # The handshake outputs are modelled in pascal/src/lisaio.pas only.
        self.ifr &= ~(0x02 if (self.pcr & 0x0A) == 0x02 else 0x03)

    def _port_b_access(self) -> None:
        """The same for port B, with CB1 and CB2."""
        self.ifr &= ~(0x10 if (self.pcr & 0xA0) == 0x20 else 0x18)

    def _start_shift(self) -> None:
        """An access to the shift register begins eight new shifts, unless it
        is off (mode 0) or running all the time (mode 4)."""
        mode = (self.acr >> 2) & 7
        if mode in (0, 4):
            return
        self.sr_bits = 0
        self.sr_running = True
        self.sr_phase = False

    def _shift_bit(self) -> None:
        """One shift. The modes below 4 shift in, and nothing is connected, so
        ones come in; the others shift out and round."""
        mode = (self.acr >> 2) & 7
        if mode < 4:
            self.sr = ((self.sr << 1) | 1) & 0xFF
        else:
            self.sr = ((self.sr << 1) | (self.sr >> 7)) & 0xFF
        self.sr_bits += 1
        if self.sr_bits >= 8:
            self.sr_running = False
            self.ifr |= 0x04

    def tick(self) -> None:
        """One E-clock tick."""
        # What clocks the shift register: timer 2 in modes 1 and 5, the system
        # clock in modes 2 and 6. A bit takes a high and a low phase.
        if self.sr_running:
            mode = (self.acr >> 2) & 7
            if mode in (1, 5):
                if self.sr_count <= 0:
                    self.sr_count = self.t2_latch_lo + 1
                    self.sr_phase = not self.sr_phase
                    if not self.sr_phase:
                        self._shift_bit()
                else:
                    self.sr_count -= 1
            elif mode == 2:
                self._shift_bit()
            elif mode == 6:
                self.sr_phase = not self.sr_phase
                if not self.sr_phase:
                    self._shift_bit()
        # Timer 1 sets its flag when it runs out, and then either starts over
        # by itself or stays quiet until it is loaded again.
        if self.t1_counter == 0:
            if self.t1_armed:
                self.ifr |= 0x40
            if self.acr & 0x40:
                self.t1_counter = self.t1_latch      # free-running
            else:
                self.t1_armed = False                 # one-shot
                self.t1_counter = 0xFFFF
        else:
            self.t1_counter -= 1
        # Timer 2 counts the clock, unless ACR bit 5 makes it count pulses.
        if not self.acr & 0x20:
            if self.t2_counter == 0:
                if self.t2_armed:
                    self.ifr |= 0x20
                self.t2_armed = False
                self.t2_counter = 0xFFFF
            else:
                self.t2_counter -= 1

    def irq(self) -> bool:
        """Does it pull its interrupt line? Some flag has to be set and
        enabled."""
        return bool(self.ifr & self.ier & 0x7F)

    def _refresh_input_queue(self) -> None:
        # [TBD] Real COPS uses SIO/handshake lines (lisacop.txt says "so goes to ca1").
        # This is a minimal byte-delivery shim for ROM polling loops.
        if self.input_queue and not (self.ifr & 0x02):
            self.ira_in = self.input_queue.pop(0) & 0xFF
            self.ifr |= 0x02  # CA1 pending

    def read(self, reg: int) -> int:
        """A read by the processor. Several registers do something when
        read."""
        reg &= 0xF
        if reg == 0:  # ORB/IRB
            if self.cops_ready_stub:
                # [TBD] bring-up: COPS ready line (PB6) toggles every 3 reads
                # so ROM H's COPS command handshake (FE0956: wait low, wait
                # low, drive, wait high) completes. Replace with a COPS model.
                self._cops_polls += 1
                self.irb_in = (self.irb_in & ~0x40) | (0x40 if (self._cops_polls // 3) % 2 else 0)
            # Output lines read back what was written, input lines what is
            # there.
            v = (self.orb & self.ddr_b) | (self.irb_in & (~self.ddr_b & 0xFF))
            self._port_b_access()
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
            self._port_a_access()
            self._refresh_input_queue()
            return v
        if reg == 2:
            return self.ddr_b
        if reg == 3:
            return self.ddr_a
        # Reading the low half of timer 1 clears its flag; the same goes for
        # timer 2 below.
        if reg == 4:
            self.ifr &= ~0x40
            return self.t1_counter & 0xFF
        if reg == 5:
            return self.t1_counter >> 8
        if reg == 6:
            return self.t1_latch & 0xFF
        if reg == 7:
            return self.t1_latch >> 8
        if reg == 8:
            self.ifr &= ~0x20
            return self.t2_counter & 0xFF
        if reg == 9:
            return self.t2_counter >> 8
        # The shift register: reading it clears its flag and shifts again.
        if reg == 10:
            self.ifr &= ~0x04
            self._start_shift()
            return self.sr
        if reg == 11:
            return self.acr
        if reg == 12:
            return self.pcr
        if reg == 15:  # port A without handshake: no flags change
            return (self.ora & self.ddr_a) | (self.ira_in & (~self.ddr_a & 0xFF))
        if reg == 13:  # IFR
            self._refresh_input_queue()
            # Bit 7 of the flags says whether any of them is enabled.
            v = self.ifr & 0x7F
            if v & self.ier & 0x7F:
                v |= 0x80
            return v
        # The enable register always reads with bit 7 set.
        if reg == 14:  # IER
            return (self.ier & 0x7F) | 0x80
        return self.regs[reg] & 0xFF

    def write(self, reg: int, value: int) -> None:
        """A write by the processor."""
        reg &= 0xF
        value &= 0xFF
        self.regs[reg] = value
        if reg == 0:
            self.orb = value
            self._port_b_access()
        elif reg == 1:
            self.ora = value
            self._port_a_access()
        elif reg == 12:
            self.pcr = value
        elif reg == 15:
            self.ora = value
        elif reg == 2:
            self.ddr_b = value
        elif reg == 3:
            self.ddr_a = value
        # The latch can be set without disturbing the timer. Writing the high
        # half of the counter starts it.
        elif reg in (4, 6):
            self.t1_latch = (self.t1_latch & 0xFF00) | value
        elif reg == 5:
            self.t1_latch = (self.t1_latch & 0x00FF) | (value << 8)
            self.t1_counter = self.t1_latch
            self.ifr &= ~0x40
            self.t1_armed = True
        elif reg == 7:
            self.t1_latch = (self.t1_latch & 0x00FF) | (value << 8)
            self.ifr &= ~0x40
        elif reg == 8:
            self.t2_latch_lo = value
        # The same for timer 2: the low half waits in the latch, and the high
        # half starts it.
        elif reg == 9:
            self.t2_counter = (value << 8) | self.t2_latch_lo
            self.ifr &= ~0x20
            self.t2_armed = True
        elif reg == 10:
            self.sr = value
            self.ifr &= ~0x04
            self.sr_count = self.t2_latch_lo + 1
            self._start_shift()
        elif reg == 11:
            self.acr = value
            if (value & 0x1C) in (0, 0x10):
                self.sr_running = False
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
        # VIA2 PB4 is the floppy controller's interrupt line FDIR [S, MAME];
        # it reads 0 (no floppy interrupt) until the controller is modelled.
        self.via2.irb_in = 0x00
        # Vertical retrace interrupt [C, manual]: enabled by any access to
        # $FCE01A, disabled and cleared by any access to $FCE018, off at
        # reset; pending reads as status bit 2 = 0 and drives level 1.
        self.vr_enabled = False
        self.vr_pending = False
        self.frame_ticks = 0
        # The first accesses are kept, for finding out what a program does
        # with the hardware: (R or W, address, device, register, value).
        self.log = []
        self.log_limit = 500

    VR_PERIOD = 8490  # 60 Hz [C] in E-clock ticks (5.09376 MHz / 10 / 60)

    def tick_irq(self) -> int:
        """Advance every device one E clock; return the highest 68000
        interrupt level asserted [S, MAME lisa.cpp; levels C, manual]: the
        keyboard/COPS VIA ($FCDD81) on 2, the parallel VIA ($FCD901) and
        vertical retrace on 1."""
        self.via1.tick()
        self.via2.tick()
        self.frame_ticks += 1
        if self.frame_ticks >= self.VR_PERIOD:
            self.frame_ticks = 0
            if self.vr_enabled:
                self.vr_pending = True
        if self.via2.irq():
            return 2
        if self.via1.irq() or self.vr_pending:
            return 1
        return 0

    def status_reg(self) -> int:
        """System status register $FCF801, active low [C, manual]: bit 0
        soft error, 1 hard error, 2 vertical retrace, 3 bus timeout; bits
        4-7 read 0 [TBD]."""
        # 0x0B: no soft error, hard error or bus timeout.
        return 0x0B | (0 if self.vr_pending else 0x04)

    def _video_ctrl(self, phys: int) -> bool:
        """The two switches of the vertical retrace interrupt. Any access
        works them, whatever is read or written. True when phys was one of
        them."""
        if phys == 0x00FCE018:
            self.vr_enabled = False
            self.vr_pending = False
            return True
        if phys == 0x00FCE01A:
            self.vr_enabled = True
            return True
        return False

    def push_cops_byte(self, value: int) -> None:
        """Queue a byte as if delivered by COPS to VIA2 IRA (CA1 asserted). [TBD]"""
        self.via2.input_queue.append(value & 0xFF)

    def push_cops_bytes(self, values) -> None:
        """The same for several bytes, which come out one after the other."""
        for v in values:
            self.push_cops_byte(v)

    def _decode_via(self, phys: int):
        """Which VIA and which of its registers answers at this address, or
        (None, None)."""
        # I/O space appears at $FC0000+ (setup-mode passthrough, or an I/O
        # segment with SORG=0 on seg $7E; see lisa_mmu.IO_SPACE_BASE).
        # ROM-observed VIA1: $FCD901, stride 8. VIA2: $FCDD81, stride 2
        # (FE2DC6: MOVE.B 26(A0),D0 reads IFR reg13 as base+13*2).
        # OS source names: VIA1=IOSpace+$0DC01, VIA2=$FCD801 (logical). [TBD]
        # Each VIA's registers lie a fixed step apart (its stride). Each is
        # seen at two places.
        for base, via, stride in (
            (0x00FCD901, self.via1, 8),
            (0x00FCDD01, self.via1, 8),
            (0x00FCDD81, self.via2, 2),
            (0x00FCD981, self.via2, 2),  # [TBD] alt base
        ):
            delta = phys - base
            if 0 <= delta <= 15 * stride and delta % stride == 0:
                return via, delta // stride
        return None, None

    def _is_io_space(self, phys: int) -> bool:
        # I/O space only: $FC0000-$FDFFFF. Main memory is below $200000 and
        # must never be claimed here. $FE0000+ is ROM/special space, and the
        # MMU control ports ($FCE0xx) are decoded by the CPU before this.
        return 0x00FC0000 <= phys <= 0x00FDFFFF

    def read(self, phys: int, n: int):
        """Answers a read by the processor, or gives None when the address is
        not in I/O space. Devices come first, then the few special addresses,
        then a default."""
        via, reg = self._decode_via(phys)
        if via is not None:
            v = via.read(reg)
            if len(self.log) < self.log_limit:
                self.log.append(("R", hex(phys), via.name, reg, hex(v)))
            return v
        # The size does not matter: all the devices here are 8 bits wide.
        if self._is_io_space(phys):
            if self._video_ctrl(phys):
                return 0
            if phys == 0x00FCF801:
                return self.status_reg()
            # [TBD] Minimal IWM/FDC bring-up stub: Workshop 3.0 bootloader polls
            # $FCC000 and fails on 0x00.
            # Return 0x5F (0x1F + bit6) as permissive "ready/no-error" placeholder
            # until a real IWM/6504 state machine is modeled. Covers $FCD000-$FCDFFF
            # only: $FCCxxx (6504 shared RAM, e.g. status byte $FCC05F that the
            # Workshop loader tests against $22) must read the 0x00 default.
            # $FCD902 returns 0x00 (no pending command).
            # [TBD] $FCDD81: return bit7-set after a few reads to simulate
            # completion. Crude.
            if 0x00FCD000 <= phys <= 0x00FCDFFF:
                if phys == 0x00FCD902:
                    v = 0x00
                elif phys == 0x00FCDD81:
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
            # Exception: slot/card signature scan space ($FCC100-$FCC1FF) returns
            # 0xFF as open-bus/no-card so all-zero checksum false-positives are avoided.
            v = 0xFF if 0x00FCC100 <= phys <= 0x00FCC1FF else 0x00
            if len(self.log) < self.log_limit:
                self.log.append(("R", hex(phys), "IO", None, hex(v)))
            return v
        return None

    def write(self, phys: int, n: int, value: int) -> bool:
        """The same for a write. True when it was taken care of; that includes
        everything in I/O space, whether anything is there or not."""
        via, reg = self._decode_via(phys)
        if via is not None:
            via.write(reg, value)
            if len(self.log) < self.log_limit:
                self.log.append(("W", hex(phys), via.name, reg, hex(value & 0xFF)))
            return True
        if self._is_io_space(phys):
            self._video_ctrl(phys)
            if len(self.log) < self.log_limit:
                self.log.append(("W", hex(phys), "IO", None, hex(value & 0xFF)))
            return True
        return False
