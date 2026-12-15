{ cregex.pas - regular expressions for grep, ed and vi: the basic ones
  of ed(1). c a character, . any, [abc] [a-z] [^...] classes, * after any
  of those for none or more, ^ at the start and $ at the end anchor,
  \c a literal c. recomp turns a pattern into a TRegex; rexec finds the
  leftmost longest match in a line and says where it is.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit cregex;

{$mode objfpc}{$H-}{$R-}

interface

const
  MAXRE = 64;

type
  TCharSet = set of Char;
  TReItem = record
    kind: Byte;          { 1 char, 2 any, 3 class }
    c: Char;
    cls: TCharSet;
    star: Boolean;
  end;
  TRegex = record
    n: LongInt;
    bol, eol: Boolean;
    icase: Boolean;
    item: array[0..MAXRE - 1] of TReItem;
  end;

function recomp(const pat: ShortString; icase: Boolean; var re: TRegex): Boolean;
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
  if (pat <> '') and (pat[1] = '^') then begin re.bol := True; i := 2; end;
  while i <= Length(pat) do
  begin
    c := pat[i];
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
          if (i <= Length(pat)) and (pat[i] = ']') then begin Include(it.cls, ']'); Inc(i); end;
          while (i <= Length(pat)) and (pat[i] <> ']') do
          begin
            lo := pat[i];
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
          if icase then
            for c := 'A' to 'Z' do
              if (c in it.cls) or (Chr(Ord(c) + 32) in it.cls) then
                it.cls := it.cls + [c, Chr(Ord(c) + 32)];
          if neg then it.cls := [#1..#255] - it.cls;
        end;
      '\':
        begin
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
    if icase and (it.kind = 1) then it.c := lower(it.c);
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
    if re.item[k].star then
    begin
      j := i;
      while (j <= Length(s)) and one(re, k, s[j]) do Inc(j);
      { longest first }
      while j >= i do
      begin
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
  if re.eol and (i <= Length(s)) then Exit(-1);
  Result := i;
end;

function rexec(const re: TRegex; const s: ShortString; from: LongInt; var mstart, mend: LongInt): Boolean;
var i, e: LongInt;
begin
  if re.bol then
  begin
    if from > 1 then Exit(False);
    e := matchhere(re, 0, s, 1);
    if e >= 0 then begin mstart := 1; mend := e; Exit(True); end;
    Exit(False);
  end;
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
