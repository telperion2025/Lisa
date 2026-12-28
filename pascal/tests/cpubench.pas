{ cpubench - instructions per second of TM68000 on a flat 16 MB RAM bus. }
program cpubench;
{$mode objfpc}{$H+}{$R-}{$Q-}
uses SysUtils, DateUtils, m68k;
{ The simplest possible bus, so that the time is the CPU's and not the MMU's. }
type
  TFlatBus = class(TM68kBus)
    Mem: array of Byte;
    function Read8(Addr: LongWord; Sup: Boolean): Byte; override;
    function Read16(Addr: LongWord; Sup: Boolean): Word; override;
    procedure Write8(Addr: LongWord; Value: Byte; Sup: Boolean); override;
    procedure Write16(Addr: LongWord; Value: Word; Sup: Boolean); override;
  end;
function TFlatBus.Read8(Addr: LongWord; Sup: Boolean): Byte;
begin Result := Mem[Addr and $FFFFFF]; end;
function TFlatBus.Read16(Addr: LongWord; Sup: Boolean): Word;
begin Addr := Addr and $FFFFFF; Result := (Word(Mem[Addr]) shl 8) or Mem[(Addr + 1) and $FFFFFF]; end;
procedure TFlatBus.Write8(Addr: LongWord; Value: Byte; Sup: Boolean);
begin Mem[Addr and $FFFFFF] := Value; end;
procedure TFlatBus.Write16(Addr: LongWord; Value: Word; Sup: Boolean);
begin Addr := Addr and $FFFFFF; Mem[Addr] := Value shr 8; Mem[(Addr + 1) and $FFFFFF] := Byte(Value); end;
const
  { a typical mix: loop of MOVE.L (A0)+,(A1)+ / ADD.L D1,D0 / LSL.W #2,D2 /
    MOVE.W 4(A2),D3 / CMP.L D0,D4 / BEQ / ADDQ / DBRA }
  Prog: array[0..11] of Word = (
    $22D8,        { MOVE.L (A0)+,(A1)+ }
    $D081,        { ADD.L D1,D0 }
    $E54A,        { LSL.W #2,D2 }
    $362A, $0004, { MOVE.W 4(A2),D3 }
    $B880,        { CMP.L D0,D4 }
    $6702,        { BEQ +2 }
    $5283,        { ADDQ.L #1,D3 }
    $51CD, $FFEE, { DBRA D5,start }
    $60EA, $4E71);{ BRA start (restart counter loop) ; NOP }
var bus: TFlatBus; cpu: TM68000; i: Integer; t0: TDateTime; n: QWord; ms: Int64;
begin
  bus := TFlatBus.Create;
  { 16 MB of RAM with the program at $1000. }
  SetLength(bus.Mem, $1000000);
  for i := 0 to High(Prog) do begin bus.Mem[$1000 + 2*i] := Prog[i] shr 8; bus.Mem[$1001 + 2*i] := Byte(Prog[i]); end;
  cpu := TM68000.Create(bus);
  { Supervisor mode, a stack, and the addresses the loop works on. }
  cpu.SetSR($2700); cpu.A[7] := $80000; cpu.A[0] := $20000; cpu.A[1] := $40000; cpu.A[2] := $60000;
  cpu.D[5] := $FFFF; cpu.D[1] := 3; cpu.PC := $1000;
  { Enough instructions to take a second or so. }
  n := 20000000;
  t0 := Now;
  cpu.Run(n);
  ms := MilliSecondsBetween(Now, t0);
  WriteLn(Format('%d instructions in %d ms = %.1fM instructions/s', [n, ms, n / ms / 1000]));
end.
