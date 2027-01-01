{ ls.pas - list directories.
    -l long form  -a include . files  -d directories themselves
    -F mark directories / programs * links @  -i inode numbers
    -R recurse  -1 one per line  -s sizes in blocks
  On a terminal names go in columns, sorted.
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program ls;
{$mode objfpc}{$H-}
uses cunix, cpwd;

{ One name to list. st is filled only when an option needs it, which saves a
  system call for each name of a plain ls. }
type
  TEnt = record
    name: ShortString;   { a name has up to 255 characters (MAXNAMLEN): string[63] cut longer ones short, and -l then could not stat them }
    st: TStat;
    ok: Boolean;
  end;
  PEntArray = ^TEntArray;
  { Sized by GetMem. Range checks are off, so the bound of 0 does not matter. }
  TEntArray = array[0..0] of TEnt;

var
  optl, opta, optd, optF, opti, optR, opt1, opts: Boolean;
  status: LongInt;                      { exit code: 1 after any error }
  now: LongInt;                         { the time, for dates in the future }
  cols: LongInt;
  first: Boolean;                       { nothing printed yet }

{ The mark that -F puts after a name. }
function suffix(const e: TEnt): ShortString;
begin
  Result := '';
  if not optF then Exit;
  case e.st.st_mode and S_IFMT of
    S_IFDIR: Result := '/';
    S_IFLNK: Result := '@';
    { octal 111: anybody may execute it }
    S_IFREG: if (e.st.st_mode and $49) <> 0 then Result := '*';
  end;
end;

{ One line of ls -l. path is what to call the file; e.name is what is shown. }
procedure longline(const path: ShortString; const e: TEnt);
var t: LongInt; s, target: ShortString;
begin
  s := '';
  if opti then s := padl(itoa(e.st.st_ino), 5) + ' ';
  { st_blocks counts sectors of 512 bytes, and ls shows kilobytes. }
  if opts then s := s + padl(itoa((e.st.st_blocks + 1) div 2), 4) + ' ';
  s := s + modestr(e.st.st_mode) + padl(itoa(e.st.st_nlink), 3) + ' ' +
    padr(username(e.st.st_uid), 8) + ' ' + padr(getgrname(e.st.st_gid), 8);
  { A device has no size: its two numbers stand there instead. }
  if ((e.st.st_mode and S_IFMT) = S_IFCHR) or ((e.st.st_mode and S_IFMT) = S_IFBLK) then
    s := s + padl(itoa(e.st.st_rdev shr 8) + ', ' + itoa(e.st.st_rdev and $FF), 8)
  else
    s := s + padl(itoa(e.st.st_size), 8);
  t := e.st.st_mtime;
  { Older than half a year or in the future: the year is more use than the
    time of day. }
  s := s + ' ' + datestr(t, (now - t > 182 * 86400) or (t > now + 3600)) + ' ' + e.name;
  out(s);
  if (e.st.st_mode and S_IFMT) = S_IFLNK then
  begin
    if readlink(path, target) >= 0 then out(' -> ' + target);
  end
  else out(suffix(e));
  outc(#10);
end;

{ Prints n entries that are sorted already. dir goes in front of the names to
  find them, and is empty when they are paths as they stand. }
procedure listents(const dir: ShortString; ents: PEntArray; n: LongInt);
var i, w, ncol, nrow, r, c, k: LongInt; s, p: ShortString;
begin
  if n = 0 then Exit;
  if optl then
  begin
    for i := 0 to n - 1 do
    begin
      if dir = '' then p := ents^[i].name else p := dir + '/' + ents^[i].name;
      longline(p, ents^[i]);
    end;
    Exit;
  end;
  { Columns: as wide as the widest entry plus two blanks. }
  w := 0;
  for i := 0 to n - 1 do
  begin
    k := Length(ents^[i].name) + Length(suffix(ents^[i]));
    if opti then Inc(k, 6);
    if opts then Inc(k, 5);
    if k > w then w := k;
  end;
  Inc(w, 2);
  if opt1 then ncol := 1 else ncol := cols div w;
  if ncol < 1 then ncol := 1;
  nrow := (n + ncol - 1) div ncol;
  { The order goes down the first column and then down the next, so entry i of
    row r is r plus so many full columns. }
  for r := 0 to nrow - 1 do
  begin
    for c := 0 to ncol - 1 do
    begin
      i := c * nrow + r;
      if i >= n then Break;
      s := '';
      if opti then s := padl(itoa(ents^[i].st.st_ino), 5) + ' ';
      if opts then s := s + padl(itoa((ents^[i].st.st_blocks + 1) div 2), 4) + ' ';
      s := s + ents^[i].name + suffix(ents^[i]);
      { Blanks only between columns, not at the end of a line. }
      if (c < ncol - 1) and (i + nrow < n) then s := padr(s, w);
      out(s);
    end;
    outc(#10);
  end;
end;

{ Insertion sort. Entries are large to move about, but a directory is short,
  and mostly in order already. }
procedure sortents(ents: PEntArray; n: LongInt);
var i, j: LongInt; t: TEnt;
begin
  for i := 1 to n - 1 do
  begin
    t := ents^[i];
    j := i - 1;
    while (j >= 0) and (ents^[j].name > t.name) do
    begin
      ents^[j + 1] := ents^[j];
      Dec(j);
    end;
    ents^[j + 1] := t;
  end;
end;

{ Lists one directory, and with -R the ones in it. }
procedure listdir(const dir: ShortString; showname: Boolean);
var d: TDir; name, p: ShortString; ino, typ, n, cap, i, total: LongInt;
    ents: PEntArray;
begin
  if not opendir(dir, d) then
  begin
    progerr(dir + ': ' + strerror(errno));
    status := 1;
    Exit;
  end;
  cap := 32;
  { The table doubles whenever it is full. }
  ents := GetMem(cap * SizeOf(TEnt));
  n := 0;
  while readdir(d, name, ino, typ) do
  begin
    { Hidden names start with a dot; "." and ".." are among them. }
    if (name[1] = '.') and not opta then Continue;
    if n = cap then
    begin
      cap := cap * 2;
      ents := ReAllocMem(ents, cap * SizeOf(TEnt));
    end;
    ents^[n].name := name;
    ents^[n].ok := True;
    if optl or optF or opti or optR or opts then
    begin
      p := dir + '/' + name;
      ents^[n].ok := lstat(p, ents^[n].st) >= 0;
      { The file can be gone by now. Show zeros instead of rubbish. }
      if not ents^[n].ok then FillChar(ents^[n].st, SizeOf(TStat), 0);
    end;
    Inc(n);
  end;
  closedir(d);
  sortents(ents, n);
  if showname then
  begin
    if not first then outc(#10);
    outln(dir + ':');
  end;
  first := False;
  if optl or opts then
  begin
    total := 0;
    for i := 0 to n - 1 do Inc(total, (ents^[i].st.st_blocks + 1) div 2);
    outln('total ' + itoa(total));
  end;
  listents(dir, ents, n);
  { st was filled above because optR is on. A symbolic link is not a directory
    to lstat, so a loop of links cannot catch us. }
  if optR then
    for i := 0 to n - 1 do
      if ((ents^[i].st.st_mode and S_IFMT) = S_IFDIR) and (ents^[i].name <> '.') and (ents^[i].name <> '..') then
        listdir(dir + '/' + ents^[i].name, True);
  FreeMem(ents);
end;

var
  i, j, nargs, nfiles, ndirs: LongInt;
  a: ShortString;
  files: PEntArray;
  dirs: array of ShortString;
  rows: LongInt;
begin
  status := 0;
  first := True;
  now := unixtime;
  { The options come first, and may be written together as in -la. }
  i := 1;
  while (i <= ParamCount) and (Copy(ParamStr(i), 1, 1) = '-') and (Length(ParamStr(i)) > 1) do
  begin
    a := ParamStr(i);
    for j := 2 to Length(a) do
      case a[j] of
        'l': optl := True;
        'a': opta := True;
        'd': optd := True;
        'F': optF := True;
        'i': opti := True;
        'R': optR := True;
        '1': opt1 := True;
        's': opts := True;
      else
        begin
          errputs('usage: ls [-1adFilRs] [file ...]' + #10);
          Halt(1);
        end;
      end;
    Inc(i);
  end;
  { Into a pipe or a file: one name per line, for other programs to read. }
  if not isatty(1) then opt1 := True;
  winsize(1, rows, cols);
  if cols < 20 then cols := 80;
  nargs := ParamCount - i + 1;
  { No names given: the current directory. }
  if nargs = 0 then
  begin
    if optd then
    begin
      files := GetMem(SizeOf(TEnt));
      files^[0].name := '.';
      lstat('.', files^[0].st);
      listents('', files, 1);
    end
    else listdir('.', optR);
    Halt(status);
  end;
  { Files named on the command line are listed first, all together, and then
    the directories one by one. }
  files := GetMem(nargs * SizeOf(TEnt));
  nfiles := 0;
  ndirs := 0;
  SetLength(dirs, nargs);
  for j := i to ParamCount do
  begin
    a := ParamStr(j);
    if lstat(a, files^[nfiles].st) < 0 then
    begin
      progerr(a + ': ' + strerror(errno));
      status := 1;
      Continue;
    end;
    if ((files^[nfiles].st.st_mode and S_IFMT) = S_IFDIR) and not optd then
    begin
      dirs[ndirs] := a;
      Inc(ndirs);
    end
    else
    begin
      files^[nfiles].name := a;
      Inc(nfiles);
    end;
  end;
  sortents(files, nfiles);
  listents('', files, nfiles);
  if nfiles > 0 then first := False;
  { A heading for each when there is more than one. }
  for j := 0 to ndirs - 1 do listdir(dirs[j], (nargs > 1) or optR);
  Halt(status);
end.
