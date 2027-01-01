{ cons.pas - the Carthage console: text on the Lisa's bitmap screen
  (roadmap step 925).

  The frame buffer is where the boot ROM left it (PROM_SCREEN): 720 x 364
  dots, 90 bytes a line, a 1 bit black [C, hardware notes 3]. Characters
  are 8 x 9 dot cells from the public domain font8x8 (pascal/src/
  font8x8.inc, also lisarun's menu font), 90 columns by 40 lines. On a
  Macintosh XL with the Screen Kit (boot ROM 3A) the screen is 608 x 431,
  76 bytes a line: 76 columns by 47 lines.

  It understands enough of a VT100 for the shell and vi (TERM=vt100):
  CR, LF, BS, TAB, BEL, and ESC [ with A B C D H f J K m L M (reverse
  video for m 7). Output scrolls by moving the bitmap up a line.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit cons;

{$mode objfpc}{$H-}{$R-}{$Q-}

interface

procedure cninit;
procedure cnputc(c: Char);
procedure cnwrite(p: PChar; n: LongInt);
procedure cncursor(show: Boolean);

{ kernel messages }
procedure kputc(c: Char);
procedure kputs(const s: ShortString);
procedure kputdec(v: LongInt);
procedure kputhex(v: LongWord; digits: Integer);
procedure panic(const s: ShortString);

var
  { The size in characters, where the frame buffer is, and its bytes to a
    line. }
  ncols, nrows: Integer;
  screenbase: LongWord;
  stride: Integer;
  macxl: Boolean;
  { a copy of console output for host-side tests is not kept; the
    screen is read back by scripts/screen-text.py --carthage }

implementation

uses machdep;

{$I font8x8.inc}

const
  CELLH = 9;

var
  { The font with its bits the way round the screen has them. }
  glyph: array[32..126, 0..7] of Byte;
  row, col: Integer;
  esc: Integer;              { 0 none, 1 after ESC, 2 in ESC [ }
  escargs: array[0..3] of Integer;
  nargs: Integer;
  reverse: Boolean;
  cursoron: Boolean;
  cursorshown: Boolean;
  height: Integer;

{ The bits of a byte in the opposite order. }
function rev8(b: Byte): Byte;
var i: Integer;
begin
  Result := 0;
  for i := 0 to 7 do
    if (b and (1 shl i)) <> 0 then Result := Result or ($80 shr i);
end;

procedure cninit;
var c, i: Integer;
begin
  for c := 32 to 126 do
    for i := 0 to 7 do
      glyph[c, i] := rev8(FONT8X8[c, i]);
  screenbase := peekl(PROM_SCREEN);
  { The ROM's version word at $FE3FFC is $02 and a letter on a Lisa 2
    ($0248 for H) and $0341 for 3A, the Mac XL Screen Kit's ROM [C, the
    ROM images in images/roms/lisa] }
  macxl := (peekw(PROM_VERSION) shr 8) = 3;
  if macxl then
  begin
    stride := 76; height := 431;
  end
  else
  begin
    stride := 90; height := 364;
  end;
  { One byte is one character wide. }
  ncols := stride;
  nrows := height div CELLH;
  bzero(Pointer(screenbase), stride * height);
  row := 0; col := 0; esc := 0; reverse := False;
  cursoron := True; cursorshown := False;
end;

{ The cursor is the whole cell with its dots reversed; doing it twice takes it
  away. }
procedure xorcursor;
var p: PByte; i: Integer;
begin
  p := PByte(Pointer(screenbase + LongWord(row * CELLH * stride + col)));
  for i := 0 to CELLH - 1 do
  begin
    p^ := p^ xor $FF;
    Inc(p, stride);
  end;
end;

{ Shows or hides the cursor, unless it already is as wanted. }
procedure cncursor(show: Boolean);
begin
  if show and cursoron and not cursorshown then
  begin
    xorcursor; cursorshown := True;
  end
  else if (not show) and cursorshown then
  begin
    xorcursor; cursorshown := False;
  end;
end;

{ Draws a character: eight lines of the glyph and an empty one, all reversed
  if reverse is on. }
procedure drawchar(r, c: Integer; ch: Char);
var p: PByte; i: Integer; g: Byte; x: Byte;
begin
  p := PByte(Pointer(screenbase + LongWord(r * CELLH * stride + c)));
  if reverse then x := $FF else x := 0;
  if (Ord(ch) < 32) or (Ord(ch) > 126) then ch := ' ';
  for i := 0 to 7 do
  begin
    g := glyph[Ord(ch), i];
    p^ := g xor x;
    Inc(p, stride);
  end;
  p^ := x;
end;

{ Clears whole rows, and below part of one. }
procedure clearrows(r0, r1: Integer);
begin
  if r1 < r0 then Exit;
  bzero(Pointer(screenbase + LongWord(r0 * CELLH * stride)), (r1 - r0 + 1) * CELLH * stride);
end;

procedure clearcols(r, c0, c1: Integer);
var p: PByte; i, n: Integer;
begin
  if c1 < c0 then Exit;
  n := c1 - c0 + 1;
  p := PByte(Pointer(screenbase + LongWord(r * CELLH * stride + c0)));
  for i := 0 to CELLH - 1 do
  begin
    FillChar(p^, n, 0);
    Inc(p, stride);
  end;
end;

{ move lines [r0..nrows-1] up by n (delete), or down (insert) }
procedure scrollup(r0, n: Integer);
var b: LongWord;
begin
  if n <= 0 then Exit;
  { The first dot line of row r0. }
  b := screenbase + LongWord(r0 * CELLH * stride);
  if r0 + n < nrows then
    bcopy(Pointer(b + LongWord(n * CELLH * stride)), Pointer(b),
      (nrows - r0 - n) * CELLH * stride);
  if nrows - n > r0 then clearrows(nrows - n, nrows - 1) else clearrows(r0, nrows - 1);
end;

procedure scrolldown(r0, n: Integer);
var b: LongWord;
begin
  if n <= 0 then Exit;
  b := screenbase + LongWord(r0 * CELLH * stride);
  if r0 + n < nrows then
    bcopy(Pointer(b), Pointer(b + LongWord(n * CELLH * stride)),
      (nrows - r0 - n) * CELLH * stride);
  if r0 + n - 1 < nrows then clearrows(r0, r0 + n - 1) else clearrows(r0, nrows - 1);
end;

{ Down a line, scrolling at the bottom. }
procedure newline;
begin
  Inc(row);
  if row >= nrows then
  begin
    scrollup(0, 1);
    row := nrows - 1;
  end;
end;

{ The i-th number of an escape sequence, or its default. 0 counts as not
  given, as on a VT100. }
function arg(i, def: Integer): Integer;
begin
  if (i < nargs) and (escargs[i] > 0) then Result := escargs[i] else Result := def;
end;

{ The end of an ESC [ sequence: c says what to do. }
procedure doesc(c: Char);
var i: Integer;
begin
  case c of
    { The cursor moves, but not off the screen. }
    'A': begin row := row - arg(0, 1); if row < 0 then row := 0; end;
    'B': begin row := row + arg(0, 1); if row >= nrows then row := nrows - 1; end;
    'C': begin col := col + arg(0, 1); if col >= ncols then col := ncols - 1; end;
    'D': begin col := col - arg(0, 1); if col < 0 then col := 0; end;
    { Rows and columns are counted from 1. }
    'H', 'f':
      begin
        row := arg(0, 1) - 1; col := arg(1, 1) - 1;
        if row >= nrows then row := nrows - 1;
        if col >= ncols then col := ncols - 1;
      end;
    { Clear below, above, or everything. }
    'J':
      case arg(0, 0) of
        0: begin clearcols(row, col, ncols - 1); clearrows(row + 1, nrows - 1); end;
        1: begin clearrows(0, row - 1); clearcols(row, 0, col); end;
        2: clearrows(0, nrows - 1);
      end;
    { The same within the line. }
    'K':
      case arg(0, 0) of
        0: clearcols(row, col, ncols - 1);
        1: clearcols(row, 0, col);
        2: clearcols(row, 0, ncols - 1);
      end;
    'L': scrolldown(row, arg(0, 1));
    'M': scrollup(row, arg(0, 1));
    'm':
      { Of the character styles only reverse video exists here. }
      begin
        if nargs = 0 then reverse := False;
        for i := 0 to nargs - 1 do
          if escargs[i] = 7 then reverse := True
          else if escargs[i] = 0 then reverse := False;
      end;
    'h', 'l': ;   { modes: ignored }
  end;
end;

{ One character, and the place in an escape sequence: esc is 1 after ESC, 2
  after ESC [. }
procedure putc1(c: Char);
begin
  if esc = 1 then
  begin
    if c = '[' then
    begin
      esc := 2; nargs := 0; escargs[0] := 0;
    end
    else esc := 0;
    Exit;
  end;
  { Collect the numbers, separated by semicolons. }
  if esc = 2 then
  begin
    if (c >= '0') and (c <= '9') then
    begin
      if nargs = 0 then nargs := 1;
      escargs[nargs - 1] := escargs[nargs - 1] * 10 + (Ord(c) - Ord('0'));
    end
    else if c = ';' then
    begin
      if nargs = 0 then nargs := 1;
      if nargs < 4 then
      begin
        Inc(nargs); escargs[nargs - 1] := 0;
      end;
    end
    else if c = '?' then
    else
    begin
      esc := 0;
      doesc(c);
    end;
    Exit;
  end;
  { An ordinary character or a control character. }
  case c of
    #27: esc := 1;
    #13: col := 0;
    #10: newline;
    #8: if col > 0 then Dec(col);
    #9: begin
          col := (col + 8) and not 7;
          if col >= ncols then col := ncols - 1;
        end;
    #7: ;
  else
    if Ord(c) >= 32 then
    begin
      { Wrap only when there is something to put on the next line. }
      if col >= ncols then
      begin
        col := 0; newline;
      end;
      drawchar(row, col, c);
      Inc(col);
    end;
  end;
end;

{ The cursor is taken away while the screen changes. }
procedure cnputc(c: Char);
var s: Word;
begin
  s := splhigh;
  cncursor(False);
  putc1(c);
  cncursor(True);
  splx(s);
end;

procedure cnwrite(p: PChar; n: LongInt);
var s: Word;
begin
  s := splhigh;
  cncursor(False);
  while n > 0 do
  begin
    putc1(p^);
    Inc(p); Dec(n);
  end;
  cncursor(True);
  splx(s);
end;

{ For the kernel's own messages: a new line also returns to the first column. }
procedure kputc(c: Char);
begin
  if c = #10 then cnputc(#13);
  cnputc(c);
end;

procedure kputs(const s: ShortString);
var i: Integer;
begin
  for i := 1 to Length(s) do kputc(s[i]);
end;

{ The kernel has no Str or WriteLn, so numbers are put together here. }
procedure kputdec(v: LongInt);
var buf: string[12]; neg: Boolean; u: LongWord;
begin
  buf := '';
  neg := v < 0;
  if neg then u := LongWord(-v) else u := LongWord(v);
  repeat
    buf := Chr(Ord('0') + u mod 10) + buf;
    u := u div 10;
  until u = 0;
  if neg then buf := '-' + buf;
  kputs(buf);
end;

procedure kputhex(v: LongWord; digits: Integer);
const hexd: array[0..15] of Char = '0123456789ABCDEF';
var i: Integer;
begin
  for i := digits - 1 downto 0 do
    kputc(hexd[(v shr (i * 4)) and 15]);
end;

{ The kernel cannot go on. }
procedure panic(const s: ShortString);
begin
  splhigh;
  kputs(#10'panic: ');
  kputs(s);
  kputs(#10);
  halt;
end;

end.
