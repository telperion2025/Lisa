{
    Carthage's heap for the system unit: the data segment grows with the
    break system call, from the end of the program's bss (_end).

    Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
}

var
  { The link script (user.ld) defines _end: the first address after the
    program's variables. The heap begins there. }
  carthage_end: byte; external name '_end';
  curbrk: PtrUInt = 0;     { end of the heap so far; 0 before the first call }

{ Called by the memory manager for another chunk. Asks the kernel to move the
  end of the data area up, in steps of 8 bytes. }
function SysOSAlloc(size: ptruint): pointer;
var nb: PtrUInt;
begin
  if curbrk = 0 then curbrk := (PtrUInt(@carthage_end) + 7) and not PtrUInt(7);
  nb := curbrk + ((size + 7) and not PtrUInt(7));
  if carthage_syscall(SYS_break, LongInt(nb)) = -1 then
  begin
    { No memory: the memory manager then gives run-time error 203. }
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
