{ serialtest - checks the serial number in the video state PROM
  (lisaio.pas InitSerial, SerialWord) by reading it the way the OS's
  SERNUM does [C, OS/source-SERNUM.TEXT]: 56 + 56 words, bit 15 of each;
  in each half find a 0 bit followed by the sync byte $FF, take the 12
  nibbles after it, check that nibbles 20-22 (BCD) equal the sum of
  nibbles 0-19 plus nibble 23, and make the number from nibbles 12-19
  (digits 1-3 * 65536 + digits 4-8).

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program serialtest;

{$mode objfpc}{$H+}

uses SysUtils, lisaio;

var
  IO: TLisaIO;
  Failures: Integer = 0;

procedure Check(Cond: Boolean; const What: string);
begin
  if not Cond then
  begin
    WriteLn('FAIL: ', What);
    Inc(Failures);
  end;
end;

{ SERNUM's FINDSYNC and GETNIBBLES over one 56-bit half (circular). }
function HalfNibbles(const Bits: array of Byte; Base: Integer;
  var Nib: array of Byte; At: Integer): Boolean;
var p, n, i, b, steps: Integer; acc: Byte;
{ A sync is a 0 bit and then eight 1 bits; the half is read as a ring. }
begin
  Result := False;
  p := 0; steps := 0;
  while Bits[Base + p] <> 0 do
  begin
    p := (p + 1) mod 56; Inc(steps);
    if steps > 112 then Exit;
  end;
  acc := 0;
  repeat
    p := (p + 1) mod 56; Inc(steps);
    if steps > 112 then Exit;
    acc := Byte((acc shl 1) or Bits[Base + p]);
  until acc = $FF;
  { The 12 nibbles after the sync. }
  for n := 0 to 11 do
  begin
    b := 0;
    for i := 1 to 4 do
    begin
      p := (p + 1) mod 56;
      b := (b shl 1) or Bits[Base + p];
    end;
    Nib[At + n] := b;
  end;
  Result := True;
end;

{ Reads the number as the OS would; Err as SERNUM's error codes (4 no
  sync, 5 checksum). }
function ReadSerial(out Err: Integer): LongInt;
var bits: array[0..111] of Byte; nib: array[0..23] of Byte;
    i, sum, chk: Integer; hi, lo: LongInt;
begin
  Result := 0; Err := 0;
  for i := 0 to 111 do bits[i] := IO.SerialWord shr 15;
  if not HalfNibbles(bits, 0, nib, 0) or not HalfNibbles(bits, 56, nib, 12) then
  begin
    Err := 4; Exit;
  end;
  chk := nib[20] * 100 + nib[21] * 10 + nib[22];
  sum := nib[23];
  for i := 0 to 19 do Inc(sum, nib[i]);
  if chk <> sum then begin Err := 5; Exit; end;
  hi := 0; for i := 12 to 14 do hi := hi * 10 + nib[i];
  lo := 0; for i := 15 to 19 do lo := lo * 10 + nib[i];
  Result := (hi shl 16) or (lo and $FFFF);
end;

{ Sets a number, reads it as the OS would, and compares. }
procedure Expect(Number: LongWord; Want: LongInt);
var err: Integer; got: LongInt;
begin
  if Number <> High(LongWord) then IO.SetSerialNumber(Number);
  IO.SerialPos := 0;     { the retrace enable at $FCE01A restarts it }
  got := ReadSerial(err);
  Check(err = 0, Format('serial %d: SERNUM error %d', [Number, err]));
  Check(got = Want, Format('serial %d: read %d, want %d', [Number, got, Want]));
end;

begin
  IO := TLisaIO.Create;
  { The default: digits 012 and 34567. }
  Check(IO.SerialNumber = DEFAULT_SERIAL, 'default serial number');
  Expect(High(LongWord), 12 * 65536 + 34567);
  Check(DEFAULT_SERIAL <> 0, 'the default must not be 0 (master tools)');
  Expect(0, 0);
  Expect(99965535, 999 * 65536 + 65535);
  Expect(10000001, 100 * 65536 + 1);
  if Failures = 0 then WriteLn('serialtest: all checks passed')
  else
  begin
    WriteLn('serialtest: ', Failures, ' failures');
    Halt(1);
  end;
end.
