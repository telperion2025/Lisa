{ cat.pas - copy files (or the standard input, for none or -) to the
  standard output.
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program cat;
{$mode objfpc}{$H-}
uses cunix;
{ The bytes go straight through, without lines, so any file comes out as it
  was. }
var buf: array[0..4095] of Char; status: LongInt;

{ Copies one file to the standard output. When the output fails there is no
  use going on. }
procedure copyfd(fd: LongInt; const name: ShortString);
var n: LongInt;
begin
  repeat
    n := fdread(fd, buf, SizeOf(buf));
    if n > 0 then
      if fdwrite(1, buf, n) <> n then begin progerr('write error'); _exit(1); end;
  until n <= 0;
  if n < 0 then begin progerr(name + ': ' + strerror(errno)); status := 1; end;
end;

var i, fd: LongInt;
begin
  status := 0;
  if ParamCount = 0 then copyfd(0, 'stdin');
  for i := 1 to ParamCount do
    if ParamStr(i) = '-' then copyfd(0, 'stdin')
    else
    begin
      fd := fdopen(ParamStr(i), O_RDONLY);
      if fd < 0 then begin progerr(ParamStr(i) + ': ' + strerror(errno)); status := 1; Continue; end;
      copyfd(fd, ParamStr(i));
      fdclose(fd);
    end;
  Halt(status);
end.
