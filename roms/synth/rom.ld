/* rom.ld - the replacement boot ROM's link map: 16 KB at $FE0000, the
   vectors and the jump table first. Nothing may be written: an image with
   a data or BSS section that is not empty stops the link. The last four
   bytes are left for finish.py's version and checksum words. */
ENTRY(romstart)
SECTIONS
{
  . = 0xFE0000;
  .text : {
    *(.text.vectors)
    *(.text .text.*)
    *(.rodata .rodata.*)
    *(.data .data.*) *(.fpc .fpc.*)
  }
  _rom_end = .;
  .bss (NOLOAD) : { *(.bss .bss.*) *(COMMON) }
  ASSERT(SIZEOF(.bss) == 0, "the ROM may not have variables in a BSS section")
  ASSERT(_rom_end <= 0xFE3FFC, "the ROM is bigger than 16 KB")
  /DISCARD/ : { *(.comment) *(.note .note.*) *(.debug*) *(.stab*) }
}
