{ cops.pas - the I/O board COPS: keyboard, mouse, clock and soft power, as
  the 68000 sees them through the keyboard VIA ($FCDD81).

  Modelled at the level of the bytes on the VIA's port A, not the COP421
  program. Sources [C]:
  - Lisa Hardware Reference Manual (Jul81, pp.26-36, docs/manuals):
    commands (PA, 0000 0000 port on ... 0111 ennn mouse), reset codes ($80
    then $FB soft power, $FD unplugged, $Ey clock data, $00-$DF keyboard
    id), key codes (drrr nnnn, d = 1 down), mouse data ($00 dx dy), mouse
    button keycode d000 0110, mouse plug d000 0101.
  - The OS's hardware interface (LISA_OS/LIBHW/LIBHW-DRIVERS.TEXT): COPSCMD
    writes the command to port A without handshake (register 15), waits for
    CRDY (PB6) to read 1 and then 0, sets DDRA to output for a few
    microseconds and back to input; the COPS interrupt reads port A after
    CA1 (IFR bit 1) and runs its packet state machine.

  The COPS takes a command when DDRA goes to output; CRDY is low (ready)
  for a short window every CRDY_PERIOD E clocks [TBD: real timing]. Bytes
  for the 68000 wait in a FIFO and are latched into port A, with CA1, one
  at a time once the previous one has been read, BYTE_GAP E clocks apart.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit cops;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

const
  CRDY_PERIOD = 40;          { [TBD] E clocks between CRDY low windows }
  CRDY_LOW = 6;              { [TBD] E clocks CRDY stays low }
  BYTE_GAP = 60;             { [TBD] E clocks between bytes to the 68000 }
  { Keyboard id [S]: low 6 bits $3F = US layout (boot ROM DSPSTRING, RM248.G),
    top bits the maker. }
  KEYBOARD_ID = $BF;
  KEY_MOUSE_BUTTON = $06;
  KEY_MOUSE_PLUG = $05;

type
  TCops = class
  public
    Fifo: array of Byte;
    Gap: Integer;
    CrdyCount: Integer;
    MouseEnabled: Boolean;
    MouseInterval: Integer;   { nnn of the last mouse command }
    PortOn: Boolean;
    Commands: LongWord;
    LastCommand: Byte;
    Log: Boolean;
    constructor Create;
    { Power-on: keyboard id reset code and the mouse plug. }
    procedure PowerOn;
    { CRDY as read on PB6: False = low = ready for a command. }
    function Crdy: Boolean; inline;
    procedure Tick;
    { A command latched from port A. }
    procedure Command(Value: Byte);
    { True when a byte is ready for the 68000 (taken with Take). }
    function HasByte: Boolean;
    function Take: Byte;
    procedure Send(Value: Byte);
    procedure Key(Code: Byte; Down: Boolean);
    procedure MouseMove(Dx, Dy: Integer);
    procedure MouseButton(Down: Boolean);
    procedure SoftPower;
  end;

implementation

uses SysUtils;

constructor TCops.Create;
begin
  inherited Create;
  PortOn := True;
end;

procedure TCops.PowerOn;
begin
  Send($80); Send(KEYBOARD_ID);
  Key(KEY_MOUSE_PLUG, True);
end;

function TCops.Crdy: Boolean;
begin
  Result := CrdyCount >= CRDY_LOW;
end;

procedure TCops.Tick;
begin
  Inc(CrdyCount);
  if CrdyCount >= CRDY_PERIOD then CrdyCount := 0;
  if Gap > 0 then Dec(Gap);
end;

procedure TCops.Send(Value: Byte);
begin
  SetLength(Fifo, Length(Fifo) + 1);
  Fifo[High(Fifo)] := Value;
end;

function TCops.HasByte: Boolean;
begin
  Result := (Length(Fifo) > 0) and (Gap = 0) and PortOn;
end;

function TCops.Take: Byte;
begin
  Result := Fifo[0];
  if Length(Fifo) > 1 then Move(Fifo[1], Fifo[0], Length(Fifo) - 1);
  SetLength(Fifo, Length(Fifo) - 1);
  Gap := BYTE_GAP;
end;

{ Clock data [TBD]: a fixed time, 1984 day 1 00:00:00.0. The format is
  $80 $Ey dd dh hm ms st with BCD digits (manual p.31). }
procedure TCops.Command(Value: Byte);
begin
  Inc(Commands);
  LastCommand := Value;
  if Log then WriteLn(StdErr, Format('cops: command %.2x', [Value]));
  case Value shr 4 of
    0:
      case Value of
        $00: PortOn := True;
        $01: PortOn := False;
        $02:
          begin
            Send($80); Send($E4);       { year 4 since 1980 [TBD] }
            Send($00); Send($10);       { day 001 }
            Send($00); Send($00); Send($00);
          end;
      end;
    7:
      begin
        MouseEnabled := (Value and 8) <> 0;
        MouseInterval := Value and 7;
      end;
  end;
  { 1nnn: write clock, 2: clock modes, 3/4: keyboard LEDs, 5/6: NMI key,
    8-F: null; none has a visible effect here. }
end;

procedure TCops.Key(Code: Byte; Down: Boolean);
begin
  if Down then Send(Code or $80) else Send(Code and $7F);
end;

procedure TCops.MouseMove(Dx, Dy: Integer);
begin
  if not MouseEnabled then Exit;
  while (Dx <> 0) or (Dy <> 0) do
  begin
    Send($00);
    if Dx > 127 then begin Send(127); Dec(Dx, 127); end
    else if Dx < -128 then begin Send(Byte(-128)); Inc(Dx, 128); end
    else begin Send(Byte(Dx)); Dx := 0; end;
    if Dy > 127 then begin Send(127); Dec(Dy, 127); end
    else if Dy < -128 then begin Send(Byte(-128)); Inc(Dy, 128); end
    else begin Send(Byte(Dy)); Dy := 0; end;
  end;
end;

procedure TCops.MouseButton(Down: Boolean);
begin
  Key(KEY_MOUSE_BUTTON, Down);
end;

procedure TCops.SoftPower;
begin
  Send($80); Send($FB);
end;

end.
