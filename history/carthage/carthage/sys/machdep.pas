{ machdep.pas - the Carthage kernel's view of the 68000 and the Lisa: the
  trap frame and switch context that locore.s builds, the assembly
  routines it exports, and the Lisa's fixed addresses.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit machdep;

{$mode objfpc}{$H-}{$R-}{$Q-}

interface

const
  { The boot ROM's globals [C, LISA_OS/OS source-LDEQU] }
  PROM_SCREEN = $110;       { the frame buffer's address }
  PROM_MEMSIZE = $294;      { last physical byte of memory + 1 }
  PROM_BYTE0 = $2A4;        { first physical byte: $80000 under 2 MB }
  PROM_BOOTDEV = $1B3;      { 0 Twiggy, 1 ProFile, 2 Sony, 3 Widget, ... }
  PROM_VERSION = $FE3FFC;   { the ROM's version word }

  { The MMU loader's table (locore.s MMUTAB) }
  MMUTAB = $7A00;

  { Status register $FCF801, active low: bit 2 vertical retrace [C] }
  STATUSREG = $FCF801;
  VR_DISABLE = $FCE018;     { any access: disable and clear the retrace interrupt }
  VR_ENABLE = $FCE01A;

  { The keyboard (COPS) VIA [C, RM248.E, LIBHW]: registers two bytes apart }
  KBVIA = $FCDD81;
  { The parallel (ProFile) VIA: registers eight bytes apart }
  PVIA = $FCD901;

  { SR bits }
  PSL_S = $2000;
  PSL_IPL = $0700;

type
  { The registers as locore.s pushes them on a trap; a change here must be
    made there too. }
  PTrapFrame = ^TTrapFrame;
  TTrapFrame = packed record
    usp: LongWord;
    d: array[0..7] of LongWord;
    a: array[0..6] of LongWord;
    sr: Word;
    pc: LongWord;
  end;

  { What savectx keeps: only the registers a Pascal call must preserve. }
  PCtx = ^TCtx;
  TCtx = packed record
    d: array[2..7] of LongWord;
    a: array[2..7] of LongWord;
    sr: Word;
  end;

  { One segment's limit and origin, in the order the loader reads them. }
  TSegTab = packed array[0..127] of packed record slim, sorg: Word; end;
  PSegTab = ^TSegTab;

{ The routines in locore.s. }
function savectx(c: PCtx): LongInt; external name 'savectx';
procedure resume(c: PCtx); external name 'resume';
function splhigh: Word; external name 'splhigh';
function spltty: Word; external name 'spltty';
function spl0: Word; external name 'spl0';
procedure splx(s: Word); external name 'splx';
procedure idle; external name 'idle';
procedure halt; external name 'halt';
procedure mmuload(ctx: LongInt); external name 'mmuload';
procedure setctx(ctx: LongInt); external name 'setctx';
procedure bcopy(src, dst: Pointer; n: LongInt); external name 'bcopy';
procedure bzero(p: Pointer; n: LongInt); external name 'bzero';

{ Its variables, and two addresses for a new process's first return. }
var
  bootlabel: Pointer; external name 'bootlabel';
  faultaddr: LongWord; external name 'faultaddr';
  faultfc: Word; external name 'faultfc';
  forkret_addr: Byte; external name 'forkret';
  rexit_addr: Byte; external name 'rexit';

{ Reading and writing the hardware's fixed addresses. }
function peekb(a: LongWord): Byte; inline;
procedure pokeb(a: LongWord; v: Byte); inline;
function peekw(a: LongWord): Word; inline;
function peekl(a: LongWord): LongWord; inline;
procedure pokel(a: LongWord; v: LongWord); inline;

implementation

function peekb(a: LongWord): Byte; inline;
begin
  Result := PByte(Pointer(a))^;
end;

procedure pokeb(a: LongWord; v: Byte); inline;
begin
  PByte(Pointer(a))^ := v;
end;

function peekw(a: LongWord): Word; inline;
begin
  Result := PWord(Pointer(a))^;
end;

function peekl(a: LongWord): LongWord; inline;
begin
  Result := PLongWord(Pointer(a))^;
end;

procedure pokel(a: LongWord; v: LongWord); inline;
begin
  PLongWord(Pointer(a))^ := v;
end;

end.
