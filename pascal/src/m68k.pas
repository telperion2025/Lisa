{ m68k.pas - Motorola 68000 interpreter core for the Lisa emulator.

  Written to the M68000 Programmer's Reference Manual (Motorola M68000PM/AD)
  and checked instruction by instruction against Musashi (see
  pascal/tests/cpuvec.pas). Only the 68000 is modeled: 68010+ opcodes raise
  illegal-instruction exceptions as on a real 68000.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit m68k;

{$mode objfpc}{$H+}{$R-}{$Q-}{$inline on}

interface

uses savestate, SysUtils;

type
  { Raised by a bus implementation for a failed access (Lisa MMU limit or
    invalid segment). The core turns it into a group 0 bus-error exception. }
  EM68kBusError = class(Exception)
  public
    Address: LongWord;
    IsWrite: Boolean;
    constructor Create(AAddress: LongWord; AIsWrite: Boolean);
  end;

  { A word or long access at an odd address (68000 address error, vector
    3). Fc is the function code: 1/5 user/supervisor data, 2/6 program. }
  EM68kAddressError = class(Exception)
  public
    Address: LongWord;
    IsWrite: Boolean;
    Fc: Byte;
    constructor Create(AAddress: LongWord; AIsWrite: Boolean; AFc: Byte);
  end;

  { Memory and I/O seen by the CPU. Addresses are 32-bit logical; the
    68000 drives 24 address lines, so implementations mask to 24 bits.
    Sup is the S bit at the time of the access (the Lisa MMU uses it). }
  TM68kBus = class
  public
    function Read8(Addr: LongWord; Sup: Boolean): Byte; virtual; abstract;
    function Read16(Addr: LongWord; Sup: Boolean): Word; virtual; abstract;
    function Read32(Addr: LongWord; Sup: Boolean): LongWord; virtual;
    function Fetch16(Addr: LongWord; Sup: Boolean): Word; virtual;
    procedure Write8(Addr: LongWord; Value: Byte; Sup: Boolean); virtual; abstract;
    procedure Write16(Addr: LongWord; Value: Word; Sup: Boolean); virtual; abstract;
    procedure Write32(Addr: LongWord; Value: LongWord; Sup: Boolean); virtual;
    procedure ResetDevices; virtual;
  end;

  TM68000 = class;
  { Called before each instruction with the CPU about to execute at PC.
    Return True to skip normal execution (the hook changed PC itself). }
  TM68kHook = function(Cpu: TM68000): Boolean of object;

  TM68000 = class
  { The bus the CPU was created with; it raises EM68kBusError when an access
    fails. }
  private
    FBus: TM68kBus;
    FOpPC: LongWord;            { address of the current instruction }
    { The current opcode word. It is also what the "instruction register" word
      of a bus or address error frame holds. }
    FOp: Word;
    FPrevOpPC: LongWord;        { address of the instruction before it }
    FOpFetch: Boolean;          { fetching an opcode (for bus errors) }
    FCyc: Integer;              { clock cycles of the current step }
    { The exceptions an opcode can cause by itself: an illegal pattern, a
      privileged instruction in user mode, and the unassigned $Axxx and $Fxxx
      lines. }
    procedure Illegal;
    procedure Privilege;
    procedure LineA;
    procedure LineF;
  public
    { The programmer's registers. Everything is public so that the tests, the
      debugger and saved states can reach them. }
    D, A: array[0..7] of LongWord;   { A[7] is the active stack pointer }
    USP, SSP: LongWord;              { the inactive one is held here }
    PC: LongWord;
    { SR: T and S bits, interrupt mask; CCR flags kept separately }
    SRHigh: Word;
    FX, FN, FZ, FV, FC: Boolean;
    { Set by STOP: no instruction runs until an interrupt arrives. }
    Stopped: Boolean;
    { Double bus fault: a bus error while stacking a bus-error frame halts
      the 68000 until reset. }
    Halted: Boolean;
    { Instructions executed since the start. }
    Steps: QWord;
    { 68000 clock cycles: the total, and those of the last step (its
      instruction, plus any exception or interrupt taken). Counted as
      Musashi counts them (cycles68k.inc and the data-dependent parts in
      Step). A step spent stopped counts STOP_CYCLES. }
    Cycles: QWord;
    LastCycles: Integer;
    LastException: Integer;          { vector taken by the last Step, or 0 }
    { Print each exception taken (except interrupts and TRAPs) on stderr:
      step, vector, the instruction's PC, the new PC and the SR. }
    ExcLog: Boolean;
    { If assigned, called before every instruction (breakpoints, traces). }
    Hook: TM68kHook;
    constructor Create(ABus: TM68kBus);
    { Status register access. Sup is the S bit; SR is assembled from SRHigh
      and the five separate condition flags, which are kept apart because
      nearly every instruction sets them and few read SR. }
    function Sup: Boolean; inline;
    function GetSR: Word;
    procedure SetSR(V: Word);
    function GetCCR: Byte; inline;
    procedure SetCCR(V: Word); inline;
    { The two stack pointers whichever is active: one of them is in A[7]. }
    function GetUSP: LongWord;
    function GetSSP: LongWord;
    procedure SetUSP(V: LongWord);
    procedure SetSSP(V: LongWord);
    { The processor's reset: load SSP and PC from addresses 0 and 4. }
    procedure Reset;
    { Execute one instruction. It does not catch bus or address errors, nor
      add up Cycles: Run does both. }
    procedure Step;
    { Run up to N instructions; returns the number executed. }
    function Run(N: QWord): QWord;
    { Take an exception: build the short frame (SR and PushPC) and jump
      through vector Vec. Exception_ has an underscore because Exception is
      the RTL's class. }
    procedure Exception_(Vec: Integer; PushPC: LongWord);
    { The two group 0 exceptions, which push a longer 14-byte frame. }
    procedure BusError(Addr: LongWord; IsWrite: Boolean);
    procedure AddressError(E: EM68kAddressError);
    { Offer an interrupt of the given level; it is ignored if the SR's mask
      blocks it. }
    procedure Interrupt(Level: Integer);
    property Bus: TM68kBus read FBus;
    property OpPC: LongWord read FOpPC;
    procedure SyncState(S: TStateIO);
  end;

{ The 68000's exception vector numbers; the vector's address is four times the
  number. TRAP #n uses 32 + n and an autovectored interrupt 24 + level. }
const
  VEC_BUS_ERROR = 2; VEC_ADDRESS_ERROR = 3; VEC_ILLEGAL = 4; VEC_ZERO_DIVIDE = 5;
  VEC_CHK = 6; VEC_TRAPV = 7; VEC_PRIVILEGE = 8; VEC_LINE_A = 10; VEC_LINE_F = 11;
  VEC_TRAP_BASE = 32; VEC_AUTOVECTOR_BASE = 24; VEC_TRACE = 9;

implementation

{ OP_CYCLES and EXC_CYCLES: the base cycles of each opcode and exception. }
{$I cycles68k.inc}

const
  { Clocks counted for a step spent stopped. }
  STOP_CYCLES = 4;

{ The addressing modes: Dn, An, (An), (An)+, -(An), d16(An), d8(An,Xn), abs.W,
  abs.L, d16(PC), d8(PC,Xn), immediate, and "no such mode". }
type
  TEAClass = (ecDn, ecAn, ecInd, ecPost, ecPre, ecDisp, ecIdx, ecAbsW, ecAbsL,
              ecPCDisp, ecPCIdx, ecImm, ecBad);
  TEAClasses = set of TEAClass;
  { Where an operand turns out to be, once its addressing mode has been worked
    out: a data register, an address register, memory, or in the instruction
    itself. }
  TEAKind = (ekD, ekA, ekMem, ekImm);
  TEA = record
    Kind: TEAKind;
    { The register's number, for ekD and ekA. }
    Reg: Integer;
    Addr: LongWord;    { memory address, or the immediate value }
    Prog: Boolean;     { PC-relative: read from the program space }
  end;

{ The groups of addressing modes the manual allows an instruction to use.
  "Data" leaves out An, "memory" both registers, "control" the modes with no
  fixed address (postincrement, predecrement, immediate), and "alterable"
  those that cannot be written (PC-relative, immediate). }
const
  EA_ALL: TEAClasses = [ecDn..ecImm];
  EA_DATA: TEAClasses = [ecDn, ecInd..ecImm];
  EA_MEM: TEAClasses = [ecInd..ecImm];
  EA_CONTROL: TEAClasses = [ecInd, ecDisp, ecIdx, ecAbsW, ecAbsL, ecPCDisp, ecPCIdx];
  EA_ALTERABLE: TEAClasses = [ecDn..ecAbsL];
  EA_DATA_ALT: TEAClasses = [ecDn, ecInd..ecAbsL];
  EA_MEM_ALT: TEAClasses = [ecInd..ecAbsL];
  EA_CTRL_ALT: TEAClasses = [ecInd, ecDisp, ecIdx, ecAbsW, ecAbsL];

  { Tables indexed by operand size, 0 byte, 1 word, 2 long: the mask of the
    operand's bits, and its sign bit. }
  SZMASK: array[0..2] of LongWord = ($FF, $FFFF, $FFFFFFFF);
  SZMSB: array[0..2] of LongWord = ($80, $8000, $80000000);

{ ---- bus defaults ---- }

constructor EM68kAddressError.Create(AAddress: LongWord; AIsWrite: Boolean; AFc: Byte);
begin
  inherited CreateFmt('address error at $%.6x', [AAddress and $FFFFFF]);
  Address := AAddress;
  IsWrite := AIsWrite;
  Fc := AFc;
end;

{ Raises the address error for a word or long access at an odd address. }
procedure OddAccess(Addr: LongWord; IsWrite, Sup, IsProgram: Boolean);
var fc: Byte;
begin
  { Function codes: 1 user data, 2 user program, 5 supervisor data, 6
    supervisor program. The S bit is worth 4. }
  if IsProgram then fc := 2 else fc := 1;
  if Sup then fc := fc or 4;
  raise EM68kAddressError.Create(Addr, IsWrite, fc);
end;

constructor EM68kBusError.Create(AAddress: LongWord; AIsWrite: Boolean);
begin
  inherited CreateFmt('bus error at $%.6x', [AAddress and $FFFFFF]);
  Address := AAddress;
  IsWrite := AIsWrite;
end;

{ The 68000 has a 16-bit data bus, so a long word is two word accesses, high
  word first. A bus may override this with something faster. }
function TM68kBus.Read32(Addr: LongWord; Sup: Boolean): LongWord;
var hi: LongWord;
begin
  hi := Read16(Addr, Sup);
  Result := (hi shl 16) or Read16(Addr + 2, Sup);
end;

{ By default an instruction fetch is an ordinary word read. }
function TM68kBus.Fetch16(Addr: LongWord; Sup: Boolean): Word;
begin
  Result := Read16(Addr, Sup);
end;

procedure TM68kBus.Write32(Addr: LongWord; Value: LongWord; Sup: Boolean);
begin
  Write16(Addr, Word(Value shr 16), Sup);
  Write16(Addr + 2, Word(Value), Sup);
end;

{ RESET pulses the reset line to the devices; a bus with devices overrides
  this. }
procedure TM68kBus.ResetDevices;
begin
end;

{ ---- helpers ---- }

{ Classify the 6-bit effective address field: modes 0 to 6 use the register
  field as a register; in mode 7 it picks the mode instead. }
function EAClassOf(Mode, Reg: Integer): TEAClass; inline;
begin
  case Mode of
    0: Result := ecDn;
    1: Result := ecAn;
    2: Result := ecInd;
    3: Result := ecPost;
    4: Result := ecPre;
    5: Result := ecDisp;
    6: Result := ecIdx;
  else
    case Reg of
      0: Result := ecAbsW;
      1: Result := ecAbsL;
      2: Result := ecPCDisp;
      3: Result := ecPCIdx;
      4: Result := ecImm;
    else
      Result := ecBad;
    end;
  end;
end;

{ Sign-extend the low byte of V to 32 bits. }
function SignExt8(V: LongWord): LongWord; inline;
begin
  Result := LongWord(LongInt(ShortInt(Byte(V))));
end;

{ MULU adds 2 cycles per 1 bit of the source, MULS 2 per change between
  adjacent bits (with a 0 below bit 0), as Musashi counts them. }
function MulCycles(Src: Word; Signed: Boolean): Integer;
var f, y: Integer;
begin
  Result := 0;
  y := Src;
  { f is the bit below the one being looked at: MULS's Booth recoding does an
    addition or subtraction wherever two neighbouring bits differ. }
  f := 0;
  while y <> 0 do
  begin
    if Signed then
    begin
      if (y and 1) <> f then begin Inc(Result, 2); f := 1 - f; end;
    end
    else if (y and 1) <> 0 then Inc(Result, 2);
    y := y shr 1;
  end;
end;

{ Sign-extend the low word of V to 32 bits. }
function SignExt16(V: LongWord): LongWord; inline;
begin
  Result := LongWord(LongInt(SmallInt(Word(V))));
end;

{ ---- TM68000 ---- }

constructor TM68000.Create(ABus: TM68kBus);
begin
  inherited Create;
  FBus := ABus;
  { Supervisor mode with all interrupts masked, as after a reset. }
  SRHigh := $2700;
end;

function TM68000.Sup: Boolean;
begin
  Result := (SRHigh and $2000) <> 0;
end;

{ Pack the flags into a CCR byte: C is bit 0, V 1, Z 2, N 3, X 4. }
function TM68000.GetCCR: Byte;
begin
  Result := Ord(FC) or (Ord(FV) shl 1) or (Ord(FZ) shl 2) or (Ord(FN) shl 3) or
            (Ord(FX) shl 4);
end;

{ Unpack them; the three undefined bits are dropped. }
procedure TM68000.SetCCR(V: Word);
begin
  FC := (V and 1) <> 0;
  FV := (V and 2) <> 0;
  FZ := (V and 4) <> 0;
  FN := (V and 8) <> 0;
  FX := (V and 16) <> 0;
end;

function TM68000.GetSR: Word;
begin
  { $A700 is the implemented part of the high byte: T, S and the three mask
    bits. }
  Result := (SRHigh and $A700) or GetCCR;
end;

{ Changing the S bit also changes which stack pointer is A7: put away the one
  in use and bring in the other. }
procedure TM68000.SetSR(V: Word);
var wasSup, nowSup: Boolean;
begin
  wasSup := Sup;
  nowSup := (V and $2000) <> 0;
  if wasSup <> nowSup then
    if wasSup then
    begin
      SSP := A[7];
      A[7] := USP;
    end
    else
    begin
      USP := A[7];
      A[7] := SSP;
    end;
  SRHigh := V and $A700;
  SetCCR(V);
end;

function TM68000.GetUSP: LongWord;
begin
  if Sup then Result := USP else Result := A[7];
end;

function TM68000.GetSSP: LongWord;
begin
  if Sup then Result := A[7] else Result := SSP;
end;

procedure TM68000.SetUSP(V: LongWord);
begin
  if Sup then USP := V else A[7] := V;
end;

procedure TM68000.SetSSP(V: LongWord);
begin
  if Sup then A[7] := V else SSP := V;
end;

{ Leaves D0-D7 and A0-A6 as they were, as the hardware does. }
procedure TM68000.Reset;
begin
  SRHigh := $2700;
  FX := False; FN := False; FZ := False; FV := False; FC := False;
  Stopped := False;
  Halted := False;
  A[7] := FBus.Read32(0, True);
  PC := FBus.Read32(4, True);
end;

procedure TM68000.Exception_(Vec: Integer; PushPC: LongWord);
var old: Word;
begin
  LastException := Vec;
  { An interrupt (or address error) adds its cycles to the step; an
    exception raised by the instruction replaces the instruction's (as
    Musashi does). }
  if ((Vec >= 24) and (Vec <= 31)) or (Vec = 3) or (Vec = VEC_TRACE) then Inc(FCyc, EXC_CYCLES[Vec])
  else FCyc := EXC_CYCLES[Vec and $FF];
  { SR as it was when the exception came: this is what is pushed. }
  old := GetSR;
  if ExcLog and not ((Vec >= 24) and (Vec <= 47)) then
    WriteLn(StdErr, 'exception: step ', Steps, ' vector ', Vec, ' at ',
      HexStr(FOpPC and $FFFFFF, 6), ' pushed PC ', HexStr(PushPC and $FFFFFF, 6),
      ' SR ', HexStr(old, 4));
  SetSR((old or $2000) and not $8000);   { supervisor, trace off }
  A[7] := A[7] - 4;
  { An odd supervisor stack cannot take the frame: that is an address error of
    its own. }
  if (A[7] and 1) <> 0 then OddAccess(A[7], True, True, False);
  { Push the PC, then SR, and continue at the address in the vector table. }
  FBus.Write32(A[7], PushPC, True);
  A[7] := A[7] - 2;
  FBus.Write16(A[7], old, True);
  PC := FBus.Read32(LongWord(Vec) * 4, True);
  { Any exception ends STOP. }
  Stopped := False;
end;

procedure TM68000.BusError(Addr: LongWord; IsWrite: Boolean);
{ Group 0 frame (68000): PC, SR, instruction register, access address,
  special status word (R/W, I/N, function code). The pushed PC is an
  approximation of the 68000's (it varies with the instruction); [S].

  A fault fetching the first word at the target of a jump is the one the
  Lisa OS recovers from: that is how it loads absent code segments. Its
  handler (OS/SOURCE-EXCEPASM.TEXT, BUS_ERR) reads the instruction register,
  which still holds the jump, and backs the pushed PC up to re-run the
  jump: by 2 for RTS, JMP abs.L, JMP (An) and JSR (An), 4 for JSR d16(An)
  and 6 for JSR abs.L; for RTE it uses the access address; after RTS it
  also moves USP back by 4. So on the 68000 the jump has not pushed its
  return address and the pushed PC is these distances past the jump [C,
  from the OS handler]. Here the jump has run in full, so a JSR's push is
  undone and the PC is set to match. }
var old, ssw, fcode: Word; ret: LongWord;
begin
  { Work out the PC to push. By default it is the PC after the words fetched
    so far; the two cases below correct it for the faults the OS restarts. }
  ret := PC;
  if FOpFetch then
  begin
    FOpFetch := False;
    ret := FOpPC + 2;                   { [S] other transfers }
    { What was fetching: RTS, RTE, JMP abs.L and JMP (An), then JSR (An), JSR
      d16(An) and JSR abs.L. A[7] + 4 takes back the return address the JSR
      has already pushed. }
    case FOp of
      $4E75, $4E73, $4EF9, $4ED0..$4ED7: ret := FPrevOpPC + 2;
      $4E90..$4E97: begin ret := FPrevOpPC + 2; A[7] := A[7] + 4; end;
      $4EA8..$4EAF: begin ret := FPrevOpPC + 4; A[7] := A[7] + 4; end;
      $4EB9: begin ret := FPrevOpPC + 6; A[7] := A[7] + 4; end;
    end;
  end
  else if (FOp shr 8) = $4A then
    { A data fault in a TST: the OS grows the stack on a fault in the
      probe TST.W d16(A7) that Lisa Pascal puts at procedure entry, and
      re-runs the probe after backing the pushed PC up by 2 (BUS_ERR in
      OS/SOURCE-EXCEPASM.TEXT). So the 68000 pushes the address of the
      word after the opcode here, whatever the addressing mode [C, from
      the OS handler]. }
    ret := FOpPC + 2;
  { The step costs only the exception; the instruction's own cycles are
    dropped. }
  FCyc := EXC_CYCLES[2];
  old := GetSR;
  if ExcLog then
    WriteLn(StdErr, 'bus error: step ', Steps, ' at ', HexStr(FOpPC and $FFFFFF, 6),
      ' address ', HexStr(Addr and $FFFFFF, 6), ' write ', IsWrite, ' SR ', HexStr(old, 4));
  SetSR((old or $2000) and not $8000);
  { The special status word: the function code in bits 2-0 and R/W (1 for a
    read) in bit 4. The function code is taken as data space always. }
  if (old and $2000) <> 0 then fcode := 5 else fcode := 1;
  ssw := fcode;
  if not IsWrite then ssw := ssw or $10;
  { Push the 14 bytes: PC, SR, opcode, access address, status word. If one of
    these writes faults too, Run halts the CPU. }
  A[7] := A[7] - 4;
  FBus.Write32(A[7], ret, True);
  A[7] := A[7] - 2;
  FBus.Write16(A[7], old, True);
  A[7] := A[7] - 2;
  FBus.Write16(A[7], FOp, True);
  A[7] := A[7] - 4;
  FBus.Write32(A[7], Addr, True);
  A[7] := A[7] - 2;
  FBus.Write16(A[7], ssw, True);
  PC := FBus.Read32(VEC_BUS_ERROR * 4, True);
  Stopped := False;
end;

{ Address error (68000 PRM 6.3.9): the group 0 frame of a bus error, with
  the access address and function code of the odd access. As Musashi
  does: the PC pushed is the PC after the words fetched so far, the
  instruction's cycles are dropped for the exception's 50, and an odd
  supervisor stack while stacking the frame halts the CPU. }
procedure TM68000.AddressError(E: EM68kAddressError);
var old, ssw: Word;
begin
  LastException := VEC_ADDRESS_ERROR;
  FCyc := EXC_CYCLES[VEC_ADDRESS_ERROR];
  old := GetSR;
  if ExcLog then
    WriteLn(StdErr, 'address error: step ', Steps, ' at ', HexStr(FOpPC and $FFFFFF, 6),
      ' address ', HexStr(E.Address and $FFFFFF, 6), ' write ', E.IsWrite, ' SR ', HexStr(old, 4));
  SetSR((old or $2000) and not $8000);
  { Build the status word from the access that failed. }
  ssw := E.Fc;
  if not E.IsWrite then ssw := ssw or $10;
  { The same 14-byte frame as BusError's. }
  A[7] := A[7] - 4;
  if (A[7] and 1) <> 0 then raise EM68kBusError.Create(A[7], True);   { double fault }
  FBus.Write32(A[7], PC, True);
  A[7] := A[7] - 2;
  FBus.Write16(A[7], old, True);
  A[7] := A[7] - 2;
  FBus.Write16(A[7], FOp, True);
  A[7] := A[7] - 4;
  FBus.Write32(A[7], E.Address, True);
  A[7] := A[7] - 2;
  FBus.Write16(A[7], ssw, True);
  PC := FBus.Read32(VEC_ADDRESS_ERROR * 4, True);
  Stopped := False;
end;

{ Level 7 cannot be masked; the others need a level above the mask. Taking the
  interrupt raises the mask to its level, so that only a higher one can
  interrupt the handler. }
procedure TM68000.Interrupt(Level: Integer);
var mask: Integer;
begin
  mask := (SRHigh shr 8) and 7;
  if (Level < 7) and (Level <= mask) then Exit;
  Exception_(VEC_AUTOVECTOR_BASE + Level, PC);
  SRHigh := (SRHigh and not $0700) or Word(Level shl 8);
end;

{ These four push the PC of the offending instruction itself, not the next
  one, so a handler can look at the opcode or emulate it. }
procedure TM68000.Illegal;
begin
  Exception_(VEC_ILLEGAL, FOpPC);
end;

procedure TM68000.Privilege;
begin
  Exception_(VEC_PRIVILEGE, FOpPC);
end;

procedure TM68000.LineA;
begin
  Exception_(VEC_LINE_A, FOpPC);
end;

procedure TM68000.LineF;
begin
  Exception_(VEC_LINE_F, FOpPC);
end;

{ The main loop. The try block is outside the inner loop, because setting up
  an exception frame for each instruction would cost speed; after a bus or
  address error the outer loop simply goes round again. }
function TM68000.Run(N: QWord): QWord;
var done: QWord;
begin
  done := 0;
  while done < N do
  begin
    try
      while done < N do
      begin
        Step;
        Inc(done);
        Inc(Cycles, FCyc);
        LastCycles := FCyc;
      end;
    except
      { The failed instruction still counts as one. A further error while the
        frame is being pushed is a double bus fault: the CPU halts. }
      on E: EM68kAddressError do
      begin
        Inc(done);
        try
          AddressError(E);
          Inc(Cycles, FCyc);
          LastCycles := FCyc;
        except
          on EM68kBusError do begin Halted := True; Stopped := True; end;
          on EM68kAddressError do begin Halted := True; Stopped := True; end;
        end;
        if Halted then Break;
      end;
      on E: EM68kBusError do
      begin
        Inc(done);
        try
          BusError(E.Address, E.IsWrite);
          Inc(Cycles, FCyc);
          LastCycles := FCyc;
        except
          on EM68kBusError do
          begin
            Halted := True;
            Stopped := True;
          end;
        end;
        if Halted then Break;
      end;
    end;
  end;
  Result := done;
end;

{ One instruction: fetch the opcode, then dispatch on its top four bits to one
  of the LineN routines nested below. The nested helpers share op and the
  CPU's registers. }
procedure TM68000.Step;
var
  op: Word;
  tracing: Boolean;

  { The next word of the instruction stream; the PC moves past it. }
  function Fetch16: Word; inline;
  begin
    if (PC and 1) <> 0 then OddAccess(PC, False, Sup, True);
    Result := FBus.Fetch16(PC, Sup);
    PC := PC + 2;
  end;

  { Two words, high word first. They are fetched in separate statements
    because the order of evaluation inside one expression is not guaranteed. }
  function Fetch32: LongWord; inline;
  var hi: LongWord;
  begin
    hi := Fetch16;
    Result := (hi shl 16) or Fetch16;
  end;

  { Operand access of a given size (0 byte, 1 word, 2 long). Bytes may be at
    any address; words and longs must be at an even one. }
  function ReadMem(Addr: LongWord; Size: Integer): LongWord; inline;
  begin
    if (Size <> 0) and ((Addr and 1) <> 0) then OddAccess(Addr, False, Sup, False);
    case Size of
      0: Result := FBus.Read8(Addr, Sup);
      1: Result := FBus.Read16(Addr, Sup);
    else
      Result := FBus.Read32(Addr, Sup);
    end;
  end;

  procedure WriteMem(Addr: LongWord; Size: Integer; V: LongWord); inline;
  begin
    if (Size <> 0) and ((Addr and 1) <> 0) then OddAccess(Addr, True, Sup, False);
    case Size of
      0: FBus.Write8(Addr, Byte(V), Sup);
      1: FBus.Write16(Addr, Word(V), Sup);
    else
      FBus.Write32(Addr, V, Sup);
    end;
  end;

  { Push and pop on the active stack, through A7. }
  procedure Push32(V: LongWord);
  begin
    A[7] := A[7] - 4;
    if (A[7] and 1) <> 0 then OddAccess(A[7], True, Sup, False);
    FBus.Write32(A[7], V, Sup);
  end;

  function Pop16: Word;
  begin
    if (A[7] and 1) <> 0 then
    begin                                    { as Musashi: A7 moves first }
      A[7] := A[7] + 2;
      OddAccess(A[7] - 2, False, Sup, False);
    end;
    Result := FBus.Read16(A[7], Sup);
    A[7] := A[7] + 2;
  end;

  function Pop32: LongWord;
  begin
    if (A[7] and 1) <> 0 then
    begin                                    { as Musashi: A7 moves first }
      A[7] := A[7] + 4;
      OddAccess(A[7] - 4, False, Sup, False);
    end;
    Result := FBus.Read32(A[7], Sup);
    A[7] := A[7] + 4;
  end;

  { brief extension word index: base + d8 + Xn }
  function IndexAddr(Base: LongWord): LongWord;
  var ext: Word; idx: LongWord; r: Integer;
  begin
    { The extension word: bit 15 is D or A, bits 14-12 the register, bit 11
      whether all 32 bits of it are used or only the sign-extended low word,
      and bits 7-0 a signed displacement. }
    ext := Fetch16;
    r := (ext shr 12) and 7;
    if (ext and $8000) <> 0 then idx := A[r] else idx := D[r];
    if (ext and $0800) = 0 then idx := SignExt16(idx);
    Result := Base + SignExt8(ext) + idx;
  end;

  { Resolve an effective address. Size 0/1/2 (byte/word/long) sets the
    increment for (An)+/-(An) and the immediate width. }
  { The side effects (moving An, fetching extension words) happen here, once,
    so an instruction that reads and then writes the same operand calls this
    once and GetEA and SetEA after it. }
  function ResolveEA(Mode, Reg, Size: Integer): TEA;
  var step: LongWord; base: LongWord;
  begin
    Result.Reg := Reg;
    Result.Prog := False;
    case Mode of
      0: Result.Kind := ekD;
      1: Result.Kind := ekA;
      2: begin Result.Kind := ekMem; Result.Addr := A[Reg]; end;
      { Postincrement: use the address, then step past the operand. Bytes on
        A7 step by 2 to keep the stack even. }
      3: begin
           Result.Kind := ekMem;
           if Size = 0 then begin if Reg = 7 then step := 2 else step := 1; end
           else if Size = 1 then step := 2 else step := 4;
           Result.Addr := A[Reg];
           A[Reg] := A[Reg] + step;
         end;
      { Predecrement: step back first, then use the address. }
      4: begin
           Result.Kind := ekMem;
           if Size = 0 then begin if Reg = 7 then step := 2 else step := 1; end
           else if Size = 1 then step := 2 else step := 4;
           A[Reg] := A[Reg] - step;
           Result.Addr := A[Reg];
         end;
      5: begin Result.Kind := ekMem; Result.Addr := A[Reg] + SignExt16(Fetch16); end;
      6: begin Result.Kind := ekMem; Result.Addr := IndexAddr(A[Reg]); end;
    else
      Result.Kind := ekMem;
      { Mode 7: absolute word (sign-extended), absolute long, the two
        PC-relative modes (relative to the extension word's own address, hence
        base is taken before the fetch) and immediate. }
      case Reg of
        0: Result.Addr := SignExt16(Fetch16);
        1: Result.Addr := Fetch32;
        2: begin base := PC; Result.Addr := base + SignExt16(Fetch16); Result.Prog := True; end;
        3: begin base := PC; Result.Addr := IndexAddr(base); Result.Prog := True; end;
        4: begin
             Result.Kind := ekImm;
             if Size = 2 then Result.Addr := Fetch32
             else if Size = 1 then Result.Addr := Fetch16
             else Result.Addr := Fetch16 and $FF;
           end;
      end;
    end;
  end;

  { Read a resolved operand, zero-extended to 32 bits. }
  function GetEA(const E: TEA; Size: Integer): LongWord;
  begin
    case E.Kind of
      ekD: Result := D[E.Reg] and SZMASK[Size];
      ekA: Result := A[E.Reg] and SZMASK[Size];
      ekImm: Result := E.Addr and SZMASK[Size];
    else
      { An odd PC-relative address reports the program function code. }
      if E.Prog and (Size <> 0) and ((E.Addr and 1) <> 0) then OddAccess(E.Addr, False, Sup, True);
      Result := ReadMem(E.Addr, Size);
    end;
  end;

  { Write a resolved operand. A byte or word written to Dn leaves the rest of
    the register alone; An is always written in full. }
  procedure SetEA(const E: TEA; Size: Integer; V: LongWord);
  begin
    case E.Kind of
      ekD: D[E.Reg] := (D[E.Reg] and not SZMASK[Size]) or (V and SZMASK[Size]);
      ekA: A[E.Reg] := V;
      ekMem: WriteMem(E.Addr, Size, V);
    end;
  end;

  { N and Z from a result of the given size. }
  procedure SetNZ(V: LongWord; Size: Integer); inline;
  begin
    V := V and SZMASK[Size];
    FN := (V and SZMSB[Size]) <> 0;
    FZ := V = 0;
  end;

  { The flags of MOVE and the logical operations: N and Z from the result, V
    and C cleared, X untouched. }
  procedure LogicFlags(V: LongWord; Size: Integer); inline;
  begin
    SetNZ(V, Size);
    FV := False;
    FC := False;
  end;

  { Dst + Src (+ X), with all the flags. The carry and overflow formulas are
    the ones in the manual's condition code table, taken at the operand's sign
    bit. For ADDX, Z is only ever cleared, so that a multi-word sum tests zero
    over all its words. }
  function DoAdd(Dst, Src: LongWord; Size: Integer; WithX: Boolean): LongWord;
  var r, m: LongWord;
  begin
    m := SZMSB[Size];
    Dst := Dst and SZMASK[Size];
    Src := Src and SZMASK[Size];
    r := Dst + Src;
    if WithX and FX then r := r + 1;
    r := r and SZMASK[Size];
    FC := (((Src and Dst) or (not r and (Src or Dst))) and m) <> 0;
    FV := (((Src xor r) and (Dst xor r)) and m) <> 0;
    FX := FC;
    FN := (r and m) <> 0;
    { ADDX: a zero result leaves Z as the lower words set it. }
    if WithX then begin if r <> 0 then FZ := False; end
    else FZ := r = 0;
    Result := r;
  end;

  { Dst - Src; SetX false for CMP }
  function DoSub(Dst, Src: LongWord; Size: Integer; WithX, SetX: Boolean): LongWord;
  var r, m: LongWord;
  begin
    m := SZMSB[Size];
    Dst := Dst and SZMASK[Size];
    Src := Src and SZMASK[Size];
    r := Dst - Src;
    if WithX and FX then r := r - 1;
    r := r and SZMASK[Size];
    { C is the borrow; V is set when the operands' signs differ and the
      result's sign is not that of Dst. }
    FC := (((Src and not Dst) or (r and not Dst) or (Src and r)) and m) <> 0;
    FV := (((Src xor Dst) and (r xor Dst)) and m) <> 0;
    if SetX then FX := FC;
    FN := (r and m) <> 0;
    if WithX then begin if r <> 0 then FZ := False; end
    else FZ := r = 0;
    Result := r;
  end;

  { The sixteen conditions of Bcc, DBcc and Scc, in opcode order: T, F, HI,
    LS, CC, CS, NE, EQ, VC, VS, PL, MI, GE, LT, GT, LE. }
  function Cond(CC: Integer): Boolean;
  begin
    case CC of
      0: Result := True;
      1: Result := False;
      2: Result := not FC and not FZ;
      3: Result := FC or FZ;
      4: Result := not FC;
      5: Result := FC;
      6: Result := not FZ;
      7: Result := FZ;
      8: Result := not FV;
      9: Result := FV;
      10: Result := not FN;
      11: Result := FN;
      12: Result := FN = FV;
      13: Result := FN <> FV;
      14: Result := (FN = FV) and not FZ;
    else
      Result := FZ or (FN <> FV);
    end;
  end;

  { Whether the addressing mode is one the instruction allows; if it is not,
    the opcode is illegal. }
  function ModeOK(Mode, Reg: Integer; const Allowed: TEAClasses): Boolean; inline;
  begin
    Result := EAClassOf(Mode, Reg) in Allowed;
  end;

  { Line 0: immediate arithmetic and logic (ORI, ANDI, SUBI, ADDI, EORI,
    CMPI), the bit instructions and MOVEP. }
  { ---------------- line 0 ---------------- }
  procedure Line0;
  var mode, reg, size, bitn, dn, opm: Integer;
      e: TEA; imm, v, r, addr: LongWord; sz: Integer; w: Word;
  begin
    mode := (op shr 3) and 7;
    reg := op and 7;
    { Bit 8 set: a bit instruction with its number in Dn, or MOVEP, which uses
      the An mode a bit instruction cannot. }
    if (op and $0100) <> 0 then
    begin
      dn := (op shr 9) and 7;
      if mode = 1 then
      begin                                  { MOVEP }
        { MOVEP moves a word or long to or from every other byte, for 8-bit
          devices on one half of the bus. opm: 4 word from memory, 5 long from
          memory, 6 word to memory, 7 long to memory. }
        opm := (op shr 6) and 7;
        addr := A[reg] + SignExt16(Fetch16);
        case opm of
          4: begin
               w := (FBus.Read8(addr, Sup) shl 8) or FBus.Read8(addr + 2, Sup);
               D[dn] := (D[dn] and $FFFF0000) or w;
             end;
          5: D[dn] := (LongWord(FBus.Read8(addr, Sup)) shl 24) or
                      (LongWord(FBus.Read8(addr + 2, Sup)) shl 16) or
                      (LongWord(FBus.Read8(addr + 4, Sup)) shl 8) or
                      FBus.Read8(addr + 6, Sup);
          6: begin
               FBus.Write8(addr, Byte(D[dn] shr 8), Sup);
               FBus.Write8(addr + 2, Byte(D[dn]), Sup);
             end;
          7: begin
               FBus.Write8(addr, Byte(D[dn] shr 24), Sup);
               FBus.Write8(addr + 2, Byte(D[dn] shr 16), Sup);
               FBus.Write8(addr + 4, Byte(D[dn] shr 8), Sup);
               FBus.Write8(addr + 6, Byte(D[dn]), Sup);
             end;
        end;
        Exit;
      end;
      { dynamic bit operations }
      { opm: 0 BTST, 1 BCHG, 2 BCLR, 3 BSET. BTST only reads, so it allows
        more addressing modes. }
      opm := (op shr 6) and 3;
      if opm = 0 then
      begin
        if not ModeOK(mode, reg, EA_DATA) then begin Illegal; Exit; end;
      end
      else if not ModeOK(mode, reg, EA_DATA_ALT) then begin Illegal; Exit; end;
      { On a data register the bit number is modulo 32 and the operand long;
        in memory it is modulo 8 and the operand a byte. }
      bitn := D[dn];
      if mode = 0 then begin sz := 2; bitn := bitn and 31; end
      else begin sz := 0; bitn := bitn and 7; end;
      e := ResolveEA(mode, reg, sz);
      v := GetEA(e, sz);
      { Z shows the bit as it was before the change. }
      FZ := (v and (LongWord(1) shl bitn)) = 0;
      case opm of
        1: SetEA(e, sz, v xor (LongWord(1) shl bitn));
        2: SetEA(e, sz, v and not (LongWord(1) shl bitn));
        3: SetEA(e, sz, v or (LongWord(1) shl bitn));
      end;
      Exit;
    end;

    { Bits 11-9 pick the operation; 4 is a bit instruction whose number is in
      the next word, 7 does not exist on the 68000. }
    case (op shr 9) and 7 of
      4: begin                               { static bit operations }
           opm := (op shr 6) and 3;
           if opm = 0 then
           begin
             if not ModeOK(mode, reg, EA_DATA - [ecImm]) then begin Illegal; Exit; end;
           end
           else if not ModeOK(mode, reg, EA_DATA_ALT) then begin Illegal; Exit; end;
           bitn := Fetch16 and $FF;
           if mode = 0 then begin sz := 2; bitn := bitn and 31; end
           else begin sz := 0; bitn := bitn and 7; end;
           e := ResolveEA(mode, reg, sz);
           v := GetEA(e, sz);
           FZ := (v and (LongWord(1) shl bitn)) = 0;
           case opm of
             1: SetEA(e, sz, v xor (LongWord(1) shl bitn));
             2: SetEA(e, sz, v and not (LongWord(1) shl bitn));
             3: SetEA(e, sz, v or (LongWord(1) shl bitn));
           end;
           Exit;
         end;
      7: begin Illegal; Exit; end;
    end;

    { 0 byte, 1 word, 2 long, as everywhere in this file. }
    size := (op shr 6) and 3;
    { to CCR / SR }
    { ORI, ANDI and EORI with the immediate mode as destination mean CCR (byte
      size) or SR (word size, privileged). }
    if (mode = 7) and (reg = 4) then
    begin
      case op of
        $003C, $023C, $0A3C:
          begin
            w := Fetch16 and $1F;
            case op of
              $003C: SetCCR(GetCCR or w);
              $023C: SetCCR(GetCCR and w);
            else
              SetCCR(GetCCR xor w);
            end;
          end;
        $007C, $027C, $0A7C:
          begin
            if not Sup then begin Privilege; Exit; end;
            w := Fetch16;
            case op of
              $007C: SetSR(GetSR or w);
              $027C: SetSR(GetSR and w);
            else
              SetSR(GetSR xor w);
            end;
          end;
      else
        Illegal;
      end;
      Exit;
    end;
    { The ordinary case: an immediate value of the operand's size, then the
      destination's extension words. }
    if (size = 3) or not ModeOK(mode, reg, EA_DATA_ALT) then begin Illegal; Exit; end;
    if size = 2 then imm := Fetch32
    else if size = 1 then imm := Fetch16
    else imm := Fetch16 and $FF;
    e := ResolveEA(mode, reg, size);
    v := GetEA(e, size);
    { 0 ORI, 1 ANDI, 2 SUBI, 3 ADDI, 5 EORI, 6 CMPI (flags only, nothing is
      written back). }
    case (op shr 9) and 7 of
      0: begin r := v or imm; LogicFlags(r, size); SetEA(e, size, r); end;
      1: begin r := v and imm; LogicFlags(r, size); SetEA(e, size, r); end;
      2: begin r := DoSub(v, imm, size, False, True); SetEA(e, size, r); end;
      3: begin r := DoAdd(v, imm, size, False); SetEA(e, size, r); end;
      5: begin r := v xor imm; LogicFlags(r, size); SetEA(e, size, r); end;
      6: DoSub(v, imm, size, False, False);
    else
      Illegal;
    end;
  end;

  { Lines 1 (byte), 3 (word) and 2 (long). The destination field has its
    register and mode the other way round from every other instruction. }
  { ---------------- MOVE ---------------- }
  procedure LineMove;
  var size, smode, sreg, dmode, dreg: Integer; es, ed: TEA; v: LongWord;
  begin
    case op shr 12 of
      1: size := 0;
      3: size := 1;
    else
      size := 2;
    end;
    smode := (op shr 3) and 7; sreg := op and 7;
    dmode := (op shr 6) and 7; dreg := (op shr 9) and 7;
    if not ModeOK(smode, sreg, EA_ALL) or ((size = 0) and (smode = 1)) then
    begin Illegal; Exit; end;
    { MOVEA always writes all 32 bits and leaves the flags alone. There is no
      byte form. }
    if dmode = 1 then
    begin                                    { MOVEA }
      if size = 0 then begin Illegal; Exit; end;
      es := ResolveEA(smode, sreg, size);
      v := GetEA(es, size);
      if size = 1 then v := SignExt16(v);
      A[dreg] := v;
      Exit;
    end;
    if not ModeOK(dmode, dreg, EA_DATA_ALT) then begin Illegal; Exit; end;
    { The source is read completely before the destination address is worked
      out, so MOVE (A0)+,-(A0) sees the changes in the right order. }
    es := ResolveEA(smode, sreg, size);
    v := GetEA(es, size);
    ed := ResolveEA(dmode, dreg, size);
    { MOVE.L to -(An) writes the low word first, so an odd address faults
      2 bytes up (as Musashi) }
    if (size = 2) and (dmode = 4) and ((ed.Addr and 1) <> 0) then OddAccess(ed.Addr + 2, True, Sup, False);
    SetEA(ed, size, v);                      { flags after the write (an address error leaves them) }
    LogicFlags(v, size);
  end;

  { Move several registers at once; the mask word after the opcode has one bit
    for each. }
  { ---------------- MOVEM ---------------- }
  procedure Movem;
  var mode, reg, sz, i, n: Integer; mask: Word; e: TEA; addr, inc, v: LongWord;
  begin
    mode := (op shr 3) and 7; reg := op and 7;
    { Bit 6 picks long or word; inc is the distance between registers in
      memory. }
    if (op and $40) <> 0 then begin sz := 2; inc := 4; end else begin sz := 1; inc := 2; end;
    if (op and $0400) = 0 then
    begin                                    { registers to memory }
      if not (ModeOK(mode, reg, EA_CTRL_ALT) or (mode = 4)) then begin Illegal; Exit; end;
      mask := Fetch16;
      { -(An): registers go out from A7 down to D0 with the mask reversed, so
        that memory ends up in the same order as with the other modes. An is
        updated only at the end, so a stored An has its old value. }
      if mode = 4 then
      begin
        addr := A[reg];
        for i := 0 to 15 do
          if (mask and (1 shl i)) <> 0 then
          begin
            n := 15 - i;                       { bit 0 = A7 ... bit 15 = D0 }
            addr := addr - inc;
            if n >= 8 then v := A[n - 8] else v := D[n];
            { long words go low word first (as Musashi): an odd address
              faults 2 bytes up }
            if (sz = 2) and ((addr and 1) <> 0) then OddAccess(addr + 2, True, Sup, False);
            WriteMem(addr, sz, v);
          end;
        A[reg] := addr;
      end
      else
      begin
        e := ResolveEA(mode, reg, sz);
        addr := e.Addr;
        { The other modes: bit 0 is D0, bit 15 is A7, going up in memory. }
        for i := 0 to 15 do
          if (mask and (1 shl i)) <> 0 then
          begin
            if i >= 8 then v := A[i - 8] else v := D[i];
            WriteMem(addr, sz, v);
            addr := addr + inc;
          end;
      end;
    end
    else
    begin                                    { memory to registers }
      if not (ModeOK(mode, reg, EA_CONTROL) or (mode = 3)) then begin Illegal; Exit; end;
      mask := Fetch16;
      if mode = 3 then addr := A[reg]
      else begin e := ResolveEA(mode, reg, sz); addr := e.Addr; end;
      { Loading: words are sign-extended to the whole register, data registers
        too. With (An)+ the address register ends after the last item, even if
        it was itself in the list. }
      for i := 0 to 15 do
        if (mask and (1 shl i)) <> 0 then
        begin
          if (mode = 7) and (reg >= 2) and ((addr and 1) <> 0) then
            OddAccess(addr, False, Sup, True);   { PC-relative: program space }
          v := ReadMem(addr, sz);
          if sz = 1 then v := SignExt16(v);
          if i >= 8 then A[i - 8] := v else D[i] := v;
          addr := addr + inc;
        end;
      if mode = 3 then A[reg] := addr;
    end;
  end;

  { Line 4: the miscellaneous instructions. Bits 11-8 pick the group. }
  { ---------------- line 4 ---------------- }
  procedure Line4;
  var mode, reg, size: Integer; e: TEA; v, res, addr: LongWord; w: Word;
      src, bound: LongInt;
  begin
    mode := (op shr 3) and 7; reg := op and 7;
    if (op and $0100) <> 0 then
    begin
      if (op and $01C0) = $01C0 then
      begin                                  { LEA }
        if not ModeOK(mode, reg, EA_CONTROL) then begin Illegal; Exit; end;
        e := ResolveEA(mode, reg, 2);
        A[(op shr 9) and 7] := e.Addr;
      end
      else if (op and $01C0) = $0180 then
      begin                                  { CHK.W }
        if not ModeOK(mode, reg, EA_DATA) then begin Illegal; Exit; end;
        { CHK traps if Dn's low word is below zero or above the bound; Z, V
          and C are officially undefined and are set as Musashi sets them. The
          PC pushed is that of the next instruction. }
        e := ResolveEA(mode, reg, 1);
        bound := SmallInt(Word(GetEA(e, 1)));
        src := SmallInt(Word(D[(op shr 9) and 7]));
        FZ := src = 0; FV := False; FC := False;
        if (src >= 0) and (src <= bound) then Exit;
        FN := src < 0;
        Exception_(VEC_CHK, PC);
      end
      else
        Illegal;
      Exit;
    end;

    { NEGX, CLR, NEG and NOT, whose size code 3 instead means the moves to and
      from SR and CCR. }
    case (op shr 8) and $F of
      $0, $2, $4, $6:
        begin
          size := (op shr 6) and 3;
          if size = 3 then
          begin
            case (op shr 8) and $F of
              { Not privileged on the 68000 (it is from the 68010 on). }
              $0: begin                      { MOVE from SR }
                    if not ModeOK(mode, reg, EA_DATA_ALT) then begin Illegal; Exit; end;
                    e := ResolveEA(mode, reg, 1);
                    SetEA(e, 1, GetSR);
                  end;
              $4: begin                      { MOVE to CCR }
                    if not ModeOK(mode, reg, EA_DATA) then begin Illegal; Exit; end;
                    e := ResolveEA(mode, reg, 1);
                    SetCCR(GetEA(e, 1));
                  end;
              $6: begin                      { MOVE to SR }
                    if not ModeOK(mode, reg, EA_DATA) then begin Illegal; Exit; end;
                    if not Sup then begin Privilege; Exit; end;
                    e := ResolveEA(mode, reg, 1);
                    SetSR(GetEA(e, 1));
                  end;
            else
              Illegal;                       { MOVE from CCR is 68010+ }
            end;
            Exit;
          end;
          if not ModeOK(mode, reg, EA_DATA_ALT) then begin Illegal; Exit; end;
          e := ResolveEA(mode, reg, size);
          case (op shr 8) and $F of
            $0: begin                        { NEGX }
                  v := GetEA(e, size);
                  res := DoSub(0, v, size, True, True);
                  SetEA(e, size, res);
                end;
            $2: begin                        { CLR }
                  if e.Kind = ekMem then
                  begin                      { 68000 reads first; an odd address faults as the write }
                    if (size <> 0) and ((e.Addr and 1) <> 0) then OddAccess(e.Addr, True, Sup, False);
                    ReadMem(e.Addr, size);
                  end;
                  SetEA(e, size, 0);
                  FN := False; FZ := True; FV := False; FC := False;
                end;
            $4: begin                        { NEG }
                  v := GetEA(e, size);
                  res := DoSub(0, v, size, False, True);
                  SetEA(e, size, res);
                end;
            $6: begin                        { NOT }
                  v := GetEA(e, size);
                  res := not v;
                  LogicFlags(res, size);
                  SetEA(e, size, res);
                end;
          end;
        end;
      { NBCD, SWAP, PEA, EXT and MOVEM to memory. }
      $8:
        case (op shr 6) and 3 of
          0: begin                           { NBCD }
               if not ModeOK(mode, reg, EA_DATA_ALT) then begin Illegal; Exit; end;
               e := ResolveEA(mode, reg, 0);
               v := GetEA(e, 0);
               { Zero minus the operand minus X in decimal. $9A - v is the
                 ten's complement except for a low digit of 10, which is
                 carried into the high digit below. A result still at $9A
                 means the operand and X were both 0: nothing is written and
                 there is no borrow. }
               res := ($9A - v - Ord(FX)) and $FF;
               if res <> $9A then
               begin
                 FV := (not res and $80) <> 0;
                 if (res and $0F) = $0A then res := ((res and $F0) + $10) and $FF;
                 FV := FV and ((res and $80) <> 0);
                 SetEA(e, 0, res);
                 if res <> 0 then FZ := False;
                 FC := True; FX := True;
               end
               else
               begin
                 FV := False; FC := False; FX := False;
               end;
               FN := (res and $80) <> 0;
             end;
          1: if mode = 0 then
             begin                           { SWAP }
               v := D[reg];
               D[reg] := (v shl 16) or (v shr 16);
               LogicFlags(D[reg], 2);
             end
             else
             begin                           { PEA }
               if not ModeOK(mode, reg, EA_CONTROL) then begin Illegal; Exit; end;
               e := ResolveEA(mode, reg, 2);
               Push32(e.Addr);
             end;
          2, 3:
             if mode = 0 then
             begin                           { EXT }
               { EXT.W widens a byte to a word, EXT.L a word to a long. }
               if (op and $40) = 0 then
               begin
                 w := Word(SignExt8(D[reg]));
                 D[reg] := (D[reg] and $FFFF0000) or w;
                 LogicFlags(w, 1);
               end
               else
               begin
                 D[reg] := SignExt16(D[reg]);
                 LogicFlags(D[reg], 2);
               end;
             end
             else
               Movem;
        end;
      { TST and TAS. $4AFC is the opcode reserved for ILLEGAL. }
      $A:
        begin
          size := (op shr 6) and 3;
          if size = 3 then
          begin
            if op = $4AFC then begin Illegal; Exit; end;
            if not ModeOK(mode, reg, EA_DATA_ALT) then begin Illegal; Exit; end;
            { Test the byte, then set its top bit. On the real bus this is one
              indivisible cycle, which does not matter with a single
              processor. }
            e := ResolveEA(mode, reg, 0);     { TAS }
            v := GetEA(e, 0);
            LogicFlags(v, 0);
            SetEA(e, 0, v or $80);
            Exit;
          end;
          if not ModeOK(mode, reg, EA_DATA_ALT) then begin Illegal; Exit; end;
          e := ResolveEA(mode, reg, size);    { TST }
          LogicFlags(GetEA(e, size), size);
        end;
      { MOVEM from memory; the rest of this group belongs to the 68020. }
      $C:
        if (op and $80) <> 0 then Movem else Illegal;
      { TRAP, LINK, UNLK, MOVE USP, the one-word instructions, JSR and JMP. }
      $E:
        case (op shr 6) and 3 of
          1:
            case (op shr 3) and 7 of
              { TRAP #0 to #15 push the address of the next instruction. }
              0, 1: Exception_(VEC_TRAP_BASE + (op and $F), PC);
              { Save An, make it the frame pointer, and reserve room for local
                variables (the displacement is negative). }
              2: begin                       { LINK }
                   if reg = 7 then
                   begin                     { pushes the decremented A7 }
                     A[7] := A[7] - 4;
                     if (A[7] and 1) <> 0 then OddAccess(A[7], True, Sup, False);
                     FBus.Write32(A[7], A[7], Sup);
                   end
                   else
                     Push32(A[reg]);
                   { An becomes the frame pointer; the displacement word is
                     then added to the stack pointer. }
                   A[reg] := A[7];
                   A[7] := A[7] + SignExt16(Fetch16);
                 end;
              { The reverse of LINK: drop the frame and restore An. }
              3: begin                       { UNLK }
                   addr := A[reg];
                   if (addr and 1) <> 0 then
                   begin                     { as Musashi: A7 moves first, but
                                               UNLK A7 reads before it moves, so
                                               a fault leaves A7 as it was }
                     if reg <> 7 then A[7] := addr + 4;
                     OddAccess(addr, False, Sup, False);
                   end;
                   v := FBus.Read32(addr, Sup);
                   A[7] := addr + 4;
                   A[reg] := v;
                 end;
              { MOVE An,USP and MOVE USP,An, privileged. }
              4: if not Sup then Privilege else USP := A[reg];
              5: if not Sup then Privilege else A[reg] := USP;
              6:
                case reg of
                  { 0 RESET, 1 NOP, 2 STOP, 3 RTE, 5 RTS, 6 TRAPV, 7 RTR. }
                  0: if not Sup then Privilege else FBus.ResetDevices;
                  1: ;                       { NOP }
                  2: if not Sup then Privilege
                     else
                     { STOP loads SR and waits; the exception that ends it
                       clears Stopped. }
                     begin
                       w := Fetch16;
                       SetSR(w);
                       Stopped := True;
                     end;
                  3: if not Sup then Privilege
                     else
                     { Both words are popped before SR changes, because that
                       may switch to the user stack. }
                     begin                   { RTE }
                       w := Pop16;
                       v := Pop32;
                       SetSR(w);
                       PC := v;
                     end;
                  5: PC := Pop32;            { RTS }
                  6: if FV then Exception_(VEC_TRAPV, PC);
                  { Like RTE but only the condition codes are restored; not
                    privileged. }
                  7: begin                   { RTR }
                       w := Pop16;
                       SetCCR(w);
                       PC := Pop32;
                     end;
                else
                  Illegal;                   { RTD (4) is 68010+ }
                end;
            else
              Illegal;                       { MOVEC is 68010+ }
            end;
          2: begin                           { JSR }
               if not ModeOK(mode, reg, EA_CONTROL) then begin Illegal; Exit; end;
               { The target is worked out first: it may depend on A7, which
                 the push changes. }
               e := ResolveEA(mode, reg, 2);
               Push32(PC);
               PC := e.Addr;
             end;
          3: begin                           { JMP }
               if not ModeOK(mode, reg, EA_CONTROL) then begin Illegal; Exit; end;
               e := ResolveEA(mode, reg, 2);
               PC := e.Addr;
             end;
        else
          Illegal;
        end;
    else
      Illegal;
    end;
  end;

  { Line 5: ADDQ and SUBQ, with DBcc and Scc in the place of size 3. }
  { ---------------- line 5 ---------------- }
  procedure Line5;
  var mode, reg, size, cc: Integer; e: TEA; v, q: LongWord; w: Word; base: LongWord;
  begin
    mode := (op shr 3) and 7; reg := op and 7;
    size := (op shr 6) and 3;
    if size = 3 then
    begin
      cc := (op shr 8) and $F;
      if mode = 1 then
      { Loop: unless the condition is already true, count the low word of Dn
        down and branch until it passes zero. The displacement is relative to
        its own word. }
      begin                                  { DBcc }
        base := PC;
        w := Fetch16;
        if not Cond(cc) then
        begin
          v := (D[reg] - 1) and $FFFF;
          D[reg] := (D[reg] and $FFFF0000) or v;
          if v <> $FFFF then PC := base + SignExt16(w);
        end;
        Exit;
      end;
      if not ModeOK(mode, reg, EA_DATA_ALT) then begin Illegal; Exit; end;
      { Set the byte to all ones or all zeros by the condition. }
      e := ResolveEA(mode, reg, 0);          { Scc }
      if Cond(cc) then SetEA(e, 0, $FF) else SetEA(e, 0, 0);
      Exit;
    end;
    { The value 1 to 8 is in bits 11-9, with 0 meaning 8. }
    q := (op shr 9) and 7;
    if q = 0 then q := 8;
    if mode = 1 then
    begin                                    { ADDQ/SUBQ to An: long, no flags }
      if size = 0 then begin Illegal; Exit; end;
      if (op and $0100) = 0 then A[reg] := A[reg] + q else A[reg] := A[reg] - q;
      Exit;
    end;
    if not ModeOK(mode, reg, EA_DATA_ALT) then begin Illegal; Exit; end;
    e := ResolveEA(mode, reg, size);
    v := GetEA(e, size);
    if (op and $0100) = 0 then v := DoAdd(v, q, size, False)
    else v := DoSub(v, q, size, False, True);
    SetEA(e, size, v);
  end;

  { Line 6: Bcc, BRA (condition 0, always true) and BSR (the place of
    "never"). }
  { ---------------- line 6 ---------------- }
  procedure Line6;
  var cc: Integer; base, disp: LongWord;
  begin
    cc := (op shr 8) and $F;
    base := PC;
    disp := op and $FF;
    { An 8-bit displacement of 0 means that a 16-bit one follows. Both are
      counted from the word after the opcode. }
    if disp = 0 then disp := SignExt16(Fetch16) else disp := SignExt8(disp);
    if cc = 1 then
    begin                                    { BSR }
      { The PC has moved past any displacement word, so it is the return
        address. }
      Push32(PC);
      PC := base + disp;
    end
    else if Cond(cc) then
      PC := base + disp;
  end;

  { ---------------- lines 8 / C (OR, AND, MUL, DIV, ABCD, SBCD, EXG) ---------------- }
  { Decimal add or subtract of two bytes with X, digit by digit: do the low
    digits, correct them by 6 if they passed 9, then the high ones, and
    correct those by $A0. The undefined flags (N, V) follow Musashi. }
  function Bcd(Dst, Src: LongWord; IsAdd: Boolean): LongWord;
  var res: LongWord; vtmp: LongWord;
  begin
    if IsAdd then
    begin
      res := (Src and $0F) + (Dst and $0F) + Ord(FX);
      vtmp := not res;
      { A low digit past 9 (or, below, one that went under zero, which wraps
        to a huge unsigned number). }
      if res > 9 then res := res + 6;
      res := res + (Src and $F0) + (Dst and $F0);
      FC := res > $99;
      if FC then res := res - $A0;
    end
    else
    begin
      res := (Dst and $0F) - (Src and $0F) - Ord(FX);
      vtmp := not res;
      if res > 9 then res := res - 6;
      res := res + (Dst and $F0) - (Src and $F0);
      FC := res > $99;
      if FC then res := res + $A0;
    end;
    FX := FC;
    res := res and $FF;
    FV := ((vtmp and res) and $80) <> 0;
    FN := (res and $80) <> 0;
    if res <> 0 then FZ := False;
    Result := res;
  end;

  { Lines 8 and C have the same layout. Bits 8-6 (opm) give the size and
    direction, or 3 and 7 for multiply and divide. }
  procedure LineLogicMulDiv(IsAnd: Boolean);
  var mode, reg, dn, opm, size: Integer; e, e2: TEA; v, r, q, rm: LongWord;
      dividend, sq, sr2: Int64; sdiv: LongInt; prod: Int64;
  begin
    mode := (op shr 3) and 7; reg := op and 7;
    dn := (op shr 9) and 7;
    opm := (op shr 6) and 7;
    case opm of
      3, 7:
        { MULU and DIVU (3), MULS and DIVS (7): a word operand and all of Dn. }
        begin
          if not ModeOK(mode, reg, EA_DATA) then begin Illegal; Exit; end;
          e := ResolveEA(mode, reg, 1);
          v := GetEA(e, 1);
          if IsAnd then
          begin
            { The multiply's time depends on the bits of the operand. }
            Inc(FCyc, MulCycles(Word(v), opm = 7));
            if opm = 3 then r := (D[dn] and $FFFF) * v
            else
            begin
              prod := Int64(SmallInt(Word(D[dn]))) * Int64(SmallInt(Word(v)));
              r := LongWord(prod);
            end;
            D[dn] := r;
            LogicFlags(r, 2);
          end
          else if opm = 3 then
          begin                              { DIVU }
            if v = 0 then
            begin
              FC := False;
              Exception_(VEC_ZERO_DIVIDE, PC);
              Exit;
            end;
            { 32 by 16 bits, giving a 16-bit quotient in the low word and the
              remainder in the high one. If the quotient does not fit, only V
              is set and Dn is unchanged. }
            q := D[dn] div v;
            rm := D[dn] mod v;
            if q > $FFFF then begin FV := True; FC := False; Exit; end;
            D[dn] := (rm shl 16) or q;
            SetNZ(q, 1); FV := False; FC := False;
          end
          else
          begin                              { DIVS }
            sdiv := SmallInt(Word(v));
            if sdiv = 0 then
            begin
              FC := False;
              Exception_(VEC_ZERO_DIVIDE, PC);
              Exit;
            end;
            { Done in 64 bits, so that -2^31 divided by -1 is not a host
              overflow. The remainder has the sign of the dividend. }
            dividend := LongInt(D[dn]);
            sq := dividend div sdiv;         { truncates toward zero }
            sr2 := dividend - sq * sdiv;
            if (sq < -32768) or (sq > 32767) then begin FV := True; FC := False; Exit; end;
            D[dn] := ((LongWord(sr2) and $FFFF) shl 16) or (LongWord(sq) and $FFFF);
            SetNZ(LongWord(sq), 1); FV := False; FC := False;
          end;
        end;
      { OR or AND of an operand into Dn. }
      0, 1, 2:
        begin
          size := opm;
          if not ModeOK(mode, reg, EA_DATA) then begin Illegal; Exit; end;
          e := ResolveEA(mode, reg, size);
          v := GetEA(e, size);
          if IsAnd then r := D[dn] and v else r := D[dn] or v;
          r := r and SZMASK[size];
          D[dn] := (D[dn] and not SZMASK[size]) or r;
          LogicFlags(r, size);
        end;
      { The other direction, Dn into memory. Register modes here mean the
        decimal instructions and EXG instead. }
      4, 5, 6:
        begin
          if mode <= 1 then
          begin
            if opm = 4 then
            begin                            { ABCD / SBCD }
              if mode = 0 then
              begin
                r := Bcd(D[dn] and $FF, D[reg] and $FF, IsAnd);
                D[dn] := (D[dn] and $FFFFFF00) or r;
              end
              else
              begin
                { Memory form: both operands are addressed with predecrement,
                  the source first. }
                e := ResolveEA(4, reg, 0);
                v := GetEA(e, 0);
                e2 := ResolveEA(4, dn, 0);
                r := Bcd(GetEA(e2, 0), v, IsAnd);
                SetEA(e2, 0, r);
              end;
            end
            else if IsAnd and (opm = 5) and (mode = 0) then
            begin                            { EXG Dx,Dy }
              v := D[dn]; D[dn] := D[reg]; D[reg] := v;
            end
            else if IsAnd and (opm = 5) and (mode = 1) then
            begin                            { EXG Ax,Ay }
              v := A[dn]; A[dn] := A[reg]; A[reg] := v;
            end
            else if IsAnd and (opm = 6) and (mode = 1) then
            begin                            { EXG Dx,Ay }
              v := D[dn]; D[dn] := A[reg]; A[reg] := v;
            end
            else
              Illegal;
            Exit;
          end;
          size := opm - 4;
          if not ModeOK(mode, reg, EA_MEM_ALT) then begin Illegal; Exit; end;
          e := ResolveEA(mode, reg, size);
          v := GetEA(e, size);
          if IsAnd then r := D[dn] and v else r := D[dn] or v;
          LogicFlags(r, size);
          SetEA(e, size, r);
        end;
    end;
  end;

  { Lines 9 and D: opm 0-2 operand to Dn, 3 and 7 the address register forms,
    4-6 Dn to memory. }
  { ---------------- lines 9 / D (SUB, ADD and friends) ---------------- }
  procedure LineAddSub(IsAdd: Boolean);
  var mode, reg, dn, opm, size: Integer; e, e2: TEA; v, r: LongWord;
  begin
    mode := (op shr 3) and 7; reg := op and 7;
    dn := (op shr 9) and 7;
    opm := (op shr 6) and 7;
    case opm of
      3, 7:
        { Address arithmetic: always on 32 bits, a word source being
          sign-extended, and no flags. }
        begin                                { ADDA / SUBA }
          if opm = 3 then size := 1 else size := 2;
          if not ModeOK(mode, reg, EA_ALL) then begin Illegal; Exit; end;
          e := ResolveEA(mode, reg, size);
          v := GetEA(e, size);
          if size = 1 then v := SignExt16(v);
          if IsAdd then A[dn] := A[dn] + v else A[dn] := A[dn] - v;
        end;
      0, 1, 2:
        begin
          size := opm;
          if not ModeOK(mode, reg, EA_ALL) or ((size = 0) and (mode = 1)) then
          begin Illegal; Exit; end;
          e := ResolveEA(mode, reg, size);
          v := GetEA(e, size);
          if IsAdd then r := DoAdd(D[dn], v, size, False)
          else r := DoSub(D[dn], v, size, False, True);
          D[dn] := (D[dn] and not SZMASK[size]) or r;
        end;
    else
      begin
        size := opm - 4;
        { The register modes mean the extended forms, which add or subtract X
          as well and only ever clear Z; the memory form walks down from high
          addresses, for numbers of any length. }
        if mode <= 1 then
        begin                                { ADDX / SUBX }
          if mode = 0 then
          begin
            if IsAdd then r := DoAdd(D[dn], D[reg], size, True)
            else r := DoSub(D[dn], D[reg], size, True, True);
            D[dn] := (D[dn] and not SZMASK[size]) or r;
          end
          else
          begin
            e := ResolveEA(4, reg, size);
            v := GetEA(e, size);
            e2 := ResolveEA(4, dn, size);
            if IsAdd then r := DoAdd(GetEA(e2, size), v, size, True)
            else r := DoSub(GetEA(e2, size), v, size, True, True);
            SetEA(e2, size, r);
          end;
          Exit;
        end;
        if not ModeOK(mode, reg, EA_MEM_ALT) then begin Illegal; Exit; end;
        e := ResolveEA(mode, reg, size);
        v := GetEA(e, size);
        if IsAdd then r := DoAdd(v, D[dn], size, False)
        else r := DoSub(v, D[dn], size, False, True);
        SetEA(e, size, r);
      end;
    end;
  end;

  { ---------------- line B (CMP, CMPA, CMPM, EOR) ---------------- }
  procedure LineB;
  var mode, reg, dn, opm, size: Integer; e, e2: TEA; v, r: LongWord;
  begin
    mode := (op shr 3) and 7; reg := op and 7;
    dn := (op shr 9) and 7;
    opm := (op shr 6) and 7;
    case opm of
      0, 1, 2:
        { A subtraction that only sets flags; X is not changed. }
        begin                                { CMP }
          size := opm;
          if not ModeOK(mode, reg, EA_ALL) or ((size = 0) and (mode = 1)) then
          begin Illegal; Exit; end;
          e := ResolveEA(mode, reg, size);
          DoSub(D[dn], GetEA(e, size), size, False, False);
        end;
      3, 7:
        { Always compares all 32 bits of An. }
        begin                                { CMPA }
          if opm = 3 then size := 1 else size := 2;
          if not ModeOK(mode, reg, EA_ALL) then begin Illegal; Exit; end;
          e := ResolveEA(mode, reg, size);
          v := GetEA(e, size);
          if size = 1 then v := SignExt16(v);
          DoSub(A[dn], v, 2, False, False);
        end;
    else
      begin
        size := opm - 4;
        if mode = 1 then
        { (Ay)+ against (Ax)+, for comparing blocks. }
        begin                                { CMPM }
          e := ResolveEA(3, reg, size);
          v := GetEA(e, size);
          e2 := ResolveEA(3, dn, size);
          DoSub(GetEA(e2, size), v, size, False, False);
          Exit;
        end;
        if not ModeOK(mode, reg, EA_DATA_ALT) then begin Illegal; Exit; end;
        e := ResolveEA(mode, reg, size);     { EOR }
        r := GetEA(e, size) xor D[dn];
        LogicFlags(r, size);
        SetEA(e, size, r);
      end;
    end;
  end;

  { ---------------- line E (shifts and rotates) ---------------- }
  { typ is the kind of shift: 0 arithmetic, 1 logical, 2 rotate through X, 3
    plain rotate. The size field 3 means a word in memory shifted by one. }
  procedure LineE;
  var mode, reg, size, typ, cnt, i: Integer; left: Boolean; e: TEA;
      v, msb, mask, oldmsb: LongWord; c, x, ov: Boolean;
  begin
    mode := (op shr 3) and 7; reg := op and 7;
    size := (op shr 6) and 3;
    left := (op and $0100) <> 0;
    if size = 3 then
    begin                                    { memory shift, word, count 1 }
      if (op and $0800) <> 0 then begin Illegal; Exit; end;
      if not ModeOK(mode, reg, EA_MEM_ALT) then begin Illegal; Exit; end;
      typ := (op shr 9) and 3;
      size := 1;
      cnt := 1;
      e := ResolveEA(mode, reg, 1);
      v := GetEA(e, 1);
    end
    else
    begin
      { Register form: the count is 1 to 8 from the opcode, or Dn modulo 64. }
      typ := (op shr 3) and 3;
      cnt := (op shr 9) and 7;
      if (op and $20) <> 0 then cnt := D[cnt] and 63
      else if cnt = 0 then cnt := 8;
      v := D[reg] and SZMASK[size];
    end;
    mask := SZMASK[size];
    msb := SZMSB[size];
    { c, x and ov build up the flags while the value is shifted one bit at a
      time; it is slow for long counts but exact in every corner case. }
    c := False; x := FX; ov := False;
    for i := 1 to cnt do
    begin
      case typ of
        { ASL sets V if the sign bit changed at any step, not only at the end. }
        0: if left then
           begin                             { ASL }
             oldmsb := v and msb;
             c := oldmsb <> 0;
             v := (v shl 1) and mask;
             if (v and msb) <> oldmsb then ov := True;
             x := c;
           end
           else
           { ASR repeats the sign bit. }
           begin                             { ASR }
             c := (v and 1) <> 0;
             v := (v shr 1) or (v and msb);
             x := c;
           end;
        { LSL and LSR shift in zeros. }
        1: if left then
           begin c := (v and msb) <> 0; v := (v shl 1) and mask; x := c; end
           else
           begin c := (v and 1) <> 0; v := v shr 1; x := c; end;
        { The bit going in is the old X, the bit coming out the new one. }
        2: if left then
           begin                             { ROXL }
             c := (v and msb) <> 0;
             v := ((v shl 1) and mask) or Ord(x);
             x := c;
           end
           else
           begin                             { ROXR }
             c := (v and 1) <> 0;
             v := v shr 1;
             if x then v := v or msb;
             x := c;
           end;
        { ROL and ROR: the bit that falls out comes in at the other end; X is
          not involved. }
        3: if left then
           begin
             c := (v and msb) <> 0;
             v := ((v shl 1) and mask) or Ord(c);
           end
           else
           begin
             c := (v and 1) <> 0;
             v := v shr 1;
             if c then v := v or msb;
           end;
      end;
    end;
    { With a count of 0, C is cleared, except that ROXL and ROXR copy X to it. }
    if (typ = 2) and (cnt = 0) then c := FX;
    if typ <> 3 then FX := x;
    FC := c;
    FV := ov;
    SetNZ(v, size);
    if (op shr 6) and 3 = 3 then SetEA(e, 1, v)
    else D[reg] := (D[reg] and not mask) or v;
  end;

  { The data-dependent cycles Musashi adds to its table, for the 68000,
    worked out before the instruction runs (MULU/MULS add theirs). }
  function ExtraCycles: Integer;
  var n, m: Integer; w: Word;
  begin
    Result := 0;
    case op shr 12 of
      $4:
        if op = $4E70 then
        begin
          if Sup then Result := 132                { RESET }
        end
        else if ((op and $FB80) = $4880) and ((op and $38) >= $10) then  { MOVEM }
        begin
          { Look ahead at the register mask without moving the PC: 4 clocks
            for each register moved as a word, 8 as a long. }
          w := FBus.Fetch16(PC, Sup);
          m := 0;
          for n := 0 to 15 do if ((w shr n) and 1) <> 0 then Inc(m);
          if (op and $40) <> 0 then Result := 8 * m else Result := 4 * m;
        end;
      $5:
        if (op and $C0) = $C0 then
        begin
          if (op and $38) = $08 then               { DBcc }
          begin
            { The base figure is for a branch taken: the loop ending costs 2
              more, a condition that is already true ends it 2 earlier. }
            if not Cond((op shr 8) and $F) then
              if (D[op and 7] and $FFFF) = 0 then Result := 2 else Result := -2;
          end
          else if ((op and $38) = 0) and (((op shr 8) and $F) >= 2) and
            Cond((op shr 8) and $F) then Result := 2;   { Scc Dn, true }
        end;
      { A branch not taken is 2 clocks shorter for the 8-bit form and 2 longer
        for the 16-bit one, which still has to be fetched. }
      $6:
        if (((op shr 8) and $F) >= 2) and not Cond((op shr 8) and $F) then
          if (op and $FF) = 0 then Result := 2 else Result := -2;  { Bcc not taken }
      { Two clocks for each bit shifted. }
      $E:
        if (op and $C0) <> $C0 then                { shift/rotate register }
        begin
          if (op and $20) <> 0 then n := D[(op shr 9) and 7] and 63
          else n := (((op shr 9) - 1) and 7) + 1;
          Result := 2 * n;
        end;
    end;
  end;

{ The body of Step. }
begin
  FCyc := 0;
  if Halted then Exit;
  { The hook runs even after STOP, so the machine can deliver an interrupt. }
  { True from the hook means "nothing to execute at this step". }
  if Assigned(Hook) then
    if Hook(Self) then
    begin
      Inc(Steps);
      Inc(FCyc, STOP_CYCLES);
      Exit;
    end;
  if Stopped then begin Inc(FCyc, STOP_CYCLES); Exit; end;
  LastException := 0;
  { Trace (68000 PRM 6.3.8): with T set when an instruction starts, a trace
    exception (vector 9) follows it, pushing the next PC. As in Musashi,
    an instruction that takes another exception is not traced. }
  tracing := (SRHigh and $8000) <> 0;
  { Remember where we are, for the fault frames. FOpFetch is True only while
    the opcode itself is fetched, so that BusError can tell a jump to a
    missing page from a fault on data. }
  FPrevOpPC := FOpPC;
  FOpPC := PC;
  FOpFetch := True;
  op := Fetch16;
  FOpFetch := False;
  FOp := op;
  Inc(Steps);
  Inc(FCyc, OP_CYCLES[op] + ExtraCycles);
  { The top four bits of the opcode are the "line". }
  case op shr 12 of
    $0: Line0;
    $1, $2, $3: LineMove;
    $4: Line4;
    $5: Line5;
    $6: Line6;
    { MOVEQ: a signed 8-bit constant into all of Dn. }
    $7: if (op and $0100) <> 0 then Illegal
        else
        begin
          D[(op shr 9) and 7] := SignExt8(op);
          LogicFlags(D[(op shr 9) and 7], 2);
        end;
    $8: LineLogicMulDiv(False);
    $9: LineAddSub(False);
    $A: LineA;
    $B: LineB;
    $C: LineLogicMulDiv(True);
    $D: LineAddSub(True);
    $E: LineE;
    $F: LineF;
  end;
  if tracing and (LastException = 0) then Exception_(VEC_TRACE, PC);
end;

{ The fields in file order. The hook, the log flag and the bus are not state. }
procedure TM68000.SyncState(S: TStateIO);
var k: Integer;
begin
  S.Section('cpu68000');
  for k := 0 to 7 do begin S.L(D[k]); S.L(A[k]); end;
  S.L(USP); S.L(SSP); S.L(PC); S.W(SRHigh);
  S.Bool(FX); S.Bool(FN); S.Bool(FZ); S.Bool(FV); S.Bool(FC);
  S.Bool(Stopped); S.Bool(Halted);
  S.Q(Steps); S.Q(Cycles); S.I(LastCycles); S.I(LastException);
  S.L(FOpPC); S.W(FOp); S.L(FPrevOpPC); S.Bool(FOpFetch); S.I(FCyc);
end;

end.
