| rom.s - the replacement Lisa boot ROM: vectors, jump table, start-up
| until RAM is known good, the exception handlers and the small entry
| points the software calls (docs/synthetic-roms.md, stage 2).
|
| Written from docs/synthetic-roms-spec.md (the interface), the hardware
| notes (docs/research/hardware-notes.md) and lisarun's device models;
| independently of Apple's ROM code (section 10 of the design).
|
| The image is linked at $FE0000 and is 16 KB; finish.py adds the version
| word at $FE3FFC and the checksum word at $FE3FFE. XL=1 builds the
| Macintosh XL version (608x431 screen, version $03xx).
|
| Calls into Pascal (boot.pas) use Free Pascal's m68k register convention:
| integer arguments in d0, d1, pointers in a0, a1; d0-d1/a0-a1 scratch.
|
| Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).

        .include "defs.inc"

        .section .text.vectors,"ax"
        .globl  romstart
romstart:
        .long   HANDOFF_SP              | 0: SSP at reset (no RAM until mapped)
        .long   reset                   | 1: PC at reset
        | 2-31 while the ROM still answers at 0 (setup mode): a fault
        | (Setup mode: the vectors are then read from this ROM, not from RAM.)
        | this early has no stack, so it lights the LED and stops
        .rept   30
        .long   early_fault
        .endr

| The jump table at $FE0080 (fixed interface, spec section 4): one
| BRA.W per entry, four bytes each.
        .org    0x80
jumptab:
        bra.w   j_restart               | $80 restart
        bra.w   j_monitor               | $84 monitor, with a message
        bra.w   j_message               | $88 display a message
        bra.w   j_writemmu              | $8C write MMU registers
        bra.w   hd_read                 | $90 read a ProFile/Widget block
        bra.w   fd_read                 | $94 read a floppy sector
        bra.w   j_memtest               | $98 memory test
        bra.w   j_return                | $9C no operation
        bra.w   j_return                | $A0 no operation
        bra.w   j_readmmu               | $A4 read MMU registers
        bra.w   j_cops                  | $A8 COPS command
        bra.w   j_clock                 | $AC read the clock
        bra.w   j_value                 | $B0 display a value
        bra.w   j_contrast              | $B4 contrast
        bra.w   j_beep                  | $B8 beep
        bra.w   cksum                   | $BC verify a checksum
        bra.w   j_wrtsum                | $C0 rewrite parameter memory
        bra.w   j_serial                | $C4 serial number
jumptab_end:

        .text
| ------------------------------------------------------------------
| Reset. Setup mode is on: logical addresses with A14 and A15 clear are
| this ROM, A15 set with A14 clear the MMU registers, and the rest goes
| through context 0's map, which is not set yet.
reset:
        | Interrupts masked, supervisor mode; the MMU comes first, because
        | without it there is neither RAM nor I/O.
        move.w  #0x2700,%sr
        suba.l  %a5,%a5                 | a5: 0 cold, WARM from $84
reset_setup:                            | setup mode on, context 0
        | the I/O space (segment 126) and this ROM's own (127) first, so
        | the control ports answer
        move.w  #SLIM_IO,0xFC8000        | segment 126's limit
        move.w  #0,0xFC8008             | and origin
        move.w  #SLIM_SPECIAL,0xFE8000
        move.w  #0,0xFE8008
        tst.b   SEG1OFF                 | context 0
        tst.b   SEG2OFF
        tst.b   0xFCE018                | no vertical retrace interrupt
        | a cold start tests the registers of contexts 1-3 (test.s); a4
        | holds the result until there is RAM to keep it in
        cmpa.l  #WARM,%a5
        beq.s   7f
        lea     7f,%a6                  | (no stack yet: the return in a6)
        bra     mmu_test
7:
        | every possible RAM segment one to one, 2 MB; the rest invalid
        lea     1f,%a6
        bra     map_all
| From here logical addresses go through the map just made.
1:      tst.b   SETUPOFF
        | --- RAM sizing, in registers: a signature in each 128 KB, written
        | top down so an alias shows as the lower segment's value
        | d0 counts segments down from 15; each gets SIGNATURE + its number at
        | its first long word.
        moveq   #15,%d0
8:      move.l  %d0,%d1
        swap    %d1
        add.l   %d1,%d1                 | d1 = segment << 17
        movea.l %d1,%a0
        move.l  #SIGNATURE,%d2
        add.l   %d0,%d2
        move.l  %d2,(%a0)
        dbra    %d0,8b
        moveq   #0,%d4                  | d4: bit per segment that answered
        | Read them back: a segment is there if it still holds its own number.
        moveq   #0,%d0
2:      move.l  %d0,%d1
        swap    %d1
        add.l   %d1,%d1
        movea.l %d1,%a0
        move.l  #SIGNATURE,%d2
        add.l   %d0,%d2
        cmp.l   (%a0),%d2
        bne.s   3f
        bset    %d0,%d4
3:      addq.w  #1,%d0
        cmp.w   #16,%d0
        bne.s   2b
        | the first run of segments that answered: d5 first, d6 past it
        moveq   #0,%d5
4:      btst    %d5,%d4
        bne.s   5f
        addq.w  #1,%d5
        cmp.w   #16,%d5
        bne.s   4b
        bra     no_ram
5:      move.w  %d5,%d6
6:      addq.w  #1,%d6
        cmp.w   #16,%d6
        beq.s   7f
        btst    %d6,%d4
        bne.s   6b
7:      | from $84: the message (physical address a4, mapped one to one
        | Without the RAM test a warm start keeps what the message needs.
        | still) to MONBUF in the first RAM, where the start-up keeps it
        cmpa.l  #WARM,%a5
        bne.s   2f
        | MONBUF's physical address: the first RAM segment's start (d5 << 17)
        | and the offset.
        move.l  %d5,%d0
        swap    %d0
        clr.w   %d0
        add.l   %d0,%d0
        add.l   #MONBUF,%d0
        movea.l %d0,%a0
        move.l  %a4,%d0
        beq.s   3f
        | Copy up to the zero, at most MONBUF_LEN - 1 characters.
        moveq   #MONBUF_LEN-2,%d1
4:      move.b  (%a4)+,(%a0)+
        dbeq    %d1,4b
3:      clr.b   (%a0)
2:      | map logical segments 0.. onto that run, the rest invalid
        tst.b   SETUPON
        lea     9f,%a6
        bra     map_ram
9:      tst.b   SETUPOFF
        | --- RAM test, in registers: every long word its own address,
        | then its complement, then all ones. d7 = the first failing address + 1
        | (0: none).
        move.w  %d6,%d0
        sub.w   %d5,%d0
        swap    %d0
        clr.w   %d0
        add.l   %d0,%d0                 | d0 = logical top of RAM
        move.l  %d0,%d3
        moveq   #0,%d7
        cmpa.l  #WARM,%a5               | from $84: RAM as the OS left it
        beq     19f
        | First pass: each long word gets its own address.
        suba.l  %a0,%a0
10:     move.l  %a0,%d1
        move.l  %d1,(%a0)+
        cmpa.l  %d3,%a0
        bne.s   10b
        | Second pass: check it, and write the complement.
        suba.l  %a0,%a0
11:     move.l  %a0,%d1
        cmp.l   (%a0),%d1
        bne.s   13f
12:     not.l   %d1
        move.l  %d1,(%a0)+
        cmpa.l  %d3,%a0
        bne.s   11b
        bra.s   14f
| A bad long word: remember only the first one, then go on.
13:     tst.l   %d7
        bne.s   12b
        move.l  %a0,%d7
        addq.l  #1,%d7
        bra.s   12b
| Third pass: check the complement, and leave ones behind.
14:     suba.l  %a0,%a0
        moveq   #-1,%d2
15:     move.l  %a0,%d1
        not.l   %d1
        cmp.l   (%a0),%d1
        beq.s   16f
        tst.l   %d7
        bne.s   16f
        move.l  %a0,%d7
        addq.l  #1,%d7
16:     move.l  %d2,(%a0)+              | ones, as a Lisa's ROM leaves RAM
        cmpa.l  %d3,%a0                 | (the Environments window reads
        bne.s   15b                     | some unset RAM and wants ones)
        | $180-$47F zero: the ROM's variables and the hand-off stack
        movea.w #0x180,%a0
18:     clr.l   (%a0)+
        cmpa.w  #HANDOFF_SP,%a0
        bne.s   18b
19:
        | --- RAM is usable: a stack, low memory and the screen
        lea     ROM_STACK,%sp
        | $100-$17F: ones (the OS copies the block), $180-$2FF the
        | ROM's variables (zero)
        movea.w #0x100,%a0
        moveq   #-1,%d0
        moveq   #31,%d1
17:     move.l  %d0,(%a0)+
        dbra    %d1,17b
        | memory size, first byte, real size (physical)
        move.l  %d5,%d0
        swap    %d0
        clr.w   %d0
        | d5 and d6 are segment numbers; << 17 makes bytes of them.
        add.l   %d0,%d0
        move.l  %d0,PROM_BYTE0.w
        move.l  %d6,%d1
        swap    %d1
        clr.w   %d1
        add.l   %d1,%d1
        move.l  %d1,PROM_MEMSIZE.w
        sub.l   %d0,%d1
        move.l  %d1,PROM_REALSIZE.w
        move.l  %d7,V_RAMERR.w
        cmpa.l  #WARM,%a5
        beq.s   20f
        | a4 held the MMU test's result until now.
        move.w  %a4,V_TESTS.w
20:
        | the screen: the top 32 KB of RAM
        move.l  %d3,%d0
        sub.l   #0x8000,%d0
        move.l  %d0,PROM_SCREEN.w
        move.l  PROM_MEMSIZE.w,%d1
        sub.l   #0x8000,%d1
        | The video latch takes the screen's 32 KB page number.
        moveq   #15,%d2
        lsr.l   %d2,%d1
        and.b   #0x3F,%d1
        move.b  %d1,V_LATCH.w
        move.b  %d1,VIDLATCH
        bsr     clear_screen
        bsr     set_vectors
        cmpa.l  #WARM,%a5
        beq.s   1f
        jsr     rom_main                | boot.pas: never returns
        bra     halt
1:      movea.l #MONBUF,%a0             | the $84 message, then the menu
        jsr     rom_monitor             | boot.pas: never returns
        bra     halt

| map_all: context 0 segments 0-15 to physical 0-2 MB, 16-125 invalid.
| Setup mode must be on; returns through a6. Uses d0-d1/a0.
map_all:
        movea.l #0x8000,%a0
        moveq   #0,%d0                  | origin
        moveq   #0,%d1                  | segment
| a0 steps through the segments' registers, 128 KB apart: the limit at +0, the
| origin at +8.
1:      cmp.w   #16,%d1
        bcc.s   2f
        move.w  #SLIM_RAM,(%a0)
        move.w  %d0,8(%a0)
        add.w   #0x100,%d0
        bra.s   3f
2:      move.w  #SLIM_INVALID,(%a0)
        move.w  #0,8(%a0)
3:      adda.l  #0x20000,%a0
        addq.w  #1,%d1
        cmp.w   #126,%d1
        bne.s   1b
        jmp     (%a6)

| map_ram: logical segments 0 .. d6-d5-1 onto physical segments d5 ..,
| the rest of 0-125 invalid. Setup mode must be on; returns through a6.
| Uses d0-d2/a0.
map_ram:
        movea.l #0x8000,%a0
        move.w  %d5,%d0
        lsl.w   #8,%d0                  | origin of segment d5, in pages
        move.w  %d6,%d2
        sub.w   %d5,%d2                 | segments of RAM
        moveq   #0,%d1
1:      cmp.w   %d2,%d1
        bcc.s   2f
        move.w  #SLIM_RAM,(%a0)
        move.w  %d0,8(%a0)
        add.w   #0x100,%d0
        bra.s   3f
2:      move.w  #SLIM_INVALID,(%a0)
        move.w  #0,8(%a0)
3:      adda.l  #0x20000,%a0
        addq.w  #1,%d1
        cmp.w   #126,%d1
        bne.s   1b
        jmp     (%a6)

| No RAM answered: the LED on, and stop.
no_ram:
early_fault:
        move.b  #0x80,VIDLATCH
        .globl  halt
| STOP waits for ever: every interrupt is masked, and the branch is for the
| NMI.
halt:
1:      stop    #0x2700
        bra.s   1b

| ------------------------------------------------------------------
| The exception vectors in RAM: 0-23 and 32-63 to a stub that names the
| vector, 24-30 (interrupts) to int_any, 31 (NMI) to nmi_any.
        .globl  set_vectors
set_vectors:
        suba.l  %a0,%a0
        lea     vecstubs,%a1
        moveq   #0,%d0
| Vector n points at stub n; the stubs are 4 bytes each.
1:      move.l  %a1,(%a0)+
        addq.l  #4,%a1
        addq.w  #1,%d0
        cmp.w   #64,%d0
        bne.s   1b
        | The seven interrupt autovectors, at $60-$78.
        lea     int_any,%a1
        lea     0x60.w,%a0
        moveq   #6,%d0
2:      move.l  %a1,(%a0)+
        dbra    %d0,2b
        lea     nmi_any,%a1
        move.l  %a1,0x7C.w
        rts

| One BSR per vector: the return address it pushes tells which.
vecstubs:
        .rept   64
        bsr.w   exc_any
        .endr

| An exception nobody installed a handler for: show which, where, and
| stop at the monitor. The stack holds the stub's return address, then
| the exception's frame (bus and address errors: four more words first).
exc_any:
        move.w  #0x2700,%sr
        movem.l %d0-%d7/%a0-%a6,V_REGS.w
        move.l  (%sp)+,%d0
        | From the stub's return address back to its number.
        sub.l   #vecstubs+4,%d0
        lsr.l   #2,%d0                  | the vector number
        | Only bus and address errors (2 and 3) have an address to show.
        moveq   #0,%d1
        cmp.w   #3,%d0
        bhi.s   1f
        cmp.w   #2,%d0
        bcs.s   1f
        move.l  2(%sp),%d1              | bus/address error: the address
        addq.l  #8,%sp
| The status word is first in the frame, then the PC.
1:      move.l  2(%sp),%a0              | the PC
        lea     ROM_STACK,%sp
        jsr     rom_exception           | boot.pas: d0 vector, d1 address, a0 PC
        bra     halt

| Interrupts: quiet what can be quieted and return.
int_any:
        tst.b   0xFCE018                | vertical retrace off and cleared
        move.b  #0x7F,PVIA+VIA_IER*8    | the parallel VIA's interrupts off
        move.b  #0x7F,PVIA+VIA_IFR*8
        move.b  #0x7F,KVIA+VIA_IER*2    | the keyboard VIA's interrupts off
        move.b  #0x7F,KVIA+VIA_IFR*2
        rte
nmi_any:
        rte

| ------------------------------------------------------------------
| The jump table's small entries.
| $FE0080 restart, from software: the reset path assumes setup mode and
| context 0, which only a hardware reset gives, so turn them on first
| (through the caller's map, which has the I/O space in context 0).
j_restart:
        move.w  #0x2700,%sr
        tst.b   SEG1OFF
        tst.b   SEG2OFF
        tst.b   SETUPON
        suba.l  %a5,%a5
        bra     reset_setup
j_return:
j_writemmu:
j_readmmu:
j_memtest:
j_cops:
j_clock:
j_contrast:
j_serial:
        rts

| $FE00B8 beep: a short tone on the speaker, every register kept. The
| speaker is CB2 of the keyboard VIA: the shift register shifting out
| freely at the T2 rate with alternate bits makes a square wave, and port
| B bits 1-3 are the volume [lisarun speaker.pas; 6522 data sheet]. The
| VIA's ACR, port B and its directions are put back afterwards.
        .globl  j_beep
j_beep:
        movem.l %d0-%d2/%a0,-(%sp)
        lea     KVIA,%a0
        move.b  VIA_ACR*2(%a0),%d2      | d2: ACR, DDRB, ORB in bytes 2, 1, 0
        swap    %d2
        move.b  VIA_DDRB*2(%a0),%d2
        lsl.w   #8,%d2
        move.b  VIA_ORB*2(%a0),%d2
        ori.b   #0x0E,VIA_DDRB*2(%a0)   | the volume bits out: 4 of 7
        move.b  %d2,%d1
        andi.b  #0xF1,%d1
        ori.b   #0x08,%d1
        | The volume bits are PB1-PB3.
        move.b  %d1,VIA_ORB*2(%a0)
        move.b  #0x60,VIA_T2CL*2(%a0)   | the bit rate
        move.l  %d2,%d1
        swap    %d1
        andi.b  #0xE3,%d1               | shift out free-running at the T2 rate
        ori.b   #0x10,%d1
        move.b  %d1,VIA_ACR*2(%a0)
        | Alternate ones and zeros: a square wave at half the bit rate.
        move.b  #0x55,VIA_SR*2(%a0)
        | A counted loop is the length of the beep.
        move.l  #BEEP_LOOPS,%d0
1:      subq.l  #1,%d0
        bne.s   1b
        | Everything back as it was found.
        move.l  %d2,%d1
        swap    %d1
        move.b  %d1,VIA_ACR*2(%a0)      | the shift register stopped
        move.b  %d2,VIA_ORB*2(%a0)
        lsr.w   #8,%d2
        move.b  %d2,VIA_DDRB*2(%a0)
        movem.l (%sp)+,%d0-%d2/%a0
        rts

| $FE0084 monitor: A3 a zero-terminated message, or 0. Shows it on the
| start-up screen and stops there (stage 2: no menu yet).
| The caller's MMU map is not ours: the message's physical address is
| found from its segment's origin (context 0, read in setup mode), then
| the start-up maps memory again, without the RAM test, and shows it.
j_monitor:
        move.w  #0x2700,%sr
        tst.b   SEG1OFF
        tst.b   SEG2OFF
        tst.b   SETUPON
        move.l  %a3,%d0
        beq.s   1f
        andi.l  #0xFFFFFF,%d0
        move.l  %d0,%d1
        andi.l  #0xFE0000,%d1           | the segment's registers:
        ori.w   #0x8008,%d1             | its origin at +$8008
        movea.l %d1,%a0
        move.w  (%a0),%d1
        andi.l  #0xFFF,%d1
        moveq   #9,%d2
        lsl.l   %d2,%d1                 | the origin in bytes
        andi.l  #0x1FFFF,%d0
        add.l   %d1,%d0
1:      movea.l %d0,%a4
        movea.l #WARM,%a5
        bra     reset_setup

| $FE00BC verify a checksum (spec section 3): A0 the first word, D0.W the
| number of words minus one. D1.W chooses the layout: 0, the words follow
| one another (A0 steps 2, as the OS sums its RAM copy of parameter
| memory); not 0, each word's bytes are on every other address (A0 steps
| 4, as parameter memory itself on the odd addresses). Each word is added
| (16 bits) and the sum rotated left one bit; good when it ends at 0.
| Out: A0 past the block, D0.W $FFFF, D2 the last word, D3 the sum (both
| zero-extended), carry clear when good.
cksum:
        moveq   #0,%d2
        moveq   #0,%d3
| d2 gets the word in either layout.
1:      tst.w   %d1
        bne.s   3f
        move.w  (%a0)+,%d2
        bra.s   4f
3:      movep.w 0(%a0),%d2
        addq.l  #4,%a0
4:      add.w   %d2,%d3
        rol.w   #1,%d3
        dbra    %d0,1b
        tst.w   %d3                     | clears the carry
        bne.s   5f
        rts
5:      ori     #1,%ccr                 | a bad sum: carry set
        rts

| $FE00C0 rewrite parameter memory: the 64 bytes at $FCC181 (odd
| addresses) get the last word that makes their sum come out at 0.
| All registers kept.
j_wrtsum:
        movem.l %d0-%d2/%a0,-(%sp)
        lea     PARAMMEM,%a0
        | Sum the first 31 words as cksum does; the last must bring the sum to
        | 0, so it is the sum's negative.
        clr.w   %d1
        moveq   #30,%d0
1:      movep.w 0(%a0),%d2
        addq.l  #4,%a0
        add.w   %d2,%d1
        rol.w   #1,%d1
        dbra    %d0,1b
        neg.w   %d1
        movep.w %d1,0(%a0)
        movem.l (%sp)+,%d0-%d2/%a0
        rts

| ------------------------------------------------------------------
| Text. Cells are 8 dots wide and 10 lines high; a column is a byte of
| the screen.

| $FE0088 display a message: A3 a zero-terminated string, D5 the text
| row, D6 the column. Out: A3 past the zero, D6 the column after the
| text, D5 the row's first line (row x 10). Nothing else changes.
j_message:
        movem.l %d0/%a0,-(%sp)
        | From the text row to its first line on the screen.
        mulu    #CELL_H,%d5
1:      move.b  (%a3)+,%d0
        beq.s   2f
        bsr     put_char
        addq.w  #1,%d6
        bra.s   1b
2:      movem.l (%sp)+,%d0/%a0
        rts

| put_char: d0.b the character, d5.w the line, d6.w the column.
| Keeps every register.
        .globl  put_char
put_char:
        movem.l %d0-%d2/%a0-%a1,-(%sp)
        | Nothing is drawn outside the screen.
        cmp.w   #ROWBYTES,%d6
        bcc.s   9f
        cmp.w   #SCREEN_H-CELL_H,%d5
        bhi.s   9f
        and.w   #0xFF,%d0
        | The font starts at the space, $20; anything it does not have is
        | shown as a question mark.
        sub.w   #0x20,%d0
        bcc.s   2f
        moveq   #0x3F-0x20,%d0          | a control character: '?'
2:      cmp.w   #FONT_COUNT,%d0
        bcs.s   3f
        moveq   #0x3F-0x20,%d0
| 8 bytes a glyph; then the cell's address on the screen.
3:      lsl.w   #3,%d0
        lea     font,%a1
        adda.w  %d0,%a1
        movea.l PROM_SCREEN.w,%a0
        move.w  %d5,%d1
        mulu    #ROWBYTES,%d1
        adda.l  %d1,%a0
        adda.w  %d6,%a0
        clr.b   (%a0)                   | a blank line above the glyph
        lea     ROWBYTES(%a0),%a0
        | The eight lines of the glyph.
        moveq   #7,%d2
4:      move.b  (%a1)+,(%a0)
        lea     ROWBYTES(%a0),%a0
        dbra    %d2,4b
        clr.b   (%a0)                   | and one below
9:      movem.l (%sp)+,%d0-%d2/%a0-%a1
        rts

| $FE00B0 display a value: D0 shown in decimal at text row D5, column
| D6, as $FE0088 shows a message (D5 comes back as the row's line, D6
| past the digits). Nothing else changes.
j_value:
        movem.l %d0-%d2/%a3,-(%sp)
        | 12 bytes on the stack hold the digits.
        lea     -12(%sp),%sp
        movea.l %sp,%a3
        bsr     fmt_dec
        movea.l %sp,%a3
        bsr     j_message
        lea     12(%sp),%sp
        movem.l (%sp)+,%d0-%d2/%a3
        rts

| fmt_dec: d0 (unsigned) as decimal digits and a zero at a3. Uses d0-d2.
fmt_dec:
        move.l  %a3,-(%sp)
        | The digits come out last first, so they are written backwards from
        | the end of the buffer.
        lea     11(%a3),%a3
        clr.b   (%a3)
1:      move.l  %d0,%d2                 | d0 / 10 in two 16-bit divisions
        clr.w   %d2
        swap    %d2
        divu    #10,%d2                 | the high word
        move.w  %d2,%d1
        swap    %d1
        move.w  %d0,%d2
        divu    #10,%d2                 | the rest
        move.w  %d2,%d1
        swap    %d2
        add.b   #'0',%d2
        move.b  %d2,-(%a3)
        move.l  %d1,%d0
        bne.s   1b
        movea.l (%sp)+,%a1
2:      move.b  (%a3)+,(%a1)+           | to the start of the buffer
        bne.s   2b
        movea.l %a1,%a3
        rts

| text_at(line d0, column d1, string a0): for Pascal.
        .globl  text_at
text_at:
        movem.l %d5-%d6/%a3,-(%sp)
        | From Pascal's registers to $FE0088's.
        move.w  %d0,%d5
        move.w  %d1,%d6
        movea.l %a0,%a3
        bsr     j_message
        movem.l (%sp)+,%d5-%d6/%a3
        rts

| clear_screen: every dot of the screen white.
        .globl  clear_screen
clear_screen:
        movea.l PROM_SCREEN.w,%a0
        | The whole 32 KB page, four bytes at a time.
        move.w  #0x8000/4-1,%d0
1:      clr.l   (%a0)+
        dbra    %d0,1b
        rts

| ------------------------------------------------------------------
| The hand-off to a boot block (spec section 7): D0 $AAAA, D1 0, A1 the
| header or tag, A2 $20000, SP $480, SR $2704, every vector into this
| ROM. handoff(device d0, floppy d1 <> 0).
        .globl  handoff
handoff:
        move.w  #0x2700,%sr
        | Low memory tells the boot block which device it came from.
        move.b  %d0,PROM_BOOTDEV.w
        lea     HDR_HD,%a1
        tst.l   %d1
        beq.s   1f
        lea     HDR_FD,%a1
1:      move.l  %a1,-(%sp)
        | The boot block gets the RAM vectors as this ROM sets them.
        bsr     set_vectors
        movea.l (%sp)+,%a1
        lea     BOOTBLOCK,%a2
        move.l  #BOOT_ID,%d0
        | The other registers are zero, so that every start is the same.
        moveq   #0,%d1
        moveq   #0,%d2
        moveq   #0,%d3
        moveq   #0,%d4
        moveq   #0,%d5
        moveq   #0,%d6
        moveq   #0,%d7
        suba.l  %a0,%a0
        suba.l  %a3,%a3
        suba.l  %a4,%a4
        suba.l  %a5,%a5
        suba.l  %a6,%a6
        lea     HANDOFF_SP,%sp
        move.w  #0x2704,%sr
        jmp     BOOTBLOCK
