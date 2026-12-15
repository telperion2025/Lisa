{ chmod.pas - change modes: chmod octal file ..., or chmod [ugoa][+-=][rwxst] file ...
  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program chmod_;
{$mode objfpc}{$H-}
uses cunix;
var i, status, m, nm: LongInt; spec: ShortString; st: TStat;

function apply(old: LongInt; const s: ShortString; var r: LongInt): Boolean;
var i, who, bits: LongInt; op: Char;
begin
  r := old;
  i := 1;
  who := 0;
  while (i <= Length(s)) and (s[i] in ['u', 'g', 'o', 'a']) do
  begin
    case s[i] of
      'u': who := who or $9C0;
      'g': who := who or $438;
      'o': who := who or $207;
      'a': who := who or $FFF;
    end;
    Inc(i);
  end;
  if who = 0 then who := $FFF;
  if (i > Length(s)) or not (s[i] in ['+', '-', '=']) then Exit(False);
  op := s[i];
  Inc(i);
  bits := 0;
  while i <= Length(s) do
  begin
    case s[i] of
      'r': bits := bits or $124;
      'w': bits := bits or $92;
      'x': bits := bits or $49;
      's': bits := bits or $C00;
      't': bits := bits or $200;
    else Exit(False);
    end;
    Inc(i);
  end;
  bits := bits and who;
  case op of
    '+': r := old or bits;
    '-': r := old and not bits;
    '=': r := (old and not who) or bits;
  end;
  Result := True;
end;

begin
  status := 0;
  if ParamCount < 2 then begin errputs('usage: chmod mode file ...' + #10); Halt(1); end;
  spec := ParamStr(1);
  for i := 2 to ParamCount do
  begin
    if stat(ParamStr(i), st) < 0 then begin progerr(ParamStr(i) + ': ' + strerror(errno)); status := 1; Continue; end;
    if not octal(spec, nm) then
      if not apply(st.st_mode and $FFF, spec, nm) then begin progerr('bad mode ' + spec); Halt(1); end;
    m := nm;
    if chmod(ParamStr(i), m) < 0 then begin progerr(ParamStr(i) + ': ' + strerror(errno)); status := 1; end;
  end;
  Halt(status);
end.
