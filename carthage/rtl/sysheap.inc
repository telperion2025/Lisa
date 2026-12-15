{
    Carthage's heap for the system unit: the data segment grows with the
    break system call, from the end of the program's bss (_end).

    Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).
}

var
  carthage_end: byte; external name '_end';
  curbrk: PtrUInt = 0;

function SysOSAlloc(size: ptruint): pointer;
var nb: PtrUInt;
begin
  if curbrk = 0 then curbrk := (PtrUInt(@carthage_end) + 7) and not PtrUInt(7);
  nb := curbrk + ((size + 7) and not PtrUInt(7));
  if carthage_syscall(SYS_break, LongInt(nb)) = -1 then
  begin
    SysOSAlloc := nil;
    exit;
  end;
  SysOSAlloc := pointer(curbrk);
  curbrk := nb;
end;

{ the break only grows: memory given back stays the program's }
procedure SysOSFree(p: pointer; size: ptruint);
begin
end;
