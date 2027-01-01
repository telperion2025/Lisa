{ tail.pas - the last lines of a file: tail [-n count] [file]
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program tail;
{$mode objfpc}{$H-}
uses cunix;
const MAXL = 200;                     { the most lines that can be asked for }
var ok: Boolean; n, first, fd, k, total: LongInt; a, line: ShortString;
    { The last MAXL lines, used round and round: line number n is at n mod
      MAXL. Keeping lines works for a pipe as well, which cannot be read
      backwards. }
    ring: array[0..MAXL - 1] of ShortString;
    r: TLineReader;
begin
  n := 10;
  first := 1;
  a := ParamStr(1);
  ok := True;
  if a = '-n' then begin ok := atoi(ParamStr(2), n); first := 3; end
  else if (a <> '') and (a[1] = '-') then begin ok := atoi(Copy(a, 2, 255), n); first := 2; end;
  { a count that is not a number (head -c 10, head -n -5) used to be
    taken as 10 or as nothing, and the next word as a file }
  if not ok then
  begin
    progerr('illegal line count -- ' + ParamStr(first - 1));
    Halt(1);
  end;
  if n > MAXL then n := MAXL;
  if first <= ParamCount then
  begin
    fd := fdopen(ParamStr(first), O_RDONLY);
    if fd < 0 then begin progerr(ParamStr(first) + ': ' + strerror(errno)); Halt(1); end;
  end
  else fd := 0;
  lrinit(r, fd);
  total := 0;
  while lrread(r, line) do
  begin
    ring[total mod MAXL] := line;
    Inc(total);
  end;
  { The first line to print, counted from 0. }
  if total < n then k := 0 else k := total - n;
  while k < total do
  begin
    outln(ring[k mod MAXL]);
    Inc(k);
  end;
end.
