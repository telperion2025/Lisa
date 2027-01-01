{ seriallink.pas - what is plugged into a Lisa serial port, on the host.

  The Lisa's Z8530 (scc.pas) moves bytes to and from a TSerialLink, one
  per port. The links are the host end of a serial cable:

    modem          a Hayes-style modem that dials out over the internet,
                   like the WiFi modems people plug into old computers:
                     ATDT host[:port]       a TCP connection (port 23,
                                            telnet, by default); the bytes
                                            go through unchanged, so the
                                            Lisa side speaks telnet itself
                     ATDS [user@]host[:port] ssh to the host, run by the
                                            host's own ssh in a
                                            pseudo-terminal (a terminal
                                            server does the encryption;
                                            a 68000 never could)
                     ATH hang up, ATZ reset, ATE0/ATE1 echo, ATI, AT
                   and +++ (a second of quiet either side) back to
                   command mode. Answers OK, CONNECT 9600, NO CARRIER,
                   ERROR, each on its own line. Carrier (DCD) is on while
                   connected.
    tcp:HOST:PORT  a null-modem cable straight to a TCP port
    exec:COMMAND   a null-modem cable to COMMAND run by /bin/sh in a
                   pseudo-terminal (exec:ssh me@mac.local, exec:bash -l)
    loop           a loopback plug: every byte comes straight back
    pty[:LINK]     a pseudo-terminal on the host, as if the port were a
                   host serial device: lisarun prints its name (and
                   makes LINK a symbolic link to it), and any host
                   program opens it as a serial line (screen LINK,
                   minicom -p LINK, cu -l LINK). The line is raw: bytes
                   go both ways unchanged
    file:PATH      a cable to a file: every byte the Lisa sends is
                   written to PATH; nothing comes back
    off            nothing (as an empty specification)

  All of them are polled, never blocking the emulation, except the TCP
  connect and the name lookup, which the modem does while the Lisa waits
  for its answer, as a real modem would make it wait.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit seriallink;

{$mode objfpc}{$H+}

interface

uses SysUtils, Classes;

type
  { The host end of a serial cable: Send takes a byte from the Lisa, and Poll
    collects bytes for it, which Take then hands out. }
  TSerialLink = class
  protected
    { Received bytes; those before FInHead have been taken already. }
    FIn: array of Byte;
    FInHead: Integer;
    { Adds bytes, or a text, for the Lisa to read. }
    procedure Receive(const Buf; Count: Integer);
    procedure ReceiveStr(const S: string);
  public
    { A byte the Lisa sent. }
    procedure Send(B: Byte); virtual; abstract;
    { Collects what the far end has sent since the last call. }
    procedure Poll; virtual;
    function Available: Boolean;
    { The next byte for the Lisa; only when Available. }
    function Take: Byte;
    { Data carrier detect: something is connected. }
    function Carrier: Boolean; virtual;
    function Description: string; virtual;
    { A loopback plug: the port's own DTR and RTS come back on its inputs,
      and nothing holds bytes back for the Lisa's handshake. }
    function Loops: Boolean; virtual;
  end;

  { loop: the plug that returns everything. }
  TLoopLink = class(TSerialLink)
  public
    function Loops: Boolean; override;
    procedure Send(B: Byte); override;
    function Description: string; override;
  end;

  { A file descriptor read without blocking: a TCP socket or the master
    side of a pseudo-terminal. }
  TFdLink = class(TSerialLink)
  private
    { The descriptor; the process at the other end (exec) or 0; bytes that
      could not be written yet; whether the far end has gone; and the link's
      description. }
    FFd: LongInt;
    FPid: LongInt;
    FOut: array of Byte;
    FClosed: Boolean;
    FWhat: string;
    FSlaveFd: LongInt;    { pty: our own hold on the slave side }
    FLink: string;        { pty: the symbolic link made to it }
    { Writes as much of FOut as the descriptor takes. }
    procedure Flush;
  public
    constructor CreateTcp(const Host: string; Port: Word);
    constructor CreateExec(const Command: string);
    constructor CreatePty(const Link: string);
    destructor Destroy; override;
    procedure Close;
    procedure Send(B: Byte); override;
    procedure Poll; override;
    function Carrier: Boolean; override;
    function Description: string; override;
    property Closed: Boolean read FClosed;
  end;

  { The modem: command mode, where typed lines are commands, and online mode,
    where bytes go through to the call. }
  THayesModem = class(TSerialLink)
  private
    { The command line typed so far, and whether it is echoed. }
    FLine: string;
    FEcho: Boolean;
    { The call in progress, or nil, and whether we are in online mode. }
    FCall: TFdLink;
    FOnline: Boolean;
    { The +++ escape: how many plus signs, and when they and the last other
      byte came. }
    FPlus: Integer;
    FLastSent: QWord;       { host milliseconds }
    FPlusAt: QWord;
    { Sends a result line; carries out a command line; places a call; ends it. }
    procedure Answer(const S: string);
    procedure Command(const Cmd: string);
    procedure Dial(const Number: string; Ssh: Boolean);
    procedure HangUp;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Send(B: Byte); override;
    procedure Poll; override;
    function Carrier: Boolean; override;
    function Description: string; override;
  end;

  { file:PATH: what the Lisa sends, saved; nothing comes back. }
  TFileLink = class(TSerialLink)
  private
    FFile: TFileStream;
    FPath: string;
  public
    constructor Create(const Path: string);
    destructor Destroy; override;
    procedure Send(B: Byte); override;
    function Description: string; override;
  end;

  { Raised when a link cannot be made. }
  ESerialLink = class(Exception);

{ Makes the link a port specification names ('' is nothing: nil). }
function OpenSerialLink(const Spec: string): TSerialLink;
{ Splits host[:port], with Default when there is no port. }
procedure SplitHostPort(const S: string; Default: Word; out Host: string; out Port: Word);

implementation

uses {$ifdef gioconda}cunix, {$endif}BaseUnix, Unix, Sockets, ssockets, ctypes, TermIO;

{$ifdef gioconda}
{ Gioconda has no C library: a pseudo-terminal's master side is /dev/ptmx,
  and an ioctl says the number of its slave side, /dev/ttyp<n>. }
var SlaveName: string;

{ The C library's calls for a pseudo-terminal, done with system calls. }
function posix_openpt(flags: cint): cint;
begin
  Result := FpOpen('/dev/ptmx', flags and not O_NOCTTY);
end;

function grantpt(fd: cint): cint; begin Result := 0; end;
function unlockpt(fd: cint): cint; begin Result := 0; end;

function ptsname(fd: cint): PChar;
var num: LongInt;
begin
  if FpIOCtl(fd, PTIO_NUM, @num) < 0 then Exit(nil);
  SlaveName := '/dev/ttyp' + IntToStr(num);
  Result := PChar(SlaveName);
end;
{$else}
{ Everywhere else the C library has them. }
{$linklib c}
function posix_openpt(flags: cint): cint; cdecl; external 'c';
function grantpt(fd: cint): cint; cdecl; external 'c';
function unlockpt(fd: cint): cint; cdecl; external 'c';
function ptsname(fd: cint): PChar; cdecl; external 'c';
{$endif}

{ The ioctl numbers for "set window size" and "make this my controlling
  terminal" differ from system to system. }
const
{$if defined(gioconda)}
  TIOCSWINSZ_ = cunix.TIOCSWINSZ;
  TIOCSCTTY_ = cunix.TIOCSCTTY;
{$elseif defined(darwin)}
  TIOCSWINSZ_ = $80087467;
  TIOCSCTTY_ = $20007461;
{$else}
  TIOCSWINSZ_ = $5414;
  TIOCSCTTY_ = $540E;
{$endif}

type
  { What the window size call takes. }
  TWinSize = record
    Rows, Cols, XPixel, YPixel: Word;
  end;

{ TSerialLink }

{ Drop the bytes already taken now and then, so the buffer does not grow for
  ever; doing it at every byte would be slow. }
procedure TSerialLink.Receive(const Buf; Count: Integer);
var n: Integer;
begin
  if Count <= 0 then Exit;
  if FInHead > 4096 then
  begin
    Delete(FIn, 0, FInHead);
    FInHead := 0;
  end;
  n := Length(FIn);
  SetLength(FIn, n + Count);
  Move(Buf, FIn[n], Count);
end;

procedure TSerialLink.ReceiveStr(const S: string);
begin
  if S <> '' then Receive(S[1], Length(S));
end;

procedure TSerialLink.Poll;
begin
end;

function TSerialLink.Available: Boolean;
begin
  Result := FInHead < Length(FIn);
end;

{ When the last byte is taken the buffer can be emptied for free. }
function TSerialLink.Take: Byte;
begin
  Result := FIn[FInHead];
  Inc(FInHead);
  if FInHead = Length(FIn) then
  begin
    SetLength(FIn, 0);
    FInHead := 0;
  end;
end;

{ A plain cable is always connected. }
function TSerialLink.Carrier: Boolean;
begin
  Result := True;
end;

function TSerialLink.Description: string;
begin
  Result := ClassName;
end;

function TSerialLink.Loops: Boolean;
begin
  Result := False;
end;

{ TLoopLink }

function TLoopLink.Loops: Boolean;
begin
  Result := True;
end;

procedure TLoopLink.Send(B: Byte);
begin
  Receive(B, 1);
end;

function TLoopLink.Description: string;
begin
  Result := 'loopback plug';
end;

{ TFdLink }

{ Reads and writes on the descriptor return at once instead of waiting,
  because Poll is called from the emulator's own loop. }
procedure SetNonBlocking(Fd: LongInt);
begin
  FpFcntl(Fd, F_SETFL, FpFcntl(Fd, F_GETFL) or O_NONBLOCK);
end;

{ A TCP connection. Host names are looked up by TInetSocket. }
constructor TFdLink.CreateTcp(const Host: string; Port: Word);
var s: TInetSocket;
begin
  inherited Create;
  FFd := -1;
  FPid := -1;
  FSlaveFd := -1;
  try
    s := TInetSocket.Create(Host, Port);
  except
    on E: Exception do
      raise ESerialLink.CreateFmt('cannot connect to %s port %d: %s', [Host, Port, E.Message]);
  end;
  { Keep the descriptor; the TInetSocket object would close it. }
  FFd := FpDup(s.Handle);
  s.Free;
  SetNonBlocking(FFd);
  FWhat := Format('%s port %d', [Host, Port]);
end;

{ A program at the far end of the line, run by the shell in a pseudo-terminal
  of 24 lines by 80 columns. }
constructor TFdLink.CreateExec(const Command: string);
var
  slave: string;
  ws: TWinSize;
  sfd: LongInt;
  args: array[0..3] of PChar;
begin
  inherited Create;
  FWhat := Command;
  FPid := -1;
  FSlaveFd := -1;
  FFd := posix_openpt(O_RDWR or O_NOCTTY);
  if (FFd < 0) or (grantpt(FFd) <> 0) or (unlockpt(FFd) <> 0) then
    raise ESerialLink.Create('cannot open a pseudo-terminal');
  slave := StrPas(ptsname(FFd));
  ws.Rows := 24; ws.Cols := 80; ws.XPixel := 0; ws.YPixel := 0;
  FpIOCtl(FFd, TIOCSWINSZ_, @ws);
  { From here there are two processes: FPid is 0 in the child, which becomes
    the command and never returns. }
  FPid := FpFork;
  if FPid < 0 then raise ESerialLink.Create('cannot start ' + Command);
  if FPid = 0 then
  begin
    { The child: a session of its own with the pseudo-terminal as its
      controlling terminal, as getty would give a serial line. }
    FpClose(FFd);
    FpSetsid;
    sfd := FpOpen(slave, O_RDWR);
    if sfd < 0 then FpExit(127);
    FpIOCtl(sfd, TIOCSCTTY_, nil);
    FpDup2(sfd, 0); FpDup2(sfd, 1); FpDup2(sfd, 2);
    if sfd > 2 then FpClose(sfd);
    args[0] := '/bin/sh';
    args[1] := '-c';
    args[2] := PChar('TERM=vt100; LINES=24; COLUMNS=80; export TERM LINES COLUMNS; exec ' + Command);
    args[3] := nil;
    FpExecv('/bin/sh', @args[0]);
    FpExit(127);
  end;
  SetNonBlocking(FFd);
end;

{ A pseudo-terminal for some other program on the host to open. With Link, a
  symbolic link with a fixed name points at it. }
constructor TFdLink.CreatePty(const Link: string);
var
  slave: string;
  tio: TermIOS;
begin
  inherited Create;
  FPid := -1;
  FSlaveFd := -1;
  FFd := posix_openpt(O_RDWR or O_NOCTTY);
  if (FFd < 0) or (grantpt(FFd) <> 0) or (unlockpt(FFd) <> 0) then
    raise ESerialLink.Create('cannot open a pseudo-terminal');
  slave := StrPas(ptsname(FFd));
  { Hold the slave open ourselves, so the master reads "nothing yet"
    rather than EIO while no host program has the line open, and the
    line stays up when one closes it; and make it raw, a plain serial
    line with no echo or line editing. }
  FSlaveFd := FpOpen(slave, O_RDWR or O_NOCTTY);
  if FSlaveFd >= 0 then
  begin
    if TCGetAttr(FSlaveFd, tio) = 0 then
    begin
      CFMakeRaw(tio);
      TCSetAttr(FSlaveFd, TCSANOW, tio);
    end;
  end;
  { Remove a link left by an earlier run, then make a new one. }
  if Link <> '' then
  begin
    FpUnlink(Link);
    if FpSymlink(PChar(slave), PChar(Link)) <> 0 then
      raise ESerialLink.CreateFmt('cannot make %s a link to %s', [Link, slave]);
    FLink := Link;
    FWhat := Format('pseudo-terminal %s (%s)', [slave, Link]);
  end
  else FWhat := 'pseudo-terminal ' + slave;
  SetNonBlocking(FFd);
end;

destructor TFdLink.Destroy;
begin
  Close;
  inherited Destroy;
end;

{ Close the line and end the process behind it: ask with SIGHUP, as a line
  that hangs up does, and use SIGKILL if it is still there 20 ms later.
  Waiting for it keeps no zombie behind. }
procedure TFdLink.Close;
var status: cint;
begin
  if FFd >= 0 then FpClose(FFd);
  FFd := -1;
  if FSlaveFd >= 0 then FpClose(FSlaveFd);
  FSlaveFd := -1;
  if FLink <> '' then FpUnlink(FLink);
  FLink := '';
  FClosed := True;
  if FPid > 0 then
  begin
    if FpWaitPid(FPid, @status, WNOHANG) = 0 then
    begin
      FpKill(FPid, SIGHUP);
      Sleep(20);
      if FpWaitPid(FPid, @status, WNOHANG) = 0 then
      begin
        FpKill(FPid, SIGKILL);
        FpWaitPid(FPid, @status, 0);
      end;
    end;
    FPid := -1;
  end;
end;

{ Bytes are collected and written 64 at a time, or at the next Poll. }
procedure TFdLink.Send(B: Byte);
var n: Integer;
begin
  if FClosed then Exit;
  n := Length(FOut);
  SetLength(FOut, n + 1);
  FOut[n] := B;
  if n + 1 >= 64 then Flush;
end;

{ EAGAIN and EINTR mean "later"; any other error means the far end has gone. }
procedure TFdLink.Flush;
var n: TSsize;
begin
  if FClosed or (Length(FOut) = 0) then Exit;
  n := FpWrite(FFd, FOut[0], Length(FOut));
  if n > 0 then Delete(FOut, 0, n)
  else if (n < 0) and (FpGetErrno <> ESysEAGAIN) and (FpGetErrno <> ESysEINTR) then Close;
end;

procedure TFdLink.Poll;
var
  buf: array[0..1023] of Byte;
  n: TSsize;
  status: cint;
begin
  if FClosed then Exit;
  Flush;
  { Read until the descriptor has no more for now. }
  repeat
    n := FpRead(FFd, buf, SizeOf(buf));
    if n > 0 then Receive(buf, n);
  until n < SizeOf(buf);
  if n = 0 then Close   { the far end closed }
  else if (n < 0) and (FpGetErrno <> ESysEAGAIN) and (FpGetErrno <> ESysEINTR) then
    Close                { EIO: the command run in the pty has exited }
  else if (FPid > 0) and (FpWaitPid(FPid, @status, WNOHANG) = FPid) then
  begin
    FPid := -1;
    { Its last output may still be in the pty; read it next time. }
  end;
end;

{ The carrier signal is the connection itself. }
function TFdLink.Carrier: Boolean;
begin
  Result := not FClosed;
end;

function TFdLink.Description: string;
begin
  Result := FWhat;
end;

{ THayesModem }

constructor THayesModem.Create;
begin
  inherited Create;
  FEcho := True;
end;

destructor THayesModem.Destroy;
begin
  FCall.Free;
  inherited Destroy;
end;

{ The modem's result lines have CR LF before and after them. }
procedure THayesModem.Answer(const S: string);
begin
  ReceiveStr(#13#10 + S + #13#10);
end;

procedure THayesModem.HangUp;
begin
  FreeAndNil(FCall);
  FOnline := False;
end;

{ Splits HOST:PORT. No port gives the default, a bad one gives 0. }
procedure SplitHostPort(const S: string; Default: Word; out Host: string; out Port: Word);
var p, n: Integer;
begin
  Host := Trim(S);
  Port := Default;
  p := LastDelimiter(':', Host);
  if p > 0 then
  begin
    { 0 for anything but 1-65535: 99999 used to wrap round to port 34463 }
    n := StrToIntDef(Copy(Host, p + 1, MaxInt), 0);
    if (n < 1) or (n > 65535) then n := 0;
    Port := n;
    Host := Copy(Host, 1, p - 1);
  end;
end;

{ Places the call that a dial command asks for: telnet over TCP, or ssh
  through the ssh program. }
procedure THayesModem.Dial(const Number: string; Ssh: Boolean);
var
  host, cmd: string;
  port: Word;
  i: Integer;
begin
  HangUp;
  if Ssh then SplitHostPort(Number, 22, host, port)
  else SplitHostPort(Number, 23, host, port);
  { Only the characters a host name, a user name or a port has: what is
    dialled never reaches the shell as anything else. }
  for i := 1 to Length(host) do
    if not (host[i] in ['A'..'Z', 'a'..'z', '0'..'9', '.', '-', '_', '@']) then
    begin
      Answer('ERROR');
      Exit;
    end;
  { and not a leading -, which ssh would take as an option (ATDS -D1080) }
  if (host = '') or (port = 0) or (host[1] = '-') then
  begin
    Answer('ERROR');
    Exit;
  end;
  try
    if Ssh then
    begin
      cmd := 'ssh -e none';
      if port <> 22 then cmd := cmd + ' -p ' + IntToStr(port);
      FCall := TFdLink.CreateExec(cmd + ' ' + host);
    end
    else
      FCall := TFdLink.CreateTcp(host, port);
  except
    on E: ESerialLink do
    begin
      Answer('NO CARRIER');
      Exit;
    end;
  end;
  FOnline := True;
  FPlus := 0;
  Answer('CONNECT 9600');
end;

{ Carries out one line typed in command mode: AT and then the commands, one
  after the other. }
procedure THayesModem.Command(const Cmd: string);
var
  c: string;
  i: Integer;
begin
  c := Trim(Cmd);
  if c = '' then Exit;
  if UpperCase(Copy(c, 1, 2)) <> 'AT' then
  begin
    Answer('ERROR');
    Exit;
  end;
  Delete(c, 1, 2);
  { AT alone only asks whether the modem is there. }
  if c = '' then begin Answer('OK'); Exit; end;
  case UpCase(c[1]) of
    'D':
      begin
        { ATDT and ATDP dial a TCP host, ATDS an ssh host, ATD either
          by the word ssh: ATD ssh me@mac. }
        Delete(c, 1, 1);
        c := TrimLeft(c);
        if (c <> '') and (UpCase(c[1]) in ['T', 'P']) then Dial(Copy(c, 2, MaxInt), False)
        else if (c <> '') and (UpCase(c[1]) = 'S') and (LowerCase(Copy(c, 1, 4)) <> 'ssh ') then
          Dial(Copy(c, 2, MaxInt), True)
        else if LowerCase(Copy(c, 1, 4)) = 'ssh ' then Dial(Copy(c, 5, MaxInt), True)
        else Dial(c, False);
        Exit;
      end;
    { ATO goes back online after +++. }
    'O':
      if FCall <> nil then
      begin
        FOnline := True;
        Answer('CONNECT 9600');
        Exit;
      end
      else begin Answer('NO CARRIER'); Exit; end;
  end;
  { The other commands are single letters, some with a digit after them. }
  i := 1;
  while i <= Length(c) do
  begin
    case UpCase(c[i]) of
      'E': begin FEcho := (i < Length(c)) and (c[i + 1] = '1'); if i < Length(c) then Inc(i); end;
      'H': begin HangUp; if (i < Length(c)) and (c[i + 1] in ['0', '1']) then Inc(i); end;
      'Z': begin HangUp; FEcho := True; end;
      'I': ReceiveStr(#13#10'Lisa emulator modem: ATDT host[:port] telnet, ATDS [user@]host ssh');
      { The rest (Q, V, X, M, L, S registers, &C, &D, ...) set things a
        connection over the internet has no use for. }
      ' ', '&', '\', '%', 'A'..'D', 'F', 'G', 'J'..'Y', '0'..'9', '=', '?', ',': ;
    else
      begin Answer('ERROR'); Exit; end;
    end;
    Inc(i);
  end;
  Answer('OK');
end;

{ A byte from the Lisa: to the far end when online, else typed into the
  command line. }
procedure THayesModem.Send(B: Byte);
var now: QWord;
begin
  now := GetTickCount64;
  if FOnline then
  begin
    { +++ after a second of quiet, then a second more, is the escape. }
    if (B = Ord('+')) and ((FPlus > 0) or (now - FLastSent >= 1000)) and (FPlus < 3) then
    begin
      Inc(FPlus);
      FPlusAt := now;
    end
    else FPlus := 0;
    FLastSent := now;
    if FCall <> nil then FCall.Send(B);
    Exit;
  end;
  { Command mode: echo the character, and act on return (13) and on backspace
    and delete (8 and 127). Line feeds are ignored. }
  FLastSent := now;
  if FEcho then Receive(B, 1);
  case B of
    13: begin Command(FLine); FLine := ''; end;
    8, 127: if FLine <> '' then SetLength(FLine, Length(FLine) - 1);
    10: ;
  else
    if Length(FLine) < 80 then FLine := FLine + Chr(B);
  end;
end;

{ Called regularly: take what the far end sent, finish a +++ escape, and
  notice a call that has ended. }
procedure THayesModem.Poll;
begin
  if FCall = nil then Exit;
  FCall.Poll;
  while FCall.Available do
  begin
    { What the far end sends only goes to the Lisa while online; in
      command mode a real modem holds the call but not the data. }
    if FOnline then
    begin
      SetLength(FIn, Length(FIn) + 1);
      FIn[High(FIn)] := FCall.Take;
    end
    else FCall.Take;
  end;
  { The second of quiet after the third plus sign has passed. }
  if FOnline and (FPlus = 3) and (GetTickCount64 - FPlusAt >= 1000) then
  begin
    FOnline := False;
    FPlus := 0;
    Answer('OK');
  end;
  if FCall.Closed then
  begin
    HangUp;
    Answer('NO CARRIER');
  end;
end;

function THayesModem.Carrier: Boolean;
begin
  Result := (FCall <> nil) and not FCall.Closed;
end;

function THayesModem.Description: string;
begin
  Result := 'modem';
end;

{ What the Lisa sends goes into a file; nothing comes back. }
{ TFileLink }

constructor TFileLink.Create(const Path: string);
begin
  inherited Create;
  FPath := Path;
  try
    FFile := TFileStream.Create(Path, fmCreate);
  except
    on E: Exception do
      raise ESerialLink.CreateFmt('cannot write %s: %s', [Path, E.Message]);
  end;
end;

destructor TFileLink.Destroy;
begin
  FFile.Free;
  inherited Destroy;
end;

procedure TFileLink.Send(B: Byte);
begin
  FFile.WriteByte(B);
end;

function TFileLink.Description: string;
begin
  Result := 'file ' + FPath;
end;

{ Makes the link a port-a or port-b setting describes; nil for no link. }
function OpenSerialLink(const Spec: string): TSerialLink;
var host: string; port: Word;
begin
  if (Spec = '') or (Spec = 'off') then Exit(nil);
  if Spec = 'pty' then Exit(TFdLink.CreatePty(''));
  if Copy(Spec, 1, 4) = 'pty:' then Exit(TFdLink.CreatePty(Copy(Spec, 5, MaxInt)));
  if (Copy(Spec, 1, 5) = 'file:') and (Length(Spec) > 5) then Exit(TFileLink.Create(Copy(Spec, 6, MaxInt)));
  if Spec = 'modem' then Exit(THayesModem.Create);
  if Spec = 'loop' then Exit(TLoopLink.Create);
  if Copy(Spec, 1, 4) = 'tcp:' then
  begin
    SplitHostPort(Copy(Spec, 5, MaxInt), 23, host, port);
    if (host = '') or (port = 0) then
      raise ESerialLink.Create('expected tcp:HOST:PORT with a port of 1-65535, got ''' + Spec + '''');
    Exit(TFdLink.CreateTcp(host, port));
  end;
  if Copy(Spec, 1, 5) = 'exec:' then Exit(TFdLink.CreateExec(Copy(Spec, 6, MaxInt)));
  raise ESerialLink.Create('expected off, modem, tcp:HOST:PORT, exec:COMMAND, pty[:LINK], file:PATH or loop, got ''' + Spec + '''');
end;

end.
