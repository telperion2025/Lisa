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
  transmit buffer empty (always: the byte moves at once to the shift
  register).

  Interrupts [C, Z8530 data sheet; LISA_OS/OS mover RSINT, rsASM]: the
  SCC is the Lisa's level 6. A byte written to a data register finishes
  sending TX_TICKS E clocks later (about one character at 9600 baud);
  then, if WR1 bit 1 enables it, the channel's transmit interrupt is
  pending until a WR0 "reset Tx int pending" ($28). Receive interrupts
  (WR1 bits 3-4) are pending while a looped-back byte waits. WR9 bit 3
  (MIE) gates them all. The OS's RSINT reads RR2 through channel B, the
  vector modified by the highest pending source (status low: V3-V1 =
  channel A 1xx, B 0xx; Tx 00, Rx 10, none 011); RR3 (channel A) shows
  the pending bits. External/status interrupts are not raised, the lines
  never changing.

  A device on port A: with a printer attached (Printer <> nil), the
  Lisa's DSR line, wired to RR0 bit 4 (Sync/Hunt; rs232 xmtrr0 = $10),
  reads ready, and every byte sent on channel A is written to the
  printer stream. Without one, nothing is attached and the OS's
  hardware handshake waits, as a real Lisa with no printer does. Not
  modelled [TBD]: baud rates, receive from outside, DCD/CTS changes.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit scc;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

uses Classes;

type
  TSccChannel = record
    WR: array[0..15] of Byte;
    Pointer: Integer;
    Rx: array of Byte;
    TxCount: Integer;   { E clocks until the byte in transit is sent }
    TxByte: Byte;
    TxIP: Boolean;      { transmit interrupt pending }
  end;

  TScc = class
  public
    Ch: array[0..1] of TSccChannel;   { 0 = A, 1 = B }
    Vector: Byte;                     { WR2, shared }
    { Bytes sent on channel A go here when set (the print-to-file
      printer); it also makes DSR on port A read ready. Not owned. }
    Printer: TStream;
    BytesSent: array[0..1] of QWord;
    constructor Create;
    procedure Tick;
    function Irq: Boolean;
    procedure Reset;
    { Idx: 0 B control, 1 A control, 2 B data, 3 A data. }
    function Read(Idx: Integer): Byte;
    procedure Write(Idx: Integer; Value: Byte);
  private
    procedure ResetChannel(C: Integer);
    procedure WriteReg(C, R: Integer; Value: Byte);
    function StatusCode: Integer;
  end;

const
  TX_TICKS = 520;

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
  Ch[C].TxCount := 0;
  Ch[C].TxIP := False;
end;

procedure TScc.Tick;
var c: Integer;
begin
  for c := 0 to 1 do
    if Ch[c].TxCount > 0 then
    begin
      Dec(Ch[c].TxCount);
      if Ch[c].TxCount = 0 then
      begin
        Inc(BytesSent[c]);
        if (c = 0) and (Printer <> nil) then Printer.WriteByte(Ch[c].TxByte);
        if (Ch[c].WR[1] and $02) <> 0 then Ch[c].TxIP := True;
      end;
    end;
end;

{ The highest pending source, as V3-V1 of the modified vector; 3 (011,
  channel B special receive) when none is. }
function TScc.StatusCode: Integer;
  function RxIP(c: Integer): Boolean;
  begin
    Result := ((Ch[c].WR[1] and $18) <> 0) and (Length(Ch[c].Rx) > 0);
  end;
begin
  if RxIP(0) then Exit(6);
  if Ch[0].TxIP then Exit(4);
  if RxIP(1) then Exit(2);
  if Ch[1].TxIP then Exit(0);
  Result := 3;
end;

function TScc.Irq: Boolean;
begin
  Result := ((Ch[0].WR[9] and $08) <> 0) and
    (Ch[0].TxIP or Ch[1].TxIP or
     (((Ch[0].WR[1] and $18) <> 0) and (Length(Ch[0].Rx) > 0)) or
     (((Ch[1].WR[1] and $18) <> 0) and (Length(Ch[1].Rx) > 0)));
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
  else
  begin
    { WR9 is one register for both channels. }
    Ch[0].WR[9] := Value and $3F;
    Ch[1].WR[9] := Value and $3F;
  end;
  { Turning the transmit interrupt off drops a pending one. }
  if (R = 1) and ((Value and $02) = 0) then Ch[C].TxIP := False;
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
        if (c = 0) and (Printer <> nil) then Result := Result or $10;  { DSR: ready }
      end;
    1, 5: Result := $01;              { all sent }
    2, 6:
      if c = 0 then Result := Vector
      else Result := (Vector and $F1) or (StatusCode shl 1);
    3, 7:
      if c = 0 then
      begin
        Result := 0;
        if Ch[1].TxIP then Result := Result or $02;
        if Ch[0].TxIP then Result := Result or $10;
      end
      else Result := 0;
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
    Ch[c].TxByte := Value;
    Ch[c].TxCount := TX_TICKS;
    Ch[c].TxIP := False;
    Exit;
  end;
  if Ch[c].Pointer = 0 then
  begin
    Ch[c].Pointer := Value and 7;
    case (Value shr 3) and 7 of
      1: Ch[c].Pointer := Ch[c].Pointer or 8;   { point high }
      5: Ch[c].TxIP := False;                   { reset Tx int pending }
    end;
    Ch[c].WR[0] := Value;
  end
  else
  begin
    WriteReg(c, Ch[c].Pointer, Value);
    Ch[c].Pointer := 0;
  end;
end;

end.
