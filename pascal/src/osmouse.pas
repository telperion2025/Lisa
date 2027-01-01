{ osmouse.pas - where the Lisa OS thinks the mouse is.

  The OS keeps the cursor location in LibHW's MousX/MousY. Its address is
  found by looking in physical memory for the code of LibHW's MouseLocation
  routine (LISA_OS/LIBHW/libhw-MOUSE.TEXT): MOVE.L MousX,D0 / MOVE.W D0,D1 /
  SWAP D0 / RTS = 20 39 aa aa aa aa 32 00 48 40 4E 75. Used by the input
  script's mouseto and by the live window, which both steer the Lisa's
  cursor to a screen position with small relative moves, since the OS may
  scale mouse motion.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit osmouse;

{$mode objfpc}{$H+}

interface

uses SysUtils, machine;

type
  TOsMouse = class
  public
    Addr: LongWord;           { logical address of MousX, or 0 }
    { Report the address on stderr when it is found (lisarun's input log). }
    Log: Boolean;
    { Looks for MouseLocation; True once MousX has been found. }
    function Find(M: TLisaMachine): Boolean;
    { True while the MMU is in setup mode: the OS is changing the memory map
      (it does so at each process switch, a double-click's among them), and
      a logical address with A14 clear, as MousX's has, is a physical one.
      The location can't be read then; wait and look again. }
    function MapOff(M: TLisaMachine): Boolean;
    { The OS's mouse location in screen pixels (0-719, 0-363); False while
      the OS has not been found in memory (the boot ROM, for one), and
      while MapOff. }
    function XY(M: TLisaMachine; out X, Y: Integer): Boolean;
    { The boot ROM's cursor location, while the ROM is running (PC in
      $FE0000-$FE3FFF): words at $486 (x) and $488 (y) from the start of RAM, copied at
      $496/$498 [S: ROM H, found by moving the mouse in the startup menu
      and comparing memory; the ROM scales x motion by about 1.5]. ROM 3A
      (Mac XL) keeps it at the same place [S, found the same way]. }
    function RomXY(M: TLisaMachine; out X, Y: Integer): Boolean;
    { Where the Mac thinks the mouse is, under MacWorks: the Mac's low-
      memory global Mouse ($830: v, then h, words) [C, Inside Macintosh
      III, "Summary of the Toolbox Event Manager"]. MacWorks keeps the
      Mac's low memory at logical 0; it is taken to be running when the
      global ScrnBase ($824) maps to the frame buffer (the video latch's
      page), and the location is inside the screen. }
    function MacXY(M: TLisaMachine; out X, Y: Integer): Boolean;
    { Forgets the address (after a restart, say). }
    procedure Reset;
  end;

implementation

{ Scan the first 2 MB of physical memory for MouseLocation's code. 68000
  instructions are on even addresses, so step by two. The four address bytes
  (offsets 2 to 5) are not compared, since they are what is wanted. }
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
      { The absolute address in the MOVE.L, big-endian: where MousX is. }
      Addr := (LongWord(mem[p + 2]) shl 24) or (LongWord(mem[p + 3]) shl 16) or
              (LongWord(mem[p + 4]) shl 8) or mem[p + 5];
      if Log then WriteLn(StdErr, Format('input: MousX at %.6x', [Addr]));
      Exit(True);
    end;
    Inc(p, 2);
  end;
  Result := False;
end;

{ A long word of RAM at a supervisor logical address, read without going
  through the bus (no I/O side effects); False if it is not RAM. }
function PeekRam32(M: TLisaMachine; Addr: LongWord; out V: LongWord): Boolean;
var phys: LongWord; i: Integer;
begin
  V := 0;
  { In setup mode the map is not in use, so there is nothing to look up. }
  if M.Bus.Mmu.Setup then Exit(False);
  { A bus error here only means "not mapped"; it must not reach the CPU. }
  try
    phys := M.Bus.Mmu.Translate(Addr, False, True);
  except
    Exit(False);
  end;
  { All four bytes must be in fitted RAM, not in I/O space. }
  if (phys < M.Bus.RamLo) or (phys + 3 >= M.Bus.RamHi) then Exit(False);
  for i := 0 to 3 do V := (V shl 8) or M.Bus.Mem[phys + LongWord(i)];
  Result := True;
end;

{ Mouse coordinates under MacWorks, if it is running. }
function TOsMouse.MacXY(M: TLisaMachine; out X, Y: Integer): Boolean;
var base, scrn, v: LongWord;
begin
  X := 0; Y := 0;
  { The frame buffer's physical address, from the video latch. }
  base := LongWord(M.Bus.IO.VideoLatch and $3F) shl 15;
  { ScrnBase must be readable and translate to that frame buffer; anything
    else there means the Mac's low memory is not in place. }
  if not PeekRam32(M, $824, scrn) then Exit(False);
  try
    if M.Bus.Mmu.Translate(scrn and $FFFFFF, False, True) <> base then Exit(False);
  except
    Exit(False);
  end;
  { Mouse is a QuickDraw Point: v in the high word, h in the low one, both
    signed. Off-screen values mean this was not a Point after all. }
  if not PeekRam32(M, $830, v) then Exit(False);
  Y := SmallInt(v shr 16);
  X := SmallInt(v and $FFFF);
  Result := (X >= 0) and (Y >= 0) and (X < M.Bus.IO.ScreenW) and (Y < M.Bus.IO.ScreenH);
end;

function TOsMouse.MapOff(M: TLisaMachine): Boolean;
begin
  Result := M.Bus.Mmu.Setup;
end;

{ The mouse location to steer by: the Mac's under MacWorks, else the OS's. }
function TOsMouse.XY(M: TLisaMachine; out X, Y: Integer): Boolean;
var v: LongWord;
begin
  if MacXY(M, X, Y) then Exit(True);
  X := 0; Y := 0;
  if MapOff(M) then Exit(False);
  { Look for the OS's variable only until it has been found once. }
  if (Addr = 0) and not Find(M) then Exit(False);
  { MousX and MousY lie next to each other, so one long read gets both. The
    segment may not be mapped at this moment, which only means "ask again". }
  try
    v := M.Bus.Read32(Addr, True);
  except
    Exit(False);
  end;
  X := SmallInt(v shr 16);
  Y := SmallInt(v and $FFFF);
  Result := True;
end;

{ The ROM keeps its variables at the bottom of RAM, wherever that is, so read
  them there directly instead of through the map. }
function TOsMouse.RomXY(M: TLisaMachine; out X, Y: Integer): Boolean;
var pc, a: LongWord;
begin
  pc := M.Cpu.PC and $FFFFFF;
  a := M.Bus.RamLo + $486;
  X := (M.Bus.Mem[a] shl 8) or M.Bus.Mem[a + 1];
  Y := (M.Bus.Mem[a + 2] shl 8) or M.Bus.Mem[a + 3];
  Result := (pc >= $FE0000) and (pc < $FE4000) and (X < M.Bus.IO.ScreenW) and (Y < M.Bus.IO.ScreenH);
end;

procedure TOsMouse.Reset;
begin
  Addr := 0;
end;

end.
