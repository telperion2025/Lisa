{ iwtest - draws an ImageWriter byte stream with imagewriter.pas, for
  tests/test_m8_printer.py to compare with scripts/imagewriter-to-png.py.

    build/iwtest IN PREFIX     writes PREFIX-N.png and PREFIX.pdf

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program iwtest;

{$mode objfpc}{$H+}

uses SysUtils, Classes, imagewriter;

var
  f: TFileStream;
  data: TBytes;
  pages: TIwPages;
begin
  if ParamCount < 2 then
  begin
    WriteLn(StdErr, 'usage: iwtest IN PREFIX');
    Halt(2);
  end;
  { Read the whole stream, draw it, and save it both ways. }
  f := TFileStream.Create(ParamStr(1), fmOpenRead);
  data := nil;
  SetLength(data, f.Size);
  if f.Size > 0 then f.ReadBuffer(data[0], f.Size);
  f.Free;
  pages := RenderImageWriter(data);
  WriteLn(SaveImageWriterPNGs(pages, ParamStr(2)), ' pages');
  if Length(pages) > 0 then SaveImageWriterPDF(pages, ParamStr(2) + '.pdf');
end.
