{ cp.pas - copy files: cp [-r] from to, or cp [-r] from ... dir.
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program cp;
{$mode objfpc}{$H-}
uses cunix;
var recurse: Boolean; status: LongInt;
    buf: array[0..4095] of Char;   { goes through this, 4096 bytes at a time }

{ Copies one file, or with -r a whole directory. src and dst are complete
  names. An error is reported and noted in status; the rest goes on. }
procedure copyfile(const src, dst: ShortString);
var st, dt: TStat; fi, fo, n: LongInt; d: TDir; name: ShortString; ino, typ: LongInt;
begin
  if stat(src, st) < 0 then begin progerr(src + ': ' + strerror(errno)); status := 1; Exit; end;
  { Opening the copy empties it, so copying a file to itself would lose it.
    The same inode on the same device is the same file. }
  if (stat(dst, dt) >= 0) and (dt.st_ino = st.st_ino) and (dt.st_dev = st.st_dev) then
  begin
    progerr(src + ' and ' + dst + ' are the same file');
    status := 1;
    Exit;
  end;
  if (st.st_mode and S_IFMT) = S_IFDIR then
  begin
    if not recurse then begin progerr(src + ': is a directory'); status := 1; Exit; end;
    { Make the directory unless it is there, and then copy what is in it. }
    if (stat(dst, dt) < 0) and (mkdir(dst, st.st_mode and $FFF) < 0) then
    begin
      progerr(dst + ': ' + strerror(errno)); status := 1; Exit;
    end;
    if not opendir(src, d) then begin progerr(src + ': ' + strerror(errno)); status := 1; Exit; end;
    while readdir(d, name, ino, typ) do
      if (name <> '.') and (name <> '..') then copyfile(src + '/' + name, dst + '/' + name);
    closedir(d);
    Exit;
  end;
  fi := fdopen(src, O_RDONLY);
  if fi < 0 then begin progerr(src + ': ' + strerror(errno)); status := 1; Exit; end;
  { The copy gets the mode of the original, less the umask. }
  fo := fdopen(dst, O_WRONLY or O_CREAT or O_TRUNC, st.st_mode and $FFF);
  if fo < 0 then begin progerr(dst + ': ' + strerror(errno)); status := 1; fdclose(fi); Exit; end;
  repeat
    n := fdread(fi, buf, SizeOf(buf));
    if n > 0 then
      { Writing less than asked means that the disk is full. }
      if fdwrite(fo, buf, n) <> n then
      begin
        progerr(dst + ': ' + strerror(errno));
        status := 1;
        Break;
      end;
  until n <= 0;
  fdclose(fi);
  fdclose(fo);
end;

{ first is the argument after the options. }
var first, i: LongInt; dest: ShortString; st: TStat; isdir: Boolean;
begin
  status := 0;
  recurse := (ParamStr(1) = '-r') or (ParamStr(1) = '-R');
  if recurse then first := 2 else first := 1;
  if ParamCount - first + 1 < 2 then begin errputs('usage: cp [-r] from to' + #10); Halt(1); end;
  dest := ParamStr(ParamCount);
  isdir := (stat(dest, st) >= 0) and ((st.st_mode and S_IFMT) = S_IFDIR);
  { Several files need a directory to go to. }
  if (ParamCount - first + 1 > 2) and not isdir then
  begin
    progerr(dest + ': not a directory');
    Halt(1);
  end;
  for i := first to ParamCount - 1 do
    if isdir then copyfile(ParamStr(i), dest + '/' + basename(ParamStr(i)))
    else copyfile(ParamStr(i), dest);
  Halt(status);
end.
