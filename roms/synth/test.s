| test.s - the replacement boot ROM's self-test beyond RAM, and the menu's
| pointer (docs/synthetic-roms.md, stage 3).
|
| Each test asks a part for something the hardware notes
| (docs/research/hardware-notes.md) and the chips' data sheets promise,
| and puts back what it changed. The choice, order and screen are this
| ROM's own. Nothing here comes from Apple's ROM.
|
| Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).

        .include "defs.inc"
        .text

| mmu_test: every register of MMU contexts 1-3 holds a pattern (12 bits
| count), and is left invalid. Before there is RAM: setup mode on, the
| return in a6; a4 comes back 0 or TEST_MMU. Uses d0-d3/a0. Context 0,
| which the supervisor's own accesses use, is left alone.
        .globl  mmu_test
mmu_test:
        suba.l  %a4,%a4
        moveq   #1,%d3                  | the context
| Select the context: bit 0 is SEG1, bit 1 SEG2.
1:      tst.b   SEG1OFF
        tst.b   SEG2OFF
        btst    #0,%d3
        beq.s   2f
        tst.b   SEG1ON
2:      btst    #1,%d3
        beq.s   3f
        tst.b   SEG2ON
3:      | limits get a number that differs for each register, origins
        | its complement
        | The first number depends on the context, so that contexts that are
        | really one another show up.
        move.w  %d3,%d0
        mulu    #0x155,%d0
        move.w  %d0,%d2
        movea.l #0x8000,%a0
| Write all 128 pairs of registers, then read them back.
4:      move.w  %d2,%d1
        andi.w  #0xFFF,%d1
        move.w  %d1,(%a0)
        eori.w  #0xFFF,%d1
        move.w  %d1,8(%a0)
        add.w   #0x25,%d2
        adda.l  #0x20000,%a0
        cmpa.l  #0x1008000,%a0
        bne.s   4b
        movea.l #0x8000,%a0
5:      move.w  (%a0),%d1
        | Any difference leaves a bit set.
        eor.w   %d0,%d1
        andi.w  #0xFFF,%d1
        bne.s   6f
        move.w  8(%a0),%d1
        eor.w   %d0,%d1
        not.w   %d1
        andi.w  #0xFFF,%d1
        beq.s   7f
| This register pair is wrong.
6:      movea.w #TEST_MMU,%a4
| Leave every segment of the context invalid.
7:      move.w  #SLIM_INVALID,(%a0)
        move.w  #0,8(%a0)
        add.w   #0x25,%d0
        adda.l  #0x20000,%a0
        cmpa.l  #0x1008000,%a0
        bne.s   5b
        addq.w  #1,%d3
        cmp.w   #4,%d3
        bne     1b
        tst.b   SEG1OFF
        tst.b   SEG2OFF
        jmp     (%a6)

| function self_test: LongInt - the rest, with RAM and a stack. The
| failures as TEST_* bits, 0 when all is well.
        .globl  self_test
self_test:
        movem.l %d2-%d4/%a2-%a3,-(%sp)
        moveq   #0,%d4
        move.w  V_TESTS.w,%d4
        | The sum of all 8192 words, as finish.py makes it 0.
        | this ROM: its checksum word makes the sum 0 (finish.py)
        lea     romstart,%a0
        move.w  #0x2000-1,%d0
        moveq   #0,%d1
1:      add.w   (%a0)+,%d1
        rol.w   #1,%d1
        dbra    %d0,1b
        tst.w   %d1
        beq.s   2f
        ori.w   #TEST_ROM,%d4
2:      | the VIAs: timer 1's latches hold what is written
        lea     KVIA+VIA_T1LL*2,%a0
        moveq   #2,%d0
        bsr.s   latches
        beq.s   3f
        ori.w   #TEST_KVIA,%d4
3:      lea     PVIA+VIA_T1LL*8,%a0
        moveq   #8,%d0
        bsr.s   latches
        beq.s   4f
        ori.w   #TEST_PVIA,%d4
4:      | the floppy controller is idle: its go byte reads 0
        lea     FDC,%a0
        | Idle within so many polls.
        move.l  #100000,%d0
5:      tst.b   (%a0)
        beq.s   6f
        subq.l  #1,%d0
        bne.s   5b
        ori.w   #TEST_FDC,%d4
6:      | the serial chip: each channel's baud rate register (12) reads back
        lea     SCCB,%a0
        bsr.s   baud
        lea     SCCA,%a0
        bsr.s   baud
        | the video: a vertical retrace comes within a few frames
        tst.b   VRON
        move.w  #60000,%d0
| The bit is low during the retrace.
7:      btst    #2,STATUS
        beq.s   8f
        subq.w  #1,%d0
        bne.s   7b
        ori.w   #TEST_RETRACE,%d4
8:      tst.b   VROFF
        move.l  %d4,%d0
        movem.l (%sp)+,%d2-%d4/%a2-%a3
        rts

| latches: a0 timer 1's low latch, d0 the distance between registers. Z
| when both latches hold $5A, $A5 and back; what was there is put back.
latches:
        | Two registers next to each other; keep what they hold.
        lea     (%a0,%d0.w),%a1
        move.b  (%a0),%d2
        move.b  (%a1),%d3
        moveq   #0x5A,%d1
        move.b  %d1,(%a0)
        not.b   %d1
        move.b  %d1,(%a1)
        cmp.b   (%a1),%d1
        bne.s   1f
        not.b   %d1
        cmp.b   (%a0),%d1
        bne.s   1f
        move.b  %d1,(%a1)
        not.b   %d1
        move.b  %d1,(%a0)
        cmp.b   (%a0),%d1
        bne.s   1f
        not.b   %d1
        cmp.b   (%a1),%d1
| MOVEM leaves the flags, which are the result, alone.
1:      movem.l %d0,-(%sp)              | (keeps the flags)
        sne     %d0
        move.b  %d2,(%a0)
        move.b  %d3,(%a1)
        tst.b   %d0
        movem.l (%sp)+,%d0
        rts

| baud: a0 a serial channel's control port. Sets TEST_SCC in d4 if its
| register 12 does not hold $A6 and $59; leaves it 0.
| Two patterns, one in each half of d1.
baud:
        tst.b   (%a0)                   | the register pointer back to 0
        move.w  #0xA659,%d1
        moveq   #1,%d0
1:      move.b  #12,(%a0)
        move.b  %d1,(%a0)
        nop
        move.b  #12,(%a0)
        nop
        cmp.b   (%a0),%d1
        beq.s   2f
        ori.w   #TEST_SCC,%d4
2:      lsr.w   #8,%d1
        dbra    %d0,1b
        move.b  #12,(%a0)
        clr.b   (%a0)
        rts

| ------------------------------------------------------------------
| procedure cops_command(value) - a command to the keyboard and mouse
| controller: on port A without handshake, then driven out while CRDY
| (port B bit 6) is low, just after it fell [hardware notes; cops.pas].
        .globl  cops_command
cops_command:
        lea     KVIA,%a0
        | The value on port A, not driven out yet.
        move.b  %d0,VIA_ORANH*2(%a0)
        move.w  #20000,%d1
1:      btst    #6,(%a0)                | high
        bne.s   2f
        subq.w  #1,%d1
        bne.s   1b
2:      move.w  #20000,%d1
3:      btst    #6,(%a0)                | then low
        beq.s   4f
        subq.w  #1,%d1
        bne.s   3b
| Drive port A out long enough for the COPS to read it.
4:      move.b  #0xFF,VIA_DDRA*2(%a0)
        moveq   #8,%d1
5:      dbra    %d1,5b
        clr.b   VIA_DDRA*2(%a0)
        rts

| procedure xor_pointer(x, y) - the pointer drawn, or drawn away, with
| its tip at x, y. The caller keeps it 16 dots inside the screen.
        .globl  xor_pointer
xor_pointer:
        movem.l %d2-%d3,-(%sp)
        movea.l PROM_SCREEN.w,%a0
        mulu    #ROWBYTES,%d1
        adda.l  %d1,%a0
        | 16 dots to a word; the rest of x shifts the shape.
        move.w  %d0,%d1
        lsr.w   #4,%d1
        add.w   %d1,%d1
        adda.w  %d1,%a0                 | the word the tip is in
        andi.w  #15,%d0
        lea     pointer,%a1
        moveq   #(pointer_end-pointer)/2-1,%d3
| Each line of the shape, shifted across two words, is exclusive-ored into the
| screen.
1:      move.w  (%a1)+,%d2
        swap    %d2
        clr.w   %d2
        lsr.l   %d0,%d2
        eor.l   %d2,(%a0)
        lea     ROWBYTES(%a0),%a0
        dbra    %d3,1b
        movem.l (%sp)+,%d2-%d3
        rts

| a hollow wedge, this ROM's own shape
pointer:
        .word   0b1111111111000000
        .word   0b1111111110000000
        .word   0b1100001100000000
        .word   0b1100011000000000
        .word   0b1100001100000000
        .word   0b1101000110000000
        .word   0b1111100011000000
        .word   0b1110110001100000
        .word   0b1100011000110000
        .word   0b1000001101100000
        .word   0b0000000111000000
        .word   0b0000000010000000
pointer_end:
