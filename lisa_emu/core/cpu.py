"""lisa_emu.core.cpu — MC68000-family interpreter core.

``Emu68k`` executes big-endian 68000-family binaries with supervisor/user
modes, exception vectors and a pluggable MMU translation seam
(``_translate``).  A Lisa-specific MMU can be substituted behind that
seam without touching instruction decode, per the Lisa design spec
(docs/design-spec.md, section 4).  Split out of the SOPHIE BASIC m68k
module (2026-12-06).
"""
from __future__ import annotations

import math
import struct
from collections.abc import Callable

from ..defs import (AsmError, _68_MAX, _BF68, _M68K_FP_FMT, _M68K_FP_IMM,
                   _M68K_FP_ROM, _M68K_FP_SIZE, _M68K_MMU_REGS, _mmu_mask,
                   _MMU030_B, _MMU030_I, _MMU030_L, _MMU030_M, _MMU030_S,
                   _MMU030_T, _MMU030_W, _MMU040_B, _MMU040_CM, _MMU040_G,
                   _MMU040_M, _MMU040_R, _MMU040_S, _MMU040_T, _MMU040_U0,
                   _MMU040_U1, _MMU040_WP, _read_mem, _write_mem,
                   ext_to_float, float_to_ext, float_to_packed, fp_cond,
                   packed_to_float)
from ..lisa_mmu import LisaBusError

class Emu68k:
    def __init__(self, mem: bytearray, model: str = "68000",
                 copro: str = "fpu", lisa_mmu=None) -> None:
        self.mem = mem
        self.model = model
        self.copro = copro
        self.lisa_mmu = lisa_mmu
        # 68000/68008/68010 have only the brief extension word and ignore its
        # bits 10-8 (scale and full format arrived with the 68020) [68000 PRM
        # 2.2.8; Musashi agrees].
        self._brief_only = model in ("68000", "68008", "68010")
        self.io = None  # optional IO handler: read(phys,n)->int|None, write(phys,n,val)->bool
        self.rom_write_protect: list[tuple[int, int]] = []  # (start, end) inclusive
        self.rom_overlays: list[tuple[int, int, bytes]] = []  # (start, end, data) read-overlay
        self.rom_overlay_dirty: dict[int, bytearray] = {}  # start -> dirty bitmap
        # Lisa main-memory sockets with no RAM installed: (start, end) physical,
        # end exclusive. Writes there are lost and reads return all ones, so
        # the boot ROM's memory sizing (MEMSIZ, write/readback at 128 KB steps)
        # finds the real amount. None = flat bus (non-Lisa use).
        self.unpopulated_ram: tuple[int, int] | None = None
        # Optional interrupt source: called once per step before the
        # instruction; advances the devices and returns the 68000 interrupt
        # level asserted (0 = none). With one attached, STOP waits for an
        # interrupt instead of returning.
        self.irq_source = None
        self._mmu: dict[str, int] = {name: 0 for name in _M68K_MMU_REGS}
        self._ctrl: dict[int, int] = {}
        self._atc: dict[tuple[object, ...], tuple[int, bool, bool, bool]] = {}
        self._sr = 0x2700

    def _pread(self, a: int, n: int) -> int:
        """Physical read used for page-table walks."""
        return _read_mem(self.mem, a, n, "big")

    def _pwrite(self, a: int, n: int, v: int) -> None:
        _write_mem(self.mem, a,
                   (v & ((1 << (8 * n)) - 1)).to_bytes(n, "big"))

    def _lisa_ctrl(self, phys: int, is_write: bool, n: int, value: int = 0) -> int | None:
        """Handle Lisa MMU control ports and setup-mode MMU register window.
        Returns a value for reads, or 0 for handled writes, or None if not handled."""
        mmu = self.lisa_mmu
        if mmu is None:
            return None
        addr = phys & 0xFFFFFF
        # Control ports (any access triggers; reads also trigger per TST.B usage).
        # They live in I/O space at $FCE0xx (setup passthrough, or an I/O
        # segment); physical RAM at $E0xx must not alias them.
        ctrl_addr = addr
        if ctrl_addr == 0x00FCE010:  # SETUP set
            mmu.setup = True
            return 0
        if ctrl_addr == 0x00FCE012:  # SETUP reset
            mmu.setup = False
            return 0
        if ctrl_addr == 0x00FCE008:  # SEG1 off
            mmu.context &= ~1
            return 0
        if ctrl_addr == 0x00FCE00A:  # SEG1 on
            mmu.context |= 1
            return 0
        if ctrl_addr == 0x00FCE00C:  # SEG2 off
            mmu.context &= ~2
            return 0
        if ctrl_addr == 0x00FCE00E:  # SEG2 on
            mmu.context |= 2
            return 0
        # MMU SORG/SLIM register window: active when setup is on.
        # Offset within 128K segment: 0x8000 = SLIM, 0x8008 = SORG.
        if mmu.setup:
            off = addr & 0x1FFFF
            if off == 0x8000 or off == 0x8008:
                if is_write:
                    # Writes may be byte/word; store low bits.
                    mmu.write_reg(addr, value)
                    return 0
                return mmu.read_reg(addr)
        return None

    def _read(self, a: int, n: int, fetch: bool = False) -> int:
        phys = self._translate(a, False, fetch)
        ctrl = self._lisa_ctrl(phys, False, n)
        if ctrl is not None:
            # Return ctrl value sized to request (big-endian)
            return ctrl & ((1 << (8 * n)) - 1)
        io = self.io
        if io is not None and not fetch:
            v = io.read(phys, n)
            if v is not None:
                return v & ((1 << (8 * n)) - 1)
        hole = self.unpopulated_ram
        if hole is not None and hole[0] <= phys < hole[1]:
            return (1 << (8 * n)) - 1  # no RAM here: nothing stored
        # ROM read overlay (e.g. boot ROM mirrored at 0 for MMU-off alias).
        # Reads return RAM when the byte was written (stack/variables/loaded code),
        # else ROM (constants/vectors/ROM data). [TBD] refine with real hardware
        # overlay disable/window and distinguish fetch/data if needed.
        for start, end, data in getattr(self, "rom_overlays", ()):
            if start <= phys and (phys + n - 1) <= end:
                off = phys - start
                dirty = getattr(self, "rom_overlay_dirty", {}).get(start)
                if dirty is None:
                    return int.from_bytes(data[off:off + n], "big")
                # if any byte in range is dirty, serve RAM for that range
                if any(dirty[off + i] for i in range(n)):
                    return _read_mem(self.mem, phys, n, "big")
                return int.from_bytes(data[off:off + n], "big")
        return _read_mem(self.mem, phys, n, "big")

    def _write(self, a: int, n: int, v: int) -> None:
        phys = self._translate(a, True)
        masked = v & ((1 << (8 * n)) - 1)
        ctrl = self._lisa_ctrl(phys, True, n, masked)
        if ctrl is not None:
            return
        io = self.io
        if io is not None and io.write(phys, n, masked):
            return
        hole = self.unpopulated_ram
        if hole is not None and hole[0] <= phys < hole[1]:
            return  # no RAM installed here: the write is lost
        # ROM ranges are read-only (writes ignored).
        for start, end in getattr(self, 'rom_write_protect', ()):
            if start <= phys and (phys + n - 1) <= end:
                return
        # Track dirty bytes in ROM-overlay ranges so data reads can return RAM.
        for start, end, data in getattr(self, "rom_overlays", ()):
            if start <= phys and (phys + n - 1) <= end:
                dirty = getattr(self, "rom_overlay_dirty", None)
                if dirty is not None:
                    bm = dirty.setdefault(start, bytearray(len(data)))
                    off = phys - start
                    for i in range(n):
                        bm[off + i] = 1
                break
        _write_mem(self.mem, phys, masked.to_bytes(n, "big"))

    def _mmu_enabled(self) -> bool:
        if self.model in ("68040", "68060"):
            return bool(self._ctrl.get(0x003, 0) & 0x8000)
        return bool(self._mmu.get("TC", 0) & 0x80000000)

    def _fc(self, fetch: bool) -> int:
        supervisor = bool(self._sr & 0x2000)
        if fetch:
            return 6 if supervisor else 2
        return 5 if supervisor else 1

    def _mmusr(self) -> int:
        if self.model in ("68040", "68060"):
            return self._ctrl.get(0x807, 0) & 0xFFFF
        return self._mmu.get("MMUSR", 0) & 0xFFFF

    def _set_mmusr(self, value: int) -> None:
        if self.model in ("68040", "68060"):
            self._ctrl[0x807] = value & 0xFFFF
        else:
            self._mmu["MMUSR"] = value & 0xFFFF

    def _flush_atc(self, fc: int | None = None, mask: int = 7,
                   addr: int | None = None) -> None:
        if fc is None:
            self._atc.clear()
            return
        for key in list(self._atc):
            kfc = key[1]
            if (kfc ^ fc) & mask:
                continue
            if addr is not None and key[2] != (addr & ~_mmu_mask(key[3])):
                continue
            del self._atc[key]

    # -- 68030 / 68851 translation -------------------------------------
    def _transparent030(self, addr: int, fc: int, write: bool) -> bool:
        for tt in (self._mmu.get("TT0", 0), self._mmu.get("TT1", 0)):
            if not tt & 0x8000:
                continue
            base = (tt >> 24) & 0xFF
            tmask = (tt >> 16) & 0xFF
            if ((addr >> 24) ^ base) & ~tmask & 0xFF:
                continue
            fcb = (tt >> 4) & 7
            fcm = tt & 7
            if (fc ^ fcb) & ~fcm & 7:
                continue
            if tt & 0x100 or ((tt & 0x200) != 0) == (not write):
                return True
        return False

    def _walk030(self, addr: int, fc: int, write: bool, max_level: int = 8,
                 update: bool = True, ptest: bool = False
                 ) -> tuple[int | None, int, int | None]:
        """Return (physical, mmusr, last_descriptor)."""
        tc = self._mmu.get("TC", 0)
        ps = (tc >> 20) & 0xF
        initial = (tc >> 16) & 0xF
        ti = [(tc >> 12) & 0xF, (tc >> 8) & 0xF,
              (tc >> 4) & 0xF, tc & 0xF]
        if ps < 8 or initial + sum(ti) + ps != 32:
            return None, _MMU030_B, None
        supervisor = bool(self._sr & 0x2000)
        if tc & (1 << 25) and supervisor:
            root = self._mmu.get("SRP", 0)
        else:
            root = self._mmu.get("CRP", 0)
        dt = (root >> 32) & 3
        table = root & 0xFFFFFFF0
        limit: tuple[bool, int] | None = (
            bool(root & (1 << 63)), (root >> 48) & 0x7FFF)
        if dt == 0:
            return None, _MMU030_I, None
        if dt == 1:
            bits = 32 - initial
            phys = (table & ~_mmu_mask(bits)) | (addr & _mmu_mask(bits))
            return phys, _MMU030_T, None

        steps: list[int] = []
        if tc & (1 << 24):
            steps.append(0)
        steps.extend(n for n in ti if n > 0)
        la = (addr << initial) & _68_MAX if initial < 32 else 0
        consumed = 0
        levels = 0
        status = 0
        wp = sup_only = ci = False
        for si, nbits in enumerate(steps):
            if tc & (1 << 24) and si == 0:
                index = fc & 7
            else:
                index = la >> (32 - nbits)
                la = (la << nbits) & _68_MAX
                consumed += nbits
            if limit is not None:
                lower, lim = limit
                if (not lower and index > lim) or (lower and index < lim):
                    return None, status | _MMU030_L | levels, None
            size = 8 if dt == 3 else 4
            entry = (table + index * size) & _68_MAX
            d0 = self._pread(entry, 4)
            d1 = self._pread((entry + 4) & _68_MAX, 4) if dt == 3 else d0
            ndt = d0 & 3
            wp = wp or bool(d0 & 4)
            ci = ci or bool(d0 & 0x40)
            sup_only = sup_only or (dt == 3 and bool(d0 & 0x8000))
            levels += 1
            if update and ndt != 0:
                nd = d0
                if not d0 & 8:
                    nd |= 8
                if ndt == 1 and write and not d0 & 0x10 and not wp:
                    nd |= 0x10
                if nd != d0:
                    self._pwrite(entry, 4, nd)
            if levels >= max_level and ndt != 1:
                return None, status | levels, entry
            if ndt == 0:
                return None, status | _MMU030_I | levels, entry
            if ndt == 1:
                bits = 32 - initial - consumed
                base = (d1 if dt == 3 else d0) & 0xFFFFFF00
                phys = (base & ~_mmu_mask(bits)) | (addr & _mmu_mask(bits))
                modified = bool(d0 & 0x10) or (update and write and not wp)
                if wp:
                    status |= _MMU030_W
                if modified:
                    status |= _MMU030_M
                if sup_only:
                    status |= _MMU030_S
                if ptest:
                    status |= _MMU030_T
                ok = not (sup_only and not supervisor) and not (write and wp)
                if not ptest:
                    self._atc[("030", fc, addr & ~_mmu_mask(ps), ps)] = (
                        phys & ~_mmu_mask(ps), wp, modified, ci)
                return (phys if ok else None), status | levels, entry
            if si + 1 == len(steps):
                return None, status | _MMU030_I | levels, entry
            table = (d1 if dt == 3 else d0) & 0xFFFFFFF0
            if ndt == 3:
                limit = (bool(d0 & 0x80000000), (d0 >> 16) & 0x7FFF)
            else:
                limit = None
            dt = ndt
        return None, status | _MMU030_I | levels, None

    def _translate030(self, addr: int, write: bool, fetch: bool,
                      ptest: bool = False, max_level: int = 8
                      ) -> tuple[int | None, int, int | None]:
        fc = self._fc(fetch)
        if fc == 7 or self._transparent030(addr, fc, write):
            return addr, _MMU030_T, None
        if not self._mmu_enabled():
            return addr, 0, None
        if not ptest:
            ps = (self._mmu.get("TC", 0) >> 20) & 0xF
            key = ("030", fc, addr & ~_mmu_mask(ps), ps)
            hit = self._atc.get(key)
            if hit is not None:
                phys, wp, modified, _ci = hit
                if not write or (modified and not wp):
                    return phys | (addr & _mmu_mask(ps)), _MMU030_T, None
        phys, status, last = self._walk030(
            addr, fc, write, max_level=max_level, ptest=ptest)
        if ptest:
            self._set_mmusr(status)
        return phys, status, last

    # -- 68040 / 68060 translation -------------------------------------
    def _transparent040(self, addr: int, fetch: bool) -> bool:
        supervisor = bool(self._sr & 0x2000)
        regs = (0x004, 0x005) if fetch else (0x006, 0x007)
        for reg in regs:
            ttr = self._ctrl.get(reg, 0)
            if not ttr & 0x8000:
                continue
            sfield = ttr & 0x6000
            if sfield == 0x0000 and supervisor:
                continue
            if sfield == 0x2000 and not supervisor:
                continue
            base = ttr & 0xFF000000
            mask = ((ttr & 0x00FF0000) ^ 0x00FF0000) << 8
            if (addr & mask) == (base & mask):
                return True
        return False

    def _walk040(self, addr: int, write: bool, fetch: bool, max_level: int = 3,
                 ptest: bool = False
                 ) -> tuple[int | None, int, int | None]:
        tc = self._ctrl.get(0x003, 0)
        supervisor = bool(self._sr & 0x2000)
        nextp = self._ctrl.get(0x806 if supervisor else 0x805, 0)
        page8k = bool(tc & 0x4000)
        status = 0
        wp = False
        last = None
        for level in range(3):
            if level == 0:
                entry = (nextp & ~0x1FF) | ((addr >> 23) & 0x1FC)
            elif level == 1:
                entry = (nextp & ~0x1FF) | ((addr >> 16) & 0x1FC)
            else:
                if page8k:
                    entry = (nextp & ~0x1FF) | ((addr >> 11) & 0x7C)
                else:
                    entry = (nextp & ~0x1FF) | ((addr >> 10) & 0xFC)
            last = entry
            nextp = self._pread(entry, 4)
            if level < 2:
                if not nextp & 2:
                    return None, status | _MMU040_B | _MMU040_R, entry
                if not nextp & 8:
                    self._pwrite(entry, 4, nextp | 8)
                if nextp & 4:
                    wp = True
                    status |= _MMU040_WP
            if level >= max_level - 1:
                break
        if not nextp & 3:
            return None, status | _MMU040_B | _MMU040_R, last
        if (nextp & 3) == 2:
            nextp = self._pread(nextp & ~3, 4)
        if write:
            if nextp & 4:
                if not nextp & 8:
                    self._pwrite(last, 4, nextp | 8)  # type: ignore[arg-type]
            elif (nextp & 0x18) != 0x18:
                self._pwrite(last, 4, nextp | 0x18)  # type: ignore[arg-type]
        elif not nextp & 8:
            self._pwrite(last, 4, nextp | 8)  # type: ignore[arg-type]
        page_bits = 13 if page8k else 12
        page_mask = ~_mmu_mask(page_bits) & _68_MAX
        phys = (nextp & page_mask) | (addr & _mmu_mask(page_bits))
        status |= nextp & (_MMU040_G | _MMU040_U1 | _MMU040_U0 |
                           _MMU040_S | _MMU040_CM | _MMU040_M |
                           _MMU040_WP)
        if nextp & 4:
            wp = True
        if nextp & 0x80 and not supervisor:
            status |= _MMU040_S
        if ptest:
            status |= _MMU040_T | _MMU040_R
            status |= phys & 0xFFFFF000
        if not ptest:
            key = ("040", self._fc(fetch), addr & page_mask, page_bits)
            self._atc[key] = (
                phys & page_mask, bool(nextp & 4),
                bool(nextp & 0x10), False)
        ok = (not (nextp & 0x80 and not supervisor) and
              not (write and (wp or nextp & 4)))
        return (phys if ok else None), status, last

    def _translate040(self, addr: int, write: bool, fetch: bool,
                      ptest: bool = False, max_level: int = 3
                      ) -> tuple[int | None, int, int | None]:
        if self._transparent040(addr, fetch):
            return addr, _MMU040_T | _MMU040_R, None
        if not self._mmu_enabled():
            return addr, 0, None
        tc = self._ctrl.get(0x003, 0)
        page_bits = 13 if tc & 0x4000 else 12
        if not ptest:
            key = ("040", self._fc(fetch), addr & ~_mmu_mask(page_bits),
                   page_bits)
            hit = self._atc.get(key)
            if hit is not None:
                phys, wp, modified, _ci = hit
                if not write or (modified and not wp):
                    return (phys | (addr & _mmu_mask(page_bits)),
                            _MMU040_T, None)
        phys, status, last = self._walk040(
            addr, write, fetch, max_level=max_level, ptest=ptest)
        if ptest:
            self._set_mmusr(status)
        return phys, status, last

    def _translate(self, addr: int, write: bool, fetch: bool = False
                   ) -> int:
        addr &= _68_MAX
        if self.lisa_mmu is not None:
            # Lisa MMU: 24-bit logical -> physical (or setup passthrough).
            # Raises LisaBusError on fault; run() converts to bus-error vector.
            return self.lisa_mmu.translate(
                addr & 0xFFFFFF, write=write,
                supervisor=bool(self._sr & 0x2000))
        if self.model in ("68040", "68060"):
            phys, status, _last = self._translate040(addr, write, fetch)
        else:
            phys, status, _last = self._translate030(addr, write, fetch)
        if phys is None:
            self._set_mmusr(status)
            raise AsmError("68000 MMU fault at $%08X" % addr)
        return phys

    def _ptest(self, addr: int, write: bool, level: int = 7
               ) -> tuple[int | None, int, int | None]:
        if self.model in ("68040", "68060"):
            return self._translate040(addr, write, False,
                                      ptest=True, max_level=level)
        return self._translate030(addr, write, False,
                                  ptest=True, max_level=level)

    @staticmethod
    def _signed8(v: int) -> int:
        return v - 0x100 if v & 0x80 else v

    @staticmethod
    def _signed16(v: int) -> int:
        return v - 0x10000 if v & 0x8000 else v

    @staticmethod
    def _signed32(v: int) -> int:
        return v - 0x100000000 if v & 0x80000000 else v

    @staticmethod
    def _fp_cond(cc: int, fpcc: int) -> bool:
        return fp_cond(cc, fpcc)

    @staticmethod
    def _ext_to_float(raw: int) -> float:
        return ext_to_float(raw)

    @staticmethod
    def _float_to_ext(value: float) -> bytes:
        return float_to_ext(value)

    @staticmethod
    def _packed_to_float(raw: int) -> float:
        return packed_to_float(raw)

    @staticmethod
    def _float_to_packed(value: float, k: int = 0) -> bytes:
        return float_to_packed(value, k)

    def _full_ea_addr(self, d: list[int], a: list[int], base: int,
                      ext: int, pc: int) -> tuple[int, int]:
        p = pc + 2
        bs = bool(ext & 0x0080)
        is_sup = bool(ext & 0x0040)
        bd_code = (ext >> 4) & 3
        bd = 0
        if bd_code == 2:
            bd = self._signed16(self._read(p, 2))
            p += 2
        elif bd_code == 3:
            bd = self._signed32(self._read(p, 4))
            p += 4
        od_code = ext & 3
        od = 0
        if od_code == 2:
            od = self._signed16(self._read(p, 2))
            p += 2
        elif od_code == 3:
            od = self._signed32(self._read(p, 4))
            p += 4
        idx = 0
        if not is_sup:
            reg = (ext >> 12) & 7
            idx = a[reg] if ext & 0x8000 else d[reg]
            if not ext & 0x0800:
                idx = self._signed16(idx & 0xFFFF)
            idx <<= (ext >> 9) & 3
        addr = (0 if bs else base) + bd
        i_is = ext & 7
        if i_is == 0:
            addr += idx
        elif i_is & 4:
            ptr = self._signed32(self._read(addr & _68_MAX, 4))
            addr = ptr + idx + od
        else:
            ptr = self._signed32(self._read((addr + idx) & _68_MAX, 4))
            addr = ptr + od
        return addr & _68_MAX, p

    def _ea(self, d: list[int], a: list[int], mode: int, reg: int,
            size: int, pc: int) -> tuple[tuple[str, int], int]:
        n = {0: 1, 1: 2, 2: 4}[size]
        # 68000: byte predec/postinc on A7 uses 2 to keep stack word-aligned.
        an = 2 if (size == 0 and reg == 7) else n
        if mode == 0:
            return ("d", reg), pc
        if mode == 1:
            return ("a", reg), pc
        if mode == 2:
            return ("m", a[reg]), pc
        if mode == 3:
            addr = a[reg]
            a[reg] = (a[reg] + an) & _68_MAX
            return ("m", addr), pc
        if mode == 4:
            a[reg] = (a[reg] - an) & _68_MAX
            return ("m", a[reg]), pc
        if mode == 5:
            disp = self._signed16(self._read(pc, 2))
            return ("m", (a[reg] + disp) & _68_MAX), pc + 2
        if mode == 6:
            ext = self._read(pc, 2)
            if ext & 0x0100 and not self._brief_only:
                addr, newpc = self._full_ea_addr(d, a, a[reg], ext, pc)
                return ("m", addr), newpc
            disp = ext & 0xFF
            if disp & 0x80:
                disp -= 0x100
            idx = (ext >> 12) & 7
            index = a[idx] if ext & 0x8000 else d[idx]
            if not ext & 0x0800:
                index = self._signed16(index & 0xFFFF)
            if not self._brief_only:
                index <<= (ext >> 9) & 3
            return ("m", (a[reg] + disp + index) & _68_MAX), pc + 2
        if mode == 7:
            if reg == 0:
                addr = self._signed16(self._read(pc, 2))
                return ("m", addr & _68_MAX), pc + 2
            if reg == 1:
                return ("m", self._read(pc, 4)), pc + 4
            if reg == 2:
                disp = self._signed16(self._read(pc, 2))
                return ("m", (pc + disp) & _68_MAX), pc + 2
            if reg == 3:
                ext = self._read(pc, 2)
                if ext & 0x0100 and not self._brief_only:
                    addr, newpc = self._full_ea_addr(d, a, pc, ext, pc)
                    return ("m", addr), newpc
                disp = ext & 0xFF
                if disp & 0x80:
                    disp -= 0x100
                idx = (ext >> 12) & 7
                index = a[idx] if ext & 0x8000 else d[idx]
                if not ext & 0x0800:
                    index = self._signed16(index & 0xFFFF)
                if not self._brief_only:
                    index <<= (ext >> 9) & 3
                return ("m", (pc + disp + index) & _68_MAX), pc + 2
            if reg == 4:
                v = self._read(pc, 4 if size == 2 else 2)
                if size == 0:
                    v &= 0xFF
                elif size == 1:
                    v &= 0xFFFF
                return ("imm", v), pc + (4 if size == 2 else 2)
        raise AsmError("unsupported 68000 addressing mode")

    @staticmethod
    def _bits(size: int) -> int:
        return {0: 8, 1: 16, 2: 32}[size]

    def _get(self, c: tuple[str, int], size: int,
             d: list[int], a: list[int]) -> int:
        kind, v = c
        mask = (1 << self._bits(size)) - 1
        if kind == "d":
            return d[v] & mask
        if kind == "a":
            return a[v] & mask
        if kind == "imm":
            return v & mask
        return self._read(v, {0: 1, 1: 2, 2: 4}[size]) & mask

    def _set(self, c: tuple[str, int], size: int, v: int,
             d: list[int], a: list[int]) -> None:
        kind, reg = c
        if kind == "d":
            if size == 0:
                d[reg] = (d[reg] & ~0xFF) | (v & 0xFF)
            elif size == 1:
                d[reg] = (d[reg] & ~0xFFFF) | (v & 0xFFFF)
            else:
                d[reg] = v & _68_MAX
        elif kind == "a":
            a[reg] = v & _68_MAX
        else:
            self._write(reg, {0: 1, 1: 2, 2: 4}[size], v)

    @staticmethod
    def _cond(cc: int, n: int, z: int, v: int, c: int) -> bool:
        if cc == 0:
            return True
        if cc == 1:
            return False
        if cc == 2:
            return not c and not z
        if cc == 3:
            return bool(c or z)
        if cc == 4:
            return not c
        if cc == 5:
            return bool(c)
        if cc == 6:
            return not z
        if cc == 7:
            return bool(z)
        if cc == 8:
            return not v
        if cc == 9:
            return bool(v)
        if cc == 10:
            return not n
        if cc == 11:
            return bool(n)
        if cc == 12:
            return n == v
        if cc == 13:
            return n != v
        if cc == 14:
            return not z and n == v
        return bool(z or n != v)

    def _flags(self, f: list[int], result: int, size: int,
               carry: int, overflow: int) -> None:
        bits = self._bits(size)
        result &= (1 << bits) - 1
        f[0] = (result >> (bits - 1)) & 1
        f[1] = int(result == 0)
        f[2] = overflow
        f[3] = carry

    def _ea_fp(self, d: list[int], a: list[int], mode: int, reg: int,
               nbytes: int, pc: int) -> tuple[tuple[str, int], int]:
        if mode == 0:
            return ("d", reg), pc
        if mode == 1:
            return ("a", reg), pc
        if mode == 2:
            return ("m", a[reg]), pc
        # 68000: byte predec/postinc on A7 uses 2 to keep stack word-aligned.
        an = 2 if (nbytes == 1 and reg == 7) else nbytes
        if mode == 3:
            addr = a[reg]
            a[reg] = (a[reg] + an) & 0xFFFFFFFF
            return ("m", addr), pc
        if mode == 4:
            a[reg] = (a[reg] - an) & 0xFFFFFFFF
            return ("m", a[reg]), pc
        if mode == 5:
            disp = self._signed16(self._read(pc, 2))
            return ("m", (a[reg] + disp) & 0xFFFFFFFF), pc + 2
        if mode == 6:
            ext = self._read(pc, 2)
            disp = ext & 0xFF
            if disp & 0x80:
                disp -= 0x100
            idx = (ext >> 12) & 7
            index = a[idx] if ext & 0x8000 else d[idx]
            if not ext & 0x0800:
                index = self._signed16(index & 0xFFFF)
            index <<= (ext >> 9) & 3
            return ("m", (a[reg] + disp + index) & 0xFFFFFFFF), pc + 2
        if reg == 0:
            addr = self._signed16(self._read(pc, 2)) & 0xFFFFFFFF
            return ("m", addr), pc + 2
        if reg == 1:
            return ("m", self._read(pc, 4)), pc + 4
        if reg == 2:
            disp = self._signed16(self._read(pc, 2))
            return ("m", (pc + disp) & 0xFFFFFFFF), pc + 2
        if reg == 3:
            ext = self._read(pc, 2)
            disp = ext & 0xFF
            if disp & 0x80:
                disp -= 0x100
            idx = (ext >> 12) & 7
            index = a[idx] if ext & 0x8000 else d[idx]
            if not ext & 0x0800:
                index = self._signed16(index & 0xFFFF)
            index <<= (ext >> 9) & 3
            return ("m", (pc + disp + index) & 0xFFFFFFFF), pc + 2
        if reg == 4:
            data = bytes(self._read(pc + i, 1) for i in range(nbytes))
            return ("imm", int.from_bytes(data, "big")), pc + nbytes
        raise AsmError("unsupported 68000 FPU addressing mode")

    def _fp_read(self, c: tuple[str, int], fmt: str,
                 d: list[int]) -> float:
        kind, loc = c
        if kind == "d":
            if fmt == "B":
                return float(self._signed8(d[loc] & 0xFF))
            if fmt == "W":
                return float(self._signed16(d[loc] & 0xFFFF))
            if fmt == "L":
                return float(self._signed32(d[loc]))
            if fmt == "S":
                return struct.unpack(">f", (d[loc] & 0xFFFFFFFF).to_bytes(
                    4, "big"))[0]
            if fmt == "D":
                bits = ((d[loc] & 0xFFFFFFFF) << 32) | \
                    (d[(loc + 1) & 7] & 0xFFFFFFFF)
                return struct.unpack(">d", bits.to_bytes(8, "big"))[0]
        if kind == "a" and fmt == "L":
            return float(self._signed32(d[loc]))
        if kind == "m":
            size = _M68K_FP_SIZE.get(fmt)
            if size is None:
                raise AsmError("unknown 68000 FPU source format")
            data = bytes(self._read(loc + i, 1) for i in range(size))
            if fmt == "B":
                return float(self._signed8(data[0]))
            if fmt == "W":
                return float(self._signed16(int.from_bytes(data, "big")))
            if fmt == "L":
                return float(self._signed32(int.from_bytes(data, "big")))
            if fmt == "S":
                return struct.unpack(">f", data)[0]
            if fmt == "D":
                return struct.unpack(">d", data)[0]
            raw = int.from_bytes(data, "big")
            return (self._ext_to_float(raw) if fmt == "X"
                    else self._packed_to_float(raw))
        if kind == "imm":
            size = _M68K_FP_SIZE.get(fmt)
            if size is None:
                raise AsmError("unknown 68000 FPU source format")
            data = int(loc & ((1 << (8 * size)) - 1)).to_bytes(size, "big")
            if fmt == "B":
                return float(self._signed8(data[0]))
            if fmt == "W":
                return float(self._signed16(int.from_bytes(data, "big")))
            if fmt == "L":
                return float(self._signed32(int.from_bytes(data, "big")))
            if fmt == "S":
                return struct.unpack(">f", data)[0]
            if fmt == "D":
                return struct.unpack(">d", data)[0]
            raw = int.from_bytes(data, "big")
            return (self._ext_to_float(raw) if fmt == "X"
                    else self._packed_to_float(raw))
        raise AsmError("unsupported 68000 FPU source")

    def _fp_write(self, c: tuple[str, int], fmt: str, value: float,
                  d: list[int], k: int = 0) -> None:
        kind, loc = c
        if fmt == "B":
            raw = int(value) & 0xFF
            size = 1
        elif fmt == "W":
            raw = int(value) & 0xFFFF
            size = 2
        elif fmt == "L":
            raw = int(value) & 0xFFFFFFFF
            size = 4
        elif fmt == "S":
            raw = int.from_bytes(struct.pack(">f", value), "big")
            size = 4
        elif fmt == "D":
            raw = int.from_bytes(struct.pack(">d", value), "big")
            size = 8
        elif fmt == "X":
            raw = int.from_bytes(self._float_to_ext(value), "big")
            size = 12
        elif fmt == "P":
            raw = int.from_bytes(self._float_to_packed(value, k), "big")
            size = 12
        else:
            raise AsmError("unknown 68000 FPU destination format")
        if kind == "d":
            if fmt == "D":
                d[loc] = (raw >> 32) & 0xFFFFFFFF
                d[(loc + 1) & 7] = raw & 0xFFFFFFFF
            elif fmt in ("B", "W", "L", "S"):
                d[loc] = raw & 0xFFFFFFFF
            else:
                raise AsmError(
                    "68000 FPU extended/packed destination needs memory")
            return
        if kind == "m":
            for i in range(size):
                self._write(loc + i, 1, (raw >> (8 * (size - 1 - i))) & 0xFF)
            return
        raise AsmError("unsupported 68000 FPU destination")

    def run(self, start: int, max_steps: int = 200000, trace_cb=None, ssp: int | None = None) -> int:
        """Run from start. If trace_cb is provided, called as trace_cb(pc, op, self)
        before each instruction executes (pc/op are the fetched instruction)."""
        d = [0] * 8
        a = [0] * 8
        a[7] = 0x10000 if ssp is None else (ssp & _68_MAX)
        pc = start & _68_MAX
        f = [0, 0, 0, 0]       # N Z V C
        xf = 0
        usp = 0
        ctrl: dict[int, int] = {}
        self._ctrl = ctrl
        fpr = [0.0] * 8
        fpcc = 0
        fpcr = 0
        fpsr = 0
        fpiar = 0
        mmu = self._mmu = {name: 0 for name in _M68K_MMU_REGS}
        self._atc = {}
        self._sr = 0x2700

        def pmmu_cond(code: int) -> bool:
            bit = 15 - (code // 2)
            value = (mmu["MMUSR"] >> bit) & 1
            return bool(value) if code % 2 == 0 else not value

        def get_ccr() -> int:
            return (xf << 4) | (f[0] << 3) | (f[1] << 2) | (f[2] << 1) | f[3]

        def get_sr() -> int:
            return (self._sr & 0xFFE0) | get_ccr()

        def set_ccr(v: int) -> None:
            nonlocal xf
            xf = (v >> 4) & 1
            f[0] = (v >> 3) & 1
            f[1] = (v >> 2) & 1
            f[2] = (v >> 1) & 1
            f[3] = v & 1

        ssp_saved = 0

        def set_sr(v: int) -> None:
            # Changing S swaps the active stack pointer: A7 is the SSP in
            # supervisor mode and the USP in user mode (68000 PRM).
            nonlocal usp, ssp_saved
            if (v ^ self._sr) & 0x2000:
                if v & 0x2000:
                    usp = a[7]
                    a[7] = ssp_saved
                else:
                    ssp_saved = a[7]
                    a[7] = usp
            if self._brief_only:
                v &= 0xA71F   # 68000/010: T, S, I2-I0 and CCR only
            self._sr = v & 0xFFFF
            set_ccr(v & 0x1F)

        def imm(n: int) -> int:
            nonlocal pc
            v = self._read(pc, n)
            pc = (pc + n) & _68_MAX
            return v

        irq_source = self.irq_source
        stopped = False
        for _ in range(max_steps):
            try:
                if pc == 0xFFFFFFF0:
                    self.pc, self.d, self.a = pc, d, a
                    return d[0]
                if irq_source is not None:
                    level = irq_source()
                    if level and level > (self._sr >> 8) & 7:
                        # Autovectored interrupt (68000 PRM): S set, T clear,
                        # mask := level; PC and the old SR pushed.
                        old_sr = get_sr()
                        set_sr(((old_sr | 0x2000) & ~0x8700) | (level << 8))
                        a[7] = (a[7] - 4) & _68_MAX
                        self._write(a[7], 4, pc)
                        a[7] = (a[7] - 2) & _68_MAX
                        self._write(a[7], 2, old_sr)
                        pc = self._read((24 + level) * 4, 4) & _68_MAX
                        stopped = False
                    if stopped:
                        continue
                op = self._read(pc, 2, fetch=True)
                self.pc, self.d, self.a, self.f, self.xf = pc, d, a, f, xf
                self.sr = get_sr()
                if trace_cb is not None:
                    trace_cb(pc, op, self)
                hooks = getattr(self, 'pc_hooks', None)
                if hooks:
                    fn = hooks.get(pc & 0xFFFFFF)
                    if fn is not None:
                        npc = fn(self, pc & 0xFFFFFF, op, d, a, f)
                        if npc is not None:
                            pc = npc & _68_MAX
                            continue
                pc = (pc + 2) & _68_MAX
                if op in (0x4AC8, 0x4ACC):
                    continue
                if op == 0xF800:
                    imm(2)
                    value = imm(2)
                    set_ccr(value & 0x1F)
                    return d[0]
                if (op & 0xFFF8) in (0xF5C8, 0xF588):
                    # PLPAR/PLPAW: probe (An) in the data space and load the
                    # translated address back into An.
                    reg = op & 7
                    try:
                        a[reg] = self._translate(a[reg], op == 0xF588)
                    except AsmError:
                        a[reg] = 0
                    continue
                if (op & 0xFF00) == 0xF400:
                    continue
                if (op & 0xFFF0) == 0xF510:               # PFLUSHAN/PFLUSHA
                    self._flush_atc()
                    continue
                if (op & 0xFFF8) in (0xF500, 0xF508):     # PFLUSHN/PFLUSH
                    if op & 8:
                        self._flush_atc(addr=a[op & 7])
                    else:
                        self._flush_atc()
                    continue
                if (op & 0xFFF8) in (0xF548, 0xF568):      # PTESTW/PTESTR (An)
                    addr = a[op & 7]
                    write = not bool(op & 0x20)
                    self._ptest(addr, write, 7)
                    continue
                if (op & 0xFFC0) in (0xF100, 0xF140):
                    self._ea(d, a, (op >> 3) & 7, op & 7, 2, pc)
                    continue
                if (op & 0xFF00) == 0xF000 and \
                        (op & 0xFFC0) not in (0xF040, 0xF080, 0xF0C0) and (
                            op == 0xF000 or ((op >> 3) & 7) in (2, 5, 6) or
                            (((op >> 3) & 7) == 7 and (op & 7) < 2)):
                    cmd = imm(2)
                    mode = (cmd >> 10) & 7
                    if cmd == 0xA000:                  # PFLUSHR
                        loc, pc = self._ea(d, a, (op >> 3) & 7, op & 7, 2, pc)
                        if loc[0] == "m":
                            self._flush_atc(addr=loc[1])
                        continue
                    if (cmd & 0xFFC0) == 0x2800 or \
                            (cmd & 0xFFF8) == 0x2C00:  # PVALID
                        self._ea(d, a, (op >> 3) & 7, op & 7, 2, pc)
                        continue
                    if (cmd & 0xFC00) in (0x3400, 0x3C00):  # PFLUSHS
                        fc = cmd & 7
                        mask = (cmd >> 5) & 7
                        if op != 0xF000:
                            loc, pc = self._ea(d, a, (op >> 3) & 7, op & 7,
                                               2, pc)
                            self._flush_atc(fc, mask,
                                            loc[1] if loc[0] == "m" else None)
                        else:
                            self._flush_atc(fc, mask)
                        continue
                    if (cmd & 0xE000) == 0x2000:
                        if mode == 0:                  # PLOADR/PLOADW
                            loc, pc = self._ea(d, a, (op >> 3) & 7, op & 7,
                                               2, pc)
                            if loc[0] == "m":
                                try:
                                    self._translate(
                                        loc[1], not bool(cmd & 0x200))
                                except AsmError:
                                    pass
                            continue
                        if mode in (4, 6):             # PFLUSH fc,mask[,ea]
                            fc = cmd & 7
                            mask = (cmd >> 5) & 7
                            if mode == 6:
                                loc, pc = self._ea(d, a, (op >> 3) & 7, op & 7,
                                                   2, pc)
                                self._flush_atc(
                                    fc, mask,
                                    loc[1] if loc[0] == "m" else None)
                            else:
                                self._flush_atc(fc, mask)
                            continue
                    if (cmd & 0xC000) == 0x8000:       # PTEST
                        loc, pc = self._ea(d, a, (op >> 3) & 7, op & 7, 2, pc)
                        if loc[0] != "m":
                            raise AsmError("bad 68000 PTEST address")
                        level = (cmd >> 10) & 7 or 7
                        write = not bool(cmd & 0x200)
                        _phys, _status, last = self._ptest(
                            loc[1], write, level)
                        if cmd & 0x100 and last is not None:
                            a[(cmd >> 5) & 7] = last
                        continue
                    preg = (cmd >> 10) & 0x1F
                    rw = (cmd >> 9) & 1
                    fd = (cmd >> 8) & 1
                    names = {0x10: "TC", 0x12: "SRP", 0x13: "CRP",
                             0x02: "TT0", 0x03: "TT1", 0x18: "MMUSR"}
                    name = names.get(preg)
                    if name is None or (cmd & 0xFF) or (rw and fd):
                        # Unknown PMMU sub-op: take F-line trap
                        saved_sr = get_sr()
                        set_sr(saved_sr | 0x2000)
                        a[7] = (a[7] - 4) & _68_MAX
                        self._write(a[7], 4, pc)
                        a[7] = (a[7] - 2) & _68_MAX
                        self._write(a[7], 2, saved_sr)
                        pc = self._read(11 * 4, 4) & _68_MAX
                        continue
                    size = _M68K_MMU_REGS[name][1]
                    loc, pc = self._ea(d, a, (op >> 3) & 7, op & 7,
                                       1 if size == 2 else 2, pc)
                    if loc[0] != "m":
                        saved_sr = get_sr()
                        set_sr(saved_sr | 0x2000)
                        a[7] = (a[7] - 4) & _68_MAX
                        self._write(a[7], 4, pc)
                        a[7] = (a[7] - 2) & _68_MAX
                        self._write(a[7], 2, saved_sr)
                        pc = self._read(11 * 4, 4) & _68_MAX
                        continue
                    addr = loc[1] & _68_MAX
                    if rw:
                        value = mmu[name] & ((1 << (size * 8)) - 1)
                        if size == 8:
                            self._write(addr, 4, value >> 32)
                            self._write((addr + 4) & _68_MAX, 4, value)
                        else:
                            self._write(addr, size, value)
                    else:
                        if size == 8:
                            hi = self._read(addr, 4)
                            lo = self._read((addr + 4) & _68_MAX, 4)
                            mmu[name] = (hi << 32) | lo
                        else:
                            mmu[name] = self._read(addr, size)
                        if name in ("TC", "SRP", "CRP") and not fd:
                            self._flush_atc()
                    continue
                if self.copro == "68851" and \
                        (op & 0xFFC0) in (0xF080, 0xF0C0):
                    cond = op & 0xF
                    base_pc = pc
                    if op & 0x40:
                        off = self._signed32(imm(4))
                    else:
                        off = self._signed16(imm(2))
                    if pmmu_cond(cond):
                        pc = (base_pc + off) & _68_MAX
                    continue
                if self.copro == "68851" and \
                        (op & 0xFFF8) == 0xF048:
                    dn = op & 7
                    base_pc = pc
                    cond = imm(2)
                    off = self._signed16(imm(2))
                    if not pmmu_cond(cond):
                        d[dn] = (d[dn] & 0xFFFF0000) | ((d[dn] - 1) & 0xFFFF)
                        if (d[dn] & 0xFFFF) != 0xFFFF:
                            pc = (base_pc + off) & _68_MAX
                    continue
                if self.copro == "68851" and op in (0xF07A, 0xF07B, 0xF07C):
                    cond = imm(2)
                    if pmmu_cond(cond):
                        return d[0]
                    if op == 0xF07A:
                        imm(2)
                    elif op == 0xF07B:
                        imm(4)
                    continue
                if self.copro == "68851" and \
                        (op & 0xFFC0) == 0xF040:
                    cond = imm(2)
                    loc, pc = self._ea(d, a, (op >> 3) & 7, op & 7, 0, pc)
                    value = 0xFF if pmmu_cond(cond) else 0
                    self._set(loc, 0, value, d, a)
                    continue
                if (op & 0xFFF8) == 0xF048:
                    dn = op & 7
                    cc = imm(2) & 0x1F
                    base_pc = pc
                    off = self._signed16(imm(2))
                    if self._fp_cond(cc, fpcc):
                        continue
                    d[dn] = (d[dn] & 0xFFFF0000) | ((d[dn] - 1) & 0xFFFF)
                    if (d[dn] & 0xFFFF) != 0xFFFF:
                        pc = (base_pc + off) & _68_MAX
                    continue
                if (op & 0xFFC0) == 0xF040:
                    cc = imm(2) & 0x1F
                    loc, pc = self._ea_fp(d, a, (op >> 3) & 7, op & 7, 1, pc)
                    value = 0xFF if self._fp_cond(cc, fpcc) else 0
                    if loc[0] == "m":
                        self._write(loc[1], 1, value)
                    elif loc[0] == "d":
                        d[loc[1]] = (d[loc[1]] & 0xFFFFFF00) | value
                    else:
                        raise AsmError("bad 68000 FScc destination")
                    continue
                if (op & 0xFFC0) in (0xF080, 0xF0C0):
                    cc = op & 0x1F
                    base_pc = pc
                    if op & 0x40:
                        off = self._signed32(imm(4))
                    else:
                        off = self._signed16(imm(2))
                    if self._fp_cond(cc, fpcc):
                        pc = (base_pc + off) & _68_MAX
                    continue
                if (op & 0xFFC0) == 0xF200:
                    cmd = imm(2)
                    opclass = (cmd >> 13) & 7
                    rx = (cmd >> 10) & 7
                    ry = (cmd >> 7) & 7
                    ext = cmd & 0x7F
                    ea_code = op & 0x3F
                    mode = (ea_code >> 3) & 7
                    reg = ea_code & 7
                    invfmt = {v: k for k, v in _M68K_FP_FMT.items()}

                    def safe(fn: Callable[..., float], *args: float) -> float:
                        try:
                            return fn(*args)
                        except (ValueError, OverflowError, ZeroDivisionError):
                            return math.nan

                    if opclass in (6, 7):
                        store = opclass == 7
                        mode_bits = (cmd >> 11) & 3
                        dynamic = bool(mode_bits & 1)
                        pre = not (mode_bits & 2)
                        if dynamic:
                            mask = d[(cmd >> 4) & 7] & 0xFF
                        else:
                            mask = cmd & 0xFF
                        count = mask.bit_count()
                        nbytes = 12 * count
                        if pre:
                            if not store:
                                raise AsmError("bad 68000 FMOVEM direction")
                            loc, pc = self._ea_fp(d, a, 4, reg, nbytes, pc)
                            addr = loc[1]
                        else:
                            loc, pc = self._ea_fp(d, a, mode, reg, nbytes, pc)
                            if loc[0] != "m":
                                raise AsmError("bad 68000 FMOVEM address")
                            addr = loc[1]
                        k = 0
                        for n in range(8):
                            bit = (1 << n) if pre else (1 << (7 - n))
                            if not mask & bit:
                                continue
                            spot = (addr + 12 * k) & _68_MAX
                            if store:
                                fpdata = self._float_to_ext(fpr[n])
                                for i, b in enumerate(fpdata):
                                    self._write(spot + i, 1, b)
                            else:
                                raw = int.from_bytes(bytes(
                                    self._read(spot + i, 1) for i in range(12)),
                                    "big")
                                fpr[n] = self._ext_to_float(raw)
                            k += 1
                        continue
                    if opclass in (4, 5):
                        store = opclass == 5
                        list_bits = (cmd >> 10) & 7
                        count = list_bits.bit_count()
                        if count == 0:
                            continue
                        if count == 1:
                            which = (4 if list_bits & 4 else
                                     2 if list_bits & 2 else 1)
                            loc, pc = self._ea_fp(d, a, mode, reg, 4, pc)
                            if store:
                                value = fpcr if which == 4 else (
                                    fpsr if which == 2 else fpiar)
                                if loc[0] == "d":
                                    d[loc[1]] = value & _68_MAX
                                elif loc[0] == "a":
                                    a[loc[1]] = value & _68_MAX
                                elif loc[0] == "m":
                                    self._write(loc[1], 4, value)
                                else:
                                    raise AsmError("bad 68000 FMOVE control dest")
                            else:
                                if loc[0] == "d":
                                    value = d[loc[1]]
                                elif loc[0] == "a":
                                    value = a[loc[1]]
                                elif loc[0] == "m":
                                    value = self._read(loc[1], 4)
                                elif loc[0] == "imm":
                                    value = loc[1] & _68_MAX
                                else:
                                    raise AsmError("bad 68000 FMOVE control source")
                                if which == 4:
                                    fpcr = value & _68_MAX
                                elif which == 2:
                                    fpsr = value & _68_MAX
                                    fpcc = (value >> 24) & 0xF
                                else:
                                    fpiar = value & _68_MAX
                            continue
                        loc, pc = self._ea_fp(d, a, mode, reg, 4 * count, pc)
                        if loc[0] != "m":
                            raise AsmError("bad 68000 FMOVEM control address")
                        addr = loc[1]
                        k = 0
                        for bit, slot in ((4, "fpcr"), (2, "fpsr"), (1, "fpiar")):
                            if not list_bits & bit:
                                continue
                            spot = (addr + 4 * k) & _68_MAX
                            if store:
                                value = fpcr if slot == "fpcr" else (
                                    fpsr if slot == "fpsr" else fpiar)
                                self._write(spot, 4, value)
                            else:
                                value = self._read(spot, 4)
                                if slot == "fpcr":
                                    fpcr = value
                                elif slot == "fpsr":
                                    fpsr = value
                                    fpcc = (value >> 24) & 0xF
                                else:
                                    fpiar = value
                            k += 1
                        continue
                    if opclass == 2 and (cmd & 0xFC00) == 0x5C00:
                        fpr[ry] = _M68K_FP_ROM.get(ext, math.nan)
                        continue
                    if opclass in (0, 2) and (cmd & 0x78) == 0x30:
                        if opclass == 0:
                            src_value = fpr[reg]
                        else:
                            fmt = invfmt.get(rx)
                            if fmt is None:
                                raise AsmError("unsupported 68000 FPU format")
                            nbytes = _M68K_FP_SIZE[fmt]
                            loc, pc = self._ea_fp(d, a, mode, reg, nbytes, pc)
                            src_value = self._fp_read(loc, fmt, d)
                        fpr[ry] = safe(math.cos, src_value)
                        fpr[ext & 7] = safe(math.sin, src_value)
                        continue
                    if opclass == 0:
                        src_value = fpr[rx]
                        dest = ry
                    elif opclass == 2:
                        fmt = invfmt.get(rx)
                        if fmt is None:
                            raise AsmError("unsupported 68000 FPU format")
                        if mode == 7 and reg == 4:
                            isize = _M68K_FP_IMM[fmt]
                            raw = int.from_bytes(bytes(
                                self._read(pc + i, 1) for i in range(isize)),
                                "big")
                            pc = (pc + isize) & _68_MAX
                            src_value = self._fp_read(("imm", raw), fmt, d)
                        else:
                            nbytes = _M68K_FP_SIZE[fmt]
                            loc, pc = self._ea_fp(d, a, mode, reg, nbytes, pc)
                            src_value = self._fp_read(loc, fmt, d)
                        dest = ry
                    elif opclass == 3:
                        fmt = invfmt.get(rx)
                        if fmt is None:
                            raise AsmError("unsupported 68000 FPU format")
                        k = 0
                        if fmt == "P":
                            k = ext - 0x80 if ext & 0x40 else ext
                        elif ext != 0:
                            raise AsmError("unsupported 68000 FPU move form")
                        nbytes = _M68K_FP_SIZE[fmt]
                        loc, pc = self._ea_fp(d, a, mode, reg, nbytes, pc)
                        self._fp_write(loc, fmt, fpr[ry], d, k)
                        continue
                    else:
                        raise AsmError("unsupported 68000 FPU command")

                    if ext == 0x00:
                        fpr[dest] = src_value
                    elif ext == 0x01:
                        fpr[dest] = float(round(src_value))
                    elif ext == 0x03:
                        fpr[dest] = float(int(src_value))
                    elif ext == 0x04:
                        fpr[dest] = safe(math.sqrt, src_value) \
                            if src_value >= 0 else math.nan
                    elif ext == 0x18:
                        fpr[dest] = abs(src_value)
                    elif ext == 0x1A:
                        fpr[dest] = -src_value
                    elif ext == 0x22:
                        fpr[dest] = fpr[dest] + src_value
                    elif ext == 0x23:
                        fpr[dest] = fpr[dest] * src_value
                    elif ext == 0x20:
                        if src_value == 0.0:
                            fpr[dest] = math.copysign(
                                math.inf, fpr[dest]) if fpr[dest] else math.nan
                        else:
                            fpr[dest] = fpr[dest] / src_value
                    elif ext == 0x28:
                        fpr[dest] = fpr[dest] - src_value
                    elif ext == 0x38:
                        left, right = fpr[dest], src_value
                        if math.isnan(left) or math.isnan(right):
                            fpcc = 1
                        else:
                            fpcc = (int(left < right) << 3) | \
                                (int(left == right) << 2)
                            if math.isinf(left) and math.isinf(right):
                                fpcc |= 2
                        fpsr = (fpsr & 0x00FFFFFF) | (fpcc << 24)
                        f[0] = int(left < right)
                        f[1] = int(left == right)
                        f[2] = 0
                        f[3] = int(left < right)
                    elif ext == 0x3A:
                        if math.isnan(src_value):
                            fpcc = 1
                        else:
                            fpcc = (int(src_value < 0) << 3) | \
                                (int(src_value == 0) << 2)
                            if math.isinf(src_value):
                                fpcc |= 2
                        fpsr = (fpsr & 0x00FFFFFF) | (fpcc << 24)
                        f[0] = int(src_value < 0)
                        f[1] = int(src_value == 0)
                        f[2] = f[3] = 0
                    elif ext == 0x0E:
                        fpr[dest] = safe(math.sin, src_value)
                    elif ext == 0x1D:
                        fpr[dest] = safe(math.cos, src_value)
                    elif ext == 0x0F:
                        fpr[dest] = safe(math.tan, src_value)
                    elif ext == 0x0C:
                        fpr[dest] = safe(math.asin, src_value)
                    elif ext == 0x1C:
                        fpr[dest] = safe(math.acos, src_value)
                    elif ext == 0x0A:
                        fpr[dest] = safe(math.atan, src_value)
                    elif ext == 0x02:
                        fpr[dest] = safe(math.sinh, src_value)
                    elif ext == 0x19:
                        fpr[dest] = safe(math.cosh, src_value)
                    elif ext == 0x09:
                        fpr[dest] = safe(math.tanh, src_value)
                    elif ext == 0x0D:
                        fpr[dest] = safe(math.atanh, src_value)
                    elif ext == 0x14:
                        fpr[dest] = safe(math.log, src_value)
                    elif ext == 0x16:
                        fpr[dest] = safe(math.log2, src_value)
                    elif ext == 0x15:
                        fpr[dest] = safe(math.log10, src_value)
                    elif ext == 0x06:
                        fpr[dest] = safe(math.log1p, src_value)
                    elif ext == 0x10:
                        fpr[dest] = safe(math.exp, src_value)
                    elif ext == 0x08:
                        fpr[dest] = safe(math.expm1, src_value)
                    elif ext == 0x11:
                        fpr[dest] = safe(lambda x: 2.0 ** x, src_value)
                    elif ext == 0x12:
                        fpr[dest] = safe(lambda x: 10.0 ** x, src_value)
                    elif ext == 0x1E:
                        fpr[dest] = float(math.frexp(src_value)[1] - 1)
                    elif ext == 0x1F:
                        fpr[dest] = math.frexp(src_value)[0] * 2.0
                    elif ext == 0x21:
                        fpr[dest] = safe(math.fmod, fpr[dest], src_value)
                    elif ext == 0x25:
                        fpr[dest] = safe(math.remainder, fpr[dest], src_value)
                    elif ext == 0x26:
                        fpr[dest] = fpr[dest] * (2.0 ** int(src_value))
                    elif ext == 0x24:
                        fpr[dest] = (fpr[dest] / src_value) if src_value else math.nan
                    elif ext == 0x27:
                        fpr[dest] = fpr[dest] * src_value
                    else:
                        raise AsmError(
                            "unsupported 68000 FPU operation %02X" % ext)
                    continue
                if op == 0x4E71:
                    continue
                if op == 0x4E75:
                    if a[7] == 0x10000:
                        return d[0]
                    pc = self._read(a[7], 4)
                    a[7] = (a[7] + 4) & _68_MAX
                    continue
                if op == 0x4E77:
                    if a[7] == 0x10000:
                        return d[0]
                    cc = self._read(a[7], 2)
                    a[7] = (a[7] + 2) & _68_MAX
                    pc = self._read(a[7], 4)
                    a[7] = (a[7] + 4) & _68_MAX
                    f[0] = (cc >> 3) & 1
                    f[1] = (cc >> 2) & 1
                    f[2] = (cc >> 1) & 1
                    f[3] = cc & 1
                    xf = (cc >> 4) & 1
                    continue
                if op == 0x4AFC:                          # ILLEGAL
                    old_sr = get_sr()  # push the SR from before the exception
                    set_sr(old_sr | 0x2000)
                    a[7] = (a[7] - 4) & _68_MAX
                    self._write(a[7], 4, pc)
                    a[7] = (a[7] - 2) & _68_MAX
                    self._write(a[7], 2, old_sr)
                    pc = self._read(4 * 4, 4) & _68_MAX
                    continue
                if op in (0x4E7A, 0x4E7B):                # MOVEC
                    ext_mc = imm(2)
                    regcode = (ext_mc >> 12) & 0xF
                    crcode = ext_mc & 0xFFF
                    to_reg = op == 0x4E7A
                    if regcode < 8:
                        old = d[regcode]
                    else:
                        old = a[regcode - 8]
                    if to_reg:
                        value = usp if crcode == 0x800 else ctrl.get(crcode, 0)
                        if regcode < 8:
                            d[regcode] = value & _68_MAX
                        else:
                            a[regcode - 8] = value & _68_MAX
                    elif crcode == 0x800:
                        usp = old & _68_MAX
                    else:
                        ctrl[crcode] = old & _68_MAX
                        if crcode in (0x003, 0x805, 0x806):
                            self._flush_atc()
                    continue
                if op in (0x0CFC, 0x0EFC):                # CAS2
                    size = 1 if op == 0x0CFC else 2
                    bits = {1: 16, 2: 32}[size]
                    mask = (1 << bits) - 1
                    ext1 = imm(2)
                    ext2 = imm(2)
                    rn1, du1, dc1 = (ext1 >> 12) & 0xF, (ext1 >> 6) & 7, ext1 & 7
                    rn2, du2, dc2 = (ext2 >> 12) & 0xF, (ext2 >> 6) & 7, ext2 & 7
                    addr1 = a[rn1 - 8] if rn1 >= 8 else d[rn1]
                    addr2 = a[rn2 - 8] if rn2 >= 8 else d[rn2]
                    nb = 2 if size == 1 else 4
                    mem1 = self._read(addr1, nb) & mask
                    mem2 = self._read(addr2, nb) & mask
                    res1 = (mem1 - (d[dc1] & mask)) & mask
                    ok1 = res1 == 0
                    res2 = (mem2 - (d[dc2] & mask)) & mask
                    ok2 = res2 == 0
                    result = res1 if not ok1 else res2
                    f[0] = (result >> (bits - 1)) & 1
                    f[1] = int(result == 0)
                    f[2] = 0
                    f[3] = int(mem1 < (d[dc1] & mask)) if not ok1 else \
                        int(mem2 < (d[dc2] & mask))
                    if ok1 and ok2:
                        self._write(addr1, nb, d[du1] & mask)
                        self._write(addr2, nb, d[du2] & mask)
                    else:
                        if not ok1:
                            d[dc1] = (d[dc1] & ~mask) | mem1
                        if not ok2:
                            d[dc2] = (d[dc2] & ~mask) | mem2
                    continue
                if (op & 0xFFC0) in (0x0AC0, 0x0CC0, 0x0EC0):  # CAS
                    size = 0 if (op & 0x0E00) == 0x0A00 else (
                        1 if (op & 0x0E00) == 0x0C00 else 2)
                    ea_cas, pc = self._ea(d, a, (op >> 3) & 7, op & 7, size, pc)
                    ext_cas = imm(2)
                    du = (ext_cas >> 6) & 7
                    dc = ext_cas & 7
                    bits = {0: 8, 1: 16, 2: 32}[size]
                    mask = (1 << bits) - 1
                    mem = self._get(ea_cas, size, d, a) & mask
                    dcval = d[dc] & mask
                    result = (mem - dcval) & mask
                    f[0] = (result >> (bits - 1)) & 1
                    f[1] = int(result == 0)
                    f[2] = 0
                    f[3] = int(mem < dcval)
                    if mem == dcval:
                        self._set(ea_cas, size, d[du] & mask, d, a)
                    else:
                        d[dc] = (d[dc] & ~mask) | mem
                    continue
                # MOVES (68010+) removed: mask incorrectly matched 68000 MOVE.B (0x1600).
                if (op & 0xFFC0) == 0x06C0:
                    if (op & 0x003F) <= 0x0F:             # RTM
                        if a[7] == 0x10000:
                            return d[0]
                        pc = self._read(a[7], 4)
                        a[7] = (a[7] + 4) & _68_MAX
                    else:                                 # CALLM
                        ea_cm, pc = self._ea(d, a, (op >> 3) & 7, op & 7, 2, pc)
                        imm(2)
                        if ea_cm[0] != "m":
                            raise AsmError("68000 CALLM needs a memory descriptor")
                        entry = self._read((ea_cm[1] + 4) & _68_MAX, 4)
                        a[7] = (a[7] - 4) & _68_MAX
                        self._write(a[7], 4, pc)
                        pc = entry
                    continue
                if (op & 0xFFF8) == 0x4808:               # LINK.L
                    an_link = op & 7
                    disp_link = self._signed32(imm(4))
                    a[7] = (a[7] - 4) & _68_MAX
                    self._write(a[7], 4, a[an_link])
                    a[an_link] = a[7]
                    a[7] = (a[7] + disp_link) & _68_MAX
                    continue
                if (op & 0xF1F8) in (0x8140, 0x8148, 0x8180, 0x8188):
                    dy = (op >> 9) & 7
                    dx = op & 7
                    adj = imm(2)
                    is_pack = bool(op & 0x0040)
                    to_memory = bool(op & 0x0008)
                    if not to_memory:
                        if is_pack:
                            temp = ((d[dx] & 0xFFFF) + adj) & 0xFFFF
                            packed = (((temp >> 8) & 0xF) << 4) | (temp & 0xF)
                            d[dy] = (d[dy] & 0xFFFFFF00) | packed
                        else:
                            packed_src = d[dx] & 0xFF
                            temp = ((((packed_src >> 4) & 0xF) << 8) |
                                    (packed_src & 0xF)) + adj
                            d[dy] = (d[dy] & 0xFFFF0000) | (temp & 0xFFFF)
                    elif is_pack:
                        a[dx] = (a[dx] - 2) & _68_MAX
                        temp = (self._read(a[dx], 2) + adj) & 0xFFFF
                        packed = (((temp >> 8) & 0xF) << 4) | (temp & 0xF)
                        dec = 2 if dy == 7 else 1
                        a[dy] = (a[dy] - dec) & _68_MAX
                        self._write(a[dy], 1, packed)
                    else:
                        a[dx] = (a[dx] - 1) & _68_MAX
                        packed_src = self._read(a[dx], 1)
                        temp = ((((packed_src >> 4) & 0xF) << 8) |
                                (packed_src & 0xF)) + adj
                        a[dy] = (a[dy] - 2) & _68_MAX
                        self._write(a[dy], 2, temp & 0xFFFF)
                    continue
                if (op & 0xFFF8) == 0x49C0:               # EXTB.L
                    dn_extb = op & 7
                    v = d[dn_extb] & 0xFF
                    d[dn_extb] = (v | 0xFFFFFF00) if v & 0x80 else v
                    d[dn_extb] &= _68_MAX
                    f[0] = (d[dn_extb] >> 31) & 1
                    f[1] = int(d[dn_extb] == 0)
                    f[2] = f[3] = 0
                    continue
                if (op & 0xFFC0) in (0x4C00, 0x4C40):     # MUL.L / DIV.L
                    is_div = bool(op & 0x0040)
                    ea_md, pc = self._ea(d, a, (op >> 3) & 7, op & 7, 2, pc)
                    ext_md = imm(2)
                    dl = (ext_md >> 12) & 7
                    dh = ext_md & 7
                    md_signed = bool(ext_md & 0x0800)
                    md_wide = bool(ext_md & 0x0400)
                    md_src = self._get(ea_md, 2, d, a)
                    if not is_div:
                        if md_signed:
                            prod = self._signed32(d[dl]) * self._signed32(md_src)
                        else:
                            prod = d[dl] * md_src
                        lo = prod & 0xFFFFFFFF
                        hi = (prod >> 32) & 0xFFFFFFFF
                        if md_wide:
                            d[dh] = hi
                            d[dl] = lo
                            f[0] = (hi >> 31) & 1
                            f[1] = int((hi | lo) == 0)
                            f[2] = f[3] = 0
                        else:
                            d[dl] = lo
                            f[0] = (lo >> 31) & 1
                            f[1] = int(lo == 0)
                            if md_signed:
                                sign_ext = 0xFFFFFFFF if lo & 0x80000000 else 0
                                f[2] = int(hi != sign_ext)
                            else:
                                f[2] = int(hi != 0)
                            f[3] = 0
                        continue
                    if md_src == 0:
                        # Divide by zero exception (vector 5)
                        old_sr = get_sr()  # push the SR from before the exception
                        set_sr(old_sr | 0x2000)
                        a[7] = (a[7] - 4) & _68_MAX
                        self._write(a[7], 4, pc)
                        a[7] = (a[7] - 2) & _68_MAX
                        self._write(a[7], 2, old_sr)
                        pc = self._read(5 * 4, 4) & _68_MAX
                        continue
                    if md_wide:
                        dividend = (d[dh] << 32) | d[dl]
                        if md_signed:
                            dividend = self._signed32(d[dh]) * (1 << 32) + d[dl]
                    else:
                        dividend = self._signed32(d[dl]) if md_signed else d[dl]
                    divisor = self._signed32(md_src) if md_signed else md_src
                    if md_signed:
                        quot = abs(dividend) // abs(divisor)
                        if (dividend < 0) != (divisor < 0):
                            quot = -quot
                    else:
                        quot = dividend // divisor
                    rem = dividend - quot * divisor
                    if quot < -0x80000000 or quot > 0x7FFFFFFF:
                        f[2] = 1
                        f[3] = 0
                        continue
                    if md_wide or dh != dl:
                        d[dh] = rem & 0xFFFFFFFF
                    d[dl] = quot & 0xFFFFFFFF
                    f[0] = (d[dl] >> 31) & 1
                    f[1] = int(d[dl] == 0)
                    f[2] = f[3] = 0
                    continue
                if (op & 0xF0FF) in (0x50FA, 0x50FB, 0x50FC):  # TRAPcc
                    kind = op & 0xFF
                    if kind == 0xFA:
                        imm(2)
                    elif kind == 0xFB:
                        imm(4)
                    cc = (op >> 8) & 0xF
                    if self._cond(cc, f[0], f[1], f[2], f[3]):
                        return d[0]
                    continue
                if (op & 0xFFC0) in (0x00C0, 0x02C0, 0x04C0):   # CHK2/CMP2
                    size = 2 if op & 0x0400 else (1 if op & 0x0200 else 0)
                    ea_chk, pc = self._ea(d, a, (op >> 3) & 7, op & 7, size, pc)
                    ext_chk = imm(2)
                    regcode = (ext_chk >> 12) & 0xF
                    is_chk = bool(ext_chk & 0x0800)
                    if ea_chk[0] != "m":
                        raise AsmError("68000 CHK2/CMP2 needs a memory EA")
                    n = {0: 1, 1: 2, 2: 4}[size]
                    lower = self._read(ea_chk[1], n)
                    upper = self._read((ea_chk[1] + n) & _68_MAX, n)
                    bits = {0: 8, 1: 16, 2: 32}[size]
                    mask = (1 << bits) - 1
                    def sx_bounds(v: int, mask: int = mask, bits: int = bits) -> int:
                        v &= mask
                        return v - (1 << bits) if v & (1 << (bits - 1)) else v
                    lower = sx_bounds(lower)
                    upper = sx_bounds(upper)
                    if regcode < 8:
                        value = sx_bounds(d[regcode])
                    else:
                        value = self._signed32(a[regcode - 8])
                    on_bound = value == lower or value == upper
                    if lower <= upper:
                        outside = not on_bound and (value < lower or value > upper)
                    else:
                        outside = not on_bound and (value > upper and value < lower)
                    f[0] = 0
                    f[1] = int(on_bound)
                    f[2] = 0
                    f[3] = int(outside)
                    if is_chk and outside:
                        return d[0]
                    continue
                if (op & 0xFFF0) == 0x4E40:               # TRAP
                    vec = 32 + (op & 0xF)
                    old_sr = get_sr()  # push the SR from before the exception
                    set_sr(old_sr | 0x2000)
                    a[7] = (a[7] - 4) & _68_MAX
                    self._write(a[7], 4, pc)
                    a[7] = (a[7] - 2) & _68_MAX
                    self._write(a[7], 2, old_sr)
                    pc = self._read(vec * 4, 4) & _68_MAX
                    continue
                if (op & 0xFFC0) == 0x4EC0:
                    c, pc = self._ea(d, a, (op >> 3) & 7, op & 7, 2, pc)
                    if c[0] != "m":
                        raise AsmError("68000 JMP needs a memory address")
                    pc = c[1] & _68_MAX
                    continue
                if (op & 0xFFC0) == 0x4E80:
                    c, pc = self._ea(d, a, (op >> 3) & 7, op & 7, 2, pc)
                    if c[0] != "m":
                        raise AsmError("68000 JSR needs a memory address")
                    a[7] = (a[7] - 4) & _68_MAX
                    self._write(a[7], 4, pc)
                    pc = c[1] & _68_MAX
                    continue
                if (op & 0xF100) == 0x7000:
                    dn = (op >> 9) & 7
                    v = op & 0xFF
                    if v & 0x80:
                        v -= 256
                    d[dn] = v & _68_MAX
                    f[0] = (d[dn] >> 31) & 1
                    f[1] = int(d[dn] == 0)
                    f[2] = f[3] = 0
                    continue
                if (op & 0xFFF8) in (0x4E60, 0x4E68):     # MOVE An,USP / USP,An
                    an = op & 7
                    if (op & 0xFFF8) == 0x4E60:
                        usp = a[an]
                    else:
                        a[an] = usp
                    continue
                if (op & 0xFFC0) in (0x40C0, 0x42C0, 0x44C0, 0x46C0):
                    kind = op & 0xFFC0
                    c, pc = self._ea(d, a, (op >> 3) & 7, op & 7, 1, pc)
                    if kind == 0x40C0:
                        self._set(c, 1, get_sr(), d, a)
                    elif kind == 0x42C0:
                        self._set(c, 1, get_ccr(), d, a)
                    elif kind == 0x44C0:
                        set_ccr(self._get(c, 1, d, a))
                    else:
                        set_sr(self._get(c, 1, d, a))
                    continue
                if op in (0x003C, 0x007C, 0x023C, 0x027C, 0x0A3C, 0x0A7C):
                    value = imm(2)
                    sr_field = "SR" if op & 0x0040 else "CCR"
                    current = get_sr() if sr_field == "SR" else get_ccr()
                    if (op & 0xFF00) == 0x0000:
                        current |= value
                    elif (op & 0xFF00) == 0x0200:
                        current &= value
                    else:
                        current ^= value
                    if sr_field == "SR":
                        set_sr(current)
                    else:
                        set_ccr(current)
                    continue
                if (op & 0xF138) == 0x0108:               # MOVEP
                    dn = (op >> 9) & 7
                    an = op & 7
                    disp = self._signed16(imm(2))
                    addr = (a[an] + disp) & _68_MAX
                    opc = (op >> 6) & 7
                    nbytes = 4 if opc in (5, 7) else 2
                    if opc in (4, 5):                     # memory to register
                        value = 0
                        for i in range(nbytes):
                            value = (value << 8) | self._read(addr + i * 2, 1)
                        if nbytes == 2:
                            d[dn] = (d[dn] & 0xFFFF0000) | value
                        else:
                            d[dn] = value
                    else:                                 # register to memory
                        for i in range(nbytes):
                            shift = 8 * (nbytes - 1 - i)
                            self._write(addr + i * 2, 1, (d[dn] >> shift) & 0xFF)
                    continue
                if (op & 0xF1C0) in (0x4100, 0x4180):     # CHK.L / CHK.W
                    chk_long = (op & 0xF1C0) == 0x4100
                    dn = (op >> 9) & 7
                    c, pc = self._ea(d, a, (op >> 3) & 7, op & 7,
                                     2 if chk_long else 1, pc)
                    if chk_long:
                        bound = self._signed32(self._get(c, 2, d, a))
                        value = self._signed32(d[dn])
                    else:
                        bound = self._signed16(self._get(c, 1, d, a))
                        value = self._signed16(d[dn] & 0xFFFF)
                    f[0] = int(value < 0)
                    f[1] = int(value == 0)
                    f[2] = f[3] = 0
                    if value < 0 or value > bound:
                        # CHK exception (vector 6)
                        old_sr = get_sr()  # push the SR from before the exception
                        set_sr(old_sr | 0x2000)
                        a[7] = (a[7] - 4) & _68_MAX
                        self._write(a[7], 4, pc)
                        a[7] = (a[7] - 2) & _68_MAX
                        self._write(a[7], 2, old_sr)
                        pc = self._read(6 * 4, 4) & _68_MAX
                    continue
                if (op & 0xFFF8) == 0x4848:               # BKPT
                    return d[0]
                if op == 0x4E74:                          # RTD
                    disp = self._signed16(imm(2))
                    if a[7] == 0x10000:
                        return d[0]
                    pc = self._read(a[7], 4)
                    a[7] = (a[7] + 4 + disp) & _68_MAX
                    continue
                if (op & 0xFFC0) in _BF68.values():
                    kind = op & 0xFFC0
                    bf_ea, pc = self._ea(d, a, (op >> 3) & 7, op & 7, 2, pc)
                    ext = imm(2)
                    dn_bf = (ext >> 12) & 7
                    offcode = (ext >> 6) & 0x3F
                    widcode = ext & 0x3F
                    off = (d[offcode & 7] & 0x1F) if offcode & 0x20 else offcode
                    width = (d[widcode & 7] & 0x1F) if widcode & 0x20 else widcode
                    if width == 0:
                        width = 32
                    if off + width > 32:
                        width = 32 - off
                    shift = 32 - off - width
                    mask = ((1 << width) - 1) << shift
                    value = self._get(bf_ea, 2, d, a)
                    field = (value & mask) >> shift
                    bf_sign = bool(field & (1 << (width - 1)))
                    f[0] = int(bf_sign)
                    f[1] = int(field == 0)
                    f[2] = f[3] = 0
                    if kind == 0xE9C0:                    # BFEXTU
                        if dn_bf:
                            d[dn_bf] = field
                    elif kind == 0xEBC0:                  # BFEXTS
                        if dn_bf:
                            bf_signed = field - (1 << width) if bf_sign else field
                            d[dn_bf] = bf_signed & _68_MAX
                    elif kind == 0xEDC0:                  # BFFFO
                        if dn_bf:
                            d[dn_bf] = width if field == 0 else \
                                width - field.bit_length()
                    elif kind == 0xEFC0:                  # BFINS
                        ins = d[dn_bf] & ((1 << width) - 1)
                        new = (value & ~mask) | (ins << shift)
                        self._set(bf_ea, 2, new, d, a)
                        f[0] = int(bool(ins & (1 << (width - 1))))
                        f[1] = int(ins == 0)
                    elif kind == 0xEAC0:                  # BFCHG
                        self._set(bf_ea, 2, value ^ mask, d, a)
                    elif kind == 0xECC0:                  # BFCLR
                        self._set(bf_ea, 2, value & ~mask, d, a)
                    elif kind == 0xEEC0:                  # BFSET
                        self._set(bf_ea, 2, value | mask, d, a)
                    continue
                if (op & 0xFF00) in (0x0000, 0x0200, 0x0400, 0x0600,
                                     0x0A00, 0x0C00):
                    opn = op & 0xFF00
                    size = (op >> 6) & 3
                    if size == 3:
                        raise AsmError("bad 68000 immediate size")
                    # The immediate comes before the EA's extension words.
                    width = 4 if size == 2 else 2
                    mask = (1 << self._bits(size)) - 1
                    ival = self._read(pc, width) & mask
                    pc = (pc + width) & _68_MAX
                    c, pc = self._ea(d, a, (op >> 3) & 7, op & 7, size, pc)
                    bv = self._get(c, size, d, a)
                    if opn == 0x0C00:
                        r = (bv - ival) & mask
                        carry = int(bv < ival)
                        over = int(((bv ^ ival) & (bv ^ r) &
                                    (1 << (self._bits(size) - 1))) != 0)
                        self._flags(f, r, size, carry, over)
                        continue
                    if opn == 0x0000:
                        r = (bv | ival) & mask
                    elif opn == 0x0200:
                        r = (bv & ival) & mask
                    elif opn == 0x0A00:
                        r = (bv ^ ival) & mask
                    elif opn == 0x0400:
                        r = (bv - ival) & mask
                        carry = int(bv < ival)
                        over = int(((bv ^ ival) & (bv ^ r) &
                                    (1 << (self._bits(size) - 1))) != 0)
                        self._set(c, size, r, d, a)
                        self._flags(f, r, size, carry, over)
                        xf = carry
                        continue
                    else:
                        r = (bv + ival) & mask
                        carry = int(bv + ival > mask)
                        over = int((~(bv ^ ival) & (bv ^ r) &
                                    (1 << (self._bits(size) - 1))) != 0)
                        self._set(c, size, r, d, a)
                        self._flags(f, r, size, carry, over)
                        xf = carry
                        continue
                    self._set(c, size, r, d, a)
                    self._flags(f, r, size, 0, 0)
                    continue
                if (op & 0xF1C0) in (0xD0C0, 0xD1C0, 0x90C0, 0x91C0,
                                     0xB0C0, 0xB1C0):
                    opn = op & 0xF1C0
                    an = (op >> 9) & 7
                    size = 2 if op & 0x100 else 1
                    c, pc = self._ea(d, a, (op >> 3) & 7, op & 7, size, pc)
                    v = self._get(c, size, d, a)
                    if size == 1:
                        v = self._signed16(v)
                    if opn in (0xB0C0, 0xB1C0):
                        # CMPA: affects CCR, does not store
                        r = (a[an] - v) & _68_MAX
                        carry = int(a[an] < (v & _68_MAX))
                        over = int(((a[an] ^ v) & (a[an] ^ r) & 0x80000000) != 0)
                        self._flags(f, r, 2, carry, over)
                    else:
                        # ADDA/SUBA: store result, do NOT affect CCR (68000 rule)
                        r = (a[an] + v) & _68_MAX if opn in (0xD0C0, 0xD1C0) \
                            else (a[an] - v) & _68_MAX
                        a[an] = r
                    continue
                if (op & 0xFF00) in (0x4000, 0x4400, 0x4600):
                    opn = op & 0xFF00
                    size = (op >> 6) & 3
                    if size == 3:
                        raise AsmError("bad 68000 unary size")
                    c, pc = self._ea(d, a, (op >> 3) & 7, op & 7, size, pc)
                    bits = self._bits(size)
                    mask = (1 << bits) - 1
                    v = self._get(c, size, d, a)
                    if opn == 0x4600:
                        r = (~v) & mask
                        self._set(c, size, r, d, a)
                        self._flags(f, r, size, 0, 0)
                        continue
                    if opn == 0x4400:
                        r = (-v) & mask
                        carry = int(v != 0)
                    else:
                        r = (-v - xf) & mask
                        carry = int(v != 0 or xf)
                    # V: operand and result both negative (68000 PRM NEG/NEGX)
                    over = int(bool(v & r & (1 << (bits - 1))))
                    self._set(c, size, r, d, a)
                    z_before = f[1]
                    self._flags(f, r, size, carry, over)
                    if opn == 0x4000 and r == 0:
                        f[1] = z_before   # NEGX: Z unchanged on a zero result
                    xf = carry
                    continue
                if (op & 0xFFC0) == 0x4840:
                    ea_mode = (op >> 3) & 7
                    ea_reg = op & 7
                    if ea_mode == 0:
                        v = d[ea_reg]
                        d[ea_reg] = ((v & 0xFFFF) << 16) | ((v >> 16) & 0xFFFF)
                        self._flags(f, d[ea_reg], 2, 0, 0)
                    else:
                        c, pc = self._ea(d, a, ea_mode, ea_reg, 2, pc)
                        a[7] = (a[7] - 4) & _68_MAX
                        self._write(a[7], 4, c[1])
                    continue
                if (op & 0xFFF8) in (0x4880, 0x48C0):
                    dn = op & 7
                    if (op & 0xFFF8) == 0x4880:
                        # EXT.W: byte to word; the high word is kept (68000 PRM).
                        v = d[dn] & 0xFF
                        r = (d[dn] & 0xFFFF0000) | v | (0xFF00 if v & 0x80 else 0)
                    else:
                        v = d[dn] & 0xFFFF
                        r = v | (0xFFFF0000 if v & 0x8000 else 0)
                    d[dn] = r & _68_MAX
                    self._flags(f, d[dn], 2 if (op & 0xFFF8) == 0x48C0 else 1, 0, 0)
                    continue
                if (op & 0xF1F8) in (0xC140, 0xC148, 0xC188):
                    opn = op & 0xF1F8
                    rx = (op >> 9) & 7
                    ry = op & 7
                    if opn == 0xC140:
                        d[rx], d[ry] = d[ry], d[rx]
                    elif opn == 0xC148:
                        a[rx], a[ry] = a[ry], a[rx]
                    else:
                        d[rx], a[ry] = a[ry], d[rx]
                    continue
                if (op & 0xF1C0) in (0x80C0, 0x81C0, 0xC0C0, 0xC1C0):
                    opn = op & 0xF1C0
                    dn = (op >> 9) & 7
                    c, pc = self._ea(d, a, (op >> 3) & 7, op & 7, 1, pc)
                    v = self._get(c, 1, d, a)
                    if opn in (0x80C0, 0x81C0):
                        dividend = d[dn]
                        if opn == 0x81C0:
                            divisor = self._signed16(v)
                            if divisor == 0:
                                old_sr = get_sr()  # push the SR from before the exception
                                set_sr(old_sr | 0x2000)
                                a[7] = (a[7] - 4) & _68_MAX
                                self._write(a[7], 4, pc)
                                a[7] = (a[7] - 2) & _68_MAX
                                self._write(a[7], 2, old_sr)
                                pc = self._read(5 * 4, 4) & _68_MAX
                                continue
                            quot = int(dividend / divisor)
                            rem = dividend - quot * divisor
                        else:
                            divisor = v
                            if divisor == 0:
                                old_sr = get_sr()  # push the SR from before the exception
                                set_sr(old_sr | 0x2000)
                                a[7] = (a[7] - 4) & _68_MAX
                                self._write(a[7], 4, pc)
                                a[7] = (a[7] - 2) & _68_MAX
                                self._write(a[7], 2, old_sr)
                                pc = self._read(5 * 4, 4) & _68_MAX
                                continue
                            quot = dividend // divisor
                            rem = dividend % divisor
                        if not -32768 <= quot <= 32767:
                            f[2] = 1
                            f[3] = 0
                            continue
                        d[dn] = ((rem & 0xFFFF) << 16) | (quot & 0xFFFF)
                        self._flags(f, quot & 0xFFFF, 1, 0, 0)
                    else:
                        if opn == 0xC1C0:
                            p = self._signed16(d[dn] & 0xFFFF) * \
                                self._signed16(v)
                        else:
                            p = (d[dn] & 0xFFFF) * v
                        d[dn] = p & _68_MAX
                        self._flags(f, d[dn], 2, 0, 0)
                    continue
                if (op & 0xFFF8) in (0x4E50, 0x4E58):
                    an = op & 7
                    if (op & 0xFFF8) == 0x4E50:
                        disp = self._signed16(self._read(pc, 2))
                        pc = (pc + 2) & _68_MAX
                        a[7] = (a[7] - 4) & _68_MAX
                        self._write(a[7], 4, a[an])
                        a[an] = a[7]
                        a[7] = (a[7] + disp) & _68_MAX
                    else:
                        a[7] = a[an]
                        a[an] = self._read(a[7], 4)
                        a[7] = (a[7] + 4) & _68_MAX
                    continue
                if (op & 0xF000) == 0xE000:
                    if (op & 0x00C0) == 0x00C0:
                        shift_ea, pc = self._ea(d, a, (op >> 3) & 7, op & 7, 1, pc)
                        v = self._get(shift_ea, 1, d, a)
                        # Memory form: bits 10-9 type, bit 8 direction (68000 PRM).
                        typ = (op >> 9) & 3
                        direction = (op >> 8) & 1
                        count = 1
                        width = 1
                    else:
                        dn = op & 7
                        size = (op >> 6) & 3
                        if size == 3:
                            raise AsmError("bad 68000 shift size")
                        count_field = (op >> 9) & 7
                        ir = (op >> 5) & 1
                        direction = (op >> 8) & 1
                        typ = (op >> 3) & 3
                        count = (d[count_field] & 63) if ir else \
                            (count_field if count_field else 8)
                        v = d[dn]
                        width = size
                        shift_ea = None
                    if count:
                        bits = self._bits(width)
                        mask = (1 << bits) - 1
                        value = v & mask
                        carry = 0
                        over = 0
                        for _ in range(count):
                            if typ == 0:                       # arithmetic
                                if direction:
                                    carry = (value >> (bits - 1)) & 1
                                    new = (value << 1) & mask
                                    if ((new ^ value) & (1 << (bits - 1))):
                                        over = 1
                                else:
                                    carry = value & 1
                                    new = (value >> 1) | (value & (1 << (bits - 1)))
                            elif typ == 1:                     # logical
                                if direction:
                                    carry = (value >> (bits - 1)) & 1
                                    new = (value << 1) & mask
                                else:
                                    carry = value & 1
                                    new = value >> 1
                            elif typ == 2:                     # rotate through X
                                if direction:
                                    carry = (value >> (bits - 1)) & 1
                                    new = ((value << 1) | xf) & mask
                                else:
                                    carry = value & 1
                                    new = (value >> 1) | (xf << (bits - 1))
                                xf = carry
                            else:                              # rotate
                                if direction:
                                    carry = (value >> (bits - 1)) & 1
                                    new = ((value << 1) | carry) & mask
                                else:
                                    carry = value & 1
                                    new = (value >> 1) | (carry << (bits - 1))
                            value = new
                        if typ in (0, 1):
                            xf = carry  # shifts set X; rotates leave it (ROXL/ROXR set it above)
                        self._flags(f, value, width, carry, over)
                        if shift_ea is None:
                            d[dn] = (d[dn] & ~mask) | value
                        else:
                            self._set(shift_ea, width, value, d, a)
                    else:
                        # Count 0: N and Z from the operand, V cleared, C cleared
                        # (ROXL/ROXR: C = X), X unchanged (68000 PRM).
                        bits = self._bits(width)
                        self._flags(f, v & ((1 << bits) - 1), width, xf if typ == 2 else 0, 0)
                    continue
                if (op & 0xF1C0) in (0x0100, 0x0140, 0x0180, 0x01C0):
                    opn = op & 0xF1C0
                    dn = (op >> 9) & 7
                    c, pc = self._ea(d, a, (op >> 3) & 7, op & 7, 0, pc)
                    # Data register: long operand, bit number mod 32.
                    # Memory: byte operand, bit number mod 8.
                    bsz = 2 if c[0] in ("d", "a") else 0
                    bit = d[dn] & (31 if bsz else 7)
                    value = self._get(c, bsz, d, a)
                    test = (value >> bit) & 1
                    f[1] = int(test == 0)
                    if opn != 0x0100:
                        if opn == 0x0140:
                            value ^= 1 << bit
                        elif opn == 0x0180:
                            value &= ~(1 << bit)
                        else:
                            value |= 1 << bit
                        self._set(c, bsz, value, d, a)
                    continue
                if (op & 0xFFC0) in (0x0800, 0x0840, 0x0880, 0x08C0):
                    opn = op & 0xFFC0
                    bit = self._read(pc, 2) & 0xFFFF
                    pc = (pc + 2) & _68_MAX
                    c, pc = self._ea(d, a, (op >> 3) & 7, op & 7, 0, pc)
                    bsz = 2 if c[0] in ("d", "a") else 0  # Dn: long, memory: byte
                    bit &= 31 if bsz else 7
                    value = self._get(c, bsz, d, a)
                    test = (value >> bit) & 1
                    f[1] = int(test == 0)
                    if opn != 0x0800:
                        if opn == 0x0840:
                            value ^= 1 << bit
                        elif opn == 0x0880:
                            value &= ~(1 << bit)
                        else:
                            value |= 1 << bit
                        self._set(c, bsz, value, d, a)
                    continue
                if (op & 0xF0C0) == 0x50C0 and (op & 0xF0F8) != 0x50C8:
                    cc = (op >> 8) & 0xF
                    c, pc = self._ea(d, a, (op >> 3) & 7, op & 7, 0, pc)
                    value = 0xFF if self._cond(cc, f[0], f[1], f[2], f[3]) else 0
                    self._set(c, 0, value, d, a)
                    continue
                if (op & 0xFFC0) == 0x4AC0:
                    c, pc = self._ea(d, a, (op >> 3) & 7, op & 7, 0, pc)
                    value = self._get(c, 0, d, a)
                    f[0] = (value >> 7) & 1
                    f[1] = int(value == 0)
                    f[2] = f[3] = 0
                    self._set(c, 0, value | 0x80, d, a)
                    continue
                if op == 0x4E76:                          # TRAPV
                    if f[2]:
                        old_sr = get_sr()  # push the SR from before the exception
                        set_sr(old_sr | 0x2000)
                        a[7] = (a[7] - 4) & _68_MAX
                        self._write(a[7], 4, pc)
                        a[7] = (a[7] - 2) & _68_MAX
                        self._write(a[7], 2, old_sr)
                        pc = self._read(7 * 4, 4) & _68_MAX
                    continue
                if op == 0x4E70:                          # RESET
                    continue
                if op == 0x4E73:                          # RTE
                    # Pop SR and PC from the supervisor stack, then switch.
                    sr = self._read(a[7], 2)
                    pc = self._read((a[7] + 2) & _68_MAX, 4) & _68_MAX
                    a[7] = (a[7] + 6) & _68_MAX
                    set_sr(sr)
                    continue
                if op == 0x4AFC:                          # ILLEGAL
                    old_sr = get_sr()  # push the SR from before the exception
                    set_sr(old_sr | 0x2000)
                    a[7] = (a[7] - 4) & _68_MAX
                    self._write(a[7], 4, pc)
                    a[7] = (a[7] - 2) & _68_MAX
                    self._write(a[7], 2, old_sr)
                    pc = self._read(4 * 4, 4) & _68_MAX
                    continue
                if op == 0x4E72:                          # STOP
                    set_sr(imm(2))
                    if irq_source is None:
                        return d[0]  # test harness: STOP ends the run
                    stopped = True
                    continue
                if (op & 0xF1F0) in (0xC100, 0x8100) and not (op & 0x08):
                    opn = op & 0xF1F0
                    dx = (op >> 9) & 7
                    dy = op & 7
                    add = opn == 0xC100
                    vx, vy = d[dx], d[dy]
                    if add:
                        lo = (vx & 0xF) + (vy & 0xF) + xf
                        hi = (vx >> 4) + (vy >> 4)
                    else:
                        lo = (vx & 0xF) - (vy & 0xF) - xf
                        hi = (vx >> 4) - (vy >> 4)
                        if lo < 0:
                            lo -= 6
                            hi -= 1
                        if hi < 0:
                            hi -= 6
                    if add:
                        if lo > 9:
                            lo += 6
                            hi += 1
                        if hi > 9:
                            hi += 6
                        carry = int(hi > 15)
                    else:
                        carry = int(lo < 0 or hi < 0)
                    d[dx] = ((hi & 0xF) << 4) | (lo & 0xF)
                    f[1] = int(d[dx] == 0)
                    f[0] = (d[dx] >> 7) & 1
                    f[2] = int(carry and (d[dx] & 0x80) == 0)
                    f[3] = carry
                    xf = carry
                    continue
                if (op & 0xF1F0) in (0xC108, 0x8108):
                    opn = op & 0xF1F0
                    ax = (op >> 9) & 7
                    ay = op & 7
                    a[ay] = (a[ay] - 1) & _68_MAX
                    a[ax] = (a[ax] - 1) & _68_MAX
                    vx = self._read(a[ax], 1)
                    vy = self._read(a[ay], 1)
                    add = opn == 0xC108
                    if add:
                        lo = (vx & 0xF) + (vy & 0xF) + xf
                        hi = (vx >> 4) + (vy >> 4)
                        if lo > 9:
                            lo += 6
                            hi += 1
                        if hi > 9:
                            hi += 6
                        carry = int(hi > 15)
                    else:
                        lo = (vx & 0xF) - (vy & 0xF) - xf
                        hi = (vx >> 4) - (vy >> 4)
                        if lo < 0:
                            lo -= 6
                            hi -= 1
                        if hi < 0:
                            hi -= 6
                        carry = int(lo < 0 or hi < 0)
                    result = ((hi & 0xF) << 4) | (lo & 0xF)
                    self._write(a[ax], 1, result)
                    f[1] = int(result == 0)
                    f[0] = (result >> 7) & 1
                    f[2] = int(carry and (result & 0x80) == 0)
                    f[3] = carry
                    xf = carry
                    continue
                if (op & 0xFFC0) == 0x4800:               # NBCD
                    c, pc = self._ea(d, a, (op >> 3) & 7, op & 7, 0, pc)
                    v = self._get(c, 0, d, a)
                    lo = 0 - (v & 0xF) - xf
                    hi = 0 - ((v >> 4) & 0xF)
                    if lo < 0:
                        lo += 10
                        hi -= 1
                    carry = 0
                    if hi < 0:
                        hi += 10
                        carry = 1
                    result = ((hi & 0xF) << 4) | (lo & 0xF)
                    self._set(c, 0, result, d, a)
                    f[1] = int(result == 0) and f[1]
                    f[0] = (result >> 7) & 1
                    f[3] = carry
                    xf = carry
                    continue
                if (op & 0xF138) == 0xB108:               # CMPM
                    size = (op >> 6) & 3
                    if size == 3:
                        raise AsmError("bad 68000 CMPM size")
                    ax = (op >> 9) & 7
                    ay = op & 7
                    n = {0: 1, 1: 2, 2: 4}[size]
                    vx = self._read(a[ax], n)
                    vy = self._read(a[ay], n)
                    a[ax] = (a[ax] + n) & _68_MAX
                    a[ay] = (a[ay] + n) & _68_MAX
                    mask = (1 << self._bits(size)) - 1
                    r = (vx - vy) & mask
                    self._flags(f, r, size, int(vx < vy), 0)
                    continue
                if (op & 0xFFF8) == 0xF620:               # MOVE16 (Ax)+,(Ay)+
                    ax = op & 7
                    ay = (imm(2) >> 12) & 7
                    src_addr = a[ax]
                    dst_addr = a[ay]
                    for i in range(16):
                        self._write((dst_addr + i) & _68_MAX, 1,
                                    self._read((src_addr + i) & _68_MAX, 1))
                    a[ax] = (a[ax] + 16) & _68_MAX
                    a[ay] = (a[ay] + 16) & _68_MAX
                    continue
                if (op & 0xFFF8) in (0xF600, 0xF608, 0xF610, 0xF618):
                    kind = op & 0xFFF8
                    ax = op & 7
                    addr = imm(4)
                    if kind in (0xF600, 0xF610):
                        src_addr = a[ax]
                        for i in range(16):
                            self._write((addr + i) & _68_MAX, 1,
                                        self._read((src_addr + i) & _68_MAX, 1))
                        if kind == 0xF600:
                            a[ax] = (a[ax] + 16) & _68_MAX
                    else:
                        dst_addr = a[ax]
                        for i in range(16):
                            self._write((dst_addr + i) & _68_MAX, 1,
                                        self._read((addr + i) & _68_MAX, 1))
                        if kind == 0xF608:
                            a[ax] = (a[ax] + 16) & _68_MAX
                    continue
                if (op & 0xFB80) == 0x4880:               # MOVEM
                    direction = bool(op & 0x0400)
                    size = 2 if op & 0x40 else 1
                    n = {1: 2, 2: 4}[size]
                    mask = self._read(pc, 2)
                    pc = (pc + 2) & _68_MAX
                    ea_mode = (op >> 3) & 7
                    ea_reg = op & 7
                    total = bin(mask).count("1") * n
                    if not direction:
                        if ea_mode == 4:
                            a[ea_reg] = (a[ea_reg] - total) & _68_MAX
                            addr = a[ea_reg]
                            for reg in range(16):
                                if mask & (1 << (15 - reg)):
                                    val = d[reg] if reg < 8 else a[reg - 8]
                                    self._write(addr, n, val)
                                    addr = (addr + n) & _68_MAX
                        else:
                            c, pc = self._ea(d, a, ea_mode, ea_reg, size, pc)
                            addr = c[1]
                            for reg in range(16):
                                if mask & (1 << reg):
                                    val = d[reg] if reg < 8 else a[reg - 8]
                                    self._write(addr, n, val)
                                    addr = (addr + n) & _68_MAX
                    else:
                        if ea_mode == 3:
                            addr = a[ea_reg]
                            a[ea_reg] = (a[ea_reg] + total) & _68_MAX
                        else:
                            c, pc = self._ea(d, a, ea_mode, ea_reg, size, pc)
                            addr = c[1]
                        for bit in range(16):
                            if mask & (1 << bit):
                                val = self._read(addr, n)
                                addr = (addr + n) & _68_MAX
                                if n == 2:
                                    # word transfers sign-extend into the
                                    # whole register (68000 PRM MOVEM)
                                    val = (val - 0x10000 if val & 0x8000 else val) & 0xFFFFFFFF
                                if bit < 8:
                                    d[bit] = val
                                else:
                                    a[bit - 8] = val
                    continue
                if (op & 0xF130) in (0xD100, 0x9100):     # ADDX / SUBX
                    size = (op >> 6) & 3
                    if size == 3:
                        raise AsmError("bad 68000 ADDX/SUBX size")
                    addx = (op & 0xF000) == 0xD000
                    rx = (op >> 9) & 7
                    ry = op & 7
                    bits = {0: 8, 1: 16, 2: 32}[size]
                    mask = (1 << bits) - 1
                    sign = 1 << (bits - 1)
                    if op & 0x0008:
                        dec = 2 if (ry == 7 and size == 0) else (1, 2, 4)[size]
                        a[ry] = (a[ry] - dec) & _68_MAX
                        addx_src = self._read(a[ry], (1, 2, 4)[size]) & mask
                        a[rx] = (a[rx] - dec) & _68_MAX
                        addx_dst = self._read(a[rx], (1, 2, 4)[size]) & mask
                        if addx:
                            total = addx_dst + addx_src + xf
                            carry = int(total > mask)
                            result = total & mask
                            over = int(((addx_dst ^ result) & (addx_src ^ result) & sign) != 0)
                        else:
                            total = addx_dst - addx_src - xf
                            carry = int(total < 0)
                            result = total & mask
                            over = int(((addx_dst ^ addx_src) & (addx_dst ^ result) & sign) != 0)
                        self._write(a[rx], (1, 2, 4)[size], result)
                    else:
                        addx_src = d[ry] & mask
                        addx_dst = d[rx] & mask
                        if addx:
                            total = addx_dst + addx_src + xf
                            carry = int(total > mask)
                            result = total & mask
                            over = int(((addx_dst ^ result) & (addx_src ^ result) & sign) != 0)
                        else:
                            total = addx_dst - addx_src - xf
                            carry = int(total < 0)
                            result = total & mask
                            over = int(((addx_dst ^ addx_src) & (addx_dst ^ result) & sign) != 0)
                        d[rx] = (d[rx] & ~mask) | result
                    f[0] = (result >> (bits - 1)) & 1
                    f[1] = f[1] & int(result == 0)
                    f[2] = over
                    f[3] = carry
                    xf = carry
                    continue
                top = op >> 12
                if top in (1, 2, 3):
                    size = {1: 0, 2: 2, 3: 1}[top]
                    dn = (op >> 9) & 7
                    dmode = (op >> 6) & 7
                    smode = (op >> 3) & 7
                    src, pc = self._ea(d, a, smode, op & 7, size, pc)
                    dst, pc = self._ea(d, a, dmode, dn, size, pc)
                    v = self._get(src, size, d, a)
                    if size == 1 and v & 0x8000:
                        if dst[0] in ("d", "a"):
                            v = (v | 0xFFFF0000) & _68_MAX
                    self._set(dst, size, v, d, a)
                    if dst[0] != "a":  # MOVEA leaves the flags (68000 PRM)
                        self._flags(f, v, size, 0, 0)
                    continue
                # ABCD
                if (op & 0xF1F0) == 0xC100:
                    ry = (op >> 9) & 7
                    rx = op & 7
                    if op & 8:
                        a[rx] = (a[rx] - 1) & _68_MAX
                        a[ry] = (a[ry] - 1) & _68_MAX
                        sv = self._read(a[rx], 1); dv = self._read(a[ry], 1)
                    else:
                        sv = d[rx] & 0xFF; dv = d[ry] & 0xFF
                    lo = (dv & 0xF) + (sv & 0xF) + xf
                    hi = (dv >> 4) + (sv >> 4)
                    if lo > 9:
                        lo += 6; hi += 1
                    carry = 0
                    if hi > 9:
                        hi += 6; carry = 1
                    result = ((hi & 0xF) << 4) | (lo & 0xF)
                    if op & 8:
                        self._write(a[ry], 1, result)
                    else:
                        d[ry] = (d[ry] & 0xFFFFFF00) | result
                    f[1] = int(result == 0) and f[1]
                    f[3] = carry; xf = carry
                    f[0] = (result >> 7) & 1
                    continue
                # SBCD
                if (op & 0xF1F0) == 0x8100:
                    ry = (op >> 9) & 7
                    rx = op & 7
                    if op & 8:
                        a[rx] = (a[rx] - 1) & _68_MAX
                        a[ry] = (a[ry] - 1) & _68_MAX
                        sv = self._read(a[rx], 1); dv = self._read(a[ry], 1)
                    else:
                        sv = d[rx] & 0xFF; dv = d[ry] & 0xFF
                    lo = (dv & 0xF) - (sv & 0xF) - xf
                    hi = (dv >> 4) - (sv >> 4)
                    if lo < 0:
                        lo += 10; hi -= 1
                    carry = 0
                    if hi < 0:
                        hi += 10; carry = 1
                    result = ((hi & 0xF) << 4) | (lo & 0xF)
                    if op & 8:
                        self._write(a[ry], 1, result)
                    else:
                        d[ry] = (d[ry] & 0xFFFFFF00) | result
                    f[1] = int(result == 0) and f[1]
                    f[3] = carry; xf = carry
                    f[0] = (result >> 7) & 1
                    continue
                if (op & 0xF000) in (0x8000, 0x9000, 0xB000, 0xC000, 0xD000):
                    size = (op >> 6) & 3
                    if size == 3:
                        raise AsmError("bad 68000 size")
                    ea = op & 0x3F
                    direction = (op >> 8) & 1
                    dn = (op >> 9) & 7
                    if direction:
                        src = ("d", dn)
                        dst, pc = self._ea(d, a, (ea >> 3) & 7, ea & 7, size, pc)
                    else:
                        src, pc = self._ea(d, a, (ea >> 3) & 7, ea & 7, size, pc)
                        dst = ("d", dn)
                    av = self._get(src, size, d, a)
                    bv = self._get(dst, size, d, a)
                    bits = self._bits(size)
                    mask = (1 << bits) - 1
                    sign = 1 << (bits - 1)
                    opn = op & 0xF000
                    if opn == 0xB000 and direction:
                        r = (bv ^ av) & mask
                        self._set(dst, size, r, d, a)
                        self._flags(f, r, size, 0, 0)
                        continue
                    if opn == 0xB000:
                        r = (bv - av) & mask
                        carry = int(bv < av)
                        over = int(((bv ^ av) & (bv ^ r) & sign) != 0)
                        self._flags(f, r, size, carry, over)
                        continue
                    if opn in (0x8000, 0xC000):
                        r = (bv & av) if opn == 0xC000 else (bv | av)
                        self._set(dst, size, r, d, a)
                        self._flags(f, r, size, 0, 0)
                        continue
                    if opn == 0xD000:
                        r = (bv + av) & mask
                        carry = int(bv + av > mask)
                        over = int((~(bv ^ av) & (bv ^ r) & sign) != 0)
                    else:
                        r = (bv - av) & mask
                        carry = int(bv < av)
                        over = int(((bv ^ av) & (bv ^ r) & sign) != 0)
                    self._set(dst, size, r, d, a)
                    self._flags(f, r, size, carry, over)
                    xf = carry  # ADD and SUB set X as C (68000 PRM)
                    continue
                if (op & 0xFF00) in (0x4200, 0x4A00):
                    baseop = op & 0xFF00
                    size = (op >> 6) & 3
                    if size == 3:
                        raise AsmError("bad 68000 size")
                    c, pc = self._ea(d, a, (op >> 3) & 7, op & 7, size, pc)
                    bits = self._bits(size)
                    mask = (1 << bits) - 1
                    if baseop == 0x4200:
                        self._set(c, size, 0, d, a)
                        f[0] = f[2] = f[3] = 0
                        f[1] = 1  # CLR sets Z (68000 PRM)
                    elif baseop == 0x4A00:
                        v = self._get(c, size, d, a)
                        f[0] = (v >> (bits - 1)) & 1
                        f[1] = int((v & mask) == 0)
                        f[2] = f[3] = 0
                    continue
                if (op & 0xF1C0) == 0x41C0:
                    an = (op >> 9) & 7
                    c, pc = self._ea(d, a, (op >> 3) & 7, op & 7, 2, pc)
                    if c[0] != "m":
                        raise AsmError("68000 LEA needs a memory address")
                    a[an] = c[1] & _68_MAX
                    continue
                if (op & 0xF000) == 0x6000:
                    cc = (op >> 8) & 0xF
                    disp = op & 0xFF
                    base = pc  # pc is already opcode+2 (extension word / next insn for .B)
                    if disp == 0:
                        disp = self._signed16(imm(2))  # pc advanced to opcode+4
                        base = (pc - 2) & _68_MAX      # displacement relative to extension word
                    elif disp == 0xFF:
                        disp = imm(4)
                        if disp & 0x80000000:
                            disp -= 0x100000000
                        base = (pc - 4) & _68_MAX      # displacement relative to extension word
                    elif disp & 0x80:
                        disp -= 256
                    if cc == 1:
                        a[7] = (a[7] - 4) & _68_MAX
                        self._write(a[7], 4, pc)
                        pc = (base + disp) & _68_MAX
                        continue
                    if self._cond(cc, f[0], f[1], f[2], f[3]):
                        pc = (base + disp) & _68_MAX
                    continue
                if (op & 0xF0F8) == 0x50C8:
                    cc = (op >> 8) & 0xF
                    dn = op & 7
                    disp = self._signed16(imm(2))
                    base = (pc - 2) & _68_MAX  # displacement relative to extension word
                    if not self._cond(cc, f[0], f[1], f[2], f[3]):
                        # Only the low word counts; the high word is kept (68000 PRM).
                        cnt = (d[dn] - 1) & 0xFFFF
                        d[dn] = (d[dn] & 0xFFFF0000) | cnt
                        if cnt != 0xFFFF:
                            pc = (base + disp) & _68_MAX
                    continue
                if (op & 0xF000) == 0x5000:
                    size = (op >> 6) & 3
                    if size == 3:
                        raise AsmError("bad 68000 size")
                    data = (op >> 9) & 7
                    if data == 0:
                        data = 8
                    direction = (op >> 8) & 1
                    mode = (op >> 3) & 7
                    reg = op & 7
                    # 68000: ADDQ/SUBQ to address register uses full 32-bit result
                    # and does NOT affect condition codes.
                    if mode == 1:
                        v = a[reg]
                        if direction:
                            r = (v - data) & _68_MAX
                        else:
                            r = (v + data) & _68_MAX
                        a[reg] = r
                        continue
                    c, pc = self._ea(d, a, mode, reg, size, pc)
                    v = self._get(c, size, d, a)
                    bits = self._bits(size)
                    mask = (1 << bits) - 1
                    sign = 1 << (bits - 1)
                    if direction:
                        r = (v - data) & mask
                        carry = int(v < data)
                        over = int(((v ^ data) & (v ^ r) & sign) != 0)
                    else:
                        r = (v + data) & mask
                        carry = int(v + data > mask)
                        over = int((~(v ^ data) & (v ^ r) & sign) != 0)
                    self._set(c, size, r, d, a)
                    self._flags(f, r, size, carry, over)
                    xf = carry  # ADDQ/SUBQ set X as C (68000 PRM)
                    continue
                # 68000 A-line / F-line traps (vectors 10 / 11) for unimplemented
                # opcodes. Real 68000 takes exception; Lisa/Mac ROMs use A-line.
                if (op & 0xF000) == 0xA000:
                    vector = 10
                elif (op & 0xF000) == 0xF000:
                    vector = 11
                else:
                    raise AsmError("unsupported 68000 opcode %04X" % op)
                saved_sr = get_sr()
                set_sr(saved_sr | 0x2000)
                a[7] = (a[7] - 4) & _68_MAX
                self._write(a[7], 4, pc)
                a[7] = (a[7] - 2) & _68_MAX
                self._write(a[7], 2, saved_sr)
                pc = self._read(vector * 4, 4) & _68_MAX
                continue
            except LisaBusError:
                # Simplified 68000 bus-error exception (vector 2).
                # TODO(M1): full bus-error stack frame (access addr/FC/IR).
                saved_sr = get_sr()
                set_sr(saved_sr | 0x2000)
                a[7] = (a[7] - 4) & _68_MAX
                self._write(a[7], 4, pc)
                a[7] = (a[7] - 2) & _68_MAX
                self._write(a[7], 2, saved_sr)
                pc = self._read(2 * 4, 4) & _68_MAX
                continue
        raise AsmError("68000 emulator step limit")
