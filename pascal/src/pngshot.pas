{ pngshot.pas - the window's screen as a PNG file: File, Save Screenshot
  and Edit, Copy Screen in the Mac app (roadmap M10). Free Pascal's
  fcl-image writes the file.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit pngshot;

{$mode objfpc}{$H+}

interface

{ Pixels is W x H, ARGB (display.pas's frame). The picture is OutH lines
  high, each the nearest of the frame's: 546 for the Lisa's 720x364 shows
  its 4:3 screen as a real Lisa does. Raises on a write error. }
procedure SaveScreenPng(const Pixels: array of LongWord; W, H, OutH: Integer; const Path: string);

implementation

uses SysUtils, FPImage, FPWritePNG;

procedure SaveScreenPng(const Pixels: array of LongWord; W, H, OutH: Integer; const Path: string);
var img: TFPMemoryImage; wr: TFPWriterPNG; x, y, sy: Integer; c: LongWord; col: TFPColor;
begin
  if OutH < 1 then OutH := H;
  img := TFPMemoryImage.Create(W, OutH);
  wr := TFPWriterPNG.Create;
  try
    img.UsePalette := False;
    for y := 0 to OutH - 1 do
    begin
      sy := y * H div OutH;
      for x := 0 to W - 1 do
      begin
        c := Pixels[sy * W + x];
        col.red := ((c shr 16) and $FF) * $101;
        col.green := ((c shr 8) and $FF) * $101;
        col.blue := (c and $FF) * $101;
        col.alpha := alphaOpaque;
        img.Colors[x, y] := col;
      end;
    end;
    wr.Indexed := False;
    wr.UseAlpha := False;
    wr.GrayScale := True;
    img.SaveToFile(Path, wr);
  finally
    wr.Free;
    img.Free;
  end;
end;

end.
