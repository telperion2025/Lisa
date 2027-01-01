{ head.pas - the first lines of files: head [-n count] [file ...]
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program head;
{$mode objfpc}{$H-}
uses cunix;
var ok: Boolean; n, first, i, fd: LongInt; a: ShortString;

{ Copies characters rather than lines, so that lines of any length come
  through whole. }
procedure dohead(fd: LongInt);
var r: TLineReader; c: Char; lines: LongInt;
begin
  lrinit(r, fd);
  lines := 0;
  while (lines < n) and lrgetc(r, c) do
  begin
    outc(c);
    if c = #10 then Inc(lines);
  end;
end;

begin
  n := 10;
  first := 1;
  a := ParamStr(1);
  ok := True;
  { Either -n 5 or the old -5. }
  if a = '-n' then begin ok := atoi(ParamStr(2), n); first := 3; end
  else if (a <> '') and (a[1] = '-') then begin ok := atoi(Copy(a, 2, 255), n); first := 2; end;
  { a count that is not a number (head -c 10, head -n -5) used to be
    taken as 10 or as nothing, and the next word as a file }
  if (not ok) or (n < 0) then
  begin
    progerr('illegal line count -- ' + ParamStr(first - 1));
    Halt(1);
  end;
  if first > ParamCount then dohead(0);
  for i := first to ParamCount do
  begin
    fd := fdopen(ParamStr(i), O_RDONLY);
    if fd < 0 then begin progerr(ParamStr(i) + ': ' + strerror(errno)); Continue; end;
    { A heading when there are several files. }
    if ParamCount - first > 0 then
    begin
      if i > first then outc(#10);
      outln('==> ' + ParamStr(i) + ' <==');
    end;
    dohead(fd);
    fdclose(fd);
  end;
end.
