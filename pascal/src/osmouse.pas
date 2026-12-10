{ osmouse.pas - where the Lisa OS thinks the mouse is.

  The OS keeps the cursor location in LibHW's MousX/MousY. Its address is
  found by looking in physical memory for the code of LibHW's MouseLocation
  routine (LISA_OS/LIBHW/libhw-MOUSE.TEXT): MOVE.L MousX,D0 / MOVE.W D0,D1 /
  SWAP D0 / RTS = 20 39 aa aa aa aa 32 00 48 40 4E 75. Used by the input
  script's mouseto and by the live window, which both steer the Lisa's
  cursor to a screen position with small relative moves, since the OS may
  scale mouse motion.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit osmouse;

{$mode objfpc}{$H+}

interface

uses SysUtils, machine;

type
  TOsMouse = class
  public
    Addr: LongWord;           { logical address of MousX, or 0 }
    Log: Boolean;
    { Looks for MouseLocation; True once MousX has been found. }
    function Find(M: TLisaMachine): Boolean;
    { The OS's mouse location in screen pixels (0-719, 0-363); False while
      the OS has not been found in memory (the boot ROM, for one). }
    function XY(M: TLisaMachine; out X, Y: Integer): Boolean;
    { The boot ROM's cursor location, while the ROM is running (PC in
      $FE0000-$FE3FFF): words at physical $486 (x) and $488 (y), copied at
      $496/$498 [S: ROM H, found by moving the mouse in the startup menu
      and comparing memory; the ROM scales x motion by about 1.5]. }
    function RomXY(M: TLisaMachine; out X, Y: Integer): Boolean;
    { Forgets the address (after a restart, say). }
    procedure Reset;
  end;

implementation

function TOsMouse.Find(M: TLisaMachine): Boolean;
var p: LongWord; mem: PByte;
begin
  mem := @M.Bus.Mem[0];
  p := 0;
  while p < $200000 - 12 do
  begin
    if (mem[p] = $20) and (mem[p + 1] = $39) and (mem[p + 6] = $32) and
       (mem[p + 7] = $00) and (mem[p + 8] = $48) and (mem[p + 9] = $40) and
       (mem[p + 10] = $4E) and (mem[p + 11] = $75) then
    begin
      Addr := (LongWord(mem[p + 2]) shl 24) or (LongWord(mem[p + 3]) shl 16) or
              (LongWord(mem[p + 4]) shl 8) or mem[p + 5];
      if Log then WriteLn(StdErr, Format('input: MousX at %.6x', [Addr]));
      Exit(True);
    end;
    Inc(p, 2);
  end;
  Result := False;
end;

function TOsMouse.XY(M: TLisaMachine; out X, Y: Integer): Boolean;
var v: LongWord;
begin
  X := 0; Y := 0;
  if (Addr = 0) and not Find(M) then Exit(False);
  try
    v := M.Bus.Read32(Addr, True);
  except
    Exit(False);
  end;
  X := SmallInt(v shr 16);
  Y := SmallInt(v and $FFFF);
  Result := True;
end;

function TOsMouse.RomXY(M: TLisaMachine; out X, Y: Integer): Boolean;
var pc: LongWord;
begin
  pc := M.Cpu.PC and $FFFFFF;
  X := (M.Bus.Mem[$486] shl 8) or M.Bus.Mem[$487];
  Y := (M.Bus.Mem[$488] shl 8) or M.Bus.Mem[$489];
  Result := (pc >= $FE0000) and (pc < $FE4000) and (X < 720) and (Y < 364);
end;

procedure TOsMouse.Reset;
begin
  Addr := 0;
end;

end.
