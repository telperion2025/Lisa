{ lpr.pas - print files (or the standard input) on the printer on serial
  port A (/dev/lp), an ImageWriter or anything else that prints plain
  text.

  lpr [-t] [-n] [file ...]

  Each line ends in CR LF (the ImageWriter starts a new line on CR and
  feeds on LF [C, ImageWriter manual: its switch SW1-3 open, no auto LF]),
  tabs become spaces to the next multiple of 8, and each file starts on
  a new page (form feed) after the first. -t prints a title line (the
  file name and page) at the top of each page of 66 lines; -n numbers
  the lines. A printer that stays busy (none, or off line) ends the job
  with an error rather than hanging.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program lpr;
{$mode objfpc}{$H-}
uses cunix;

const
  PAGELINES = 66;              { lines on a page, 11 inches at 6 to the inch }
  BODYLINES = 60;                       { those with text under a title }

var
  lp, status: LongInt;
  obuf: array[0..1023] of Char;
  olen: LongInt;
  title: ShortString;
  usetitle, numbered, firstfile: Boolean;
  { The line's number for -n, the line on the page (-1 before the first), the
    page, and the column for tabs. }
  lineno, pageline, page, col: LongInt;
  failed: Boolean;

{ Sends what is collected. After an error nothing more is sent. }
procedure flushlp;
begin
  if (olen > 0) and not failed then
    if fdwrite(lp, obuf, olen) <> olen then
    begin
      { The kernel gives up after a while when the printer is not ready. }
      progerr('/dev/lp: ' + strerror(errno) + ' (is a printer attached?)');
      failed := True;
    end;
  olen := 0;
end;

{ One character for the printer. }
procedure put(c: Char);
begin
  if olen = SizeOf(obuf) then flushlp;
  obuf[olen] := c; Inc(olen);
end;

procedure puts(const s: ShortString);
var i: Integer;
begin
  for i := 1 to Length(s) do put(s[i]);
end;

{ Counts a page and, with -t, prints the title and an empty line. }
procedure newpage;
begin
  Inc(page);
  pageline := 0;
  if usetitle then
  begin
    puts(title + '   Page ' + itoa(page)); put(#13); put(#10);
    put(#13); put(#10);
    pageline := 2;
  end;
end;

{ Ends a line. With -t the page is ended after 62 lines, title included. }
procedure endline;
begin
  put(#13); put(#10);
  col := 0;
  Inc(pageline);
  if usetitle and (pageline >= BODYLINES + 2) then
  begin
    put(#12);
    newpage;
  end;
end;

{ The start of a line, put off until there is something to print on it. }
procedure startline;
begin
  { The first line of a file opens its first page. }
  if pageline < 0 then newpage;
  if numbered then
  begin
    Inc(lineno);
    puts(padl(itoa(lineno), 6) + '  ');
  end;
end;

{ Prints everything that can be read from fd. name is for the title and for
  error messages. }
procedure printfd(fd: LongInt; const name: ShortString);
var buf: array[0..2047] of Char; n, i: LongInt; atstart: Boolean; c: Char;
begin
  if not firstfile then put(#12);
  firstfile := False;
  title := name;
  page := 0; pageline := -1; lineno := 0; col := 0;
  atstart := True;
  repeat
    n := fdread(fd, buf, SizeOf(buf));
    for i := 0 to n - 1 do
    begin
      if failed then Exit;
      c := buf[i];
      if atstart then begin startline; atstart := False; end;
      case c of
        #10: begin endline; atstart := True; end;
        { At least one blank, up to the next multiple of eight. }
        #9: repeat put(' '); Inc(col); until col mod 8 = 0;
        { A form feed in the text starts a page here as well. }
        #12: begin put(#12); if usetitle then newpage; end;
      else
        put(c); Inc(col);
      end;
    end;
  until n <= 0;
  if n < 0 then begin progerr(name + ': ' + strerror(errno)); status := 1; end;
  { The last line may lack its line feed. }
  if not atstart then endline;
  flushlp;
end;

var i, fd: LongInt; nfiles: Integer; a: ShortString;
begin
  status := 0; olen := 0; failed := False; firstfile := True;
  usetitle := False; numbered := False;
  i := 1;
  while i <= ParamCount do
  begin
    { The options. }
    a := ParamStr(i);
    if (Length(a) < 2) or (a[1] <> '-') then Break;
    if a = '-t' then usetitle := True
    else if a = '-n' then numbered := True
    else
    begin
      errputs('usage: lpr [-t] [-n] [file ...]'#10);
      Halt(2);
    end;
    Inc(i);
  end;
  lp := fdopen('/dev/lp', O_WRONLY);
  if lp < 0 then begin progerr('/dev/lp: ' + strerror(errno)); Halt(1); end;
  nfiles := 0;
  while i <= ParamCount do
  begin
    a := ParamStr(i);
    Inc(nfiles);
    fd := fdopen(a, O_RDONLY);
    if fd < 0 then begin progerr(a + ': ' + strerror(errno)); status := 1; end
    else
    begin
      printfd(fd, a);
      fdclose(fd);
    end;
    if failed then Break;
    Inc(i);
  end;
  if nfiles = 0 then printfd(0, 'standard input');
  { finish the last page so it comes out of the printer }
  if not failed then begin put(#12); flushlp; end;
  fdclose(lp);
  if failed then status := 1;
  Halt(status);
end.
