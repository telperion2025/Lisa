{ getty.pas - the login prompt on a terminal: init runs it as
  "getty ttyname" with the terminal open as its standard input and
  output. It prints the banner, reads a name and runs login.
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program getty;
{$mode objfpc}{$H-}
uses cunix;
{ The line is read here one character at a time, so that nothing typed after
  the name is swallowed. }
var name: ShortString; c: Char; n: LongInt; t: TTermios;
    av: array[0..3] of PChar; b0, b1: array[0..63] of Char;
begin
  { sane modes: canonical, echo, signals, CR to NL }
  if tcgetattr(0, t) >= 0 then
  begin
    { The last user may have left the terminal in any state. }
    t.c_iflag := ICRNL or IXON or BRKINT;
    t.c_oflag := OPOST or ONLCR;
    t.c_lflag := ICANON or ECHO or ECHOE or ECHOK or ISIG or IEXTEN or ECHOCTL;
    tcsetattr(0, TCSAFLUSH, t);
  end;
  while True do
  begin
    fdputs(1, #10 + 'Carthage 0.1 (' + hostname + ') (' + ParamStr(1) + ')' + #10#10 + 'login: ');
    name := '';
    repeat
      n := fdread(0, c, 1);
      { The line was hung up: end, and init starts a new getty. }
      if n <= 0 then _exit(0);
      if (c <> #10) and (c <> #13) and (Length(name) < 31) then name := name + c;
    until (c = #10) or (c = #13);
    { Blanks in front do not count, and an empty line asks again. }
    while (name <> '') and (name[1] = ' ') do Delete(name, 1, 1);
    if name <> '' then Break;
  end;
  av[0] := 'login';
  av[1] := cstr(name, b1);
  av[2] := nil;
  { login takes this process's place; init sees one child from the prompt
    until logout. }
  execv('/bin/login', @av[0]);
  perror('getty: /bin/login');
  { So that init does not start us over and over at full speed. }
  sleepsec(5);
  _exit(1);
end.
