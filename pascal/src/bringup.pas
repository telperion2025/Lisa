{ bringup.pas - [TBD] bring-up PC hooks that stand in for unmodelled hardware.

  Ports of the hooks in lisa_emu/machine.py (install_floppy_boot_stub,
  install_loader_iwm_poll_stub) and the three boot-forcing hooks in
  lisa_emu/tools/cloader_trace.py, kept identical so the Pascal and Python
  boots can be compared step by step. Every one of them is a placeholder:
  each goes when the hardware it fakes (COPS, IWM/6504 floppy controller,
  ProFile handshake) is modelled.

  The floppy stubs (InstallFloppyBootStubs) are no longer needed with the
  floppy controller (floppyctl.pas): the boot ROM and the Workshop loader
  read the disk through it. lisarun installs them only with --no-fdc, the
  mode that matches the Python reference for lockstep runs.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit bringup;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

uses machine;

{ Floppy boot stubs and the Workshop loader shims (machine.py). }
procedure InstallFloppyBootStubs(M: TLisaMachine);
{ The cloader_trace boot path: force the floppy boot and skip the COPS
  keyboard/boot-device checks, and turn on the COPS ready-line shim. }
procedure InstallBootForcing(M: TLisaMachine);

var
  { Forced boot device: False = the floppy (boot id 1, TWIG2), True = the
    hard disk on the parallel port (boot id 0, PROBOOT on a Lisa 2) [C,
    RM248.B DVCECHK]. }
  BootFromHardDisk: Boolean = False;
  { The floppy boot id forced when not booting from the hard disk: 1 is
    TWIG2, the Lisa 2's Sony drive or a Lisa 1's lower Twiggy drive; 0 is
    TWIG1, a Lisa 1's upper Twiggy drive (on a Lisa 2, the internal hard
    disk) [C, RM248.B DVCECHK]. }
  ForcedFloppyId: Byte = 1;
  { The hard disk boot id: 0 on a Lisa 2 (PROBOOT), 2 (PROFILE) on a
    Lisa 1, where 0 is the upper Twiggy drive [C, RM248.B DVCECHK]. }
  ForcedHardDiskId: Byte = 0;

implementation

uses m68k, sonydisk;

var
  ForcedBoot: Boolean;

{ --- helpers ------------------------------------------------------------ }

{ Takes the return address off the stack, as an RTS does. }
function Rts(M: TLisaMachine): LongWord;
begin
  Result := M.Bus.Read32(M.Cpu.A[7], M.Cpu.Sup);
  M.Cpu.A[7] := M.Cpu.A[7] + 4;
end;

{ Sets the condition codes; X is left alone. }
procedure Flags(M: TLisaMachine; N, Z, V, C: Boolean);
begin
  M.Cpu.FN := N; M.Cpu.FZ := Z; M.Cpu.FV := V; M.Cpu.FC := C;
end;

{ Writes bytes at a logical address, past any write protection. }
procedure Poke(M: TLisaMachine; Addr: LongWord; const Buf: array of Byte; Count: Integer);
var i: Integer;
begin
  for i := 0 to Count - 1 do
    M.Bus.PokeLogical(Addr + LongWord(i), Buf[i], M.Cpu.Sup);
end;

{ Success return used by several handshake stubs: D0 = 0, Z set, RTS. }
function ReturnOK(M: TLisaMachine): Boolean;
begin
  M.Cpu.D[0] := 0;
  Flags(M, False, True, False, False);
  M.Cpu.PC := Rts(M);
  Result := True;
end;

{ --- ROM H floppy boot path --------------------------------------------- }

{ FE1D70/FE1D76: read a sector. D1 = $xxxxSSTT (sector, track), side 0;
  12-byte tag to (A1), 512 bytes to (A2). }
function HookReadSector(M: TLisaMachine): Boolean;
var tag: array[0..11] of Byte; data: array[0..511] of Byte;
    bufA1, bufA2, d1: LongWord; block: Integer;
begin
  if M.Disk = nil then Exit(False);
  bufA1 := M.Cpu.A[1] and $FFFFFF;
  bufA2 := M.Cpu.A[2] and $FFFFFF;
  { D1 holds the sector in bits 8-15 and the track in bits 0-7. }
  d1 := M.Cpu.D[1];
  block := AddressToBlock(0, d1 and $FF, (d1 shr 8) and $FF, M.Disk.Sides);
  if block >= 0 then
  begin
    M.Disk.ReadBlock(block, data);
    M.Disk.ReadTag(block, tag);
  end
  else
  begin
    { fallback: linear block number in D0; no tag }
    block := M.Cpu.D[0] and $FFFF;
    FillChar(tag, SizeOf(tag), 0);
    { No such block: carry set and D0 = -1 report the error. }
    if not M.Disk.ReadBlock(block, data) then
    begin
      Flags(M, False, False, False, True);
      M.Cpu.D[0] := $FFFFFFFF;
      M.Cpu.PC := Rts(M);
      Exit(True);
    end;
  end;
  Poke(M, bufA1, tag, 12);
  Poke(M, bufA2, data, 512);
  Result := ReturnOK(M);
end;

function HookHandshakeOK(M: TLisaMachine): Boolean;
begin
  Result := ReturnOK(M);
end;

{ The signature is the tag's file id, bytes 4 and 5. }
{ FE1B9A: floppy probe. Succeeds (C clear, D3 low byte 1) when block 0's
  tag carries the $AAAA boot signature. }
function HookFloppyProbe(M: TLisaMachine): Boolean;
var tag: array[0..11] of Byte; ok: Boolean;
begin
  ok := M.Disk <> nil;
  if ok then
  begin
    M.Disk.ReadTag(0, tag);
    ok := ((tag[4] shl 8) or tag[5]) = $AAAA;
  end;
  if not ok then
  begin
    Flags(M, False, False, False, True);
    M.Cpu.D[0] := 0;
  end
  else
  begin
    M.Cpu.D[3] := (M.Cpu.D[3] and $FFFFFF00) or 1;
    Flags(M, False, False, False, False);
  end;
  M.Cpu.PC := Rts(M);
  Result := True;
end;

{ FE1C82 (one shot): load block 0's tag at $1FFF4 and the first 400 blocks
  at $20000 and $7F000 (logical) and physical $880000, then jump to the
  ROM's JMP (A2) at FE1C96. }
function HookBootLoad(M: TLisaMachine): Boolean;
var tag: array[0..11] of Byte; data: array[0..511] of Byte; i, n: Integer;
begin
  if M.Disk = nil then Exit(False);
  M.Disk.ReadTag(0, tag);
  Poke(M, $01FFF4, tag, 12);
  n := M.Disk.BlockCount;
  if n > 400 then n := 400;
  for i := 0 to n - 1 do
  begin
    M.Disk.ReadBlock(i, data);
    Poke(M, $020000 + LongWord(i) * 512, data, 512);
    Poke(M, $07F000 + LongWord(i) * 512, data, 512);
    Move(data[0], M.Bus.Mem[$880000 + i * 512], 512);
  end;
  M.RemoveHook($FE1C82);
  M.Cpu.PC := $FE1C96;
  Result := True;
end;

{ --- Workshop boot-runtime shims ------------------------------------------ }

{ Returns at once, as if the routine had done its work. }
function HookPlainRts(M: TLisaMachine): Boolean;          { 8800AE }
begin
  M.Cpu.PC := Rts(M);
  Result := True;
end;

{ The caller's result block is on its A6 frame. }
function HookIOWrapper(M: TLisaMachine): Boolean;         { 8800CE }
var a6, ret: LongWord; z: array[0..0] of Byte; one: array[0..0] of Byte;
begin
  a6 := M.Cpu.A[6] and $FFFFFF;
  z[0] := 0; one[0] := 1;
  Poke(M, a6 + 5, z, 1);         { error = 0 }
  Poke(M, a6 + 8, one, 1);       { done = 1 }
  { Take the return address and one word of arguments. }
  ret := M.Bus.Read32(M.Cpu.A[7], M.Cpu.Sup);
  M.Cpu.A[7] := M.Cpu.A[7] + 6;
  M.Cpu.PC := ret;
  Result := True;
end;

{ Skips a fatal error report and returns past its argument. }
function HookSkipFatal(M: TLisaMachine): Boolean;         { 880CF8 }
var ret: LongWord;
begin
  ret := M.Bus.Read32(M.Cpu.A[7], M.Cpu.Sup);
  M.Cpu.A[7] := M.Cpu.A[7] + 6;
  M.Cpu.PC := ret;
  Result := True;
end;

{ Changes a value on the stack, then lets the instruction run. }
function HookPatchDB56(M: TLisaMachine): Boolean;         { 882544 }
const one: array[0..3] of Byte = (0, 0, 0, 1);
begin
  Poke(M, M.Cpu.A[7] and $FFFFFF, one, 4);
  Result := False;
end;

function HookGuardStore(M: TLisaMachine): Boolean;        { 881360 }
{ A store to an address outside RAM or in the low 8K is skipped; the store is
  a two-byte instruction. }
var a0: LongWord;
begin
  a0 := M.Cpu.A[0] and $FFFFFF;
  if (a0 >= $900000) or (a0 < $2000) then
  begin
    M.Cpu.PC := (M.Cpu.PC + 2) and $FFFFFF;
    Exit(True);
  end;
  Result := False;
end;

{ Ends a copy loop whose pointers have run away. }
function HookCopyLoopGuard(M: TLisaMachine): Boolean;     { 20581A }
begin
  if (M.Cpu.A[2] > $FFFFFF) or (M.Cpu.D[0] > $FFFFFF) then
    M.Cpu.A[2] := M.Cpu.D[0] + 4;
  Result := False;
end;

{ Avoids a division by zero: 512 bytes to a block. }
function HookDivisorGuard(M: TLisaMachine): Boolean;      { 882926 }
begin
  if M.Cpu.D[1] = 0 then M.Cpu.D[1] := $200;
  Result := False;
end;

{ Jumps over a loop that waits for the disk controller. }
function HookLoaderIWMPoll(M: TLisaMachine): Boolean;     { 7F0B8 }
begin
  M.Cpu.PC := (M.Cpu.PC + $10) and $FFFFFFFF;
  Result := True;
end;

{ --- cloader_trace boot forcing ------------------------------------------- }

{ Makes a test report success, then goes on with the ROM's own code. }
function HookFE0AE2(M: TLisaMachine): Boolean;
begin
  M.Cpu.D[0] := 1;
  Result := False;
end;

{ Goes straight to the start-up device selection, past the self tests. }
function HookForceBoot(M: TLisaMachine): Boolean;         { FE2DC6, once }
begin
  if ForcedBoot then Exit(False);
  ForcedBoot := True;
  M.Cpu.PC := $FE16E6;
  { The OS loader enters LisaBug when the word at $10000 is not -1 (debug
    mode "via boot prom", source-LOADER adr_debugmode); the skipped memory
    tests would leave -1 there [TBD: the tests' last pattern]. Not for
    --no-fdc, to keep the Python reference's memory. }
  if M.Bus.IO.FdcEnabled then
  begin
    M.Bus.Mem[M.Bus.RamLo + $10000] := $FF;
    M.Bus.Mem[M.Bus.RamLo + $10001] := $FF;
  end;
  Result := True;
end;

function HookForceFloppySel(M: TLisaMachine): Boolean;    { FE1754 }
begin
  if BootFromHardDisk then
  begin
    M.Cpu.D[0] := (M.Cpu.D[0] and $FFFFFF00) or ForcedHardDiskId;
    M.Bus.Mem[M.Bus.RamLo + $01B3] := ForcedHardDiskId;
  end
  else
  begin
    M.Cpu.D[0] := (M.Cpu.D[0] and $FFFFFF00) or ForcedFloppyId;
    M.Bus.Mem[M.Bus.RamLo + $01B3] := ForcedFloppyId;   { raw RAM write, as in Python (no overlay mark) }
  end;
  Result := False;
end;

{ The $FE addresses are in ROM H, the $88 and $7F ones are two copies of the
  loader's runtime, and the others are in the loader. }
procedure InstallFloppyBootStubs(M: TLisaMachine);
begin
  M.SetHook($FE1D70, @HookReadSector);
  M.SetHook($FE1D76, @HookReadSector);
  M.SetHook($FE2132, @HookHandshakeOK);
  M.SetHook($FE2122, @HookHandshakeOK);
  M.SetHook($FE211A, @HookHandshakeOK);
  M.SetHook($FE1A36, @HookHandshakeOK);
  M.SetHook($FE1B9A, @HookFloppyProbe);
  M.SetHook($FE1E04, @HookHandshakeOK);
  M.SetHook($FE1E72, @HookHandshakeOK);
  M.SetHook($FE1C82, @HookBootLoad);
  M.SetHook($8800AE, @HookPlainRts);
  M.SetHook($7F00AE, @HookPlainRts);
  M.SetHook($8800CE, @HookIOWrapper);
  M.SetHook($7F00CE, @HookIOWrapper);
  M.SetHook($880CF8, @HookSkipFatal);
  M.SetHook($7F0CF8, @HookSkipFatal);
  M.SetHook($882544, @HookPatchDB56);
  M.SetHook($7F2544, @HookPatchDB56);
  M.SetHook($881360, @HookGuardStore);
  M.SetHook($7F1360, @HookGuardStore);
  M.SetHook($20581A, @HookCopyLoopGuard);
  M.SetHook($882926, @HookDivisorGuard);
  M.SetHook($7F2926, @HookDivisorGuard);
  M.SetHook($07F0B8, @HookLoaderIWMPoll);
end;

{ The same for each boot: the "ready" line stub and the three hooks. }
procedure InstallBootForcing(M: TLisaMachine);
begin
  ForcedBoot := False;
  M.Bus.IO.Via2.CopsReadyStub := True;
  M.SetHook($FE0AE2, @HookFE0AE2);
  M.SetHook($FE2DC6, @HookForceBoot);
  M.SetHook($FE1754, @HookForceFloppySel);
end;

end.
