/* user.ld - how a Carthage program is laid out: text (with read-only
   data) from logical 0, read only; data and bss from DATABASE ($100000),
   read/write, the heap growing after them. The data is stored right
   after the text in the file (its load address), so the program is
   text then data, and carthage/tools/mkroot.pas makes the a.out. */
ENTRY(_start)
SECTIONS
{
  /* The hardware has a separate mapping for the text, so it can start at 0. */
  . = 0;
  .text : {
    /* crt0.s first, so that the entry point is at the very beginning. */
    *(.text.start)
    *(.text .text.*)
    *(.rodata .rodata.*)
  }
  _etext = .;
  . = 0x100000;
  /* AT gives the place in the file, the "." above the place in memory. */
  .data : AT(ALIGN(_etext, 4)) {
    *(.data .data.*)
    /* The tables of units, initializers and so on that the compiler makes. */
    *(.fpc .fpc.*)
  }
  .bss : {
    *(.bss .bss.*)
    *(COMMON)
  }
  /* sysheap.inc starts the heap here. */
  . = ALIGN(8);
  _end = .;
  /* What only a debugger would want does not go to the Lisa. */
  /DISCARD/ : { *(.comment) *(.note .note.*) *(.debug*) *(.stab*) }
}
