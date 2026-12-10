{ lisarun - boot a Lisa 2 from ROM H and a floppy image.

    lisarun [--disk PATH] [--steps N] [--trace] [--rom-dir DIR] [--no-forcing]

  --trace writes one line per step to standard output (the lockstep format,
  see machine.pas); the summary goes to standard error.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program lisarun;

{$mode objfpc}{$H+}{$R-}{$Q-}

uses SysUtils, DateUtils, Math, m68k, machine, bringup;

var
  M: TLisaMachine;
  steps, done: QWord;
  disk, romDir: string;
  forcing: Boolean;
  i: Integer;
  t0: TDateTime;
  ms: Int64;
  outBuf: array[0..1 shl 20 - 1] of Char;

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
    else if ParamStr(i) = '--no-forcing' then forcing := False
    else if (ParamStr(i) = '--steps') and (i < ParamCount) then begin Inc(i); steps := StrToQWord(ParamStr(i)); end
    else if (ParamStr(i) = '--disk') and (i < ParamCount) then begin Inc(i); disk := ParamStr(i); end
    else if (ParamStr(i) = '--rom-dir') and (i < ParamCount) then begin Inc(i); romDir := ParamStr(i); end
    else
    begin
      WriteLn(StdErr, 'usage: lisarun [--disk PATH] [--steps N] [--trace] [--rom-dir DIR] [--no-forcing]');
      Halt(2);
    end;
    Inc(i);
  end;
  SetTextBuf(Output, outBuf, SizeOf(outBuf));

  M.LoadRomPair(IncludeTrailingPathDelimiter(romDir) + 'lisa2_boot_lo_H.bin',
                IncludeTrailingPathDelimiter(romDir) + 'lisa2_boot_hi_H.bin');
  if disk <> '' then M.InsertDisk(disk);
  InstallFloppyBootStubs(M);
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
  M.Free;
end.
