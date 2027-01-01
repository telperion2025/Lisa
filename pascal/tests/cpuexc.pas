{ cpuexc - 68000 exception checks the random Musashi vectors do not reach:
  interrupt autovectors at every level against every mask (68000 PRM
  6.3.2), and PC-relative addressing and branches wrapping at 16 MB (the
  68000 drives 24 address lines). A plain 16 MB RAM bus, no MMU.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program cpuexc;

{$mode objfpc}{$H+}

uses SysUtils, m68k;

type
  { 16 MB of plain RAM; addresses wrap at 24 bits. }
  TRamBus = class(TM68kBus)
  public
    Mem: array of Byte;
    constructor Create;
    function Read8(Addr: LongWord; Sup: Boolean): Byte; override;
    function Read16(Addr: LongWord; Sup: Boolean): Word; override;
    procedure Write8(Addr: LongWord; Value: Byte; Sup: Boolean); override;
    procedure Write16(Addr: LongWord; Value: Word; Sup: Boolean); override;
  end;

var
  Bus: TRamBus;
  Cpu: TM68000;
  Section: string = '';
  Checks: Integer = 0;
  Failures: Integer = 0;

constructor TRamBus.Create;
begin
  inherited Create;
  SetLength(Mem, $1000000);
end;

function TRamBus.Read8(Addr: LongWord; Sup: Boolean): Byte;
begin
  Result := Mem[Addr and $FFFFFF];
end;

function TRamBus.Read16(Addr: LongWord; Sup: Boolean): Word;
begin
  Result := (Word(Mem[Addr and $FFFFFF]) shl 8) or Mem[(Addr + 1) and $FFFFFF];
end;

procedure TRamBus.Write8(Addr: LongWord; Value: Byte; Sup: Boolean);
begin
  Mem[Addr and $FFFFFF] := Value;
end;

procedure TRamBus.Write16(Addr: LongWord; Value: Word; Sup: Boolean);
begin
  Mem[Addr and $FFFFFF] := Value shr 8;
  Mem[(Addr + 1) and $FFFFFF] := Byte(Value);
end;

{ Counts a check and reports it if it failed. }
procedure Check(Cond: Boolean; const What: string);
begin
  Inc(Checks);
  if not Cond then
  begin
    WriteLn('FAIL: ', Section, ': ', What);
    Inc(Failures);
  end;
end;

{ Shorthands for poking programs and vectors into memory. }
procedure W16(Addr: LongWord; V: Word);
begin
  Bus.Write16(Addr, V, True);
end;

procedure W32(Addr: LongWord; V: LongWord);
begin
  Bus.Write16(Addr, V shr 16, True);
  Bus.Write16(Addr + 2, Word(V), True);
end;

function R32(Addr: LongWord): LongWord;
begin
  Result := (LongWord(Bus.Read16(Addr, True)) shl 16) or Bus.Read16(Addr + 2, True);
end;

{ Every level against every mask: taken when the level is above the mask, and
  level 7 always. }
procedure Autovectors;
var level, mask: Integer; taken, want: Boolean; sr: Word;
begin
  Section := 'interrupt autovectors, levels 1-7';
  { A different handler address for each level. }
  for level := 1 to 7 do W32((24 + level) * 4, $10000 + LongWord(level) * $100);
  for level := 1 to 7 do
    for mask := 0 to 7 do
    begin
      W16($2000, $4E71);                       { NOP }
      Cpu.Halted := False; Cpu.Stopped := False;
      Cpu.SetSR($2000 or (mask shl 8) or $05);
      Cpu.SetSSP($8000);
      Cpu.PC := $2000;
      Cpu.Interrupt(level);
      want := (level > mask) or (level = 7);
      taken := Cpu.PC = $10000 + LongWord(level) * $100;
      Check(taken = want, Format('level %d against mask %d: taken %s', [level, mask, BoolToStr(taken, True)]));
      if taken then
      begin
        sr := Bus.Read16(Cpu.A[7], True);
        Check((Cpu.A[7] = $8000 - 6) and (R32(Cpu.A[7] + 2) = $2000) and
              (sr = $2000 or (mask shl 8) or $05), 'frame: SR then PC on the supervisor stack');
        Check((Cpu.GetSR and $0700) shr 8 = level, 'the mask becomes the level');
        Check(Cpu.LastException = 24 + level, Format('vector %d', [24 + level]));
      end
      else Check(Cpu.PC = $2000, 'nothing taken');
    end;

  { from user mode with trace on: supervisor, trace off, USP untouched }
  Cpu.SetSR($8000 or $0300);
  Cpu.SetSSP($8000);
  Cpu.SetUSP($6000);
  Cpu.PC := $2000;
  Cpu.Interrupt(4);
  Check((Cpu.GetSR and $A700) = $2400, 'from user mode: S set, T cleared, mask 4');
  Check((Cpu.GetUSP = $6000) and (Cpu.A[7] = $8000 - 6), 'USP kept, frame on the SSP');
  Check(Bus.Read16(Cpu.A[7], True) = $8300, 'the stacked SR keeps T and user mode');

  { a STOPped CPU wakes on an interrupt above the mask }
  W16($3000, $4E72); W16($3002, $2100);        { STOP #$2100 }
  Cpu.SetSR($2700); Cpu.SetSSP($8000); Cpu.PC := $3000;
  Cpu.Run(1);
  Check(Cpu.Stopped, 'STOP');
  Cpu.Interrupt(1);
  Check(Cpu.Stopped, 'level 1 does not wake STOP #$2100');
  Cpu.Interrupt(2);
  Check(not Cpu.Stopped and (Cpu.PC = $10200) and (R32(Cpu.A[7] + 2) = $3004),
    'level 2 wakes it, returning after the STOP');
end;

{ The 68000 has 24 address lines, so addresses past the top come round to 0. }
procedure PCWrap;
begin
  Section := 'PC wrap at 16MB for PC-relative';
  Cpu.SetSR($2700); Cpu.SetSSP($8000);
  { LEA d16(PC),A0 at $FFFFF0: $FFFFF2 + $20 = $1000012, i.e. $000012 }
  W16($FFFFF0, $41FA); W16($FFFFF2, $0020);
  Cpu.PC := $FFFFF0;
  Cpu.Run(1);
  Check((Cpu.A[0] and $FFFFFF) = $000012, 'LEA d16(PC) past the top wraps to $000012');
  { MOVE.W d16(PC),D0 reads across the wrap }
  W16($000040, $BEEF);
  W16($FFFFF8, $303A); W16($FFFFFA, $0046);    { $FFFFFA + $46 = $1000040 }
  Cpu.PC := $FFFFF8;
  Cpu.Run(1);
  Check((Cpu.D[0] and $FFFF) = $BEEF, 'MOVE.W d16(PC),D0 reads $000040');
  { BRA.S forward from the top of memory }
  W16($FFFFFC, $6010);                         { BRA.S +$10: $FFFFFE + $10 }
  W16($00000E, $4E71);
  Cpu.PC := $FFFFFC;
  Cpu.Run(1);
  Check((Cpu.PC and $FFFFFF) = $00000E, 'BRA.S from $FFFFFC lands at $00000E');
  { JSR d16(PC) backwards from low memory, return address pushed }
  W16($000100, $4EBA); W16($000102, $FE00);    { $000102 - $200 = $FFFFFF02 }
  W16($FFFF02, $4E75);                         { RTS }
  Cpu.PC := $000100;
  Cpu.SetSSP($8000);
  Cpu.Run(1);
  Check((Cpu.PC and $FFFFFF) = $FFFF02, 'JSR d16(PC) back from $000100 lands at $FFFF02');
  Check(R32(Cpu.A[7]) = $000104, 'and pushes $000104');
  Cpu.Run(1);
  Check((Cpu.PC and $FFFFFF) = $000104, 'RTS comes back');
  { the instruction fetch itself wraps: a NOP at $FFFFFE runs on to $000000 }
  W16($FFFFFE, $4E71);
  Cpu.PC := $FFFFFE;
  Cpu.Run(1);
  Check((Cpu.PC and $FFFFFF) = $000000, 'a NOP at $FFFFFE runs on to $000000');
end;

{ The T bit, and word accesses at odd addresses. }
procedure TraceAndAddressError;
begin
  Section := 'trace and address error';
  W32(9 * 4, $20000);
  W32(3 * 4, $30000);
  W16($2000, $7005);                           { MOVEQ #5,D0 }
  Cpu.SetSR($A700); Cpu.SetSSP($8000); Cpu.PC := $2000;
  Cpu.Run(1);
  Check((Cpu.D[0] = 5) and (Cpu.PC = $20000) and (Cpu.LastException = 9), 'a traced MOVEQ then vector 9');
  Check((Bus.Read16(Cpu.A[7], True) = $A700) and (R32(Cpu.A[7] + 2) = $2002) and
        ((Cpu.GetSR and $8000) = 0), 'frame: SR with T, the next PC; T off in the handler');
  W16($2100, $3010);                           { MOVE.W (A0),D0 }
  Cpu.SetSR($2700); Cpu.SetSSP($8000); Cpu.PC := $2100; Cpu.A[0] := $4001;
  Cpu.Run(1);
  Check((Cpu.PC = $30000) and (Cpu.LastException = 3), 'MOVE.W from an odd address: vector 3');
  Check((Cpu.A[7] = $8000 - 14) and (Bus.Read16(Cpu.A[7], True) = $15) and
        (R32(Cpu.A[7] + 2) = $4001) and (Bus.Read16(Cpu.A[7] + 6, True) = $3010),
    'frame: SSW (read, supervisor data), access address, instruction');

  { UNLK A7 with A7 odd, in user mode: the read faults before A7 moves, so
    USP is as it was (it used to move by 4 first, as UNLK An does) }
  W16($2200, $4E5F);                           { UNLK A7 }
  Cpu.SetSR($0000); Cpu.SetSSP($8000); Cpu.SetUSP($5001); Cpu.PC := $2200;
  Cpu.Run(1);
  Check((Cpu.PC = $30000) and (Cpu.LastException = 3), 'UNLK A7, A7 odd: vector 3');
  Check(Cpu.GetUSP = $5001, 'UNLK A7, A7 odd: USP unchanged');
  { UNLK A6 with A6 odd: A7 takes A6 + 4 first, as on Musashi }
  W16($2300, $4E5E);                           { UNLK A6 }
  Cpu.SetSR($0000); Cpu.SetSSP($8000); Cpu.SetUSP($6000); Cpu.A[6] := $5003; Cpu.PC := $2300;
  Cpu.Run(1);
  Check((Cpu.LastException = 3) and (Cpu.GetUSP = $5007), 'UNLK A6, A6 odd: A7 = A6 + 4');
end;

begin
  Bus := TRamBus.Create;
  Cpu := TM68000.Create(Bus);
  Autovectors;
  PCWrap;
  TraceAndAddressError;
  Cpu.Free;
  Bus.Free;
  if Failures = 0 then WriteLn(Format('cpuexc: all %d checks passed', [Checks]))
  else
  begin
    WriteLn(Format('cpuexc: %d of %d checks failed', [Failures, Checks]));
    Halt(1);
  end;
end.
