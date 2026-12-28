"""lisa_emu — Apple Lisa emulator core and tools.

Reorganized from the SOPHIE BASIC 68k modules (2026-12-06) into three
layers:

* :mod:`lisa_emu.defs` — shared 68k ISA/memory primitives
* :mod:`lisa_emu.core.cpu` — the Emu68k interpreter core
* :mod:`lisa_emu.tools` — assembler driver/backends and the disassembler

Per docs/design-spec.md: the core is the Lisa emulator's CPU layer; the
tools build and inspect test fixtures.  A Lisa-specific MMU slots behind
Emu68k's ``_translate`` seam in ``core/cpu.py``.
"""
# What most users of the package need, so that they can write "from lisa_emu
# import Machine" without knowing the layers.
from .defs import AsmError
from .core import Emu68k
from .tools.asm_common import Assembler
from .tools.asm_m68k import Asm68k
from .machine import LISA_MODELS, Machine, get_model
from .lisa_mmu import LisaMMU, LisaBusError
from .tools.disasm import disassemble_68k

__all__ = ["AsmError", "Assembler", "Asm68k", "Emu68k",
           "LISA_MODELS", "Machine", "get_model", "disassemble_68k",
           "LisaMMU", "LisaBusError"]
