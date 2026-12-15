| m68kmath.s - 32-bit multiply, divide and remainder for the 68000, in
| place of Free Pascal's generic ones (a bit at a time: some 400
| instructions a multiply). These use MULU and DIVU, a few dozen
| cycles each. Linked into the kernel and into every program; the
| build weakens the RTL's own copies (objcopy -W) so these are taken.
| Free Pascal's register convention: arguments in d0, d1, the result in
| d0; d0-d1/a0-a1 may be changed. For a division d0 is the divisor and
| d1 the dividend. Dividing by zero takes the 68000's zero divide trap.
|
| Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).

        .text
        .globl  fpc_mul_dword, FPC_MUL_DWORD, fpc_mul_longint, FPC_MUL_LONGINT
fpc_mul_dword:
FPC_MUL_DWORD:
fpc_mul_longint:
FPC_MUL_LONGINT:
        move.l  %d2,%a0
        move.l  %d3,%a1
        move.w  %d0,%d2
        mulu    %d1,%d2         | al*bl
        move.l  %d0,%d3
        swap    %d3
        mulu    %d1,%d3         | ah*bl
        swap    %d1
        mulu    %d0,%d1         | bh*al
        add.w   %d1,%d3
        swap    %d3
        clr.w   %d3
        add.l   %d3,%d2
        move.l  %d2,%d0
        move.l  %a1,%d3
        move.l  %a0,%d2
        rts

| udiv: d1 / d0, unsigned: the quotient in d0, the remainder in d1
udiv:
        move.l  %d2,-(%sp)
        cmp.l   #0xFFFF,%d0
        bhi.s   2f
        move.l  %d1,%d2         | a 16-bit divisor: two DIVUs
        clr.w   %d2
        swap    %d2
        divu    %d0,%d2         | the high word: rem:quot
        move.l  %d2,%a0
        move.w  %d1,%d2
        divu    %d0,%d2         | the low word
        move.l  %a0,%d1
        swap    %d1
        move.w  %d2,%d1
        clr.w   %d2
        swap    %d2
        move.l  %d1,%d0
        move.l  %d2,%d1
        move.l  (%sp)+,%d2
        rts
2:      move.l  %d3,-(%sp)      | a bigger divisor: shift and subtract
        moveq   #0,%d2
        moveq   #31,%d3
3:      add.l   %d1,%d1
        addx.l  %d2,%d2
        bcs.s   4f
        cmp.l   %d0,%d2
        bcs.s   5f
4:      sub.l   %d0,%d2
        addq.l  #1,%d1
5:      dbra    %d3,3b
        move.l  %d1,%d0
        move.l  %d2,%d1
        move.l  (%sp)+,%d3
        move.l  (%sp)+,%d2
        rts

        .globl  fpc_div_dword, FPC_DIV_DWORD
fpc_div_dword:
FPC_DIV_DWORD:
        bra.s   udiv

        .globl  fpc_mod_dword, FPC_MOD_DWORD
fpc_mod_dword:
FPC_MOD_DWORD:
        bsr.s   udiv
        move.l  %d1,%d0
        rts

        .globl  fpc_div_longint, FPC_DIV_LONGINT
fpc_div_longint:
FPC_DIV_LONGINT:
        move.l  %d0,-(%sp)
        eor.l   %d1,(%sp)       | the quotient's sign
        tst.l   %d0
        bpl.s   1f
        neg.l   %d0
1:      tst.l   %d1
        bpl.s   2f
        neg.l   %d1
2:      bsr.s   udiv
        tst.l   (%sp)+
        bpl.s   3f
        neg.l   %d0
3:      rts

        .globl  fpc_mod_longint, FPC_MOD_LONGINT
fpc_mod_longint:
FPC_MOD_LONGINT:
        move.l  %d1,-(%sp)      | the remainder takes the dividend's sign
        tst.l   %d0
        bpl.s   1f
        neg.l   %d0
1:      tst.l   %d1
        bpl.s   2f
        neg.l   %d1
2:      bsr.s   udiv
        move.l  %d1,%d0
        tst.l   (%sp)+
        bpl.s   3f
        neg.l   %d0
3:      rts
