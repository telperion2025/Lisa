{ tee.pas - copy the standard input to the output and to files (-a appends).
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program tee;
{$mode objfpc}{$H-}
uses cunix;
var fds: array[0..15] of LongInt; nf, i, first, n, flags: LongInt;  { up to 16 files }
    buf: array[0..1023] of Char;
begin
  first := 1;
  flags := O_WRONLY or O_CREAT or O_TRUNC;
  if ParamStr(1) = '-a' then begin first := 2; flags := O_WRONLY or O_CREAT or O_APPEND; end;
  nf := 0;
  for i := first to ParamCount do
    if nf < 16 then
    begin
      fds[nf] := fdopen(ParamStr(i), flags, 438);
      { A file that cannot be opened is reported and left out. }
      if fds[nf] < 0 then progerr(ParamStr(i) + ': ' + strerror(errno)) else Inc(nf);
    end;
  repeat
    n := fdread(0, buf, SizeOf(buf));
    if n > 0 then
    begin
      fdwrite(1, buf, n);
      for i := 0 to nf - 1 do fdwrite(fds[i], buf, n);
    end;
  until n <= 0;
end.
