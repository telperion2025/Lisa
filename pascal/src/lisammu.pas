{ lisammu.pas - Lisa MMU: 4 contexts x 128 segments, setup mode.

  Port of lisa_emu/lisa_mmu.py; facts and confidence marks are in
  docs/research/hardware-notes.md.
  - Logical address: segment A23-A17, page A16-A9, displacement A8-A0.
  - SORG: base page; only the low 12 bits are wired [C].
  - SLIM: bits 0-7 length (two's complement pages; for stack segments
    pages-1, valid pages being the top ones: page >= $FF - limit [C, OS
    LDASM]), bits 8-11 access [C, manual table; OS mmureadonly..mmuspecial]:
    $4 RO stack, $5 RO, $6 RW stack, $7 RW, $8/$9 I/O, $F special;
    anything else ($C included) invalid. A write to $4/$5 is a bus error.
  - Main memory wraps at 2 MB (21-bit physical bus) [C].
  - Setup mode: A14 clear = map off (A15 set: MMU registers, A15 clear:
    boot ROM); A14 set = translated normally [C].
  - Supervisor accesses use context 0; SEG1/SEG2 select the context for user
    accesses and register access [C, patent 4,926,316].

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit lisammu;

{$mode objfpc}{$H+}{$R-}{$Q-}{$inline on}

interface

uses savestate, m68k;

const
  PHYS_MEM_MASK = $1FFFFF;
  IO_SPACE_BASE = $FC0000;
  IO_SPACE_MASK = $03FFFF;
  SPECIAL_SPACE_BASE = $FE0000;
  BOOT_ROM_MASK = $3FFF;

type
  TSegReg = record
    Sorg, Slim: Word;
  end;

  TLisaMMU = class
  public
    Regs: array[0..3, 0..127] of TSegReg;
    Setup: Boolean;
    Context: Integer;
    { [TBD] bring-up: invalid segments pass through instead of bus-erroring,
      as LisaMMU(bringup=True) does in Python. }
    Bringup: Boolean;
    constructor Create;
    procedure SyncState(S: TStateIO);
    function Translate(Logical: LongWord; IsWrite, Sup: Boolean): LongWord;
    function ReadReg(Addr: LongWord): Word;
    procedure WriteReg(Addr: LongWord; Value: Word);
  end;

implementation

constructor TLisaMMU.Create;
begin
  inherited Create;
  Setup := True;          { power-on: setup set (map disabled) }
end;

function TLisaMMU.Translate(Logical: LongWord; IsWrite, Sup: Boolean): LongWord;
var ctx, seg, page, limit, typ: Integer; offset, base: LongWord; r: TSegReg;
begin
  Logical := Logical and $FFFFFF;
  if Setup and ((Logical and $4000) = 0) then
  begin
    if (Logical and $8000) <> 0 then
      Exit(Logical);            { MMU registers: decoded by the bus }
    Exit(SPECIAL_SPACE_BASE + (Logical and BOOT_ROM_MASK));
  end;
  if Sup then ctx := 0 else ctx := Context and 3;
  seg := (Logical shr 17) and $7F;
  offset := Logical and $1FFFF;
  page := (offset shr 9) and $FF;
  r := Regs[ctx, seg];
  limit := r.Slim and $FF;
  typ := (r.Slim shr 8) and $F;
  if (typ = 4) or (typ = 6) then
  begin
    { stack ($4 read only, $6 read/write): the top limit+1 pages are
      valid (OS LDASM) [C] }
    if page < $FF - limit then raise EM68kBusError.Create(Logical, IsWrite);
  end
  else if limit <> 0 then
  begin
    if page >= ((-limit) and $FF) then raise EM68kBusError.Create(Logical, IsWrite);
  end;
  if not (typ in [4..9, $F]) then
  begin
    { $C and every other unlisted code: page invalid [C, manual] }
    if not Bringup then raise EM68kBusError.Create(Logical, IsWrite);
    Exit(((LongWord(seg) shl 9) + offset) and $FFFFFF);
  end;
  { $4/$5 read only: a write is a bus error [S, manual table; OS
    VALID_ADDR refuses writes to mmureadonly segments] }
  if IsWrite and ((typ = 4) or (typ = 5)) then
    raise EM68kBusError.Create(Logical, IsWrite);
  base := LongWord(r.Sorg and $FFF) shl 9;
  case typ of
    8, 9: Result := IO_SPACE_BASE + ((base + offset) and IO_SPACE_MASK);
    $F: Result := (SPECIAL_SPACE_BASE + base + offset) and $FFFFFF;
  else
    Result := (base + offset) and PHYS_MEM_MASK;
  end;
end;

function TLisaMMU.ReadReg(Addr: LongWord): Word;
var seg: Integer;
begin
  seg := (Addr shr 17) and $7F;
  if (Addr and 8) <> 0 then Result := Regs[Context and 3, seg].Sorg
  else Result := Regs[Context and 3, seg].Slim and $0FFF;
end;

procedure TLisaMMU.WriteReg(Addr: LongWord; Value: Word);
var seg: Integer;
begin
  seg := (Addr shr 17) and $7F;
  if (Addr and 8) <> 0 then Regs[Context and 3, seg].Sorg := Value
  else Regs[Context and 3, seg].Slim := Value and $0FFF;
end;

procedure TLisaMMU.SyncState(S: TStateIO);
begin
  S.Section('mmu');
  S.Block(Regs, SizeOf(Regs));
  S.Bool(Setup); S.I(Context); S.Bool(Bringup);
end;

end.
