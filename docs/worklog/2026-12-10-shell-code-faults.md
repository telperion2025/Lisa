# 2026-12-10 — Why the OS shut down, and the Workshop installer on screen

After the floppy controller (`2026-12-10-floppy-controller.md`) the
Workshop 3.0 boot mounted the disk and then shut the machine down at about
9.5M steps. This entry finds why and fixes it. With the fix, the boot gets
to the Workshop's installer dialog (`2026-12-10-workshop-installer.png`)
by 15M steps.

## Tracing it

`lisarun --exceptions` (new) prints every bus error and every exception
other than interrupts and TRAPs. Before the fix it showed one illegal
instruction, at step 6,114,843 in user mode at $305210. The code there was
all zeros. Going back through the trace:

- The OS starts the shell process (`Root` in `OS/source-PMSPROCS.TEXT`
  makes a process from `SYSTEM.SHELL`) with an RTE to a trampoline at
  $F7FFFA, `JMP $30513C`, the shell's entry point.
- Segment $18 ($300000-$31FFFF) of the shell's MMU context is invalid: the
  code is not loaded yet.
- The MMU was in its bring-up mode (`Bringup`, set in `machine.pas`), in
  which an invalid segment passes the access through instead of raising a
  bus error. So the jump landed in empty memory, the shell ran through
  zeros to an illegal instruction and was terminated.
- The root process got the shell's termination event, with no restart
  code, and shut the system down (`FS_Shutdown`, then `GiveUpGhost`, which
  is where the $89 to the floppy controller comes from).

## Why a bus error matters here

The Lisa OS loads code segments only when they are used. An absent segment
is marked invalid in the MMU; jumping into it gives a bus error; the OS's
bus error handler (`BUS_ERR` in `OS/SOURCE-EXCEPASM.TEXT`) checks that the
fault is a code fault, has the memory manager read the segment from the
disk, and restarts the jump.

## What changed

1. **The MMU faults on invalid segments** whenever the floppy controller is
   in use. The pass-through stays only with `--no-fdc`, which matches the
   Python reference for lockstep.
2. **The bus error frame for a fault at a jump target** now matches what
   the OS handler expects [C, from that handler]. On a 68000 the fault is
   taken before the jump finishes: the instruction register still holds
   the jump, a JSR has not pushed its return address, and the pushed PC is
   a fixed distance past the jump. The handler backs it up by 2 for RTS,
   JMP abs.L, JMP (An) and JSR (An), by 4 for JSR d16(An) and by 6 for
   JSR abs.L (and moves USP back by 4 after RTS; for RTE it uses the access
   address). In this core the jump has already run when the next opcode
   fetch faults, so `BusError` (m68k.pas) now pushes the jump's address
   plus that distance and undoes a JSR's push. The function code is
   unchanged [TBD: program space for fetches].

The first attempt with only change 1 showed why change 2 is needed: the
OS backed the PC up by 2 from the target itself and faulted again at
$30513A, then at 0.

## Result

    build/lisarun --steps 300000000 --screen /tmp/s.pbm

- By 15M steps there are code faults in 20 segments ($11-$18, $1E, $1F,
  $20, $26, $41, $43-$45, $49, $4E, $4F, $60), each loaded from the disk.
  Each address faults twice, some 25K-250K steps apart, before the jump
  succeeds; whether the OS does that on the hardware too is not known
  [TBD].
- 693 sectors read, 28 written, no disk errors.
- By 15M steps the screen shows the Workshop Pascal System 3.0 installer:
  "This micro diskette is used to repair the Lisa Workshop Pascal System
  startup disk and to install the startup software", with Finished,
  Repair, Install and Restore buttons. The OS then idles waiting for input
  (PC $221DBE).

That is the right screen for this disk: Workshop disk 1 is the
installation disk for a hard-disk system, not a working Workshop.

## Checks

`make test` passes (260,000 Musashi vectors, fdctest, 235 Python tests).
`make lockstep` (with `--no-fdc`) still matches for 8,000,000 steps.

## Next

1. Mouse and keyboard through the COPS, so the buttons can be clicked.
   The COPS boot-forcing hooks would go at the same time.
2. A ProFile hard disk image, so the installer has somewhere to install
   the Workshop, and a boot from it.
3. Real 68000 cycle timing, and the function code in bus error frames.
