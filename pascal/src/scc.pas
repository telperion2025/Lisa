{ scc.pas - the Z8530 serial controller, at the register level the boot
  ROM's SCC test uses (RM248.S SCCTEST, RSTSCC, WRITESCC; equates RM248.E).

  Addresses [C, RM248.E]: channel B control $FCD241, channel A control
  $FCD243, data registers 4 bytes above (B $FCD245, A $FCD247).

  Modelled [C, Z8530 data sheet as the ROM uses it]: the register pointer
  (a control write of 0-7 selects a register, 8-15 with the "point high"
  command, for the next control access); WR2 the shared interrupt vector,
  read back unmodified through channel A's RR2; WR9 $C0 hardware reset;
  WR14 bit 4 local loopback, which sends transmitted bytes to the same
  channel's receiver; RR0 bit 0 receive character available and bit 2
  transmit buffer empty (always, transmission being instant). Not
  modelled [TBD]: baud rates and timing, interrupts, external lines
  (DCD/CTS read 0), anything leaving the machine.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit scc;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

type
  TSccChannel = record
    WR: array[0..15] of Byte;
    Pointer: Integer;
    Rx: array of Byte;
  end;

  TScc = class
  public
    Ch: array[0..1] of TSccChannel;   { 0 = A, 1 = B }
    Vector: Byte;                     { WR2, shared }
    constructor Create;
    procedure Reset;
    { Idx: 0 B control, 1 A control, 2 B data, 3 A data. }
    function Read(Idx: Integer): Byte;
    procedure Write(Idx: Integer; Value: Byte);
  private
    procedure ResetChannel(C: Integer);
    procedure WriteReg(C, R: Integer; Value: Byte);
  end;

implementation

constructor TScc.Create;
begin
  inherited Create;
  Reset;
end;

procedure TScc.ResetChannel(C: Integer);
begin
  FillChar(Ch[C].WR, SizeOf(Ch[C].WR), 0);
  Ch[C].Pointer := 0;
  SetLength(Ch[C].Rx, 0);
end;

procedure TScc.Reset;
begin
  ResetChannel(0);
  ResetChannel(1);
end;

procedure TScc.WriteReg(C, R: Integer; Value: Byte);
begin
  case R of
    2: Vector := Value;
    9:
      case Value and $C0 of
        $C0: Reset;                   { hardware reset }
        $80: ResetChannel(0);
        $40: ResetChannel(1);
      end;
  end;
  if R <> 9 then Ch[C].WR[R] := Value
  else Ch[C].WR[9] := Value and $3F;
end;

function TScc.Read(Idx: Integer): Byte;
var c, r: Integer;
begin
  if Idx < 2 then c := 1 - Idx else c := 3 - Idx;
  if Idx >= 2 then
  begin
    if Length(Ch[c].Rx) = 0 then Exit(0);
    Result := Ch[c].Rx[0];
    Delete(Ch[c].Rx, 0, 1);
    Exit;
  end;
  r := Ch[c].Pointer;
  Ch[c].Pointer := 0;
  case r of
    0, 4:
      begin
        Result := $04;                { transmit buffer empty }
        if Length(Ch[c].Rx) > 0 then Result := Result or $01;
      end;
    1, 5: Result := $01;              { all sent }
    2, 6:
      if c = 0 then Result := Vector
      else Result := (Vector and $F1) or $06;  { [TBD] status: no interrupt }
  else
    Result := 0;
  end;
end;

procedure TScc.Write(Idx: Integer; Value: Byte);
var c: Integer;
begin
  if Idx < 2 then c := 1 - Idx else c := 3 - Idx;
  if Idx >= 2 then
  begin
    if (Ch[c].WR[14] and $10) <> 0 then
    begin
      SetLength(Ch[c].Rx, Length(Ch[c].Rx) + 1);
      Ch[c].Rx[High(Ch[c].Rx)] := Value;
      if Length(Ch[c].Rx) > 3 then Delete(Ch[c].Rx, 0, 1);   { 3-byte FIFO }
    end;
    Exit;
  end;
  if Ch[c].Pointer = 0 then
  begin
    Ch[c].Pointer := Value and 7;
    if ((Value shr 3) and 7) = 1 then Ch[c].Pointer := Ch[c].Pointer or 8;  { point high }
    Ch[c].WR[0] := Value;
  end
  else
  begin
    WriteReg(c, Ch[c].Pointer, Value);
    Ch[c].Pointer := 0;
  end;
end;

end.
