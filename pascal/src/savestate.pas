{ savestate.pas - the stream a machine state is saved to and loaded from.

  One routine per device, SyncState, both saves and loads: it names each
  field in turn and TStateIO either writes it or reads it back, so the two
  directions cannot drift apart. Each device starts with a Section tag,
  checked on load, so a state written by a different build of lisarun
  stops with the name of the first device that does not match instead of
  loading garbage. The file is zlib-compressed (RAM and hard disks are
  mostly zeros).

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit savestate;

{$mode objfpc}{$H+}

interface

uses SysUtils, Classes;

const
  STATE_MAGIC = 'LISASTATE';
  STATE_VERSION = 1;

type
  EStateError = class(Exception);

  TStateIO = class
  private
    FStream: TStream;
    FSaving: Boolean;
  public
    constructor Create(AStream: TStream; ASaving: Boolean);
    property Saving: Boolean read FSaving;
    { The raw bytes of a fixed-size field or record. }
    procedure Block(var Buf; Size: Integer);
    procedure B(var V: Byte);
    procedure W(var V: Word);
    procedure L(var V: LongWord);
    procedure Q(var V: QWord);
    procedure I(var V: Integer);
    procedure I64(var V: Int64);
    procedure Bool(var V: Boolean);
    procedure Str(var S: string);
    { A length: saves N, or returns the length read (the caller then sets
      its array's length and calls Block for its contents). }
    function Len(N: Integer): Integer;
    procedure Bytes(var A: TBytes);
    { Writes a tag, or reads one and stops if it is not Name. }
    procedure Section(const Name: string);
  end;

implementation

constructor TStateIO.Create(AStream: TStream; ASaving: Boolean);
begin
  inherited Create;
  FStream := AStream;
  FSaving := ASaving;
end;

procedure TStateIO.Block(var Buf; Size: Integer);
begin
  if Size <= 0 then Exit;
  if FSaving then FStream.WriteBuffer(Buf, Size)
  else FStream.ReadBuffer(Buf, Size);
end;

procedure TStateIO.B(var V: Byte); begin Block(V, SizeOf(V)); end;
procedure TStateIO.W(var V: Word); begin Block(V, SizeOf(V)); end;
procedure TStateIO.L(var V: LongWord); begin Block(V, SizeOf(V)); end;
procedure TStateIO.Q(var V: QWord); begin Block(V, SizeOf(V)); end;
procedure TStateIO.I(var V: Integer); begin Block(V, SizeOf(V)); end;
procedure TStateIO.I64(var V: Int64); begin Block(V, SizeOf(V)); end;

procedure TStateIO.Bool(var V: Boolean);
var x: Byte;
begin
  x := Ord(V);
  Block(x, 1);
  V := x <> 0;
end;

function TStateIO.Len(N: Integer): Integer;
begin
  Result := N;
  Block(Result, SizeOf(Result));
  if (Result < 0) or (Result > 64 * 1024 * 1024) then
    raise EStateError.CreateFmt('bad length %d in the state file', [Result]);
end;

procedure TStateIO.Str(var S: string);
var n: Integer;
begin
  n := Len(Length(S));
  if not FSaving then SetLength(S, n);
  if n > 0 then Block(S[1], n);
end;

procedure TStateIO.Bytes(var A: TBytes);
var n: Integer;
begin
  n := Len(Length(A));
  if not FSaving then SetLength(A, n);
  if n > 0 then Block(A[0], n);
end;

procedure TStateIO.Section(const Name: string);
var s: string;
begin
  s := Name;
  Str(s);
  if not FSaving and (s <> Name) then
    raise EStateError.CreateFmt('the state file does not match this lisarun at %s (found %s)', [Name, s]);
end;

end.
