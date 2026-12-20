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

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit videotiming;

{$mode objfpc}{$H+}

interface

const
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
  TVideoState = record
    Line, X: Word;          { the line and the dot it starts at }
    Address: Word;          { the video address (words from the page) }
    VSync, HSync, CSync, Display, Interrupt, SerialBit: Boolean;
  end;

  TVideoTiming = class
  public
    States: array of TVideoState;
    Lines, ShownLines, StatesPerLine: Integer;
    { first state of the retrace interrupt request }
    IrqStart: Integer;
    FromProm: Boolean;
    constructor Create;
    procedure BuildFromProm(const Prom: array of Byte);
    { a frame of N states, Lines lines, the interrupt in its last state }
    procedure BuildPlain(N, ALines: Integer);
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

procedure TVideoTiming.BuildFromProm(const Prom: array of Byte);
var counter, v: Byte; address, x, y: Word; n, i: Integer;
begin
  SetLength(States, 0);
  counter := 0; address := 0; x := 0; y := 0; n := 0;
  repeat
    v := Prom[counter or (Ord((address and $100) <> 0) shl 6) or (Ord((address and $4000) <> 0) shl 7)];
    if n >= Length(States) then SetLength(States, n + 4096);
    States[n].Line := y; States[n].X := x; States[n].Address := address;
    States[n].VSync := (v and $02) <> 0;
    States[n].HSync := (v and $40) <> 0;
    States[n].CSync := (v and $10) <> 0;
    States[n].Display := (v and $04) <> 0;
    States[n].Interrupt := (v and $20) = 0;
    States[n].SerialBit := (v and $80) <> 0;
    Inc(n);
    if (v and $04) <> 0 then Inc(address);
    if ((v and $08) <> 0) and ((address and $80) <> 0) then Break;
    if (v and $01) <> 0 then
    begin
      counter := 0; x := 0; Inc(y);
    end
    else
    begin
      counter := (counter + 1) and $3F;
      Inc(x, 16);
    end;
  until n > 100000;
  SetLength(States, n);
  Lines := y + 1;
  StatesPerLine := n div Lines;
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
