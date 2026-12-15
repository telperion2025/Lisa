{ vi.pas - a screen editor in the manner of vi, for a VT100 (the
  Carthage console is one) or a terminal on a serial port.

  Moving: h j k l and the arrow keys, w b e, 0 ^ $, G (with a count,
  that line), H M L, ^F ^B ^D ^U, /re and ?re then n N, % is not here.
  Changing: i a I A o O (insert until ESC; on the Lisa, Clear is ESC),
  x X r~ J, dd D cc C dw cw yy Y p P, u undoes the last change, . does
  it again for x dd p and the inserts.
  Colon commands: :w [file] :q :q! :wq :x :e file :r file :n (line) :$
  :s/re/new/[g] on the line (% for all), :set nu? no, :!cmd. ZZ writes
  and quits. Lines are kept whole (up to 255 characters); long lines
  are cut at the screen edge, not folded.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program vi;

{$mode objfpc}{$H-}{$R-}

uses cunix, cregex;

type
  PLine = ^ShortString;

var
  lines: array of PLine;
  nlines: LongInt;
  cy, cx: LongInt;          { line 1.., character 1.. (0 on an empty line) }
  top: LongInt;
  rows, cols, textrows: LongInt;
  shown: array[1..64] of ShortString;
  fname: ShortString;
  dirty: Boolean;
  msg: ShortString;
  yank: array of ShortString;
  nyank: LongInt;
  yanklines: Boolean;
  lastre: TRegex;
  havere, lastfwd: Boolean;
  quitting: Boolean;
  oldt: TTermios;
  { undo: the buffer before the last change }
  ulines: array of ShortString;
  unlines, ucy, ucx: LongInt;
  { repeat (.) }
  lastcmd: ShortString;
  lastins: ShortString;
  inbuf: array[0..63] of Char;
  inlen, inpos: LongInt;

{ ---- the terminal ---- }

function getkey: Char;
begin
  if inpos >= inlen then
  begin
    flushout;
    repeat
      inlen := fdread(0, inbuf, SizeOf(inbuf));
    until inlen > 0;
    inpos := 0;
  end;
  Result := inbuf[inpos];
  Inc(inpos);
end;

function keypending: Boolean;
begin
  Result := inpos < inlen;
end;

procedure moveto(r, c: LongInt);
begin
  out(#27'[' + itoa(r) + ';' + itoa(c) + 'H');
end;

procedure rawmode;
var t: TTermios;
begin
  tcgetattr(0, oldt);
  t := oldt;
  t.c_lflag := t.c_lflag and not (ICANON or ECHO or ECHOE or ECHOK or ISIG or IEXTEN);
  t.c_iflag := t.c_iflag and not (ICRNL or IXON);
  t.c_cc[VMIN] := 1;
  t.c_cc[VTIME] := 0;
  tcsetattr(0, TCSADRAIN, t);
end;

procedure cookedmode;
begin
  tcsetattr(0, TCSADRAIN, oldt);
end;

{ ---- the buffer ---- }

function newline(const s: ShortString): PLine;
begin
  Result := GetMem(Length(s) + 1);
  Move(s, Result^, Length(s) + 1);
end;

procedure setline(i: LongInt; const s: ShortString);
begin
  FreeMem(lines[i]);
  lines[i] := newline(s);
  dirty := True;
end;

procedure insline(after: LongInt; const s: ShortString);
var i: LongInt;
begin
  if nlines + 2 > Length(lines) then SetLength(lines, Length(lines) * 2 + 16);
  for i := nlines downto after + 1 do lines[i + 1] := lines[i];
  lines[after + 1] := newline(s);
  Inc(nlines);
  dirty := True;
end;

procedure delline(i: LongInt);
var k: LongInt;
begin
  FreeMem(lines[i]);
  for k := i to nlines - 1 do lines[k] := lines[k + 1];
  Dec(nlines);
  if nlines = 0 then
  begin
    lines[1] := newline('');
    nlines := 1;
  end;
  dirty := True;
end;

procedure saveundo;
var i: LongInt;
begin
  SetLength(ulines, nlines + 1);
  for i := 1 to nlines do ulines[i] := lines[i]^;
  unlines := nlines;
  ucy := cy;
  ucx := cx;
end;

procedure undo;
var t: array of ShortString; tn, i, ty, tx: LongInt;
begin
  if unlines = 0 then begin msg := 'Nothing to undo'; Exit; end;
  SetLength(t, nlines + 1);
  for i := 1 to nlines do t[i] := lines[i]^;
  tn := nlines; ty := cy; tx := cx;
  for i := 1 to nlines do FreeMem(lines[i]);
  if unlines + 1 > Length(lines) then SetLength(lines, unlines + 16);
  for i := 1 to unlines do lines[i] := newline(ulines[i]);
  nlines := unlines;
  cy := ucy; cx := ucx;
  ulines := t; unlines := tn; ucy := ty; ucx := tx;
  dirty := True;
end;

function cur: ShortString;
begin
  Result := lines[cy]^;
end;

function loadfile(const name: ShortString): Boolean;
var fd: LongInt; r: TLineReader; s: ShortString; i: LongInt;
begin
  for i := 1 to nlines do FreeMem(lines[i]);
  nlines := 0;
  fd := fdopen(name, O_RDONLY);
  Result := fd >= 0;
  if Result then
  begin
    lrinit(r, fd);
    while lrread(r, s) do insline(nlines, s);
    fdclose(fd);
    msg := '"' + name + '" ' + itoa(nlines) + ' lines';
  end
  else msg := '"' + name + '" [New file]';
  if nlines = 0 then insline(0, '');
  dirty := False;
  cy := 1; cx := 1; top := 1;
end;

function savefile(const name: ShortString): Boolean;
var fd, i, bytes, n: LongInt; buf: array[0..1023] of Char; s: ShortString;
begin
  fd := fdopen(name, O_WRONLY or O_CREAT or O_TRUNC, 438);
  if fd < 0 then
  begin
    msg := '"' + name + '" ' + strerror(errno);
    Exit(False);
  end;
  bytes := 0;
  n := 0;
  for i := 1 to nlines do
  begin
    s := lines[i]^ + #10;
    if n + Length(s) > SizeOf(buf) then begin fdwrite(fd, buf, n); n := 0; end;
    Move(s[1], buf[n], Length(s));
    Inc(n, Length(s));
    Inc(bytes, Length(s));
  end;
  if n > 0 then fdwrite(fd, buf, n);
  fdclose(fd);
  msg := '"' + name + '" ' + itoa(nlines) + ' lines, ' + itoa(bytes) + ' characters';
  dirty := False;
  Result := True;
end;

{ ---- the screen ---- }

function expand(const s: ShortString): ShortString;
var i: LongInt;
begin
  Result := '';
  for i := 1 to Length(s) do
  begin
    if s[i] = #9 then
      repeat Result := Result + ' ' until (Length(Result) mod 8 = 0) or (Length(Result) >= 255)
    else if s[i] < ' ' then Result := Result + '^' + Chr(Ord(s[i]) + 64)
    else Result := Result + s[i];
    if Length(Result) >= 255 then Break;
  end;
end;

function dispcol(const s: ShortString; x: LongInt): LongInt;
var i: LongInt;
begin
  Result := 0;
  for i := 1 to x - 1 do
    if i <= Length(s) then
    begin
      if s[i] = #9 then Result := (Result div 8 + 1) * 8
      else if s[i] < ' ' then Inc(Result, 2)
      else Inc(Result);
    end;
end;

procedure putrow(r: LongInt; const s: ShortString);
var t: ShortString;
begin
  t := Copy(s, 1, cols - 1);
  if shown[r] = t then Exit;
  moveto(r, 1);
  out(t);
  if Length(t) < Length(shown[r]) then out(#27'[K');
  shown[r] := t;
end;

procedure scrollto(newtop: LongInt);
var d, i: LongInt;
begin
  d := newtop - top;
  if d = 0 then Exit;
  if (d > 0) and (d < textrows div 2) then
  begin
    moveto(1, 1);
    out(#27'[' + itoa(d) + 'M');
    for i := 1 to rows - d do shown[i] := shown[i + d];
    for i := rows - d + 1 to rows do shown[i] := '';
  end
  else if (d < 0) and (-d < textrows div 2) then
  begin
    d := -d;
    moveto(1, 1);
    out(#27'[' + itoa(d) + 'L');
    for i := rows downto d + 1 do shown[i] := shown[i - d];
    for i := 1 to d do shown[i] := '';
    { the status line was pushed down off the screen: redraw it }
    shown[rows] := #0;
  end;
  top := newtop;
end;

procedure refresh;
var r, l, c: LongInt; st: ShortString;
begin
  if cy < 1 then cy := 1;
  if cy > nlines then cy := nlines;
  if cy < top then scrollto(cy)
  else if cy >= top + textrows then scrollto(cy - textrows + 1);
  for r := 1 to textrows do
  begin
    l := top + r - 1;
    if l <= nlines then putrow(r, expand(lines[l]^))
    else putrow(r, '~');
  end;
  st := msg;
  if st = '' then
  begin
    st := '"' + fname + '"';
    if dirty then st := st + ' [Modified]';
    st := st + ' line ' + itoa(cy) + ' of ' + itoa(nlines);
  end;
  putrow(rows, st);
  c := dispcol(cur, cx) + 1;
  if c > cols then c := cols;
  moveto(cy - top + 1, c);
end;

procedure redrawall;
var r: LongInt;
begin
  out(#27'[H'#27'[J');
  for r := 1 to rows do shown[r] := '';
end;

{ ---- the status line ---- }

function prompt(const p: ShortString): ShortString;
var c: Char;
begin
  Result := '';
  moveto(rows, 1);
  out(#27'[K' + p);
  shown[rows] := #0;
  while True do
  begin
    c := getkey;
    if (c = #13) or (c = #10) then Break;
    if c = #27 then begin Result := #27; Exit; end;
    if (c = #8) or (c = #127) then
    begin
      if Result = '' then begin Result := #27; Exit; end;
      SetLength(Result, Length(Result) - 1);
      out(#8' '#8);
      Continue;
    end;
    if Length(Result) < 200 then
    begin
      Result := Result + c;
      outc(c);
    end;
  end;
end;

function trimleft(const s: ShortString): ShortString;
var i: LongInt;
begin
  i := 1;
  while (i <= Length(s)) and (s[i] in [' ', #9]) do Inc(i);
  Result := Copy(s, i, 255);
end;

{ ---- moving ---- }

procedure clampx(insert: Boolean);
var l: LongInt;
begin
  l := Length(cur);
  if insert then
  begin
    if cx > l + 1 then cx := l + 1;
  end
  else if cx > l then cx := l;
  if cx < 1 then cx := 1;
end;

function isword(c: Char): Boolean;
begin
  Result := c in ['A'..'Z', 'a'..'z', '0'..'9', '_'];
end;

procedure wordfwd;
var s: ShortString;
begin
  s := cur;
  if cx <= Length(s) then
  begin
    if isword(s[cx]) then while (cx <= Length(s)) and isword(s[cx]) do Inc(cx)
    else if s[cx] <> ' ' then while (cx <= Length(s)) and not isword(s[cx]) and (s[cx] <> ' ') do Inc(cx);
  end;
  while (cx <= Length(s)) and (s[cx] in [' ', #9]) do Inc(cx);
  if (cx > Length(s)) and (cy < nlines) then
  begin
    Inc(cy);
    cx := 1;
    s := cur;
    while (cx <= Length(s)) and (s[cx] in [' ', #9]) do Inc(cx);
  end;
end;

procedure wordback;
var s: ShortString;
begin
  s := cur;
  if cx <= 1 then
  begin
    if cy > 1 then begin Dec(cy); cx := Length(cur); end;
    Exit;
  end;
  Dec(cx);
  while (cx > 1) and (s[cx] in [' ', #9]) do Dec(cx);
  if isword(s[cx]) then while (cx > 1) and isword(s[cx - 1]) do Dec(cx)
  else while (cx > 1) and not isword(s[cx - 1]) and not (s[cx - 1] in [' ', #9]) do Dec(cx);
end;

procedure wordend;
var s: ShortString;
begin
  s := cur;
  Inc(cx);
  while (cx <= Length(s)) and (s[cx] in [' ', #9]) do Inc(cx);
  if cx > Length(s) then begin cx := Length(s); Exit; end;
  if isword(s[cx]) then while (cx < Length(s)) and isword(s[cx + 1]) do Inc(cx)
  else while (cx < Length(s)) and not isword(s[cx + 1]) and not (s[cx + 1] in [' ', #9]) do Inc(cx);
end;

procedure find(fwd: Boolean);
var i, k, s, e: LongInt; from: LongInt;
begin
  if not havere then begin msg := 'No previous pattern'; Exit; end;
  i := cy;
  if fwd and rexec(lastre, lines[cy]^, cx + 1, s, e) then begin cx := s; Exit; end;
  for k := 1 to nlines do
  begin
    if fwd then begin Inc(i); if i > nlines then i := 1; end
    else begin Dec(i); if i < 1 then i := nlines; end;
    from := 1;
    if rexec(lastre, lines[i]^, from, s, e) then
    begin
      if not fwd then
        { the last match on the line }
        while rexec(lastre, lines[i]^, s + 1, from, e) do s := from;
      cy := i;
      cx := s;
      Exit;
    end;
  end;
  msg := 'Pattern not found';
end;

{ ---- changing ---- }

{ insert mode: returns the text typed, for . }
function insertmode: ShortString;
var c: Char; s: ShortString;
begin
  Result := '';
  msg := '-- INSERT --';
  while True do
  begin
    refresh;
    c := getkey;
    case c of
      #27: Break;
      #13, #10:
        begin
          s := cur;
          setline(cy, Copy(s, 1, cx - 1));
          insline(cy, Copy(s, cx, 255));
          Inc(cy);
          cx := 1;
          Result := Result + #10;
        end;
      #8, #127:
        if cx > 1 then
        begin
          s := cur;
          Delete(s, cx - 1, 1);
          setline(cy, s);
          Dec(cx);
          if Result <> '' then SetLength(Result, Length(Result) - 1);
        end;
      #22: { ^V: the next character as it is }
        begin
          c := getkey;
          s := cur;
          Insert(c, s, cx);
          setline(cy, s);
          Inc(cx);
          Result := Result + c;
        end;
    else
      if (c >= ' ') or (c = #9) then
      begin
        s := cur;
        if Length(s) < 255 then
        begin
          Insert(c, s, cx);
          setline(cy, s);
          Inc(cx);
          Result := Result + c;
        end;
      end;
    end;
  end;
  msg := '';
  if cx > 1 then Dec(cx);
  clampx(False);
end;

procedure typetext(const t: ShortString);
var i: LongInt; s: ShortString;
begin
  for i := 1 to Length(t) do
  begin
    s := cur;
    if t[i] = #10 then
    begin
      setline(cy, Copy(s, 1, cx - 1));
      insline(cy, Copy(s, cx, 255));
      Inc(cy);
      cx := 1;
    end
    else
    begin
      Insert(t[i], s, cx);
      setline(cy, s);
      Inc(cx);
    end;
  end;
  if cx > 1 then Dec(cx);
end;

procedure yanklinesn(n: LongInt);
var i: LongInt;
begin
  if cy + n - 1 > nlines then n := nlines - cy + 1;
  SetLength(yank, n);
  for i := 0 to n - 1 do yank[i] := lines[cy + i]^;
  nyank := n;
  yanklines := True;
end;

procedure deletelinesn(n: LongInt);
var i: LongInt;
begin
  yanklinesn(n);
  for i := 1 to nyank do delline(cy);
  if cy > nlines then cy := nlines;
  cx := 1;
  if n > 2 then msg := itoa(n) + ' fewer lines';
end;

procedure put(after: Boolean);
var i: LongInt; s: ShortString;
begin
  if nyank = 0 then Exit;
  if yanklines then
  begin
    if after then
    begin
      for i := 0 to nyank - 1 do insline(cy + i, yank[i]);
      Inc(cy);
    end
    else
      for i := 0 to nyank - 1 do insline(cy - 1 + i, yank[i]);
    cx := 1;
  end
  else
  begin
    s := cur;
    if after and (Length(s) > 0) then Inc(cx);
    Insert(yank[0], s, cx);
    setline(cy, s);
    Inc(cx, Length(yank[0]) - 1);
  end;
end;

{ delete from cx to (not including) the motion's end on this line }
function cutto(e: LongInt): ShortString;
var s: ShortString;
begin
  s := cur;
  if e < cx then begin Result := ''; Exit; end;
  Result := Copy(s, cx, e - cx);
  Delete(s, cx, e - cx);
  setline(cy, s);
  SetLength(yank, 1);
  yank[0] := Result;
  nyank := 1;
  yanklines := False;
end;

function wordendpos(change: Boolean): LongInt;
var s: ShortString; x: LongInt;
begin
  s := cur;
  x := cx;
  if x > Length(s) then Exit(x);
  if isword(s[x]) then while (x <= Length(s)) and isword(s[x]) do Inc(x)
  else if not (s[x] in [' ', #9]) then
    while (x <= Length(s)) and not isword(s[x]) and not (s[x] in [' ', #9]) do Inc(x);
  if not change then while (x <= Length(s)) and (s[x] in [' ', #9]) do Inc(x);
  Result := x;
end;

{ ---- colon commands ---- }

procedure substitute(a, b: LongInt; const rest: ShortString);
var d: Char; i, k, s, e, from, count: LongInt; pat, repl, line, res: ShortString; glob, any: Boolean;
begin
  if rest = '' then Exit;
  d := rest[1];
  i := 2;
  pat := '';
  while (i <= Length(rest)) and (rest[i] <> d) do begin pat := pat + rest[i]; Inc(i); end;
  Inc(i);
  repl := '';
  while (i <= Length(rest)) and (rest[i] <> d) do begin repl := repl + rest[i]; Inc(i); end;
  Inc(i);
  glob := Pos('g', Copy(rest, i, 255)) > 0;
  if pat <> '' then
  begin
    if not recomp(pat, False, lastre) then begin msg := 'Bad pattern'; Exit; end;
    havere := True;
  end;
  if not havere then begin msg := 'No previous pattern'; Exit; end;
  saveundo;
  count := 0;
  for i := a to b do
  begin
    line := lines[i]^;
    res := '';
    from := 1;
    any := False;
    while (from <= Length(line) + 1) and rexec(lastre, line, from, s, e) do
    begin
      res := res + Copy(line, from, s - from);
      for k := 1 to Length(repl) do
        if repl[k] = '&' then res := res + Copy(line, s, e - s) else res := res + repl[k];
      if e = s then
      begin
        if s <= Length(line) then res := res + line[s];
        from := s + 1;
      end
      else from := e;
      any := True;
      Inc(count);
      if not glob then Break;
    end;
    if any then
    begin
      if from <= Length(line) then res := res + Copy(line, from, 255);
      setline(i, res);
      cy := i;
    end;
  end;
  if count = 0 then msg := 'Substitute pattern match failed'
  else msg := itoa(count) + ' substitutions';
  cx := 1;
end;

procedure shellcmd(const c: ShortString);
var pid, st: LongInt; av: array[0..3] of PChar; b: array[0..255] of Char;
begin
  moveto(rows, 1);
  out(#10);
  flushout;
  cookedmode;
  pid := fork;
  if pid = 0 then
  begin
    av[0] := 'sh'; av[1] := '-c'; av[2] := cstr(c, b); av[3] := nil;
    execv('/bin/sh', @av[0]);
    _exit(127);
  end;
  if pid > 0 then waitpid(pid, st, 0);
  fdputs(1, '[Hit return to continue] ');
  rawmode;
  getkey;
  redrawall;
end;

procedure colon;
var c, arg, line: ShortString; n, i: LongInt; force: Boolean; rd: TLineReader;
begin
  c := prompt(':');
  msg := '';
  if c = #27 then Exit;
  while (c <> '') and (c[1] = ' ') do Delete(c, 1, 1);
  if c = '' then Exit;
  if atoi(c, n) then begin cy := n; cx := 1; Exit; end;
  if c = '$' then begin cy := nlines; cx := 1; Exit; end;
  if (c[1] = 's') and (Length(c) > 1) and not (c[2] in ['a'..'z']) then begin substitute(cy, cy, Copy(c, 2, 255)); Exit; end;
  if Copy(c, 1, 2) = '%s' then begin substitute(1, nlines, Copy(c, 3, 255)); Exit; end;
  if c[1] = '!' then begin shellcmd(Copy(c, 2, 255)); Exit; end;
  i := 1;
  while (i <= Length(c)) and (c[i] in ['a'..'z']) do Inc(i);
  force := (i <= Length(c)) and (c[i] = '!');
  arg := Copy(c, i, 255);
  if force then Delete(arg, 1, 1);
  while (arg <> '') and (arg[1] = ' ') do Delete(arg, 1, 1);
  c := Copy(c, 1, i - 1);
  case c of
    'w', 'wq', 'x':
      begin
        if arg <> '' then begin if fname = '' then fname := arg; end else arg := fname;
        if arg = '' then begin msg := 'No file name'; Exit; end;
        if (c = 'x') and not dirty then begin quitting := True; Exit; end;
        if savefile(arg) and (c <> 'w') then quitting := True;
      end;
    'q':
      if dirty and not force then msg := 'No write since last change (:q! overrides)'
      else quitting := True;
    'e':
      begin
        if dirty and not force then begin msg := 'No write since last change (:e! overrides)'; Exit; end;
        if arg = '' then arg := fname;
        fname := arg;
        loadfile(arg);
        unlines := 0;
      end;
    'r':
      begin
        if arg = '' then begin msg := 'No file name'; Exit; end;
        n := fdopen(arg, O_RDONLY);
        if n < 0 then begin msg := '"' + arg + '" ' + strerror(errno); Exit; end;
        saveundo;
        lrinit(rd, n);
        i := cy;
        while lrread(rd, line) do
        begin
          insline(i, line);
          Inc(i);
        end;
        fdclose(n);
        msg := '"' + arg + '" ' + itoa(i - cy) + ' lines';
        if i > cy then Inc(cy);
        cx := 1;
      end;
    'set': msg := 'No options';
  else
    msg := 'Not an editor command: ' + c;
  end;
end;

{ ---- the command loop ---- }

procedure command;
var c, c2: Char; count, n, i: LongInt; s: ShortString; pat: ShortString; hadcount: Boolean;
begin
  count := 0;
  c := getkey;
  while (c in ['1'..'9']) or ((c = '0') and (count > 0)) do
  begin
    count := count * 10 + Ord(c) - Ord('0');
    c := getkey;
  end;
  hadcount := count > 0;
  if count = 0 then count := 1;
  msg := '';
  case c of
    'h', #8: begin Dec(cx, count); clampx(False); end;
    'l', ' ': begin Inc(cx, count); clampx(False); end;
    'j', #14, #10: begin Inc(cy, count); if cy > nlines then cy := nlines; clampx(False); end;
    'k', #16: begin Dec(cy, count); if cy < 1 then cy := 1; clampx(False); end;
    #13, '+': begin Inc(cy, count); if cy > nlines then cy := nlines; cx := 1; end;
    '-': begin Dec(cy, count); if cy < 1 then cy := 1; cx := 1; end;
    #27:
      if keypending and (inbuf[inpos] = '[') then
      begin
        getkey;
        c2 := getkey;
        case c2 of
          'A': begin Dec(cy, count); if cy < 1 then cy := 1; clampx(False); end;
          'B': begin Inc(cy, count); if cy > nlines then cy := nlines; clampx(False); end;
          'C': begin Inc(cx, count); clampx(False); end;
          'D': begin Dec(cx, count); clampx(False); end;
        end;
      end;
    '0': cx := 1;
    '^':
      begin
        s := cur; cx := 1;
        while (cx < Length(s)) and (s[cx] in [' ', #9]) do Inc(cx);
      end;
    '$': begin cx := Length(cur); clampx(False); end;
    'w': begin for i := 1 to count do wordfwd; clampx(False); end;
    'b': for i := 1 to count do wordback;
    'e': for i := 1 to count do wordend;
    'G': begin if hadcount then cy := count else cy := nlines; cx := 1; end;
    'g': if getkey = 'g' then begin if hadcount then cy := count else cy := 1; cx := 1; end;
    'H': begin cy := top; cx := 1; end;
    'L': begin cy := top + textrows - 1; if cy > nlines then cy := nlines; cx := 1; end;
    'M': begin cy := top + textrows div 2; if cy > nlines then cy := nlines; cx := 1; end;
    #6: begin Inc(cy, textrows - 2); if cy > nlines then cy := nlines; scrollto(cy); cx := 1; end;
    #2: begin Dec(cy, textrows - 2); if cy < 1 then cy := 1; n := cy - textrows + 1; if n < 1 then n := 1; scrollto(n); cx := 1; end;
    #4: begin Inc(cy, textrows div 2); if cy > nlines then cy := nlines; cx := 1; end;
    #21: begin Dec(cy, textrows div 2); if cy < 1 then cy := 1; cx := 1; end;
    #12, #18: redrawall;
    #7: msg := '"' + fname + '" line ' + itoa(cy) + ' of ' + itoa(nlines);
    '/', '?':
      begin
        pat := prompt(c);
        if pat = #27 then Exit;
        if pat <> '' then
        begin
          if not recomp(pat, False, lastre) then begin msg := 'Bad pattern'; Exit; end;
          havere := True;
        end;
        lastfwd := c = '/';
        find(lastfwd);
      end;
    'n': find(lastfwd);
    'N': find(not lastfwd);
    ':': colon;
    'Z':
      if getkey = 'Z' then
      begin
        if dirty then
        begin
          if fname = '' then begin msg := 'No file name'; Exit; end;
          if not savefile(fname) then Exit;
        end;
        quitting := True;
      end;
    'u': undo;
    'i', 'a', 'I', 'A', 'o', 'O':
      begin
        saveundo;
        s := cur;
        case c of
          'a': if Length(s) > 0 then Inc(cx);
          'I': begin cx := 1; while (cx <= Length(s)) and (s[cx] in [' ', #9]) do Inc(cx); end;
          'A': cx := Length(s) + 1;
          'o': begin insline(cy, ''); Inc(cy); cx := 1; end;
          'O': begin insline(cy - 1, ''); cx := 1; end;
        end;
        if cx < 1 then cx := 1;
        lastins := insertmode;
        lastcmd := c;
      end;
    'x', 'X':
      begin
        saveundo;
        s := cur;
        if c = 'X' then
        begin
          if cx <= 1 then Exit;
          n := count; if n > cx - 1 then n := cx - 1;
          Dec(cx, n);
        end
        else n := count;
        if Length(s) = 0 then Exit;
        cutto(cx + n);
        clampx(False);
        lastcmd := c;
      end;
    'r':
      begin
        c2 := getkey;
        s := cur;
        if (c2 = #27) or (cx > Length(s)) then Exit;
        saveundo;
        s[cx] := c2;
        setline(cy, s);
      end;
    '~':
      begin
        s := cur;
        if cx > Length(s) then Exit;
        saveundo;
        if s[cx] in ['a'..'z'] then s[cx] := UpCase(s[cx])
        else if s[cx] in ['A'..'Z'] then s[cx] := Chr(Ord(s[cx]) + 32);
        setline(cy, s);
        if cx < Length(s) then Inc(cx);
      end;
    'J':
      if cy < nlines then
      begin
        saveundo;
        s := cur;
        cx := Length(s) + 1;
        if (s <> '') and (lines[cy + 1]^ <> '') then s := s + ' ' else Dec(cx);
        setline(cy, Copy(s + TrimLeft(lines[cy + 1]^), 1, 255));
        delline(cy + 1);
        if cx < 1 then cx := 1;
      end;
    'D':
      begin
        saveundo;
        cutto(Length(cur) + 1);
        clampx(False);
      end;
    'C':
      begin
        saveundo;
        cutto(Length(cur) + 1);
        lastins := insertmode;
      end;
    'd', 'c', 'y':
      begin
        c2 := getkey;
        if (c2 = c) or ((c = 'c') and (c2 = 'c')) then
        begin
          if c = 'y' then begin yanklinesn(count); msg := itoa(nyank) + ' lines yanked'; Exit; end;
          saveundo;
          if c = 'd' then begin deletelinesn(count); lastcmd := 'dd'; end
          else
          begin
            yanklinesn(1);
            setline(cy, '');
            cx := 1;
            lastins := insertmode;
          end;
          Exit;
        end;
        case c2 of
          'w', 'e':
            begin
              if c <> 'y' then saveundo;
              n := cx;
              for i := 1 to count do
              begin
                cx := wordendpos((c = 'c') or (c2 = 'e'));
              end;
              i := cx;
              cx := n;
              if c = 'y' then
              begin
                SetLength(yank, 1);
                yank[0] := Copy(cur, cx, i - cx);
                nyank := 1;
                yanklines := False;
                Exit;
              end;
              cutto(i);
              if c = 'c' then lastins := insertmode else clampx(False);
            end;
          '$':
            begin
              if c = 'y' then
              begin
                SetLength(yank, 1); yank[0] := Copy(cur, cx, 255); nyank := 1; yanklines := False;
                Exit;
              end;
              saveundo;
              cutto(Length(cur) + 1);
              if c = 'c' then lastins := insertmode else clampx(False);
            end;
          '0':
            begin
              if c = 'y' then Exit;
              saveundo;
              n := cx;
              cx := 1;
              cutto(n);
              if c = 'c' then lastins := insertmode;
            end;
          'G':
            if c <> 'c' then
            begin
              if c = 'y' then yanklinesn(nlines - cy + 1)
              else begin saveundo; deletelinesn(nlines - cy + 1); end;
            end;
        end;
      end;
    'Y': begin yanklinesn(count); msg := itoa(nyank) + ' lines yanked'; end;
    'p', 'P':
      begin
        saveundo;
        put(c = 'p');
        lastcmd := c;
      end;
    '.':
      begin
        if lastcmd = '' then Exit;
        saveundo;
        case lastcmd[1] of
          'x': cutto(cx + 1);
          'p', 'P': put(lastcmd = 'p');
          'd': deletelinesn(1);
          'i', 'a', 'I', 'A', 'o', 'O':
            begin
              s := cur;
              case lastcmd[1] of
                'a': if Length(s) > 0 then Inc(cx);
                'A': cx := Length(s) + 1;
                'I': cx := 1;
                'o': begin insline(cy, ''); Inc(cy); cx := 1; end;
                'O': begin insline(cy - 1, ''); cx := 1; end;
              end;
              typetext(lastins);
            end;
        end;
        clampx(False);
      end;
  end;
end;

begin
  winsize(0, rows, cols);
  if rows < 3 then rows := 24;
  if rows > 64 then rows := 64;
  if cols < 20 then cols := 80;
  textrows := rows - 1;
  SetLength(lines, 64);
  nlines := 0;
  fname := ParamStr(1);
  if fname <> '' then loadfile(fname)
  else begin insline(0, ''); dirty := False; cy := 1; cx := 1; top := 1; end;
  if not isatty(0) then begin progerr('not a terminal'); Halt(1); end;
  rawmode;
  redrawall;
  quitting := False;
  unlines := 0;
  nyank := 0;
  lastcmd := '';
  while not quitting do
  begin
    refresh;
    command;
  end;
  moveto(rows, 1);
  out(#27'[K');
  flushout;
  cookedmode;
end.
