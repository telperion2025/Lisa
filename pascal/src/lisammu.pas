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

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit lisammu;

{$mode objfpc}{$H+}{$R-}{$Q-}{$inline on}

interface

uses savestate, m68k;

const
  { Main memory is on a 21-bit (2 MB) physical bus: addresses wrap at this
    mask. }
  PHYS_MEM_MASK = $1FFFFF;
  { Segments of type $8/$9 land in the 256 KB I/O space, which the bus decodes
    from this base; the mask keeps an offset inside it. }
  IO_SPACE_BASE = $FC0000;
  IO_SPACE_MASK = $03FFFF;
  { Segments of type $F land in special I/O space, where the boot ROM (16 KB,
    so the $3FFF mask) is found. }
  SPECIAL_SPACE_BASE = $FE0000;
  BOOT_ROM_MASK = $3FFF;

type
  { One segment's pair of mapping registers, as the MMU RAM holds them: Sorg
    is where the segment starts (in 512-byte pages) and Slim its length and
    its access type. }
  TSegReg = record
    Sorg, Slim: Word;
  end;

  TLisaMMU = class
  public
    { The whole MMU RAM: four contexts, each mapping 128 segments of 128 KB. }
    Regs: array[0..3, 0..127] of TSegReg;
    { The setup latch: while set, addresses with A14 clear bypass the map,
      which is how the ROM runs before any mapping register is valid. }
    Setup: Boolean;
    { The context (0 to 3) user-mode accesses use, as the bus's SEG1/SEG2
      latches select it. Supervisor accesses always use context 0. }
    Context: Integer;
    { [TBD] bring-up: invalid segments pass through instead of bus-erroring,
      as LisaMMU(bringup=True) does in Python. }
    Bringup: Boolean;
    constructor Create;
    { Save or load all of the MMU's state (savestate.pas). }
    procedure SyncState(S: TStateIO);
    { Turn a logical address into a physical one, raising EM68kBusError if the
      segment or its limit does not allow the access. }
    function Translate(Logical: LongWord; IsWrite, Sup: Boolean): LongWord;
    { The mapping registers as the CPU sees them in setup mode: the segment
      number is in A23-A17 of the address, and A3 picks SORG (1) or SLIM (0). }
    function ReadReg(Addr: LongWord): Word;
    procedure WriteReg(Addr: LongWord; Value: Word);
  end;

implementation

{ The mapping registers start as zeros (object fields are cleared), so no
  segment is valid until software sets it. }
constructor TLisaMMU.Create;
begin
  inherited Create;
  Setup := True;          { power-on: setup set (map disabled) }
end;

{ Translate one access. The steps follow the hardware: the setup-mode bypass
  first, then the context, the segment's limit, its type, and last the
  addition of the segment's origin. }
function TLisaMMU.Translate(Logical: LongWord; IsWrite, Sup: Boolean): LongWord;
var ctx, seg, page, limit, typ: Integer; offset, base: LongWord; r: TSegReg;
begin
  { The 68000 has only 24 address lines; the top byte is not seen by the MMU. }
  Logical := Logical and $FFFFFF;
  { Setup mode with A14 clear: the map is bypassed. }
  if Setup and ((Logical and $4000) = 0) then
  begin
    if (Logical and $8000) <> 0 then
      Exit(Logical);            { MMU registers: decoded by the bus }
    { A15 clear: the boot ROM, repeated every 16 KB. }
    Exit(SPECIAL_SPACE_BASE + (Logical and BOOT_ROM_MASK));
  end;
  { Pick the context, then split the address: seg is A23-A17, offset the 17
    bits inside the segment, page the 512-byte page of that offset. }
  if Sup then ctx := 0 else ctx := Context and 3;
  seg := (Logical shr 17) and $7F;
  offset := Logical and $1FFFF;
  page := (offset shr 9) and $FF;
  r := Regs[ctx, seg];
  { Unpack SLIM: the limit in the low byte, the access type in the next four
    bits. }
  limit := r.Slim and $FF;
  typ := (r.Slim shr 8) and $F;
  if (typ = 4) or (typ = 6) then
  begin
    { stack ($4 read only, $6 read/write): the top limit+1 pages are
      valid (OS LDASM) [C] }
    if page < $FF - limit then raise EM68kBusError.Create(Logical, IsWrite);
  end
  { An ordinary segment: SLIM holds minus the number of pages, so -limit is
    the first page past the end. A limit of 0 means all 256 pages (128 KB) are
    valid. }
  else if limit <> 0 then
  begin
    if page >= ((-limit) and $FF) then raise EM68kBusError.Create(Logical, IsWrite);
  end;
  if not (typ in [4..9, $F]) then
  begin
    { $C and every other unlisted code: page invalid [C, manual] }
    if not Bringup then raise EM68kBusError.Create(Logical, IsWrite);
    { Bring-up only: treat the segment as mapped straight through. }
    Exit(((LongWord(seg) shl 9) + offset) and $FFFFFF);
  end;
  { $4/$5 read only: a write is a bus error [S, manual table; OS
    VALID_ADDR refuses writes to mmureadonly segments] }
  if IsWrite and ((typ = 4) or (typ = 5)) then
    raise EM68kBusError.Create(Logical, IsWrite);
  { The segment's origin in bytes: 12 wired bits of 512-byte pages. }
  base := LongWord(r.Sorg and $FFF) shl 9;
  { The type picks the space the address goes to: I/O, special I/O or, for all
    the others, main memory. }
  case typ of
    8, 9: Result := IO_SPACE_BASE + ((base + offset) and IO_SPACE_MASK);
    $F: Result := (SPECIAL_SPACE_BASE + base + offset) and $FFFFFF;
  else
    Result := (base + offset) and PHYS_MEM_MASK;
  end;
end;

{ Read a mapping register. SLIM has only 12 bits wired, so the top four read
  as 0. The registers of the current context are addressed, not those of
  context 0, though the CPU is in supervisor mode. }
function TLisaMMU.ReadReg(Addr: LongWord): Word;
var seg: Integer;
begin
  seg := (Addr shr 17) and $7F;
  if (Addr and 8) <> 0 then Result := Regs[Context and 3, seg].Sorg
  else Result := Regs[Context and 3, seg].Slim and $0FFF;
end;

{ Write a mapping register, addressed as in ReadReg. }
procedure TLisaMMU.WriteReg(Addr: LongWord; Value: Word);
var seg: Integer;
begin
  seg := (Addr shr 17) and $7F;
  if (Addr and 8) <> 0 then Regs[Context and 3, seg].Sorg := Value
  else Regs[Context and 3, seg].Slim := Value and $0FFF;
end;

{ The registers go as one block; the order of the fields is the file format,
  so changing it breaks saved states. }
procedure TLisaMMU.SyncState(S: TStateIO);
begin
  S.Section('mmu');
  S.Block(Regs, SizeOf(Regs));
  S.Bool(Setup); S.I(Context); S.Bool(Bringup);
end;

end.
