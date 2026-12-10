{ lisarun - boot a Lisa 2 from ROM H and a floppy image.

    lisarun [--disk PATH] [--steps N] [--trace] [--trace-from N] [--profile]
            [--dump ADDR:LEN] [--watch ADDR:LEN] [--mmu] [--rom-dir DIR]
            [--no-forcing] [--no-fdc] [--fdc-log] [--exceptions] [--screen FILE.pbm]

  --profile prints the 40 busiest PCs and the exceptions taken; --dump prints
  logical memory (hex ADDR:LEN, supervisor view) after the run; --mmu prints
  every segment that is not invalid; --watch reports each write to a logical
  range (hex ADDR:LEN) with the step and PC; --fdc-log prints each floppy
  controller command; --exceptions prints each bus error and each exception
  other than interrupts and TRAPs; --screen saves the frame buffer the
  video latch points at as a 720x364 PBM image. --no-fdc leaves the floppy
  controller out and lets invalid MMU segments pass through, as the Python
  reference does (lockstep uses it).

  --trace writes one line per step to standard output (the lockstep format,
  see machine.pas); the summary goes to standard error.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program lisarun;

{$mode objfpc}{$H+}{$R-}{$Q-}

uses SysUtils, DateUtils, Math, m68k, lisammu, machine, bringup, floppyctl;

var
  M: TLisaMachine;
  steps, done: QWord;
  disk, romDir, screenFile: string;
  forcing: Boolean;
  i: Integer;
  t0: TDateTime;
  ms: Int64;
  outBuf: array[0..1 shl 20 - 1] of Char;
  dumps: array of string;
  showMmu: Boolean;

{ The frame buffer, read from physical memory, as a binary PBM (1 = black,
  as on the Lisa [S]). }
procedure SaveScreen(const Path: string);
var f: File; hdr: string; base: LongWord;
begin
  base := LongWord(M.Bus.IO.VideoLatch and $3F) shl 15;
  hdr := 'P4' + #10 + '720 364' + #10;
  AssignFile(f, Path);
  Rewrite(f, 1);
  BlockWrite(f, hdr[1], Length(hdr));
  BlockWrite(f, M.Bus.Mem[base], 90 * 364);
  CloseFile(f);
  WriteLn(StdErr, Format('screen: latch %.2x, frame buffer at %.6x, saved to %s',
    [M.Bus.IO.VideoLatch, base, Path]));
end;

procedure DumpMemory(const Spec: string);
{ ADDR:LEN in hex, logical (supervisor, current MMU state); 16 bytes a line }
var p: Integer; addr, len, a: LongWord; line: string;
begin
  p := Pos(':', Spec);
  addr := StrToInt('$' + Copy(Spec, 1, p - 1));
  len := StrToInt('$' + Copy(Spec, p + 1, 255));
  a := addr;
  while a < addr + len do
  begin
    if (a - addr) mod 16 = 0 then line := Format('%.6x:', [a]);
    try
      line := line + ' ' + IntToHex(M.Bus.Read8(a, True), 2);
    except
      on EM68kBusError do line := line + ' ..';
    end;
    Inc(a);
    if ((a - addr) mod 16 = 0) or (a = addr + len) then WriteLn(line);
  end;
end;

procedure DumpMmu;
var ctx, seg: Integer; r: TSegReg;
begin
  for ctx := 0 to 3 do
    for seg := 0 to 127 do
    begin
      r := M.Bus.Mmu.Regs[ctx, seg];
      if (r.Slim and $F00) <> $C00 then
        WriteLn(Format('ctx %d seg %.2x  sorg %.4x slim %.3x', [ctx, seg, r.Sorg, r.Slim]));
    end;
end;

procedure DumpProfile;
var i, j, best: Integer; pcs: array[0..39] of LongWord; counts: array[0..39] of LongWord;
    c: LongWord; k: Integer;
begin
  for i := 0 to 39 do begin pcs[i] := 0; counts[i] := 0; end;
  for i := 0 to High(M.PCCount) do
  begin
    c := M.PCCount[i];
    if c <= counts[39] then Continue;
    k := 39;
    while (k > 0) and (counts[k - 1] < c) do
    begin
      counts[k] := counts[k - 1]; pcs[k] := pcs[k - 1]; Dec(k);
    end;
    counts[k] := c; pcs[k] := i;
  end;
  WriteLn('top PCs (steps):');
  for i := 0 to 39 do
    if counts[i] > 0 then WriteLn(Format('  %.6x %d', [pcs[i], counts[i]]));
  WriteLn('interrupts taken (level: count):');
  for j := 1 to 7 do
    if M.IrqCount[j] > 0 then WriteLn(Format('  %d: %d', [j, M.IrqCount[j]]));
  WriteLn('exceptions taken (vector: count):');
  for j := 0 to 255 do
    if M.VecCount[j] > 0 then WriteLn(Format('  %d: %d', [j, M.VecCount[j]]));
  best := 0;
  if best = 0 then ;
end;

begin
  steps := 8000000;
  disk := GetUserDir + 'mirrors/bitsavers-lisa/bits/workshop_3.0/688-0036_Pascal_Workshop_3.0_1.dc42';
  romDir := 'images/roms/lisa';
  forcing := True;
  M := TLisaMachine.Create;
  i := 1;
  while i <= ParamCount do
  begin
    if ParamStr(i) = '--trace' then M.Trace := True
    else if (ParamStr(i) = '--trace-from') and (i < ParamCount) then begin Inc(i); M.Trace := True; M.TraceFrom := StrToQWord(ParamStr(i)); end
    else if ParamStr(i) = '--profile' then begin M.Profile := True; SetLength(M.PCCount, $1000000); end
    else if (ParamStr(i) = '--dump') and (i < ParamCount) then begin Inc(i); SetLength(dumps, Length(dumps) + 1); dumps[High(dumps)] := ParamStr(i); end
    else if ParamStr(i) = '--mmu' then showMmu := True
    else if (ParamStr(i) = '--screen') and (i < ParamCount) then begin Inc(i); screenFile := ParamStr(i); end
    else if ParamStr(i) = '--no-fdc' then M.Bus.IO.FdcEnabled := False
    else if ParamStr(i) = '--exceptions' then M.Cpu.ExcLog := True
    else if ParamStr(i) = '--fdc-log' then M.Bus.IO.Fdc.Log := True
    else if (ParamStr(i) = '--watch') and (i < ParamCount) then
    begin
      Inc(i);
      M.Bus.WatchLo := StrToInt('$' + Copy(ParamStr(i), 1, Pos(':', ParamStr(i)) - 1));
      M.Bus.WatchHi := M.Bus.WatchLo + LongWord(StrToInt('$' + Copy(ParamStr(i), Pos(':', ParamStr(i)) + 1, 255))) - 1;
      M.Bus.WatchCpu := M.Cpu;
    end
    else if ParamStr(i) = '--no-forcing' then forcing := False
    else if (ParamStr(i) = '--steps') and (i < ParamCount) then begin Inc(i); steps := StrToQWord(ParamStr(i)); end
    else if (ParamStr(i) = '--disk') and (i < ParamCount) then begin Inc(i); disk := ParamStr(i); end
    else if (ParamStr(i) = '--rom-dir') and (i < ParamCount) then begin Inc(i); romDir := ParamStr(i); end
    else
    begin
      WriteLn(StdErr, 'usage: lisarun [--disk PATH] [--steps N] [--trace] [--trace-from N] [--profile] [--dump ADDR:LEN] [--watch ADDR:LEN] [--mmu] [--rom-dir DIR] [--no-forcing] [--no-fdc] [--fdc-log] [--exceptions] [--screen FILE.pbm]');
      Halt(2);
    end;
    Inc(i);
  end;
  SetTextBuf(Output, outBuf, SizeOf(outBuf));

  M.LoadRomPair(IncludeTrailingPathDelimiter(romDir) + 'lisa2_boot_lo_H.bin',
                IncludeTrailingPathDelimiter(romDir) + 'lisa2_boot_hi_H.bin');
  if disk <> '' then M.InsertDisk(disk);
  { The floppy stubs stand in for the controller; with it they are not
    needed. They stay for --no-fdc, which matches the Python reference. }
  if not M.Bus.IO.FdcEnabled then InstallFloppyBootStubs(M)
  { Invalid segments bus-error, as on the hardware: the OS loads absent
    code segments from the disk on that fault. The pass-through stays for
    --no-fdc, which matches the Python reference. }
  else M.Bus.Mmu.Bringup := False;
  if forcing then InstallBootForcing(M);
  M.PowerOn;

  t0 := Now;
  done := M.Run(steps);
  ms := MilliSecondsBetween(Now, t0);
  Flush(Output);
  WriteLn(StdErr, Format('%d steps in %d ms (%.2fM/s); PC=%.6x SR=%.4x setup=%d ctx=%d',
    [done, ms, done / Max(ms, 1) / 1000, M.Cpu.PC and $FFFFFF, M.Cpu.GetSR,
     Ord(M.Bus.Mmu.Setup), M.Bus.Mmu.Context]));
  if M.Cpu.Halted then WriteLn(StdErr, 'halted: double bus fault')
  else if M.Cpu.Stopped then WriteLn(StdErr, 'stopped (STOP instruction)');
  with M.Bus.IO.Fdc do
    WriteLn(StdErr, Format('floppy controller: %d commands, %d sectors read, %d written; IST %.2x IMSK %.2x',
      [Commands, DiskReads, DiskWrites, Ram[ST_IST], Ram[ST_IMSK]]));
  if screenFile <> '' then SaveScreen(screenFile);
  if M.Profile then DumpProfile;
  for i := 0 to High(dumps) do DumpMemory(dumps[i]);
  if showMmu then DumpMmu;
  Flush(Output);
  M.Free;
end.
