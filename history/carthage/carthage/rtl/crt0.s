| crt0.s - start-up for Carthage programs: the stack exec builds is
| argc, argv[], NULL, envp[], NULL; the system unit's argc, argv and envp
| are set from it before the program's main (PASCALMAIN). Also the system
| call stub, the exit Free Pascal's RTL calls, and the trampoline a
| signal handler returns through.
|
| Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).

        .section .text.start,"ax"
        .globl  _start
| The link script puts this section first, and the kernel starts the program
| here with nothing in the registers.
_start:
        move.l  (%sp),%d0               | argc
        lea     4(%sp),%a0              | address of argv[0]
        move.l  %d0,operatingsystem_parameter_argc
        move.l  %a0,operatingsystem_parameter_argv
        | envp begins after argc pointers and the NULL: 4 * (argc + 1) bytes
        | on.
        addq.l  #1,%d0
        lsl.l   #2,%d0
        adda.l  %d0,%a0
        move.l  %a0,operatingsystem_parameter_envp
        | Units' initialization, then the program itself.
        jsr     PASCALMAIN
        | Reaching the end of the program is success.
        clr.l   operatingsystem_result
        bra.s   _haltproc

        .text
| function carthage_syscall(n, a1..a6: LongInt): LongInt; cdecl
| TRAP #0 with the number in d0; the kernel takes the arguments from the
| stack at sp+8. Carry set: d0 is the errno.
        .globl  carthage_syscall
| No stack frame is built, so on entry to the kernel the stack still holds the
| return address and then n and the arguments.
carthage_syscall:
        move.l  4(%sp),%d0
        trap    #0
        bcc.s   1f                      | carry clear: it worked
        | cunix.pas reads this variable as errno.
        move.l  %d0,carthage_errno
        moveq   #-1,%d0
1:      rts

| exit(ExitCode)
        .globl  _haltproc
_haltproc:
        | carthage_syscall(1, code): call 1 is exit.
        move.l  operatingsystem_result,-(%sp)
        pea     1.w
        jsr     carthage_syscall
1:      bra.s   1b                      | never reached

| Signal trampoline. The kernel enters with the stack holding the signal
| number and a pointer to the saved context, and a0 the handler.
        .globl  carthage_sigtramp
carthage_sigtramp:
        | Call the Pascal handler; its argument, the signal number, is on top.
        jsr     (%a0)
        | sigreturn(context), called by hand: the kernel wants the first
        | argument at sp+8, so two longwords go in front of it.
        move.l  4(%sp),-(%sp)
        clr.l   -(%sp)
        clr.l   -(%sp)
        moveq   #103,%d0                | sigreturn
        trap    #0
1:      bra.s   1b                      | never reached
