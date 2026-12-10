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
    <step> insert <disk image>         put a floppy in the drive, once the
                                        OS has ejected the last one and
                                        INSERT_SETTLE more steps have run
    <step> insert-upper <disk image>   the same for a Lisa 1's upper or
    <step> insert-lower <disk image>   lower Twiggy drive (insert is the
                                        upper drive on a Lisa 1)

  A step written +N counts from the previous event (from when it finished,
  for mouseto and insert, which wait).
  mouseto reads the OS's own mouse location (LibHW MousX/MousY, found by
  looking for the code of LibHW's MouseLocation routine,
  LISA_OS/LIBHW/libhw-MOUSE.TEXT) and sends small moves every
  MOVE_INTERVAL steps until it gets there, since the OS may scale mouse
  motion. Events at the same step run in file order; a later event waits
  until a mouseto in progress has finished. Steps are counted as lisarun
  counts them (a step spent stopped after STOP counts too).

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit inputscript;

{$mode objfpc}{$H+}

interface

uses SysUtils, Classes, Math, machine;

type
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
    { Runs the machine for N steps, firing the events on the way. }
    function Run(M: TLisaMachine; N: QWord): QWord;
  private
    MouseAddr: LongWord;               { logical address of MousX, or 0 }
    procedure Fire(M: TLisaMachine; const E: TInputEvent);
    function FindMouse(M: TLisaMachine): Boolean;
    function MouseXY(M: TLisaMachine; out X, Y: Integer): Boolean;
  end;

{ The frame buffer, read from physical memory at the video latch's page, as
  a binary PBM (1 = black). }
procedure SaveScreen(M: TLisaMachine; const Path: string);

implementation

const
  MOVE_INTERVAL = 8000;   { steps between mouseto moves (about 16 ms) }
  MOVE_STEP = 16;         { largest mouseto move, in mouse units }
  MOUSETO_LIMIT = 400;
  INSERT_POLL = 100000;   { steps between checks for an empty drive }
  INSERT_SETTLE = 5000000; { steps after the eject before the insert, so the
                             OS has put up its prompt first }    { moves before mouseto gives up }

procedure SaveScreen(M: TLisaMachine; const Path: string);
var f: File; hdr: string; base: LongWord;
begin
  base := LongWord(M.Bus.IO.VideoLatch and $3F) shl 15;
  hdr := 'P4' + #10 + '720 364' + #10;
  AssignFile(f, Path);
  Rewrite(f, 1);
  BlockWrite(f, hdr[1], Length(hdr));
  BlockWrite(f, M.Bus.Mem[base], 90 * 364);
  CloseFile(f);
  WriteLn(StdErr, Format('screen: latch %.2x, frame buffer at %.6x, saved to %s',
    [M.Bus.IO.VideoLatch, base, Path]));
end;

procedure TInputScript.LoadFromFile(const Path: string);
var lines, parts: TStringList; i: Integer; e: TInputEvent; s: string;
begin
  lines := TStringList.Create;
  parts := TStringList.Create;
  try
    lines.LoadFromFile(Path);
    parts.Delimiter := ' ';
    parts.StrictDelimiter := False;
    for i := 0 to lines.Count - 1 do
    begin
      s := Trim(lines[i]);
      if (s = '') or (s[1] = '#') then Continue;
      parts.DelimitedText := s;
      if parts.Count < 2 then raise Exception.CreateFmt('input line %d: %s', [i + 1, s]);
      e := Default(TInputEvent);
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
      else if (e.Kind = 'screen') or (e.Kind = 'insert') then begin e.Arg := parts[2]; e.A := -1; end
      else if (e.Kind = 'insert-upper') or (e.Kind = 'insert-lower') then
      begin
        e.Arg := parts[2];
        e.A := Ord(e.Kind = 'insert-lower');
        e.Kind := 'insert';
      end
      else if (e.Kind <> 'click') and (e.Kind <> 'power') then
        raise Exception.CreateFmt('input line %d: unknown event %s', [i + 1, parts[1]]);
      SetLength(Events, Length(Events) + 1);
      Events[High(Events)] := e;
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
    lines.Free;
  end;
end;

{ MouseLocation: MOVE.L MousX,D0 / MOVE.W D0,D1 / SWAP D0 / RTS =
  20 39 aa aa aa aa 32 00 48 40 4E 75, looked for in physical memory. }
function TInputScript.FindMouse(M: TLisaMachine): Boolean;
var p: LongWord; mem: PByte;
begin
  mem := @M.Bus.Mem[0];
  p := 0;
  while p < $200000 - 12 do
  begin
    if (mem[p] = $20) and (mem[p + 1] = $39) and (mem[p + 6] = $32) and
       (mem[p + 7] = $00) and (mem[p + 8] = $48) and (mem[p + 9] = $40) and
       (mem[p + 10] = $4E) and (mem[p + 11] = $75) then
    begin
      MouseAddr := (LongWord(mem[p + 2]) shl 24) or (LongWord(mem[p + 3]) shl 16) or
                   (LongWord(mem[p + 4]) shl 8) or mem[p + 5];
      if Log then WriteLn(StdErr, Format('input: MousX at %.6x', [MouseAddr]));
      Exit(True);
    end;
    Inc(p, 2);
  end;
  Result := False;
end;

function TInputScript.MouseXY(M: TLisaMachine; out X, Y: Integer): Boolean;
var v: LongWord;
begin
  X := 0; Y := 0;
  if (MouseAddr = 0) and not FindMouse(M) then Exit(False);
  try
    v := M.Bus.Read32(MouseAddr, True);
  except
    Exit(False);
  end;
  X := SmallInt(v shr 16);
  Y := SmallInt(v and $FFFF);
  Result := True;
end;

procedure TInputScript.Fire(M: TLisaMachine; const E: TInputEvent);
begin
  if Log then
    WriteLn(StdErr, Format('input: step %d %s %d %d %s', [E.Step, E.Kind, E.A, E.B, E.Arg]));
  with M.Bus.IO.Cops do
    if E.Kind = 'key' then Key(E.A, E.B <> 0)
    else if E.Kind = 'move' then MouseMove(E.A, E.B)
    else if E.Kind = 'button' then MouseButton(E.B <> 0)
    else if E.Kind = 'power' then SoftPower;
  if E.Kind = 'screen' then SaveScreen(M, E.Arg)
  else if E.Kind = 'insert' then M.InsertDisk(E.Arg, E.A);
end;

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

function TInputScript.Run(M: TLisaMachine; N: QWord): QWord;
var next, target, chunk, last: QWord; k, x, y, tries: Integer; e: TInputEvent;
begin
  Result := 0;
  last := 0;
  k := 0;
  while not M.Cpu.Halted and not M.Bus.IO.Cops.PoweredOff do
  begin
    if k > High(Events) then next := High(QWord)
    else if Events[k].Rel then next := last + Events[k].Step
    else next := Events[k].Step;
    if (next > Result) and (Result >= N) then Break;
    if next <= Result then
    begin
      e := Events[k];
      Inc(k);
      if e.Kind = 'mouseto' then
      begin
        tries := 0;
        while (Result < N) and (tries < MOUSETO_LIMIT) do
        begin
          if not MouseXY(M, x, y) then
          begin
            WriteLn(StdErr, 'input: mouseto: mouse location not found');
            Break;
          end;
          if (x = e.A) and (y = e.B) then Break;
          M.Bus.IO.Cops.MouseMove(Clamp(e.A - x, MOVE_STEP), Clamp(e.B - y, MOVE_STEP));
          Inc(Result, M.Run(Min(QWord(MOVE_INTERVAL), N - Result)));
          Inc(tries);
        end;
        if Log then
        begin
          MouseXY(M, x, y);
          WriteLn(StdErr, Format('input: step %d mouse at %d,%d', [Result, x, y]));
        end;
      end
      else if e.Kind = 'insert' then
      begin
        while (Result < N) and (DriveDisk(M, e.A) <> nil) and not M.Cpu.Halted do
          Inc(Result, M.Run(Min(QWord(INSERT_POLL), N - Result)));
        if DriveDisk(M, e.A) = nil then
        begin
          Inc(Result, M.Run(Min(QWord(INSERT_SETTLE), N - Result)));
          Fire(M, e);
        end;
      end
      else Fire(M, e);
      last := Result;
      Continue;
    end;
    target := next - Result;
    chunk := Min(target, N - Result);
    Inc(Result, M.Run(chunk));
  end;
end;

end.
