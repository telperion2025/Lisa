{ sysent.inc - Carthage's system call interface, shared by the kernel
  (sysent.pas) and the runtime library (carthage/rtl/system.pp).

  Numbers, errno values, signals, open flags, modes and ioctls follow
  4.4BSD-Lite2 (sys/syscall.h, sys/errno.h, sys/signal.h, sys/fcntl.h,
  sys/stat.h, sys/ttycom.h, sys/termios.h). Differences: off_t is 32 bits
  (lseek takes fd, offset, whence), and stat is Carthage's own TStat below.

  Calling convention: TRAP #0 with the number in d0 and the arguments as
  longs on the user stack at sp+8 (a Pascal cdecl stub's frame: return
  address, number, arguments). The result comes back in d0 with the carry
  clear, or the errno in d0 with the carry set.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }

{ The system calls' numbers. }
const
  SYS_exit = 1;        SYS_fork = 2;         SYS_read = 3;
  SYS_write = 4;       SYS_open = 5;         SYS_close = 6;
  SYS_wait4 = 7;       SYS_link = 9;         SYS_unlink = 10;
  SYS_chdir = 12;      SYS_fchdir = 13;      SYS_mknod = 14;
  SYS_chmod = 15;      SYS_chown = 16;       SYS_break = 17;
  SYS_getfsstat = 18;  SYS_getpid = 20;      SYS_setuid = 23;
  SYS_getuid = 24;     SYS_geteuid = 25;     SYS_access = 33;
  SYS_sync = 36;       SYS_kill = 37;        SYS_getppid = 39;
  SYS_dup = 41;        SYS_pipe = 42;        SYS_getegid = 43;
  SYS_sigaction = 46;  SYS_getgid = 47;      SYS_sigprocmask = 48;
  SYS_getlogin = 49;   SYS_setlogin = 50;    SYS_ioctl = 54;
  SYS_reboot = 55;     SYS_symlink = 57;     SYS_readlink = 58;
  SYS_execve = 59;     SYS_umask = 60;       SYS_chroot = 61;
  SYS_getpgrp = 81;    SYS_setpgid = 82;     SYS_setitimer = 83;
  SYS_dup2 = 90;       SYS_fcntl = 92;       SYS_fsync = 95;
  SYS_setpriority = 96; SYS_sigreturn = 103; SYS_sigsuspend = 111;
  SYS_gettimeofday = 116; SYS_getrusage = 117; SYS_settimeofday = 122;
  SYS_rename = 128;    SYS_mkdir = 136;      SYS_rmdir = 137;
  SYS_setsid = 147;    SYS_setgid = 181;     SYS_stat = 188;
  SYS_fstat = 189;     SYS_lstat = 190;      SYS_getdirentries = 196;
  SYS_lseek = 199;     SYS_sysctl = 202;
  { Carthage's own, above 4.4BSD's last (sysctl, 202) }
  SYS_kinfo = 240;     { kinfo(what, buf, len): process table, memory, swap }
  SYS_alarm = 241;     { alarm(seconds): what 4.4BSD's libc builds from setitimer }
  SYS_sleep = 242;     { sleep(ticks) }
  NSYSENT = 243;

  { errno }
  EPERM = 1; ENOENT = 2; ESRCH = 3; EINTR = 4; EIO = 5; ENXIO = 6;
  E2BIG = 7; ENOEXEC = 8; EBADF = 9; ECHILD = 10; EDEADLK = 11;
  ENOMEM = 12; EACCES = 13; EFAULT = 14; ENOTBLK = 15; EBUSY = 16;
  EEXIST = 17; EXDEV = 18; ENODEV = 19; ENOTDIR = 20; EISDIR = 21;
  EINVAL = 22; ENFILE = 23; EMFILE = 24; ENOTTY = 25; ETXTBSY = 26;
  EFBIG = 27; ENOSPC = 28; ESPIPE = 29; EROFS = 30; EMLINK = 31;
  EPIPE = 32; EDOM = 33; ERANGE = 34; EAGAIN = 35; ELOOP = 62;
  ENAMETOOLONG = 63; ENOTEMPTY = 66; ENOSYS = 78;
  EJUSTRETURN = -2;    { kernel only: the frame is already set }

  { signals }
  SIGHUP = 1; SIGINT = 2; SIGQUIT = 3; SIGILL = 4; SIGTRAP = 5;
  SIGABRT = 6; SIGEMT = 7; SIGFPE = 8; SIGKILL = 9; SIGBUS = 10;
  SIGSEGV = 11; SIGSYS = 12; SIGPIPE = 13; SIGALRM = 14; SIGTERM = 15;
  SIGURG = 16; SIGSTOP = 17; SIGTSTP = 18; SIGCONT = 19; SIGCHLD = 20;
  SIGTTIN = 21; SIGTTOU = 22; SIGIO = 23; SIGXCPU = 24; SIGXFSZ = 25;
  SIGVTALRM = 26; SIGPROF = 27; SIGWINCH = 28; SIGINFO = 29;
  SIGUSR1 = 30; SIGUSR2 = 31;
  NSIG = 32;
  SIG_DFL = 0; SIG_IGN = 1;
  SIG_BLOCK = 1; SIG_UNBLOCK = 2; SIG_SETMASK = 3;
  SA_RESTART = 2;

  { wait4 options and status }
  WNOHANG = 1; WUNTRACED = 2;

  { open flags }
  O_RDONLY = 0; O_WRONLY = 1; O_RDWR = 2; O_ACCMODE = 3;
  O_NONBLOCK = 4; O_APPEND = 8; O_CREAT = $200; O_TRUNC = $400;
  O_EXCL = $800; O_NOCTTY = $8000;
  FD_CLOEXEC = 1;
  F_DUPFD = 0; F_GETFD = 1; F_SETFD = 2; F_GETFL = 3; F_SETFL = 4;

  SEEK_SET = 0; SEEK_CUR = 1; SEEK_END = 2;

  { access }
  F_OK = 0; X_OK = 1; W_OK = 2; R_OK = 4;

  { file modes }
  S_IFMT = $F000; S_IFIFO = $1000; S_IFCHR = $2000; S_IFDIR = $4000;
  S_IFBLK = $6000; S_IFREG = $8000; S_IFLNK = $A000; S_IFSOCK = $C000;
  S_ISUID = $800; S_ISGID = $400; S_ISVTX = $200;

  { dirent d_type }
  DT_UNKNOWN = 0; DT_FIFO = 1; DT_CHR = 2; DT_DIR = 4; DT_BLK = 6;
  DT_REG = 8; DT_LNK = 10;

  { reboot }
  RB_AUTOBOOT = 0; RB_NOSYNC = 4; RB_HALT = 8; RB_POWEROFF = $4000;

  { ioctls (sys/ttycom.h) }
  TIOCGETA = $402C7413; TIOCSETA = $802C7414; TIOCSETAW = $802C7415;
  TIOCSETAF = $802C7416; TIOCGPGRP = $40047477; TIOCSPGRP = $80047476;
  TIOCGWINSZ = $40087468; TIOCSCTTY = $20007461; TIOCNOTTY = $20007471;
  TIOCFLUSH = $80047410; FIONREAD = $4004667F;

  { termios (sys/termios.h) }
  NCCS = 20;
  VEOF = 0; VEOL = 1; VERASE = 3; VWERASE = 4; VKILL = 5; VREPRINT = 6;
  VINTR = 8; VQUIT = 9; VSUSP = 10; VSTART = 12; VSTOP = 13;
  VMIN = 16; VTIME = 17;
  { c_iflag }
  BRKINT = $2; ICRNL = $100; INLCR = $40; IGNCR = $80; IXON = $200;
  ISTRIP = $20;
  { c_oflag }
  OPOST = $1; ONLCR = $2;
  { c_lflag }
  ECHOKE = $1; ECHOE = $2; ECHOK = $4; ECHO = $8; ECHONL = $10;
  ECHOCTL = $40; ISIG = $80; ICANON = $100; IEXTEN = $400;
  TOSTOP = $400000; NOFLSH = $80000000;
  { c_cflag }
  CS8 = $300; CREAD = $800; HUPCL = $4000; CLOCAL = $8000;
  TCSANOW = 0; TCSADRAIN = 1; TCSAFLUSH = 2;

  { kinfo }
  KINFO_PROC = 1; KINFO_MEM = 2; KINFO_HOST = 3;

type
  { Carthage's struct stat }
  TStat = packed record
    st_dev: LongInt;
    st_ino: LongInt;
    st_mode: Word;
    st_nlink: Word;
    st_uid: LongInt;
    st_gid: LongInt;
    st_rdev: LongInt;
    st_size: LongInt;
    st_atime: LongInt;
    st_mtime: LongInt;
    st_ctime: LongInt;
    st_blocks: LongInt;
    st_blksize: LongInt;
  end;

  TTermios = packed record
    c_iflag, c_oflag, c_cflag, c_lflag: LongWord;
    c_cc: packed array[0..NCCS - 1] of Byte;
    c_ispeed, c_ospeed: LongInt;
  end;

  TWinsize = packed record
    ws_row, ws_col, ws_xpixel, ws_ypixel: Word;
  end;

  TTimeval = packed record
    tv_sec, tv_usec: LongInt;
  end;

  { sigaction: handler, mask, flags (4.4BSD's order) }
  TSigaction = packed record
    sa_handler: LongWord;
    sa_mask: LongWord;
    sa_flags: LongInt;
  end;

  { what the kernel puts on the user stack for a signal handler: the
    handler gets sig as its cdecl argument; sigreturn(@sc) puts it all back }
  TSigcontext = packed record
    sc_mask: LongWord;
    sc_sr: LongWord;
    sc_pc: LongWord;
    sc_d: packed array[0..7] of LongWord;
    sc_a: packed array[0..6] of LongWord;
    sc_usp: LongWord;
  end;

  { getdirentries returns these, 4.4BSD's struct dirent, in 512-byte
    chunks; an entry with d_ino 0 is unused }
  TDirent = packed record
    d_ino: LongWord;
    d_reclen: Word;
    d_type: Byte;
    d_namlen: Byte;
    d_name: packed array[0..255] of Char;
  end;
  PDirent = ^TDirent;

  { kinfo(KINFO_PROC) fills an array of these }
  TKinfoProc = packed record
    kp_pid, kp_ppid, kp_pgrp, kp_uid: LongInt;
    kp_stat: Byte;          { 1 sleep, 2 run, 3 zombie, 4 stopped }
    kp_flag: Byte;          { 1 in memory }
    kp_tty: SmallInt;       { device of the controlling tty, -1 none }
    kp_size: LongInt;       { bytes of memory }
    kp_time: LongInt;       { ticks of CPU }
    kp_wchan: LongWord;
    kp_comm: string[15];
  end;

  { kinfo(KINFO_MEM) }
  TKinfoMem = packed record
    km_physmem, km_freemem, km_kernel: LongInt;
    km_swaptotal, km_swapfree: LongInt;
    km_swapouts, km_swapins: LongInt;
    km_nproc, km_maxproc: LongInt;
    km_bufs, km_bufsize: LongInt;
    km_ticks: LongInt;
    km_machine: string[23];
  end;

const
  { Where a program's three pieces are in its own address space. }
  { the a.out header Carthage's exec reads (carthage/tools/mkroot.pas
    writes it): text at 0, data at DATABASE, stack below USRSTACK }
  AOUT_MAGIC = $43415254;   { 'CART' }
  DATABASE = $100000;
  USRSTACK = $FC0000;
