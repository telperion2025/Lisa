{ videoframe.pas - where the screen is in memory, and how its bits turn
  into pixels: shared by the live window (display.pas), the screen dumps
  (inputscript.pas SaveScreen) and pascal/tests/videotest.pas.

  The frame buffer is in main RAM at the page the video address latch
  $FCE800 picks: D5-D0 are physical address bits 20-15, so the page is a
  32 KB boundary [C, RM248/LDEQU]. A line is ScreenStride bytes (90 on a
  Lisa, 76 with the Mac XL Screen Kit) with no padding between lines; bit
  7 of a byte is the leftmost dot; a 1 bit is black, a 0 white [C,
  hardware-notes section 4]. The Lisa has no inverse-video switch: white
  on black is the software's doing (it writes the bits inverted).

  The video circuit reads RAM as it scans, so a write shows at the next
  refresh after it; a frame taken by FrameToPixels is what RAM held then.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit videoframe;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

uses lisaio;

const
  { The two values a dot can have in an ARGB pixel, both fully opaque. }
  PIXEL_BLACK = $FF000000;
  PIXEL_WHITE = $FFFFFFFF;

{ Physical address of the frame buffer: the latch's page. }
function FrameBase(IO: TLisaIO): LongWord;
{ Bytes in a frame: stride x lines. }
function FrameBytes(IO: TLisaIO): LongWord;
{ Pixels (ARGB, ScreenW x ScreenH, row by row) from the frame buffer in
  Mem (physical memory). Pixels must hold ScreenW * ScreenH entries. }
procedure FrameToPixels(IO: TLisaIO; const Mem: array of Byte; var Pixels: array of LongWord);

implementation

function FrameBase(IO: TLisaIO): LongWord;
begin
  { Latch bits 5-0 are physical address bits 20-15: a page of 32 KB. }
  Result := LongWord(IO.VideoLatch and $3F) shl 15;
end;

function FrameBytes(IO: TLisaIO): LongWord;
begin
  Result := LongWord(IO.ScreenStride) * LongWord(IO.ScreenH);
end;

procedure FrameToPixels(IO: TLisaIO; const Mem: array of Byte; var Pixels: array of LongWord);
{ base: the frame's first byte; row: this line's first byte; p: the next pixel
  to write; bits: the byte being shifted out. }
var base, row, y, x, p: LongWord; bits: Byte; b: Integer;
begin
  base := FrameBase(IO);
  p := 0;
  for y := 0 to LongWord(IO.ScreenH) - 1 do
  begin
    { Lines follow each other without padding, ScreenStride bytes apart. }
    row := base + y * LongWord(IO.ScreenStride);
    for x := 0 to LongWord(IO.ScreenW) div 8 - 1 do
    begin
      { The mask keeps a latch set to the top of memory inside Mem. }
      bits := Mem[(row + x) and $FFFFFF];
      { Eight dots per byte, bit 7 first: test the top bit, then shift the
        next one into its place. }
      for b := 0 to 7 do
      begin
        if (bits and $80) <> 0 then Pixels[p] := PIXEL_BLACK else Pixels[p] := PIXEL_WHITE;
        bits := bits shl 1;
        Inc(p);
      end;
    end;
  end;
end;

end.
