/* kernel.ld - the Carthage kernel's link map: loaded by the boot block
   at $30000 (KERNBASE), run in supervisor mode through MMU context 0,
   which maps physical memory one to one. */
ENTRY(_start)
SECTIONS
{
  . = 0x30000;
  .text : {
    *(.text.start)
    *(.text .text.*)
  }
  .rodata : { *(.rodata .rodata.*) }
  .data : { *(.data .data.*) *(.fpc .fpc.*) }
  . = ALIGN(4);
  .bss (NOLOAD) : {
    _bss_start = .;
    *(.bss .bss.*) *(COMMON)
    . = ALIGN(4);
    _bss_end = .;
  }
  _end = .;
  /DISCARD/ : { *(.comment) *(.note .note.*) *(.debug*) *(.stab*) }
}
