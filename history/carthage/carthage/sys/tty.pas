{ tty.pas - terminals (roadmap steps 926, 935 and 938): the line
  discipline (canonical editing with erase, word erase and kill, echo,
  the interrupt, quit and suspend characters, job control), the console
  (the screen, cons.pas, and the keyboard through the COPS) and the two
  serial ports on the Z8530.

  The keyboard [C, Lisa Hardware Reference Manual; LISA_OS/LIBHW
  LEGENDS and DRIVERS; lisarun cops.pas]: the COPS sends bytes through
  the keyboard VIA's port A with a CA1 interrupt on level 2. A key is
  drrr nnnn (d = 1 down); $80 starts a reset code ($FB the soft power
  button, $Ey the clock's reply to command $02); $00 starts a mouse
  report (dx, dy), which the console ignores. The keys are the Final US
  layout from LEGENDS: shift $7E, alpha lock $7D, option $7C, the Apple
  key $7F (a control key here, as under Xenix), the keypad's Clear $20
  (escape) and its arrows $22 $23 $27 $2B (VT100 cursor keys).

  The serial ports [C, RM248.E; Z8530 data sheet; lisarun scc.pas]:
  channel B control $FCD241, channel A $FCD243, data 4 bytes above.
  Port B at 9600 baud from the 3.6864 MHz RTxC clock (time constant 10
  at x16), port A from the 4 MHz PCLK; receive interrupts on level 6,
  output polled.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit tty;

{$mode objfpc}{$H-}{$R-}{$Q-}

interface

uses kern, sysent;

const
  NTTY = 3;
  TTY_CONSOLE = 0;
  TTY_A = 1;
  TTY_B = 2;

var
  ttys: array[0..NTTY - 1] of TTty;
  powerpressed: Boolean;
  cops_clock_ok: Boolean;

procedure ttyinit;
procedure ttyinput(tp: PTty; c: Char);
function ttopen(tp: PTty; flag: LongInt): LongInt;
procedure ttclose(tp: PTty);
function ttread(tp: PTty; ua: LongWord; n: LongInt; flag: LongInt; var done: LongInt): LongInt;
function ttwrite(tp: PTty; ua: LongWord; n: LongInt; var done: LongInt): LongInt;
function ttioctl(tp: PTty; cmd: LongWord; ua: LongWord): LongInt;
procedure kbdintr;
procedure sccintr;
procedure copscmd(c: Byte);
procedure ttyoutput(tp: PTty; c: Char);
procedure readcopsclock;
procedure sccputc(ch: LongInt; c: Char);
{ sends c on channel ch (0 = A) when the transmitter is free; False if
  it stays busy (no printer, or one that is off line) }
function sccsend(ch: LongInt; c: Char): Boolean;

implementation

uses machdep, cons;

const
  { The keyboard VIA's registers, 2 bytes apart. }
  KB_ORB = KBVIA + 0;
  KB_ORA = KBVIA + 2;
  KB_DDRA = KBVIA + 6;
  KB_PCR = KBVIA + 24;
  KB_IFR = KBVIA + 26;
  KB_IER = KBVIA + 28;
  KB_ORANH = KBVIA + 30;

  { The serial chip's control and data addresses. }
  SCC_BCTL = $FCD241;
  SCC_ACTL = $FCD243;
  SCC_BDATA = $FCD245;
  SCC_ADATA = $FCD247;

  { The modifier keys held down, bits of kbmods. }
  CTRL = 1; SHIFT = 2; CAPS = 4; OPTION = 8;

  { Final US, keycodes $40-$7F [C, LIBHW LEGENDS; scripts/lisa-type.py] }
  PRIMARY: string[64] =
    '-=\'#0'p'#8#13#0 + #13'0'#0#0'/1'#0#0 + '90uijk[]' + 'ml;'' ,.o' +
    'e6785rty' + '`fghvcbn' + 'a2341qsw' + #9'zxd'#0#0#0#0;
  SHIFTED: string[64] =
    '_+|'#0'P'#8#13#0 + #13'0'#0#0'?1'#0#0 + '()UIJK{}' + 'ML:" <>O' +
    'E^&*%RTY' + '~FGHVCBN' + 'A@#$!QSW' + #9'ZXD'#0#0#0#0;
  { keypad $20-$2F: Clear - Left Right 7 8 9 Up 4 5 6 Down . 2 3 Enter }
  KEYPAD: string[16] = #27'-LR789U456D.23'#13;

var
  { kbstate: 0 a key is next, 1 after $80, 2 and 3 mouse bytes, 4 the clock's
    bytes. }
  kbstate: LongInt;
  kbmods: LongInt;
  clockbytes: array[0..5] of Byte;
  clockn: LongInt;

{ ---- output ---- }

{ The console draws at once. }
procedure consoutput(tp: PTty; c: Char);
begin
  cnputc(c);
end;

procedure sccputc(ch: LongInt; c: Char);
begin
  sccsend(ch, c);
end;

{ Bit 2 of RR0: the transmit buffer is empty. }
function sccsend(ch: LongInt; c: Char): Boolean;
var ctl, data: LongWord; n: LongInt;
begin
  if ch = 0 then
  begin
    ctl := SCC_ACTL; data := SCC_ADATA;
  end
  else
  begin
    ctl := SCC_BCTL; data := SCC_BDATA;
  end;
  n := 0;
  while ((peekb(ctl) and 4) = 0) and (n < 100000) do Inc(n);
  Result := (peekb(ctl) and 4) <> 0;
  if Result then pokeb(data, Ord(c));
end;

{ serial output goes through a queue the transmit interrupt empties, so
  a slow line (or no cable) holds up only the process writing to it.
  From an interrupt (echo) a full queue drops the character. }
procedure serialoutput(tp: PTty; c: Char);
var s: Word; data, ctl: LongWord;
begin
  if tp^.unit_ = 0 then begin ctl := SCC_ACTL; data := SCC_ADATA; end
  else begin ctl := SCC_BCTL; data := SCC_BDATA; end;
  s := spltty;
  { Nothing being sent: start at once. Otherwise queue it for the interrupt. }
  if not tp^.busy and ((peekb(ctl) and 4) <> 0) then
  begin
    tp^.busy := True;
    pokeb(data, Ord(c));
  end
  else if tp^.outcount < Length(tp^.outq) then
  begin
    tp^.outq[(tp^.outhead + tp^.outcount) mod Length(tp^.outq)] := c;
    Inc(tp^.outcount);
  end;
  splx(s);
end;

{ the transmitter of tp is empty: send the next character }
procedure sccstart(tp: PTty; ctl, data: LongWord);
begin
  if tp^.outcount > 0 then
  begin
    pokeb(data, Ord(tp^.outq[tp^.outhead]));
    tp^.outhead := (tp^.outhead + 1) mod Length(tp^.outq);
    Dec(tp^.outcount);
    tp^.busy := True;
    { A writer waiting for room is woken when most of the queue is gone. }
    if tp^.outcount = Length(tp^.outq) div 4 then wakeup(@tp^.outcount);
  end
  else
  begin
    pokeb(ctl, $28);          { reset the transmit interrupt pending }
    tp^.busy := False;
    wakeup(@tp^.outcount);
  end;
end;

{ Output processing: a new line gets a carriage return, and the column is kept
  for tabs. }
procedure ttyoutput(tp: PTty; c: Char);
begin
  if ((tp^.t.c_oflag and OPOST) <> 0) and ((tp^.t.c_oflag and ONLCR) <> 0) and (c = #10) then
  begin
    tp^.output(tp, #13);
    tp^.column := 0;
  end;
  tp^.output(tp, c);
  case c of
    #13: tp^.column := 0;
    #8: if tp^.column > 0 then Dec(tp^.column);
    #9: tp^.column := (tp^.column + 8) and not 7;
    #10: ;
  else
    if c >= ' ' then Inc(tp^.column);
  end;
end;

{ Shows a character that was typed. Control characters come out as ^X if
  ECHOCTL is on. }
procedure ttecho(tp: PTty; c: Char);
begin
  { ECHONL shows the end of the line even where the rest is hidden, as for a
    password. }
  if (tp^.t.c_lflag and ECHO) = 0 then
  begin
    if (c = #10) and ((tp^.t.c_lflag and ECHONL) <> 0) then ttyoutput(tp, c);
    Exit;
  end;
  if (c < ' ') and (c <> #10) and (c <> #9) and (c <> #13) and ((tp^.t.c_lflag and ECHOCTL) <> 0) then
  begin
    ttyoutput(tp, '^');
    ttyoutput(tp, Chr(Ord(c) + 64));
  end
  else if c = #127 then
  begin
    ttyoutput(tp, '^');
    ttyoutput(tp, '?');
  end
  else ttyoutput(tp, c);
end;

{ ---- input ---- }

{ Puts a character where ttread will find it. A full queue loses it. }
procedure putinq(tp: PTty; w: Word);
begin
  if tp^.incount >= Length(tp^.inq) then Exit;
  tp^.inq[tp^.intail] := w;
  tp^.intail := (tp^.intail + 1) mod Length(tp^.inq);
  Inc(tp^.incount);
end;

{ Forgets everything typed so far. }
procedure flushinput(tp: PTty);
begin
  tp^.inhead := 0;
  tp^.intail := 0;
  tp^.incount := 0;
  tp^.linelen := 0;
end;

{ Takes the last character off the line and off the screen. }
procedure rubout(tp: PTty);
var c: Char;
begin
  if tp^.linelen = 0 then Exit;
  Dec(tp^.linelen);
  c := tp^.line[tp^.linelen];
  if (tp^.t.c_lflag and ECHO) = 0 then Exit;
  { A control character was shown as two. }
  if (tp^.t.c_lflag and ECHOE) <> 0 then
  begin
    ttyoutput(tp, #8); ttyoutput(tp, ' '); ttyoutput(tp, #8);
    if ((c < ' ') or (c = #127)) and ((tp^.t.c_lflag and ECHOCTL) <> 0) and (c <> #9) then
    begin
      ttyoutput(tp, #8); ttyoutput(tp, ' '); ttyoutput(tp, #8);
    end;
  end
  else ttecho(tp, Chr(tp^.t.c_cc[VERASE]));
end;

{ Everything typed or received comes through here, one character at a time, at
  interrupt time. }
procedure ttyinput(tp: PTty; c: Char);
var i: LongInt; cc: PByte;
begin
  cc := @tp^.t.c_cc[0];
  { First the changes that c_iflag asks for. }
  if (tp^.t.c_iflag and ISTRIP) <> 0 then c := Chr(Ord(c) and $7F);
  if c = #13 then
  begin
    if (tp^.t.c_iflag and IGNCR) <> 0 then Exit;
    if (tp^.t.c_iflag and ICRNL) <> 0 then c := #10;
  end
  else if (c = #10) and ((tp^.t.c_iflag and INLCR) <> 0) then c := #13;
  { Then ^S and ^Q. }
  if (tp^.t.c_iflag and IXON) <> 0 then
  begin
    if Ord(c) = cc[VSTOP] then
    begin
      tp^.stopped := True;
      Exit;
    end;
    if Ord(c) = cc[VSTART] then
    begin
      tp^.stopped := False;
      wakeup(@tp^.stopped);
      Exit;
    end;
  end;
  { Then the characters that send signals to the foreground process group. }
  if (tp^.t.c_lflag and ISIG) <> 0 then
  begin
    if (Ord(c) = cc[VINTR]) or (Ord(c) = cc[VQUIT]) or (Ord(c) = cc[VSUSP]) then
    begin
      if (tp^.t.c_lflag and NOFLSH) = 0 then flushinput(tp);
      ttecho(tp, c);
      ttyoutput(tp, #10);
      if Ord(c) = cc[VINTR] then gsignal(tp^.pgrp, SIGINT)
      else if Ord(c) = cc[VQUIT] then gsignal(tp^.pgrp, SIGQUIT)
      else gsignal(tp^.pgrp, SIGTSTP);
      wakeup(tp);
      Exit;
    end;
  end;
  { Then the editing of a line: nothing reaches the program before the end of
    the line. }
  if (tp^.t.c_lflag and ICANON) <> 0 then
  begin
    if (Ord(c) = cc[VERASE]) or (c = #127) or (c = #8) then
    begin
      rubout(tp);
      Exit;
    end;
    { ^U takes the whole line. }
    if Ord(c) = cc[VKILL] then
    begin
      if ((tp^.t.c_lflag and ECHOKE) <> 0) and ((tp^.t.c_lflag and ECHOE) <> 0) then
        while tp^.linelen > 0 do rubout(tp)
      else
      begin
        ttecho(tp, c);
        ttyoutput(tp, #10);
        tp^.linelen := 0;
      end;
      Exit;
    end;
    { ^W takes the word before the cursor and the blanks after it. }
    if Ord(c) = cc[VWERASE] then
    begin
      while (tp^.linelen > 0) and (tp^.line[tp^.linelen - 1] = ' ') do rubout(tp);
      while (tp^.linelen > 0) and (tp^.line[tp^.linelen - 1] <> ' ') do rubout(tp);
      Exit;
    end;
    { ^R shows the line again. }
    if Ord(c) = cc[VREPRINT] then
    begin
      ttecho(tp, c);
      ttyoutput(tp, #10);
      for i := 0 to tp^.linelen - 1 do ttecho(tp, tp^.line[i]);
      Exit;
    end;
    { ^D gives the program what there is. On an empty line that is the end of
      the file, marked with $100. }
    if Ord(c) = cc[VEOF] then
    begin
      for i := 0 to tp^.linelen - 1 do putinq(tp, Ord(tp^.line[i]));
      if tp^.linelen = 0 then putinq(tp, $100);
      tp^.linelen := 0;
      wakeup(tp);
      Exit;
    end;
    { The line is finished. }
    if (c = #10) or ((cc[VEOL] <> $FF) and (Ord(c) = cc[VEOL])) then
    begin
      ttecho(tp, c);
      for i := 0 to tp^.linelen - 1 do putinq(tp, Ord(tp^.line[i]));
      putinq(tp, Ord(c));
      tp^.linelen := 0;
      wakeup(tp);
      Exit;
    end;
    { Any other character goes into the line, or beeps when that is full. }
    if tp^.linelen < 255 then
    begin
      tp^.line[tp^.linelen] := c;
      Inc(tp^.linelen);
      ttecho(tp, c);
    end
    else ttyoutput(tp, #7);
    Exit;
  end;
  { Not canonical: each character at once. }
  putinq(tp, Ord(c));
  ttecho(tp, c);
  wakeup(tp);
end;

{ ---- the keyboard ---- }

{ The keyboard belongs to the console. }
procedure kbdchar(c: Char);
begin
  ttyinput(@ttys[TTY_CONSOLE], c);
end;

procedure kbdstr(const s: ShortString);
var i: LongInt;
begin
  for i := 1 to Length(s) do kbdchar(s[i]);
end;

{ A key went down. Modifiers are remembered, the others give characters. }
procedure keydown(code: LongInt);
var c: Char; k: Char;
begin
  case code of
    $7E: kbmods := kbmods or SHIFT;
    $7D: kbmods := kbmods xor CAPS;
    $7C: kbmods := kbmods or OPTION;
    $7F: kbmods := kbmods or CTRL;
    { The keypad; the arrows send what a VT100's do. }
    $20..$2F:
      begin
        k := KEYPAD[code - $20 + 1];
        case k of
          'L': kbdstr(#27'[D');
          'R': kbdstr(#27'[C');
          'U': kbdstr(#27'[A');
          'D': kbdstr(#27'[B');
        else
          kbdchar(k);
        end;
      end;
    $40..$7B:
      begin
        { $4E is the other Option key. }
        if code = $4E then
        begin
          kbmods := kbmods or OPTION;
          Exit;
        end;
        if (kbmods and SHIFT) <> 0 then c := SHIFTED[code - $40 + 1]
        else c := PRIMARY[code - $40 + 1];
        { No character on this key. }
        if c = #0 then Exit;
        if ((kbmods and CAPS) <> 0) and (c >= 'a') and (c <= 'z') then
          c := Chr(Ord(c) - 32);
        { The Apple key with a letter gives a control character. }
        if (kbmods and CTRL) <> 0 then
        begin
          if (c >= 'a') and (c <= 'z') then c := Chr(Ord(c) - 96)
          else if (c >= '@') and (c <= '_') then c := Chr(Ord(c) - 64)
          else if c = '?' then c := #127
          else if c = ' ' then c := #0;
        end;
        kbdchar(c);
      end;
  end;
end;

{ Only the modifiers matter when a key goes up; alpha lock stays as it is
  until the next press. }
procedure keyup(code: LongInt);
begin
  case code of
    $7E: kbmods := kbmods and not SHIFT;
    $7C, $4E: kbmods := kbmods and not OPTION;
    $7F: kbmods := kbmods and not CTRL;
  end;
end;

{ Two decimal digits in one byte. }
function bcd(b: Byte): LongInt; inline;
begin
  Result := (b shr 4) * 10 + (b and 15);
end;

procedure clockdone;
var y, day, h, m, s, yr, days: LongInt;
begin
  { $Ey dd dh hm ms st: year 1980+y, day of year ddd, hh mm ss }
  y := clockbytes[0] and 15;
  day := (clockbytes[1] shr 4) * 100 + (clockbytes[1] and 15) * 10 + (clockbytes[2] shr 4);
  h := (clockbytes[2] and 15) * 10 + (clockbytes[3] shr 4);
  m := (clockbytes[3] and 15) * 10 + (clockbytes[4] shr 4);
  s := (clockbytes[4] and 15) * 10 + (clockbytes[5] shr 4);
  days := 0;
  { Whole years since 1970; no year up to 1995 breaks the rule of four. }
  for yr := 1970 to 1980 + y - 1 do
    if (yr mod 4 = 0) then Inc(days, 366) else Inc(days, 365);
  if day < 1 then day := 1;
  days := days + day - 1;
  { What the time was at boot, so that curtime is right now. }
  boottime := days * 86400 + h * 3600 + m * 60 + s - LongInt(ticks div HZ);
  cops_clock_ok := True;
end;

{ One byte from the COPS. What it means depends on those before it. }
procedure copsbyte(b: Byte);
begin
  case kbstate of
    0:
      if b = $80 then kbstate := 1
      else if b = $00 then kbstate := 2
      else if (b and $80) <> 0 then keydown(b and $7F)
      else keyup(b);
    1:
      begin
        kbstate := 0;
        if b = $FB then powerpressed := True
        else if (b and $F0) = $E0 then
        begin
          clockbytes[0] := b;
          clockn := 1;
          kbstate := 4;
        end
        else kbmods := 0;     { keyboard (re)plugged: its id }
      end;
    2: kbstate := 3;          { mouse dx }
    3: kbstate := 0;          { mouse dy }
    4:
      begin
        clockbytes[clockn] := b;
        Inc(clockn);
        if clockn = 6 then
        begin
          kbstate := 0;
          clockdone;
        end;
      end;
  end;
end;

{ Level 2: take every byte the COPS has ready, but no more than 16 at a time. }
procedure kbdintr;
var n: LongInt;
begin
  n := 0;
  while ((peekb(KB_IFR) and 2) <> 0) and (n < 16) do
  begin
    copsbyte(peekb(KB_ORA));
    Inc(n);
  end;
end;

{ Sends the COPS a command. It reads port A just after CRDY falls, so the byte
  is driven out then, for a short time only. }
procedure copscmd(c: Byte);
var s: Word; n: LongInt;
begin
  s := splhigh;
  pokeb(KB_ORANH, c);
  n := 0;
  while ((peekb(KB_ORB) and $40) = 0) and (n < 100000) do Inc(n);
  n := 0;
  while ((peekb(KB_ORB) and $40) <> 0) and (n < 100000) do Inc(n);
  pokeb(KB_DDRA, $FF);
  for n := 0 to 8 do peekb(KB_ORB);
  pokeb(KB_DDRA, 0);
  splx(s);
end;

{ Asks for the time; the answer comes as bytes to copsbyte. }
procedure readcopsclock;
begin
  copscmd($02);
end;

{ ---- the Z8530 ---- }

{ Writes a register of the serial chip: its number, then the value. }
procedure sccw(ctl: LongWord; reg, v: Byte);
begin
  pokeb(ctl, reg);
  pokeb(ctl, v);
end;

{ Sets up one channel for 9600 baud, 8 bits, no parity. }
procedure sccinitch(ctl: LongWord; rtxc: Boolean);
begin
  sccw(ctl, 4, $44);          { x16 clock, 1 stop bit, no parity }
  sccw(ctl, 3, $C0);          { receive 8 bits }
  sccw(ctl, 5, $E2);          { DTR, transmit 8 bits, RTS }
  sccw(ctl, 11, $50);         { receive and transmit clocks from the BRG }
  if rtxc then
  begin
    sccw(ctl, 12, 10);        { 9600 baud from 3.6864 MHz }
    sccw(ctl, 13, 0);
    sccw(ctl, 14, $01);       { BRG on, from RTxC }
  end
  else
  begin
    sccw(ctl, 12, 11);        { 9600 baud from 4 MHz }
    sccw(ctl, 13, 0);
    sccw(ctl, 14, $03);       { BRG on, from PCLK }
  end;
  sccw(ctl, 3, $C1);          { receiver on }
  sccw(ctl, 5, $EA);          { transmitter on }
  sccw(ctl, 15, 0);
  sccw(ctl, 1, $12);          { interrupts on every character received, and transmitter empty }
end;

procedure sccinit;
begin
  peekb(SCC_ACTL);
  sccw(SCC_ACTL, 9, $C0);     { hardware reset }
  sccinitch(SCC_ACTL, False);
  sccinitch(SCC_BCTL, True);
  sccw(SCC_ACTL, 9, $08);     { master interrupt enable }
end;

{ Level 6, for both channels. First the transmitters, then the status changes
  that are ignored, then all that was received. }
procedure sccintr;
var n: LongInt; rr3: Byte;
begin
  { RR3, on channel A: which interrupts are pending }
  pokeb(SCC_ACTL, 3);
  rr3 := peekb(SCC_ACTL);
  if (rr3 and $02) <> 0 then sccstart(@ttys[TTY_B], SCC_BCTL, SCC_BDATA);
  if (rr3 and $10) <> 0 then sccstart(@ttys[TTY_A], SCC_ACTL, SCC_ADATA);
  if (rr3 and $09) <> 0 then
  begin
    pokeb(SCC_BCTL, $10);     { reset external/status interrupts }
    pokeb(SCC_ACTL, $10);
  end;
  n := 0;
  while ((peekb(SCC_BCTL) and 1) <> 0) and (n < 32) do
  begin
    ttyinput(@ttys[TTY_B], Chr(peekb(SCC_BDATA)));
    Inc(n);
  end;
  n := 0;
  while ((peekb(SCC_ACTL) and 1) <> 0) and (n < 32) do
  begin
    ttyinput(@ttys[TTY_A], Chr(peekb(SCC_ADATA)));
    Inc(n);
  end;
  pokeb(SCC_ACTL, $38);       { reset the highest interrupt under service }
end;

{ ---- open, read, write, ioctl ---- }

{ The settings of a terminal that nobody has changed. }
procedure defaults(tp: PTty);
var i: LongInt;
begin
  tp^.t.c_iflag := ICRNL or IXON or BRKINT;
  tp^.t.c_oflag := OPOST or ONLCR;
  tp^.t.c_cflag := CS8 or CREAD or HUPCL;
  tp^.t.c_lflag := ECHO or ECHOE or ECHOKE or ECHOCTL or ICANON or ISIG or IEXTEN;
  for i := 0 to NCCS - 1 do tp^.t.c_cc[i] := $FF;
  { The usual keys: ^D, backspace, ^W, ^U, ^R, ^C, ^backslash, ^Z, ^Q, ^S. }
  tp^.t.c_cc[VEOF] := 4;
  tp^.t.c_cc[VERASE] := 8;
  tp^.t.c_cc[VWERASE] := 23;
  tp^.t.c_cc[VKILL] := 21;
  tp^.t.c_cc[VREPRINT] := 18;
  tp^.t.c_cc[VINTR] := 3;
  tp^.t.c_cc[VQUIT] := 28;
  tp^.t.c_cc[VSUSP] := 26;
  tp^.t.c_cc[VSTART] := 17;
  tp^.t.c_cc[VSTOP] := 19;
  tp^.t.c_cc[VMIN] := 1;
  tp^.t.c_cc[VTIME] := 0;
  tp^.t.c_ispeed := 9600;
  tp^.t.c_ospeed := 9600;
  tp^.stopped := False;
  flushinput(tp);
end;

{ All three terminals, then the chips behind them. }
procedure ttyinit;
var i: LongInt;
begin
  for i := 0 to NTTY - 1 do
  begin
    bzero(@ttys[i], SizeOf(TTty));
    ttys[i].dev := i;
    defaults(@ttys[i]);
  end;
  ttys[TTY_CONSOLE].output := @consoutput;
  ttys[TTY_CONSOLE].ws.ws_row := nrows;
  ttys[TTY_CONSOLE].ws.ws_col := ncols;
  ttys[TTY_A].output := @serialoutput;
  ttys[TTY_A].unit_ := 0;
  ttys[TTY_A].ws.ws_row := 24;
  ttys[TTY_A].ws.ws_col := 80;
  ttys[TTY_B].output := @serialoutput;
  ttys[TTY_B].unit_ := 1;
  ttys[TTY_B].ws.ws_row := 24;
  ttys[TTY_B].ws.ws_col := 80;
  { the keyboard VIA: CA1 interrupts only }
  pokeb(KB_IER, $7F);
  while (peekb(KB_IFR) and 2) <> 0 do peekb(KB_ORA);
  pokeb(KB_IER, $82);
  sccinit;
end;

{ Opens a terminal. For a session leader without one it becomes the
  controlling terminal. }
function ttopen(tp: PTty; flag: LongInt): LongInt;
var p: PProc;
begin
  p := curproc;
  if not tp^.isopen then
  begin
    defaults(tp);
    tp^.isopen := True;
  end;
  if ((flag and O_NOCTTY) = 0) and (p^.session = p^.pid) and (p^.ttyp = nil) and (tp^.session = 0) then
  begin
    p^.ttyp := tp;
    tp^.session := p^.session;
    tp^.pgrp := p^.pgrp;
  end;
  Result := 0;
end;

procedure ttclose(tp: PTty);
begin
  flushinput(tp);
end;

{ Job control: a background process that uses the terminal is stopped, unless
  it ignores or blocks the signal. }
function bgcheck(tp: PTty; sig: LongInt): LongInt;
var p: PProc;
begin
  Result := 0;
  p := curproc;
  if (p^.ttyp <> tp) or (tp^.pgrp = 0) or (p^.pgrp = tp^.pgrp) then Exit;
  if ((p^.sigignore and sigbit(sig)) <> 0) or ((p^.sigmask and sigbit(sig)) <> 0) then
  begin
    if sig = SIGTTIN then Result := EIO;
    Exit;
  end;
  gsignal(p^.pgrp, sig);
  Result := EINTR;
end;

{ Waits for input, then copies it out. In canonical mode that is one line at
  most. }
function ttread(tp: PTty; ua: LongWord; n: LongInt; flag: LongInt; var done: LongInt): LongInt;
var
  s: Word;
  w: Word;
  c: Byte;
  canon: Boolean;
  minchars, tenths: LongInt;
begin
  done := 0;
  while True do
  begin
    Result := bgcheck(tp, SIGTTIN);
    if Result <> 0 then Exit;
    canon := (tp^.t.c_lflag and ICANON) <> 0;
    s := spltty;
    if tp^.incount > 0 then
    begin
      splx(s);
      Break;
    end;
    { VMIN and VTIME: without either, never wait; with VTIME alone, wait so
      many tenths of a second. }
    minchars := tp^.t.c_cc[VMIN];
    tenths := tp^.t.c_cc[VTIME];
    if (not canon) and (minchars = 0) and (tenths = 0) then
    begin
      splx(s);
      Exit(0);
    end;
    if (flag and O_NONBLOCK) <> 0 then
    begin
      splx(s);
      Exit(EAGAIN);
    end;
    if (not canon) and (minchars = 0) then
    begin
      Result := tsleep(tp, True, tenths * HZ div 10 + 1);
      splx(s);
      if Result = EAGAIN then Exit(0);
    end
    else
    begin
      Result := tsleep(tp, True, 0);
      splx(s);
    end;
    if Result <> 0 then Exit;
  end;
  { Take what there is, up to n characters. }
  while (done < n) do
  begin
    s := spltty;
    if tp^.incount = 0 then
    begin
      splx(s);
      Break;
    end;
    w := tp^.inq[tp^.inhead];
    { An end-of-file mark. It is used up only by a read that got nothing
      before it. }
    if w = $100 then
    begin
      if done = 0 then
      begin
        tp^.inhead := (tp^.inhead + 1) mod Length(tp^.inq);
        Dec(tp^.incount);
      end;
      splx(s);
      Break;
    end;
    tp^.inhead := (tp^.inhead + 1) mod Length(tp^.inq);
    Dec(tp^.incount);
    splx(s);
    c := Byte(w);
    Result := copyout(@c, ua + LongWord(done), 1);
    if Result <> 0 then Exit;
    Inc(done);
    if canon and (c = 10) then Break;
  end;
  Result := 0;
end;

{ Copies the output in pieces of 128 and sends it through the output
  processing. }
function ttwrite(tp: PTty; ua: LongWord; n: LongInt; var done: LongInt): LongInt;
var buf: array[0..127] of Char; cnt, i: LongInt;
begin
  done := 0;
  if (tp^.t.c_lflag and TOSTOP) <> 0 then
  begin
    Result := bgcheck(tp, SIGTTOU);
    if Result <> 0 then Exit;
  end;
  while n > 0 do
  begin
    { Stopped by ^S. }
    while tp^.stopped do
    begin
      Result := tsleep(@tp^.stopped, True, 0);
      if Result <> 0 then Exit;
    end;
    cnt := n;
    if cnt > SizeOf(buf) then cnt := SizeOf(buf);
    Result := copyin(ua, @buf, cnt);
    if Result <> 0 then Exit;
    { Raw output on the console is drawn a piece at a time, which is much
      faster. }
    if (tp = @ttys[TTY_CONSOLE]) and ((tp^.t.c_oflag and OPOST) = 0) then
      cnwrite(@buf, cnt)
    else
      for i := 0 to cnt - 1 do
      begin
        { a serial line: wait while its queue is nearly full (a newline
          may become two characters) }
        while (tp <> @ttys[TTY_CONSOLE]) and (tp^.outcount >= Length(tp^.outq) - 2) do
        begin
          Result := tsleep(@tp^.outcount, True, HZ);
          if (Result <> 0) and (Result <> EAGAIN) then
          begin
            Inc(done, i);
            Exit;
          end;
          { no transmit interrupt for a second: the line is dead; drop
            what is queued rather than hang }
          if (Result = EAGAIN) and (tp^.outcount >= Length(tp^.outq) - 2) then
          begin
            tp^.outcount := 0;
            tp^.busy := False;
          end;
        end;
        ttyoutput(tp, buf[i]);
      end;
    Inc(ua, cnt);
    Inc(done, cnt);
    Dec(n, cnt);
  end;
  Result := 0;
end;

{ Settings, process group, window size and the rest of 4.4BSD's terminal
  ioctls. }
function ttioctl(tp: PTty; cmd: LongWord; ua: LongWord): LongInt;
var v: LongInt; p: PProc; q: PProc; i: LongInt; ok: Boolean;
begin
  Result := 0;
  p := curproc;
  case cmd of
    TIOCGETA: Result := copyout(@tp^.t, ua, SizeOf(TTermios));
    TIOCSETA, TIOCSETAW, TIOCSETAF:
      begin
        Result := copyin(ua, @tp^.t, SizeOf(TTermios));
        if cmd = TIOCSETAF then flushinput(tp);
        if (tp^.t.c_lflag and ICANON) = 0 then
        begin
          { leaving canonical mode: what was typed so far is input }
          for i := 0 to tp^.linelen - 1 do putinq(tp, Ord(tp^.line[i]));
          tp^.linelen := 0;
        end;
      end;
    TIOCGPGRP: Result := copyout(@tp^.pgrp, ua, 4);
    TIOCSPGRP:
      begin
        Result := copyin(ua, @v, 4);
        if Result <> 0 then Exit;
        if p^.ttyp <> tp then Exit(ENOTTY);
        { The new foreground group must belong to the caller's own session. }
        ok := False;
        for i := 0 to NPROC - 1 do
        begin
          q := @proc[i];
          if (q^.stat <> SNONE) and (q^.pgrp = v) and (q^.session = p^.session) then ok := True;
        end;
        if not ok then Exit(EPERM);
        tp^.pgrp := v;
      end;
    TIOCGWINSZ: Result := copyout(@tp^.ws, ua, SizeOf(TWinsize));
    TIOCSCTTY:
      begin
        if (p^.session <> p^.pid) then Exit(EPERM);
        p^.ttyp := tp;
        tp^.session := p^.session;
        tp^.pgrp := p^.pgrp;
      end;
    TIOCNOTTY:
      begin
        if p^.ttyp = tp then p^.ttyp := nil;
      end;
    TIOCFLUSH: flushinput(tp);
    FIONREAD:
      begin
        v := tp^.incount;
        Result := copyout(@v, ua, 4);
      end;
  else
    Result := ENOTTY;
  end;
end;

end.
