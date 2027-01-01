{ scc.pas - the Z8530 serial controller, at the register level the boot
  ROM's SCC test uses (RM248.S SCCTEST, RSTSCC, WRITESCC; equates RM248.E).

  Addresses [C, RM248.E]: channel B control $FCD241, channel A control
  $FCD243, data registers 4 bytes above (B $FCD245, A $FCD247).

  Modelled [C, Z8530 data sheet as the ROM uses it]: the register pointer
  (a control write of 0-7 selects a register, 8-15 with the "point high"
  command, for the next control access); WR2 the shared interrupt vector,
  read back unmodified through channel A's RR2; WR9 $C0 hardware reset;
  WR14 bit 4 local loopback, which sends transmitted bytes to the same
  channel's receiver and cuts a host link off from it; RR0 bit 0 receive character available and bit 2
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
  hardware handshake waits, as a real Lisa with no printer does.

  A host link on either port (Link, seriallink.pas: a Hayes modem that
  dials TCP and ssh hosts, a TCP port, a command in a pseudo-terminal):
  bytes sent go to it, and bytes it has are received one character time
  (RX_TICKS E clocks, about 9600 baud) apart, while the receiver is on
  (WR3 bit 0), the receive FIFO is empty and, once the driver has set up
  the transmitter (WR5 bit 3), while DTR (WR5 bit 7) is on: the OS's
  hardware input handshake drops DTR when its type-ahead buffer is full
  [C, LISA_OS rsASM receive handler]. Nothing is lost to overrun; the
  link holds the rest. RR0 bit 3 (DCD) is the link's carrier, and on
  port A bit 4 (DSR, as for the printer) reads ready. Port B's DSR is
  wired, inverted, to CTS (RR0 bit 5, the driver's xmtzrr0 = $20), which
  reads 0, ready.

  External/status interrupts (WR1 bit 0, sources in WR15) [C, Z8530 data
  sheet; LISA_OS rsASM RESTORE and MODEM]: the OS's RESTORE sets WR15 bit
  1, zero count, to get an interrupt for a transmit or modem interrupt
  lost while WR1 was 0; the zero count interrupt comes ZC_TICKS later if
  the transmitter is then idle with no transmit interrupt pending.
  A change of DCD with WR15 bit 3 set raises one too. WR0 command 2
  ($10) resets it. Not modelled [TBD]: CTS changes, break.

  Baud rates [C, Z8530 data sheet; LISA_OS rs232 device control 5, RM248]:
  with the baud rate generator on (WR14 bit 0), a character takes
  10 bits / (clock / (2 x mode x (TC + 2))), TC from WR12-13, the clock
  mode from WR4 (x1, x16, x32, x64) and the clock from WR14 bit 1: PCLK
  (4 MHz; the OS's port A constant 125000 = 4 MHz / 32) or the RTxC
  oscillator (3.6864 MHz; port B's 115200 = 3.6864 MHz / 32). So port B
  can run at up to 57600 baud, as a real Lisa's can (TC 0), and 9600 is
  TC 10, the 520 E clocks a character that was the fixed rate before.
  With the generator off (the boot ROM's own tests) a character takes
  CHAR_TICKS. Turbo (lisarun --serial-speed turbo), which no real Lisa
  has, moves a character every TURBO_TICKS whatever the rate, about
  230,000 baud: the OS's driver takes them as fast as it can, and the
  link holds the rest.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit scc;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

uses savestate, Classes, seriallink;

type
  { The state of one of the chip's two channels. }
  TSccChannel = record
    { The write registers; what reads back is computed in TScc.Read. }
    WR: array[0..15] of Byte;
    { The register the next control access goes to. }
    Pointer: Integer;
    { Received bytes not read yet. }
    Rx: array of Byte;
    TxCount: Integer;   { E clocks until the byte in transit is sent }
    TxByte: Byte;
    TxIP: Boolean;      { transmit interrupt pending }
    ExtIP: Boolean;     { external/status interrupt pending }
    ZcCount: Integer;   { E clocks to a zero count interrupt, 0 = none }
    RxGap: Integer;     { E clocks until the next byte may arrive }
    { The carrier as last seen, to notice a change. }
    LastDcd: Boolean;
  end;

  { The chip: two channels, the interrupt logic they share, and what is
    plugged into them on the host. }
  TScc = class
  public
    Ch: array[0..1] of TSccChannel;   { 0 = A, 1 = B }
    Vector: Byte;                     { WR2, shared }
    { Bytes sent on channel A go here when set (the print-to-file
      printer); it also makes DSR on port A read ready. Not owned. }
    Printer: TStream;
    { Statistics, per port. }
    BytesSent: array[0..1] of QWord;
    BytesReceived: array[0..1] of QWord;
    { What is plugged into each port on the host (0 = A, 1 = B); owned. }
    Link: array[0..1] of TSerialLink;
    destructor Destroy; override;
    constructor Create;
    procedure Tick;
    procedure SyncState(S: TStateIO);
    { The channel is in local loopback. }
    function Looped(c: Integer): Boolean;
    { The level 6 interrupt request. }
    function Irq: Boolean;
    procedure Reset;
    { Idx: 0 B control, 1 A control, 2 B data, 3 A data. }
    function Read(Idx: Integer): Byte;
    procedure Write(Idx: Integer; Value: Byte);
  private
    { Internal steps: reset one channel, write a register, work out the
      vector's status bits, and "an external/status interrupt is pending and
      enabled". }
    procedure ResetChannel(C: Integer);
    procedure WriteReg(C, R: Integer; Value: Byte);
    function StatusCode: Integer;
    function ExtOn(c: Integer): Boolean;
  public
    { No real Lisa's speed: a character every TURBO_TICKS. }
    Turbo: Boolean;
    { E clocks a character takes on channel c, from its registers. }
    function CharTicks(c: Integer): Integer;
  end;

const
  { Default time for a character, for sending and receiving. }
  TX_TICKS = 520;      { a character at 9600 baud, 10 bits }
  RX_TICKS = 520;
  E_HZ = 500000;       { the E clock, CPU / 10 }
  { The two clocks the baud rate generators can run from. }
  PCLK_HZ = 4000000;
  RTXC_HZ = 3686400;
  { The fastest a character may go. }
  TURBO_TICKS = 22;
  { Delay before a zero count interrupt. }
  ZC_TICKS = 32;
  POLL_TICKS = 1024;   { E clocks between looks at the host links }

implementation

constructor TScc.Create;
begin
  inherited Create;
  Reset;
end;

{ Registers to 0, nothing received, sent or pending. }
procedure TScc.ResetChannel(C: Integer);
begin
  FillChar(Ch[C].WR, SizeOf(Ch[C].WR), 0);
  Ch[C].Pointer := 0;
  SetLength(Ch[C].Rx, 0);
  Ch[C].TxCount := 0;
  Ch[C].TxIP := False;
  Ch[C].ExtIP := False;
  Ch[C].ZcCount := 0;
end;

{ The links belong to this object; Printer does not. }
destructor TScc.Destroy;
begin
  Link[0].Free;
  Link[1].Free;
  inherited Destroy;
end;

{ Counts up to POLL_TICKS; the links are looked at only then, as that means
  system calls. }
var
  PollCount: Integer = 0;

{ Local loopback (WR14 bit 4): the receiver hears only its own
  transmitter, so a host link neither gets the bytes nor feeds the
  receiver. The boot ROM's self-test sends 256 bytes this way (RM248.S
  SETSCC, LPTEST); a modem's echo of them failed it with error 56. }
function TScc.Looped(c: Integer): Boolean;
begin
  Result := (Ch[c].WR[14] and $10) <> 0;
end;


{ The length of a character in E clocks, computed as the chip would. }
function TScc.CharTicks(c: Integer): Integer;
var
  tc, mode, clk, bits: Integer;
  baud: Double;
begin
  if Turbo then Exit(TURBO_TICKS);
  if (Ch[c].WR[14] and $01) = 0 then Exit(TX_TICKS);
  { The time constant and the clock divider. }
  tc := Ch[c].WR[12] or (Ch[c].WR[13] shl 8);
  case (Ch[c].WR[4] shr 6) and 3 of
    0: mode := 1;
    1: mode := 16;
    2: mode := 32;
  else
    mode := 64;
  end;
  if (Ch[c].WR[14] and $02) <> 0 then clk := PCLK_HZ else clk := RTXC_HZ;
  { start bit, data bits (WR5 bits 5-6), parity (WR4 bit 0), stop bits }
  case (Ch[c].WR[5] shr 5) and 3 of
    0: bits := 5;
    1: bits := 7;
    2: bits := 6;
  else
    bits := 8;
  end;
  { Add the start bit, the parity bit if any, and one or two stop bits (one
    and a half are counted as two). }
  bits := bits + 1 + (Ch[c].WR[4] and 1);
  if ((Ch[c].WR[4] shr 2) and 3) = 3 then bits := bits + 2 else bits := bits + 1;
  { The data sheet's formula for the generator. }
  baud := clk / (2.0 * mode * (tc + 2));
  Result := Round(E_HZ * bits / baud);
  if Result < TURBO_TICKS then Result := TURBO_TICKS;
end;

{ One E clock of both channels, then now and then the links. }
procedure TScc.Tick;
var
  c: Integer;
  dcd: Boolean;
begin
  for c := 0 to 1 do
  begin
    { The byte being sent: when its time is up it goes to the printer or the
      link, and the transmitter may ask for an interrupt. }
    if Ch[c].TxCount > 0 then
    begin
      Dec(Ch[c].TxCount);
      if Ch[c].TxCount = 0 then
      begin
        Inc(BytesSent[c]);
        if (c = 0) and (Printer <> nil) then Printer.WriteByte(Ch[c].TxByte);
        if (Link[c] <> nil) and not Looped(c) then Link[c].Send(Ch[c].TxByte);
        if (Ch[c].WR[1] and $02) <> 0 then Ch[c].TxIP := True;
      end;
    end;
    { The zero count interrupt after a lost transmit interrupt. }
    if Ch[c].ZcCount > 0 then
    begin
      Dec(Ch[c].ZcCount);
      { Only an interrupt that was really lost: with a byte still in
        transit, its own transmit interrupt is on the way. }
      if (Ch[c].ZcCount = 0) and ((Ch[c].WR[15] and $02) <> 0) and
         (Ch[c].TxCount = 0) and not Ch[c].TxIP then
        Ch[c].ExtIP := True;
    end;
    if Link[c] = nil then Continue;
    if Ch[c].RxGap > 0 then Dec(Ch[c].RxGap);
    { Take a byte from the link if the receiver is on and empty, and the other
      side may send (DTR on, or the driver has not set the port up). }
    if (Ch[c].RxGap = 0) and ((Ch[c].WR[3] and $01) <> 0) and (Length(Ch[c].Rx) = 0) and
       not Looped(c) and
       (((Ch[c].WR[5] and $08) = 0) or ((Ch[c].WR[5] and $80) <> 0) or Link[c].Loops) and Link[c].Available then
    begin
      SetLength(Ch[c].Rx, 1);
      Ch[c].Rx[0] := Link[c].Take;
      Inc(BytesReceived[c]);
      Ch[c].RxGap := CharTicks(c);
    end;
  end;
  { Let the links do their host I/O, and notice a change of carrier. }
  Inc(PollCount);
  if PollCount >= POLL_TICKS then
  begin
    PollCount := 0;
    for c := 0 to 1 do
      if Link[c] <> nil then
      begin
        Link[c].Poll;
        dcd := Link[c].Carrier;
        if (dcd <> Ch[c].LastDcd) and ((Ch[c].WR[15] and $08) <> 0) then
          Ch[c].ExtIP := True;
        Ch[c].LastDcd := dcd;
      end;
  end;
end;

{ The highest pending source, as V3-V1 of the modified vector; 3 (011,
  channel B special receive) when none is. }
{ Receive before transmit before external status, and port A before port B:
  the chip's priority order. }
function TScc.StatusCode: Integer;
  { Channel c has a received byte and its receive interrupt enabled. }
  function RxIP(c: Integer): Boolean;
  begin
    Result := ((Ch[c].WR[1] and $18) <> 0) and (Length(Ch[c].Rx) > 0);
  end;
begin
  if RxIP(0) then Exit(6);
  if Ch[0].TxIP then Exit(4);
  if ExtOn(0) then Exit(5);
  if RxIP(1) then Exit(2);
  if Ch[1].TxIP then Exit(0);
  if ExtOn(1) then Exit(1);
  Result := 3;
end;

{ Pending, and enabled in WR1 bit 0. }
function TScc.ExtOn(c: Integer): Boolean;
begin
  Result := Ch[c].ExtIP and ((Ch[c].WR[1] and $01) <> 0);
end;

{ Any source that is pending and enabled, with the master enable on. }
function TScc.Irq: Boolean;
begin
  Result := ((Ch[0].WR[9] and $08) <> 0) and
    (Ch[0].TxIP or Ch[1].TxIP or ExtOn(0) or ExtOn(1) or
     (((Ch[0].WR[1] and $18) <> 0) and (Length(Ch[0].Rx) > 0)) or
     (((Ch[1].WR[1] and $18) <> 0) and (Length(Ch[1].Rx) > 0)));
end;

{ A hardware reset. }
procedure TScc.Reset;
begin
  ResetChannel(0);
  ResetChannel(1);
end;

{ Store a write register, with the side effects some of them have. }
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
  { WR15 bit 1 asks for zero count interrupts: start the delay. }
  if R = 15 then
  begin
    if (Value and $02) <> 0 then
    begin
      if Ch[C].ZcCount = 0 then Ch[C].ZcCount := ZC_TICKS;
    end
    else Ch[C].ZcCount := 0;
  end;
  { Turning the transmit interrupt off drops a pending one. }
  if (R = 1) and ((Value and $02) = 0) then Ch[C].TxIP := False;
end;

{ A CPU read. The chip's A/B and data/control lines are address bits: Idx 0
  and 1 are the control registers of B and A, 2 and 3 their data. }
function TScc.Read(Idx: Integer): Byte;
var c, r: Integer;
begin
  if Idx < 2 then c := 1 - Idx else c := 3 - Idx;
  { The data register: the oldest received byte. }
  if Idx >= 2 then
  begin
    if Length(Ch[c].Rx) = 0 then Exit(0);
    Result := Ch[c].Rx[0];
    Delete(Ch[c].Rx, 0, 1);
    Exit;
  end;
  { A control read uses the register pointer once, then it is back at 0. }
  r := Ch[c].Pointer;
  Ch[c].Pointer := 0;
  case r of
    { RR0, the status of the lines and buffers. }
    0, 4:
      begin
        Result := $04;                { transmit buffer empty }
        if Length(Ch[c].Rx) > 0 then Result := Result or $01;
        if (c = 0) and ((Printer <> nil) or (Link[0] <> nil)) then
          Result := Result or $10;    { DSR: ready }
        if (Link[c] <> nil) and Link[c].Carrier then Result := Result or $08;  { DCD }
        { A loopback plug gives the port its own DTR and RTS back: on port A
          DTR, or RTS, at DCD, DSR and CTS, on port B DTR at DSR, which
          reads inverted [S: what the burn-in diagnostics' serial test,
          made for such plugs, wants to see]. }
        if (Link[c] <> nil) and Link[c].Loops then
        begin
          Result := Result and not $38;
          if c = 0 then
          begin
            if (Ch[c].WR[5] and $82) <> 0 then Result := Result or $38;
          end
          else if (Ch[c].WR[5] and $80) = 0 then Result := Result or $20
          else Result := Result or $08;
        end;
        if (Ch[c].WR[15] and $02) <> 0 then Result := Result or $02;  { zero count }
      end;
    1, 5: Result := $01;              { all sent }
    { RR2: the plain vector on channel A, with the status bits in it on
      channel B. }
    2, 6:
      if c = 0 then Result := Vector
      else Result := (Vector and $F1) or (StatusCode shl 1);
    { RR3, on channel A only: which interrupts are pending. }
    3, 7:
      if c = 0 then
      begin
        Result := 0;
        if ExtOn(1) then Result := Result or $01;
        if Ch[1].TxIP then Result := Result or $02;
        if ((Ch[1].WR[1] and $18) <> 0) and (Length(Ch[1].Rx) > 0) then Result := Result or $04;
        if ExtOn(0) then Result := Result or $08;
        if Ch[0].TxIP then Result := Result or $10;
        if ((Ch[0].WR[1] and $18) <> 0) and (Length(Ch[0].Rx) > 0) then Result := Result or $20;
      end
      else Result := 0;
    { The baud rate time constant, and which external interrupts are on
      (bits 0 and 2 always 0), read back [C, Z8530 data sheet]. }
    12, 13: Result := Ch[c].WR[r];
    15: Result := Ch[c].WR[15] and $FA;
  else
    Result := 0;
  end;
end;

{ A CPU write, addressed as in Read. }
procedure TScc.Write(Idx: Integer; Value: Byte);
var c: Integer;
begin
  if Idx < 2 then c := 1 - Idx else c := 3 - Idx;
  if Idx >= 2 then
  begin
    { In loopback the byte is received at once; the oldest goes when the
      3-byte FIFO is full. }
    if (Ch[c].WR[14] and $10) <> 0 then
    begin
      SetLength(Ch[c].Rx, Length(Ch[c].Rx) + 1);
      Ch[c].Rx[High(Ch[c].Rx)] := Value;
      if Length(Ch[c].Rx) > 3 then Delete(Ch[c].Rx, 0, 1);   { 3-byte FIFO }
    end;
    if Ch[c].TxCount > 0 then
    begin
      { A byte written before the last one was out: send that one now
        rather than lose it. }
      Inc(BytesSent[c]);
      if (c = 0) and (Printer <> nil) then Printer.WriteByte(Ch[c].TxByte);
      if (Link[c] <> nil) and not Looped(c) then Link[c].Send(Ch[c].TxByte);
    end;
    { Start sending: the byte is on its way for one character time. }
    Ch[c].TxByte := Value;
    Ch[c].TxCount := CharTicks(c);
    Ch[c].TxIP := False;
    Exit;
  end;
  { Pointer at 0: this is WR0, holding a register number and a command.
    Otherwise it is the value for the register selected. }
  if Ch[c].Pointer = 0 then
  begin
    Ch[c].Pointer := Value and 7;
    case (Value shr 3) and 7 of
      1: Ch[c].Pointer := Ch[c].Pointer or 8;   { point high }
      2: Ch[c].ExtIP := False;                  { reset ext/status interrupts }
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

{ The chip's registers and the bytes in flight; what is plugged into the
  ports on the host comes from lisarun's flags, not the state. }
procedure TScc.SyncState(S: TStateIO);
var c, n: Integer;
begin
  S.Section('scc');
  for c := 0 to 1 do
    with Ch[c] do
    begin
      S.Block(WR, SizeOf(WR)); S.I(Pointer);
      n := S.Len(Length(Rx));
      if not S.Saving then SetLength(Rx, n);
      if n > 0 then S.Block(Rx[0], n);
      S.I(TxCount); S.B(TxByte); S.Bool(TxIP); S.Bool(ExtIP);
      S.I(ZcCount); S.I(RxGap); S.Bool(LastDcd);
      S.Q(BytesSent[c]); S.Q(BytesReceived[c]);
    end;
  S.B(Vector);
end;

end.
