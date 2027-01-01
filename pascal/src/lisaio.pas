{ lisaio.pas - VIA 6522 placeholder model and Lisa I/O-space dispatch.

  Port of lisa_emu/core/via.py, kept behaviour-for-behaviour identical so the
  Pascal and Python boots can be compared step by step. Everything marked
  [TBD] there is a bring-up placeholder here too, to be replaced by real
  VIA, COPS and IWM/6504 models. The floppy controller's shared RAM
  ($FCC000-$FCC7FF) is TFloppyController (floppyctl.pas), which has no
  Python counterpart.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit lisaio;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

uses savestate, floppyctl, cops, profile, scc, speaker, videotiming;

type
  { A 6522 Versatile Interface Adapter: two 8-bit ports with control lines,
    two timers and a shift register. The Lisa has two of them, for the
    parallel port (Via1) and for the keyboard, mouse and speaker (Via2), and
    each parallel card has two more. }
  TVIA6522 = class
  public
    Name: string;
    { The last value written to each register, for the few that have no field
      of their own. }
    Regs: array[0..15] of Byte;
    { Data direction registers (1 = output), output latches, the input pins as
      the board drives them, and the interrupt flag and enable registers. }
    DdrA, DdrB, Orb, Ora, IrbIn, IraIn, Ifr, Ier: Byte;
    { [TBD] COPS->VIA2 byte queue: the next byte appears in IRA with CA1 set. }
    InputQueue: array of Byte;
    { The stub queue goes straight to a port A read, without waiting for CA1. }
    DirectInput: Boolean;
    { [TBD] bring-up: COPS ready line (PB6) toggles every 3 reads of port B. }
    CopsReadyStub: Boolean;
    CopsPolls: Integer;
    { Timers (6522 data sheet). T1: 16-bit counter and latch, IFR bit 6,
      one-shot or free-running (ACR bit 6). T2: one-shot interval timer,
      IFR bit 5 (pulse counting, ACR bit 5, is not modelled). }
    T1Counter, T1Latch, T2Counter: Word;
    T2LatchLo, Acr: Byte;
    { Armed: the timer was started and has not yet raised its flag. }
    T1Armed, T2Armed: Boolean;
    { The next clock loads the counter instead of counting: after a write
      of the high byte, and after a free-running T1 has passed 0. So a
      flag comes N+2 clocks after the write (N+1.5 on the chip) and a
      free-running T1 every N+2 [C, 6522 data sheet]. LisaTest reads the
      high byte back one clock after writing it, and wants it unchanged. }
    T1Load, T2Load: Boolean;
    { Shift register, only the mode the speaker uses (ACR bits 4-2 = 100,
      shift out free-running at the T2 rate): the low byte of T2 counts
      down from its latch, CB1 toggles at each time-out (every N+2 E
      clocks) and a bit is shifted out to CB2 on each CB1 cycle [S, 6522
      data sheet]. }
    Sr: Byte;
    { E clocks to the next CB1 toggle, and which half of the CB1 cycle it is. }
    SrCount: Integer;
    SrPhase: Boolean;
    { The other shift register modes [C, 6522 data sheet, ACR bits 4-2]:
      001 in at the T2 rate, 010 in at the E clock, 011 in on CB1 edges
      from outside, 101 out at the T2 rate, 110 out at half the E clock,
      111 out on CB1 edges from outside. A read or write of the SR starts
      8 shifts; after the eighth IFR bit 2 is set and shifting stops.
      Shifting in takes the CB2 input line (Cb2In) into bit 0; shifting
      out puts bit 7 on CB2 and rotates it into bit 0. }
    { How many of the 8 bits have moved, and whether a shift is going on. }
    SrBits: Integer;
    SrRunning: Boolean;
    { CB2 output (shift register out, handshake, pulse or manual). }
    Cb2: Boolean;
    { Peripheral control register (register 12) [C, 6522 data sheet]:
      bit 0 CA1 active edge (1 rising), bits 3-1 CA2 control, bit 4 CB1
      active edge, bits 7-5 CB2 control. CA2/CB2 control: 000 input,
      falling edge; 001 independent input, falling; 010 input, rising;
      011 independent input, rising; 100 handshake output; 101 pulse
      output; 110 low; 111 high. An independent input's flag is not
      cleared by reading or writing its port. }
    Pcr: Byte;
    { Control line levels as last driven from outside (inputs). }
    Ca1Line, Ca2Line, Cb1Line, Cb2In: Boolean;
    { CA2 output (handshake, pulse or manual); high when idle. }
    Ca2: Boolean;
    { A pulse output was started and ends at the next clock. }
    Ca2Pulse, Cb2Pulse: Boolean;
    procedure SyncState(S: TStateIO);
    { The speaker's mode (ACR bits 4-2 = 100) is selected. }
    function ShiftingOut: Boolean; inline;
    { Control line inputs from outside: a change in the PCR's active
      direction sets the line's IFR flag. }
    procedure SetCA1(Level: Boolean);
    procedure SetCA2(Level: Boolean);
    procedure SetCB1(Level: Boolean);
    procedure SetCB2(Level: Boolean);
    { A falling edge on PB6: T2 counts it when ACR bit 5 is set (pulse
      counting) and sets IFR bit 5 when the count reaches 0. }
    procedure PulsePB6;
    constructor Create(const AName: string);
    { One E-clock tick. }
    procedure Tick;
    { IRQ output: an enabled flag is set. }
    function Irq: Boolean; inline;
    { Register access by the CPU, with the side effects reads and writes have. }
    function Read(Reg: Integer): Byte;
    procedure Write(Reg: Integer; Value: Byte);
    { Adds a byte to the bring-up input queue. }
    procedure Push(Value: Byte);
  private
    { Internal steps: the stub queue, the flag clearing of port accesses, one
      shift, and the outputs the PCR sets by hand. }
    function Pop: Byte;
    procedure RefreshInputQueue;
    procedure PortAAccess;
    procedure PortBAccess(IsWrite: Boolean);
    procedure ShiftBit;
    procedure UpdateManualOutputs;
    procedure StartShift;
  end;

type
  { Apple's Dual Parallel Port card (ROM 341-0193-A) in an expansion slot
    [C unless noted]. Slot n (0-2: the boot ROM's slots 1-3) answers at
    $FC0000 + $4000 * n. Its ID ROM is read a byte at a time on the odd
    addresses of the first 4 KB: byte k at base + 1 + 2k (RM248.S RDSLOTS
    and RM248.B RDIOSLT read the id word with MOVEP at base + 1 and the
    rest four bytes apart; the 2 KB ROM's id $E002 marks it bootable, then
    a word count and the code the boot ROM loads to boot from the card).
    Two 6522s drive the ports: port 0 at base + $2000, port 1 at base +
    $2800, registers 8 bytes apart, A10 not decoded (OS source-PROFILE:
    hwbase = slot base + $2001 + $800 * channel; SOURCE-PROFILEASM: ORB 0,
    ORA 8, DDRB $10 ... and RESETC $580, the same VIA's port B, whose PB7
    resets the drive). Each port is wired as the built-in one (see
    profile.pas): PB0 OCD, PB1 BSY and CA1, PB2 ENBL, PB3 DIR, PB4 CMD,
    PB5 parity reset. The card's IRQ goes to the slot's level: slot 1
    level 5, slot 2 level 4, slot 3 level 3 (RM248.K vectors) [S: both
    VIAs on one line]. The VIAs run on the E clock [TBD]. }
  TParallelCard = class
  public
    { Which slot (0-2), where it starts in physical memory, the ID ROM, the
      two ports' VIAs with the drives on them (nil: nothing there), and each
      port's BSY line as last seen. }
    Slot: Integer;
    Base: LongWord;
    Rom: array of Byte;
    Via: array[0..1] of TVIA6522;
    Drive: array[0..1] of TProFile;
    BusyLine: array[0..1] of Boolean;
    constructor Create(ASlot: Integer; const RomPath: string);
    destructor Destroy; override;
    { Connects a ProFile (or Widget) image to one of the two ports. }
    procedure Attach(Port: Integer; const Path: string; AWidget: Boolean = False);
    procedure SyncState(S: TStateIO);
    { Whether an address is inside this card's 16 KB window. }
    function Contains(Phys: LongWord): Boolean; inline;
    function Read(Phys: LongWord): Byte;
    procedure Write(Phys: LongWord; Value: Byte);
    procedure Tick;
    { The card's interrupt request, and the CPU level its slot gives it. }
    function Irq: Boolean;
    function Level: Integer;
  private
    { Passes port B's command line on to the drive. }
    procedure Lines(Port: Integer);
  end;

const
  { Vertical retrace: 60 Hz [C, manual] in E-clock ticks (5.09376 MHz CPU
    clock / 10 / 60). }
  VR_PERIOD = 8490;
  { Wait clocks of an access to a 2/10's VIAs, or to the CPU board's own
    registers from $FCE000 (see PendingCycles). }
  IO_WAIT = 4;
  { The 68000 clocks before an access nothing answers ends in a bus error:
    50 us [C, manual Jul81 p.17; Sep82 has about 30, and 30 to 300]. The
    CPUERR test of the diagnostics takes 18 to 126 us on a 2/10 and, timing
    it with a slower VIA, 46 to 316 on a 2/5. }
  BUS_TIMEOUT = 256;
  { The serial number lisarun gives the Lisa unless --serial says another
    [TBD: made up, not a real machine's]: digits 012 and 34567. }
  DEFAULT_SERIAL = 1234567;

type
  { All of the I/O space: it owns the devices, decodes the addresses the bus
    gives it, runs the devices' clocks and works out the interrupt level. }
  TLisaIO = class
  public
    { Via1 is the parallel port ($FCD801, $FCD901), Via2 the keyboard's
      ($FCDD81); then the floppy controller, the keyboard/mouse/clock COPS and
      the serial controller. }
    Via1, Via2: TVIA6522;
    Fdc: TFloppyController;
    Cops: TCops;
    Scc: TScc;
    { ProFile on the parallel port, or nil (nothing attached). }
    HardDisk: TProFile;
    { The drive's BSY line as last seen. }
    HdBusyLine: Boolean;
    { False: the floppy controller and the COPS are left out: the floppy
      window reads as the old placeholders did (0, and $FF at $FCC100-
      $FCC1FF) and the keyboard VIA keeps its bring-up stubs, as in the
      Python reference; for lockstep comparisons (lisarun --no-fdc). }
    FdcEnabled: Boolean;
    { Counts the reads of $FCDD81 for the placeholder answer. }
    Cdd81Polls: Integer;
    { Vertical retrace interrupt [C, manual]: enabled by any access to
      $FCE01A, disabled and cleared by any access to $FCE018, disabled at
      reset; pending shows as status register bit 2 = 0 and drives level 1. }
    VrEnabled, VrPending: Boolean;
    { Video address latch $FCE800 [C, RM248/LDEQU]: D5-D0 are physical
      address bits 20-15 of the frame buffer (90 bytes a line, 720x364). }
    VideoLatch: Byte;
    { The RAM the video circuit reads, from physical 0 (the bus sets it). }
    VideoMem: PByte;
    { The screen's shape. A Lisa's: 720x364, 90 bytes a line, dots taller
      than wide (2:3). The Macintosh XL Screen Kit (1985: boot ROM 3A and a
      new video state ROM) makes it 608x431, 76 bytes a line, with square
      dots, still in one 32 KB page [C: ROM 3A draws its menus with a 76-
      byte stride; Macintosh XL Screen Kit manual; LisaFAQ]. Set by
      UseMacXLScreen. }
    ScreenW, ScreenH, ScreenStride: Integer;
    SquarePixels: Boolean;
    { Where the beam is: half states of the video timing (2.5 states, 5
      half states, an E clock) since the frame began, and whether this
      frame's retrace interrupt has been asked for. }
    FrameTicks: Integer;
    { CPU clocks run beyond the last E clock (0-9; the machine sets it
      between instructions), so a program polling the beam sees it move. }
    SubClocks: Integer;
    FrameIrqDone: Boolean;
    { The frame's timing: the Lisa's video state PROM, or the plain 60 Hz
      frame for the Mac XL Screen Kit. }
    Video: TVideoTiming;
    { The line the beam is on (0 at the top; lines from ShownLines on are
      the vertical blanking). }
    function VideoLine: Integer;
  public
    { COPS reset line, keyboard VIA PB0 (low = reset), as last seen. }
    CopsResetHigh: Boolean;
    { E clocks run since power on: the emulated time. }
    Ticks: QWord;
    { The Lisa 2/10 (and Macintosh XL) I/O board clocks its two VIAs at
      CPU/4, 1.27 MHz, two and a half times the E clock that drives them
      on a Lisa 1 or 2/5 [C: LisaFAQ 3.14.5 "the VIAs are clocked at a
      higher rate"; LIBHW DRIVERS loads VIA1 T1 with $637B for 20 ms on a
      post-Pepsi board (I/O ROM $88) against $27CA on a Lisa 2/5 ($A8)].
      Set by lisarun --model 2/10 and macxl. }
    FastVias: Boolean;
    { Alternates, so that FastVias gives 2 and 3 VIA clocks in turn (2.5 on
      average). }
    FViaPhase: Boolean;
    { The speaker, recorded when lisarun --sound is given; else nil. }
    Speaker: TSpeaker;
    { E clocks owed for I/O accesses: the 68000 waits for the E clock on a
      VIA (VPA) cycle and the board adds wait states elsewhere, so each I/O
      access costs about one more E clock [S, 6522/68000 data sheets; the
      ROM's video test counts on it: 3572 polls of the status register must
      outlast a 16.7 ms frame]. Full I/O model only. }
    PendingTicks: Integer;
    { The same in 68000 clocks, with CycleTiming only, for what does not
      wait for the E clock: a 2/10's fast VIAs (CPU/4) and the CPU board's
      registers from $FCE000. 4 clocks, one more memory slot, with every
      instruction brought up to a multiple of 4 (machine.pas CpuHook).
      Apple's burn-in disk for the 2/10 (P/N 889-4011-A) measures both:
      its VIA test polls port B in a 70-clock loop while T1 and T2 run,
      and passes a timer of 32768 only if the loop went round 1724 to 1726
      times, that is 76 clocks each; its video test must poll the status
      register 2121 to 2125 times in a frame with a 34-clock loop, 40
      clocks each. The ROM's 3572 polls come out as 24 clocks each, just
      over a frame. }
    PendingCycles: Integer;
    CycleTiming: Boolean;
    { With CycleTiming, an access to a VIA on the E clock (all but the
      2/10's) ends with an E clock [C, 68000 manual: VPA cycles]. LisaTest's
      VIA test wants a 70-clock polling loop to take 80 that way. }
    PendingSync: Boolean;
    { Serial number [C, RM248.S RDSERN and OS SERNUM]: after syncing to the
      vertical retrace (disable, enable, wait), the 68000 reads 56 + 56
      words at $FE8000 (special space); bit 15 of each is one bit of the
      video state PROM's serial number. Modelled as a 112-bit stream that
      restarts when the retrace interrupt is enabled [S]. }
    SerialPos: Integer;
    { Parity [C, RM248.S PARTST; equates RM248.E]: any access to $FCE01E
      enables parity checking and $FCE01C disables it (and clears the
      error); $FCE006/$FCE004 turn write-wrong-parity on/off. A RAM word
      written with wrong parity and read back while checking is on raises
      NMI (level 7), sets status bit 1 (hard error, active low) and
      latches the physical address, read at $FCF000 as address >> 5.
      Full I/O model only. }
    ParityOn, WwpOn, ParityError, NmiPending: Boolean;
    { Soft (corrected) errors, which only ECC memory makes by itself:
      $FCE016/$FCE014 turn their detection on and off, and $FCE002/$FCE000
      the DIAG1 flip-flop that forces one. DIAG1 and DIAG2 ($FCE006, the
      wrong parity above) force their error on every write cycle, to any
      address [C: manual Jul81 "Memory diagnostic mode", Sep82 4.7.2; the
      burn-in diagnostics' CPUERR test]. Reading the error latch $FCF000
      clears the soft error, bus timeout and retrace bits [C, manual]. }
    SoftOn, Diag1On, SoftError, BusTimeout: Boolean;
    { The physical address of the last memory error. }
    ErrAddr: LongWord;
    BadParity: array of LongWord;   { word addresses written with WWP on }
    { The serial number as the stream of bits the PROM sends. }
    SerialBits: array[0..111] of Byte;
    { The 8-digit serial number in the PROM (see InitSerial). }
    SerialNumber: LongWord;
    procedure SyncState(S: TStateIO);
    procedure SetSerialNumber(Number: LongWord);
    { System status register $FCF801, active low [C, manual]: bit 0 soft
      error, 1 hard error, 2 vertical retrace, 3 bus timeout. Bits 4-7
      (video bit, sync, serial number) read 0 [TBD]. }
    { Bit 15 is the next bit of the serial number stream. }
    function SerialWord: Word;
    { The parity hooks: a RAM word was written, a control port was touched,
      any write cycle ran, a RAM word was read. }
    procedure RamWritten(Phys: LongWord);
    procedure ParityControl(Phys: LongWord);
    procedure WriteCycle(Phys: LongWord);
    procedure RamRead(Phys: LongWord);
    function StatusReg: Byte;
    { True, and the bus timeout bit set, when nothing answers at this I/O
      address: an empty expansion slot, or the floppy controller's RAM
      while the 6504 keeps it to itself. }
    function NoAnswer(Phys: LongWord): Boolean;
    constructor Create;
    { The Mac XL Screen Kit's 608x431 square-dot screen. }
    procedure UseMacXLScreen;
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
    { A ProFile, or with AWidget a 10 MB Widget, on the parallel port. }
    procedure AttachHardDisk(const Path: string; AWidget: Boolean = False);
  public
    { Expansion slots 0-2 (the boot ROM's 1-3): a card or nil. }
    Cards: array[0..2] of TParallelCard;
    { Puts a Dual Parallel Port card in slot ASlot (1-3). }
    function AddParallelCard(ASlot: Integer; const RomPath: string): TParallelCard;
    { The card answering at Phys, or nil. }
    function CardAt(Phys: LongWord): TParallelCard;
  private
    { The Mac XL screen's timing, if it is in use; else nil. }
    FXLVideo: TVideoTiming;
    { Helpers: the drive's clock and lines, the wait time of an access, and
      which VIA register an address is. }
    procedure TickHardDisk;
    procedure HardDiskLines;
    procedure AccessWait(Phys: LongWord);
    function DecodeVia(Phys: LongWord; out Via: TVIA6522): Integer;
  end;

implementation

uses SysUtils, Classes;

{ The timers' power-on contents are undefined; all ones is what most chips
  show. The control lines are pulled up. }
constructor TVIA6522.Create(const AName: string);
begin
  inherited Create;
  Name := AName;
  T1Counter := $FFFF; T1Latch := $FFFF; T2Counter := $FFFF;
  Ca1Line := True; Ca2Line := True; Cb1Line := True; Cb2In := True;
  Ca2 := True;
end;

{ An outside change of CA1. PCR bit 0 says which edge counts. }
procedure TVIA6522.SetCA1(Level: Boolean);
begin
  if Level = Ca1Line then Exit;
  Ca1Line := Level;
  if Level = ((Pcr and $01) <> 0) then
  begin
    Ifr := Ifr or $02;
    if (Pcr and $0E) = $08 then Ca2 := True;     { handshake: data taken }
  end;
end;

procedure TVIA6522.SetCA2(Level: Boolean);
begin
  if Level = Ca2Line then Exit;
  Ca2Line := Level;
  { Only when CA2 is an input (PCR bit 3 clear); PCR bit 2 picks the edge. }
  if ((Pcr and $08) = 0) and (Level = ((Pcr and $04) <> 0)) then
    Ifr := Ifr or $01;
end;

procedure TVIA6522.SetCB1(Level: Boolean);
var mode: Integer;
begin
  if Level = Cb1Line then Exit;
  Cb1Line := Level;
  if Level = ((Pcr and $10) <> 0) then
  begin
    Ifr := Ifr or $10;
    if (Pcr and $E0) = $80 then Cb2 := True;
  end;
  { External shift clock: in on the rising edge, out on the falling. }
  mode := (Acr shr 2) and 7;
  if SrRunning and (((mode = 3) and Level) or ((mode = 7) and not Level)) then
    ShiftBit;
end;

procedure TVIA6522.SetCB2(Level: Boolean);
begin
  if Level = Cb2In then Exit;
  Cb2In := Level;
  { The same for CB2, with PCR bits 7 and 6. }
  if ((Pcr and $80) = 0) and (Level = ((Pcr and $40) <> 0)) then
    Ifr := Ifr or $08;
end;

procedure TVIA6522.PulsePB6;
begin
  { Only in pulse counting mode. }
  if (Acr and $20) = 0 then Exit;
  Dec(T2Counter);
  if (T2Counter = 0) and T2Armed then
  begin
    Ifr := Ifr or $20;
    T2Armed := False;
  end;
end;

{ Move one bit: in from CB2 for modes 1-3, out to CB2 for the others. }
procedure TVIA6522.ShiftBit;
var mode: Integer;
begin
  mode := (Acr shr 2) and 7;
  if mode < 4 then
    Sr := Byte((Sr shl 1) or Ord(Cb2In))
  else
  begin
    Cb2 := (Sr and $80) <> 0;
    Sr := Byte((Sr shl 1) or (Sr shr 7));
  end;
  Inc(SrBits);
  { Eight bits make a byte: raise the flag and stop. }
  if SrBits >= 8 then
  begin
    SrRunning := False;
    Ifr := Ifr or $04;
  end;
end;

{ CA2 and CB2 as plain outputs, held low (110) or high (111). The shift
  register has CB2 to itself while it is in use. }
procedure TVIA6522.UpdateManualOutputs;
begin
  case (Pcr shr 1) and 7 of
    6: Ca2 := False;
    7: Ca2 := True;
  end;
  if not ShiftingOut and ((Acr and $1C) = 0) then
    case (Pcr shr 5) and 7 of
      6: Cb2 := False;
      7: Cb2 := True;
    end;
end;

{ Reading or writing SR starts eight shifts, except when the shift register is
  off or free-running. }
procedure TVIA6522.StartShift;
var mode: Integer;
begin
  mode := (Acr shr 2) and 7;
  if (mode = 0) or (mode = 4) then Exit;
  SrBits := 0;
  SrRunning := True;
  SrPhase := False;
end;

procedure TVIA6522.PortAAccess;
begin
  { Reading or writing port A (register 1) clears CA1's flag, and CA2's
    unless CA2 is an independent input; in handshake or pulse mode CA2
    goes low. }
  if (Pcr and $0A) = $02 then Ifr := Ifr and not $02
  else Ifr := Ifr and not $03;
  case (Pcr shr 1) and 7 of
    4: Ca2 := False;
    5: begin Ca2 := False; Ca2Pulse := True; end;
  end;
end;

{ Like PortAAccess for CB1 and CB2. }
procedure TVIA6522.PortBAccess(IsWrite: Boolean);
begin
  if (Pcr and $A0) = $20 then Ifr := Ifr and not $10
  else Ifr := Ifr and not $18;
  { CB2 handshake and pulse outputs answer a write of port B only. }
  if IsWrite then
    case (Pcr shr 5) and 7 of
      4: Cb2 := False;
      5: begin Cb2 := False; Cb2Pulse := True; end;
    end;
end;

function TVIA6522.ShiftingOut: Boolean;
begin
  Result := (Acr and $1C) = $10;
end;

procedure TVIA6522.Tick;
var mode: Integer;
begin
  { Pulse outputs stay low for one clock. }
  if Ca2Pulse then begin Ca2Pulse := False; Ca2 := True; end;
  if Cb2Pulse then begin Cb2Pulse := False; Cb2 := True; end;
  if SrRunning then
  begin
    mode := (Acr shr 2) and 7;
    case mode of
      1, 5:                       { the T2 rate: a bit each N+2 clocks }
        if SrCount <= 0 then
        begin
          SrCount := T2LatchLo + 1;
          SrPhase := not SrPhase;
          if not SrPhase then ShiftBit;
        end
        else Dec(SrCount);
      2: ShiftBit;                { the E clock }
      6:                          { half the E clock }
        begin
          SrPhase := not SrPhase;
          if not SrPhase then ShiftBit;
        end;
    end;
  end
  { The speaker's free-running mode: a bit every two time-outs of T2's low
    byte, round and round, never raising a flag. }
  else if ShiftingOut then
  begin
    if SrCount <= 0 then
    begin
      SrCount := T2LatchLo + 1;
      SrPhase := not SrPhase;
      if not SrPhase then
      begin
        Cb2 := (Sr and $80) <> 0;
        Sr := Byte((Sr shl 1) or (Sr shr 7));     { free-running: recirculates }
      end;
    end
    else Dec(SrCount);
  end;
  { T1: load, count down, or, on passing 0, raise the flag and (free-running)
    reload from the latch. }
  if T1Load then
  begin
    T1Counter := T1Latch;
    T1Load := False;
  end
  else if T1Counter = 0 then
  begin
    if T1Armed then Ifr := Ifr or $40;
    if (Acr and $40) <> 0 then T1Load := True         { free-running }
    else T1Armed := False;                              { one-shot }
    T1Counter := $FFFF;
  end
  else Dec(T1Counter);
  { T2 the same, unless it is counting PB6 pulses instead. }
  if (Acr and $20) = 0 then
  begin
    if T2Load then T2Load := False
    else if T2Counter = 0 then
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
  { IFR bits 0-6 against IER bits 0-6; bit 7 is computed on reading. }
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

{ Bring-up queue: once CA1's flag has been cleared, offer the next byte. }
procedure TVIA6522.RefreshInputQueue;
begin
  if (Length(InputQueue) > 0) and ((Ifr and $02) = 0) then
  begin
    IraIn := Pop;
    Ifr := Ifr or $02;
  end;
end;

{ A register read. Several of them have side effects: ports clear their
  handshake flags, the timers' low bytes clear the timer's flag, and SR starts
  a shift. }
function TVIA6522.Read(Reg: Integer): Byte;
var v: Byte;
begin
  Reg := Reg and $F;
  case Reg of
    { Port B: the pins set as outputs read back the output latch, the inputs
      the board's lines. }
    0:
      begin
        if CopsReadyStub then
        begin
          Inc(CopsPolls);
          if ((CopsPolls div 3) mod 2) <> 0 then IrbIn := IrbIn or $40
          else IrbIn := IrbIn and not $40;
        end;
        v := (Orb and DdrB) or (IrbIn and not DdrB);
        PortBAccess(False);
        Result := v;
      end;
    { Port A with handshake. }
    1:
      begin
        if DirectInput and (Length(InputQueue) > 0) then Exit(Pop);
        RefreshInputQueue;
        if (Ifr and $02) <> 0 then v := IraIn
        else v := (Ora and DdrA) or (IraIn and not DdrA);
        PortAAccess;
        RefreshInputQueue;
        Result := v;
      end;
    2: Result := DdrB;
    3: Result := DdrA;
    { Counter low bytes; reading them clears the timer's flag. }
    4: begin Result := Byte(T1Counter); Ifr := Ifr and not $40; end;
    5: Result := T1Counter shr 8;
    6: Result := Byte(T1Latch);
    7: Result := T1Latch shr 8;
    8: begin Result := Byte(T2Counter); Ifr := Ifr and not $20; end;
    9: Result := T2Counter shr 8;
    10: begin Result := Sr; Ifr := Ifr and not $04; StartShift; end;
    11: Result := Acr;
    12: Result := Pcr;
    { Port A without handshake: no flags change. }
    15: Result := (Ora and DdrA) or (IraIn and not DdrA);
    { The flag register: bit 7 is set if any enabled flag is. }
    13:
      begin
        RefreshInputQueue;
        v := Ifr and $7F;
        if (v and Ier and $7F) <> 0 then v := v or $80;
        Result := v;
      end;
    { The enable register reads with bit 7 set. }
    14: Result := (Ier and $7F) or $80;
  else
    Result := Regs[Reg];
  end;
end;

{ A register write. }
procedure TVIA6522.Write(Reg: Integer; Value: Byte);
begin
  Reg := Reg and $F;
  Regs[Reg] := Value;
  case Reg of
    0: begin Orb := Value; PortBAccess(True); end;
    1: begin Ora := Value; PortAAccess; end;
    2: DdrB := Value;
    3: DdrA := Value;
    { The low byte only goes to the latch; writing the high byte loads the
      counter from the latch and starts the timer. }
    4, 6: T1Latch := (T1Latch and $FF00) or Value;
    5:
      begin
        T1Latch := (T1Latch and $00FF) or (Word(Value) shl 8);
        T1Counter := T1Latch;
        T1Load := True;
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
        T2Load := True;
        Ifr := Ifr and not $20;
        T2Armed := True;
      end;
    10: begin Sr := Value; Ifr := Ifr and not $04; SrCount := T2LatchLo + 1; StartShift; end;
    11:
      { Changing the mode to off or free-running ends a shift under way. }
      begin
        Acr := Value;
        if ((Acr and $1C) = 0) or ((Acr and $1C) = $10) then SrRunning := False;
        UpdateManualOutputs;
      end;
    12: begin Pcr := Value; UpdateManualOutputs; end;
    15: Ora := Value;
    { Writing a 1 clears that flag. }
    13: Ifr := Ifr and not (Value and $7F);
    { Bit 7 says whether the 1 bits enable or disable. }
    14: if (Value and $80) <> 0 then Ier := Ier or (Value and $7F)
        else Ier := Ier and not (Value and $7F);
  end;
end;

{ The serial number in the video state PROM, as the boot ROM (RM248.S
  RDSERN) and the OS (SERNUM) read it: two 56-bit halves, each 6 data
  bytes and the sync byte $FF; the readers find the sync and keep the 6
  bytes after it as 12 nibbles, 24 in all [C, OS SERNUM.TEXT]. Nibbles
  12-19 are the machine's 8-digit serial number in BCD (SERNUM makes it
  digits 1-3 * 65536 + digits 4-8; only the low 16 bits of the second
  part are kept, so its 5 digits should not pass 65535). Nibbles 20-22
  are a 3-digit BCD checksum, the sum of nibbles 0-19 plus nibble 23,
  which is 0 here. Nibbles 0-11 (the first half) are 0. No BCD digit has
  more than two 1 bits in a row, and the last data byte ends in a 0, so
  the sync is found only where it is.

  The number must not be 0: the Office System ties the first copy of a
  master tool disk to the serial number (Protect with machine_ID), and a
  copy tied to 0 reads as a master still to be copied, so the desktop
  asks to make the first copy again and waits [C, APDM-DOC
  DeflowerMasterTool and the 2026-12-11 worklog]. }
{ nib: the 24 nibbles; data: the 14 bytes made from them. }
procedure InitSerial(var Bits: array of Byte; Number: LongWord);
var nib: array[0..23] of Byte; data: array[0..13] of Byte;
    i, b, sum: Integer;
begin
  FillChar(nib, SizeOf(nib), 0);
  { The decimal digits, last one first. }
  for i := 19 downto 12 do
  begin
    nib[i] := Number mod 10;
    Number := Number div 10;
  end;
  { The checksum, as three decimal digits. }
  sum := 0;
  for i := 0 to 19 do Inc(sum, nib[i]);
  Inc(sum, nib[23]);
  nib[20] := (sum div 100) mod 10;
  nib[21] := (sum div 10) mod 10;
  nib[22] := sum mod 10;
  { Two nibbles to a byte, then the sync byte that ends each half. }
  for i := 0 to 5 do
  begin
    data[i] := (nib[2 * i] shl 4) or nib[2 * i + 1];
    data[7 + i] := (nib[12 + 2 * i] shl 4) or nib[13 + 2 * i];
  end;
  data[6] := $FF; data[13] := $FF;
  { The bytes as single bits, most significant first. }
  for i := 0 to 13 do
    for b := 0 to 7 do
      Bits[i * 8 + b] := (data[i] shr (7 - b)) and 1;
end;

{ Sets the machine's serial number and the PROM bits made from it. }
procedure TLisaIO.SetSerialNumber(Number: LongWord);
begin
  SerialNumber := Number;
  InitSerial(SerialBits, Number);
end;

{ A word was written to RAM. BadParity lists the words that hold wrong parity:
  writing one properly takes it off the list (the last entry fills its place),
  and writing with WWP on adds it. }
procedure TLisaIO.RamWritten(Phys: LongWord);
var i: Integer;
begin
  Phys := Phys and not 1;
  for i := 0 to High(BadParity) do
    if BadParity[i] = Phys then
    begin
      if not WwpOn then
      begin
        BadParity[i] := BadParity[High(BadParity)];
        SetLength(BadParity, Length(BadParity) - 1);
      end;
      Exit;
    end;
  if WwpOn then
  begin
    SetLength(BadParity, Length(BadParity) + 1);
    BadParity[High(BadParity)] := Phys;
  end;
end;

{ Any write cycle while an error is being forced and is being checked for
  raises the error at once. }
procedure TLisaIO.WriteCycle(Phys: LongWord);
begin
  if not ((WwpOn and ParityOn) or (Diag1On and SoftOn)) then Exit;
  { The error line stays down until it is cleared: one NMI. }
  if not (ParityError or SoftError) then
  begin
    ErrAddr := Phys;
    NmiPending := True;
  end;
  if WwpOn and ParityOn then ParityError := True;
  if Diag1On and SoftOn then SoftError := True;
end;

{ The flip-flops at $FCE000-$FCE01E. The address does the work: any access
  counts, whatever the data. }
procedure TLisaIO.ParityControl(Phys: LongWord);
begin
  case Phys of
    $FCE000: Diag1On := False;
    $FCE002: Diag1On := True;
    $FCE014: begin SoftOn := False; SoftError := False; end;
    $FCE016: SoftOn := True;
    $FCE004: WwpOn := False;
    $FCE006: WwpOn := True;
    $FCE01C: begin ParityOn := False; ParityError := False; end;
    $FCE01E: ParityOn := True;
  end;
end;

{ Reading a word with wrong parity while checking is on: latch the address of
  the first error and ask for an NMI. }
procedure TLisaIO.RamRead(Phys: LongWord);
var i: Integer;
begin
  Phys := Phys and not 1;
  for i := 0 to High(BadParity) do
    if BadParity[i] = Phys then
    begin
      if not (ParityError or SoftError) then
      begin
        ErrAddr := Phys;
        NmiPending := True;
      end;
      ParityError := True;
      Exit;
    end;
end;

{ The next bit of the serial number, in bit 15; the stream repeats. }
function TLisaIO.SerialWord: Word;
begin
  Result := Word(SerialBits[SerialPos]) shl 15;
  SerialPos := (SerialPos + 1) mod 112;
end;

procedure TLisaIO.UseMacXLScreen;
begin
  ScreenW := 608; ScreenH := 431; ScreenStride := 76;
  SquarePixels := True;
  { the Screen Kit's own video PROM is not modelled: the old fixed frame }
  FXLVideo.Free;
  FXLVideo := TVideoTiming.Create;
  { The old frame of VR_PERIOD E clocks, in states (2.5 to an E clock); 431
    lines shown and 31 of blanking. }
  FXLVideo.BuildPlain(VR_PERIOD * 5 div 2, 431 + 31);
  Video := FXLVideo;
  FrameTicks := 0;
  FrameIrqDone := False;
end;

{ FrameTicks counts half states. }
function TLisaIO.VideoLine: Integer;
begin
  Result := Video.States[FrameTicks shr 1].Line;
end;

{ A Lisa 2/5 with nothing attached: the options are applied later by lisarun. }
constructor TLisaIO.Create;
begin
  inherited Create;
  ScreenW := 720; ScreenH := 364; ScreenStride := 90;
  Video := LisaVideoTiming;
  SetSerialNumber(DEFAULT_SERIAL);
  Via1 := TVIA6522.Create('VIA1');
  Via2 := TVIA6522.Create('VIA2');
  Fdc := TFloppyController.Create;
  Cops := TCops.Create;
  Scc := TScc.Create;
  FdcEnabled := True;
  CopsResetHigh := True;
  { [TBD] provisional input defaults so ROM POST passes its wait loops. }
  Via1.IrbIn := $40;
  Via2.IrbIn := $00;
end;

{ Opens the image, then sets the port's lines as an attached, idle drive holds
  them. }
procedure TLisaIO.AttachHardDisk(const Path: string; AWidget: Boolean);
begin
  HardDisk := TProFile.Create;
  if AWidget then HardDisk.MakeWidget;
  HardDisk.Open(Path);
  { OCD low (cable connected), BSY high (ready); the output lines ENBL,
    DIR and CMD read high while port B leaves them as inputs (pulled up
    [TBD]), so a read-modify-write of ORB before DDRB is set does not
    assert CMD (boot ROM PROINIT does one). }
  Via1.IrbIn := (Via1.IrbIn and not $03) or $02 or $1C;
  HdBusyLine := True;
  Via1.Ca1Line := True;
end;

{ Run the drive for one E clock and copy its lines to the VIA. }
procedure TLisaIO.TickHardDisk;
var line: Boolean;
begin
  HardDisk.Tick;
  { BSY on PB1 (1 = ready) and CA1; PCR bit 0 picks the active edge. }
  line := not HardDisk.Busy;
  if line then Via1.IrbIn := Via1.IrbIn or $02
  else Via1.IrbIn := Via1.IrbIn and not $02;
  Via1.IrbIn := Via1.IrbIn and not $01;
  Via1.SetCA1(line);
  HdBusyLine := line;
end;

{ Called whenever port B's latch or direction changes. }
procedure TLisaIO.HardDiskLines;
var reply: Byte;
begin
  { CMD is PB4, asserted low when driven; the reply byte is port A as
    driven by the 68000. }
  reply := (Via1.Ora and Via1.DdrA) or (HardDisk.Bus and not Via1.DdrA);
  HardDisk.SetCmd(((Via1.DdrB and $10) <> 0) and ((Via1.Orb and $10) = 0), reply);
end;

{ Reads the card's ID ROM from a file; each port starts with nothing on it. }
constructor TParallelCard.Create(ASlot: Integer; const RomPath: string);
var f: TFileStream; i: Integer;
begin
  inherited Create;
  Slot := ASlot;
  Base := $FC0000 + LongWord($4000) * LongWord(ASlot);
  f := TFileStream.Create(RomPath, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Rom, f.Size);
    if f.Size > 0 then f.ReadBuffer(Rom[0], f.Size);
  finally
    f.Free;
  end;
  for i := 0 to 1 do
  begin
    Via[i] := TVIA6522.Create(Format('SLOT%d.%d', [ASlot + 1, i]));
    { nothing on the port: OCD (PB0) and BSY (PB1) read 1, cable open }
    Via[i].IrbIn := $03;
  end;
end;

{ A drive's image is saved when the card goes, if it was changed. }
destructor TParallelCard.Destroy;
var i: Integer;
begin
  for i := 0 to 1 do
  begin
    if Drive[i] <> nil then Drive[i].Save;
    Drive[i].Free;
    Via[i].Free;
  end;
  inherited Destroy;
end;

procedure TParallelCard.Attach(Port: Integer; const Path: string; AWidget: Boolean);
begin
  Drive[Port] := TProFile.Create;
  if AWidget then Drive[Port].MakeWidget;
  Drive[Port].Open(Path);
  Via[Port].IrbIn := (Via[Port].IrbIn and not $03) or $02 or $1C;
  BusyLine[Port] := True;
  Via[Port].Ca1Line := True;
end;

function TParallelCard.Contains(Phys: LongWord): Boolean;
begin
  Result := (Phys >= Base) and (Phys < Base + $4000);
{ Each slot has a window of 16 KB. }
end;

{ A read from the card: the ID ROM below $2000, the two VIAs from $2000 to
  $2FFF, and nothing ($FF) elsewhere. }
function TParallelCard.Read(Phys: LongWord): Byte;
var off: LongWord; p, reg: Integer; v: TVIA6522;
begin
  off := Phys - Base;
  if off < $2000 then
  begin
    { the ID ROM, on odd addresses [S: even ones read $FF] }
    if Odd(off) and ((off shr 1) < LongWord(Length(Rom))) then Exit(Rom[off shr 1]);
    Exit($FF);
  end;
  if not Odd(off) or (off >= $3000) then Exit($FF);
  { Address bit 11 picks the VIA, bits 6-3 its register. }
  p := (off shr 11) and 1;
  v := Via[p];
  reg := (off shr 3) and 15;
  if Drive[p] <> nil then
    case reg of
      { Port A with handshake: take the drive's next data byte, unless the
        port is an output, which reads back its own latch. }
      1:
        begin
          v.Read(1);
          if v.DdrA <> 0 then Exit(v.Ora and v.DdrA);
          Exit(Drive[p].TakeByte);
        end;
      { Port A without handshake: look at the byte without taking it. }
      15: Exit((v.Ora and v.DdrA) or (Drive[p].Bus and not v.DdrA));
    end;
  Result := v.Read(reg);
end;

{ CMD is asserted when PB4 is an output and low; the byte on port A at that
  moment is the host's reply. }
procedure TParallelCard.Lines(Port: Integer);
var v: TVIA6522; reply: Byte;
begin
  v := Via[Port];
  reply := (v.Ora and v.DdrA) or (Drive[Port].Bus and not v.DdrA);
  Drive[Port].SetCmd(((v.DdrB and $10) <> 0) and ((v.Orb and $10) = 0), reply);
end;

{ A write: the ID ROM and the even addresses ignore it. }
procedure TParallelCard.Write(Phys: LongWord; Value: Byte);
var off: LongWord; p, reg: Integer; v: TVIA6522;
begin
  off := Phys - Base;
  if (off < $2000) or (off >= $3000) or not Odd(off) then Exit;
  p := (off shr 11) and 1;
  v := Via[p];
  reg := (off shr 3) and 15;
  v.Write(reg, Value);
  if Drive[p] = nil then Exit;
  case reg of
    { Port A: a data byte for the drive. Port B or its direction: the drive's
      reset and command lines may have changed. }
    1: Drive[p].PutByte(Value);
    15: v.Ora := Value;
    0, 2:
      begin
        { PB7 driven low resets the drive (the OS's RESETC) }
        if ((v.DdrB and $80) <> 0) and ((v.Orb and $80) = 0) then Drive[p].Reset;
        Lines(p);
      end;
  end;
end;

{ One E clock of both ports: the VIA, the drive, and the BSY line between
  them. }
procedure TParallelCard.Tick;
var i: Integer; line: Boolean; v: TVIA6522;
begin
  for i := 0 to 1 do
  begin
    v := Via[i];
    v.Tick;
    if Drive[i] = nil then Continue;
    Drive[i].Tick;
    line := not Drive[i].Busy;
    if line then v.IrbIn := v.IrbIn or $02 else v.IrbIn := v.IrbIn and not $02;
    v.IrbIn := v.IrbIn and not $01;
    v.SetCA1(line);
    BusyLine[i] := line;
  end;
end;

function TParallelCard.Irq: Boolean;
begin
  Result := Via[0].Irq or Via[1].Irq;
end;

function TParallelCard.Level: Integer;
begin
  { Slot index 0, 1, 2 gives level 5, 4, 3. }
  Result := 5 - Slot;
end;

{ ASlot counts from 1 as the Lisa's manuals do; an old card is replaced. }
function TLisaIO.AddParallelCard(ASlot: Integer; const RomPath: string): TParallelCard;
begin
  Cards[ASlot - 1].Free;
  Result := TParallelCard.Create(ASlot - 1, RomPath);
  Cards[ASlot - 1] := Result;
end;

{ The card whose window holds Phys. }
function TLisaIO.CardAt(Phys: LongWord): TParallelCard;
var i: Integer;
begin
  for i := 0 to 2 do
    if (Cards[i] <> nil) and Cards[i].Contains(Phys) then Exit(Cards[i]);
  Result := nil;
end;

{ The devices, in no particular order; each frees what it owns. Video is
  shared, and so not freed here. }
destructor TLisaIO.Destroy;
var i: Integer;
begin
  for i := 0 to 2 do Cards[i].Free;
  FXLVideo.Free;
  HardDisk.Free;
  Scc.Free;
  Via1.Free;
  Via2.Free;
  Fdc.Free;
  Cops.Free;
  Speaker.Free;
  inherited Destroy;
end;

{ One E clock of the whole I/O board. The order matters little except that the
  devices' outputs are copied to the VIA inputs after both have run. }
procedure TLisaIO.Tick;
begin
  Inc(Ticks);
  Via1.Tick;
  Via2.Tick;
  if FastVias then
  begin
    { five VIA clocks for every two E clocks }
    Via1.Tick; Via2.Tick;
    if FViaPhase then begin Via1.Tick; Via2.Tick; end;
    FViaPhase := not FViaPhase;
  end;
  { The speaker hears Via2's CB2; the volume is port B bits 1-3. }
  if Speaker <> nil then
    Speaker.Tick(Via2.ShiftingOut, Via2.Cb2,
      (((Via2.Orb and Via2.DdrB) or (Via2.IrbIn and not Via2.DdrB)) shr 1) and 7);
  if FdcEnabled then
  begin
    Scc.Tick;
    Fdc.Tick;
    { FDIR on VIA2 PB4 and DSKDIAG on VIA1 PB6 (see floppyctl). }
    if Fdc.Fdir then Via2.IrbIn := Via2.IrbIn or $10
    else Via2.IrbIn := Via2.IrbIn and not $10;
    if Fdc.DiskDiag then Via1.IrbIn := Via1.IrbIn or $40
    else Via1.IrbIn := Via1.IrbIn and not $40;
    { COPS: reset on VIA2 PB0 (pulled up when an input), CRDY on VIA2
      PB6; its next byte latched into port A with CA1. }
    if ((Via2.DdrB and 1) = 0) or ((Via2.Orb and 1) <> 0) then
    begin
      if not CopsResetHigh then Cops.ResetReleased;
      CopsResetHigh := True;
    end
    else CopsResetHigh := False;
    Cops.Tick;
    if Cops.Crdy then Via2.IrbIn := Via2.IrbIn or $40
    else Via2.IrbIn := Via2.IrbIn and not $40;
    { The gap to the next byte runs once the 68000 has taken this one. }
    if (Via2.Ifr and $02) <> 0 then Cops.HoldGap
    else if Cops.HasByte then
    begin
      Via2.IraIn := Cops.Take;
      Via2.Ifr := Via2.Ifr or $02;
    end;
  end;
  if Cards[0] <> nil then Cards[0].Tick;
  if Cards[1] <> nil then Cards[1].Tick;
  if Cards[2] <> nil then Cards[2].Tick;
  if HardDisk <> nil then TickHardDisk
  { No drive on the parallel port: OCD (PB0) reads 1, cable open, and so
    does BSY (PB1), which only a drive pulls low. With BSY at 0 LisaTest
    2.2 waited for ever for the drive that was not there. }
  else if FdcEnabled then Via1.IrbIn := Via1.IrbIn or $03;
  { The beam: the retrace interrupt is asked for when it reaches the
    blanking lines (the PROM's interrupt output goes low), once a frame. }
  Inc(FrameTicks, 5);
  if not FrameIrqDone and (FrameTicks >= 2 * Video.IrqStart) then
  begin
    FrameIrqDone := True;
    if VrEnabled then VrPending := True;
  end;
  if FrameTicks >= 2 * Video.Count then
  begin
    Dec(FrameTicks, 2 * Video.Count);
    FrameIrqDone := False;
  end;
end;

{ The highest level asked for, checked from the top: 7 memory error, 6 serial,
  5 to 3 the slots, 2 keyboard, 1 the rest. }
function TLisaIO.IrqLevel: Integer;
begin
  if NmiPending then Result := 7
  else if FdcEnabled and Scc.Irq then Result := 6
  else if (Cards[0] <> nil) and Cards[0].Irq then Result := 5
  else if (Cards[1] <> nil) and Cards[1].Irq then Result := 4
  else if (Cards[2] <> nil) and Cards[2].Irq then Result := 3
  else if Via2.Irq then Result := 2
  else if Via1.Irq or VrPending or (FdcEnabled and Fdc.Fdir) then Result := 1
  else Result := 0;
end;

function TLisaIO.NoAnswer(Phys: LongWord): Boolean;
begin
  if not FdcEnabled then Exit(False);
  if Phys < $FCC000 then Result := CardAt(Phys) = nil
  else Result := (Phys <= FDC_LAST) and Fdc.KeepsRam;
  { Nothing answers: the bus timeout costs time as well. }
  if not Result then Exit;
  BusTimeout := True;
  if CycleTiming then Inc(PendingCycles, BUS_TIMEOUT);
end;

{ Builds the status byte, starting from "no errors" and clearing the bits of
  the conditions that hold. }
function TLisaIO.StatusReg: Byte;
var st, beam: Integer; dots: Byte;
begin
  { bit 6: the picture is inverse video, 0 in memory a bright dot, as on
    every Lisa screen [S: the burn-in diagnostics turn their expected dots
    over when it is 1, and then agree with the manual's bit 4] }
  Result := $4B;
  if not VrPending then Result := Result or $04;
  { bit 5: composite sync from the video PROM [C: MAME lisavideo.cpp]; bit
    4: the dot being shown, 1 a bright one [C, manual Jul81]. The word a
    state fetches is shown during the next one [S: the burn-in diagnostics
    see the line's last dots right up to the sync pulse]. }
  { The beam's place in half states, with the CPU clocks since the last E
    clock added. }
  beam := FrameTicks + SubClocks div 2;
  if beam >= 2 * Video.Count then Dec(beam, 2 * Video.Count);
  st := beam shr 1;
  if Video.States[st].CSync then Result := Result or $20;
  if (VideoMem <> nil) and (st > 0) and Video.States[st - 1].Display and
     (Video.States[st - 1].Line < Video.ShownLines) then
  begin
    { The byte on show: the frame buffer's page plus the video address, in
      words, and the half of the word by the half state. }
    dots := VideoMem[(LongWord(VideoLatch and $3F) shl 15) + 2 * LongWord(Video.States[st - 1].Address) +
      LongWord(beam and 1)];
    if (dots and $80) = 0 then Result := Result or $10;
  end;
  { The error bits are active low. }
  if SoftError then Result := Result and not $01;
  if ParityError then Result := Result and not $02;
  if BusTimeout then Result := Result and not $08;
end;

{ Which VIA and register an address reaches; Via is nil if none. The table is
  the bring-up decoding of the Python reference, used with --no-fdc or outside
  the I/O board's range. }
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

{ Charge the time an I/O access takes beyond an ordinary memory access: fixed
  clocks, waiting for the E clock, or a whole E clock in Turbo. }
procedure TLisaIO.AccessWait(Phys: LongWord);
begin
  if not FdcEnabled or (Phys < $FC0000) or (Phys > $FDFFFF) then Exit;
  if CycleTiming and ((Phys >= $FCE000) or
     (FastVias and (Phys >= $FCD800) and (Phys <= $FCDFFF))) then
    Inc(PendingCycles, IO_WAIT)
  else if CycleTiming and (Phys >= $FCD800) then PendingSync := True
  else Inc(PendingTicks);
end;

{ One I/O read: a slot card, a VIA, a control port, the floppy controller, the
  SCC, and last the bring-up answers. }
function TLisaIO.Read(Phys: LongWord): Integer;
var via: TVIA6522; reg: Integer; card: TParallelCard;
begin
  AccessWait(Phys);
  if Phys < $FCC000 then
  begin
    card := CardAt(Phys);
    if card <> nil then Exit(card.Read(Phys));
  end;
  reg := DecodeVia(Phys, via);
  if via <> nil then
  begin
    { Port A without handshake (register 15): no flags change [C, 6522]. }
    if FdcEnabled and (via = Via2) and (reg = 15) then
      Exit((via.Ora and via.DdrA) or (via.IraIn and not via.DdrA));
    { Port A of the parallel port with a drive attached: the data come from
      the drive. }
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
  { The vertical retrace switch and the status register. }
  case Phys of
    $FCE018: begin VrEnabled := False; VrPending := False; Exit(0); end;
    $FCE01A: begin VrEnabled := True; SerialPos := 0; Exit(0); end;
    $FCF801: Exit(StatusReg);
  end;
  if FdcEnabled then
    case Phys of
      $FCE000..$FCE006, $FCE014, $FCE016, $FCE01C, $FCE01E:
        begin ParityControl(Phys); Exit(0); end;
      { The memory error address latch; reading it clears the errors (all but
        the parity one). }
      $FCF000:
        begin
          SoftError := False; BusTimeout := False; VrPending := False;
          Exit((ErrAddr shr 5) and $FFFF);
        end;
    end;
  { The floppy controller's shared RAM. }
  if (Phys >= FDC_BASE) and (Phys <= FDC_LAST) then
  begin
    if FdcEnabled then Exit(Fdc.Read(Phys - FDC_BASE));
    if (Phys >= $FCC100) and (Phys <= $FCC1FF) then Exit($FF);
    Exit(0);
  end;
  { The SCC: odd addresses $FCD200-$FCD3FF, A1-A2 picking the register
    (B control, A control, B data, A data) [S: decoding beyond the ROM's
    four addresses]. }
  if FdcEnabled and (Phys >= $FCD200) and (Phys <= $FCD3FF) and Odd(Phys) then
    Exit(Scc.Read((Phys shr 1) and 3));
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

{ One I/O write, tried in the same order as Read. }
function TLisaIO.Write(Phys: LongWord; Value: LongWord): Boolean;
var via: TVIA6522; reg: Integer; card: TParallelCard;
begin
  AccessWait(Phys);
  if Phys < $FCC000 then
  begin
    card := CardAt(Phys);
    if card <> nil then
    begin
      card.Write(Phys, Byte(Value));
      Exit(True);
    end;
  end;
  reg := DecodeVia(Phys, via);
  if via <> nil then
  begin
    via.Write(reg, Byte(Value));
    { The keyboard VIA: COPS commands on port A, and the ProFile's reset line. }
    if FdcEnabled and (via = Via2) then
      case reg of
        15: via.Ora := Byte(Value);
        { The COPS takes a command when port A is driven (DDRA output). }
        3: if Byte(Value) <> 0 then Cops.Command(via.Ora);
        { PB7 driven low resets the ProFile (ROM DOCRES). }
        0, 2: if (HardDisk <> nil) and ((via.DdrB and $80) <> 0) and ((via.Orb and $80) = 0) then
                HardDisk.Reset;
      end;
    { The parallel port: data bytes and the command line. }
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
    $FCE01A: begin VrEnabled := True; SerialPos := 0; end;
    $FCE800: VideoLatch := Byte(Value);
  end;
  if FdcEnabled then
    case Phys of
      $FCE000..$FCE006, $FCE014, $FCE016, $FCE01C, $FCE01E: ParityControl(Phys);
    end;
  if FdcEnabled and (Phys >= $FCD200) and (Phys <= $FCD3FF) and Odd(Phys) then
    Scc.Write((Phys shr 1) and 3, Byte(Value));
  if FdcEnabled and (Phys >= FDC_BASE) and (Phys <= FDC_LAST) then Fdc.Write(Phys - FDC_BASE, Byte(Value));
  Result := (Phys >= $FC0000) and (Phys <= $FDFFFF);
  { A write cycle may trip a forced memory error even here. }
  if Result then WriteCycle(Phys);
end;

{ All of the chip's state. }
procedure TVIA6522.SyncState(S: TStateIO);
var n: Integer; b: Byte;
begin
  S.Section('via ' + Name);
  S.Block(Regs, SizeOf(Regs));
  S.B(DdrA); S.B(DdrB); S.B(Orb); S.B(Ora); S.B(IrbIn); S.B(IraIn); S.B(Ifr); S.B(Ier);
  n := S.Len(Length(InputQueue));
  if not S.Saving then SetLength(InputQueue, n);
  if n > 0 then S.Block(InputQueue[0], n);
  S.Bool(DirectInput); S.Bool(CopsReadyStub); S.I(CopsPolls);
  S.W(T1Counter); S.W(T1Latch); S.W(T2Counter); S.B(T2LatchLo); S.B(Acr);
  S.Bool(T1Armed);
  { T2Armed, and the two load flags (0 in states saved before them) }
  b := Ord(T2Armed) or (Ord(T1Load) shl 1) or (Ord(T2Load) shl 2);
  S.B(b);
  T2Armed := (b and 1) <> 0; T1Load := (b and 2) <> 0; T2Load := (b and 4) <> 0;
  S.B(Sr); S.I(SrCount); S.Bool(SrPhase); S.I(SrBits); S.Bool(SrRunning);
  S.Bool(Cb2); S.B(Pcr);
  S.Bool(Ca1Line); S.Bool(Ca2Line); S.Bool(Cb1Line); S.Bool(Cb2In);
  S.Bool(Ca2); S.Bool(Ca2Pulse); S.Bool(Cb2Pulse);
end;

{ Whether each port has a drive must match between the state and this run's
  options, since the drives are set up by the command line. }
procedure TParallelCard.SyncState(S: TStateIO);
var k: Integer; present: Boolean;
begin
  S.Section('card');
  S.I(Slot); S.L(Base);
  for k := 0 to 1 do
  begin
    Via[k].SyncState(S);
    S.Bool(BusyLine[k]);
    present := Drive[k] <> nil;
    S.Bool(present);
    if present <> (Drive[k] <> nil) then
      raise EStateError.CreateFmt('the state has %s hard disk on slot %d port %d: give the same --card-hd',
        [BoolToStr(present, 'a', 'no'), Slot + 1, k]);
    if present then Drive[k].SyncState(S);
  end;
end;

{ Everything in the I/O space, device by device. The order is the file format. }
procedure TLisaIO.SyncState(S: TStateIO);
var k, n: Integer; present: Boolean; flags: Byte;
begin
  S.Section('io');
  Via1.SyncState(S); Via2.SyncState(S);
  Fdc.SyncState(S);
  Cops.SyncState(S);
  Scc.SyncState(S);
  present := HardDisk <> nil;
  S.Bool(present);
  if present <> (HardDisk <> nil) then
    raise EStateError.CreateFmt('the state was saved %s a hard disk: give the same --hd (or none)',
      [BoolToStr(present, 'with', 'without')]);
  if present then HardDisk.SyncState(S);
  S.Bool(HdBusyLine); S.Bool(FdcEnabled); S.I(Cdd81Polls);
  S.Bool(VrEnabled); S.Bool(VrPending); S.B(VideoLatch);
  S.I(ScreenW); S.I(ScreenH); S.I(ScreenStride); S.Bool(SquarePixels);
  S.I(FrameTicks); S.Bool(FrameIrqDone);
  { The state may come from a model with another frame length. }
  if (FrameTicks < 0) or (FrameTicks >= 2 * Video.Count) then
    raise EStateError.Create('the state''s video frame does not fit this model''s'); S.Bool(CopsResetHigh); S.Q(Ticks);
  S.Bool(FastVias); S.Bool(FViaPhase);
  { PendingCycles in the high half, so states saved before it still load. }
  n := PendingTicks or (PendingCycles shl 16);
  S.I(n);
  PendingTicks := n and $FFFF; PendingCycles := n shr 16;
  S.I(SerialPos);
  { one byte, 0 or 1 in states saved before the soft errors }
  flags := Ord(ParityOn) or (Ord(SoftOn) shl 1) or (Ord(Diag1On) shl 2) or
    (Ord(SoftError) shl 3) or (Ord(BusTimeout) shl 4);
  S.B(flags);
  ParityOn := Odd(flags); SoftOn := (flags and 2) <> 0; Diag1On := (flags and 4) <> 0;
  SoftError := (flags and 8) <> 0; BusTimeout := (flags and 16) <> 0;
  S.Bool(WwpOn); S.Bool(ParityError); S.Bool(NmiPending);
  S.L(ErrAddr);
  n := S.Len(Length(BadParity));
  if not S.Saving then SetLength(BadParity, n);
  if n > 0 then S.Block(BadParity[0], n * SizeOf(LongWord));
  S.Block(SerialBits, SizeOf(SerialBits));
  S.L(SerialNumber);
  for k := 0 to 2 do
  begin
    present := Cards[k] <> nil;
    S.Bool(present);
    if present <> (Cards[k] <> nil) then
      raise EStateError.CreateFmt('the state has %s card in slot %d: give the same --card-hd and --card-slot',
        [BoolToStr(present, 'a', 'no'), k + 1]);
    if present then Cards[k].SyncState(S);
  end;
end;

end.
