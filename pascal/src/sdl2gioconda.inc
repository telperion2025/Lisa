{ sdl2gioconda.inc - what the emulator uses of SDL2, made with Gioconda's own
  windows (its unit appwin) and sound (/dev/dsp). Part of sdl2lib.pas.

  There is one window and one renderer. What is copied to the renderer is
  remembered until SDL_RenderPresent, which works out only the lines whose
  dots have changed since the last time and shows only those: a Lisa that
  waits for a key costs next to nothing.

  A Gioconda later than 0.32 tells a program of each key that goes down and
  up, and can hide the pointer; it has WP_NONE, which came with both. 0.32
  only tells it that a key was pressed (again and again while it is held).
  There each press is passed on as the key going down and up, between the
  modifiers that were held: the Lisa takes them one at a time from its
  keyboard's queue, so none is lost, but no key can be held down, and Shift
  alone is never seen.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }

uses cunix, gfx, appwin;

{$if declared(WP_NONE)}{$define GIOCONDA_KEYS}{$endif}

type
  { A texture is a plain array of dots, with a note of which lines changed. }
  TGioTexture = class
    W, H: LongInt;
    Blend: Boolean;
    Dots: array of LongWord;
    Changed: array of Boolean;        { lines, since the last present }
  end;

  { One picture to be shown: the texture, and where in the window. }
  TGioCopy = record
    Tex: TGioTexture;
    X, Y, W, H: LongInt;
  end;

const
  MAXCOPIES = 4;
  { the window's menu: its numbers are the scancodes of the keys that do
    the same, but for the first }
  GM_CLOSE = 1;
  GM_INSERT = 65; GM_EJECT = 66; GM_MENU = 67; GM_POWER = 69;

var
  Loaded: Boolean = False;
  LastError: string = '';
  Win: TAppWindow = nil;
  { What this frame shows, and what the last one did. }
  Copies, Shown: array[0..MAXCOPIES - 1] of TGioCopy;
  NCopies: Integer = 0;
  NShown: Integer = -1;               { -1: draw everything }
  ShownBits: Pointer = nil;
  { Events in SDL's form, waiting to be taken. }
  Queue: array of TSDL_Event;
  QueueHead: Integer = 0;
  { Where the pointer was, for the distance it has moved. }
  PtrX: LongInt = 0;
  PtrY: LongInt = 0;
  {$ifdef GIOCONDA_KEYS}
  Cursor: LongInt = SDL_ENABLE;
  {$endif}
  Dsp: LongInt = -1;
  Unheard: array of Byte;             { what /dev/dsp had no room for }

function SDL2Loaded: Boolean;
begin
  Result := Loaded;
end;

function SDLError: string;
begin
  Result := LastError;
end;

function ShowMessageBox(const Title, Text: string; IsError: Boolean): Boolean;
begin
  Result := False;                    { the caller has written it already }
end;

{ Nothing to start or to end here. }
function gInit(flags: LongWord): LongInt; cdecl;
begin
  Result := 0;
end;

procedure gQuit; cdecl;
begin
end;

function gGetError: PChar; cdecl;
begin
  Result := PChar(LastError);
end;

function gSetHint(name, value: PChar): LongInt; cdecl;
begin
  Result := 1;
end;

procedure gFree(mem: Pointer); cdecl;
begin
  { The only text SDL would free here is the clipboard's, from StrNew. }
  StrDispose(PChar(mem));
end;

{ ---- the window ---- }

{ The window's own menu, for the keys the desktop may keep for itself. }
procedure Menus;
begin
  Win.clearmenus;
  Win.menu('File/Print');
  Win.item('Put Away', GM_CLOSE, 'W');
  Win.menu('Machine');
  Win.item('Disks and Settings (F10)', GM_MENU);
  Win.item('Insert a Disk (F8)', GM_INSERT);
  Win.item('Eject the Disk (F9)', GM_EJECT);
  Win.line;
  Win.item('Power Button (F12)', GM_POWER);
end;

{ The one window; the emulator never asks for a second. }
function gCreateWindow(title: PChar; x, y, w, h: LongInt; flags: LongWord): PSDL_Window; cdecl;
begin
  if Win <> nil then
  begin
    LastError := 'there is a window already';
    Exit(nil);
  end;
  { it ends the program with a message when there is no desktop }
  Win := TAppWindow.create(StrPas(title), w, h);
  Win.smallest(240, 180);
  {$ifdef GIOCONDA_KEYS}
  Win.allkeys;
  {$endif}
  Menus;
  NShown := -1;
  Result := Win;
end;

procedure gDestroyWindow(window: PSDL_Window); cdecl;
begin
  FreeAndNil(Win);
end;

procedure gSetWindowTitle(window: PSDL_Window; title: PChar); cdecl;
begin
  Win.title(StrPas(title));
end;

procedure gGetWindowSize(window: PSDL_Window; w, h: PLongInt); cdecl;
begin
  w^ := Win.width;
  h^ := Win.height;
end;

procedure gSetWindowSize(window: PSDL_Window; w, h: LongInt); cdecl;
begin
  Win.size(w, h);
end;

function gShowCursor(toggle: LongInt): LongInt; cdecl;
begin
  {$ifdef GIOCONDA_KEYS}
  { the emulator says it with every frame }
  if (Win <> nil) and (toggle <> Cursor) then
  begin
    Cursor := toggle;
    if toggle = SDL_DISABLE then Win.pointer(WP_NONE) else Win.pointer(WP_ARROW);
  end;
  Result := Cursor;
  {$else}
  Result := SDL_ENABLE;               { Gioconda 0.32 cannot hide its pointer }
  {$endif}
end;

{ ---- drawing ---- }

{ The window is its own renderer. }
function gCreateRenderer(window: PSDL_Window; index: LongInt; flags: LongWord): PSDL_Renderer; cdecl;
begin
  Result := window;
end;

procedure gDestroyRenderer(renderer: PSDL_Renderer); cdecl;
begin
end;

function gGetRendererOutputSize(renderer: PSDL_Renderer; w, h: PLongInt): LongInt; cdecl;
begin
  gGetWindowSize(renderer, w, h);
  Result := 0;
end;

function gSetRenderDrawColor(renderer: PSDL_Renderer; r, g, b, a: Byte): LongInt; cdecl;
begin
  Result := 0;                        { the emulator only ever clears to black }
end;

function gRenderClear(renderer: PSDL_Renderer): LongInt; cdecl;
begin
  { A new frame starts with nothing in it. }
  NCopies := 0;
  Result := 0;
end;

function gCreateTexture(renderer: PSDL_Renderer; format: LongWord; access, w, h: LongInt): PSDL_Texture; cdecl;
var t: TGioTexture;
begin
  t := TGioTexture.Create;
  t.W := w; t.H := h;
  SetLength(t.Dots, w * h);
  SetLength(t.Changed, h);
  Result := t;
end;

procedure gDestroyTexture(texture: PSDL_Texture); cdecl;
begin
  TGioTexture(texture).Free;
  NCopies := 0;
  NShown := -1;
end;

{ Only the menu's texture is blended. }
function gSetTextureBlendMode(texture: PSDL_Texture; mode: LongInt): LongInt; cdecl;
begin
  TGioTexture(texture).Blend := mode = SDL_BLENDMODE_BLEND;
  Result := 0;
end;

{ Takes the new dots line by line, and marks the lines that differ. }
function gUpdateTexture(texture: PSDL_Texture; rect: PSDL_Rect; pixels: Pointer; pitch: LongInt): LongInt; cdecl;
var t: TGioTexture; y: LongInt; p: PByte;
begin
  t := TGioTexture(texture);
  p := pixels;
  for y := 0 to t.H - 1 do
  begin
    if CompareDWord(p^, t.Dots[y * t.W], t.W) <> 0 then
    begin
      Move(p^, t.Dots[y * t.W], t.W * 4);
      t.Changed[y] := True;
    end;
    Inc(p, pitch);
  end;
  Result := 0;
end;

function gRenderCopy(renderer: PSDL_Renderer; texture: PSDL_Texture; src, dst: PSDL_Rect): LongInt; cdecl;
begin
  { Noted now, drawn in gRenderPresent. }
  if NCopies = MAXCOPIES then Exit(-1);
  with Copies[NCopies] do
  begin
    Tex := TGioTexture(texture);
    X := dst^.x; Y := dst^.y; W := dst^.w; H := dst^.h;
  end;
  Inc(NCopies);
  Result := 0;
end;

{ Where in Size dots (Len of them on the screen) the I-th lies: the dot, and
  how much of the next one there is in it, of 256. }
procedure Sample(I, Len, Size: LongInt; out At, Part: LongInt); inline;
var p: Int64;
begin
  { The middle of dot I, in 1/256 of a source dot. }
  p := (Int64(2 * I + 1) * Size * 128) div Len - 128;
  if p < 0 then p := 0;
  At := p shr 8;
  Part := p and 255;
  if At >= Size - 1 then begin At := Size - 1; Part := 0; end;
end;

{ A and B mixed, Part of 256 from B, two colours at a time. }
function Mix(A, B: LongWord; Part: LongInt): LongWord; inline;
var r: LongWord;
begin
  if A = B then Exit(A);
  r := ((A and $FF00FF) * LongWord(256 - Part) + (B and $FF00FF) * LongWord(Part)) shr 8 and $FF00FF;
  Result := r or (((A shr 8 and $FF00FF) * LongWord(256 - Part) + (B shr 8 and $FF00FF) * LongWord(Part)) and $FF00FF00);
end;

{ Draws the line Y of the window from one copy. }
procedure DrawLine(const C: TGioCopy; Y: LongInt);
var
  t: TGioTexture;
  a, b, d: PLongWord;
  i, at, part, ax, px, n, alpha: LongInt;
  v: LongWord;
begin
  t := C.Tex;
  { Which line of the texture, and how much of the next one. }
  Sample(Y - C.Y, C.H, t.H, at, part);
  a := @t.Dots[at * t.W];
  if part > 0 then b := a + t.W else b := a;
  d := Win.dots.bits + Y * Win.width;
  if (C.X >= 0) and (C.X + C.W <= Win.width) and (C.W = t.W) and not t.Blend then
  begin
    { as wide as it is: the usual case, a window that was not resized }
    Inc(d, C.X);
    if part = 0 then Move(a^, d^, C.W * 4)
    else for i := 0 to C.W - 1 do d[i] := Mix(a[i], b[i], part);
    Exit;
  end;
  { The general case: between dots across as well, and see-through where the
    texture is blended. }
  for i := 0 to C.W - 1 do
  begin
    n := C.X + i;
    if (n < 0) or (n >= Win.width) then Continue;
    Sample(i, C.W, t.W, ax, px);
    if px = 0 then v := Mix(a[ax], b[ax], part)
    else v := Mix(Mix(a[ax], a[ax + 1], px), Mix(b[ax], b[ax + 1], px), part);
    if t.Blend then
    begin
      alpha := v shr 24;
      if alpha = 0 then Continue;
      Inc(alpha, alpha shr 7);
      v := Mix(d[n], v, alpha);
    end;
    d[n] := v and $FFFFFF;
  end;
end;

procedure gRenderPresent(renderer: PSDL_Renderer); cdecl;
var
  all, dirty: Boolean;
  y, i, at, part, top, bottom: LongInt;
begin
  { Everything is drawn again if a picture moved or the window's dots did. }
  all := (NCopies <> NShown) or (ShownBits <> Pointer(Win.dots.bits));
  if not all then
    for i := 0 to NCopies - 1 do
      if CompareByte(Copies[i], Shown[i], SizeOf(TGioCopy)) <> 0 then all := True;
  top := -1; bottom := 0;
  for y := 0 to Win.height - 1 do
  begin
    dirty := all;
    { Otherwise only the lines whose source has changed. }
    if not dirty then
      for i := 0 to NCopies - 1 do
        if (y >= Copies[i].Y) and (y < Copies[i].Y + Copies[i].H) then
        begin
          Sample(y - Copies[i].Y, Copies[i].H, Copies[i].Tex.H, at, part);
          if Copies[i].Tex.Changed[at] or ((part > 0) and Copies[i].Tex.Changed[at + 1]) then dirty := True;
        end;
    if not dirty then Continue;
    FillDWord(Win.dots.bits[y * Win.width], Win.width, 0);
    for i := 0 to NCopies - 1 do
      if (y >= Copies[i].Y) and (y < Copies[i].Y + Copies[i].H) then DrawLine(Copies[i], y);
    if top < 0 then top := y;
    bottom := y + 1;
  end;
  { The changes have been shown. }
  for i := 0 to NCopies - 1 do
    FillByte(Copies[i].Tex.Changed[0], Copies[i].Tex.H, 0);
  if top >= 0 then Win.show(gfx.rect(0, top, Win.width, bottom));
  Shown := Copies;
  NShown := NCopies;
  ShownBits := Win.dots.bits;
end;

{ ---- what the person does ---- }

{ Puts an event at the end of the queue. }
procedure Post(const E: TSDL_Event);
begin
  SetLength(Queue, Length(Queue) + 1);
  Queue[High(Queue)] := E;
end;

{ A key event as SDL would make it. }
procedure PostKey(Scancode, Mods: LongInt; Down: Boolean; Again: Boolean = False);
var e: TSDL_Event;
begin
  FillChar(e, SizeOf(e), 0);
  if Down then e.type_ := SDL_KEYDOWN else e.type_ := SDL_KEYUP;
  e.key.state := Ord(Down);
  e.key.repeat_ := Ord(Again);
  e.key.keysym.scancode := Scancode;
  e.key.keysym.modifiers := Mods;
  Post(e);
end;

procedure PressKey(Scancode, Mods: LongInt);
{ the key between its modifiers: Gioconda's Alt, which its desktop has for
  an Apple key, is the Lisa's Apple key, and so is Ctrl }
const
  { Modifier bits, and the scancodes of the keys that make them. }
  WHICH: array[0..3] of LongInt = (MOD_SHIFT, MOD_CTRL, MOD_OPTION, MOD_APPLE);
  KEYS: array[0..3] of LongInt = (225, 224, 226, 227);
var i, sdl: LongInt;
begin
  { Caps Lock is Gioconda's: the Lisa never hears of it, but of a Shift }
  if (Mods and MOD_CAPS <> 0) and (Scancode >= 4) and (Scancode <= 29) then Mods := Mods xor MOD_SHIFT;
  if Mods and MOD_SHIFT <> 0 then sdl := KMOD_SHIFT else sdl := 0;
  for i := 0 to 3 do
    if Mods and WHICH[i] <> 0 then PostKey(KEYS[i], sdl, True);
  PostKey(Scancode, sdl, True);
  PostKey(Scancode, sdl, False);
  for i := 3 downto 0 do
    if Mods and WHICH[i] <> 0 then PostKey(KEYS[i], sdl, False);
end;

{$ifdef GIOCONDA_KEYS}
procedure KeyMoved(Code, Mods: LongInt; Down, Again: Boolean);
{ a key goes down or up, by itself; Caps Lock too, as SDL2 has it }
var sdl: LongInt;
begin
  if Mods and MOD_SHIFT <> 0 then sdl := KMOD_SHIFT else sdl := 0;
  { the left Alt is where the Apple key was }
  if Code = 226 then Code := 227;
  PostKey(Code, sdl, Down, Again);
end;
{$endif}

procedure PostMotion(X, Y: LongInt);
var e: TSDL_Event;
begin
  if (X = PtrX) and (Y = PtrY) then Exit;
  FillChar(e, SizeOf(e), 0);
  e.type_ := SDL_MOUSEMOTION;
  e.motion.x := X; e.motion.y := Y;
  e.motion.xrel := X - PtrX; e.motion.yrel := Y - PtrY;
  PtrX := X; PtrY := Y;
  Post(e);
end;

procedure PostButton(X, Y: LongInt; Down: Boolean);
var e: TSDL_Event;
begin
  FillChar(e, SizeOf(e), 0);
  if Down then e.type_ := SDL_MOUSEBUTTONDOWN else e.type_ := SDL_MOUSEBUTTONUP;
  e.button.button := 1;
  e.button.state := Ord(Down);
  e.button.x := X; e.button.y := Y;
  Post(e);
end;

procedure PostWindow(What: Byte);
var e: TSDL_Event;
begin
  FillChar(e, SizeOf(e), 0);
  e.type_ := SDL_WINDOWEVENT;
  e.window.event := What;
  Post(e);
end;

procedure PostQuit;
var e: TSDL_Event;
begin
  FillChar(e, SizeOf(e), 0);
  e.type_ := SDL_QUITEV;
  Post(e);
end;

{ One of Gioconda's events becomes one or more of SDL's. }
procedure Translate(const G: TWinEvent);
var e: TSDL_Event;
begin
  case G.kind of
    WE_DOWN, WE_UP:
      begin
        PostMotion(G.x, G.y);
        PostButton(G.x, G.y, G.kind = WE_DOWN);
      end;
    WE_MOVE: PostMotion(G.x, G.y);
    WE_LEAVE: PostWindow(SDL_WINDOWEVENT_LEAVE);
    WE_WHEEL:
      begin
        FillChar(e, SizeOf(e), 0);
        e.type_ := SDL_MOUSEWHEEL;
        e.wheel.y := G.a;
        Post(e);
      end;
    {$ifdef GIOCONDA_KEYS}
    WE_KEYDOWN: KeyMoved(G.code, G.mods, True, G.a = 1);
    WE_KEYUP: KeyMoved(G.code, G.mods, False, False);
    {$else}
    WE_KEY: PressKey(G.code, G.mods);
    {$endif}
    WE_MENU:
      if G.a = GM_CLOSE then PostQuit
      else PressKey(G.a, 0);
    WE_CLOSE: PostQuit;
    WE_FRONT: if G.a = 0 then PostWindow(SDL_WINDOWEVENT_FOCUS_LOST);
  end;
end;

{ From the queue if there is something in it; otherwise ask the window for
  more, without waiting. }
function gPollEvent(event: Pointer): LongInt; cdecl;
var g: TWinEvent;
begin
  if QueueHead >= Length(Queue) then
  begin
    SetLength(Queue, 0);
    QueueHead := 0;
    if Win = nil then Exit(0);
    while (Length(Queue) = 0) and Win.next(g, 0) do Translate(g);
    if Length(Queue) = 0 then Exit(0);
  end;
  TSDL_Event(event^) := Queue[QueueHead];
  Inc(QueueHead);
  Result := 1;
end;

function gGetClipboardText: PChar; cdecl;
begin
  Result := StrNew(PChar(clipboard));
end;

{ ---- sound ---- }

{ /dev/dsp set to signed 16-bit samples at the asked rate; it is not to wait
  when it is full. }
function gOpenAudioDevice(device: PChar; iscapture: LongInt; desired, obtained: Pointer;
  allowed_changes: LongInt): TSDL_AudioDeviceID; cdecl;
type PSpec = ^TSDL_AudioSpec;
var format, channels, rate: LongInt;
begin
  Result := 0;
  { not with Gioconda's unit sounds, which 0.32 has only as source }
  format := AFMT_S16_LE;
  channels := PSpec(desired)^.channels;
  rate := PSpec(desired)^.freq;
  Dsp := fdopen('/dev/dsp', O_WRONLY or O_NONBLOCK);
  if (Dsp < 0) or (ioctl(Dsp, SNDCTL_DSP_SETFMT, @format) < 0) or
     (ioctl(Dsp, SNDCTL_DSP_CHANNELS, @channels) < 0) or (ioctl(Dsp, SNDCTL_DSP_SPEED, @rate) < 0) then
  begin
    LastError := '/dev/dsp: ' + strerror(errno);
    if Dsp >= 0 then fdclose(Dsp);
    Dsp := -1;
    Exit;
  end;
  { The device number is always 1. }
  if obtained <> nil then PSpec(obtained)^ := PSpec(desired)^;
  Result := 1;
end;

procedure gCloseAudioDevice(dev: TSDL_AudioDeviceID); cdecl;
begin
  if Dsp >= 0 then fdclose(Dsp);
  Dsp := -1;
end;

procedure gPauseAudioDevice(dev: TSDL_AudioDeviceID; pause_on: LongInt); cdecl;
begin
end;

{ Gives /dev/dsp as much as it takes now. }
procedure Drain;
var n: LongInt;
begin
  if (Dsp < 0) or (Length(Unheard) = 0) then Exit;
  n := fdwrite(Dsp, Unheard[0], Length(Unheard));
  if n > 0 then Delete(Unheard, 0, n);
end;

function gQueueAudio(dev: TSDL_AudioDeviceID; data: Pointer; len: LongWord): LongInt; cdecl;
var n: LongInt;
begin
  n := Length(Unheard);
  SetLength(Unheard, n + LongInt(len));
  Move(data^, Unheard[n], len);
  Drain;
  Result := 0;
end;

{ What has not been heard yet: ours, and what the device still holds. }
function gGetQueuedAudioSize(dev: TSDL_AudioDeviceID): LongWord; cdecl;
var n: LongInt;
begin
  Drain;
  n := 0;
  if (Dsp < 0) or (ioctl(Dsp, SNDCTL_DSP_GETODELAY, @n) < 0) then n := 0;
  Result := Length(Unheard) + n;
end;

function LoadSDL2(out Error: string): Boolean;
begin
  Error := '';
  Result := True;
  if Loaded then Exit;
  Loaded := True;
  { Point SDL's names at the functions above. }
  SDL_Init := @gInit;
  SDL_InitSubSystem := @gInit;
  SDL_Quit := @gQuit;
  SDL_GetError := @gGetError;
  SDL_SetHint := @gSetHint;
  SDL_free := @gFree;
  SDL_CreateWindow := @gCreateWindow;
  SDL_DestroyWindow := @gDestroyWindow;
  SDL_SetWindowTitle := @gSetWindowTitle;
  SDL_GetWindowSize := @gGetWindowSize;
  SDL_SetWindowSize := @gSetWindowSize;
  SDL_CreateRenderer := @gCreateRenderer;
  SDL_DestroyRenderer := @gDestroyRenderer;
  SDL_GetRendererOutputSize := @gGetRendererOutputSize;
  SDL_SetRenderDrawColor := @gSetRenderDrawColor;
  SDL_RenderClear := @gRenderClear;
  SDL_RenderCopy := @gRenderCopy;
  SDL_RenderPresent := @gRenderPresent;
  SDL_CreateTexture := @gCreateTexture;
  SDL_DestroyTexture := @gDestroyTexture;
  SDL_UpdateTexture := @gUpdateTexture;
  SDL_PollEvent := @gPollEvent;
  SDL_ShowCursor := @gShowCursor;
  SDL_SetTextureBlendMode := @gSetTextureBlendMode;
  SDL_OpenAudioDevice := @gOpenAudioDevice;
  SDL_CloseAudioDevice := @gCloseAudioDevice;
  SDL_PauseAudioDevice := @gPauseAudioDevice;
  SDL_QueueAudio := @gQueueAudio;
  SDL_GetQueuedAudioSize := @gGetQueuedAudioSize;
  SDL_GetClipboardText := @gGetClipboardText;
  { No full screen, window flags or message box: these stay nil, and the
    emulator does without. }
end;
