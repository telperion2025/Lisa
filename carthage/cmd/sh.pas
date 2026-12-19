{ sh.pas - the Carthage shell: a small Bourne shell in Pascal.

  Commands, pipelines (|), lists (; & && || newline), redirections
  ([n]< [n]> [n]>> [n]>&m [n]<&m), quoting (' " \), variables ($name,
  $name in braces, $? $$ $! $# $0-$9 $* $@), command substitution (`...` and
  $(...)), ~ for $HOME, file name patterns (* ? [...]), if/then/elif/
  else/fi, while and until loops, for loops, ( subshells ) and
  brace groups. Job control on a terminal: jobs, fg, bg, %n, ^Z.

  Built in: cd pwd echo export unset set shift read exit exec wait
  jobs fg bg kill umask true false test [ . :

  sh            interactive, reading the terminal
  sh file args  runs a script
  sh -c cmd     runs one command line

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program sh;

{$mode objfpc}{$H-}{$R-}{$Q-}

uses cunix;

const
  MAXSRC = 4096;
  MAXTOK = 768;
  MAXNODE = 512;
  MAXVAR = 64;
  MAXJOB = 10;
  MAXJOBPROC = 8;
  MAXARGS = 64;
  ARGPOOLSZ = 4096;

  { tokens }
  TEOF = 0; TWORD = 1; TPIPE = 2; TAND = 3; TOR = 4; TSEMI = 5; TAMP = 6;
  TNL = 7; TREDIR = 8; TLPAR = 9; TRPAR = 10;

  { redirections }
  RIN = 1; ROUT = 2; RAPP = 3; RDUPOUT = 4; RDUPIN = 5;

  { nodes }
  NSIMPLE = 1; NPIPE = 2; NAND = 3; NOR = 4; NSEQ = 5; NBG = 6; NNOT = 7;
  NIF = 8; NWHILE = 9; NUNTIL = 10; NFOR = 11; NSUB = 12; NGROUP = 13;

  { parse results }
  POK = 0; PMORE = 1; PBAD = 2;

type
  TTok = record
    kind: Byte;
    rop: Byte;          { for TREDIR }
    rfd: SmallInt;
    start, len: SmallInt;
  end;
  TNode = record
    kind: Byte;
    a, b, c: SmallInt;  { child nodes }
    t1, t2: SmallInt;   { a token range }
  end;
  TVar = record
    name: string[31];
    value: ShortString;
    exported: Boolean;
  end;
  TJob = record
    used: Boolean;
    pgid: LongInt;
    pids: array[0..MAXJOBPROC - 1] of LongInt;
    alive: array[0..MAXJOBPROC - 1] of Boolean;
    status: array[0..MAXJOBPROC - 1] of LongInt;
    nproc: LongInt;
    stopped: Boolean;
    cmd: string[79];
  end;

var
  src: array[0..MAXSRC - 1] of Char;
  srclen: LongInt;
  toks: array[0..MAXTOK - 1] of TTok;
  ntok, tp: LongInt;
  nodes: array[0..MAXNODE - 1] of TNode;
  nnode: LongInt;
  perr: LongInt;
  perrmsg: ShortString;

  vars: array[0..MAXVAR - 1] of TVar;
  nvar: LongInt;
  posargs: array[0..31] of ShortString;
  nposargs: LongInt;
  arg0: ShortString;

  jobs: array[1..MAXJOB] of TJob;
  interactive, jobctl: Boolean;
  shpgrp: LongInt;
  laststatus: LongInt;
  lastbg: LongInt;
  exiting: Boolean;
  exitcode: LongInt;
  breaklevel: LongInt;
  inchild: Boolean;     { a forked subshell: exit, don't return }
  ttymodes: TTermios;
  havemodes: Boolean;

  { input }
  infd: LongInt;
  inbuf: array[0..511] of Char;
  inlen, inpos: LongInt;
  ineof: Boolean;

  { argument building }
  argpool: array[0..ARGPOOLSZ - 1] of Char;
  argtop: LongInt;

procedure shexit(code: LongInt); forward;
function runnode(n: LongInt; bg: Boolean): LongInt; forward;
function runstring(const s: ShortString): LongInt; forward;

var
  outfailed: Boolean;   { a write to standard output came up short (a full disk) }

procedure outs(const s: ShortString);
begin
  if (s <> '') and (fdwrite(1, s[1], Length(s)) <> Length(s)) then outfailed := True;
end;

procedure errs(const s: ShortString);
begin
  fdputs(2, 'sh: ' + s + #10);
end;

{ ---- variables ---- }

function findvar(const name: ShortString): LongInt;
var i: LongInt;
begin
  for i := 0 to nvar - 1 do
    if vars[i].name = name then Exit(i);
  Result := -1;
end;

function getvar(const name: ShortString): ShortString;
var i: LongInt;
begin
  i := findvar(name);
  if i >= 0 then Result := vars[i].value else Result := '';
end;

procedure setvar(const name, value: ShortString; exp: Boolean);
var i: LongInt;
begin
  i := findvar(name);
  if i < 0 then
  begin
    if nvar >= MAXVAR then begin errs('too many variables'); Exit; end;
    i := nvar;
    Inc(nvar);
    vars[i].name := Copy(name, 1, 31);
    vars[i].exported := False;
  end;
  vars[i].value := value;
  if exp then vars[i].exported := True;
end;

procedure unsetvar(const name: ShortString);
var i: LongInt;
begin
  i := findvar(name);
  if i < 0 then Exit;
  vars[i] := vars[nvar - 1];
  Dec(nvar);
end;

function isname(const s: ShortString): Boolean;
var i: LongInt;
begin
  Result := (s <> '') and (s[1] in ['A'..'Z', 'a'..'z', '_']);
  if Result then
    for i := 2 to Length(s) do
      if not (s[i] in ['A'..'Z', 'a'..'z', '_', '0'..'9']) then Exit(False);
end;

{ the environment for a child: the exported variables }
var
  envbuf: array[0..4095] of Char;
  envptrs: array[0..MAXVAR] of PChar;

function buildenv: PPChar;
var i, n, top: LongInt; s: ShortString;
begin
  n := 0;
  top := 0;
  for i := 0 to nvar - 1 do
    if vars[i].exported then
    begin
      s := vars[i].name + '=' + vars[i].value;
      if top + Length(s) + 1 > SizeOf(envbuf) then Break;
      Move(s[1], envbuf[top], Length(s));
      envbuf[top + Length(s)] := #0;
      envptrs[n] := @envbuf[top];
      Inc(n);
      Inc(top, Length(s) + 1);
    end;
  envptrs[n] := nil;
  Result := @envptrs[0];
end;

{ ---- input ---- }

function readline(var line: ShortString): Boolean;
var c: Char;
begin
  line := '';
  while True do
  begin
    if inpos >= inlen then
    begin
      if ineof then Exit(line <> '');
      inlen := fdread(infd, inbuf, SizeOf(inbuf));
      inpos := 0;
      if inlen <= 0 then
      begin
        inlen := 0;
        ineof := True;
        Exit(line <> '');
      end;
    end;
    c := inbuf[inpos];
    Inc(inpos);
    if c = #10 then Exit(True);
    if Length(line) < 255 then line := line + c;
  end;
end;

{ ---- the lexer ---- }

function tokstr(i: LongInt): ShortString;
begin
  SetLength(Result, toks[i].len);
  if toks[i].len > 0 then Move(src[toks[i].start], Result[1], toks[i].len);
end;

procedure addtok(kind, start, len: LongInt);
begin
  if ntok >= MAXTOK - 1 then
  begin
    perr := PBAD;
    perrmsg := 'command too long';
    Exit;
  end;
  toks[ntok].kind := kind;
  toks[ntok].start := start;
  toks[ntok].len := len;
  toks[ntok].rop := 0;
  toks[ntok].rfd := -1;
  Inc(ntok);
end;

{ skip over a quoted or substituted stretch starting at i; returns the
  index after it, or -1 when the source ends first }
function skipquote(i: LongInt): LongInt;
var q: Char; depth: LongInt;
begin
  q := src[i];
  if q = '\' then
  begin
    if i + 1 >= srclen then Exit(-1);
    Exit(i + 2);
  end;
  if (q = '$') then
  begin
    { $( ... ) }
    depth := 1;
    Inc(i, 2);
    while i < srclen do
    begin
      case src[i] of
        '(': Inc(depth);
        ')': begin Dec(depth); if depth = 0 then Exit(i + 1); end;
        '''', '"', '`', '\':
          begin
            i := skipquote(i);
            if i < 0 then Exit(-1);
            Continue;
          end;
      end;
      Inc(i);
    end;
    Exit(-1);
  end;
  Inc(i);
  while i < srclen do
  begin
    if src[i] = q then Exit(i + 1);
    if (src[i] = '\') and (q <> '''') then Inc(i);
    Inc(i);
  end;
  Result := -1;
end;

function lex: LongInt;
var i, st, fd: LongInt; c: Char;
begin
  ntok := 0;
  perr := POK;
  i := 0;
  while i < srclen do
  begin
    c := src[i];
    case c of
      ' ', #9: Inc(i);
      '#':
        while (i < srclen) and (src[i] <> #10) do Inc(i);
      #10: begin addtok(TNL, i, 1); Inc(i); end;
      ';': begin addtok(TSEMI, i, 1); Inc(i); end;
      '(': begin addtok(TLPAR, i, 1); Inc(i); end;
      ')': begin addtok(TRPAR, i, 1); Inc(i); end;
      '|':
        if (i + 1 < srclen) and (src[i + 1] = '|') then begin addtok(TOR, i, 2); Inc(i, 2); end
        else begin addtok(TPIPE, i, 1); Inc(i); end;
      '&':
        if (i + 1 < srclen) and (src[i + 1] = '&') then begin addtok(TAND, i, 2); Inc(i, 2); end
        else begin addtok(TAMP, i, 1); Inc(i); end;
      '<', '>':
        begin
          addtok(TREDIR, i, 1);
          if c = '<' then
          begin
            toks[ntok - 1].rop := RIN; toks[ntok - 1].rfd := 0;
            Inc(i);
            if (i < srclen) and (src[i] = '&') then begin toks[ntok - 1].rop := RDUPIN; Inc(i); end;
          end
          else
          begin
            toks[ntok - 1].rop := ROUT; toks[ntok - 1].rfd := 1;
            Inc(i);
            if (i < srclen) and (src[i] = '>') then begin toks[ntok - 1].rop := RAPP; Inc(i); end
            else if (i < srclen) and (src[i] = '&') then begin toks[ntok - 1].rop := RDUPOUT; Inc(i); end;
          end;
        end;
    else
      begin
        { a word; a lone digit right before < or > is a redirection's fd }
        if (c in ['0'..'9']) and (i + 1 < srclen) and (src[i + 1] in ['<', '>']) then
        begin
          fd := Ord(c) - Ord('0');
          Inc(i);
          st := ntok;
          c := src[i];
          addtok(TREDIR, i - 1, 2);
          toks[st].rfd := fd;
          Inc(i);
          if c = '<' then
          begin
            toks[st].rop := RIN;
            if (i < srclen) and (src[i] = '&') then begin toks[st].rop := RDUPIN; Inc(i); end;
          end
          else
          begin
            toks[st].rop := ROUT;
            if (i < srclen) and (src[i] = '>') then begin toks[st].rop := RAPP; Inc(i); end
            else if (i < srclen) and (src[i] = '&') then begin toks[st].rop := RDUPOUT; Inc(i); end;
          end;
          Continue;
        end;
        st := i;
        while (i < srclen) and not (src[i] in [' ', #9, #10, ';', '&', '|', '<', '>', '(', ')']) do
        begin
          if (src[i] in ['''', '"', '`', '\']) or ((src[i] = '$') and (i + 1 < srclen) and (src[i + 1] = '(')) then
          begin
            i := skipquote(i);
            if i < 0 then Exit(PMORE);
          end
          else
            Inc(i);
        end;
        addtok(TWORD, st, i - st);
      end;
    end;
    if perr <> POK then Exit(perr);
  end;
  addtok(TEOF, srclen, 0);
  Result := perr;
end;

{ ---- the parser ---- }

function newnode(kind: LongInt): LongInt;
begin
  if nnode >= MAXNODE then
  begin
    perr := PBAD;
    perrmsg := 'command too complex';
    Exit(0);
  end;
  Result := nnode;
  Inc(nnode);
  nodes[Result].kind := kind;
  nodes[Result].a := -1;
  nodes[Result].b := -1;
  nodes[Result].c := -1;
  nodes[Result].t1 := -1;
  nodes[Result].t2 := -1;
end;

function iskw(const w: ShortString): Boolean;
begin
  Result := (toks[tp].kind = TWORD) and (tokstr(tp) = w);
end;

function atend(const stops: array of ShortString): Boolean;
var i: LongInt;
begin
  if toks[tp].kind in [TEOF, TRPAR] then Exit(True);
  if toks[tp].kind = TWORD then
    for i := 0 to High(stops) do
      if tokstr(tp) = stops[i] then Exit(True);
  Result := False;
end;

procedure skipnl;
begin
  while toks[tp].kind = TNL do Inc(tp);
end;

procedure synerr(const what: ShortString);
begin
  if perr <> POK then Exit;
  if toks[tp].kind = TEOF then perr := PMORE
  else
  begin
    perr := PBAD;
    if toks[tp].kind = TWORD then perrmsg := 'syntax error near ' + tokstr(tp)
    else perrmsg := 'syntax error: ' + what;
  end;
end;

procedure expect(const w: ShortString);
begin
  skipnl;
  if iskw(w) then Inc(tp) else synerr('expected ' + w);
end;

function parselist(const stops: array of ShortString): LongInt; forward;

function parsecommand: LongInt;
var n, st: LongInt; w: ShortString;
begin
  Result := -1;
  if perr <> POK then Exit;
  if toks[tp].kind = TLPAR then
  begin
    Inc(tp);
    n := newnode(NSUB);
    nodes[n].a := parselist([]);
    if perr <> POK then Exit;
    skipnl;
    if toks[tp].kind <> TRPAR then begin synerr('expected )'); Exit; end;
    Inc(tp);
    Exit(n);
  end;
  if toks[tp].kind = TWORD then
  begin
    w := tokstr(tp);
    if w = '{' then
    begin
      Inc(tp);
      n := newnode(NGROUP);
      nodes[n].a := parselist(['}']);
      expect('}');
      Exit(n);
    end;
    if w = 'if' then
    begin
      Inc(tp);
      n := newnode(NIF);
      Result := n;
      nodes[n].a := parselist(['then']);
      expect('then');
      nodes[n].b := parselist(['elif', 'else', 'fi']);
      while (perr = POK) do
      begin
        skipnl;
        if iskw('elif') then
        begin
          Inc(tp);
          st := newnode(NIF);
          nodes[n].c := st;
          n := st;
          nodes[n].a := parselist(['then']);
          expect('then');
          nodes[n].b := parselist(['elif', 'else', 'fi']);
        end
        else if iskw('else') then
        begin
          Inc(tp);
          nodes[n].c := parselist(['fi']);
          expect('fi');
          Break;
        end
        else
        begin
          expect('fi');
          Break;
        end;
      end;
      Exit;
    end;
    if (w = 'while') or (w = 'until') then
    begin
      Inc(tp);
      if w = 'while' then n := newnode(NWHILE) else n := newnode(NUNTIL);
      nodes[n].a := parselist(['do']);
      expect('do');
      nodes[n].b := parselist(['done']);
      expect('done');
      Exit(n);
    end;
    if w = 'for' then
    begin
      Inc(tp);
      n := newnode(NFOR);
      if toks[tp].kind <> TWORD then begin synerr('expected a name'); Exit; end;
      nodes[n].t1 := tp;
      Inc(tp);
      skipnl;
      if iskw('in') then
      begin
        Inc(tp);
        st := tp;
        while toks[tp].kind = TWORD do Inc(tp);
        nodes[n].c := st;
        nodes[n].t2 := tp;
        if not (toks[tp].kind in [TSEMI, TNL]) then begin synerr('expected ;'); Exit; end;
        Inc(tp);
      end
      else if toks[tp].kind = TSEMI then Inc(tp);
      expect('do');
      nodes[n].b := parselist(['done']);
      expect('done');
      Exit(n);
    end;
  end;
  { a simple command: words and redirections }
  n := newnode(NSIMPLE);
  nodes[n].t1 := tp;
  while toks[tp].kind in [TWORD, TREDIR] do
  begin
    if toks[tp].kind = TREDIR then
    begin
      Inc(tp);
      if toks[tp].kind <> TWORD then begin synerr('redirection needs a file'); Exit; end;
    end;
    Inc(tp);
  end;
  nodes[n].t2 := tp;
  if nodes[n].t1 = tp then begin synerr('expected a command'); Exit; end;
  Result := n;
end;

function parsepipeline: LongInt;
var n, first, p, neg: LongInt;
begin
  neg := 0;
  if iskw('!') then begin Inc(tp); neg := 1; end;
  first := parsecommand;
  Result := first;
  if (perr = POK) and (toks[tp].kind = TPIPE) then
  begin
    p := newnode(NPIPE);
    nodes[p].a := first;
    Result := p;
    while (perr = POK) and (toks[tp].kind = TPIPE) do
    begin
      Inc(tp);
      skipnl;
      n := newnode(NPIPE);
      nodes[n].a := parsecommand;
      nodes[p].b := n;
      p := n;
    end;
  end;
  if neg = 1 then
  begin
    n := newnode(NNOT);
    nodes[n].a := Result;
    Result := n;
  end;
end;

function parseandor: LongInt;
var n, k: LongInt;
begin
  Result := parsepipeline;
  while (perr = POK) and (toks[tp].kind in [TAND, TOR]) do
  begin
    if toks[tp].kind = TAND then k := NAND else k := NOR;
    Inc(tp);
    skipnl;
    n := newnode(k);
    nodes[n].a := Result;
    nodes[n].b := parsepipeline;
    Result := n;
  end;
end;

function parselist(const stops: array of ShortString): LongInt;
var n, item, k: LongInt;
begin
  Result := -1;
  skipnl;
  while (perr = POK) and not atend(stops) do
  begin
    item := parseandor;
    if perr <> POK then Exit;
    if toks[tp].kind = TAMP then
    begin
      k := newnode(NBG);
      nodes[k].a := item;
      item := k;
    end;
    if toks[tp].kind in [TAMP, TSEMI, TNL] then Inc(tp)
    else if not atend(stops) then begin synerr('unexpected token'); Exit; end;
    if Result < 0 then Result := item
    else
    begin
      n := newnode(NSEQ);
      nodes[n].a := Result;
      nodes[n].b := item;
      Result := n;
    end;
    skipnl;
  end;
end;

{ parse the whole source; POK with the root in root }
function parse(var root: LongInt): LongInt;
begin
  root := -1;
  nnode := 0;
  Result := lex;
  if Result <> POK then Exit;
  tp := 0;
  root := parselist([]);
  if (perr = POK) and (toks[tp].kind <> TEOF) then synerr('unexpected )');
  Result := perr;
end;

{ ---- expansion ---- }

var
  { grows as a glob needs: a fixed 64 dropped the rest of a long match
    without a word (rm f* removed 64 of 120 files, for f in * saw 64) }
  fields: array of ShortString;
  nfields: LongInt;

procedure addfield(const s: ShortString);
begin
  if nfields >= Length(fields) then SetLength(fields, 2 * nfields + 16);
  fields[nfields] := s;
  Inc(nfields);
end;

{ pattern matching: * ? [a-z] [!a] and \ for a literal }
function match(const pat: ShortString; pi: LongInt; const s: ShortString; si: LongInt): Boolean;
var neg, ok: Boolean; c: Char;
begin
  while pi <= Length(pat) do
  begin
    case pat[pi] of
      '*':
        begin
          while (pi <= Length(pat)) and (pat[pi] = '*') do Inc(pi);
          if pi > Length(pat) then Exit(True);
          while si <= Length(s) + 1 do
          begin
            if match(pat, pi, s, si) then Exit(True);
            Inc(si);
          end;
          Exit(False);
        end;
      '?':
        begin
          if si > Length(s) then Exit(False);
          Inc(pi); Inc(si);
        end;
      '[':
        begin
          if si > Length(s) then Exit(False);
          c := s[si];
          Inc(pi);
          neg := (pi <= Length(pat)) and (pat[pi] in ['!', '^']);
          if neg then Inc(pi);
          ok := False;
          while (pi <= Length(pat)) and (pat[pi] <> ']') do
          begin
            if (pi + 2 <= Length(pat)) and (pat[pi + 1] = '-') and (pat[pi + 2] <> ']') then
            begin
              if (c >= pat[pi]) and (c <= pat[pi + 2]) then ok := True;
              Inc(pi, 3);
            end
            else
            begin
              if c = pat[pi] then ok := True;
              Inc(pi);
            end;
          end;
          Inc(pi);
          if ok = neg then Exit(False);
          Inc(si);
        end;
      '\':
        begin
          Inc(pi);
          if (si > Length(s)) or (pi > Length(pat)) or (pat[pi] <> s[si]) then Exit(False);
          Inc(pi); Inc(si);
        end;
    else
      begin
        if (si > Length(s)) or (pat[pi] <> s[si]) then Exit(False);
        Inc(pi); Inc(si);
      end;
    end;
  end;
  Result := si > Length(s);
end;

function hasmeta(const pat: ShortString): Boolean;
var i: LongInt;
begin
  i := 1;
  while i <= Length(pat) do
  begin
    if pat[i] = '\' then Inc(i)
    else if pat[i] in ['*', '?', '['] then Exit(True);
    Inc(i);
  end;
  Result := False;
end;

function unescape(const pat: ShortString): ShortString;
var i: LongInt;
begin
  Result := '';
  i := 1;
  while i <= Length(pat) do
  begin
    if (pat[i] = '\') and (i < Length(pat)) then Inc(i);
    Result := Result + pat[i];
    Inc(i);
  end;
end;

{ expand pattern pat (directory part prefix already matched) }
procedure globdir(const prefix, pat: ShortString; var count: LongInt);
var comp, rest, dir, name: ShortString; i, ino, typ, first, j, k: LongInt;
    d: TDir; st: TStat; t: ShortString;
begin
  i := Pos('/', pat);
  if i > 0 then begin comp := Copy(pat, 1, i - 1); rest := Copy(pat, i + 1, 255); end
  else begin comp := pat; rest := ''; end;
  if comp = '' then
  begin
    globdir(prefix + '/', rest, count);
    Exit;
  end;
  if not hasmeta(comp) then
  begin
    name := prefix + unescape(comp);
    if rest = '' then
    begin
      if lstat(name, st) >= 0 then begin addfield(name); Inc(count); end;
    end
    else globdir(name + '/', rest, count);
    Exit;
  end;
  if prefix = '' then dir := '.' else dir := prefix;
  if not opendir(dir, d) then Exit;
  first := nfields;
  while readdir(d, name, ino, typ) do
  begin
    if (name[1] = '.') and (comp[1] <> '.') then Continue;
    if match(comp, 1, name, 1) then
    begin
      if rest = '' then begin addfield(prefix + name); Inc(count); end
      else if typ = DT_DIR then globdir(prefix + name + '/', rest, count);
    end;
  end;
  closedir(d);
  { sort what this level added }
  for j := first + 1 to nfields - 1 do
  begin
    t := fields[j];
    k := j - 1;
    while (k >= first) and (fields[k] > t) do
    begin
      fields[k + 1] := fields[k];
      Dec(k);
    end;
    fields[k + 1] := t;
  end;
end;

{ run a command and collect its output for `...` and $(...) }
function cmdsubst(const cmd: ShortString): ShortString;
var fds: array[0..1] of LongInt; pid, n, st: LongInt; buf: array[0..255] of Char;
begin
  Result := '';
  if fdpipe(fds) < 0 then begin errs('cannot make a pipe'); Exit; end;
  pid := fork;
  if pid = 0 then
  begin
    inchild := True;
    jobctl := False;
    fdclose(fds[0]);
    fddup2(fds[1], 1);
    fdclose(fds[1]);
    shexit(runstring(cmd));
  end;
  fdclose(fds[1]);
  repeat
    n := fdread(fds[0], buf, SizeOf(buf));
    if n > 0 then
    begin
      if Length(Result) + n > 255 then n := 255 - Length(Result);
      Move(buf, Result[Length(Result) + 1], n);
      SetLength(Result, Length(Result) + n);
    end;
  until n <= 0;
  fdclose(fds[0]);
  if pid > 0 then waitpid(pid, st, 0);
  while (Result <> '') and (Result[Length(Result)] = #10) do SetLength(Result, Length(Result) - 1);
end;

{ expand one word into fields. The pattern copy pat escapes quoted
  pattern characters; split says unquoted expansions may split. }
procedure expandword(const w: ShortString; doglob: Boolean);
var i, j, depth: LongInt; val, pat, name, v: ShortString;
    inq, quoted, any, havefield: Boolean; c: Char;
    count: LongInt;

  procedure emit;
  begin
    if any or quoted then
    begin
      if doglob and hasmeta(pat) then
      begin
        count := 0;
        globdir('', pat, count);
        if count = 0 then addfield(val);
      end
      else addfield(val);
    end;
    val := ''; pat := ''; any := False; quoted := False;
  end;

  procedure addlit(ch: Char; q: Boolean);
  begin
    val := val + ch;
    if q and (ch in ['*', '?', '[', '\']) then pat := pat + '\' + ch
    else pat := pat + ch;
    any := True;
  end;

  procedure addexp(const s: ShortString; q: Boolean);
  var k: LongInt;
  begin
    for k := 1 to Length(s) do
      if not q and (s[k] in [' ', #9, #10]) then
      begin
        if any then emit;
      end
      else addlit(s[k], q);
  end;

  function dollar(var i: LongInt; q: Boolean): Boolean;
  var k: LongInt;
  begin
    Result := True;
    if i >= Length(w) then Exit(False);
    c := w[i + 1];
    if c = '{' then
    begin
      j := i + 2;
      while (j <= Length(w)) and (w[j] <> '}') do Inc(j);
      name := Copy(w, i + 2, j - i - 2);
      i := j + 1;
    end
    else if c = '(' then
    begin
      depth := 1;
      j := i + 2;
      while (j <= Length(w)) and (depth > 0) do
      begin
        if w[j] = '(' then Inc(depth) else if w[j] = ')' then Dec(depth);
        Inc(j);
      end;
      addexp(cmdsubst(Copy(w, i + 2, j - i - 3)), q);
      i := j;
      Exit;
    end
    else if c in ['A'..'Z', 'a'..'z', '_'] then
    begin
      j := i + 1;
      while (j <= Length(w)) and (w[j] in ['A'..'Z', 'a'..'z', '_', '0'..'9']) do Inc(j);
      name := Copy(w, i + 1, j - i - 1);
      i := j;
    end
    else if c in ['0'..'9', '?', '$', '!', '#', '*', '@'] then
    begin
      name := c;
      i := i + 2;
    end
    else Exit(False);
    if name = '?' then v := itoa(laststatus)
    else if name = '$' then v := itoa(getpid)
    else if name = '!' then v := itoa(lastbg)
    else if name = '#' then v := itoa(nposargs)
    else if name = '0' then v := arg0
    else if (Length(name) = 1) and (name[1] in ['1'..'9']) then
    begin
      k := Ord(name[1]) - Ord('0');
      if k <= nposargs then v := posargs[k - 1] else v := '';
    end
    else if (name = '*') or (name = '@') then
    begin
      v := '';
      for k := 0 to nposargs - 1 do
      begin
        if k > 0 then v := v + ' ';
        v := v + posargs[k];
      end;
    end
    else v := getvar(name);
    addexp(v, q);
    if q then quoted := True;
  end;

begin
  val := ''; pat := ''; any := False; quoted := False;
  i := 1;
  { ~ and ~/ at the start }
  if (w <> '') and (w[1] = '~') and ((Length(w) = 1) or (w[2] = '/')) then
  begin
    addexp(getvar('HOME'), True);
    i := 2;
  end;
  inq := False;
  while i <= Length(w) do
  begin
    c := w[i];
    if inq then
    begin
      if c = '"' then begin inq := False; Inc(i); end
      else if (c = '\') and (i < Length(w)) and (w[i + 1] in ['$', '`', '"', '\']) then
      begin
        addlit(w[i + 1], True);
        Inc(i, 2);
      end
      else if c = '$' then
      begin
        if not dollar(i, True) then begin addlit('$', True); Inc(i); end;
      end
      else if c = '`' then
      begin
        j := i + 1;
        while (j <= Length(w)) and (w[j] <> '`') do Inc(j);
        addexp(cmdsubst(Copy(w, i + 1, j - i - 1)), True);
        i := j + 1;
      end
      else begin addlit(c, True); Inc(i); end;
      Continue;
    end;
    case c of
      '''':
        begin
          quoted := True;
          Inc(i);
          while (i <= Length(w)) and (w[i] <> '''') do begin addlit(w[i], True); Inc(i); end;
          Inc(i);
        end;
      '"': begin quoted := True; inq := True; Inc(i); end;
      '\':
        begin
          if i < Length(w) then addlit(w[i + 1], True);
          Inc(i, 2);
        end;
      '$':
        if not dollar(i, False) then begin addlit('$', False); Inc(i); end;
      '`':
        begin
          j := i + 1;
          while (j <= Length(w)) and (w[j] <> '`') do Inc(j);
          addexp(cmdsubst(Copy(w, i + 1, j - i - 1)), False);
          i := j + 1;
        end;
    else
      begin
        addlit(c, False);
        Inc(i);
      end;
    end;
  end;
  emit;
end;

{ ---- jobs ---- }

function nodetext(n: LongInt): ShortString;
var lo, hi: LongInt;
  procedure walk(k: LongInt);
  begin
    if k < 0 then Exit;
    if nodes[k].t1 >= 0 then
    begin
      if (lo < 0) or (nodes[k].t1 < lo) then lo := nodes[k].t1;
      if nodes[k].t2 > hi then hi := nodes[k].t2;
    end;
    walk(nodes[k].a);
    walk(nodes[k].b);
    if nodes[k].kind <> NFOR then walk(nodes[k].c);
  end;
var s: ShortString; i: LongInt;
begin
  lo := -1; hi := -1;
  walk(n);
  s := '';
  if lo >= 0 then
    for i := lo to hi - 1 do
    begin
      if toks[i].kind in [TNL, TEOF] then Continue;
      if s <> '' then s := s + ' ';
      s := s + tokstr(i);
    end;
  Result := Copy(s, 1, 79);
end;

{ A background job may not take the last slot, which is kept for the
  foreground: with every slot held by background jobs, not even ps or
  jobs could run (too many jobs). }
function newjob(bg: Boolean): LongInt;
var i: LongInt;
begin
  for i := 1 to MAXJOB - Ord(bg) do
    if not jobs[i].used then
    begin
      jobs[i].used := True;
      jobs[i].nproc := 0;
      jobs[i].stopped := False;
      jobs[i].pgid := 0;
      Exit(i);
    end;
  Result := 0;
end;

function jobalive(j: LongInt): Boolean;
var i: LongInt;
begin
  for i := 0 to jobs[j].nproc - 1 do
    if jobs[j].alive[i] then Exit(True);
  Result := False;
end;

{ note a wait status for pid; returns the job }
function notestatus(pid, st: LongInt): LongInt;
var j, i: LongInt;
begin
  for j := 1 to MAXJOB do
    if jobs[j].used then
      for i := 0 to jobs[j].nproc - 1 do
        if jobs[j].pids[i] = pid then
        begin
          if WIFSTOPPED(st) then jobs[j].stopped := True
          else
          begin
            jobs[j].alive[i] := False;
            jobs[j].status[i] := st;
          end;
          Exit(j);
        end;
  Result := 0;
end;

function statusof(st: LongInt): LongInt;
begin
  if WIFEXITED(st) then Result := WEXITSTATUS(st)
  else if WIFSIGNALED(st) then Result := 128 + WTERMSIG(st)
  else Result := 128 + WSTOPSIG(st);
end;

function signame(sig: LongInt): ShortString;
begin
  case sig of
    SIGHUP: Result := 'Hangup';
    SIGINT: Result := 'Interrupt';
    SIGQUIT: Result := 'Quit';
    SIGILL: Result := 'Illegal instruction';
    SIGTRAP: Result := 'Trace trap';
    SIGFPE: Result := 'Floating point exception';
    SIGKILL: Result := 'Killed';
    SIGBUS: Result := 'Bus error';
    SIGSEGV: Result := 'Segmentation fault';
    SIGPIPE: Result := 'Broken pipe';
    SIGALRM: Result := 'Alarm clock';
    SIGTERM: Result := 'Terminated';
    SIGTSTP, SIGSTOP: Result := 'Stopped';
    SIGTTIN: Result := 'Stopped (tty input)';
    SIGTTOU: Result := 'Stopped (tty output)';
  else Result := 'Signal ' + itoa(sig);
  end;
end;

procedure tellsignal(st: LongInt);
begin
  if WIFSIGNALED(st) and (WTERMSIG(st) <> SIGINT) and (WTERMSIG(st) <> SIGPIPE) then
    errs(signame(WTERMSIG(st)));
  if WIFSIGNALED(st) and (WTERMSIG(st) = SIGINT) and interactive then outs(#10);
end;

{ wait for a foreground job; returns its status (the last process's) }
function waitjob(j: LongInt): LongInt;
var pid, st: LongInt;
begin
  while jobalive(j) and not jobs[j].stopped do
  begin
    { without job control the job's processes stay in the shell's own
      process group, so there is no group of the job's to wait for:
      take any child (notestatus files it under its job) }
    if jobctl then
      pid := syscall(SYS_wait4, -jobs[j].pgid, LongInt(@st), WUNTRACED, 0)
    else
      pid := syscall(SYS_wait4, -1, LongInt(@st), WUNTRACED, 0);
    if pid < 0 then
    begin
      if errno = EINTR then Continue;
      { lost: forget it }
      Break;
    end;
    notestatus(pid, st);
  end;
  if jobctl then
  begin
    tcsetpgrp(0, shpgrp);
    if havemodes then tcsetattr(0, TCSADRAIN, ttymodes);
  end;
  if jobs[j].stopped then
  begin
    outs(#10 + '[' + itoa(j) + ']+  Stopped  ' + jobs[j].cmd + #10);
    Result := 128 + SIGTSTP;
    Exit;
  end;
  st := jobs[j].status[jobs[j].nproc - 1];
  tellsignal(st);
  Result := statusof(st);
  jobs[j].used := False;
end;

procedure reapjobs(report: Boolean);
var pid, st, j: LongInt;
begin
  repeat
    pid := syscall(SYS_wait4, -1, LongInt(@st), WNOHANG or WUNTRACED, 0);
    if pid > 0 then notestatus(pid, st);
  until pid <= 0;
  for j := 1 to MAXJOB do
    if jobs[j].used and not jobalive(j) then
    begin
      if report and interactive then
        outs('[' + itoa(j) + ']   Done  ' + jobs[j].cmd + #10);
      jobs[j].used := False;
    end;
end;

{ ---- redirection ---- }

type
  TSaved = record
    n: LongInt;
    fd: array[0..9] of LongInt;
    copy: array[0..9] of LongInt;
  end;

function redirect(t: LongInt; var sv: TSaved; save: Boolean): Boolean;
var fd, nfd, flags, target: LongInt; name: ShortString;
begin
  Result := False;
  fd := toks[t].rfd;
  nfields := 0;
  expandword(tokstr(t + 1), True);
  if nfields <> 1 then begin errs('ambiguous redirect'); Exit; end;
  name := fields[0];
  if save and (sv.n < 10) then
  begin
    sv.fd[sv.n] := fd;
    sv.copy[sv.n] := fcntl(fd, F_DUPFD, 10);
    if sv.copy[sv.n] >= 0 then fcntl(sv.copy[sv.n], F_SETFD, FD_CLOEXEC);
    Inc(sv.n);
  end;
  case toks[t].rop of
    RDUPOUT, RDUPIN:
      begin
        if name = '-' then begin fdclose(fd); Exit(True); end;
        if not atoi(name, target) then begin errs(name + ': bad file descriptor'); Exit; end;
        if fddup2(target, fd) < 0 then begin errs(name + ': ' + strerror(errno)); Exit; end;
        Exit(True);
      end;
    RIN: flags := O_RDONLY;
    ROUT: flags := O_WRONLY or O_CREAT or O_TRUNC;
    RAPP: flags := O_WRONLY or O_CREAT or O_APPEND;
  else flags := O_RDONLY;
  end;
  nfd := fdopen(name, flags, 438);
  if nfd < 0 then begin errs(name + ': ' + strerror(errno)); Exit; end;
  if nfd <> fd then
  begin
    fddup2(nfd, fd);
    fdclose(nfd);
  end;
  Result := True;
end;

procedure restore(var sv: TSaved);
var i: LongInt;
begin
  for i := sv.n - 1 downto 0 do
  begin
    if sv.copy[i] >= 0 then
    begin
      fddup2(sv.copy[i], sv.fd[i]);
      fdclose(sv.copy[i]);
    end
    else fdclose(sv.fd[i]);
  end;
  sv.n := 0;
end;

{ ---- running commands ---- }

var
  argv: array[0..MAXARGS] of PChar;
  argstr: array[0..MAXARGS - 1] of ShortString;
  argc: LongInt;

function findcmd(const name: ShortString; var path: ShortString): Boolean;
var p, dir: ShortString; i: LongInt; st: TStat;
begin
  if Pos('/', name) > 0 then
  begin
    path := name;
    Exit(True);
  end;
  p := getvar('PATH');
  if p = '' then p := '/bin:/sbin:/usr/bin';
  while True do
  begin
    i := Pos(':', p);
    if i = 0 then i := Length(p) + 1;
    dir := Copy(p, 1, i - 1);
    if dir = '' then dir := '.';
    path := dir + '/' + name;
    if (stat(path, st) >= 0) and ((st.st_mode and S_IFMT) = S_IFREG) and
       ((st.st_mode and $49) <> 0) then Exit(True);
    if i > Length(p) then Break;
    Delete(p, 1, i);
  end;
  Result := False;
end;

procedure childsignals;
begin
  signalnum(SIGINT, SIG_DFL);
  signalnum(SIGQUIT, SIG_DFL);
  signalnum(SIGTSTP, SIG_DFL);
  signalnum(SIGTTIN, SIG_DFL);
  signalnum(SIGTTOU, SIG_DFL);
  signalnum(SIGCHLD, SIG_DFL);
end;

procedure execargs;
var path: ShortString; i: LongInt; buf: array[0..255] of Char;
    sargv: array[0..MAXARGS + 1] of PChar;
begin
  if not findcmd(argstr[0], path) then
  begin
    errs(argstr[0] + ': not found');
    _exit(127);
  end;
  execve(path, @argv[0], buildenv);
  if errno = ENOEXEC then
  begin
    { a script without #!: run it with this shell }
    sargv[0] := 'sh';
    sargv[1] := cstr(path, buf);
    for i := 1 to argc - 1 do sargv[i + 1] := argv[i];
    sargv[argc + 1] := nil;
    execve('/bin/sh', @sargv[0], buildenv);
  end;
  errs(argstr[0] + ': ' + strerror(errno));
  if errno = ENOENT then _exit(127) else _exit(126);
end;

function isbuiltin(const name: ShortString): Boolean; forward;
function builtin(var sv: TSaved): LongInt; forward;

{ expand a simple command's words into argstr/argv, leaving assignments
  (before the command name) in asg }
var
  asgn: array[0..15] of ShortString;
  nasg: LongInt;

function buildargs(n: LongInt): Boolean;
var t, i: LongInt; w: ShortString; cmdseen: Boolean; e: LongInt;
begin
  argc := 0;
  nasg := 0;
  argtop := 0;
  cmdseen := False;
  t := nodes[n].t1;
  while t < nodes[n].t2 do
  begin
    if toks[t].kind = TREDIR then begin Inc(t, 2); Continue; end;
    w := tokstr(t);
    e := Pos('=', w);
    if not cmdseen and (e > 1) and isname(Copy(w, 1, e - 1)) then
    begin
      nfields := 0;
      expandword(Copy(w, e + 1, 255), False);
      if nasg < 16 then
      begin
        asgn[nasg] := Copy(w, 1, e);
        for i := 0 to nfields - 1 do
        begin
          if i > 0 then asgn[nasg] := asgn[nasg] + ' ';
          asgn[nasg] := asgn[nasg] + fields[i];
        end;
        Inc(nasg);
      end;
      Inc(t);
      Continue;
    end;
    cmdseen := True;
    nfields := 0;
    expandword(w, True);
    for i := 0 to nfields - 1 do
      if argc < MAXARGS then
      begin
        argstr[argc] := fields[i];
        Inc(argc);
      end
      else
      begin
        errs('too many arguments');
        Exit(False);
      end;
    Inc(t);
  end;
  for i := 0 to argc - 1 do
  begin
    if argtop + Length(argstr[i]) + 1 > ARGPOOLSZ then begin errs('arguments too long'); Exit(False); end;
    Move(argstr[i][1], argpool[argtop], Length(argstr[i]));
    argpool[argtop + Length(argstr[i])] := #0;
    argv[i] := @argpool[argtop];
    Inc(argtop, Length(argstr[i]) + 1);
  end;
  argv[argc] := nil;
  Result := True;
end;

function applyredirs(n: LongInt; var sv: TSaved; save: Boolean): Boolean;
var t: LongInt;
begin
  t := nodes[n].t1;
  while t < nodes[n].t2 do
  begin
    if toks[t].kind = TREDIR then
    begin
      if not redirect(t, sv, save) then Exit(False);
      Inc(t, 2);
    end
    else Inc(t);
  end;
  Result := True;
end;

procedure applyasg(exp: Boolean);
var i, e: LongInt;
begin
  for i := 0 to nasg - 1 do
  begin
    e := Pos('=', asgn[i]);
    setvar(Copy(asgn[i], 1, e - 1), Copy(asgn[i], e + 1, 255), exp);
  end;
end;

{ in a child (already forked): run node n and exit }
procedure childrun(n: LongInt);
var sv: TSaved; st: LongInt;
begin
  inchild := True;
  jobctl := False;
  interactive := False;
  sv.n := 0;
  if nodes[n].kind = NSIMPLE then
  begin
    if not buildargs(n) then _exit(1);
    if not applyredirs(n, sv, False) then _exit(1);
    if argc = 0 then _exit(0);
    if isbuiltin(argstr[0]) then
    begin
      applyasg(False);
      st := builtin(sv);
      shexit(st);
    end;
    applyasg(True);
    execargs;
  end;
  if nodes[n].kind = NSUB then shexit(runnode(nodes[n].a, False));
  shexit(runnode(n, False));
end;

{ fork one process of a job; in the child set its group and the terminal }
function forkproc(j: LongInt; n: LongInt; infd, outfd, closefd: LongInt; fg: Boolean): LongInt;
var pid, pg: LongInt;
begin
  pid := fork;
  if pid < 0 then
  begin
    errs('fork: ' + strerror(errno));
    Exit(-1);
  end;
  if pid = 0 then
  begin
    if jobctl then
    begin
      if jobs[j].pgid = 0 then pg := getpid else pg := jobs[j].pgid;
      setpgid(0, pg);
      if fg then tcsetpgrp(0, pg);
    end;
    childsignals;
    if not jobctl and not fg then
    begin
      { a background command without job control ignores ^C }
      signalnum(SIGINT, SIG_IGN);
      signalnum(SIGQUIT, SIG_IGN);
    end;
    if infd <> 0 then begin fddup2(infd, 0); fdclose(infd); end;
    if outfd <> 1 then begin fddup2(outfd, 1); fdclose(outfd); end;
    if closefd >= 0 then fdclose(closefd);
    childrun(n);
    _exit(0);
  end;
  if jobs[j].pgid = 0 then jobs[j].pgid := pid;
  if jobctl then setpgid(pid, jobs[j].pgid);
  if jobs[j].nproc < MAXJOBPROC then
  begin
    jobs[j].pids[jobs[j].nproc] := pid;
    jobs[j].alive[jobs[j].nproc] := True;
    jobs[j].status[jobs[j].nproc] := 0;
    Inc(jobs[j].nproc);
  end;
  Result := pid;
end;

{ run a job: a pipeline (or one command) as processes }
function runjob(n: LongInt; bg: Boolean): LongInt;
var j, p, infd, cmd: LongInt; fds: array[0..1] of LongInt;
begin
  j := newjob(bg);
  if j = 0 then begin errs('too many jobs'); Exit(1); end;
  jobs[j].cmd := nodetext(n);
  if bg then jobs[j].cmd := Copy(jobs[j].cmd + ' &', 1, 79);
  infd := 0;
  if nodes[n].kind = NPIPE then
  begin
    p := n;
    while p >= 0 do
    begin
      cmd := nodes[p].a;
      if nodes[p].b >= 0 then
      begin
        if fdpipe(fds) < 0 then begin errs('pipe: ' + strerror(errno)); Break; end;
        forkproc(j, cmd, infd, fds[1], fds[0], not bg);
        if infd <> 0 then fdclose(infd);
        fdclose(fds[1]);
        infd := fds[0];
      end
      else
      begin
        forkproc(j, cmd, infd, 1, -1, not bg);
        if infd <> 0 then fdclose(infd);
      end;
      p := nodes[p].b;
    end;
  end
  else
    forkproc(j, n, 0, 1, -1, not bg);
  if jobs[j].nproc = 0 then begin jobs[j].used := False; Exit(1); end;
  if bg then
  begin
    lastbg := jobs[j].pids[jobs[j].nproc - 1];
    if interactive then outs('[' + itoa(j) + '] ' + itoa(lastbg) + #10);
    Exit(0);
  end;
  Result := waitjob(j);
end;

function runsimple(n: LongInt): LongInt;
var sv: TSaved;
begin
  if not buildargs(n) then Exit(1);
  if argc = 0 then
  begin
    { only assignments (and maybe redirections) }
    sv.n := 0;
    if not applyredirs(n, sv, True) then begin restore(sv); Exit(1); end;
    restore(sv);
    applyasg(False);
    Exit(0);
  end;
  if isbuiltin(argstr[0]) then
  begin
    sv.n := 0;
    if not applyredirs(n, sv, True) then begin restore(sv); Exit(1); end;
    applyasg(False);
    Result := builtin(sv);
    restore(sv);
    Exit;
  end;
  Result := runjob(n, False);
end;

function runnode(n: LongInt; bg: Boolean): LongInt;
var k, t, i, nw: LongInt; name: ShortString;
    words: array of ShortString;
begin
  Result := 0;
  if (n < 0) or exiting then Exit;
  if bg then Exit(runjob(n, True));
  case nodes[n].kind of
    NSIMPLE: Result := runsimple(n);
    NPIPE: Result := runjob(n, False);
    NBG: Result := runnode(nodes[n].a, True);
    NSEQ:
      begin
        runnode(nodes[n].a, False);
        if breaklevel = 0 then Result := runnode(nodes[n].b, False)
        else Result := laststatus;
      end;
    NAND:
      begin
        Result := runnode(nodes[n].a, False);
        if Result = 0 then Result := runnode(nodes[n].b, False);
      end;
    NOR:
      begin
        Result := runnode(nodes[n].a, False);
        if Result <> 0 then Result := runnode(nodes[n].b, False);
      end;
    NNOT:
      if runnode(nodes[n].a, False) = 0 then Result := 1 else Result := 0;
    NIF:
      if runnode(nodes[n].a, False) = 0 then Result := runnode(nodes[n].b, False)
      else if nodes[n].c >= 0 then Result := runnode(nodes[n].c, False)
      else Result := 0;
    NWHILE, NUNTIL:
      begin
        Result := 0;
        while not exiting and (breaklevel = 0) do
        begin
          k := runnode(nodes[n].a, False);
          if (nodes[n].kind = NWHILE) <> (k = 0) then Break;
          Result := runnode(nodes[n].b, False);
          laststatus := Result;
        end;
        if breaklevel > 0 then Dec(breaklevel);
      end;
    NFOR:
      begin
        name := tokstr(nodes[n].t1);
        SetLength(words, 0);
        nw := 0;
        if nodes[n].c >= 0 then
        begin
          for t := nodes[n].c to nodes[n].t2 - 1 do
          begin
            nfields := 0;
            expandword(tokstr(t), True);
            SetLength(words, nw + nfields);
            for i := 0 to nfields - 1 do words[nw + i] := fields[i];
            Inc(nw, nfields);
          end;
        end
        else
        begin
          SetLength(words, nposargs);
          for i := 0 to nposargs - 1 do words[i] := posargs[i];
          nw := nposargs;
        end;
        for i := 0 to nw - 1 do
        begin
          if exiting or (breaklevel > 0) then Break;
          setvar(name, words[i], False);
          Result := runnode(nodes[n].b, False);
          laststatus := Result;
        end;
        if breaklevel > 0 then Dec(breaklevel);
      end;
    NGROUP: Result := runnode(nodes[n].a, False);
    NSUB: Result := runjob(n, False);
  end;
  laststatus := Result;
end;

{ ---- built in commands ---- }

function isbuiltin(const name: ShortString): Boolean;
begin
  case name of
    'cd', 'pwd', 'echo', 'export', 'unset', 'set', 'shift', 'read', 'exit',
    'exec', 'wait', 'jobs', 'fg', 'bg', 'kill', 'umask', 'true', 'false',
    'test', '[', '.', ':', 'break', 'continue':
      Result := True;
  else
    Result := False;
  end;
end;

function jobarg(const s: ShortString): LongInt;
var n: LongInt;
begin
  Result := 0;
  if s = '' then
  begin
    for n := MAXJOB downto 1 do
      if jobs[n].used then Exit(n);
    Exit;
  end;
  if (s[1] = '%') and atoi(Copy(s, 2, 255), n) and (n >= 1) and (n <= MAXJOB) and jobs[n].used then
    Result := n;
end;

{ test / [ }
function testexpr(var i: LongInt; last: LongInt): Boolean; forward;

function testprim(var i: LongInt; last: LongInt): Boolean;
var a, op, b: ShortString; st: TStat; x, y: LongInt;
begin
  Result := False;
  if i > last then Exit;
  a := argstr[i];
  if a = '!' then
  begin
    Inc(i);
    Exit(not testprim(i, last));
  end;
  if a = '(' then
  begin
    Inc(i);
    Result := testexpr(i, last);
    if (i <= last) and (argstr[i] = ')') then Inc(i);
    Exit;
  end;
  if (i + 2 <= last) and (argstr[i + 1] <> '') and (argstr[i + 1][1] in ['=', '!', '-']) and
     ((argstr[i + 1] = '=') or (argstr[i + 1] = '!=') or (argstr[i + 1] = '-eq') or
      (argstr[i + 1] = '-ne') or (argstr[i + 1] = '-lt') or (argstr[i + 1] = '-le') or
      (argstr[i + 1] = '-gt') or (argstr[i + 1] = '-ge')) then
  begin
    op := argstr[i + 1];
    b := argstr[i + 2];
    Inc(i, 3);
    if op = '=' then Exit(a = b);
    if op = '!=' then Exit(a <> b);
    atoi(a, x);
    atoi(b, y);
    case op of
      '-eq': Result := x = y;
      '-ne': Result := x <> y;
      '-lt': Result := x < y;
      '-le': Result := x <= y;
      '-gt': Result := x > y;
      '-ge': Result := x >= y;
    end;
    Exit;
  end;
  if (Length(a) = 2) and (a[1] = '-') and (i + 1 <= last) then
  begin
    b := argstr[i + 1];
    Inc(i, 2);
    case a[2] of
      'n': Exit(b <> '');
      'z': Exit(b = '');
      't': begin atoi(b, x); Exit(isatty(x)); end;
    end;
    if stat(b, st) < 0 then Exit(False);
    case a[2] of
      'e': Result := True;
      'f': Result := (st.st_mode and S_IFMT) = S_IFREG;
      'd': Result := (st.st_mode and S_IFMT) = S_IFDIR;
      'c': Result := (st.st_mode and S_IFMT) = S_IFCHR;
      's': Result := st.st_size > 0;
      'r': Result := access(b, R_OK) = 0;
      'w': Result := access(b, W_OK) = 0;
      'x': Result := access(b, X_OK) = 0;
      'h', 'L': Result := (lstat(b, st) = 0) and ((st.st_mode and S_IFMT) = S_IFLNK);
    end;
    Exit;
  end;
  Inc(i);
  Result := a <> '';
end;

function testexpr(var i: LongInt; last: LongInt): Boolean;
var r: Boolean;
begin
  Result := testprim(i, last);
  while (i <= last) and ((argstr[i] = '-a') or (argstr[i] = '-o')) do
  begin
    if argstr[i] = '-a' then
    begin
      Inc(i);
      r := testprim(i, last);
      Result := Result and r;
    end
    else
    begin
      Inc(i);
      r := testprim(i, last);
      Result := Result or r;
    end;
  end;
end;

function dotest: LongInt;
var last, i: LongInt;
begin
  last := argc - 1;
  if argstr[0] = '[' then
  begin
    if argstr[last] <> ']' then begin errs('[: missing ]'); Exit(2); end;
    Dec(last);
  end;
  i := 1;
  if last < 1 then Exit(1);
  if testexpr(i, last) then Result := 0 else Result := 1;
end;

function sourcefile(const path: ShortString): LongInt; forward;

function builtin(var sv: TSaved): LongInt;
var cmd, s, d: ShortString; i, j, n, sig, pid: LongInt; nl: Boolean; c: Char;
begin
  Result := 0;
  cmd := argstr[0];
  case cmd of
    ':', 'true': Result := 0;
    'false': Result := 1;
    'cd':
      begin
        if argc > 1 then d := argstr[1] else d := getvar('HOME');
        if d = '-' then begin d := getvar('OLDPWD'); outs(d + #10); end;
        if d = '' then d := '/';
        s := getcwd;
        if chdir(d) < 0 then
        begin
          errs('cd: ' + d + ': ' + strerror(errno));
          Exit(1);
        end;
        setvar('OLDPWD', s, True);
        setvar('PWD', getcwd, True);
      end;
    'pwd': outs(getcwd + #10);
    'echo':
      begin
        nl := True;
        i := 1;
        if (argc > 1) and (argstr[1] = '-n') then begin nl := False; i := 2; end;
        s := '';
        outfailed := False;
        for j := i to argc - 1 do
        begin
          if j > i then outs(' ');
          outs(argstr[j]);
        end;
        if nl then outs(#10);
        { echo x > file on a full disk used to say nothing and succeed }
        if outfailed then
        begin
          errs('echo: write error');
          Result := 1;
        end;
      end;
    'export':
      if argc = 1 then
      begin
        for i := 0 to nvar - 1 do
          if vars[i].exported then outs('export ' + vars[i].name + '=' + vars[i].value + #10);
      end
      else
        for i := 1 to argc - 1 do
        begin
          j := Pos('=', argstr[i]);
          if j > 0 then setvar(Copy(argstr[i], 1, j - 1), Copy(argstr[i], j + 1, 255), True)
          else setvar(argstr[i], getvar(argstr[i]), True);
        end;
    'unset':
      for i := 1 to argc - 1 do unsetvar(argstr[i]);
    'set':
      if argc = 1 then
      begin
        for i := 0 to nvar - 1 do outs(vars[i].name + '=' + vars[i].value + #10);
      end
      else
      begin
        i := 1;
        if argstr[1] = '--' then i := 2;
        nposargs := 0;
        for j := i to argc - 1 do
          if nposargs < 32 then begin posargs[nposargs] := argstr[j]; Inc(nposargs); end;
      end;
    'shift':
      begin
        n := 1;
        if argc > 1 then atoi(argstr[1], n);
        if n > nposargs then n := nposargs;
        for i := 0 to nposargs - n - 1 do posargs[i] := posargs[i + n];
        Dec(nposargs, n);
      end;
    'read':
      begin
        s := '';
        Result := 1;
        while fdread(0, c, 1) = 1 do
        begin
          Result := 0;
          if c = #10 then Break;
          if Length(s) < 255 then s := s + c;
        end;
        if (Result = 1) and (s <> '') then Result := 0;
        for i := 1 to argc - 1 do
        begin
          while (s <> '') and (s[1] in [' ', #9]) do Delete(s, 1, 1);
          if i = argc - 1 then begin setvar(argstr[i], s, False); Break; end;
          j := 1;
          while (j <= Length(s)) and not (s[j] in [' ', #9]) do Inc(j);
          setvar(argstr[i], Copy(s, 1, j - 1), False);
          Delete(s, 1, j - 1);
        end;
      end;
    'exit':
      begin
        n := laststatus;
        if argc > 1 then atoi(argstr[1], n);
        exiting := True;
        exitcode := n;
        Result := n;
      end;
    'break', 'continue':
      begin
        { break leaves the innermost loop; continue is taken as break of
          the body only, which the loop then repeats }
        if cmd = 'break' then breaklevel := 1;
      end;
    'exec':
      if argc > 1 then
      begin
        sv.n := 0;    { the redirections stay }
        for i := 0 to argc - 2 do
        begin
          argstr[i] := argstr[i + 1];
          argv[i] := argv[i + 1];
        end;
        Dec(argc);
        argv[argc] := nil;
        childsignals;
        execargs;
      end
      else sv.n := 0;
    'wait':
      begin
        for j := 1 to MAXJOB do
          if jobs[j].used and not jobs[j].stopped then
            while jobalive(j) do
            begin
              pid := waitpid(-1, n, 0);
              if pid < 0 then Break;
              notestatus(pid, n);
            end;
        reapjobs(False);
      end;
    'jobs':
      begin
        reapjobs(False);
        for j := 1 to MAXJOB do
          if jobs[j].used then
          begin
            if jobs[j].stopped then s := 'Stopped' else s := 'Running';
            outs('[' + itoa(j) + ']  ' + padr(s, 9) + jobs[j].cmd + #10);
          end;
      end;
    'fg', 'bg':
      begin
        if argc > 1 then j := jobarg(argstr[1]) else j := jobarg('');
        if (j = 0) or not jobctl then begin errs(cmd + ': no such job'); Exit(1); end;
        outs(jobs[j].cmd + #10);
        jobs[j].stopped := False;
        if cmd = 'fg' then
        begin
          tcsetpgrp(0, jobs[j].pgid);
          kill(-jobs[j].pgid, SIGCONT);
          Result := waitjob(j);
        end
        else
          kill(-jobs[j].pgid, SIGCONT);
      end;
    'kill':
      begin
        sig := SIGTERM;
        i := 1;
        if (argc > 1) and (argstr[1] <> '') and (argstr[1][1] = '-') then
        begin
          s := Copy(argstr[1], 2, 255);
          if not atoi(s, sig) then
            case s of
              'HUP': sig := SIGHUP; 'INT': sig := SIGINT; 'QUIT': sig := SIGQUIT;
              'KILL': sig := SIGKILL; 'TERM': sig := SIGTERM; 'STOP': sig := SIGSTOP;
              'CONT': sig := SIGCONT; 'TSTP': sig := SIGTSTP; 'USR1': sig := SIGUSR1;
              'USR2': sig := SIGUSR2; 'ALRM': sig := SIGALRM;
            else begin errs('kill: bad signal ' + s); Exit(1); end;
            end;
          i := 2;
        end;
        for n := i to argc - 1 do
        begin
          s := argstr[n];
          if (s <> '') and (s[1] = '%') then
          begin
            j := jobarg(s);
            if j = 0 then begin errs('kill: ' + s + ': no such job'); Result := 1; Continue; end;
            pid := -jobs[j].pgid;
          end
          else if not atoi(s, pid) then begin errs('kill: ' + s + ': bad process'); Result := 1; Continue; end;
          if kill(pid, sig) < 0 then
          begin
            errs('kill: ' + s + ': ' + strerror(errno));
            Result := 1;
          end;
        end;
      end;
    'umask':
      if argc > 1 then
      begin
        if octal(argstr[1], n) then umask(n) else begin errs('umask: bad mask'); Result := 1; end;
      end
      else
      begin
        n := umask(0);
        umask(n);
        s := '';
        for i := 1 to 3 do
        begin
          s := Chr(Ord('0') + n and 7) + s;
          n := n shr 3;
        end;
        outs('0' + s + #10);
      end;
    'test', '[': Result := dotest;
    '.':
      if argc > 1 then Result := sourcefile(argstr[1])
      else begin errs('.: file name needed'); Result := 2; end;
  end;
end;

{ ---- reading and running source ---- }

procedure setsrc(const s: ShortString);
begin
  srclen := Length(s);
  if srclen > 0 then Move(s[1], src[0], srclen);
end;

procedure appendsrc(const s: ShortString);
begin
  if srclen + Length(s) + 1 > MAXSRC then Exit;
  if Length(s) > 0 then Move(s[1], src[srclen], Length(s));
  Inc(srclen, Length(s));
  src[srclen] := #10;
  Inc(srclen);
end;

{ run what is in src; the parse tables are reused, so a command line
  is parsed and run before the next is read }
function runsrc: LongInt;
var root, r: LongInt;
begin
  r := parse(root);
  if r = PBAD then
  begin
    errs(perrmsg);
    laststatus := 2;
    Exit(2);
  end;
  if r = PMORE then
  begin
    errs('syntax error: unexpected end');
    laststatus := 2;
    Exit(2);
  end;
  Result := runnode(root, False);
  laststatus := Result;
end;

{ runs a string as a command (sh -c, `...`); the caller's src is lost,
  so only from a fresh child or at the top level }
function runstring(const s: ShortString): LongInt;
begin
  setsrc(s);
  Result := runsrc;
end;

function prompt: ShortString;
var p, r: ShortString; i: LongInt; home, cwd: ShortString;
begin
  p := getvar('PS1');
  r := '';
  i := 1;
  while i <= Length(p) do
  begin
    if (p[i] = '\') and (i < Length(p)) then
    begin
      Inc(i);
      case p[i] of
        'u': r := r + getvar('USER');
        'h': r := r + hostname;
        'w':
          begin
            cwd := getcwd;
            home := getvar('HOME');
            if (home <> '') and (home <> '/') and (Copy(cwd, 1, Length(home)) = home) then
              cwd := '~' + Copy(cwd, Length(home) + 1, 255);
            r := r + cwd;
          end;
        '$': if geteuid = 0 then r := r + '#' else r := r + '$';
      else r := r + p[i];
      end;
    end
    else r := r + p[i];
    Inc(i);
  end;
  Result := r;
end;

{ read commands from infd and run them until the end or exit }
function runinput: LongInt;
var line: ShortString; root, r: LongInt; more: Boolean;
begin
  Result := 0;
  more := False;
  srclen := 0;
  while not exiting do
  begin
    if interactive then
    begin
      reapjobs(True);
      if more then fdputs(2, getvar('PS2')) else fdputs(2, prompt);
    end;
    if not readline(line) then
    begin
      if interactive then outs(#10);
      Break;
    end;
    appendsrc(line);
    r := parse(root);
    if r = PMORE then begin more := True; Continue; end;
    more := False;
    if r = PBAD then
    begin
      errs(perrmsg);
      laststatus := 2;
      srclen := 0;
      if not interactive then Exit(2);
      Continue;
    end;
    laststatus := runnode(root, False);
    srclen := 0;
  end;
  if more then errs('syntax error: unexpected end of file');
  if exiting then Result := exitcode else Result := laststatus;
end;

function sourcefile(const path: ShortString): LongInt;
var fd, ofd, olen, opos: LongInt; obuf: array[0..511] of Char; oeof: Boolean;
    osrc: array of Char; osrclen, root: LongInt; wasinter: Boolean;
begin
  fd := fdopen(path, O_RDONLY);
  if fd < 0 then begin errs(path + ': ' + strerror(errno)); Exit(1); end;
  fcntl(fd, F_SETFD, FD_CLOEXEC);
  { save the reader and the source being run }
  ofd := infd; olen := inlen; opos := inpos; oeof := ineof;
  Move(inbuf, obuf, SizeOf(inbuf));
  SetLength(osrc, srclen);
  osrclen := srclen;
  if srclen > 0 then Move(src[0], osrc[0], srclen);
  infd := fd; inlen := 0; inpos := 0; ineof := False;
  wasinter := interactive;
  interactive := False;
  Result := runinput;
  interactive := wasinter;
  fdclose(fd);
  infd := ofd; inlen := olen; inpos := opos; ineof := oeof;
  Move(obuf, inbuf, SizeOf(inbuf));
  srclen := osrclen;
  if srclen > 0 then Move(osrc[0], src[0], srclen);
  { the parse tables were reused: parsing the same source again gives
    the same tables back }
  parse(root);
end;

procedure shexit(code: LongInt);
begin
  if interactive and havemodes then tcsetattr(0, TCSADRAIN, ttymodes);
  _exit(code);
end;

procedure importenv;
var i, e: LongInt; s: ShortString;
begin
  for i := 0 to envcount - 1 do
  begin
    s := envitem(i);
    e := Pos('=', s);
    if e > 1 then setvar(Copy(s, 1, e - 1), Copy(s, e + 1, 255), True);
  end;
end;

var
  i, fd: LongInt;
  first: ShortString;
begin
  nvar := 0;
  importenv;
  if getvar('PATH') = '' then setvar('PATH', '/bin:/sbin:/usr/bin', True);
  if getvar('PS1') = '' then setvar('PS1', '\h:\w\$ ', False);
  setvar('PS2', '> ', False);
  arg0 := ParamStr(0);
  nposargs := 0;
  infd := 0;
  inlen := 0; inpos := 0; ineof := False;
  laststatus := 0;
  first := ParamStr(1);
  if first = '-c' then
  begin
    for i := 3 to ParamCount do
      if nposargs < 32 then begin posargs[nposargs] := ParamStr(i); Inc(nposargs); end;
    interactive := False;
    shexit(runstring(ParamStr(2)));
  end;
  if (ParamCount >= 1) and (first <> '-i') then
  begin
    fd := fdopen(first, O_RDONLY);
    if fd < 0 then
    begin
      errs(first + ': ' + strerror(errno));
      shexit(127);
    end;
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    arg0 := first;
    for i := 2 to ParamCount do
      if nposargs < 32 then begin posargs[nposargs] := ParamStr(i); Inc(nposargs); end;
    infd := fd;
    interactive := False;
    shexit(runinput);
  end;
  interactive := isatty(0) and isatty(2);
  jobctl := False;
  if interactive then
  begin
    signalnum(SIGINT, SIG_IGN);
    signalnum(SIGQUIT, SIG_IGN);
    signalnum(SIGTERM, SIG_IGN);
    { job control: in our own process group, which holds the terminal }
    shpgrp := getpid;
    if (tcgetpgrp(0) >= 0) then
    begin
      signalnum(SIGTSTP, SIG_IGN);
      signalnum(SIGTTIN, SIG_IGN);
      signalnum(SIGTTOU, SIG_IGN);
      setpgid(0, shpgrp);
      if tcsetpgrp(0, shpgrp) >= 0 then jobctl := True;
    end;
    havemodes := tcgetattr(0, ttymodes) >= 0;
  end;
  { a login shell (argv[0] "-sh") reads /etc/profile and ~/.profile }
  if (arg0 <> '') and (arg0[1] = '-') then
  begin
    if access('/etc/profile', R_OK) = 0 then sourcefile('/etc/profile');
    if (getvar('HOME') <> '') and (access(getvar('HOME') + '/.profile', R_OK) = 0) then
      sourcefile(getvar('HOME') + '/.profile');
    srclen := 0;
  end;
  shexit(runinput);
end.
