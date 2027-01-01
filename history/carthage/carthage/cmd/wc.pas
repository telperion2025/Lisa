{ wc.pas - count lines, words and characters (-l -w -c pick).
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program wc;
{$mode objfpc}{$H-}
uses cunix;
{ the totals }
var optl, optw, optc: Boolean; tl, tw, tc: LongInt; buf: array[0..4095] of Char;
    status: LongInt;

{ One line of numbers, only the columns asked for. }
procedure show(l, w, c: LongInt; const name: ShortString);
var s: ShortString;
begin
  s := '';
  if optl then s := s + padl(itoa(l), 8);
  if optw then s := s + padl(itoa(w), 8);
  if optc then s := s + padl(itoa(c), 8);
  if name <> '' then s := s + ' ' + name;
  outln(s);
end;

{ Counts one file. Words are what stands between blanks, tabs, line ends and
  form feeds, also across two blocks. }
procedure count(fd: LongInt; const name: ShortString);
var n, i, l, w, c: LongInt; inword: Boolean;
begin
  l := 0; w := 0; c := 0; inword := False;
  repeat
    n := fdread(fd, buf, SizeOf(buf));
    for i := 0 to n - 1 do
    begin
      Inc(c);
      if buf[i] = #10 then Inc(l);
      if buf[i] in [' ', #9, #10, #13, #12] then inword := False
      else if not inword then begin inword := True; Inc(w); end;
    end;
  until n <= 0;
  show(l, w, c, name);
  Inc(tl, l); Inc(tw, w); Inc(tc, c);
end;

var i, first, fd, j: LongInt; a: ShortString;
begin
  first := 1;
  while (first <= ParamCount) and (Copy(ParamStr(first), 1, 1) = '-') and (Length(ParamStr(first)) > 1) do
  begin
    a := ParamStr(first);
    for j := 2 to Length(a) do
      case a[j] of
        'l': optl := True; 'w': optw := True; 'c': optc := True;
      end;
    Inc(first);
  end;
  { No option means all three. }
  if not (optl or optw or optc) then begin optl := True; optw := True; optc := True; end;
  status := 0;
  if first > ParamCount then count(0, '');
  for i := first to ParamCount do
  begin
    fd := fdopen(ParamStr(i), O_RDONLY);
    if fd < 0 then begin progerr(ParamStr(i) + ': ' + strerror(errno)); status := 1; Continue; end;
    count(fd, ParamStr(i));
    fdclose(fd);
  end;
  if ParamCount - first + 1 > 1 then show(tl, tw, tc, 'total');
  Halt(status);
end.
