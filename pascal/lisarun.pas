{ lisarun - boot a Lisa 2 from ROM H and a floppy image, or a Lisa 1 with
  its two Twiggy drives.

    lisarun [--lisa1] [--macxl] [--pram FILE] [--boot-rom REV] [--io-rom REV] [--disk PATH]
            [--disk2 PATH] [--steps N] [--trace] [--trace-from N] [--profile]
            [--dump ADDR:LEN] [--watch ADDR:LEN] [--mmu] [--rom-dir DIR]
            [--no-forcing] [--no-fdc] [--fdc-log] [--cops-log] [--exceptions]
            [--screen FILE.pbm] [--input FILE] [--hd FILE] [--hd-log]
            [--boot-hd] [--fixed-clock] [--clock YYYY-MM-DD[THH:MM]]
            [--speed turbo|lisa|cycles] [--sound FILE.wav]
            [--window] [--scale N] [--no-audio] [--printer FILE]

  --profile prints the 40 busiest PCs and the exceptions taken; --dump prints
  logical memory (hex ADDR:LEN, supervisor view) after the run; --mmu prints
  every segment that is not invalid; --watch reports each write to a logical
  range (hex ADDR:LEN) with the step and PC; --fdc-log prints each floppy
  controller command; --cops-log each COPS command; --input runs a script
  of keyboard and mouse events and screen captures (see inputscript.pas);
  --hd attaches a 5 MB ProFile on the parallel port, its image in FILE
  (532-byte blocks; created blank if missing, saved after the run when
  written); --hd-log prints each ProFile handshake and block; --boot-hd
  makes the boot forcing start up from the hard disk, not the floppy.
  The clock starts at the host's local time (1980-1995 only: a later year
  shows as the one with the same calendar); --fixed-clock starts it at
  1984 day 1 00:00 for repeatable runs; --clock sets a date (1980-1995)
  and time.
  --exceptions prints each bus error and each exception
  other than interrupts and TRAPs; --screen saves the frame buffer the
  video latch points at as a 720x364 PBM image. --no-fdc leaves the floppy
  controller out and lets invalid MMU segments pass through, as the Python
  reference does (lockstep uses it).

  --speed sets the timing. turbo (the default) gives the devices one E
  clock per instruction and runs as fast as the host can, many times a
  real Lisa. lisa counts the 68000's clock cycles (5.09376 MHz) and gives
  the devices one E clock per 10 of them, and holds the run to the wall
  clock: the speed of a real Lisa. cycles counts cycles the same way but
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
  scripts/imagewriter-to-png.py). Without it nothing is on the port, and
  a print job waits in the queue as it would on a Lisa with no printer.

  --trace writes one line per step to standard output (the lockstep format,
  see machine.pas); the summary goes to standard error.

  --lisa1 makes the machine a Lisa 1: the I/O board's floppy controller is
  the Twiggy one (I/O ROM 40, two drives; see floppyctl.pas), --disk goes
  in the upper drive (drive 1) and --disk2 in the lower (drive 2), and the
  boot forcing starts up from drive 1 if it has a disk, else drive 2. The
  boot ROM stays H unless --boot-rom names another revision (B, C, D, F,
  H: the lisa1_boot_* or lisa2_boot_* pair in the ROM directory).
  --io-rom F gives the Lisa 1 controller 341-0138-F's id ($52) rather than
  D/E's ($40).

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program lisarun;

{$mode objfpc}{$H+}{$R-}{$Q-}

uses SysUtils, Classes, DateUtils, Math, m68k, lisammu, machine, bringup, floppyctl, inputscript, speaker,
  display;

var
  M: TLisaMachine;
  steps, done: QWord;
  disk, disk2, romDir, screenFile, inputFile, hdFile, clockArg, bootRom, romLo, romHi, soundFile, speed: string;
  lisa1, diskGiven: Boolean;
  hdLog, fixedClock: Boolean;
  useWindow, noAudio, stepsGiven: Boolean;
  scale: Integer;
  win: TLisaWindow;
  winErr: string;
  script: TInputScript;
  forcing: Boolean;
  i: Integer;
  t0: TDateTime;
  ms: Int64;
  outBuf: array[0..1 shl 20 - 1] of Char;
  dumps: array of string;
  printerFile, pramFile: string;
  printer: TFileStream;
  showMmu: Boolean;

procedure DumpMemory(const Spec: string);
{ ADDR:LEN in hex, logical (supervisor, current MMU state); 16 bytes a line }
var p: Integer; addr, len, a: LongWord; line: string;
begin
  p := Pos(':', Spec);
  addr := StrToInt('$' + Copy(Spec, 1, p - 1));
  len := StrToInt('$' + Copy(Spec, p + 1, 255));
  a := addr;
  while a < addr + len do
  begin
    if (a - addr) mod 16 = 0 then line := Format('%.6x:', [a]);
    try
      line := line + ' ' + IntToHex(M.Bus.Read8(a, True), 2);
    except
      on EM68kBusError do line := line + ' ..';
    end;
    Inc(a);
    if ((a - addr) mod 16 = 0) or (a = addr + len) then WriteLn(line);
  end;
end;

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

begin
  steps := 8000000;
  disk := GetUserDir + 'mirrors/bitsavers-lisa/bits/workshop_3.0/688-0036_Pascal_Workshop_3.0_1.dc42';
  romDir := 'images/roms/lisa';
  forcing := True;
  M := TLisaMachine.Create;
  i := 1;
  while i <= ParamCount do
  begin
    if ParamStr(i) = '--trace' then M.Trace := True
    else if ParamStr(i) = '--lisa1' then lisa1 := True
    else if ParamStr(i) = '--macxl' then bootRom := '3A'
    else if (ParamStr(i) = '--pram') and (i < ParamCount) then begin Inc(i); pramFile := ParamStr(i); end
    else if (ParamStr(i) = '--disk2') and (i < ParamCount) then begin Inc(i); disk2 := ParamStr(i); end
    else if (ParamStr(i) = '--boot-rom') and (i < ParamCount) then begin Inc(i); bootRom := UpperCase(ParamStr(i)); end
    else if (ParamStr(i) = '--io-rom') and (i < ParamCount) then
    begin
      Inc(i);
      if UpperCase(ParamStr(i)) = 'F' then M.Bus.IO.Fdc.TwiggyRomId := $52
      else M.Bus.IO.Fdc.TwiggyRomId := TW_ROM_ID;
    end
    else if (ParamStr(i) = '--trace-from') and (i < ParamCount) then begin Inc(i); M.Trace := True; M.TraceFrom := StrToQWord(ParamStr(i)); end
    else if ParamStr(i) = '--profile' then begin M.Profile := True; SetLength(M.PCCount, $1000000); end
    else if (ParamStr(i) = '--dump') and (i < ParamCount) then begin Inc(i); SetLength(dumps, Length(dumps) + 1); dumps[High(dumps)] := ParamStr(i); end
    else if ParamStr(i) = '--mmu' then showMmu := True
    else if (ParamStr(i) = '--screen') and (i < ParamCount) then begin Inc(i); screenFile := ParamStr(i); end
    else if ParamStr(i) = '--no-fdc' then M.Bus.IO.FdcEnabled := False
    else if ParamStr(i) = '--exceptions' then M.Cpu.ExcLog := True
    else if (ParamStr(i) = '--input') and (i < ParamCount) then begin Inc(i); inputFile := ParamStr(i); end
    else if (ParamStr(i) = '--hd') and (i < ParamCount) then begin Inc(i); hdFile := ParamStr(i); end
    else if ParamStr(i) = '--hd-log' then hdLog := True
    else if ParamStr(i) = '--fixed-clock' then fixedClock := True
    else if (ParamStr(i) = '--clock') and (i < ParamCount) then begin Inc(i); clockArg := ParamStr(i); end
    else if ParamStr(i) = '--boot-hd' then BootFromHardDisk := True
    else if (ParamStr(i) = '--speed') and (i < ParamCount) then begin Inc(i); speed := ParamStr(i); end
    else if (ParamStr(i) = '--sound') and (i < ParamCount) then begin Inc(i); soundFile := ParamStr(i); end
    else if ParamStr(i) = '--window' then useWindow := True
    else if (ParamStr(i) = '--scale') and (i < ParamCount) then begin Inc(i); scale := StrToInt(ParamStr(i)); end
    else if ParamStr(i) = '--no-audio' then noAudio := True
    else if (ParamStr(i) = '--printer') and (i < ParamCount) then begin Inc(i); printerFile := ParamStr(i); end
    else if ParamStr(i) = '--cops-log' then M.Bus.IO.Cops.Log := True
    else if ParamStr(i) = '--fdc-log' then M.Bus.IO.Fdc.Log := True
    else if (ParamStr(i) = '--watch') and (i < ParamCount) then
    begin
      Inc(i);
      M.Bus.WatchLo := StrToInt('$' + Copy(ParamStr(i), 1, Pos(':', ParamStr(i)) - 1));
      M.Bus.WatchHi := M.Bus.WatchLo + LongWord(StrToInt('$' + Copy(ParamStr(i), Pos(':', ParamStr(i)) + 1, 255))) - 1;
      M.Bus.WatchCpu := M.Cpu;
    end
    else if ParamStr(i) = '--no-forcing' then forcing := False
    else if (ParamStr(i) = '--steps') and (i < ParamCount) then begin Inc(i); steps := StrToQWord(ParamStr(i)); stepsGiven := True; end
    else if (ParamStr(i) = '--disk') and (i < ParamCount) then begin Inc(i); disk := ParamStr(i); diskGiven := True; end
    else if (ParamStr(i) = '--rom-dir') and (i < ParamCount) then begin Inc(i); romDir := ParamStr(i); end
    else
    begin
      WriteLn(StdErr, 'usage: lisarun [--lisa1] [--macxl] [--pram FILE] [--boot-rom REV] [--io-rom REV] [--disk PATH] [--disk2 PATH] [--steps N] [--trace] [--trace-from N] [--profile] [--dump ADDR:LEN] [--watch ADDR:LEN] [--mmu] [--rom-dir DIR] [--no-forcing] [--no-fdc] [--fdc-log] [--cops-log] [--exceptions] [--screen FILE.pbm] [--input FILE] [--hd FILE] [--hd-log] [--boot-hd] [--fixed-clock] [--clock YYYY-MM-DD[THH:MM]] [--speed turbo|lisa|cycles] [--sound FILE.wav] [--window] [--scale N] [--no-audio]');
      Halt(2);
    end;
    Inc(i);
  end;
  SetTextBuf(Output, outBuf, SizeOf(outBuf));
  if useWindow then
  begin
    if speed = '' then speed := 'lisa';
    if not stepsGiven then steps := High(QWord);
  end;
  if speed = 'lisa' then begin M.CycleTiming := True; M.RealTime := True; end
  else if speed = 'cycles' then M.CycleTiming := True
  else if (speed <> '') and (speed <> 'turbo') then
  begin
    WriteLn(StdErr, 'lisarun: --speed is turbo, lisa or cycles');
    Halt(2);
  end;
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
  end;
  if useWindow then
  begin
    win := TLisaWindow.Create;
    with M.Bus.IO do win.SetScreen(ScreenW, ScreenH, SquarePixels);
    if scale > 0 then win.Scale := scale;
    win.Sound := not noAudio;
    win.RomMouse := (bootRom = '') or (bootRom = 'H') or (bootRom = '3A') or (bootRom = 'A3');
    if not win.Open(winErr) then
    begin
      WriteLn(StdErr, 'lisarun: --window: ', winErr);
      Halt(1);
    end;
  end;

  if bootRom = '' then bootRom := 'H';
  { the boot forcing hooks are at ROM H's addresses }
  if forcing and (bootRom <> 'H') then
  begin
    WriteLn(StdErr, 'boot ROM ', bootRom, ': no boot forcing (its hooks are for ROM H)');
    forcing := False;
  end;
  if bootRom = '3A' then
  begin
    romLo := 'macxl_boot_lo_A.bin'; romHi := 'macxl_boot_hi_A.bin';
  end
  else if bootRom[1] in ['B', 'C'] then
  begin
    romLo := 'lisa1_boot_lo_' + bootRom + '.bin'; romHi := 'lisa1_boot_hi_' + bootRom + '.bin';
  end
  else
  begin
    romLo := 'lisa2_boot_lo_' + bootRom + '.bin'; romHi := 'lisa2_boot_hi_' + bootRom + '.bin';
  end;
  M.LoadRomPair(IncludeTrailingPathDelimiter(romDir) + romLo,
                IncludeTrailingPathDelimiter(romDir) + romHi);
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
  if disk <> '' then M.InsertDisk(disk);
  if disk2 <> '' then M.InsertDisk(disk2, 1);
  { The floppy stubs stand in for the controller; with it they are not
    needed. They stay for --no-fdc, which matches the Python reference. }
  if not M.Bus.IO.FdcEnabled then InstallFloppyBootStubs(M)
  { Invalid segments bus-error, as on the hardware: the OS loads absent
    code segments from the disk on that fault. The pass-through stays for
    --no-fdc, which matches the Python reference. }
  else M.Bus.Mmu.Bringup := False;
  if forcing then InstallBootForcing(M);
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
      printer := TFileStream.Create(printerFile, fmCreate);
      M.Bus.IO.Scc.Printer := printer;
    end;
    if hdFile <> '' then
    begin
      M.Bus.IO.AttachHardDisk(hdFile);
      M.Bus.IO.HardDisk.Log := hdLog;
    end;
  end;
  if M.Bus.IO.FdcEnabled then
  begin
    if pramFile <> '' then
    begin
      if not M.Bus.IO.Fdc.LoadParamMem(pramFile) then M.Bus.IO.Fdc.RunDownParamMem;
    end
    else if bootRom = '3A' then M.Bus.IO.Fdc.RunDownParamMem;
  end;
  M.PowerOn;

  t0 := Now;
  if inputFile <> '' then
  begin
    script := TInputScript.Create;
    script.Log := True;
    script.LoadFromFile(inputFile);
    script.Host := win;
    done := script.Run(M, steps);
    script.Free;
  end
  else if win <> nil then done := win.RunSteps(M, steps)
  else done := M.Run(steps);
  ms := MilliSecondsBetween(Now, t0);
  Flush(Output);
  WriteLn(StdErr, Format('%d steps in %d ms (%.2fM/s); PC=%.6x SR=%.4x setup=%d ctx=%d',
    [done, ms, done / Max(ms, 1) / 1000, M.Cpu.PC and $FFFFFF, M.Cpu.GetSR,
     Ord(M.Bus.Mmu.Setup), M.Bus.Mmu.Context]));
  { A real Lisa runs the same instructions in Cycles / 5.09376 MHz. }
  WriteLn(StdErr, Format('emulated time %.2f s (%d E clocks); %d CPU cycles, %.1fx a real Lisa',
    [M.Bus.IO.Ticks / E_CLOCK_HZ, M.Bus.IO.Ticks, M.Cpu.Cycles,
     M.Cpu.Cycles / (E_CLOCK_HZ * 10.0) * 1000 / Max(ms, 1)]));
  if win <> nil then
  begin
    WriteLn(StdErr, Format('window: %d frames', [win.Frames]));
    win.Free;
  end;
  if soundFile <> '' then
  begin
    M.Bus.IO.Speaker.SaveWav(soundFile);
    WriteLn(StdErr, Format('sound: %.2f s sounding, %d samples, peak %d, saved to %s',
      [M.Bus.IO.Speaker.SoundTicks / E_CLOCK_HZ, M.Bus.IO.Speaker.Samples,
       M.Bus.IO.Speaker.Peak, soundFile]));
  end;
  { Scripts look for this line: without it, a hard disk the OS had in use
    was saved as it stood, and the OS will ask to check it next time. }
  if M.Bus.IO.Cops.PoweredOff then WriteLn(StdErr, 'powered off by the OS')
  else if M.Cpu.Halted then WriteLn(StdErr, 'halted: double bus fault')
  else if M.Cpu.Stopped then WriteLn(StdErr, 'stopped (STOP instruction)');
  with M.Bus.IO.Fdc do
    WriteLn(StdErr, Format('floppy controller: %d commands, %d sectors read, %d written; IST %.2x IMSK %.2x',
      [Commands, DiskReads, DiskWrites, Ram[ST_IST], Ram[ST_IMSK]]));
  if printer <> nil then
  begin
    WriteLn(StdErr, Format('printer: %d bytes saved to %s', [printer.Size, printerFile]));
    M.Bus.IO.Scc.Printer := nil;
    printer.Free;
  end;
  if pramFile <> '' then M.Bus.IO.Fdc.SaveParamMem(pramFile);
  if screenFile <> '' then SaveScreen(M, screenFile);
  if M.Profile then DumpProfile;
  for i := 0 to High(dumps) do DumpMemory(dumps[i]);
  if showMmu then DumpMmu;
  Flush(Output);
  if M.Bus.IO.HardDisk <> nil then
  begin
    WriteLn(StdErr, Format('profile: %d blocks read, %d written', [M.Bus.IO.HardDisk.Reads, M.Bus.IO.HardDisk.Writes]));
    M.Bus.IO.HardDisk.Save;
  end;
  M.Free;
end.
