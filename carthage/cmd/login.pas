{ login.pas - sign a user on: ask for the password (if the account has
  one), then become the user, go to the home directory, show
  /etc/motd and run the shell as a login shell (argv[0] "-sh").
  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program login;
{$mode objfpc}{$H-}
uses cunix, cpwd;

function readpass(const prompt: ShortString): ShortString;
var t, o: TTermios; c: Char; have: Boolean;
begin
  fdputs(1, prompt);
  have := tcgetattr(0, t) >= 0;
  o := t;
  if have then
  begin
    t.c_lflag := t.c_lflag and not (ECHO or ECHOE or ECHOK or ECHONL);
    tcsetattr(0, TCSAFLUSH, t);
  end;
  Result := '';
  while (fdread(0, c, 1) = 1) and (c <> #10) do
    if Length(Result) < 63 then Result := Result + c;
  if have then tcsetattr(0, TCSAFLUSH, o);
  fdputs(1, #10);
end;

procedure showmotd;
var fd, n: LongInt; buf: array[0..511] of Char;
begin
  fd := fdopen('/etc/motd', O_RDONLY);
  if fd < 0 then Exit;
  repeat
    n := fdread(fd, buf, SizeOf(buf));
    if n > 0 then fdwrite(1, buf, n);
  until n <= 0;
  fdclose(fd);
end;

var pw: TPasswd; name, pass, sh: ShortString; tries: LongInt; ok: Boolean;
    av: array[0..2] of PChar; b0: array[0..63] of Char;
begin
  name := ParamStr(1);
  tries := 0;
  repeat
    if name = '' then
    begin
      fdputs(1, 'login: ');
      name := readpass('');
    end;
    ok := getpwnam(name, pw);
    if not ok or (pw.passwd <> '') then
    begin
      pass := readpass('Password:');
      ok := ok and pwcheck(pass, pw.passwd);
    end;
    if ok and (pw.passwd = '*') then ok := False;
    if not ok then
    begin
      fdputs(1, 'Login incorrect' + #10);
      sleepsec(1);
      name := '';
      Inc(tries);
      if tries >= 5 then _exit(1);
    end;
  until ok;
  setlogin(pw.name);
  if (setgid(pw.gid) < 0) or (setuid(pw.uid) < 0) then
  begin
    perror('login: setuid');
    _exit(1);
  end;
  if chdir(pw.dir) < 0 then
  begin
    fdputs(1, 'No home directory ' + pw.dir + '; logging in with home = "/".' + #10);
    chdir('/');
    pw.dir := '/';
  end;
  setenv('HOME', pw.dir);
  setenv('USER', pw.name);
  setenv('LOGNAME', pw.name);
  setenv('SHELL', pw.shell);
  if pw.uid = 0 then setenv('PATH', '/bin:/sbin:/usr/bin')
  else setenv('PATH', '/bin:/usr/bin');
  if getenv('TERM') = '' then setenv('TERM', 'vt100');
  showmotd;
  sh := pw.shell;
  av[0] := cstr('-' + basename(sh), b0);
  av[1] := nil;
  execv(sh, @av[0]);
  perror('login: ' + sh);
  _exit(1);
end.
