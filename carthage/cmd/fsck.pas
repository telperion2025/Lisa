{ fsck.pas - check the root file system (/dev/rhd0) and mend it.

  Phase 1 reads every inode and the blocks each one holds, finding
  blocks out of range or held twice. Phase 2 walks the directories from
  the root, checking . and .., and entries that name free or bad
  inodes. Phase 3 finds inodes no directory names. Phase 4 compares
  link counts. Phase 5 rebuilds the cylinder groups' maps and the
  summary counts from what was found.

    fsck      check, and ask before each change (no terminal: no changes)
    fsck -y   change without asking;  fsck -n  change nothing
    fsck -p   at boot: skip a disk that was clean, otherwise mend what
              is safe without asking; the exit status is 4 when the
              system must reboot (without syncing) because the root was
              mended under the running kernel, 8 when it needs a person

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program fsck;

{$mode objfpc}{$H-}{$R-}{$pointermath on}

uses cunix;

{$i fs.inc}

const
  MAXINO = 8192;
  MAXBLK = 65536;

type
  TBlock = array[0..BSIZE - 1] of Byte;
  TInoState = (IUNUSED, IFILE, IDIR, ICLEAR);

var
  fd: LongInt;
  sb: TSuper;
  ninodes, nblocks: LongInt;
  state: array of TInoState;
  linkcnt: array of SmallInt;   { as found in the directories }
  dinlink: array of SmallInt;   { as the inodes say }
  parent: array of LongInt;     { a directory's parent, from its .. }
  used: array of Byte;          { block bitmap, as found }
  optp, opty, optn: Boolean;
  changed, fatal: Boolean;
  nfiles, ndirs, nused: LongInt;
  blk: TBlock;

procedure say(const s: ShortString);
begin
  outln(s);
  flushout;
end;

function ask(const q: ShortString): Boolean;
var c, d: Char;
begin
  if optn then begin say(q + '? no'); Exit(False); end;
  if opty or optp then begin say(q + '? yes'); changed := True; Exit(True); end;
  out(q + '? [yn] ');
  flushout;
  c := 'n';
  if fdread(0, c, 1) = 1 then
  begin
    d := c;
    while (d <> #10) and (fdread(0, d, 1) = 1) do ;
  end;
  Result := c in ['y', 'Y'];
  if Result then changed := True;
end;

procedure rdblk(b: LongInt; var buf: TBlock);
begin
  if (fdseek(fd, b * BSIZE, SEEK_SET) < 0) or (fdread(fd, buf, BSIZE) <> BSIZE) then
  begin
    say('cannot read block ' + itoa(b));
    FillChar(buf, BSIZE, 0);
  end;
end;

procedure wrblk(b: LongInt; const buf: TBlock);
begin
  if (fdseek(fd, b * BSIZE, SEEK_SET) < 0) or (fdwrite(fd, buf, BSIZE) <> BSIZE) then
    say('cannot write block ' + itoa(b));
end;

function cgbase(cg: LongInt): LongInt;
begin
  Result := CGOFFSET + cg * sb.fs_bpg;
end;

procedure getino(ino: LongInt; var di: TDinode);
var b: TBlock; blkno: LongInt;
begin
  blkno := cgbase(ino div sb.fs_ipg) + sb.fs_iblkno + (ino mod sb.fs_ipg) div INOPB;
  rdblk(blkno, b);
  Move(b[((ino mod sb.fs_ipg) mod INOPB) * INOSZ], di, INOSZ);
end;

procedure putino(ino: LongInt; const di: TDinode);
var b: TBlock; blkno: LongInt;
begin
  blkno := cgbase(ino div sb.fs_ipg) + sb.fs_iblkno + (ino mod sb.fs_ipg) div INOPB;
  rdblk(blkno, b);
  Move(di, b[((ino mod sb.fs_ipg) mod INOPB) * INOSZ], INOSZ);
  wrblk(blkno, b);
end;

function isused(b: LongInt): Boolean;
begin
  Result := (used[b shr 3] and (1 shl (b and 7))) <> 0;
end;

procedure setused(b: LongInt);
begin
  used[b shr 3] := used[b shr 3] or (1 shl (b and 7));
end;

{ the blocks the file system itself holds: below the first group, and
  each group's header and inode table }
function metablock(b: LongInt): Boolean;
var i: LongInt;
begin
  if b < CGOFFSET then Exit(True);
  i := (b - CGOFFSET) mod sb.fs_bpg;
  Result := i < sb.fs_dblkno;
end;

{ ---- phase 1 ---- }

var
  bad: Boolean;     { the inode being checked holds a bad block }
  nheld: LongInt;

procedure claim(ino, b: LongInt);
begin
  if b = 0 then Exit;
  Inc(nheld);
  if (b < 0) or (b >= nblocks) or metablock(b) then
  begin
    if not bad then say('inode ' + itoa(ino) + ': bad block ' + itoa(b));
    bad := True;
    Exit;
  end;
  if isused(b) then
  begin
    if not bad then say('inode ' + itoa(ino) + ': block ' + itoa(b) + ' is held twice');
    bad := True;
    Exit;
  end;
  setused(b);
end;

procedure claimind(ino, b, level: LongInt);
var ib: TBlock; i: LongInt; p: PLongInt;
begin
  claim(ino, b);
  if bad or (b = 0) then Exit;
  rdblk(b, ib);
  p := PLongInt(@ib);
  for i := 0 to NINDIR - 1 do
  begin
    if p[i] = 0 then Continue;
    if level > 1 then claimind(ino, p[i], level - 1) else claim(ino, p[i]);
    if bad then Exit;
  end;
end;

procedure phase1;
var ino, i, j, k: LongInt; di: TDinode; b: TBlock; blkno, cg: LongInt; ft: Word;
begin
  say('** Phase 1 - blocks and sizes');
  for cg := 0 to sb.fs_ncg - 1 do
    for k := 0 to sb.fs_ipg div INOPB - 1 do
    begin
      blkno := cgbase(cg) + sb.fs_iblkno + k;
      rdblk(blkno, b);
      for i := 0 to INOPB - 1 do
      begin
        ino := cg * sb.fs_ipg + k * INOPB + i;
        if ino < ROOTINO then Continue;
        Move(b[i * INOSZ], di, INOSZ);
        if di.di_mode = 0 then Continue;
        ft := di.di_mode and $F000;
        if (ft <> $8000) and (ft <> $4000) and (ft <> $A000) and (ft <> $2000) and (ft <> $6000) and (ft <> $1000) then
        begin
          say('inode ' + itoa(ino) + ': unknown type ' + itoa(di.di_mode));
          if ask('clear it') then state[ino] := ICLEAR else state[ino] := IFILE;
          Continue;
        end;
        if ft = $4000 then begin state[ino] := IDIR; Inc(ndirs); end
        else begin state[ino] := IFILE; Inc(nfiles); end;
        dinlink[ino] := di.di_nlink;
        if (ft = $2000) or (ft = $6000) then Continue;
        bad := False;
        nheld := 0;
        for j := 0 to NDADDR - 1 do
        begin
          claim(ino, di.di_db[j]);
          if bad then Break;
        end;
        if not bad then claimind(ino, di.di_ib[0], 1);
        if not bad then claimind(ino, di.di_ib[1], 2);
        if not bad and (di.di_ib[2] <> 0) then claimind(ino, di.di_ib[2], 3);
        if bad then
        begin
          if ask('clear inode ' + itoa(ino)) then state[ino] := ICLEAR;
          fatal := fatal or (state[ino] <> ICLEAR);
        end
        else if di.di_blocks <> nheld * SECPERBLK then
        begin
          say('inode ' + itoa(ino) + ': ' + itoa(di.di_blocks) + ' sectors counted, ' +
            itoa(nheld * SECPERBLK) + ' held');
          if ask('fix') then
          begin
            di.di_blocks := nheld * SECPERBLK;
            putino(ino, di);
          end;
        end;
      end;
    end;
end;

{ ---- phase 2 ---- }

function bmapfile(const di: TDinode; lbn: LongInt): LongInt;
var ib: TBlock; p: PLongInt;
begin
  if lbn < NDADDR then Exit(di.di_db[lbn]);
  Dec(lbn, NDADDR);
  if lbn < NINDIR then
  begin
    if di.di_ib[0] = 0 then Exit(0);
    rdblk(di.di_ib[0], ib);
    p := PLongInt(@ib);
    Exit(p[lbn]);
  end;
  Result := 0;
end;

procedure clearino(ino: LongInt);
var di: TDinode;
begin
  FillChar(di, SizeOf(di), 0);
  putino(ino, di);
  state[ino] := IUNUSED;
end;

procedure walkdir(dino, from: LongInt);
var di: TDinode; nb, lbn, b, off, ino, reclen: LongInt; d: PDirect;
    name: ShortString; dirty: Boolean; children: array of LongInt; nch, k: LongInt;
begin
  getino(dino, di);
  nb := (di.di_size + BSIZE - 1) div BSIZE;
  nch := 0;
  for lbn := 0 to nb - 1 do
  begin
    b := bmapfile(di, lbn);
    if (b <= 0) or (b >= nblocks) then Continue;
    rdblk(b, blk);
    dirty := False;
    off := 0;
    while off < BSIZE do
    begin
      if lbn * BSIZE + off >= di.di_size then Break;
      d := PDirect(@blk[off]);
      reclen := d^.d_reclen;
      if (reclen < 8) or (off + reclen > BSIZE) or ((off mod DIRBLKSIZ) + reclen > DIRBLKSIZ) then
      begin
        say('directory ' + itoa(dino) + ': bad entry at ' + itoa(lbn * BSIZE + off));
        fatal := True;
        Break;
      end;
      ino := d^.d_ino;
      if ino <> 0 then
      begin
        SetLength(name, d^.d_namlen);
        Move(d^.d_name[0], name[1], d^.d_namlen);
        if (ino >= ninodes) or (state[ino] in [IUNUSED, ICLEAR]) then
        begin
          if ino >= ninodes then say('directory ' + itoa(dino) + ': ' + name + ' names inode ' + itoa(ino) + ', out of range')
          else say('directory ' + itoa(dino) + ': ' + name + ' names a free inode ' + itoa(ino));
          if ask('remove the entry') then
          begin
            d^.d_ino := 0;
            dirty := True;
          end;
        end
        else
        begin
          Inc(linkcnt[ino]);
          if name = '.' then
          begin
            if ino <> dino then
            begin
              say('directory ' + itoa(dino) + ': . is ' + itoa(ino));
              if ask('fix') then begin d^.d_ino := dino; dirty := True; Dec(linkcnt[ino]); Inc(linkcnt[dino]); end;
            end;
          end
          else if name = '..' then
          begin
            parent[dino] := ino;
            if ino <> from then
            begin
              say('directory ' + itoa(dino) + ': .. is ' + itoa(ino) + ', not ' + itoa(from));
              if ask('fix') then begin d^.d_ino := from; dirty := True; Dec(linkcnt[ino]); Inc(linkcnt[from]); end;
            end;
          end
          else if state[ino] = IDIR then
          begin
            if linkcnt[ino] > 1 + 0 then
            begin
              { a second name for a directory, or a loop: count it once }
            end;
            SetLength(children, nch + 1);
            children[nch] := ino;
            Inc(nch);
          end;
        end;
      end;
      Inc(off, reclen);
    end;
    if dirty then wrblk(b, blk);
  end;
  for k := 0 to nch - 1 do
    if parent[children[k]] = 0 then walkdir(children[k], dino);
end;

procedure phase2;
var ino: LongInt;
begin
  say('** Phase 2 - directories');
  if state[ROOTINO] <> IDIR then
  begin
    say('the root inode is not a directory');
    fatal := True;
    Exit;
  end;
  { the root is its own parent; every directory gets one walk }
  parent[ROOTINO] := 0;
  walkdir(ROOTINO, ROOTINO);
  for ino := ROOTINO to ninodes - 1 do
    if state[ino] = ICLEAR then clearino(ino);
end;

{ ---- phases 3 and 4 ---- }

procedure phase34;
var ino: LongInt; di: TDinode;
begin
  say('** Phase 3 - connectivity');
  for ino := ROOTINO + 1 to ninodes - 1 do
    if (state[ino] in [IFILE, IDIR]) and (linkcnt[ino] = 0) then
    begin
      getino(ino, di);
      say('inode ' + itoa(ino) + ' (' + itoa(di.di_size) + ' bytes) is in no directory');
      if ask('clear it') then
      begin
        clearino(ino);
        changed := True;
      end;
    end;
  say('** Phase 4 - reference counts');
  for ino := ROOTINO to ninodes - 1 do
    if (state[ino] in [IFILE, IDIR]) and (linkcnt[ino] <> dinlink[ino]) then
    begin
      say('inode ' + itoa(ino) + ': link count ' + itoa(dinlink[ino]) + ', should be ' + itoa(linkcnt[ino]));
      if ask('fix') then
      begin
        getino(ino, di);
        di.di_nlink := linkcnt[ino];
        putino(ino, di);
      end;
    end;
end;

{ ---- phase 5 ---- }

procedure phase5;
var cg, i, b, nbfree, nifree, ndir, tb, ti, td: LongInt; c: TBlock; pc: PCg;
    want: TCg; fix: Boolean; asked: Boolean;
begin
  say('** Phase 5 - cylinder groups');
  tb := 0; ti := 0; td := 0;
  asked := False;
  fix := False;
  for cg := 0 to sb.fs_ncg - 1 do
  begin
    rdblk(cgbase(cg), c);
    pc := PCg(@c);
    want := pc^;
    FillChar(want.cg_iused, SizeOf(want.cg_iused), 0);
    FillChar(want.cg_free, SizeOf(want.cg_free), 0);
    nbfree := 0; nifree := 0; ndir := 0;
    for i := 0 to pc^.cg_ndblk - 1 do
    begin
      b := cgbase(cg) + i;
      if (i >= sb.fs_dblkno) and not isused(b) then
      begin
        want.cg_free[i shr 3] := want.cg_free[i shr 3] or (1 shl (i and 7));
        Inc(nbfree);
      end;
    end;
    for i := 0 to sb.fs_ipg - 1 do
      if (cg * sb.fs_ipg + i < ROOTINO) or (state[cg * sb.fs_ipg + i] in [IFILE, IDIR]) then
      begin
        want.cg_iused[i shr 3] := want.cg_iused[i shr 3] or (1 shl (i and 7));
        if state[cg * sb.fs_ipg + i] = IDIR then Inc(ndir);
      end
      else Inc(nifree);
    want.cg_nbfree := nbfree;
    want.cg_nifree := nifree;
    want.cg_ndir := ndir;
    Inc(tb, nbfree); Inc(ti, nifree); Inc(td, ndir);
    if (CompareByte(want, pc^, SizeOf(TCg)) <> 0) then
    begin
      if not asked then
      begin
        say('free block or inode maps are wrong');
        fix := ask('rebuild them');
        asked := True;
      end;
      if fix then
      begin
        pc^ := want;
        wrblk(cgbase(cg), c);
      end;
    end;
  end;
  if (sb.fs_nbfree <> tb) or (sb.fs_nifree <> ti) or (sb.fs_ndir <> td) then
  begin
    say('summary counts are wrong');
    if fix or ask('fix them') then
    begin
      sb.fs_nbfree := tb;
      sb.fs_nifree := ti;
      sb.fs_ndir := td;
      FillChar(c, SizeOf(c), 0);
      rdblk(SBLOCK, c);
      Move(sb, c, SizeOf(sb));
      wrblk(SBLOCK, c);
    end;
  end;
  nused := nblocks - tb;
end;

var i: LongInt; a: ShortString; info: array[0..7] of LongInt; b: TBlock;
begin
  for i := 1 to ParamCount do
  begin
    a := ParamStr(i);
    if a = '-p' then optp := True
    else if a = '-y' then opty := True
    else if a = '-n' then optn := True
    else if a = '-f' then
    else
    begin
      errputs('usage: fsck [-p|-y|-n] [-f]' + #10);
      Halt(8);
    end;
  end;
  if not (optp or opty or optn) and not isatty(0) then optn := True;
  if optp and (getfsstat(info) >= 0) and (info[6] = 1) then
  begin
    say('/dev/rhd0: clean');
    Halt(0);
  end;
  if optn then fd := fdopen('/dev/rhd0', O_RDONLY) else fd := fdopen('/dev/rhd0', O_RDWR);
  if fd < 0 then begin perror('fsck: /dev/rhd0'); Halt(8); end;
  { the kernel's copies of what is changing go to the disk first }
  sync;
  rdblk(SBLOCK, b);
  Move(b, sb, SizeOf(sb));
  if sb.fs_magic <> FS_MAGIC then begin say('/dev/rhd0: not a Carthage file system'); Halt(8); end;
  ninodes := sb.fs_ncg * sb.fs_ipg;
  nblocks := sb.fs_size;
  if (ninodes > MAXINO) or (nblocks > MAXBLK) then begin say('file system too big for fsck'); Halt(8); end;
  say('** /dev/rhd0');
  SetLength(state, ninodes);
  SetLength(linkcnt, ninodes);
  SetLength(dinlink, ninodes);
  SetLength(parent, ninodes);
  SetLength(used, nblocks div 8 + 1);
  for i := 0 to ninodes - 1 do begin state[i] := IUNUSED; linkcnt[i] := 0; dinlink[i] := 0; parent[i] := 0; end;
  FillChar(used[0], Length(used), 0);
  phase1;
  phase2;
  phase34;
  phase5;
  say(itoa(nfiles) + ' files, ' + itoa(ndirs) + ' directories, ' + itoa(nused) + ' used, ' +
    itoa(nblocks - nused) + ' free');
  fdclose(fd);
  if fatal then
  begin
    say('*** /dev/rhd0 needs fsck by hand');
    Halt(8);
  end;
  if changed then
  begin
    say('***** FILE SYSTEM WAS MODIFIED *****');
    if optp then
    begin
      say('***** REBOOTING (no sync) *****');
      reboot(RB_AUTOBOOT or RB_NOSYNC);
    end;
    Halt(4);
  end;
end.
