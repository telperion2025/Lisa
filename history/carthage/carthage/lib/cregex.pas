{ cregex.pas - regular expressions for grep, ed and vi: the basic ones
  of ed(1). c a character, . any, [abc] [a-z] [^...] classes, * after any
  of those for none or more, ^ at the start and $ at the end anchor,
  \c a literal c. recomp turns a pattern into a TRegex; rexec finds the
  leftmost longest match in a line and says where it is.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit cregex;

{$mode objfpc}{$H-}{$R-}

interface

const
  MAXRE = 64;                           { the most items in one pattern }

type
  TCharSet = set of Char;
  { One item of a pattern: what a single character has to be, and whether a
    star follows. }
  TReItem = record
    kind: Byte;          { 1 char, 2 any, 3 class }
    c: Char;                            { kind 1: the character }
    cls: TCharSet;                      { kind 3: the characters allowed }
    star: Boolean;                      { none or more of it }
  end;
  { A compiled pattern. }
  TRegex = record
    n: LongInt;                         { items in use }
    bol, eol: Boolean;            { tied to the start or the end of the line }
    icase: Boolean;                     { upper and lower case alike }
    item: array[0..MAXRE - 1] of TReItem;
  end;

{ Compiles pat. False when it is wrong: no closing bracket, a backslash at the
  end, or too many items. }
function recomp(const pat: ShortString; icase: Boolean; var re: TRegex): Boolean;
{ Looks for re in s, starting at character from (1 is the first). mstart is
  the first character that matched and mend the one after the last, so mend -
  mstart is the length, which can be 0. }
function rexec(const re: TRegex; const s: ShortString; from: LongInt; var mstart, mend: LongInt): Boolean;

implementation

function lower(c: Char): Char;
begin
  if c in ['A'..'Z'] then Result := Chr(Ord(c) + 32) else Result := c;
end;

function recomp(const pat: ShortString; icase: Boolean; var re: TRegex): Boolean;
var i: LongInt; neg: Boolean; c, lo: Char; it: TReItem;
begin
  Result := False;
  re.n := 0;
  re.bol := False;
  re.eol := False;
  re.icase := icase;
  i := 1;
  { The caret is an anchor only at the very start of the pattern. }
  if (pat <> '') and (pat[1] = '^') then begin re.bol := True; i := 2; end;
  while i <= Length(pat) do
  begin
    c := pat[i];
    { The dollar sign is an anchor only at the very end. }
    if (c = '$') and (i = Length(pat)) then begin re.eol := True; Break; end;
    if re.n >= MAXRE then Exit;
    it.star := False;
    it.cls := [];
    case c of
      '.': begin it.kind := 2; Inc(i); end;
      '[':
        begin
          it.kind := 3;
          Inc(i);
          neg := (i <= Length(pat)) and (pat[i] = '^');
          if neg then Inc(i);
          { A closing bracket right after the opening one is an ordinary
            member. }
          if (i <= Length(pat)) and (pat[i] = ']') then begin Include(it.cls, ']'); Inc(i); end;
          while (i <= Length(pat)) and (pat[i] <> ']') do
          begin
            lo := pat[i];
            { x-y is a range, unless the minus sign is the last thing in the
              class. }
            if (i + 2 <= Length(pat)) and (pat[i + 1] = '-') and (pat[i + 2] <> ']') then
            begin
              for c := lo to pat[i + 2] do Include(it.cls, c);
              Inc(i, 3);
            end
            else
            begin
              Include(it.cls, lo);
              Inc(i);
            end;
          end;
          if i > Length(pat) then Exit;    { no ] }
          Inc(i);
          { Without regard to case, each letter brings its other case along. }
          if icase then
            for c := 'A' to 'Z' do
              if (c in it.cls) or (Chr(Ord(c) + 32) in it.cls) then
                it.cls := it.cls + [c, Chr(Ord(c) + 32)];
          { Everything except what was listed. }
          if neg then it.cls := [#1..#255] - it.cls;
        end;
      '\':
        begin
          { A backslash with nothing after it. }
          if i = Length(pat) then Exit;
          it.kind := 1;
          it.c := pat[i + 1];
          Inc(i, 2);
        end;
    else
      begin
        it.kind := 1;
        it.c := c;
        Inc(i);
      end;
    end;
    { Letters are kept in lower case, and one() below lowers the text too. }
    if icase and (it.kind = 1) then it.c := lower(it.c);
    { A star belongs to the item just read. At the start of a pattern there is
      none, and then the star was taken as a plain character above. }
    if (i <= Length(pat)) and (pat[i] = '*') then
    begin
      it.star := True;
      Inc(i);
    end;
    re.item[re.n] := it;
    Inc(re.n);
  end;
  Result := True;
end;

{ Does character c fit item k? }
function one(const re: TRegex; k: LongInt; c: Char): Boolean;
begin
  case re.item[k].kind of
    1: if re.icase then Result := lower(c) = re.item[k].c else Result := c = re.item[k].c;
    2: Result := True;
    3: Result := c in re.item[k].cls;
  else Result := False;
  end;
end;

{ match items k.. at s[i..]; returns the end (index after) or -1 }
function matchhere(const re: TRegex; k: LongInt; const s: ShortString; i: LongInt): LongInt;
var j, r: LongInt;
begin
  while k < re.n do
  begin
    { A starred item: take as many as there are, then give them back one by
      one until the rest of the pattern fits. }
    if re.item[k].star then
    begin
      j := i;
      while (j <= Length(s)) and one(re, k, s[j]) do Inc(j);
      { longest first }
      while j >= i do
      begin
        { The rest of the pattern is tried by calling itself; it goes as deep
          as there are stars. }
        r := matchhere(re, k + 1, s, j);
        if r >= 0 then Exit(r);
        Dec(j);
      end;
      Exit(-1);
    end;
    if (i > Length(s)) or not one(re, k, s[i]) then Exit(-1);
    Inc(i);
    Inc(k);
  end;
  { All items used up. With a dollar sign the line has to end here too. }
  if re.eol and (i <= Length(s)) then Exit(-1);
  Result := i;
end;

function rexec(const re: TRegex; const s: ShortString; from: LongInt; var mstart, mend: LongInt): Boolean;
var i, e: LongInt;
begin
  { Tied to the start: there is one place to try, and none when the search
    begins further on. }
  if re.bol then
  begin
    if from > 1 then Exit(False);
    e := matchhere(re, 0, s, 1);
    if e >= 0 then begin mstart := 1; mend := e; Exit(True); end;
    Exit(False);
  end;
  { One past the end is tried as well, because a pattern can match nothing. }
  for i := from to Length(s) + 1 do
  begin
    e := matchhere(re, 0, s, i);
    if e >= 0 then
    begin
      mstart := i;
      mend := e;
      Exit(True);
    end;
  end;
  Result := False;
end;

end.
