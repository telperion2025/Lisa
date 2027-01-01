{ sdl2lib.pas - the small part of SDL2 the emulator uses, loaded at run time.

  The library is opened with dynlibs when a window (or, later, audio) is
  asked for, so lisarun builds and runs headless on a machine without SDL2,
  and no SDL2 development package or Pascal headers are needed to build.
  Only the functions below are bound; the records follow SDL2's C layout
  (SDL_events.h, SDL_keyboard.h, SDL_audio.h, SDL 2.0.4 and later).

  Search order: $LISA_SDL2 if set, then the SDL2.framework inside the Mac
  app (Lisa.app/Contents/Frameworks), then the usual names for the host
  (macOS: Homebrew's /opt/homebrew/lib and /usr/local/lib, the framework,
  then the plain name; Linux: libSDL2-2.0.so.0; Windows: SDL2.dll).

  On Gioconda, the Pascal Unix, there is no SDL2 and no shared libraries:
  sdl2gioconda.inc has the same functions, made with Gioconda's own windows
  and sound.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit sdl2lib;

{$mode objfpc}{$H+}{$packrecords c}

interface

uses SysUtils{$ifndef gioconda}, dynlibs{$endif};

const
  { Values from SDL2's own headers; only those used are here. }
  SDL_INIT_TIMER = $00000001;
  SDL_INIT_AUDIO = $00000010;
  SDL_INIT_VIDEO = $00000020;
  SDL_INIT_EVENTS = $00004000;

  SDL_WINDOWPOS_CENTERED = $2FFF0000;
  SDL_WINDOW_SHOWN = $00000004;
  SDL_WINDOW_RESIZABLE = $00000020;
  SDL_WINDOW_ALLOW_HIGHDPI = $00002000;
  SDL_WINDOW_FULLSCREEN_DESKTOP = $00001001;
  SDL_MESSAGEBOX_ERROR = $10;
  SDL_MESSAGEBOX_INFORMATION = $40;

  SDL_RENDERER_ACCELERATED = $00000002;
  SDL_RENDERER_PRESENTVSYNC = $00000004;
  SDL_PIXELFORMAT_ARGB8888 = $16362004;
  SDL_TEXTUREACCESS_STREAMING = 1;

  SDL_QUITEV = $100;
  SDL_WINDOWEVENT = $200;
  SDL_KEYDOWN = $300;
  SDL_KEYUP = $301;
  SDL_MOUSEMOTION = $400;
  SDL_MOUSEBUTTONDOWN = $401;
  SDL_MOUSEBUTTONUP = $402;
  SDL_DROPFILE = $1000;
  SDL_MOUSEWHEEL = $403;
  SDL_BLENDMODE_BLEND = 1;
  KMOD_SHIFT = $0003;

  SDL_WINDOWEVENT_ENTER = 10;
  SDL_WINDOWEVENT_LEAVE = 11;
  SDL_WINDOWEVENT_FOCUS_LOST = 13;

  SDL_DISABLE = 0;
  SDL_ENABLE = 1;

  AUDIO_S16LSB = $8010;

{ SDL2's objects are only passed back to it, so pointers will do. }
type
  PSDL_Window = Pointer;
  PSDL_Renderer = Pointer;
  PSDL_Texture = Pointer;
  TSDL_AudioDeviceID = LongWord;

  { The records must match the C ones byte for byte. }
  TSDL_Rect = record
    x, y, w, h: LongInt;
  end;
  PSDL_Rect = ^TSDL_Rect;

  TSDL_Keysym = record
    scancode: LongInt;
    sym: LongInt;
    modifiers: Word;
    unused: LongWord;
  end;

  TSDL_KeyboardEvent = record
    type_, timestamp, windowID: LongWord;
    state, repeat_, padding2, padding3: Byte;
    keysym: TSDL_Keysym;
  end;

  TSDL_MouseMotionEvent = record
    type_, timestamp, windowID, which, state: LongWord;
    x, y, xrel, yrel: LongInt;
  end;

  TSDL_MouseButtonEvent = record
    type_, timestamp, windowID, which: LongWord;
    button, state, clicks, padding1: Byte;
    x, y: LongInt;
  end;

  TSDL_MouseWheelEvent = record
    type_, timestamp, windowID, which: LongWord;
    x, y: LongInt;
  end;

  TSDL_WindowEvent = record
    type_, timestamp, windowID: LongWord;
    event, padding1, padding2, padding3: Byte;
    data1, data2: LongInt;
  end;

  TSDL_DropEvent = record
    type_, timestamp: LongWord;
    filename: PChar;          { freed with SDL_free }
    windowID: LongWord;
  end;

  { SDL2 fills in one of these; type_ says which part counts. The padding is
    the C union's full size. }
  TSDL_Event = record
    case LongInt of
      0: (type_: LongWord);
      1: (key: TSDL_KeyboardEvent);
      2: (motion: TSDL_MouseMotionEvent);
      3: (button: TSDL_MouseButtonEvent);
      4: (window: TSDL_WindowEvent);
      5: (drop: TSDL_DropEvent);
      7: (wheel: TSDL_MouseWheelEvent);
      6: (padding: array[0..55] of Byte);
  end;

  TSDL_AudioCallback = procedure(userdata: Pointer; stream: PByte; len: LongInt); cdecl;

  TSDL_AudioSpec = record
    freq: LongInt;
    format: Word;
    channels: Byte;
    silence: Byte;
    samples: Word;
    padding: Word;
    size: LongWord;
    callback: TSDL_AudioCallback;
    userdata: Pointer;
  end;

{ Each function is a variable that LoadSDL2 fills in. }
var
  SDL_Init: function(flags: LongWord): LongInt; cdecl;
  SDL_InitSubSystem: function(flags: LongWord): LongInt; cdecl;
  SDL_Quit: procedure; cdecl;
  SDL_GetError: function: PChar; cdecl;
  SDL_SetHint: function(name, value: PChar): LongInt; cdecl;
  SDL_free: procedure(mem: Pointer); cdecl;
  SDL_CreateWindow: function(title: PChar; x, y, w, h: LongInt; flags: LongWord): PSDL_Window; cdecl;
  SDL_DestroyWindow: procedure(window: PSDL_Window); cdecl;
  SDL_SetWindowTitle: procedure(window: PSDL_Window; title: PChar); cdecl;
  SDL_GetWindowSize: procedure(window: PSDL_Window; w, h: PLongInt); cdecl;
  SDL_CreateRenderer: function(window: PSDL_Window; index: LongInt; flags: LongWord): PSDL_Renderer; cdecl;
  SDL_DestroyRenderer: procedure(renderer: PSDL_Renderer); cdecl;
  SDL_GetRendererOutputSize: function(renderer: PSDL_Renderer; w, h: PLongInt): LongInt; cdecl;
  SDL_SetRenderDrawColor: function(renderer: PSDL_Renderer; r, g, b, a: Byte): LongInt; cdecl;
  SDL_RenderClear: function(renderer: PSDL_Renderer): LongInt; cdecl;
  SDL_RenderCopy: function(renderer: PSDL_Renderer; texture: PSDL_Texture; src, dst: PSDL_Rect): LongInt; cdecl;
  SDL_RenderPresent: procedure(renderer: PSDL_Renderer); cdecl;
  SDL_CreateTexture: function(renderer: PSDL_Renderer; format: LongWord; access, w, h: LongInt): PSDL_Texture; cdecl;
  SDL_DestroyTexture: procedure(texture: PSDL_Texture); cdecl;
  SDL_UpdateTexture: function(texture: PSDL_Texture; rect: PSDL_Rect; pixels: Pointer; pitch: LongInt): LongInt; cdecl;
  SDL_PollEvent: function(event: Pointer): LongInt; cdecl;
  SDL_ShowCursor: function(toggle: LongInt): LongInt; cdecl;
  SDL_SetTextureBlendMode: function(texture: PSDL_Texture; mode: LongInt): LongInt; cdecl;
  SDL_SetWindowSize: procedure(window: PSDL_Window; w, h: LongInt); cdecl;
  { Optional: nil in an SDL2 that lacks it (full screen is then refused). }
  SDL_SetWindowFullscreen: function(window: PSDL_Window; flags: LongWord): LongInt; cdecl;
  { Audio, for the speaker (optional: nil when the library lacks them). }
  SDL_OpenAudioDevice: function(device: PChar; iscapture: LongInt; desired, obtained: Pointer;
    allowed_changes: LongInt): TSDL_AudioDeviceID; cdecl;
  SDL_CloseAudioDevice: procedure(dev: TSDL_AudioDeviceID); cdecl;
  SDL_PauseAudioDevice: procedure(dev: TSDL_AudioDeviceID; pause_on: LongInt); cdecl;
  SDL_QueueAudio: function(dev: TSDL_AudioDeviceID; data: Pointer; len: LongWord): LongInt; cdecl;
  SDL_GetQueuedAudioSize: function(dev: TSDL_AudioDeviceID): LongWord; cdecl;
  { The Mac app's menus and first-run message (optional too). }
  SDL_GetClipboardText: function: PChar; cdecl;
  SDL_GetWindowFlags: function(window: PSDL_Window): LongWord; cdecl;
  SDL_ShowSimpleMessageBox: function(flags: LongWord; title, message: PChar; window: PSDL_Window): LongInt; cdecl;

{ Opens SDL2 and binds the functions above. False, with Error set to the
  reason, when the library or a required function is missing. Safe to call
  more than once. }
function LoadSDL2(out Error: string): Boolean;
function SDL2Loaded: Boolean;
{ SDL_GetError as a Pascal string. }
function SDLError: string;
{ A message in a box of its own (before or without the window); False if
  SDL2 cannot show one. }
function ShowMessageBox(const Title, Text: string; IsError: Boolean): Boolean;

implementation

{$ifdef gioconda}
{$I sdl2gioconda.inc}
{$else}

var
  { The open library, or NilHandle. }
  Lib: TLibHandle = NilHandle;

function SDL2Loaded: Boolean;
begin
  Result := Lib <> NilHandle;
end;

function SDLError: string;
begin
  if Assigned(SDL_GetError) then Result := StrPas(SDL_GetError()) else Result := '';
end;

{ Tries each place in turn. }
function OpenLibrary: TLibHandle;
const
{$if defined(darwin)}
  NAMES: array[0..5] of string = ('/opt/homebrew/lib/libSDL2-2.0.0.dylib',
    '/usr/local/lib/libSDL2-2.0.0.dylib', '/opt/local/lib/libSDL2-2.0.0.dylib',
    '/Library/Frameworks/SDL2.framework/SDL2', 'libSDL2-2.0.0.dylib', 'libSDL2.dylib');
{$elseif defined(windows)}
  NAMES: array[0..0] of string = ('SDL2.dll');
{$else}
  NAMES: array[0..1] of string = ('libSDL2-2.0.so.0', 'libSDL2.so');
{$endif}
var i: Integer; s: string;
begin
  s := GetEnvironmentVariable('LISA_SDL2');
  if s <> '' then Exit(LoadLibrary(s));
  {$if defined(darwin)}
  { the app's own copy: …/Lisa.app/Contents/MacOS/lisarun -> ../Frameworks }
  s := ExtractFileDir(ExtractFileDir(ExpandFileName(ParamStr(0)))) +
    '/Frameworks/SDL2.framework/SDL2';
  if FileExists(s) then
  begin
    Result := LoadLibrary(s);
    if Result <> NilHandle then Exit;
  end;
  {$endif}
  for i := 0 to High(NAMES) do
  begin
    Result := LoadLibrary(NAMES[i]);
    if Result <> NilHandle then Exit;
  end;
  Result := NilHandle;
end;

function ShowMessageBox(const Title, Text: string; IsError: Boolean): Boolean;
var err: string; flags: LongWord;
begin
  Result := False;
  if not LoadSDL2(err) or not Assigned(SDL_ShowSimpleMessageBox) then Exit;
  if IsError then flags := SDL_MESSAGEBOX_ERROR else flags := SDL_MESSAGEBOX_INFORMATION;
  Result := SDL_ShowSimpleMessageBox(flags, PChar(Title), PChar(Text), nil) = 0;
end;

{ Every required function must be there, or the library is closed again. }
function LoadSDL2(out Error: string): Boolean;
var missing: string;

  { Looks one function up by name. }
  procedure Bind(var P; const Name: string; Required: Boolean = True);
  begin
    Pointer(P) := GetProcedureAddress(Lib, Name);
    if (Pointer(P) = nil) and Required then missing := missing + ' ' + Name;
  end;

begin
  Error := '';
  { Already loaded. }
  if Lib <> NilHandle then Exit(True);
  Lib := OpenLibrary;
  if Lib = NilHandle then
  begin
    Error := 'SDL2 library not found (install SDL2, e.g. "brew install sdl2" or ' +
      '"apt install libsdl2-2.0-0", or set LISA_SDL2 to its path)';
    Exit(False);
  end;
  missing := '';
  Bind(SDL_Init, 'SDL_Init');
  Bind(SDL_InitSubSystem, 'SDL_InitSubSystem');
  Bind(SDL_Quit, 'SDL_Quit');
  Bind(SDL_GetError, 'SDL_GetError');
  Bind(SDL_SetHint, 'SDL_SetHint');
  Bind(SDL_free, 'SDL_free');
  Bind(SDL_CreateWindow, 'SDL_CreateWindow');
  Bind(SDL_DestroyWindow, 'SDL_DestroyWindow');
  Bind(SDL_SetWindowTitle, 'SDL_SetWindowTitle');
  Bind(SDL_GetWindowSize, 'SDL_GetWindowSize');
  Bind(SDL_CreateRenderer, 'SDL_CreateRenderer');
  Bind(SDL_DestroyRenderer, 'SDL_DestroyRenderer');
  Bind(SDL_GetRendererOutputSize, 'SDL_GetRendererOutputSize');
  Bind(SDL_SetRenderDrawColor, 'SDL_SetRenderDrawColor');
  Bind(SDL_RenderClear, 'SDL_RenderClear');
  Bind(SDL_RenderCopy, 'SDL_RenderCopy');
  Bind(SDL_RenderPresent, 'SDL_RenderPresent');
  Bind(SDL_CreateTexture, 'SDL_CreateTexture');
  Bind(SDL_DestroyTexture, 'SDL_DestroyTexture');
  Bind(SDL_UpdateTexture, 'SDL_UpdateTexture');
  Bind(SDL_PollEvent, 'SDL_PollEvent');
  Bind(SDL_ShowCursor, 'SDL_ShowCursor');
  Bind(SDL_SetTextureBlendMode, 'SDL_SetTextureBlendMode');
  Bind(SDL_SetWindowSize, 'SDL_SetWindowSize');
  Bind(SDL_SetWindowFullscreen, 'SDL_SetWindowFullscreen', False);
  Bind(SDL_OpenAudioDevice, 'SDL_OpenAudioDevice', False);
  Bind(SDL_CloseAudioDevice, 'SDL_CloseAudioDevice', False);
  Bind(SDL_PauseAudioDevice, 'SDL_PauseAudioDevice', False);
  Bind(SDL_QueueAudio, 'SDL_QueueAudio', False);
  Bind(SDL_GetQueuedAudioSize, 'SDL_GetQueuedAudioSize', False);
  Bind(SDL_GetClipboardText, 'SDL_GetClipboardText', False);
  Bind(SDL_GetWindowFlags, 'SDL_GetWindowFlags', False);
  Bind(SDL_ShowSimpleMessageBox, 'SDL_ShowSimpleMessageBox', False);
  if missing <> '' then
  begin
    Error := 'SDL2 library is missing:' + missing;
    UnloadLibrary(Lib);
    Lib := NilHandle;
    Exit(False);
  end;
  Result := True;
end;

{$endif gioconda}

end.
