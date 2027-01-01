{ schedtest - unit checks of the scheduling in TLisaMachine (machine.pas)
  and TLisaIO.Tick (lisaio.pas): how the 68000's steps and clock cycles
  turn into E clocks for the devices, one section per roadmap step "M2
  scheduler unit: ...". The machine runs short 68000 programs from RAM
  with the MMU's setup mode off and segment 0 mapping RAM 1:1; segment
  $7E is the I/O space, so the programs reach $FCxxxx as the OS does.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program schedtest;

{$mode objfpc}{$H+}

uses SysUtils, m68k, lisaio, lisabus, machine, floppyctl, videotiming, osmouse;

const
  { MOVE.W #$2000,SR; L: ADDQ.L #1,D0; BRA L }
  P_SPIN: array[0..7] of Byte = ($46,$FC,$20,$00,$52,$80,$60,$FC);
  { level 1 handler: TST.B $FCE018; TST.B $FCE01A; ADDQ.L #1,D7; RTE }
  P_VRH: array[0..15] of Byte = ($4A,$39,$00,$FC,$E0,$18,$4A,$39,$00,$FC,
    $E0,$1A,$52,$87,$4E,$73);
  { MOVE.W #$2000,SR; L: STOP #$2000; ADDQ.L #1,D1; BRA L }
  P_STOP: array[0..11] of Byte = ($46,$FC,$20,$00,$4E,$72,$20,$00,$52,$81,
    $60,$F8);
  { L: NOP; BRA L }
  P_NOPS: array[0..3] of Byte = ($4E,$71,$60,$FC);
  { L: TST.B $FCF801; BRA L }
  P_IOREAD: array[0..7] of Byte = ($4A,$39,$00,$FC,$F8,$01,$60,$F8);
  { L: MOVE.B $FCC051,D2 (the floppy controller's alive counter);
    MOVE.B D2,(A0)+; CMPA.L #$3000,A0; BNE L; STOP #$2700 }
  P_ALIVE: array[0..19] of Byte = ($14,$39,$00,$FC,$C0,$51,$10,$C2,$B1,$FC,
    $00,$00,$30,$00,$66,$F0,$4E,$72,$27,$00);
  { MOVEQ #0,D0; LEA $4000,A0; MOVE.W #999,D1;
    L: ADD.L D1,D0; MOVE.L D0,(A0)+; DBF D1,L; STOP #$2700 }
  P_WORK: array[0..23] of Byte = ($70,$00,$41,$F9,$00,$00,$40,$00,$32,$3C,
    $03,$E7,$D0,$81,$20,$C0,$51,$C9,$FF,$FA,$4E,$72,$27,$00);

  CODE = $1000;
  HANDLER = $2000;
  E_PER_SECOND = 509376;        { 5.09376 MHz / 10 }

var
  Failures: Integer = 0;
  Checks: Integer = 0;
  Section: string;

procedure Check(Cond: Boolean; const What: string);
begin
  Inc(Checks);
  if not Cond then
  begin
    WriteLn('FAIL [', Section, ']: ', What);
    Inc(Failures);
  end;
end;

{ Big-endian long words in RAM. }
procedure Poke32(M: TLisaMachine; A, V: LongWord);
begin
  M.Bus.Mem[A] := V shr 24; M.Bus.Mem[A + 1] := V shr 16;
  M.Bus.Mem[A + 2] := V shr 8; M.Bus.Mem[A + 3] := V;
end;

function Peek32(M: TLisaMachine; A: LongWord): LongWord;
begin
  Result := (LongWord(M.Bus.Mem[A]) shl 24) or (LongWord(M.Bus.Mem[A + 1]) shl 16) or
            (LongWord(M.Bus.Mem[A + 2]) shl 8) or M.Bus.Mem[A + 3];
end;

{ A machine with Prog at CODE, the level 1 autovector at HANDLER (the
  retrace handler), SSP $8000 and the I/O space on segment $7E. }
function NewMachine(const Prog: array of Byte; Cycle: Boolean): TLisaMachine;
var i: Integer;
begin
  Result := TLisaMachine.Create($200000);   { 2 MB: RAM from 0, where the programs are }
  Result.CycleTiming := Cycle;
  with Result.Bus do
  begin
    Mmu.Setup := False;
    Mmu.Regs[0, $7E].Sorg := 0;         { segment $7E is $FC0000-$FDFFFF }
    Mmu.Regs[0, $7E].Slim := $0900;     { type 9: I/O space }
    for i := 0 to High(Prog) do Mem[CODE + LongWord(i)] := Prog[i];
    for i := 0 to High(P_VRH) do Mem[HANDLER + LongWord(i)] := P_VRH[i];
  end;
  Poke32(Result, 0, $8000);
  Poke32(Result, 4, CODE);
  Poke32(Result, 25 * 4, HANDLER);       { level 1 autovector }
  Result.PowerOn;
end;

{ How many E clocks the devices get for the instructions run. }
procedure CycleBudget;
var M: TLisaMachine;
begin
  Section := 'cycle budget accounting';
  { CycleTiming: one E clock per 10 CPU cycles the steps took, each step
    brought up to a multiple of 4: a BRA's 10 cycles take 12 }
  M := NewMachine(P_NOPS, True);
  M.Run(10000);
  Check(M.Cpu.Cycles = 5000 * 4 + 5000 * 10,
    Format('NOP (4) + BRA (10) cycles: %d', [M.Cpu.Cycles]));
  { the hook runs before each step, so the last step's cycles are not yet
    counted }
  Check(M.Bus.IO.Ticks = (5000 * 4 + 4999 * 12) div 10,
    Format('E clocks = clocks before the last step / 10 (%d vs %d)',
      [M.Bus.IO.Ticks, (5000 * 4 + 4999 * 12) div 10]));
  M.Free;
  { Turbo: one E clock per instruction }
  M := NewMachine(P_NOPS, False);
  M.Run(10000);
  Check(M.Bus.IO.Ticks = 10000, Format('turbo: one E clock a step (%d)', [M.Bus.IO.Ticks]));
  M.Free;
  { each I/O access owes one more E clock (the VPA wait) }
  M := NewMachine(P_IOREAD, False);
  M.Run(10000);
  Check(M.Bus.IO.Ticks = 10000 + 5000,
    Format('turbo: 5000 I/O reads add 5000 E clocks (%d)', [M.Bus.IO.Ticks]));
  M.Free;
end;

{ E clocks a frame: 2.5 video states to an E clock. }
function FramePeriod: Integer;
begin
  Result := LisaVideoTiming.Count * 2 div 5;
end;

{ The retrace interrupt must come 60 times in a second of the Lisa's time. }
procedure RefreshRate;
var M: TLisaMachine; n: QWord;
begin
  Section := 'refresh event rate';
  M := NewMachine(P_SPIN, True);
  M.Bus.IO.VrEnabled := True;
  { one emulated second }
  n := 0;
  while M.Bus.IO.Ticks < E_PER_SECOND do Inc(n, M.Run(1000));
  { the video state PROM's frame: 21,224 states of 4 CPU clocks, 60.0 Hz }
  Check((M.Cpu.D[7] >= 59) and (M.Cpu.D[7] <= 61),
    Format('60 retrace interrupts in an emulated second (%d)', [M.Cpu.D[7]]));
  Check(M.IrqCount[1] = M.Cpu.D[7], 'each one taken once, at level 1');
  M.Free;
  { the period itself }
  M := NewMachine(P_SPIN, True);
  M.Bus.IO.VrEnabled := True;
  while M.Cpu.D[7] = 0 do M.Run(1);
  n := M.Bus.IO.Ticks;
  while M.Cpu.D[7] = 1 do M.Run(1);
  n := M.Bus.IO.Ticks - n;
  Check((n >= FramePeriod - 1) and (n <= FramePeriod + 1),
    Format('one frame is %d E clocks (got %d)', [FramePeriod, n]));
  M.Free;
end;

{ Step 389: the frame at line rate, from the video state PROM. }
procedure LineRate;
var T: TVideoTiming; M: TLisaMachine; i, lastLine: Integer; ok: Boolean;
begin
  Section := 'video timing at line rate';
  T := LisaVideoTiming;
  Check(T.FromProm, 'the Lisa''s timing comes from the PROM');
  Check(T.Count = 21224, Format('21,224 states a frame (%d)', [T.Count]));
  Check(T.Lines = 379, Format('379 lines (%d)', [T.Lines]));
  Check(T.StatesPerLine = 56, Format('56 states (896 dots) a line (%d)', [T.StatesPerLine]));
  Check(T.ShownLines = 364, Format('the interrupt is asked for from line 364 (%d)', [T.ShownLines]));
  ok := True;
  for i := 0 to T.Count - 1 do
    if T.States[i].Display and (T.States[i].Line < 364) and (T.States[i].X < 720) then
      if T.States[i].Address <> T.States[i].Line * 45 + T.States[i].X div 16 then ok := False;
  Check(ok, '45 words a shown line: the address is line * 45 + dot / 16 on all 364 lines');
  { the interrupt comes as the beam reaches line 364, at the same place in
    every frame }
  M := NewMachine(P_SPIN, True);
  M.Bus.IO.VrEnabled := True;
  lastLine := -1;
  ok := True;
  for i := 1 to 5 do
  begin
    while M.Cpu.D[7] < LongWord(i) do M.Run(1);
    if (M.Bus.IO.VideoLine < 364) or (M.Bus.IO.VideoLine > 365) then ok := False;
    if (lastLine >= 0) and (M.Bus.IO.VideoLine <> lastLine) then ok := False;
    lastLine := M.Bus.IO.VideoLine;
  end;
  Check(ok, Format('each interrupt is taken on line 364 (line %d)', [lastLine]));
  M.Free;
  { the Mac XL keeps the plain 60 Hz frame }
  M := NewMachine(P_SPIN, True);
  M.Bus.IO.UseMacXLScreen;
  Check(M.Bus.IO.Video.Count * 2 div 5 = VR_PERIOD, 'Mac XL: the 8490 E clock frame');
  M.Free;
end;

{ While the CPU is stopped the devices go on. }
procedure IdleCatchUp;
var M: TLisaMachine; t: QWord;
begin
  Section := 'idle catch-up behavior';
  M := NewMachine(P_STOP, True);
  M.Bus.IO.VrEnabled := True;
  M.Run(3);
  Check(M.Cpu.Stopped, 'STOP stops the CPU');
  t := M.Bus.IO.Ticks;
  M.Run(1000);
  Check(M.Bus.IO.Ticks > t, 'devices keep running while stopped');
  Check(M.Cpu.D[1] = 0, 'no instruction runs while stopped');
  { the retrace wakes it once a frame }
  while M.Bus.IO.Ticks < 10 * FramePeriod + 100 do M.Run(1000);
  Check((M.Cpu.D[7] = 10) and (M.Cpu.D[1] = 10),
    Format('10 frames: 10 interrupts and 10 wake-ups (%d, %d)', [M.Cpu.D[7], M.Cpu.D[1]]));
  { a stopped step costs 4 cycles, so 10 stopped steps are 4 E clocks }
  M.Free;
  M := NewMachine(P_STOP, True);
  M.Run(2);
  t := M.Bus.IO.Ticks;
  M.Run(100);
  Check(M.Bus.IO.Ticks - t = 40, Format('100 stopped steps: 40 E clocks (%d)', [M.Bus.IO.Ticks - t]));
  M.Free;
end;

{ The Lisa's cursor location (osmouse.pas) is not read while the MMU is in
  setup mode: MousX's logical address is then a physical one, and the window
  steered by whatever was there. }
procedure MouseMapOff;
const
  { MOVE.L $020100,D0; MOVE.W D0,D1; SWAP D0; RTS: LibHW's MouseLocation }
  P_MOUSELOC: array[0..11] of Byte = ($20,$39,$00,$02,$01,$00,$32,$00,$48,$40,$4E,$75);
var M: TLisaMachine; mouse: TOsMouse; i, x, y: Integer;
begin
  Section := 'mouse location';
  M := NewMachine(P_NOPS, False);
  M.Bus.Mmu.Regs[0, 1].Sorg := $200;    { segment 1 at $40000 }
  M.Bus.Mmu.Regs[0, 1].Slim := $0700;   { type 7: read and write }
  for i := 0 to High(P_MOUSELOC) do M.Bus.Mem[$3000 + i] := P_MOUSELOC[i];
  Poke32(M, $40100, (300 shl 16) or 200);
  Poke32(M, $20100, (252 shl 16) or 57352);
  Poke32(M, $824, $10000);              { not the Mac's ScrnBase: no MacWorks }
  mouse := TOsMouse.Create;
  Check(mouse.XY(M, x, y) and (x = 300) and (y = 200), 'mapped: 300,200');
  M.Bus.Mmu.Setup := True;
  Check(mouse.MapOff(M) and not mouse.XY(M, x, y), 'setup mode: no location');
  M.Bus.Mmu.Setup := False;
  Check(mouse.XY(M, x, y) and (x = 300) and (y = 200), 'mapped again: the location is back');
  mouse.Free;
  M.Free;
end;

{ Two runs of the same program must end the same to the last clock. }
procedure LongRun;
var A, B: TLisaMachine; i: Integer; same: Boolean; clocks: Int64;
begin
  Section := 'long-run stability (1M cycles)';
  A := NewMachine(P_WORK, True);
  B := NewMachine(P_WORK, True);
  A.Bus.IO.VrEnabled := True;
  B.Bus.IO.VrEnabled := True;
  { the work loop ends in STOP #$2700; run on past 1M cycles }
  clocks := 0;
  while A.Cpu.Cycles < 1000000 do
  begin
    { what the last step took, in memory slots of 4 clocks }
    Inc(clocks, (A.Cpu.LastCycles + 3) and not 3);
    A.Run(1);
  end;
  while B.Cpu.Cycles < 1000000 do B.Run(1);
  Check(not A.Cpu.Halted, 'no halt in 1M cycles');
  Check(Peek32(A, $4000 + 999 * 4) = 499500, Format('work loop sum 0..999 = %d', [Peek32(A, $4000 + 999 * 4)]));
  Check(A.Cpu.Cycles = B.Cpu.Cycles, 'two runs take the same cycles');
  Check(A.Bus.IO.Ticks = B.Bus.IO.Ticks, 'and the same E clocks');
  Check(A.Bus.IO.Ticks = clocks div 10,
    'no E clocks lost or gained over 1M cycles');
  same := True;
  for i := 0 to $FFFF do if A.Bus.Mem[i] <> B.Bus.Mem[i] then same := False;
  Check(same, 'and leave the same memory');
  A.Free; B.Free;
  { spin with retrace interrupts for 10M cycles }
  A := NewMachine(P_SPIN, True);
  A.Bus.IO.VrEnabled := True;
  while A.Cpu.Cycles < 10000000 do A.Run(100000);
  Check(not A.Cpu.Halted and (A.Cpu.D[7] > 0), 'spin + interrupts for 10M cycles');
  Check(Abs(Int64(A.Cpu.D[7]) - Int64(A.Bus.IO.Ticks div FramePeriod)) <= 1,
    Format('one interrupt a frame over %d frames', [A.Bus.IO.Ticks div FramePeriod]));
  A.Free;
end;

{ A reset must start the program again, but not turn time back. }
procedure ResetMidRun;
var M: TLisaMachine; t: QWord;
begin
  Section := 'reset mid-run';
  M := NewMachine(P_WORK, True);
  M.Run(1500);                                 { part way through the loop }
  Check(not M.Cpu.Stopped, 'still running at the reset');
  t := M.Bus.IO.Ticks;
  M.PowerOn;
  Check((M.Cpu.PC = CODE) and (M.Cpu.A[7] = $8000), 'reset reloads PC and SSP from the vectors');
  Check((M.Cpu.SRHigh and $2700) = $2700, 'reset sets supervisor, mask 7');
  while not M.Cpu.Stopped do M.Run(100);
  Check(Peek32(M, $4000 + 999 * 4) = 499500, 'the program reruns to the same answer');
  Check(M.Bus.IO.Ticks > t, 'emulated time runs on through the reset');
  M.Free;
end;

{ The CPU and the floppy controller side by side. }
procedure TwoCpuInterleave;
var M: TLisaMachine; i, d, d0: Integer; steady: Boolean;
begin
  Section := 'two-CPU interleave sanity';
  { The floppy controller (the 6504's work, floppyctl.pas) runs on the E
    clock between the 68000's steps: its alive counter at $FCC051 counts
    one a clock while idle, and the 68000 sees it move in step. }
  M := NewMachine(P_ALIVE, False);
  M.Cpu.A[0] := $2000;
  M.Run(20000);
  Check(M.Cpu.Stopped, 'sampling loop finished');
  Check(M.Bus.IO.Fdc.Ticks = M.Bus.IO.Ticks, 'the controller ticks with every E clock');
  steady := True;
  d0 := (M.Bus.Mem[$2101] - M.Bus.Mem[$2100]) and $FF;
  for i := $2100 to $2FFE do
  begin
    d := (M.Bus.Mem[i + 1] - M.Bus.Mem[i]) and $FF;
    if d <> d0 then steady := False;
  end;
  { turbo: 4 steps and 1 I/O wait a sample }
  Check(steady and (d0 = 5), Format('each 68000 sample is 5 controller clocks on (%d)', [d0]));
  M.Free;
  M := NewMachine(P_ALIVE, True);
  M.Cpu.A[0] := $2000;
  M.Run(20000);
  Check(M.Bus.IO.Fdc.Ticks = M.Bus.IO.Ticks, 'cycle timing: still one tick each');
  d := (M.Bus.Mem[$2F00] - M.Bus.Mem[$2100]) and $FF;
  Check(d <> 0, 'cycle timing: the counter moves under the 68000');
  M.Free;
end;

{ The VIAs' clock against the E clock, on both I/O boards. }
procedure ClockRatio;
var M: TLisaMachine; IO: TLisaIO; i: Integer; c0: Word;
begin
  Section := 'clock ratio 10:1 (E clock)';
  M := NewMachine(P_NOPS, True);
  M.Run(1000000);
  Check(M.Bus.IO.Ticks = (500000 * 4 + 499999 * 12) div 10,
    Format('%d cycles, %d E clocks', [M.Cpu.Cycles, M.Bus.IO.Ticks]));
  M.Free;
  { a VIA timer counts once an E clock on a Lisa 2/5... }
  IO := TLisaIO.Create;
  IO.Via1.Write(4, $FF); IO.Via1.Write(5, $FF);
  c0 := IO.Via1.T1Counter;
  IO.Via1.Tick;   { the write's load }
  for i := 1 to 1000 do IO.Tick;
  Check(c0 - IO.Via1.T1Counter = 1000, 'VIA on the E clock: 1000 counts in 1000 clocks');
  IO.Free;
  { ...and 2.5 times an E clock on a Lisa 2/10 (VIAs at CPU/4) }
  IO := TLisaIO.Create;
  IO.FastVias := True;
  IO.Via1.Write(4, $FF); IO.Via1.Write(5, $FF);
  c0 := IO.Via1.T1Counter;
  IO.Via1.Tick;   { the write's load }
  for i := 1 to 1000 do IO.Tick;
  Check(c0 - IO.Via1.T1Counter = 2500, Format('VIA at CPU/4: 2500 counts in 1000 E clocks (%d)',
    [c0 - IO.Via1.T1Counter]));
  IO.Free;
end;

begin
  CycleBudget;
  RefreshRate;
  LineRate;
  IdleCatchUp;
  MouseMapOff;
  LongRun;
  ResetMidRun;
  TwoCpuInterleave;
  ClockRatio;
  if Failures = 0 then WriteLn(Format('schedtest: all %d checks passed', [Checks]))
  else
  begin
    WriteLn(Format('schedtest: %d of %d checks failed', [Failures, Checks]));
    Halt(1);
  end;
end.
