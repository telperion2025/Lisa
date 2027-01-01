{ viatest - unit checks of the 6522 VIA model (TVIA6522 in lisaio.pas),
  one section per roadmap step "M2 VIA unit: ...". Each section drives the
  VIA through its registers and control lines and checks what the 6522
  data sheet says it does [C, Rockwell/Synertek R6522 data sheet]; where
  the model's timing is its own (one count per E clock, T1 reloading on
  the clock after it reaches 0) the check says so.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program viatest;

{$mode objfpc}{$H+}

uses SysUtils, lisaio;

const
  { The sixteen registers, and the flags of IFR and IER. }
  ORB = 0; ORA = 1; DDRB = 2; DDRA = 3; T1CL = 4; T1CH = 5; T1LL = 6;
  T1LH = 7; T2CL = 8; T2CH = 9; SR = 10; ACR = 11; PCR = 12; IFR = 13;
  IER = 14; ORA_NH = 15;
  F_CA2 = $01; F_CA1 = $02; F_SR = $04; F_CB2 = $08; F_CB1 = $10;
  F_T2 = $20; F_T1 = $40;

var
  V: TVIA6522;
  Failures: Integer = 0;
  Checks: Integer = 0;
  Section: string;

{ Counts a check and reports it if it failed. }
procedure Check(Cond: Boolean; const What: string);
begin
  Inc(Checks);
  if not Cond then
  begin
    WriteLn('FAIL [', Section, ']: ', What);
    Inc(Failures);
  end;
end;

{ A new VIA for each section, so that no state is left over. }
procedure Fresh(const Name: string);
begin
  V.Free;
  V := TVIA6522.Create('TEST');
  Section := Name;
end;

procedure Ticks(N: Integer);
var i: Integer;
begin
  for i := 1 to N do V.Tick;
end;

{ E clocks until IFR has Flag, at most Limit; -1 if never. }
function ClocksUntil(Flag: Byte; Limit: Integer): Integer;
var i: Integer;
begin
  for i := 1 to Limit do
  begin
    V.Tick;
    if (V.Ifr and Flag) <> 0 then Exit(i);
  end;
  Result := -1;
end;

{ The two ports differ: port A always reads the pins or ORA by DDRA, and has a
  second address, 15, without the handshake. }
procedure PortAReads;
begin
  Fresh('port A reads');
  V.IraIn := $A5;
  Check(V.Read(ORA) = $A5, 'all inputs: IRA reads the pins');
  V.Write(DDRA, $F0);
  V.Write(ORA, $3C);
  Check(V.Read(ORA) = $35, 'outputs read ORA, inputs the pins: $30 or $05');
  V.Write(DDRA, $FF);
  Check(V.Read(ORA) = $3C, 'all outputs: reads ORA');
  { register 15 reads the same port without touching the flags }
  V.Write(DDRA, $00);
  V.Ifr := F_CA1 or F_CA2;
  Check(V.Read(ORA_NH) = $A5, 'register 15 reads the pins');
  Check(V.Ifr = F_CA1 or F_CA2, 'register 15 leaves CA1/CA2 flags');
  V.Read(ORA);
  Check(V.Ifr and (F_CA1 or F_CA2) = 0, 'register 1 read clears CA1/CA2');
end;

procedure PortBReads;
begin
  Fresh('port B reads');
  V.IrbIn := $5A;
  Check(V.Read(ORB) = $5A, 'all inputs: IRB reads the pins');
  V.Write(DDRB, $0F);
  V.Write(ORB, $C3);
  Check(V.Read(ORB) = $53, 'outputs read ORB ($03), inputs the pins ($50)');
  V.Ifr := F_CB1 or F_CB2;
  V.Read(ORB);
  Check(V.Ifr and (F_CB1 or F_CB2) = 0, 'reading port B clears CB1/CB2');
end;

procedure PortAWrites;
begin
  Fresh('port A writes');
  V.Write(ORA, $81);
  Check(V.Ora = $81, 'ORA latched while DDRA is input');
  V.IraIn := $00;
  Check(V.Read(ORA) = $00, 'latched ORA not on the pins while input');
  V.Write(DDRA, $FF);
  Check(V.Read(ORA) = $81, 'latched ORA appears when DDRA turns output');
  V.Ifr := F_CA1 or F_CA2;
  V.Write(ORA, $42);
  Check(V.Ifr = 0, 'writing port A clears CA1/CA2');
  V.Ifr := F_CA1;
  V.Write(ORA_NH, $24);
  Check((V.Ora = $24) and (V.Ifr = F_CA1), 'register 15 writes ORA, flags kept');
end;

procedure PortBWrites;
begin
  Fresh('port B writes');
  V.Write(DDRB, $FF);
  V.Write(ORB, $99);
  Check(V.Read(ORB) = $99, 'ORB read back through the outputs');
  V.Write(DDRB, $00);
  V.IrbIn := $66;
  Check(V.Read(ORB) = $66, 'inputs again: the pins, ORB kept');
  Check(V.Orb = $99, 'ORB kept while input');
  V.Ifr := F_CB1 or F_CB2;
  V.Write(ORB, $01);
  Check(V.Ifr = 0, 'writing port B clears CB1/CB2');
end;

procedure DataDirection;
var i: Integer;
begin
  Fresh('data direction registers');
  V.Write(DDRA, $C3);
  V.Write(DDRB, $3C);
  Check(V.Read(DDRA) = $C3, 'DDRA reads back');
  Check(V.Read(DDRB) = $3C, 'DDRB reads back');
  { each bit picks its own source }
  V.Write(ORB, $FF);
  for i := 0 to 7 do
  begin
    V.Write(DDRB, 1 shl i);
    V.IrbIn := $00;
    Check(V.Read(ORB) = 1 shl i, Format('DDRB bit %d alone drives', [i]));
  end;
end;

{ Timer 1 with ACR bit 6 set: it starts again by itself. }
procedure Timer1FreeRun;
var a, b, c: Integer;
begin
  Fresh('timer 1 free-run');
  V.Write(ACR, $40);
  V.Write(T1CL, 100);
  V.Write(T1CH, 0);
  Check(V.Read(T1LL) = 100, 'latch low reads back');
  a := ClocksUntil(F_T1, 1000);
  Check(a = 102, Format('first time-out after N+2 clocks (got %d)', [a]));
  V.Read(T1CL);
  Check(V.Ifr and F_T1 = 0, 'reading T1C-L clears the flag');
  b := ClocksUntil(F_T1, 1000);
  V.Write(IFR, F_T1);
  c := ClocksUntil(F_T1, 1000);
  Check((b = 102) and (c = 102), Format('reloads from the latch: period N+2 (got %d, %d)', [b, c]));
  { a new latch value takes effect at the next reload }
  V.Write(T1LL, 50);
  V.Write(T1LH, 0);
  Check(V.Ifr and F_T1 = 0, 'writing T1L-H clears the flag');
  ClocksUntil(F_T1, 1000);
  V.Write(IFR, F_T1);
  c := ClocksUntil(F_T1, 1000);
  Check(c = 52, Format('new latch at the next reload (got %d)', [c]));
end;

{ Timer 1 without that bit: one flag for each load. }
procedure Timer1OneShot;
var a: Integer;
begin
  Fresh('timer 1 one-shot');
  V.Write(T1CL, 20);
  V.Write(T1CH, 0);
  Check(V.T1Counter = 20, 'writing T1C-H loads the counter from the latch');
  a := ClocksUntil(F_T1, 100);
  Check(a = 22, Format('flag after N+2 clocks (got %d)', [a]));
  V.Write(IFR, F_T1);
  Check(ClocksUntil(F_T1, 200000) = -1, 'one shot: no second flag');
  { the counter keeps counting down after the time-out }
  a := V.T1Counter;
  V.Tick;
  Check(V.T1Counter = a - 1, 'counter runs on after the time-out');
  { re-armed by writing T1C-H again }
  V.Write(T1CH, 0);
  Check(ClocksUntil(F_T1, 100) = 22, 're-armed by T1C-H');
  { T1 counter reads }
  V.Write(T1CL, $34);
  V.Write(T1CH, $12);
  Check((V.Read(T1CH) = $12) and (V.Read(T1CL) = $34), 'counter reads $1234');
  V.Tick;
  Check((V.Read(T1CH) = $12) and (V.Read(T1CL) = $34), 'and still does a clock later');
  V.Tick;
  Check(V.Read(T1CL) = $33, 'counter counts down');
end;

procedure Timer2Counting;
var a, i: Integer;
begin
  Fresh('timer 2 counting');
  { interval mode }
  V.Write(T2CL, 30);
  V.Write(T2CH, 0);
  a := ClocksUntil(F_T2, 100);
  Check(a = 32, Format('interval: flag after N+2 clocks (got %d)', [a]));
  V.Read(T2CL);
  Check(V.Ifr and F_T2 = 0, 'reading T2C-L clears the flag');
  Check(ClocksUntil(F_T2, 200000) = -1, 'T2 is one-shot');
  { pulse counting on PB6 (ACR bit 5): the E clock no longer counts }
  V.Write(ACR, $20);
  V.Write(T2CL, 5);
  V.Write(T2CH, 0);
  Ticks(1000);
  Check(V.T2Counter = 5, 'pulse mode: the clock does not count');
  for i := 1 to 4 do V.PulsePB6;
  Check(V.Ifr and F_T2 = 0, 'no flag after 4 of 5 pulses');
  V.PulsePB6;
  Check(V.Ifr and F_T2 <> 0, 'flag after the fifth pulse');
  V.Read(T2CL);
  V.PulsePB6;
  Check((V.Ifr and F_T2 = 0) and (V.T2Counter = $FFFF), 'counts on, flag only once');
end;

{ IRQ is a flag and its enable bit together. }
procedure TimerInterrupts;
begin
  Fresh('timer interrupts');
  V.Write(IER, $80 or F_T1);
  V.Write(T1CL, 10);
  V.Write(T1CH, 0);
  Check(not V.Irq, 'no IRQ before the time-out');
  ClocksUntil(F_T1, 100);
  Check(V.Irq, 'T1 time-out raises IRQ when enabled');
  Check(V.Read(IFR) = $80 or F_T1, 'IFR bit 7 set with the enabled flag');
  V.Read(T1CL);
  Check(not V.Irq, 'IRQ drops when the flag is cleared');
  { T2 flagged but not enabled: no IRQ, IFR bit 7 clear }
  V.Write(T2CL, 5);
  V.Write(T2CH, 0);
  ClocksUntil(F_T2, 100);
  Check(not V.Irq, 'T2 flag alone raises no IRQ');
  Check(V.Read(IFR) = F_T2, 'IFR bit 7 clear with only a disabled flag');
  V.Write(IER, $80 or F_T2);
  Check(V.Irq, 'enabling a pending flag raises IRQ');
end;

{ Two control lines a port: CA1 only listens, CA2 can also answer. }
procedure CA1CA2Handshake;
begin
  Fresh('CA1/CA2 handshake');
  { CA1 falling edge by default (PCR bit 0 = 0) }
  V.SetCA1(True);
  Check(V.Ifr = 0, 'rising edge ignored with PCR bit 0 = 0');
  V.SetCA1(False);
  Check(V.Ifr = F_CA1, 'falling edge sets CA1');
  V.Read(ORA);
  V.Write(PCR, $01);
  V.SetCA1(True);
  Check(V.Ifr = F_CA1, 'PCR bit 0 = 1: rising edge sets CA1');
  V.Read(ORA);
  { CA2 input, falling (000) and rising (010) }
  V.Write(PCR, $00);
  V.SetCA2(False);
  Check(V.Ifr = F_CA2, 'CA2 falling edge sets CA2');
  V.Read(ORA);
  Check(V.Ifr = 0, 'port A read clears CA2 (not independent)');
  V.Write(PCR, $06);   { 011: independent, rising }
  V.SetCA2(True);
  Check(V.Ifr = F_CA2, 'CA2 rising edge, independent');
  V.Read(ORA);
  Check(V.Ifr = F_CA2, 'independent CA2 flag survives a port A read');
  V.Write(IFR, F_CA2);
  Check(V.Ifr = 0, 'IFR write clears CA2');
  { handshake output (100): CA2 low on a port A read, high on CA1's edge }
  V.Write(PCR, $08);
  Check(V.Ca2, 'CA2 idles high');
  V.Read(ORA);
  Check(not V.Ca2, 'handshake: CA2 low after reading port A');
  V.SetCA1(False);
  Check(V.Ca2 and (V.Ifr and F_CA1 <> 0), 'handshake: CA1 edge sets CA2 high and the flag');
  V.Write(ORA, 1);
  Check(not V.Ca2, 'handshake: CA2 low after writing port A');
  V.Read(ORA_NH);
  V.Write(ORA_NH, 2);
  V.SetCA1(True);
  V.SetCA1(False);
  Check(V.Ca2, 'CA1 edge releases it');
  V.Read(ORA_NH);
  Check(V.Ca2, 'register 15 gives no handshake');
  { pulse output (101): low for one clock }
  V.Write(PCR, $0A);
  V.Read(ORA);
  Check(not V.Ca2, 'pulse: CA2 low after the access');
  V.Tick;
  Check(V.Ca2, 'pulse: CA2 high again a clock later');
  { manual outputs }
  V.Write(PCR, $0C);
  Check(not V.Ca2, 'PCR 110: CA2 held low');
  V.Write(PCR, $0E);
  Check(V.Ca2, 'PCR 111: CA2 held high');
end;

{ Port B's lines do the same, but the handshake is for writes only. }
procedure CB1CB2Handshake;
begin
  Fresh('CB1/CB2 handshake');
  V.SetCB1(False);
  Check(V.Ifr = F_CB1, 'CB1 falling edge sets CB1');
  V.Read(ORB);
  V.Write(PCR, $10);
  V.SetCB1(True);
  Check(V.Ifr = F_CB1, 'PCR bit 4 = 1: rising edge sets CB1');
  V.Write(ORB, 0);
  Check(V.Ifr = 0, 'port B write clears CB1');
  V.Write(PCR, $00);
  V.SetCB2(False);
  Check(V.Ifr = F_CB2, 'CB2 falling edge sets CB2');
  V.Read(ORB);
  Check(V.Ifr = 0, 'port B read clears CB2');
  V.Write(PCR, $60);   { 011: independent, rising }
  V.SetCB2(True);
  V.Read(ORB);
  Check(V.Ifr = F_CB2, 'independent CB2 flag survives a port B read');
  V.Write(IFR, $7F);
  { handshake output (100): CB2 low on a port B write only }
  V.Write(PCR, $80);
  V.Cb2 := True;
  V.Read(ORB);
  Check(V.Cb2, 'handshake: a port B read leaves CB2');
  V.Write(ORB, 5);
  Check(not V.Cb2, 'handshake: CB2 low after writing port B');
  V.SetCB1(False);
  Check(V.Cb2 and (V.Ifr and F_CB1 <> 0), 'handshake: CB1 edge sets CB2 high');
  { pulse output }
  V.Write(PCR, $A0);
  V.Write(ORB, 6);
  Check(not V.Cb2, 'pulse: CB2 low after the write');
  V.Tick;
  Check(V.Cb2, 'pulse: CB2 high a clock later');
  V.Write(PCR, $C0);
  Check(not V.Cb2, 'PCR 110: CB2 held low');
  V.Write(PCR, $E0);
  Check(V.Cb2, 'PCR 111: CB2 held high');
end;

{ The seven shift modes, ACR bits 4-2; each is set up and clocked for one
  byte. }
procedure ShiftRegister;
var i, n: Integer; bits: string;
begin
  Fresh('shift register');
  { 110: shift out at half the E clock, MSB first, flag after 8 bits }
  V.Write(ACR, $18);
  V.Write(SR, $A5);
  bits := '';
  for i := 1 to 16 do
  begin
    V.Tick;
    if Odd(i) then Continue;
    if V.Cb2 then bits := bits + '1' else bits := bits + '0';
  end;
  Check(bits = '10100101', 'mode 110 shifts $A5 out MSB first: ' + bits);
  Check(V.Ifr and F_SR <> 0, 'mode 110: flag after 8 bits');
  Check(V.Read(SR) = $A5, 'shifting out rotates: SR back to $A5');
  V.Write(ACR, 0);
  { 010: shift in at the E clock, CB2 into bit 0 }
  V.Write(ACR, $08);
  V.Read(SR);
  for i := 0 to 7 do
  begin
    V.SetCB2(((($C3 shl i) and $80) <> 0));
    V.Tick;
  end;
  Check(V.Ifr and F_SR <> 0, 'mode 010: flag after 8 bits');
  Check(V.Read(SR) = $C3, Format('mode 010 shifts $C3 in (got $%.2x)', [V.Sr]));
  { 101: shift out at the T2 rate: a bit each 2(N+2) clocks, then stops }
  V.Write(ACR, $14);
  V.Write(T2CL, 3);
  V.Write(SR, $FF);
  n := ClocksUntil(F_SR, 10000);
  Check((n >= 8 * 2 * 4 - 2) and (n <= 8 * 2 * 5), Format('mode 101: 8 bits at the T2 rate (%d clocks)', [n]));
  V.Read(SR);
  { 001: shift in at the T2 rate }
  V.Write(ACR, $04);
  V.SetCB2(True);
  V.Write(SR, 0);
  n := ClocksUntil(F_SR, 10000);
  Check((n > 0) and (V.Sr = $FF), 'mode 001: 8 ones shifted in at the T2 rate');
  { 011: shift in on CB1 rising edges from outside }
  V.Write(ACR, $0C);
  V.Read(SR);
  for i := 0 to 7 do
  begin
    V.SetCB2(Odd(i));
    V.SetCB1(False);
    V.SetCB1(True);
  end;
  Check(V.Sr = $55, Format('mode 011: CB1 clocks $55 in (got $%.2x)', [V.Sr]));
  Check(V.Ifr and F_SR <> 0, 'mode 011: flag after 8 edges');
  { 111: shift out on CB1 falling edges }
  V.Write(ACR, $1C);
  V.Write(SR, $80);
  V.SetCB1(True);
  V.SetCB1(False);
  Check(V.Cb2, 'mode 111: bit 7 out on the falling edge');
  { 100: free-running, no flag, recirculates }
  V.Write(IFR, $7F);
  V.Write(ACR, $10);
  V.Write(T2CL, 0);
  V.Write(SR, $0F);
  Check(V.ShiftingOut, 'mode 100 is the speaker''s free-running mode');
  Ticks(1000);
  Check(V.Ifr and F_SR = 0, 'mode 100: no flag');
  Check((V.Sr = $0F) or (V.Sr = $1E) or (V.Sr = $3C) or (V.Sr = $78) or
        (V.Sr = $F0) or (V.Sr = $E1) or (V.Sr = $C3) or (V.Sr = $87),
        'mode 100: SR recirculates');
end;

{ Which accesses clear which flags. }
procedure IfrFlags;
begin
  Fresh('IFR flag set/clear');
  V.Ifr := $7F;
  V.Write(IFR, $80 or F_T1 or F_CA1);
  Check(V.Ifr = $7F and not (F_T1 or F_CA1), 'writing 1s clears those flags (bit 7 ignored)');
  V.Write(IFR, $00);
  Check(V.Ifr = $7F and not (F_T1 or F_CA1), 'writing 0s changes nothing');
  V.Ifr := 0;
  Check(V.Read(IFR) = 0, 'IFR bit 7 clear with nothing pending');
  V.Ifr := F_SR;
  V.Write(SR, 0);
  Check(V.Ifr = 0, 'SR write clears the SR flag');
  V.Ifr := F_SR;
  V.Read(SR);
  Check(V.Ifr = 0, 'SR read clears the SR flag');
  V.Ifr := F_T2;
  V.Write(T2CH, 1);
  Check(V.Ifr = 0, 'T2C-H write clears the T2 flag');
  V.Ifr := F_T1;
  V.Write(T1CH, 1);
  Check(V.Ifr = 0, 'T1C-H write clears the T1 flag');
end;

{ Bit 7 of the byte written says whether the other bits are set or cleared. }
procedure IerEnable;
var i: Integer;
begin
  Fresh('IER enable/disable');
  Check(V.Read(IER) = $80, 'IER reads bit 7 set, none enabled');
  V.Write(IER, $80 or $41);
  Check(V.Read(IER) = $C1, 'bit 7 = 1 sets the bits written as 1');
  V.Write(IER, $80 or $02);
  Check(V.Read(IER) = $C3, 'and leaves the others');
  V.Write(IER, $01);
  Check(V.Read(IER) = $C2, 'bit 7 = 0 clears the bits written as 1');
  for i := 0 to 6 do
  begin
    Fresh('IER enable/disable');
    V.Ifr := 1 shl i;
    Check(not V.Irq, Format('flag %d alone: no IRQ', [i]));
    V.Write(IER, $80 or (1 shl i));
    Check(V.Irq, Format('flag %d enabled: IRQ', [i]));
    V.Write(IER, 1 shl i);
    Check(not V.Irq, Format('flag %d disabled: no IRQ', [i]));
  end;
end;

{ PCR bit 0 is CA1's edge, bit 4 CB1's. }
procedure PcrRegister;
begin
  Fresh('peripheral control register');
  V.Write(PCR, $5A);
  Check(V.Read(PCR) = $5A, 'PCR reads back');
  { bit 0 and bit 4 pick the edges independently }
  V.Write(PCR, $01);
  V.SetCB1(False);
  V.SetCA1(False);
  Check(V.Ifr = F_CB1, 'CA1 rising, CB1 falling: only CB1 on a falling edge');
  V.Write(IFR, $7F);
  V.SetCA1(True);
  V.SetCB1(True);
  Check(V.Ifr = F_CA1, 'and only CA1 on a rising edge');
  { the Lisa's parallel port: BSY on CA1 via TLisaIO, PCR bit 0 picks it }
  V.Write(PCR, $00);
  V.Write(IFR, $7F);
  V.SetCA1(True);
  Check(V.Ifr = 0, 'no flag without a change in the active direction');
  V.SetCA1(True);
  Check(V.Ifr = 0, 'no flag without a change of level');
end;

{ The bits of ACR one by one. }
procedure AcrRegister;
begin
  Fresh('aux control register');
  V.Write(ACR, $E5);
  Check(V.Read(ACR) = $E5, 'ACR reads back');
  { bit 6 picks T1 free-running, bit 5 T2 pulse counting, bits 4-2 SR }
  V.Write(ACR, $00);
  V.Write(T1CL, 3); V.Write(T1CH, 0);
  ClocksUntil(F_T1, 10); V.Write(IFR, F_T1);
  Check(ClocksUntil(F_T1, 100000) = -1, 'bit 6 = 0: T1 one-shot');
  V.Write(ACR, $40);
  V.Write(T1CH, 0);
  ClocksUntil(F_T1, 10); V.Write(IFR, F_T1);
  Check(ClocksUntil(F_T1, 10) > 0, 'bit 6 = 1: T1 free-running');
  V.Write(ACR, $20);
  V.Write(T2CL, 2); V.Write(T2CH, 0);
  Check(ClocksUntil(F_T2, 1000) = -1, 'bit 5 = 1: T2 counts pulses, not clocks');
  V.Write(ACR, $00);
  Check(ClocksUntil(F_T2, 10) > 0, 'bit 5 = 0: T2 counts clocks');
  V.Write(ACR, $10);
  Check(V.ShiftingOut, 'bits 4-2 = 100: shift out free-running');
  V.Write(ACR, $00);
  Check(not V.ShiftingOut, 'bits 4-2 = 000: shift register off');
  V.Write(SR, $FF);
  Ticks(100);
  Check(V.Ifr and F_SR = 0, 'shift register off: no shifting, no flag');
end;

begin
  V := nil;
  PortAReads;
  PortBReads;
  PortAWrites;
  PortBWrites;
  DataDirection;
  Timer1FreeRun;
  Timer1OneShot;
  Timer2Counting;
  TimerInterrupts;
  CA1CA2Handshake;
  CB1CB2Handshake;
  ShiftRegister;
  IfrFlags;
  IerEnable;
  PcrRegister;
  AcrRegister;
  V.Free;
  if Failures = 0 then WriteLn(Format('viatest: all %d checks passed', [Checks]))
  else
  begin
    WriteLn(Format('viatest: %d of %d checks failed', [Failures, Checks]));
    Halt(1);
  end;
end.
