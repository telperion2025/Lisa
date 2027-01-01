{ ed.pas - the line editor.

  Addresses: n . $ +n -n /re/ ?re? 'x, joined with , or ; (and % for
  1,$). Commands: a i c d j k l m n p t = s/re/new/[g] g/re/cmd
  v/re/cmd e f r w W q Q u, and !cmd. In s, & stands for what matched
  and \n for a newline is not supported. Errors print ? (h explains the
  last one, H keeps explaining). -s and -p prompt as in ed(1).

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program ed;

{$mode objfpc}{$H-}{$R-}

uses cunix, cregex;

type
  { As in vi, each line is a piece of heap just as large as its text. }
  PLine = ^ShortString;

var
  lines: array of PLine;   { lines[1..nlines] }
  nlines, cur: LongInt;         { cur is the current line, "." in an address }
  { The k command remembers the pointer rather than the number, so that a mark
    stays with its line when others come and go. }
  marks: array['a'..'z'] of PLine;
  fname: ShortString;                   { the remembered file name }
  dirty: Boolean;                       { changed since it was written }
  lasterr: ShortString;                 { what h explains }
  verbose: Boolean;                     { set by H: explain at once }
  prompt: ShortString;
  silent: Boolean;                      { -s: no byte counts }
  { The last pattern, for an empty one, and whether there is any. }
  lastre: TRegex;
  havere: Boolean;
  lastrepl: ShortString;                { the last new text, for s/re/%/ }
  { Commands and text both come from here. }
  inp: TLineReader;
  qwarned: Boolean;  { the user has been told once that changes would be lost }
  { undo: the whole buffer before the last change }
  ulines: array of PLine;
  unlines, ucur: LongInt;
  uvalid: Boolean;

{ ed answers every mistake with a question mark. }
procedure err(const why: ShortString);
begin
  lasterr := why;
  outln('?');
  if verbose then outln(why);
end;

function newline(const s: ShortString): PLine;
begin
  Result := GetMem(Length(s) + 1);
  if Result = nil then
  begin
    { out of memory anywhere but a read: say so, rather than runtime
      error 203 }
    outln('?');
    flushout;
    errputs('ed: out of memory' + #10);
    _exit(2);
  end;
  Move(s, Result^, Length(s) + 1);
end;

{ Copies all the lines, and gives the older copy back to the heap. }
procedure saveundo;
var i: LongInt;
begin
  for i := 1 to unlines do FreeMem(ulines[i]);
  SetLength(ulines, nlines + 1);
  for i := 1 to nlines do ulines[i] := newline(lines[i]^);
  unlines := nlines;
  ucur := cur;
  uvalid := True;
end;

{ Buffer and copy change places, so that a second u undoes the first. }
procedure undo;
var t: array of PLine; tn, tc: LongInt;
begin
  if not uvalid then begin err('nothing to undo'); Exit; end;
  t := lines; tn := nlines; tc := cur;
  lines := ulines; nlines := unlines; cur := ucur;
  ulines := t; unlines := tn; ucur := tc;
  dirty := True;
end;

{ Puts a line that is on the heap already into the table, after the given one.
  The table doubles when it is full. }
procedure insertp(after: LongInt; p: PLine);
var i: LongInt;
begin
  if nlines + 2 > Length(lines) then SetLength(lines, Length(lines) * 2 + 16);
  for i := nlines downto after + 1 do lines[i + 1] := lines[i];
  lines[after + 1] := p;
  Inc(nlines);
end;

procedure insertat(after: LongInt; const s: ShortString);
begin
  insertp(after, newline(s));
end;

{ Takes the lines a to b out and frees them. }
procedure deletelines(a, b: LongInt);
var i, n: LongInt;
begin
  n := b - a + 1;
  for i := a to b do FreeMem(lines[i]);
  for i := b + 1 to nlines do lines[i - n] := lines[i];
  Dec(nlines, n);
end;

procedure setline(i: LongInt; const s: ShortString);
begin
  FreeMem(lines[i]);
  lines[i] := newline(s);
end;

{ Reads a file in after a line. Returns the number of bytes, or -1 when it
  failed. The last line read becomes the current one. }
function readfile(const name: ShortString; after: LongInt; quiet: Boolean): LongInt;
var fd: LongInt; r: TLineReader; s: ShortString; bytes, first: LongInt; p: PLine;
begin
  Result := -1;
  fd := fdopen(name, O_RDONLY);
  if fd < 0 then
  begin
    err('cannot open ' + name);
    Exit;
  end;
  lrinit(r, fd);
  bytes := 0;
  first := after;
  while lrread(r, s) do
  begin
    { a file too big for memory is not read at all (a part of it, written
      back, would lose the rest); it used to stop ed with runtime error 203 }
    p := GetMem(Length(s) + 1);
    if p = nil then
    begin
      fdclose(fd);
      if after > first then deletelines(first + 1, after);
      err('out of memory: ' + name + ' not read');
      Exit;
    end;
    Move(s, p^, Length(s) + 1);
    insertp(after, p);
    Inc(after);
    Inc(bytes, Length(s) + 1);
  end;
  fdclose(fd);
  cur := after;
  if not silent and not quiet then outln(itoa(bytes));
  Result := bytes;
end;

{ Writes the lines a to b, by way of a buffer of 1024 characters. }
function writefile(const name: ShortString; a, b: LongInt; append: Boolean): Boolean;
var fd, i, bytes, flags: LongInt; buf: array[0..1023] of Char; n: LongInt; s: ShortString;
begin
  Result := False;
  if append then flags := O_WRONLY or O_CREAT or O_APPEND
  else flags := O_WRONLY or O_CREAT or O_TRUNC;
  fd := fdopen(name, flags, 438);
  if fd < 0 then begin err('cannot write ' + name); Exit; end;
  bytes := 0;
  n := 0;
  if a > 0 then
    for i := a to b do
    begin
      s := lines[i]^ + #10;
      if n + Length(s) > SizeOf(buf) then begin fdwrite(fd, buf, n); n := 0; end;
      Move(s[1], buf[n], Length(s));
      Inc(n, Length(s));
      Inc(bytes, Length(s));
    end;
  if n > 0 then fdwrite(fd, buf, n);
  fdclose(fd);
  if not silent then outln(itoa(bytes));
  Result := True;
end;

{ ---- addresses ---- }

var
  { The command being taken apart, and the place in it. #0 stands for its end. }
  cmd: ShortString;
  cp: LongInt;

function peekc: Char;
begin
  if cp <= Length(cmd) then Result := cmd[cp] else Result := #0;
end;

procedure skipsp;
begin
  while peekc = ' ' do Inc(cp);
end;

function getnum(var n: LongInt): Boolean;
begin
  Result := peekc in ['0'..'9'];
  n := 0;
  while peekc in ['0'..'9'] do
  begin
    n := n * 10 + Ord(peekc) - Ord('0');
    Inc(cp);
  end;
end;

{ the pattern between delimiters d, from cp; empty means the last one }
{ A delimiter with a backslash in front is part of the pattern. }
function getpat(d: Char; var pat: ShortString): Boolean;
begin
  pat := '';
  while (cp <= Length(cmd)) and (cmd[cp] <> d) do
  begin
    if (cmd[cp] = '\') and (cp < Length(cmd)) then
    begin
      if cmd[cp + 1] = d then begin pat := pat + d; Inc(cp, 2); Continue; end;
      { Every other backslash is left for recomp to deal with. }
      pat := pat + '\';
      Inc(cp);
    end;
    pat := pat + cmd[cp];
    Inc(cp);
  end;
  if cp <= Length(cmd) then Inc(cp);
  Result := True;
end;

{ Makes pat the current pattern. False, with a message, when it is wrong or
  there is none. }
function usepat(const pat: ShortString): Boolean;
begin
  if pat = '' then
  begin
    if not havere then begin err('no previous pattern'); Exit(False); end;
    Exit(True);
  end;
  if not recomp(pat, False, lastre) then begin err('bad pattern'); Exit(False); end;
  havere := True;
  Result := True;
end;

{ The next line that fits, or the one before, going round the end. The line we
  are on is tried last. -1 when there is none. }
function search(fwd: Boolean): LongInt;
var i, k, s, e: LongInt;
begin
  i := cur;
  for k := 1 to nlines do
  begin
    if fwd then begin Inc(i); if i > nlines then i := 1; end
    else begin Dec(i); if i < 1 then i := nlines; end;
    if rexec(lastre, lines[i]^, 1, s, e) then Exit(i);
  end;
  Result := -1;
end;

{ one address; -1 none given, -2 error }
function getaddr: LongInt;
var n, d: LongInt; c: Char; pat: ShortString; any: Boolean;
begin
  skipsp;
  Result := -1;
  any := False;
  c := peekc;
  case c of
    '.': begin Inc(cp); Result := cur; any := True; end;
    '$': begin Inc(cp); Result := nlines; any := True; end;
    '0'..'9': begin getnum(Result); any := True; end;
    '''':
      begin
        Inc(cp);
        c := peekc;
        Inc(cp);
        if not (c in ['a'..'z']) or (marks[c] = nil) then begin err('bad mark'); Exit(-2); end;
        Result := -2;
        { Find where the marked line is now. }
        for n := 1 to nlines do if lines[n] = marks[c] then Result := n;
        if Result = -2 then begin err('mark gone'); Exit; end;
        any := True;
      end;
    '/', '?':
      begin
        Inc(cp);
        getpat(c, pat);
        if not usepat(pat) then Exit(-2);
        Result := search(c = '/');
        if Result < 0 then begin err('no match'); Exit(-2); end;
        any := True;
      end;
  end;
  { Any number of them in a row; without a number each means one. With nothing
    in front they start from the current line. }
  { + and - offsets }
  while peekc in ['+', '-', '^'] do
  begin
    c := peekc;
    Inc(cp);
    if not getnum(d) then d := 1;
    if not any then begin Result := cur; any := True; end;
    if c = '+' then Inc(Result, d) else Dec(Result, d);
  end;
end;

{ ---- commands ---- }

{ Prints lines, with their numbers if num is set. list (the l command) shows
  what cannot be seen: control characters in octal, and a $ at the end. }
procedure printlines(a, b: LongInt; num, list: Boolean);
var i, k: LongInt; s, o: ShortString;
begin
  for i := a to b do
  begin
    s := lines[i]^;
    if list then
    begin
      o := '';
      for k := 1 to Length(s) do
        if s[k] = #9 then o := o + '\t'
        else if (s[k] < ' ') or (s[k] > '~') then
          o := o + '\' + Chr(48 + (Ord(s[k]) shr 6) and 7) + Chr(48 + (Ord(s[k]) shr 3) and 7) + Chr(48 + Ord(s[k]) and 7)
        else if s[k] = '\' then o := o + '\\'
        else o := o + s[k];
      s := o + '$';
    end;
    if num then out(itoa(i) + #9);
    outln(s);
  end;
  cur := b;
end;

{ Reads lines of text and puts them in, up to a line with only a dot. }
procedure appendtext(after: LongInt);
var s: ShortString;
begin
  while lrread(inp, s) do
  begin
    if s = '.' then Break;
    insertat(after, s);
    Inc(after);
    dirty := True;
  end;
  cur := after;
end;

{ The s command on the lines a to b. rest is what follows the s. }
function substitute(a, b: LongInt; const rest: ShortString): Boolean;
var d: Char; i, k, s, e, from, count: LongInt; pat, repl, line, res, flags: ShortString;
    glob, pr: Boolean;
begin
  Result := False;
  if rest = '' then begin err('bad substitute'); Exit; end;
  d := rest[1];
  cmd := rest; cp := 2;
  getpat(d, pat);
  if not usepat(pat) then Exit;
  repl := '';
  { The new text is copied until the delimiter. #1 marks a character that had
    a backslash, so that & then means just an ampersand. }
  while (cp <= Length(cmd)) and (cmd[cp] <> d) do
  begin
    if (cmd[cp] = '\') and (cp < Length(cmd)) then
    begin
      repl := repl + #1 + cmd[cp + 1];    { escaped: literal }
      Inc(cp, 2);
      Continue;
    end;
    repl := repl + cmd[cp];
    Inc(cp);
  end;
  { A single % stands for the new text of the last time. }
  if (repl = '%') then repl := lastrepl else lastrepl := repl;
  if cp <= Length(cmd) then Inc(cp);
  { What follows: g for every match in the line, p to print it. }
  flags := Copy(cmd, cp, 255);
  glob := Pos('g', flags) > 0;
  pr := Pos('p', flags) > 0;
  count := 0;
  for i := a to b do
  begin
    line := lines[i]^;
    res := '';
    from := 1;
    k := 0;
    { Builds the new line in res: what is before the match, then the new text.
      k at -1 says that something was replaced. }
    while (from <= Length(line) + 1) and rexec(lastre, line, from, s, e) do
    begin
      res := res + Copy(line, from, s - from);
      k := 1;
      while k <= Length(repl) do
      begin
        if repl[k] = #1 then begin res := res + repl[k + 1]; Inc(k, 2); Continue; end;
        if repl[k] = '&' then res := res + Copy(line, s, e - s)
        else res := res + repl[k];
        Inc(k);
      end;
      { An empty match: go over one character, or this would never end. }
      if e = s then
      begin
        if s <= Length(line) then res := res + line[s];
        from := s + 1;
      end
      else from := e;
      Inc(count);
      k := -1;
      if not glob then Break;
    end;
    if k = -1 then
    begin
      if from <= Length(line) then res := res + Copy(line, from, 255);
      setline(i, res);
      cur := i;
      dirty := True;
    end;
  end;
  if count = 0 then begin err('no match'); Exit; end;
  if pr then printlines(cur, cur, False, False);
  Result := True;
end;

function docmd(const line: ShortString; global: Boolean): Boolean; forward;

{ g and v: first marks every line that fits (or does not), and then runs the
  command on each. The marks are pointers, since the commands may move or
  delete lines. }
function doglobal(a, b: LongInt; invert: Boolean; const rest: ShortString): Boolean;
var d: Char; pat, gcmd: ShortString; i, j, s, e: LongInt; marked: array of PLine; n: LongInt;
begin
  Result := False;
  if rest = '' then begin err('bad global'); Exit; end;
  d := rest[1];
  cmd := rest; cp := 2;
  getpat(d, pat);
  if not usepat(pat) then Exit;
  gcmd := Copy(cmd, cp, 255);
  if gcmd = '' then gcmd := 'p';
  n := 0;
  SetLength(marked, b - a + 1);
  for i := a to b do
    if rexec(lastre, lines[i]^, 1, s, e) <> invert then
    begin
      marked[n] := lines[i];
      Inc(n);
    end;
  for j := 0 to n - 1 do
  begin
    cur := 0;
    { Is the line still there? }
    for i := 1 to nlines do if lines[i] = marked[j] then cur := i;
    if cur = 0 then Continue;
    if not docmd(gcmd, True) then Exit;
  end;
  Result := True;
end;

{ Runs a command with sh and prints an exclamation mark after it. }
procedure shell(const c: ShortString);
var pid, st: LongInt; av: array[0..3] of PChar; b: array[0..255] of Char;
begin
  flushout;
  pid := fork;
  if pid = 0 then
  begin
    av[0] := 'sh'; av[1] := '-c'; av[2] := cstr(c, b); av[3] := nil;
    execv('/bin/sh', @av[0]);
    _exit(127);
  end;
  if pid > 0 then waitpid(pid, st, 0);
  outln('!');
end;

{ Carries out one command line. False when it failed, which also ends a g.
  global: it comes from a g, which has saved the undo copy already. }
function docmd(const line: ShortString; global: Boolean): Boolean;
var a, b, n, t, i: LongInt; c: Char; rest, s: ShortString; given: LongInt;
    moved: array of PLine;
begin
  Result := False;
  cmd := line;
  cp := 1;
  given := 0;
  skipsp;
  { % is short for 1,$. }
  if peekc = '%' then
  begin
    Inc(cp);
    a := 1; b := nlines; given := 2;
  end
  else
  begin
    { One address, or several with commas or semicolons, of which the last two
      count. A semicolon also makes the first one the current line. }
    b := getaddr;
    if b = -2 then Exit;
    a := b;
    if b >= 0 then given := 1;
    while peekc in [',', ';'] do
    begin
      c := peekc;
      Inc(cp);
      { Nothing before the comma means from the first line, and nothing before
        the semicolon from the current one. }
      if given = 0 then begin a := 1; b := nlines; if c = ';' then a := cur; end
      else a := b;
      if c = ';' then cur := a;
      n := getaddr;
      if n = -2 then Exit;
      if n >= 0 then b := n
      else if given = 0 then begin { , alone = 1,$ } end
      else b := a;
      given := 2;
    end;
  end;
  skipsp;
  c := peekc;
  if c <> #0 then Inc(cp);
  rest := Copy(cmd, cp, 255);
  { defaults }
  { Without addresses each command has its own lines: the whole buffer to
    write, two lines to join, the next line for a plain return, and otherwise
    the current one. }
  if given = 0 then
  begin
    case c of
      'w', 'W', 'g', 'v': begin a := 1; b := nlines; end;
      'j': begin a := cur; b := cur + 1; end;
      #0: begin a := cur + 1; b := a; end;
    else begin a := cur; b := cur; end;
    end;
  end;
  if (a < 0) or (b > nlines) or (a > b) then
  begin
    { Line 0 is good for putting something before the first line, and an empty
      buffer must not get in the way of writing or quitting. }
    if not ((c in ['a', 'r', 'i', '=']) and (b = 0)) and not ((c in ['w', 'W', 'g', 'v', 'q', 'Q', 'e', 'f', 'u', '!']) and (nlines = 0)) then
    begin
      err('bad address');
      Exit;
    end;
  end;
  case c of
    #0:
      begin
        if (b < 1) or (b > nlines) then begin err('bad address'); Exit; end;
        printlines(b, b, False, False);
      end;
    'p', 'n', 'l':
      begin
        if a < 1 then begin err('bad address'); Exit; end;
        printlines(a, b, c = 'n', c = 'l');
      end;
    '=': outln(itoa(b));
    'a': begin saveundo; appendtext(b); end;
    'i':
      begin
        { Before a line is after the one in front of it. }
        saveundo;
        if b > 0 then appendtext(b - 1) else appendtext(0);
      end;
    'c':
      begin
        if a < 1 then begin err('bad address'); Exit; end;
        saveundo;
        deletelines(a, b);
        appendtext(a - 1);
        dirty := True;
      end;
    'd':
      begin
        if a < 1 then begin err('bad address'); Exit; end;
        saveundo;
        deletelines(a, b);
        if a <= nlines then cur := a else cur := nlines;
        dirty := True;
      end;
    'j':
      if b > a then
      begin
        saveundo;
        s := '';
        for i := a to b do s := s + lines[i]^;
        deletelines(a + 1, b);
        setline(a, s);
        cur := a;
        dirty := True;
      end;
    'k':
      begin
        if (rest = '') or not (rest[1] in ['a'..'z']) or (b < 1) then begin err('bad mark'); Exit; end;
        { The mark is the pointer to the line. }
        marks[rest[1]] := lines[b];
      end;
    { Move and copy take one more address, the line to put them after. }
    'm', 't':
      begin
        cmd := rest; cp := 1;
        t := getaddr;
        if (t < 0) or (t > nlines) or (a < 1) then begin err('bad destination'); Exit; end;
        { Lines cannot be moved into themselves. }
        if (c = 'm') and (t >= a) and (t < b) then begin err('bad destination'); Exit; end;
        saveundo;
        SetLength(moved, b - a + 1);
        for i := a to b do moved[i - a] := lines[i];
        if c = 't' then
        begin
          for i := 0 to b - a do insertat(t + i, moved[i]^);
          cur := t + b - a + 1;
        end
        else
        begin
          { take them out (without freeing), then put them back after t }
          for i := b + 1 to nlines do lines[i - (b - a + 1)] := lines[i];
          Dec(nlines, b - a + 1);
          if t > b then Dec(t, b - a + 1);
          if nlines + (b - a + 1) + 1 > Length(lines) then SetLength(lines, nlines + (b - a + 1) + 16);
          for i := nlines downto t + 1 do lines[i + (b - a + 1)] := lines[i];
          for i := 0 to b - a do lines[t + 1 + i] := moved[i];
          Inc(nlines, b - a + 1);
          cur := t + b - a + 1;
        end;
        dirty := True;
      end;
    's':
      begin
        if a < 1 then begin err('bad address'); Exit; end;
        if not global then saveundo;
        if not substitute(a, b, rest) then Exit;
      end;
    'g', 'v':
      begin
        if global then begin err('nested global'); Exit; end;
        if nlines = 0 then Exit(True);
        saveundo;
        if not doglobal(a, b, c = 'v', rest) then Exit;
      end;
    'u': undo;
    { rest begins with the blank after the command, so the name starts at its
      second character. }
    'f':
      begin
        s := Copy(rest, 2, 255);
        if s <> '' then fname := s;
        outln(fname);
      end;
    'e', 'E':
      begin
        { The first try only warns; the second goes through. }
        if dirty and (c = 'e') and not qwarned then
        begin
          qwarned := True;
          err('buffer changed');
          Exit;
        end;
        s := Copy(rest, 2, 255);
        if s = '' then s := fname;
        if s = '' then begin err('no file name'); Exit; end;
        { The new file takes the place of the buffer. }
        if nlines > 0 then deletelines(1, nlines);
        fname := s;
        cur := 0;
        readfile(s, 0, False);
        dirty := False;
        uvalid := False;
      end;
    'r':
      begin
        s := Copy(rest, 2, 255);
        if s = '' then s := fname;
        if s = '' then begin err('no file name'); Exit; end;
        saveundo;
        if readfile(s, b, False) > 0 then dirty := True;
      end;
    'w', 'W':
      begin
        s := rest;
        if (s <> '') and (s[1] = 'q') then Delete(s, 1, 1);
        s := Copy(s, 2, 255);
        if s = '' then s := fname;
        if s = '' then begin err('no file name'); Exit; end;
        if fname = '' then fname := s;
        if not writefile(s, a, b, c = 'W') then Exit;
        { Only when everything was written is the buffer safe. }
        if (a <= 1) and (b = nlines) then dirty := False;
        if (rest <> '') and (rest[1] = 'q') then begin flushout; Halt(0); end;
      end;
    'q', 'Q':
      begin
        if dirty and (c = 'q') and not qwarned then
        begin
          qwarned := True;
          err('buffer changed');
          Exit;
        end;
        flushout;
        Halt(0);
      end;
    'h': if lasterr <> '' then outln(lasterr);
    'H':
      begin
        verbose := not verbose;
        if verbose and (lasterr <> '') then outln(lasterr);
      end;
    'P': if prompt = '' then prompt := '*' else prompt := '';
    '!': shell(rest);
  else
    begin
      err('unknown command');
      Exit;
    end;
  end;
  { Any other command takes the warning back. }
  if c <> 'q' then qwarned := False;
  Result := True;
end;

var s: ShortString; i: LongInt;
begin
  ReturnNilIfGrowHeapFails := True;   { GetMem gives nil when the heap is full }
  SetLength(lines, 64);
  nlines := 0;
  cur := 0;
  dirty := False;
  verbose := False;
  prompt := '';
  silent := False;
  i := 1;
  while (i <= ParamCount) and (Copy(ParamStr(i), 1, 1) = '-') do
  begin
    if ParamStr(i) = '-s' then silent := True
    else if ParamStr(i) = '-p' then begin prompt := ParamStr(i + 1); Inc(i); end
    else if ParamStr(i) = '-' then silent := True;
    Inc(i);
  end;
  if i <= ParamCount then
  begin
    { A file that is not there yet is no mistake: its name is kept for w. }
    fname := ParamStr(i);
    if access(fname, F_OK) = 0 then readfile(fname, 0, False)
    else if not silent then outln('?' + fname);
  end;
  lrinit(inp, 0);
  while True do
  begin
    if prompt <> '' then out(prompt);
    flushout;
    { The end of the input is like q. }
    if not lrread(inp, s) then
    begin
      if dirty and not qwarned then
      begin
        qwarned := True;
        err('buffer changed');
        Continue;
      end;
      Break;
    end;
    docmd(s, False);
  end;
  flushout;
end.
