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

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program sh;

{$mode objfpc}{$H-}{$R-}{$Q-}

uses cunix;

const
  { The shell keeps everything in tables of fixed size, so that it needs next
    to no heap: a program on a one-megabyte machine should know what it takes.
    A command that goes over a limit is refused with a message. }
  MAXSRC = 4096;              { characters of a whole command, all its lines }
  MAXTOK = 768;                         { tokens in it }
  MAXNODE = 512;                        { nodes of the parse tree }
  MAXVAR = 64;
  MAXJOB = 10;
  MAXJOBPROC = 8;                       { processes in one pipeline }
  MAXARGS = 64;                         { arguments of one command }
  ARGPOOLSZ = 4096;                     { characters in all of them together }

  { Tokens, the pieces the lexer cuts the source into: a word, one of the
    operators, a line end, a redirection or a parenthesis. }
  { tokens }
  TEOF = 0; TWORD = 1; TPIPE = 2; TAND = 3; TOR = 4; TSEMI = 5; TAMP = 6;
  TNL = 7; TREDIR = 8; TLPAR = 9; TRPAR = 10;

  { Redirections: from a file, to a file, at the end of a file, and to or from
    another descriptor. }
  { redirections }
  RIN = 1; ROUT = 2; RAPP = 3; RDUPOUT = 4; RDUPIN = 5;

  { The nodes of the tree the parser builds. a, b and c are the children:
    NSIMPLE a command, its words the tokens t1 up to t2; NPIPE a command (a)
    and the rest of the pipeline (b); NAND, NOR and NSEQ the left and the
    right side; NBG something to run in the background; NNOT the exclamation
    mark; NIF condition, then part and else part; NWHILE and NUNTIL condition
    and body; NFOR the name in t1, the words from c to t2 and the body in b;
    NSUB a list in parentheses, NGROUP one in braces. }
  { nodes }
  NSIMPLE = 1; NPIPE = 2; NAND = 3; NOR = 4; NSEQ = 5; NBG = 6; NNOT = 7;
  NIF = 8; NWHILE = 9; NUNTIL = 10; NFOR = 11; NSUB = 12; NGROUP = 13;

  { What parsing can end with: fine, the source is not complete yet and
    another line is wanted, or wrong. }
  { parse results }
  POK = 0; PMORE = 1; PBAD = 2;

type
  TTok = record
    kind: Byte;
    rop: Byte;          { for TREDIR }
    rfd: SmallInt;                      { the descriptor it is about }
    start, len: SmallInt;               { where in src the text is }
  end;
  TNode = record
    kind: Byte;
    a, b, c: SmallInt;  { child nodes }
    { t2 is the token after the last one. }
    t1, t2: SmallInt;   { a token range }
  end;
  TVar = record
    name: string[31];                   { longer names are cut }
    value: ShortString;
    exported: Boolean;              { passed on to the programs that are run }
  end;
  { A job: one pipeline with a process group of its own. }
  TJob = record
    used: Boolean;
    pgid: LongInt;
    pids: array[0..MAXJOBPROC - 1] of LongInt;
    alive: array[0..MAXJOBPROC - 1] of Boolean;  { not waited for yet }
    status: array[0..MAXJOBPROC - 1] of LongInt;  { each one's exit status }
    nproc: LongInt;
    stopped: Boolean;
    cmd: string[79];                    { its text, for the jobs command }
  end;

var
  src: array[0..MAXSRC - 1] of Char;  { the command being read, line ends included }
  srclen: LongInt;
  toks: array[0..MAXTOK - 1] of TTok;
  ntok, tp: LongInt;       { tokens found, and the parser's place among them }
  nodes: array[0..MAXNODE - 1] of TNode;
  nnode: LongInt;
  perr: LongInt;        { POK, PMORE or PBAD; nothing goes on after an error }
  perrmsg: ShortString;

  vars: array[0..MAXVAR - 1] of TVar;
  nvar: LongInt;                        { the shell's variables, in no order }
  posargs: array[0..31] of ShortString;  { $1 and up, which shift and set change }
  nposargs: LongInt;
  arg0: ShortString;                    { $0 }

  jobs: array[1..MAXJOB] of TJob;
  interactive, jobctl: Boolean;    { talking to a person; job control in use }
  shpgrp: LongInt;                      { the shell's own process group }
  laststatus: LongInt;                  { $? }
  lastbg: LongInt;                      { $! }
  exiting: Boolean;                  { set by exit: unwind out of everything }
  exitcode: LongInt;
  breaklevel: LongInt;                  { loops still to leave, for break }
  inchild: Boolean;     { a forked subshell: exit, don't return }
  { The terminal's settings as the shell wants them, put back after each job
    that ran in the foreground. }
  ttymodes: TTermios;
  havemodes: Boolean;

  { input }
  { Where commands are read from: a script or the terminal. }
  infd: LongInt;
  inbuf: array[0..511] of Char;
  inlen, inpos: LongInt;
  ineof: Boolean;

  { argument building }
  { The C strings of a command's arguments, one after the other. }
  argpool: array[0..ARGPOOLSZ - 1] of Char;
  argtop: LongInt;

{ These three call each other, or are called before they are defined. }
procedure shexit(code: LongInt); forward;
function runnode(n: LongInt; bg: Boolean): LongInt; forward;
function runstring(const s: ShortString): LongInt; forward;

var
  outfailed: Boolean;   { a write to standard output came up short (a full disk) }

{ Output of the built-in commands. Not buffered, so that nothing is written
  twice after a fork. }
procedure outs(const s: ShortString);
begin
  if (s <> '') and (fdwrite(1, s[1], Length(s)) <> Length(s)) then outfailed := True;
end;

{ An error message with the shell's name. }
procedure errs(const s: ShortString);
begin
  fdputs(2, 'sh: ' + s + #10);
end;

{ ---- variables ---- }

{ A variable's place in the table, or -1. }
function findvar(const name: ShortString): LongInt;
var i: LongInt;
begin
  for i := 0 to nvar - 1 do
    if vars[i].name = name then Exit(i);
  Result := -1;
end;

{ A variable's value; an unknown one is empty. }
function getvar(const name: ShortString): ShortString;
var i: LongInt;
begin
  i := findvar(name);
  if i >= 0 then Result := vars[i].value else Result := '';
end;

{ Sets a variable, new or old. exp exports it; nothing here takes that back. }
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

{ The last one takes the place of the one that goes. }
procedure unsetvar(const name: ShortString);
var i: LongInt;
begin
  i := findvar(name);
  if i < 0 then Exit;
  vars[i] := vars[nvar - 1];
  Dec(nvar);
end;

{ Is this a legal name for a variable? A letter or underscore, then those and
  digits. }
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

{ Builds the environment afresh each time, just before a program is run. The
  strings lie one after the other in envbuf. }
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

{ The next line of the script or the terminal. False at the end. Characters
  past 255 are dropped. }
function readline(var line: ShortString): Boolean;
var c: Char;
begin
  line := '';
  while True do
  begin
    if inpos >= inlen then
    begin
      { The last line may lack its line feed. }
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

{ The text of token i, just as it stands in the source, quotes and all. }
function tokstr(i: LongInt): ShortString;
begin
  SetLength(Result, toks[i].len);
  if toks[i].len > 0 then Move(src[toks[i].start], Result[1], toks[i].len);
end;

{ Adds a token to the table, which always keeps one place for TEOF. }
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
  { A backslash and the character after it. }
  if q = '\' then
  begin
    if i + 1 >= srclen then Exit(-1);
    Exit(i + 2);
  end;
  { A $( up to the parenthesis that belongs to it. Quotes inside are skipped
    as wholes, as they may hold a parenthesis. }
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
  { A quote runs to the next one of its kind. In all but single quotes a
    backslash hides the character after it. }
  Inc(i);
  while i < srclen do
  begin
    if src[i] = q then Exit(i + 1);
    if (src[i] = '\') and (q <> '''') then Inc(i);
    Inc(i);
  end;
  Result := -1;
end;

{ Cuts src into tokens. Quoted text stays part of its word, quotes included;
  they are only taken off when the word is expanded. PMORE when a quote is
  still open at the end. }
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
      { A comment, up to but not including the line end. }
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
          { Without a number in front, < is about descriptor 0 and > about 1. }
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
        { As in 2>file. A digit inside a word is not this, since the word is
          taken whole below. }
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
        { A word goes on up to a blank or an operator. }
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

{ Takes a node from the table. Its children are -1, which stands for nothing. }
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

{ Is the current token this word? Keywords are ordinary words that mean
  something only where a command may begin. A quoted one is not recognised,
  since the quotes are part of the text. }
function iskw(const w: ShortString): Boolean;
begin
  Result := (toks[tp].kind = TWORD) and (tokstr(tp) = w);
end;

{ Does a list end here: at the end, at a closing parenthesis, or at one of the
  given keywords? }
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

{ Notes a syntax error. At the end of the source it is not one: the command
  merely goes on in the next line. Only the first is kept. }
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

{ The current token has to be this keyword; goes on to the next. }
procedure expect(const w: ShortString);
begin
  skipnl;
  if iskw(w) then Inc(tp) else synerr('expected ' + w);
end;

function parselist(const stops: array of ShortString): LongInt; forward;

{ One command: a compound one by its first word, or else a simple one. Returns
  the node, or -1 when there was an error. }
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
      { elif is a new "if" in the else part of the one before. n is always the
        innermost, and Result the first. }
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
      { The variable's name. }
      if toks[tp].kind <> TWORD then begin synerr('expected a name'); Exit; end;
      nodes[n].t1 := tp;
      Inc(tp);
      skipnl;
      { The words to go through. Without "in", c stays -1 and the loop goes
        through the shell's own arguments. }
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
  { Not a single word where a command should be. }
  if nodes[n].t1 = tp then begin synerr('expected a command'); Exit; end;
  Result := n;
end;

{ Commands with | between them, and perhaps an exclamation mark in front. }
function parsepipeline: LongInt;
var n, first, p, neg: LongInt;
begin
  neg := 0;
  if iskw('!') then begin Inc(tp); neg := 1; end;
  first := parsecommand;
  Result := first;
  { A lone command stays as it is. For more, each gets an NPIPE node, and the
    nodes form a chain through b. }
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

{ Pipelines with && and || between them, which bind equally and go from left
  to right. }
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

{ A list of those up to one of the stops: separated by semicolons, line ends
  or &, each of which may also come at the end. }
function parselist(const stops: array of ShortString): LongInt;
var n, item, k: LongInt;
begin
  Result := -1;
  skipnl;
  while (perr = POK) and not atend(stops) do
  begin
    item := parseandor;
    if perr <> POK then Exit;
    { An & puts what comes before it in the background. }
    if toks[tp].kind = TAMP then
    begin
      k := newnode(NBG);
      nodes[k].a := item;
      item := k;
    end;
    if toks[tp].kind in [TAMP, TSEMI, TNL] then Inc(tp)
    else if not atend(stops) then begin synerr('unexpected token'); Exit; end;
    { Two commands in a row become an NSEQ node. }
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
  { Something is left over; only a closing parenthesis can be. }
  if (perr = POK) and (toks[tp].kind <> TEOF) then synerr('unexpected )');
  Result := perr;
end;

{ ---- expansion ---- }

{ The words after expansion. One word can give none, one or many. }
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
{ Does s from character si on fit the pattern from pi on? }
function match(const pat: ShortString; pi: LongInt; const s: ShortString; si: LongInt): Boolean;
var neg, ok: Boolean; c: Char;
begin
  while pi <= Length(pat) do
  begin
    case pat[pi] of
      '*':
        begin
          { Several stars are the same as one. A star at the end fits
            everything. }
          while (pi <= Length(pat)) and (pat[pi] = '*') do Inc(pi);
          if pi > Length(pat) then Exit(True);
          { Otherwise try the rest of the pattern at every place. }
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
          Inc(pi);                      { over the closing bracket }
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

{ Is there anything in the word to match file names with? What follows a
  backslash does not count. }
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

{ Takes the backslashes off. }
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
{ prefix is the directory so far with its slash, pat what is still to match.
  Each part between slashes is looked at in turn. Adds the files found to
  fields and counts them. }
procedure globdir(const prefix, pat: ShortString; var count: LongInt);
var comp, rest, dir, name: ShortString; i, ino, typ, first, j, k: LongInt;
    d: TDir; st: TStat; t: ShortString;
begin
  { comp is the part up to the first slash, rest what follows. }
  i := Pos('/', pat);
  if i > 0 then begin comp := Copy(pat, 1, i - 1); rest := Copy(pat, i + 1, 255); end
  else begin comp := pat; rest := ''; end;
  { A slash at the start, or two together. }
  if comp = '' then
  begin
    globdir(prefix + '/', rest, count);
    Exit;
  end;
  { No pattern in this part: no need to read the directory. }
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
    { Hidden files only fit a pattern that begins with a dot itself. }
    if (name[1] = '.') and (comp[1] <> '.') then Continue;
    if match(comp, 1, name, 1) then
    begin
      if rest = '' then begin addfield(prefix + name); Inc(count); end
      { More parts to come: only a directory can have files in it. }
      else if typ = DT_DIR then globdir(prefix + name + '/', rest, count);
    end;
  end;
  closedir(d);
  { They come in the directory's own order, so put them in the order of the
    alphabet. }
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
  { A child runs the command with its output going into a pipe, and the shell
    reads from the other end. }
  if fdpipe(fds) < 0 then begin errs('cannot make a pipe'); Exit; end;
  pid := fork;
  if pid = 0 then
  begin
    inchild := True;
    jobctl := False;
    { The child has no use for the reading end. }
    fdclose(fds[0]);
    fddup2(fds[1], 1);
    fdclose(fds[1]);
    shexit(runstring(cmd));
  end;
  { The shell must close its writing end, or it would never see the end of the
    output. }
  fdclose(fds[1]);
  repeat
    n := fdread(fds[0], buf, SizeOf(buf));
    if n > 0 then
    begin
      { No more than a string can hold. The rest is read and dropped, so that
        the child can finish. }
      if Length(Result) + n > 255 then n := 255 - Length(Result);
      Move(buf, Result[Length(Result) + 1], n);
      SetLength(Result, Length(Result) + n);
    end;
  until n <= 0;
  fdclose(fds[0]);
  if pid > 0 then waitpid(pid, st, 0);
  { The line ends at the end are taken off, as in every shell. }
  while (Result <> '') and (Result[Length(Result)] = #10) do SetLength(Result, Length(Result) - 1);
end;

{ expand one word into fields. The pattern copy pat escapes quoted
  pattern characters; split says unquoted expansions may split. }
{ val is the text of the field being built and pat the same as a pattern. any:
  there is text in it. quoted: there were quotes, so the field counts even
  when it is empty, as in "". }
procedure expandword(const w: ShortString; doglob: Boolean);
var i, j, depth: LongInt; val, pat, name, v: ShortString;
    inq, quoted, any, havefield: Boolean; c: Char;
    count: LongInt;

  { Ends a field: a pattern is replaced by the files that fit it, or stays as
    it is when there are none. }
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

  { Adds one character; q says that it was quoted. }
  procedure addlit(ch: Char; q: Boolean);
  begin
    val := val + ch;
    if q and (ch in ['*', '?', '[', '\']) then pat := pat + '\' + ch
    else pat := pat + ch;
    any := True;
  end;

  { Adds the value of a variable or the output of a command. Outside quotes,
    blanks in it separate fields. }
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

  { Expands what follows a dollar sign at w[i] and moves i past it. False when
    it was just a dollar sign. }
  function dollar(var i: LongInt; q: Boolean): Boolean;
  var k: LongInt;
  begin
    Result := True;
    if i >= Length(w) then Exit(False);
    c := w[i + 1];
    { The name in braces. }
    if c = '{' then
    begin
      j := i + 2;
      while (j <= Length(w)) and (w[j] <> '}') do Inc(j);
      name := Copy(w, i + 2, j - i - 2);
      i := j + 1;
    end
    { A command in parentheses. Unlike the lexer, this does not look at quotes
      on the way to the closing one. }
    else if c = '(' then
    begin
      depth := 1;
      j := i + 2;
      while (j <= Length(w)) and (depth > 0) do
      begin
        if w[j] = '(' then Inc(depth) else if w[j] = ')' then Dec(depth);
        Inc(j);
      { j is now past the parenthesis: the text is without the first two
        characters and the last. }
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
    { The names that are a single character. }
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
    { $1 to $9. }
    else if (Length(name) = 1) and (name[1] in ['1'..'9']) then
    begin
      k := Ord(name[1]) - Ord('0');
      if k <= nposargs then v := posargs[k - 1] else v := '';
    end
    { All arguments with blanks between. In quotes, both give one field here,
      where other shells make one for each with $@. }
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
    { The rest, from the slash on, follows as usual. }
    i := 2;
  end;
  inq := False;
  while i <= Length(w) do
  begin
    c := w[i];
    { Inside double quotes only $, `, " and the backslash keep a meaning, and
      the backslash only before one of these. }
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
      { The old form of command substitution, up to the next one. }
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
      { Single quotes: everything as it stands. }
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
  { The end of the word ends its last field. }
  emit;
end;

{ ---- jobs ---- }

{ The text of a command, for the jobs list: finds the first and the last token
  of everything under node n and puts them together with blanks between. }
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
    { In an NFOR node c is a token number, not a child. }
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
{ Takes a free place in the job table, or gives 0. }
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

{ Is any process of the job still there? }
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
          { Stopped counts for the whole job: ^Z reaches all of its processes. }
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

{ The exit code as $? shows it: a process that a signal ended gives 128 plus
  the signal's number. }
function statusof(st: LongInt): LongInt;
begin
  if WIFEXITED(st) then Result := WEXITSTATUS(st)
  else if WIFSIGNALED(st) then Result := 128 + WTERMSIG(st)
  else Result := 128 + WSTOPSIG(st);
end;

{ What the shell prints when a program dies. }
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

{ Reports a program that a signal ended. ^C and a reader that went away are
  nothing to talk about; after ^C the cursor just goes to a new line. }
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
      { A negative number waits for any process of that group. }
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
  { The job is done or stopped: the terminal is the shell's again, with the
    settings that the shell keeps. }
  if jobctl then
  begin
    tcsetpgrp(0, shpgrp);
    if havemodes then tcsetattr(0, TCSADRAIN, ttymodes);
  end;
  { A stopped job stays in the table, for fg and bg. }
  if jobs[j].stopped then
  begin
    outs(#10 + '[' + itoa(j) + ']+  Stopped  ' + jobs[j].cmd + #10);
    Result := 128 + SIGTSTP;
    Exit;
  end;
  { The last command of a pipeline decides. }
  st := jobs[j].status[jobs[j].nproc - 1];
  tellsignal(st);
  Result := statusof(st);
  jobs[j].used := False;
end;

{ Collects background processes that have ended, without waiting. The shell
  calls it before each prompt. }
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

{ What the descriptors were before a redirection for a built-in command, which
  runs in the shell itself. copy is a duplicate, or -1 when the descriptor was
  closed. }
type
  TSaved = record
    n: LongInt;
    fd: array[0..9] of LongInt;
    copy: array[0..9] of LongInt;
  end;

{ Carries out the redirection of token t and the word after it. save: remember
  the old descriptor so that restore can bring it back. A child need not do
  that. }
function redirect(t: LongInt; var sv: TSaved; save: Boolean): Boolean;
var fd, nfd, flags, target: LongInt; name: ShortString;
begin
  Result := False;
  fd := toks[t].rfd;
  nfields := 0;
  expandword(tokstr(t + 1), True);
  { The name may come from a pattern or a variable, but it has to be one. }
  if nfields <> 1 then begin errs('ambiguous redirect'); Exit; end;
  name := fields[0];
  if save and (sv.n < 10) then
  begin
    sv.fd[sv.n] := fd;
    { Out of the way: the duplicate gets a number of 10 or more, and is closed
      in any program that is run. }
    sv.copy[sv.n] := fcntl(fd, F_DUPFD, 10);
    if sv.copy[sv.n] >= 0 then fcntl(sv.copy[sv.n], F_SETFD, FD_CLOEXEC);
    Inc(sv.n);
  end;
  case toks[t].rop of
    RDUPOUT, RDUPIN:
      begin
        { >&- closes the descriptor. }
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
  { Move the file to the descriptor it is wanted on. }
  if nfd <> fd then
  begin
    fddup2(nfd, fd);
    fdclose(nfd);
  end;
  Result := True;
end;

{ Backwards, in case one descriptor was redirected twice. }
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

{ The arguments of the command about to be run, as Pascal strings and as C
  strings. }
var
  argv: array[0..MAXARGS] of PChar;
  argstr: array[0..MAXARGS - 1] of ShortString;
  argc: LongInt;

{ Looks a program up in the directories of PATH. A name with a slash is taken
  as it is. }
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
    { An empty part of the path means the current directory. }
    if dir = '' then dir := '.';
    path := dir + '/' + name;
    if (stat(path, st) >= 0) and ((st.st_mode and S_IFMT) = S_IFREG) and
       { An ordinary file that somebody may execute. }
       ((st.st_mode and $49) <> 0) then Exit(True);
    if i > Length(p) then Break;
    Delete(p, 1, i);
  end;
  Result := False;
end;

{ What the shell ignores or catches, its children must not. }
procedure childsignals;
begin
  signalnum(SIGINT, SIG_DFL);
  signalnum(SIGQUIT, SIG_DFL);
  signalnum(SIGTSTP, SIG_DFL);
  signalnum(SIGTTIN, SIG_DFL);
  signalnum(SIGTTOU, SIG_DFL);
  signalnum(SIGCHLD, SIG_DFL);
end;

{ Turns this process into the program argstr[0]. Never comes back. }
procedure execargs;
var path: ShortString; i: LongInt; buf: array[0..255] of Char;
    sargv: array[0..MAXARGS + 1] of PChar;
begin
  if not findcmd(argstr[0], path) then
  begin
    errs(argstr[0] + ': not found');
    { 127: not found. 126: found, but it cannot be run. }
    _exit(127);
  end;
  execve(path, @argv[0], buildenv);
  { Not a program: then it is a script. }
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
  { The assignments as "name=" and the value. }
  asgn: array[0..15] of ShortString;
  nasg: LongInt;

{ Expands the words of the simple command n. False when it is too long. }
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
    { name=value, but only in front of the command's name. }
    if not cmdseen and (e > 1) and isname(Copy(w, 1, e - 1)) then
    begin
      nfields := 0;
      { The value is not matched against file names. Should blanks have cut it
        up, it is put together again. }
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
  { The C strings are made last, when all the arguments are there. }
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

{ All redirections of a simple command, from left to right. Stops at the first
  that fails. }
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

{ Makes the assignments, and exports the variables if exp says so. }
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
    { A built-in command in a pipeline or in the background runs in this child
      and then ends it. }
    if isbuiltin(argstr[0]) then
    begin
      applyasg(False);
      st := builtin(sv);
      shexit(st);
    end;
    { Assignments in front of a program are for that program alone: this is
      the child, so the shell's own variables stay as they are. }
    applyasg(True);
    execargs;
  end;
  { Parentheses: the child is itself the subshell. }
  if nodes[n].kind = NSUB then shexit(runnode(nodes[n].a, False));
  shexit(runnode(n, False));
end;

{ The process runs node n with infd and outfd as its input and output; closefd
  is the end of the pipe that belongs to the next process. }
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
      { The first process of a job leads its group, and the others join it. }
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
  { The parent sets the group as well. Whichever of the two is first, the
    group is there before anybody needs it. }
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
    { Go along the chain of the pipeline. infd is where the next process reads
      from: the pipe from the one before. }
    p := n;
    while p >= 0 do
    begin
      cmd := nodes[p].a;
      if nodes[p].b >= 0 then
      begin
        { Every command but the last writes into a new pipe. }
        if fdpipe(fds) < 0 then begin errs('pipe: ' + strerror(errno)); Break; end;
        forkproc(j, cmd, infd, fds[1], fds[0], not bg);
        if infd <> 0 then fdclose(infd);
        { The shell must not keep the pipe open, or its reader would never see
          the end. }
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
  { Nothing could be started. }
  if jobs[j].nproc = 0 then begin jobs[j].used := False; Exit(1); end;
  if bg then
  begin
    lastbg := jobs[j].pids[jobs[j].nproc - 1];
    if interactive then outs('[' + itoa(j) + '] ' + itoa(lastbg) + #10);
    Exit(0);
  end;
  Result := waitjob(j);
end;

{ A command by itself: a built-in one in the shell, any other in a child. }
function runsimple(n: LongInt): LongInt;
var sv: TSaved;
begin
  if not buildargs(n) then Exit(1);
  if argc = 0 then
  begin
    { Redirections still count, as in "> file", which makes an empty file. }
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

{ Runs a node of the tree and returns its exit status, which also goes into
  $?. bg: do not wait. }
function runnode(n: LongInt; bg: Boolean): LongInt;
var k, t, i, nw: LongInt; name: ShortString;
    { The words of a for loop. A local copy, because the body uses fields and
      the global tables. }
    words: array of ShortString;
begin
  Result := 0;
  if (n < 0) or exiting then Exit;
  if bg then Exit(runjob(n, True));
  case nodes[n].kind of
    NSIMPLE: Result := runsimple(n);
    NPIPE: Result := runjob(n, False);
    NBG: Result := runnode(nodes[n].a, True);
    { After a break the rest of the list is left out. }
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
          { Leave when a while condition fails or an until condition holds. }
          if (nodes[n].kind = NWHILE) <> (k = 0) then Break;
          Result := runnode(nodes[n].b, False);
          laststatus := Result;
        end;
        { One loop has been left; an outer one may be next. }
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
        { The number of words is fixed before the first round. }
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
    { A subshell is a job of its own, in a child. }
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

{ The number of the job that %n names, or 0. Without an argument it is the one
  with the highest number. }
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

{ The test command reads its arguments from left to right. i is the next one
  and goes on past what was used; last is the last one. }
{ test / [ }
function testexpr(var i: LongInt; last: LongInt): Boolean; forward;

{ One condition, perhaps with an exclamation mark or in parentheses. }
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
  { Something with an operator after it: a comparison of texts or, with -eq
    and the like, of numbers. }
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
  { A minus sign and one letter, then the thing to look at. }
  if (Length(a) = 2) and (a[1] = '-') and (i + 1 <= last) then
  begin
    b := argstr[i + 1];
    Inc(i, 2);
    case a[2] of
      'n': Exit(b <> '');
      'z': Exit(b = '');
      't': begin atoi(b, x); Exit(isatty(x)); end;
    end;
    { All the others are about a file. One that is not there is always false. }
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
  { A single word is true when it is not empty. }
  Inc(i);
  Result := a <> '';
end;

{ Conditions with -a (and) and -o (or) between them. They bind equally and go
  from left to right. }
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

{ test and [ are the same, but for the bracket at the end. 0 is true, 1 false
  and 2 an error. }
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

{ Runs the built-in command in argstr and returns its status. sv is only for
  exec, whose redirections are to stay. }
function builtin(var sv: TSaved): LongInt;
var cmd, s, d: ShortString; i, j, n, sig, pid: LongInt; nl: Boolean; c: Char;
begin
  Result := 0;
  cmd := argstr[0];
  case cmd of
    ':', 'true': Result := 0;
    'false': Result := 1;
    { cd without an argument goes home, and with a minus sign back. }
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
    { Without arguments, print what is exported. }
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
          { Only a name: export the variable with the value it has. }
          else setvar(argstr[i], getvar(argstr[i]), True);
        end;
    'unset':
      for i := 1 to argc - 1 do unsetvar(argstr[i]);
    { Without arguments, print every variable; otherwise the arguments become
      $1 and up. }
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
    { Drops the first argument, or the first n. }
    'shift':
      begin
        n := 1;
        if argc > 1 then atoi(argstr[1], n);
        if n > nposargs then n := nposargs;
        for i := 0 to nposargs - n - 1 do posargs[i] := posargs[i + n];
        Dec(nposargs, n);
      end;
    { Reads one line, a character at a time, so as not to take away what the
      next command wants to read. The first words go into the first variables,
      and the last one gets all the rest. The status is 1 at the end of the
      input. }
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
        { A last line without its line end is still a line. }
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
    { Everything that runs looks at exiting and stops. The status is that of
      the last command unless one is given. }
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
    { Replaces the shell with a program. Without one, only the redirections
      are made, and they stay. }
    'exec':
      if argc > 1 then
      begin
        sv.n := 0;    { the redirections stay }
        { Drop the word exec itself. }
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
    { Waits for all the jobs in the background, but not for stopped ones. }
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
    { Goes on with a stopped job, or with one from the background. fg gives it
      the terminal and waits; bg lets it run on. }
    'fg', 'bg':
      begin
        if argc > 1 then j := jobarg(argstr[1]) else j := jobarg('');
        if (j = 0) or not jobctl then begin errs(cmd + ': no such job'); Exit(1); end;
        { Say which job it is. }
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
    { kill is built in so that it knows %n, and works when no process can be
      started. }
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
        { The only way to ask for the mask is to set it, so put it back at
          once. }
        n := umask(0);
        umask(n);
        s := '';
        { Three octal digits, the last one first. }
        for i := 1 to 3 do
        begin
          s := Chr(Ord('0') + n and 7) + s;
          n := n shr 3;
        end;
        outs('0' + s + #10);
      end;
    'test', '[': Result := dotest;
    { Runs a file in this shell, so that its variables stay. }
    '.':
      if argc > 1 then Result := sourcefile(argstr[1])
      else begin errs('.: file name needed'); Result := 2; end;
  end;
end;

{ ---- reading and running source ---- }

{ The source to parse is one string. }
procedure setsrc(const s: ShortString);
begin
  srclen := Length(s);
  if srclen > 0 then Move(s[1], src[0], srclen);
end;

{ Adds a line to it, with its line end. A line that would not fit is dropped. }
procedure appendsrc(const s: ShortString);
begin
  if srclen + Length(s) + 1 > MAXSRC then Exit;
  if Length(s) > 0 then Move(s[1], src[srclen], Length(s));
  Inc(srclen, Length(s));
  src[srclen] := #10;
  Inc(srclen);
end;

{ Prints a syntax error, if there is one; the status is 2 then, as in other
  shells. }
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

{ Works out the prompt from PS1: a backslash and a letter stands for the user,
  the host, the directory, or # for root and $ for others. }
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
            { Inside the home directory, a tilde takes its place. }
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
      { The time to say which background jobs are done. }
      reapjobs(True);
      { The second prompt asks for the rest of a command. }
      if more then fdputs(2, getvar('PS2')) else fdputs(2, prompt);
    end;
    if not readline(line) then
    begin
      { ^D: leave the next prompt on a line of its own. }
      if interactive then outs(#10);
      Break;
    end;
    appendsrc(line);
    { The whole command is parsed again with each new line; that is simple,
      and commands are short. }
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

{ Runs a file as if it had been typed here, and then goes on where it was. The
  reader's state and the source are put aside meanwhile, as this can be called
  from the middle of a command. }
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

{ Leaves the shell. _exit rather than Halt, since a child of the shell must
  not run the clean-up of its parent. }
procedure shexit(code: LongInt);
begin
  if interactive and havemodes then tcsetattr(0, TCSADRAIN, ttymodes);
  _exit(code);
end;

{ Every variable of the environment becomes a shell variable, and stays
  exported. }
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
  { The host, the directory and # or $. }
  if getvar('PS1') = '' then setvar('PS1', '\h:\w\$ ', False);
  setvar('PS2', '> ', False);
  arg0 := ParamStr(0);
  nposargs := 0;
  infd := 0;
  inlen := 0; inpos := 0; ineof := False;
  laststatus := 0;
  first := ParamStr(1);
  { sh -c command args: the arguments after the command start at $1. }
  if first = '-c' then
  begin
    for i := 3 to ParamCount do
      if nposargs < 32 then begin posargs[nposargs] := ParamStr(i); Inc(nposargs); end;
    interactive := False;
    shexit(runstring(ParamStr(2)));
  end;
  { A script, and its arguments. }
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
  { Both the input and the messages have to be a terminal. }
  interactive := isatty(0) and isatty(2);
  jobctl := False;
  if interactive then
  begin
    { ^C and the like are for the programs that run, not for the shell. }
    signalnum(SIGINT, SIG_IGN);
    signalnum(SIGQUIT, SIG_IGN);
    signalnum(SIGTERM, SIG_IGN);
    { job control: in our own process group, which holds the terminal }
    shpgrp := getpid;
    if (tcgetpgrp(0) >= 0) then
    begin
      { The shell changes which group has the terminal while it is not in that
        group itself, and must not be stopped for it. }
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
    { What sourcefile restored is not a command to run. }
    srclen := 0;
  end;
  shexit(runinput);
end.
