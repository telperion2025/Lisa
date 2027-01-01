{ mmutest - unit checks of TLisaMMU (lisammu.pas), the same cases as
  tests/test_m1_mmu_access.py: SLIM access control (read only, stacks,
  I/O codes 8 and 9, invalid codes), supervisor-only segments, segment 0,
  setup-mode decode; then a lookup-cost benchmark (roadmap step 253).

  mmutest [--bench]

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program mmutest;

{$mode objfpc}{$H+}

uses SysUtils, DateUtils, m68k, lisammu;

var
  Fails, Checks: Integer;
  M: TLisaMMU;

procedure Check(Ok: Boolean; const What: string);
begin
  Inc(Checks);
  if not Ok then
  begin
    Inc(Fails);
    WriteLn('FAIL: ', What);
  end;
end;

{ Sets a segment's registers directly. }
procedure SetSeg(Ctx, Seg: Integer; Sorg, Slim: Word);
begin
  M.Regs[Ctx, Seg].Sorg := Sorg;
  M.Regs[Ctx, Seg].Slim := Slim;
end;

{ True if the access gives a bus error. }
function Faults(Addr: LongWord; IsWrite, Sup: Boolean): Boolean;
begin
  Result := False;
  try
    M.Translate(Addr, IsWrite, Sup);
  except
    on EM68kBusError do Result := True;
  end;
end;

{ The physical address, or $FFFFFFFF for a bus error. }
function Tr(Addr: LongWord; IsWrite, Sup: Boolean): LongWord;
begin
  try
    Result := M.Translate(Addr, IsWrite, Sup);
  except
    on EM68kBusError do Result := $FFFFFFFF;
  end;
end;

{ The access codes in SLIM's bits 8-11. }
procedure AccessControl;
var code: Integer;
begin
  M.Setup := False;
  SetSeg(0, 3, $040, $0500);                   { read only }
  Check(Tr($060010, False, True) = $8010, 'RO read');
  Check(Faults($060010, True, True), 'RO write faults');
  SetSeg(0, 3, $040, $0700);                   { read/write }
  Check(Tr($060010, True, True) = $8010, 'RW write');
  SetSeg(0, 4, $100, $0401);                   { RO stack, top 2 pages }
  Check(Tr((4 shl 17) + $1FE00, False, True) = ($100 shl 9) + $1FE00, 'RO stack top page');
  Check(Tr((4 shl 17) + $1FC00, False, True) = ($100 shl 9) + $1FC00, 'RO stack second page');
  Check(Faults((4 shl 17) + $1FA00, False, True), 'RO stack below limit');
  Check(Faults((4 shl 17) + $1FE00, True, True), 'RO stack write');
  SetSeg(0, 126, 0, $0800);                    { OS mmuio }
  Check(Tr($FCD901, True, True) = $FCD901, 'I/O code 8');
  SetSeg(0, 126, 0, $0900);                    { RM248 IOLMT }
  Check(Tr($FCD901, True, True) = $FCD901, 'I/O code 9');
  for code in [0, 1, 2, 3, $A, $B, $C, $D, $E] do
  begin
    SetSeg(0, 9, $010, Word(code shl 8));
    Check(Faults(9 shl 17, False, True), Format('code %x invalid', [code]));
  end;
end;

{ A segment of context 0 only: other contexts must not reach it. }
procedure SupervisorOnly;
begin
  M.Setup := False;
  M.Context := 1;
  SetSeg(0, $66, $200, $0700);
  SetSeg(1, $66, 0, $0C00);
  Check(Tr($66 shl 17, True, True) = $200 shl 9, 'supervisor reaches context 0 segment');
  Check(Faults($66 shl 17, False, False), 'user read faults');
  Check(Faults($66 shl 17, True, False), 'user write faults');
  M.Context := 0;
end;

{ Segment 0 holds the exception vectors, so its corner cases matter. }
procedure SegmentZero;
begin
  M.Setup := False;
  SetSeg(0, 0, $123, $0700);
  Check(Tr($000000, False, True) = $123 shl 9, 'segment 0 maps');
  Check(Tr($01FFFF, False, True) = ($123 shl 9) + $1FFFF, 'segment 0 top');
  SetSeg(0, 0, 0, $0C00);
  Check(Faults($000000, False, True), 'segment 0 invalid');
  SetSeg(0, 0, $10, $07FF);
  Check(Tr($1FF, False, True) = $21FF, 'segment 0 one page');
  Check(Faults($200, False, True), 'segment 0 past limit');
end;

{ Setup mode's own addresses. }
procedure SetupDecode;
begin
  M.Setup := True;
  SetSeg(0, 126, 0, $0900);
  SetSeg(0, 127, 0, $0F00);
  Check(Tr($FE00F6, False, True) = $FE00F6, 'setup: boot ROM');
  Check(Tr($FE8000, False, True) = $FE8000, 'setup: MMU register (Snum)');
  Check(M.ReadReg($FE8000) = $0F00, 'seg 127 SLIM reads SPLMT');
  Check(Tr($FCE012, True, True) = $FCE012, 'setup: control port via seg 126');
  M.Setup := False;
end;

{ The cost of a translation, over addresses that jump about. }
procedure Bench;
const N = 20000000;
var i: Integer; t0: TDateTime; ms: Int64; sum: LongWord;
begin
  M.Setup := False;
  for i := 0 to 127 do SetSeg(0, i, i * $100, $0700);
  sum := 0;
  t0 := Now;
  for i := 0 to N - 1 do
    sum := sum + M.Translate(LongWord(i * 4099) and $FFFFFE, False, True);
  ms := MilliSecondsBetween(Now, t0);
  if ms = 0 then ms := 1;
  WriteLn(Format('bench: %d translations in %d ms, %.1f ns each (sum %x)',
    [N, ms, ms * 1e6 / N, sum]));
end;

begin
  Fails := 0; Checks := 0;
  M := TLisaMMU.Create;
  AccessControl;
  SupervisorOnly;
  SegmentZero;
  SetupDecode;
  WriteLn(Format('mmutest: %d checks, %d failed', [Checks, Fails]));
  if (ParamCount > 0) and (ParamStr(1) = '--bench') then Bench;
  M.Free;
  if Fails > 0 then Halt(1);
end.
