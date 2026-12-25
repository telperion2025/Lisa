{ kernel.pas - Carthage's kernel: start-up (roadmap steps 924-932).

  locore.s sets up the vectors and calls this with the boot block's disk
  label in bootlabel. Start-up: the console, the memory map, the hard
  disk and its label, the swap area, the buffer cache, the terminals, the
  root file system; then process 0 (the kernel's own: it syncs the disks
  every 30 seconds) makes process 1, which runs /sbin/init.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program kernel;

{$mode objfpc}{$H-}{$R-}{$Q-}

uses machdep, sysent, cons, kern, hd, bio, ffs, file_, tty, dev, sysfile, sysproc, traps;

var
  kernel_end: Byte; external name '_end';

const
  VERSION = 'Carthage 0.1';

procedure meminit;
var kend, screen, memtop: LongWord;
begin
  rambase := peekl(PROM_BYTE0);
  physmem := peekl(PROM_MEMSIZE) - rambase;
  memtop := physmem;          { as the kernel addresses it: from 0 }
  screen := screenbase;
  kend := (LongWord(@kernel_end) + 511) and not LongWord(511);
  kernsize := kend - $30000;
  rminit(coremap);
  { below the kernel: from the end of the MMU loader's page to the
    kernel's load address (the boot block's page included, now done
    with); above it: up to the frame buffer, which the ROM puts at the
    top of memory }
  rmfree(coremap, $30000 - $8000, $8000);
  if screen > kend then rmfree(coremap, screen - kend, kend);
  if memtop > screen + $8000 then rmfree(coremap, memtop - screen - $8000, screen + $8000);
end;

procedure mkinit;
var p: PProc; tf: PTrapFrame; sp: PLongWord;
begin
  p := allocproc;
  p^.ppid := 0;
  p^.pgrp := 0;
  p^.session := 0;
  p^.flag := SLOAD;
  p^.comm := 'init';
  p^.cmask := $12;
  p^.cdir := rootip;
  iref(rootip);
  tf := PTrapFrame(@p^.kstk[KSTACK - SizeOf(TTrapFrame)]);
  bzero(tf, SizeOf(TTrapFrame));
  p^.tf := tf;
  sp := PLongWord(Pointer(LongWord(tf) - 4));
  sp^ := LongWord(@forkret_addr);
  p^.ctx.a[7] := LongWord(sp);
  p^.ctx.sr := $2000;
  p^.stat := SRUN;
end;

var
  lbl: ^TDiskLabel;
  blk0: array[0..511] of Byte;
  err: LongInt;
  p0: PProc;
begin
  cninit;
  kputs(VERSION + ', a Unix in Pascal for the Apple Lisa'#10);
  if macxl then machinename := 'Macintosh XL' else machinename := 'Apple Lisa';
  hostname := 'lisa';
  meminit;
  kputs('memory: ');
  kputdec(physmem div 1024);
  kputs('K, kernel ');
  kputdec(kernsize div 1024);
  kputs('K, free ');
  kputdec(rmtotal(coremap) div 1024);
  kputs('K'#10);
  if not hdinit then panic('no hard disk on the parallel port');
  if hdwidget then
  begin
    kputs('hd0: Widget, ');
    if not macxl then machinename := 'Apple Lisa 2/10';
  end
  else kputs('hd0: ProFile, ');
  kputdec(hdblocks);
  kputs(' blocks'#10);
  if hdread(0, @blk0) <> 0 then panic('cannot read the disk label');
  lbl := @blk0[LABEL_OFFSET];
  if lbl^.dl_magic <> LABEL_MAGIC then panic('no Carthage disk label');
  dlabel := lbl^;
  rminit(swapmap);
  if dlabel.dl_swsize > 0 then rmfree(swapmap, dlabel.dl_swsize, dlabel.dl_swstart);
  swaptotal := dlabel.dl_swsize;
  kputs('root on hd0 at block ');
  kputdec(dlabel.dl_fsstart);
  kputs(', swap ');
  kputdec(dlabel.dl_swsize div 2);
  kputs('K at block ');
  kputdec(dlabel.dl_swstart);
  kputs(#10);
  binit;
  ttyinit;
  { process 0 }
  p0 := @proc[0];
  p0^.stat := SRUN;
  p0^.pid := 0;
  p0^.flag := SLOAD or SSYS;
  p0^.comm := 'swapper';
  curproc := p0;
  lastrun := 0;
  nextpid := 0;
  err := fsmount;
  if err <> 0 then panic('cannot mount the root file system');
  kputs('root: ');
  kputdec(sb.fs_size);
  kputs(' blocks, ');
  kputdec(sb.fs_nbfree);
  kputs(' free, ');
  kputdec(sb.fs_ncg);
  kputs(' cylinder groups'#10);
  p0^.cdir := rootip;
  iref(rootip);
  mkinit;
  { the clock and the keyboard }
  peekb(VR_ENABLE);
  spl0;
  readcopsclock;
  while True do
  begin
    tsleep(@lbolt, False, 0);
    if wantsync then
    begin
      wantsync := False;
      fssync(False);
    end;
  end;
end.
