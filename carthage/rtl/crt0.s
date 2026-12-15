| crt0.s - start-up for Carthage programs: the stack exec builds is
| argc, argv[], NULL, envp[], NULL; the system unit's argc, argv and envp
| are set from it before the program's main (PASCALMAIN). Also the system
| call stub, the exit Free Pascal's RTL calls, and the trampoline a
| signal handler returns through.
|
| Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).

        .section .text.start,"ax"
        .globl  _start
_start:
        move.l  (%sp),%d0
        lea     4(%sp),%a0
        move.l  %d0,operatingsystem_parameter_argc
        move.l  %a0,operatingsystem_parameter_argv
        addq.l  #1,%d0
        lsl.l   #2,%d0
        adda.l  %d0,%a0
        move.l  %a0,operatingsystem_parameter_envp
        jsr     PASCALMAIN
        clr.l   operatingsystem_result
        bra.s   _haltproc

        .text
| function carthage_syscall(n, a1..a6: LongInt): LongInt; cdecl
| TRAP #0 with the number in d0; the kernel takes the arguments from the
| stack at sp+8. Carry set: d0 is the errno.
        .globl  carthage_syscall
carthage_syscall:
        move.l  4(%sp),%d0
        trap    #0
        bcc.s   1f
        move.l  %d0,carthage_errno
        moveq   #-1,%d0
1:      rts

| exit(ExitCode)
        .globl  _haltproc
_haltproc:
        move.l  operatingsystem_result,-(%sp)
        pea     1.w
        jsr     carthage_syscall
1:      bra.s   1b

| Signal trampoline. The kernel enters with the stack holding the signal
| number and a pointer to the saved context, and a0 the handler.
        .globl  carthage_sigtramp
carthage_sigtramp:
        jsr     (%a0)
        move.l  4(%sp),-(%sp)
        clr.l   -(%sp)
        clr.l   -(%sp)
        moveq   #103,%d0                | sigreturn
        trap    #0
1:      bra.s   1b
