{ floppyctl.pas - the Lisa floppy disk controller, modelled at the level of
  its shared-RAM command interface: the Lisa 2's (one Sony drive, I/O ROM
  88/A8) and the Lisa 1's (two Twiggy drives, I/O ROM 40).

  On the Lisa the 3.5" Sony drive is run by a 6504 on the I/O board. The
  68000 never touches the drive: it writes a command block into the 6504's
  RAM, which it sees as the odd bytes of $FCC000-$FCC7FF (6504 address A at
  $FCC001 + 2A), and waits for the 6504 to clear the go byte and, for disk
  commands, to raise FDIR.

  This unit does what the 6504 firmware does with those commands but does
  not run the firmware: there is no 6504 core, IWM or GCR bit stream, and a
  sector is copied straight from the disk image. The behaviour follows the
  ROM 88 source (the Sony controller ROM, images/roms/lisa_rom_collection/
  Lisa_IO_ROM_88_Sources.zip: VAR, CMD, LOOP, TABLES) [C], and the way the
  Lisa OS uses it (LISA_OS/OS/SOURCE-SONYASM.TEXT, source-ldmicro.text,
  i.e. LDSONY) [C]. Timings are placeholders [TBD].

  6504 zero page as the 68000 sees it (offset from $FCC000 in brackets):
    $00 [01] go byte        $01 [03] command / mask  $02 [05] drive
    $03 [07] side           $04 [09] sector          $05 [0B] track
    $06 [0D] speed          $07 [0F] format confirm  $08 [11] error status
    $09 [13] disk id        $0A [15] number of sides $0B [17] drive error
    $0C [19] seeking (FF)   $0D [1B] seek error
    $10-$1C [21-39] shared parameters, set from the ROM at reset; $18
                    [31] is the ROM id ($88, negative = Lisa 2 I/O board)
    $20 [41] clamped (FF)   $21 [43] motor on        $22 [45] current track
    $24 [49] drive present  $28 [51] alive counter
    $2C [59] IMSK           $2E [5D] OKTOGO          $2F [5F] IST
    $1F4-$1FF [3E9-3FF] 12-byte sector tag, $200-$3FF [401-7FF] 512 data
    bytes.

  Go bytes: $80 handshake, $81 disk (RWTS) command, $83 seek, $84 call,
  $85 clear IST bits, $86 set IMSK bits, $87 clear IMSK bits, $88 wait in
  ROM, $89 loop forever. RWTS commands: 0 read, 1 write, 2 unclamp,
  3 format, 4 verify, 5 format track, 6 verify track, 7 read without
  checksum, 8 write without checksum, 9 clamp.

  IST bits for the lower drive ($80, the only drive on a Lisa 2): 4 disk
  inserted, 5 button pressed, 6 disk command done, 7 any of 4-6. FDIR is
  IST bit 7 AND IMSK bit 7. It drives 68000 interrupt level 1 and reads on
  VIA2 ($FCDD81) PB4 [S, MAME; the OS LDSONY shutdown polls that bit]. The
  controller's busy line DSKDIAG (high = listening) reads on VIA1 PB6
  [S, OS LDSONY wait_drv].

  The Lisa 1 controller (Twiggy = True). The Sony ROM grew out of the
  Twiggy ROM and keeps its interface; ROM 88's VAR.Text still describes
  the two-drive layout. The Lisa 1 differences, from the boot ROM
  (RM248.E equates with NEWTWIG = 1, RM248.B TWGBOOT/TWGREAD), the OS
  Twiggy driver (OS/source-twiggy.text, OS/source-mover.text equates and
  ISTWIGIN/DINT) and the loader (OS/source-LDTWIG.TEXT) [C unless noted]:
  - two drives: $00 the upper drive (drive 1), $80 the lower (drive 2);
  - IST bits 0-2 are the upper drive's disk inserted, button and command
    done, bit 3 their OR; bits 4-7 the same for the lower drive. IMSK bit
    3 enables the upper drive, bit 7 the lower; FDIR is (IST AND IMSK) bit
    3 or 7;
  - 46 tracks a side, two sides, 15-22 sectors a track (sonydisk.pas);
  - $25 and $27 are non-zero while a disk is in the upper or the lower
    drive (TWIGD0IN $4B, TWIGD1IN $4F); the internal IOB at $30 is the
    last command (TWIGPRC $61, TWIGPRP $63, TWIGPRT $6B);
  - $0B is the controller's self-test result (STST, 0 = passed);
  - the shared parameters at $10-$1D come from the ROM at reset; they are
    the table in 341-0138-D/E (its id $40 at $18, positive: a Lisa 1
    board; the boot ROM sets SYSTYPE 0 from it). 341-0138-F has id $52.
  - IMSK is at $44, the interrupt sent to the 68000 (OKTOGO) at $43 and
    the alive counter at $2E, not at $2C, $2E and $28 [seen by running
    341-0138-E and -F on cpu6504 and giving them commands]. The boot ROM
    reads $2C as a retry count after an error.
  Error codes are the new-firmware ones (RM248.E):
  7 no disk, 23 read error.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit floppyctl;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

uses savestate, SysUtils, sonydisk, cpu6504;

const
  FDC_BASE = $FCC000;
  { [S] A11 is not decoded: $FCC800-$FCCFFF repeats the shared RAM.
    MacWorks Plus 1.0 starts its floppy writes with the go byte at
    $FCC801 (its copy loop leaves A0 past the buffer). }
  FDC_LAST = $FCCFFF;
  FDC_RAM_SIZE = $400;

  { 6504 RAM addresses (VAR.text) }
  IOB_GOBYTE = $00;  IOB_COMMAND = $01;  IOB_DRIVE = $02;  IOB_SIDE = $03;
  IOB_SECTOR = $04;  IOB_TRACK = $05;    IOB_CONFIRM = $07;
  IOB_ERRSTAT = $08; IOB_DISKID = $09;   IOB_NOSIDES = $0A;
  SHARE_RAM = $10;   ROM_ID = $18;
  ST_CLAMPED = $20;  ST_MOTORON = $21;   ST_CURTRACK = $22; ST_CURCLASS = $23;
  ST_DRVCONN = $24;  ST_FMTTYPE = $25;   ST_ALIVE = $28;
  ST_IMSK = $2C;     ST_OKTOGO = $2E;    ST_IST = $2F;
  BUF_TAG = $1F4;    BUF_DATA = $200;
  { Parameter memory: the top 80 bytes of the 6504's page 0, kept by the
    Lisa's battery while the power is off [C, RM248.E equates: the boot
    ROM's own area STATSTRT $FCC161 (16 bytes) and the system's PMSTRT
    $FCC181 (64 bytes, checksum word at $FCC1FD)]. The Lisa OS keeps its
    settings there; MacWorks keeps the Mac's 20 bytes of parameter RAM at
    $FCC1D5 (6504 $EA-$FD), with their own checksum, inside the system
    area [S, MacWorks XL 3.0 boot disk: MOVEP from $FCC1D5]. }
  PARAM_LO = $B0;    PARAM_HI = $FF;
  { Lisa 1 (Twiggy) controller }
  TW_STST = $0B;     TW_D0IN = $25;      TW_D1IN = $27;     TW_IIOB = $30;
  TW_OKTOGO = $43;   TW_IMSK = $44;      TW_ALIVE = $2E;
  TW_ROM_ID = $40;   TW_MAX_TRACK = 45;
  { Lisa 2 Sony controller ROM ids (see SonyRomId) }
  SONY_ROM_ID_2_5 = $A8;  SONY_ROM_ID_2_10 = $88;

  { error codes (VAR.text) }
  GERR_CMD = 1; GERR_DRV = 2; GERR_SIDE = 3; GERR_SECTOR = 4; GERR_TRACK = 5;
  GERR_CLAMP = 7; GERR_ENABLE = 8; GERR_INTR = 9; GERR_FMTPARM = 10;
  SERR_READ = 23; SERR_WRITE = 24;
  SERR_WRPROT = 20;  { write protect error [C, RM248.E WRPERR, new firmware] }

  { [TBD] delays in E-clock ticks (about 2 us each): the 6504 polls its go
    byte in a short loop, so a command is taken almost at once; a sector
    read or write takes a disk revolution or so on real hardware. Kept
    short so boots stay fast; the OS waits on FDIR, not on time. }
  FDC_ACCEPT_TICKS = 16;
  FDC_DISK_TICKS = 2000;
  { The drive's own timing (Timing = True, lisarun --floppy-timing drive),
    in E clocks of 2 us. The delays come from the shared parameters the
    ROM copies to $10-$1C, so a program that changes them gets what it
    asked for [C, ROM 88 VAR SCDLY/HEADELAY/MAXDDLY/StpDly/MONDLY, SEEK
    SeekAlt, LOOP motor-off counter]: motor on MONDLY x 5 ms (79: 395 ms),
    StpDly x 100 us a step (130: 13 ms), then head settling HEADELAY x
    5 ms (4: 20 ms), or the speed change delay SCDLY x 5 ms (30: 150 ms)
    when the track's speed class changes; the motor goes off after
    MAXDDLY x 2/3 s (9: 6 s) with no command. A sector passes the head
    every 12.7 ms on a Sony (12 sectors at 394 rpm on the outer tracks, 8
    at 590 on the inner ones [C, Sony speed classes]), 12.5 ms on a
    Twiggy (22 sectors at 218 rpm out to 15 at 320 [S, MAME floppy_twiggy
    218-320 rpm]); the sectors lie 2:1 interleaved (ROM 88 FORMAT
    WriTrk), and where the disk is under the head follows from the time
    since power-on, so reading sectors in order costs what it would.
    The Twiggy ROM's table has the same layout as far as these go [TBD]. }
  E_PER_MS = 500;
  { While it waits for a command the 6504 looks at the drive's disk switch
    every 0.6 s, and DSKDIAG is low while it does. Measured by running the
    controller ROMs on cpu6504 with nothing behind the drive's registers
    and watching latch 6 ($x1C/$x1D): low for 85 clock cycles in the Sony
    ROM (341-0290-B) and 267 in the Twiggy ones (341-0138-E, -F), once
    every 1,247,000 (1,575,000 in 341-0138-F). The
    burn-in diagnostics' shared-RAM test restarts the controller ($88, $69,
    $96) and then waits for the line to go high, low and high again;
    LisaTest 1.0 samples the line for about 1.5 s on a Lisa 1 and wants it
    low in 16 samples or more, which needs the longer pulse. The Wait in ROM
    command keeps it high. }
  SCAN_PERIOD_E = 311800;
  SCAN_LOW_E = 21;
  SCAN_LOW_TWIGGY_E = 67;
  { The time a sector takes to pass under the head. The SH_ constants are
    offsets in the shared parameters: seek delay when the speed changes, head
    settling, time until the motor is turned off, step delay, motor start. }
  SONY_SECTOR_E = 6345;          { 60 s / 394 rpm / 12, in E clocks }
  TWIGGY_SECTOR_E = 6255;        { 60 s / 218 rpm / 22 }
  SH_SCDLY = 5; SH_HEADELAY = 6; SH_MAXDDLY = 7; SH_STPDLY = 11; SH_MONDLY = 12;

{ Idle: waiting for a go byte. Accepting: the go byte has been seen and is
  about to be taken. Busy: a disk command is running. WaitRom, WaitRom69:
  waiting for the two bytes that restart the controller. Dead: the "drop dead"
  command. }
type
  TFdcState = (fsIdle, fsAccepting, fsBusy, fsWaitRom, fsWaitRom69, fsDead,
    fsCalled);                      { 6504 code the 68000 loaded is running }
  { Called when a disk leaves a drive (Drive 0 upper, 1 lower), before the
    drive is emptied: the Lisa's unclamp command, or ForceEject. }
  TEjectEvent = procedure(Drive: Integer; Disk: TSonyImage) of object;

  TFloppyController = class
  private
    { The 6504 core, made only if software hands the controller code to run. }
    Cpu: TCpu6504;
    FTwiggy: Boolean;
    { The shared defaults come from a loaded ROM and not from the tables here. }
    FShareFromRom: Boolean;
    CpuBudget: Integer;             { 6504 cycles it may still run }
    FDiagLatch, FFdirLatch, FRamLatch: Boolean; { as called 6504 code drives them }
    FImsk, FOkToGo, FAlive: Integer; { where this controller's ROM keeps them }
    FShareAt: Integer;              { offset of the defaults in IoRom }
    function GetDisk: TSonyImage;
    procedure SetDisk(ADisk: TSonyImage);
    procedure SetTwiggy(Value: Boolean);
    { The "call" command and its end. }
    procedure CallRoutine(Addr: Word);
    procedure CallEnded;
    { Makes the 6504 core if there is none yet. }
    procedure NeedCpu;
    { Sets FImsk, FOkToGo and FAlive for this kind of controller. }
    procedure PlaceBytes;
    { The core's two callbacks: a latch written, a ROM routine called. }
    procedure Latch6504(Latch: Integer; High: Boolean);
    function Rom6504(C: TCpu6504; Addr: Word): Boolean;
  public
    { The RAM shared with the 68000, as the 6504 numbers it. }
    Ram: array[0..FDC_RAM_SIZE - 1] of Byte;
    { the bytes SetRomBootChoice wrote over, which SaveParamMem saves in
      their place, so a parameter memory file never keeps the forcing }
    FChoiceSet: Boolean;
    FChoiceOld: array[0..2] of Byte;
    { The disks in the drives, not owned; nil = empty. Index 0 is the
      upper drive ($00), 1 the lower ($80); a Lisa 2 has only the lower. }
    Drives: array[0..1] of TSonyImage;
    { The Twiggy ROM id at $18 ($40 for 341-0138-D/E, $52 for -F). }
    TwiggyRomId: Byte;
    { The Sony controller's ROM id at $18 [C, RM248.S SETTYPE, LIBHW
      DRIVERS, OS STARTUP iomodel; LisaFAQ 3.14.5]: $A8 is a Lisa 2/5's
      I/O board (341-0290-B, bit 5: VIAs on the slow E clock; the OS
      calls it "LisaLite"), $88 a Lisa 2/10's or a Macintosh XL's
      (341-0281-D, bits 5 and 6 clear: fast VIA timers and the internal
      hard disk, SYSTYPE 3). Set it before Reset. }
    SonyRomId: Byte;
    { A double-sided 800K Sony drive, as Sun Remarketing's upgrade fitted:
      ChkDrv finds two heads, so the ROM takes side 1. Set it before Reset. }
    DoubleSided: Boolean;
    OnEject: TEjectEvent;
    { What the controller is doing, and E clocks until it is done. }
    State: TFdcState;
    Countdown: Integer;
    { lisarun --floppy-timing drive: commands take as long as on the
      drive (see E_PER_MS); off, a fixed short time. }
    Timing: Boolean;
    { E clocks since the last command, for turning the motor off. }
    IdleTicks: QWord;
    TimedMs: QWord;                 { drive time spent, ms (Timing) }
    { Statistics for the runner. }
    Commands, DiskReads, DiskWrites: LongWord;
    Ticks: QWord;                   { E clocks since power-on }
    { The I/O ROM image when one was loaded (LoadIoRom), else empty. }
    IoRom: TBytes;
    { Loads the controller's ROM (4096 bytes at 6504 $1000-$1FFF):
      checks its size and reset vector, finds the shared-RAM defaults
      the ROM copies to $10 at reset (its LDA table,X / STA $10,X loop)
      and takes them, the ROM id among them, from the ROM rather than
      from the built-in tables; the 6504 core then reads the ROM, so
      6504 code handed to the controller sees the real ROM's tables.
      False with Error set if the image is not a usable I/O ROM; the
      built-in tables stay. Call before Reset, after Twiggy is set. }
    function LoadIoRom(const Image: TBytes; out Error: string): Boolean;
  public
    Log: Boolean;                   { print each command on stderr }
    constructor Create;
    destructor Destroy; override;
    { The parameter memory as a battery that has run down leaves it:
      every byte $FF, which fails the checksums, so the boot ROM, the OS
      or MacWorks put in their defaults. }
    procedure SyncState(S: TStateIO);
    procedure RunDownParamMem;
    { Loads the parameter memory from a file saved by SaveParamMem; False
      if there is none. }
    function LoadParamMem(const Path: string): Boolean;
    procedure SaveParamMem(const Path: string);
    { The replacement boot ROM S's start-up choice, in the boot ROM's own
      bytes of parameter memory (6504 $B0-$B2: 'S', the device, its
      complement; roms/synth/boot.pas): 1 a floppy, 2 the hard disk, 3
      the Lisa 1's upper Twiggy; 0 clears it (the ROM's own order): it
      puts back the bytes the forcing wrote over, or clears a forcing a
      parameter memory file kept from before this was fixed. SaveParamMem
      saves the bytes as they were before the forcing. }
    procedure SetRomBootChoice(Device: Byte);
    { Cold start of the 6504 (LOOP.Text Restart), then a DIP check. }
    procedure Reset;
    { Drive -1 is the default drive: the Sony drive on a Lisa 2, the upper
      drive on a Lisa 1. }
    procedure InsertDisk(ADisk: TSonyImage; Drive: Integer = -1);
    { The eject button of a Lisa 1 Twiggy drive (0 upper, 1 lower): sets
      the drive's button bit in IST if its interrupts are enabled; the OS
      then puts the disk's files away and ejects it [C, OS source-twiggy
      TWIG_INT: top_button/bot_button set eject_pending]. The Sony drive
      has no button [C, OS SOURCE-SONY: "SONY has no button"]: False. }
    function PressButton(Drive: Integer): Boolean;
    { Takes the disk out of a drive without the Lisa asking, as a paper
      clip in a Sony drive's eject hole does: the drive reads empty from
      then on. OnEject is called first. False if the drive was empty. }
    function ForceEject(Drive: Integer): Boolean;
    { The default drive's disk. }
    property Disk: TSonyImage read GetDisk write SetDisk;
    { The Lisa 1 controller with two Twiggy drives. Setting it resets the
      controller. }
    { Where the controller's ROM keeps the interrupt mask. }
    property ImskAddr: Integer read FImsk;
    property Twiggy: Boolean read FTwiggy write SetTwiggy;
    function DefaultDrive: Integer;
    { One E clock. }
    procedure Tick;
    { 68000 side: Offset is Phys - FDC_BASE. Even bytes are not connected. }
    function Read(Offset: LongWord): Byte;
    procedure Write(Offset: LongWord; Value: Byte);
    { The controller's interrupt request, on the keyboard VIA's PB4. }
    function Fdir: Boolean; inline;
    { Called 6504 code has shut the 68000 out of the RAM (the DIS line: an
      access then ends in a bus timeout [C: hardware manual Sep 1982, 6.2.2;
      the burn-in diagnostics test it]). The ROM does so while it reads or
      writes a sector; that is not modelled. }
    function KeepsRam: Boolean; inline;
    { DSKDIAG: high when the controller is listening, low while busy and
      while it looks at the drive's switch. }
    function DiskDiag: Boolean; inline;
  private
    Iiob: array[0..7] of Byte;      { internal copy of the IOB }
    { The ROM's subroutines of the same names: recompute the interrupt lines,
      look at the disk switches, take a command, end a disk command. }
    procedure UpdInt;
    procedure CheckDip;
    procedure StartCommand;
    procedure FinishDiskCommand;
    { Checks a command's parameters; 0 or an error code. }
    function Validate(Tests: Byte): Integer;
    { Where the command's sector is in the image, and how long it takes to
      reach on a real drive. }
    function CurrentBlock: Integer;
    function DriveTicks: Integer;
    function SectorsOn(Track: Integer): Integer;
    function CmdDrive: Integer;      { index of the IIOB's drive }
    function DoneBit: Byte;          { its command-done IST bit }
  end;

implementation

const
  { shared parameter defaults (TABLES.Text, ShareRom) }
  ShareRom: array[0..12] of Byte =
    ($D5, $C0, $A7, $89, $64, $1E, $04, $09, $88, $64, $02, 130, $4F);
  { The Lisa 1 ROM's table, copied to $10-$1D at reset (341-0138-D at
    $1111, LDA $1111,X / STA $10,X with X from 13 down to 0); byte 8 is
    the ROM id. }
  TwiggyShareRom: array[0..13] of Byte =
    ($00, $04, $00, $A0, $50, $1E, $02, $08, $40, $64, $01, $02, $48, $5A);

  { Validate bits (TABLES.Text TestTbl/TestGoB) }
  TT_DRIVE = $01; TT_SIDE = $02; TT_SECTOR = $04; TT_TRACK = $08;
  TT_MASK = $10;  TT_CONFIRM = $20; TT_WPROT = $40; TT_FMTVFY = $80;

  { The checks each disk command needs, by command number. }
  RwtsTests: array[0..9] of Byte = (
    TT_DRIVE or TT_SIDE or TT_SECTOR or TT_TRACK,                       { read }
    TT_DRIVE or TT_SIDE or TT_SECTOR or TT_TRACK or TT_WPROT,           { write }
    TT_DRIVE,                                                           { unclamp }
    TT_DRIVE or TT_SIDE or TT_TRACK or TT_CONFIRM or TT_WPROT or TT_FMTVFY, { format }
    TT_DRIVE or TT_SIDE or TT_TRACK or TT_FMTVFY,                       { verify }
    TT_DRIVE or TT_SIDE or TT_TRACK or TT_FMTVFY or TT_WPROT,           { format track }
    TT_DRIVE or TT_SIDE or TT_TRACK,                                    { verify track }
    TT_DRIVE or TT_SIDE or TT_SECTOR or TT_TRACK,                       { read, no checksum }
    TT_DRIVE or TT_SIDE or TT_SECTOR or TT_TRACK or TT_WPROT,           { write, no checksum }
    0);                                                                 { clamp }

  { The last track of a side (80 tracks from 0). }
  MAX_TRACK = 79;

{ The Sony disk's speed zone: 0 for tracks 0-15 up to 4 for 64-79. }
function TrackClass(Track: Integer): Integer;
begin
  if Track > MAX_TRACK then Track := MAX_TRACK;
  Result := Track div 16;
end;

constructor TFloppyController.Create;
begin
  inherited Create;
  TwiggyRomId := TW_ROM_ID;
  SonyRomId := SONY_ROM_ID_2_10;
  Reset;
end;

{ The parameter memory is part of the shared RAM. }
procedure TFloppyController.RunDownParamMem;
begin
  FillChar(Ram[PARAM_LO], PARAM_HI - PARAM_LO + 1, $FF);
  FChoiceSet := False;
end;

function TFloppyController.LoadParamMem(const Path: string): Boolean;
var f: File; n: Integer;
begin
  Result := False;
  if not FileExists(Path) then Exit;
  AssignFile(f, Path);
  System.Reset(f, 1);
  try
    { A file of another size is not a parameter memory. }
    if FileSize(f) <> PARAM_HI - PARAM_LO + 1 then Exit;
    BlockRead(f, Ram[PARAM_LO], PARAM_HI - PARAM_LO + 1, n);
    FChoiceSet := False;
    Result := n = PARAM_HI - PARAM_LO + 1;
  finally
    CloseFile(f);
  end;
end;

procedure TFloppyController.SetRomBootChoice(Device: Byte);
var i: Integer;
begin
  { Turning the forcing off: put the old bytes back, or remove a forcing
    recognised by its three bytes. }
  if Device = 0 then
  begin
    if FChoiceSet then
    begin
      for i := 0 to 2 do Ram[PARAM_LO + i] := FChoiceOld[i];
      FChoiceSet := False;
    end
    else if (Ram[PARAM_LO] = Ord('S')) and (Ram[PARAM_LO + 1] in [1..3]) and
      (Ram[PARAM_LO + 2] = Byte(not Ram[PARAM_LO + 1])) then
    begin
      Ram[PARAM_LO] := 0; Ram[PARAM_LO + 1] := 0; Ram[PARAM_LO + 2] := 0;
    end;
  end
  else
  begin
    { Remember what was there, once, then write the forcing. }
    if not FChoiceSet then
      for i := 0 to 2 do FChoiceOld[i] := Ram[PARAM_LO + i];
    FChoiceSet := True;
    Ram[PARAM_LO] := Ord('S');
    Ram[PARAM_LO + 1] := Device;
    Ram[PARAM_LO + 2] := not Device;
  end;
end;

procedure TFloppyController.SaveParamMem(const Path: string);
var f: File; b: array[PARAM_LO..PARAM_HI] of Byte; i: Integer;
begin
  Move(Ram[PARAM_LO], b[PARAM_LO], PARAM_HI - PARAM_LO + 1);
  { Work on a copy, so that the running Lisa keeps the forcing. }
  { the forcing's bytes, unless something has written there since }
  if FChoiceSet and (b[PARAM_LO] = Ord('S')) and (b[PARAM_LO + 1] in [1..3]) and
    (b[PARAM_LO + 2] = Byte(not b[PARAM_LO + 1])) then
    for i := 0 to 2 do b[PARAM_LO + i] := FChoiceOld[i];
  AssignFile(f, Path);
  Rewrite(f, 1);
  BlockWrite(f, b, PARAM_HI - PARAM_LO + 1);
  CloseFile(f);
end;

destructor TFloppyController.Destroy;
begin
  Cpu.Free;
  inherited Destroy;
end;

{ The Twiggy and the Sony ROM keep these variables in different places. }
procedure TFloppyController.PlaceBytes;
begin
  if FTwiggy then
  begin
    FImsk := TW_IMSK; FOkToGo := TW_OKTOGO; FAlive := TW_ALIVE;
  end
  else
  begin
    FImsk := ST_IMSK; FOkToGo := ST_OKTOGO; FAlive := ST_ALIVE;
  end;
end;

{ What the ROM does at a cold start: clear the RAM except the parameter
  memory, copy the defaults into the shared area, and look for disks. }
procedure TFloppyController.Reset;
var i: Integer; pm: array[PARAM_LO..PARAM_HI] of Byte;
begin
  { The parameter memory is kept by the battery: a restart of the 6504
    leaves it as it was. }
  Move(Ram[PARAM_LO], pm[PARAM_LO], SizeOf(pm));
  FillChar(Ram, SizeOf(Ram), 0);
  Move(pm[PARAM_LO], Ram[PARAM_LO], SizeOf(pm));
  FillChar(Iiob, SizeOf(Iiob), 0);
  PlaceBytes;
  if FTwiggy then
  begin
    for i := 0 to High(TwiggyShareRom) do Ram[SHARE_RAM + i] := TwiggyShareRom[i];
    if FShareFromRom then
      for i := 0 to High(TwiggyShareRom) do Ram[SHARE_RAM + i] := IoRom[FShareAt + i]
    else Ram[ROM_ID] := TwiggyRomId;
    Ram[TW_STST] := 0;                  { self-test passed }
  end
  else
  begin
    for i := 0 to High(ShareRom) do Ram[SHARE_RAM + i] := ShareRom[i];
    if FShareFromRom then
      for i := 0 to High(ShareRom) do Ram[SHARE_RAM + i] := IoRom[FShareAt + i]
    else Ram[ROM_ID] := SonyRomId;
    { [S] ChkDrv: a Lisa 2/5's single-sided 400K Sony, or the double-sided
      800K drive. }
    if DoubleSided then Ram[IOB_NOSIDES] := 2 else Ram[IOB_NOSIDES] := 1;
    Ram[ST_DRVCONN] := $FF;
  end;
  State := fsIdle;
  Countdown := 0;
  CheckDip;
end;

procedure TFloppyController.SetTwiggy(Value: Boolean);
begin
  FTwiggy := Value;
  Reset;
end;

function TFloppyController.DefaultDrive: Integer;
begin
  if FTwiggy then Result := 0 else Result := 1;
end;

function TFloppyController.GetDisk: TSonyImage;
begin
  Result := Drives[DefaultDrive];
end;

procedure TFloppyController.SetDisk(ADisk: TSonyImage);
begin
  Drives[DefaultDrive] := ADisk;
end;

procedure TFloppyController.InsertDisk(ADisk: TSonyImage; Drive: Integer);
begin
  { Only a Lisa 1 has a choice of drives. }
  if (Drive < 0) or (Drive > 1) or not FTwiggy then Drive := DefaultDrive;
  Drives[Drive] := ADisk;
  CheckDip;
end;

{ The button only sets an interrupt bit; the software does the ejecting. }
function TFloppyController.PressButton(Drive: Integer): Boolean;
const BtnBit: array[0..1] of Byte = ($02, $20);
      MaskBit: array[0..1] of Byte = ($08, $80);
begin
  Result := False;
  if not FTwiggy then Exit;
  if (Drive < 0) or (Drive > 1) then Drive := DefaultDrive;
  if Drives[Drive] = nil then Exit;
  if (Ram[FImsk] and MaskBit[Drive]) <> 0 then
  begin
    Ram[ST_IST] := Ram[ST_IST] or BtnBit[Drive];
    UpdInt;
  end;
  Result := True;
end;

{ The machine saves the image from OnEject. }
function TFloppyController.ForceEject(Drive: Integer): Boolean;
begin
  if (Drive < 0) or (Drive > 1) or not FTwiggy then Drive := DefaultDrive;
  Result := Drives[Drive] <> nil;
  if not Result then Exit;
  if Assigned(OnEject) then OnEject(Drive, Drives[Drive]);
  Drives[Drive] := nil;
  CheckDip;
end;

{ GetDIP (LOOP.Text): a disk in place that is not yet clamped is clamped,
  and if the drive is enabled for interrupts its disk-inserted IST bit is
  set (4 for the lower drive, 0 for the upper). A drive with no disk reads
  unclamped. On a Lisa 2 only the lower drive exists; its state is at
  $20. On a Lisa 1 the drives' states are at $25 and $27. }
procedure TFloppyController.CheckDip;
const InBit: array[0..1] of Byte = ($01, $10);
      MaskBit: array[0..1] of Byte = ($08, $80);
      InAddr: array[0..1] of Integer = (TW_D0IN, TW_D1IN);
var d, first, addr: Integer;
begin
  { A Lisa 2 has only the lower drive (index 1). }
  if FTwiggy then first := 0 else first := 1;
  for d := first to 1 do
  begin
    if FTwiggy then addr := InAddr[d] else addr := ST_CLAMPED;
    { No disk: unclamped. A disk not yet clamped: clamp it, and report it if
      the drive's interrupts are on. }
    if Drives[d] = nil then Ram[addr] := 0
    else if Ram[addr] = 0 then
    begin
      Ram[addr] := $FF;
      Ram[ST_CURTRACK] := 0;
      if (Ram[FImsk] and MaskBit[d]) <> 0 then Ram[ST_IST] := Ram[ST_IST] or InBit[d];
    end;
  end;
  UpdInt;
end;

{ UpdInt (LOOP.Text): bit 7 is set when any of bits 4-6 is (bit 3 for
  bits 0-2, the upper drive), and FDIR follows those two AND IMSK,
  remembered in OKTOGO. A Sony ROM told to clear bits 4-6 but not 7
  leaves bit 7 set in IST though FDIR drops; a Twiggy ROM clears it
  [seen by running both ROMs; the burn-in diagnostics' shared-RAM test
  clears with mask $77 and needs FDIR to drop]. }
procedure TFloppyController.UpdInt;
var sum: Byte;
begin
  sum := 0;
  if (Ram[ST_IST] and $70) <> 0 then sum := sum or $80;
  if (Ram[ST_IST] and $07) <> 0 then sum := sum or $08;
  if FTwiggy then Ram[ST_IST] := Ram[ST_IST] and $77;
  Ram[ST_IST] := Ram[ST_IST] or sum;
  Ram[FOkToGo] := sum and Ram[FImsk];
end;

{ While called code runs, the line is whatever that code last set. }
function TFloppyController.Fdir: Boolean;
begin
  if State = fsCalled then Result := FFdirLatch
  else Result := (Ram[FOkToGo] and $88) <> 0;
end;

function TFloppyController.KeepsRam: Boolean;
begin
  Result := (State = fsCalled) and FRamLatch;
end;

{ The drive byte is $00 for the upper drive, $80 for the lower. }
function TFloppyController.CmdDrive: Integer;
begin
  if FTwiggy and (Iiob[IOB_DRIVE] = $00) then Result := 0 else Result := 1;
end;

{ Command done is IST bit 2 for the upper drive, bit 6 for the lower. }
function TFloppyController.DoneBit: Byte;
begin
  if CmdDrive = 0 then Result := $04 else Result := $40;
end;

function TFloppyController.DiskDiag: Boolean;
begin
  case State of
    fsBusy: Result := False;
    fsCalled: Result := FDiagLatch;
    fsIdle:
      if FTwiggy then Result := Ticks mod SCAN_PERIOD_E >= SCAN_LOW_TWIGGY_E
      else Result := Ticks mod SCAN_PERIOD_E >= SCAN_LOW_E;
  else
    Result := True;
  end;
end;

{ The 68000 sees the RAM on odd addresses only. }
function TFloppyController.Read(Offset: LongWord): Byte;
begin
  if (Offset and 1) = 0 then Exit(0);     { [S] even bytes: not connected }
  Result := Ram[(Offset shr 1) and (FDC_RAM_SIZE - 1)];
end;

procedure TFloppyController.Write(Offset: LongWord; Value: Byte);
begin
  if (Offset and 1) = 0 then Exit;
  Ram[(Offset shr 1) and (FDC_RAM_SIZE - 1)] := Value;
end;

{ One E clock of the controller. }
procedure TFloppyController.Tick;
begin
  Inc(Ticks);
  case State of
    { Idle: a byte of $80 or more in the go byte starts a command. Otherwise
      keep the "alive" counter going, and the motor's timer. }
    fsIdle:
      if Ram[IOB_GOBYTE] >= $80 then
      begin
        State := fsAccepting;
        Countdown := FDC_ACCEPT_TICKS;
        IdleTicks := 0;
      end
      else
      begin
        Inc(Ram[FAlive]);
        { the ROM's loop turns the motor off after MAXDDLY x 2/3 s }
        if Timing and (Ram[ST_MOTORON] <> 0) then
        begin
          Inc(IdleTicks);
          if IdleTicks >= QWord(Ram[SHARE_RAM + SH_MAXDDLY]) * 667 * E_PER_MS then
          begin
            Ram[ST_MOTORON] := 0;
            IdleTicks := 0;
          end;
        end;
      end;
    fsAccepting:
      begin
        Dec(Countdown);
        if Countdown <= 0 then StartCommand;
      end;
    fsBusy:
      begin
        Dec(Countdown);
        if Countdown <= 0 then FinishDiskCommand;
      end;
    { WaitRom (WAITROM.Text): wait for $69 then $96 in the go byte, then
      restart. }
    { Two bytes in the right order restart the controller; anything else
      starts the wait again. }
    fsWaitRom: if Ram[IOB_GOBYTE] = $69 then State := fsWaitRom69;
    fsWaitRom69:
      if Ram[IOB_GOBYTE] = $96 then Reset
      else if Ram[IOB_GOBYTE] <> $69 then State := fsWaitRom;
    fsDead: ;
    { The 6504 runs at 2 MHz, 4 cycles an E clock. }
    fsCalled:
      begin
        Inc(CpuBudget, 4);
        while Cpu.Running and (CpuBudget > 0) do
        begin
          Cpu.Cycles := 0;
          Cpu.StepOn;
          Dec(CpuBudget, Cpu.Cycles);
        end;
        if not Cpu.Running then CallEnded;
      end;
  end;
end;

{ Validate (CMD.Text), tests in the ROM's order: drive, side, sector,
  track, mask, confirmation, write protection, format parameters. Returns
  0 or an error code. }
function TFloppyController.Validate(Tests: Byte): Integer;
var spt: Integer;
begin
  if (Tests and TT_DRIVE) <> 0 then
    if FTwiggy then
    begin
      { [S] the Sony ROM's checks, per drive }
      if not (Iiob[IOB_DRIVE] in [$00, $80]) or (Drives[CmdDrive] = nil) then Exit(GERR_CLAMP);
      if (Ram[FImsk] and ($08 shl (4 * CmdDrive))) = 0 then Exit(GERR_ENABLE);
    end
    else
    begin
      if (Iiob[IOB_DRIVE] <> $80) or (Ram[ST_CLAMPED] = 0) then Exit(GERR_CLAMP);
      if (Ram[FImsk] and $80) = 0 then Exit(GERR_ENABLE);
    end;
  { Side 1 only exists on a two-sided drive. }
  if (Tests and TT_SIDE) <> 0 then
    if FTwiggy then
    begin
      if Iiob[IOB_SIDE] > 1 then Exit(GERR_SIDE);
    end
    else if (Iiob[IOB_SIDE] <> 0) and
       ((Iiob[IOB_SIDE] <> 1) or (Ram[IOB_NOSIDES] <> 2)) then Exit(GERR_SIDE);
  { The number of sectors depends on the track. }
  if (Tests and TT_SECTOR) <> 0 then
  begin
    if FTwiggy then spt := TwiggySectorsPerTrack(Iiob[IOB_TRACK])
    else spt := 12 - TrackClass(Iiob[IOB_TRACK]);
    if Iiob[IOB_SECTOR] >= spt then Exit(GERR_SECTOR);
  end;
  if (Tests and TT_TRACK) <> 0 then
    if FTwiggy then
    begin
      if Iiob[IOB_TRACK] > TW_MAX_TRACK then Exit(GERR_TRACK);
    end
    else if Iiob[IOB_TRACK] > MAX_TRACK then Exit(GERR_TRACK);
  if (Tests and TT_CONFIRM) <> 0 then
  begin
    { ValidCF increments the IOB byte: $FF becomes 0 }
    Ram[IOB_CONFIRM] := Byte(Ram[IOB_CONFIRM] + 1);
    if Ram[IOB_CONFIRM] <> 0 then Exit(GERR_FMTPARM);
  end;
  { TT_WPROT: a write-protected image (its file read-only, or the window's
    write-protect switch) [C, RM248.E WRPERR 20 in the new firmware's
    error codes]. }
  if (Tests and TT_WPROT) <> 0 then
    if (Drives[CmdDrive] <> nil) and Drives[CmdDrive].WriteProtected then Exit(SERR_WRPROT);
  if (Tests and TT_FMTVFY) <> 0 then
    if (Iiob[IOB_TRACK] or Iiob[IOB_SIDE]) <> 0 then Exit(GERR_FMTPARM);
  Result := 0;
end;

{ Build the core and connect it to the shared RAM and the callbacks. }
procedure TFloppyController.NeedCpu;
begin
  if Cpu <> nil then Exit;
  Cpu := TCpu6504.Create;
  Cpu.Ram := @Ram[0];
  Cpu.RamSize := FDC_RAM_SIZE;
  Cpu.Rom := @Rom6504;
  Cpu.Latch := @Latch6504;
  if Length(IoRom) > 0 then Cpu.RomImage := @IoRom[0];
  { Where the controller ROMs have the stack when they jump to a called
    routine, seen by running 341-0138-D, -E and -F (Twiggy) and 341-0290-B
    (Sony) on cpu6504; 341-0281-D did not get as far as the jump with no
    drive behind it and is taken to be like the other Sony ROM. It
    matters: LisaTest 1.0's shared-RAM test puts a routine at $01F4-$01FF,
    which a stack starting at $01FF overwrites. }
  if FTwiggy then Cpu.CallS := $7C else Cpu.CallS := $CB;
end;

{ Cmd and Rwts (CMD.Text). The IOB is copied to the internal IOB and the go
  byte cleared when the command is taken; disk commands then keep the
  controller busy and end with IST bit 6 (Rwts5). }
{ Call (go byte $84, CMD.Text): the ROM parks the heads, turns the motor
  off and jumps to the address in the IOB's command and drive bytes. $1FFB
  is the jump to the restart code (HIMEM.Text). Code in the RAM is run by
  the 6504 core (cpu6504.pas), with the ROM routines it calls done here
  (Rom6504). }
procedure TFloppyController.CallRoutine(Addr: Word);
{ The log shows the first 16 bytes of the code. }
var i: Integer; line: string;
begin
  Ram[ST_MOTORON] := 0;
  if Log then
  begin
    line := Format('fdc: call %.4x:', [Addr]);
    if Addr < FDC_RAM_SIZE then
      for i := 0 to 15 do
        line := line + Format(' %.2x', [Ram[(Addr + i) and (FDC_RAM_SIZE - 1)]]);
    WriteLn(StdErr, line);
  end;
  if Addr = $1FFB then
  begin
    Reset;
    Exit;
  end;
  NeedCpu;
  { The lines start as the ROM leaves them when it jumps. }
  FDiagLatch := True;
  FRamLatch := False;
  CpuBudget := 0;
  FFdirLatch := (Ram[FOkToGo] and $88) <> 0;
  Cpu.Steps := 0;
  Cpu.Call(Addr);
  if Cpu.Running then State := fsCalled
  else CallEnded;
end;

{ The called code returned, or ran into something that is not modelled. }
procedure TFloppyController.CallEnded;
begin
  State := fsIdle;
  if Cpu.Error <> '' then
    WriteLn(StdErr, 'fdc: call: ', Cpu.Error)
  else if Log then
    WriteLn(StdErr, Format('fdc: call returned after %d instructions; A=%.2x X=%.2x Y=%.2x P=%.2x',
      [Cpu.Steps, Cpu.A, Cpu.X, Cpu.Y, Cpu.P]));
end;

{ The output latches that go to the 68000's side: 4 is DIS, 6 is DSKDIAG and 7
  FDIR, seen by running the controller ROMs (see SCAN_PERIOD_E): a disk
  command's end raises 7, the clear IST command drops it, 6 is low while
  the controller is busy. }
procedure TFloppyController.Latch6504(Latch: Integer; High: Boolean);
begin
  if Latch = 4 then FRamLatch := High
  else if Latch = 6 then FDiagLatch := High
  else if Latch = 7 then FFdirLatch := High;
end;

{ The ROM 88 routines that code run by Call may use, at their ROM 88
  (341-0281-D) addresses, found by disassembling the ROM against the
  sources (Interface.Text), and at their ROM A8 (341-0290-B) addresses
  on a Lisa 2/5. }
function TFloppyController.Rom6504(C: TCpu6504; Addr: Word): Boolean;
begin
  Result := True;
  { ReadWp: carry set if the disk is not write-protected. Images are
    never write-protected here. ROM 88 has it at $1302; ROM A8 (the Lisa
    2/5's 341-0290-B) at $1320, the same code with the IWM at $04xx, not
    $08xx (JSR SELECT; LDA $0402/$0404/$040D; LDA $040E; ASL; RTS) [C:
    both ROM dumps]. MacWorks XL calls it on a 2/5. }
  if ((Addr = $1302) and (SonyRomId <> SONY_ROM_ID_2_5)) or
     ((Addr = $1320) and (SonyRomId = SONY_ROM_ID_2_5)) then
    C.SetCarry(True)
  else
    Result := False;
end;

{ Take the command: copy the IOB, which the 68000 may change from now on, and
  act on the go byte. }
procedure TFloppyController.StartCommand;
var go, cmd: Byte; err: Integer;
begin
  Move(Ram[0], Iiob[0], SizeOf(Iiob));
  Move(Iiob[0], Ram[TW_IIOB], SizeOf(Iiob));
  go := Iiob[IOB_GOBYTE];
  Inc(Commands);
  if Log then
    WriteLn(StdErr, Format('fdc: tick %d go %.2x cmd %.2x drive %.2x side %d sector %d track %d',
      [Ticks, go, Iiob[1], Iiob[2], Iiob[3], Iiob[4], Iiob[5]]));
  State := fsIdle;
  err := 0;
  case go of
    $80: ;                                            { handshake }
    { A disk command: check it, then either fail at once or be busy for the
      time it takes. }
    $81:
      begin
        cmd := Iiob[IOB_COMMAND];
        if Ram[FOkToGo] <> 0 then err := GERR_INTR
        else if cmd > 9 then err := GERR_CMD
        else err := Validate(RwtsTests[cmd]);
        Ram[IOB_ERRSTAT] := err;
        Ram[IOB_GOBYTE] := 0;
        if err <> 0 then
        begin
          Ram[ST_IST] := Ram[ST_IST] or DoneBit;
          UpdInt;
        end
        else
        begin
          State := fsBusy;
          if Timing then Countdown := DriveTicks
          else Countdown := FDC_DISK_TICKS;
        end;
        Exit;
      end;
    $83:                                              { seek }
      begin
        err := Validate(TT_DRIVE or TT_SIDE or TT_TRACK);
        if err = 0 then
        begin
          Ram[ST_CURTRACK] := Iiob[IOB_TRACK];
          Ram[ST_CURCLASS] := TrackClass(Iiob[IOB_TRACK]);
        end;
      end;
    { $84: the address is in the command and drive bytes, low byte first. }
    $84:                                              { call }
      begin
        Ram[IOB_ERRSTAT] := 0;
        Ram[IOB_GOBYTE] := 0;
        CallRoutine(Iiob[1] or (Word(Iiob[2]) shl 8));
        Exit;
      end;
    { $85 clears interrupt bits, $86 enables a drive's interrupts, $87
      disables them. }
    $85: begin Ram[ST_IST] := Ram[ST_IST] and not Iiob[IOB_COMMAND]; UpdInt; end;
    $86: begin Ram[FImsk] := Ram[FImsk] or Iiob[IOB_COMMAND]; CheckDip; end;
    $87: begin Ram[FImsk] := Ram[FImsk] and not Iiob[IOB_COMMAND]; UpdInt; end;
    $88, $89:                    { wait in ROM; drop dead (loops forever) }
      begin
        Ram[IOB_ERRSTAT] := 0;
        Ram[IOB_GOBYTE] := 0;
        if go = $88 then State := fsWaitRom else State := fsDead;
        Exit;
      end;
  else
    err := GERR_CMD;
  end;
  { The commands that finish at once report here. }
  Ram[IOB_ERRSTAT] := err;
  Ram[IOB_GOBYTE] := 0;
end;

{ Sectors on a track, for either kind of disk. }
function TFloppyController.SectorsOn(Track: Integer): Integer;
begin
  if FTwiggy then Result := TwiggySectorsPerTrack(Track)
  else Result := 12 - TrackClass(Track);
end;

{ How long the disk command in Iiob takes on the drive, in E clocks:
  motor, seek and settling, then the wait for the sector to come round
  and its passing under the head (see E_PER_MS). Turns the motor on. }
function TFloppyController.DriveTicks: Integer;
var t, cur, steps, spt, slot, half, sec, s: Integer; e, rev, at: QWord;
begin
  e := 0;
  { Start from where the head is now. }
  t := Iiob[IOB_TRACK];
  cur := Ram[ST_CURTRACK];
  { The motor is off: starting it takes MONDLY x 5 ms. }
  if Ram[ST_MOTORON] = 0 then
  begin
    Inc(e, QWord(Ram[SHARE_RAM + SH_MONDLY]) * 5 * E_PER_MS);
    Ram[ST_MOTORON] := $FF;
  end;
  { Move the head: a time per step, then time to settle, longer if the new
    track turns at another speed. }
  if t <> cur then
  begin
    steps := Abs(t - cur);
    Inc(e, QWord(steps) * Ram[SHARE_RAM + SH_STPDLY] * E_PER_MS div 10);
    if SectorsOn(t) <> SectorsOn(cur) then
      Inc(e, QWord(Ram[SHARE_RAM + SH_SCDLY]) * 5 * E_PER_MS)
    else
      Inc(e, QWord(Ram[SHARE_RAM + SH_HEADELAY]) * 5 * E_PER_MS);
  end;
  if FTwiggy then sec := TWIGGY_SECTOR_E else sec := SONY_SECTOR_E;
  case Iiob[IOB_COMMAND] of
    { Where the disk is by then, and how far it is to the sector's place in
      the 2:1 interleave. }
    0, 1, 7, 8:                     { a sector: wait for it, then read it }
      begin
        spt := SectorsOn(t);
        rev := QWord(spt) * sec;
        s := Iiob[IOB_SECTOR];
        half := (spt + 1) div 2;
        if s < half then slot := 2 * s else slot := 2 * (s - half) + 1;
        at := (Ticks + e) mod rev;
        Inc(e, (QWord(slot) * sec + rev - at) mod rev + QWord(sec));
      end;
    3, 4:                           { a whole disk: a turn a track a side }
      for s := 0 to 79 do
        if (not FTwiggy and (s <= MAX_TRACK)) or (FTwiggy and (s <= TW_MAX_TRACK)) then
          Inc(e, QWord(SectorsOn(s)) * sec * 2 + 13 * E_PER_MS);
    5, 6: Inc(e, QWord(SectorsOn(t)) * sec * 2);
    2: Inc(e, 750 * E_PER_MS);      { eject: 3/4 s (ROM 88 UnClamp) }
  end;
  { Statistics, and a limit to fit the counter. }
  Inc(TimedMs, e div E_PER_MS);
  if e > High(Integer) then Result := High(Integer) else Result := e;
end;

function TFloppyController.CurrentBlock: Integer;
var d: TSonyImage;
begin
  d := Drives[CmdDrive];
  if d = nil then Exit(-1);
  Result := d.BlockAt(Iiob[IOB_SIDE], Iiob[IOB_TRACK], Iiob[IOB_SECTOR]);
end;

{ The disk command's time is up: do the work on the image, set the status and
  raise the interrupt. }
procedure TFloppyController.FinishDiskCommand;
var block, i, t, d, maxTrack, spt: Integer; buf: array[0..BYTES_PER_SECTOR - 1] of Byte;
    tag: array[0..TAG_BYTES - 1] of Byte; err: Integer; img: TSonyImage;
begin
  err := 0;
  d := CmdDrive;
  img := Drives[d];
  case Iiob[IOB_COMMAND] of
    { The sector's tag and data go into the shared RAM. }
    0, 7:                                             { read }
      begin
        block := CurrentBlock;
        if (block < 0) or not img.ReadBlock(block, buf) then err := SERR_READ
        else
        begin
          img.ReadTag(block, tag);
          Move(tag[0], Ram[BUF_TAG], TAG_BYTES);
          Move(buf[0], Ram[BUF_DATA], BYTES_PER_SECTOR);
          Ram[IOB_DISKID] := 1;                       { a Lisa disk }
          Inc(DiskReads);
        end;
      end;
    { And the other way round for a write. }
    1, 8:                                             { write }
      begin
        block := CurrentBlock;
        Move(Ram[BUF_TAG], tag[0], TAG_BYTES);
        Move(Ram[BUF_DATA], buf[0], BYTES_PER_SECTOR);
        if (block < 0) or not img.WriteBlock(block, buf, tag) then err := SERR_WRITE
        else Inc(DiskWrites);
      end;
    2:                                                { unclamp: disk ejected }
      { The disk is gone for good only once OnEject has seen it. }
      begin
        if FTwiggy then
        begin
          if d = 0 then Ram[TW_D0IN] := 0 else Ram[TW_D1IN] := 0;
        end
        else Ram[ST_CLAMPED] := 0;
        if (img <> nil) and Assigned(OnEject) then OnEject(d, img);
        Drives[d] := nil;
      end;
    { Formatting fills the tracks with empty sectors. }
    3, 5:                                             { format, format track }
      if img <> nil then
      begin
        FillChar(buf, SizeOf(buf), 0);
        FillChar(tag, SizeOf(tag), 0);
        if FTwiggy then maxTrack := TW_MAX_TRACK else maxTrack := MAX_TRACK;
        for t := 0 to maxTrack do
          if (Iiob[IOB_COMMAND] = 3) or (t = Iiob[IOB_TRACK]) then
          begin
            if FTwiggy then spt := TwiggySectorsPerTrack(t) else spt := 12 - TrackClass(t);
            for i := 0 to spt - 1 do
              { A whole disk: both sides of a double-sided Sony; a Twiggy is
                always two-sided, and the OS formats it with one command at
                head 0, cylinder 0 [C, OS source-twiggy format1_st]. }
              if (Iiob[IOB_COMMAND] = 3) and (FTwiggy or (Ram[IOB_NOSIDES] = 2)) then
              begin
                img.WriteBlock(img.BlockAt(0, t, i), buf, tag);
                img.WriteBlock(img.BlockAt(1, t, i), buf, tag);
              end
              else img.WriteBlock(img.BlockAt(Iiob[IOB_SIDE], t, i), buf, tag);
          end;
      end;
    4, 6: ;                                           { verify: always good }
    9:                                                { clamp }
      if img <> nil then
      begin
        if not FTwiggy then Ram[ST_CLAMPED] := $FF
        else if d = 0 then Ram[TW_D0IN] := $FF
        else Ram[TW_D1IN] := $FF;
      end;
  end;
  { The head is now on the command's track. }
  if Iiob[IOB_COMMAND] in [0, 1, 7, 8] then
  begin
    Ram[ST_CURTRACK] := Iiob[IOB_TRACK];
    Ram[ST_CURCLASS] := TrackClass(Iiob[IOB_TRACK]);
  end;
  if err <> 0 then Ram[IOB_ERRSTAT] := err;
  if Log then
    WriteLn(StdErr, Format('fdc: tick %d done cmd %.2x drive %.2x error %d',
      [Ticks, Iiob[IOB_COMMAND], Iiob[IOB_DRIVE], err]));
  { Done: free for the next command, with the done bit set. }
  State := fsIdle;
  Ram[ST_IST] := Ram[ST_IST] or DoneBit;
  UpdInt;
end;


function TFloppyController.LoadIoRom(const Image: TBytes; out Error: string): Boolean;
var
  i, at, len, rv: Integer;
begin
  Result := False;
  Error := '';
  if Length(Image) <> 4096 then
  begin
    Error := Format('an I/O ROM is 4096 bytes, not %d', [Length(Image)]);
    Exit;
  end;
  { The 6504 reset vector at $1FFC [C, ROM 88 HIMEM: RstJmp; the
    vectors at $1FFA-$1FFF]. }
  { The vector is stored low byte first. }
  rv := Image[$FFC] or (Image[$FFD] shl 8);
  if (rv < $1000) or (rv > $1FFF) then
  begin
    Error := Format('its reset vector $%.4x is outside the ROM', [rv]);
    Exit;
  end;
  if FTwiggy then len := Length(TwiggyShareRom) else len := Length(ShareRom);
  { Restart: LDA table,X ($BD lo hi) / STA $10,X ($95 $10) [C, ROM 88
    LOOP Restart2; 341-0138-D/E at $1333, -F at $1332]. }
  at := -1;
  { Look for the two instructions that copy the table. }
  for i := 0 to Length(Image) - 5 do
    if (Image[i] = $BD) and (Image[i + 3] = $95) and (Image[i + 4] = SHARE_RAM) then
    begin
      at := (Image[i + 1] or (Image[i + 2] shl 8)) - $1000;
      Break;
    end;
  if (at < 0) or (at + len > Length(Image)) then
  begin
    Error := 'no shared-RAM table (the reset''s copy to $10) in it';
    Exit;
  end;
  { The id's high bit says which board: set on the Lisa 2's Sony
    boards ($88, $A8), clear on the Lisa 1's ($40, $52). }
  { Refuse a ROM made for the other kind of controller. }
  if ((Image[at + ROM_ID - SHARE_RAM] and $80) <> 0) = FTwiggy then
  begin
    if FTwiggy then Error := Format('ROM id $%.2x is a Lisa 2 Sony ROM, not a Twiggy one', [Image[at + ROM_ID - SHARE_RAM]])
    else Error := Format('ROM id $%.2x is a Lisa 1 Twiggy ROM, not a Sony one', [Image[at + ROM_ID - SHARE_RAM]]);
    Exit;
  end;
  { Everything fits: keep the image and take its id. }
  IoRom := Copy(Image);
  FShareAt := at;
  FShareFromRom := True;
  if FTwiggy then TwiggyRomId := IoRom[at + ROM_ID - SHARE_RAM]
  else SonyRomId := IoRom[at + ROM_ID - SHARE_RAM];
  if Cpu <> nil then Cpu.RomImage := @IoRom[0];
  Result := True;
end;

{ The disks in the drives are the machine's (TLisaMachine.SyncState puts
  them back); this is the controller and its 6504. }
procedure TFloppyController.SyncState(S: TStateIO);
var st: Integer;
begin
  S.Section('fdc');
  S.Bool(FTwiggy); S.Bool(FShareFromRom); S.I(FShareAt);
  S.Block(Ram, SizeOf(Ram));
  S.B(TwiggyRomId); S.B(SonyRomId); S.Bool(DoubleSided);
  st := Ord(State); S.I(st); State := TFdcState(st);
  S.I(Countdown);
  S.Q(IdleTicks);
  S.Q(TimedMs);
  S.L(Commands); S.L(DiskReads); S.L(DiskWrites); S.Q(Ticks);
  S.Bytes(IoRom);
  S.Block(Iiob, SizeOf(Iiob));
  { The 6504 core holds something between instructions only while code the
    68000 loaded is running. }
  if State = fsCalled then
  begin
    NeedCpu;
    Cpu.SyncState(S);
    Cpu.Running := True;
    S.I(CpuBudget);
    S.Bool(FDiagLatch); S.Bool(FRamLatch); S.Bool(FFdirLatch);
  end;
  PlaceBytes;
  { A Lisa 1 state saved before IMSK moved to its own place. }
  if not S.Saving and FTwiggy and (Ram[TW_IMSK] = 0) and (Ram[ST_IMSK] in [$08, $80, $88]) then
  begin
    Ram[TW_IMSK] := Ram[ST_IMSK]; Ram[ST_IMSK] := 0;
    Ram[TW_OKTOGO] := Ram[ST_OKTOGO] and $88;
  end;
  if not S.Saving and (Cpu <> nil) then
    if Length(IoRom) > 0 then Cpu.RomImage := @IoRom[0] else Cpu.RomImage := nil;
end;

end.
