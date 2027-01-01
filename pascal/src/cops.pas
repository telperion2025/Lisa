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

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit cops;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

uses savestate;

const
  { Timing of the command handshake and of the byte stream. }
  CRDY_PERIOD = 40;          { [TBD] E clocks between CRDY low windows }
  CRDY_LOW = 6;              { [TBD] E clocks CRDY stays low }
  { [TBD] E clocks between bytes to the 68000, counted from when the
    68000 has taken the last one (lisaio holds the gap while CA1's flag is
    set). Counting from when the byte was latched let the next byte land
    while a reader was still clearing the flag: Xenix's boot loader reads
    port A and then writes 3 to the IFR, which on a real Lisa, with the
    COPS's slow byte spacing, never loses a byte [S, Xenix 3.0 boot
    floppy, the key routine at $022D86]. }
  BYTE_GAP = 60;
  { Keyboard id [C, LIBHW LEGENDS "Keyboard Identification"]: bits 7-6 the
    maker (10 Keytronics), 5-4 the layout (11 Final US, 10 European),
    3-0 the legends. $BF Final US; $AF UK, $AE German, $AD French (the
    European layout, with the extra >< key, keycode $43). }
  KEYBOARD_ID = $BF;
  KEYBOARD_US = $BF; KEYBOARD_UK = $AF; KEYBOARD_GERMAN = $AE; KEYBOARD_FRENCH = $AD;
  { The key codes that are not keys: the mouse button, and the mouse being
    plugged in. }
  KEY_MOUSE_BUTTON = $06;
  KEY_MOUSE_PLUG = $05;

type
  { The keyboard processor's visible behaviour: a queue of bytes for the
    68000, a command input, and the clock and alarm it keeps. }
  TCops = class
  public
    { Bytes waiting for the 68000, oldest first. }
    Fifo: array of Byte;
    { E clocks until the next byte may be sent. }
    Gap: Integer;
    { The position in the CRDY cycle. }
    CrdyCount: Integer;
    { Set by the $7x commands: mouse reports on, and how often. }
    MouseEnabled: Boolean;
    MouseInterval: Integer;   { nnn of the last mouse command }
    { Whether the port is on (commands $00 and $01); off, no bytes are sent. }
    PortOn: Boolean;
    { Statistics for tests and logs. }
    Commands: LongWord;
    LastCommand: Byte;
    Log: Boolean;
    { The OS has sent the power-off command: $2x with the set (bit 3) and
      p (bit 2, 1 = stay on) bits clear [C, LibHW MACHINE PowerDown]. }
    PoweredOff: Boolean;
    { The id this keyboard reports (KEYBOARD_US by default). }
    KeyboardId: Byte;
    constructor Create;
    { Plugs in a keyboard with another id: the COPS sends its reset code
      and the new id, as when a keyboard is attached, and LibHW switches
      its legends [C, LIBHW LEGENDS: "The keyboards self identify when the
      machine is turned on and when a new keyboard is attached"]. }
    procedure SyncState(S: TStateIO);
    procedure ChangeKeyboard(Id: Byte);
    { Power-on: keyboard id reset code and the mouse plug. }
    procedure PowerOn;
    { The reset line (keyboard VIA PB0) released: the COPS restarts and
      sends the keyboard id and the mouse plug again, which the boot ROM
      waits for after pulsing the line [C, ROM H $FE0AAA/$FE0AC4 and the
      scan at $FE09C2]. The clock keeps running. }
    procedure ResetReleased;
    { CRDY as read on PB6: False = low = ready for a command. }
    function Crdy: Boolean; inline;
    procedure Tick;
    { A command latched from port A. }
    procedure Command(Value: Byte);
    { True when a byte is ready for the 68000 (taken with Take). }
    function HasByte: Boolean;
    function Take: Byte;
    { Keeps the gap to the next byte full while the last byte is still
      waiting in port A (see BYTE_GAP). }
    procedure HoldGap; inline;
    { Puts bytes in the queue: a raw one, a key going down or up, the mouse
      moving, its button, the power button. }
    procedure Send(Value: Byte);
    procedure Key(Code: Byte; Down: Boolean);
    procedure MouseMove(Dx, Dy: Integer);
    procedure MouseButton(Down: Boolean);
    procedure SoftPower;
    { Clock/calendar [C, manual pp.35-36; LibHW TIMERS: year 1980 + y]:
      y 0-15, day of year 1-366, hour, minute, second, tenth; it runs on
      emulated time. }
    procedure SetClock(Y, Day, Hour, Minute, Second: Integer);
    { Sets the clock from the host's local time. The calendar only spans
      1980-1995, so a later year shows as the year in that span with the
      same calendar (same leap status and weekday of 1 January), the
      latest such: 2026 shows as 1987. }
    procedure SetClockFromHost;
    { Sets the clock to a date and time (1980-1995). }
    procedure SetClockDate(T: TDateTime);
  private
    { The clock: year since 1980, day of the year, hours, minutes, seconds,
      tenths, and E clocks into the current tenth. }
    ClkY, ClkDay, ClkH, ClkM, ClkS, ClkT, ClkTicks: Integer;
    { The clock mode, bits 1-0 of command $2x [C, manual Jul81 p.36]:
      0 clock and timer stopped, 1 clock on, 2 and 3 timer on too. }
    Mode: Byte;
    Alarm: LongWord;        { seconds left, $FFFFF once it has run out }
    AlarmTenths: Integer;   { to the next count }
    { Setting the clock: whether it is under way, the nibbles entered so far
      and how many. }
    SetMode: Boolean;
    SetNibbles: array[0..15] of Byte;
    SetCount: Integer;
    { The clock as the 16 nibbles of the set command's order, and back. }
    procedure ClockNibbles(var N: array of Byte);
    procedure ApplyNibbles(const N: array of Byte);
  end;

implementation

uses SysUtils;

const
  { E clocks per tenth of a second (5.09376 MHz / 10 / 10). }
  TENTH_TICKS = 50938;

{ The clock starts at 1 January 1984 until something sets it. }
constructor TCops.Create;
begin
  inherited Create;
  PortOn := True;
  Mode := 1;
  Alarm := $FFFFF;
  KeyboardId := KEYBOARD_ID;
  SetClock(4, 1, 0, 0, 0);
end;

procedure TCops.SetClock(Y, Day, Hour, Minute, Second: Integer);
begin
  ClkY := Y and 15; ClkDay := Day; ClkH := Hour; ClkM := Minute;
  ClkS := Second; ClkT := 0; ClkTicks := 0;
end;

{ The host's clock with the year mapped into the Lisa's range. }
procedure TCops.SetClockFromHost;
var yy, mm, dd, h, m, sec, ms: Word; t: TDateTime; y, dow: Integer;
begin
  t := Now;
  DecodeDate(t, yy, mm, dd);
  DecodeTime(t, h, m, sec, ms);
  { What must match: the weekday of 1 January and the leap status. }
  dow := DayOfWeek(EncodeDate(yy, 1, 1));
  { The latest matching year: the Workshop takes a date before its own
    release (1981 also matches 2026) as invalid. Every leap status and
    weekday pair occurs in 1980-1995, but not always after 1983. }
  y := yy;
  if (y < 1980) or (y > 1995) then
  begin
    { Search back from the latest year. }
    y := 1995;
    while (y > 1980) and not ((IsLeapYear(y) = IsLeapYear(yy)) and
          (DayOfWeek(EncodeDate(y, 1, 1)) = dow)) do Dec(y);
  end;
  { The COPS counts days of the year from 1. }
  SetClock(y - 1980, Trunc(t - EncodeDate(yy, 1, 1)) + 1, h, m, sec);
end;

procedure TCops.SetClockDate(T: TDateTime);
var yy, mm, dd, h, m, sec, ms: Word;
begin
  DecodeDate(T, yy, mm, dd);
  DecodeTime(T, h, m, sec, ms);
  SetClock(yy - 1980, Trunc(T - EncodeDate(yy, 1, 1)) + 1, h, m, sec);
end;

{ Alarm (5 nibbles), year, day (3), hour (2), minute (2), second (2), tenth. }
procedure TCops.ClockNibbles(var N: array of Byte);
var i: Integer;
begin
  for i := 0 to 4 do N[i] := (Alarm shr (16 - 4 * i)) and 15;
  N[5] := ClkY;
  N[6] := ClkDay div 100; N[7] := (ClkDay div 10) mod 10; N[8] := ClkDay mod 10;
  N[9] := ClkH div 10; N[10] := ClkH mod 10;
  N[11] := ClkM div 10; N[12] := ClkM mod 10;
  N[13] := ClkS div 10; N[14] := ClkS mod 10;
  N[15] := ClkT;
end;

{ The reverse. If only the first five nibbles were entered, the clock itself
  is left alone. }
procedure TCops.ApplyNibbles(const N: array of Byte);
var i: Integer;
begin
  Alarm := 0;
  for i := 0 to 4 do Alarm := (Alarm shl 4) or (N[i] and 15);
  AlarmTenths := 0;
  if SetCount <= 5 then Exit;         { the alarm alone }
  ClkY := N[5] and 15;
  ClkDay := N[6] * 100 + N[7] * 10 + N[8];
  ClkH := N[9] * 10 + N[10];
  ClkM := N[11] * 10 + N[12];
  ClkS := N[13] * 10 + N[14];
  ClkT := N[15];
  ClkTicks := 0;
end;

{ A reset drops waiting bytes and any half-finished setting. }
procedure TCops.ResetReleased;
begin
  SetLength(Fifo, 0);
  Gap := 0;
  PortOn := True;
  SetMode := False;
  PowerOn;
end;

procedure TCops.ChangeKeyboard(Id: Byte);
begin
  { Nothing to report if it is the same keyboard. }
  if Id = KeyboardId then Exit;
  KeyboardId := Id;
  Send($80); Send(KeyboardId);
end;

{ $80 announces a reset code, here the keyboard's id. }
procedure TCops.PowerOn;
begin
  Send($80); Send(KeyboardId);
  Key(KEY_MOUSE_PLUG, True);
end;

{ CRDY is low, meaning ready for a command, for the first CRDY_LOW clocks of
  each cycle and high for the rest. }
function TCops.Crdy: Boolean;
begin
  Result := CrdyCount >= CRDY_LOW;
end;

{ One E clock: the CRDY cycle, the byte gap and, ten times a second, the alarm
  and the clock. }
procedure TCops.Tick;
begin
  Inc(CrdyCount);
  if CrdyCount >= CRDY_PERIOD then CrdyCount := 0;
  if Gap > 0 then Dec(Gap);
  if Mode = 0 then Exit;              { the clock is stopped }
  Inc(ClkTicks);
  if ClkTicks < TENTH_TICKS then Exit;
  ClkTicks := 0;
  { The alarm: reset code $FC when it counts down past 0 [C, manual Jul81
    pp.31 and 36]. The burn-in diagnostics' clock test sets 4 and 2 seconds
    and takes 0.4 s less to 0.6 s more, so the count that passes 0 comes
    as many seconds after the setting as were set. }
  if Mode >= 2 then
  begin
    if (Alarm = 0) and (AlarmTenths = 0) then
    begin
      Alarm := $FFFFF;
      Send($80); Send($FC);
    end;
    Inc(AlarmTenths);
    if AlarmTenths >= 10 then
    begin
      AlarmTenths := 0;
      if Alarm <> $FFFFF then Dec(Alarm);
    end;
  end;
  { Carry a tenth through seconds, minutes, hours and days. }
  Inc(ClkT);
  if ClkT < 10 then Exit;
  ClkT := 0; Inc(ClkS);
  if ClkS < 60 then Exit;
  ClkS := 0; Inc(ClkM);
  if ClkM < 60 then Exit;
  ClkM := 0; Inc(ClkH);
  if ClkH < 24 then Exit;
  ClkH := 0; Inc(ClkDay);
  { The end of the year: day 367, or 366 in a year that is not a leap one. The
    4-bit year wraps from 1995 to 1980. }
  if (ClkDay > 366) or ((ClkDay = 366) and ((ClkY mod 4) <> 0)) then
  begin
    ClkDay := 1;
    ClkY := (ClkY + 1) and 15;
  end;
end;

procedure TCops.HoldGap;
begin
  if Gap < BYTE_GAP then Gap := BYTE_GAP;
end;

{ Add to the end of the queue. }
procedure TCops.Send(Value: Byte);
begin
  SetLength(Fifo, Length(Fifo) + 1);
  Fifo[High(Fifo)] := Value;
end;

{ The gap and the port switch both hold bytes back. }
function TCops.HasByte: Boolean;
begin
  Result := (Length(Fifo) > 0) and (Gap = 0) and PortOn;
end;

{ Remove the oldest byte and start the gap to the next. }
function TCops.Take: Byte;
begin
  Result := Fifo[0];
  if Length(Fifo) > 1 then Move(Fifo[1], Fifo[0], Length(Fifo) - 1);
  SetLength(Fifo, Length(Fifo) - 1);
  Gap := BYTE_GAP;
  if Log then WriteLn(StdErr, Format('cops: byte %.2x to the 68000', [Result]));
end;

{ Clock data: $80 $Ey dd dh hm ms st, decimal digits (manual p.31, LibHW
  COPS state 3). Setting (manual p.36): $2x with the s bit (bit 3) set
  starts set mode, each $1n enters the next nibble in the order aaaaa y
  ddd hh mm ss t, and $2x with s clear ends it; only the nibbles entered
  change. Bits 1-0 are the mode: 0 stops the clock, 2 and 3 start the
  alarm, which 3 also lets turn the Lisa on [TBD: not while it is off]. }
procedure TCops.Command(Value: Byte);
var n: array[0..15] of Byte; i: Integer;
begin
  Inc(Commands);
  LastCommand := Value;
  if Log then WriteLn(StdErr, Format('cops: command %.2x', [Value]));
  { The high nibble is the command. }
  case Value shr 4 of
    0:
      case Value of
        { $00 port on, $01 port off, $02 send the clock. }
        $00: PortOn := True;
        $01: PortOn := False;
        $02:
          begin
            { The reply: a reset code, the year in it, then five bytes of
              digits. }
            ClockNibbles(n);
            Send($80); Send($E0 or n[5]);
            for i := 0 to 4 do Send((n[6 + 2 * i] shl 4) or n[7 + 2 * i]);
          end;
      end;
    1:
      if SetMode and (SetCount < 16) then
      begin
        SetNibbles[SetCount] := Value and 15;
        Inc(SetCount);
      end;
    2:
    begin
      { Mode and power: $20 to $23 turn the Lisa off, which lisarun then does. }
      Mode := Value and 3;
      if (Value and $C) = 0 then PoweredOff := True
      else if (Value and 8) <> 0 then
      begin
        { The first $2x with the s bit starts the entry. }
        if not SetMode then begin SetMode := True; SetCount := 0; end;
      end
      else if SetMode then
      begin
        SetMode := False;
        { Read the present clock, replace the nibbles that were entered, and
          set it. }
        ClockNibbles(n);
        for i := 0 to SetCount - 1 do n[i] := SetNibbles[i];
        ApplyNibbles(n);
      end;
    end;
    7:
      begin
        MouseEnabled := (Value and 8) <> 0;
        MouseInterval := Value and 7;
      end;
  end;
  { 3/4 keyboard LEDs, 5/6 NMI key, 8-F null: no visible effect here. }
end;

{ Bit 7 is 1 for down. }
procedure TCops.Key(Code: Byte; Down: Boolean);
begin
  if Down then Send(Code or $80) else Send(Code and $7F);
end;

{ A movement report is $00 and two signed bytes; longer movements go out as
  several reports. }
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

{ The power button: reset code $FB. Turning off is up to the software. }
procedure TCops.SoftPower;
begin
  Send($80); Send($FB);
end;

{ The queue, the settings and the clock. }
procedure TCops.SyncState(S: TStateIO);
var n: Integer;
begin
  S.Section('cops');
  n := S.Len(Length(Fifo));
  if not S.Saving then SetLength(Fifo, n);
  if n > 0 then S.Block(Fifo[0], n);
  S.I(Gap); S.I(CrdyCount); S.Bool(MouseEnabled); S.I(MouseInterval);
  S.Bool(PortOn); S.L(Commands); S.B(LastCommand); S.Bool(PoweredOff);
  S.B(KeyboardId);
  S.I(ClkY); S.I(ClkDay); S.I(ClkH); S.I(ClkM); S.I(ClkS); S.I(ClkT); S.I(ClkTicks);
  S.Bool(SetMode); S.Block(SetNibbles, SizeOf(SetNibbles)); 
  { The alarm is packed in with SetCount, which is at most 16: states saved
    before it have 0 there, a running clock and no alarm. }
  n := SetCount or (Mode shl 5) or (AlarmTenths shl 7) or (Integer($FFFFF xor Alarm) shl 11);
  { The top bit marks a state that has the packed fields. }
  if S.Saving then n := n or (1 shl 31) else n := 0;
  S.I(n);
  SetCount := n and $1F;
  if n < 0 then
  begin
    Mode := (n shr 5) and 3; AlarmTenths := (n shr 7) and 15;
    Alarm := $FFFFF xor (LongWord(n shr 11) and $FFFFF);
  end
  else begin Mode := 1; AlarmTenths := 0; Alarm := $FFFFF; end;
end;

end.
