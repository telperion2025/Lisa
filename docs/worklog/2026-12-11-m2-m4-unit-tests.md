# 2026-12-11: M2 and M4 device unit tests

Unit tests for the 6522 VIAs, the E-clock scheduler, the screen and the
ProFile/Widget hard disks, each a small Free Pascal program run by
`make test`. They drive the same units `lisarun` uses, with no ROM.

## VIA (`make viatest`, 144 checks)

`pascal/tests/viatest.pas` has one section per roadmap step: port A and
B reads and writes with their DDRs, T1 free-run (period N+1.5 E clocks
rounded to N+1 ticks here) and one-shot, T2 timed and counting PB6
pulses, timer interrupts, CA1/CA2 and CB1/CB2, the shift register, IFR,
IER, PCR and ACR.

Writing the tests found gaps in `TVIA6522`, now filled:

- The **PCR** was not stored. Register 12 now reads back, CA1/CB1 take
  the active edge it selects, and CA2/CB2 work as inputs (either edge,
  independent or not), handshake outputs and pulse outputs.
- Reading or writing port A cleared nothing. It now clears CA1 and CA2
  (CA2 only when not independent); port B does the same for CB1/CB2.
  Register 15 reads port A without touching the flags.
- The **shift register** only free-ran in mode 100. Modes 001/101
  (T2 rate), 010/110 (E clock) and 011/111 (CB1 edges, set from a test
  through `SetCB1`) now shift eight bits, drive CB2 for output modes and
  set IFR bit 2.
- The parallel port's BSY line (ProFile and the parallel card) now goes
  through `SetCA1`, so an edge sets IFR bit 1 under the PCR's rule.

`lisa_emu/core/via.py` got the same PCR, port-flag and shift-register
behaviour. With only the Pascal side changed, `make lockstep` stopped
matching at line 2,244,441: the boot ROM starts the shift register, and
the Pascal VIA set IFR bit 2 where Python did not. With both changed the
3,000,000-step trace matches again.

## Scheduler (`make schedtest`, 33 checks)

`TLisaMachine.CpuHook` gives the I/O one E clock per 10 CPU cycles
(`--speed` turbo: one per instruction), plus one per I/O access while the
floppy controller runs. The tests count those, see 59 to 60 retrace
interrupts per emulated second, catch up while the CPU is stopped, run
1M cycles twice to the same state, reset mid-run, and watch the 6504's
ST_ALIVE counter move in step with the 68000.

## Video (`make videotest`, 32 checks)

The frame conversion moved out of `display.pas` into
`pascal/src/videoframe.pas` (`FrameBase`, `FrameBytes`,
`FrameToPixels`), shared with `--screen` in `inputscript.pas`, so it can
be tested without SDL. Checks: the latch at $FCE800 (bits 5-0 are
physical address bits 20-15, D7/D6 ignored, write-only), page switching,
clear and inverse screens, full frames, word writes inside a line, and
writes between two frames.

## ProFile and Widget (`make hdtest`, 87 checks)

`pascal/tests/hdtest.pas` talks to the drives through VIA1 as the OS
driver does (CMD on PB4, BSY on PB1/CA1, the $01 / cmd+2 / $06
handshake). Profile commands 5-12 cover write-verify, reads and writes
past the last block, a host that answers a response with something
other than $55, a reset pulse mid-command, the BSY edges through CA1 and
the PCR, and writes with retry counts. Widget commands 1-12 cover the
status and device-id blocks, the 19,456-block size, the native $26
multi-block reads and writes, the spare table ($12 $0D), the state
registers ($13 $01 $05), the check byte and unknown commands. Image
checks 3-12 cover a missing image (a blank drive), saving only after a
write, every block surviving save and reopen on both drives, a short
write padded with zeros, the Office System ProFile image
(`build/office-hd.img`) read and written back, and the parallel card's
second drive saved to its own file.
