{ profile.pas - a ProFile hard disk on the built-in parallel port (the
  parallel VIA, $FCD901 / $FCD801, registers 8 bytes apart).

  Modelled at the level of the port signals the 68000 sees. Sources [C]:
  - Boot ROM RM248.B (PROINIT, CHKPROFILE, PROREAD, STRTRD, STAT01, FINDD2,
    WFBSY, WFNBSY, SENDRSP, DOCRES) and its equates in RM248.E.
  - The OS driver (LISA_OS/OS/SOURCE-PROFILEASM: PROF_INIT, DOSHAKE and the
    state machine S1..S13; source-PROFILE: drive type from the status block).

  Lines, on the parallel VIA:
    PB0 OCD   in   0 = cable connected
    PB1 BSY   in   0 = busy; also wired to CA1 (the OS takes an interrupt on
                   its edge, PCR bit 0 choosing falling or rising)
    PB2 ENBL  out  0 = enabled
    PB3 DIR   out  1 = the ProFile drives port A
    PB4 CMD   out  0 = command asserted
    PA0-7     data; register 1 (with handshake) moves one byte of a block
              or command, register 15 (no handshake) the handshake bytes.
  and on the keyboard VIA, PB7 low resets the ProFile (DOCRES).

  Handshake: the host asserts CMD; the ProFile puts a response on port A
  and asserts BSY ($01 to start a command, command + 2 once the six command
  bytes are in, $06 once the data of a write is in); the host answers $55
  on port A and releases CMD; the ProFile does the work and releases BSY.
  Command bytes: command (0 read, 1 write, 2 write-verify), block (3 bytes),
  retry count, sparing threshold. A read returns 4 status bytes then the
  532-byte block; a write takes the 532 bytes, then returns 4 status bytes.
  Block $FFFFFF reads the status (spare table) block: name, device number
  (its middle byte is the drive type: 0 = ProFile), firmware, block count.

  The image is a raw file of 532-byte blocks in block order, as the 68000
  sends them; the 68000's interleave and header layout are its own.
  Timing [TBD]: response and disk delays in E clocks, far shorter than a
  real drive.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit profile;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

const
  PROFILE_BLOCK = 532;
  PROFILE_BLOCKS = 9728;     { 5 MB ProFile [C, source-PROFILE: discsize <= 9728] }
  PROFILE_RESPONSE_TICKS = 4;
  PROFILE_READY_TICKS = 8;
  PROFILE_DISK_TICKS = 300;

type
  TProFileState = (psIdle, psResponding, psWaitReply, psWorking);
  TProFilePhase = (phIdle, phCommand, phData);

  TProFile = class
  public
    Data: array of Byte;
    Path: string;
    Dirty: Boolean;
    State: TProFileState;
    Phase: TProFilePhase;
    Busy: Boolean;           { BSY asserted (PB1 reads 0) }
    Response: Byte;
    Countdown: Integer;
    CmdAsserted: Boolean;
    InBuf: array of Byte;
    OutBuf: array of Byte;
    OutPos: Integer;
    Command: array[0..5] of Byte;
    Reads, Writes: LongWord;
    Log: Boolean;
    constructor Create;
    { Loads Path if it exists, else a blank (zeroed) drive. }
    procedure Open(const APath: string);
    procedure Save;
    procedure Reset;
    procedure Tick;
    { Port B output changed: CMD is bit 4 (0 = asserted). Reply is what the
      host drives on port A at that moment. }
    procedure SetCmd(Asserted: Boolean; Reply: Byte);
    { Register 1 write: a command or data byte. }
    procedure PutByte(Value: Byte);
    { Register 1 read: the next byte the ProFile sends. }
    function TakeByte: Byte;
    { What the ProFile drives on port A (register 15). }
    function Bus: Byte;
  private
    procedure BeginResponse;
    procedure StartWork(Ticks: Integer);
    procedure DoRead(Block: LongWord);
    procedure DoWrite(Block: LongWord);
    procedure StatusBlock(var Buf: array of Byte);
  end;

implementation

uses SysUtils, Classes;

constructor TProFile.Create;
begin
  inherited Create;
  SetLength(Data, PROFILE_BLOCK * PROFILE_BLOCKS);
  Reset;
end;

procedure TProFile.Open(const APath: string);
var f: TFileStream; n: Int64;
begin
  Path := APath;
  FillChar(Data[0], Length(Data), 0);
  if FileExists(Path) then
  begin
    f := TFileStream.Create(Path, fmOpenRead);
    try
      n := f.Size;
      if n > Length(Data) then n := Length(Data);
      if n > 0 then f.ReadBuffer(Data[0], n);
    finally
      f.Free;
    end;
  end;
  Dirty := False;
end;

procedure TProFile.Save;
var f: TFileStream;
begin
  if (Path = '') or not Dirty then Exit;
  f := TFileStream.Create(Path, fmCreate);
  try
    f.WriteBuffer(Data[0], Length(Data));
  finally
    f.Free;
  end;
  Dirty := False;
end;

procedure TProFile.Reset;
begin
  State := psIdle;
  Phase := phIdle;
  Busy := False;
  Countdown := 0;
  SetLength(InBuf, 0);
  SetLength(OutBuf, 0);
  OutPos := 0;
end;

procedure TProFile.StartWork(Ticks: Integer);
begin
  State := psWorking;
  Countdown := Ticks;
end;

procedure TProFile.Tick;
begin
  if Countdown > 0 then
  begin
    Dec(Countdown);
    if Countdown > 0 then Exit;
    case State of
      psResponding:
        begin
          Busy := True;
          State := psWaitReply;
        end;
      psWorking:
        begin
          Busy := False;
          State := psIdle;
          { CMD asserted while the drive was busy: answer it now. }
          if CmdAsserted then BeginResponse;
        end;
    end;
  end;
end;

procedure TProFile.StatusBlock(var Buf: array of Byte);
const Name = 'PROFILE      ';
var i: Integer;
begin
  FillChar(Buf[0], PROFILE_BLOCK, 0);
  for i := 1 to 13 do Buf[i - 1] := Ord(Name[i]);
  { 13-15 device number ($000000: 5 MB ProFile), 16-17 firmware revision,
    18-20 blocks, 21-22 bytes a block, 23 spares, 24 spares used, 25 bad
    blocks, then the (empty) spare and bad block lists. }
  Buf[16] := $03; Buf[17] := $98;
  Buf[18] := (PROFILE_BLOCKS shr 16) and $FF;
  Buf[19] := (PROFILE_BLOCKS shr 8) and $FF;
  Buf[20] := PROFILE_BLOCKS and $FF;
  Buf[21] := PROFILE_BLOCK shr 8; Buf[22] := PROFILE_BLOCK and $FF;
  Buf[23] := $20;
  for i := 26 to 31 do Buf[i] := $FF;
end;

procedure TProFile.DoRead(Block: LongWord);
var blk: array[0..PROFILE_BLOCK - 1] of Byte;
begin
  SetLength(OutBuf, 4 + PROFILE_BLOCK);
  FillChar(OutBuf[0], Length(OutBuf), 0);
  OutPos := 0;
  if Block = $FFFFFF then
  begin
    StatusBlock(blk);
    Move(blk[0], OutBuf[4], PROFILE_BLOCK);
  end
  else if Block < PROFILE_BLOCKS then
    Move(Data[Block * PROFILE_BLOCK], OutBuf[4], PROFILE_BLOCK)
  else
    OutBuf[0] := $04;  { [TBD] status: block out of range (byte 0 bit 2) }
  Inc(Reads);
  if Log then WriteLn(StdErr, Format('profile: read block %.6x', [Block]));
end;

procedure TProFile.DoWrite(Block: LongWord);
var n: Integer;
begin
  SetLength(OutBuf, 4);
  FillChar(OutBuf[0], 4, 0);
  OutPos := 0;
  if Block < PROFILE_BLOCKS then
  begin
    n := Length(InBuf);
    if n > PROFILE_BLOCK then n := PROFILE_BLOCK;
    FillChar(Data[Block * PROFILE_BLOCK], PROFILE_BLOCK, 0);
    if n > 0 then Move(InBuf[0], Data[Block * PROFILE_BLOCK], n);
    Dirty := True;
  end
  else
    OutBuf[0] := $04;
  Inc(Writes);
  if Log then WriteLn(StdErr, Format('profile: write block %.6x (%d bytes)', [Block, Length(InBuf)]));
end;

procedure TProFile.BeginResponse;
var i: Integer;
begin
  case Phase of
    phCommand:
      begin
        for i := 0 to 5 do
          if i < Length(InBuf) then Command[i] := InBuf[i] else Command[i] := 0;
        Response := Command[0] + 2;
      end;
    phData: Response := $06;
  else
    Response := $01;
  end;
  State := psResponding;
  Countdown := PROFILE_RESPONSE_TICKS;
end;

procedure TProFile.SetCmd(Asserted: Boolean; Reply: Byte);
var block: LongWord;
begin
  if Asserted = CmdAsserted then Exit;
  CmdAsserted := Asserted;
  if Asserted then
  begin
    if State = psIdle then BeginResponse;
  end
  else
  begin
    { CMD released before the drive answered (the OS's port set-up
      pulses it): the drive goes back to waiting [TBD]. }
    if State = psResponding then
    begin
      State := psIdle;
      Countdown := 0;
      Exit;
    end;
    if State <> psWaitReply then Exit;
    if Log then WriteLn(StdErr, Format('profile: response %.2x reply %.2x', [Response, Reply]));
    block := (LongWord(Command[1]) shl 16) or (LongWord(Command[2]) shl 8) or Command[3];
    if Reply <> $55 then
    begin
      Phase := phIdle;
      StartWork(PROFILE_READY_TICKS);
      Exit;
    end;
    case Response of
      $01:
        begin
          Phase := phCommand;
          SetLength(InBuf, 0);
          StartWork(PROFILE_READY_TICKS);
        end;
      $02:
        begin
          DoRead(block);
          Phase := phIdle;
          StartWork(PROFILE_DISK_TICKS);
        end;
      $03, $04:
        begin
          Phase := phData;
          SetLength(InBuf, 0);
          StartWork(PROFILE_READY_TICKS);
        end;
      $06:
        begin
          DoWrite(block);
          Phase := phIdle;
          StartWork(PROFILE_DISK_TICKS);
        end;
    else
      begin
        { [TBD] diagnostic commands: answered, nothing done. }
        SetLength(OutBuf, 4);
        FillChar(OutBuf[0], 4, 0);
        OutPos := 0;
        Phase := phIdle;
        StartWork(PROFILE_READY_TICKS);
      end;
    end;
  end;
end;

procedure TProFile.PutByte(Value: Byte);
begin
  SetLength(InBuf, Length(InBuf) + 1);
  InBuf[High(InBuf)] := Value;
end;

function TProFile.TakeByte: Byte;
begin
  Result := Bus;
  if OutPos < Length(OutBuf) then Inc(OutPos);
end;

function TProFile.Bus: Byte;
begin
  if State = psWaitReply then Exit(Response);
  if OutPos < Length(OutBuf) then Exit(OutBuf[OutPos]);
  Result := 0;
end;

end.
