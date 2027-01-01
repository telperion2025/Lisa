{ iotest - checks of what Apple's own diagnostics measure on the I/O and CPU
  boards (the Lisa 2/10 burn-in disk, P/N 889-4011-A, run with the real
  ROMs): forced memory errors and the bus timeout, the dot being shown in
  the status register, the clock's alarm, and 6504 code that works the
  floppy controller's lines. No ROM or disk image is needed.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program iotest;

{$mode objfpc}{$H+}

uses SysUtils, cops, lisaio, floppyctl, lisabus;

var
  Failures: Integer = 0;
  Checks: Integer = 0;

procedure Check(Cond: Boolean; const What: string);
begin
  Inc(Checks);
  if Cond then Exit;
  WriteLn('FAIL: ', What);
  Inc(Failures);
end;

const
  { The addresses that switch each kind of error detection on and off. }
  STATUS = $FCF801; ERR_LATCH = $FCF000;
  DIAG1_OFF = $FCE000; DIAG1_ON = $FCE002; WWP_OFF = $FCE004; WWP_ON = $FCE006;
  SOFT_OFF = $FCE014; SOFT_ON = $FCE016; HARD_OFF = $FCE01C; HARD_ON = $FCE01E;

{ DIAG1 and DIAG2 make the memory report errors on purpose. }
procedure MemoryErrors;
var B: TLisaBus; IO: TLisaIO;

  { status bits 0 soft, 1 hard, 3 bus timeout, all 1 when quiet }
  function St: Integer;
  begin
    Result := IO.Read(STATUS) and $0B;
  end;

begin
  B := TLisaBus.Create(1 shl 20);
  IO := B.IO;
  IO.FdcEnabled := True;
  Check(St = $0B, 'no error after power-on');
  IO.Read(HARD_ON); IO.Read(WWP_ON);
  IO.WriteCycle($1234);
  Check(St = $09, 'DIAG2 forces a hard error on a write');
  Check(IO.NmiPending, 'and the NMI');
  Check(IO.Read(ERR_LATCH) = $1234 shr 5, 'the latch holds its address');
  IO.NmiPending := False;
  IO.WriteCycle($2000);
  Check(not IO.NmiPending, 'no second NMI until the error is cleared');
  IO.Read(WWP_OFF); IO.Read(HARD_OFF);
  Check(St = $0B, 'turning detection off clears it');

  IO.Read(DIAG1_ON);
  IO.WriteCycle($4000);
  Check((St = $0B) and not IO.NmiPending, 'no soft error with detection off');
  IO.Read(SOFT_ON);
  IO.WriteCycle($4000);
  Check((St = $0A) and IO.NmiPending, 'DIAG1 forces a soft error and the NMI');
  IO.Read(DIAG1_OFF);
  IO.Read(ERR_LATCH);
  Check(St = $0B, 'reading the latch clears a soft error');
  IO.Read(SOFT_OFF);

  Check(IO.NoAnswer($FC0000) and (St = $03), 'an empty slot: bus timeout');
  IO.Read(ERR_LATCH);
  Check(St = $0B, 'reading the latch clears the timeout');
  B.Free;
end;

{ Bit 4 of the status register: the dot being shown, 1 a bright one. }
procedure VideoBit;
var B: TLisaBus; i, ln, want, got, bad, n, line: Integer;
begin
  { Alternate lines black and white. }
  B := TLisaBus.Create(1 shl 20);
  for ln := 0 to 363 do
    FillChar(B.Mem[ln * 90], 90, -Ord(Odd(ln)));
  B.IO.VideoLatch := 0;
  bad := 0; n := 0;
  for i := 0 to B.IO.Video.Count - 1 do
  begin
    B.IO.FrameTicks := 2 * i;
    got := (B.IO.Read(STATUS) shr 4) and 1;
    want := 0;
    if i > 0 then
    begin
      line := B.IO.Video.States[i - 1].Line;
      if B.IO.Video.States[i - 1].Display and (line < 364) and not Odd(line) then want := 1;
    end;
    Inc(n, got);
    if got <> want then Inc(bad);
  end;
  Check(bad = 0, Format('the video bit follows the picture (%d states differ)', [bad]));
  Check(n = 182 * 45, Format('bright on 182 lines of 45 words (%d)', [n]));
  B.Free;
end;

{ The COPS clock's countdown timer. }
procedure Alarm;
var C: TCops; e: Integer; s: string;

  procedure SetAlarm(Seconds: Byte);
  var i: Integer;
  begin
    { Point at the timer, write its five digits, start the clock. }
    C.Command($2C);
    for i := 1 to 4 do C.Command($10);
    C.Command($10 or Seconds);
    C.Command($26);
  end;

  { E clocks until a byte comes, or the limit }
  function Wait(Limit: Integer): Integer;
  begin
    Result := 0;
    while not C.HasByte and (Result < Limit) do begin C.Tick; Inc(Result); end;
  end;

  function Bytes(N: Integer): string;
  begin
    Result := '';
    while N > 0 do
    begin
      if Wait(1000) >= 1000 then Exit;
      Result := Result + IntToHex(C.Take, 2);
      Dec(N);
    end;
  end;

begin
  C := TCops.Create;
  C.SetClock(5, 123, 4, 5, 6);
  SetAlarm(2);
  e := Wait(5 * 509380);
  Check(Abs(e - 2 * 509380) < 60000, Format('an alarm of 2 comes after 2 s (%d E clocks)', [e]));
  s := Bytes(2);
  Check(s = '80FC', 'reset code $FC (' + s + ')');
  Check(Wait(3 * 509380) >= 3 * 509380, 'and only once');
  SetAlarm(1);
  C.Command($25);
  Check(Wait(3 * 509380) >= 3 * 509380, 'mode 1 keeps the timer off');
  C.Command($02);
  s := Bytes(7);
  Check(Copy(s, 1, 10) = '80E5123040', 'setting the alarm leaves the date and time (' + s + ')');
  { mode 0 stops the clock }
  C.SetClock(5, 123, 4, 5, 6);
  C.Command($2C);
  Check(Wait(3 * 509380) >= 3 * 509380, 'nothing comes while the clock is stopped');
  C.Command($25);
  C.Command($02);
  s := Bytes(7);
  Check(Copy(s, 1, 12) = '80E512304050', 'the clock stood still (' + s + ')');
  C.Free;
end;

{ 6504 code run by go byte $84. }
{ Two short programs for the controller's own 6504. }
procedure Called6504;
const
  { STA $0419 / LDX #100 / L: DEX / BNE L / STA $0418 / RTS: DIS high for
    4 + 2 + 100 * 5 cycles or so, 125 E clocks }
  HOLD: array[0..11] of Byte = ($8D, $19, $04, $A2, $64, $CA, $D0, $FD, $8D, $18, $04, $60);
var F: TFloppyController; i, lows, held: Integer; was: Boolean;
begin
  F := TFloppyController.Create;
  F.Reset;
  for i := 1 to 5000 do F.Tick;
  { idle: the drive scan pulls DSKDIAG low now and then }
  lows := 0; was := True;
  for i := 1 to 2 * SCAN_PERIOD_E do
  begin
    F.Tick;
    if was and not F.DiskDiag then Inc(lows);
    was := F.DiskDiag;
  end;
  Check(lows = 2, Format('idle: DSKDIAG pulses twice in %d E clocks (%d)', [2 * SCAN_PERIOD_E, lows]));
  for i := 0 to High(HOLD) do F.Write(2 * ($200 + i) + 1, HOLD[i]);
  F.Write(3, 0); F.Write(5, 2);
  F.Write(1, $84);
  held := 0;
  for i := 1 to 3000 do
  begin
    F.Tick;
    if F.KeepsRam then Inc(held);
  end;
  Check((held > 110) and (held < 140), Format('DIS is held for about 125 E clocks (%d)', [held]));

  Check(F.Read(1) = 0, 'and the call returns');
  F.Free;

  { The Lisa 1's controller: a longer pulse, and its stack out of the way of
    a routine at the top of page 1 (LisaTest 1.0 puts one at $01F4). }
  F := TFloppyController.Create;
  F.Twiggy := True;
  F.Reset;
  for i := 1 to 5000 do F.Tick;
  lows := 0;
  for i := 1 to SCAN_PERIOD_E do
  begin
    F.Tick;
    if not F.DiskDiag then Inc(lows);
  end;
  Check(lows = SCAN_LOW_TWIGGY_E, Format('Twiggy: DSKDIAG is low for %d E clocks of the scan (%d)', [SCAN_LOW_TWIGGY_E, lows]));
  for i := 0 to High(HOLD) do F.Write(2 * ($1F4 + i) + 1, HOLD[i]);
  F.Write(3, $F4); F.Write(5, 1);
  F.Write(1, $84);
  for i := 1 to 3000 do F.Tick;
  Check(F.Read(2 * $1FF + 1) = $60, 'a called routine at $01F4-$01FF is not overwritten by the stack');
  F.Free;
end;

begin
  MemoryErrors;
  VideoBit;
  Alarm;
  Called6504;
  if Failures = 0 then WriteLn(Format('iotest: all %d checks passed', [Checks]))
  else
  begin
    WriteLn(Format('iotest: %d of %d checks failed', [Failures, Checks]));
    Halt(1);
  end;
end.
