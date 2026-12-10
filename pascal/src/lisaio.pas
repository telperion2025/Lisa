{ lisaio.pas - VIA 6522 placeholder model and Lisa I/O-space dispatch.

  Port of lisa_emu/core/via.py, kept behaviour-for-behaviour identical so the
  Pascal and Python boots can be compared step by step. Everything marked
  [TBD] there is a bring-up placeholder here too, to be replaced by real
  VIA, COPS and IWM/6504 models.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit lisaio;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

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
    constructor Create(const AName: string);
    function Read(Reg: Integer): Byte;
    procedure Write(Reg: Integer; Value: Byte);
    procedure Push(Value: Byte);
  private
    function Pop: Byte;
    procedure RefreshInputQueue;
  end;

  TLisaIO = class
  public
    Via1, Via2: TVIA6522;
    Cdd81Polls: Integer;
    constructor Create;
    destructor Destroy; override;
    { Returns the value read, or -1 when the address is not I/O space. }
    function Read(Phys: LongWord): Integer;
    { Returns True when the address is I/O space (the write is consumed). }
    function Write(Phys: LongWord; Value: LongWord): Boolean;
  private
    function DecodeVia(Phys: LongWord; out Via: TVIA6522): Integer;
  end;

implementation

constructor TVIA6522.Create(const AName: string);
begin
  inherited Create;
  Name := AName;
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
  { [TBD] provisional input defaults so ROM POST passes its wait loops. }
  Via1.IrbIn := $40;
  Via2.IrbIn := $10;
end;

destructor TLisaIO.Destroy;
begin
  Via1.Free;
  Via2.Free;
  inherited Destroy;
end;

function TLisaIO.DecodeVia(Phys: LongWord; out Via: TVIA6522): Integer;
const
  Bases: array[0..3] of LongWord = ($FCD901, $FCDD01, $FCDD81, $FCD981);
  Strides: array[0..3] of Integer = (8, 8, 2, 2);
var i: Integer; delta: LongInt;
begin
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
  if via <> nil then Exit(via.Read(reg));
  if (Phys < $FC0000) or (Phys > $FDFFFF) then Exit(-1);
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
  { [TBD] other I/O reads 0; the slot signature space reads $FF (no card). }
  if (Phys >= $FCC100) and (Phys <= $FCC1FF) then Exit($FF);
  Result := 0;
end;

function TLisaIO.Write(Phys: LongWord; Value: LongWord): Boolean;
var via: TVIA6522; reg: Integer;
begin
  reg := DecodeVia(Phys, via);
  if via <> nil then
  begin
    via.Write(reg, Byte(Value));
    Exit(True);
  end;
  Result := (Phys >= $FC0000) and (Phys <= $FDFFFF);
end;

end.
