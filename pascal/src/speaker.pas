{ speaker.pas - the Lisa speaker, recorded to a WAV file.

  The speaker is driven by CB2 of the keyboard VIA: LibHW (MACHINE.TEXT,
  Noise) puts the shift register in free-running mode at the T2 rate and
  loads it with $55, $33 or $0F, so CB2 carries a square wave; the volume
  is port B bits 1-3 of the same VIA (0 soft to 7 loud) [C, LibHW]. The
  output is sampled on the E clock and written as 16-bit mono PCM.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit speaker;

{$mode objfpc}{$H+}

interface

uses SysUtils, Classes;

const
  { E clock: the 5.09376 MHz CPU clock / 10 [C, manual]. }  { Hz }
  E_CLOCK_HZ = 509376;
  { The WAV file's sample rate; one sample covers about 23 E clocks. }
  SAMPLE_RATE = 22050;

type
  TSpeaker = class
  private
    { The samples made so far, 16-bit in the host's byte order. }
    FData: TMemoryStream;
    FAcc: Int64;          { sample-rate phase, in E clocks * SAMPLE_RATE }
    FSum: Int64;          { level summed over the E clocks of this sample }
    { E clocks summed into FSum so far. }
    FCount: Integer;
    { The loudest sample yet, for tests and for "was there a sound". }
    FPeak: Integer;
    FLive: Int64;         { first byte not yet taken by TakeLive }
  public
    { False when nothing is recorded to a file: samples are then kept only
      until the live window has taken them. }
    Keep: Boolean;
    { How many samples have been made. }
    Samples: QWord;
    { E clocks with the speaker sounding. }
    SoundTicks: QWord;
    constructor Create;
    destructor Destroy; override;
    { One E clock: Active when the shift register is shifting out, Level
      the CB2 output, Volume 0-7. }
    procedure Tick(Active, Level: Boolean; Volume: Integer);
    { Writes everything kept so far as a WAV file. }
    procedure SaveWav(const Path: string);
    { The samples made since the last call (16-bit mono, SAMPLE_RATE), for
      live playback: Bytes of them at the result, valid until the next
      Tick. Call LiveTaken once they have been copied. }
    function TakeLive(out Bytes: Integer): Pointer;
    procedure LiveTaken;
    property Peak: Integer read FPeak;
  end;

implementation

constructor TSpeaker.Create;
begin
  inherited Create;
  FData := TMemoryStream.Create;
  Keep := True;
end;

{ Everything from FLive to the end has not been played yet. }
function TSpeaker.TakeLive(out Bytes: Integer): Pointer;
begin
  Bytes := FData.Size - FLive;
  Result := PByte(FData.Memory) + FLive;
end;

procedure TSpeaker.LiveTaken;
begin
  { When recording, keep the data and only move the mark; otherwise nothing
    needs it any more, so start again with an empty buffer. }
  if Keep then FLive := FData.Size
  else
  begin
    FData.Clear;
    FLive := 0;
  end;
end;

destructor TSpeaker.Destroy;
begin
  FData.Free;
  inherited Destroy;
end;

{ Add one E clock of speaker level to the sample being built, and finish the
  sample when enough E clocks have gone by. }
procedure TSpeaker.Tick(Active, Level: Boolean; Volume: Integer);
var v: Integer; s: SmallInt;
begin
  { The level is 0 when the speaker is idle, else plus or minus an amplitude
    that grows with the volume (3000 to 24000, well inside 16 bits). }
  v := 0;
  if Active then
  begin
    Inc(SoundTicks);
    { volume 0 is soft, not silent [C, LibHW] }
    v := 3000 * (Volume + 1);
    if not Level then v := -v;
  end;
  { FAcc gains SAMPLE_RATE per E clock and loses E_CLOCK_HZ per sample, which
    gives exactly SAMPLE_RATE samples a second with no rounding drift although
    the two rates do not divide evenly. }
  Inc(FSum, v);
  Inc(FCount);
  Inc(FAcc, SAMPLE_RATE);
  if FAcc >= E_CLOCK_HZ then
  begin
    Dec(FAcc, E_CLOCK_HZ);
    s := SmallInt(FSum div FCount);   { the average: a simple low-pass }
    if Abs(s) > FPeak then FPeak := Abs(s);
    FData.WriteBuffer(s, 2);
    Inc(Samples);
    FSum := 0;
    FCount := 0;
  end;
end;

{ The 44-byte RIFF/WAVE header, then the samples. All the header's numbers are
  little-endian, hence NtoLE. }
procedure TSpeaker.SaveWav(const Path: string);
var f: TFileStream;

  { Append a four-character chunk name, a 32-bit number and a 16-bit number. }
  procedure PutStr(const S: AnsiString);
  begin
    f.WriteBuffer(S[1], Length(S));
  end;

  procedure Put32(V: LongWord);
  begin
    V := NtoLE(V);
    f.WriteBuffer(V, 4);
  end;

  procedure Put16(V: Word);
  begin
    V := NtoLE(V);
    f.WriteBuffer(V, 2);
  end;

begin
  f := TFileStream.Create(Path, fmCreate);
  try
    PutStr('RIFF');
    { The size of all that follows this field: the rest of the header (36
      bytes) and the samples. }
    Put32(36 + FData.Size);
    PutStr('WAVE');
    PutStr('fmt ');
    { The format chunk is 16 bytes long. }
    Put32(16);
    Put16(1);                  { PCM }
    Put16(1);                  { mono }
    Put32(SAMPLE_RATE);
    { Bytes per second, bytes per sample frame (2: mono, 16-bit) and bits per
      sample. }
    Put32(SAMPLE_RATE * 2);
    Put16(2);
    Put16(16);
    { The sample data itself, copied from the start of the buffer. }
    PutStr('data');
    Put32(FData.Size);
    FData.Position := 0;
    f.CopyFrom(FData, FData.Size);
  finally
    f.Free;
  end;
end;

end.
