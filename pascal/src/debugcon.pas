{ debugcon.pas - lisarun --debug: step, run and stop the Lisa from a
  command line, with breakpoints, registers, memory and machine-state
  snapshots.

  Commands, one a line on standard input (a script can be piped in):

    s [N]          step N instructions (default 1), then show the registers
    r [N]          run N instructions, or until a breakpoint, the OS
                   turning the power off or a double bus fault; Control-C
                   stops a run and comes back to the prompt
    b ADDR         set a breakpoint at ADDR (hex, logical PC); b alone lists
    d ADDR         delete a breakpoint
    x              show the registers (also shown after s and r)
    m ADDR [LEN]   show logical memory (hex, supervisor, the current MMU
                   map; reading an I/O address can have side effects)
    screen FILE    save the screen as a PBM image
    save FILE      save the whole machine state (savestate.pas)
    load FILE      put the machine back in a saved state
    q              quit (lisarun then ends as after a normal run)

  A blank line repeats the last s or r. ADDR and LEN are hex, with or
  without a $.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit debugcon;

{$mode objfpc}{$H+}

interface

uses SysUtils, Classes, machine;

type
  TScreenSaver = procedure(M: TLisaMachine; const FileName: string);
  TStateProc = function(M: TLisaMachine; const FileName: string; out Error: string): Boolean;

var
  { Set by lisarun: how to save the screen and the machine state. }
  DebugSaveScreen: TScreenSaver = nil;
  DebugSaveState: TStateProc = nil;
  DebugLoadState: TStateProc = nil;

{ Runs the console until q or the end of standard input. }
procedure DebugConsole(M: TLisaMachine);
{ The registers in one block, as x shows them. }
function RegisterText(M: TLisaMachine): string;

implementation

uses BaseUnix, Math, m68k;

var
  { Set by Control-C; the run loop looks at it between chunks. }
  Interrupted: Boolean = False;

{ A signal handler may do very little, so it only sets the flag. }
procedure OnSigInt(Sig: cint); cdecl;
begin
  Interrupted := True;
end;

{ The registers as text: the PC with the instruction there, SR with its bits
  named, the 16 registers, the two stack pointers and the cycle count. }
function RegisterText(M: TLisaMachine): string;
var i: Integer; sr: Word; op: string;
begin
  sr := M.Cpu.GetSR;
  try
    { Reading the instruction can fail with a bus error. }
    op := IntToHex(M.Bus.Read8(M.Cpu.PC, True), 2) + IntToHex(M.Bus.Read8(M.Cpu.PC + 1, True), 2);
  except
    on EM68kBusError do op := '....';
  end;
  Result := Format('PC=%.6x [%s] SR=%.4x (%s%s I%d %s%s%s%s%s)',
    [M.Cpu.PC and $FFFFFF, op, sr,
     { Copy with a length of 0 or 1 shows a flag's letter only if it is set. }
     Copy('T', 1, Ord((sr and $8000) <> 0)), Copy('S', 1, Ord((sr and $2000) <> 0)),
     (sr shr 8) and 7,
     Copy('X', 1, Ord((sr and $10) <> 0)), Copy('N', 1, Ord((sr and 8) <> 0)),
     Copy('Z', 1, Ord((sr and 4) <> 0)), Copy('V', 1, Ord((sr and 2) <> 0)),
     Copy('C', 1, Ord((sr and 1) <> 0))]) + LineEnding;
  for i := 0 to 7 do
    Result := Result + Format('D%d=%.8x ', [i, M.Cpu.D[i]]);
  Result := Result + LineEnding;
  for i := 0 to 7 do
    Result := Result + Format('A%d=%.8x ', [i, M.Cpu.A[i]]);
  Result := Result + LineEnding + Format('USP=%.8x SSP=%.8x cycles=%d%s%s%s',
    [M.Cpu.USP, M.Cpu.SSP, M.Cpu.Cycles,
     Copy(' stopped', 1, 8 * Ord(M.Cpu.Stopped)),
     Copy(' halted', 1, 7 * Ord(M.Cpu.Halted)),
     Copy(' powered-off', 1, 12 * Ord(M.Bus.IO.Cops.PoweredOff))]);
end;

{ A hex dump, 16 bytes a line; ".." for bytes that give a bus error. }
procedure ShowMemory(M: TLisaMachine; Addr, Len: LongWord);
var a, i: LongWord; line: string;
begin
  { counted, not compared with Addr + Len: near $FFFFFFFF that sum wrapped
    and the loop ran through 4 GB }
  if Len = 0 then Exit;               { 0 to -1 would run through 4 GB }
  if Len > $1000000 then Len := $1000000;
  line := '';
  for i := 0 to Int64(Len) - 1 do
  begin
    a := LongWord(Addr + i);
    if i mod 16 = 0 then line := Format('%.6x:', [a and $FFFFFF]);
    try
      line := line + ' ' + IntToHex(M.Bus.Read8(a, True), 2);
    except
      on EM68kBusError do line := line + ' ..';
    end;
    if ((i + 1) mod 16 = 0) or (i + 1 = Len) then WriteLn(line);
  end;
end;

{ A hex number with or without the $; False if it is not one. }
function HexArg(const S: string; out V: LongWord): Boolean;
var t: string; n: Int64;
begin
  t := Trim(S);
  if (t <> '') and (t[1] = '$') then Delete(t, 1, 1);
  Result := (t <> '') and TryStrToInt64('$' + t, n);
  if Result then V := LongWord(n);
end;

procedure DebugConsole(M: TLisaMachine);
var
  line, cmd, arg, last, err: string;
  parts: TStringArray;
  breaks: array of LongWord;
  n, done, a, l: LongWord;
  i: Integer;
  found: Boolean;
  act, old: SigActionRec;

  { True if the PC is at a breakpoint. }
  function AtBreak: Boolean;
  var k: Integer; pc: LongWord;
  begin
    pc := M.Cpu.PC and $FFFFFF;
    for k := 0 to High(breaks) do
      if breaks[k] = pc then Exit(True);
    Result := False;
  end;

  { Runs up to Count instructions and says why it stopped. }
  procedure RunFor(Count: QWord; Stepping: Boolean);
  var total: QWord; why: string;
  begin
    total := 0;
    why := '';
    Interrupted := False;
    while total < Count do
    begin
      if M.Bus.IO.Cops.PoweredOff then begin why := 'the OS turned the power off'; Break; end;
      if M.Cpu.Halted then begin why := 'halted (double bus fault)'; Break; end;
      if Interrupted then begin why := 'stopped (Control-C)'; Break; end;
      { With breakpoints set, one instruction at a time so none is
        passed; otherwise in chunks. The first instruction of a run is
        taken even at a breakpoint, so r continues past it. }
      if (Length(breaks) > 0) or Stepping then
      begin
        if (total > 0) and AtBreak then begin why := Format('breakpoint at %.6x', [M.Cpu.PC and $FFFFFF]); Break; end;
        if M.Run(1) = 0 then begin why := 'no progress'; Break; end;
        Inc(total);
      end
      else
      begin
        done := M.Run(Min(Count - total, QWord(100000)));
        Inc(total, done);
        if done = 0 then begin why := 'no progress'; Break; end;
      end;
    end;
    { The last instruction may also have ended at a breakpoint. }
    if (why = '') and (Length(breaks) > 0) and AtBreak then
      why := Format('breakpoint at %.6x', [M.Cpu.PC and $FFFFFF]);
    if why <> '' then WriteLn(Format('%d instructions; %s', [total, why]))
    else WriteLn(Format('%d instructions', [total]));
    WriteLn(RegisterText(M));
  end;

{ Control-C is caught for as long as the console runs, and the old handler is
  put back at the end. }
begin
  breaks := nil;
  last := '';
  FillChar(act, SizeOf(act), 0);
  act.sa_handler := SigActionHandler(@OnSigInt);
  FpSigAction(SIGINT, @act, @old);
  try
    WriteLn('lisarun debugger: s [N] step, r [N] run, b ADDR, d ADDR, x, m ADDR [LEN], screen FILE, save FILE, load FILE, q');
    WriteLn(RegisterText(M));
    while not EOF(Input) do
    begin
      Write('> ');
      Flush(Output);
      ReadLn(line);
      line := Trim(line);
      { A blank line repeats the last run or step. }
      if (line = '') then line := last;
      if line = '' then Continue;
      parts := line.Split([' ', #9], TStringSplitOptions.ExcludeEmpty);
      cmd := LowerCase(parts[0]);
      if Length(parts) > 1 then arg := parts[1] else arg := '';
      { The commands, as listed at the top of the unit. }
      if (cmd = 'q') or (cmd = 'quit') then Break
      else if cmd = 's' then
      begin
        n := StrToIntDef(arg, 1);
        RunFor(n, True);
        last := line;
      end
      else if cmd = 'r' then
      begin
        { Without a number: go on for as long as it takes. }
        if arg = '' then n := High(LongWord) else n := StrToIntDef(arg, 1);
        RunFor(n, False);
        last := line;
      end
      else if cmd = 'b' then
      begin
        if arg = '' then
        begin
          if Length(breaks) = 0 then WriteLn('no breakpoints');
          for i := 0 to High(breaks) do WriteLn(Format('breakpoint at %.6x', [breaks[i]]));
        end
        else if HexArg(arg, a) then
        begin
          SetLength(breaks, Length(breaks) + 1);
          breaks[High(breaks)] := a and $FFFFFF;
          WriteLn(Format('breakpoint at %.6x', [a and $FFFFFF]));
        end
        else WriteLn('b ADDR: ADDR in hex');
      end
      else if cmd = 'd' then
      begin
        found := False;
        { Backwards, because deleting moves the ones after it. }
        if HexArg(arg, a) then
          for i := High(breaks) downto 0 do
            if breaks[i] = a and $FFFFFF then
            begin
              Delete(breaks, i, 1);
              found := True;
            end;
        if found then WriteLn(Format('breakpoint at %.6x deleted', [a and $FFFFFF]))
        else WriteLn('no such breakpoint');
      end
      else if cmd = 'x' then WriteLn(RegisterText(M))
      else if cmd = 'm' then
      begin
        if not HexArg(arg, a) then begin WriteLn('m ADDR [LEN]: hex'); Continue; end;
        l := $40;
        if (Length(parts) > 2) and not HexArg(parts[2], l) then l := $40;
        ShowMemory(M, a, l);
      end
      else if cmd = 'screen' then
      begin
        if (arg <> '') and Assigned(DebugSaveScreen) then
        begin
          try
            DebugSaveScreen(M, arg);
            WriteLn('screen saved to ', arg);
          except
            on E: Exception do WriteLn('screen: ', E.Message);
          end;
        end
        else WriteLn('screen FILE.pbm');
      end
      else if (cmd = 'save') or (cmd = 'load') then
      begin
        if arg = '' then WriteLn(cmd, ' FILE')
        else if (cmd = 'save') and Assigned(DebugSaveState) then
        begin
          if DebugSaveState(M, arg, err) then WriteLn('state saved to ', arg)
          else WriteLn('save: ', err);
        end
        else if (cmd = 'load') and Assigned(DebugLoadState) then
        begin
          if DebugLoadState(M, arg, err) then
          begin
            WriteLn('state loaded from ', arg);
            WriteLn(RegisterText(M));
          end
          else WriteLn('load: ', err);
        end
        else WriteLn(cmd, ': not available');
      end
      else WriteLn('unknown command: ', cmd);
    end;
  finally
    FpSigAction(SIGINT, @old, nil);
  end;
end;

end.
