{ mkroot.pas - builds a Carthage disk on the host: a ProFile or Widget
  image (532-byte blocks: a 20-byte tag, then 512 bytes of data) with the
  boot block and its disk label in block 0, the kernel after it, a file
  system made from a proto file, and the swap area at the end.

    mkroot [-s blocks] [-w swapblocks] boot.bin kernel.bin proto image

  The proto file has one line per file, parents first:

    d  path  mode uid gid                 a directory
    f  path  mode uid gid  hostfile       a file; an m68k ELF program
                                          is turned into Carthage's a.out
    l  path  target                       a symbolic link
    h  path  existing                     a hard link
    c  path  mode uid gid  major minor    a character device

  Blank lines and lines that start with # are skipped. Paths are
  absolute; modes are octal. The file system is the one fs.inc
  describes, the same structures the kernel's ffs.pas reads, written
  big-endian as the 68000 keeps them.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program mkroot;

{$mode objfpc}{$H+}{$R+}

uses SysUtils, Classes;

{ The kernel's own declarations of the file system, so that the disk made here
  is the one it expects. }
{$i fs.inc}

const
  AOUT_MAGIC = $43415254;               { 'CART' }
  KADDR = $30000;           { where the boot block puts the kernel in memory }
  KSTART = 1;                      { the kernel's first block; block 0 boots }
  TAG = 20;                        { bytes of tag before the data of a block }
  PBLK = 532;          { a ProFile block: tag and data }
  { File types, as in the inode's mode and as in a directory entry. }
  S_IFDIR = $4000; S_IFREG = $8000; S_IFLNK = $A000; S_IFCHR = $2000;
  DT_CHR = 2; DT_DIR = 4; DT_REG = 8; DT_LNK = 10;

type
  TBlock = array[0..BSIZE - 1] of Byte;
  { An inode while the disk is being put together. Nothing is written until
    all are known. }
  TIno = record
    mode: Word;
    nlink: Integer;
    uid, gid: LongWord;
    { size is in bytes; rdev is major * 256 + minor for a device. }
    size: LongInt;
    rdev: LongInt;
    data: TBytes;        { file contents, or a directory's entries }
    used: Boolean;
  end;

var
  disk: TBytes;          { the image }
  nsect: LongInt;        { 512-byte sectors on the disk }
  { Where the file system and the swap area start and how long they are, in
    sectors. }
  fsstart, fssize, swstart, swsize: LongInt;
  { The file system's shape, in blocks of 1024 bytes: its size, the number of
    cylinder groups, the blocks and inodes in each, and where in a group the
    inodes and the data begin. }
  nblocks, ncg, bpg, ipg, iblkno, dblkno: LongInt;
  inodes: array of TIno;
  ninodes: LongInt;                     { the next inode to give out }
  blkused: array of Boolean;   { by file system block }
  nextblk: LongInt;
  fstime: LongInt;                      { now, for every time stamp }
  ndirs: LongInt;                       { directories made }

procedure die(const s: string);
begin
  WriteLn(StdErr, 'mkroot: ', s);
  Halt(1);
end;

{ ---- big-endian stores ---- }

{ The host is little-endian (or whatever it is); these write numbers byte by
  byte with the highest one first. }
procedure put32(var b: array of Byte; o: LongInt; v: LongWord);
begin
  b[o] := v shr 24; b[o + 1] := (v shr 16) and $FF;
  b[o + 2] := (v shr 8) and $FF; b[o + 3] := v and $FF;
end;

procedure put16(var b: array of Byte; o: LongInt; v: Word);
begin
  b[o] := v shr 8; b[o + 1] := v and $FF;
end;

function get32(const b: array of Byte; o: LongInt): LongWord;
begin
  Result := (LongWord(b[o]) shl 24) or (LongWord(b[o + 1]) shl 16) or
    (LongWord(b[o + 2]) shl 8) or b[o + 3];
end;

function get16(const b: array of Byte; o: LongInt): Word;
begin
  Result := (b[o] shl 8) or b[o + 1];
end;

{ ---- the disk ---- }

{ Puts up to 512 bytes into sector n, behind its tag. }
procedure putsector(n: LongInt; const data; len: LongInt);
begin
  if (n < 0) or (n >= nsect) then die('sector out of range');
  if len > 512 then len := 512;
  Move(data, disk[n * PBLK + TAG], len);
end;

{ One file system block is two sectors. }
procedure putfsblock(b: LongInt; const data: TBlock);
begin
  putsector(fsstart + b * SECPERBLK, data[0], 512);
  putsector(fsstart + b * SECPERBLK + 1, data[512], 512);
end;

function readfile(const name: string): TBytes;
var fs: TFileStream;
begin
  try
    fs := TFileStream.Create(name, fmOpenRead or fmShareDenyNone);
  except
    die('cannot read ' + name);
  end;
  try
    SetLength(Result, fs.Size);
    if fs.Size > 0 then fs.ReadBuffer(Result[0], fs.Size);
  finally
    fs.Free;
  end;
end;

{ ---- ELF to a.out ---- }

{ Turns a linked program into the kernel's own format: a header of 32 bytes,
  the text, the data. Anything that is not ELF is given back as it is, so this
  can be called for every file. }
function aout(const elf: TBytes; const name: string): TBytes;
var phoff, phnum, phentsize, i, o: LongInt;
    text, data: TBytes;
    bss, entry: LongWord;
    ptype, poff, pvaddr, pfilesz, pmemsz: LongWord;
begin
  if (Length(elf) < 52) or (elf[0] <> $7F) or (elf[1] <> Ord('E')) then Exit(elf);
  { 32-bit (class 1), big-endian (2), machine 4 (68000). }
  if (elf[4] <> 1) or (elf[5] <> 2) or (get16(elf, 18) <> 4) then
    die(name + ': not a 32-bit big-endian m68k ELF file');
  { From the ELF header: the entry point, and where the program headers are. }
  entry := get32(elf, 24);
  phoff := get32(elf, 28);
  phentsize := get16(elf, 42);
  phnum := get16(elf, 44);
  SetLength(text, 0);
  SetLength(data, 0);
  bss := 0;
  { One program header is one piece to load. user.ld makes two: the text at 0
    and the data at $100000. }
  for i := 0 to phnum - 1 do
  begin
    o := phoff + i * phentsize;
    ptype := get32(elf, o);
    if ptype <> 1 then Continue;      { PT_LOAD }
    poff := get32(elf, o + 4);
    pvaddr := get32(elf, o + 8);
    pfilesz := get32(elf, o + 16);
    pmemsz := get32(elf, o + 20);
    if pvaddr = 0 then
    begin
      SetLength(text, pfilesz);
      if pfilesz > 0 then Move(elf[poff], text[0], pfilesz);
    end
    else if pvaddr = $100000 then
    begin
      SetLength(data, pfilesz);
      if pfilesz > 0 then Move(elf[poff], data[0], pfilesz);
      { Memory beyond what the file holds is the bss, which starts as zeros. }
      bss := pmemsz - pfilesz;
    end
    else
      die(name + ': a segment at an address Carthage does not load');
  end;
  { The header: magic, text size, data size, bss size, entry, stack size. }
  SetLength(Result, 32 + Length(text) + Length(data));
  FillChar(Result[0], 32, 0);
  put32(Result, 0, AOUT_MAGIC);
  put32(Result, 4, Length(text));
  put32(Result, 8, Length(data));
  put32(Result, 12, bss);
  put32(Result, 16, entry);
  put32(Result, 20, 0);               { stack: the default }
  if Length(text) > 0 then Move(text[0], Result[32], Length(text));
  if Length(data) > 0 then Move(data[0], Result[32 + Length(text)], Length(data));
end;

{ ---- inodes and directories ---- }

{ Gives out the next inode, empty and without names. }
function newino(mode: Word; uid, gid: LongWord): LongInt;
begin
  if ninodes >= ncg * ipg then die('out of inodes');
  Result := ninodes;
  Inc(ninodes);
  inodes[Result].mode := mode;
  inodes[Result].nlink := 0;
  inodes[Result].uid := uid;
  inodes[Result].gid := gid;
  inodes[Result].size := 0;
  inodes[Result].rdev := 0;
  inodes[Result].used := True;
  SetLength(inodes[Result].data, 0);
end;

{ The type that a directory entry carries, from the mode. }
function dtype(mode: Word): Byte;
begin
  case mode and $F000 of
    S_IFDIR: Result := DT_DIR;
    S_IFLNK: Result := DT_LNK;
    S_IFCHR: Result := DT_CHR;
  else Result := DT_REG;
  end;
end;

{ entries are packed in 512-byte chunks; the last in a chunk takes the
  rest of it. Lay them out when the directory is written. }
type
  TEnt = record name: string; ino: LongInt; end;
var
  dirents: array of array of TEnt;   { by inode }

{ Puts a name into a directory and counts one more link on its inode. }
procedure addent(dir: LongInt; const name: string; ino: LongInt);
var n: LongInt;
begin
  n := Length(dirents[dir]);
  SetLength(dirents[dir], n + 1);
  dirents[dir][n].name := name;
  dirents[dir][n].ino := ino;
  Inc(inodes[ino].nlink);
end;

{ The inode with this name in a directory, or 0. }
function lookup(dir: LongInt; const name: string): LongInt;
var e: TEnt;
begin
  for e in dirents[dir] do
    if e.name = name then Exit(e.ino);
  Result := 0;
end;

{ Makes a directory with its "." and "..". A parent of 0 means the root, which
  is its own parent. }
function mkdirino(parent: LongInt; mode: Word; uid, gid: LongWord): LongInt;
begin
  Result := newino(S_IFDIR or (mode and $FFF), uid, gid);
  { SetLength fills with zeros, so it is enough to grow the table once. }
  if Result >= Length(dirents) then SetLength(dirents, ncg * ipg);
  if parent = 0 then parent := Result;
  addent(Result, '.', Result);
  addent(Result, '..', parent);
  Inc(ndirs);
end;

{ Turns a directory's list of names into the bytes on disk. An entry is the
  inode (4 bytes), its length (2), the type, the length of the name, and the
  name with a zero, rounded up to 4. }
procedure layoutdir(dir: LongInt);
var buf: TBytes; i, o, chunk, reclen, need, last: LongInt; e: TEnt;
begin
  SetLength(buf, DIRBLKSIZ);
  FillChar(buf[0], DIRBLKSIZ, 0);
  o := 0; chunk := 0; last := -1;
  for i := 0 to High(dirents[dir]) do
  begin
    e := dirents[dir][i];
    if Length(e.name) > MAXNAMLEN then die('name too long: ' + e.name);
    { 8 bytes in front, the name, its zero, and rounding up. }
    need := (12 + Length(e.name)) and not 3;
    { An entry never crosses from one 512-byte chunk to the next, so that the
      kernel can always change one with a single write. The last entry before
      the boundary is stretched up to it. }
    if o + need > chunk + DIRBLKSIZ then
    begin
      put16(buf, last + 4, chunk + DIRBLKSIZ - last);
      chunk := chunk + DIRBLKSIZ;
      SetLength(buf, chunk + DIRBLKSIZ);
      FillChar(buf[chunk], DIRBLKSIZ, 0);
      o := chunk;
    end;
    reclen := need;
    put32(buf, o, e.ino);
    put16(buf, o + 4, reclen);
    buf[o + 6] := dtype(inodes[e.ino].mode);
    buf[o + 7] := Length(e.name);
    if Length(e.name) > 0 then Move(e.name[1], buf[o + 8], Length(e.name));
    last := o;
    Inc(o, reclen);
  end;
  { The same for the last entry of all. }
  put16(buf, last + 4, chunk + DIRBLKSIZ - last);
  inodes[dir].data := buf;
  inodes[dir].size := Length(buf);
end;

{ ---- paths ---- }

{ "/a/b" becomes "/a" and "b". }
procedure splitpath(const path: string; out parent, name: string);
var i: LongInt;
begin
  i := Length(path);
  while (i > 0) and (path[i] <> '/') do Dec(i);
  parent := Copy(path, 1, i - 1);
  name := Copy(path, i + 1, MaxInt);
end;

{ Follows a path from the root. 0 when something is missing. }
function namei(const path: string): LongInt;
var rest, part: string; i: LongInt;
begin
  Result := ROOTINO;
  rest := path;
  while rest <> '' do
  begin
    { Any number of slashes in a row counts as one. }
    while (rest <> '') and (rest[1] = '/') do Delete(rest, 1, 1);
    if rest = '' then Break;
    i := Pos('/', rest);
    if i = 0 then i := Length(rest) + 1;
    part := Copy(rest, 1, i - 1);
    Delete(rest, 1, i - 1);
    if (inodes[Result].mode and $F000) <> S_IFDIR then Exit(0);
    Result := lookup(Result, part);
    if Result = 0 then Exit;
  end;
end;

{ The directory that a new file goes in, and its name there. Stops with a
  message when that cannot be. }
function parentof(const path: string; out name: string): LongInt;
var parent: string;
begin
  splitpath(path, parent, name);
  if name = '' then die('bad path ' + path);
  Result := namei(parent);
  if (Result = 0) or ((inodes[Result].mode and $F000) <> S_IFDIR) then
    die('no directory for ' + path);
  if lookup(Result, name) <> 0 then die(path + ' is there already');
end;

{ ---- block allocation, cylinder group by cylinder group ---- }

{ The first block of a group. The boot area and the superblock come before
  group 0. }
function cgbase(cg: LongInt): LongInt;
begin
  Result := CGOFFSET + cg * bpg;
end;

{ Blocks in a group; the last one can be shorter. }
function cgblocks(cg: LongInt): LongInt;
begin
  Result := nblocks - cgbase(cg);
  if Result > bpg then Result := bpg;
end;

{ A free block, in the wanted group if there is one and otherwise in the next.
  Searching from the front keeps files in one piece. }
function allocblk(cg: LongInt): LongInt;
var c, i, n: LongInt;
begin
  for n := 0 to ncg - 1 do
  begin
    c := (cg + n) mod ncg;
    for i := dblkno to cgblocks(c) - 1 do
      if not blkused[cgbase(c) + i] then
      begin
        blkused[cgbase(c) + i] := True;
        Exit(cgbase(c) + i);
      end;
  end;
  die('file system full');
  Result := 0;
end;

{ Writes a file's blocks, its indirect blocks and then the inode. The places
  in the inode are those of TDinode in fs.inc. }
procedure writeinode(ino: LongInt);
var cg, nb, i, b, ind, dind, k: LongInt;
    blk, ib, dib: TBlock;
    din: array[0..INOSZ - 1] of Byte;
    sectors: LongInt;
    ip: ^TIno;
    oblk: LongInt;
    bl: array of LongInt;
begin
  { The inode decides the group, and the blocks go in the same one. }
  ip := @inodes[ino];
  cg := ino div ipg;
  FillChar(din, SizeOf(din), 0);
  put16(din, 0, ip^.mode);
  put16(din, 2, Word(ip^.nlink));
  put32(din, 8, 0);                     { the size is 64 bits; the high half }
  put32(din, 12, ip^.size);
  { Access, change and modification times. }
  put32(din, 16, fstime); put32(din, 24, fstime); put32(din, 32, fstime);
  sectors := 0;
  { A device has its numbers where a file has its first block. }
  if (ip^.mode and $F000) = S_IFCHR then
    put32(din, 40, ip^.rdev)
  else
  begin
    nb := (Length(ip^.data) + BSIZE - 1) div BSIZE;
    { The reach of the direct, the single and the double indirect blocks. }
    if nb > NDADDR + NINDIR + NINDIR * NINDIR then die('file too big');
    SetLength(bl, nb);
    { The data, block by block; the last one is filled up with zeros. The
      numbers are kept in bl for the tables that follow. }
    for i := 0 to nb - 1 do
    begin
      FillChar(blk, SizeOf(blk), 0);
      k := Length(ip^.data) - i * BSIZE;
      if k > BSIZE then k := BSIZE;
      Move(ip^.data[i * BSIZE], blk[0], k);
      bl[i] := allocblk(cg);
      putfsblock(bl[i], blk);
      Inc(sectors, SECPERBLK);
      if i < NDADDR then put32(din, 40 + i * 4, bl[i]);
    end;
    { More than the inode can hold: one block full of block numbers. }
    if nb > NDADDR then
    begin
      FillChar(ib, SizeOf(ib), 0);
      for i := NDADDR to nb - 1 do
        if i < NDADDR + NINDIR then put32(ib, (i - NDADDR) * 4, bl[i]);
      ind := allocblk(cg);
      Inc(sectors, SECPERBLK);
      putfsblock(ind, ib);
      put32(din, 40 + NDADDR * 4, ind);
    end;
    { Still more: a block of numbers of such blocks. }
    if nb > NDADDR + NINDIR then
    begin
      FillChar(dib, SizeOf(dib), 0);
      i := NDADDR + NINDIR;
      while i < nb do
      begin
        FillChar(ib, SizeOf(ib), 0);
        { One table at a time, each for the next NINDIR blocks. }
        for k := 0 to NINDIR - 1 do
          if i + k < nb then put32(ib, k * 4, bl[i + k]);
        oblk := allocblk(cg);
        Inc(sectors, SECPERBLK);
        putfsblock(oblk, ib);
        put32(dib, ((i - NDADDR - NINDIR) div NINDIR) * 4, oblk);
        Inc(i, NINDIR);
      end;
      dind := allocblk(cg);
      Inc(sectors, SECPERBLK);
      putfsblock(dind, dib);
      put32(din, 40 + NDADDR * 4 + 4, dind);
    end;
  end;
  put32(din, 104, sectors);     { di_blocks }
  put32(din, 108, 1);           { di_gen }
  put32(din, 112, ip^.uid);
  put32(din, 116, ip^.gid);
  { Which block of the table, which sector of it, and which place in the
    sector. }
  { into the inode table }
  b := cgbase(cg) + iblkno + (ino mod ipg) div INOPB;
  i := ((ino mod ipg) mod INOPB) * INOSZ;
  k := fsstart + b * SECPERBLK + i div 512;
  Move(din, disk[k * PBLK + TAG + i mod 512], INOSZ);
end;

{ ---- the proto file ---- }

{ The modes in the proto file. }
function octal(const s: string): LongInt;
var c: Char;
begin
  Result := 0;
  for c in s do
  begin
    if not (c in ['0'..'7']) then die('bad mode ' + s);
    Result := Result * 8 + Ord(c) - Ord('0');
  end;
end;

{ Reads the proto file and makes the files in memory, one line at a time. }
procedure proto(const fname: string);
var lines, w: TStringList; ln, name: string; n, dir, ino: LongInt; data: TBytes;
begin
  lines := TStringList.Create;
  w := TStringList.Create;
  w.Delimiter := ' ';
  w.StrictDelimiter := False;
  try
    lines.LoadFromFile(fname);
    for n := 0 to lines.Count - 1 do
    begin
      ln := Trim(lines[n]);
      if (ln = '') or (ln[1] = '#') then Continue;
      { Tabs count as blanks, and so do several blanks in a row
        (StrictDelimiter is off). }
      ln := StringReplace(ln, #9, ' ', [rfReplaceAll]);
      w.DelimitedText := ln;
      if w.Count < 2 then die(Format('%s:%d: what is this?', [fname, n + 1]));
      { The root exists already; only its mode is taken. }
      if (w[0] = 'd') and (w[1] = '/') then
      begin
        inodes[ROOTINO].mode := S_IFDIR or octal(w[2]);
        Continue;
      end;
      dir := parentof(w[1], name);
      case w[0] of
        'd':
          begin
            if w.Count < 5 then die(Format('%s:%d: d path mode uid gid', [fname, n + 1]));
            ino := mkdirino(dir, octal(w[2]), StrToInt(w[3]), StrToInt(w[4]));
            addent(dir, name, ino);
          end;
        'f':
          begin
            if w.Count < 6 then die(Format('%s:%d: f path mode uid gid hostfile', [fname, n + 1]));
            { A program is converted on the way in; a text file stays as it
              is. }
            data := aout(readfile(w[5]), w[5]);
            ino := newino(S_IFREG or octal(w[2]), StrToInt(w[3]), StrToInt(w[4]));
            inodes[ino].data := data;
            inodes[ino].size := Length(data);
            addent(dir, name, ino);
          end;
        'l':
          begin
            if w.Count < 3 then die(Format('%s:%d: l path target', [fname, n + 1]));
            ino := newino(S_IFLNK or $1ED, 0, 0);  { octal 755 }
            SetLength(data, Length(w[2]));
            Move(w[2][1], data[0], Length(w[2]));
            inodes[ino].data := data;
            inodes[ino].size := Length(data);
            addent(dir, name, ino);
          end;
        'h':
          begin
            { A second name for a file from an earlier line. }
            ino := namei(w[2]);
            if ino = 0 then die(Format('%s:%d: no %s', [fname, n + 1, w[2]]));
            addent(dir, name, ino);
          end;
        'c':
          begin
            if w.Count < 7 then die(Format('%s:%d: c path mode uid gid major minor', [fname, n + 1]));
            ino := newino(S_IFCHR or octal(w[2]), StrToInt(w[3]), StrToInt(w[4]));
            { The device number as the kernel keeps it. }
            inodes[ino].rdev := StrToInt(w[5]) * 256 + StrToInt(w[6]);
            addent(dir, name, ino);
          end;
      else
        die(Format('%s:%d: unknown type %s', [fname, n + 1, w[0]]));
      end;
    end;
  finally
    lines.Free;
    w.Free;
  end;
end;

{ ---- putting it together ---- }

{ Writes the header of each cylinder group and then the superblock, now that
  all blocks and inodes have been given out. }
procedure writesuper;
var blk: TBlock; cg, i, nbfree, nifree, cnbfree, cnifree, cndir: LongInt;
    tnbfree, tnifree: LongInt;
begin
  tnbfree := 0; tnifree := 0;
  for cg := 0 to ncg - 1 do
  begin
    FillChar(blk, SizeOf(blk), 0);
    cnbfree := 0; cnifree := 0; cndir := 0;
    { The bitmap of blocks has a 1 for a free one, the bitmap of inodes a 1
      for a used one, as in the kernel (see ffs.pas). }
    for i := 0 to cgblocks(cg) - 1 do
      if not blkused[cgbase(cg) + i] then
      begin
        blk[32 + MAXIPG div 8 + i shr 3] := blk[32 + MAXIPG div 8 + i shr 3] or (1 shl (i and 7));
        Inc(cnbfree);
      end;
    for i := 0 to ipg - 1 do
      { Inodes never given out count as free. }
      if (cg * ipg + i < ninodes) and inodes[cg * ipg + i].used then
      begin
        blk[32 + i shr 3] := blk[32 + i shr 3] or (1 shl (i and 7));
        if (inodes[cg * ipg + i].mode and $F000) = S_IFDIR then Inc(cndir);
      end
      else
        Inc(cnifree);
    put32(blk, 0, CG_MAGIC);
    put32(blk, 4, cg);
    put32(blk, 8, cgblocks(cg));
    put32(blk, 12, cnbfree);
    put32(blk, 16, cnifree);
    put32(blk, 20, cndir);
    { Where the kernel looks first for a free block and inode. }
    put32(blk, 24, 0);
    put32(blk, 28, 0);
    putfsblock(cgbase(cg), blk);
    Inc(tnbfree, cnbfree);
    Inc(tnifree, cnifree);
  end;
  nbfree := tnbfree; nifree := tnifree;
  FillChar(blk, SizeOf(blk), 0);
  put32(blk, 0, FS_MAGIC);
  put32(blk, 4, BSIZE);
  put32(blk, 8, nblocks);
  put32(blk, 12, ncg);
  put32(blk, 16, bpg);
  put32(blk, 20, ipg);
  put32(blk, 24, iblkno);
  put32(blk, 28, dblkno);
  put32(blk, 32, nbfree);
  put32(blk, 36, nifree);
  put32(blk, 40, ndirs);
  { The kernel clears this when it mounts for writing, and sets it again when
    it unmounts. It is what fsck -p goes by. }
  put32(blk, 44, 1);          { clean }
  put32(blk, 48, fstime);
  put32(blk, 52, 0);
  putfsblock(SBLOCK, blk);
  WriteLn(Format('mkroot: %d blocks in %d groups, %d free; %d inodes, %d free',
    [nblocks, ncg, nbfree, ncg * ipg, nifree]));
end;

var
  argi, i, kblocks, total, swapblocks: LongInt;
  boot, kern, lab: TBytes;
  outf: TFileStream;
  a: string;
begin
  total := 9728;          { a 5 MB ProFile }
  swapblocks := 2048;     { 1 MB of swap }
  argi := 1;
  while (argi <= ParamCount) and (Copy(ParamStr(argi), 1, 1) = '-') do
  begin
    a := ParamStr(argi);
    if a = '-s' then begin total := StrToInt(ParamStr(argi + 1)); Inc(argi, 2); end
    else if a = '-w' then begin swapblocks := StrToInt(ParamStr(argi + 1)); Inc(argi, 2); end
    else die('unknown option ' + a);
  end;
  { Exactly four names must be left. }
  if ParamCount - argi + 1 <> 4 then
    die('usage: mkroot [-s blocks] [-w swapblocks] boot.bin kernel.bin proto image');
  fstime := LongInt(Trunc((Now - EncodeDate(1970, 1, 1)) * 86400));
  boot := readfile(ParamStr(argi));
  kern := readfile(ParamStr(argi + 1));
  if Length(boot) > LABEL_OFFSET then die('boot block too big');
  kblocks := (Length(kern) + 511) div 512;
  nsect := total;
  { The place for the kernel is always the same size, so that a new kernel can
    be written without moving the file system. }
  fsstart := KSTART + 512;              { room for a kernel of 256K }
  if kblocks > 511 then die('kernel too big');
  swsize := swapblocks;
  swstart := nsect - swsize;
  { The file system gets everything between the kernel and the swap area. }
  fssize := swstart - fsstart;
  if fssize < 512 then die('disk too small');
  SetLength(disk, nsect * PBLK);
  FillChar(disk[0], Length(disk), 0);
  { block 0: the tag the boot ROM checks, the boot code, the label }
  { The Lisa's boot ROM starts only a block that has $AAAA here. }
  disk[4] := $AA; disk[5] := $AA;
  putsector(0, boot[0], Length(boot));
  { The label tells the boot block where the kernel is, and the kernel where
    the file system and the swap area are. }
  SetLength(lab, 32);
  put32(lab, 0, LABEL_MAGIC);
  put32(lab, 4, KSTART);
  put32(lab, 8, kblocks);
  put32(lab, 12, KADDR);
  put32(lab, 16, fsstart);
  put32(lab, 20, fssize);
  put32(lab, 24, swstart);
  put32(lab, 28, swsize);
  Move(lab[0], disk[TAG + LABEL_OFFSET], 32);
  { The kernel; its last sector may be a short one. }
  for i := 0 to kblocks - 1 do
    if (i + 1) * 512 <= Length(kern) then putsector(KSTART + i, kern[i * 512], 512)
    else putsector(KSTART + i, kern[i * 512], Length(kern) - i * 512);
  { the file system's shape }
  { Whole blocks, then as many groups as it takes. }
  nblocks := fssize div SECPERBLK;
  bpg := MAXBPG;
  ncg := (nblocks - CGOFFSET + bpg - 1) div bpg;
  { the last group needs room for its header and inodes }
  ipg := 256;
  iblkno := 1;
  { In each group: one block for the header, then the inodes, then data. }
  dblkno := iblkno + ipg div INOPB;
  { Drop a last group that would have next to no room for data, and make the
    file system that much shorter. }
  if nblocks - cgbase(ncg - 1) < dblkno + 16 then Dec(ncg);
  nblocks := cgbase(ncg - 1) + cgblocks(ncg - 1);
  if ncg < 1 then die('disk too small');
  SetLength(blkused, nblocks);
  { Everything is free except the front and each group's own tables. }
  for i := 0 to nblocks - 1 do blkused[i] := False;
  for i := 0 to CGOFFSET - 1 do blkused[i] := True;
  for i := 0 to ncg - 1 do
    for argi := 0 to dblkno - 1 do blkused[cgbase(i) + argi] := True;
  { argi served as a counter just now; nothing uses it after this. }
  argi := ParamCount - 3;
  SetLength(inodes, ncg * ipg);
  SetLength(dirents, ncg * ipg);
  ninodes := ROOTINO;
  { Inodes 0 and 1 are never used; the root is number 2. }
  inodes[0].used := True;
  inodes[1].used := True;
  ndirs := 0;
  if mkdirino(0, $1ED, 0, 0) <> ROOTINO then die('root inode');
  proto(ParamStr(ParamCount - 1));
  { Directories become bytes only now that every name is known. Then all files
    are written, in the order of their inodes. }
  for i := ROOTINO to ninodes - 1 do
    if (inodes[i].mode and $F000) = S_IFDIR then layoutdir(i);
  for i := ROOTINO to ninodes - 1 do writeinode(i);
  writesuper;
  { The whole image at once. }
  outf := TFileStream.Create(ParamStr(ParamCount), fmCreate);
  try
    outf.WriteBuffer(disk[0], Length(disk));
  finally
    outf.Free;
  end;
end.
