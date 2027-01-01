{ reboot.pas - reboot, halt or power off: as reboot, halt or poweroff
  (the name it is run by), or reboot -h / -p. Syncs first; the superuser.
  The tidy way is to signal init (kill -USR1 1 powers off after asking
  every process to stop).
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program reboot_;
{$mode objfpc}{$H-}
uses cunix;
var how: LongInt; n: ShortString;
begin
  { The one program has three names in /sbin. }
  n := basename(ParamStr(0));
  how := RB_AUTOBOOT;
  if (n = 'halt') or (ParamStr(1) = '-h') then how := RB_HALT;
  if (n = 'poweroff') or (ParamStr(1) = '-p') then how := RB_POWEROFF;
  sync;
  { Only comes back when it was not allowed. }
  if reboot(how) < 0 then begin perror(n); Halt(1); end;
end.
