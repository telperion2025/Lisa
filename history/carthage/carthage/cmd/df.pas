{ df.pas - the root file system's space.
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program df;
{$mode objfpc}{$H-}
uses cunix;
{ info, from the kernel: blocks, free blocks, inodes, free inodes, and the
  size of a block in bytes. }
var info: array[0..5] of LongInt; used, pct: LongInt;
begin
  if getfsstat(info) < 0 then begin perror('df'); Halt(1); end;
  used := info[0] - info[1];
  { rounded up, as df does }
  if info[0] > 0 then pct := (used * 100 + info[0] - 1) div info[0] else pct := 0;
  outln('Filesystem  1K-blocks   Used  Avail Capacity  iused  ifree  Mounted on');
  outln(padr('/dev/rhd0', 10) + padl(itoa(info[0] * info[4] div 1024), 11) +
    padl(itoa(used * info[4] div 1024), 7) + padl(itoa(info[1] * info[4] div 1024), 7) +
    padl(itoa(pct) + '%', 9) + padl(itoa(info[2] - info[3]), 7) + padl(itoa(info[3]), 7) + '  /');
end.
