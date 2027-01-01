{ ffs.pas - the Carthage file system (roadmap step 931): inodes, block
  allocation in cylinder groups, reading and writing files, directories
  and path names. The layout is in fs.inc.

  Allocation follows the fast file system's policy, without fragments: a
  new directory goes to the cylinder group with the most free inodes, a
  file's inode to its directory's group, and its blocks to the group its
  inode is in, starting where that group's last allocation left off.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit ffs;

{$mode objfpc}{$H-}{$R-}{$Q-}

interface

uses kern, bio, sysent;

const
  { What has changed in an inode: the contents, the time of access, the inode
    itself. }
  IUPD = 1; IACC = 2; ICHG = 4;
  { What namei is asked for: to find a file, to make one, to remove one. }
  NLOOKUP = 0; NCREATE = 1; NDELETE = 2;

type
  TNamei = record
    ip: PInode;           { what was found (nil for a create of a new name) }
    dp: PInode;           { the parent, for NCREATE and NDELETE }
    name: ShortString;    { the last component }
  end;

var
  { The superblock's copy in memory. }
  sb: TSuper;
  sbdirty: Boolean;
  inodes: array[0..NINODE - 1] of TInode;
  rootip: PInode;
  fsreadonly: Boolean;

function fsmount: LongInt;
procedure fssync(unmount: Boolean);
function iget(ino: LongInt): PInode;
procedure iref(ip: PInode);
procedure iput(ip: PInode);
procedure iupdat(ip: PInode);
function ialloc(pip: PInode; mode: Word; var err: LongInt): PInode;
procedure itrunc(ip: PInode);
function bmap(ip: PInode; lbn: LongInt; alloc: Boolean): LongInt;
function readi(ip: PInode; buf: LongWord; off, n: LongInt; user: Boolean; var done: LongInt): LongInt;
function writei(ip: PInode; buf: LongWord; off, n: LongInt; user: Boolean; var done: LongInt): LongInt;
function namei(const path: ShortString; op: LongInt; follow: Boolean; var nd: TNamei): LongInt;
procedure ndrelease(var nd: TNamei);
function dirlookup(dp: PInode; const name: ShortString; var ino: LongInt): Boolean;
function direnter(dp: PInode; const name: ShortString; ino: LongInt; dtype: Byte): LongInt;
function dirremove(dp: PInode; const name: ShortString): LongInt;
function dirrewrite(dp: PInode; const name: ShortString; ino: LongInt): LongInt;
function dirempty(ip: PInode): Boolean;
procedure stati(ip: PInode; var st: TStat);
function iaccess(ip: PInode; want: LongInt): LongInt;
function isdir(ip: PInode): Boolean; inline;
function dtypeof(mode: Word): Byte;
procedure itouch(ip: PInode; flags: LongInt);

var
  fswasclean: Boolean;     { the root was clean when mounted }

implementation

uses machdep, cons;

var
  zeroblk: array[0..BSIZE - 1] of Byte;

{ Small questions about an inode. }
function isdir(ip: PInode): Boolean; inline;
begin
  Result := (ip^.din.di_mode and S_IFMT) = S_IFDIR;
end;

function dtypeof(mode: Word): Byte;
begin
  case mode and S_IFMT of
    S_IFDIR: Result := DT_DIR;
    S_IFREG: Result := DT_REG;
    S_IFLNK: Result := DT_LNK;
    S_IFCHR: Result := DT_CHR;
    S_IFBLK: Result := DT_BLK;
    S_IFIFO: Result := DT_FIFO;
  else
    Result := DT_UNKNOWN;
  end;
end;

{ The length of a directory entry with an n-character name. }
function dirsiz(n: LongInt): LongInt; inline;
begin
  Result := (12 + n) and not 3;
end;

procedure itouch(ip: PInode; flags: LongInt);
begin
  ip^.flag := ip^.flag or flags;
end;

{ ---- the superblock and cylinder groups ---- }

{ The first block of a cylinder group, where its header is. }
function cgbase(cg: LongInt): LongInt; inline;
begin
  Result := CGOFFSET + cg * sb.fs_bpg;
end;

{ Reads the superblock and the root directory. The clean mark is taken away
  until the system shuts down properly. }
function fsmount: LongInt;
var bp: PBuf; i: LongInt;
begin
  bp := bread(SBLOCK);
  Move(bp^.data, sb, SizeOf(sb));
  brelse(bp);
  if sb.fs_magic <> FS_MAGIC then Exit(EINVAL);
  fswasclean := sb.fs_clean <> 0;
  if not fswasclean then
    kputs('warning: the root file system was not unmounted cleanly'#10);
  for i := 0 to NINODE - 1 do inodes[i].count := 0;
  sb.fs_clean := 0;
  sb.fs_time := curtime;
  sbdirty := True;
  fssync(False);
  rootip := iget(ROOTINO);
  if rootip = nil then Exit(EIO);
  Result := 0;
end;

{ Writes everything that has changed: inodes, superblock, then the blocks. }
procedure fssync(unmount: Boolean);
var bp: PBuf; i: LongInt;
begin
  for i := 0 to NINODE - 1 do
    if (inodes[i].ino <> 0) and ((inodes[i].flag and (IUPD or ICHG or IACC)) <> 0) then
      iupdat(@inodes[i]);
  if unmount then
  begin
    sb.fs_clean := 1;
    sbdirty := True;
  end;
  if sbdirty then
  begin
    bp := getblk(SBLOCK);
    bzero(@bp^.data, BSIZE);
    Move(sb, bp^.data, SizeOf(sb));
    bdwrite(bp);
    sbdirty := False;
  end;
  bflush;
end;

{ a free block, near pref if it can }
function balloc(prefcg: LongInt): LongInt;
var
  cg, n, i, j, start: LongInt;
  bp: PBuf;
  c: PCg;
  zp: PBuf;
begin
  Result := 0;
  { Full. }
  if sb.fs_nbfree <= 0 then Exit;
  if (prefcg < 0) or (prefcg >= sb.fs_ncg) then prefcg := 0;
  { The preferred group first, then the others in turn. }
  for n := 0 to sb.fs_ncg - 1 do
  begin
    cg := (prefcg + n) mod sb.fs_ncg;
    bp := bread(cgbase(cg));
    c := PCg(@bp^.data);
    if c^.cg_nbfree > 0 then
    begin
      { Go on from where the last block was found. }
      start := c^.cg_rotor;
      if (start < 0) or (start >= c^.cg_ndblk) then start := 0;
      for j := 0 to c^.cg_ndblk - 1 do
      begin
        i := (start + j) mod c^.cg_ndblk;
        { A 1 in the map is a free block. }
        if (c^.cg_free[i shr 3] and (1 shl (i and 7))) <> 0 then
        begin
          c^.cg_free[i shr 3] := c^.cg_free[i shr 3] and not (1 shl (i and 7));
          Dec(c^.cg_nbfree);
          c^.cg_rotor := i;
          bdwrite(bp);
          Dec(sb.fs_nbfree);
          sbdirty := True;
          Result := cgbase(cg) + i;
          { A new block starts out as zeros. }
          zp := getblk(Result);
          bzero(@zp^.data, BSIZE);
          bdwrite(zp);
          Exit;
        end;
      end;
    end;
    brelse(bp);
  end;
end;

{ Marks a block free again. A block that is free already points to a damaged
  disk; it is reported and left. }
procedure bfree(blk: LongInt);
var cg, i: LongInt; bp: PBuf; c: PCg;
begin
  if blk <= 0 then Exit;
  cg := (blk - CGOFFSET) div sb.fs_bpg;
  i := (blk - CGOFFSET) mod sb.fs_bpg;
  if (cg < 0) or (cg >= sb.fs_ncg) then
  begin
    kputs('bfree: bad block '); kputdec(blk); kputs(#10);
    Exit;
  end;
  bp := bread(cgbase(cg));
  c := PCg(@bp^.data);
  if (c^.cg_free[i shr 3] and (1 shl (i and 7))) <> 0 then
  begin
    kputs('bfree: block already free '); kputdec(blk); kputs(#10);
    brelse(bp);
    Exit;
  end;
  c^.cg_free[i shr 3] := c^.cg_free[i shr 3] or (1 shl (i and 7));
  Inc(c^.cg_nbfree);
  bdwrite(bp);
  Inc(sb.fs_nbfree);
  sbdirty := True;
end;

{ ---- inodes ---- }

{ Where on the disk an inode is: its block, and its place in it. }
procedure inoloc(ino: LongInt; var blk, off: LongInt);
var cg, idx: LongInt;
begin
  cg := ino div sb.fs_ipg;
  idx := ino mod sb.fs_ipg;
  blk := cgbase(cg) + sb.fs_iblkno + idx div INOPB;
  off := (idx mod INOPB) * INOSZ;
end;

{ The inode ino, from the table or from the disk, with one more user. }
function iget(ino: LongInt): PInode;
var i, free: LongInt; ip: PInode; bp: PBuf; blk, off: LongInt;
begin
  free := -1;
  { Look for it, and for a free slot on the way. }
  for i := 0 to NINODE - 1 do
  begin
    if (inodes[i].ino = ino) and (ino <> 0) then
    begin
      Inc(inodes[i].count);
      Exit(@inodes[i]);
    end;
    if (inodes[i].count = 0) and (free < 0) then free := i;
  end;
  if free < 0 then
  begin
    kputs('inode table full'#10);
    Exit(nil);
  end;
  ip := @inodes[free];
  { The slot's old inode may still have changes to write. }
  if (ip^.ino <> 0) and ((ip^.flag and (IUPD or ICHG or IACC)) <> 0) then iupdat(ip);
  ip^.ino := ino;
  ip^.count := 1;
  ip^.flag := 0;
  ip^.lastr := 0;
  inoloc(ino, blk, off);
  bp := bread(blk);
  Move(bp^.data[off], ip^.din, INOSZ);
  brelse(bp);
  Result := ip;
end;

{ One more user of an inode already in hand. }
procedure iref(ip: PInode);
begin
  Inc(ip^.count);
end;

{ Writes the inode to its block, with the times that are due. }
procedure iupdat(ip: PInode);
var bp: PBuf; blk, off: LongInt; t: LongInt;
begin
  if fsreadonly then
  begin
    ip^.flag := 0;
    Exit;
  end;
  t := curtime;
  if (ip^.flag and IACC) <> 0 then ip^.din.di_atime := t;
  if (ip^.flag and IUPD) <> 0 then ip^.din.di_mtime := t;
  if (ip^.flag and (IUPD or ICHG)) <> 0 then ip^.din.di_ctime := t;
  ip^.flag := 0;
  inoloc(ip^.ino, blk, off);
  bp := bread(blk);
  Move(ip^.din, bp^.data[off], INOSZ);
  bdwrite(bp);
end;

{ Marks an inode free. }
procedure ifree(ino: LongInt; wasdir: Boolean);
var cg, i: LongInt; bp: PBuf; c: PCg;
begin
  cg := ino div sb.fs_ipg;
  i := ino mod sb.fs_ipg;
  bp := bread(cgbase(cg));
  c := PCg(@bp^.data);
  c^.cg_iused[i shr 3] := c^.cg_iused[i shr 3] and not (1 shl (i and 7));
  Inc(c^.cg_nifree);
  if wasdir then Dec(c^.cg_ndir);
  bdwrite(bp);
  Inc(sb.fs_nifree);
  if wasdir then Dec(sb.fs_ndir);
  sbdirty := True;
end;

{ A new inode of this mode, for a file in directory pip. err says why there is
  none. }
function ialloc(pip: PInode; mode: Word; var err: LongInt): PInode;
var
  cg, best, n, i, j, start, ino, gen: LongInt;
  bp: PBuf;
  c: PCg;
  ip: PInode;
  isd: Boolean;
begin
  Result := nil;
  err := ENOSPC;
  if sb.fs_nifree <= 0 then Exit;
  isd := (mode and S_IFMT) = S_IFDIR;
  if pip <> nil then best := pip^.ino div sb.fs_ipg else best := 0;
  if isd then
  begin
    { the group with the most free inodes }
    n := -1;
    for cg := 0 to sb.fs_ncg - 1 do
    begin
      bp := bread(cgbase(cg));
      c := PCg(@bp^.data);
      if c^.cg_nifree > n then
      begin
        n := c^.cg_nifree;
        best := cg;
      end;
      brelse(bp);
    end;
  end;
  for n := 0 to sb.fs_ncg - 1 do
  begin
    cg := (best + n) mod sb.fs_ncg;
    bp := bread(cgbase(cg));
    c := PCg(@bp^.data);
    if c^.cg_nifree > 0 then
    begin
      start := c^.cg_irotor;
      for j := 0 to sb.fs_ipg - 1 do
      begin
        i := (start + j) mod sb.fs_ipg;
        { Here a 1 is an inode in use. }
        if (c^.cg_iused[i shr 3] and (1 shl (i and 7))) = 0 then
        begin
          ino := cg * sb.fs_ipg + i;
          if ino < ROOTINO then Continue;
          c^.cg_iused[i shr 3] := c^.cg_iused[i shr 3] or (1 shl (i and 7));
          Dec(c^.cg_nifree);
          if isd then Inc(c^.cg_ndir);
          c^.cg_irotor := i;
          bdwrite(bp);
          Dec(sb.fs_nifree);
          if isd then Inc(sb.fs_ndir);
          sbdirty := True;
          ip := iget(ino);
          if ip = nil then
          begin
            err := ENFILE;
            Exit;
          end;
          { It should have been clear. }
          if ip^.din.di_mode <> 0 then
          begin
            kputs('ialloc: inode '); kputdec(ino); kputs(' was in use'#10);
          end;
          { The generation goes up with each use of the number. }
          gen := ip^.din.di_gen;
          bzero(@ip^.din, INOSZ);
          ip^.din.di_gen := gen + 1;
          ip^.din.di_mode := mode;
          ip^.din.di_uid := LongWord(curproc^.euid);
          if pip <> nil then ip^.din.di_gid := pip^.din.di_gid
          else ip^.din.di_gid := LongWord(curproc^.egid);
          ip^.flag := IUPD or ICHG or IACC;
          err := 0;
          Exit(ip);
        end;
      end;
    end;
    brelse(bp);
  end;
end;

{ Frees an indirect block and everything it points to, level levels down. }
procedure freeind(blk: LongInt; level: LongInt);
var bp: PBuf; i, e: LongInt;
begin
  if blk = 0 then Exit;
  if level > 0 then
  begin
    bp := bread(blk);
    for i := 0 to NINDIR - 1 do
    begin
      e := PLongInt(@bp^.data[i * 4])^;
      if e <> 0 then
      begin
        if level > 1 then freeind(e, level - 1)
        else bfree(e);
      end;
    end;
    brelse(bp);
  end;
  bfree(blk);
end;

{ Makes the file empty and frees its blocks. Devices have a number where the
  blocks would be, so they are left alone. }
procedure itrunc(ip: PInode);
var i: LongInt; m: Word;
begin
  m := ip^.din.di_mode and S_IFMT;
  if (m <> S_IFREG) and (m <> S_IFDIR) and (m <> S_IFLNK) then Exit;
  for i := 0 to NDADDR - 1 do
  begin
    bfree(ip^.din.di_db[i]);
    ip^.din.di_db[i] := 0;
  end;
  freeind(ip^.din.di_ib[0], 1);
  freeind(ip^.din.di_ib[1], 2);
  freeind(ip^.din.di_ib[2], 3);
  for i := 0 to NIADDR - 1 do ip^.din.di_ib[i] := 0;
  ip^.din.di_size := 0;
  ip^.din.di_blocks := 0;
  ip^.flag := ip^.flag or IUPD or ICHG;
end;

{ One user less. When the last one has gone and no directory names the file,
  it is deleted. }
procedure iput(ip: PInode);
var wasdir: Boolean;
begin
  if ip = nil then Exit;
  if ip^.count <= 0 then panic('iput');
  if ip^.count = 1 then
  begin
    if (ip^.din.di_nlink <= 0) and (ip^.din.di_mode <> 0) and not fsreadonly then
    begin
      wasdir := isdir(ip);
      itrunc(ip);
      ip^.din.di_mode := 0;
      ip^.flag := ip^.flag or IUPD or ICHG;
      iupdat(ip);
      ifree(ip^.ino, wasdir);
      ip^.count := 0;
      ip^.ino := 0;
      Exit;
    end;
    if (ip^.flag and (IUPD or ICHG or IACC)) <> 0 then iupdat(ip);
  end;
  Dec(ip^.count);
end;

{ ---- block mapping ---- }

{ Looks up entry idx of the indirect block in slot; with alloc, makes whatever
  is missing. }
function indir(ip: PInode; var slot: LongInt; idx: LongInt; alloc: Boolean): LongInt;
var bp: PBuf; p: PLongInt; nb: LongInt;
begin
  Result := 0;
  if slot = 0 then
  begin
    if not alloc then Exit;
    slot := balloc(ip^.ino div sb.fs_ipg);
    if slot = 0 then Exit;
    Inc(ip^.din.di_blocks, SECPERBLK);
    ip^.flag := ip^.flag or IUPD;
  end;
  bp := bread(slot);
  p := PLongInt(@bp^.data[idx * 4]);
  Result := p^;
  if (Result = 0) and alloc then
  begin
    nb := balloc(ip^.ino div sb.fs_ipg);
    if nb <> 0 then
    begin
      p^ := nb;
      Inc(ip^.din.di_blocks, SECPERBLK);
      ip^.flag := ip^.flag or IUPD;
      Result := nb;
      bdwrite(bp);
      Exit;
    end;
  end;
  brelse(bp);
end;

{ The disk block with the file's block lbn, or 0 for a hole. The first 12 are
  in the inode, the next 256 behind one indirect block, the next 65,536 behind
  two. Triple indirect blocks are not used. }
function bmap(ip: PInode; lbn: LongInt; alloc: Boolean): LongInt;
var nb, mid: LongInt;
begin
  Result := 0;
  if lbn < 0 then Exit;
  if lbn < NDADDR then
  begin
    Result := ip^.din.di_db[lbn];
    if (Result = 0) and alloc then
    begin
      Result := balloc(ip^.ino div sb.fs_ipg);
      if Result <> 0 then
      begin
        ip^.din.di_db[lbn] := Result;
        Inc(ip^.din.di_blocks, SECPERBLK);
        ip^.flag := ip^.flag or IUPD;
      end;
    end;
    Exit;
  end;
  Dec(lbn, NDADDR);
  if lbn < NINDIR then
    Exit(indir(ip, ip^.din.di_ib[0], lbn, alloc));
  Dec(lbn, NINDIR);
  if lbn < NINDIR * NINDIR then
  begin
    mid := indir(ip, ip^.din.di_ib[1], lbn div NINDIR, alloc);
    if mid = 0 then Exit;
    nb := mid;
    Exit(indir(ip, nb, lbn mod NINDIR, alloc));
  end;
end;

{ ---- reading and writing ---- }

{ Reads up to n bytes at off, into the user's or the kernel's memory. done is
  how many there were. }
function readi(ip: PInode; buf: LongWord; off, n: LongInt; user: Boolean; var done: LongInt): LongInt;
var lbn, o, cnt, bn: LongInt; bp: PBuf; err: LongInt;
begin
  done := 0;
  Result := 0;
  if off < 0 then Exit(EINVAL);
  if off >= ip^.din.di_size then Exit;
  { Not past the end of the file. }
  if off + n > ip^.din.di_size then n := ip^.din.di_size - off;
  while n > 0 do
  begin
    lbn := off shr BSHIFT;
    o := off and (BSIZE - 1);
    cnt := BSIZE - o;
    if cnt > n then cnt := n;
    bn := bmap(ip, lbn, False);
    if bn = 0 then
    begin
      { a hole reads as zeros }
      bp := nil;
    end
    else bp := bread(bn);
    if user then
    begin
      if bp = nil then
      begin
        err := copyout(@zeroblk, buf, cnt);
        if err <> 0 then Exit(err);
      end
      else
      begin
      err := copyout(@bp^.data[o], buf, cnt);
      brelse(bp);
      if err <> 0 then Exit(err);
      end;
    end
    else
    begin
      if bp = nil then bzero(Pointer(buf), cnt)
      else
      begin
        bcopy(@bp^.data[o], Pointer(buf), cnt);
        brelse(bp);
      end;
    end;
    Inc(buf, cnt);
    Inc(off, cnt);
    Inc(done, cnt);
    Dec(n, cnt);
  end;
  ip^.flag := ip^.flag or IACC;
end;

{ Writes n bytes at off, making the file longer if need be. }
function writei(ip: PInode; buf: LongWord; off, n: LongInt; user: Boolean; var done: LongInt): LongInt;
var lbn, o, cnt, bn: LongInt; bp: PBuf; err: LongInt;
begin
  done := 0;
  Result := 0;
  if fsreadonly then Exit(EROFS);
  if off < 0 then Exit(EINVAL);
  while n > 0 do
  begin
    lbn := off shr BSHIFT;
    o := off and (BSIZE - 1);
    cnt := BSIZE - o;
    if cnt > n then cnt := n;
    { This may need a new block. }
    bn := bmap(ip, lbn, True);
    if bn = 0 then
    begin
      Result := ENOSPC;
      Break;
    end;
    bp := bread(bn);
    if user then
    begin
      err := copyin(buf, @bp^.data[o], cnt);
      if err <> 0 then
      begin
        brelse(bp);
        Result := err;
        Break;
      end;
    end
    else bcopy(Pointer(buf), @bp^.data[o], cnt);
    bdwrite(bp);
    Inc(buf, cnt);
    Inc(off, cnt);
    Inc(done, cnt);
    Dec(n, cnt);
    { Each block that was written counts, even if a later one fails. }
    if off > ip^.din.di_size then ip^.din.di_size := off;
  end;
  ip^.flag := ip^.flag or IUPD or ICHG;
end;

{ ---- directories ---- }

{ calls back for each entry: returns True to stop }
type
  TDirVisit = function(dp: PInode; bp: PBuf; boff: LongInt; de: PDirect; data: Pointer): Boolean;

{ Goes through all entries of directory dp and calls visit for each, until it
  returns True. }
function dirscan(dp: PInode; visit: TDirVisit; data: Pointer): Boolean;
var off, bn, o, chunk: LongInt; bp: PBuf; de: PDirect;
begin
  Result := False;
  off := 0;
  while off < dp^.din.di_size do
  begin
    bn := bmap(dp, off shr BSHIFT, False);
    if bn = 0 then
    begin
      Inc(off, BSIZE);
      Continue;
    end;
    bp := bread(bn);
    chunk := 0;
    while (chunk < BSIZE) and (off + chunk < dp^.din.di_size) do
    begin
      o := chunk;
      while o < chunk + DIRBLKSIZ do
      begin
        de := PDirect(@bp^.data[o]);
        { A length that cannot be right: skip the rest of this chunk. }
        if (de^.d_reclen < 8) or (o + de^.d_reclen > chunk + DIRBLKSIZ) then Break;
        if visit(dp, bp, o, de, data) then
        begin
          brelse(bp);
          Exit(True);
        end;
        Inc(o, de^.d_reclen);
      end;
      Inc(chunk, DIRBLKSIZ);
    end;
    brelse(bp);
    Inc(off, BSIZE);
  end;
end;

type
  TFindData = record
    name: ShortString;
    ino: LongInt;
  end;
  PFindData = ^TFindData;

{ The entry's name is not zero-terminated for this purpose: its length is in
  d_namlen. }
function namematch(de: PDirect; const name: ShortString): Boolean;
var i: LongInt;
begin
  Result := False;
  if (de^.d_ino = 0) or (de^.d_namlen <> Length(name)) then Exit;
  for i := 1 to Length(name) do
    if de^.d_name[i - 1] <> name[i] then Exit;
  Result := True;
end;

function visitfind(dp: PInode; bp: PBuf; boff: LongInt; de: PDirect; data: Pointer): Boolean;
begin
  Result := namematch(de, PFindData(data)^.name);
  if Result then PFindData(data)^.ino := de^.d_ino;
end;

{ Finds name in dp. }
function dirlookup(dp: PInode; const name: ShortString; var ino: LongInt): Boolean;
var fd: TFindData;
begin
  fd.name := name;
  fd.ino := 0;
  Result := dirscan(dp, @visitfind, @fd);
  ino := fd.ino;
end;

type
  TEnterData = record
    name: ShortString;
    ino: LongInt;
    dtype: Byte;
    done: Boolean;
  end;
  PEnterData = ^TEnterData;

{ Fills in an entry, but not its length on the disk. }
procedure fillent(de: PDirect; const name: ShortString; ino: LongInt; dtype: Byte);
var i: LongInt;
begin
  de^.d_ino := LongWord(ino);
  de^.d_type := dtype;
  de^.d_namlen := Length(name);
  for i := 1 to Length(name) do de^.d_name[i - 1] := name[i];
  de^.d_name[Length(name)] := #0;
end;

{ Puts the new name into an unused entry, or into the space left at the end of
  one. }
function visitenter(dp: PInode; bp: PBuf; boff: LongInt; de: PDirect; data: Pointer): Boolean;
var ed: PEnterData; need, have, used: LongInt; nde: PDirect;
begin
  Result := False;
  ed := PEnterData(data);
  need := dirsiz(Length(ed^.name));
  if de^.d_ino = 0 then
  begin
    if de^.d_reclen >= need then
    begin
      fillent(de, ed^.name, ed^.ino, ed^.dtype);
      { One more reference, as bdwrite and dirscan both give the buffer back. }
      Inc(bp^.refs);
      bdwrite(bp);
      ed^.done := True;
      Result := True;
    end;
    Exit;
  end;
  used := dirsiz(de^.d_namlen);
  have := de^.d_reclen - used;
  if have >= need then
  begin
    nde := PDirect(@bp^.data[boff + used]);
    nde^.d_reclen := have;
    de^.d_reclen := used;
    fillent(nde, ed^.name, ed^.ino, ed^.dtype);
    Inc(bp^.refs);
    bdwrite(bp);
    ed^.done := True;
    Result := True;
  end;
end;

{ Adds a name to a directory. }
function direnter(dp: PInode; const name: ShortString; ino: LongInt; dtype: Byte): LongInt;
var ed: TEnterData; off, bn: LongInt; bp: PBuf; de: PDirect;
begin
  if (Length(name) = 0) or (Length(name) > MAXNAMLEN) then Exit(ENAMETOOLONG);
  ed.name := name;
  ed.ino := ino;
  ed.dtype := dtype;
  ed.done := False;
  dirscan(dp, @visitenter, @ed);
  if ed.done then
  begin
    dp^.flag := dp^.flag or IUPD or ICHG;
    Exit(0);
  end;
  { a new chunk at the end }
  off := dp^.din.di_size;
  bn := bmap(dp, off shr BSHIFT, True);
  if bn = 0 then Exit(ENOSPC);
  bp := bread(bn);
  de := PDirect(@bp^.data[off and (BSIZE - 1)]);
  bzero(de, DIRBLKSIZ);
  de^.d_reclen := DIRBLKSIZ;
  fillent(de, name, ino, dtype);
  bdwrite(bp);
  dp^.din.di_size := off + DIRBLKSIZ;
  dp^.flag := dp^.flag or IUPD or ICHG;
  Result := 0;
end;

type
  TRemoveData = record
    name: ShortString;
    newino: LongInt;          { -1: remove; else rewrite to this inode }
    prevoff: LongInt;
    done: Boolean;
  end;
  PRemoveData = ^TRemoveData;

{ Removes the entry, or points it at another inode. }
function visitremove(dp: PInode; bp: PBuf; boff: LongInt; de: PDirect; data: Pointer): Boolean;
var rd: PRemoveData; prev: PDirect;
begin
  Result := False;
  rd := PRemoveData(data);
  if (boff mod DIRBLKSIZ) = 0 then rd^.prevoff := -1;
  if namematch(de, rd^.name) then
  begin
    if rd^.newino >= 0 then
      de^.d_ino := LongWord(rd^.newino)
    else if rd^.prevoff >= 0 then
    begin
      prev := PDirect(@bp^.data[rd^.prevoff]);
      { Removing: the entry before takes over its space. The first of a chunk
        has none before it and is only marked unused. }
      Inc(prev^.d_reclen, de^.d_reclen);
    end
    else
      de^.d_ino := 0;
    Inc(bp^.refs);
    bdwrite(bp);
    rd^.done := True;
    Exit(True);
  end;
  rd^.prevoff := boff;
end;

{ Takes a name out of a directory. }
function dirremove(dp: PInode; const name: ShortString): LongInt;
var rd: TRemoveData;
begin
  rd.name := name;
  rd.newino := -1;
  rd.prevoff := -1;
  rd.done := False;
  dirscan(dp, @visitremove, @rd);
  if not rd.done then Exit(ENOENT);
  dp^.flag := dp^.flag or IUPD or ICHG;
  Result := 0;
end;

{ Points an existing name at another inode, for rename. }
function dirrewrite(dp: PInode; const name: ShortString; ino: LongInt): LongInt;
var rd: TRemoveData;
begin
  rd.name := name;
  rd.newino := ino;
  rd.prevoff := -1;
  rd.done := False;
  dirscan(dp, @visitremove, @rd);
  if not rd.done then Exit(ENOENT);
  dp^.flag := dp^.flag or IUPD or ICHG;
  Result := 0;
end;

function visitempty(dp: PInode; bp: PBuf; boff: LongInt; de: PDirect; data: Pointer): Boolean;
begin
  Result := False;
  if de^.d_ino = 0 then Exit;
  if (de^.d_namlen = 1) and (de^.d_name[0] = '.') then Exit;
  if (de^.d_namlen = 2) and (de^.d_name[0] = '.') and (de^.d_name[1] = '.') then Exit;
  PBoolean(data)^ := False;
  Result := True;
end;

{ Nothing in it but "." and ".."? }
function dirempty(ip: PInode): Boolean;
begin
  Result := True;
  dirscan(ip, @visitempty, @Result);
end;

{ ---- path names ---- }

{ May the current process do want (R_OK, W_OK, X_OK) with this inode? }
function iaccess(ip: PInode; want: LongInt): LongInt;
var m: LongInt; p: PProc;
begin
  p := curproc;
  m := ip^.din.di_mode;
  { Root may do everything, but run only what somebody could run. }
  if p^.euid = 0 then
  begin
    if ((want and X_OK) <> 0) and ((m and S_IFMT) <> S_IFDIR) and ((m and $49) = 0) then
      Exit(EACCES);
    Exit(0);
  end;
  { The owner's bits, the group's, or everybody else's: only one set counts. }
  if LongWord(p^.euid) = ip^.din.di_uid then m := m shr 6
  else if LongWord(p^.egid) = ip^.din.di_gid then m := m shr 3;
  if (m and want and 7) = (want and 7) then Result := 0 else Result := EACCES;
end;

{ Gives back both inodes of a lookup. }
procedure ndrelease(var nd: TNamei);
begin
  if nd.ip <> nil then iput(nd.ip);
  if nd.dp <> nil then iput(nd.dp);
  nd.ip := nil;
  nd.dp := nil;
end;

{ Follows a path from the root or the current directory. On success nd holds
  the inode (and for NCREATE and NDELETE its directory too), each with a
  reference that the caller must give back. }
function namei(const path: ShortString; op: LongInt; follow: Boolean; var nd: TNamei): LongInt;
var
  rest, comp, link: ShortString;
  dp, ip, top: PInode;
  i, ino, loops, done: LongInt;
  last: Boolean;
begin
  nd.ip := nil;
  nd.dp := nil;
  nd.name := '';
  if Length(path) = 0 then Exit(ENOENT);
  rest := path;
  loops := 0;
  { The process may have a root directory of its own. }
  if curproc^.rdir <> nil then top := curproc^.rdir else top := rootip;
  if rest[1] = '/' then dp := top
  else if curproc^.cdir <> nil then dp := curproc^.cdir
  else dp := rootip;
  iref(dp);
  while True do
  begin
    { the next component }
    while (Length(rest) > 0) and (rest[1] = '/') do Delete(rest, 1, 1);
    if Length(rest) = 0 then
    begin
      { the path ended in a directory: "/" or "a/" }
      if op <> NLOOKUP then
      begin
        iput(dp);
        if op = NCREATE then Exit(EEXIST);
        Exit(EBUSY);
      end;
      nd.ip := dp;
      Exit(0);
    end;
    i := 1;
    while (i <= Length(rest)) and (rest[i] <> '/') do Inc(i);
    comp := Copy(rest, 1, i - 1);
    Delete(rest, 1, i - 1);
    { Only slashes left? Then this was the last component. }
    i := 1;
    while (i <= Length(rest)) and (rest[i] = '/') do Inc(i);
    last := i > Length(rest);
    if not isdir(dp) then
    begin
      iput(dp);
      Exit(ENOTDIR);
    end;
    { Looking something up in a directory needs its execute bit. }
    Result := iaccess(dp, X_OK);
    if Result <> 0 then
    begin
      iput(dp);
      Exit;
    end;
    { ".." does not lead out of the root. }
    if (comp = '..') and (dp = top) then comp := '.';
    { A name that is not there is fine if it is the last one and is about to
      be made. }
    if not dirlookup(dp, comp, ino) then
    begin
      if last and (op = NCREATE) then
      begin
        nd.dp := dp;
        nd.name := comp;
        nd.ip := nil;
        Exit(0);
      end;
      iput(dp);
      Exit(ENOENT);
    end;
    { The caller wants to change the directory, so it gets both. }
    if last and (op <> NLOOKUP) then
    begin
      if (comp = '.') or (comp = '..') then
      begin
        iput(dp);
        Exit(EINVAL);
      end;
      ip := iget(ino);
      if ip = nil then
      begin
        iput(dp);
        Exit(ENFILE);
      end;
      nd.dp := dp;
      nd.ip := ip;
      nd.name := comp;
      Exit(0);
    end;
    if LongInt(dp^.ino) = ino then
    begin
      { "." }
      Continue;
    end;
    ip := iget(ino);
    if ip = nil then
    begin
      iput(dp);
      Exit(ENFILE);
    end;
    { A symbolic link: its contents take its place in the path. At most eight
      of them, in case they go round in circles. }
    if ((ip^.din.di_mode and S_IFMT) = S_IFLNK) and (follow or not last) then
    begin
      Inc(loops);
      if (loops > 8) or (ip^.din.di_size > 200) then
      begin
        iput(ip);
        iput(dp);
        Exit(ELOOP);
      end;
      link[0] := #0;
      readi(ip, LongWord(@link[1]), 0, ip^.din.di_size, False, done);
      link[0] := Chr(done);
      iput(ip);
      if Length(link) + Length(rest) > 255 then
      begin
        iput(dp);
        Exit(ENAMETOOLONG);
      end;
      rest := link + rest;
      { An absolute link starts from the root again. }
      if (Length(rest) > 0) and (rest[1] = '/') then
      begin
        iput(dp);
        dp := top;
        iref(dp);
      end;
      Continue;
    end;
    iput(dp);
    dp := ip;
  end;
end;

{ The inode as the stat call shows it. }
procedure stati(ip: PInode; var st: TStat);
var m: Word;
begin
  if (ip^.flag and (IUPD or ICHG or IACC)) <> 0 then iupdat(ip);
  st.st_dev := 0;
  st.st_ino := ip^.ino;
  st.st_mode := ip^.din.di_mode;
  st.st_nlink := Word(ip^.din.di_nlink);
  st.st_uid := LongInt(ip^.din.di_uid);
  st.st_gid := LongInt(ip^.din.di_gid);
  m := ip^.din.di_mode and S_IFMT;
  if (m = S_IFCHR) or (m = S_IFBLK) then st.st_rdev := ip^.din.di_db[0] else st.st_rdev := 0;
  st.st_size := ip^.din.di_size;
  st.st_atime := ip^.din.di_atime;
  st.st_mtime := ip^.din.di_mtime;
  st.st_ctime := ip^.din.di_ctime;
  st.st_blocks := ip^.din.di_blocks;
  st.st_blksize := BSIZE;
end;

end.
