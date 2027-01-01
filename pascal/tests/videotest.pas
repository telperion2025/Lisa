{ videotest - unit checks of the screen (videoframe.pas) and the video
  address latch (lisaio.pas), one section per roadmap step "M2 video
  unit: ...". The frames are taken with FrameToPixels, the routine the
  live window draws with.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program videotest;

{$mode objfpc}{$H+}

uses SysUtils, lisaio, lisabus, videoframe;

const
  LATCH = $FCE800;

var
  Bus: TLisaBus;
  IO: TLisaIO;
  Px: array of LongWord;
  Failures: Integer = 0;
  Checks: Integer = 0;
  Section: string;

{ Counts a check and reports it if it failed. }
procedure Check(Cond: Boolean; const What: string);
begin
  Inc(Checks);
  if not Cond then
  begin
    WriteLn('FAIL [', Section, ']: ', What);
    Inc(Failures);
  end;
end;

{ Takes a frame of the screen as the window would show it. }
procedure Frame;
begin
  SetLength(Px, IO.ScreenW * IO.ScreenH);
  FrameToPixels(IO, Bus.Mem, Px);
end;

function Black(X, Y: Integer): Boolean;
begin
  Result := Px[Y * IO.ScreenW + X] = PIXEL_BLACK;
end;

function CountBlack: Integer;
var i: Integer;
begin
  Result := 0;
  for i := 0 to High(Px) do if Px[i] = PIXEL_BLACK then Inc(Result);
end;

{ Fills a piece of RAM with one byte. }
procedure Fill(Base: LongWord; Len: Integer; V: Byte);
begin
  FillChar(Bus.Mem[Base], Len, V);
end;

procedure SetLatch(V: Byte);
begin
  IO.Write(LATCH, V);
end;

{ Where each byte of the frame ends up on the screen. }
procedure StrideMath;
begin
  Section := 'stride math';
  Check((IO.ScreenW = 720) and (IO.ScreenH = 364) and (IO.ScreenStride = 90), 'Lisa: 720x364, 90 bytes a line');
  Check(FrameBytes(IO) = 32760, 'a frame is 32760 bytes, inside one 32 KB page');
  SetLatch($2F);
  Fill(FrameBase(IO), 32768, 0);
  Bus.Mem[FrameBase(IO) + 90] := $80;          { line 1, first dot }
  Bus.Mem[FrameBase(IO) + 363 * 90 + 89] := $01; { last line, last dot }
  Frame;
  Check(Black(0, 1) and not Black(0, 0), 'byte 90 starts line 1');
  Check(Black(719, 363), 'byte 32759 ends the last line');
  Check(CountBlack = 2, 'no padding between lines');
  IO.UseMacXLScreen;
  Check((IO.ScreenStride = 76) and (FrameBytes(IO) = 76 * 431), 'Mac XL: 608x431, 76 bytes a line');
  Fill(FrameBase(IO), 32768, 0);
  Bus.Mem[FrameBase(IO) + 76 * 430 + 75] := $01;
  Frame;
  Check(Black(607, 430) and (CountBlack = 1), 'Mac XL: byte 32755 is the last dot');
  { back to the Lisa's screen }
  IO.ScreenW := 720; IO.ScreenH := 364; IO.ScreenStride := 90;
  IO.SquarePixels := False;
end;

{ The latch moves the screen to another 32 KB page of RAM. }
procedure PageSwitch;
begin
  Section := 'page register switch';
  Fill(0, $200000, 0);
  Fill($2F shl 15, 32760, $FF);                { page $2F all black }
  SetLatch($2F);
  Check(FrameBase(IO) = $178000, 'latch $2F: frame at $178000 (end of a 1.5 MB machine)');
  Frame;
  Check(CountBlack = 720 * 364, 'page $2F shown');
  SetLatch($1F);
  Check(FrameBase(IO) = $0F8000, 'latch $1F: frame at $0F8000');
  Frame;
  Check(CountBlack = 0, 'page $1F (empty) shown after the switch');
  SetLatch($2F);
  Frame;
  Check(CountBlack = 720 * 364, 'switching back shows page $2F again, unchanged');
end;

{ Only six bits of the latch are the address. }
procedure LatchBehaviour;
begin
  Section := 'latch behaviour';
  SetLatch($AF);                               { DEFVID2: LED on, page $2F }
  Check(FrameBase(IO) = $178000, 'D7 (LED) and D6 do not move the frame');
  Check(IO.VideoLatch = $AF, 'the latch keeps the byte written');
  SetLatch($3F);
  Check(FrameBase(IO) = $1F8000, 'D5-D0 are address bits 20-15: $3F is the top 32 KB of 2 MB');
  SetLatch($00);
  Check(FrameBase(IO) = 0, 'page 0');
  { the latch is written through the I/O space (segment $7E here) }
  Bus.Write8($FCE800, $2F, True);
  Check(IO.VideoLatch = $2F, 'a CPU write through the MMU reaches the latch');
  Check(IO.Read(LATCH) = 0, 'the latch is write-only (reads 0)');
  Check(IO.VideoLatch = $2F, 'reading does not change it');
end;

procedure ClearScreen;
begin
  Section := 'clear screen';
  SetLatch($2F);
  Fill(FrameBase(IO), 32760, $00);
  Frame;
  Check(CountBlack = 0, 'all 0 bits: white screen');
  Fill(FrameBase(IO), 32760, $FF);
  Frame;
  Check(CountBlack = 720 * 364, 'all 1 bits: black screen');
  Fill(FrameBase(IO), 32760, $AA);
  Frame;
  Check(Black(0, 0) and not Black(1, 0) and (CountBlack = 720 * 364 div 2), '$AA: alternate dots, bit 7 leftmost');
end;

procedure InverseVideo;
var i: Integer; plain: array of LongWord; ok: Boolean;
begin
  Section := 'inverse video';
  SetLatch($2F);
  for i := 0 to 32759 do Bus.Mem[FrameBase(IO) + LongWord(i)] := Byte(i * 7 + i shr 8);
  Frame;
  plain := Copy(Px);
  for i := 0 to 32759 do Bus.Mem[FrameBase(IO) + LongWord(i)] := not Bus.Mem[FrameBase(IO) + LongWord(i)];
  Frame;
  ok := True;
  for i := 0 to High(Px) do
    if (Px[i] = PIXEL_BLACK) = (plain[i] = PIXEL_BLACK) then ok := False;
  Check(ok, 'inverting the bits inverts every dot (the Lisa inverts in software)');
  Check((PIXEL_BLACK = $FF000000) and (PIXEL_WHITE = $FFFFFFFF), 'two colours only: 1 black, 0 white');
end;

{ Every one of the 262,080 dots. }
procedure FullFrame;
var i, x, y: Integer; ok: Boolean; b: Byte;
begin
  Section := 'full-frame write';
  SetLatch($2F);
  for i := 0 to 32767 do Bus.Mem[FrameBase(IO) + LongWord(i)] := Byte((i * 31) xor (i shr 7));
  Frame;
  ok := True;
  for y := 0 to 363 do
    for x := 0 to 719 do
    begin
      b := Bus.Mem[FrameBase(IO) + LongWord(y * 90 + x div 8)];
      if ((b shr (7 - x mod 8)) and 1 = 1) <> Black(x, y) then ok := False;
    end;
  Check(ok, 'every dot of a full-frame pattern matches its bit');
  { the 8 bytes past the frame (to the end of the 32 KB page) are not shown }
  Fill(FrameBase(IO), 32760, 0);
  Fill(FrameBase(IO) + 32760, 8, $FF);
  Frame;
  Check(CountBlack = 0, 'bytes 32760-32767 of the page are off screen');
end;

{ Single writes change only their own dots. }
procedure PartialLine;
begin
  Section := 'partial-line writes';
  SetLatch($2F);
  Fill(FrameBase(IO), 32760, 0);
  Bus.Mem[FrameBase(IO) + 100 * 90 + 45] := $81;  { line 100, dots 360 and 367 }
  Frame;
  Check(Black(360, 100) and Black(367, 100), 'byte 45 of line 100 is dots 360-367');
  Check(CountBlack = 2, 'only those dots change');
  { a word write (the 68000 writes the frame a word at a time) }
  Bus.Write16(FrameBase(IO) + 200 * 90 + 10, $F00F, True);
  Frame;
  Check(Black(80, 200) and Black(83, 200) and not Black(84, 200) and Black(95, 200),
    'a word write: high byte left, low byte right');
end;

procedure RefreshMidFrame;
var first: array of LongWord;
begin
  Section := 'refresh vs mid-frame writes';
  SetLatch($2F);
  Fill(FrameBase(IO), 32760, 0);
  Frame;
  first := Copy(Px);
  { a write after a frame is taken shows at the next one, not in it }
  Bus.Mem[FrameBase(IO) + 5 * 90] := $FF;
  Check(first[5 * 720] = PIXEL_WHITE, 'a frame already taken does not change');
  Frame;
  Check(Black(0, 5) and Black(7, 5), 'the next refresh shows the write');
  { a latch switch between refreshes moves the whole next frame }
  Fill($1F shl 15, 32760, $FF);
  SetLatch($1F);
  Frame;
  Check(CountBlack = 720 * 364, 'a latch write takes effect at the next refresh');
end;

var seg: Integer;
begin
  Bus := TLisaBus.Create(2 * 1024 * 1024);
  IO := Bus.IO;
  { MMU: segments 0-15 map the 2 MB of RAM 1:1, segment $7E the I/O space }
  Bus.Mmu.Setup := False;
  for seg := 0 to 15 do
  begin
    Bus.Mmu.Regs[0, seg].Sorg := seg * $100;
    Bus.Mmu.Regs[0, seg].Slim := $0700;   { read/write; $0000 is invalid }
  end;
  Bus.Mmu.Regs[0, $7E].Slim := $0900;
  StrideMath;
  PageSwitch;
  LatchBehaviour;
  ClearScreen;
  InverseVideo;
  FullFrame;
  PartialLine;
  RefreshMidFrame;
  Bus.Free;
  if Failures = 0 then WriteLn(Format('videotest: all %d checks passed', [Checks]))
  else
  begin
    WriteLn(Format('videotest: %d of %d checks failed', [Failures, Checks]));
    Halt(1);
  end;
end.
