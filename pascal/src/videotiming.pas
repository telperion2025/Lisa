{ videotiming.pas - the Lisa's video timing, from its video state PROM.

  The video state PROM (341-0229-A, 256 x 8) runs the frame: each state lasts 16 dots of the 20.37504
  MHz dot clock, 4 CPU clocks. Its address is a 6-bit counter plus video
  address bits 8 and 14; its outputs [C: MAME lisavideo.cpp, O. Galibert
  2023, which reads the same PROM] are bit 0 end of line (counter to 0),
  1 vertical sync, 2 display (the video address counts), 3 end of frame,
  4 composite sync, 5 vertical retrace interrupt (low = requested),
  6 horizontal sync, 7 serial number data. Walking it once gives the
  frame: 379 lines of 56 states (896 dots), 364 of them shown, 21,224
  states, 84,896 CPU clocks, 60 Hz; the retrace interrupt is asked for
  from line 364 on, and ends with the frame. The PROM is built in below
  (the file in images/roms/lisa/video).

  Bit 3 is set at the end of every line of the PROM's last quarter, where
  the video address goes up by 16 a line, so taken alone it ends the frame
  after one such line: 371 lines. The hardware manual (Sep 1982, 3.5.5 and
  4.5) has 15 lines of retrace: 6 of vertical sync and 9 after it, which
  is what comes out if the frame ends at a line's end with video address
  bit 7 set too [S: the gate is not seen on a readable schematic]. Apple's
  burn-in diagnostics agree: they want 380 composite sync pulses a frame
  and a frame 2121 to 2125 times round a 40-clock loop.

  The Macintosh XL Screen Kit has its own PROM, not dumped here; for it
  BuildPlain makes a table of the old fixed 60 Hz frame (8490 E clocks)
  with the interrupt at the end of the frame, as before [TBD].

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit videotiming;

{$mode objfpc}{$H+}

interface

const
  { The PROM's 256 bytes. Each group of 64 (four rows here) is one setting of
    video address bits 8 and 14, and the position in it is the state counter:
    rows 1-8 are retrace lines, rows 9-12 the lines shown. }
  VIDEO_PROM: array[0..255] of Byte = (
    $F6, $F6, $F6, $F6, $F6, $F6, $F6, $B6, $36, $36, $36, $36, $36, $36, $36, $36,
    $36, $36, $36, $B6, $36, $36, $36, $36, $36, $B6, $B6, $36, $B6, $36, $36, $36,
    $36, $36, $B6, $B6, $36, $B6, $36, $36, $36, $36, $36, $76, $76, $F2, $62, $E2,
    $62, $62, $62, $F2, $72, $72, $72, $73, $3B, $3B, $3B, $3B, $3B, $3B, $3B, $3B,
    $F6, $F6, $F6, $F6, $F6, $F6, $F6, $B6, $36, $36, $36, $36, $36, $36, $36, $36,
    $36, $36, $36, $B6, $36, $36, $36, $36, $36, $B6, $B6, $36, $B6, $36, $36, $36,
    $36, $36, $B6, $B6, $36, $B6, $36, $36, $36, $36, $36, $76, $76, $F2, $62, $E2,
    $62, $62, $62, $F2, $72, $72, $72, $73, $3B, $3B, $3B, $3B, $3B, $3B, $3B, $3B,
    $C4, $C0, $C4, $C0, $C4, $C0, $C4, $84, $04, $04, $04, $84, $04, $04, $04, $04,
    $84, $04, $04, $04, $04, $04, $84, $84, $04, $04, $84, $84, $04, $04, $84, $04,
    $04, $04, $04, $84, $04, $04, $04, $04, $04, $14, $14, $54, $D4, $50, $40, $C0,
    $40, $40, $C0, $40, $40, $40, $40, $41, $3B, $3B, $3B, $3B, $3B, $3B, $3B, $3B,
    $D6, $D2, $D6, $D2, $D6, $D2, $D6, $92, $16, $12, $16, $92, $16, $12, $16, $12,
    $96, $12, $16, $12, $16, $12, $96, $92, $16, $12, $96, $92, $16, $12, $96, $12,
    $12, $12, $12, $92, $12, $12, $12, $12, $12, $12, $12, $52, $D2, $52, $42, $C2,
    $42, $42, $C2, $52, $52, $52, $52, $5B, $3B, $3B, $3B, $3B, $3B, $3B, $3B, $3B);

type
  { What the video circuit does during one state (16 dots, 4 CPU clocks),
    decoded from the PROM byte. }
  TVideoState = record
    Line, X: Word;          { the line and the dot it starts at }
    Address: Word;          { the video address (words from the page) }
    { The sync and display signals; Interrupt is the vertical retrace request
      and SerialBit the serial number data line, which the OS reads during
      retrace. }
    VSync, HSync, CSync, Display, Interrupt, SerialBit: Boolean;
  end;

  { The table of one whole frame. The scheduler walks it to know when each
    line starts and when the retrace interrupt is due. }
  TVideoTiming = class
  public
    { Every state of the frame, in order. }
    States: array of TVideoState;
    { The frame's shape: lines in all, lines shown and states in a line. }
    Lines, ShownLines, StatesPerLine: Integer;
    { first state of the retrace interrupt request }
    IrqStart: Integer;
    { Whether the table came from the PROM or from BuildPlain. }
    FromProm: Boolean;
    constructor Create;
    procedure BuildFromProm(const Prom: array of Byte);
    { a frame of N states, Lines lines, the interrupt in its last state }
    procedure BuildPlain(N, ALines: Integer);
    { The number of states in a frame. }
    function Count: Integer; inline;
  end;

{ The timing of a Lisa (the PROM above). }
function LisaVideoTiming: TVideoTiming;

implementation

constructor TVideoTiming.Create;
begin
  inherited Create;
  BuildFromProm(VIDEO_PROM);
end;

function TVideoTiming.Count: Integer;
begin
  Result := Length(States);
end;

{ Walk the PROM the way the circuit does: look up the byte for the present
  counter and address, act on its bits, and stop at the end of the frame.
  counter is the PROM's 6-bit state counter, address the video address, x and
  y the place on the screen, n the states so far. }
procedure TVideoTiming.BuildFromProm(const Prom: array of Byte);
var counter, v: Byte; address, x, y: Word; n, i: Integer;
begin
  SetLength(States, 0);
  counter := 0; address := 0; x := 0; y := 0; n := 0;
  repeat
    { The PROM address: the counter in bits 0-5, video address bit 8 in bit 6
      and bit 14 in bit 7. }
    v := Prom[counter or (Ord((address and $100) <> 0) shl 6) or (Ord((address and $4000) <> 0) shl 7)];
    { Grow the table in steps, as the length is not known until the walk ends. }
    if n >= Length(States) then SetLength(States, n + 4096);
    States[n].Line := y; States[n].X := x; States[n].Address := address;
    { Decode the output bits. The interrupt is active low. }
    States[n].VSync := (v and $02) <> 0;
    States[n].HSync := (v and $40) <> 0;
    States[n].CSync := (v and $10) <> 0;
    States[n].Display := (v and $04) <> 0;
    States[n].Interrupt := (v and $20) = 0;
    States[n].SerialBit := (v and $80) <> 0;
    Inc(n);
    { The video address counts words only while the display is on. }
    if (v and $04) <> 0 then Inc(address);
    { Bit 3 with address bit 7 set ends the frame (see the note above). }
    if ((v and $08) <> 0) and ((address and $80) <> 0) then Break;
    { Bit 0 ends the line: the counter goes back to 0 and a new line starts.
      Otherwise go on to the next state, 16 dots further. }
    if (v and $01) <> 0 then
    begin
      counter := 0; x := 0; Inc(y);
    end
    else
    begin
      counter := (counter + 1) and $3F;
      Inc(x, 16);
    end;
  { A guard: a PROM that never ends its frame must not loop forever. }
  until n > 100000;
  { Trim the table and work out the frame's shape from it. }
  SetLength(States, n);
  Lines := y + 1;
  StatesPerLine := n div Lines;
  { The first state that asks for the retrace interrupt; the lines before it
    are the ones shown. If there is none, the last state stands in for it. }
  IrqStart := n - 1;
  for i := 0 to n - 1 do
    if States[i].Interrupt then
    begin
      IrqStart := i;
      Break;
    end;
  ShownLines := States[IrqStart].Line;
  FromProm := True;
end;

{ A frame without a PROM: only each state's line is known, spread evenly, and
  the interrupt comes in the last state. }
procedure TVideoTiming.BuildPlain(N, ALines: Integer);
var i: Integer;
begin
  SetLength(States, N);
  for i := 0 to N - 1 do
  begin
    FillChar(States[i], SizeOf(TVideoState), 0);
    States[i].Line := i * ALines div N;
  end;
  States[N - 1].Interrupt := True;
  Lines := ALines;
  StatesPerLine := N div ALines;
  IrqStart := N - 1;
  ShownLines := ALines;
  FromProm := False;
end;

{ The one shared Lisa table, made the first time it is asked for. }
var
  FLisa: TVideoTiming = nil;

function LisaVideoTiming: TVideoTiming;
begin
  if FLisa = nil then FLisa := TVideoTiming.Create;
  Result := FLisa;
end;

finalization
  FLisa.Free;
end.
