{ cpu6504.pas - a small 6502-family core for code the 68000 hands to the
  floppy controller's 6504.

  The floppy controller (floppyctl.pas) does what the 6504's ROM does at
  the level of its commands and does not run the ROM. But the go byte $84
  ("Call", ROM 88 CMD.Text) jumps to any 6504 address, and software can
  put its own 6504 code in the controller's RAM and call it there.
  MacWorks XL 3.0 does: it writes

      $0200: 20 02 13   JSR $1302      ; ROM 88 ReadWp (Interface.Text)
             A9 00      LDA #0
             AA         TAX
             B0 01      BCS +1         ; carry set: not write-protected
             CA         DEX
             86 08      STX $08        ; error status: 0, or $FF if locked
             85 06      STA $06        ; speed byte
             60         RTS

  and calls $0200 to ask whether the disk in the drive is locked.

  This core runs such code in the controller's RAM (the 6504 sees its
  1 KB of RAM at $0000-$03FF; the 68000 sees it as the odd bytes at
  $FCC001). It has the NMOS 6502's documented instructions, which is the
  6504's set (a 6502 in a smaller package: 13 address lines, no NMI or
  RDY pins) [C, MOS 6500 datasheet]. Decimal mode is honoured by ADC/SBC.
  The ROM is not run, since the IWM and the Sony drive behind it are not
  modelled: a JSR or JMP into the ROM ($1000-$1FFF, the 4 KB ROM at the
  top of the 8 KB address space) goes to the Rom callback, which does
  what that ROM routine would and returns as if by RTS. The board's output
  latches at $x10-$x1F (bit 0 of the address is the value written to latch
  (address shr 1) and 7) go to the Latch callback; any other address
  outside the RAM reads as 0 and ignores writes.

  Code that returns soon is run to its end by Call. Code that works a
  latch, or runs on (the burn-in diagnostics' shared-RAM test loads a loop
  that toggles DSKDIAG until the 68000 stops it), is stepped along with the
  rest of the machine: Call stops with Running set and the controller calls
  StepOn from then on.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit cpu6504;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

uses savestate;

type
  TCpu6504 = class;
  { Does what the ROM routine at Addr does; returns False if the routine
    is not known (the core then stops). }
  TRomCall = function(C: TCpu6504; Addr: Word): Boolean of object;

  { A write to an output latch: its number and the level it takes. }
  TLatchEvent = procedure(Latch: Integer; High: Boolean) of object;

  { The processor, with just enough of the board around it. }
  TCpu6504 = class
  public
    { The registers: accumulator, index registers, stack pointer, status. }
    A, X, Y, S, P: Byte;
    PC: Word;
    Ram: PByte;            { the controller RAM, RamSize bytes at $0000 }
    RamSize: Word;
    { The I/O ROM, read at $1000-$1FFF when loaded (nil: reads 0). }
    RomImage: PByte;
    Rom: TRomCall;
    Latch: TLatchEvent;
    Running: Boolean;      { the last Call has not returned yet }
    Steps: LongWord;
    CallS: Byte;           { the stack pointer a called routine starts with }
    Cycles: LongWord;      { clock cycles run (page crossings not counted) }
    Error: string;         { why the last Call stopped early, or '' }
    procedure SyncState(St: TStateIO);
    { Runs the routine at Addr until it returns (RTS from the top level),
      writes to a latch, or has run MaxSteps instructions; in the last two
      cases Running is set and StepOn goes on with it. False if it ran
      into something not modelled (Error says what). }
    function Call(Addr: Word; MaxSteps: LongWord = 2000): Boolean;
    { One more instruction of a routine that is still Running. }
    function StepOn: Boolean;
    { The carry flag: ROM routines return their result in it. }
    function Carry: Boolean;
    procedure SetCarry(V: Boolean);
  private
    { This instruction wrote to a latch. }
    FLatched: Boolean;
    { Memory access, and fetching from the program. }
    function Rd(Addr: Word): Byte;
    procedure Wr(Addr: Word; V: Byte);
    function Fetch: Byte;
    function Fetch16: Word;
    { The stack, at $0100-$01FF. }
    procedure Push(V: Byte);
    function Pop: Byte;
    { Flags and arithmetic shared by several instructions. }
    procedure SetNZ(V: Byte);
    procedure DoAdc(V: Byte);
    procedure DoSbc(V: Byte);
    procedure DoCmp(R, V: Byte);
    { One instruction; False if it could not be run. }
    function Step: Boolean;
  end;

const
  { The status register's flags: carry, zero, interrupt disable, decimal,
    break, unused (always 1), overflow, negative. }
  FLAG_C = $01; FLAG_Z = $02; FLAG_I = $04; FLAG_D = $08;
  FLAG_B = $10; FLAG_U = $20; FLAG_V = $40; FLAG_N = $80;
  { The I/O ROM's place in the 6504's address space. }
  ROM6504_LO = $1000;
  ROM6504_HI = $1FFF;

implementation

uses SysUtils;

const
  { Clock cycles of each opcode [C, MOS 6500 programming manual]; a taken
    branch is one more. 0: not documented. }
  OPCODE_CYCLES: array[Byte] of Byte = (
    7,6,0,0,0,3,5,0, 3,2,2,0,0,4,6,0,  2,5,0,0,0,4,6,0, 2,4,0,0,0,4,7,0,
    6,6,0,0,3,3,5,0, 4,2,2,0,4,4,6,0,  2,5,0,0,0,4,6,0, 2,4,0,0,0,4,7,0,
    6,6,0,0,0,3,5,0, 3,2,2,0,3,4,6,0,  2,5,0,0,0,4,6,0, 2,4,0,0,0,4,7,0,
    6,6,0,0,0,3,5,0, 4,2,2,0,5,4,6,0,  2,5,0,0,0,4,6,0, 2,4,0,0,0,4,7,0,
    0,6,0,0,3,3,3,0, 2,0,2,0,4,4,4,0,  2,6,0,0,4,4,4,0, 2,5,2,0,0,5,0,0,
    2,6,2,0,3,3,3,0, 2,2,2,0,4,4,4,0,  2,5,0,0,4,4,4,0, 2,4,2,0,4,4,4,0,
    2,6,0,0,3,3,5,0, 2,2,2,0,4,4,6,0,  2,5,0,0,0,4,6,0, 2,4,0,0,0,4,7,0,
    2,6,0,0,3,3,5,0, 2,2,2,0,4,4,6,0,  2,5,0,0,0,4,6,0, 2,4,0,0,0,4,7,0);
  RETURN_MARK = $FFFF;   { Call's return address + 1: RTS there ends it }

{ RAM, then the ROM image if there is one; anything else reads 0. }
function TCpu6504.Rd(Addr: Word): Byte;
begin
  Addr := Addr and $1FFF;                 { 13 address lines }
  if Addr < RamSize then Result := Ram[Addr]
  else if (Addr >= $1000) and (RomImage <> nil) then Result := RomImage[Addr - $1000]
  else Result := 0;
end;

{ RAM, or an output latch ($x10-$x1F below the ROM): the address says which
  latch and which level. }
procedure TCpu6504.Wr(Addr: Word; V: Byte);
begin
  Addr := Addr and $1FFF;
  if Addr < RamSize then Ram[Addr] := V
  else if (Addr < ROM6504_LO) and ((Addr and $10) <> 0) then
  begin
    FLatched := True;
    if Assigned(Latch) then Latch((Addr shr 1) and 7, Odd(Addr));
  end;
end;

{ The next byte of the program, and the next two as an address (low byte
  first). }
function TCpu6504.Fetch: Byte;
begin
  Result := Rd(PC);
  PC := Word(PC + 1);
end;

function TCpu6504.Fetch16: Word;
begin
  Result := Fetch;
  Result := Result or (Word(Fetch) shl 8);
end;

{ The stack is page 1 and grows down; S points at the next free byte. }
procedure TCpu6504.Push(V: Byte);
begin
  Wr($100 + S, V);
  S := Byte(S - 1);
end;

function TCpu6504.Pop: Byte;
begin
  S := Byte(S + 1);
  Result := Rd($100 + S);
end;

function TCpu6504.Carry: Boolean;
begin
  Result := (P and FLAG_C) <> 0;
end;

procedure TCpu6504.SetCarry(V: Boolean);
begin
  if V then P := P or FLAG_C else P := P and not FLAG_C;
end;

{ N is the result's bit 7, Z whether it is 0. }
procedure TCpu6504.SetNZ(V: Byte);
begin
  P := P and not (FLAG_N or FLAG_Z);
  if V = 0 then P := P or FLAG_Z;
  P := P or (V and FLAG_N);
end;

{ ADC. In decimal mode the digits are added one at a time, and the flags come
  out as on the NMOS 6502: Z from the binary sum, N and V from the high digit
  before its correction, C from after it. }
procedure TCpu6504.DoAdc(V: Byte);
var r, lo, hi: Integer;
begin
  if (P and FLAG_D) <> 0 then
  begin
    lo := (A and $0F) + (V and $0F) + (P and FLAG_C);
    hi := (A shr 4) + (V shr 4);
    if lo > 9 then begin Inc(lo, 6); Inc(hi); end;
    r := A + V + (P and FLAG_C);
    P := P and not (FLAG_V or FLAG_C or FLAG_N or FLAG_Z);
    if Byte(r) = 0 then P := P or FLAG_Z;
    if (hi and 8) <> 0 then P := P or FLAG_N;
    if ((not (A xor V)) and (A xor (hi shl 4)) and $80) <> 0 then P := P or FLAG_V;
    if hi > 9 then Inc(hi, 6);
    if hi > 15 then P := P or FLAG_C;
    A := Byte((hi shl 4) or (lo and $0F));
  end
  else
  begin
    r := A + V + (P and FLAG_C);
    P := P and not (FLAG_V or FLAG_C);
    { V: both operands have one sign and the result the other. }
    if ((not (A xor V)) and (A xor r) and $80) <> 0 then P := P or FLAG_V;
    if r > $FF then P := P or FLAG_C;
    A := Byte(r);
    SetNZ(A);
  end;
end;

{ SBC. The carry flag is the opposite of a borrow, and all flags come from the
  binary difference even in decimal mode, where only A is corrected. }
procedure TCpu6504.DoSbc(V: Byte);
var r, lo, hi, borrow: Integer;
begin
  borrow := 1 - (P and FLAG_C);
  r := A - V - borrow;
  P := P and not (FLAG_V or FLAG_C);
  if ((A xor V) and (A xor r) and $80) <> 0 then P := P or FLAG_V;
  if r >= 0 then P := P or FLAG_C;
  if (P and FLAG_D) <> 0 then
  begin
    lo := (A and $0F) - (V and $0F) - borrow;
    hi := (A shr 4) - (V shr 4);
    if lo < 0 then begin Dec(lo, 6); Dec(hi); end;
    if hi < 0 then Dec(hi, 6);
    SetNZ(Byte(r));
    A := Byte((hi shl 4) or (lo and $0F));
  end
  else
  begin
    A := Byte(r);
    SetNZ(A);
  end;
end;

{ CMP, CPX and CPY: a subtraction that keeps only the flags. }
procedure TCpu6504.DoCmp(R, V: Byte);
begin
  SetCarry(R >= V);
  SetNZ(Byte(R - V));
end;

{ One instruction. False when the core should stop (returned from the
  top level, or something it cannot do). }
function TCpu6504.Step: Boolean;
var op, v: Byte; ea, t: Word; mode: Integer;
  { A branch: the signed distance counts from the next instruction. }
  procedure Branch(Cond: Boolean);
  var d: ShortInt;
  begin
    d := ShortInt(Fetch);
    if Cond then
    begin
      PC := Word(PC + d);
      Inc(Cycles);
    end;
  end;
  { Operand address for the usual addressing modes of group 1/2/3
    opcodes: mode is bits 4-2 of the opcode. }
  function Addr(M: Integer; IndexY: Boolean): Word;
  var z: Byte;
  begin
    { M is bits 4-2 of the opcode; mode 2 (immediate or accumulator) is
      handled by the caller. The byte additions wrap inside page 0, as on the
      chip. }
    case M of
      0: begin z := Byte(Fetch + X); Result := Rd(z) or (Word(Rd(Byte(z + 1))) shl 8); end; { (zp,X) }
      1: Result := Fetch;                                       { zp }
      3: Result := Fetch16;                                     { abs }
      4: begin z := Fetch; Result := Word((Rd(z) or (Word(Rd(Byte(z + 1))) shl 8)) + Y); end; { (zp),Y }
      5: if IndexY then Result := Byte(Fetch + Y) else Result := Byte(Fetch + X); { zp,X / zp,Y }
      6: Result := Word(Fetch16 + Y);                           { abs,Y }
      7: if IndexY then Result := Word(Fetch16 + Y) else Result := Word(Fetch16 + X); { abs,X / abs,Y }
    else Result := 0;
    end;
  end;
  { JMP and JSR, with jumps into the ROM taken over by the Rom callback. }
  function JumpTo(Target: Word; IsCall: Boolean): Boolean;
  begin
    Result := True;
    if (Target and $1FFF) >= ROM6504_LO then
    begin
      { A ROM routine: done at a high level, then back as if by RTS (a
        JMP into the ROM returns to whoever called us). }
      if (not Assigned(Rom)) or not Rom(Self, Target and $1FFF) then
      begin
        Error := Format('6504 ROM routine $%.4x not modelled', [Target and $1FFF]);
        Exit(False);
      end;
      if not IsCall then
      begin
        { As if by RTS: fetch the return address and go on after it, or stop
          if it was Call's own. }
        t := Pop; t := t or (Word(Pop) shl 8);
        PC := Word(t + 1);
        if t = RETURN_MARK - 1 then Exit(False);
      end;
    end
    else
    begin
      { JSR pushes the address of its own last byte; RTS adds the 1. }
      if IsCall then
      begin
        t := Word(PC - 1);
        Push(Hi(t)); Push(Lo(t));
      end;
      PC := Target;
    end;
  end;
begin
  Result := True;
  Inc(Steps);
  { Fetch the opcode, charge its cycles, and act on it. t is a scratch word,
    ea the operand's address. }
  ea := 0;
  op := Fetch;
  Inc(Cycles, OPCODE_CYCLES[op]);
  case op of
    { group 1: ORA AND EOR ADC STA LDA CMP SBC }
    $01, $05, $09, $0D, $11, $15, $19, $1D,
    $21, $25, $29, $2D, $31, $35, $39, $3D,
    $41, $45, $49, $4D, $51, $55, $59, $5D,
    $61, $65, $69, $6D, $71, $75, $79, $7D,
    $81, $85, $8D, $91, $95, $99, $9D,
    $A1, $A5, $A9, $AD, $B1, $B5, $B9, $BD,
    $C1, $C5, $C9, $CD, $D1, $D5, $D9, $DD,
    $E1, $E5, $E9, $ED, $F1, $F5, $F9, $FD:
      { Bits 7-5 of the opcode are the operation, bits 4-2 the addressing
        mode. }
      begin
        mode := (op shr 2) and 7;
        if mode = 2 then begin ea := PC; PC := Word(PC + 1); end   { #imm }
        else ea := Addr(mode, mode = 6);
        { STA is the one that writes; the others read the operand first. }
        if (op shr 5) = 4 then Wr(ea, A)
        else
        begin
          v := Rd(ea);
          case op shr 5 of
            0: begin A := A or v; SetNZ(A); end;
            1: begin A := A and v; SetNZ(A); end;
            2: begin A := A xor v; SetNZ(A); end;
            3: DoAdc(v);
            5: begin A := v; SetNZ(A); end;
            6: DoCmp(A, v);
            7: DoSbc(v);
          end;
        end;
      end;
    { shifts and INC/DEC on memory or A }
    $06, $0A, $0E, $16, $1E, $26, $2A, $2E, $36, $3E,
    $46, $4A, $4E, $56, $5E, $66, $6A, $6E, $76, $7E,
    $C6, $CE, $D6, $DE, $E6, $EE, $F6, $FE:
      { The same layout; mode 2 means the accumulator. }
      begin
        mode := (op shr 2) and 7;
        if mode = 2 then v := A
        else
        begin
          ea := Addr(mode, False);
          v := Rd(ea);
        end;
        case op shr 5 of
          0: begin SetCarry((v and $80) <> 0); v := Byte(v shl 1); end;                  { ASL }
          1: begin t := v; v := Byte((v shl 1) or (P and FLAG_C)); SetCarry((t and $80) <> 0); end; { ROL }
          2: begin SetCarry((v and 1) <> 0); v := v shr 1; end;                          { LSR }
          3: begin t := v; v := (v shr 1) or ((P and FLAG_C) shl 7); SetCarry((t and 1) <> 0); end; { ROR }
          6: v := Byte(v - 1);                                                           { DEC }
          7: v := Byte(v + 1);                                                           { INC }
        end;
        SetNZ(v);
        if mode = 2 then A := v else Wr(ea, v);
      end;
    $86, $8E, $96: begin ea := Addr((op shr 2) and 7, True); Wr(ea, X); end;            { STX }
    $84, $8C, $94: begin ea := Addr((op shr 2) and 7, False); Wr(ea, Y); end;           { STY }
    $A2: begin X := Fetch; SetNZ(X); end;                                               { LDX # }
    $A6, $AE, $B6, $BE: begin X := Rd(Addr((op shr 2) and 7, True)); SetNZ(X); end;
    $A0: begin Y := Fetch; SetNZ(Y); end;                                               { LDY # }
    $A4, $AC, $B4, $BC: begin Y := Rd(Addr((op shr 2) and 7, False)); SetNZ(Y); end;
    $E0: DoCmp(X, Fetch);
    $E4, $EC: DoCmp(X, Rd(Addr((op shr 2) and 7, False)));
    $C0: DoCmp(Y, Fetch);
    $C4, $CC: DoCmp(Y, Rd(Addr((op shr 2) and 7, False)));
    $24, $2C:                                                                           { BIT }
      begin
        v := Rd(Addr((op shr 2) and 7, False));
        P := (P and not (FLAG_N or FLAG_V or FLAG_Z)) or (v and (FLAG_N or FLAG_V));
        if (A and v) = 0 then P := P or FLAG_Z;
      end;
    { The branches in pairs: flag clear, flag set. BPL BMI, BVC BVS, BCC BCS,
      BNE BEQ. }
    $10: Branch((P and FLAG_N) = 0);  $30: Branch((P and FLAG_N) <> 0);
    $50: Branch((P and FLAG_V) = 0);  $70: Branch((P and FLAG_V) <> 0);
    $90: Branch((P and FLAG_C) = 0);  $B0: Branch((P and FLAG_C) <> 0);
    $D0: Branch((P and FLAG_Z) = 0);  $F0: Branch((P and FLAG_Z) <> 0);
    $20: Result := JumpTo(Fetch16, True);                                               { JSR }
    $4C: Result := JumpTo(Fetch16, False);                                              { JMP abs }
    $6C: begin ea := Fetch16;                                                           { JMP (ind), page-wrap bug }
           t := Rd(ea) or (Word(Rd((ea and $FF00) or Byte(ea + 1))) shl 8);
           Result := JumpTo(t, False); end;
    $60:                                                                                { RTS }
      begin
        t := Pop; t := t or (Word(Pop) shl 8);
        if t = RETURN_MARK - 1 then Exit(False);
        PC := Word(t + 1);
      end;
    $40: begin P := Pop or FLAG_U; t := Pop; t := t or (Word(Pop) shl 8); PC := t; end; { RTI }
    { BRK would go through a vector in the ROM, which is not run. }
    $00: begin Error := Format('6504 BRK at $%.4x', [Word(PC - 1)]); Exit(False); end;
    { PHP PLP, then PHA PLA. }
    $08: Push(P or FLAG_B or FLAG_U);  $28: P := Pop or FLAG_U;
    $48: Push(A);                      $68: begin A := Pop; SetNZ(A); end;
    { The flag instructions: CLC SEC, CLI SEI, CLV, CLD SED. }
    $18: P := P and not FLAG_C;        $38: P := P or FLAG_C;
    $58: P := P and not FLAG_I;        $78: P := P or FLAG_I;
    $B8: P := P and not FLAG_V;
    $D8: P := P and not FLAG_D;        $F8: P := P or FLAG_D;
    { The transfers: TAX TXA, TAY TYA, TSX TXS. }
    $AA: begin X := A; SetNZ(X); end;  $8A: begin A := X; SetNZ(A); end;
    $A8: begin Y := A; SetNZ(Y); end;  $98: begin A := Y; SetNZ(A); end;
    $BA: begin X := S; SetNZ(X); end;  $9A: S := X;
    { INX DEX, INY DEY, NOP. }
    $E8: begin X := Byte(X + 1); SetNZ(X); end;  $CA: begin X := Byte(X - 1); SetNZ(X); end;
    $C8: begin Y := Byte(Y + 1); SetNZ(Y); end;  $88: begin Y := Byte(Y - 1); SetNZ(Y); end;
    $EA: ;
  else
    Error := Format('6504 opcode $%.2x at $%.4x not implemented', [op, Word(PC - 1)]);
    Result := False;
  end;
end;

{ Run a routine from its start. A made-up return address is pushed first, so
  that the routine's own RTS is recognised. }
function TCpu6504.Call(Addr: Word; MaxSteps: LongWord): Boolean;
var n: LongWord;
begin
  Error := '';
  Running := False;
  FLatched := False;
  S := Byte(CallS + 2);
  P := FLAG_U or FLAG_I;
  Push(Hi(RETURN_MARK - 1));
  Push(Lo(RETURN_MARK - 1));
  { The call itself may be straight into the ROM. }
  if (Addr and $1FFF) >= ROM6504_LO then
  begin
    PC := Addr;
    if (not Assigned(Rom)) or not Rom(Self, Addr and $1FFF) then
    begin
      Error := Format('6504 ROM routine $%.4x not modelled', [Addr and $1FFF]);
      Exit(False);
    end;
    Exit(True);
  end;
  PC := Addr;
  n := 0;
  Running := True;
  { Go on until it returns, touches a latch, or has run long enough to be left
    to StepOn. }
  while Running and not FLatched and (n < MaxSteps) do
  begin
    StepOn;
    Inc(n);
  end;
  Result := Error = '';
end;

function TCpu6504.StepOn: Boolean;
begin
  if Running and not Step then Running := False;
  Result := Error = '';
end;

{ Only the registers: the memory belongs to the controller. }
procedure TCpu6504.SyncState(St: TStateIO);
begin
  St.Section('cpu6504');
  St.B(A); St.B(X); St.B(Y); St.B(S); St.B(P); St.W(PC); St.L(Steps);
end;

end.
