{ machine.pas - a Lisa 2: CPU, bus, MMU, I/O, ROM, floppy image, PC hooks.

  Port of lisa_emu/machine.py (Machine) for the parts the boot uses.
  PC hooks run before the instruction at their address, after the trace line
  is written, as in the Python run loop. A hook returns True when it has set
  PC itself and the instruction must not run (it still counts as a step).

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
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
  { Code to run when the PC reaches an address, for patches and debugging. }
  TPCHook = function(M: TLisaMachine): Boolean;

  { One registered hook; the address is masked to 24 bits. }
  THookEntry = record
    Addr: LongWord;
    Fn: TPCHook;
  end;

  TLisaMachine = class
  public
    { Set by LoadRomPair; 0 means the ROM's own checksum is right. }
    RomChecksum: Word;
  private
    { The hooks, and a Bloom-like filter in front of them: a bit per low 16
      bits of a hook's address, so that the usual case, no hook here, costs
      one test per instruction. }
    FHooks: array of THookEntry;
    FFilter: array[0..8191] of Byte;   { one bit per value of PC and $FFFF }
    FCycleAcc: Integer;                { CPU cycles not yet an E clock }
    FPaceStartMs: QWord;               { wall clock when pacing started }
    FPaceStartTicks: QWord;            { E clocks run by then }
    { --rom-trace }
    FRomLog: TextFile;
    { Whether the ROM trace is on, and what it remembers from step to step:
      the last PC and whether it was in the ROM, the reads already reported,
      the number of snapshots, and which low-memory bytes were written or
      logged. }
    FRomLogOpen: Boolean;
    FPrevPC: LongWord;
    FPrevInRom: Boolean;
    FRomSeen: TStringList;
    FSnapCount: Integer;
    FLowWritten, FLowLogged: array[0..$7FF] of Boolean;
    { Bytes to write into low memory at each hand-off (AddHandoffPokes). }
    FPokes: array of record Addr: LongWord; Value: Byte; end;
    { Keeps the run at the wall clock's speed. }
    procedure Pace;
    { Rebuilds FFilter from FHooks. }
    procedure RebuildFilter;
    { Runs before every instruction: advances the devices, delivers
      interrupts, traces and calls PC hooks. }
    function CpuHook(C: TM68000): Boolean;
    { Prints one line of the lockstep trace. }
    procedure WriteTrace;
    { The parts of --rom-trace. }
    procedure RomTraceStep(C: TM68000; PC: LongWord);
    procedure RomTraceRead(Addr: LongWord; N: Integer; Value: LongWord);
    function RomRegs(C: TM68000): string;
    procedure RomSnapshot(C: TM68000);
    procedure RomTraceLow(Addr: LongWord; N: Integer; IsWrite: Boolean);
    function RomTraceData(Addr: LongWord; N: Integer): string;
    procedure RomHandoffTests(C: TM68000);
  public
    { The bus owns the memory, the MMU and all the devices. }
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
    { Print the CPU state before each instruction from step TraceFrom on;
      TraceLines counts the lines. }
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
    { --rom-trace FILE: writes each call into the boot ROM from outside it
      (the jump table at $FE0080 or anywhere else), each return out of it,
      and the first read of each ROM or serial-number address by each
      instruction outside the ROM, to FILE. Each return to $20000 (the boot
      ROM's hand-off to a boot block) also writes FILE.snapN: low memory
      $000-$7FF, the MMU registers of all four contexts, the video latch
      and the floppy controller's shared RAM. Stage 0 of
      docs/synthetic-roms.md. }
    procedure StartRomTrace(const Path: string);
    { Tests of the hand-off (stage 0b of docs/synthetic-roms.md), with
      --rom-trace: at each hand-off to a boot block (D0 = $AAAA) write these
      bytes into low memory, and with HandoffClearRegs set D2-D5 and A3-A6
      to 0. AddHandoffPokes takes ADDR=VALUE[,ADDR=VALUE...] in hex, VALUE
      one or more bytes (2, 4 or 8 hex digits for a word or long). }
  public
    HandoffClearRegs: Boolean;
    function AddHandoffPokes(const Spec: string): Boolean;
  end;

function ReadFileBytes(const Path: string): TBytes;

implementation

{ The whole of a file. fmShareDenyNone lets it be read while another program
  has it open. }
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

{ Build the machine: the bus with its RAM and devices, then the CPU on it,
  then the callbacks that join them. }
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

{ The CPU goes before the bus it uses; the disk images belong to the machine,
  not to the drives. }
destructor TLisaMachine.Destroy;
var i: Integer;
begin
  if FRomLogOpen then CloseFile(FRomLog);
  FRomSeen.Free;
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
  { d is the running sum. The rotation makes the sum depend on the order of
    the words, so swapped words are caught too. }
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
  { Say which file is missing or of the wrong size: this is the first thing a
    new user gets wrong. }
  if not FileExists(LoPath) then raise Exception.Create('no ROM file ' + LoPath);
  if not FileExists(HiPath) then raise Exception.Create('no ROM file ' + HiPath);
  lo := ReadFileBytes(LoPath);
  hi := ReadFileBytes(HiPath);
  if Length(lo) <> 8192 then
    raise Exception.CreateFmt('%s is %d bytes; a boot ROM chip is 8192', [LoPath, Length(lo)]);
  if Length(hi) <> 8192 then
    raise Exception.CreateFmt('%s is %d bytes; a boot ROM chip is 8192', [HiPath, Length(hi)]);
  { The chips hold one byte lane each: the "hi" chip the even addresses, the
    "lo" chip the odd ones. }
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

{ Put an image into a drive. An image seen before is used again from memory,
  with the changes the Lisa made to it. }
procedure TLisaMachine.InsertDisk(const Path: string; Drive: Integer);
var i: Integer;
begin
  Disk := nil;
  for i := 0 to High(Disks) do
    if DiskPaths[i] = Path then Disk := Disks[i];
  if Disk = nil then
  begin
    { First time: read it and add it to both lists. }
    Disk := TSonyImage.LoadFromFile(Path);
    { A file that cannot be written (read-only, or locked on macOS) goes in
      as a write-protected disk. }
    Disk.WriteProtected := FileIsReadOnly(Path);
    SetLength(Disks, Length(Disks) + 1);
    SetLength(DiskPaths, Length(DiskPaths) + 1);
    Disks[High(Disks)] := Disk;
    DiskPaths[High(DiskPaths)] := Path;
  end;
  { These are only warnings: the Lisa will report an unreadable disk itself. }
  if Disk.Twiggy <> Bus.IO.Fdc.Twiggy then
    WriteLn(StdErr, Format('warning: %s is a %s disk in a %s drive',
      [Path, BoolToStr(Disk.Twiggy, 'Twiggy', 'Sony'), BoolToStr(Bus.IO.Fdc.Twiggy, 'Twiggy', 'Sony')]));
  if not Disk.Twiggy and (Disk.Sides = 2) and not Bus.IO.Fdc.DoubleSided then
    WriteLn(StdErr, Format('warning: %s is an 800K disk; the drive reads only its ' +
      'first side (--double-sided fits an 800K drive)', [Path]));
  Bus.IO.Fdc.InsertDisk(Disk, Drive);
end;

{ For the window and the scripts, which must not stop on a bad file. }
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

{ Nothing to do counts as success: no disk, no change, write-protected, or
  saving not asked for. A failure is reported but does not stop the machine;
  the image stays changed, so a later save can succeed. }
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

{ The controller's callback: the disk has left the drive. }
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
    { Set the bit for the low 16 bits of the address. }
    k := FHooks[i].Addr and $FFFF;
    FFilter[k shr 3] := FFilter[k shr 3] or (1 shl (k and 7));
  end;
end;

{ One hook per address: a second one replaces the first. }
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
      { Close the gap in the list. }
      for j := i to High(FHooks) - 1 do FHooks[j] := FHooks[j + 1];
      SetLength(FHooks, Length(FHooks) - 1);
      RebuildFilter;
      Exit;
    end;
end;

{ For WriteTrace, which avoids Format since it runs once per instruction. }
const HexDigits: array[0..15] of Char = '0123456789ABCDEF';

procedure TLisaMachine.WriteTrace;
{ <pc:6> <op:4> d0..d7 a0..a7 (8 each) <sr:4> <ctx> <setup>, upper-case hex;
  the same line lisa_emu/tools/lockstep_trace.py prints. }
{ s is a fixed-size string filled in place; n is how much of it is used. }
var s: string[200]; n: Integer; op: Word;

  { Append V as so many hex digits, and a space. }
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
  { Leave out the last space. }
  SetLength(s, n - 1);
  WriteLn(s);
  Inc(TraceLines);
end;

function TLisaMachine.CpuHook(C: TM68000): Boolean;
var k, pc: LongWord; i, lvl: Integer;
begin
  { Devices advance on the E clock, the CPU clock / 10. In Turbo timing
    (the default) that is one E clock per instruction; with CycleTiming it
    is one per 10 of the 68000 clock cycles the last step took, which wait
    states bring up to a multiple of 4 [C: hardware manual, Jul81 "68000",
    Sep82 1.3: the CPU and the video take turns at the memory]. An
    asserted level above the mask is taken before the step. }
  Bus.IO.CycleTiming := CycleTiming;
  if CycleTiming then
  begin
    { Cycles of the last instruction plus those the I/O model added (wait
      states of a VIA access), rounded up to a multiple of 4. }
    Inc(FCycleAcc, (C.LastCycles + Bus.IO.PendingCycles + 3) and not 3);
    Bus.IO.PendingCycles := 0;
    { A VIA access ends on an E clock edge: round up to a whole E clock. }
    if Bus.IO.PendingSync then
    begin
      FCycleAcc := (FCycleAcc + 9) div 10 * 10;
      Bus.IO.PendingSync := False;
    end;
    { Give the devices their E clocks; what is left over waits. }
    while FCycleAcc >= 10 do
    begin
      Dec(FCycleAcc, 10);
      Bus.IO.Tick;
    end;
    Bus.IO.SubClocks := FCycleAcc;
  end
  else Bus.IO.Tick;
  { E clocks a device asked for as a delay, in either timing mode. }
  while Bus.IO.PendingTicks > 0 do
  begin
    Dec(Bus.IO.PendingTicks);
    Bus.IO.Tick;
  end;
  { Ask the I/O model for the highest interrupt level now requested. }
  lvl := Bus.IO.IrqLevel;
  { Level 7 (NMI) is taken whatever the mask, once per request. }
  if (lvl > 0) and ((lvl > ((C.SRHigh shr 8) and 7)) or (lvl = 7)) then
  begin
    if lvl = 7 then Bus.IO.NmiPending := False;
    C.Interrupt(lvl);
    Inc(IrqCount[lvl]);
  end;
  { In STOP nothing is fetched. True tells the CPU not to run an instruction. }
  if C.Stopped then Exit(True);     { STOP: wait, no trace line }
  if Trace and (C.Steps >= TraceFrom) then WriteTrace;
  { Count this PC, and the exception the last instruction took. }
  if Profile then
  begin
    Inc(PCCount[C.PC and $FFFFFF]);
    if C.LastException <> 0 then Inc(VecCount[C.LastException and $FF]);
  end;
  pc := C.PC and $FFFFFF;
  if FRomLogOpen then RomTraceStep(C, pc);
  { The filter first; only a hit searches the list for the exact address. }
  k := pc and $FFFF;
  if (FFilter[k shr 3] and (1 shl (k and 7))) = 0 then Exit(False);
  for i := 0 to High(FHooks) do
    if FHooks[i].Addr = pc then Exit(FHooks[i].Fn(Self));
  Result := False;
end;

{ The boot ROM interface trace: everything the software outside the ROM does
  with it, logged as text. }
{ --rom-trace (stage 0 of docs/synthetic-roms.md) }

procedure TLisaMachine.StartRomTrace(const Path: string);
begin
  AssignFile(FRomLog, Path);
  Rewrite(FRomLog);
  FRomLogOpen := True;
  FRomSeen := TStringList.Create;
  FRomSeen.Sorted := True;
  { So the first thing logged is the ROM's first jump out. }
  FPrevInRom := True;           { the ROM runs from reset }
  { The bus reports data reads of the ROM and accesses to low memory. }
  Bus.RomRead := @RomTraceRead;
  Bus.LowAccess := @RomTraceLow;
  WriteLn(FRomLog, '# lisarun --rom-trace: ENTER/LEAVE step pc from/to d0-d7 a0-a7 sr; READ step pc addr size value');
end;

{ All registers and SR as hex, for the ENTER and LEAVE lines. }
function TLisaMachine.RomRegs(C: TM68000): string;
var i: Integer;
begin
  Result := '';
  for i := 0 to 7 do Result := Result + IntToHex(C.D[i], 8) + ' ';
  for i := 0 to 7 do Result := Result + IntToHex(C.A[i], 8) + ' ';
  Result := Result + IntToHex(C.GetSR, 4);
end;

{ Compares this instruction's place with the last one's, and logs each
  crossing between the ROM and the rest of memory. }
procedure TLisaMachine.RomTraceStep(C: TM68000; PC: LongWord);
var inRom: Boolean; kind: string; ret: LongWord;
begin
  inRom := PC >= $FE0000;
  if inRom and not FPrevInRom then
  { Entering: through one of the jump table's entries, or somewhere else. If
    an exception led here, say which. }
  begin
    if (PC >= $FE0080) and (PC < $FE00C8) then kind := 'table+' + IntToHex(PC - $FE0000, 2)
    else kind := 'direct';
    if C.LastException <> 0 then kind := kind + ' exception ' + IntToStr(C.LastException);
    { The long word on the stack is the return address of a call. The stack
      may not be readable, so a bus error gives all ones. }
    ret := 0;
    try
      ret := Bus.ReadN(C.A[7], 4, True, False);
    except
      on EM68kBusError do ret := $FFFFFFFF;
    end;
    WriteLn(FRomLog, Format('ENTER %d %.6x %s from %.6x ret %.8x regs %s',
      [C.Steps, PC, kind, FPrevPC, ret, RomRegs(C)]));
    { the message $FE0088 shows, and the words $FE00BC sums }
    if PC = $FE0088 then WriteLn(FRomLog, 'DATA a3 ', RomTraceData(C.A[3], 48))
    else if PC = $FE00BC then
      WriteLn(FRomLog, 'DATA a0 ', RomTraceData(C.A[0], Min(2 * ((C.D[0] and $FFFF) + 1), 256)));
    Flush(FRomLog);
  end
  else if FPrevInRom and not inRom then
  begin
    WriteLn(FRomLog, Format('LEAVE %d %.6x from %.6x regs %s',
      [C.Steps, PC, FPrevPC, RomRegs(C)]));
    { $20000 is where the ROM loads and starts a boot block. D0 = $AAAA marks
      a hand-off (and not, say, a restart). }
    if PC = $20000 then
    begin
      RomSnapshot(C);
      if (C.D[0] and $FFFF) = $AAAA then RomHandoffTests(C);
    end;
    Flush(FRomLog);
  end;
  FPrevInRom := inRom;
  FPrevPC := PC;
end;

procedure TLisaMachine.RomTraceRead(Addr: LongWord; N: Integer; Value: LongWord);
var pc: LongWord; key: string;
begin
  { OpPC is the instruction doing the read, not where the PC is by now. }
  pc := Cpu.OpPC and $FFFFFF;
  if pc >= $FE0000 then Exit;            { the ROM reading itself }
  { Each pair of instruction and address is logged once: a loop over the ROM
    would otherwise fill the file. }
  key := IntToHex(pc, 6) + ' ' + IntToHex(Addr and $FFFFFF, 6);
  if FRomSeen.IndexOf(key) >= 0 then Exit;
  FRomSeen.Add(key);
  WriteLn(FRomLog, Format('READ %d %.6x %.6x %d %.*x', [Cpu.Steps, pc, Addr and $FFFFFF, N, 2 * N, Value]));
  Flush(FRomLog);
end;

{ N bytes at a logical address as hex, with -- for those not mapped. }
function TLisaMachine.RomTraceData(Addr: LongWord; N: Integer): string;
var i: Integer;
begin
  Result := '';
  for i := 0 to N - 1 do
    try
      Result := Result + IntToHex(Bus.ReadN(Addr + LongWord(i), 1, True, False), 2);
    except
      on EM68kBusError do begin Result := Result + '--'; end;
    end;
end;

{ Take apart ADDR=VALUE pairs; False for anything malformed. }
function TLisaMachine.AddHandoffPokes(const Spec: string): Boolean;
var parts: TStringList; i, j, k: Integer; a: LongWord; hex: string;
begin
  Result := True;
  parts := TStringList.Create;
  try
    parts.Delimiter := ',';
    parts.StrictDelimiter := True;
    parts.DelimitedText := Spec;
    for i := 0 to parts.Count - 1 do
    begin
      k := Pos('=', parts[i]);
      if k = 0 then Exit(False);
      { -1 marks text that is not a hex number. }
      a := StrToIntDef('$' + Copy(parts[i], 1, k - 1), -1);
      hex := Copy(parts[i], k + 1, MaxInt);
      if (LongInt(a) < 0) or (Length(hex) = 0) or Odd(Length(hex)) then Exit(False);
      { One entry per byte, in memory order. }
      for j := 0 to Length(hex) div 2 - 1 do
      begin
        SetLength(FPokes, Length(FPokes) + 1);
        FPokes[High(FPokes)].Addr := a + LongWord(j);
        FPokes[High(FPokes)].Value := StrToIntDef('$' + Copy(hex, 2 * j + 1, 2), 0);
      end;
    end;
  finally
    parts.Free;
  end;
end;

{ Apply the pokes, and clear the registers if asked, just before the boot
  block's first instruction runs. }
procedure TLisaMachine.RomHandoffTests(C: TM68000);
var i: Integer;
begin
  for i := 0 to High(FPokes) do
    Bus.WriteN(FPokes[i].Addr, 1, FPokes[i].Value, True);
  if Length(FPokes) > 0 then WriteLn(FRomLog, 'POKED ', Length(FPokes), ' bytes');
  if HandoffClearRegs then
  begin
    for i := 2 to 5 do C.D[i] := 0;
    for i := 3 to 6 do C.A[i] := 0;
    WriteLn(FRomLog, 'CLEARED d2-d5 a3-a6');
  end;
end;


{ After the first hand-off, the first read by code outside the ROM of each
  low-memory byte that code outside the ROM has not written: a value the
  boot ROM left that the software depends on. }
procedure TLisaMachine.RomTraceLow(Addr: LongWord; N: Integer; IsWrite: Boolean);
var pc: LongWord; i: Integer; a: LongWord; v: Byte;
begin
  { Only after the first hand-off: before it, low memory is the ROM's. }
  if FSnapCount = 0 then Exit;
  pc := Cpu.OpPC and $FFFFFF;
  if pc >= $FE0000 then Exit;
  { Each byte on its own, since a long may be half written already. }
  for i := 0 to N - 1 do
  begin
    a := Addr + LongWord(i);
    if a > $7FF then Break;
    if IsWrite then FLowWritten[a] := True
    else if not FLowWritten[a] and not FLowLogged[a] then
    begin
      FLowLogged[a] := True;
      try
        { The callback is off during this read, or it would call itself. }
        Bus.LowAccess := nil;
        v := Bus.ReadN(a, 1, True, False);
      finally
        Bus.LowAccess := @RomTraceLow;
      end;
      WriteLn(FRomLog, Format('LOWREAD %d %.6x %.4x %.2x', [Cpu.Steps, pc, a, v]));
      Flush(FRomLog);
    end;
  end;
end;

{ Write the machine as the ROM hands it over to a file: registers, low memory,
  the MMU's segments in use and the floppy controller's RAM. }
procedure TLisaMachine.RomSnapshot(C: TM68000);
var f: TextFile; a: LongWord; ctx, seg, i: Integer; line: string; b: Byte;
begin
  Inc(FSnapCount);
  AssignFile(f, TTextRec(FRomLog).Name + '.snap' + IntToStr(FSnapCount));
  Rewrite(f);
  WriteLn(f, 'step ', C.Steps);
  WriteLn(f, 'regs ', RomRegs(C), ' usp ', IntToHex(C.GetUSP, 8), ' ssp ', IntToHex(C.GetSSP, 8));
  WriteLn(f, 'mmu-context ', Bus.Mmu.Context, ' setup ', Ord(Bus.Mmu.Setup));
  WriteLn(f, 'video-latch ', IntToHex(Bus.IO.VideoLatch, 2));
  { Low memory, 16 bytes to a line; unmapped bytes show as --. }
  a := 0;
  while a < $800 do
  begin
    line := 'mem ' + IntToHex(a, 6);
    for i := 0 to 15 do
    begin
      try
        b := Bus.ReadN(a + LongWord(i), 1, True, False);
        line := line + ' ' + IntToHex(b, 2);
      except
        on EM68kBusError do line := line + ' --';
      end;
    end;
    WriteLn(f, line);
    Inc(a, 16);
  end;
  for ctx := 0 to 3 do
    for seg := 0 to 127 do
      with Bus.Mmu.Regs[ctx, seg] do
        if (Sorg <> 0) or (Slim <> 0) then
          WriteLn(f, Format('seg %d %3d sorg %.3x slim %.3x', [ctx, seg, Sorg and $FFF, Slim and $FFF]));
  line := 'fdc-shared';
  { The shared RAM, 32 bytes to a line. }
  for i := 0 to 255 do
  begin
    if (i mod 32) = 0 then begin WriteLn(f, line); line := 'fdc ' + IntToHex(i, 2) + ':'; end;
    line := line + ' ' + IntToHex(Bus.IO.Fdc.Ram[i], 2);
  end;
  WriteLn(f, line);
  CloseFile(f);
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
{ Sleep takes whole milliseconds and may oversleep; since time is always
  measured from the start of pacing, the errors do not add up. }
{ Sleeps while the emulated time (E clocks) is ahead of the wall clock. }
var ahead: Int64;
begin
  { The first call only sets the starting point. }
  if FPaceStartMs = 0 then
  begin
    FPaceStartMs := GetTickCount64;
    FPaceStartTicks := Bus.IO.Ticks;
    Exit;
  end;
  if PaceFactor < 1 then PaceFactor := 1;
  { Milliseconds of emulated time since then, less those of real time. }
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
  { Shorter chunks when pacing, so that waits are spread evenly. }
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
  { Loading: empty the drives, then replace the images. Every new object
    starts as a Twiggy disk; SyncState then sets its real kind. }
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
  { The drives are stored as indexes into Disks, -1 for an empty drive. }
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
  { The loaded machine starts at a new moment of real time. }
  if not S.Saving then
  begin
    Disk := Bus.IO.Fdc.Disk;
    ResetPace;
  end;
  { Written at the end, so that a cut-off file is noticed. }
  S.Section('end');
end;

procedure TLisaMachine.SaveStateFile(const Path: string);
var f: TFileStream; z: TCompressionStream; s: TStateIO; magic: string; v: Integer;
begin
  { Write to a temporary file and rename it at the end: a failed save leaves
    the old state file as it was. }
  f := TFileStream.Create(Path + '.tmp', fmCreate);
  try
    { The magic and the version are not compressed, so they can be checked
      before anything is unpacked. }
    magic := STATE_MAGIC;
    f.WriteBuffer(magic[1], Length(magic));
    v := STATE_VERSION;
    f.WriteBuffer(v, SizeOf(v));
    z := TCompressionStream.Create(clDefault, f);
    s := TStateIO.Create(z, True);
    try
      SyncState(s);
    { Freeing z writes the last compressed bytes to f, so it must come before
      f is freed. }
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

{ Read a state file: check the magic, then the version, then load. }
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
