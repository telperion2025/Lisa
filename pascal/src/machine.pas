{ machine.pas - a Lisa 2: CPU, bus, MMU, I/O, ROM, floppy image, PC hooks.

  Port of lisa_emu/machine.py (Machine) for the parts the boot uses.
  PC hooks run before the instruction at their address, after the trace line
  is written, as in the Python run loop. A hook returns True when it has set
  PC itself and the instruction must not run (it still counts as a step).

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit machine;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

uses savestate, SysUtils, Classes, Math, zstream, m68k, lisammu, lisaio, lisabus, sonydisk, speaker;

const
  DEFAULT_RAM = 1024 * 1024;     { Lisa 2 default [C] }
  RUN_CHUNK = 100000;            { steps between power-off checks }
  PACED_CHUNK = 5000;            { steps between waits in real time (~10 ms) }

type
  TLisaMachine = class;
  TPCHook = function(M: TLisaMachine): Boolean;

  THookEntry = record
    Addr: LongWord;
    Fn: TPCHook;
  end;

  TLisaMachine = class
  public
    RomChecksum: Word;
  private
    FHooks: array of THookEntry;
    FFilter: array[0..8191] of Byte;   { one bit per value of PC and $FFFF }
    FCycleAcc: Integer;                { CPU cycles not yet an E clock }
    FPaceStartMs: QWord;               { wall clock when pacing started }
    FPaceStartTicks: QWord;            { E clocks run by then }
    procedure Pace;
    procedure RebuildFilter;
    function CpuHook(C: TM68000): Boolean;
    procedure WriteTrace;
  public
    Bus: TLisaBus;
    Cpu: TM68000;
    Disk: TSonyImage;                  { the disk last inserted }
    { Every image inserted, kept with its in-memory writes so that a disk
      put back in the drive reads as the OS left it. }
    Disks: array of TSonyImage;
    DiskPaths: array of string;
    { Save a floppy image back to its file when it leaves the drive (the
      Lisa ejects it, or ForceEject) and at SaveDisks, if it was written.
      lisarun sets it for the window; scripted runs leave their images as
      they were (the writes stay in memory, as before). }
    SaveFloppies: Boolean;
    { The last error from saving a floppy image ('' if none), for the
      window to show. }
    DiskError: string;
    { Timing. Turbo (both False): devices get one E clock per instruction
      and the machine runs as fast as the host allows, which makes a Lisa
      many times faster than the real one. CycleTiming: devices follow the
      68000 cycle counts (5.09376 MHz CPU clock, E = CPU / 10), so the
      emulated time is the real Lisa's. RealTime (needs CycleTiming): the
      run is held back to the wall clock, at the speed of a real Lisa.
      PaceFactor (RealTime): how many times a real Lisa's speed the wall
      clock is held to (1, or 2 and 4 for the Mac app's Speed menu). }
    CycleTiming: Boolean;
    RealTime: Boolean;
    PaceFactor: Integer;
    Trace: Boolean;
    TraceFrom: QWord;                  { first step to trace }
    TraceLines: QWord;
    { --profile: steps per PC (24-bit) and exceptions taken per vector }
    Profile: Boolean;
    PCCount: array of LongWord;
    VecCount: array[0..255] of QWord;
    IrqCount: array[0..7] of QWord;    { interrupts taken per level }
    constructor Create(RamBytes: LongWord = DEFAULT_RAM);
    destructor Destroy; override;
    { Loads a boot ROM pair (two 8K chips, 341-0176 lo and 341-0175 hi,
      interleaved a byte each). Raises if a chip is missing or not 8K.
      RomChecksum is the ROM's own sum (RM248.K ROMTST: each word added
      and the sum rotated left one bit, then the last word added); 0 on
      a good ROM, RomChecksumOk. }
    procedure LoadRomPair(const LoPath, HiPath: string);
    function RomChecksumOk: Boolean;
    { Drive -1: the default drive (the Sony drive, or a Lisa 1's upper
      Twiggy drive); 0 the upper Twiggy drive, 1 the lower. }
    procedure InsertDisk(const Path: string; Drive: Integer = -1);
    { InsertDisk that reports a bad image in Error instead of raising. }
    function TryInsertDisk(const Path: string; Drive: Integer; out Error: string): Boolean;
    { Saves every inserted image that was written and can be (SaveFloppies,
      not write-protected). }
    procedure SaveDisks;
    { Saves one image if it was written; False with DiskError set if the
      save failed. }
    function SaveDisk(D: TSonyImage): Boolean;
    procedure DiskEjected(Drive: Integer; D: TSonyImage);
    procedure SetHook(Addr: LongWord; Fn: TPCHook);
    procedure RemoveHook(Addr: LongWord);
    { Reset: SSP and PC from the ROM at physical 0, SR $2700. }
    procedure PowerOn;
    function Run(N: QWord): QWord;
    { Starts holding the run to the wall clock afresh (after RealTime is
      turned on, or a pause). }
    procedure ResetPace;
    procedure SyncState(S: TStateIO);
    { The whole machine to a file (--save-state, the debugger's save), and
      back: a run continued from a loaded state goes exactly as the run
      that saved it would have gone. The ROMs, RAM, MMU, CPU, every device,
      the floppies inserted and the hard disks, blocks and all, are in it;
      what is plugged into the serial ports and the window are not. }
    procedure SaveStateFile(const Path: string);
    procedure LoadStateFile(const Path: string);
  end;

function ReadFileBytes(const Path: string): TBytes;

implementation

function ReadFileBytes(const Path: string): TBytes;
var f: TFileStream;
begin
  f := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Result, f.Size);
    if f.Size > 0 then f.ReadBuffer(Result[0], f.Size);
  finally
    f.Free;
  end;
end;

constructor TLisaMachine.Create(RamBytes: LongWord);
begin
  inherited Create;
  Bus := TLisaBus.Create(RamBytes);
  Bus.Mmu.Setup := True;
  Bus.Mmu.Bringup := True;      { [TBD] as Machine(use_mmu=True) in Python }
  Cpu := TM68000.Create(Bus);
  Cpu.Hook := @CpuHook;
  Bus.IO.Fdc.OnEject := @DiskEjected;
end;

destructor TLisaMachine.Destroy;
var i: Integer;
begin
  Cpu.Free;
  Bus.Free;
  for i := 0 to High(Disks) do Disks[i].Free;
  inherited Destroy;
end;

function BootRomSum(const Img: TBytes): Word;
var i, n: Integer; d: Word;
begin
  { RM248.K ROMTST: CLR.L D0; DOSUM ADD (A0)+,D0; ROL #1,D0 up to LAST;
    then ADD (A0)+,D0 adds the checksum word; 0 is a good ROM. }
  d := 0;
  n := Length(Img) div 2;
  for i := 0 to n - 2 do
  begin
    d := Word(d + ((Img[2 * i] shl 8) or Img[2 * i + 1]));
    d := Word((d shl 1) or (d shr 15));
  end;
  if n > 0 then d := Word(d + ((Img[2 * n - 2] shl 8) or Img[2 * n - 1]));
  Result := d;
end;

procedure TLisaMachine.LoadRomPair(const LoPath, HiPath: string);
var lo, hi, img: TBytes; i: Integer;
begin
  if not FileExists(LoPath) then raise Exception.Create('no ROM file ' + LoPath);
  if not FileExists(HiPath) then raise Exception.Create('no ROM file ' + HiPath);
  lo := ReadFileBytes(LoPath);
  hi := ReadFileBytes(HiPath);
  if Length(lo) <> 8192 then
    raise Exception.CreateFmt('%s is %d bytes; a boot ROM chip is 8192', [LoPath, Length(lo)]);
  if Length(hi) <> 8192 then
    raise Exception.CreateFmt('%s is %d bytes; a boot ROM chip is 8192', [HiPath, Length(hi)]);
  img := nil;
  SetLength(img, 2 * Length(lo));
  for i := 0 to High(lo) do
  begin
    img[2 * i] := hi[i];
    img[2 * i + 1] := lo[i];
  end;
  RomChecksum := BootRomSum(img);
  Bus.LoadRom(img);
end;

function TLisaMachine.RomChecksumOk: Boolean;
begin
  Result := RomChecksum = 0;
end;

procedure TLisaMachine.InsertDisk(const Path: string; Drive: Integer);
var i: Integer;
begin
  Disk := nil;
  for i := 0 to High(Disks) do
    if DiskPaths[i] = Path then Disk := Disks[i];
  if Disk = nil then
  begin
    Disk := TSonyImage.LoadFromFile(Path);
    { A file that cannot be written (read-only, or locked on macOS) goes in
      as a write-protected disk. }
    Disk.WriteProtected := FileIsReadOnly(Path);
    SetLength(Disks, Length(Disks) + 1);
    SetLength(DiskPaths, Length(DiskPaths) + 1);
    Disks[High(Disks)] := Disk;
    DiskPaths[High(DiskPaths)] := Path;
  end;
  if Disk.Twiggy <> Bus.IO.Fdc.Twiggy then
    WriteLn(StdErr, Format('warning: %s is a %s disk in a %s drive',
      [Path, BoolToStr(Disk.Twiggy, 'Twiggy', 'Sony'), BoolToStr(Bus.IO.Fdc.Twiggy, 'Twiggy', 'Sony')]));
  if not Disk.Twiggy and (Disk.Sides = 2) and not Bus.IO.Fdc.DoubleSided then
    WriteLn(StdErr, Format('warning: %s is an 800K disk; the drive reads only its ' +
      'first side (--double-sided fits an 800K drive)', [Path]));
  Bus.IO.Fdc.InsertDisk(Disk, Drive);
end;

function TLisaMachine.TryInsertDisk(const Path: string; Drive: Integer; out Error: string): Boolean;
begin
  Error := '';
  try
    InsertDisk(Path, Drive);
    Result := True;
  except
    on E: Exception do
    begin
      Error := ExtractFileName(Path) + ': ' + E.Message;
      Result := False;
    end;
  end;
end;

function TLisaMachine.SaveDisk(D: TSonyImage): Boolean;
begin
  Result := True;
  if (D = nil) or not D.Dirty or D.WriteProtected or (D.Path = '') or not SaveFloppies then Exit;
  try
    D.SaveToFile(D.Path);
  except
    on E: Exception do
    begin
      DiskError := 'could not save ' + ExtractFileName(D.Path) + ': ' + E.Message;
      WriteLn(StdErr, 'lisarun: ', DiskError);
      Result := False;
    end;
  end;
end;

procedure TLisaMachine.SaveDisks;
var i: Integer;
begin
  for i := 0 to High(Disks) do SaveDisk(Disks[i]);
end;

procedure TLisaMachine.DiskEjected(Drive: Integer; D: TSonyImage);
begin
  SaveDisk(D);
end;

procedure TLisaMachine.RebuildFilter;
var i: Integer; k: LongWord;
begin
  FillChar(FFilter, SizeOf(FFilter), 0);
  for i := 0 to High(FHooks) do
  begin
    k := FHooks[i].Addr and $FFFF;
    FFilter[k shr 3] := FFilter[k shr 3] or (1 shl (k and 7));
  end;
end;

procedure TLisaMachine.SetHook(Addr: LongWord; Fn: TPCHook);
var i: Integer;
begin
  Addr := Addr and $FFFFFF;
  for i := 0 to High(FHooks) do
    if FHooks[i].Addr = Addr then
    begin
      FHooks[i].Fn := Fn;
      Exit;
    end;
  SetLength(FHooks, Length(FHooks) + 1);
  FHooks[High(FHooks)].Addr := Addr;
  FHooks[High(FHooks)].Fn := Fn;
  RebuildFilter;
end;

procedure TLisaMachine.RemoveHook(Addr: LongWord);
var i, j: Integer;
begin
  Addr := Addr and $FFFFFF;
  for i := 0 to High(FHooks) do
    if FHooks[i].Addr = Addr then
    begin
      for j := i to High(FHooks) - 1 do FHooks[j] := FHooks[j + 1];
      SetLength(FHooks, Length(FHooks) - 1);
      RebuildFilter;
      Exit;
    end;
end;

const HexDigits: array[0..15] of Char = '0123456789ABCDEF';

procedure TLisaMachine.WriteTrace;
{ <pc:6> <op:4> d0..d7 a0..a7 (8 each) <sr:4> <ctx> <setup>, upper-case hex;
  the same line lisa_emu/tools/lockstep_trace.py prints. }
var s: string[200]; n: Integer; op: Word;

  procedure Put(V: LongWord; Digits: Integer);
  var i: Integer;
  begin
    for i := Digits - 1 downto 0 do
    begin
      Inc(n);
      s[n] := HexDigits[(V shr (4 * i)) and $F];
    end;
    Inc(n);
    s[n] := ' ';
  end;

var i: Integer;
begin
  try
    op := Bus.Fetch16(Cpu.PC, Cpu.Sup);
  except
    on EM68kBusError do Exit;    { Python takes the bus error before tracing }
  end;
  n := 0;
  Put(Cpu.PC and $FFFFFF, 6);
  Put(op, 4);
  for i := 0 to 7 do Put(Cpu.D[i], 8);
  for i := 0 to 7 do Put(Cpu.A[i], 8);
  Put(Cpu.GetSR, 4);
  Put(Bus.Mmu.Context and 3, 1);
  Put(Ord(Bus.Mmu.Setup), 1);
  SetLength(s, n - 1);
  WriteLn(s);
  Inc(TraceLines);
end;

function TLisaMachine.CpuHook(C: TM68000): Boolean;
var k, pc: LongWord; i, lvl: Integer;
begin
  { Devices advance on the E clock, the CPU clock / 10. In Turbo timing
    (the default) that is one E clock per instruction; with CycleTiming it
    is one per 10 of the 68000 clock cycles the last step took. An
    asserted level above the mask is taken before the step. }
  if CycleTiming then
  begin
    Inc(FCycleAcc, C.LastCycles);
    while FCycleAcc >= 10 do
    begin
      Dec(FCycleAcc, 10);
      Bus.IO.Tick;
    end;
  end
  else Bus.IO.Tick;
  while Bus.IO.PendingTicks > 0 do
  begin
    Dec(Bus.IO.PendingTicks);
    Bus.IO.Tick;
  end;
  lvl := Bus.IO.IrqLevel;
  { Level 7 (NMI) is taken whatever the mask, once per request. }
  if (lvl > 0) and ((lvl > ((C.SRHigh shr 8) and 7)) or (lvl = 7)) then
  begin
    if lvl = 7 then Bus.IO.NmiPending := False;
    C.Interrupt(lvl);
    Inc(IrqCount[lvl]);
  end;
  if C.Stopped then Exit(True);     { STOP: wait, no trace line }
  if Trace and (C.Steps >= TraceFrom) then WriteTrace;
  if Profile then
  begin
    Inc(PCCount[C.PC and $FFFFFF]);
    if C.LastException <> 0 then Inc(VecCount[C.LastException and $FF]);
  end;
  pc := C.PC and $FFFFFF;
  k := pc and $FFFF;
  if (FFilter[k shr 3] and (1 shl (k and 7))) = 0 then Exit(False);
  for i := 0 to High(FHooks) do
    if FHooks[i].Addr = pc then Exit(FHooks[i].Fn(Self));
  Result := False;
end;

procedure TLisaMachine.PowerOn;
var ssp, pc: LongWord;
begin
  { Python reads the vectors from the RAM copy seeded with the ROM. }
  ssp := (LongWord(Bus.Mem[0]) shl 24) or (LongWord(Bus.Mem[1]) shl 16) or
         (LongWord(Bus.Mem[2]) shl 8) or Bus.Mem[3];
  pc := (LongWord(Bus.Mem[4]) shl 24) or (LongWord(Bus.Mem[5]) shl 16) or
        (LongWord(Bus.Mem[6]) shl 8) or Bus.Mem[7];
  Cpu.SetSR($2700);
  Cpu.A[7] := ssp;
  Cpu.PC := pc;
end;

procedure TLisaMachine.Pace;
{ Sleeps while the emulated time (E clocks) is ahead of the wall clock. }
var ahead: Int64;
begin
  if FPaceStartMs = 0 then
  begin
    FPaceStartMs := GetTickCount64;
    FPaceStartTicks := Bus.IO.Ticks;
    Exit;
  end;
  if PaceFactor < 1 then PaceFactor := 1;
  ahead := Int64((Bus.IO.Ticks - FPaceStartTicks) * 1000 div (E_CLOCK_HZ * QWord(PaceFactor))) -
           Int64(GetTickCount64 - FPaceStartMs);
  if ahead > 0 then Sleep(ahead);
end;

procedure TLisaMachine.ResetPace;
begin
  FPaceStartMs := 0;
end;

function TLisaMachine.Run(N: QWord): QWord;
{ Stops early once the OS has turned the power off. }
var done, chunk: QWord;
begin
  Result := 0;
  if RealTime then chunk := PACED_CHUNK else chunk := RUN_CHUNK;
  while (Result < N) and not Bus.IO.Cops.PoweredOff and not Cpu.Halted do
  begin
    done := Cpu.Run(Min(N - Result, chunk));
    Inc(Result, done);
    if done = 0 then Break;
    if RealTime then Pace;
  end;
end;

procedure TLisaMachine.SyncState(S: TStateIO);
var n, k, d: Integer;
begin
  S.Section('machine');
  S.I(FCycleAcc);
  Cpu.SyncState(S);
  Bus.SyncState(S);
  { the floppies: every image inserted so far, then which is in each drive }
  n := S.Len(Length(Disks));
  if not S.Saving then
  begin
    Bus.IO.Fdc.Drives[0] := nil; Bus.IO.Fdc.Drives[1] := nil;
    for k := 0 to High(Disks) do Disks[k].Free;
    SetLength(Disks, n);
    SetLength(DiskPaths, n);
    for k := 0 to n - 1 do Disks[k] := TSonyImage.CreateTwiggy;
  end;
  for k := 0 to n - 1 do
  begin
    S.Str(DiskPaths[k]);
    Disks[k].SyncState(S);
  end;
  for k := 0 to 1 do
  begin
    d := -1;
    if S.Saving then
      for n := 0 to High(Disks) do
        if Bus.IO.Fdc.Drives[k] = Disks[n] then d := n;
    S.I(d);
    if not S.Saving then
      if (d >= 0) and (d <= High(Disks)) then Bus.IO.Fdc.Drives[k] := Disks[d]
      else Bus.IO.Fdc.Drives[k] := nil;
  end;
  if not S.Saving then
  begin
    Disk := Bus.IO.Fdc.Disk;
    ResetPace;
  end;
  S.Section('end');
end;

procedure TLisaMachine.SaveStateFile(const Path: string);
var f: TFileStream; z: TCompressionStream; s: TStateIO; magic: string; v: Integer;
begin
  f := TFileStream.Create(Path + '.tmp', fmCreate);
  try
    magic := STATE_MAGIC;
    f.WriteBuffer(magic[1], Length(magic));
    v := STATE_VERSION;
    f.WriteBuffer(v, SizeOf(v));
    z := TCompressionStream.Create(clDefault, f);
    s := TStateIO.Create(z, True);
    try
      SyncState(s);
    finally
      s.Free;
      z.Free;
    end;
  finally
    f.Free;
  end;
  if FileExists(Path) then DeleteFile(Path);
  if not RenameFile(Path + '.tmp', Path) then
    raise EStateError.Create('cannot write ' + Path);
end;

procedure TLisaMachine.LoadStateFile(const Path: string);
var f: TFileStream; z: TDecompressionStream; s: TStateIO; magic: string; v: Integer;
begin
  f := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  try
    magic := '';
    SetLength(magic, Length(STATE_MAGIC));
    f.ReadBuffer(magic[1], Length(magic));
    if magic <> STATE_MAGIC then raise EStateError.Create(Path + ' is not a lisarun state file');
    f.ReadBuffer(v, SizeOf(v));
    if v <> STATE_VERSION then
      raise EStateError.CreateFmt('%s is a version %d state; this lisarun reads version %d', [Path, v, STATE_VERSION]);
    z := TDecompressionStream.Create(f);
    s := TStateIO.Create(z, False);
    try
      SyncState(s);
    finally
      s.Free;
      z.Free;
    end;
  finally
    f.Free;
  end;
end;

end.
