{ inputscript.pas - scripted keyboard and mouse input for lisarun, and
  screen captures.

  A script has one event per line; blank lines and lines starting with #
  are ignored. Each line starts with the step at which the event happens:

    <step> key <hex keycode> down|up   a key moves (keycode as in the
                                        hardware manual, without the d bit)
    <step> move <dx> <dy>              mouse motion, in mouse units
    <step> mouseto <x> <y>             move until the OS's mouse location
                                        is x,y (screen pixels, 0-719 and
                                        0-363); see below
    <step> button down|up              mouse button
    <step> click                       button down, and up 100,000 steps
                                        later
    <step> power                       press the soft power button (the
                                        run ends when the OS turns the
                                        power off)
    <step> screen <file.pbm>           save the screen
    <step> wait                        nothing: a step to time the next
                                        +N event from
    <step> end                         end the run here (without it the
                                        run goes on to --steps)
    <step> insert <disk image>         put a floppy in the drive, once the
                                        OS has ejected the last one and
                                        INSERT_SETTLE more steps have run
    <step> insert-upper <disk image>   the same for a Lisa 1's upper or
    <step> insert-lower <disk image>   lower Twiggy drive (insert is the
                                        upper drive on a Lisa 1)
    <step> eject [upper|lower]          press a Lisa 1 Twiggy drive's eject
                                        button (the OS ejects the disk)
    <step> pull [upper|lower]           take the disk out without the
                                        Lisa asking, as the window's F9
                                        does on a Sony drive

  A step written +N counts from the previous event (from when it finished,
  for mouseto and insert, which wait).
  mouseto reads the OS's own mouse location (LibHW MousX/MousY, see
  osmouse.pas) and sends small moves every
  MOVE_INTERVAL steps until it gets there, since the OS may scale mouse
  motion. Events at the same step run in file order; a later event waits
  until a mouseto in progress has finished. Steps are counted as lisarun
  counts them (a step spent stopped after STOP counts too).

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit inputscript;

{$mode objfpc}{$H+}

interface

uses SysUtils, Classes, Math, machine, osmouse, videoframe;

type
  { Something that runs the machine for the script: by default M.Run; the
    live window (display.pas) runs in short slices and draws the screen
    between them. Quit ends the run early (the window was closed);
    ScriptActive is True while the script still has events to fire, when
    the window leaves the keyboard and mouse to the script. }
  TRunHost = class
  public
    ScriptActive: Boolean;
    function RunSteps(M: TLisaMachine; N: QWord): QWord; virtual;
    function Quit: Boolean; virtual;
  end;

  TInputEvent = record
    Step: QWord;
    Rel: Boolean;     { Step counts from the previous event }
    Kind: string;
    A, B: Integer;
    Arg: string;
  end;

  TInputScript = class
  public
    Events: array of TInputEvent;
    Log: Boolean;
    procedure LoadFromFile(const Path: string);
    { The same from lines in memory (lisarun --install makes its own). }
    procedure LoadFromStrings(Lines: TStrings);
    { Runs the machine for N steps, firing the events on the way. }
    function Run(M: TLisaMachine; N: QWord): QWord;
  public
    { Runs the steps instead of M.Run when set: the live window, which
      shows the screen while the script plays. }
    Host: TRunHost;
    destructor Destroy; override;
  private
    Mouse: TOsMouse;
    procedure Fire(M: TLisaMachine; const E: TInputEvent);
    function MouseXY(M: TLisaMachine; out X, Y: Integer): Boolean;
    function RunSteps(M: TLisaMachine; N: QWord): QWord;
    function Stopped(M: TLisaMachine): Boolean;
  end;

{ The frame buffer, read from physical memory at the video latch's page, as
  a binary PBM (1 = black). }
procedure SaveScreen(M: TLisaMachine; const Path: string);

implementation

{ Without a window the steps just run. }
function TRunHost.RunSteps(M: TLisaMachine; N: QWord): QWord;
begin
  Result := M.Run(N);
end;

function TRunHost.Quit: Boolean;
begin
  Result := False;
end;

const
  MOVE_INTERVAL = 8000;   { steps between mouseto moves (about 16 ms) }
  MOVE_STEP = 16;         { largest mouseto move, in mouse units }
  MOUSETO_LIMIT = 400;
  MAP_OFF_WAIT = 100;     { steps to wait while the location can't be read }
  INSERT_POLL = 100000;   { steps between checks for an empty drive }
  INSERT_SETTLE = 5000000; { steps after the eject before the insert, so the
                             OS has put up its prompt first }    { moves before mouseto gives up }

{ P4 is the binary PBM format; the Lisa's frame buffer already has its bit
  order, so it is written as it is. }
procedure SaveScreen(M: TLisaMachine; const Path: string);
var f: File; hdr: string; base: LongWord;
begin
  base := FrameBase(M.Bus.IO);
  with M.Bus.IO do
  begin
    hdr := Format('P4'#10'%d %d'#10, [ScreenW, ScreenH]);
    AssignFile(f, Path);
    Rewrite(f, 1);
    BlockWrite(f, hdr[1], Length(hdr));
    BlockWrite(f, M.Bus.Mem[base], FrameBytes(M.Bus.IO));
  end;
  CloseFile(f);
  WriteLn(StdErr, Format('screen: latch %.2x, frame buffer at %.6x, saved to %s',
    [M.Bus.IO.VideoLatch, base, Path]));
end;

{ The line after its first two words (the step and the event): a file
  name, which may have spaces in it. }
function AfterTwoWords(const S: string): string;
var i, w: Integer;
begin
  i := 1;
  for w := 1 to 2 do
  begin
    while (i <= Length(S)) and (S[i] in [' ', #9]) do Inc(i);
    while (i <= Length(S)) and not (S[i] in [' ', #9]) do Inc(i);
  end;
  Result := Trim(Copy(S, i, Length(S)));
end;

procedure TInputScript.LoadFromFile(const Path: string);
var lines: TStringList;
{ Read the whole file, then parse it as lines. }
begin
  lines := TStringList.Create;
  try
    lines.LoadFromFile(Path);
    LoadFromStrings(lines);
  finally
    lines.Free;
  end;
end;

procedure TInputScript.LoadFromStrings(Lines: TStrings);
var parts: TStringList; i: Integer; e: TInputEvent; s, k: string;
begin
  parts := TStringList.Create;
  try
    parts.Delimiter := ' ';
    parts.StrictDelimiter := False;
    { One event a line: check the words, then fill in e. }
    for i := 0 to lines.Count - 1 do
    begin
      s := Trim(lines[i]);
      if (s = '') or (s[1] = '#') then Continue;
      parts.DelimitedText := s;
      if parts.Count < 2 then raise Exception.CreateFmt('input line %d: %s', [i + 1, s]);
      { key, move and mouseto need two more words, button one }
      k := LowerCase(parts[1]);
      if (((k = 'key') or (k = 'move') or (k = 'mouseto')) and (parts.Count < 4)) or
         ((k = 'button') and (parts.Count < 3)) then
        raise Exception.CreateFmt('input line %d: %s needs more words: %s', [i + 1, k, s]);
      e := Default(TInputEvent);
      try
      { +N is relative to the event before. }
      e.Rel := parts[0][1] = '+';
      if e.Rel then e.Step := StrToQWord(Copy(parts[0], 2, 255))
      else e.Step := StrToQWord(parts[0]);
      e.Kind := LowerCase(parts[1]);
      if e.Kind = 'key' then
      begin
        e.A := StrToInt('$' + parts[2]);
        e.B := Ord(LowerCase(parts[3]) = 'down');
      end
      else if (e.Kind = 'move') or (e.Kind = 'mouseto') then
      begin
        e.A := StrToInt(parts[2]);
        e.B := StrToInt(parts[3]);
      end
      else if e.Kind = 'button' then e.B := Ord(LowerCase(parts[2]) = 'down')
      { A is the drive: -1 the default one, 0 the upper, 1 the lower. }
      else if (e.Kind = 'screen') or (e.Kind = 'insert') then begin e.Arg := AfterTwoWords(s); e.A := -1; end
      else if (e.Kind = 'insert-upper') or (e.Kind = 'insert-lower') then
      begin
        e.Arg := AfterTwoWords(s);
        e.A := Ord(e.Kind = 'insert-lower');
        e.Kind := 'insert';
      end
      else if (e.Kind = 'eject') or (e.Kind = 'pull') then
      begin
        e.A := -1;
        if (parts.Count > 2) and (LowerCase(parts[2]) = 'upper') then e.A := 0
        else if (parts.Count > 2) and (LowerCase(parts[2]) = 'lower') then e.A := 1;
      end
      else if (e.Kind <> 'click') and (e.Kind <> 'power') and (e.Kind <> 'end') and (e.Kind <> 'wait') then
        raise Exception.CreateFmt('input line %d: unknown event %s', [i + 1, parts[1]]);
      except
        on X: EConvertError do
          raise Exception.CreateFmt('input line %d: %s (%s)', [i + 1, X.Message, s]);
      end;
      SetLength(Events, Length(Events) + 1);
      Events[High(Events)] := e;
      { A click becomes two events: button down, and up 100,000 steps on. }
      if e.Kind = 'click' then
      begin
        e.Kind := 'button'; e.B := 0; e.Step := e.Step + 100000;
        SetLength(Events, Length(Events) + 1);
        Events[High(Events)] := e;
        Events[High(Events) - 1].Kind := 'button';
        Events[High(Events) - 1].B := 1;
      end;
    end;
  finally
    parts.Free;
  end;
end;

{ The finder is made at first use, since most scripts have no mouseto. }
function TInputScript.MouseXY(M: TLisaMachine; out X, Y: Integer): Boolean;
begin
  if Mouse = nil then
  begin
    Mouse := TOsMouse.Create;
    Mouse.Log := Log;
  end;
  Result := Mouse.XY(M, X, Y);
end;

function TInputScript.RunSteps(M: TLisaMachine; N: QWord): QWord;
begin
  { The live window, if there is one, does the running. }
  if Host <> nil then Result := Host.RunSteps(M, N) else Result := M.Run(N);
end;

function TInputScript.Stopped(M: TLisaMachine): Boolean;
begin
  Result := M.Cpu.Halted or M.Bus.IO.Cops.PoweredOff or ((Host <> nil) and Host.Quit);
end;

destructor TInputScript.Destroy;
begin
  Mouse.Free;
  inherited Destroy;
end;

{ Makes one event happen now. }
procedure TInputScript.Fire(M: TLisaMachine; const E: TInputEvent);
var err: string;
begin
  if Log then
    WriteLn(StdErr, Format('input: step %d %s %d %d %s', [E.Step, E.Kind, E.A, E.B, E.Arg]));
  with M.Bus.IO.Cops do
    if E.Kind = 'key' then Key(E.A, E.B <> 0)
    else if E.Kind = 'move' then MouseMove(E.A, E.B)
    else if E.Kind = 'button' then MouseButton(E.B <> 0)
    else if E.Kind = 'power' then SoftPower;
  if E.Kind = 'screen' then
  begin
    { a screen that cannot be saved is reported: stopping here would lose
      the hard disk's writes }
    try
      SaveScreen(M, E.Arg);
    except
      on X: Exception do WriteLn(StdErr, 'input: screen: ', E.Arg, ': ', X.Message);
    end;
  end
  else if E.Kind = 'insert' then
  begin
    { a bad image is reported and the run goes on, as the window's menu does }
    if not M.TryInsertDisk(E.Arg, E.A, err) then WriteLn(StdErr, 'input: insert: ', err);
  end
  else if E.Kind = 'eject' then M.Bus.IO.Fdc.PressButton(E.A)
  else if E.Kind = 'pull' then M.Bus.IO.Fdc.ForceEject(E.A);
end;

{ Limits V to -Lim..Lim. }
function Clamp(V, Lim: Integer): Integer;
begin
  if V > Lim then Result := Lim
  else if V < -Lim then Result := -Lim
  else Result := V;
end;

{ The disk in a drive: -1 the default drive, 0 the upper, 1 the lower. }
function DriveDisk(M: TLisaMachine; Drive: Integer): TObject;
begin
  if Drive < 0 then Result := M.Bus.IO.Fdc.Disk
  else Result := M.Bus.IO.Fdc.Drives[Drive];
end;

{ k is the next event, last the step at which the one before finished, Result
  the steps run so far. }
function TInputScript.Run(M: TLisaMachine; N: QWord): QWord;
var next, target, chunk, last: QWord; k, x, y, tries: Integer; e: TInputEvent;
begin
  Result := 0;
  last := 0;
  k := 0;
  while not Stopped(M) do
  begin
    if Host <> nil then Host.ScriptActive := k <= High(Events);
    { When the next event is due; never, if there are none left. }
    if k > High(Events) then next := High(QWord)
    else if Events[k].Rel then next := last + Events[k].Step
    else next := Events[k].Step;
    if (next > Result) and (Result >= N) then Break;
    { An event is due. }
    if next <= Result then
    begin
      e := Events[k];
      Inc(k);
      if e.Kind = 'end' then Break;
      if e.Kind = 'mouseto' then
      begin
        { Move in small steps and look where the pointer is after each. }
        tries := 0;
        while (Result < N) and (tries < MOUSETO_LIMIT) do
        begin
          if not MouseXY(M, x, y) then
          begin
            { the OS is changing the memory map: a moment later it is back }
            if Mouse.MapOff(M) then
            begin
              Inc(Result, RunSteps(M, Min(QWord(MAP_OFF_WAIT), N - Result)));
              Inc(tries);
              if Stopped(M) then Break;
              Continue;
            end;
            WriteLn(StdErr, 'input: mouseto: mouse location not found');
            Break;
          end;
          if (x = e.A) and (y = e.B) then Break;
          M.Bus.IO.Cops.MouseMove(Clamp(e.A - x, MOVE_STEP), Clamp(e.B - y, MOVE_STEP));
          Inc(Result, RunSteps(M, Min(QWord(MOVE_INTERVAL), N - Result)));
          Inc(tries);
          if Stopped(M) then Break;
        end;
        if Log then
        begin
          MouseXY(M, x, y);
          WriteLn(StdErr, Format('input: step %d mouse at %d,%d', [Result, x, y]));
        end;
      end
      else if e.Kind = 'insert' then
      begin
        { Wait for the drive to be empty, then for the OS to settle. }
        while (Result < N) and (DriveDisk(M, e.A) <> nil) and not Stopped(M) do
          Inc(Result, RunSteps(M, Min(QWord(INSERT_POLL), N - Result)));
        if DriveDisk(M, e.A) = nil then
        begin
          Inc(Result, RunSteps(M, Min(QWord(INSERT_SETTLE), N - Result)));
          Fire(M, e);
        end;
      end
      else Fire(M, e);
      last := Result;
      Continue;
    end;
    { Nothing is due: run up to the next event or the end. }
    target := next - Result;
    chunk := Min(target, N - Result);
    Inc(Result, RunSteps(M, chunk));
  end;
  if Host <> nil then Host.ScriptActive := False;
end;

end.
