{ display.pas - the live window: the Lisa's screen, keyboard and mouse
  through SDL2 (sdl2lib.pas, loaded at run time).

  Screen. The 720x364 frame buffer is read from physical memory at the
  video latch's page, as SaveScreen does, and drawn about 60 times a
  second of host time. The Lisa's dots are taller than wide: the screen is
  4:3 with a 2:3 dot aspect [C, docs/research/hardware-notes.md], so the
  image is drawn 720x546 (x1.5 vertically) at scale 1, letterboxed to keep
  that shape when the window is resized, with linear filtering to even out
  the 1.5x line scaling.

  Keyboard. Host keys go to the COPS as Lisa keycodes, by position, from
  the Final US layout (LISA_OS/LIBHW/libhw-LEGENDS.TEXT: the Primary table
  from $40, the numeric pad from $20) [C]. Option is either Alt key
  (left $7C, right $4E), Command ($7F) is the Mac Command key or Ctrl,
  Shift $7E, Caps Lock $7D. The host's arrow keys are the pad's arrow keys
  (Left $22, Right $23, Up $27, Down $2B). Host key repeat is ignored (the
  OS repeats keys itself); keys held when the window loses focus are let
  go. F12 presses the Lisa's power button.

  Mouse. The cursor follows the host pointer: each frame the cursor's
  location as the OS (or the boot ROM, or the Mac under MacWorks) keeps it (osmouse.pas) is compared
  with the pointer and a small relative move is sent, the way the input
  script's mouseto works, so the software's mouse scaling does not matter.
  While neither location is known (the OS loading), the pointer's own
  motion is passed on, scaled to Lisa dots.
  Any host button is the Lisa's one button. The host pointer is hidden over
  the window; the Lisa draws its own.

  Sound. With Sound set, the speaker's samples (speaker.pas) are queued to
  the host's audio each frame. They are made in emulated time, so they
  play at the right pitch with --speed lisa; faster than real time (turbo)
  the queue fills and the excess is dropped.

  Menu (winmenu.pas, docs/settings.md). F10 or the right mouse button
  opens the window's own menu over the screen: the disks and the
  settings; F8 inserts a disk (its file browser), F9 ejects one (a Lisa
  1 Twiggy's button; the Sony drive, which has no button, has its disk
  pulled out on a second press), and an image dropped on the window goes
  in the drive. While the menu is open the keyboard and mouse go to it.
  The title shows the disks in the drives, "[disk busy]" while the
  controller reads or writes, and a message from a key or a drop for a
  few seconds. When the OS turns the power off and KeepOpenWhenOff is
  set, the window stays, with the menu, until Start up again (or F12) or
  Quit.

  Closing the window presses the power button, so the OS can shut down
  cleanly, and lets the shutdown run at full speed (a moment, not a real
  Lisa's 10-20 s); closing it again ends the run at once, leaving any hard
  disk marked as in use (the OS then asks to check it at the next start).

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit display;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

uses SysUtils, Math, machine, inputscript, osmouse, sdl2lib, speaker, videoframe, settings,
  winmenu, sonydisk, cops;

const
  FRAME_MS = 16;            { host time between screen updates }
  SLICE_STEPS = 5000;       { steps run between checks of the host clock }
  MOUSE_STEP = 24;          { largest tracking move per frame, mouse units }
  MOUSE_FIFO_MAX = 6;       { COPS bytes waiting before another move is held }

type
  TLisaWindow = class(TRunHost)
  private
    FScrW, FScrH, FAspH: Integer;
    FSquare: Boolean;               { the machine's dots are square (Mac XL) }
    FMenuTex: PSDL_Texture;
    FTitleAt: QWord;
    FTitleShown: string;
    FIoCount: QWord;                { floppy sectors moved, at the last title }
    FBusyUntil: QWord;
    FNoteShown: string;
    FNoteUntil: QWord;
    FSoundBuf: array of SmallInt;
    FPullArmed: QWord;
    FFullScreen: Boolean;
    FToast: string;                 { a notice over the running Lisa }
    FToastErr: Boolean;
    FToastUntil: QWord;
    FToastDrawn: string;            { what the menu texture holds now }
    procedure Toast(const S: string; Ms: Integer; IsError: Boolean = False);
    procedure StartTip(M: TLisaMachine);
    procedure ToggleFullScreen;
    procedure UpdateTitle(M: TLisaMachine);
    procedure MenuKey(M: TLisaMachine; Scancode, Modifiers: Integer);
    procedure MenuPoint(X, Y: Integer; out MX, MY: Integer);
    procedure LiveSetting(const Key: string);
    procedure StartUpAgain;
    procedure QuitNow;
    procedure DropFile(M: TLisaMachine; const Path: string);
    procedure MakeMenuTexture;
  private
    FWin: PSDL_Window;
    FRen: PSDL_Renderer;
    FTex: PSDL_Texture;
    FPixels: array of LongWord;
    FLastFrame: QWord;
    FQuit: Boolean;
    FCloseCount: Integer;
    FMouse: TOsMouse;
    FMouseFound: Boolean;
    FTracking: Boolean;             { the cursor's location is known }
    FLastFind: QWord;
    FInside: Boolean;
    FPtrX, FPtrY: Integer;          { host pointer, window coordinates }
    FRelX, FRelY: Double;           { relative motion not yet sent }
    FHeld: array[0..511] of Boolean; { host scancodes down, sent as keys }
    FTitle: string;
    FAudio: TSDL_AudioDeviceID;
    procedure PlaySound(M: TLisaMachine);
    procedure Dest(out R: TSDL_Rect; W, H: Integer);
    procedure KeyEvent(M: TLisaMachine; Scancode: Integer; Down: Boolean);
    procedure ReleaseKeys(M: TLisaMachine);
    procedure TrackMouse(M: TLisaMachine);
    procedure Close(M: TLisaMachine);
  public
    { Scale of the window at start (1 = 720x546). }
    Scale: Integer;
    Frames: QWord;
    { The boot ROM's cursor location is known (ROM H only); otherwise the
      pointer's motion is passed on while the ROM runs. }
    RomMouse: Boolean;
    { Play the speaker (M.Bus.IO.Speaker) through the host's sound. }
    Sound: Boolean;
    { Sound queued beyond this is dropped: the emulation is running faster
      than real time (turbo). }
    MaxQueueMs: Integer;
    { The window's menu (winmenu.pas): disks and settings. Made by Open. }
    Menu: TWinMenu;
    { The settings the Lisa runs with, and the file they are saved to;
      set before Open (nil: the menu has no Settings to save). }
    Cfg: TLisaSettings;
    SettingsPath: string;
    RomDir: string;
    { Host sound volume, 0-100. }
    Volume: Integer;
    { After the OS turns the power off, keep the window open with the menu
      (Start up again, Quit) rather than ending the run. }
    KeepOpenWhenOff: Boolean;
    { Start up again was chosen: lisarun starts itself again. }
    RestartRequested: Boolean;
    { The machine, for the menu's callbacks. }
    Machine: TLisaMachine;
    { A model name for the title ('Lisa 2/10'). }
    ModelName: string;
    { Errors to show in the menu as it opens (bad settings lines). }
    StartupErrors: string;
    constructor Create;
    destructor Destroy; override;
    { The screen's shape (TLisaIO ScreenW/H), set before Open: the Lisa's
      720x364 by default, drawn 720x546 (2:3 dots, x1.5 vertically); the
      Mac XL Screen Kit's 608x431 with square dots. }
    procedure SetScreen(W, H: Integer; Square: Boolean);
    { Opens SDL2 and the window; False, with Error set, if it cannot. }
    function Open(out Error: string): Boolean;
    { Handles host events and, if a frame is due (or Force), redraws. }
    procedure Update(M: TLisaMachine; Force: Boolean = False);
    { Runs N steps in slices, keeping the window live. }
    function RunSteps(M: TLisaMachine; N: QWord): QWord; override;
    function Quit: Boolean; override;
  end;

{ Lisa keycode for an SDL scancode, or -1. }
function LisaKeyCode(Scancode: Integer): Integer;

implementation

const
  SC_F12 = 69;
  SC_F8 = 65; SC_F9 = 66; SC_F10 = 67; SC_F11 = 68;
  SDL_WINDOW_FULLSCREEN_DESKTOP = $1001;
  SC_ESCAPE = 41;
  SDL_BUTTON_RIGHT = 3;

function LisaKeyCode(Scancode: Integer): Integer;
const
  { SDL scancodes 4-29 (A-Z) [C, LEGENDS Primary table: keycode $40 + index
    of the letter in "-=\?p??? ?0??/1?? 90uijk[] ml;' ,.o e6785rty `fghvcbn
    a2341qsw ?zxd????"] }
  LETTERS: array[0..25] of Byte = (
    $70, $6E, $6D, $7B, $60, $69, $6A, $6B, $53, $54, $55, $59, $58,   { a-m }
    $6F, $5F, $44, $75, $65, $76, $66, $52, $6C, $77, $7A, $67, $79);  { n-z }
  { 30-39: 1-9, 0 }
  DIGITS: array[0..9] of Byte = ($74, $71, $72, $73, $64, $61, $62, $63, $50, $51);
begin
  case Scancode of
    4..29: Result := LETTERS[Scancode - 4];
    30..39: Result := DIGITS[Scancode - 30];
    40: Result := $48;          { Return }
    42: Result := $45;          { Backspace }
    43: Result := $78;          { Tab }
    44: Result := $5C;          { Space }
    45: Result := $40;          { - }
    46: Result := $41;          { = }
    47: Result := $56;          { [ }
    48: Result := $57;          { ] }
    49, 50: Result := $42;      { \ (and the non-US # key) }
    51: Result := $5A;          { ; }
    52: Result := $5B;          { ' }
    53: Result := $68;          { ` }
    54: Result := $5D;          { , }
    55: Result := $5E;          { . }
    56: Result := $4C;          { / }
    57: Result := $7D;          { Caps Lock }
    79: Result := $23;          { Right arrow: pad Right }
    80: Result := $22;          { Left }
    81: Result := $2B;          { Down }
    82: Result := $27;          { Up }
    83: Result := $20;          { Num Lock / Clear: pad Clear }
    84: Result := $27;          { pad / }
    85: Result := $23;          { pad * }
    86: Result := $21;          { pad - }
    87: Result := $22;          { pad + }
    88: Result := $2F;          { pad Enter }
    89: Result := $4D;          { pad 1 }
    90: Result := $2D;          { pad 2 }
    91: Result := $2E;          { pad 3 }
    92: Result := $28;          { pad 4 }
    93: Result := $29;          { pad 5 }
    94: Result := $2A;          { pad 6 }
    95: Result := $24;          { pad 7 }
    96: Result := $25;          { pad 8 }
    97: Result := $26;          { pad 9 }
    98: Result := $49;          { pad 0 }
    99: Result := $2C;          { pad . }
    100: Result := $42;         { the ISO key beside left Shift: \ }
    133: Result := $2B;         { pad , }
    156: Result := $20;         { Clear }
    158: Result := $46;         { Return on the pad side (SDL "Return2"): Enter }
    224, 228: Result := $7F;    { Ctrl: Command }
    225, 229: Result := $7E;    { Shift }
    226: Result := $7C;         { left Alt: Option }
    230: Result := $4E;         { right Alt: right Option }
    227, 231: Result := $7F;    { GUI (Mac Command): Command }
  else
    Result := -1;
  end;
end;

constructor TLisaWindow.Create;
begin
  inherited Create;
  Scale := 1;
  RomMouse := True;
  MaxQueueMs := 150;
  Volume := 100;
  ModelName := 'Lisa';
  SetScreen(720, 364, False);
  FMouse := TOsMouse.Create;
  FTitle := 'Lisa';
end;

procedure TLisaWindow.SetScreen(W, H: Integer; Square: Boolean);
begin
  FScrW := W; FScrH := H;
  FSquare := Square;
  if Square or ((Cfg <> nil) and (Cfg['pixels'] = 'square')) then FAspH := H else FAspH := H * 3 div 2;
  SetLength(FPixels, W * H);
end;

procedure TLisaWindow.MakeMenuTexture;
begin
  if FMenuTex <> nil then SDL_DestroyTexture(FMenuTex);
  FMenuTex := SDL_CreateTexture(FRen, SDL_PIXELFORMAT_ARGB8888, SDL_TEXTUREACCESS_STREAMING,
    FScrW, FAspH);
  if FMenuTex <> nil then SDL_SetTextureBlendMode(FMenuTex, SDL_BLENDMODE_BLEND);
  if Menu <> nil then Menu.Resize(FScrW, FAspH);
end;

destructor TLisaWindow.Destroy;
begin
  if FAudio <> 0 then SDL_CloseAudioDevice(FAudio);
  if FMenuTex <> nil then SDL_DestroyTexture(FMenuTex);
  Menu.Free;
  if FTex <> nil then SDL_DestroyTexture(FTex);
  if FRen <> nil then SDL_DestroyRenderer(FRen);
  if FWin <> nil then SDL_DestroyWindow(FWin);
  if SDL2Loaded and (FWin <> nil) then SDL_Quit;
  FMouse.Free;
  inherited Destroy;
end;

function TLisaWindow.Open(out Error: string): Boolean;
var spec, got: TSDL_AudioSpec;
begin
  Result := False;
  if not LoadSDL2(Error) then Exit;
  { Cocoa and some GL drivers raise floating-point exceptions that FPC
    would otherwise trap. }
  SetExceptionMask([exInvalidOp, exDenormalized, exZeroDivide, exOverflow,
    exUnderflow, exPrecision]);
  if SDL_Init(SDL_INIT_VIDEO or SDL_INIT_EVENTS) <> 0 then
  begin
    Error := 'SDL_Init: ' + SDLError;
    Exit;
  end;
  SDL_SetHint('SDL_RENDER_SCALE_QUALITY', 'linear');
  SDL_SetHint('SDL_MOUSE_FOCUS_CLICKTHROUGH', '1');
  if Scale < 1 then Scale := 1;
  FWin := SDL_CreateWindow(PChar(FTitle), SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED,
    FScrW * Scale, FAspH * Scale,
    SDL_WINDOW_SHOWN or SDL_WINDOW_RESIZABLE or SDL_WINDOW_ALLOW_HIGHDPI);
  if FWin = nil then
  begin
    Error := 'SDL_CreateWindow: ' + SDLError;
    Exit;
  end;
  FRen := SDL_CreateRenderer(FWin, -1, 0);
  if FRen = nil then
  begin
    Error := 'SDL_CreateRenderer: ' + SDLError;
    Exit;
  end;
  FTex := SDL_CreateTexture(FRen, SDL_PIXELFORMAT_ARGB8888, SDL_TEXTUREACCESS_STREAMING,
    FScrW, FScrH);
  if FTex = nil then
  begin
    Error := 'SDL_CreateTexture: ' + SDLError;
    Exit;
  end;
  SDL_ShowCursor(SDL_DISABLE);
  Menu := TWinMenu.Create(FScrW, FAspH);
  Menu.M := Machine;
  if Cfg = nil then Cfg := TLisaSettings.Create;
  Menu.Cfg := Cfg;
  Menu.SettingsPath := SettingsPath;
  Menu.RomDir := RomDir;
  Menu.OnLive := @LiveSetting;
  Menu.OnStartUp := @StartUpAgain;
  Menu.OnQuit := @QuitNow;
  Menu.OnFullScreen := @ToggleFullScreen;
  MakeMenuTexture;
  if StartupErrors <> '' then
  begin
    Menu.Show(mpSettings);
    Menu.Note(Trim(StartupErrors), True);
    SDL_ShowCursor(SDL_ENABLE);
  end;
  if Sound then
  begin
    if not Assigned(SDL_OpenAudioDevice) or not Assigned(SDL_QueueAudio) or
       (SDL_InitSubSystem(SDL_INIT_AUDIO) <> 0) then
      WriteLn(StdErr, 'window: no sound: ', SDLError)
    else
    begin
      FillChar(spec, SizeOf(spec), 0);
      spec.freq := SAMPLE_RATE;
      spec.format := AUDIO_S16LSB;
      spec.channels := 1;
      spec.samples := 512;
      FAudio := SDL_OpenAudioDevice(nil, 0, @spec, @got, 0);
      if FAudio = 0 then WriteLn(StdErr, 'window: no sound: ', SDLError)
      else SDL_PauseAudioDevice(FAudio, 0);
    end;
  end;
  Result := True;
end;

procedure TLisaWindow.PlaySound(M: TLisaMachine);
var sp: TSpeaker; p: Pointer; bytes, i: Integer;
begin
  sp := M.Bus.IO.Speaker;
  if sp = nil then Exit;
  p := sp.TakeLive(bytes);
  if (FAudio <> 0) and (bytes > 0) and Sound and (Volume > 0) and
     (SDL_GetQueuedAudioSize(FAudio) < LongWord(SAMPLE_RATE * 2 * MaxQueueMs div 1000)) then
  begin
    if Volume < 100 then
    begin
      SetLength(FSoundBuf, bytes div 2);
      for i := 0 to bytes div 2 - 1 do
        FSoundBuf[i] := PSmallInt(p)[i] * Volume div 100;
      p := @FSoundBuf[0];
    end;
    SDL_QueueAudio(FAudio, p, bytes);
  end;
  sp.LiveTaken;
end;

procedure TLisaWindow.Dest(out R: TSDL_Rect; W, H: Integer);
{ The largest 720:546 rectangle centred in W x H. }
begin
  if Int64(W) * FAspH > Int64(H) * FScrW then
  begin
    R.h := H;
    R.w := Int64(H) * FScrW div FAspH;
  end
  else
  begin
    R.w := W;
    R.h := Int64(W) * FAspH div FScrW;
  end;
  R.x := (W - R.w) div 2;
  R.y := (H - R.h) div 2;
end;

procedure TLisaWindow.KeyEvent(M: TLisaMachine; Scancode: Integer; Down: Boolean);
var code: Integer;
begin
  if (Scancode < 0) or (Scancode > High(FHeld)) then Exit;
  if Scancode = SC_F12 then
  begin
    if Down then M.Bus.IO.Cops.SoftPower;
    Exit;
  end;
  if Scancode in [SC_F8, SC_F9, SC_F10, SC_F11] then Exit;
  code := LisaKeyCode(Scancode);
  { the key beside left Shift is the European keyboard's >< key ($43)
    [C, LIBHW LEGENDS: "The European Layout has one additional key"] }
  if (Scancode = 100) and (M.Bus.IO.Cops.KeyboardId <> KEYBOARD_US) then code := $43;
  if code < 0 then Exit;
  if FHeld[Scancode] = Down then Exit;
  FHeld[Scancode] := Down;
  M.Bus.IO.Cops.Key(code, Down);
end;

procedure TLisaWindow.ReleaseKeys(M: TLisaMachine);
var i: Integer;
begin
  for i := 0 to High(FHeld) do
    if FHeld[i] then KeyEvent(M, i, False);
end;

function Clamp(V, Lim: Integer): Integer;
begin
  if V > Lim then Result := Lim
  else if V < -Lim then Result := -Lim
  else Result := V;
end;

procedure TLisaWindow.TrackMouse(M: TLisaMachine);
{ Steers the Lisa's cursor towards the host pointer, from where the OS (or
  the boot ROM) says the cursor is. }
var w, h, tx, ty, x, y: Integer; r: TSDL_Rect;
begin
  FTracking := False;
  if not FMouseFound and (GetTickCount64 - FLastFind >= 500) then
  begin
    { Look for the OS at most twice a second: the search reads 2 MB. }
    FLastFind := GetTickCount64;
    FMouseFound := FMouse.Find(M);
  end;
  FTracking := RomMouse and FMouse.RomXY(M, x, y);
  if not FTracking then FTracking := FMouse.MacXY(M, x, y);
  if not FTracking and FMouseFound then FTracking := FMouse.XY(M, x, y);
  if not FTracking then Exit;
  FRelX := 0; FRelY := 0;
  if not FInside or ScriptActive then Exit;
  if Length(M.Bus.IO.Cops.Fifo) > MOUSE_FIFO_MAX then Exit;
  SDL_GetWindowSize(FWin, @w, @h);
  Dest(r, w, h);
  if (r.w <= 0) or (r.h <= 0) then Exit;
  tx := EnsureRange((FPtrX - r.x) * FScrW div r.w, 0, FScrW - 1);
  ty := EnsureRange((FPtrY - r.y) * FScrH div r.h, 0, FScrH - 1);
  if (tx <> x) or (ty <> y) then
    M.Bus.IO.Cops.MouseMove(Clamp(tx - x, MOUSE_STEP), Clamp(ty - y, MOUSE_STEP));
end;

procedure TLisaWindow.Close(M: TLisaMachine);
begin
  Inc(FCloseCount);
  if (FCloseCount > 1) or M.Bus.IO.Cops.PoweredOff then
  begin
    FQuit := True;
    Exit;
  end;
  { First close: the power button, so the OS can put its files away; at
    full speed, so that takes a moment and not a real Lisa's 10-20 s. }
  M.Bus.IO.Cops.SoftPower;
  M.RealTime := False;
  KeepOpenWhenOff := False;    { closing means quit once it is off }
  SDL_SetWindowTitle(FWin, PChar(ModelName + ' - shutting down (close again to quit now)'));
end;

procedure TLisaWindow.Update(M: TLisaMachine; Force: Boolean);
var
  ev: TSDL_Event;
  w, h, ow, oh: LongWord;
  r: TSDL_Rect;
  ww, wh: LongInt;
  dx, dy, mx, my: Integer;
begin
  if not Force and (GetTickCount64 - FLastFrame < FRAME_MS) then Exit;
  FLastFrame := GetTickCount64;
  while SDL_PollEvent(@ev) <> 0 do
    case ev.type_ of
      SDL_QUITEV: Close(M);
      SDL_WINDOWEVENT:
        case ev.window.event of
          SDL_WINDOWEVENT_ENTER: FInside := True;
          SDL_WINDOWEVENT_LEAVE: FInside := False;
          SDL_WINDOWEVENT_FOCUS_LOST: ReleaseKeys(M);
        end;
      SDL_KEYDOWN, SDL_KEYUP:
        if Menu.IsOpen then
        begin
          if ev.type_ = SDL_KEYDOWN then MenuKey(M, ev.key.keysym.scancode, ev.key.keysym.modifiers);
        end
        else if (ev.type_ = SDL_KEYDOWN) and (ev.key.repeat_ = 0) and
                (ev.key.keysym.scancode in [SC_F8, SC_F9, SC_F10, SC_F11]) then
          MenuKey(M, ev.key.keysym.scancode, ev.key.keysym.modifiers)
        else if (ev.key.repeat_ = 0) and not ScriptActive then
          KeyEvent(M, ev.key.keysym.scancode, ev.type_ = SDL_KEYDOWN);
      SDL_MOUSEWHEEL:
        if Menu.IsOpen then Menu.Wheel(ev.wheel.y);
      SDL_MOUSEMOTION:
        begin
          FInside := True;
          FPtrX := ev.motion.x;
          FPtrY := ev.motion.y;
          if Menu.IsOpen then
          begin
            MenuPoint(FPtrX, FPtrY, mx, my);
            Menu.Hover(mx, my);
          end
          else if not FTracking and not ScriptActive then
          begin
            { Location unknown (the OS loading): pass the motion on, in
              Lisa dots. }
            SDL_GetWindowSize(FWin, @ww, @wh);
            Dest(r, ww, wh);
            if r.w > 0 then
            begin
              FRelX := FRelX + ev.motion.xrel * FScrW / r.w;
              FRelY := FRelY + ev.motion.yrel * FScrH / r.h;
              dx := Trunc(FRelX); dy := Trunc(FRelY);
              if (dx <> 0) or (dy <> 0) then
              begin
                M.Bus.IO.Cops.MouseMove(dx, dy);
                FRelX := FRelX - dx; FRelY := FRelY - dy;
              end;
            end;
          end;
        end;
      SDL_MOUSEBUTTONDOWN, SDL_MOUSEBUTTONUP:
        if Menu.IsOpen then
        begin
          if ev.type_ = SDL_MOUSEBUTTONDOWN then
          begin
            MenuPoint(ev.button.x, ev.button.y, mx, my);
            Menu.Click(mx, my, ev.button.button = SDL_BUTTON_RIGHT);
          end;
        end
        else if ev.button.button = SDL_BUTTON_RIGHT then
        begin
          { the right button opens the menu; the Lisa's one button is the left }
          if ev.type_ = SDL_MOUSEBUTTONDOWN then MenuKey(M, SC_F10, 0);
        end
        else if not ScriptActive then
          M.Bus.IO.Cops.MouseButton(ev.type_ = SDL_MOUSEBUTTONDOWN);
      SDL_DROPFILE:
        if ev.drop.filename <> nil then
        begin
          DropFile(M, StrPas(ev.drop.filename));
          SDL_free(ev.drop.filename);
        end;
    end;
  if not Menu.IsOpen then SDL_ShowCursor(SDL_DISABLE);
  if not Menu.IsOpen then TrackMouse(M);
  if Frames = 0 then StartTip(M);
  PlaySound(M);
  UpdateTitle(M);

  { The frame buffer at the latch's page, 1 = black (videoframe.pas). }
  FrameToPixels(M.Bus.IO, M.Bus.Mem, FPixels);
  SDL_UpdateTexture(FTex, nil, @FPixels[0], FScrW * 4);
  SDL_GetWindowSize(FWin, @ww, @wh);
  w := ww; h := wh;
  if SDL_GetRendererOutputSize(FRen, @ww, @wh) <> 0 then begin ww := w; wh := h; end;
  ow := ww; oh := wh;
  Dest(r, ow, oh);
  SDL_SetRenderDrawColor(FRen, 0, 0, 0, 255);
  SDL_RenderClear(FRen);
  SDL_RenderCopy(FRen, FTex, nil, @r);
  if Menu.IsOpen and (FMenuTex <> nil) then
  begin
    if Menu.Draw then
    begin
      SDL_UpdateTexture(FMenuTex, nil, @Menu.Pixels[0], FScrW * 4);
      FToastDrawn := #0;
    end;
    SDL_RenderCopy(FRen, FMenuTex, nil, @r);
  end
  else if (FMenuTex <> nil) and (FToast <> '') and (GetTickCount64 < FToastUntil) then
  begin
    { a notice at the foot, over the Lisa's screen }
    if FToastDrawn <> FToast then
    begin
      Menu.DrawToast(FToast, FToastErr);
      SDL_UpdateTexture(FMenuTex, nil, @Menu.Pixels[0], FScrW * 4);
      FToastDrawn := FToast;
    end;
    SDL_RenderCopy(FRen, FMenuTex, nil, @r);
  end;
  SDL_RenderPresent(FRen);
  Inc(Frames);
end;

function TLisaWindow.RunSteps(M: TLisaMachine; N: QWord): QWord;
var done: QWord;
begin
  Result := 0;
  while (Result < N) and not FQuit do
  begin
    done := M.Run(Min(N - Result, QWord(SLICE_STEPS)));
    Inc(Result, done);
    Update(M);
    if (done = 0) or M.Cpu.Halted or M.Bus.IO.Cops.PoweredOff or RestartRequested then Break;
  end;
  { The Lisa is off: keep the window, with the menu, until Start up again
    or Quit. The floppies are saved now, as they would be left. }
  if KeepOpenWhenOff and not FQuit and M.Bus.IO.Cops.PoweredOff then
  begin
    M.SaveDisks;
    if M.Bus.IO.HardDisk <> nil then M.Bus.IO.HardDisk.Save;
    Menu.PoweredOff := True;
    Menu.Show(mpDisks);
    Menu.Note('The Lisa is off. Change the disks or the settings, then Start up again.');
    SDL_ShowCursor(SDL_ENABLE);
    SDL_SetWindowTitle(FWin, PChar(ModelName + ' - off'));
    while not FQuit and not RestartRequested do
    begin
      Update(M, True);
      Sleep(FRAME_MS);
    end;
  end;
end;

procedure TLisaWindow.MenuPoint(X, Y: Integer; out MX, MY: Integer);
var r: TSDL_Rect; ww, wh: LongInt;
begin
  SDL_GetWindowSize(FWin, @ww, @wh);
  Dest(r, ww, wh);
  if (r.w <= 0) or (r.h <= 0) then begin MX := -1; MY := -1; Exit; end;
  MX := (X - r.x) * FScrW div r.w;
  MY := (Y - r.y) * FAspH div r.h;
end;

procedure TLisaWindow.MenuKey(M: TLisaMachine; Scancode, Modifiers: Integer);
var drive: Integer;
begin
  if Menu.PoweredOff and (Scancode = SC_F12) then
  begin
    StartUpAgain;
    Exit;
  end;
  case Scancode of
    SC_F11: ToggleFullScreen;
    SC_F10:
      if Menu.IsOpen then Menu.Hide
      else
      begin
        ReleaseKeys(M);
        Menu.Show(mpDisks);
        SDL_ShowCursor(SDL_ENABLE);
      end;
    SC_F9:
      begin
        { Shift-F9: a Lisa 1's lower drive }
        if (Modifiers and KMOD_SHIFT) <> 0 then drive := 1 else drive := -1;
        if M.Bus.IO.Fdc.Twiggy then Menu.Eject(drive, False)
        { The Sony drive has no button: F9 pulls the disk out, which loses
          what the OS has not written yet, so it takes a second press. }
        else if GetTickCount64 - FPullArmed < 3000 then
        begin
          FPullArmed := 0;
          Menu.Eject(drive, True);
        end
        else if M.Bus.IO.Fdc.Disk <> nil then
        begin
          FPullArmed := GetTickCount64;
          Menu.Note('F9 again to pull the disk out (eject it on the Lisa''s desktop first)', True);
        end
        else Menu.Eject(drive, True);
        FNoteUntil := 0;
      end;
    SC_F8:
      begin
        if not Menu.IsOpen then ReleaseKeys(M);
        Menu.InsertDialog(-1);
        if Menu.IsOpen then SDL_ShowCursor(SDL_ENABLE) else FNoteUntil := 0;
      end;
  else
    Menu.Key(Scancode);
  end;
  if not Menu.IsOpen then SDL_ShowCursor(SDL_DISABLE);
end;

procedure TLisaWindow.DropFile(M: TLisaMachine; const Path: string);
var d: Integer;
begin
  { the default drive, or a Lisa 1's other drive if that one is full }
  d := -1;
  if M.Bus.IO.Fdc.Twiggy and (M.Bus.IO.Fdc.Drives[0] <> nil) and (M.Bus.IO.Fdc.Drives[1] = nil) then d := 1;
  Menu.InsertImage(Path, d);
  FNoteUntil := 0;
end;

procedure TLisaWindow.LiveSetting(const Key: string);
var all: Boolean;
begin
  all := Key = '';
  if all or (Key = 'speed') then
  begin
    Machine.CycleTiming := Cfg['speed'] <> 'turbo';
    Machine.RealTime := Cfg['speed'] = 'lisa';
    Machine.ResetPace;
  end;
  if all or (Key = 'pixels') then
  begin
    SetScreen(FScrW, FScrH, FSquare);
    MakeMenuTexture;
  end;
  if all or (Key = 'scale') or (Key = 'pixels') then
  begin
    Scale := StrToIntDef(Cfg['scale'], 1);
    SDL_SetWindowSize(FWin, FScrW * Scale, FAspH * Scale);
  end;
  if all or (Key = 'sound') then Sound := Cfg['sound'] = 'on';
  if all or (Key = 'volume') then Volume := StrToIntDef(Cfg['volume'], 100);
  if all or (Key = 'keyboard') then Machine.Bus.IO.Cops.ChangeKeyboard(KeyboardIdFor(Cfg['keyboard']));
  if all or (Key = 'save-floppies') then Machine.SaveFloppies := Cfg['save-floppies'] = 'on';
  Menu.Changed;
end;

procedure TLisaWindow.Toast(const S: string; Ms: Integer; IsError: Boolean);
begin
  FToast := S;
  FToastErr := IsError;
  FToastUntil := GetTickCount64 + QWord(Ms);
end;

procedure TLisaWindow.StartTip(M: TLisaMachine);
{ The first frame: say where the menu is, and what to do when the Lisa
  has nothing to start up from. }
var i: Integer; any: Boolean;
begin
  if Menu.IsOpen or ScriptActive then Exit;
  any := M.Bus.IO.HardDisk <> nil;
  for i := 0 to 1 do any := any or (M.Bus.IO.Fdc.Drives[i] <> nil);
  for i := 0 to 2 do any := any or (M.Bus.IO.Cards[i] <> nil);
  if any then
    Toast('F10 or right-click: disks, settings and help.  F12: power', 6000)
  else
    Toast('No disks yet. Drop a disk image on the window, or press F10 to ' +
      'install a system onto a new hard disk', 12000);
end;

procedure TLisaWindow.ToggleFullScreen;
begin
  if not Assigned(SDL_SetWindowFullscreen) then
  begin
    Menu.Note('full screen needs a newer SDL2', True);
    Exit;
  end;
  FFullScreen := not FFullScreen;
  if FFullScreen then SDL_SetWindowFullscreen(FWin, SDL_WINDOW_FULLSCREEN_DESKTOP)
  else SDL_SetWindowFullscreen(FWin, 0);
  if FFullScreen and not Menu.IsOpen then Toast('Full screen: F11 to leave it', 3000);
end;

procedure TLisaWindow.StartUpAgain;
begin
  RestartRequested := True;
end;

procedure TLisaWindow.QuitNow;
begin
  FQuit := True;
end;

procedure TLisaWindow.UpdateTitle(M: TLisaMachine);
var t, n: QWord; s, part: string; i, k: Integer; d: TSonyImage;
begin
  t := GetTickCount64;
  if t - FTitleAt < 250 then Exit;
  FTitleAt := t;
  if M.Bus.IO.Cops.PoweredOff and Menu.PoweredOff then Exit;
  n := M.Bus.IO.Fdc.DiskReads + M.Bus.IO.Fdc.DiskWrites;
  if n <> FIoCount then FBusyUntil := t + 600;
  FIoCount := n;
  s := ModelName;
  if M.Bus.IO.Fdc.Twiggy then k := 2 else k := 1;
  for i := 0 to k - 1 do
  begin
    if k = 1 then d := M.Bus.IO.Fdc.Disk else d := M.Bus.IO.Fdc.Drives[i];
    if k = 1 then part := 'floppy' else if i = 0 then part := 'upper' else part := 'lower';
    if d = nil then s := s + ' - ' + part + ': empty'
    else s := s + ' - ' + part + ': ' + ExtractFileName(d.Path);
  end;
  if t < FBusyUntil then s := s + ' [disk busy]';
  { a message from a key or a drop shows a few seconds while the menu is shut }
  if (Menu.Message <> FNoteShown) then
  begin
    FNoteShown := Menu.Message;
    FNoteUntil := t + 5000;
    if (FNoteShown <> '') and not Menu.IsOpen then Toast(FNoteShown, 5000, Menu.MessageIsError);
  end;
  if not Menu.IsOpen and (t < FNoteUntil) and (FNoteShown <> '') then
    s := s + ' - ' + BoolToStr(Menu.MessageIsError, '! ', '') + FNoteShown
  else s := s + ' - F10 menu';
  if M.Bus.IO.Cops.PoweredOff then s := ModelName + ' - shutting down (close again to quit now)';
  if s <> FTitleShown then
  begin
    FTitleShown := s;
    SDL_SetWindowTitle(FWin, PChar(s));
  end;
end;

function TLisaWindow.Quit: Boolean;
begin
  Result := FQuit;
end;

end.
