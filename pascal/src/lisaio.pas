{ lisaio.pas - VIA 6522 placeholder model and Lisa I/O-space dispatch.

  Port of lisa_emu/core/via.py, kept behaviour-for-behaviour identical so the
  Pascal and Python boots can be compared step by step. Everything marked
  [TBD] there is a bring-up placeholder here too, to be replaced by real
  VIA, COPS and IWM/6504 models. The floppy controller's shared RAM
  ($FCC000-$FCC7FF) is TFloppyController (floppyctl.pas), which has no
  Python counterpart.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit lisaio;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

uses floppyctl, cops, profile;

type
  TVIA6522 = class
  public
    Name: string;
    Regs: array[0..15] of Byte;
    DdrA, DdrB, Orb, Ora, IrbIn, IraIn, Ifr, Ier: Byte;
    { [TBD] COPS->VIA2 byte queue: the next byte appears in IRA with CA1 set. }
    InputQueue: array of Byte;
    DirectInput: Boolean;
    { [TBD] bring-up: COPS ready line (PB6) toggles every 3 reads of port B. }
    CopsReadyStub: Boolean;
    CopsPolls: Integer;
    { Timers (6522 data sheet). T1: 16-bit counter and latch, IFR bit 6,
      one-shot or free-running (ACR bit 6). T2: one-shot interval timer,
      IFR bit 5 (pulse counting, ACR bit 5, is not modelled). }
    T1Counter, T1Latch, T2Counter: Word;
    T2LatchLo, Acr: Byte;
    T1Armed, T2Armed: Boolean;
    constructor Create(const AName: string);
    { One E-clock tick. }
    procedure Tick;
    { IRQ output: an enabled flag is set. }
    function Irq: Boolean; inline;
    function Read(Reg: Integer): Byte;
    procedure Write(Reg: Integer; Value: Byte);
    procedure Push(Value: Byte);
  private
    function Pop: Byte;
    procedure RefreshInputQueue;
  end;

const
  { Vertical retrace: 60 Hz [C, manual] in E-clock ticks (5.09376 MHz CPU
    clock / 10 / 60). }
  VR_PERIOD = 8490;

type
  TLisaIO = class
  public
    Via1, Via2: TVIA6522;
    Fdc: TFloppyController;
    Cops: TCops;
    { ProFile on the parallel port, or nil (nothing attached). }
    HardDisk: TProFile;
    HdBusyLine: Boolean;
    { False: the floppy controller and the COPS are left out: the floppy
      window reads as the old placeholders did (0, and $FF at $FCC100-
      $FCC1FF) and the keyboard VIA keeps its bring-up stubs, as in the
      Python reference; for lockstep comparisons (lisarun --no-fdc). }
    FdcEnabled: Boolean;
    Cdd81Polls: Integer;
    { Vertical retrace interrupt [C, manual]: enabled by any access to
      $FCE01A, disabled and cleared by any access to $FCE018, disabled at
      reset; pending shows as status register bit 2 = 0 and drives level 1. }
    VrEnabled, VrPending: Boolean;
    { Video address latch $FCE800 [C, RM248/LDEQU]: D5-D0 are physical
      address bits 20-15 of the frame buffer (90 bytes a line, 720x364). }
    VideoLatch: Byte;
    FrameTicks: Integer;
    { System status register $FCF801, active low [C, manual]: bit 0 soft
      error, 1 hard error, 2 vertical retrace, 3 bus timeout. Bits 4-7
      (video bit, sync, serial number) read 0 [TBD]. }
    function StatusReg: Byte;
    constructor Create;
    destructor Destroy; override;
    { One E-clock tick of every device. }
    procedure Tick;
    { Highest 68000 interrupt level asserted [S, MAME lisa.cpp; levels C,
      manual]: the keyboard/COPS VIA ($FCDD81) on level 2, the parallel
      VIA ($FCD901), the floppy controller's FDIR and the vertical
      retrace on level 1. }
    function IrqLevel: Integer;
    { Returns the value read, or -1 when the address is not I/O space. }
    function Read(Phys: LongWord): Integer;
    { Returns True when the address is I/O space (the write is consumed). }
    function Write(Phys: LongWord; Value: LongWord): Boolean;
    procedure AttachHardDisk(const Path: string);
  private
    procedure TickHardDisk;
    procedure HardDiskLines;
    function DecodeVia(Phys: LongWord; out Via: TVIA6522): Integer;
  end;

implementation

constructor TVIA6522.Create(const AName: string);
begin
  inherited Create;
  Name := AName;
  T1Counter := $FFFF; T1Latch := $FFFF; T2Counter := $FFFF;
end;

procedure TVIA6522.Tick;
begin
  if T1Counter = 0 then
  begin
    if T1Armed then Ifr := Ifr or $40;
    if (Acr and $40) <> 0 then T1Counter := T1Latch   { free-running }
    else
    begin
      T1Armed := False;                                 { one-shot }
      T1Counter := $FFFF;
    end;
  end
  else Dec(T1Counter);
  if (Acr and $20) = 0 then
  begin
    if T2Counter = 0 then
    begin
      if T2Armed then Ifr := Ifr or $20;
      T2Armed := False;
      T2Counter := $FFFF;
    end
    else Dec(T2Counter);
  end;
end;

function TVIA6522.Irq: Boolean;
begin
  Result := (Ifr and Ier and $7F) <> 0;
end;

procedure TVIA6522.Push(Value: Byte);
begin
  SetLength(InputQueue, Length(InputQueue) + 1);
  InputQueue[High(InputQueue)] := Value;
end;

function TVIA6522.Pop: Byte;
begin
  Result := InputQueue[0];
  if Length(InputQueue) > 1 then
    Move(InputQueue[1], InputQueue[0], Length(InputQueue) - 1);
  SetLength(InputQueue, Length(InputQueue) - 1);
end;

procedure TVIA6522.RefreshInputQueue;
begin
  if (Length(InputQueue) > 0) and ((Ifr and $02) = 0) then
  begin
    IraIn := Pop;
    Ifr := Ifr or $02;
  end;
end;

function TVIA6522.Read(Reg: Integer): Byte;
var v: Byte;
begin
  Reg := Reg and $F;
  case Reg of
    0:
      begin
        if CopsReadyStub then
        begin
          Inc(CopsPolls);
          if ((CopsPolls div 3) mod 2) <> 0 then IrbIn := IrbIn or $40
          else IrbIn := IrbIn and not $40;
        end;
        v := (Orb and DdrB) or (IrbIn and not DdrB);
        Ifr := Ifr and not $18;
        Result := v;
      end;
    1:
      begin
        if DirectInput and (Length(InputQueue) > 0) then Exit(Pop);
        RefreshInputQueue;
        if (Ifr and $02) <> 0 then v := IraIn
        else v := (Ora and DdrA) or (IraIn and not DdrA);
        Ifr := Ifr and not $03;
        RefreshInputQueue;
        Result := v;
      end;
    2: Result := DdrB;
    3: Result := DdrA;
    4: begin Result := Byte(T1Counter); Ifr := Ifr and not $40; end;
    5: Result := T1Counter shr 8;
    6: Result := Byte(T1Latch);
    7: Result := T1Latch shr 8;
    8: begin Result := Byte(T2Counter); Ifr := Ifr and not $20; end;
    9: Result := T2Counter shr 8;
    11: Result := Acr;
    13:
      begin
        RefreshInputQueue;
        v := Ifr and $7F;
        if (v and Ier and $7F) <> 0 then v := v or $80;
        Result := v;
      end;
    14: Result := (Ier and $7F) or $80;
  else
    Result := Regs[Reg];
  end;
end;

procedure TVIA6522.Write(Reg: Integer; Value: Byte);
begin
  Reg := Reg and $F;
  Regs[Reg] := Value;
  case Reg of
    0: begin Orb := Value; Ifr := Ifr and not $18; end;
    1: begin Ora := Value; Ifr := Ifr and not $03; end;
    2: DdrB := Value;
    3: DdrA := Value;
    4, 6: T1Latch := (T1Latch and $FF00) or Value;
    5:
      begin
        T1Latch := (T1Latch and $00FF) or (Word(Value) shl 8);
        T1Counter := T1Latch;
        Ifr := Ifr and not $40;
        T1Armed := True;
      end;
    7:
      begin
        T1Latch := (T1Latch and $00FF) or (Word(Value) shl 8);
        Ifr := Ifr and not $40;
      end;
    8: T2LatchLo := Value;
    9:
      begin
        T2Counter := (Word(Value) shl 8) or T2LatchLo;
        Ifr := Ifr and not $20;
        T2Armed := True;
      end;
    11: Acr := Value;
    13: Ifr := Ifr and not (Value and $7F);
    14: if (Value and $80) <> 0 then Ier := Ier or (Value and $7F)
        else Ier := Ier and not (Value and $7F);
  end;
end;

constructor TLisaIO.Create;
begin
  inherited Create;
  Via1 := TVIA6522.Create('VIA1');
  Via2 := TVIA6522.Create('VIA2');
  Fdc := TFloppyController.Create;
  Cops := TCops.Create;
  FdcEnabled := True;
  { [TBD] provisional input defaults so ROM POST passes its wait loops. }
  Via1.IrbIn := $40;
  Via2.IrbIn := $00;
end;

procedure TLisaIO.AttachHardDisk(const Path: string);
begin
  HardDisk := TProFile.Create;
  HardDisk.Open(Path);
  { OCD low (cable connected), BSY high (ready); the output lines ENBL,
    DIR and CMD read high while port B leaves them as inputs (pulled up
    [TBD]), so a read-modify-write of ORB before DDRB is set does not
    assert CMD (boot ROM PROINIT does one). }
  Via1.IrbIn := (Via1.IrbIn and not $03) or $02 or $1C;
  HdBusyLine := True;
end;

procedure TLisaIO.TickHardDisk;
var line: Boolean;
begin
  HardDisk.Tick;
  { BSY on PB1 (1 = ready) and CA1; PCR bit 0 picks the active edge. }
  line := not HardDisk.Busy;
  if line then Via1.IrbIn := Via1.IrbIn or $02
  else Via1.IrbIn := Via1.IrbIn and not $02;
  Via1.IrbIn := Via1.IrbIn and not $01;
  if line <> HdBusyLine then
  begin
    if line = ((Via1.Regs[12] and $01) <> 0) then Via1.Ifr := Via1.Ifr or $02;
    HdBusyLine := line;
  end;
end;

procedure TLisaIO.HardDiskLines;
var reply: Byte;
begin
  { CMD is PB4, asserted low when driven; the reply byte is port A as
    driven by the 68000. }
  reply := (Via1.Ora and Via1.DdrA) or (HardDisk.Bus and not Via1.DdrA);
  HardDisk.SetCmd(((Via1.DdrB and $10) <> 0) and ((Via1.Orb and $10) = 0), reply);
end;

destructor TLisaIO.Destroy;
begin
  HardDisk.Free;
  Via1.Free;
  Via2.Free;
  Fdc.Free;
  Cops.Free;
  inherited Destroy;
end;

procedure TLisaIO.Tick;
begin
  Via1.Tick;
  Via2.Tick;
  if FdcEnabled then
  begin
    Fdc.Tick;
    { FDIR on VIA2 PB4 and DSKDIAG on VIA1 PB6 (see floppyctl). }
    if Fdc.Fdir then Via2.IrbIn := Via2.IrbIn or $10
    else Via2.IrbIn := Via2.IrbIn and not $10;
    if Fdc.DiskDiag then Via1.IrbIn := Via1.IrbIn or $40
    else Via1.IrbIn := Via1.IrbIn and not $40;
    { COPS: CRDY on VIA2 PB6; its next byte latched into port A with CA1. }
    Cops.Tick;
    if Cops.Crdy then Via2.IrbIn := Via2.IrbIn or $40
    else Via2.IrbIn := Via2.IrbIn and not $40;
    if ((Via2.Ifr and $02) = 0) and Cops.HasByte then
    begin
      Via2.IraIn := Cops.Take;
      Via2.Ifr := Via2.Ifr or $02;
    end;
  end;
  if HardDisk <> nil then TickHardDisk;
  Inc(FrameTicks);
  if FrameTicks >= VR_PERIOD then
  begin
    FrameTicks := 0;
    if VrEnabled then VrPending := True;
  end;
end;

function TLisaIO.IrqLevel: Integer;
begin
  if Via2.Irq then Result := 2
  else if Via1.Irq or VrPending or (FdcEnabled and Fdc.Fdir) then Result := 1
  else Result := 0;
end;

function TLisaIO.StatusReg: Byte;
begin
  Result := $0B;
  if not VrPending then Result := Result or $04;
end;

function TLisaIO.DecodeVia(Phys: LongWord; out Via: TVIA6522): Integer;
const
  Bases: array[0..3] of LongWord = ($FCD901, $FCDD01, $FCDD81, $FCD981);
  Strides: array[0..3] of Integer = (8, 8, 2, 2);
var i: Integer; delta: LongInt;
begin
  { The I/O board decodes the VIAs on A10 [C, OS source-PROFILE: parallel
    VIA at $FCD801 (the ROM uses $FCD901), keyboard VIA status at $FCDC01
    (the ROM uses $FCDD81)]: odd addresses $FCD800-$FCDBFF are the parallel
    VIA, registers 8 bytes apart; $FCDC00-$FCDFFF the keyboard VIA, 2 apart. }
  if FdcEnabled and (Phys >= $FCD800) and (Phys <= $FCDFFF) and Odd(Phys) then
  begin
    if (Phys and $400) = 0 then
    begin
      Via := Via1;
      Exit((Phys shr 3) and 15);
    end;
    Via := Via2;
    Exit((Phys shr 1) and 15);
  end;
  for i := 0 to 3 do
  begin
    delta := LongInt(Phys) - LongInt(Bases[i]);
    if (delta >= 0) and (delta <= 15 * Strides[i]) and (delta mod Strides[i] = 0) then
    begin
      if i < 2 then Via := Via1 else Via := Via2;
      Exit(delta div Strides[i]);
    end;
  end;
  Via := nil;
  Result := -1;
end;

function TLisaIO.Read(Phys: LongWord): Integer;
var via: TVIA6522; reg: Integer;
begin
  reg := DecodeVia(Phys, via);
  if via <> nil then
  begin
    { Port A without handshake (register 15): no flags change [C, 6522]. }
    if FdcEnabled and (via = Via2) and (reg = 15) then
      Exit((via.Ora and via.DdrA) or (via.IraIn and not via.DdrA));
    if (HardDisk <> nil) and (via = Via1) then
      case reg of
        1:
          begin
            via.Read(1);   { flags }
            if via.DdrA <> 0 then Exit(via.Ora and via.DdrA);
            Exit(HardDisk.TakeByte);
          end;
        15: Exit((via.Ora and via.DdrA) or (HardDisk.Bus and not via.DdrA));
      end;
    Exit(via.Read(reg));
  end;
  if (Phys < $FC0000) or (Phys > $FDFFFF) then Exit(-1);
  case Phys of
    $FCE018: begin VrEnabled := False; VrPending := False; Exit(0); end;
    $FCE01A: begin VrEnabled := True; Exit(0); end;
    $FCF801: Exit(StatusReg);
  end;
  if (Phys >= FDC_BASE) and (Phys <= FDC_LAST) then
  begin
    if FdcEnabled then Exit(Fdc.Read(Phys - FDC_BASE));
    if (Phys >= $FCC100) and (Phys <= $FCC1FF) then Exit($FF);
    Exit(0);
  end;
  { [TBD] IWM/FDC placeholder: $FCD000-$FCDFFF reads "ready". }
  if (Phys >= $FCD000) and (Phys <= $FCDFFF) then
  begin
    if Phys = $FCD902 then Exit(0);
    if Phys = $FCDD81 then
    begin
      reg := Cdd81Polls;
      Inc(Cdd81Polls);
      if (reg mod 8) < 4 then Exit($5F) else Exit($DF);
    end;
    Exit($5F);
  end;
  { [TBD] other I/O reads 0. }
  Result := 0;
end;

function TLisaIO.Write(Phys: LongWord; Value: LongWord): Boolean;
var via: TVIA6522; reg: Integer;
begin
  reg := DecodeVia(Phys, via);
  if via <> nil then
  begin
    via.Write(reg, Byte(Value));
    if FdcEnabled and (via = Via2) then
      case reg of
        15: via.Ora := Byte(Value);
        { The COPS takes a command when port A is driven (DDRA output). }
        3: if Byte(Value) <> 0 then Cops.Command(via.Ora);
        { PB7 driven low resets the ProFile (ROM DOCRES). }
        0, 2: if (HardDisk <> nil) and ((via.DdrB and $80) <> 0) and ((via.Orb and $80) = 0) then
                HardDisk.Reset;
      end;
    if (HardDisk <> nil) and (via = Via1) then
      case reg of
        1: HardDisk.PutByte(Byte(Value));
        15: via.Ora := Byte(Value);
        0, 2: HardDiskLines;
      end;
    Exit(True);
  end;
  case Phys of
    $FCE018: begin VrEnabled := False; VrPending := False; end;
    $FCE01A: VrEnabled := True;
    $FCE800: VideoLatch := Byte(Value);
  end;
  if FdcEnabled and (Phys >= FDC_BASE) and (Phys <= FDC_LAST) then Fdc.Write(Phys - FDC_BASE, Byte(Value));
  Result := (Phys >= $FC0000) and (Phys <= $FDFFFF);
end;

end.
