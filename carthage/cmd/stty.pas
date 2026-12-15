{ stty.pas - show or set terminal modes: stty [-a] [echo|-echo]
  [icanon|-icanon] [isig|-isig] [raw|cooked|sane] [intr c] [erase c] [kill c]
  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program stty;
{$mode objfpc}{$H-}
uses cunix;
var t: TTermios; i: LongInt; a: ShortString; rows, cols: LongInt;

function cc(c: Byte): ShortString;
begin
  if c = 0 then Result := '<undef>'
  else if c < 32 then Result := '^' + Chr(c + 64)
  else if c = 127 then Result := '^?'
  else Result := Chr(c);
end;

function flag(on: Boolean; const name: ShortString): ShortString;
begin
  if on then Result := name + ' ' else Result := '-' + name + ' ';
end;

function ccval(const s: ShortString): Byte;
begin
  if (Length(s) = 2) and (s[1] = '^') then
  begin
    if s[2] = '?' then Result := 127 else Result := Ord(UpCase(s[2])) - 64;
  end
  else if s <> '' then Result := Ord(s[1])
  else Result := 0;
end;

procedure setl(bits: LongWord; on: Boolean);
begin
  if on then t.c_lflag := t.c_lflag or bits else t.c_lflag := t.c_lflag and not bits;
end;

begin
  if tcgetattr(0, t) < 0 then begin progerr('standard input is not a terminal'); Halt(1); end;
  if (ParamCount = 0) or (ParamStr(1) = '-a') then
  begin
    winsize(0, rows, cols);
    outln('rows ' + itoa(rows) + '; columns ' + itoa(cols) + ';');
    outln(flag((t.c_lflag and ICANON) <> 0, 'icanon') + flag((t.c_lflag and ISIG) <> 0, 'isig') +
      flag((t.c_lflag and ECHO) <> 0, 'echo') + flag((t.c_lflag and ECHOE) <> 0, 'echoe') +
      flag((t.c_lflag and ECHOK) <> 0, 'echok') + flag((t.c_iflag and ICRNL) <> 0, 'icrnl') +
      flag((t.c_iflag and IXON) <> 0, 'ixon') + flag((t.c_oflag and ONLCR) <> 0, 'onlcr'));
    outln('intr = ' + cc(t.c_cc[VINTR]) + '; quit = ' + cc(t.c_cc[VQUIT]) + '; erase = ' +
      cc(t.c_cc[VERASE]) + '; kill = ' + cc(t.c_cc[VKILL]) + '; eof = ' + cc(t.c_cc[VEOF]) +
      '; susp = ' + cc(t.c_cc[VSUSP]) + ';');
    Halt(0);
  end;
  i := 1;
  while i <= ParamCount do
  begin
    a := ParamStr(i);
    case a of
      'echo': setl(ECHO or ECHOE or ECHOK, True);
      '-echo': setl(ECHO or ECHOE or ECHOK, False);
      'icanon': setl(ICANON, True);
      '-icanon': setl(ICANON, False);
      'isig': setl(ISIG, True);
      '-isig': setl(ISIG, False);
      'raw': begin setl(ICANON or ISIG or ECHO, False); t.c_cc[VMIN] := 1; t.c_cc[VTIME] := 0; end;
      'cooked', 'sane':
        begin
          setl(ICANON or ISIG or ECHO or ECHOE or ECHOK or IEXTEN, True);
          t.c_iflag := t.c_iflag or ICRNL or IXON;
          t.c_oflag := t.c_oflag or OPOST or ONLCR;
        end;
      'intr', 'erase', 'kill', 'eof', 'quit', 'susp':
        begin
          Inc(i);
          case a of
            'intr': t.c_cc[VINTR] := ccval(ParamStr(i));
            'erase': t.c_cc[VERASE] := ccval(ParamStr(i));
            'kill': t.c_cc[VKILL] := ccval(ParamStr(i));
            'eof': t.c_cc[VEOF] := ccval(ParamStr(i));
            'quit': t.c_cc[VQUIT] := ccval(ParamStr(i));
            'susp': t.c_cc[VSUSP] := ccval(ParamStr(i));
          end;
        end;
    else
      begin
        progerr('unknown mode ' + a);
        Halt(1);
      end;
    end;
    Inc(i);
  end;
  if tcsetattr(0, TCSADRAIN, t) < 0 then begin perror('stty'); Halt(1); end;
end.
