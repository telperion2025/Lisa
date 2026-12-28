{ lisarun - boot a Lisa 2 from ROM H and a floppy image, or a Lisa 1 with
  its two Twiggy drives.

    lisarun [--model lisa1|2/5|2/10|macxl] [--ram SIZE] [--lisa1] [--macxl] [--double-sided] [--pram FILE] [--boot-rom REV] [--io-rom REV] [--disk PATH]
            [--disk2 PATH] [--steps N] [--trace] [--trace-from N] [--profile]
            [--dump ADDR:LEN] [--watch ADDR:LEN] [--mmu] [--rom-dir DIR] [--synth-rom-dir DIR]
            [--no-forcing] [--no-fdc] [--fdc-log] [--cops-log] [--exceptions]
            [--screen FILE.pbm] [--input FILE] [--hd FILE] [--hd-log]
            [--boot-hd] [--fixed-clock] [--clock YYYY-MM-DD[THH:MM]] [--serial N]
            [--speed turbo|lisa|cycles] [--sound FILE.wav]
            [--window] [--scale N] [--no-audio] [--printer FILE]
            [--port-a SPEC] [--port-b SPEC]
            [--settings FILE] [--print-settings] [--save-floppies]
            [--keyboard us|uk|de|fr]
            [--install office|workshop|office+workshop] [--install-disks DIR]

  lisarun --help lists the options; the command line is read with
  ArgParse (third_party/python_to_pascal), which reports a bad option or
  value with the usage line and exit status 2.

  --profile prints the 40 busiest PCs and the exceptions taken; --dump prints
  logical memory (hex ADDR:LEN, supervisor view) after the run; --mmu prints
  every segment that is not invalid; --watch reports each write to a logical
  range (hex ADDR:LEN) with the step and PC; --fdc-log prints each floppy
  controller command; --cops-log each COPS command; --input runs a script
  of keyboard and mouse events and screen captures (see inputscript.pas);
  --card-hd puts Apple's Dual Parallel Port card in expansion slot
  --card-slot (1-3, default 1) with a 5 MB ProFile on its --card-port
  (upper, the default, or lower); its image in FILE as for --hd. The
  defaults are where the Office System 3.0 looks when its parameter
  memory holds no configuration of its own (Preferences, Connect
  Devices: "Expansion Slot 1, 2 Port Card", "Upper Connector, Profile",
  which it calls slot 1, connector 2); elsewhere, tell Preferences first
  [C: LisaFAQ 3.5.1.1]. lisa_parallel_interface_193A.bin (341-0193-A) in
  the ROM directory is the card's ROM (with --boot-rom S, the
  replacement synth_card.bin in --synth-rom-dir, roms/synth/card.s).
  --hd attaches a 5 MB ProFile on the parallel port, its image in FILE
  (532-byte blocks; created blank if missing, saved after the run when
  written); --hd-log prints each ProFile handshake and block; --boot-hd
  makes the boot forcing start up from the hard disk, not the floppy.
  The clock starts at the host's local time (1980-1995 only: a later year
  shows as the one with the same calendar); --fixed-clock starts it at
  1984 day 1 00:00 for repeatable runs; --clock sets a date (1980-1995)
  and time.
  --serial sets the machine's serial number, which the video state PROM
  holds (8 decimal digits; default 01234567). The Office System ties the
  first copy of a master tool disk to it. Before 2026-12-11 lisarun gave
  every Lisa the number 0, which left master tools uncopyable; give
  --serial 0 to run a hard disk whose tools were copied then.
  --exceptions prints each bus error and each exception
  other than interrupts and TRAPs; --screen saves the frame buffer the
  video latch points at as a 720x364 PBM image. --no-fdc leaves the floppy
  controller out and lets invalid MMU segments pass through, as the Python
  reference does (lockstep uses it).

  --speed sets the timing. turbo (the default) gives the devices one E
  clock per instruction and runs as fast as the host can, many times a
  real Lisa. lisa counts the 68000's clock cycles (5.09376 MHz) and gives
  the devices one E clock per 10 of them, and holds the run to the wall
  clock: the speed of a real Lisa (2x and 4x hold it to twice and four
  times that). cycles counts cycles the same way but
  runs as fast as it can (emulated time is still the Lisa's). --sound
  records the speaker to a WAV file (22050 Hz, 16-bit mono, in emulated
  time).

  --window shows the screen live in a window (SDL2, loaded at run time;
  see display.pas) and takes the host's keyboard and mouse. The run then
  goes on until the window is closed or the OS turns the power off, unless
  --steps is given; the speed is lisa unless --speed says otherwise, and
  the speaker plays through the host's sound (--no-audio to keep quiet).
  Closing the window presses the Lisa's power button; closing it again
  quits at once. F12 is the power button too. --scale sets the window's
  size (1 = 720x546, the Lisa's 4:3 shape). With --input, the script
  plays in the window first (host input is ignored until its last event),
  then the window stays live. Without --window, nothing needs SDL2.

  The window has its own menu (F10 or the right mouse button) with the
  floppy and hard disks and the settings; F8 inserts a disk, F9 ejects
  one, and a disk image dropped on the window goes in the drive
  (docs/settings.md, winmenu.pas). Floppies are saved to their files when
  the Lisa ejects them and at the end of the run (the window's default;
  --save-floppies does the same without it). When the OS turns the power
  off the window stays open, with Start up again, unless --input or
  --steps was given.

  --settings reads the machine's settings file (docs/settings.md): the
  model, memory, ROMs, disks, speed, window, sound, clock, keyboard and
  so on, one "key = value" a line. The flags override it. With --window
  and no --settings, HD.settings beside --hd HD, or lisa.settings (in
  the current folder if it is there, else ~/.config/lisarun), is read if
  it is there, and the window saves its settings there. lisarun with no
  arguments at all opens the window. The ROMs are looked for in
  images/roms/lisa here, else beside lisarun (or the folder above it).
  --print-settings prints the settings the run would use and stops.
  --keyboard is the keyboard the Lisa is told it has (its COPS id: US,
  UK, German or French legends).

  --install builds the hard disk (--hd) by running Apple's installers, as
  a person would at the Lisa (hdinstall.pas): office, workshop, or both,
  one after the other (office+workshop or workshop+office), which puts
  the Office System and the Workshop on one disk. At start-up the
  Environments window then lists both, with Set Default. A blank or
  missing image is erased and initialized; one with a system on it keeps
  it (the installer's Don't Erase). The diskettes are found in
  --install-disks DIR (default the disk-folder setting, else build/disks).
  Each install runs at turbo speed and ends with the Lisa turned off; with
  --window the Lisa then starts up from the new hard disk.
  --install carthage instead writes Carthage, the Pascal Unix
  (docs/carthage.md), to the hard disk: the root image of its build
  (make carthage), sized for a ProFile or, with --model 2/10 or macxl, a
  Widget, and the machine preset HD.settings beside it. No floppies or
  installer run, so it takes a second; with --window or --steps the Lisa
  then starts up from it.

  --macxl makes the machine a Macintosh XL with the 1985 Screen Kit: boot
  ROM 3A (--boot-rom 3A says the same) and the kit's 608x431 screen with
  square dots, 76 bytes a line, which --screen saves and the window shows
  608x431 at scale 1. This is the machine MacWorks XL 3.0 and MacWorks
  Plus were made for; see scripts/macworks.sh. There is no boot forcing
  for ROM 3A: it puts up its Startup From menu, where Apple-2 starts the
  floppy (the script presses it), or starts up from the ProFile on its own.

  --pram keeps the parameter memory (the 80 bytes of the floppy
  controller's RAM that the Lisa's battery keeps: the boot ROM's, the
  OS's and, under MacWorks, the Mac's settings) in FILE: loaded at power
  on, saved after the run. A missing FILE is a battery that has run down
  (every byte $FF, so the software puts in its defaults). Without
  --pram the parameter memory starts as zeros, which pass the checksums,
  except with --macxl, where it starts run down: MacWorks takes zeros as
  valid Mac settings, among them a key repeat with no delay.

  --printer attaches a printer to serial port A that is always ready and
  saves every byte the Lisa sends it to FILE (print to file: the Office
  System's Imagewriter driver sends ImageWriter codes; see
  scripts/imagewriter-to-png.py). A FILE ending .png or .pdf gets the
  printed pages instead, drawn as an ImageWriter would print them
  (imagewriter.pas): FILE-1.png, FILE-2.png and so on, or one PDF.
  off, or nothing, is no printer. Without it nothing is on the port, and
  a print job waits in the queue as it would on a Lisa with no printer.

  --port-a and --port-b plug something on the host into a serial port
  (seriallink.pas). SPEC is modem (a Hayes modem: ATDT host[:port] makes
  a TCP connection, telnet's port 23 by default, ATDS [user@]host runs
  ssh to it; ATH hangs up, +++ returns to command mode), tcp:HOST:PORT
  (a cable to a TCP port), exec:COMMAND (a cable to COMMAND run in a
  pseudo-terminal, e.g. exec:ssh me@mac.local), pty[:LINK] (a host
  pseudo-terminal, named on standard error, LINK a symbolic link to it,
  for screen, minicom or cu on the host), file:PATH (what the Lisa sends,
  saved to PATH), loop (a loopback plug) or off. Port B is the one terminal programs use; --port-a cannot go
  with --printer.

  --debug runs the Lisa under a command line on standard input instead
  of for --steps: s [N] steps, r [N] runs (Control-C stops it), b ADDR
  sets a breakpoint, x shows the registers, m ADDR [LEN] memory, screen
  FILE saves the screen, save/load FILE the machine state (debugcon.pas).

  --trace writes one line per step to standard output (the lockstep format,
  see machine.pas); the summary goes to standard error.

  --lisa1 makes the machine a Lisa 1: the I/O board's floppy controller is
  the Twiggy one (I/O ROM 40, two drives; see floppyctl.pas), --disk goes
  in the upper drive (drive 1) and --disk2 in the lower (drive 2), and the
  boot forcing starts up from drive 1 if it has a disk, else drive 2. The
  boot ROM stays H unless --boot-rom names another revision (B, C, D, F,
  H: the lisa1_boot_* or lisa2_boot_* pair in the ROM directory).

  --boot-rom S is the replacement boot ROM (docs/synthetic-roms.md):
  synth_boot_hi.bin and synth_boot_lo.bin from roms/synth's build in
  build/synth (--synth-rom-dir), or synth_xl_boot_* with the Mac XL's screen
  on --model macxl. --boot-rom SXL is that Mac XL build on any model, as
  3A is (--macxl). lisarun's boot forcing hooks are ROM H's; for S and SXL
  the forcing is a start-up device written into the boot ROM's own bytes
  of parameter memory before power-on (--boot-hd or no floppy: the hard
  disk; else the floppy), and --no-forcing leaves S to parameter memory's
  start-up device and its own order.
  --io-rom F gives the Lisa 1 controller 341-0138-F's id ($52) rather than
  D/E's ($40).

  --model picks one of the Lisa family's models [C: LisaFAQ 3.3.1, 3.3.2,
  3.8.2, 3.14.5; RM248.S SETTYPE]; the other options can still change a
  part of it (--boot-rom, --io-rom, --ram, --double-sided):
    lisa1  Lisa 1 (1983): boot ROM H here (C on the real thing: --boot-rom
           C), I/O ROM 40, two Twiggy drives; --hd is a ProFile on the
           parallel port. The same as --lisa1.
    2/5    Lisa 2 with an external ProFile (1984): boot ROM H, I/O ROM A8
           (341-0290-B: VIAs on the E clock), one 400K Sony drive; --hd
           is the 5 MB ProFile on the parallel port.
    2/10   Lisa 2/10: boot ROM H, I/O ROM 88 (341-0281-D: the VIAs at
           CPU/4), one 400K Sony drive; --hd is the internal 10 MB Widget,
           on the parallel port that the 2/10 routes inside.
    macxl  Macintosh XL: a 2/10 with the Screen Kit (boot ROM 3A and the
           608x431 square-dot screen; see --macxl); --hd is its Widget.
  With no --model the machine is the one lisarun has always made: boot ROM
  H, I/O ROM 88, VIAs on the E clock and --hd a ProFile (hard disks made
  with it keep working; the Office System shows it as an internal disk).
  --ram sets the memory: 512K, 1M (the default), 1.5M or 2M; the boot ROM
  sizes it and the OS reports it [C: LisaFAQ 3.15.2, 2 MB at most].
  The Lisa 1 to Lisa 2 upgrade (LisaFAQ 3.8.2: I/O ROM 40 to 88 or A8,
  the Twiggies out and one Sony drive in) is the same hard disk and
  --pram file run first with --model lisa1 and then with --model 2/5.

  --double-sided fits a double-sided 800K Sony drive (Sun Remarketing's
  upgrade): the controller reports two heads, so side 1 can be read, and
  an 800K image (in the Mac's cylinder order) uses both sides.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program lisarun;

{$mode objfpc}{$H+}{$R-}{$Q-}

uses SysUtils, Classes, DateUtils, Math, ArgParse, imagewriter, debugcon, m68k, lisammu, machine, bringup, floppyctl, inputscript, speaker,
  cops, settings, display, seriallink, hdinstall, profile, appdirs, sdl2lib, Process{$ifdef unix}, BaseUnix, Unix{$endif};

var
  { The machine, and how many steps to run and how many were run. }
  M: TLisaMachine;
  steps, done: QWord;
  { Files and names from the options; '' means not given. }
  ioRomFile, ioRomMsg, cardRom, romSet, disk, disk2, romDir, screenFile, saveStateFile, loadStateFile, inputFile, hdFile, clockArg, bootRom, romLo, romHi, soundFile, speed: string;
  { Which kind of Lisa it is. }
  lisa1, diskGiven, doubleSided, widget: Boolean;
  model: string;
  hdLog, fixedClock, debugMode: Boolean;
  useWindow, noAudio, stepsGiven: Boolean;
  scale: Integer;
  { The live window, or nil. }
  win: TLisaWindow;
  winErr, diskErr: string;
  { Boot forcing with hooks (ROM H) or through parameter memory (ROM S). }
  script: TInputScript;
  forcing, synthForce: Boolean;
  i, k: Integer;
  t0: TDateTime;
  ms: Int64;
  { A large output buffer: --trace writes millions of lines. }
  outBuf: array[0..1 shl 20 - 1] of Char;
  dumps: array of string;
  printerFile, pramFile: string;
  cardHd, cardPort: string;
  cardSlot: Integer;
  printer: TStream;
  printed: TBytes;
  showMmu: Boolean;
  Cfg: TLisaSettings;
  settingsFile: string;
  startupErrors: string = '';
  bigScale: Integer;
  restart: Boolean;
  { --install: the system now, those still to come, and its diskettes. }
  installSys, installRest, installDir: string;
  installDisks: TDiskList;
  installBlank: Boolean;
  installLines: TStringList;
  { An install chosen in the window's menu, for the next lisarun. }
  installReq, installReqDir: string;
  winQuit: Boolean;
  { Opened as the app (Lisa.app from the Finder, or --app): the arguments
    appdirs.pas makes, and the machine's name. }
  appMode: Boolean;
  appArgs: TStringList;
  appMachine, switchMachine: string;

procedure StartWith(const args: array of AnsiString);
{ Replaces this process with a new lisarun with these arguments (on
  Windows, runs it and waits). }
var self_: AnsiString; {$ifdef unix} argv: array of PChar; i: Integer; {$endif}
begin
  Flush(Output);
  Flush(StdErr);
  {$ifdef unix}
  { The C library wants the arguments as a list that ends with nil, the
    program's name first. }
  argv := nil;
  SetLength(argv, Length(args) + 2);
  self_ := ParamStr(0);
  argv[0] := PChar(self_);
  for i := 0 to High(args) do argv[i + 1] := PChar(args[i]);
  argv[High(argv)] := nil;
  { This does not return unless it failed. }
  FpExecv(PChar(self_), @argv[0]);
  WriteLn(StdErr, 'lisarun: could not start again: error ', fpGetErrno);
  Halt(1);
  {$else}
  self_ := ParamStr(0);
  Halt(ExecuteProcess(self_, args));
  {$endif}
end;

procedure AppFatal(const Msg: string);
{ Stops lisarun with Msg; in the app, in a message box too. }
begin
  WriteLn(StdErr, 'lisarun: ', Msg);
  Flush(StdErr);
  if appMode then
    if not ShowMessageBox('Lisa', Msg, True) then;
  Halt(1);
end;

procedure StartAgain(const SettingsPath, RomDir: string; const Install: string = ''; const InstallDir: string = '');
{ A new lisarun in the window that reads the settings file; Install (as
  --install takes it) builds the hard disk first. }
var args: array of AnsiString;
begin
  args := nil;
  { The same window, settings and ROM folders again. }
  SetLength(args, 7);
  args[0] := '--window'; args[1] := '--settings'; args[2] := SettingsPath;
  args[3] := '--rom-dir'; args[4] := RomDir;
  args[5] := '--synth-rom-dir'; args[6] := SynthRomDir;
  { --rom-set is not a setting, so it goes again on the command line }
  if romSet = 'synthetic' then
  begin
    SetLength(args, Length(args) + 2);
    args[High(args) - 1] := '--rom-set'; args[High(args)] := romSet;
  end;
  if Install <> '' then
  begin
    SetLength(args, Length(args) + 4);
    args[High(args) - 3] := '--install'; args[High(args) - 2] := Install;
    args[High(args) - 1] := '--install-disks'; args[High(args)] := InstallDir;
  end;
  if appMode then
  begin
    SetLength(args, Length(args) + 2);
    args[High(args) - 1] := '--app-machine';
    args[High(args)] := appMachine;
  end;
  StartWith(args);
end;

function FindBesideProgram(const Dir: string): string;
{ A folder named relative to the current one (images/roms/lisa,
  build/synth): there if it is, else beside lisarun itself, so lisarun
  finds its ROMs whatever folder it is started from: Dir in lisarun's
  folder, in the one above it (build/lisarun in the repository), or in
  a Mac app's Resources. }
var base, c: string;
begin
  Result := Dir;
  if (Dir = '') or DirectoryExists(Dir) or (Dir[1] = PathDelim) then Exit;
  base := ExtractFilePath(ExpandFileName(ParamStr(0)));
  for c in [base, base + '..' + PathDelim, base + '..' + PathDelim + 'Resources' + PathDelim] do
    if DirectoryExists(c + Dir) then Exit(ExpandFileName(c + Dir));
end;

function DefaultSettingsFile: string;
{ The window's settings without --hd or --settings: lisa.settings here
  if there is one, else the user's own (~/.config/lisarun/lisa.settings
  on Linux and the Mac), so a lisarun opened from anywhere keeps them. }
var dir: string;
begin
  Result := 'lisa.settings';
  if FileExists(Result) then Exit;
  dir := GetAppConfigDir(False);
  if (dir = '') or not (DirectoryExists(dir) or ForceDirectories(dir)) then Exit;
  Result := IncludeTrailingPathDelimiter(dir) + 'lisa.settings';
end;

function InstallCarthage(const HdPath, Model: string; Widget: Boolean; out Err: string): Boolean;
{ --install carthage: the root disk image Carthage's build made
  (scripts/carthage-build.sh, make carthage) written to HdPath by mkroot,
  sized for the drive: 9728 blocks on a ProFile, 19456 on a Widget (an
  earlier Carthage disk is made afresh; any other system is refused). Then
  the machine preset beside it, HdPath.settings, which the window and
  --hd read: the model, this disk, and the clock from the host. }
const
  B = 'build/carthage/';
var
  outp, m, size, lab: string;
  L: TStringList;
begin
  Result := False;
  { The drive's size in blocks. }
  if Widget then size := '19456' else size := '9728';
  if not (FileExists(B + 'tools/mkroot') and FileExists(B + 'boot/boot.bin') and
          FileExists(B + 'sys/kernel.bin') and FileExists(B + 'proto')) then
  begin
    Err := 'Carthage is not built: make carthage (needs make carthage-tools once)';
    Exit;
  end;
  { a disk with another system on it is left alone }
  if FileExists(HdPath) and not HardDiskBlank(HdPath) then
  begin
    lab := '';
    with TFileStream.Create(HdPath, fmOpenRead) do
    try
      SetLength(lab, 4);
      Position := 20 + $1E0;   { the block's tag, then the label (fs.inc) }
      if Read(lab[1], 4) <> 4 then lab := '';
    finally
      Free;
    end;
    if lab <> 'CRTG' then
    begin
      Err := HdPath + ' holds another system: remove it first or name a new file';
      Exit;
    end;
  end;
  { mkroot puts the boot block, the kernel and the files of proto on the disk. }
  if not RunCommand(B + 'tools/mkroot', ['-s', size,
       B + 'boot/boot.bin', B + 'sys/kernel.bin', B + 'proto', HdPath], outp,
       [poStderrToOutPut]) then
  begin
    Err := 'mkroot failed: ' + Trim(outp);
    Exit;
  end;
  { Pass on what mkroot said. }
  Write(outp);
  m := Model;
  if m = '' then m := '2/5';
  L := TStringList.Create;
  try
    if m = 'macxl' then L.Add('# Carthage on a Macintosh XL (lisarun --install carthage)')
    else L.Add('# Carthage on a Lisa ' + m + ' (lisarun --install carthage)');
    L.Add('model = ' + m);
    L.Add('hd = ' + ExpandFileName(HdPath));
    L.Add('speed = lisa');
    L.SaveToFile(HdPath + '.settings');
  finally
    L.Free;
  end;
  Result := True;
end;

procedure InstallNext(const Rest: string);
{ The next system of --install: lisarun again with the same arguments but
  --install REST (each installer starts the Lisa afresh from its disk 1). }
var args: array of AnsiString; i, n: Integer; p: string;
begin
  { Copy the arguments one by one, replacing --install's. }
  args := nil;
  i := 1;
  while i <= ParamCount do
  begin
    p := ParamStr(i);
    n := Length(args);
    if p = '--install' then
    begin
      SetLength(args, n + 2);
      args[n] := '--install'; args[n + 1] := Rest;
      Inc(i);
    end
    else if Pos('--install=', p) = 1 then
    begin
      SetLength(args, n + 1);
      args[n] := '--install=' + Rest;
    end
    else
    begin
      SetLength(args, n + 1);
      args[n] := p;
    end;
    Inc(i);
  end;
  StartWith(args);
end;

{ For the debugger: the same as --save-state and --load-state, with an error
  message instead of an exception. }
function SaveStateTo(M: TLisaMachine; const FileName: string; out Error: string): Boolean;
begin
  Error := '';
  try
    M.SaveStateFile(FileName);
    Result := True;
  except
    on E: Exception do begin Error := E.Message; Result := False; end;
  end;
end;

function LoadStateFrom(M: TLisaMachine; const FileName: string; out Error: string): Boolean;
begin
  Error := '';
  try
    M.LoadStateFile(FileName);
    Result := True;
  except
    on E: Exception do begin Error := E.Message; Result := False; end;
  end;
end;

procedure DumpMemory(const Spec: string);
{ ADDR:LEN in hex, logical (supervisor, current MMU state); 16 bytes a line }
var p: Integer; addr, len, a, i: LongWord; line: string;
begin
  { The two hex numbers; ParseCommandLine has checked them. }
  p := Pos(':', Spec);
  addr := StrToInt('$' + Copy(Spec, 1, p - 1));
  len := StrToInt('$' + Copy(Spec, p + 1, 255));
  { counted, not compared with addr + len: near $FFFFFFFF that sum wrapped
    and the loop ran through 4 GB }
  if len = 0 then Exit;               { 0 to -1 would run through 4 GB }
  if len > $1000000 then len := $1000000;
  for i := 0 to Int64(len) - 1 do
  begin
    a := LongWord(addr + i);
    if i mod 16 = 0 then line := Format('%.6x:', [a and $FFFFFF]);
    try
      line := line + ' ' + IntToHex(M.Bus.Read8(a, True), 2);
    except
      on EM68kBusError do line := line + ' ..';
    end;
    if ((i + 1) mod 16 = 0) or (i + 1 = len) then WriteLn(line);
  end;
end;

{ The four contexts of 128 segments each. $C00 is "invalid". }
procedure DumpMmu;
var ctx, seg: Integer; r: TSegReg;
begin
  for ctx := 0 to 3 do
    for seg := 0 to 127 do
    begin
      r := M.Bus.Mmu.Regs[ctx, seg];
      if (r.Slim and $F00) <> $C00 then
        WriteLn(Format('ctx %d seg %.2x  sorg %.4x slim %.3x', [ctx, seg, r.Sorg, r.Slim]));
    end;
end;

{ The 40 busiest places, kept sorted while going through the counts. }
procedure DumpProfile;
var i, j, best: Integer; pcs: array[0..39] of LongWord; counts: array[0..39] of LongWord;
    c: LongWord; k: Integer;
begin
  for i := 0 to 39 do begin pcs[i] := 0; counts[i] := 0; end;
  for i := 0 to High(M.PCCount) do
  begin
    c := M.PCCount[i];
    if c <= counts[39] then Continue;
    k := 39;
    { Move the smaller ones down to make room. }
    while (k > 0) and (counts[k - 1] < c) do
    begin
      counts[k] := counts[k - 1]; pcs[k] := pcs[k - 1]; Dec(k);
    end;
    counts[k] := c; pcs[k] := i;
  end;
  WriteLn('top PCs (steps):');
  for i := 0 to 39 do
    if counts[i] > 0 then WriteLn(Format('  %.6x %d', [pcs[i], counts[i]]));
  WriteLn('interrupts taken (level: count):');
  for j := 1 to 7 do
    if M.IrqCount[j] > 0 then WriteLn(Format('  %d: %d', [j, M.IrqCount[j]]));
  WriteLn('exceptions taken (vector: count):');
  for j := 0 to 255 do
    if M.VecCount[j] > 0 then WriteLn(Format('  %d: %d', [j, M.VecCount[j]]));
  best := 0;
  if best = 0 then ;
end;

procedure ParseCommandLine;
{ The options, read with ArgParse (third_party/python_to_pascal): it gives
  --help, the usage line and the errors (exit 2) from these definitions. }
var
  P: TArgumentParser;
  Args: TParsedArguments;
  roms: TMutuallyExclusiveGroup;
  argv: TStringArray;
  s: string;
  k: Integer;
  lo, len: LongWord;
  L: TStringList;

  { Defines an option that takes a value. }
  procedure Opt(const Name, Metavar, Help: string; Kind: TArgumentType = atString);
  var A: TArgument;
  begin
    A := P.AddArgument(Name);
    A.Metavar := Metavar; A.HelpText := Help; A.ArgType := Kind;
  end;

  { Defines an option that is only there or not. }
  procedure Flag(const Name, Help: string);
  var A: TArgument;
  begin
    A := P.AddArgument(Name);
    A.Action := aaStoreTrue; A.HelpText := Help;
  end;

  { Ends lisarun with an error, as ArgParse does for its own. }
  procedure Fail(const Msg: string);
  begin
    if appMode then AppFatal(Msg);
    Write(StdErr, P.FormatUsage);
    WriteLn(StdErr, P.Prog, ': error: ', Msg);
    Halt(2);
  end;

  { a flag's value into the settings }
  procedure Put(const Key, Value: string);
  begin
    if not Cfg.Put(Key, Value) then Fail(Cfg.Errors[Cfg.Errors.Count - 1]);
  end;

  { hex ADDR:LEN, as --dump and --watch take it }
  procedure HexRange(const Name, Spec: string; out Addr, Len: LongWord);
  var c: Integer; a, n: LongInt;
  begin
    c := Pos(':', Spec);
    if not ((c > 1) and TryStrToInt('$' + Copy(Spec, 1, c - 1), a) and
            TryStrToInt('$' + Copy(Spec, c + 1, MaxInt), n) and (n > 0)) then
      Fail('argument ' + Name + ': expected hex ADDR:LEN, got ''' + Spec + '''');
    Addr := LongWord(a); Len := LongWord(n);
  end;

begin
  P := TArgumentParser.Create('lisarun',
    'Boot a Lisa 2 from ROM H and a floppy image, a Lisa 1 with its two ' +
    'Twiggy drives, or a Macintosh XL.',
    'The comment at the top of pascal/lisarun.pas describes each option in full.',
    '', '-', True, False);
  try
    { The definitions, in the order --help shows them. }
    with P.AddArgument('--model') do
    begin
      Choices := Strings(['lisa1', '2/5', '2/10', 'macxl']);
      HelpText := 'the Lisa model: lisa1, 2/5 (external ProFile), 2/10 (internal Widget) or macxl';
    end;
    with P.AddArgument('--ram') do
    begin
      Choices := Strings(['512K', '1M', '1.5M', '2M']);
      HelpText := 'memory: 512K, 1M (default), 1.5M or 2M';
    end;
    Flag('--lisa1', 'make the machine a Lisa 1 (Twiggy drives, I/O ROM 40)');
    roms := P.AddMutuallyExclusiveGroup;
    with roms.AddArgument('--macxl') do
    begin
      Action := aaStoreTrue;
      HelpText := 'make the machine a Macintosh XL (boot ROM 3A, Screen Kit screen)';
    end;
    with roms.AddArgument('--boot-rom') do
    begin
      Metavar := 'REV'; HelpText := 'boot ROM revision: B, C, D, F, H (default), 3A, S (the replacement ROM built into build/synth) or SXL (its Mac XL build, like 3A)';
    end;
    Opt('--io-rom', 'REV', 'Lisa 1 I/O ROM: F gives 341-0138-F''s id, others D/E''s');
    Flag('--print-settings', 'print the settings the run would use (file and flags) and stop');
    Flag('--save-floppies', 'save floppy images when the Lisa ejects them and at the end (the default with --window)');
    Opt('--app-machine', 'NAME', 'the Mac app''s machine being run (the app gives it when it starts again)');
    Opt('--settings', 'FILE', 'read the machine''s settings from FILE (flags override them); the window saves them there');
    with P.AddArgument('--keyboard') do
    begin
      Choices := Strings(['us', 'uk', 'de', 'fr']);
      HelpText := 'the keyboard the Lisa sees: us (default), uk, de or fr';
    end;
    Opt('--pram', 'FILE', 'keep the parameter memory in FILE (loaded at power on, saved after)');
    Opt('--disk', 'PATH', 'floppy image (the upper drive on a Lisa 1)');
    Flag('--double-sided', 'fit a double-sided 800K Sony drive (Sun''s 800K upgrade)');
    Opt('--disk2', 'PATH', 'floppy image for a Lisa 1''s lower drive');
    with P.AddArgument('--floppy-timing') do
    begin
      Choices := Strings(['fast', 'drive']);
      HelpText := 'floppy commands take a fixed short time (fast, default) or as long as on the drive: motor, seek, settling and rotation';
    end;
    Opt('--hd', 'FILE', 'attach a 5 MB ProFile (with --model 2/10 or macxl a 10 MB Widget), its image in FILE');
    Flag('--hd-log', 'print each ProFile handshake and block');
    Opt('--card-hd', 'FILE', 'put a Dual Parallel Port card in a slot with a 5 MB ProFile, its image in FILE');
    Opt('--card-slot', 'N', 'the card''s slot, 1-3 (default 1)', atInteger);
    with P.AddArgument('--card-port') do
    begin
      Choices := Strings(['lower', 'upper']);
      HelpText := 'the card''s port the ProFile is on: upper (default) or lower';
    end;
    Flag('--boot-hd', 'start up from the hard disk, not the floppy');
    Flag('--debug', 'step, run and stop the Lisa from a command line on standard input (debugcon.pas)');
    Opt('--rom-dir', 'DIR', 'where the ROM images are (default images/roms/lisa)');
    Opt('--synth-rom-dir', 'DIR', 'where the replacement ROM S is (default build/synth)');
    with P.AddArgument('--rom-set') do
    begin
      Metavar := 'SET'; Choices := Strings(['apple', 'synthetic']);
      HelpText := 'apple (the default): Apple''s ROMs from --rom-dir; synthetic: no Apple ROM file at all, the replacement boot ROM S (unless --boot-rom), its card ROM and the built-in floppy controller tables';
    end;
    Flag('--no-forcing', 'leave out the boot forcing');
    Flag('--no-fdc', 'leave out the floppy controller (as the Python reference does)');
    Opt('--steps', 'N', 'steps to run (default 8000000; no limit with --window)', atInteger);
    with P.AddArgument('--speed') do
    begin
      Choices := Strings(['turbo', 'lisa', '2x', '4x', 'cycles']);
      HelpText := 'timing: turbo (default), lisa (a real Lisa''s speed; the default with --window), 2x or 4x (twice or four times that) or cycles';
    end;
    Opt('--install', 'SYSTEMS', 'build the hard disk (--hd) with Apple''s installers: office, workshop or office+workshop; or carthage');
    Opt('--install-disks', 'DIR', 'where --install finds the diskettes (default the disk-folder setting, else build/disks)');
    Flag('--fixed-clock', 'start the clock at 1984 day 1 00:00');
    Opt('--clock', 'YYYY-MM-DD[THH:MM]', 'set the clock (1980-1995)');
    Opt('--serial', 'N', 'the machine''s serial number, 0-99999999 (default 1234567)', atInteger);
    Opt('--input', 'FILE', 'run a script of keyboard and mouse events (see inputscript.pas)');
    Opt('--screen', 'FILE.pbm', 'save the screen as a PBM image after the run');
    Opt('--save-state', 'FILE', 'save the whole machine (RAM, devices, disks) to FILE after the run');
    Opt('--load-state', 'FILE', 'start from a state saved by --save-state instead of powering on (give the same model and disks)');
    Opt('--sound', 'FILE.wav', 'record the speaker to a WAV file');
    Opt('--printer', 'FILE', 'attach a printer to serial port A: FILE gets its codes, FILE.png or FILE.pdf the printed pages');
    Opt('--port-a', 'SPEC', 'plug modem, tcp:HOST:PORT, exec:COMMAND, pty[:LINK], file:PATH or loop into serial port A');
    Opt('--port-b', 'SPEC', 'plug modem, tcp:HOST:PORT, exec:COMMAND, pty[:LINK], file:PATH or loop into serial port B');
    Opt('--serial-speed', 'lisa|turbo', 'lisa: the baud rate the Lisa sets (up to 57600); turbo: about 230,000 baud, which no real Lisa has');
    Flag('--window', 'show the screen live in a window (SDL2)');
    Opt('--scale', 'N', 'window size (1 = 720x546)', atInteger);
    Flag('--no-audio', 'keep the window quiet');
    Flag('--trace', 'write one line per step (the lockstep format)');
    Opt('--trace-from', 'N', 'trace from step N on', atInteger);
    Flag('--profile', 'print the busiest PCs and the exceptions taken');
    Opt('--handoff-poke', 'ADDR=HEX,...', 'with --rom-trace: write these bytes into low memory at each hand-off to a boot block');
    Flag('--handoff-clear-regs', 'with --rom-trace: set D2-D5 and A3-A6 to 0 at each hand-off to a boot block');
    Opt('--version-read', 'HEX', 'code outside the boot ROM reads this word at $FE3FFC instead of the ROM''s');
    Opt('--rom-trace', 'FILE', 'write each call into the boot ROM, each return and each ROM read from outside it to FILE, and the state at each hand-off to $20000 to FILE.snapN');
    with P.AddArgument('--dump') do
    begin
      Action := aaAppend; Metavar := 'ADDR:LEN';
      HelpText := 'print logical memory (hex) after the run; may be given more than once';
    end;
    Opt('--watch', 'ADDR:LEN', 'report each write to a logical range (hex)');
    Flag('--mmu', 'print every segment that is not invalid');
    Flag('--reloc-check', 'check each segment the OS moves in RAM: the same bytes at the old and new origin');
    Flag('--exceptions', 'print each bus error and exception other than interrupts and TRAPs');
    Flag('--fdc-log', 'print each floppy controller command');
    Flag('--cops-log', 'print each COPS command');

    { The arguments: the app's, or those of the command line. }
    argv := nil;
    if appArgs <> nil then
    begin
      SetLength(argv, appArgs.Count);
      for k := 0 to appArgs.Count - 1 do argv[k] := appArgs[k];
    end
    else
    begin
      SetLength(argv, ParamCount);
      for k := 1 to ParamCount do argv[k - 1] := ParamStr(k);
      { lisarun on its own (or opened from a file manager): the window }
      if ParamCount = 0 then
      begin
        SetLength(argv, 1);
        argv[0] := '--window';
      end;
    end;
    Args := P.ParseArgsOrExit(argv);
    try
      { The settings file first (--settings, or with --window the one
        beside the hard disk or lisa.settings, if there is one); then the
        flags, which override it. }
      if Args.IsSet('app_machine') then
      begin
        appMode := True;
        appMachine := Args.GetString('app_machine');
        disk := '';
      end;
      if Args.IsSet('settings') then settingsFile := Args.GetString('settings')
      else if Args.GetBoolean('window') then
      begin
        if Args.IsSet('hd') then settingsFile := Args.GetString('hd') + '.settings'
        else settingsFile := DefaultSettingsFile;
      end;
      if (settingsFile <> '') and FileExists(settingsFile) then
      begin
        if not Cfg.LoadFromFile(settingsFile) then Fail(Cfg.Errors.Text);
        for s in Cfg.Errors do
        begin
          WriteLn(StdErr, 'lisarun: ', settingsFile, ': ', s);
          startupErrors := startupErrors + settingsFile + ': ' + s + LineEnding;
        end;
      end
      else if Args.IsSet('settings') then
        WriteLn(StdErr, 'lisarun: ', settingsFile, ': no such file yet (the window saves it)');
      Cfg.Errors.Clear;

      { the flags that are settings }
      if Args.IsSet('model') then Put('model', Args.GetString('model'));
      if Args.GetBoolean('lisa1') then
      begin
        if Args.IsSet('model') and (Args.GetString('model') <> 'lisa1') then
          Fail('--lisa1 goes only with --model lisa1');
        Put('model', 'lisa1');
      end;
      if Args.IsSet('ram') then Put('ram', Args.GetString('ram'));
      if Args.GetBoolean('macxl') then Put('boot-rom', '3A');
      if Args.IsSet('boot_rom') then
      begin
        s := UpperCase(Args.GetString('boot_rom'));
        if s = 'A3' then s := '3A';
        Put('boot-rom', s);
      end;
      if Args.IsSet('io_rom') then
      begin
        s := UpperCase(Args.GetString('io_rom'));
        if s <> 'F' then s := 'D';
        Put('io-rom', s);
      end;
      if Args.IsSet('pram') then Put('pram', Args.GetString('pram'));
      if Args.IsSet('disk') then Put('disk', Args.GetString('disk'));
      if Args.IsSet('disk2') then Put('disk2', Args.GetString('disk2'));
      if Args.GetBoolean('double_sided') then Put('floppy', '800K');
      if Args.IsSet('hd') then Put('hd', Args.GetString('hd'));
      if Args.IsSet('card_hd') then Put('card-hd', Args.GetString('card_hd'));
      if Args.IsSet('card_slot') then
      begin
        if (Args.GetInteger('card_slot') < 1) or (Args.GetInteger('card_slot') > 3) then
          Fail('argument --card-slot: must be 1-3');
        Put('card-slot', IntToStr(Args.GetInteger('card_slot')));
      end;
      if Args.IsSet('card_port') then Put('card-port', Args.GetString('card_port'));
      if Args.IsSet('speed') then Put('speed', Args.GetString('speed'));
      if Args.GetBoolean('fixed_clock') then Put('clock', 'fixed');
      if Args.IsSet('clock') then
      begin
        s := Args.GetString('clock');
        if (s = 'host') or (s = 'fixed') or not Cfg.Put('clock', s) then
          Fail('argument --clock: expected YYYY-MM-DD[THH:MM] in 1980-1995, got ''' + s + '''');
      end;
      if Args.IsSet('serial') then
      begin
        if (Args.GetInteger('serial') < 0) or (Args.GetInteger('serial') > 99999999) then
          Fail('argument --serial: must be 0-99999999');
        Put('serial-number', IntToStr(Args.GetInteger('serial')));
      end;
      if Args.IsSet('printer') then Put('printer', Args.GetString('printer'));
      if Args.IsSet('port_a') then Put('port-a', Args.GetString('port_a'));
      if Args.IsSet('port_b') then Put('port-b', Args.GetString('port_b'));
      if Args.IsSet('serial_speed') then Put('serial-speed', Args.GetString('serial_speed'));
      if Args.IsSet('scale') then
      begin
        if Args.GetInteger('scale') < 1 then Fail('argument --scale: must be 1 or more');
        if Args.GetInteger('scale') > 4 then bigScale := Args.GetInteger('scale')
        else Put('scale', IntToStr(Args.GetInteger('scale')));
      end;
      if Args.GetBoolean('no_audio') then Put('sound', 'off');
      if Args.IsSet('keyboard') then Put('keyboard', Args.GetString('keyboard'));
      if Args.GetBoolean('save_floppies') then Put('save-floppies', 'on');
      if Args.GetBoolean('print_settings') then
      begin
        L := TStringList.Create;
        Cfg.SaveToStrings(L);
        for s in L do if (s <> '') and (s[1] <> '#') then WriteLn(s);
        L.Free;
        Halt(0);
      end;

      { Everything is in Cfg now. From here on the settings are turned into
        the machine and the variables above. }
      lisa1 := Cfg['model'] = 'lisa1';
      model := Cfg['model'];
      if model = 'default' then model := '';
      { The model decides the I/O board's ROM and how fast its VIAs run. }
      if model = '2/5' then M.Bus.IO.Fdc.SonyRomId := SONY_ROM_ID_2_5
      else if (model = '2/10') or (model = 'macxl') then
      begin
        M.Bus.IO.Fdc.SonyRomId := SONY_ROM_ID_2_10;
        M.Bus.IO.FastVias := True;
        widget := True;
        if model = 'macxl' then bootRom := '3A';
      end;
      M.Bus.IO.Fdc.Reset;   { takes the new ROM id }
      { 1M is the bus's own default. }
      s := Cfg['ram'];
      if s = '512K' then M.Bus.RamBytes := $80000
      else if s = '1.5M' then M.Bus.RamBytes := $180000
      else if s = '2M' then M.Bus.RamBytes := $200000;
      if Cfg['boot-rom'] <> 'model' then bootRom := Cfg['boot-rom'];
      if Cfg['io-rom'] = 'F' then M.Bus.IO.Fdc.TwiggyRomId := $52
      else M.Bus.IO.Fdc.TwiggyRomId := TW_ROM_ID;
      pramFile := Cfg['pram'];
      if Cfg.Given('disk') then begin disk := Cfg['disk']; diskGiven := True; end;
      disk2 := Cfg['disk2'];
      doubleSided := Cfg['floppy'] = '800K';
      hdFile := Cfg['hd'];
      hdLog := Args.GetBoolean('hd_log');
      debugMode := Args.GetBoolean('debug');
      cardHd := Cfg['card-hd'];
      cardSlot := StrToInt(Cfg['card-slot']);
      cardPort := Cfg['card-port'];
      if Args.GetBoolean('boot_hd') then BootFromHardDisk := True;
      if Args.IsSet('rom_dir') then romDir := Args.GetString('rom_dir');
      if Args.IsSet('synth_rom_dir') then SynthRomDir := Args.GetString('synth_rom_dir');
      romSet := 'apple';
      if Args.IsSet('rom_set') then romSet := Args.GetString('rom_set');
      { the synthetic set: ROM S, unless --boot-rom on the command line
        names another; --macxl, a Mac XL model or a saved boot-rom setting
        of Apple's take the replacement's build for that machine }
      if (romSet = 'synthetic') and not Args.IsSet('boot_rom') and
        (bootRom <> 'S') and (bootRom <> 'SXL') then
        if (bootRom = '3A') and (model <> 'macxl') then bootRom := 'SXL'
        else bootRom := 'S';
      if Args.GetBoolean('no_forcing') then forcing := False;
      if Args.GetBoolean('no_fdc') then M.Bus.IO.FdcEnabled := False;
      if Args.IsSet('steps') then
      begin
        if Args.GetInteger('steps') < 0 then Fail('argument --steps: must not be negative');
        steps := QWord(Args.GetInteger('steps')); stepsGiven := True;
      end;
      useWindow := Args.GetBoolean('window');
      { the speed is lisa in the window and turbo without it, unless set }
      if Cfg.Given('speed') or useWindow then speed := Cfg['speed'] else speed := 'turbo';
      s := Cfg['clock'];
      fixedClock := s = 'fixed';
      if (s <> 'host') and (s <> 'fixed') then clockArg := s;
      if Cfg.Given('serial-number') then
        M.Bus.IO.SetSerialNumber(LongWord(StrToInt(Cfg['serial-number'])));
      M.Bus.IO.Cops.KeyboardId := KeyboardIdFor(Cfg['keyboard']);
      inputFile := Args.GetString('input');
      screenFile := Args.GetString('screen');
      saveStateFile := Args.GetString('save_state');
      loadStateFile := Args.GetString('load_state');
      soundFile := Args.GetString('sound');
      printerFile := Cfg['printer'];
      if LowerCase(printerFile) = 'off' then printerFile := '';
      scale := StrToInt(Cfg['scale']);
      noAudio := Cfg['sound'] = 'off';
      if Args.GetBoolean('trace') then M.Trace := True;
      if Args.GetBoolean('reloc_check') then M.Bus.RelocCheck := True;
      if Args.GetString('floppy_timing') = 'drive' then M.Bus.IO.Fdc.Timing := True;
      if Args.IsSet('trace_from') then
      begin
        if Args.GetInteger('trace_from') < 0 then Fail('argument --trace-from: must not be negative');
        M.Trace := True; M.TraceFrom := QWord(Args.GetInteger('trace_from'));
      end;
      if Args.GetBoolean('profile') then begin M.Profile := True; SetLength(M.PCCount, $1000000); end;
      if Args.IsSet('rom_trace') then M.StartRomTrace(Args.GetString('rom_trace'));
      if Args.IsSet('handoff_poke') then
        if not Args.IsSet('rom_trace') or not M.AddHandoffPokes(Args.GetString('handoff_poke')) then
          Fail('--handoff-poke: want --rom-trace and ADDR=HEX[,ADDR=HEX...]');
      if Args.GetBoolean('handoff_clear_regs') then
        if Args.IsSet('rom_trace') then M.HandoffClearRegs := True
        else Fail('--handoff-clear-regs: want --rom-trace');
      if Args.IsSet('version_read') then
      begin
        M.Bus.VersionOverride := StrToIntDef('$' + Args.GetString('version_read'), -1) and $FFFF;
        M.Bus.VersionCpu := M.Cpu;
      end;
      { The options for looking inside, checked here before the run starts. }
      dumps := Args.GetList('dump');
      for s in dumps do HexRange('--dump', s, lo, len);
      if Args.IsSet('watch') then
      begin
        HexRange('--watch', Args.GetString('watch'), lo, len);
        M.Bus.WatchLo := lo;
        M.Bus.WatchHi := lo + len - 1;
        M.Bus.WatchCpu := M.Cpu;
      end;
      showMmu := Args.GetBoolean('mmu');
      M.Cpu.ExcLog := Args.GetBoolean('exceptions');
      M.Bus.IO.Fdc.Log := Args.GetBoolean('fdc_log');
      M.Bus.IO.Cops.Log := Args.GetBoolean('cops_log');

      { --install: the first system's installer, from its disk 1, driven by
        a script made here (hdinstall.pas) }
      if Args.IsSet('install') and (LowerCase(Trim(Args.GetString('install'))) = 'carthage') then
      begin
        if hdFile = '' then Fail('--install carthage needs a hard disk: --hd FILE (or hd in the settings)');
        if lisa1 then Fail('--install carthage: Carthage is for the Lisa 2 and the Macintosh XL (--model 2/5, 2/10 or macxl)');
        if not InstallCarthage(hdFile, model, widget, s) then Fail('--install carthage: ' + s);
        WriteLn('Carthage installed on ', hdFile, '; machine preset ', hdFile, '.settings');
        if not (useWindow or stepsGiven) then Halt(0);
        disk := ''; diskGiven := True;
        BootFromHardDisk := True;
      end
      else if Args.IsSet('install') then
      begin
        if not SplitInstall(Args.GetString('install'), installSys, installRest, s) then
          Fail('argument --install: ' + s);
        if hdFile = '' then Fail('--install needs a hard disk: --hd FILE (or hd in the settings)');
        if lisa1 then Fail('--install: the Office System 3.0 and the Workshop 3.0 are for the Lisa 2 (--model 2/5 or 2/10)');
        if (bootRom = '3A') or (model = 'macxl') then
          Fail('--install: use --model 2/10 (the Macintosh XL''s ROM 3A has no Lisa start-up forcing)');
        if inputFile <> '' then Fail('--install makes its own input script: it does not go with --input');
        if Args.IsSet('install_disks') then installDir := Args.GetString('install_disks')
        else if Cfg['disk-folder'] <> '' then installDir := Cfg['disk-folder']
        else installDir := 'build/disks';
        if not FindInstallDisks(installSys, installDir, installDisks, s) then Fail('--install: ' + s);
        installBlank := HardDiskBlank(hdFile);
        { Start from the installer's disk 1, with the script at the Lisa's
          keyboard and mouse. }
        disk := installDisks[0];
        diskGiven := True;
        BootFromHardDisk := False;
        if not Args.IsSet('speed') then speed := 'turbo';
        if not stepsGiven then begin steps := INSTALL_STEPS; stepsGiven := True; end;
        { The script is made now that it is known which disks there are. }
        installLines := TStringList.Create;
        InstallScript(installSys, installDisks, installBlank, installLines);
      end;
    finally
      Args.Free;
    end;
  finally
    P.Free;
  end;
end;

procedure StartAsApp;
{ Opened from the Finder (no arguments, inside Lisa.app; macOS may add a
  -psn_ argument) or with --app alone: the window with the current
  machine from the app's folder (appdirs.pas), on the built-in ROM S
  unless Apple's ROMs were chosen and are there. Anything that stops it
  is said in a message box, not only on stderr, which the Finder hides. }
var err, note: string;
begin
  { Anything else is an ordinary command line. }
  if not ((ParamCount = 0) and InAppBundle) and
     not ((ParamCount = 1) and ((ParamStr(1) = '--app') or (Copy(ParamStr(1), 1, 5) = '-psn_'))) then Exit;
  appMode := True;
  if not AppArguments(appArgs, err, note) then AppFatal(err);
  if note <> '' then
  begin
    WriteLn(StdErr, 'lisarun: ', note);
    Flush(StdErr);
    if not ShowMessageBox('Lisa', note, False) then;
  end;
  appMachine := CurrentMachine;
end;

{ The main program: defaults, options, the machine, the run, and then
  everything that is saved or reported afterwards. }
begin
  StartAsApp;
  steps := 8000000;
  disk := GetUserDir + 'mirrors/bitsavers-lisa/bits/workshop_3.0/688-0036_Pascal_Workshop_3.0_1.dc42';
  if appMode then disk := '';     { the app starts with an empty drive }
  romDir := 'images/roms/lisa';
  forcing := True;
  M := TLisaMachine.Create;
  { The settings start with their defaults. }
  Cfg := TLisaSettings.Create;
  ParseCommandLine;
  romDir := FindBesideProgram(romDir);
  SynthRomDir := FindBesideProgram(SynthRomDir);
  SetTextBuf(Output, outBuf, SizeOf(outBuf));
  { In the window the run has no end unless --steps gives one. }
  if useWindow then
  begin
    if speed = '' then speed := 'lisa';
    if not stepsGiven then steps := High(QWord);
  end;
  if (speed = 'lisa') or (speed = '2x') or (speed = '4x') then
  begin
    M.CycleTiming := True; M.RealTime := True; M.PaceFactor := SpeedFactor(speed);
  end
  else if speed = 'cycles' then M.CycleTiming := True;
  { An installer runs too fast for its sounds to make sense. }
  if installLines <> nil then noAudio := True;
  if (soundFile <> '') or (useWindow and not noAudio) then
  begin
    M.Bus.IO.Speaker := TSpeaker.Create;
    M.Bus.IO.Speaker.Keep := soundFile <> '';
  end;
  { Boot ROM 3A is the Macintosh XL Screen Kit's: it comes with the kit's
    608x431 square-dot screen. }
  if (bootRom = '3A') or (bootRom = 'A3') then
  begin
    bootRom := '3A';
    M.Bus.IO.UseMacXLScreen;
  end
  else if (bootRom = 'SXL') or ((bootRom = 'S') and (model = 'macxl')) then
    M.Bus.IO.UseMacXLScreen;   { the replacement's Mac XL build }
  if useWindow then
  begin
    { The window opens before the ROM is loaded, so that errors can be shown
      in it. }
    win := TLisaWindow.Create;
    win.Cfg := Cfg;
    win.SettingsPath := settingsFile;
    win.RomDir := romDir;
    win.Machine := M;
    win.StartupErrors := startupErrors;
    win.Volume := StrToInt(Cfg['volume']);
    win.KeepOpenWhenOff := (inputFile = '') and not stepsGiven and (installLines = nil);
    if model = 'lisa1' then win.ModelName := 'Lisa 1'
    else if model = 'macxl' then win.ModelName := 'Macintosh XL'
    else if model <> '' then win.ModelName := 'Lisa ' + model;
    win.AppMode := appMode;
    win.RomSet := romSet;
    if appMode and (appMachine <> win.ModelName) then
      win.ModelName := appMachine + ' (' + win.ModelName + ')';
    with M.Bus.IO do win.SetScreen(ScreenW, ScreenH, SquarePixels);
    if bigScale > 0 then win.Scale := bigScale else win.Scale := scale;
    win.Sound := not noAudio;
    win.RomMouse := (bootRom = '') or (bootRom = 'H') or (bootRom = '3A') or (bootRom = 'A3') or
      (bootRom = 'S') or (bootRom = 'SXL');
    if not win.Open(winErr) then
    begin
      if appMode then AppFatal(winErr);
      WriteLn(StdErr, 'lisarun: --window: ', winErr);
      Halt(1);
    end;
  end;

  { Which boot ROM, and how it is told what to start up from. }
  if bootRom = '' then bootRom := 'H';
  { ROM S takes its start-up device from lisarun through its own part of
    parameter memory (below), not through hooks. }
  synthForce := forcing and ((bootRom = 'S') or (bootRom = 'SXL'));
  if synthForce then forcing := False;
  { the boot forcing hooks are at ROM H's addresses }
  if forcing and (bootRom <> 'H') then
  begin
    WriteLn(StdErr, 'boot ROM ', bootRom, ': no boot forcing (its hooks are for ROM H)');
    forcing := False;
  end;
  { The two halves of the boot ROM. }
  romLo := BootRomFile(romDir, bootRom, model, False);
  romHi := BootRomFile(romDir, bootRom, model, True);
  try
    M.LoadRomPair(romLo, romHi);
  except
    on E: Exception do
    begin
      WriteLn(StdErr, 'lisarun: boot ROM ', bootRom, ': ', E.Message);
      { the app: Apple's ROM for this model is missing; say so and start
        again on the built-in ROM S }
      if appMode and (romSet <> 'synthetic') and (FindSynthDir <> '') then
      begin
        if not ShowMessageBox('Lisa', 'Apple''s boot ROM ' + bootRom + ' for this Lisa is not in ' +
          ExcludeTrailingPathDelimiter(romDir) + ' (' + E.Message + '). It starts on the built-in ROM S instead.', False) then;
        SetAppRomSet('synthetic');
        if win <> nil then win.Free;
        StartWith(['--app']);
      end;
      if appMode then AppFatal('boot ROM ' + bootRom + ': ' + E.Message);
      Halt(2);
    end;
  end;
  { The ROM's own checksum (ROMTST): a bad dump stops in its self-test
    loop, as the real ROM would, so it is only reported. }
  if not M.RomChecksumOk then
    if (bootRom = 'S') or (bootRom = 'SXL') then
      WriteLn(StdErr, Format('lisarun: boot ROM %s fails its checksum ($%.4x, not 0): roms/synth''s build sets the word at $FE3FFE',
        [bootRom, M.RomChecksum]))
    else
      WriteLn(StdErr, Format('lisarun: boot ROM %s fails its own checksum ($%.4x, not 0): the ROM will stop in its self-test',
        [bootRom, M.RomChecksum]));
  if lisa1 then
  begin
    { the default disk is a Lisa 2 (Sony) disk: a Lisa 1 has none }
    if not diskGiven then disk := '';
    M.Bus.IO.Fdc.Twiggy := True;
    { the disk in drive 1 is started up from, else drive 2 }
    if (disk = '') and (disk2 <> '') then ForcedFloppyId := 1 else ForcedFloppyId := 0;
    ForcedHardDiskId := 2;
  end
  else if disk2 <> '' then
  begin
    WriteLn(StdErr, '--disk2 needs --lisa1 (a Lisa 2 has one floppy drive)');
    Halt(2);
  end;
  if doubleSided then
  begin
    if lisa1 then
    begin
      WriteLn(StdErr, '--double-sided is a Lisa 2 Sony drive; it does not go with --lisa1');
      Halt(2);
    end;
    M.Bus.IO.Fdc.DoubleSided := True;
    M.Bus.IO.Fdc.Reset;
  end;
  { The I/O board's floppy controller ROM for the model: loaded, checked
    and its shared-RAM defaults (the ROM id among them) taken from it;
    without the file the built-in copies of those tables stand in. }
  if lisa1 then
  begin
    ioRomMsg := Cfg['io-rom'];
    if (ioRomMsg = 'model') or (ioRomMsg = '') then ioRomMsg := 'D';
    ioRomFile := 'lisa1_io_rom_twiggy_0138' + ioRomMsg + '.bin';
  end
  else if model = '2/5' then ioRomFile := 'lisa2_5_disk_rom_290B.bin'
  else ioRomFile := 'lisa2_10_disk_rom_281D.bin';
  ioRomFile := IncludeTrailingPathDelimiter(romDir) + ioRomFile;
  { --rom-set synthetic: no I/O ROM file; the built-in tables stand in }
  if (romSet <> 'synthetic') and FileExists(ioRomFile) then
  begin
    if M.Bus.IO.Fdc.LoadIoRom(ReadFileBytes(ioRomFile), ioRomMsg) then M.Bus.IO.Fdc.Reset
    else WriteLn(StdErr, 'lisarun: I/O ROM ', ioRomFile, ': ', ioRomMsg, '; using the built-in tables');
  end;
  M.SaveFloppies := (useWindow or Cfg.Given('save-floppies')) and (Cfg['save-floppies'] = 'on');
  { The built-in default floppy is the Workshop's disk 1 in a bitsavers
    mirror under the home folder; where there is none, the drive is left
    empty (the boot ROM shows its start-up screen). A disk that was asked
    for and is missing is an error, not a crash. }
  if (disk <> '') and not FileExists(disk) then
    if diskGiven then
    begin
      WriteLn(StdErr, 'lisarun: no such floppy image: ', disk);
      Halt(2);
    end
    else disk := '';
  if (disk2 <> '') and not FileExists(disk2) then
  begin
    WriteLn(StdErr, 'lisarun: no such floppy image: ', disk2);
    Halt(2);
  end;
  if (disk <> '') and not M.TryInsertDisk(disk, -1, diskErr) then
  begin
    WriteLn(StdErr, 'lisarun: --disk: ', diskErr);
    Halt(2);
  end;
  if (disk2 <> '') and not M.TryInsertDisk(disk2, 1, diskErr) then
  begin
    WriteLn(StdErr, 'lisarun: --disk2: ', diskErr);
    Halt(2);
  end;
  { The floppy stubs stand in for the controller; with it they are not
    needed. They stay for --no-fdc, which matches the Python reference. }
  if not M.Bus.IO.FdcEnabled then InstallFloppyBootStubs(M)
  { Invalid segments bus-error, as on the hardware: the OS loads absent
    code segments from the disk on that fault. The pass-through stays for
    --no-fdc, which matches the Python reference. }
  else M.Bus.Mmu.Bringup := False;
  { with no floppy in a drive, the forcing starts up from the hard disk }
  if (disk = '') and (disk2 = '') and ((hdFile <> '') or (cardHd <> '')) then BootFromHardDisk := True;
  if forcing then InstallBootForcing(M);
  { The devices that only exist with the I/O board modelled: keyboard, clock,
    printer, serial ports and hard disks. }
  if M.Bus.IO.FdcEnabled then
  begin
    { The COPS model replaces the ready-line stub. }
    M.Bus.IO.Via2.CopsReadyStub := False;
    M.Bus.IO.Cops.PowerOn;
    if clockArg <> '' then
      M.Bus.IO.Cops.SetClockDate(EncodeDate(StrToInt(Copy(clockArg, 1, 4)),
        StrToInt(Copy(clockArg, 6, 2)), StrToInt(Copy(clockArg, 9, 2))) +
        EncodeTime(StrToIntDef(Copy(clockArg, 12, 2), 0), StrToIntDef(Copy(clockArg, 15, 2), 0), 0, 0))
    else if not fixedClock then M.Bus.IO.Cops.SetClockFromHost;
    if printerFile <> '' then
    begin
      { FILE.png or FILE.pdf: the pages are drawn at the end; any other
        name keeps the ImageWriter codes as they came. }
      if PrinterWantsPages(printerFile) then printer := TMemoryStream.Create
      else
        try
          printer := TFileStream.Create(printerFile, fmCreate);
        except
          on E: Exception do
          begin
            WriteLn(StdErr, 'lisarun: --printer: ', E.Message);
            Halt(2);
          end;
        end;
      M.Bus.IO.Scc.Printer := printer;
    end;
    if (printerFile <> '') and (Cfg['port-a'] <> '') then
    begin
      WriteLn(StdErr, 'lisarun: --port-a and --printer both want serial port A');
      Halt(2);
    end;
    { What is plugged into the two serial ports. }
    try
      M.Bus.IO.Scc.Link[0] := OpenSerialLink(Cfg['port-a']);
      M.Bus.IO.Scc.Link[1] := OpenSerialLink(Cfg['port-b']);
      M.Bus.IO.Scc.Turbo := Cfg['serial-speed'] = 'turbo';
      { A pseudo-terminal's name is only known now: say it, so a host
        program can be pointed at it. }
      if (M.Bus.IO.Scc.Link[0] <> nil) and (Copy(Cfg['port-a'], 1, 3) = 'pty') then
        WriteLn(StdErr, 'serial port A: ', M.Bus.IO.Scc.Link[0].Description);
      if (M.Bus.IO.Scc.Link[1] <> nil) and (Copy(Cfg['port-b'], 1, 3) = 'pty') then
        WriteLn(StdErr, 'serial port B: ', M.Bus.IO.Scc.Link[1].Description);
    except
      on E: ESerialLink do
      begin
        WriteLn(StdErr, 'lisarun: serial port: ', E.Message);
        Halt(2);
      end;
    end;
    if hdFile <> '' then
    begin
      try
        M.Bus.IO.AttachHardDisk(hdFile, widget);
      except
        on E: EProFileImage do
        begin
          WriteLn(StdErr, 'lisarun: --hd: ', E.Message);
          Halt(2);
        end;
      end;
      M.Bus.IO.HardDisk.Log := hdLog;
    end;
    { the card ROM goes with the boot ROM: synth_card.bin's layout is
      ROM S's own (roms/synth/card.s), Apple's boot ROMs need Apple's }
    if (bootRom = 'S') or (bootRom = 'SXL') then
      cardRom := IncludeTrailingPathDelimiter(SynthRomDir) + 'synth_card.bin'
    else
      cardRom := IncludeTrailingPathDelimiter(romDir) + 'lisa_parallel_interface_193A.bin';
    if cardHd <> '' then
      with M.Bus.IO.AddParallelCard(cardSlot, cardRom) do
      begin
        { the upper port is connector 2, the card's second VIA [C: the
          Office System names a drive there "slot 1, connector 2"] }
        if cardPort = 'upper' then i := 1 else i := 0;
        Attach(i, cardHd);
        Drive[i].Log := hdLog;
      end;
  end;
  { Parameter memory: from the file, or as a run-down battery leaves it. }
  if M.Bus.IO.FdcEnabled then
  begin
    if pramFile <> '' then
    begin
      if not M.Bus.IO.Fdc.LoadParamMem(pramFile) then M.Bus.IO.Fdc.RunDownParamMem;
    end
    { a Mac XL's parameter memory, with no file, as its ROM 3A finds it:
      run down (and so for the replacement ROM S on the Mac XL) }
    else if (bootRom = '3A') or (bootRom = 'SXL') or ((bootRom = 'S') and (model = 'macxl')) then
      M.Bus.IO.Fdc.RunDownParamMem;
    { The forcing for ROM S: the hard disk when lisarun would start up
      from it (--boot-hd, or no floppy), else the floppy drive it would
      start up from (roms/synth/boot.pas). }
    if synthForce then
    begin
      if BootFromHardDisk then M.Bus.IO.Fdc.SetRomBootChoice(2)
      else if lisa1 and (ForcedFloppyId = 0) then M.Bus.IO.Fdc.SetRomBootChoice(3)
      else M.Bus.IO.Fdc.SetRomBootChoice(1);
    end
    { no forcing: no start-up choice from an earlier run's file either }
    else if (bootRom = 'S') or (bootRom = 'SXL') then
      M.Bus.IO.Fdc.SetRomBootChoice(0);
  end;
  { Reset: the 68000 takes its first PC and SP from the ROM. }
  M.PowerOn;
  if loadStateFile <> '' then
  try
    M.LoadStateFile(loadStateFile);
    WriteLn(StdErr, Format('state loaded from %s: step %d, PC=%.6x', [loadStateFile, M.Cpu.Steps, M.Cpu.PC and $FFFFFF]));
  except
    on E: Exception do
    begin
      WriteLn(StdErr, 'lisarun: --load-state: ', E.Message);
      Halt(2);
    end;
  end;

  { The run itself, in one of four ways: a script, the window, the debugger,
    or straight on. The time is for the speed report. }
  t0 := Now;
  if installLines <> nil then
    WriteLn(StdErr, Format('install: %s onto %s (%s), from %s', [InstallSystemName(installSys), hdFile,
      BoolToStr(installBlank, 'blank: erase and initialize', 'Don''t Erase: keep what is on it'), installDir]));
  if (inputFile <> '') or (installLines <> nil) then
  begin
    script := TInputScript.Create;
    script.Log := True;
    if installLines <> nil then script.LoadFromStrings(installLines)
    else
      try
        script.LoadFromFile(inputFile);
      except
        on E: Exception do
        begin
          WriteLn(StdErr, 'lisarun: --input: ', E.Message);
          Halt(2);
        end;
      end;
    script.Host := win;
    done := script.Run(M, steps);
    script.Free;
  end
  else if win <> nil then done := win.RunSteps(M, steps)
  else if debugMode then
  begin
    DebugSaveScreen := @SaveScreen;
    DebugSaveState := @SaveStateTo;
    DebugLoadState := @LoadStateFrom;
    DebugConsole(M);
    done := 0;
  end
  else done := M.Run(steps);
  { The summary goes to standard error; scripts read some of it. }
  ms := MilliSecondsBetween(Now, t0);
  Flush(Output);
  WriteLn(StdErr, Format('%d steps in %d ms (%.2fM/s); PC=%.6x SR=%.4x setup=%d ctx=%d',
    [done, ms, done / Max(ms, 1) / 1000, M.Cpu.PC and $FFFFFF, M.Cpu.GetSR,
     Ord(M.Bus.Mmu.Setup), M.Bus.Mmu.Context]));
  { A real Lisa runs the same instructions in Cycles / 5.09376 MHz. }
  WriteLn(StdErr, Format('emulated time %.2f s (%d E clocks); %d CPU cycles, %.1fx a real Lisa',
    [M.Bus.IO.Ticks / E_CLOCK_HZ, M.Bus.IO.Ticks, M.Cpu.Cycles,
     M.Cpu.Cycles / (E_CLOCK_HZ * 10.0) * 1000 / Max(ms, 1)]));
  { Take what is needed from the window before it goes. }
  if win <> nil then
  begin
    WriteLn(StdErr, Format('window: %d frames', [win.Frames]));
    restart := win.RestartRequested;
    switchMachine := win.SwitchMachine;
    installReq := win.Menu.InstallRequest;
    installReqDir := win.Menu.InstallDir;
    winQuit := win.Quit;
    win.Free;
  end;
  M.SaveDisks;
  { The outputs below are reported and skipped when they cannot be
    written (a missing folder, a full disk): an exception here would stop
    lisarun before it saves the hard disks further down. }
  if soundFile <> '' then
  try
    M.Bus.IO.Speaker.SaveWav(soundFile);
    WriteLn(StdErr, Format('sound: %.2f s sounding, %d samples, peak %d, saved to %s',
      [M.Bus.IO.Speaker.SoundTicks / E_CLOCK_HZ, M.Bus.IO.Speaker.Samples,
       M.Bus.IO.Speaker.Peak, soundFile]));
  except
    on E: Exception do begin WriteLn(StdErr, 'lisarun: --sound: ', E.Message); ExitCode := 1; end;
  end;
  { Scripts look for this line: without it, a hard disk the OS had in use
    was saved as it stood, and the OS will ask to check it next time. }
  if M.Bus.IO.Cops.PoweredOff then WriteLn(StdErr, 'powered off by the OS')
  else if M.Cpu.Halted then WriteLn(StdErr, 'halted: double bus fault')
  else if M.Cpu.Stopped then WriteLn(StdErr, 'stopped (STOP instruction)');
  with M.Bus.IO.Fdc do
    WriteLn(StdErr, Format('floppy controller: %d commands, %d sectors read, %d written; IST %.2x IMSK %.2x',
      [Commands, DiskReads, DiskWrites, Ram[ST_IST], Ram[ImskAddr]]));
  if M.Bus.IO.Fdc.Timing then
    WriteLn(StdErr, Format('floppy drive time: %d ms', [M.Bus.IO.Fdc.TimedMs]));
  { Finish the printer's file: draw the pages now, or say how long it is. }
  if printer <> nil then
  begin
    if printer is TMemoryStream then
    begin
      printed := nil;
      SetLength(printed, printer.Size);
      if printer.Size > 0 then Move(TMemoryStream(printer).Memory^, printed[0], printer.Size);
      try
        WriteLn(StdErr, SavePrinterOutput(printed, printerFile));
      except
        on E: Exception do begin WriteLn(StdErr, 'lisarun: --printer: ', E.Message); ExitCode := 1; end;
      end;
    end
    else
      WriteLn(StdErr, Format('printer: %d bytes saved to %s', [printer.Size, printerFile]));
    M.Bus.IO.Scc.Printer := nil;
    printer.Free;
  end;
  if pramFile <> '' then
  try
    M.Bus.IO.Fdc.SaveParamMem(pramFile);
  except
    on E: Exception do begin WriteLn(StdErr, 'lisarun: --pram: ', E.Message); ExitCode := 1; end;
  end;
  if screenFile <> '' then
  try
    SaveScreen(M, screenFile);
  except
    on E: Exception do begin WriteLn(StdErr, 'lisarun: --screen: ', E.Message); ExitCode := 1; end;
  end;
  if saveStateFile <> '' then
  try
    M.SaveStateFile(saveStateFile);
    WriteLn(StdErr, Format('state saved to %s at step %d', [saveStateFile, M.Cpu.Steps]));
  except
    on E: Exception do begin WriteLn(StdErr, 'lisarun: --save-state: ', E.Message); ExitCode := 1; end;
  end;
  { The reports asked for with options. }
  if M.Profile then DumpProfile;
  for i := 0 to High(dumps) do DumpMemory(dumps[i]);
  if showMmu then DumpMmu;
  if M.Bus.RelocCheck then
  begin
    WriteLn(StdErr, Format('relocation check: %d segments mapped to a new place (%d KB), %d of them not byte for byte the old place (new processes, or bytes the OS changed while unmapped); %d remaps to a place already used',
      [M.Bus.Relocations, M.Bus.RelocBytes div 1024, M.Bus.RelocMismatches, M.Bus.RelocSwaps]));
    WriteLn(StdErr, Format('map check: %d process maps checked as the OS left setup mode; %d segments past the end of RAM, %d pairs of overlapping writable segments, %d writes to empty RAM sockets',
      [M.Bus.RelocMapChecks, M.Bus.RelocBeyond, M.Bus.RelocOverlaps, M.Bus.RelocEmpty]));
    for i := 0 to High(M.Bus.RelocLog) do WriteLn(StdErr, '  ', M.Bus.RelocLog[i]);
  end;
  { The hard disks last, and each on its own, so that one that cannot be saved
    does not stop the others. }
  Flush(Output);
  if M.Bus.IO.HardDisk <> nil then
  begin
    WriteLn(StdErr, Format('profile: %d blocks read, %d written', [M.Bus.IO.HardDisk.Reads, M.Bus.IO.HardDisk.Writes]));
    try
      M.Bus.IO.HardDisk.Save;
    except
      on E: Exception do begin WriteLn(StdErr, 'lisarun: could not save the hard disk: ', E.Message); ExitCode := 1; end;
    end;
  end;
  for i := 0 to 2 do
    if M.Bus.IO.Cards[i] <> nil then
      with M.Bus.IO.Cards[i] do
        for k := 0 to 1 do
          if Drive[k] <> nil then
          begin
            WriteLn(StdErr, Format('slot %d port %d profile: %d blocks read, %d written',
              [i + 1, k, Drive[k].Reads, Drive[k].Writes]));
            try
              Drive[k].Save;
            except
              on E: Exception do begin WriteLn(StdErr, 'lisarun: could not save a card hard disk: ', E.Message); ExitCode := 1; end;
            end;
          end;
  { An installer that finished has turned the Lisa off. }
  if installLines <> nil then
  begin
    installLines.Free;
    if not M.Bus.IO.Cops.PoweredOff then
    begin
      WriteLn(StdErr, 'install: ', InstallSystemName(installSys),
        ' did not finish (the installer did not turn the Lisa off); ', hdFile, ' may be incomplete');
      M.Free;
      Halt(1);
    end;
    WriteLn(StdErr, 'install: ', InstallSystemName(installSys), ' installed onto ', hdFile);
    if winQuit then
      { the window was closed: stop here }
    else if installRest <> '' then
    begin
      M.Free;
      InstallNext(installRest);
    end
    else if useWindow then
    begin
      { start up from the new hard disk, with the settings as they were }
      Cfg.Put('disk', '');
      restart := True;
    end;
  end;
  { Start again: the window's Start up again, a new model or machine, or after
    an install. }
  if restart then
  begin
    { Start up again: the settings as they now stand, with the disks that
      are in the drives, in a new lisarun. }
    if lisa1 then
    begin
      if M.Bus.IO.Fdc.Drives[0] <> nil then Cfg.Put('disk', M.Bus.IO.Fdc.Drives[0].Path) else Cfg.Put('disk', '');
      if M.Bus.IO.Fdc.Drives[1] <> nil then Cfg.Put('disk2', M.Bus.IO.Fdc.Drives[1].Path) else Cfg.Put('disk2', '');
    end
    else if M.Bus.IO.Fdc.Disk <> nil then Cfg.Put('disk', M.Bus.IO.Fdc.Disk.Path)
    else Cfg.Put('disk', '');
    M.Free;
    Cfg.SaveToFile(settingsFile);
    if switchMachine <> '' then
    begin
      { File, New or Open Machine: the app starts again with that one }
      SetCurrentMachine(switchMachine);
      WriteLn(StdErr, 'opening the machine ', switchMachine);
      StartWith(['--app']);
    end;
    WriteLn(StdErr, 'starting up again with ', settingsFile);
    if installReq <> '' then StartAgain(settingsFile, romDir, installReq, installReqDir)
    else StartAgain(settingsFile, romDir);
  end;
  M.Free;
end.
