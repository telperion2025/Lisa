{ touch.pas - make files that are not there, and mark the ones that are
  as changed now.
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program touch;
{$mode objfpc}{$H-}
uses cunix;
var i, fd, status: LongInt; c: Char; st: TStat;
begin
  status := 0;
  for i := 1 to ParamCount do
  begin
    if stat(ParamStr(i), st) >= 0 then
    begin
      { read a byte and write it back: the time changes, the file not }
      fd := fdopen(ParamStr(i), O_RDWR);
      if fd < 0 then begin progerr(ParamStr(i) + ': ' + strerror(errno)); status := 1; Continue; end;
      if (st.st_size > 0) and (fdread(fd, c, 1) = 1) then
      begin
        fdseek(fd, 0, SEEK_SET);
        fdwrite(fd, c, 1);
      end
      { An empty file has no byte to write back, but emptying it again sets
        the time too. }
      else if st.st_size = 0 then
      begin
        fdclose(fd);
        fd := fdopen(ParamStr(i), O_WRONLY or O_TRUNC);
      end;
      fdclose(fd);
    end
    else
    begin
      { 438 is octal 666, less the umask. }
      fd := fdopen(ParamStr(i), O_WRONLY or O_CREAT, 438);
      if fd < 0 then begin progerr(ParamStr(i) + ': ' + strerror(errno)); status := 1; Continue; end;
      fdclose(fd);
    end;
  end;
  Halt(status);
end.
