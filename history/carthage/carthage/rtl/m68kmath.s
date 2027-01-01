| m68kmath.s - 32-bit multiply, divide and remainder for the 68000, in
| place of Free Pascal's generic ones (a bit at a time: some 400
| instructions a multiply). These use MULU and DIVU, a few dozen
| cycles each. Linked into the kernel and into every program; the
| build weakens the RTL's own copies (objcopy -W) so these are taken.
| Free Pascal's register convention: arguments in d0, d1, the result in
| d0; d0-d1/a0-a1 may be changed. For a division d0 is the divisor and
| d1 the dividend. Dividing by zero takes the 68000's zero divide trap.
|
| Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).

        .text
        | The product's low 32 bits are the same for signed and unsigned
        | numbers, so one routine does for both. The compiler calls either
        | spelling, depending on the version.
        .globl  fpc_mul_dword, FPC_MUL_DWORD, fpc_mul_longint, FPC_MUL_LONGINT
fpc_mul_dword:
FPC_MUL_DWORD:
fpc_mul_longint:
FPC_MUL_LONGINT:
        | a0 and a1 are free, so d2 and d3 are saved there rather than on the
        | stack. With a = d0 and b = d1, each split into a high and a low
        | word: a*b = al*bl + 65536 * (ah*bl + al*bh). ah*bh would only add
        | above bit 31.
        move.l  %d2,%a0
        move.l  %d3,%a1
        move.w  %d0,%d2
        mulu    %d1,%d2         | al*bl
        move.l  %d0,%d3
        swap    %d3
        mulu    %d1,%d3         | ah*bl
        swap    %d1
        mulu    %d0,%d1         | bh*al
        | Only the low words of the two middle products count.
        add.w   %d1,%d3
        swap    %d3
        clr.w   %d3
        | Add them in the upper half, over al*bl.
        add.l   %d3,%d2
        move.l  %d2,%d0
        move.l  %a1,%d3
        move.l  %a0,%d2
        rts

| udiv: d1 / d0, unsigned: the quotient in d0, the remainder in d1
udiv:
        | DIVU divides 32 by 16 bits and gives 16 bits of quotient (low word)
        | and 16 of remainder (high word). It overflows when the quotient does
        | not fit, which these two steps cannot do.
        move.l  %d2,-(%sp)
        cmp.l   #0xFFFF,%d0
        bhi.s   2f
        | First the dividend's high word, with zeros above it.
        move.l  %d1,%d2         | a 16-bit divisor: two DIVUs
        clr.w   %d2
        swap    %d2
        divu    %d0,%d2         | the high word: rem:quot
        | Keep the first quotient for the end. The remainder stays in the high
        | word of d2 and the dividend's low word goes under it, as in long
        | division on paper.
        move.l  %d2,%a0
        move.w  %d1,%d2
        divu    %d0,%d2         | the low word
        | Put the two halves of the quotient together in d1.
        move.l  %a0,%d1
        swap    %d1
        move.w  %d2,%d1
        | The last remainder down to the low word.
        clr.w   %d2
        swap    %d2
        move.l  %d1,%d0                 | quotient
        move.l  %d2,%d1                 | remainder
        move.l  (%sp)+,%d2
        rts
| A divisor of 65536 or more makes the quotient at most 16 bits, but the 68000
| has no instruction for it. This is the plain way: 32 times, shift the
| dividend left into d2 and take the divisor off when it fits. The quotient's
| bits are shifted into the low end of d1 as the dividend's leave at the top.
2:      move.l  %d3,-(%sp)      | a bigger divisor: shift and subtract
        moveq   #0,%d2
        moveq   #31,%d3
3:      add.l   %d1,%d1
        addx.l  %d2,%d2
        | A carry out of d2 means that it certainly fits.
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
| The unsigned quotient and remainder.
fpc_div_dword:
FPC_DIV_DWORD:
        bra.s   udiv

        .globl  fpc_mod_dword, FPC_MOD_DWORD
fpc_mod_dword:
FPC_MOD_DWORD:
        bsr.s   udiv
        move.l  %d1,%d0                 | udiv leaves the remainder in d1
        rts

        .globl  fpc_div_longint, FPC_DIV_LONGINT
| Signed division: divide the absolute values, then set the sign. It rounds
| towards zero, as Pascal's div should.
fpc_div_longint:
FPC_DIV_LONGINT:
        move.l  %d0,-(%sp)
        | Bit 31 of the exclusive or is set when the signs differ.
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
| Signed remainder: -7 mod 2 is -1.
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
