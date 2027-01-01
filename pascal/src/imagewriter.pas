{ imagewriter.pas - draw what an ImageWriter would print, from the bytes
  the Lisa sent it, and save the pages as PNG files or one PDF.

  The Pascal twin of scripts/imagewriter-to-png.py; the codes drawn are
  the ones the Lisa Office System's "Imagewriter / || DMP" driver uses
  (it prints everything as dot graphics), from the ImageWriter II
  reference manual: ESC G nnnn and ESC S nnnn (nnnn graphics bytes),
  ESC g nnn (nnn x 8 bytes), ESC V nnnn b (byte b, nnnn times), ESC F
  nnnn (head to dot nnnn), ESC T nn (line feed of nn/144 inch), ESC f /
  ESC r (feed forwards / backwards), the pitch codes ESC n N E e q Q p P
  (72, 80, 96, 107, 120, 136, 144 and 160 dots an inch), ESC L nnn (left
  margin), ESC R nnn c (character c, nnn times), ESC c (reset: pitch,
  line feed, margin and direction back to their power-on settings), LF,
  CR and FF. A graphics byte is one column of eight dots,
  the low bit at the top, the dots 1/72 inch apart. A printable character
  (32-126, as Xenix's lpr sends) is drawn from iwfont.inc, ten rows 1/72
  inch apart in a cell eight dots wide at the pitch set, or 96 dots an
  inch (12 characters an inch) before any pitch code [TBD: the factory
  setting]. ESC D n1 n2 and ESC Z n1 n2 set and clear the bits of the
  option switches; switch 1 bits 0-2 choose the national character set,
  in which some of # @ [ \ ] ` and $7B-$7E print European letters (the Office
  System's driver prints its European letters that way: iwfont.inc,
  scripts/make-iwfont.py). A page is 8 x 11 inches at 160 x 144 dots an inch.

  lisarun --printer FILE.png saves page N as FILE-N.png; --printer
  FILE.pdf saves every page in one PDF, each page 8 x 11 inches.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit imagewriter;

{$mode objfpc}{$H+}

interface

uses SysUtils, Classes;

const
  IwWidth = 8 * 160;    { dots across, 1/160 inch }
  IwHeight = 11 * 144;  { dots down, 1/144 inch }

type
  { One page: IwHeight rows of IwWidth bytes, 1 = ink. }
  TIwPage = array of Byte;
  TIwPages = array of TIwPage;

{ The pages printed by the bytes in Data. }
function RenderImageWriter(const Data: TBytes): TIwPages;
{ Writes PREFIX-1.png, PREFIX-2.png, ...; returns how many. }
function SaveImageWriterPNGs(const Pages: TIwPages; const Prefix: string): Integer;
procedure SaveImageWriterPDF(const Pages: TIwPages; const FileName: string);
{ Renders Data and saves it as FileName says: .pdf one PDF, .png PNG
  pages beside it (FILE-1.png ...). Returns a line saying what was saved. }
function SavePrinterOutput(const Data: TBytes; const FileName: string): string;
{ True for the file names that get pictures of the pages (.png, .pdf); others
  get the bytes as they were sent. }
function PrinterWantsPages(const FileName: string): Boolean;

implementation

uses zstream, crc;

{$I iwfont.inc}

{ The interpreter: goes through the bytes once, moving a print head over a
  page. x and margin are in 1/160 inch, y and lf (the line feed) in 1/144
  inch; dpi is the dots per inch the pitch gives. }
function RenderImageWriter(const Data: TBytes): TIwPages;
var
  page: TIwPage;
  x, margin: Double;
  y, lf, dpi, i, n, k, b, len, sw1: Integer;
  { The feed direction, whether the page has any ink, and whether a pitch code
    was seen; sw1 holds option switch 1. }
  forward, inked, pitchSet: Boolean;

  { Finishes a page, keeping it only if something was printed, and starts an
    empty one. }
  procedure NewPage;
  begin
    if inked then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := page;
    end;
    page := nil;
    SetLength(page, IwWidth * IwHeight);
    y := 0;
    inked := False;
  end;

  { Ink at one place of the page; outside it is ignored. }
  procedure Dot(px, yy: Integer);
  begin
    if (px >= 0) and (px < IwWidth) and (yy >= 0) and (yy < IwHeight) then
    begin
      page[yy * IwWidth + px] := 1;
      inked := True;
    end;
  end;

  { One graphics byte: eight dots one above the other, then the head moves one
    dot to the right. }
  procedure Column(v: Byte);
  var px, bit, fill, wide: Integer;
  begin
    px := Trunc(x);
    if (px >= 0) and (px < IwWidth) then
    begin
      { A dot is wider than one column at the lower pitches. }
      wide := Trunc(160 / dpi + 0.999);
      if wide < 1 then wide := 1;
      for fill := 0 to wide - 1 do
        for bit := 0 to 7 do
          { The rows are 1/72 inch apart, two rows of the 1/144 inch page. }
          if v and (1 shl bit) <> 0 then
          begin
            Dot(px + fill, y + bit * 2);
            Dot(px + fill, y + bit * 2 + 1);
          end;
    end;
    x := x + 160 / dpi;
  end;

  { One character from the built-in font. In a national character set ten
    codes print other letters. }
  procedure Character(c: Byte);
  var row, col, fill, wide, px, cdpi, j: Integer;
  begin
    for j := 0 to 9 do
      if c = IwNationalCodes[j] then
      begin
        c := IwNational[sw1 and 7, j];
        Break;
      end;
    if pitchSet then cdpi := dpi else cdpi := 96;
    wide := Trunc(160 / cdpi + 0.999);
    for row := 0 to 9 do
      { Each of the font's 10 rows of 8 dots, bit 7 at the left. }
      for col := 0 to 7 do
        if IwFont[c, row] and ($80 shr col) <> 0 then
        begin
          px := Trunc(x + col * 160 / cdpi);
          for fill := 0 to wide - 1 do
          begin
            Dot(px + fill, y + row * 2);
            Dot(px + fill, y + row * 2 + 1);
          end;
        end;
    { Every character is 8 dots wide. }
    x := x + 8 * 160 / cdpi;
  end;

  { The decimal number in the count characters at position at. }
  function Num(at, count: Integer): Integer;
  var s: string; j: Integer;
  begin
    s := '';
    for j := at to at + count - 1 do
      if j < len then s := s + Chr(Data[j]);
    { The counts are digits, with spaces around them: anything else is no
      count. A sign used to step the parser back (ESC G-010 looped for
      ever), and Trim took control codes for spaces where the Python
      reference renderer did not. }
    while (s <> '') and (s[1] = ' ') do Delete(s, 1, 1);
    while (s <> '') and (s[Length(s)] = ' ') do Delete(s, Length(s), 1);
    Result := 0;
    if s = '' then Exit;
    for j := 1 to Length(s) do
      if not (s[j] in ['0'..'9']) then Exit;
    Result := StrToInt(s);
  end;

begin
  { The printer's power-on settings, and the first page. }
  Result := nil;
  len := Length(Data);
  x := 0; margin := 0; lf := 24; dpi := 160;
  forward := True; inked := False; pitchSet := False; sw1 := 0; y := 0;
  page := nil;
  NewPage;
  i := 0;
  while i < len do
  begin
    { ESC: the next character is the command. i then points at its parameters. }
    if (Data[i] = 27) and (i + 1 < len) then
    begin
      k := Data[i + 1];
      Inc(i, 2);
      case Chr(k) of
        { Graphics: so many bytes of columns. }
        'G', 'S':
          begin
            n := Num(i, 4); Inc(i, 4);
            for b := i to i + n - 1 do if b < len then Column(Data[b]);
            Inc(i, n);
          end;
        { The same with the count in units of 8 bytes. }
        'g':
          begin
            n := Num(i, 3) * 8; Inc(i, 3);
            for b := i to i + n - 1 do if b < len then Column(Data[b]);
            Inc(i, n);
          end;
        { One column, repeated. }
        'V':
          begin
            n := Num(i, 4);
            if i + 4 < len then b := Data[i + 4] else b := 0;
            Inc(i, 5);
            for k := 1 to n do Column(b);
          end;
        { Move the head; set the line feed; set the left margin. }
        'F': begin x := margin + Num(i, 4) * 160 / dpi; Inc(i, 4); end;
        'T': begin lf := Num(i, 2); Inc(i, 2); end;
        'L': begin margin := Num(i, 3) * 160 / dpi; Inc(i, 3); end;
        'R':                          { ESC R nnn c: c, nnn times }
          begin
            n := Num(i, 3);
            if i + 3 < len then b := Data[i + 3] else b := 0;
            Inc(i, 4);
            if (b >= 32) and (b <= 126) then
              for k := 1 to n do Character(b);
          end;
        'c':                          { reset: the power-on settings }
          begin
            dpi := 160; pitchSet := False; lf := 24; sw1 := 0;
            margin := 0; x := 0; forward := True;
          end;
        'D':                          { option switches on: n1 switch 1, n2 switch 2 }
          begin
            if i < len then sw1 := sw1 or Data[i];
            Inc(i, 2);
          end;
        'Z':                          { option switches off }
          begin
            if i < len then sw1 := sw1 and not Data[i];
            Inc(i, 2);
          end;
        'f': forward := True;
        'r': forward := False;
        { The pitch codes. }
        'n': begin dpi := 72; pitchSet := True; end;
        'N': begin dpi := 80; pitchSet := True; end;
        'E': begin dpi := 96; pitchSet := True; end;
        'e': begin dpi := 107; pitchSet := True; end;
        'q': begin dpi := 120; pitchSet := True; end;
        'Q': begin dpi := 136; pitchSet := True; end;
        'p': begin dpi := 144; pitchSet := True; end;
        'P': begin dpi := 160; pitchSet := True; end;
      end;
      { Others (< > direction and so on) draw nothing. }
      Continue;
    end;
    { Not an escape sequence: a control code or a character. }
    case Data[i] of
      { LF: down, or up after ESC r. Past the bottom is the next page. }
      10:
        begin
          if forward then Inc(y, lf) else Dec(y, lf);
          if y >= IwHeight then NewPage;
        end;
      13: x := margin;
      12: NewPage;
      32..126: Character(Data[i]);
    end;
    Inc(i);
  end;
  { The last page needs no form feed. }
  NewPage;
end;

{ The page packed one bit a dot, a row a time, 1 = white (as PNG grey
  and PDF DeviceGray take it), with a leading filter byte per row when
  Filter is set (PNG). }
function PackPage(const P: TIwPage; Filter: Boolean): TBytes;
var row, col, stride, at: Integer;
begin
  { The bytes in a row of the page. }
  stride := (IwWidth + 7) div 8;
  if Filter then Inc(stride);
  Result := nil;
  SetLength(Result, stride * IwHeight);
  FillChar(Result[0], Length(Result), $FF);
  { Start with all white and clear a bit for each dot with ink. }
  for row := 0 to IwHeight - 1 do
  begin
    at := row * stride;
    if Filter then begin Result[at] := 0; Inc(at); end;
    for col := 0 to IwWidth - 1 do
      if P[row * IwWidth + col] <> 0 then
        Result[at + col shr 3] := Result[at + col shr 3] and not ($80 shr (col and 7));
  end;
end;

{ Compress Raw as both PNG and PDF want it. }
function Deflate(const Raw: TBytes): TBytes;
var
  m: TMemoryStream;
  z: TCompressionStream;
begin
  m := TMemoryStream.Create;
  try
    z := TCompressionStream.Create(clMax, m);   { zlib format }
    try
      if Length(Raw) > 0 then z.WriteBuffer(Raw[0], Length(Raw));
    finally
      z.Free;
    end;
    Result := nil;
    SetLength(Result, m.Size);
    if m.Size > 0 then Move(m.Memory^, Result[0], m.Size);
  finally
    m.Free;
  end;
end;

{ PNG numbers are big-endian. }
procedure PutBE32(S: TStream; V: LongWord);
var b: array[0..3] of Byte;
begin
  b[0] := V shr 24; b[1] := V shr 16; b[2] := V shr 8; b[3] := V;
  S.WriteBuffer(b, 4);
end;

{ A PNG chunk: length, type, data, and a CRC over type and data. }
procedure Chunk(S: TStream; const Kind: string; const D: TBytes);
var c: LongWord; t: array[0..3] of Byte; j: Integer;
begin
  PutBE32(S, Length(D));
  for j := 0 to 3 do t[j] := Ord(Kind[j + 1]);
  S.WriteBuffer(t, 4);
  if Length(D) > 0 then S.WriteBuffer(D[0], Length(D));
  c := crc32(0, nil, 0);
  c := crc32(c, @t[0], 4);
  if Length(D) > 0 then c := crc32(c, @D[0], Length(D));
  PutBE32(S, c);
end;

{ The smallest useful PNG: signature, header, one data chunk, end. }
procedure SavePNG(const P: TIwPage; const FileName: string);
const Sig: array[0..7] of Byte = ($89, $50, $4E, $47, $0D, $0A, $1A, $0A);
var
  f: TFileStream;
  hdr: TBytes;
begin
  hdr := nil;
  SetLength(hdr, 13);
  { Width and height, in four bytes each. }
  hdr[0] := 0; hdr[1] := 0; hdr[2] := IwWidth shr 8; hdr[3] := IwWidth and $FF;
  hdr[4] := 0; hdr[5] := 0; hdr[6] := IwHeight shr 8; hdr[7] := IwHeight and $FF;
  hdr[8] := 1;  { bit depth }
  hdr[9] := 0;  { grey }
  hdr[10] := 0; hdr[11] := 0; hdr[12] := 0;
  f := TFileStream.Create(FileName, fmCreate);
  try
    f.WriteBuffer(Sig, 8);
    Chunk(f, 'IHDR', hdr);
    Chunk(f, 'IDAT', Deflate(PackPage(P, True)));
    Chunk(f, 'IEND', nil);
  finally
    f.Free;
  end;
end;

function SaveImageWriterPNGs(const Pages: TIwPages; const Prefix: string): Integer;
var n: Integer;
begin
  for n := 0 to High(Pages) do
    SavePNG(Pages[n], Format('%s-%d.png', [Prefix, n + 1]));
  Result := Length(Pages);
end;

{ A PDF made by hand: a catalog, the list of pages, and for each page its
  description, a line that draws the image, and the image. }
procedure SaveImageWriterPDF(const Pages: TIwPages; const FileName: string);
var
  f: TFileStream;
  offs: array of Int64;
  n, obj, count, j: Integer;
  img: TBytes;
  kids, content: string;

  { Write text, and start an object, noting where it is for the table at the
    end. }
  procedure W(const S: string);
  begin
    if S <> '' then f.WriteBuffer(S[1], Length(S));
  end;

  procedure StartObj(Num: Integer);
  begin
    offs[Num] := f.Position;
    W(Format('%d 0 obj'#10, [Num]));
  end;

begin
  { Objects: 1 catalog, 2 pages, then per page: page, content, image. }
  count := Length(Pages);
  offs := nil;
  SetLength(offs, 3 + 3 * count);
  f := TFileStream.Create(FileName, fmCreate);
  try
    { The second line's odd bytes tell programs that the file is binary. }
    W('%PDF-1.4'#10'%'#$E2#$E3#$CF#$D3#10);
    StartObj(1);
    W('<< /Type /Catalog /Pages 2 0 R >>'#10'endobj'#10);
    kids := '';
    for n := 0 to count - 1 do
      kids := kids + Format('%d 0 R ', [3 + 3 * n]);
    StartObj(2);
    W(Format('<< /Type /Pages /Kids [ %s] /Count %d >>'#10'endobj'#10, [kids, count]));
    for n := 0 to count - 1 do
    begin
      obj := 3 + 3 * n;
      StartObj(obj);
      { 8 x 11 inches = 576 x 792 points. }
      W(Format('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 576 792] ' +
        '/Resources << /XObject << /Im%d %d 0 R >> >> /Contents %d 0 R >>'#10'endobj'#10,
        [n + 1, obj + 2, obj + 1]));
      content := Format('q 576 0 0 792 0 0 cm /Im%d Do Q'#10, [n + 1]);
      StartObj(obj + 1);
      W(Format('<< /Length %d >>'#10'stream'#10, [Length(content)]));
      W(content);
      W('endstream'#10'endobj'#10);
      img := Deflate(PackPage(Pages[n], False));
      StartObj(obj + 2);
      W(Format('<< /Type /XObject /Subtype /Image /Width %d /Height %d ' +
        '/ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /FlateDecode /Length %d >>'#10'stream'#10,
        [IwWidth, IwHeight, Length(img)]));
      if Length(img) > 0 then f.WriteBuffer(img[0], Length(img));
      W(#10'endstream'#10'endobj'#10);
    end;
    { The cross-reference table: each object's place in the file. }
    j := f.Position;
    W(Format('xref'#10'0 %d'#10'0000000000 65535 f '#10, [Length(offs)]));
    for n := 1 to High(offs) do
      W(Format('%.10d 00000 n '#10, [offs[n]]));
    W(Format('trailer'#10'<< /Size %d /Root 1 0 R >>'#10'startxref'#10'%d'#10'%%%%EOF'#10,
      [Length(offs), j]));
  finally
    f.Free;
  end;
end;

{ Decided by the ending of the file name. }
function PrinterWantsPages(const FileName: string): Boolean;
var e: string;
begin
  e := LowerCase(ExtractFileExt(FileName));
  Result := (e = '.png') or (e = '.pdf');
end;

{ Render, then save as one PDF or as numbered PNG files. }
function SavePrinterOutput(const Data: TBytes; const FileName: string): string;
var
  pages: TIwPages;
  n: Integer;
begin
  pages := RenderImageWriter(Data);
  if Length(pages) = 0 then
    Exit(Format('printer: %d bytes, nothing printed', [Length(Data)]));
  if LowerCase(ExtractFileExt(FileName)) = '.pdf' then
  begin
    SaveImageWriterPDF(pages, FileName);
    Result := Format('printer: %d page(s) saved to %s', [Length(pages), FileName]);
  end
  else
  begin
    n := SaveImageWriterPNGs(pages, ChangeFileExt(FileName, ''));
    Result := Format('printer: %d page(s) saved as %s-1.png ...', [n, ChangeFileExt(FileName, '')]);
  end;
end;

end.
