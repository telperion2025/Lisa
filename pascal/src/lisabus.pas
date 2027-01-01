{ lisabus.pas - the Lisa's physical bus as the CPU sees it.

  Port of the memory path in lisa_emu/core/cpu.py (_read, _write,
  _lisa_ctrl) and lisa_emu/machine.py (ROM loading and the ROM overlay at 0).
  Each access is translated once at its start address and then reaches,
  in order:
    1. the MMU control ports $FCE008-$FCE012 (any access triggers them);
    2. in setup mode, the SORG/SLIM register window (offset $8000/$8008
       within a 128 KB segment);
    3. I/O space $FC0000-$FDFFFF (VIAs and placeholders, lisaio.pas); the
       three expansion slots, $FC0000-$FCBFFF, hold the cards lisarun
       puts there (lisaio.pas TParallelCard); an empty slot is, with the
       full I/O model, a bus error, as on the hardware, where no
       card answers [C: the boot ROM's RDSLOTS (RM248.S) finds an empty
       slot by its bus error; Office System 1.0 probes slot 1 the same way];
       with --no-fdc it reads 0 as in the Python reference;
    4. the unpopulated RAM sockets from RamBytes to 2 MB: reads all ones,
       writes lost (lets ROM H size memory itself);
    5. the ROM at $FE0000-$FFFFFF (16 KB, mirrored; writes ignored);
    6. [TBD] the boot-ROM overlay at physical 0: reads return ROM bytes
       until the byte has been written;
    7. RAM.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit lisabus;

{$mode objfpc}{$H+}{$R-}{$Q-}{$inline on}

interface

uses savestate, SysUtils, Classes, m68k, lisammu, lisaio, floppyctl;

const
  { The 68000's 24-bit address space, and where the boot ROM starts in it. }
  PHYS_SIZE = $1000000;
  ROM_BASE = $FE0000;

type
  TLisaBus = class(TM68kBus)
  private
    procedure SetRamBytes(Value: LongWord);
    function GetRamBytes: LongWord;
  public
    Mem: array of Byte;          { 16 MB, indexed by physical address }
    { The bus owns the MMU and the I/O devices. }
    Mmu: TLisaMMU;
    IO: TLisaIO;
    RamLo, RamHi: LongWord;   { the RAM fitted: physical RamLo .. RamHi - 1 }
    Rom: array of Byte;          { boot ROM image, also the overlay at 0 }
    { One flag per overlay byte: written since power-on, so RAM shows. }
    OverlayDirty: array of Boolean;
    { --watch: report writes to logical addresses WatchLo..WatchHi }
    WatchLo, WatchHi: LongWord;
    WatchCpu: TM68000;
    { --rom-trace: called for each data read answered by the boot ROM or
      the serial-number space, with the logical address (machine.pas). }
    RomRead: procedure(Addr: LongWord; N: Integer; Value: LongWord) of object;
    { --rom-trace: supervisor data accesses to logical $000-$7FF. }
    LowAccess: procedure(Addr: LongWord; N: Integer; IsWrite: Boolean) of object;
    { --version-read: what code outside the boot ROM reads at $FE3FFC
      (-1: the ROM's own word); VersionCpu tells who is reading. }
    VersionOverride: LongInt;
    VersionCpu: TM68000;
    { --reloc-check (step 596): each time the OS moves a segment that was
      in use to another place in RAM (a new origin for a segment whose
      limit and type keep it valid), the pages it maps are compared at the
      old and the new origin at the moment of the change: the OS copies the
      segment first, so they must be the same. Counts, and the first few
      that differ, for lisarun to report. }
    RelocCheck: Boolean;
    Relocations, RelocMismatches, RelocBytes: QWord;
    RelocLog: array of string;
    RelocKnown: array[0..$FFF] of Boolean;   { origins some segment used before }
    RelocSwaps: QWord;
    RelocSlim: array[0..3, 0..127] of Word;  { SLIM when the SORG was last set }
    RelocMapChecks, RelocBeyond, RelocOverlaps, RelocEmpty: QWord;
    RelocSeen: TStringList;
    { The two checks of --reloc-check: one at each new origin, one of a
      context's whole map. }
    procedure CheckRelocation(Addr: LongWord; NewSorg: Word);
    procedure CheckMaps(Ctx: Integer);
    constructor Create(ARamBytes: LongWord);
    { Frees the MMU and the devices. }
    destructor Destroy; override;
    { How much RAM is fitted: 512K, 1M, 1.5M or 2M. }
    property RamBytes: LongWord read GetRamBytes write SetRamBytes;
    { Installs a ROM image, with its mirrors and the overlay at 0. }
    procedure LoadRom(const Image: array of Byte);
    procedure SyncState(S: TStateIO);
    { The general access routines; N is 1, 2 or 4 bytes. All the overridden
      methods below come down to these two. }
    function ReadN(Addr: LongWord; N: Integer; Sup: Boolean; Fetch: Boolean): LongWord;
    procedure WriteN(Addr: LongWord; N: Integer; Value: LongWord; Sup: Boolean);
    { Hook writes: translate, then store to RAM directly (no I/O, ROM or
      hole checks), marking overlay bytes written, as the Python hooks do. }
    procedure PokeLogical(Addr: LongWord; Value: Byte; Sup: Boolean);
    function Read8(Addr: LongWord; Sup: Boolean): Byte; override;
    function Read16(Addr: LongWord; Sup: Boolean): Word; override;
    function Read32(Addr: LongWord; Sup: Boolean): LongWord; override;
    function Fetch16(Addr: LongWord; Sup: Boolean): Word; override;
    procedure Write8(Addr: LongWord; Value: Byte; Sup: Boolean); override;
    procedure Write16(Addr: LongWord; Value: Word; Sup: Boolean); override;
    procedure Write32(Addr: LongWord; Value: LongWord; Sup: Boolean); override;
  private
    { The MMU control ports and mapping registers. True if the access was one
      of them (V is then what a read gives). }
    function Ctrl(Phys: LongWord; IsWrite: Boolean; Value: LongWord; out V: LongWord): Boolean;
  end;

implementation

constructor TLisaBus.Create(ARamBytes: LongWord);
begin
  inherited Create;
  SetLength(Mem, PHYS_SIZE);
  SetRamBytes(ARamBytes);
  VersionOverride := -1;
  Mmu := TLisaMMU.Create;
  IO := TLisaIO.Create;
  { The video and memory error circuits look at RAM directly. }
  IO.VideoMem := @Mem[0];
end;

{ The first 512K of memory boards answers at $80000, not 0; only 2 MB
  fills the space from 0 [S: LisaTest 1.0's memory test takes a 1 MB Lisa's
  boards to be at $80000 and $100000 and fails with RAM anywhere else; boot
  ROMs C and H size such a machine as $80000 up and start every system on
  it]. }
procedure TLisaBus.SetRamBytes(Value: LongWord);
begin
  if Value < $200000 then RamLo := $80000 else RamLo := 0;
  RamHi := RamLo + Value;
end;

function TLisaBus.GetRamBytes: LongWord;
begin
  Result := RamHi - RamLo;
end;

destructor TLisaBus.Destroy;
begin
  Mmu.Free;
  IO.Free;
  inherited Destroy;
end;

procedure TLisaBus.LoadRom(const Image: array of Byte);
var off: LongWord;
begin
  { Keep the image, mark no overlay byte as written, then copy the ROM all
    through $FE0000-$FFFFFF (it is mirrored every 16 KB). }
  SetLength(Rom, Length(Image));
  Move(Image[0], Rom[0], Length(Image));
  SetLength(OverlayDirty, Length(Image));
  FillChar(OverlayDirty[0], Length(Image), 0);
  off := ROM_BASE;
  while off + LongWord(Length(Image)) <= PHYS_SIZE do
  begin
    Move(Image[0], Mem[off], Length(Image));
    off := off + LongWord(Length(Image));
  end;
  Move(Image[0], Mem[0], Length(Image));   { seed RAM under the overlay }
end;

function TLisaBus.Ctrl(Phys: LongWord; IsWrite: Boolean; Value: LongWord; out V: LongWord): Boolean;
var off: LongWord;
begin
  V := 0;
  Result := True;
  { The address alone matters: a read or a write of these ports flips the
    latch. }
  case Phys of
    { Setup mode on, and off again: the map takes effect at the latter, so
      that is when a new one is checked. }
    $FCE010: Mmu.Setup := True;
    $FCE012:
      begin
        Mmu.Setup := False;
        if RelocCheck and (Mmu.Context <> 0) then CheckMaps(Mmu.Context);
      end;
    { SEG1 is bit 0 of the context number, SEG2 bit 1. }
    $FCE008: Mmu.Context := Mmu.Context and not 1;
    $FCE00A: Mmu.Context := Mmu.Context or 1;
    $FCE00C: Mmu.Context := Mmu.Context and not 2;
    $FCE00E: Mmu.Context := Mmu.Context or 2;
  else
    { In setup mode, offset $8000 of a segment is its SLIM register and $8008
      its SORG. }
    if Mmu.Setup then
    begin
      off := Phys and $1FFFF;
      if (off = $8000) or (off = $8008) then
      begin
        if IsWrite then
        begin
          if RelocCheck then CheckRelocation(Phys, Word(Value));
          Mmu.WriteReg(Phys, Word(Value));
        end
        else V := Mmu.ReadReg(Phys);
        Exit;
      end;
    end;
    Result := False;
  end;
end;

{ The floppy controller's RAM and the expansion cards are 8-bit devices
  on the low (odd) byte lane, D0-D7. A word access at an even address
  moves its low byte to or from the odd address after it; the even byte
  is the device's even address, which those devices do not answer (the
  floppy RAM reads 0 there, a card $FF) [C, hardware manual: the shared
  RAM and the slots' ID ROMs are at odd addresses. Xenix's boot loader
  writes go and command bytes with one long write to $FCC000 and reads
  the clamped byte with a word read of $FCC040; its kernel reads each
  slot's card id with a word read of slot base + 2]. }
function ByteLane(IO: TLisaIO; Phys: LongWord): Boolean; inline;
begin
  Result := not Odd(Phys) and (((Phys >= FDC_BASE) and (Phys <= FDC_LAST)) or
    (IO.CardAt(Phys) <> nil));
end;

{ A word read of the I/O space, put together from its two byte lanes if the
  device needs that. -1 means that nothing models the address. }
function IoReadWord(IO: TLisaIO; Phys: LongWord): Integer;
var hi, lo: Integer;
begin
  if not ByteLane(IO, Phys) then Exit(IO.Read(Phys));
  hi := IO.Read(Phys);
  lo := IO.Read(Phys + 1);
  if (hi < 0) or (lo < 0) then Exit(-1);
  Result := ((hi and $FF) shl 8) or (lo and $FF);
end;

{ The same for a word write; False if nothing takes it. }
function IoWriteWord(IO: TLisaIO; Phys, Value: LongWord): Boolean;
begin
  if not ByteLane(IO, Phys) then Exit(IO.Write(Phys, Value));
  IO.Write(Phys, (Value shr 8) and $FF);
  Result := IO.Write(Phys + 1, Value and $FF);
end;

{ One read: tell the traces, translate, then try the possible answers in the
  order given at the top of the file. Fetch is True for instruction fetches,
  which never reach the I/O devices. }
function TLisaBus.ReadN(Addr: LongWord; N: Integer; Sup: Boolean; Fetch: Boolean): LongWord;
var phys, mask, v: LongWord; i: Integer; iov: Integer; dirty: Boolean;
begin
  if Assigned(LowAccess) and Sup and not Fetch and ((Addr and $FFFFFF) < $800) then
    LowAccess(Addr and $FFFFFF, N, False);
  { May raise a bus error, which goes straight on to the CPU. }
  phys := Mmu.Translate(Addr, False, Sup);
  { The bits a read of N bytes can return. }
  if N = 4 then mask := $FFFFFFFF else mask := (LongWord(1) shl (8 * N)) - 1;
  { $FC0000 and up: control ports, devices, then the ROM area. }
  if phys >= $FC0000 then
  begin
    if Ctrl(phys, False, 0, v) then Exit(v and mask);
    { An empty expansion slot and the like. }
    if IO.NoAnswer(phys) then raise EM68kBusError.Create(Addr, False);
    if not Fetch then
    begin
      { A long access is two word cycles on the 68000: both addresses are
        touched (the OS loader clears and re-enables the vertical retrace
        interrupt with one long write to $FCE018). Kept to the full I/O
        model; the Python reference makes one access. }
      if (N = 4) and IO.FdcEnabled then
      begin
        iov := IoReadWord(IO, phys);
        if iov >= 0 then
        begin
          v := LongWord(iov) and $FFFF;
          iov := IoReadWord(IO, phys + 2);
          if iov >= 0 then Exit((v shl 16) or (LongWord(iov) and $FFFF));
        end;
      end;
      if N = 2 then iov := IoReadWord(IO, phys) else iov := IO.Read(phys);
      { --rom-trace: reads of a slot card's window (its ID ROM, its VIAs) }
      if Assigned(RomRead) and (iov >= 0) and (phys < $FCC000) then
        RomRead(Addr, N, LongWord(iov) and mask);
      { A device answered; otherwise fall through to memory. }
      if iov >= 0 then Exit(LongWord(iov) and mask);
    end;
  end
  { The mapping registers are also reached below $FC0000: in setup mode the
    MMU passes their addresses through untranslated. }
  else if Mmu.Setup and (((phys and $1FFFF) = $8000) or ((phys and $1FFFF) = $8008)) then
  begin
    Ctrl(phys, False, 0, v);
    Exit(v and mask);
  end;
  { Empty RAM sockets read as all ones. }
  if ((phys >= RamHi) or (phys < RamLo)) and (phys < $200000) then Exit(mask);
  { Serial number bits at $FE8000-$FEBFFF of the special space (lisaio). }
  if IO.FdcEnabled and not Fetch and ((phys and $FFC000) = $FE8000) then
  begin
    v := IO.SerialWord;
    if N = 4 then v := (v shl 16) or IO.SerialWord;
    if Assigned(RomRead) then RomRead(Addr, N, v and mask);
    Exit(v and mask);
  end;
  { The overlay at 0: the ROM's bytes, as long as none of those asked for has
    been written. }
  if (phys + LongWord(N) - 1 < LongWord(Length(Rom))) then
  begin
    dirty := False;
    for i := 0 to N - 1 do
      if OverlayDirty[phys + LongWord(i)] then dirty := True;
    if not dirty then
    begin
      v := 0;
      for i := 0 to N - 1 do v := (v shl 8) or Rom[phys + LongWord(i)];
      if Assigned(RomRead) and not Fetch then RomRead(Addr, N, v);
      Exit(v);
    end;
  end;
  { With parity checking on, reading a word that was written with bad parity
    raises a memory error. }
  if IO.ParityOn and (Length(IO.BadParity) > 0) and (phys < RamHi) then
    for i := 0 to (N - 1) div 2 do IO.RamRead(phys + LongWord(2 * i));
  { The plain case, RAM or ROM: big-endian bytes from Mem. }
  v := 0;
  for i := 0 to N - 1 do v := (v shl 8) or Mem[(phys + LongWord(i)) and $FFFFFF];
  { --version-read: replace the ROM's version word at $FE3FFC, for readers
    outside the ROM only, whichever part of it the read covers. }
  if (VersionOverride >= 0) and (phys >= $FE0000) and ((phys and $3FFE) = $3FFC) and
     (VersionCpu <> nil) and ((VersionCpu.OpPC and $FFFFFF) < $FE0000) then
  begin
    if N = 2 then v := LongWord(VersionOverride) and $FFFF
    else if N = 1 then
    begin
      if (phys and 1) = 0 then v := (LongWord(VersionOverride) shr 8) and $FF
      else v := LongWord(VersionOverride) and $FF;
    end
    else if N = 4 then v := ((LongWord(VersionOverride) and $FFFF) shl 16) or (v and $FFFF);
  end;
  if Assigned(RomRead) and not Fetch and (phys >= $FE0000) then RomRead(Addr, N, v);
  Result := v;
end;

{ One write, in the same order as ReadN. }
procedure TLisaBus.WriteN(Addr: LongWord; N: Integer; Value: LongWord; Sup: Boolean);
var phys, v: LongWord; i: Integer;
begin
  { Report a write that touches the watched range. }
  if (WatchCpu <> nil) and ((Addr and $FFFFFF) <= WatchHi) and
     ((Addr and $FFFFFF) + LongWord(N) - 1 >= WatchLo) then
    WriteLn(StdErr, Format('watch: step %d pc %.6x write.%d %.6x := %x',
      [WatchCpu.Steps, WatchCpu.OpPC and $FFFFFF, N, Addr and $FFFFFF, Value]));
  if Assigned(LowAccess) and Sup and ((Addr and $FFFFFF) < $800) then
    LowAccess(Addr and $FFFFFF, N, True);
  phys := Mmu.Translate(Addr, True, Sup);
  { Drop bits above the operand's size. }
  if N < 4 then Value := Value and ((LongWord(1) shl (8 * N)) - 1);
  if Ctrl(phys, True, Value, v) then Exit;
  if (phys >= $FC0000) and IO.NoAnswer(phys) then raise EM68kBusError.Create(Addr, True);
  { A long write is two word cycles; the first one tells whether a device is
    there at all. }
  if (N = 4) and IO.FdcEnabled and (phys >= $FC0000) then
  begin
    if IoWriteWord(IO, phys, Value shr 16) then
    begin
      IoWriteWord(IO, phys + 2, Value and $FFFF);
      Exit;
    end;
  end
  else if (N = 2) and IoWriteWord(IO, phys, Value) then Exit
  else if (N <> 2) and IO.Write(phys, Value) then Exit;
  { Writes to empty RAM sockets are lost. With the relocation check on, count
    them if a process (not the OS) made them. }
  if ((phys >= RamHi) or (phys < RamLo)) and (phys < $200000) then
  begin
    if RelocCheck and (Mmu.Context <> 0) then Inc(RelocEmpty);
    Exit;
  end;
  { ROM: each 16 KB mirror from $FE0000 is write-protected as a whole. }
  if (phys >= ROM_BASE) and ((phys and $3FFF) + LongWord(N) - 1 <= $3FFF) then Exit;
  { Writing uncovers the RAM under the ROM overlay. }
  if phys + LongWord(N) - 1 < LongWord(Length(Rom)) then
    for i := 0 to N - 1 do OverlayDirty[phys + LongWord(i)] := True;
  { The parity bookkeeping: note words written while bad parity is forced, and
    clear those written properly. }
  if (IO.WwpOn or (Length(IO.BadParity) > 0)) and (phys < RamHi) then
    for i := 0 to (N - 1) div 2 do IO.RamWritten(phys + LongWord(2 * i));
  if IO.WwpOn or IO.Diag1On then IO.WriteCycle(phys);
  { Store big-endian: the last byte first, shifting the value down. }
  for i := N - 1 downto 0 do
  begin
    Mem[(phys + LongWord(i)) and $FFFFFF] := Byte(Value);
    Value := Value shr 8;
  end;
end;

procedure TLisaBus.PokeLogical(Addr: LongWord; Value: Byte; Sup: Boolean);
var phys: LongWord;
begin
  { a host poke, not a CPU write: translated as a read so it may patch a
    read-only (code) segment }
  phys := Mmu.Translate(Addr and $FFFFFF, False, Sup) and $FFFFFF;
  Mem[phys] := Value;
  if phys < LongWord(Length(Rom)) then OverlayDirty[phys] := True;
end;

{ The TM68kBus interface, each in terms of ReadN and WriteN. }
function TLisaBus.Read8(Addr: LongWord; Sup: Boolean): Byte;
begin Result := Byte(ReadN(Addr, 1, Sup, False)); end;

function TLisaBus.Read16(Addr: LongWord; Sup: Boolean): Word;
begin Result := Word(ReadN(Addr, 2, Sup, False)); end;

function TLisaBus.Read32(Addr: LongWord; Sup: Boolean): LongWord;
begin Result := ReadN(Addr, 4, Sup, False); end;

function TLisaBus.Fetch16(Addr: LongWord; Sup: Boolean): Word;
begin Result := Word(ReadN(Addr, 2, Sup, True)); end;

procedure TLisaBus.Write8(Addr: LongWord; Value: Byte; Sup: Boolean);
begin WriteN(Addr, 1, Value, Sup); end;

procedure TLisaBus.Write16(Addr: LongWord; Value: Word; Sup: Boolean);
begin WriteN(Addr, 2, Value, Sup); end;

procedure TLisaBus.Write32(Addr: LongWord; Value: LongWord; Sup: Boolean);
begin WriteN(Addr, 4, Value, Sup); end;

procedure TLisaBus.SyncState(S: TStateIO);
var n: Integer; size: LongWord;
begin
  S.Section('bus');
  { The size, plus 1 when the RAM starts at $80000. A state from before it
    did has bit 0 clear, and keeps its RAM at 0. }
  size := RamHi - RamLo;
  { The size is a multiple of 512K, so bit 0 is free to say this. }
  if RamLo <> 0 then size := size or 1;
  S.L(size);
  if not S.Saving then
  begin
    if (size and 1) <> 0 then RamLo := $80000 else RamLo := 0;
    RamHi := RamLo + (size and not LongWord(1));
  end;
  { All 16 MB go into the file; compression makes the empty part cheap. }
  n := S.Len(Length(Mem));
  if n <> Length(Mem) then raise EStateError.Create('bus: memory size differs');
  S.Block(Mem[0], n);
  n := S.Len(Length(Rom));
  if not S.Saving then SetLength(Rom, n);
  S.Block(Rom[0], n);
  n := S.Len(Length(OverlayDirty));
  if not S.Saving then SetLength(OverlayDirty, n);
  S.Block(OverlayDirty[0], n);
  Mmu.SyncState(S);
  IO.SyncState(S);
end;

{ The bytes a segment maps, from its SLIM: Start and Count in bytes from
  the origin, or False for a segment that maps no RAM (invalid, I/O or
  special space). }
{ Used by the relocation checks only. }
function SegmentSpan(Slim: Word; out Start, Count: LongWord): Boolean;
var limit, typ, pages: Integer;
begin
  limit := Slim and $FF;
  typ := (Slim shr 8) and $F;
  Result := typ in [4..7];
  if not Result then Exit;
  if (typ = 4) or (typ = 6) then
  begin
    { stack: the top limit+1 pages }
    Start := LongWord($FF - limit) * 512;
    Count := LongWord(limit + 1) * 512;
  end
  else
  begin
    { SLIM holds minus the number of pages, with 0 meaning all 256. }
    pages := (-limit) and $FF;
    if pages = 0 then pages := 256;
    Start := 0;
    Count := LongWord(pages) * 512;
  end;
end;

{ Called at each write of a SORG register, before it takes effect. ctx and seg
  name the register, r is its content, st and n are the span the old and the
  new SLIM map. }
procedure TLisaBus.CheckRelocation(Addr: LongWord; NewSorg: Word);
var ctx, seg: Integer; r: TSegReg; st0, n0, st1, n1, n, oldBase, newBase, i, bad: LongWord;
  oldOrg, newOrg, oldSlim: Word; wasKnown: Boolean;
begin
  if (Addr and 8) = 0 then Exit;            { a SLIM write }
  ctx := Mmu.Context and 3;
  seg := (Addr shr 17) and $7F;
  r := Mmu.Regs[ctx, seg];
  oldOrg := r.Sorg and $FFF;
  newOrg := NewSorg and $FFF;
  { The SLIM that went with the old origin, remembered from last time. }
  oldSlim := RelocSlim[ctx, seg];
  RelocSlim[ctx, seg] := r.Slim;
  wasKnown := RelocKnown[newOrg];
  RelocKnown[newOrg] := True;
  if oldOrg = newOrg then Exit;
  { The SLIM may have been rewritten (a segment that grows or shrinks as
    it moves): the old place holds the old size, and only the bytes both
    sizes cover must match, counted from the bottom of a data segment and
    from the top of a stack. }
  if not SegmentSpan(oldSlim, st0, n0) then Exit;
  if not SegmentSpan(r.Slim, st1, n1) then Exit;
  { An origin that some segment had before is another process's segment
    mapped back in (a domain switch), not a move; a register that held no
    known segment is being set up.  Only a known segment going to a new
    place is a move, and then its bytes must have gone with it. }
  if wasKnown then
  begin
    Inc(RelocSwaps);
    Exit;
  end;
  { origin 0 is what the boot code leaves in registers it has not yet
    given a segment }
  if (oldOrg = 0) or not RelocKnown[oldOrg] then Exit;
  { Compare the smaller of the two sizes. }
  n := n0;
  if n1 < n then n := n1;
  { A data segment: compare from its bottom. A stack: from its top. }
  if st0 = 0 then
  begin
    oldBase := LongWord(oldOrg) shl 9;
    newBase := LongWord(newOrg) shl 9;
  end
  else
  begin
    oldBase := ((LongWord(oldOrg) shl 9) + st0 + n0 - n) and $1FFFFF;
    newBase := ((LongWord(newOrg) shl 9) + st1 + n1 - n) and $1FFFFF;
  end;
  { Leave out what is not in RAM. }
  if (oldBase < RamLo) or (newBase < RamLo) or (oldBase + n > RamHi) or (newBase + n > RamHi) then Exit;
  Inc(Relocations);
  Inc(RelocBytes, n);
  { Count the bytes that differ; the event counts as one mismatch. }
  bad := 0;
  for i := 0 to n - 1 do
    if Mem[oldBase + i] <> Mem[newBase + i] then Inc(bad);
  if bad > 0 then Inc(RelocMismatches);
end;

{ A process context's map must hold together when the OS sets it up to
  run (leaving setup mode with that context selected): each RAM segment
  inside the RAM fitted, and no two writable segments on the same bytes
  unless they are the same segment (one origin).  A context that is not
  selected may hold a finished process's stale map, so only the selected
  one is checked. }
procedure TLisaBus.CheckMaps(Ctx: Integer);
var a, b, typ: Integer; sa, na, sb, nb, lo1, hi1, lo2, hi2: LongWord;
  oa, ob: Word;

  { True the first time a key is seen, so that a problem that lasts is counted
    once and not at every process switch. }
  function Fresh(const Key: string): Boolean;
  begin
    if RelocSeen = nil then
    begin
      RelocSeen := TStringList.Create;
      RelocSeen.Sorted := True;
    end;
    Result := RelocSeen.IndexOf(Key) < 0;
    if Result then RelocSeen.Add(Key);
  end;

  { Keep a message for the report, at most 40 different ones. }
  procedure Note(const Msg: string);
  begin
    if not Fresh(Msg) then Exit;
    if Length(RelocLog) < 40 then
    begin
      SetLength(RelocLog, Length(RelocLog) + 1);
      RelocLog[High(RelocLog)] := Msg;
    end;
  end;

begin
  Inc(RelocMapChecks);
    for a := 0 to 127 do
    begin
      { Take each RAM segment, and work out the physical bytes it maps. }
      if not SegmentSpan(Mmu.Regs[ctx, a].Slim, sa, na) then Continue;
      oa := Mmu.Regs[ctx, a].Sorg and $FFF;
      lo1 := ((LongWord(oa) shl 9) + sa) and $1FFFFF;   { the MMU adds modulo 2 MB }
      hi1 := lo1 + na;
      { It must lie inside the fitted RAM. }
      if (lo1 < RamLo) or (hi1 > RamHi) then
      begin
        if Fresh(Format('b%d.%d.%x.%x', [ctx, a, oa, Mmu.Regs[ctx, a].Slim])) then Inc(RelocBeyond);
        Note(Format('context %d segment %d: origin $%.3x maps to $%.6x, outside RAM',
          [ctx, a, oa, hi1]));
        Continue;
      end;
      { Only writable segments ($6 stack, $7 data) can harm each other. }
      typ := (Mmu.Regs[ctx, a].Slim shr 8) and $F;
      if not (typ in [6, 7]) then Continue;
      { Compare it with every later segment of the same map. }
      for b := a + 1 to 127 do
      begin
        if not SegmentSpan(Mmu.Regs[ctx, b].Slim, sb, nb) then Continue;
        typ := (Mmu.Regs[ctx, b].Slim shr 8) and $F;
        if not (typ in [6, 7]) then Continue;
        ob := Mmu.Regs[ctx, b].Sorg and $FFF;
        { The same origin means one segment mapped twice, which is allowed. }
        if ob = oa then Continue;
        lo2 := ((LongWord(ob) shl 9) + sb) and $1FFFFF;
        hi2 := lo2 + nb;
        { Two ranges overlap if each starts before the other ends. }
        if (lo1 < hi2) and (lo2 < hi1) then
        begin
          if Fresh(Format('o%d.%d.%d.%x.%x', [ctx, a, b, oa, ob])) then Inc(RelocOverlaps);
          Note(Format('context %d: writable segments %d ($%.6x-$%.6x, SORG %.3x SLIM %.3x) and %d ($%.6x-$%.6x, SORG %.3x SLIM %.3x) overlap',
            [ctx, a, lo1, hi1 - 1, oa, Mmu.Regs[ctx, a].Slim, b, lo2, hi2 - 1, ob, Mmu.Regs[ctx, b].Slim]));
        end;
      end;
    end;
end;

end.
