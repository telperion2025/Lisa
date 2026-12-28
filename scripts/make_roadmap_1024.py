#!/usr/bin/env python3
"""Generate docs/roadmap-1024.md: the Lisa emulator roadmap (M0-M10)
divided into exactly 1024 bite-sized, checkable steps, per the house
doctrine of one meaningful bite per commit.

Run:  python3 scripts/make_roadmap_1024.py   (writes docs/roadmap-1024.md)
The script asserts the output is exactly 1024 numbered steps.
"""

STEPS = []  # (milestone, text)


def add(m, items):
    """Adds steps to the area m, in the order they are listed."""
    for it in items:
        STEPS.append((m, it))


# ---------------------------------------------------------------
# A. M0 closure (16)
# ---------------------------------------------------------------
add("M0-closure", [
    "Verify SORG/SLIM register encodings against the RM248 boot ROM listing",
    "Verify MMU fault vector + status register format from RM248",
    "Verify video stride/latch/page-register details from RM248",
    "Obtain CHM Lisa OS 3.1 source locally (read-only, never committed)",
    "Map Lisa OS boot unit -> hardware register touches in notes",
    "Map Lisa OS MMU setup -> SORG/SLIM encodings in notes",
    "Map Sony floppy driver -> sector layout constants in notes",
    "Map Twiggy driver -> command set in notes",
    "Map Profile/Widget driver -> parallel-port protocol in notes",
    "Run scripts/fetch-resources.sh on the dev machine",
    "Collect binary ROM dumps (boot ROM + I/O ROM) into images/roms/",
    "Record MD5s of all ROM/disk images in docs/checksums.md",
    "Build LisaEm locally as the differential runner",
    "Verify granny-smith boots Lisa OS as second differential runner",
    "Clear open questions Q1-Q8 or reassign them to owning milestones",
    "Final M0 review + push of hardware-notes updates",
])

# ---------------------------------------------------------------
# B. M1 part 1: CPU known-answer suite
# ---------------------------------------------------------------
# The families of 68000 instructions. Each becomes one known-answer test step.
fams = [
    "MOVE (register to register)", "MOVE (immediate to data register)",
    "MOVE (quick forms)", "MOVEA", "MOVE to/from CCR", "MOVE to/from SR",
    "MOVE USP", "MOVEP", "MOVEM (register to memory)", "MOVEM (memory to register)",
    "ADD", "ADDA", "ADDX", "ADDQ", "SUB", "SUBA", "SUBX", "SUBQ",
    "AND", "OR", "EOR", "NOT", "NEG", "NEGX", "CLR", "CMP", "CMPA", "CMPI", "CMPM",
    "MULU", "MULS", "DIVU", "DIVS", "EXT", "EXG",
    "ASL/ASR (register)", "ASL/ASR (memory)", "LSL/LSR (register)", "LSL/LSR (memory)",
    "ROL/ROR (register)", "ROL/ROR (memory)", "ROXL/ROXR (register)", "ROXL/ROXR (memory)",
    "BCHG", "BCLR", "BSET", "BTST (register)", "BTST (immediate)",
    "ABCD", "SBCD", "NBCD", "PACK/UNPK (verify model gate)",
    "LEA", "PEA", "LINK", "UNLK", "CHK",
    "Bcc (taken)", "Bcc (not taken)", "BSR", "DBcc (branch taken)",
    "DBcc (loop exit)", "DBcc (fall through)", "Scc (true)", "Scc (false)",
    "JMP", "JSR", "RTS", "RTE", "RTR",
    "TAS", "TST", "TRAP", "TRAPV", "STOP", "RESET", "ILLEGAL", "NOP",
    "ANDI/EORI/ORI to CCR", "ANDI/EORI/ORI to SR", "ANDI/EORI/ORI to byte",
    "MOVE immediate to memory", "ADD/SUB/CMP immediate memory forms",
    "EXG address/data variants", "flag rules sweep (X/C/V/N/Z) arithmetic",
    "flag rules sweep for logical ops", "byte-order verification (big-endian)",
    "trace-mode (T-bit) exception",
]
# The addressing modes that a MOVE can read from.
modes = ["Dn", "An", "(An)", "(An)+", "-(An)", "(d16,An)", "(d8,An,Xn)",
         "xxx.W", "xxx.L", "#imm", "(d16,PC)", "(d8,PC,Xn)"]
# The exceptions and interrupts.
excs = [
    "Exception: address error", "Exception: illegal instruction",
    "Exception: divide by zero", "Exception: CHK trap", "Exception: TRAPV",
    "Exception: privilege violation", "Exception: trace",
    "Interrupt autovectors priority levels 1-7",
    "SR supervisor-bit transitions", "SR interrupt-mask changes",
    "Exception stack frame layout", "USP/SSP switching",
    "PC wrap at 16MB for PC-relative", "Reset vector SSP/PC load",
]
# Put the processor's steps together: families, all pairs of source and
# destination, exceptions, and the work around them.
m1_cpu = (["KAT: instruction family - %s" % f for f in fams]
          + ["KAT: EA matrix MOVE.W %s -> %s" % (s, d)
             for s in modes for d in ("Dn", "An", "(An)", "(An)+", "-(An)", "(d16,An)", "xxx.W")]
          + ["KAT: exception/int - %s" % e for e in excs]
          + ["KAT pipeline pass %d: rerun full suite, fix fallout" % i for i in (2, 3)]
          + [
    "Assembler: verify Asm68k encodes every KAT fixture (cross-check)",
    "Assembler: model-gate tests (68010+ opcodes rejected on 68000)",
    "Disassembler: round-trip every KAT fixture through disassemble_68k",
    "Disassembler: negative tests (unknown opcodes -> .byte fallback)",
    "Fuzz: random opcode words through the emulator never crash",
    "Fuzz: random opcode words through the disassembler never crash",
    "Perf: baseline instructions/sec benchmark for Emu68k",
    "Perf: profile the decode loop, record hot spots",
    "Docs: tests/README explaining the KAT fixture format",
    "Docs: M1 CPU coverage summary in docs/",
    "Review: core/cpu.py against the 68000 PRM",
    "Review: tools/asm_m68k.py encoder tables",
    "Review: tools/disasm.py decoder chain",
    "CI: single entry point to run all tests",
    "Style: lint pass over lisa_emu/",
    "Docs: refresh machine.py confidence marks after CPU verification",
    "Docs: update campaign progress tracker (CPU done)",
    "Checkpoint: commit+push+byte-verify after KAT suite lands",
    "Checkpoint: commit+push+byte-verify after exception suite lands",
    "Drill: sandbox-rebuild from GitHub main proves repo is durable state",
])
add("M1-CPU", m1_cpu)

# ---------------------------------------------------------------
# C. M1 part 2: the Lisa MMU
# ---------------------------------------------------------------
# The parts of the memory management unit, and then one step for each of its
# 128 segments.
mmu_impl = [
    "Design lisa_mmu.py interface: install behind Emu68k._translate",
    "Model the 128-segment table (SORG/SLIM arrays)",
    "Implement SORG origin translation",
    "Implement SLIM limit check",
    "Implement segment validity bit",
    "Implement supervisor/user address-space control",
    "Implement segment fault -> 68000 interrupt path",
    "Model the MMU status register",
    "Model the map RAM (the MMU's own register RAM: 4 contexts x 128 SORG/SLIM pairs)",
    "Implement map-read/map-write instructions or I/O access per RM248",
    "Verify encoding decisions against RM248.B.TEXT boot source",
    "Verify encoding decisions against RM248.E.TEXT",
    "Verify encoding decisions against RM248.G.TEXT",
    "Verify encoding decisions against RM248.K.TEXT",
    "Verify encoding decisions against RM248.M.TEXT",
    "Verify encoding decisions against RM248.S.TEXT",
    "Cross-check with the Lisa OS MMU setup source",
    "Unit: SORG base + offset computation",
    "Unit: SLIM fault on overrun access",
    "Unit: invalid segment access faults",
    "Unit: supervisor-only segment faults in user mode",
    "Unit: contiguous segment chain covers full 16MB logical space",
    "Unit: segment identity map (SORG=segment base)",
    "Integration: run KAT suite translated through identity maps",
    "Integration: run KAT suite with scrambled maps, verify data lands right",
    "Differential: compare translated fetches against LisaEm traces",
    "Doc: lisa_mmu.py module docstring with the RM248 references",
    "Doc: hardware-notes Q1 answered and closed",
    "Perf: MMU lookup cost benchmark (dict vs array maps)",
    "Checkpoint: commit+push+byte-verify after MMU lands",
]
add("M1-MMU", mmu_impl + ["MMU segment sweep test: segment %d map/fault" % s
                          for s in range(128)])
add("M1-wrap", [
    "M1 acceptance: full CPU+MMU suite green",
    "M1 acceptance: MMU-enabled KAT suite green",
    "M1 docs: design-spec section 4/8 confidence marks upgraded",
    "M1 checkpoint: commit+push+byte-verify",
])

# ---------------------------------------------------------------
# D. M2: frame zero (96)
# ---------------------------------------------------------------
add("M2", [
    "Scheduler: design the 5 MHz master cycle counter API",
    "Scheduler: CPU timeslice budget wiring",
    "Scheduler: video refresh event at line rate",
    "Scheduler: peripheral tick framework",
    "Video: model the frame buffer region in the physical bus",
    "Video: implement the real scanline stride/padding",
    "Video: implement the video page register",
    "Video: implement the video latch",
    "Video: renderer to host window (SDL or tkinter blit)",
    "Video: 1bpp -> host pixels fast path",
    "Video: palette/inverse video handling",
    "Video: timing: 60Hz refresh driven from scheduler",
    "Video: Mac XL square-pixel mode stub (off by default)",
    "ROM: load boot ROM image into the physical bus",
    "ROM: checksum/size validation at load",
    "ROM: Lisa 1 vs Lisa 2 boot ROM variant selection",
    "Boot: reset vector entry, first fetch trace",
    "Boot: trace ROM execution with debug console",
    "Boot: pass the ROM RAM test stage",
    "Boot: pass the RAM address uniqueness test",
    "Boot: pass the video circuitry test",
    "Boot: reach the first screen writes",
    "Boot: reach the device bootstrap stage",
    "Debug: trace console MVP wrapping disassemble_68k",
    "Debug: breakpoints",
    "Debug: memory dump + MMU map dump",
    "Debug: register view",
    "Debug: step/run/stop controls",
    "Debug: save/restore machine state",
    "IO: 6504 core selection (write or port a 6502-family core)",
    "IO: I/O ROM loading",
    "IO: 6522 VIA model (timers, ports, control lines)",
    "IO: keyboard stub feeding the VIA",
    "IO: mouse stub feeding the VIA",
    "IO: software power-on/off and floppy-eject lines stubbed",
    "Integration: ROM POST completes against stubbed IO board",
    "Integration: video RAM visible on host display during POST",
    "Differential: ROM POST traces vs LisaEm",
    "Docs: M2 hardware-notes updates (Q2, Q6 partially)",
    "Docs: design-spec M2 checklist ticked",
    "Checkpoint: commit+push+byte-verify",
    "Perf: frame-zero time budget profile",
    "Regression: automated ROM-POST script",
    "Regression: automated video-screenshot comparison",
] + ["M2 VIA unit: %s" % u for u in (
    "port A reads", "port B reads", "port A writes", "port B writes",
    "data direction registers", "timer 1 free-run", "timer 1 one-shot",
    "timer 2 counting", "timer interrupts", "CA1/CA2 handshake",
    "CB1/CB2 handshake", "shift register", "IFR flag set/clear",
    "IER enable/disable", "peripheral control register", "aux control register",
)] + ["M2 scheduler unit: %s" % u for u in (
    "cycle budget accounting", "event ordering determinism",
    "refresh event rate", "idle catch-up behavior",
    "long-run stability (1M cycles)", "reset mid-run",
    "two-CPU interleave sanity", "clock ratio 10:1 (E clock)",
)] + ["M2 video unit: %s" % u for u in (
    "stride math", "page register switch", "latch behaviour",
    "clear screen", "inverse video", "full-frame write",
    "partial-line writes", "refresh vs mid-frame writes",
)] + ["M2 boot trace: record first %d ROM PC addresses" % i for i in (16, 32, 64, 128, 256)]
+ ["M2 checkpoint: interim push %d" % i for i in (1, 2, 3, 4, 5, 6)])

# ---------------------------------------------------------------
# E. M3: Sony floppy boot (144)
# ---------------------------------------------------------------
# The disks that should start, one step each.
tosec = [
    "Lisa Office System (1984) Disk 1 of 5",
    "Lisa Office System (1984) Disk 2 of 5",
    "Lisa Office System (1984) Disk 3 of 5",
    "Lisa Office System (1984) Disk 4 of 5",
    "Lisa Office System (1984) Disk 5 of 5",
    "Lisa Office System (1984) Disk 1 of 5 (alt mastering)",
    "Lisa Office System (1984) Disk 2 of 5 (alt mastering)",
    "Lisa Office System (1984) Disk 3 of 5 (alt mastering)",
    "Lisa Office System (1984) Disk 4 of 5 (alt mastering)",
    "Lisa Office System (1984) Disk 5 of 5 (alt mastering)",
    "Lisa WorkShop (1984) Disk 1 of 9",
    "Lisa WorkShop (1984) Disk 2 of 9",
    "Lisa WorkShop (1984) Disk 3 of 9",
    "Lisa WorkShop (1984) Disk 4 of 9",
    "Lisa WorkShop (1984) Disk 5 of 9",
    "Lisa WorkShop (1984) Disk 6 of 9",
    "Lisa WorkShop (1984) Disk 7 of 9",
    "Lisa WorkShop (1984) Disk 8 of 9",
    "Lisa WorkShop (1984) Disk 9 of 9",
    "LisaWrite (1984) Disk 1 of 2", "LisaWrite (1984) Disk 2 of 2",
    "LisaCalc (1984)", "LisaDraw (1984)", "LisaGraph (1984)",
    "LisaProject (1984)", "LisaList (1984)", "LisaTerminal (1984)",
    "LisaTest (1984) Disk 1 of 2", "LisaTest (1984) Disk 2 of 2",
    "LisaGuide (1984)",
    "Boot block comparison across Office System disk 1s",
    "Boot block comparison across Workshop disk 1",
]
add("M3", [
    "Sony: fix 400KB sector/track layout constants from OS driver",
    "Sony: implement DC42 image parser",
    "Sony: implement raw image reader",
    "Sony: implement GCR decode",
    "Sony: implement GCR encode (for write tests)",
    "Sony: sector addressing model",
    "Sony: implement IWM-style read/write handshakes at sector level",
    "Sony: verify read path against LisaEm on identical image",
    "Sony: verify write path round-trips",
    "Sony: media-write-protect handling",
    "Sony: motor-on timing behaviour",
    "Sony: eject signal handling",
    "Boot: boot block load from Sony image",
    "Boot: boot block hands off to Lisa OS loader",
    "Boot: Lisa OS kernel start trace",
    "Boot: kernel builds MMU maps (watch SORG/SLIM writes!)",
    "Boot: kernel probes IO board",
    "Boot: reach Workshop boot prompt",
    "Boot: Workshop accepts a command",
    "Debug: add MMU map-diff view (pre vs post kernel init)",
    "Debug: add floppy trace mode",
    "Perf: floppy read speed budget",
    "Docs: M3 notes (Q3 closed)",
    "Checkpoint: commit+push+byte-verify after first boot block read",
    "Checkpoint: commit+push+byte-verify after Workshop prompt reached",
    "Regression: automated boot-to-Workshop script",
] + ["M3 boot test: %s" % d for d in tosec]
+ ["M3 differential: trace comparison of boot pass %d vs LisaEm" % i for i in (1, 2, 3)]
+ ["M3 unit: GCR codec vectors %d" % i for i in range(1, 9)]
+ ["M3 unit: DC42 header fields %d" % i for i in range(1, 9)]
+ ["M3 unit: sector map consistency %d" % i for i in range(1, 9)]
+ ["M3 unit: image write-back integrity %d" % i for i in range(1, 9)]
+ ["M3 checkpoint: interim push %d" % i for i in (1, 2, 3, 4, 5, 6, 7, 8)])

# ---------------------------------------------------------------
# F. M4: Profile/Widget + Office System (144)
# ---------------------------------------------------------------
# The applications of the Office System, each started, used and left.
apps = ["LisaWrite", "LisaCalc", "LisaDraw", "LisaGraph", "LisaProject",
        "LisaList", "LisaTerminal"]
add("M4", [
    "Profile: fix parallel-port command protocol from OS driver",
    "Profile: implement command decode",
    "Profile: implement read sectors",
    "Profile: implement write sectors",
    "Profile: implement status commands",
    "Profile: 5MB raw image format",
    "Profile: mount/attach plumbing in machine.py",
    "Widget: differences from Profile documented",
    "Widget: implement command deltas",
    "Widget: 10MB image, internal-drive wiring in Lisa 2/10 model",
    "Widget: error 84 path modelled (known failure mode)",
    "Harddisk: cold-format path study from OS source",
    "Harddisk: DC42 hard-disk images accepted",
    "Boot: Office System 1 boots with Profile mounted",
    "Boot: Office System reaches the desktop",
    "Desktop: mouse moves pointer",
    "Desktop: menus open and select",
    "Desktop: document create via menu",
    "Desktop: Environments window (Office System and Workshop on one hard disk)",
    "Desktop: shutdown/reboot cycle works",
    "Kernel: task-switching behaviour sanity (two apps)",
    "Kernel: memory-relocation sanity under MMU (with maps observed)",
    "Perf: desktop interactivity budget",
    "Docs: M4 notes (Q5 closed)",
    "Checkpoint: commit+push+byte-verify after Profile read works",
    "Checkpoint: commit+push+byte-verify after desktop reached",
    "Regression: automated boot-to-desktop script",
] + ["M4 app launch: %s" % a for a in apps]
+ ["M4 app exercise: %s - create and save document" % a for a in apps]
+ ["M4 app exercise: %s - reopen saved document" % a for a in apps]
+ ["M4 app exercise: %s - quit cleanly" % a for a in apps]
+ ["M4 Workshop: disk %d boots" % i for i in range(1, 10)]
+ ["M4 unit: Profile command %d" % i for i in range(1, 13)]
+ ["M4 unit: Widget command %d" % i for i in range(1, 13)]
+ ["M4 unit: harddisk image integrity %d" % i for i in range(1, 13)]
+ ["M4 differential: desktop session trace vs LisaEm, pass %d" % i for i in (1, 2, 3)]
+ ["M4 checkpoint: interim push %d" % i for i in (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12)])

# ---------------------------------------------------------------
# G. M5: Lisa 1 + Twiggy (128)
# ---------------------------------------------------------------
add("M5", [
    "Twiggy: fix command set from OS driver source",
    "Twiggy: implement command decode",
    "Twiggy: implement read/write sector paths",
    "Twiggy: implement dual-drive selection (2 drives)",
    "Twiggy: implement media format model (871KB)",
    "Twiggy: implement bit-level timing behaviours",
    "Twiggy: verify first reads against LisaEm (Twiggy support)",
    "Twiggy: verify writes",
    "Lisa 1: boot ROM variant selection in machine.py",
    "Lisa 1: I/O ROM variant wiring",
    "Lisa 1: dual Twiggy MachineModel already set - verify against LisaFAQ",
    "Lisa 1: source Twiggy-mastered Lisa 1 disk images (rare media)",
    "Lisa 1: source Lisa OS 1.x-era software",
    "Lisa 1: boot block from Twiggy media",
    "Lisa 1: Lisa OS boot from Twiggy",
    "Lisa 1: Lisa 1-to-Lisa 2 upgrade path emulation (ROM swap)",
    "Differential: Twiggy traces vs LisaEm, pass 1",
    "Differential: Twiggy traces vs LisaEm, pass 2",
    "Perf: Twiggy timing budget",
    "Docs: M5 notes (Q4 closed)",
    "Checkpoint: commit+push+byte-verify after Twiggy reads work",
    "Checkpoint: commit+push+byte-verify after Lisa 1 boot",
    "Regression: automated Lisa 1 boot script",
] + ["M5 Twiggy unit: sector %d read/verify" % i for i in range(1, 33)]
+ ["M5 Twiggy unit: command %d" % i for i in range(1, 33)]
+ ["M5 Lisa1 unit: drive %d select behavior" % i for i in (1, 2)]
+ ["M5 Lisa1 unit: ROM variant %d loads" % i for i in (1, 2, 3)]
+ ["M5 checkpoint: interim push %d" % i for i in range(1, 7)])

# ---------------------------------------------------------------
# H. M6: polish (88)
# ---------------------------------------------------------------
add("M6", [
    "MacWorks: XL disks boot",
    "MacWorks: Mac environment usable",
    "Mac XL: square-pixel screen mode toggle",
    "Mac XL: model config verified against LisaFAQ",
    "Headless: run machine without display for regression",
    "Headless: scripted input injection",
    "Headless: golden-session capture format",
    "Packaging: pip-installable package metadata",
    "Packaging: console entry point (lisa-emu)",
    "Packaging: macOS run instructions",
    "Packaging: Linux run instructions",
    "Packaging: Raspberry Pi sanity run",
    "Docs: README end-user quickstart",
    "Docs: NOTICE file with the abandonware policy",
    "Docs: full repo documentation pass",
    "Docs: design-spec final confidence-mark pass",
    "Docs: campaign progress tracker final update",
    "Perf: final optimization pass on decode loop if needed",
    "Perf: final optimization pass on MMU lookup if needed",
    "Style: final lint pass",
    "Review: full code read-through pass A",
    "Review: full code read-through pass B",
    "Review: test-suite coverage review",
    "Acceptance: full Lisa Office System session: boot, LisaWrite doc,",
    "Acceptance: ...save to Profile image, reboot, reopen recorded",
    "Acceptance: acceptance script committed as regression",
    "Acceptance: Lisa 1 boot acceptance",
    "Acceptance: Mac XL boot acceptance",
    "Release: tag v0.1.0",
    "Release: announcement notes",
] + ["M6 regression: green run %d of the full suite" % i for i in range(1, 7)]
+ ["M6 checkpoint: interim push %d" % i for i in range(1, 7)])

# ---------------------------------------------------------------
# I. M7: Lisa 2 family models (16)
# ---------------------------------------------------------------
add("M7-Lisa2", [
    "Lisa 2/5: machine model with ROM H, one 400K Sony and an external ProFile on the parallel port",
    "Lisa 2/5: --model 2/5 preset in lisarun",
    "Lisa 2/5: model config verified against the Lisa FAQ",
    "Lisa 2/5: Office System boots from the external ProFile using the preset alone",
    "Lisa 2/5: Workshop boots from the external ProFile using the preset alone",
    "Lisa 2/5: MacWorks XL boots from the external ProFile using the preset alone",
    "Lisa 2/10: --model 2/10 preset with the internal Widget",
    "Lisa 2/10: Office System installs to and boots from the Widget",
    "Lisa 2 (floppy only): with no hard disk the Office System installer asks for one and MacWorks XL runs from Sony disks",
    "Memory: 512K, 1MB and 2MB RAM configurations; the ROM memory test sizes each one",
    "Memory: Office System runs in each configuration and pages more with 512K (it shows no memory size)",
    "Expansion: parallel-port card in an expansion slot with a second ProFile",
    "Expansion: two ProFiles mounted at once; Office System sees both volumes",
    "Regression: automated boot script per model preset (Lisa 1, 2/5, 2/10, Mac XL)",
    "Docs: model table in the README (ROMs, drives and memory per model)",
    "Checkpoint: commit+push+byte-verify after the model presets land",
])

# ---------------------------------------------------------------
# J. M8: polish - settings, in the settings file and lisarun flags on every platform (18)
# ---------------------------------------------------------------
add("M8-Settings", [
    "Settings: per-machine settings file format, plain text and documented",
    "Settings: lisarun reads the settings file; command-line flags override it",
    "Settings: machine type",
    "Settings: RAM size",
    "Settings: boot ROM and I/O ROM choice, with checksums shown",
    "Settings: floppy drive type (Twiggy, 400K Sony, 800K double-sided)",
    "Settings: hard disks (ProFile/Widget image path, create a blank image)",
    "Settings: default speed",
    "Settings: display scale and pixel shape",
    "Settings: sound on/off and volume",
    "Settings: serial ports A and B (off, host pty, TCP or file)",
    "Settings: printer (ImageWriter to PDF/PNG, or off)",
    "Settings: clock (host time or fixed)",
    "Settings: keyboard layout (US, UK, German, French)",
    "Settings: changes that need a restart say so; the rest apply live",
    "Settings: errors shown in the window, not only on stderr",
    "Settings: reset to defaults",
    "Unit: settings file round-trip and flag-override tests",
])

# ---------------------------------------------------------------
# K. M8: polish - disk swapping in the window (16)
# ---------------------------------------------------------------
add("M8-Disks", [
    "Disks: insert a floppy image while the Lisa runs",
    "Disks: software eject from the Lisa writes changes back to the image",
    "Disks: eject with a key command; the Lisa sees the disk leave",
    "Disks: drag an image onto the window to insert it",
    "Disks: swap Twiggy disks in both drives on the Lisa 1",
    "Disks: Office System install by swapping disks in the window, no script",
    "Disks: Workshop 9-disk install by swapping disks in the window",
    "Disks: MacWorks Plus install by swapping disks in the window",
    "Disks: write-protect toggle per image",
    "Disks: locked (read-only) image files insert as write-protected",
    "Disks: DC42, raw .image and .dsk images all insert by key command or drag",
    "Disks: the window title shows drive activity and the inserted image names",
    "Disks: hard disk image changes only while powered off, with a clear message",
    "Disks: create a blank 400K or 800K floppy image",
    "Disks: Office System Initialize and Duplicate work on a blank image",
    "Regression: scripted disk-swap test in make test",
])

# ---------------------------------------------------------------
# L. M8: polish - real-world testing (20)
# ---------------------------------------------------------------
add("M8-RealWorld", [
    "Real world: a week of daily Office System use in lisarun's window, with a log of problems",
    "Real world: LisaWrite 20-page document edited, saved and printed",
    "Real world: LisaCalc sheet charted in LisaGraph",
    "Real world: LisaDraw drawing with many objects",
    "Real world: LisaProject schedule",
    "Real world: cut and paste between apps through the Clipboard",
    "Real world: LisaTerminal talks to a host over the serial port",
    "Real world: Workshop edits, compiles and links a Pascal program",
    "Real world: Workshop builds a ToolKit sample application",
    "Real world: MacWorks runs MacWrite, MacPaint and a game",
    "Real world: Mac XL runs software from 400K and 800K Mac disks",
    "Real world: 8-hour soak run with no crash and no clock drift",
    "Real world: 50 power off/on cycles with no hard disk damage (Scavenger clean)",
    "Real world: LisaTest diagnostics pass on each model",
    "Real world: run on macOS Apple silicon",
    "Real world: run on macOS Intel",
    "Real world: run on Linux",
    "Real world: Raspberry Pi 4/5 speed check",
    "Real world: under 25% of one host core at Lisa speed on a laptop",
    "Docs: compatibility list (disks tried, works or fails)",
])

# ---------------------------------------------------------------
# M. M9: Unix - Microsoft Xenix (21)
# ---------------------------------------------------------------
add("M9-Xenix", [
    "Xenix: find Lisa Xenix disk images and record their MD5s",
    "Xenix: read the install notes; record RAM and hard disk needs",
    "Xenix: boot floppy loads the kernel",
    "Xenix: kernel MMU setup works (watch SORG/SLIM writes under Xenix)",
    "Xenix: clock interrupt drives the scheduler",
    "Xenix: console prints text on the Lisa screen",
    "Xenix: keyboard input reaches the shell",
    "Xenix: install onto the ProFile from the floppy set",
    "Xenix: boot from the ProFile to single-user",
    "Xenix: go multi-user and log in",
    "Xenix: ls, cat, ed and vi work",
    "Xenix: cc compiles and runs hello world",
    "Xenix: fsck is clean after shutdown and reboot",
    "Xenix: second login on serial port B through a host pty",
    "Xenix: install onto the Widget on the Lisa 2/10",
    "Xenix: printing to the ImageWriter",
    "Xenix: scripts/xenix.sh install installs unattended",
    "Xenix: regression boot-to-login script",
    "Xenix: machine preset in the settings file",
    "Xenix: worklog with screenshots",
    "Checkpoint: commit+push+byte-verify after the first Xenix login",
])

# ---------------------------------------------------------------
# N. M9: Unix - Carthage, our own Pascal Unix for the Lisa (21)
#    A BSD-style Unix written entirely in Free Pascal (kernel, runtime
#    library, shell and commands) for the Lisa's 68000 and segment MMU. It swaps whole processes rather than
#    paging, because a 68000 cannot restart an instruction after a bus
#    error. See docs/carthage.md.
# ---------------------------------------------------------------
add("M9-Carthage", [
    "Carthage: design note docs/carthage.md (all-Pascal layout, swapping not paging, one MMU context per process, sources and their licences)",
    "Carthage: Free Pascal cross toolchain for the 68000 (m68k-embedded, -Cp68000) set up by make carthage-tools",
    "Carthage: boot block on the ProFile that the boot ROM loads, which loads the kernel",
    "Carthage: kernel sets up the MMU (SORG/SLIM for the kernel and a user context)",
    "Carthage: console driver prints text on the Lisa screen, with scrolling",
    "Carthage: keyboard driver through the COPS feeds a tty with line editing",
    "Carthage: clock interrupt drives a process table and scheduler",
    "Carthage: fork, exec, exit and wait, each process in its own MMU context",
    "Carthage: swapping whole processes to the hard disk when memory is full",
    "Carthage: ProFile and Widget block driver with a buffer cache",
    "Carthage: Berkeley fast file system on the hard disk; host tool builds the root disk image",
    "Carthage: Pascal runtime library (system and unix units over the system calls); init and the Pascal shell reach single-user",
    "Carthage: go multi-user and log in (getty, login, /etc/passwd)",
    "Carthage: ls, cat, cp, mv, rm, ed and vi written in Pascal",
    "Carthage: pipes, signals and job control in the Pascal shell",
    "Carthage: a Pascal hello world cross-compiled on the host runs on the Lisa",
    "Carthage: fsck is clean after shutdown and reboot",
    "Carthage: second login on serial port B through a host pty",
    "Carthage: runs on the Lisa 2/5, the Lisa 2/10 Widget and the Macintosh XL; lpr prints to the ImageWriter",
    "Carthage: lisarun --install carthage builds a bootable disk unattended; machine preset; regression boot-to-login script",
    "Checkpoint: commit+push+byte-verify after the first Carthage login, with a worklog and screenshots",
])
add("M9-wrap", [
    "Unix: README section on running Xenix and Carthage",
    "Unix: both systems share the hard disk and serial code with Office System (no Unix-only hacks)",
])

# ---------------------------------------------------------------
# P. M10: the Mac app, first of the releases (35)
# ---------------------------------------------------------------
add("M10-MacApp", [
    "Mac app: choose the wrapper (lisarun's SDL2 window in an .app bundle) and record why",
    "Mac app: build lisarun as a universal binary (arm64 + x86_64)",
    "Mac app: bundle SDL2 inside the .app so nothing else needs installing",
    "Mac app: Info.plist with bundle id and a version taken from the git tag",
    "Mac app: app icon",
    "Mac app: double-click opens the Lisa window with no Terminal",
    "Mac app: ROMs found in Application Support, with a clear first-run message if missing",
    "Mac app: a folder per machine in Application Support (hard disk image, PRAM, settings)",
    "Mac app: File menu (New Machine, Open Machine, Close, Quit)",
    "Mac app: Disks menu (Insert Floppy, Eject Floppy, Attach Hard Disk, Detach)",
    "Mac app: Disks menu lists recently used disk images",
    "Mac app: Speed menu (Lisa speed, 2x, 4x, Unlimited)",
    "Mac app: Machine menu picks the machine type (Lisa 1, Lisa 2/5, Lisa 2/10, Macintosh XL)",
    "Mac app: Machine menu Power On, Power Off (soft power through COPS) and Reset",
    "Mac app: Machine menu sends the interrupt (NMI) key",
    "Mac app: View menu (1x/2x/3x scale, full screen, Lisa 4:3 or square pixels)",
    "Mac app: Edit menu pastes host text into the Lisa as keystrokes",
    "Mac app: Edit menu copies the Lisa screen as an image",
    "Mac app: File menu saves a screenshot",
    "Mac app: keyboard mapping for the Apple key, Option, and the Lisa Clear and Enter keys",
    "Mac app: mouse capture and release; host pointer hidden over the Lisa screen",
    "Mac app: Lisa sound plays through the host audio device",
    "Mac app: Quit powers the Lisa off cleanly so the hard disk image is saved",
    "Mac app: closing the window asks before cutting power",
    "Mac app: ImageWriter output saved as PDF or PNG in the machine folder",
    "Mac app: signed with a Developer ID",
    "Mac app: notarized and stapled",
    "Mac app: DMG with drag-to-Applications",
    "Mac app: runs on a clean Mac with no developer tools installed",
    "Mac app: Settings window edits the per-machine settings file",
    "Mac app: the release tag builds the DMG along with the other platforms",
    "Mac app: an outside tester installs the DMG and reports back",
    "Mac app: make app target builds the bundle and DMG",
    "Docs: Mac app user guide with screenshots",
    "Checkpoint: commit+push+byte-verify after the app bundle launches",
])

# ---------------------------------------------------------------
# Q. M10: Linux release (11)
# ---------------------------------------------------------------
add("M10-Linux", [
    "Linux: lisarun builds with Free Pascal on x86_64 and arm64 (Raspberry Pi)",
    "Linux: AppImage bundles SDL2 so nothing else needs installing",
    "Linux: .desktop file and icon; the Lisa window opens with no terminal",
    "Linux: ROMs and a folder per machine under ~/.local/share, with a clear first-run message if ROMs are missing",
    "Linux: keyboard mapping for the Apple key (Super), Option (Alt), and the Lisa Clear and Enter keys",
    "Linux: sound through SDL2 audio on PipeWire, PulseAudio and ALSA",
    "Linux: tarball and .deb packages alongside the AppImage",
    "Linux: runs on clean Ubuntu LTS, Debian, Fedora and Raspberry Pi OS installs",
    "Linux: make linux-release builds the AppImage, tarball and .deb",
    "Linux: CI builds the Linux release on every tag",
    "Docs: Linux install guide with screenshots",
])

# ---------------------------------------------------------------
# R. M10: Windows release (12)
# ---------------------------------------------------------------
add("M10-Windows", [
    "Windows: lisarun builds with Free Pascal for win64, natively and cross-compiled from Linux",
    "Windows: SDL2.dll shipped beside lisarun.exe so nothing else needs installing",
    "Windows: ROMs and a folder per machine under %APPDATA%, with a clear first-run message if ROMs are missing",
    "Windows: drive letters, backslashes and spaces work in every disk image path",
    "Windows: keyboard mapping for the Apple key (Windows key), Option (Alt), and the Lisa Clear and Enter keys",
    "Windows: sound through SDL2 audio",
    "Windows: serial ports A and B go to a COM port, TCP or a file (no pty on Windows)",
    "Windows: installer with a Start menu shortcut and uninstall, plus a portable zip",
    "Windows: code-signed so SmartScreen does not block it",
    "Windows: runs on clean Windows 10 and 11 installs (x64, and ARM64 under emulation)",
    "Windows: make windows-release builds the installer and zip; CI builds them on every tag",
    "Docs: Windows install guide with screenshots",
])

# ---------------------------------------------------------------
# S. M10: BSD release (8)
# ---------------------------------------------------------------
add("M10-BSD", [
    "BSD: lisarun builds with Free Pascal on FreeBSD (amd64 and arm64)",
    "BSD: lisarun builds and runs on OpenBSD and NetBSD",
    "BSD: SDL2 window, keyboard, mouse and sound work on each BSD",
    "BSD: serial ports A and B through the BSD pty interface",
    "BSD: FreeBSD port (Makefile, pkg-plist) ready for the ports tree",
    "BSD: release tarballs for FreeBSD, OpenBSD and NetBSD",
    "BSD: CI builds FreeBSD on every tag",
    "Docs: BSD install guide",
])

# ---------------------------------------------------------------
# T. M10: release wrap for Linux, Windows and BSD (5)
# ---------------------------------------------------------------
add("M10-wrap", [
    "Release: one tag builds the Linux, Windows and BSD releases",
    "Release: release notes list every download with its checksum",
    "Real world: an outside tester installs the Linux, Windows and BSD releases and reports back",
    "Real world: tester reports triaged into the roadmap",
    "Docs: README downloads section for every platform",
])

# ---------------------------------------------------------------
# Pad with honest recurring process steps, then assert exactly 1024
# ---------------------------------------------------------------
TARGET = 1024
# How many real steps there are. The rest up to 1024 are filled up with
# process steps.
n = len(STEPS)
assert n <= TARGET, "too many steps already: %d" % n
for i in range(1, TARGET - n + 1):
    STEPS.append(("Process", "Process bite %d: run full test suite; if green, commit, push, byte-verify (house doctrine)" % i))

assert len(STEPS) == TARGET, len(STEPS)

# ---------------------------------------------------------------
# Completed steps: ticked from the code, tests and worklogs on main.
# Each entry maps an evidence key (EVIDENCE below) to the exact step
# texts it covers. Tick a step only when main shows it done; a step that
# is only partly done stays open and its gap belongs in a worklog.
# ---------------------------------------------------------------
# Key to the text that says where the proof can be found.
EVIDENCE = {
    "rm248": "docs/worklog/2026-12-06-m0-steps-1-3.md (RM248 listing + RM248.E.TEXT, hardware manual)",
    "sources": "images/roms/ (boot, I/O, disk controller ROM dumps), the CHM Lisa OS source (downloaded separately, not in the repo), docs/checksums.md",
    "sony": "lisa_emu/io/sony_disk.py, tests/test_m3_sony_dc42.py, docs/worklog/2026-12-06-m3-sony-dc42-start.md",
    "musashi": "make cputest: 260,000 random single-instruction vectors over every 68000 opcode line, Pascal core vs Musashi, 0 failures (pascal/tests/cpuvec.pas, musashi_vectors.c)",
    "pykat": "tests/test_m1_kat*.py, tests/test_m1_exceptions.py, tests/test_m2_rom_vectors.py",
    "speed": "docs/worklog/2026-12-10-speed-baseline.md, pascal/tests/cpubench.pas",
    "make": "Makefile: make test runs the CPU vectors, fdctest and the Python suite",
    "mmu": "lisa_emu/lisa_mmu.py, pascal/src/lisammu.pas, tests/test_m1_mmu*.py, docs/worklog/2026-12-10-mmu-hardware-rules.md",
    "memsize": "docs/worklog/2026-12-10-rom-memory-sizing.md (ROM H MEMSIZ/RSTMMU per RM248.K run unpatched)",
    "sweep": "tests/test_m1_mmu_kat.py (all 128 segments map; segments 1-127 fault), tests/test_m1_mmu2.py",
    "push": "work landed on GitHub main",
    "via": "pascal/src/lisaio.pas, lisa_emu/core/via.py, docs/worklog/2026-12-10-boot-waits-for-interrupt.md (6522 T1/T2, IFR/IER, IRQ to levels 1/2, 60 Hz retrace)",
    "video": "lisarun --screen (frame buffer at the video latch $FCE800, 90-byte rows), lisa_emu/core/video.py, tests/test_m2_video.py",
    "boot": "docs/worklog/2026-12-10-floppy-controller.md (ROM H POST and boot from the Workshop 3.0 disk, OS mounts it)",
    "debug": "lisarun --trace/--trace-from/--profile/--dump/--mmu/--watch, tests/test_m2_debug.py, tests/test_m2_scaffold.py, tests/test_m2_trace_api.py",
    "lockstep": "pascal/tests/lockstep.py, lisa_emu/tools/rom_boot_trace.py (per-instruction PC traces, 8M steps matched)",
    "cops": "tests/test_m2_cops_via2_queue.py (COPS byte queue into VIA2)",
    "sched": "lisa_emu/core/scheduler.py, tests/test_m2_scaffold.py",
    "fdc": "pascal/src/floppyctl.pas, pascal/tests/fdctest.pas (make fdctest), lisarun --fdc-log",
    "mmudiff": "tests/test_cloader_trace.py (MMU map diff), lisa_emu/tools/cloader_trace.py",
    "notes": "docs/research/hardware-notes.md (Q2 partly closed; section 5 floppy controller interface)",
    "profile": "lisa_emu/io/profile.py, tests/test_m4_profile_image.py",
    "twiggy": "lisa_emu/io/twiggy.py, tests/test_m5_twiggy_scaffold.py",
    "headless": "pascal/lisarun.pas runs without a display",
    "input": "pascal/src/cops.pas, pascal/src/inputscript.pas (lisarun --input), docs/worklog/2026-12-10-profile-hard-disk.md",
    "prof": "pascal/src/profile.pas, pascal/tests/profiletest.pas (make profiletest), hardware-notes section 6, docs/worklog/2026-12-10-profile-hard-disk.md",
    "selftest": "docs/worklog/2026-12-10-rom-self-tests-clock.md (with --no-forcing, ROM H passes all its self-tests, video and serial number included, and starts up on its own; the cursor follows the mouse)",
    "lisa1": "docs/worklog/2026-12-10-lisa1-twiggy.md, pascal/src/floppyctl.pas (Lisa 1 dual Twiggy, I/O ROM 40), pascal/tests/fdctest.pas, scripts/install-office1-lisa1.sh (Office 1.0 boots from Twiggy on ROM H and B, installs to ProFile, boots to the desktop; docs/worklog/2026-12-11-lisalist-lisa1-extras.md: the installer copies an extra documents/tools Twiggy such as LisaWrite onto the ProFile)",
    "office": "scripts/install-office.sh, docs/worklog/2026-12-10-office-system.md (Office System 3.0 installed from TOSEC LisaOffice disk 1-5 onto the ProFile, boots unassisted to the desktop)",
    "apps": "scripts/install-office-apps.sh, docs/worklog/2026-12-10-office-apps.md (seven apps installed from TOSEC disks, each opens a new document via Tear Off Stationery; power off via COPS saves the ProFile cleanly)",
    "window": "pascal/src/display.pas, pascal/src/sdl2lib.pas (lisarun --window), docs/worklog/2026-12-10-live-window.md (the ROM's self-test and startup menu shown live in an SDL2 window at the Lisa's 4:3 shape; the cursor follows the host pointer)",
    "timing": "pascal/src/cycles68k.inc, docs/worklog/2026-12-10-timing-sound.md (Musashi cycle counts, 420,000 vectors match on cycles; devices get one E clock per 10 CPU cycles, held to the wall clock with --speed lisa), pascal/src/display.pas (frame buffer drawn to the window 60 times a second)",
    "daily": "scripts/check-office-daily.sh, docs/worklog/2026-12-11-office-daily-use.md (documents in all seven apps saved with Save & Put Away, reopened after power-off; LisaWrite and LisaCalc open at once and switched with the Desk menu; LisaWrite prints to a file through the SCC with interrupts; docs/worklog/2026-12-11-lisalist-lisa1-extras.md: a LisaList list with titles and rows saved and reopened after power-off)",
    "macworks": "scripts/macworks.sh, docs/worklog/2026-12-11-macworks.md (MacWorks XL 3.0 and MacWorks Plus 1.1h boot from floppy to the Mac Finder; lisarun --macxl is a Macintosh XL with the Screen Kit, boot ROM 3A and a 608x431 square-dot screen; Hard Disk Install puts MacWorks on the ProFile, which starts up to the Finder; desk accessories work and a Note Pad page survives Shut Down; pascal/src/cpu6504.pas runs 6504 code MacWorks hands the floppy controller, checked by make fdctest)",
    "macworksplus": "scripts/macworks-plus.sh, docs/worklog/2026-12-11-macworks-plus-800k.md (lisarun --double-sided fits the 800K Sony drive; 800K images are read in the Mac's cylinder order, checked by make fdctest; MacWorks Plus 1.0 boots from the 800K installer disk, MW+Install puts it on the ProFile, which starts up to the Finder)",
    "workshop": "scripts/install-workshop.sh, docs/worklog/2026-12-10-shell-code-faults.md and 2026-12-10-profile-hard-disk.md (installer from disk 1, Workshop installed on the ProFile, boots to the command line, FILE-MGR List works)",
    "lisa2models": "docs/worklog/2026-12-11-lisa2-models.md, scripts/check-models.sh, README.md Models (lisarun --model lisa1|2/5|2/10|macxl and --ram 512K-2M checked against LisaFAQ 3.3.1, 3.3.2, 3.14.5 and 3.15.2; the boot ROM sizes each memory and reads each model's I/O ROM id; Office System 3.0 boots from the 2/5's external ProFile and from the 2/10's internal 10MB Widget; Workshop and MacWorks XL boot on the 2/5; MacWorks XL on the Mac XL's Widget; a Dual Parallel Port card puts a second ProFile on the desktop; tests/test_machine.py TestModelsAgainstLisaFAQ; the Lisa 1 to Lisa 2 upgrade: the Lisa 1's ProFile and parameter memory on a 2/5, updated in place by the Office System 3.0 installer with Don't Erase, start up to the desktop with the Lisa 1's files)",
    "viaunit": "pascal/tests/viatest.pas (make viatest, 144 checks: ports A/B and their DDRs, T1 free-run and one-shot, T2 timed and PB6 pulse counting, CA1/CA2 and CB1/CB2 handshake and pulse modes, all seven shift-register modes, IFR/IER/PCR/ACR), docs/worklog/2026-12-11-m2-m4-unit-tests.md",
    "schedunit": "pascal/tests/schedtest.pas (make schedtest, 33 checks: one E clock per 10 CPU cycles, 60 Hz retrace, catch-up while stopped, 1M-cycle determinism, reset mid-run, 68000 and 6504 interleave), docs/worklog/2026-12-11-m2-m4-unit-tests.md",
    "videounit": "pascal/src/videoframe.pas, pascal/tests/videotest.pas (make videotest, 32 checks: page latch, clear, inverse, full and partial frames, writes mid-frame), docs/worklog/2026-12-11-m2-m4-unit-tests.md",
    "gcr": "pascal/src/gcr.pas, lisa_emu/io/gcr.py, pascal/tests/gcrtest.pas (make gcrtest, 44 checks: the I/O ROM 88 nibble table, address and data fields, fixture vectors shared with tests/test_m3_gcr.py, whole-disk round trips), docs/worklog/2026-12-11-m3-sony-tests.md",
    "dc42unit": "pascal/src/sonydisk.pas (DC42 checksums and save), pascal/tests/disktest.pas (make disktest, 48 checks over the TOSEC, MacWorks Plus and Twiggy images), tests/test_m3_sony_dc42.py, docs/worklog/2026-12-11-m3-sony-tests.md",
    "tosecboots": "scripts/check-tosec-boots.sh (all 30 TOSEC diskettes through ROM H on a 2/5: the four startup disks leave the ROM and read 200+ sectors; the others are read and refused with the ROM's startup alert; boot blocks compared), docs/worklog/2026-12-11-m3-sony-tests.md",
    "hdunit": "pascal/tests/hdtest.pas (make hdtest, 87 checks: ProFile and Widget commands over the parallel handshake, spare table, state registers, multi-block reads and writes, image load/save, the parallel card's second drive), docs/worklog/2026-12-11-m2-m4-unit-tests.md",
    "twiggyunit": "pascal/tests/twiggytest.pas (make twiggytest, 371 checks: 29 sector addresses over both drives, both sides and all eight zones read, re-read without checksum, written and read back; every RWTS command and go byte of the Lisa 1 controller and its error paths), docs/worklog/2026-12-11-m5-twiggy-tests.md",
    "lisa1roms": "scripts/check-lisa1-roms.sh (a Lisa 1 with boot ROM F, unforced, boots the Office System 1.0 Twiggy to its installer as ROMs H and B do; the C and D dumps fail their own checksum), docs/worklog/2026-12-11-m5-twiggy-tests.md",
    "checksums": "docs/checksums.md (MD5s of the ROM files lisarun loads, the TOSEC zip and its 30 diskettes, and the bitsavers disk images the scripts use, added 2026-12-11)",
    "traceaerr": "pascal/src/m68k.pas trace (vector 9) and address error (vector 3); make cputest with Musashi's trace and address-error emulation on: 100,000 vectors plus 10,000 per line started traced and with odd addresses, Pascal core vs Musashi, 0 failures (musashi_vectors.c VECTORS_EXC, cpuvec.pas), docs/worklog/2026-12-11-m1-trace-address-error.md",
    "cpuexc": "pascal/tests/cpuexc.pas (make cputest: interrupt levels 1-7 against every mask, frames and STOP wake-up; PC-relative LEA/MOVE/BRA/JSR and the fetch across the 16 MB wrap), docs/worklog/2026-12-11-m1-trace-address-error.md",
    "asmcross": "tests/test_m1_asm_crosscheck.py (every KAT fixture round-trips through disassemble_68k and reads the same in Musashi's disassembler, build/musashi_dasm; the whole opcode space against Musashi's 68000 and 68040 decoders; random input), docs/worklog/2026-12-11-m1-trace-address-error.md",
    "testsreadme": "tests/README.md (the KAT fixture format, the Musashi vector checks, fixtures on disk)",
    "asmgate": "lisa_emu/tools/asm_m68k.py (Asm68k() is the whole family; any named model, 68000 included, is strict), tests/test_m1_asm_model_gate.py (32 newer forms rejected on a 68000 and accepted from the model that added them; 24 plain 68000 forms identical on every model), docs/worklog/2026-12-11-m1-m4-open-steps.md",
    "katmmu": "tests/test_m1_kat_through_mmu.py (the 130 CPU KAT tests run flat, through an identity-mapped LisaMMU and through scrambled maps at shuffled 512-byte-aligned origins in a poisoned 2 MB RAM; every run's memory matches the flat run byte for byte and nothing lands outside the windows), docs/worklog/2026-12-11-m1-m4-open-steps.md",
    "m1accept": "make test (cputest, cpuexc, the device tests and the Python suite, 264 passed with the MMU tests and the KAT suite through the MMU), docs/worklog/2026-12-11-m1-m4-open-steps.md",
"m8settings": "pascal/src/settings.pas, docs/settings.md, lisarun --settings/--print-settings, the window's Settings page (pascal/src/winmenu.pas: each change saved at once, * marks the ones that take effect at the next start-up, boot and I/O ROM file CRC-32s, Reset to defaults, settings-file errors shown in the menu), pascal/tests/swaptest.pas (round trip, errors, choices), scripts/check-disk-swap.sh (a flag overrides the file), docs/worklog/2026-12-11-settings-disk-swapping.md",
    "m8disks": "pascal/src/winmenu.pas and display.pas (Disks page, F8 insert, F9 eject, the title with the disks and drive activity, the hard disk only while off), floppyctl.pas (OnEject, PressButton, ForceEject, write protect error 20), machine.pas (SaveDisk on eject), pascal/tests/swaptest.pas, scripts/check-disk-swap.sh in make test (the Office System installed headless by swapping its five disks, each saved back as a good DC42 image, then the hard disk starts up); in the window under Xvfb: the Office System 3.0 installed by swapping its five disks through the menu, a blank 400K disk made in the menu and initialized by the Office System, the Workshop installed from its disks and disks 7-9 inserted and listed, docs/worklog/2026-12-11-settings-disk-swapping.md",
    "xenix": "scripts/xenix.sh (install, start, check; WIDGET=1 for the 2/10 Widget), docs/checksums.md (the Xenix disk MD5s), pascal/src/cops.pas and lisaio.pas (a COPS byte waits while the VIA flag is set), pascal/src/lisabus.pas (word and long accesses to the floppy RAM and cards a byte at a time), pascal/src/inputscript.pas (wait, end); Xenix 3.0 installed from its eleven floppies on a 2/5 with two ProFiles and on a 2/10 Widget, ed, vi, cc hello world, haltsys and fsck clean after a restart, docs/worklog/2026-12-11-xenix.md",
    "m1mmuverify": "docs/worklog/2026-12-12-m1-mmu-verification.md, tests/test_m1_mmu_access.py, pascal/tests/mmutest.pas (make mmutest), docs/research/hardware-notes.md Q1 (RM248.B/G/M/S and the OS loader's DO_AN_MMU/INITMMUTIL/BOOTINIT checked against the MMU; access codes $4/$5 read only, $8 I/O and the invalid codes fixed in lisa_mmu.py and lisammu.pas; Office System, Workshop, MacWorks XL and Plus, Xenix and the model checks rerun on the stricter MMU)",
    "m1cpureview": "scripts/pycpuvec.py (the Musashi vectors replayed through the Python core), docs/worklog/2026-12-12-m1-mmu-verification.md (brief extension word, SR mask, MOVEM.W sign extension, NEG/NEGX flags and the FPU helper names fixed in cpu.py; what the Python core does not model listed), ruff F/E9/B023 clean over lisa_emu/",
    "m1docs": "docs/m1-cpu-coverage.md, docs/design-spec.md sections 3/4/8, lisa_emu/machine.py, README.md Status, docs/research/progress-log.md (2026-12-12)",
    "m1perf": "docs/worklog/2026-12-12-m1-mmu-verification.md (gprof of lisarun on the Office System start-up: bus reads and MMU translation lead; scripts/bench-mmu.py dict vs list vs flat array; build/mmutest --bench)",
    "m1reruns": "make test from a fresh clone of main (Musashi's generated opcode tables now built into build/musashi; build_harness.sh links libm), docs/worklog/2026-12-12-m1-mmu-verification.md",
    "environments": "pascal/src/hdinstall.pas, lisarun --install office|workshop|office+workshop, the window's Disks page (New hard disk: Office System and Workshop; Add the Workshop / the Office System to this hard disk), scripts/check-environments.sh (both installed onto one ProFile, the Workshop with Don't Erase; the Environments window lists both; Set Default; the Workshop's editor started and exited; Another_shell back to the window; the Office System desktop; the default Workshop starts on its own), pascal/tests/swaptest.pas (installs), docs/worklog/2026-12-12-environments.md",
    "workshopdisks": "scripts/check-workshop-disks.sh, scripts/screen-text.py (Workshop 3.0 disks 2-9 inserted into a 2/5 started up from the Workshop's ProFile: FILE-MGR Online shows each as Workshop Pascal N 3.0 on #13, and List reads every file, each name found in the disk image), docs/worklog/2026-12-11-m1-m4-open-steps.md",
    "asmround": "tests/test_m1_asm_crosscheck.py TestWholeOpcodeSpaceRoundTrip (every opcode word $0000-$FFFF the disassembler decodes and Asm68k('68000') accepts, 45,831, reassembles to the same bytes; the assembler gained d16(PC), the one 68000 mode it lacked), docs/worklog/2026-12-12-m1-asm-bcd-review.md",
    "looseends": "docs/worklog/2026-12-13-loose-ends.md",
    "xenixserial": "scripts/xenix.sh serial: getty on tty0b in /etc/ttys, root logs in over lisarun --port-b pty: with scripts/serial-login.py; /dev/lp and /dev/slp on tty0a, lpr prints banner and listings to the ImageWriter (text drawn by imagewriter.pas); docs/worklog/2026-12-13-xenix-serial-printer.md",
    "carthage": "carthage/ (boot block, kernel, runtime library, cunix/cpwd/cregex, 42 commands, mkroot), scripts/carthage-tools.sh and carthage-build.sh (make carthage-tools, make carthage), lisarun --install carthage with the HD.settings preset, scripts/carthage.sh check (make carthage-check: boot to login, commands, poweroff, clean fsck after restart on the 2/5, 2/10 and Macintosh XL) and serial (login on port B through lisarun --port-b exec:, a pty), lpr through --printer; docs/carthage.md, docs/worklog/2026-12-14-carthage.md with screenshots",
    "unixreadme": "README.md: the Unix section, Xenix (scripts/xenix.sh) and Carthage (scripts/carthage.sh, lisarun --install carthage)",
    "m0close": "docs/research/hardware-notes.md (section 7a: the OS boot unit's hardware touches from LDEQU/LDASM/starasm/STARTUP; section 8 slots; Q1-Q8 closed or reassigned), docs/worklog/2026-12-13-loose-ends.md",
    "lisaem": "LisaEm built locally (arcanebyte lisaem, plus a --with-tracelog build) and scripts/lisaem-diff.py: ROM H POST, 5,654,364 instructions matched, 36 divergences all explained (power-on MMU warm-start path, polling-loop counts); docs/worklog/2026-12-13-loose-ends.md",
    "iorom": "pascal/src/floppyctl.pas LoadIoRom (size, reset vector, shared-RAM table, Twiggy/Sony id), cpu6504.pas RomImage, machine.pas LoadRomPair size checks and BootRomSum, pascal/tests/fdctest.pas IoRomTests",
    "debugcon": "pascal/src/debugcon.pas (lisarun --debug: s/r/b/d/x/m/screen/q, Control-C stops), tests/test_m2_debugcon.py",
    "video2": "docs/research/hardware-notes.md Q2 (no inverse-video bit: the latch's D7 is the LED [C]), tests/test_m2_video.py",
    "packaging": "pyproject.toml (lisa-emu 0.1.0), lisa_emu/cli.py (lisa-emu run/rom-trace/disasm), docs/running.md, README.md Quick start, NOTICE, tests/test_m6_packaging.py",
    "settings2": "pascal/src/seriallink.pas (off, pty, pty:LINK, file:PATH), pascal/src/imagewriter.pas (printer to .png/.pdf), docs/settings.md, pascal/tests/scclinktest.pas, pascal/tests/iwtest.pas, tests/test_m8_printer.py",
    "disks2": "scripts/xdnd-drop.py (drop under Xvfb), scripts/check-twiggy-swaps.sh, the MacWorks Plus install in the window under Xvfb (drop and xdotool, no input script), scripts/check-initialize-duplicate.sh, docs/worklog/2026-12-13-loose-ends.md",
    "maprams": "pascal/src/lisammu.pas Regs[0..3, 0..127] (the maps live in the MMU's register RAM; the OS's segment map table in main memory is software, copied in by DO_AN_MMU), docs/worklog/2026-12-12-m1-mmu-verification.md section 8",
    "savestate": "pascal/src/savestate.pas and SyncState in every device; lisarun --save-state/--load-state and the debugger's save/load; tests/test_m2_savestate.py, scripts/check-savestate.sh (Office, Lisa 1 Twiggy and Mac XL runs split and resumed byte for byte); docs/worklog/2026-12-14-sixty-loose-ends.md",
    "golden": "scripts/golden-session.py (check/record/show, NAME-diff.png on a mismatch), scripts/check-golden.sh, tests/golden/*.session, tests/test_m6_golden.py; docs/worklog/2026-12-14-sixty-loose-ends.md",
    "linerate": "pascal/src/videotiming.pas (the video state PROM 341-0229-A: 21,224 states, 379 lines of 56, 364 shown, retrace from line 364, 60.0 Hz), lisaio.pas, pascal/tests/schedtest.pas LineRate; docs/worklog/2026-12-14-sixty-loose-ends.md",
    "frame0": "scripts/frame-zero-profile.py (host and Lisa time per million steps to the startup screen, with the busiest ROM loop); docs/worklog/2026-12-14-sixty-loose-ends.md",
    "err84": "tests/golden/rom-h-2-10-widget-error-84.session (a blank Widget: the boot ROM's error 84 screen); docs/worklog/2026-12-14-sixty-loose-ends.md",
    "coldfmt": "docs/research/hd-cold-format.md",
    "dc42hd": "pascal/src/profile.pas (DC42 hard disk images read and written, LisaEm's deinterleave), scripts/hd-image.py, tests/test_m4_hd_dc42.py, pascal/tests/hdtest.pas DC42Images",
    "reloc": "lisarun --reloc-check (pascal/src/lisabus.pas CheckRelocation/CheckMaps), scripts/check-relocation.sh, tests/test_m4_reloc_check.py; docs/worklog/2026-12-14-sixty-loose-ends.md",
    "drivetime": "lisarun --floppy-timing drive (pascal/src/floppyctl.pas DriveTicks: motor on, steps, settling, speed change, rotation, interleave, motor off, Sony and Twiggy), pascal/tests/fdctest.pas DriveTimingTests, tests/test_m3_floppy_timing.py, docs/research/hardware-notes.md section 6a",
    "budgets": "docs/worklog/2026-12-14-sixty-loose-ends.md (floppy and Twiggy start-up disk work timed fast and drive), scripts/desktop-latency.py",
    "mnotes": "docs/research/hardware-notes.md section 10 (Q3, Q4, Q5 closed) and section 6a, docs/research/progress-log.md",
    "macxldisks": "tests/golden/macxl-400k-font-da-mover.session (Font/DA Mover from the 400K MacWorks System Disk), tests/golden/macxl-800k-mw-install.session (MW+Install from the 800K MacWorks Plus installer), Macintosh XL; docs/worklog/2026-12-14-sixty-loose-ends.md",
    "m6passes": "docs/running.md and README, docs/design-spec.md sections 7-8, docs/research/progress-log.md, docs/research/test-coverage.md, no compiler warnings or notes in lisarun and pyflakes-clean tests; cpubench 28M instructions/s and the machine at about 20x a real Lisa, so no optimisation pass was needed; docs/worklog/2026-12-14-sixty-loose-ends.md",
    "greens": "make test green five times in a row on 2026-12-14 (339 passed, 491 subtests each), after the changes in docs/worklog/2026-12-14-sixty-loose-ends.md",
    "pushes2": "seven pushes of claude/project-thread-q9c69x on 2026-12-14 (save states; golden sessions; line-rate video and hard disks; relocation, Mac XL disks and the ImageWriter; drive timing and Stacks; the worklog; the roadmap ticks), merged to main as one pull request",
    "granny": "scripts/check-granny-smith.sh: granny-smith (pappadf/granny-smith, MIT, built headless) starts the Office System 3.0 from build/office-hd.img with ROM H to the 7/7 desktop, the menu bar the same as lisarun's pixel for pixel; docs/worklog/2026-12-14-sixty-loose-ends.md",
    "lisaemctx": "scripts/lisaem-compare.sh and lisaem-diff.py --mmu-context: the MMU context and PC of every instruction compared with LisaEm through three ProFile start-ups to the desktop (desk1, desk3) and three floppy boots; every resync needs 8 instructions with the same context and PC, and every run resynchronised to the end, so no run went on in a different context; docs/worklog/2026-12-14-sixty-loose-ends.md",
    "lisaemboot": "scripts/lisaem-compare.sh boot1-3, 150M instructions each, Sony on a Lisa 2/5: Office System 3.0 disk 1 111.2M matched, Workshop 3.0 disk 1 112.9M, Xenix boot 143.3M; the same screens at the end; the gaps are the ROM's floppy waits (lisarun's drive timing is slower), LisaEm's Startup From menu and polling loops; docs/worklog/2026-12-14-sixty-loose-ends.md",
    "lisaemdesk": "scripts/lisaem-compare.sh desk1-3, ProFile start-up of the Office System 3.0 to the desktop, 150M instructions each: 1 MB 139.1M matched of 144.5M, 1.5 MB 139.1M of 147.6M, 512 KB 130.7M of 141.7M; every divergence resynchronised (timing: polling loops, interrupts a few instructions apart, LisaEm's warm start and menu); docs/worklog/2026-12-14-sixty-loose-ends.md",
    "lisaemtwiggy": "scripts/lisaem-compare.sh tw1-2 (Lisa 1, Office System 1.0 from the lower Twiggy, 1 MB and 1.5 MB) and lisaem-diff.py --sync-pc 020000: the ROM's Twiggy reads and the boot block and loader match LisaEm for 2.25M instructions, until LisaEm's OS stops with 10707 (cannot initialize the volume) where lisarun goes on to the installer; docs/worklog/2026-12-14-sixty-loose-ends.md",
    "sonywp": "pascal/tests/swaptest.pas (M8 disks: write protect: a protected Sony disk refuses writes and formats, is not saved; locked files go in write-protected)",
}
# Key to the texts of the steps it proves. The texts have to be the same as
# above.
DONE = {
    "asmround": [
        "Review: tools/asm_m68k.py encoder tables",
        "Review: tools/disasm.py decoder chain",
    ],
    "rm248": [
        "Verify SORG/SLIM register encodings against the RM248 boot ROM listing",
        "Verify MMU fault vector + status register format from RM248",
        "Verify video stride/latch/page-register details from RM248",
        "Run scripts/fetch-resources.sh on the dev machine",
        "Verify encoding decisions against RM248.E.TEXT",
    ],
    "sources": [
        "Obtain CHM Lisa OS 3.1 source locally (read-only, never committed)",
        "Collect binary ROM dumps (boot ROM + I/O ROM) into images/roms/",
    ],
    "sony": [
        "Map Sony floppy driver -> sector layout constants in notes",
        "Sony: fix 400KB sector/track layout constants from OS driver",
        "Sony: implement DC42 image parser",
        "Sony: implement raw image reader",
        "Sony: sector addressing model",
        "M3 unit: DC42 header fields 1",
        "M3 unit: sector map consistency 1",
        "M3 unit: sector map consistency 2",
    ],
    "musashi": (
        ["KAT: instruction family - %s" % f for f in fams
         if f != "trace-mode (T-bit) exception"]
        + ["KAT: EA matrix MOVE.W %s -> %s" % (s, d) for s in modes
           for d in ("Dn", "An", "(An)", "(An)+", "-(An)", "(d16,An)", "xxx.W")]
        + ["KAT: exception/int - %s" % e for e in (
            "Exception: illegal instruction", "Exception: divide by zero",
            "Exception: CHK trap", "Exception: TRAPV",
            "Exception: privilege violation", "SR supervisor-bit transitions",
            "SR interrupt-mask changes", "Exception stack frame layout",
            "USP/SSP switching")]
        + ["Fuzz: random opcode words through the emulator never crash"]),
    "pykat": [
        "KAT: exception/int - Reset vector SSP/PC load",
        "Boot: reset vector entry, first fetch trace",
    ],
    "speed": ["Perf: baseline instructions/sec benchmark for Emu68k"],
    "make": ["CI: single entry point to run all tests"],
    "mmu": [
        "Design lisa_mmu.py interface: install behind Emu68k._translate",
        "Model the 128-segment table (SORG/SLIM arrays)",
        "Implement SORG origin translation",
        "Implement SLIM limit check",
        "Implement segment validity bit",
        "Implement supervisor/user address-space control",
        "Implement segment fault -> 68000 interrupt path",
        "Model the MMU status register",
        "Implement map-read/map-write instructions or I/O access per RM248",
        "Unit: SORG base + offset computation",
        "Unit: SLIM fault on overrun access",
        "Unit: invalid segment access faults",
        "Unit: contiguous segment chain covers full 16MB logical space",
        "Unit: segment identity map (SORG=segment base)",
        "Doc: lisa_mmu.py module docstring with the RM248 references",
    ],
    "memsize": [
        "Verify encoding decisions against RM248.K.TEXT",
        "Boot: pass the ROM RAM test stage",
    ],
    "sweep": ["MMU segment sweep test: segment %d map/fault" % s
              for s in range(1, 128)],
    "push": [
        "Checkpoint: commit+push+byte-verify after KAT suite lands",
        "Checkpoint: commit+push+byte-verify after MMU lands",
        "Checkpoint: commit+push+byte-verify after exception suite lands",
        "M1 checkpoint: commit+push+byte-verify",
        "Checkpoint: commit+push+byte-verify",
        "Checkpoint: commit+push+byte-verify after first boot block read",
    ] + ["M2 checkpoint: interim push %d" % i for i in range(1, 7)]
      + ["M3 checkpoint: interim push %d" % i for i in range(1, 5)]
      + ["M4 checkpoint: interim push %d" % i for i in (1, 2, 3, 4, 5, 6, 7, 8)]
      + ["M5 checkpoint: interim push %d" % i for i in (1, 2, 3, 4)]
      + ["M6 checkpoint: interim push %d" % i for i in (1, 2)]
      + ["Checkpoint: commit+push+byte-verify after the model presets land"],
    "via": [
        "IO: 6522 VIA model (timers, ports, control lines)",
        "Scheduler: peripheral tick framework",
        "Video: timing: 60Hz refresh driven from scheduler",
    ],
    "video": [
        "Video: model the frame buffer region in the physical bus",
        "Video: implement the real scanline stride/padding",
        "Video: implement the video page register",
        "Video: implement the video latch",
        "M2 video unit: stride math",
    ],
    "boot": [
        "ROM: load boot ROM image into the physical bus",
        "Boot: reach the first screen writes",
        "Boot: reach the device bootstrap stage",
        "Integration: ROM POST completes against stubbed IO board",
        "Boot: boot block load from Sony image",
        "Boot: boot block hands off to Lisa OS loader",
        "Boot: Lisa OS kernel start trace",
        "Boot: kernel builds MMU maps (watch SORG/SLIM writes!)",
        "Boot: kernel probes IO board",
        "Regression: automated ROM-POST script",
    ],
    "debug": [
        "Boot: trace ROM execution with debug console",
        "Debug: trace console MVP wrapping disassemble_68k",
        "Debug: breakpoints",
        "Debug: memory dump + MMU map dump",
        "Debug: register view",
    ],
    "lockstep": ["M2 boot trace: record first %d ROM PC addresses" % i
                 for i in (16, 32, 64, 128, 256)],
    "cops": ["IO: keyboard stub feeding the VIA"],
    "sched": [
        "Scheduler: design the 5 MHz master cycle counter API",
        "M2 scheduler unit: event ordering determinism",
    ],
    "fdc": [
        "Sony: implement IWM-style read/write handshakes at sector level",
        "Sony: verify write path round-trips",
        "Sony: eject signal handling",
        "Debug: add floppy trace mode",
        "M3 unit: image write-back integrity 1",
    ],
    "mmudiff": ["Debug: add MMU map-diff view (pre vs post kernel init)"],
    "notes": ["Docs: M2 hardware-notes updates (Q2, Q6 partially)"],
    "profile": [
        "Profile: 5MB raw image format",
        "M4 unit: harddisk image integrity 1",
    ],
    "twiggy": [
        "Twiggy: implement dual-drive selection (2 drives)",
        "M5 Lisa1 unit: drive 1 select behavior",
        "M5 Lisa1 unit: drive 2 select behavior",
    ],
    "headless": ["Headless: run machine without display for regression"],
    "input": [
        "IO: mouse stub feeding the VIA",
        "Headless: scripted input injection",
    ],
    "prof": [
        "Map Profile/Widget driver -> parallel-port protocol in notes",
        "Profile: fix parallel-port command protocol from OS driver",
        "Profile: implement command decode",
        "Profile: implement read sectors",
        "Profile: implement write sectors",
        "Profile: implement status commands",
        "Profile: mount/attach plumbing in machine.py",
        "Checkpoint: commit+push+byte-verify after Profile read works",
        "M4 unit: Profile command 1",
        "M4 unit: Profile command 2",
        "M4 unit: Profile command 3",
        "M4 unit: Profile command 4",
        "M4 unit: harddisk image integrity 2",
    ],
    "selftest": [
        "Boot: pass the RAM address uniqueness test",
        "Boot: pass the video circuitry test",
        "Desktop: mouse moves pointer",
    ],
    "office": [
        "M3 boot test: Lisa Office System (1984) Disk 1 of 5",
        "Boot: Office System 1 boots with Profile mounted",
        "Boot: Office System reaches the desktop",
        "Checkpoint: commit+push+byte-verify after desktop reached",
        "Regression: automated boot-to-desktop script",
    ],
    "apps": [
        "Desktop: menus open and select",
        "Desktop: document create via menu",
        "Desktop: shutdown/reboot cycle works",
        "IO: software power-on/off and floppy-eject lines stubbed",
    ] + ["M4 app launch: %s" % a for a in apps],
    "window": [
        "Video: renderer to host window (SDL or tkinter blit)",
        "Integration: video RAM visible on host display during POST",
    ],
    "daily": [
        "Kernel: task-switching behaviour sanity (two apps)",
        "Acceptance: full Lisa Office System session: boot, LisaWrite doc,",
        "Acceptance: ...save to Profile image, reboot, reopen recorded",
        "Acceptance: acceptance script committed as regression",
    ] + ["M4 app exercise: %s - create and save document" % a for a in apps]
      + ["M4 app exercise: %s - reopen saved document" % a for a in apps]
      + ["M4 app exercise: %s - quit cleanly" % a for a in apps],
    "workshop": [
        "Boot: reach Workshop boot prompt",
        "Boot: Workshop accepts a command",
        "Checkpoint: commit+push+byte-verify after Workshop prompt reached",
        "Regression: automated boot-to-Workshop script",
        "M4 Workshop: disk 1 boots",
    ],
    "lisa1": [
        "Map Twiggy driver -> command set in notes",
        "Twiggy: fix command set from OS driver source",
        "Twiggy: implement command decode",
        "Twiggy: implement read/write sector paths",
        "Twiggy: implement media format model (871KB)",
        "Twiggy: verify writes",
        "ROM: Lisa 1 vs Lisa 2 boot ROM variant selection",
        "Lisa 1: I/O ROM variant wiring",
        "Lisa 1: source Twiggy-mastered Lisa 1 disk images (rare media)",
        "Lisa 1: source Lisa OS 1.x-era software",
        "Lisa 1: boot block from Twiggy media",
        "Lisa 1: Lisa OS boot from Twiggy",
        "Checkpoint: commit+push+byte-verify after Twiggy reads work",
        "Checkpoint: commit+push+byte-verify after Lisa 1 boot",
        "Regression: automated Lisa 1 boot script",
        "M5 Lisa1 unit: ROM variant 1 loads",
        "M5 Lisa1 unit: ROM variant 2 loads",
        "Lisa 1: boot ROM variant selection in machine.py",
        "Acceptance: Lisa 1 boot acceptance",
    ] + ["M5 Twiggy unit: sector %d read/verify" % i for i in (1, 2, 3)]
      + ["M5 Twiggy unit: command %d" % i for i in (1, 2, 3)],
    "macworks": [
        "MacWorks: XL disks boot",
        "MacWorks: Mac environment usable",
        "Mac XL: square-pixel screen mode toggle",
        "Video: Mac XL square-pixel mode stub (off by default)",
        "Acceptance: Mac XL boot acceptance",
        "IO: 6504 core selection (write or port a 6502-family core)",
    ],
    "macworksplus": [
        "M3 unit: sector map consistency 3",
    ],
    "timing": [
        "Scheduler: CPU timeslice budget wiring",
        "Video: 1bpp -> host pixels fast path",
    ],
    "lisa2models": [
        "Lisa 2/5: machine model with ROM H, one 400K Sony and an external ProFile on the parallel port",
        "Lisa 2/5: --model 2/5 preset in lisarun",
        "Lisa 2/5: model config verified against the Lisa FAQ",
        "Lisa 2/5: Office System boots from the external ProFile using the preset alone",
        "Lisa 2/5: Workshop boots from the external ProFile using the preset alone",
        "Lisa 2/5: MacWorks XL boots from the external ProFile using the preset alone",
        "Lisa 2/10: --model 2/10 preset with the internal Widget",
        "Lisa 2/10: Office System installs to and boots from the Widget",
        "Memory: 512K, 1MB and 2MB RAM configurations; the ROM memory test sizes each one",
        "Lisa 2 (floppy only): with no hard disk the Office System installer asks for one and MacWorks XL runs from Sony disks",
        "Memory: Office System runs in each configuration and pages more with 512K (it shows no memory size)",
        "Expansion: parallel-port card in an expansion slot with a second ProFile",
        "Expansion: two ProFiles mounted at once; Office System sees both volumes",
        "Regression: automated boot script per model preset (Lisa 1, 2/5, 2/10, Mac XL)",
        "Docs: model table in the README (ROMs, drives and memory per model)",
        "Widget: differences from Profile documented",
        "Widget: implement command deltas",
        "Widget: 10MB image, internal-drive wiring in Lisa 2/10 model",
        "Mac XL: model config verified against LisaFAQ",
        "Lisa 1: dual Twiggy MachineModel already set - verify against LisaFAQ",
        "Lisa 1: Lisa 1-to-Lisa 2 upgrade path emulation (ROM swap)",
    ],
    "viaunit": ["M2 VIA unit: " + t for t in (
        "port A reads", "port B reads", "port A writes", "port B writes", "data direction registers",
        "timer 1 free-run", "timer 1 one-shot", "timer 2 counting", "timer interrupts",
        "CA1/CA2 handshake", "CB1/CB2 handshake", "shift register", "IFR flag set/clear",
        "IER enable/disable", "peripheral control register", "aux control register")],
    "schedunit": ["M2 scheduler unit: " + t for t in (
        "cycle budget accounting", "refresh event rate", "idle catch-up behavior",
        "long-run stability (1M cycles)", "reset mid-run", "two-CPU interleave sanity",
        "clock ratio 10:1 (E clock)")],
    "videounit": ["M2 video unit: " + t for t in (
        "page register switch", "latch behaviour", "clear screen", "inverse video",
        "full-frame write", "partial-line writes", "refresh vs mid-frame writes")],
    "gcr": ["Sony: implement GCR decode", "Sony: implement GCR encode (for write tests)"]
      + ["M3 unit: GCR codec vectors %d" % i for i in range(1, 9)],
    "dc42unit": ["M3 unit: DC42 header fields %d" % i for i in range(2, 9)]
      + ["M3 unit: sector map consistency %d" % i for i in range(4, 9)]
      + ["M3 unit: image write-back integrity %d" % i for i in range(2, 9)],
    "tosecboots": ["M3 boot test: Lisa Office System (1984) Disk %d of 5" % i for i in (2, 3, 4, 5)]
      + ["M3 boot test: Lisa Office System (1984) Disk %d of 5 (alt mastering)" % i for i in range(1, 6)]
      + ["M3 boot test: Lisa WorkShop (1984) Disk %d of 9" % i for i in range(1, 10)]
      + ["M3 boot test: " + t for t in (
          "LisaWrite (1984) Disk 1 of 2", "LisaWrite (1984) Disk 2 of 2", "LisaCalc (1984)",
          "LisaDraw (1984)", "LisaGraph (1984)", "LisaProject (1984)", "LisaList (1984)",
          "LisaTerminal (1984)", "LisaTest (1984) Disk 1 of 2", "LisaTest (1984) Disk 2 of 2",
          "LisaGuide (1984)", "Boot block comparison across Office System disk 1s",
          "Boot block comparison across Workshop disk 1")],
    "hdunit": ["M4 unit: Profile command %d" % i for i in range(5, 13)]
      + ["M4 unit: Widget command %d" % i for i in range(1, 13)]
      + ["M4 unit: harddisk image integrity %d" % i for i in range(3, 13)],
    "twiggyunit": ["M5 Twiggy unit: sector %d read/verify" % i for i in range(4, 33)]
      + ["M5 Twiggy unit: command %d" % i for i in range(4, 33)],
    "lisa1roms": ["M5 Lisa1 unit: ROM variant 3 loads"],
    "checksums": ["Record MD5s of all ROM/disk images in docs/checksums.md"],
    "traceaerr": ["KAT: instruction family - trace-mode (T-bit) exception",
                  "KAT: exception/int - Exception: address error",
                  "KAT: exception/int - Exception: trace"],
    "cpuexc": ["KAT: exception/int - Interrupt autovectors priority levels 1-7",
               "KAT: exception/int - PC wrap at 16MB for PC-relative"],
    "asmcross": ["Assembler: verify Asm68k encodes every KAT fixture (cross-check)",
                 "Disassembler: round-trip every KAT fixture through disassemble_68k",
                 "Disassembler: negative tests (unknown opcodes -> .byte fallback)",
                 "Fuzz: random opcode words through the disassembler never crash"],
    "testsreadme": ["Docs: tests/README explaining the KAT fixture format"],
    "asmgate": ["Assembler: model-gate tests (68010+ opcodes rejected on 68000)"],
    "katmmu": ["Integration: run KAT suite translated through identity maps",
               "Integration: run KAT suite with scrambled maps, verify data lands right",
               "M1 acceptance: MMU-enabled KAT suite green"],
    "m1accept": ["M1 acceptance: full CPU+MMU suite green"],
    "m8settings": [
        "Settings: per-machine settings file format, plain text and documented",
        "Settings: lisarun reads the settings file; command-line flags override it",
        "Settings: machine type",
        "Settings: RAM size",
        "Settings: boot ROM and I/O ROM choice, with checksums shown",
        "Settings: floppy drive type (Twiggy, 400K Sony, 800K double-sided)",
        "Settings: hard disks (ProFile/Widget image path, create a blank image)",
        "Settings: default speed",
        "Settings: display scale and pixel shape",
        "Settings: sound on/off and volume",
        "Settings: clock (host time or fixed)",
        "Settings: keyboard layout (US, UK, German, French)",
        "Settings: changes that need a restart say so; the rest apply live",
        "Settings: errors shown in the window, not only on stderr",
        "Settings: reset to defaults",
        "Unit: settings file round-trip and flag-override tests",
    ],
    "m8disks": [
        "Disks: insert a floppy image while the Lisa runs",
        "Disks: software eject from the Lisa writes changes back to the image",
        "Disks: eject with a key command; the Lisa sees the disk leave",
        "Disks: Office System install by swapping disks in the window, no script",
        "Disks: Workshop 9-disk install by swapping disks in the window",
        "Disks: write-protect toggle per image",
        "Disks: locked (read-only) image files insert as write-protected",
        "Disks: DC42, raw .image and .dsk images all insert by key command or drag",
        "Disks: the window title shows drive activity and the inserted image names",
        "Disks: hard disk image changes only while powered off, with a clear message",
        "Disks: create a blank 400K or 800K floppy image",
        "Regression: scripted disk-swap test in make test",
    ],
    "xenix": [
        "Xenix: find Lisa Xenix disk images and record their MD5s",
        "Xenix: read the install notes; record RAM and hard disk needs",
        "Xenix: boot floppy loads the kernel",
        "Xenix: kernel MMU setup works (watch SORG/SLIM writes under Xenix)",
        "Xenix: clock interrupt drives the scheduler",
        "Xenix: console prints text on the Lisa screen",
        "Xenix: keyboard input reaches the shell",
        "Xenix: install onto the ProFile from the floppy set",
        "Xenix: boot from the ProFile to single-user",
        "Xenix: go multi-user and log in",
        "Xenix: ls, cat, ed and vi work",
        "Xenix: cc compiles and runs hello world",
        "Xenix: fsck is clean after shutdown and reboot",
        "Xenix: install onto the Widget on the Lisa 2/10",
        "Xenix: scripts/xenix.sh install installs unattended",
        "Xenix: regression boot-to-login script",
        "Xenix: machine preset in the settings file",
        "Xenix: worklog with screenshots",
        "Checkpoint: commit+push+byte-verify after the first Xenix login",
    ],
    "m1mmuverify": [
        "Map Lisa OS MMU setup -> SORG/SLIM encodings in notes",
        "Verify encoding decisions against RM248.B.TEXT boot source",
        "Verify encoding decisions against RM248.G.TEXT",
        "Verify encoding decisions against RM248.M.TEXT",
        "Verify encoding decisions against RM248.S.TEXT",
        "Cross-check with the Lisa OS MMU setup source",
        "Unit: supervisor-only segment faults in user mode",
        "MMU segment sweep test: segment 0 map/fault",
        "Doc: hardware-notes Q1 answered and closed",
    ],
    "m1cpureview": ["Review: core/cpu.py against the 68000 PRM",
                    "Style: lint pass over lisa_emu/"],
    "m1docs": ["Docs: M1 CPU coverage summary in docs/",
               "Docs: refresh machine.py confidence marks after CPU verification",
               "Docs: update campaign progress tracker (CPU done)",
               "M1 docs: design-spec section 4/8 confidence marks upgraded"],
    "m1perf": ["Perf: profile the decode loop, record hot spots",
               "Perf: MMU lookup cost benchmark (dict vs array maps)"],
    "m1reruns": ["KAT pipeline pass 2: rerun full suite, fix fallout",
                 "KAT pipeline pass 3: rerun full suite, fix fallout",
                 "Drill: sandbox-rebuild from GitHub main proves repo is durable state"],
    "workshopdisks": ["M4 Workshop: disk %d boots" % i for i in range(2, 10)],
    "environments": ["Desktop: Environments window (Office System and Workshop on one hard disk)"],
    "m0close": ["Map Lisa OS boot unit -> hardware register touches in notes",
                "Clear open questions Q1-Q8 or reassign them to owning milestones",
                "Final M0 review + push of hardware-notes updates"],
    "lisaem": ["Build LisaEm locally as the differential runner",
               "Differential: ROM POST traces vs LisaEm"],
    "iorom": ["ROM: checksum/size validation at load", "IO: I/O ROM loading"],
    "debugcon": ["Debug: step/run/stop controls"],
    "video2": ["Video: palette/inverse video handling"],
    "looseends": ["Docs: design-spec M2 checklist ticked",
                  "M6 regression: green run 1 of the full suite"],
    "packaging": ["Packaging: pip-installable package metadata",
                  "Packaging: console entry point (lisa-emu)",
                  "Packaging: macOS run instructions",
                  "Packaging: Linux run instructions",
                  "Docs: README end-user quickstart",
                  "Docs: NOTICE file with the abandonware policy"],
    "settings2": ["Settings: serial ports A and B (off, host pty, TCP or file)",
                  "Settings: printer (ImageWriter to PDF/PNG, or off)"],
    "disks2": ["Disks: drag an image onto the window to insert it",
               "Disks: swap Twiggy disks in both drives on the Lisa 1",
               "Disks: MacWorks Plus install by swapping disks in the window",
               "Disks: Office System Initialize and Duplicate work on a blank image"],
    "maprams": ["Model the map RAM (the MMU's own register RAM: 4 contexts x 128 SORG/SLIM pairs)"],
    "savestate": ["Debug: save/restore machine state"],
    "golden": ["Headless: golden-session capture format",
        "Regression: automated video-screenshot comparison"],
    "linerate": ["Scheduler: video refresh event at line rate"],
    "frame0": ["Perf: frame-zero time budget profile"],
    "err84": ["Widget: error 84 path modelled (known failure mode)"],
    "coldfmt": ["Harddisk: cold-format path study from OS source"],
    "dc42hd": ["Harddisk: DC42 hard-disk images accepted"],
    "reloc": ["Kernel: memory-relocation sanity under MMU (with maps observed)"],
    "drivetime": ["Sony: motor-on timing behaviour",
        "Twiggy: implement bit-level timing behaviours"],
    "budgets": ["Perf: floppy read speed budget",
        "Perf: desktop interactivity budget",
        "Perf: Twiggy timing budget"],
    "mnotes": ["Docs: M3 notes (Q3 closed)",
        "Docs: M4 notes (Q5 closed)",
        "Docs: M5 notes (Q4 closed)"],
    "macxldisks": ["Real world: Mac XL runs software from 400K and 800K Mac disks"],
    "m6passes": ["Docs: full repo documentation pass",
        "Docs: design-spec final confidence-mark pass",
        "Docs: campaign progress tracker final update",
        "Perf: final optimization pass on decode loop if needed",
        "Perf: final optimization pass on MMU lookup if needed",
        "Style: final lint pass",
        "Review: test-suite coverage review"],
    "greens": ["M6 regression: green run %d of the full suite" % i for i in range(2, 7)],
    "pushes2": ["M3 checkpoint: interim push %d" % i for i in (5, 6, 7, 8)]
             + ["M4 checkpoint: interim push %d" % i for i in (9, 10, 11)],
    "sonywp": ["Sony: media-write-protect handling"],
    "granny": ["Verify granny-smith boots Lisa OS as second differential runner"],
    "lisaemctx": ["Differential: compare translated fetches against LisaEm traces"],
    "lisaemboot": ["Sony: verify read path against LisaEm on identical image"]
                + ["M3 differential: trace comparison of boot pass %d vs LisaEm" % i for i in (1, 2, 3)],
    "lisaemdesk": ["M4 differential: desktop session trace vs LisaEm, pass %d" % i for i in (1, 2, 3)],
    "lisaemtwiggy": ["Twiggy: verify first reads against LisaEm (Twiggy support)",
                     "Differential: Twiggy traces vs LisaEm, pass 1",
                     "Differential: Twiggy traces vs LisaEm, pass 2"],
    "xenixserial": ["Xenix: second login on serial port B through a host pty",
                    "Xenix: printing to the ImageWriter"],
    "carthage": [
        "Carthage: design note docs/carthage.md (all-Pascal layout, swapping not paging, one MMU context per process, sources and their licences)",
        "Carthage: Free Pascal cross toolchain for the 68000 (m68k-embedded, -Cp68000) set up by make carthage-tools",
        "Carthage: boot block on the ProFile that the boot ROM loads, which loads the kernel",
        "Carthage: kernel sets up the MMU (SORG/SLIM for the kernel and a user context)",
        "Carthage: console driver prints text on the Lisa screen, with scrolling",
        "Carthage: keyboard driver through the COPS feeds a tty with line editing",
        "Carthage: clock interrupt drives a process table and scheduler",
        "Carthage: fork, exec, exit and wait, each process in its own MMU context",
        "Carthage: swapping whole processes to the hard disk when memory is full",
        "Carthage: ProFile and Widget block driver with a buffer cache",
        "Carthage: Berkeley fast file system on the hard disk; host tool builds the root disk image",
        "Carthage: Pascal runtime library (system and unix units over the system calls); init and the Pascal shell reach single-user",
        "Carthage: go multi-user and log in (getty, login, /etc/passwd)",
        "Carthage: ls, cat, cp, mv, rm, ed and vi written in Pascal",
        "Carthage: pipes, signals and job control in the Pascal shell",
        "Carthage: a Pascal hello world cross-compiled on the host runs on the Lisa",
        "Carthage: fsck is clean after shutdown and reboot",
        "Carthage: second login on serial port B through a host pty",
        "Carthage: runs on the Lisa 2/5, the Lisa 2/10 Widget and the Macintosh XL; lpr prints to the ImageWriter",
        "Carthage: lisarun --install carthage builds a bootable disk unattended; machine preset; regression boot-to-login script",
        "Checkpoint: commit+push+byte-verify after the first Carthage login, with a worklog and screenshots",
    ],
    "unixreadme": ["Unix: README section on running Xenix and Carthage"],
}
# Turn the table around: text to key. A wrong key or a text that is there
# twice stops the script.
DONE_BY_TEXT = {}
for key, texts in DONE.items():
    assert key in EVIDENCE, key
    for t in texts:
        assert t not in DONE_BY_TEXT, "ticked twice: %s" % t
        DONE_BY_TEXT[t] = key
# Every ticked text must be a step.
_texts = [t for _, t in STEPS]
for t in DONE_BY_TEXT:
    assert t in _texts, "no such step: %s" % t
# A text shared by several steps ticks only its first open occurrence.
DONE_STEPS = {}
for idx, (_, t) in enumerate(STEPS, 1):
    if t in DONE_BY_TEXT and t not in DONE_STEPS.values():
        DONE_STEPS[idx] = t
done_count = len(DONE_STEPS)

# ---------------------------------------------------------------
# Render
# ---------------------------------------------------------------
# The finished document, line by line.
out = []
out.append("# Lisa Emulator - 1024-Step Roadmap")
out.append("")
out.append("The design-spec milestones (M0-M6), then the Lisa 2 family")
out.append("models (M7), polish for everyday use (M8: settings, disk swapping")
out.append("and real-world testing in lisarun's own window), Unix (M9: Xenix")
out.append("and Carthage, our own Pascal Unix) and releases (M10: the Mac app, then Linux, Windows")
out.append("and BSD), divided into exactly 1024 bite-sized, checkable steps,")
out.append("per the house doctrine of one meaningful bite per commit:")
out.append("**commit and push to GitHub early and often; never let a")
out.append("milestone exist only in the sandbox.**")
out.append("")
out.append("- Every step is independently completable and verifiable.")
out.append("- `Process` bites are the recurring cadence: run the suite,")
out.append("  commit, push, byte-verify. Do one whenever in doubt.")
out.append("- Milestone acceptance steps are the gates from design-spec.md.")
out.append("- Generated by `scripts/make_roadmap_1024.py`; edit there, not here.")
out.append("- A step is ticked `[x]` only when the code, tests or worklogs on")
out.append("  main show it done; the evidence for each is listed at the end.")
out.append("- Theorised expansion cards (an accelerator and a colour graphics")
out.append("  card) are planned after the 1024, in docs/roadmap-cards.md (M11).")
out.append("")
out.append("**Progress: %d of %d steps done.**" % (done_count, TARGET))
out.append("")
# A heading whenever the area changes, and a line with a check box for every
# step.
cur_m = None
i = 0
for m, text in STEPS:
    i += 1
    if m != cur_m:
        cur_m = m
        out.append("")
        out.append("## %s (steps %d-...)" % (m, i))
        # fix header range later
        out.append("")
    out.append("%d. [%s] %s" % (i, "x" if i in DONE_STEPS else " ", text))

# fix the section header ranges
import re
# The headings were written before it was known where an area ends. Find them
# again.
md = "\n".join(out)
lines = md.split("\n")
sections = {}
for idx, l in enumerate(lines):
    m = re.match(r"^## (\S+) \(steps (\d+)-\.\.\.\)$", l)
    if m:
        sections[m.group(1)] = idx
order = list(sections.items())
# This first loop has no effect: it only computes values that the next one
# computes again.
for k, (name, idx) in enumerate(order):
    start = int(re.match(r"^## \S+ \(steps (\d+)-\.\.\.\)$", lines[idx]).group(1))
    end = int(order[k + 1][1]) if False else None
# An area ends one step before the next begins, and the last one at 1024.
for k, (name, idx) in enumerate(order):
    start = int(re.search(r"\d+", lines[idx].split("steps")[1]).group(0))
    if k + 1 < len(order):
        nxt_idx = order[k + 1][1]
        end = int(re.search(r"\d+", lines[nxt_idx].split("steps")[1]).group(0)) - 1
    else:
        end = TARGET
    lines[idx] = "## %s (steps %d-%d)" % (name, start, end)

# Summary by area, then the evidence for every ticked step.
area_total, area_done = {}, {}
for idx, (m, _) in enumerate(STEPS, 1):
    area_total[m] = area_total.get(m, 0) + 1
    area_done[m] = area_done.get(m, 0) + (idx in DONE_STEPS)
lines.append("")
lines.append("## Progress by area")
lines.append("")
lines.append("| Area | Done | Steps |")
lines.append("|---|---|---|")
for m in area_total:
    lines.append("| %s | %d | %d |" % (m, area_done[m], area_total[m]))
lines.append("| **Total** | **%d** | **%d** |" % (done_count, TARGET))
lines.append("")
lines.append("## Evidence for ticked steps")
lines.append("")
for key, ev in EVIDENCE.items():
    # The numbers of the steps this evidence proves.
    nums = sorted(i for i, t in DONE_STEPS.items() if DONE_BY_TEXT[t] == key)
    # Put numbers that follow one another together as a range.
    runs, start, prev = [], None, None
    for n in nums:
        if start is None:
            start = prev = n
        elif n == prev + 1:
            prev = n
        else:
            runs.append((start, prev)); start = prev = n
    # The last range is still open.
    if start is not None:
        runs.append((start, prev))
    spans = ", ".join(str(a) if a == b else "%d-%d" % (a, b) for a, b in runs)
    word = "Step" if len(nums) == 1 else "Steps"
    lines.append("- %s %s: %s" % (word, spans, ev))

md = "\n".join(lines) + "\n"
with open("docs/roadmap-1024.md", "w") as f:
    f.write(md)
print("wrote docs/roadmap-1024.md with %d steps, %d done" % (i, done_count))
