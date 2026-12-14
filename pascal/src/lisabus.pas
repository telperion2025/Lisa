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

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit lisabus;

{$mode objfpc}{$H+}{$R-}{$Q-}{$inline on}

interface

uses savestate, SysUtils, m68k, lisammu, lisaio, floppyctl;

const
  PHYS_SIZE = $1000000;
  ROM_BASE = $FE0000;

type
  TLisaBus = class(TM68kBus)
  public
    Mem: array of Byte;          { 16 MB, indexed by physical address }
    Mmu: TLisaMMU;
    IO: TLisaIO;
    RamBytes: LongWord;
    Rom: array of Byte;          { boot ROM image, also the overlay at 0 }
    OverlayDirty: array of Boolean;
    { --watch: report writes to logical addresses WatchLo..WatchHi }
    WatchLo, WatchHi: LongWord;
    WatchCpu: TM68000;
    constructor Create(ARamBytes: LongWord);
    destructor Destroy; override;
    procedure LoadRom(const Image: array of Byte);
    procedure SyncState(S: TStateIO);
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
    function Ctrl(Phys: LongWord; IsWrite: Boolean; Value: LongWord; out V: LongWord): Boolean;
  end;

implementation

constructor TLisaBus.Create(ARamBytes: LongWord);
begin
  inherited Create;
  SetLength(Mem, PHYS_SIZE);
  RamBytes := ARamBytes;
  Mmu := TLisaMMU.Create;
  IO := TLisaIO.Create;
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
  case Phys of
    $FCE010: Mmu.Setup := True;
    $FCE012: Mmu.Setup := False;
    $FCE008: Mmu.Context := Mmu.Context and not 1;
    $FCE00A: Mmu.Context := Mmu.Context or 1;
    $FCE00C: Mmu.Context := Mmu.Context and not 2;
    $FCE00E: Mmu.Context := Mmu.Context or 2;
  else
    if Mmu.Setup then
    begin
      off := Phys and $1FFFF;
      if (off = $8000) or (off = $8008) then
      begin
        if IsWrite then Mmu.WriteReg(Phys, Word(Value))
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

function IoReadWord(IO: TLisaIO; Phys: LongWord): Integer;
var hi, lo: Integer;
begin
  if not ByteLane(IO, Phys) then Exit(IO.Read(Phys));
  hi := IO.Read(Phys);
  lo := IO.Read(Phys + 1);
  if (hi < 0) or (lo < 0) then Exit(-1);
  Result := ((hi and $FF) shl 8) or (lo and $FF);
end;

function IoWriteWord(IO: TLisaIO; Phys, Value: LongWord): Boolean;
begin
  if not ByteLane(IO, Phys) then Exit(IO.Write(Phys, Value));
  IO.Write(Phys, (Value shr 8) and $FF);
  Result := IO.Write(Phys + 1, Value and $FF);
end;

function TLisaBus.ReadN(Addr: LongWord; N: Integer; Sup: Boolean; Fetch: Boolean): LongWord;
var phys, mask, v: LongWord; i: Integer; iov: Integer; dirty: Boolean;
begin
  phys := Mmu.Translate(Addr, False, Sup);
  if N = 4 then mask := $FFFFFFFF else mask := (LongWord(1) shl (8 * N)) - 1;
  if phys >= $FC0000 then
  begin
    if Ctrl(phys, False, 0, v) then Exit(v and mask);
    if IO.FdcEnabled and (phys < $FCC000) and (IO.CardAt(phys) = nil) then
      raise EM68kBusError.Create(Addr, False);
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
      if iov >= 0 then Exit(LongWord(iov) and mask);
    end;
  end
  else if Mmu.Setup and (((phys and $1FFFF) = $8000) or ((phys and $1FFFF) = $8008)) then
  begin
    Ctrl(phys, False, 0, v);
    Exit(v and mask);
  end;
  if (phys >= RamBytes) and (phys < $200000) then Exit(mask);
  { Serial number bits at $FE8000-$FEBFFF of the special space (lisaio). }
  if IO.FdcEnabled and not Fetch and ((phys and $FFC000) = $FE8000) then
  begin
    v := IO.SerialWord;
    if N = 4 then v := (v shl 16) or IO.SerialWord;
    Exit(v and mask);
  end;
  if (phys + LongWord(N) - 1 < LongWord(Length(Rom))) then
  begin
    dirty := False;
    for i := 0 to N - 1 do
      if OverlayDirty[phys + LongWord(i)] then dirty := True;
    if not dirty then
    begin
      v := 0;
      for i := 0 to N - 1 do v := (v shl 8) or Rom[phys + LongWord(i)];
      Exit(v);
    end;
  end;
  if IO.ParityOn and (Length(IO.BadParity) > 0) and (phys < RamBytes) then
    for i := 0 to (N - 1) div 2 do IO.RamRead(phys + LongWord(2 * i));
  v := 0;
  for i := 0 to N - 1 do v := (v shl 8) or Mem[(phys + LongWord(i)) and $FFFFFF];
  Result := v;
end;

procedure TLisaBus.WriteN(Addr: LongWord; N: Integer; Value: LongWord; Sup: Boolean);
var phys, v: LongWord; i: Integer;
begin
  if (WatchCpu <> nil) and ((Addr and $FFFFFF) <= WatchHi) and
     ((Addr and $FFFFFF) + LongWord(N) - 1 >= WatchLo) then
    WriteLn(StdErr, Format('watch: step %d pc %.6x write.%d %.6x := %x',
      [WatchCpu.Steps, WatchCpu.OpPC and $FFFFFF, N, Addr and $FFFFFF, Value]));
  phys := Mmu.Translate(Addr, True, Sup);
  if N < 4 then Value := Value and ((LongWord(1) shl (8 * N)) - 1);
  if Ctrl(phys, True, Value, v) then Exit;
  if IO.FdcEnabled and (phys >= $FC0000) and (phys < $FCC000) and (IO.CardAt(phys) = nil) then
    raise EM68kBusError.Create(Addr, True);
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
  if (phys >= RamBytes) and (phys < $200000) then Exit;
  { ROM: each 16 KB mirror from $FE0000 is write-protected as a whole. }
  if (phys >= ROM_BASE) and ((phys and $3FFF) + LongWord(N) - 1 <= $3FFF) then Exit;
  if phys + LongWord(N) - 1 < LongWord(Length(Rom)) then
    for i := 0 to N - 1 do OverlayDirty[phys + LongWord(i)] := True;
  if (IO.WwpOn or (Length(IO.BadParity) > 0)) and (phys < RamBytes) then
    for i := 0 to (N - 1) div 2 do IO.RamWritten(phys + LongWord(2 * i));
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
var n: Integer;
begin
  S.Section('bus');
  S.L(RamBytes);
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

end.
