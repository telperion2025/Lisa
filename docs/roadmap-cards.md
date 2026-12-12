# Theorised expansion cards: accelerator and colour graphics (M11)

Two cards that Apple never made for the Lisa, planned as a milestone
after the 1024-step roadmap ([roadmap-1024.md](roadmap-1024.md)). They
are kept out of the 1024 on purpose: that roadmap is the faithful Lisa,
and these cards are new hardware that only lisarun will have. Nothing
here changes how the stock Lisa 1, Lisa 2/5, Lisa 2/10 or Macintosh XL
behave; both cards are off unless a setting turns them on.

- **M11-Accel**: a faster CPU (68020 first, then 68030, then 68060)
  in front of the Lisa's own MMU and bus.
- **M11-Colour**: a colour frame buffer card in an expansion slot,
  modelled on the built-in video of the Quadra 700/900 (up to
  1152x870 with a 256-entry colour table), driving a second window
  like an external monitor.

Steps follow the same rule as the 1024: each is one bite, one commit,
independently checkable.

## What cpu_cabinet gives us

[cpu_cabinet](https://github.com/telperion2025/cpu_cabinet) holds the
CPU instruction sets, assemblers, disassemblers and emulation cores
extracted from SOPHIE BASIC, the same source `lisa_emu/` was
reorganised from (`lisa_emu/tools/asm_m68k.py` is an older copy of its
68k backend). What it has for these cards, as of its first commit
(`b31a712`):

| Piece | What it is | Use here |
|---|---|---|
| `cpu_cabinet.asm.m68k.Asm68k` | 68000-68060 assembler with model selectors (`68020`, `68030`, `68060`), 68881/2 FPU, 68851/030/040 MMU, MOVEC control registers, CACR/VBR, bit fields, CAS/CAS2, MOVE16 | assembles the cards' ROMs (frame shim, 060 trap handlers, declaration ROMs) and the test programs for each new instruction |
| `cpu_cabinet.asm.m68k.Emu68k` | interpreter for the whole 68000-68060 instruction set, with 030 and 040 MMU table walks and an FPU | reference semantics and known-answer oracle when the 68020+ instructions are added to `pascal/src/m68k.pas` |
| `cpu_cabinet.asm.disasm` | disassembler for every family it assembles | decoding 68020+ code in lockstep traces |
| `cpu_cabinet.cores.i8080` | the one complete core: bus object (`read_mem`, `write_mem`, `port_in`, `port_out`), cycle counted, proven by booting CP/M 2.2 | the pattern a full 68k core in cpu_cabinet would follow |

What it does not have, which shapes the plan:

- **No runtime reuse in lisarun.** cpu_cabinet is Python; lisarun's
  CPU is Free Pascal (`pascal/src/m68k.pas`, cycle-counted, with the
  68000 group 0 bus-error frame the Lisa OS needs). The accelerator
  grows that core. cpu_cabinet is the assembler, disassembler and
  oracle around it, the role Musashi already plays for the 68000.
- **Emu68k is a sandbox, not a machine core.** It runs from a flat
  `bytearray` and returns D0; it has no interrupts, no bus errors or
  stack-frame formats (TRAP pushes a 68000-style frame with no format
  word, divide by zero raises a Python error), no cycle counts, and its
  FPU works in host doubles, not 80-bit extended. It answers "what does
  this instruction compute", not "what does the 68020 do on a fault".
- **The 68060 selector is too permissive.** It gates instructions newer
  than the model but does not reject the ones the 060 dropped: MOVEP,
  CAS2, CHK2/CMP2 and 64-bit MULU.L/DIVU.L all assemble for `68060`
  (checked). The 060 traps those to software, so the card's ROM needs
  that list exact.
- **No graphics.** Nothing in cpu_cabinet covers frame buffers or
  palettes; M11-Colour is new code in lisarun.

## The Lisa constraints

- **The CPU sits behind the Lisa MMU.** Every address the 68000 puts
  out goes through the Lisa's segment MMU (SORG/SLIM, four contexts,
  `pascal/src/lisammu.pas`). A faster CPU keeps that: it drives a
  24-bit address into the same MMU, so 32-bit addresses wrap to 24 bits
  and the 030/060 on-chip MMU stays off. Lisa programs that keep flags
  in the top byte of a pointer keep working.
- **The Lisa OS depends on the 68000 bus-error frame.** Its MMU faults
  (stack growth, missing segments) and the boot ROM's slot probe
  (RDSLOTS finds an empty slot by its bus error) read the 68000 group 0
  frame. The 68020/030 push format $A/$B frames, the 060 a format $4
  frame. The accelerator therefore carries a ROM shim on vectors 2 and
  3 that turns the new frame into the 68000 one for the Lisa OS
  handler and resumes the 68020 way afterwards. Whether that is enough
  for every Lisa OS fault path is the first thing to find out, from the
  Lisa OS source (M0 source map).
- **MOVE from SR is privileged from the 68010 on.** User code that
  reads SR traps; the shim emulates it, as Mac accelerators did.
- **Speed-sensitive code.** lisarun's `turbo` speed already runs the
  68000 as fast as the host allows, so an accelerator is about the
  instruction set (32-bit multiply and divide, bit fields, an FPU,
  caches) and a faithful "faster Lisa", not raw speed. Floppy and
  ProFile timing come from the 6504 controller and the VIAs, which
  stay on their own clocks.
- **Slot space is small.** Each expansion slot answers in 16 KB of I/O
  space ($FC0000 + $4000 x slot). A 1152x870 frame at 8 bits is about
  1 MB, so the colour card uses a bank window plus a small command
  engine rather than a flat frame buffer.
- **No Colour QuickDraw on the Lisa.** Colour QuickDraw lives in Mac II
  and Quadra ROMs. The Lisa Office System, the Workshop and MacWorks
  draw in black and white on the built-in screen and never see the
  card. Only programs written for it draw in colour, through our own
  drawing unit.

## M11-Accel (accelerator, 30 steps)

68020 first: it has the 32-bit instruction set and the frame formats
that the 030 and 060 build on, and no on-chip MMU to keep switched off.

1. [ ] Accel: read the Lisa OS bus-error, address-error and MMU-fault handlers in the source; list every place that reads the 68000 frame
2. [ ] Accel: read the boot ROM's RDSLOTS and memory sizing for bus-error assumptions
3. [ ] Accel: decide the card's place (replaces the CPU board, in front of the Lisa MMU) and the setting (`cpu = 68000|68020|68030|68060`, `cpu-clock`), and record why
4. [ ] Accel: vendor cpu_cabinet as the assembler and oracle for 68020+ tests (pinned commit, not a runtime dependency)
5. [ ] Accel: m68k.pas model switch; `cpu = 68000` stays byte-for-byte the current core (all existing CPU and boot tests pass)
6. [ ] Accel: 68010 base: VBR, MOVEC, MOVES, privileged MOVE from SR, RTD, BKPT, format word on every frame
7. [ ] Accel: 68020 addressing modes (scaled index, full extension word, memory indirect)
8. [ ] Accel: 68020 32-bit MULx.L/DIVx.L, EXTB.L, CHK.L, LINK.L, TRAPcc, CHK2/CMP2, CAS/CAS2, PACK/UNPK
9. [ ] Accel: 68020 bit fields (BFTST..BFINS)
10. [ ] Accel: 68020 frame formats $0, $1, $2, $9, $A, $B; master and interrupt stacks
11. [ ] Accel: 68020 instruction cache (256 bytes) with CACR/CAAR, flushed on Lisa MMU context changes
12. [ ] Accel: known-answer tests for each new family, assembled with cpu_cabinet and checked against Emu68k and Musashi
13. [ ] Accel: lockstep traces against Musashi in 68020 mode, decoded with cpu_cabinet's disassembler
14. [ ] Accel: 68020 cycle table (cache hit and miss) for `speed = cycles`
15. [ ] Accel: card ROM: the vector 2/3 shim turns format $A/$B into the 68000 group 0 frame for the Lisa OS handler
16. [ ] Accel: card ROM: the shim resumes the faulting instruction after the Lisa OS handler returns
17. [ ] Accel: card ROM: emulates user-mode MOVE from SR
18. [ ] Accel: card ROM is assembled from source in the repo by `make`, with the cpu_cabinet assembler
19. [ ] Accel: boot ROM self-test, slot scan and Office System 3.0 boot to the desktop with a 68020
20. [ ] Accel: Workshop, LisaWrite, LisaCalc and LisaDraw run with a 68020
21. [ ] Accel: Xenix and Lisa BSD boot with a 68020 (once M9 is done)
22. [ ] Accel: 68881/68882 FPU as a coprocessor on the card (F-line), 80-bit extended, FSAVE/FRESTORE frames
23. [ ] Accel: 68030: data cache, burst fill, on-chip MMU present but held off (TC E=0); PMOVE to TC traps to the shim
24. [ ] Accel: 68030 known-answer and lockstep tests; Office System boots with a 68030
25. [ ] Accel: cpu_cabinet change: the `68060` selector rejects MOVEP, CAS2, CHK2/CMP2, 64-bit MUL/DIV (upstream PR)
26. [ ] Accel: 68060 core: no MOVEP/CAS2/CHK2/64-bit MUL/DIV (unimplemented-integer trap, vector 61), format $4 access-fault frame, store buffer, branch cache
27. [ ] Accel: card ROM: unimplemented-integer handler (MOVEP is the one Lisa drivers are most likely to use) and unimplemented-FPU handler
28. [ ] Accel: Office System boots and runs its applications with a 68060
29. [ ] Accel: speed table in the worklog: Lisa, 68020, 68030, 68060 at their clocks, and turbo, on the same Office System tasks
30. [ ] Docs: accelerator section in settings.md and README, with screenshots

## M11-Colour (colour graphics card, 28 steps)

31. [ ] Colour: pick the model (Quadra 700/900 built-in video) and record the modes: 640x480, 832x624, 1024x768, 1152x870 at 1, 2, 4 and 8 bits per pixel
32. [ ] Colour: slot layout: 4 KB declaration ROM (read by RDSLOTS like the parallel card), 4 KB registers, 8 KB bank window onto 1 MB of video RAM
33. [ ] Colour: card class beside TParallelCard in lisaio.pas, any of slots 1-3, interrupt at the slot's level
34. [ ] Colour: settings `colour-card-slot` and `colour-card-mode`; off by default; Lisa models unchanged without it
35. [ ] Colour: video RAM, bank register, base and stride registers
36. [ ] Colour: 256-entry 24-bit colour table, written through an index and three data writes
37. [ ] Colour: vertical blank interrupt, maskable
38. [ ] Colour: second SDL window shows the card's screen, like an external monitor; the Lisa's own screen stays in the first
39. [ ] Colour: window scaling and screenshots for the card's screen
40. [ ] Colour: command engine: rectangle fill
41. [ ] Colour: command engine: copy rectangle (overlapping, either direction)
42. [ ] Colour: command engine: expand a 1-bit pattern or glyph into colour (for text and Lisa patterns)
43. [ ] Colour: command engine: line
44. [ ] Colour: command engine runs at a fixed pixel rate in `speed = cycles`, instantly in turbo
45. [ ] Colour: unit tests for every register and command
46. [ ] Colour: declaration ROM assembled from source with the cpu_cabinet assembler
47. [ ] Colour: test pattern program on a Workshop disk draws all modes and the colour table
48. [ ] Drawing unit: Pascal unit for Workshop programs: open the card, set mode, set colours
49. [ ] Drawing unit: rectangles, lines, copy, text from Lisa fonts, through the command engine
50. [ ] Drawing unit: falls back to black and white on the Lisa screen when no card is present
51. [ ] Drawing unit: off-screen pictures in video RAM and copying them to the screen
52. [ ] Colour: a colour paint program written with the drawing unit, as the card's first real user
53. [ ] Colour: a colour slide show of PICT-like images, to exercise copy speed
54. [ ] Colour: the card and the Dual Parallel Port card work together in different slots
55. [ ] Colour: the card works with every CPU in M11-Accel
56. [ ] Colour: the card survives power off and on, and soft power through COPS
57. [ ] Docs: colour card section in settings.md and README, with screenshots
58. [ ] Docs: drawing unit reference for Workshop programmers

## Order

Start with M11-Colour steps 31-47: they need no CPU change and give the
new native programs something to draw on. M11-Accel steps 1-3 (reading
the Lisa OS fault handlers) can run alongside, since they decide
whether the shim approach works before any core work starts. The 68060
comes last; it needs the most ROM support and gives the least over the
68030 on a machine whose software never uses its FPU.

## Out of scope

- Colour QuickDraw, Mac II ROMs, and colour in MacWorks (MacWorks Plus
  is built on the Mac Plus ROM, which has no colour).
- Turning on the 030/060 on-chip MMU in place of the Lisa MMU.
- More than 2 MB of Lisa RAM (the Lisa MMU's physical limit).
