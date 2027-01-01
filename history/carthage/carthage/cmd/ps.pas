{ ps.pas - the processes: pid, terminal, state, time and command;
  -l adds the parent, user, size and what each is waiting on.
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program ps;
{$mode objfpc}{$H-}
uses cunix, cpwd;
var
  { more than the kernel has places for (NPROC in kern.pas) }
  kp: array[0..31] of TKinfoProc;
  n, i, t: LongInt;
  long: Boolean;
  s, st, tty: ShortString;
begin
  long := (ParamStr(1) = '-l') or (ParamStr(1) = '-al') or (ParamStr(1) = '-la');
  { The kernel fills the table; n is the number of records. }
  n := kinfo(KINFO_PROC, kp, SizeOf(kp));
  if n < 0 then begin perror('ps'); Halt(1); end;
  if long then outln('  PID  PPID USER     TT  S  SIZE   TIME WCHAN  COMMAND')
  else outln('  PID TT  S   TIME COMMAND');
  for i := 0 to n - 1 do
  begin
    { The process states of the kernel (kern.pas): sleeping, ready, ended but
      not waited for, stopped. }
    case kp[i].kp_stat of
      1: st := 'S';
      2: st := 'R';
      3: st := 'Z';
      4: st := 'T';
    else st := '?';
    end;
    { W: swapped out to the disk. }
    if (kp[i].kp_flag and 1) = 0 then st := st + 'W' else st := st + ' ';
    { The terminal's number: the console and the two serial ports. }
    case kp[i].kp_tty of
      -1: tty := '? ';
      0: tty := 'co';
      1: tty := 'a ';
      2: tty := 'b ';
    else tty := '??';
    end;
    { The clock's ticks to seconds. }
    t := kp[i].kp_time div 60;
    s := padl(itoa(kp[i].kp_pid), 5) + ' ';
    if long then
      s := s + padl(itoa(kp[i].kp_ppid), 5) + ' ' + padr(username(kp[i].kp_uid), 8) + ' ';
    s := s + tty + '  ' + st;
    if long then s := s + padl(itoa(kp[i].kp_size div 1024) + 'K', 5);
    { Minutes and seconds; 100 + n and dropping the first digit gives two
      digits. }
    s := s + padl(itoa(t div 60) + ':' + Copy(itoa(100 + t mod 60), 2, 2), 7) + ' ';
    if long then
    begin
      { The address in the kernel that the process sleeps on. }
      if kp[i].kp_wchan <> 0 then s := s + padr(itoa(kp[i].kp_wchan and $FFFFFF), 7)
      else s := s + '       ';
    end;
    s := s + kp[i].kp_comm;
    outln(s);
  end;
end.
