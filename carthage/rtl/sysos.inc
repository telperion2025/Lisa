{
    Carthage's system calls for the system unit: the constants come from
    the kernel's own declarations (carthage/sys/sysent.inc), and errors
    become Free Pascal's InOutRes codes.

    Copyright (c) 2026 telperion2025. MIT licence (see LICENSE).
}

{$i sysent.inc}

procedure Errno2InOutRes;
begin
  case errno of
    0: InOutRes := 0;
    ENOENT: InOutRes := 2;
    ENOTDIR: InOutRes := 3;
    EMFILE, ENFILE: InOutRes := 4;
    EPERM, EACCES, EEXIST, EROFS, ETXTBSY: InOutRes := 5;
    EBADF: InOutRes := 6;
    ENOMEM: InOutRes := 8;
    EINVAL: InOutRes := 87;
    EISDIR: InOutRes := 5;
    ENOSPC: InOutRes := 101;
    EIO: InOutRes := 154;
    EPIPE: InOutRes := 232;
  else
    InOutRes := errno;
  end;
end;

function do_isdevice(handle: thandle): boolean;
var t: TTermios;
begin
  do_isdevice := carthage_syscall(SYS_ioctl, handle, LongInt(TIOCGETA), LongInt(@t)) <> -1;
end;
