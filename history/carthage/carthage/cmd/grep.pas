{ grep.pas - print the lines that match a pattern (cregex: ed's).
    -i ignore case  -v the lines that do not match  -n line numbers
    -c only a count  -l only the names of files that match
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program grep;
{$mode objfpc}{$H-}
uses cunix, cregex;
{ several files: put their names in front }
var re: TRegex; opti, optv, optn, optc, optl: Boolean; found: Boolean;
    many: Boolean;

{ Goes through one file. }
procedure search(fd: LongInt; const name: ShortString);
var r: TLineReader; line: ShortString; ln, cnt, s, e: LongInt; m: Boolean;
begin
  lrinit(r, fd);
  ln := 0;
  cnt := 0;
  while lrread(r, line) do
  begin
    Inc(ln);
    m := rexec(re, line, 1, s, e);
    { With -v, a line that matches is the one to leave out. }
    if m = optv then Continue;
    Inc(cnt);
    found := True;
    { -l: one match is enough. }
    if optl then begin outln(name); Exit; end;
    if optc then Continue;
    if many then out(name + ':');
    if optn then out(itoa(ln) + ':');
    outln(line);
  end;
  if optc then
  begin
    if many then out(name + ':');
    outln(itoa(cnt));
  end;
end;

var i, j, fd, status: LongInt; a: ShortString;
begin
  i := 1;
  { The options; they can be written together. }
  while (i <= ParamCount) and (Copy(ParamStr(i), 1, 1) = '-') and (Length(ParamStr(i)) > 1) do
  begin
    a := ParamStr(i);
    for j := 2 to Length(a) do
      case a[j] of
        'i': opti := True; 'v': optv := True; 'n': optn := True;
        'c': optc := True; 'l': optl := True;
      end;
    Inc(i);
  end;
  if i > ParamCount then begin errputs('usage: grep [-icnlv] pattern [file ...]' + #10); Halt(2); end;
  if not recomp(ParamStr(i), opti, re) then begin progerr('bad pattern'); Halt(2); end;
  Inc(i);
  { The exit code: 0 when something was found, 1 when not, 2 for an error. }
  found := False;
  status := 0;
  many := ParamCount - i + 1 > 1;
  { No files: the standard input. }
  if i > ParamCount then search(0, '(standard input)');
  for j := i to ParamCount do
  begin
    fd := fdopen(ParamStr(j), O_RDONLY);
    if fd < 0 then begin progerr(ParamStr(j) + ': ' + strerror(errno)); status := 2; Continue; end;
    search(fd, ParamStr(j));
    fdclose(fd);
  end;
  flushout;
  if status <> 0 then Halt(status);
  if found then Halt(0) else Halt(1);
end.
