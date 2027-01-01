{ scclinktest - the Z8530's host links (scc.pas, seriallink.pas): the
  Hayes modem's commands, a TCP call through it in both directions and
  its hang-up, a command in a pseudo-terminal, a loopback plug, and the
  receive and external/status interrupts the OS's RS-232 driver uses.
  Port B, set up as the driver leaves it (WR1 $17, WR3 receiver on, WR5
  DTR and transmitter on, WR9 MIE).

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program scclinktest;

{$mode objfpc}{$H+}

uses SysUtils, BaseUnix, Sockets, scc, seriallink;

var
  S: TScc;
  Failures: Integer = 0;

procedure Check(Cond: Boolean; const What: string);
begin
  if Cond then WriteLn('ok   ', What)
  else
  begin
    WriteLn('FAIL ', What);
    Inc(Failures);
  end;
end;

{ Write register R of port B: its number to WR0 first. Registers from 8 on
  need WR0's "point high" command. }
procedure WReg(R: Integer; V: Byte);
begin
  if R > 7 then S.Write(0, $08 or (R and 7)) else S.Write(0, R);
  S.Write(0, V);
end;

{ Read register R; Idx 0 is port B, 1 port A. }
function RReg(R: Integer; Idx: Integer = 0): Byte;
begin
  S.Write(Idx, R);
  Result := S.Read(Idx);
end;

{ A fresh chip with Link on a port, set up as the driver leaves it. }
procedure SetUp(Port: Integer; Link: TSerialLink);
begin
  S.Free;
  S := TScc.Create;
  S.Link[Port] := Link;
  WReg(9, $08);      { MIE }
  WReg(3, $C1);      { 8 bits, receiver on }
  WReg(5, $EA);      { DTR, 8 bits, transmitter on, RTS }
  WReg(1, $17);
end;

{ Runs the SCC for up to Ms host milliseconds, collecting what port B
  receives, as the driver's interrupt handler would; stops early once
  Until appears. }
function Run(Ms: Integer; const Until_: string = ''): string;
var t0: QWord; i: Integer;
begin
  Result := '';
  t0 := GetTickCount64;
  repeat
    for i := 1 to 20000 do
    begin
      S.Tick;
      if (RReg(0) and 1) <> 0 then Result := Result + Chr(S.Read(2));
    end;
    if (Until_ <> '') and (Pos(Until_, Result) > 0) then Exit;
    Sleep(1);
  until GetTickCount64 - t0 > QWord(Ms);
end;

{ Sends text from the Lisa, a character time for each byte. }
procedure Type_(const Txt: string);
var i, k: Integer;
begin
  for i := 1 to Length(Txt) do
  begin
    S.Write(2, Ord(Txt[i]));
    for k := 1 to TX_TICKS do S.Tick;
  end;
end;

{ The modem on its own, in command mode. }
procedure TestModemCommands;
var r: string;
begin
  SetUp(1, THayesModem.Create);
  Check((RReg(0) and $08) = 0, 'modem: no carrier before dialling');
  Type_('AT'#13);
  r := Run(500, 'OK');
  Check(Pos('AT'#13, r) = 1, 'modem: echoes what is typed');
  Check(Pos(#13#10'OK'#13#10, r) > 0, 'modem: AT answers OK');
  Type_('ATE0'#13);
  r := Run(500, 'OK');
  Type_('AT'#13);
  r := Run(500, 'OK');
  Check(r = #13#10'OK'#13#10, 'modem: ATE0 stops the echo');
  Type_('ATDS me@mac;rm -rf x'#13);
  r := Run(500, 'ERROR');
  Check(Pos('ERROR', r) > 0, 'modem: a dial string with shell characters is refused');
  Type_('ATDS -D1080'#13);
  r := Run(500, 'ERROR');
  Check(Pos('ERROR', r) > 0, 'modem: a dial string that ssh would take as an option is refused');
  Type_('ATDT example.org:99999'#13);
  r := Run(500, 'ERROR');
  Check(Pos('ERROR', r) > 0, 'modem: a port past 65535 is refused');
  Type_('ATQ0V1X4&C1'#13);
  r := Run(500, 'OK');
  Check(Pos('OK', r) > 0, 'modem: setup strings terminal programs send answer OK');
  Type_('HELLO'#13);
  r := Run(500, 'ERROR');
  Check(Pos('ERROR', r) > 0, 'modem: a line without AT is an error');
end;

{ A call to a small server that this test runs itself. }
procedure TestModemTcp;
var
  lsock, csock: LongInt;
  addr: TInetSockAddr;
  len: TSockLen;
  port: Word;
  r: string;
  buf: array[0..255] of Char;
  n: Integer;
  t0: QWord;
begin
  lsock := fpSocket(AF_INET, SOCK_STREAM, 0);
  FillChar(addr, SizeOf(addr), 0);
  addr.sin_family := AF_INET;
  addr.sin_addr := StrToNetAddr('127.0.0.1');
  addr.sin_port := 0;
  fpBind(lsock, @addr, SizeOf(addr));
  fpListen(lsock, 1);
  len := SizeOf(addr);
  fpGetSockName(lsock, @addr, @len);
  port := NToHs(addr.sin_port);

  SetUp(1, THayesModem.Create);
  Type_('ATDT 127.0.0.1:' + IntToStr(port) + #13);
  r := Run(2000, 'CONNECT');
  Check(Pos('CONNECT 9600', r) > 0, 'modem: ATDT host:port connects over TCP');
  csock := fpAccept(lsock, nil, nil);
  Check(csock >= 0, 'modem: the far end accepts the call');
  Run(50);
  Check((RReg(0) and $08) <> 0, 'modem: carrier (DCD) on while connected');

  fpSend(csock, PChar(#255#251#1'login: '), 10, 0);
  r := Run(2000, 'login: ');
  Check(r = #255#251#1'login: ', 'modem: bytes from the far end arrive unchanged (telnet IAC included)');

  Type_('lisa'#13);
  Run(100);
  t0 := GetTickCount64;
  r := '';
  repeat
    n := fpRecv(csock, @buf, SizeOf(buf), MSG_DONTWAIT);
    if n > 0 then r := r + Copy(buf, 1, n);
    S.Tick;
  until (Length(r) >= 5) or (GetTickCount64 - t0 > 2000);
  Check(r = 'lisa'#13, 'modem: bytes the Lisa sends reach the far end');

  CloseSocket(csock);
  r := Run(2000, 'NO CARRIER');
  Check(Pos('NO CARRIER', r) > 0, 'modem: the far end hanging up gives NO CARRIER');
  Check((RReg(0) and $08) = 0, 'modem: carrier off after the hang-up');

  Type_('ATDT 127.0.0.1:1'#13);
  r := Run(3000, 'NO CARRIER');
  Check(Pos('NO CARRIER', r) > 0, 'modem: a refused connection gives NO CARRIER');
  CloseSocket(lsock);
end;

{ A command at the other end of the line. }
procedure TestExec;
var r: string;
begin
  SetUp(1, OpenSerialLink('exec:printf "hello from $TERM"'));
  r := Run(3000, 'vt100');
  Check(r = 'hello from vt100', 'exec: a command''s output arrives, with TERM=vt100');
  Run(300);
  Check((RReg(0) and $08) = 0, 'exec: carrier off when the command has exited');

  SetUp(1, OpenSerialLink('exec:cat'));
  Type_('abc'#13);
  r := Run(3000, 'abc'#13#10'abc'#13#10);
  Check(Pos('abc'#13#10'abc'#13#10, r) = 1, 'exec: a pseudo-terminal echoes and cat answers, CR to CR LF');
end;

{ The two links that end in a file of the host. }
procedure TestPtyFileOff;
var
  r, link, got: string;
  fd: LongInt;
  buf: array[0..63] of Char;
  n, i: Integer;
  f: TextFile;
begin
  { pty:LINK: a host program opens LINK as a serial line. }
  link := GetTempDir + 'scclinktest-pty-' + IntToStr(FpGetPid);
  SetUp(1, OpenSerialLink('pty:' + link));
  Check(FpReadLink(link) <> '', 'pty: LINK is a symbolic link to the pseudo-terminal');
  Run(50);
  Check((RReg(0) and $08) <> 0, 'pty: carrier on with no host program on the line yet');
  fd := FpOpen(link, O_RDWR or O_NOCTTY or O_NONBLOCK);
  Check(fd >= 0, 'pty: the host opens LINK');
  FpWrite(fd, 'host'#13, 5);
  r := Run(3000, 'host'#13);
  Check(r = 'host'#13, 'pty: the host''s bytes reach the Lisa raw (no echo, CR kept)');
  Type_('lisa'#13);
  got := '';
  for i := 1 to 300 do
  begin
    Run(10);
    n := FpRead(fd, buf, SizeOf(buf));
    if n > 0 then got := got + Copy(buf, 1, n);
    if Length(got) >= 5 then Break;
  end;
  Check(got = 'lisa'#13, 'pty: the Lisa''s bytes reach the host raw (no CR LF)');
  FpClose(fd);
  Run(50);
  Check((RReg(0) and $08) <> 0, 'pty: the line stays up when the host program closes it');
  SetUp(1, nil);
  Check(FpReadLink(link) = '', 'pty: LINK removed when the port is unplugged');

  { file:PATH: what the Lisa sends, saved. }
  link := GetTempDir + 'scclinktest-file-' + IntToStr(FpGetPid);
  SetUp(1, OpenSerialLink('file:' + link));
  Type_('to a file'#13#10);
  Run(300);
  SetUp(1, nil);
  AssignFile(f, link); Reset(f); ReadLn(f, got); CloseFile(f);
  Check(got = 'to a file', 'file: the Lisa''s bytes are saved to PATH');
  DeleteFile(link);

  Check(OpenSerialLink('off') = nil, 'off: nothing plugged in');
end;

{ Interrupts, and what holds received bytes back. }
procedure TestLoopAndInterrupts;
var r: string; i, k: Integer; ok: Boolean;
begin
  SetUp(1, OpenSerialLink('loop'));
  Type_('xyz');
  r := Run(100, 'xyz');
  Check(r = 'xyz', 'loop: what is sent comes back');

  { Receive interrupt on port B: the modified vector's status 010. }
  S.Write(2, Ord('q'));
  for i := 1 to TX_TICKS + RX_TICKS + POLL_TICKS + 10 do S.Tick;
  Check(S.Irq, 'interrupt: a received byte raises the SCC''s interrupt');
  Check(((RReg(2) shr 1) and 7) = 2, 'interrupt: RR2 through B shows channel B receive');
  Check((RReg(3, 1) and $04) <> 0, 'interrupt: RR3 shows channel B receive pending');
  S.Read(2);
  Check(not S.Irq or ((RReg(2) shr 1) and 7 = 0), 'interrupt: reading the byte clears it');
  WReg(0, $28);   { reset Tx int pending }

  { Zero count: the OS's RESTORE asks for one when an interrupt was lost. }
  SetUp(1, nil);
  WReg(15, $A2);
  for i := 1 to ZC_TICKS + 1 do S.Tick;
  Check(S.Irq and (((RReg(2) shr 1) and 7) = 1), 'zero count: an external/status interrupt on B');
  WReg(15, $A0);
  S.Write(0, $10);   { reset ext/status interrupts }
  Check(not S.Irq, 'zero count: WR0 reset ext/status clears it');

  { No byte is lost when the next is written before the last is out. }
  SetUp(1, OpenSerialLink('loop'));
  S.Write(2, Ord('1')); S.Write(2, Ord('2'));
  r := Run(100, '12');
  Check(r = '12', 'transmit: a byte written over one in transit is still sent');

  { The receiver off holds the bytes back. }
  SetUp(1, OpenSerialLink('loop'));
  WReg(3, $C0);
  Type_('k');
  r := Run(50);
  Check(r = '', 'receive: nothing arrives with the receiver off');
  WReg(3, $C1);
  r := Run(50, 'k');
  Check(r = 'k', 'receive: it arrives once the receiver is on');
  { DTR off (the driver's type-ahead buffer full) holds them too. }
  SetUp(1, OpenSerialLink('exec:cat'));
  WReg(5, $6A);
  Type_('m');
  r := Run(200);
  Check(r = '', 'receive: nothing arrives while DTR is off');
  WReg(5, $EA);
  r := Run(2000, 'm');
  Check(r = 'm', 'receive: it arrives when DTR is back on');

  { A loopback plug holds nothing back and returns DTR and RTS on the
    inputs, as the burn-in diagnostics' serial test checks. }
  SetUp(1, OpenSerialLink('loop'));
  WReg(5, $6A);
  Type_('n');
  Check(Run(50, 'n') = 'n', 'loop plug: a byte comes back with DTR off');
  WReg(5, $00);
  Check((RReg(0) and $20) <> 0, 'loop plug: port B, DTR off reads 1');
  WReg(5, $80);
  Check((RReg(0) and $20) = 0, 'loop plug: port B, DTR on reads 0');

  { Local loopback, as the boot ROM's self-test uses it (RM248.S LPTEST):
    the bytes come straight back and the modem neither gets them nor
    echoes them in. }
  SetUp(1, OpenSerialLink('modem'));
  WReg(14, $13);
  r := '';
  for k := 0 to 255 do
  begin
    S.Write(2, k);
    for i := 1 to TX_TICKS do S.Tick;
    if (RReg(0) and 1) <> 0 then r := r + Chr(S.Read(2));
  end;
  ok := Length(r) = 256;
  for k := 1 to Length(r) do if Ord(r[k]) <> k - 1 then ok := False;
  Check(ok, 'loopback: the 256 bytes of the ROM''s test come back in order');
  WReg(14, $03);
  r := Run(300);
  Check(r = '', 'loopback: the modem got none of them (nothing echoed afterwards)');
end;

{ The baud rate generator, set as the OS's RS-232 driver sets it (device
  control 5): port B, x16, RTxC (3.6864 MHz), TC = 115200 / baud - 2. }
procedure TestBaud;
  procedure SetBaud(Baud: Integer);
  var tc: Integer;
  begin
    tc := 115200 div Baud - 2;
    WReg(14, 0);
    WReg(12, tc and $FF);
    WReg(13, tc shr 8);
    WReg(14, $01);
  end;
begin
  SetUp(1, nil);
  WReg(4, $44);      { x16, 1 stop bit, no parity }
  Check(S.CharTicks(1) = TX_TICKS, 'baud: before the generator is on, 520 E clocks a character');
  SetBaud(9600);
  Check(S.CharTicks(1) = 521, Format('baud: 9600 is 521 E clocks a character (%d)', [S.CharTicks(1)]));
  SetBaud(1200);
  Check(S.CharTicks(1) = 4167, Format('baud: 1200 is 4167 (%d)', [S.CharTicks(1)]));
  SetBaud(57600);
  Check(S.CharTicks(1) = 87, Format('baud: 57600 (TC 0) is 87 (%d)', [S.CharTicks(1)]));
  WReg(4, $4C);      { 2 stop bits }
  Check(S.CharTicks(1) = 95, Format('baud: 57600 with 2 stop bits is 95 (%d)', [S.CharTicks(1)]));
  S.Turbo := True;
  Check(S.CharTicks(1) = TURBO_TICKS, 'baud: turbo, 22 whatever the rate');
end;

{ host:port as tcp: and ATDT give it: a port past 65535 is no port (it used
  to wrap round, 99999 to 34463) }
procedure TestHostPort;
var h: string; p: Word;
begin
  SplitHostPort('example.org:2323', 23, h, p);
  Check((h = 'example.org') and (p = 2323), 'host:port');
  SplitHostPort('example.org', 23, h, p);
  Check((h = 'example.org') and (p = 23), 'host alone: the default port');
  SplitHostPort('example.org:99999', 23, h, p);
  Check(p = 0, 'port 99999: none');
  SplitHostPort('example.org:65536', 23, h, p);
  Check(p = 0, 'port 65536: none');
  SplitHostPort('example.org:0', 23, h, p);
  Check(p = 0, 'port 0: none');
  SplitHostPort('example.org:x', 23, h, p);
  Check(p = 0, 'port x: none');
end;

{ Registers 12, 13 and 15 read back [C, Z8530 data sheet]. }
procedure TestReadBack;
var c, r: Integer;
begin
  for c := 0 to 1 do
  begin
    for r := 12 to 13 do
    begin
      S.Write(c, r); S.Write(c, $A6);
      S.Write(c, r);
      Check(S.Read(c) = $A6, 'scc: the baud rate registers read back');
      S.Write(c, r); S.Write(c, 0);
    end;
    S.Write(c, 15); S.Write(c, $0D);
    S.Write(c, 15);
    Check(S.Read(c) = $08, 'scc: register 15 reads back, bits 0 and 2 as 0');
    S.Write(c, 15); S.Write(c, 0);
  end;
end;

begin
  S := nil;
  TestModemCommands;
  TestModemTcp;
  TestExec;
  TestPtyFileOff;
  TestLoopAndInterrupts;
  TestBaud;
  TestHostPort;
  TestReadBack;
  S.Free;
  if Failures = 0 then WriteLn('scclinktest: all passed')
  else WriteLn('scclinktest: ', Failures, ' failed');
  if Failures > 0 then Halt(1);
end.
