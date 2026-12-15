{ passwd.pas - change a password: passwd [user] (another user's only for
  the superuser). Installed set-user-id root, as it rewrites /etc/passwd.
  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program passwd;
{$mode objfpc}{$H-}
uses cunix, cpwd;

function readpass(const prompt: ShortString): ShortString;
var t, o: TTermios; c: Char;
begin
  fdputs(2, prompt);
  tcgetattr(0, t);
  o := t;
  t.c_lflag := t.c_lflag and not (ECHO or ECHOE or ECHOK);
  tcsetattr(0, TCSAFLUSH, t);
  Result := '';
  while (fdread(0, c, 1) = 1) and (c <> #10) do
    if Length(Result) < 63 then Result := Result + c;
  tcsetattr(0, TCSAFLUSH, o);
  fdputs(2, #10);
end;

const salts: string[64] = './0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';

var pw: TPasswd; name, old, p1, p2, salt, line, f, rest: ShortString;
    fd, out_, i: LongInt; r: TLineReader; t: LongInt;
begin
  if ParamCount >= 1 then name := ParamStr(1) else name := getlogin;
  if name = '' then name := username(getuid);
  if not getpwnam(name, pw) then begin progerr('unknown user ' + name); Halt(1); end;
  if (getuid <> 0) and (getuid <> pw.uid) then begin progerr('permission denied'); Halt(1); end;
  fdputs(2, 'Changing password for ' + name + '.' + #10);
  if (getuid <> 0) and (pw.passwd <> '') then
  begin
    old := readpass('Old password:');
    if not pwcheck(old, pw.passwd) then begin progerr('sorry'); Halt(1); end;
  end;
  p1 := readpass('New password:');
  p2 := readpass('Retype new password:');
  if p1 <> p2 then begin progerr('mismatch; password unchanged'); Halt(1); end;
  t := unixtime;
  salt := salts[(t and 63) + 1] + salts[((t shr 6) and 63) + 1];
  if p1 = '' then salt := '' else salt := pwhash(p1, salt);
  fd := fdopen('/etc/passwd', O_RDONLY);
  out_ := fdopen('/etc/ptmp', O_WRONLY or O_CREAT or O_EXCL, 420);
  if (fd < 0) or (out_ < 0) then begin progerr('password file busy or missing'); Halt(1); end;
  lrinit(r, fd);
  while lrread(r, line) do
  begin
    rest := line;
    f := splitfield(rest);
    if f = name then
    begin
      splitfield(rest);
      line := f + ':' + salt + ':' + rest;
    end;
    fdputs(out_, line + #10);
  end;
  fdclose(fd);
  fdclose(out_);
  if rename('/etc/ptmp', '/etc/passwd') < 0 then begin perror('passwd'); unlink('/etc/ptmp'); Halt(1); end;
  i := 0;
end.
