unit PyTypes;

{ PyTypes - shared dynamic-array types for the FPC reference units.

  Single canonical definitions so that e.g. Statistics.TDoubleArray,
  MathX.TDoubleArray and PyTypes.TDoubleArray are one identical type
  (aliases), not merely look-alike declarations. Units re-export these
  under their historical names via `TDoubleArray = PyTypes.TDoubleArray;`
  so existing qualified names keep working while values move freely
  between units (including `var` parameters and SysUtils results such
  as `'a b'.Split(' ')`).

  Original infrastructure (MIT); not derived from CPython source. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  { Canonical generic dynamic array: the concrete aliases below are
    defined via it. (Heap/Bisect declare local generic array types
    because FPC 3.2.2 cannot parse qualified specializations in
    signatures; those are structurally identical - see their
    headers and interop tests.) }
  generic TGenArray<T> = array of T;

  TByteArray = specialize TGenArray<Byte>;
  TDoubleArray = specialize TGenArray<Double>;
  TIntArray = specialize TGenArray<Integer>;
  TInt64Array = specialize TGenArray<Int64>;
  TUInt64Array = specialize TGenArray<UInt64>;
  { Identical to SysUtils.TStringArray, so Split results and helpers
    taking TStringArray interchange. }
  TStringArray = SysUtils.TStringArray;

  { Shared growable string builder: single buffer, capacity doubles
    when full, appends via Move. Used by Json dump and FormatX. }
  TStringBuilder = record
    Buf: array of Char;
    Len: Integer;
  end;

{ Locale-invariant float settings (decimal separator '.', no thousands
  separator), computed once and cached. }
function InvariantFloatSettings: TFormatSettings;

procedure SBInit(var B: TStringBuilder);
function SBCreate: TStringBuilder;
procedure SBAppend(var B: TStringBuilder; const S: string);
procedure SBAppendChar(var B: TStringBuilder; C: Char);
procedure SBReset(var B: TStringBuilder);
function SBLength(const B: TStringBuilder): Integer;
function SBToString(const B: TStringBuilder): string;

implementation

var
  _InvariantFS: TFormatSettings;
  _InvariantFSInit: Boolean = False;

function InvariantFloatSettings: TFormatSettings;
begin
  if not _InvariantFSInit then
  begin
    _InvariantFS := DefaultFormatSettings;
    _InvariantFS.DecimalSeparator := '.';
    _InvariantFS.ThousandSeparator := #0;
    _InvariantFSInit := True;
  end;
  Result := _InvariantFS;
end;

procedure SBEnsure(var B: TStringBuilder; Extra: Integer);
var
  Cap, Need: Integer;
begin
  Need := B.Len + Extra;
  Cap := Length(B.Buf);
  if Need <= Cap then
    Exit;
  if Cap < 16 then
    Cap := 16;
  while Cap < Need do
    Cap := Cap * 2;
  SetLength(B.Buf, Cap);
end;

procedure SBInit(var B: TStringBuilder);
begin
  B.Buf := nil;
  B.Len := 0;
end;

function SBCreate: TStringBuilder;
begin
  Result.Buf := nil;
  Result.Len := 0;
end;

procedure SBAppend(var B: TStringBuilder; const S: string);
begin
  if S = '' then
    Exit;
  SBEnsure(B, Length(S));
  Move(S[1], B.Buf[B.Len], Length(S));
  Inc(B.Len, Length(S));
end;

procedure SBAppendChar(var B: TStringBuilder; C: Char);
begin
  SBEnsure(B, 1);
  B.Buf[B.Len] := C;
  Inc(B.Len);
end;

procedure SBReset(var B: TStringBuilder);
begin
  B.Len := 0;  { keep capacity for reuse }
end;

function SBLength(const B: TStringBuilder): Integer;
begin
  Result := B.Len;
end;

function SBToString(const B: TStringBuilder): string;
begin
  Result := '';
  SetLength(Result, B.Len);
  if B.Len > 0 then
    Move(B.Buf[0], Result[1], B.Len);
end;

end.
