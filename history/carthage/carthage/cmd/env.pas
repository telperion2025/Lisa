{ env.pas - print the environment, or run a command with more in it:
  env [name=value ...] [command args]
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program env;
{$mode objfpc}{$H-}
uses cunix;
var i, j, e: LongInt; a, path, dir, p: ShortString;
    { The command's arguments as C strings. }
    av: array[0..63] of PChar; bufs: array[0..63] of array[0..127] of Char;
begin
  i := 1;
  { Everything of the form name=value comes before the command. }
  while (i <= ParamCount) and (Pos('=', ParamStr(i)) > 1) do
  begin
    a := ParamStr(i);
    e := Pos('=', a);
    setenv(Copy(a, 1, e - 1), Copy(a, e + 1, 255));
    Inc(i);
  end;
  { No command: print what there is. }
  if i > ParamCount then
  begin
    for j := 0 to envcount - 1 do outln(envitem(j));
    Halt(0);
  end;
  for j := i to ParamCount do
    if j - i < 63 then av[j - i] := cstr(ParamStr(j), bufs[j - i]);
  { The list ends with nil. }
  av[ParamCount - i + 1] := nil;
  a := ParamStr(i);
  { A name without a slash is looked for in the directories of PATH, one after
    the other. The colon at the end makes the last one like the others. }
  if Pos('/', a) = 0 then
  begin
    p := getenv('PATH') + ':';
    while p <> '' do
    begin
      e := Pos(':', p);
      dir := Copy(p, 1, e - 1);
      Delete(p, 1, e);
      path := dir + '/' + a;
      { execve comes back only if it failed; then the next directory is tried. }
      if access(path, X_OK) = 0 then execve(path, @av[0], environ);
    end;
  end
  else execve(a, @av[0], environ);
  { 127 is what shells say for a command not found. }
  progerr(a + ': ' + strerror(errno));
  Halt(127);
end.
