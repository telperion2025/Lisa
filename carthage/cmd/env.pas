{ env.pas - print the environment, or run a command with more in it:
  env [name=value ...] [command args]
  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program env;
{$mode objfpc}{$H-}
uses cunix;
var i, j, e: LongInt; a, path, dir, p: ShortString;
    av: array[0..63] of PChar; bufs: array[0..63] of array[0..127] of Char;
begin
  i := 1;
  while (i <= ParamCount) and (Pos('=', ParamStr(i)) > 1) do
  begin
    a := ParamStr(i);
    e := Pos('=', a);
    setenv(Copy(a, 1, e - 1), Copy(a, e + 1, 255));
    Inc(i);
  end;
  if i > ParamCount then
  begin
    for j := 0 to envcount - 1 do outln(envitem(j));
    Halt(0);
  end;
  for j := i to ParamCount do
    if j - i < 63 then av[j - i] := cstr(ParamStr(j), bufs[j - i]);
  av[ParamCount - i + 1] := nil;
  a := ParamStr(i);
  if Pos('/', a) = 0 then
  begin
    p := getenv('PATH') + ':';
    while p <> '' do
    begin
      e := Pos(':', p);
      dir := Copy(p, 1, e - 1);
      Delete(p, 1, e);
      path := dir + '/' + a;
      if access(path, X_OK) = 0 then execve(path, @av[0], environ);
    end;
  end
  else execve(a, @av[0], environ);
  progerr(a + ': ' + strerror(errno));
  Halt(127);
end.
