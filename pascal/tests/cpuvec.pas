{ cpuvec - run Musashi-generated single-instruction vectors through TM68000.

  usage: cpuvec <vectors.bin> [max_report]
  Vectors come from pascal/tests/musashi_vectors.c; the memory model here
  must match the one there (code window at PC, hash elsewhere, write log). }
program cpuvec;

{$mode objfpc}{$H+}{$R-}{$Q-}

uses SysUtils, Classes, m68k;

const
  MAXW = 96;

type
  { The registers as a vector file holds them, before and after. }
  TState = record
    D: array[0..7] of LongWord;
    A: array[0..6] of LongWord;
    USP, SSP, SR, PC: LongWord;
  end;

  { Memory as musashi_vectors.c has it: the code, then what was written, else
    a value made from the address. }
  TVecBus = class(TM68kBus)
  public
    CodePC: LongWord;
    Code: array[0..11] of Byte;
    WAddr: array of LongWord;
    WVal: array of Byte;
    NW: Integer;
    procedure Clear;
    function FindW(A: LongWord): Integer;
    function Read8(Addr: LongWord; Sup: Boolean): Byte; override;
    function Read16(Addr: LongWord; Sup: Boolean): Word; override;
    procedure Write8(Addr: LongWord; Value: Byte; Sup: Boolean); override;
    procedure Write16(Addr: LongWord; Value: Word; Sup: Boolean); override;
  end;

procedure TVecBus.Clear;
begin
  NW := 0;
end;

{ Where address A was written before, or -1. }
function TVecBus.FindW(A: LongWord): Integer;
var i: Integer;
begin
  for i := 0 to NW - 1 do
    if WAddr[i] = A then Exit(i);
  Result := -1;
end;

{ The same hash as in musashi_vectors.c. }
function MemHash(A: LongWord): Byte;
var x: LongWord;
begin
  x := A * LongWord($9E3779B1);
  Result := Byte(x shr 24);
end;

function TVecBus.Read8(Addr: LongWord; Sup: Boolean): Byte;
var i: Integer; off: LongWord;
begin
  Addr := Addr and $FFFFFF;
  i := FindW(Addr);
  if i >= 0 then Exit(WVal[i]);
  off := (Addr - CodePC) and $FFFFFF;
  if off < 12 then Exit(Code[off]);
  Result := MemHash(Addr);
end;

function TVecBus.Read16(Addr: LongWord; Sup: Boolean): Word;
begin
  Result := (Word(Read8(Addr, Sup)) shl 8) or Read8(Addr + 1, Sup);
end;

procedure TVecBus.Write8(Addr: LongWord; Value: Byte; Sup: Boolean);
var i: Integer;
begin
  Addr := Addr and $FFFFFF;
  i := FindW(Addr);
  if i < 0 then
  begin
    if NW >= Length(WAddr) then
    begin
      SetLength(WAddr, NW * 2 + 64);
      SetLength(WVal, NW * 2 + 64);
    end;
    i := NW;
    Inc(NW);
    WAddr[i] := Addr;
  end;
  WVal[i] := Value;
end;

procedure TVecBus.Write16(Addr: LongWord; Value: Word; Sup: Boolean);
begin
  Write8(Addr, Byte(Value shr 8), Sup);
  Write8(Addr + 1, Byte(Value), Sup);
end;

var
  F: TFileStream;
  bus: TVecBus;
  cpu: TM68000;
  inS, expS, gotS: TState;
  code: array[0..5] of Word;
  expNW: LongWord;
  expW: array[0..MAXW - 1, 0..1] of LongWord;
  total, fails, skipped, maxReport, i, j, k: Integer;
  ccrMask: Word;
  op: Word;
  msg: string;
  failByGroup: array[0..15] of Integer;
  expCyc: LongWord;
  cycFails: Integer;
  gotPairs: array of array[0..1] of LongWord;
  tmp0, tmp1: LongWord;

{ The file is little-endian whatever the host. }
function ReadU32: LongWord;
var b: array[0..3] of Byte;
begin
  F.ReadBuffer(b, 4);
  Result := b[0] or (LongWord(b[1]) shl 8) or (LongWord(b[2]) shl 16) or (LongWord(b[3]) shl 24);
end;

function ReadU16: Word;
var b: array[0..1] of Byte;
begin
  F.ReadBuffer(b, 2);
  Result := b[0] or (Word(b[1]) shl 8);
end;

procedure ReadState(out S: TState);
var n: Integer;
begin
  for n := 0 to 7 do S.D[n] := ReadU32;
  for n := 0 to 6 do S.A[n] := ReadU32;
  S.USP := ReadU32; S.SSP := ReadU32; S.SR := ReadU32; S.PC := ReadU32;
end;

function StateStr(const S: TState): string;
var n: Integer;
begin
  Result := '';
  for n := 0 to 7 do Result := Result + Format('D%d=%.8x ', [n, S.D[n]]);
  for n := 0 to 6 do Result := Result + Format('A%d=%.8x ', [n, S.A[n]]);
  Result := Result + Format('USP=%.8x SSP=%.8x SR=%.4x PC=%.8x', [S.USP, S.SSP, S.SR, S.PC]);
end;

{ DIVU or DIVS. }
function IsDiv(o: Word): Boolean;
begin
  Result := ((o and $F1C0) = $80C0) or ((o and $F1C0) = $81C0);
end;

begin
  if ParamCount < 1 then
  begin
    WriteLn('usage: cpuvec vectors.bin [max_report]');
    Halt(2);
  end;
  maxReport := 20;
  if ParamCount > 1 then maxReport := StrToInt(ParamStr(2));
  F := TFileStream.Create(ParamStr(1), fmOpenRead);
  bus := TVecBus.Create;
  cpu := TM68000.Create(bus);
  total := 0; fails := 0; skipped := 0; cycFails := 0;
  FillChar(failByGroup, SizeOf(failByGroup), 0);
  { One vector at a time: load the state, run one instruction, compare. }
  while F.Position < F.Size do
  begin
    ReadState(inS);
    for i := 0 to 5 do code[i] := ReadU16;
    ReadState(expS);
    expNW := ReadU32;
    for i := 0 to MAXW - 1 do begin expW[i, 0] := ReadU32; expW[i, 1] := ReadU32; end;
    expCyc := ReadU32;
    Inc(total);
    op := code[0];

    bus.Clear;
    bus.CodePC := inS.PC and $FFFFFF;
    for i := 0 to 5 do
    begin
      bus.Code[2 * i] := Byte(code[i] shr 8);
      bus.Code[2 * i + 1] := Byte(code[i]);
    end;
    cpu.Stopped := False;
    cpu.Halted := False;
    cpu.SRHigh := $2700;          { supervisor, then set the real SR }
    cpu.SetSR(Word(inS.SR));
    cpu.SetUSP(inS.USP);
    cpu.SetSSP(inS.SSP);
    for i := 0 to 7 do cpu.D[i] := inS.D[i];
    for i := 0 to 6 do cpu.A[i] := inS.A[i];
    cpu.PC := inS.PC;
    cpu.Run(1);

    { What our core made of it. }
    for i := 0 to 7 do gotS.D[i] := cpu.D[i];
    for i := 0 to 6 do gotS.A[i] := cpu.A[i];
    gotS.USP := cpu.GetUSP; gotS.SSP := cpu.GetSSP;
    gotS.SR := cpu.GetSR; gotS.PC := cpu.PC;

    { Musashi deviations from the 68000 manual }
    if ((op and $F1C0) = $81C0) and (expS.D[(op shr 9) and 7] = 0) and
       (inS.D[(op shr 9) and 7] = $80000000) and (cpu.LastException = 0) then
    begin
      Inc(skipped);         { DIVS $80000000/-1: Musashi gives 0, a 68000 overflows }
      Continue;
    end;

    if ((op and $FFC0) = $F600) and (cpu.LastException in [VEC_LINE_F, VEC_ADDRESS_ERROR]) then
    begin
      Inc(skipped);         { MOVE16 is 68040-only; Musashi runs it in 68000 mode }
      Continue;
    end;
    if IsDiv(op) and (cpu.LastException = VEC_ZERO_DIVIDE) then
    begin
      Inc(skipped);         { flags undefined; Musashi keeps C in the stacked SR }
      Continue;
    end;

    { Bits the 68000's manual leaves undefined are not compared. }
    { undefined flags }
    ccrMask := $1F;
    if ((op and $F1F0) = $C100) or ((op and $F1F0) = $8100) or ((op and $FFC0) = $4800) then
      ccrMask := ccrMask and not $0A;                     { BCD: N, V undefined }
    if IsDiv(op) then
    begin
      if (cpu.LastException = VEC_ZERO_DIVIDE) or cpu.Halted then ccrMask := ccrMask and not $0F
      else if (expS.SR and 2) <> 0 then ccrMask := ccrMask and not $0D; { overflow: N Z; Musashi keeps C }
    end;
    if (ccrMask <> $1F) and (cpu.LastException = VEC_TRACE) then
    begin
      Inc(skipped);         { undefined flags, stacked in the trace frame }
      Continue;
    end;

    { The names of all that differs; empty when everything is right. }
    msg := '';
    for i := 0 to 7 do if gotS.D[i] <> expS.D[i] then msg := msg + Format(' D%d', [i]);
    for i := 0 to 6 do if gotS.A[i] <> expS.A[i] then msg := msg + Format(' A%d', [i]);
    if gotS.USP <> expS.USP then msg := msg + ' USP';
    { after a double fault the CPU is halted until reset, which reloads SSP:
      how far SSP moved before the halt cannot be seen (Musashi, UNLK A7 with
      A7 odd and traced: 4 bytes; the Pascal core: none) }
    if (gotS.SSP <> expS.SSP) and not cpu.Halted then msg := msg + ' SSP';
    if (gotS.SR and ($A700 or ccrMask)) <> (expS.SR and ($A700 or ccrMask)) then msg := msg + ' SR';
    if gotS.PC <> expS.PC then msg := msg + ' PC';
    if (msg = '') and not cpu.Halted and (LongWord(cpu.LastCycles) <> expCyc) then
    begin
      msg := Format(' CYCLES(%d vs %d)', [cpu.LastCycles, expCyc]);
      Inc(cycFails);
    end;

    { writes: sort ours, compare with Musashi's (first MAXW) }
    SetLength(gotPairs, bus.NW);
    for i := 0 to bus.NW - 1 do begin gotPairs[i][0] := bus.WAddr[i]; gotPairs[i][1] := bus.WVal[i]; end;
    { An insertion sort by address, as Musashi's writes are sorted. }
    for i := 1 to bus.NW - 1 do
    begin
      tmp0 := gotPairs[i][0]; tmp1 := gotPairs[i][1]; j := i - 1;
      while (j >= 0) and (gotPairs[j][0] > tmp0) do
      begin
        gotPairs[j + 1] := gotPairs[j]; Dec(j);
      end;
      gotPairs[j + 1][0] := tmp0; gotPairs[j + 1][1] := tmp1;
    end;
    if LongWord(bus.NW) <> expNW then msg := msg + Format(' NWRITES(%d vs %d)', [bus.NW, expNW])
    else
      for k := 0 to bus.NW - 1 do
        if (k < MAXW) and ((gotPairs[k][0] <> expW[k, 0]) or (gotPairs[k][1] <> expW[k, 1])) then
        begin
          msg := msg + Format(' MEM[%.6x]=%.2x(exp %.2x)', [expW[k, 0], gotPairs[k][1], expW[k, 1]]);
          Break;
        end;

    if msg <> '' then
    begin
      Inc(fails);
      { Counted by the opcode's first digit, to see which group is wrong. }
      Inc(failByGroup[op shr 12]);
      if fails <= maxReport then
      begin
        WriteLn(Format('FAIL #%d op=%.4x %.4x %.4x %.4x:%s', [total, op, code[1], code[2], code[3], msg]));
        WriteLn('  in : ', StateStr(inS));
        WriteLn('  exp: ', StateStr(expS));
        WriteLn('  got: ', StateStr(gotS));
      end;
    end;
  end;
  WriteLn(Format('%d vectors, %d failed (%d on cycles), %d skipped (Musashi deviations)',
    [total, fails, cycFails, skipped]));
  if fails > 0 then
  begin
    Write('failures by line:');
    for i := 0 to 15 do if failByGroup[i] > 0 then Write(Format(' %x:%d', [i, failByGroup[i]]));
    WriteLn;
    Halt(1);
  end;
end.
