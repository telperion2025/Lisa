{ more.pas - show text a screenful at a time. Space for the next
  screen, return for the next line, q to stop. Keys come from /dev/tty,
  so it works at the end of a pipe.
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program more;
{$mode objfpc}{$H-}
uses cunix;
{ shownn counts the rows printed since the last stop. }
var tty, rows, cols, shownn: LongInt; old, t: TTermios; quit: Boolean;

{ Shows the prompt in reverse video, waits for a key and wipes the prompt out
  again. When there is no key to be had, that means stop. }
function waitkey: Char;
var c: Char;
begin
  out(#27'[7m--More--'#27'[m');
  flushout;
  if fdread(tty, c, 1) <> 1 then c := 'q';
  out(#13#27'[K');
  Result := c;
end;

{ Shows one file, and stops whenever the screen is full. }
procedure page(fd: LongInt);
var r: TLineReader; line: ShortString; c: Char; col, i: LongInt;
begin
  lrinit(r, fd);
  while not quit and lrread(r, line) do
  begin
    { a long line takes more than one row }
    col := 0;
    for i := 1 to Length(line) do
      if line[i] = #9 then col := (col div 8 + 1) * 8 else Inc(col);
    outln(line);
    { One row, and one more for each full width. }
    Inc(shownn, 1 + col div cols);
    { The last row is for the prompt. }
    if shownn >= rows - 1 then
    begin
      c := waitkey;
      case c of
        'q', 'Q': quit := True;
        { Return: one row fewer than full, so one more line stops it again. }
        #13, #10: shownn := rows - 2;
      else shownn := 0;
      end;
    end;
  end;
end;

var i, fd: LongInt;
begin
  if not isatty(1) then
  begin
    { not to a terminal: just copy }
    rows := MaxInt;
    cols := 255;
  end
  else winsize(1, rows, cols);
  { The standard input may be the text itself, so ask the terminal. }
  tty := fdopen('/dev/tty', O_RDONLY);
  if tty >= 0 then
  begin
    tcgetattr(tty, old);
    { A key counts at once, without return, and does not show. }
    t := old;
    t.c_lflag := t.c_lflag and not (ICANON or ECHO);
    t.c_cc[VMIN] := 1;
    t.c_cc[VTIME] := 0;
    tcsetattr(tty, TCSADRAIN, t);
  end;
  shownn := 0;
  quit := False;
  if ParamCount = 0 then page(0);
  for i := 1 to ParamCount do
  begin
    if quit then Break;
    fd := fdopen(ParamStr(i), O_RDONLY);
    if fd < 0 then begin progerr(ParamStr(i) + ': ' + strerror(errno)); Continue; end;
    { A heading when there are several files. }
    if ParamCount > 1 then begin outln(':::::::::::::: ' + ParamStr(i) + ' ::::::::::::::'); Inc(shownn); end;
    page(fd);
    fdclose(fd);
  end;
  flushout;
  { Leave the terminal as it was. }
  if tty >= 0 then tcsetattr(tty, TCSADRAIN, old);
end.
