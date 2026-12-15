/* user.ld - how a Carthage program is laid out: text (with read-only
   data) from logical 0, read only; data and bss from DATABASE ($100000),
   read/write, the heap growing after them. The data is stored right
   after the text in the file (its load address), so the program is
   text then data, and carthage/tools/mkroot.pas makes the a.out. */
ENTRY(_start)
SECTIONS
{
  . = 0;
  .text : {
    *(.text.start)
    *(.text .text.*)
    *(.rodata .rodata.*)
  }
  _etext = .;
  . = 0x100000;
  .data : AT(ALIGN(_etext, 4)) {
    *(.data .data.*)
    *(.fpc .fpc.*)
  }
  .bss : {
    *(.bss .bss.*)
    *(COMMON)
  }
  . = ALIGN(8);
  _end = .;
  /DISCARD/ : { *(.comment) *(.note .note.*) *(.debug*) *(.stab*) }
}
