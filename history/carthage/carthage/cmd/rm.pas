{ rm.pas - remove files; -r removes directories and what is in them,
  -f says nothing about files that are not there.
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program rm;
{$mode objfpc}{$H-}
uses cunix;
var recurse, force: Boolean; status, i: LongInt; a: ShortString;

{ Removes one name, and with -r everything under it. lstat, so that of a
  symbolic link the link goes and not what it points to. }
procedure remove(const path: ShortString);
var st: TStat; d: TDir; name: ShortString; ino, typ, n, k: LongInt;
    names: array of ShortString;
begin
  if lstat(path, st) < 0 then
  begin
    if not force then begin progerr(path + ': ' + strerror(errno)); status := 1; end;
    Exit;
  end;
  if (st.st_mode and S_IFMT) = S_IFDIR then
  begin
    if not recurse then begin progerr(path + ': is a directory'); status := 1; Exit; end;
    n := 0;
    { Read all the names first: removing entries while going through the
      directory could make readdir miss some. }
    if opendir(path, d) then
    begin
      while readdir(d, name, ino, typ) do
        if (name <> '.') and (name <> '..') then
        begin
          SetLength(names, n + 1);
          names[n] := name;
          Inc(n);
        end;
      closedir(d);
    end;
    for k := 0 to n - 1 do remove(path + '/' + names[k]);
    SetLength(names, 0);
    if rmdir(path) < 0 then begin progerr(path + ': ' + strerror(errno)); status := 1; end;
    Exit;
  end;
  if unlink(path) < 0 then begin progerr(path + ': ' + strerror(errno)); status := 1; end;
end;

begin
  recurse := False; force := False; status := 0;
  i := 1;
  while (i <= ParamCount) and (Copy(ParamStr(i), 1, 1) = '-') and (ParamStr(i) <> '-') do
  begin
    a := ParamStr(i);
    if Pos('r', a) > 0 then recurse := True;
    if Pos('R', a) > 0 then recurse := True;
    if Pos('f', a) > 0 then force := True;
    Inc(i);
  end;
  { With -f it is fine to have nothing to remove. }
  if (i > ParamCount) and not force then begin errputs('usage: rm [-rf] file ...' + #10); Halt(1); end;
  while i <= ParamCount do
  begin
    remove(ParamStr(i));
    Inc(i);
  end;
  Halt(status);
end.
