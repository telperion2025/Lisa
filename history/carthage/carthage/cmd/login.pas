{ login.pas - sign a user on: ask for the password (if the account has
  one), then become the user, go to the home directory, show
  /etc/motd and run the shell as a login shell (argv[0] "-sh").
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program login;
{$mode objfpc}{$H-}
uses cunix, cpwd;

{ Reads a line without showing it. ECHONL is off as well, so the line feed is
  printed here afterwards. }
function readpass(const prompt: ShortString): ShortString;
var t, o: TTermios; c: Char; have: Boolean;
begin
  fdputs(1, prompt);
  { Input that is not a terminal is just read. }
  have := tcgetattr(0, t) >= 0;
  o := t;
  if have then
  begin
    t.c_lflag := t.c_lflag and not (ECHO or ECHOE or ECHOK or ECHONL);
    tcsetattr(0, TCSAFLUSH, t);
  end;
  Result := '';
  { The descriptor is read one character at a time, because the shell that
    comes later must find what follows the line. }
  while (fdread(0, c, 1) = 1) and (c <> #10) do
    if Length(Result) < 63 then Result := Result + c;
  { Throw away what was typed ahead, and show characters again. }
  if have then tcsetattr(0, TCSAFLUSH, o);
  fdputs(1, #10);
end;

{ The message of the day. }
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

{ av and b0 hold the shell's one argument, its own name. }
var pw: TPasswd; name, pass, sh: ShortString; tries: LongInt; ok: Boolean;
    av: array[0..2] of PChar; b0: array[0..63] of Char;
begin
  { getty has asked for the name and gives it as the argument. }
  name := ParamStr(1);
  tries := 0;
  repeat
    { Asked for here after a wrong password. It goes through readpass, so the
      name does not show either. }
    if name = '' then
    begin
      fdputs(1, 'login: ');
      name := readpass('');
    end;
    ok := getpwnam(name, pw);
    { Ask for a password even when there is no such user, so that the answer
      does not tell which names exist. }
    if not ok or (pw.passwd <> '') then
    begin
      pass := readpass('Password:');
      ok := ok and pwcheck(pass, pw.passwd);
    end;
    { A star in the password field closes the account. }
    if ok and (pw.passwd = '*') then ok := False;
    if not ok then
    begin
      fdputs(1, 'Login incorrect' + #10);
      { Slows down guessing. }
      sleepsec(1);
      name := '';
      Inc(tries);
      { getty starts over, by way of init. }
      if tries >= 5 then _exit(1);
    end;
  until ok;
  { The name for the session, which getlogin returns. }
  setlogin(pw.name);
  { The group first: after setuid we are no longer allowed to. }
  if (setgid(pw.gid) < 0) or (setuid(pw.uid) < 0) then
  begin
    perror('login: setuid');
    _exit(1);
  end;
  { No home directory is no reason to keep somebody out. }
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
  { Only the superuser gets /sbin in the path. }
  if pw.uid = 0 then setenv('PATH', '/bin:/sbin:/usr/bin')
  else setenv('PATH', '/bin:/usr/bin');
  if getenv('TERM') = '' then setenv('TERM', 'vt100');
  showmotd;
  sh := pw.shell;
  { The minus sign in front tells the shell that it is a login shell, and
    should read the profile. }
  av[0] := cstr('-' + basename(sh), b0);
  av[1] := nil;
  execv(sh, @av[0]);
  { Only reached when there is no such shell. }
  perror('login: ' + sh);
  _exit(1);
end.
