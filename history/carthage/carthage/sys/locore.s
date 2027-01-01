| locore.s - the Carthage kernel's 68000 assembly: start-up, exception
| vectors, the trap frame, context switching, the MMU loader and a few
| primitives Pascal has no words for. Everything else is Pascal.
|
| Trap frame (TTrapFrame in machdep.pas), from the stack pointer up:
|   usp.l  d0-d7.l  a0-a6.l  sr.w  pc.l          70 bytes
| built by every exception entry and unwound by rexit.
|
| Calls into Pascal use Free Pascal's m68k register convention: the first
| integer arguments in d0, d1, pointers in a0, a1; d0-d1/a0-a1 are
| scratch, the rest kept.
|
| Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).

        .equ    MMUSAFE, 0x7800         | the MMU loader runs here (A14 set)
        .equ    MMUTAB,  0x7A00         | 128 x (slim, sorg) for it
        .equ    SETUPON, 0xFCE010
        .equ    SETUPOFF,0xFCE012

        .section .text.start,"ax"
        .globl  _start
_start:
        | No interrupts until the kernel's Pascal lets them in.
        move.w  #0x2700,%sr
        move.l  %a0,bootlabel           | the boot block, with the disk label
        lea     bootstack_top,%sp
        | clear the BSS
        lea     _bss_start,%a0
        lea     _bss_end,%a1
1:      cmpa.l  %a1,%a0
        bcc.s   2f
        clr.l   (%a0)+
        bra.s   1b
2:      | the vectors: every one to its stub
        | Vectors 2 to 47; a stub is 10 bytes long.
        lea     vecstubs,%a0
        movea.w #8,%a1
        moveq   #2,%d0
3:      move.l  %a0,(%a1)+
        lea     10(%a0),%a0
        addq.l  #1,%d0
        cmp.w   #48,%d0
        bne.s   3b
        | the MMU loader goes where setup mode leaves it in RAM
        lea     mmuload_code,%a0
        movea.w #MMUSAFE,%a1
        move.w  #(mmuload_end-mmuload_code)/2-1,%d0
4:      move.w  (%a0)+,(%a1)+
        dbra    %d0,4b
        | The compiler's name for the main program in kernel.pas.
        jsr     PASCALMAIN
5:      stop    #0x2700
        bra.s   5b

        .text
| Stubs for vectors 2-47, ten bytes each: save the registers, then the
| vector number in d0. Bus and address errors (2, 3) have four more words
| on the stack, which busfault takes off first.
        .balign 2
vecstubs:
        .irp    n,2,3
        movem.l %d0-%d7/%a0-%a6,-(%sp)
        moveq   #\n,%d0
        bra.w   busfault
        .endr
        .irp    n,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47
        movem.l %d0-%d7/%a0-%a6,-(%sp)
        moveq   #\n,%d0
        bra.w   common
        .endr

| Bus or address error: the 68000's group 0 frame has the function code
| (word), the access address (long) and the instruction register (word)
| below the SR and PC. Keep them for the kernel and drop them.
busfault:
        move.w  60(%sp),faultfc
        move.l  62(%sp),faultaddr
        lea     60(%sp),%a0             | the 15 saved registers move up 8
        lea     68(%sp),%a1
        moveq   #14,%d1
1:      move.l  -(%a0),-(%a1)
        dbra    %d1,1b
        addq.l  #8,%sp
common:
        | The user's stack pointer is the last field of the frame, so a0 now
        | points at a whole TTrapFrame.
        move.l  %usp,%a0
        move.l  %a0,-(%sp)
        movea.l %sp,%a0
        jsr     trap
        .globl  rexit
| Back to where the exception came from, unwinding the frame.
rexit:
        movea.l (%sp)+,%a0
        move.l  %a0,%usp
        movem.l (%sp)+,%d0-%d7/%a0-%a6
        rte

| A new process (fork) starts here: its kernel stack holds a copy of the
| parent's trap frame, with d0 = 0.
        .globl  forkret
forkret:
        movea.l %sp,%a0
        jsr     childret
        bra.w   rexit

| function savectx(c: PCtx): LongInt; 0 when saved, 1 when resumed.
| TCtx: d2-d7, a2-a7 (48 bytes), sr (word).
        .globl  savectx
savectx:
        | The stack pointer saved is the one that still has the return address
        | on it, which is how resume comes back here.
        movem.l %d2-%d7/%a2-%a7,(%a0)
        move.w  %sr,48(%a0)
        moveq   #0,%d0
        rts

| procedure resume(c: PCtx); returns from c's savectx with 1.
        .globl  resume
resume:
        | The new stack pointer makes this return into the other process's
        | savectx.
        movem.l (%a0),%d2-%d7/%a2-%a7
        move.w  48(%a0),%sr
        moveq   #1,%d0
        rts

| function splhigh: Word; function spl0: Word; procedure splx(s: Word)
        .globl  splhigh, spl0, splx, spltty
| Every spl routine returns the old SR for splx. splhigh masks everything.
splhigh:
        move.w  %sr,%d0
        ori.w   #0x0700,%sr
        rts
| spltty masks up to level 6, the serial ports', unless more is masked
| already.
spltty:
        move.w  %sr,%d0
        move.w  %d0,%d1
        and.w   #0x0700,%d1
        cmp.w   #0x0600,%d1
        bcc.s   1f
        move.w  #0x2600,%sr
1:      rts
| spl0 lets every interrupt in.
spl0:
        move.w  %sr,%d0
        move.w  #0x2000,%sr
        rts
splx:
        move.w  %d0,%sr
        rts

| procedure idle: wait for an interrupt with every level let in.
        .globl  idle
idle:
        stop    #0x2000
        rts

| procedure halt: stop for good.
        .globl  halt
halt:
        stop    #0x2700
        bra.w   halt

| procedure mmuload(ctx: LongInt): load context ctx's 128 segment
| registers from the table at MMUTAB. Runs at MMUSAFE: in setup mode an
| instruction fetch with A14 clear would reach the boot ROM instead.
        .globl  mmuload
mmuload:
        jmp     MMUSAFE

mmuload_code:
        | The caller's interrupt mask comes back at the end.
        move.w  %sr,-(%sp)
        ori.w   #0x0700,%sr
        | Any access to these addresses sets or clears a context bit: bit 0 of
        | ctx is SEG1, bit 1 SEG2.
        btst    #0,%d0
        beq.s   1f
        tst.b   0xFCE00A
        bra.s   2f
1:      tst.b   0xFCE008
2:      btst    #1,%d0
        beq.s   3f
        tst.b   0xFCE00E
        bra.s   4f
3:      tst.b   0xFCE00C
4:      tst.b   SETUPON
        | 128 segments, 128 KB apart.
        movea.w #MMUTAB,%a0
        movea.l #0x8000,%a1
        move.w  #127,%d1
5:      move.w  (%a0)+,(%a1)            | SLIM at segment + $8000
        move.w  (%a0)+,8(%a1)           | SORG at segment + $8008
        adda.l  #0x20000,%a1
        dbra    %d1,5b
        tst.b   SETUPOFF
        move.w  (%sp)+,%sr
        rts
        .balign 2
mmuload_end:

| procedure setctx(ctx: LongInt): the context user accesses go through.
        .globl  setctx
setctx:
        btst    #0,%d0
        beq.s   1f
        tst.b   0xFCE00A
        bra.s   2f
1:      tst.b   0xFCE008
2:      btst    #1,%d0
        beq.s   3f
        tst.b   0xFCE00E
        rts
3:      tst.b   0xFCE00C
        rts

| procedure bcopy(src, dst: Pointer; n: LongInt) (a0, a1, d0): fast when
| both are even.
        .globl  bcopy
bcopy:
        | Choose the way to copy: longs only if both addresses are even, and
        | from the end if the areas could overlap upwards.
        tst.l   %d0
        beq.s   9f
        move.l  %a0,%d1
        btst    #0,%d1
        bne.s   5f
        move.l  %a1,%d1
        btst    #0,%d1
        bne.s   5f
        cmpa.l  %a1,%a0
        bcs.s   6f                      | dst above src: copy down from the end
        | 16 bytes a turn, then the rest one by one.
        move.l  %d0,%d1
        lsr.l   #4,%d1
        beq.s   2f
1:      move.l  (%a0)+,(%a1)+
        move.l  (%a0)+,(%a1)+
        move.l  (%a0)+,(%a1)+
        move.l  (%a0)+,(%a1)+
        subq.l  #1,%d1
        bne.s   1b
2:      and.w   #15,%d0
        bra.s   4f
3:      move.b  (%a0)+,(%a1)+
4:      dbra    %d0,3b
9:      rts
| An odd address: byte by byte.
5:      cmpa.l  %a1,%a0
        bcs.s   7f
        subq.l  #1,%d0
51:     move.b  (%a0)+,(%a1)+
        subq.l  #1,%d0
        bpl.s   51b
        rts
6:      adda.l  %d0,%a0                 | the odd tail first, so the
        adda.l  %d0,%a1                 | longs that follow stay even
        move.l  %d0,%d1
        lsr.l   #4,%d1
        and.w   #15,%d0
        bra.s   64f
63:     move.b  -(%a0),-(%a1)
64:     dbra    %d0,63b
        tst.l   %d1
        beq.s   9b
61:     move.l  -(%a0),-(%a1)
        move.l  -(%a0),-(%a1)
        move.l  -(%a0),-(%a1)
        move.l  -(%a0),-(%a1)
        subq.l  #1,%d1
        bne.s   61b
        rts
| The same from the end down.
7:      adda.l  %d0,%a0
        adda.l  %d0,%a1
        subq.l  #1,%d0
71:     move.b  -(%a0),-(%a1)
        subq.l  #1,%d0
        bpl.s   71b
        rts

| procedure bzero(p: Pointer; n: LongInt) (a0, d0)
        .globl  bzero
bzero:
        | Longs when the address is even, then the last few bytes.
        tst.l   %d0
        beq.s   3f
        move.l  %a0,%d1
        btst    #0,%d1
        bne.s   2f
        move.l  %d0,%d1
        lsr.l   #2,%d1
        beq.s   2f
1:      clr.l   (%a0)+
        subq.l  #1,%d1
        bne.s   1b
        and.l   #3,%d0
        beq.s   3f
2:      clr.b   (%a0)+
        subq.l  #1,%d0
        bne.s   2b
3:      rts

| procedure _haltproc: the Free Pascal RTL's exit; the kernel never exits.
        .globl  _haltproc
_haltproc:
        bra.w   halt

        | Filled in at start-up, and at each bus or address error.
        .data
        .globl  bootlabel, faultaddr, faultfc
bootlabel:  .long 0
faultaddr:  .long 0
faultfc:    .word 0

        | The start-up's stack; process 0 goes on using it.
        .bss
        .balign 4
bootstack:  .space 4096
bootstack_top:
