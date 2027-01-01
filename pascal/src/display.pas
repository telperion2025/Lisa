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
  A click waits until the cursor has reached the place clicked.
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
  On a Mac that second close asks first.

  Mac app (macmenus.pas, docs/mac-app.md). On macOS the window has a menu
  bar too; its commands are carried out here (MenuCommand), between
  frames. Paste Text types the clipboard's text on the Lisa's keyboard,
  one key event a frame; Copy Screen and Save Screenshot write the screen
  as a PNG (pngshot.pas). Escape is the Lisa's Clear key, for keyboards
  with no Clear or Num Lock (a Mac laptop's).

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit display;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

uses SysUtils, Classes, Math, machine, inputscript, osmouse, sdl2lib, speaker, videoframe, settings,
  macmenus, appdirs, pngshot,
  winmenu, sonydisk, cops;

const
  FRAME_MS = 16;            { host time between screen updates }
  SLICE_STEPS = 5000;       { steps run between checks of the host clock }
  MOUSE_STEP = 24;          { largest tracking move per frame, mouse units }
  BUTTON_WAIT_MS = 1000;    { longest a click waits for the cursor to get there }
  MOUSE_FIFO_MAX = 6;       { COPS bytes waiting before another move is held }

type
  TLisaWindow = class(TRunHost)
  private
    { The Lisa's screen in dots, and the height it is drawn at (more than
      FScrH when the dots are tall). }
    FScrW, FScrH, FAspH: Integer;
    FSquare: Boolean;               { the machine's dots are square (Mac XL) }
    FMenuTex: PSDL_Texture;
    { When the title was last looked at, and what it says now, so that it is
      set only when it changes. }
    FTitleAt: QWord;
    FTitleShown: string;
    FIoCount: QWord;                { floppy sectors moved, at the last title }
    { "[disk busy]" stays in the title until then. }
    FBusyUntil: QWord;
    { The last menu message shown in the title, and until when. }
    FNoteShown: string;
    FNoteUntil: QWord;
    { Samples after the volume has been applied. }
    FSoundBuf: array of SmallInt;
    { When F9 was pressed the first time; a second press must follow soon. }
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
    procedure MenuCommand(M: TLisaMachine; Cmd, Arg: Integer);
    procedure AfterPowerOff(M: TLisaMachine; const Action: string);
    procedure UpdateMenuState(M: TLisaMachine);
    procedure TypePasted(M: TLisaMachine);
    procedure QueuePaste(const S: string);
    function SavePng(const Path: string): Boolean;
    procedure EjectFloppy(M: TLisaMachine);
  private
    { SDL's window and renderer, and the texture with the Lisa's screen. }
    FWin: PSDL_Window;
    FRen: PSDL_Renderer;
    FTex: PSDL_Texture;
    { One ARGB value for each dot of the Lisa's screen. }
    FPixels: array of LongWord;
    FLastFrame: QWord;
    FQuit: Boolean;
    { How often the person has tried to close the window. }
    FCloseCount: Integer;
    { Finds the cursor's location in the Lisa's memory; the search is slow, so
      FLastFind limits how often it is done. }
    FMouse: TOsMouse;
    FMouseFound: Boolean;
    { Button events the Lisa has not been given yet: the cursor trails the
      host pointer, and a click must land where the pointer was. }
    FButtons: array of record Down: Boolean; X, Y: Integer; At: QWord; end;
    FTracking: Boolean;             { the cursor's location is known }
    FLastFind: QWord;
    { The host pointer is over the window. }
    FInside: Boolean;
    FPtrX, FPtrY: Integer;          { host pointer, window coordinates }
    FRelX, FRelY: Double;           { relative motion not yet sent }
    FHeld: array[0..511] of Boolean; { host scancodes down, sent as keys }
    FTitle: string;
    FAudio: TSDL_AudioDeviceID;
    FPaste: array of Word;          { keys to type: Lisa code, $100 = with Shift }
    { The next key to type, and which part of the key press comes next. }
    FPastePos, FPastePhase: Integer;
    FAfterOff: string;              { what to do once the Lisa is off (Mac menus) }
    procedure PlaySound(M: TLisaMachine);
    procedure Dest(out R: TSDL_Rect; W, H: Integer);
    procedure KeyEvent(M: TLisaMachine; Scancode: Integer; Down: Boolean);
    procedure ReleaseKeys(M: TLisaMachine);
    procedure TrackMouse(M: TLisaMachine);
    procedure QueueButton(ADown: Boolean; X, Y: Integer);
    procedure SendButtons(M: TLisaMachine);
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
    { Opened as the app (appdirs.pas): machines can be made and opened. }
    AppMode: Boolean;
    { The machine to open next (File, Open or New Machine): lisarun starts
      again with it. }
    SwitchMachine: string;
    { The ROMs it runs on: 'synthetic' (ROM S) or 'apple'. }
    RomSet: string;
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
  { SDL scancodes: keys by their position, not by what they print. }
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
    41: Result := $20;          { Escape: Clear, for keyboards without one }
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

{ The defaults; lisarun sets the rest before Open. }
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
  { Tall dots: 3 high for every 2 wide, so 364 lines become 546. }
  if Square or ((Cfg <> nil) and (Cfg['pixels'] = 'square')) then FAspH := H else FAspH := H * 3 div 2;
  SetLength(FPixels, W * H);
end;

{ The menu is drawn on a transparent texture at the drawn size, so that its
  text is not stretched with the Lisa's dots. }
procedure TLisaWindow.MakeMenuTexture;
begin
  if FMenuTex <> nil then SDL_DestroyTexture(FMenuTex);
  FMenuTex := SDL_CreateTexture(FRen, SDL_PIXELFORMAT_ARGB8888, SDL_TEXTUREACCESS_STREAMING,
    FScrW, FAspH);
  if FMenuTex <> nil then SDL_SetTextureBlendMode(FMenuTex, SDL_BLENDMODE_BLEND);
  if Menu <> nil then Menu.Resize(FScrW, FAspH);
end;

{ In the reverse order of making them. }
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

{ SDL, the window, its renderer and texture, then the menu and the sound. }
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
  { The click that brings the window to the front also reaches the Lisa. }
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
  { The Lisa draws its own pointer. }
  SDL_ShowCursor(SDL_DISABLE);
  InstallMenus;
  Menu := TWinMenu.Create(FScrW, FAspH);
  Menu.M := Machine;
  if Cfg = nil then Cfg := TLisaSettings.Create;
  Menu.Cfg := Cfg;
  Menu.SettingsPath := SettingsPath;
  Menu.RomDir := RomDir;
  { The menu calls back for what only the window can do. }
  Menu.OnLive := @LiveSetting;
  Menu.OnStartUp := @StartUpAgain;
  Menu.OnQuit := @QuitNow;
  Menu.OnFullScreen := @ToggleFullScreen;
  MakeMenuTexture;
  { Bad lines in the settings file are shown at once. }
  if StartupErrors <> '' then
  begin
    Menu.Show(mpSettings);
    Menu.Note(Trim(StartupErrors), True);
    SDL_ShowCursor(SDL_ENABLE);
  end;
  { No sound is not an error: the Lisa runs on without it. }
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

{ Hands the speaker's samples of the last frame to the host. }
procedure TLisaWindow.PlaySound(M: TLisaMachine);
var sp: TSpeaker; p: Pointer; bytes, i: Integer;
begin
  sp := M.Bus.IO.Speaker;
  if sp = nil then Exit;
  p := sp.TakeLive(bytes);
  if (FAudio <> 0) and (bytes > 0) and Sound and (Volume > 0) and
     { Two bytes a sample; past MaxQueueMs the samples are dropped. }
     (SDL_GetQueuedAudioSize(FAudio) < LongWord(SAMPLE_RATE * 2 * MaxQueueMs div 1000)) then
  begin
    { Make a softer copy; the speaker's own buffer is not changed. }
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
  { Compare the shapes by multiplying, without fractions. }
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

{ Passes a host key to the Lisa, or acts on it if it is one of ours. }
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
  { Already in that state: the host is repeating the key. }
  if FHeld[Scancode] = Down then Exit;
  FHeld[Scancode] := Down;
  M.Bus.IO.Cops.Key(code, Down);
end;

{ Lets go of every key the Lisa thinks is down. }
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

procedure TLisaWindow.QueueButton(ADown: Boolean; X, Y: Integer);
var n: Integer;
begin
  n := Length(FButtons);
  SetLength(FButtons, n + 1);
  FButtons[n].Down := ADown;
  FButtons[n].X := X;
  FButtons[n].Y := Y;
  FButtons[n].At := GetTickCount64;
end;

procedure TLisaWindow.SendButtons(M: TLisaMachine);
{ Gives the Lisa every button event still waiting. }
var i: Integer;
begin
  for i := 0 to High(FButtons) do M.Bus.IO.Cops.MouseButton(FButtons[i].Down);
  SetLength(FButtons, 0);
end;

procedure TLisaWindow.TrackMouse(M: TLisaMachine);
{ Steers the Lisa's cursor towards the host pointer, from where the OS (or
  the boot ROM) says the cursor is. While a button event waits, the cursor
  goes to where the pointer was then, and the Lisa gets the event when it
  is there. }
var w, h, tx, ty, x, y: Integer; r: TSDL_Rect;

  procedure Target(PX, PY: Integer);
  begin
    tx := EnsureRange((PX - r.x) * FScrW div r.w, 0, FScrW - 1);
    ty := EnsureRange((PY - r.y) * FScrH div r.h, 0, FScrH - 1);
  end;

begin
  if (Length(FButtons) > 0) and (GetTickCount64 - FButtons[0].At > BUTTON_WAIT_MS) then
    SendButtons(M);
  { The OS is in the middle of changing the memory map: what is read now is
    not the cursor's location, and steering by it would throw the cursor
    off, in the middle of a double-click, say. Look again next frame. }
  if FTracking and FMouse.MapOff(M) and not (RomMouse and FMouse.RomXY(M, x, y)) then Exit;
  FTracking := False;
  if not FMouseFound and (GetTickCount64 - FLastFind >= 500) then
  begin
    { Look for the OS at most twice a second: the search reads 2 MB. }
    FLastFind := GetTickCount64;
    FMouseFound := FMouse.Find(M);
  end;
  { Three places to look: the boot ROM's, MacWorks's and the Lisa OS's cursor
    location. }
  FTracking := RomMouse and FMouse.RomXY(M, x, y);
  if not FTracking then FTracking := FMouse.MacXY(M, x, y);
  if not FTracking and FMouseFound then FTracking := FMouse.XY(M, x, y);
  if not FTracking or not FInside then SendButtons(M);
  if not FTracking then Exit;
  FRelX := 0; FRelY := 0;
  if not FInside or ScriptActive then Exit;
  { Let the COPS deliver the earlier moves first, or the cursor would
    overshoot. }
  if Length(M.Bus.IO.Cops.Fifo) > MOUSE_FIFO_MAX then Exit;
  SDL_GetWindowSize(FWin, @w, @h);
  Dest(r, w, h);
  if (r.w <= 0) or (r.h <= 0) then Exit;
  { Give the Lisa the waiting button events, each once the cursor is where the
    pointer was at the time. }
  while Length(FButtons) > 0 do
  begin
    Target(FButtons[0].X, FButtons[0].Y);
    if (tx <> x) or (ty <> y) then Break;
    M.Bus.IO.Cops.MouseButton(FButtons[0].Down);
    Delete(FButtons, 0, 1);
  end;
  if Length(FButtons) = 0 then Target(FPtrX, FPtrY);
  if (tx <> x) or (ty <> y) then
    M.Bus.IO.Cops.MouseMove(Clamp(tx - x, MOUSE_STEP), Clamp(ty - y, MOUSE_STEP));
end;

{ The window's close button, or Close in the Mac menu. }
procedure TLisaWindow.Close(M: TLisaMachine);
begin
  Inc(FCloseCount);
  if M.Bus.IO.Cops.PoweredOff then
  begin
    FQuit := True;
    Exit;
  end;
  if FCloseCount > 1 then
  begin
    {$ifdef darwin}
    ReleaseKeys(M);
    if not Ask('The Lisa is still shutting down. Cut the power now?',
      'The Lisa has not finished putting its files away. If the power is cut now, ' +
      'the hard disk is left marked as in use, and the Lisa checks it when it next starts.',
      'Cut the Power', 'Wait') then
    begin
      FCloseCount := 1;
      Exit;
    end;
    {$endif}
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

{ One pass of the window: events, then menu commands, mouse and sound, then
  the picture. It returns at once if a frame is not due. }
procedure TLisaWindow.Update(M: TLisaMachine; Force: Boolean);
var
  ev: TSDL_Event;
  w, h, ow, oh: LongWord;
  r: TSDL_Rect;
  ww, wh: LongInt;
  dx, dy, mx, my, cmd, arg: Integer;
begin
  if not Force and (GetTickCount64 - FLastFrame < FRAME_MS) then Exit;
  FLastFrame := GetTickCount64;
  { Every event since the last frame. }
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
        { While the menu is open it gets the keys, and the Lisa none. }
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
              { Send whole dots and keep the fraction for the next time. }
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
          QueueButton(ev.type_ = SDL_MOUSEBUTTONDOWN, ev.button.x, ev.button.y);
      SDL_DROPFILE:
        if ev.drop.filename <> nil then
        begin
          DropFile(M, StrPas(ev.drop.filename));
          SDL_free(ev.drop.filename);
        end;
    end;
  { What was chosen from the Mac's menu bar. }
  while NextCommand(cmd, arg) do MenuCommand(M, cmd, arg);
  UpdateMenuState(M);
  if Length(FPaste) > 0 then TypePasted(M);
  if not Menu.IsOpen then SDL_ShowCursor(SDL_DISABLE);
  if not Menu.IsOpen then TrackMouse(M) else SendButtons(M);
  if Frames = 0 then StartTip(M);
  PlaySound(M);
  UpdateTitle(M);

  { The frame buffer at the latch's page, 1 = black (videoframe.pas). }
  FrameToPixels(M.Bus.IO, M.Bus.Mem, FPixels);
  SDL_UpdateTexture(FTex, nil, @FPixels[0], FScrW * 4);
  { The size in window units, then in real dots, which differ on a
    high-density display. }
  SDL_GetWindowSize(FWin, @ww, @wh);
  w := ww; h := wh;
  if SDL_GetRendererOutputSize(FRen, @ww, @wh) <> 0 then begin ww := w; wh := h; end;
  ow := ww; oh := wh;
  Dest(r, ow, oh);
  { Black around the Lisa's screen. }
  SDL_SetRenderDrawColor(FRen, 0, 0, 0, 255);
  SDL_RenderClear(FRen);
  SDL_RenderCopy(FRen, FTex, nil, @r);
  { The menu lies over the Lisa's screen, which shows through it dimly. }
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

{ The run loop: short slices of emulation with the window kept alive between
  them. }
function TLisaWindow.RunSteps(M: TLisaMachine; N: QWord): QWord;
var done: QWord;
begin
  Result := 0;
  while (Result < N) and not FQuit and not RestartRequested do
  begin
    done := M.Run(Min(N - Result, QWord(SLICE_STEPS)));
    Inc(Result, done);
    Update(M);
    if (done = 0) or M.Cpu.Halted or M.Bus.IO.Cops.PoweredOff or RestartRequested then Break;
  end;
  { a Mac menu command that waited for the Lisa to shut down }
  if (FAfterOff <> '') and not FQuit and M.Bus.IO.Cops.PoweredOff then
  begin
    AfterPowerOff(M, FAfterOff);
    FAfterOff := '';
    Exit;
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

{ From window coordinates to the menu's own. }
procedure TLisaWindow.MenuPoint(X, Y: Integer; out MX, MY: Integer);
var r: TSDL_Rect; ww, wh: LongInt;
begin
  SDL_GetWindowSize(FWin, @ww, @wh);
  Dest(r, ww, wh);
  if (r.w <= 0) or (r.h <= 0) then begin MX := -1; MY := -1; Exit; end;
  MX := (X - r.x) * FScrW div r.w;
  MY := (Y - r.y) * FAspH div r.h;
end;

{ The keys that belong to the window and its menu. }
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

{ An image dropped on the window, or chosen from a dialog. }
procedure TLisaWindow.DropFile(M: TLisaMachine; const Path: string);
var d: Integer;
begin
  { the default drive, or a Lisa 1's other drive if that one is full }
  d := -1;
  if M.Bus.IO.Fdc.Twiggy and (M.Bus.IO.Fdc.Drives[0] <> nil) and (M.Bus.IO.Fdc.Drives[1] = nil) then d := 1;
  Menu.InsertImage(Path, d);
  FNoteUntil := 0;
end;

{ Models with the internal 10 MB Widget disk. }
function IsWidgetModel(const Model: string): Boolean;
begin
  Result := (Model = '2/10') or (Model = 'macxl');
end;

{ Tells the Mac's menus what to grey and to check. }
procedure TLisaWindow.UpdateMenuState(M: TLisaMachine);
var fl: LongWord;
begin
  with MenuState do
  begin
    AppMode := Self.AppMode;
    PoweredOff := M.Bus.IO.Cops.PoweredOff;
    Running := not PoweredOff;
    Model := Cfg['model'];
    RomSet := Self.RomSet;
    Speed := Cfg['speed'];
    Scale := StrToIntDef(Cfg['scale'], 1);
    SquareOnly := FSquare;
    Square := Cfg['pixels'] = 'square';
    if M.Bus.IO.Fdc.Twiggy then
      FloppyIn := (M.Bus.IO.Fdc.Drives[0] <> nil) and (M.Bus.IO.Fdc.Drives[1] <> nil)
    else FloppyIn := M.Bus.IO.Fdc.Disk <> nil;
    HardDisk := Cfg['hd'] <> '';
    CanChangeHd := Menu.CanChangeHd;
    if Assigned(SDL_GetWindowFlags) then
    begin
      fl := SDL_GetWindowFlags(FWin);
      FullScreen := (fl and SDL_WINDOW_FULLSCREEN_DESKTOP) <> 0;
    end;
  end;
end;

procedure TLisaWindow.QueuePaste(const S: string);
{ The text as Lisa key presses on the US layout, by the position of each
  character on the keyboard; characters it has no key for are left out. }
const
  { The digit keys with Shift, from 0 to 9; then the other keys without and
    with Shift, and their scancodes in the same order. }
  SHIFTED_DIGITS = ')!@#$%^&*(';
  PLAIN = '-=[]\;''`,./';
  SHIFTED = '_+{}|:"~<>?';
  PUNCT_SC: array[1..11] of Integer = (45, 46, 47, 48, 49, 51, 52, 53, 54, 55, 56);
var i, n, sc, k: Integer; shift: Boolean; c: Char;
begin
  n := Length(FPaste);
  for i := 1 to Length(S) do
  begin
    c := S[i];
    sc := -1; shift := False;
    case c of
      'a'..'z': sc := 4 + Ord(c) - Ord('a');
      'A'..'Z': begin sc := 4 + Ord(c) - Ord('A'); shift := True; end;
      '1'..'9': sc := 30 + Ord(c) - Ord('1');
      '0': sc := 39;
      ' ': sc := 44;
      #13: sc := 40;
      { CR LF counts as one Return. }
      #10: if (i = 1) or (S[i - 1] <> #13) then sc := 40;
      #9: sc := 43;
    else
      k := Pos(c, SHIFTED_DIGITS);
      if k > 0 then
      begin
        if k = 1 then sc := 39 else sc := 30 + k - 2;
        shift := True;
      end
      else
      begin
        k := Pos(c, PLAIN);
        if k > 0 then sc := PUNCT_SC[k]
        else
        begin
          k := Pos(c, SHIFTED);
          if k > 0 then begin sc := PUNCT_SC[k]; shift := True; end;
        end;
      end;
    end;
    if sc < 0 then Continue;
    k := LisaKeyCode(sc);
    if k < 0 then Continue;
    SetLength(FPaste, n + 1);
    FPaste[n] := Word(k) or (Ord(shift) shl 8);
    { Bit 8 of the word says that Shift is needed. }
    Inc(n);
  end;
end;

procedure TLisaWindow.TypePasted(M: TLisaMachine);
{ One key event a frame: Shift down, the key down, up, Shift up. }
const SHIFT_CODE = $7E;
var k: Word; shift: Boolean;
begin
  if ScriptActive or M.Bus.IO.Cops.PoweredOff then Exit;
  { Wait until the COPS has passed the last keys on. }
  if Length(M.Bus.IO.Cops.Fifo) > 2 then Exit;
  if FPastePos >= Length(FPaste) then
  begin
    FPaste := nil;
    FPastePos := 0;
    FPastePhase := 0;
    Exit;
  end;
  k := FPaste[FPastePos];
  shift := (k and $100) <> 0;
  case FPastePhase of
    0: if shift then M.Bus.IO.Cops.Key(SHIFT_CODE, True);
    1: M.Bus.IO.Cops.Key(k and $FF, True);
    2: M.Bus.IO.Cops.Key(k and $FF, False);
    3: if shift then M.Bus.IO.Cops.Key(SHIFT_CODE, False);
  end;
  Inc(FPastePhase);
  if FPastePhase > 3 then
  begin
    FPastePhase := 0;
    Inc(FPastePos);
  end;
end;

{ The screen as a PNG, at the shape it is drawn in; errors go to the menu's
  message line. }
function TLisaWindow.SavePng(const Path: string): Boolean;
begin
  Result := True;
  try
    SaveScreenPng(FPixels, FScrW, FScrH, FAspH, Path);
  except
    on E: Exception do
    begin
      Menu.Note('could not save ' + Path + ': ' + E.Message, True);
      Result := False;
    end;
  end;
end;

{ Eject from the Mac's menu; on a Lisa 2 this asks first. }
procedure TLisaWindow.EjectFloppy(M: TLisaMachine);
var d: Integer;
begin
  if M.Bus.IO.Fdc.Twiggy then
  begin
    { the drive with a disk: the upper first }
    if M.Bus.IO.Fdc.Drives[0] <> nil then d := 0 else d := 1;
    Menu.Eject(d, False);
  end
  else if M.Bus.IO.Fdc.Disk <> nil then
  begin
    if Ask('Pull the disk out?', 'The Lisa 2''s drive has no eject button. Put the disk ' +
      'away on the Lisa first (Eject in the Office System, Unmount in the Workshop): a disk ' +
      'pulled out while the Lisa is using it can be damaged.', 'Pull It Out', 'Cancel') then
      Menu.Eject(-1, True);
  end;
  FNoteUntil := 0;
end;

procedure TLisaWindow.AfterPowerOff(M: TLisaMachine; const Action: string);
{ 'model:KEY' changes the model, 'switch:NAME' opens another machine;
  either way lisarun starts again. }
begin
  if Copy(Action, 1, 6) = 'model:' then
    Menu.ChangeSetting('model', Copy(Action, 7, MaxInt))
  else if Copy(Action, 1, 7) = 'switch:' then
    SwitchMachine := Copy(Action, 8, MaxInt);
  RestartRequested := True;
end;

{ Carries out one command from the Mac's menu bar. action is set by those that
  must wait until this Lisa is off. }
procedure TLisaWindow.MenuCommand(M: TLisaMachine; Cmd, Arg: Integer);
var
  path, name, dir, action: string;
  model: Integer;
  off: Boolean;
  p: PChar;
begin
  ReleaseKeys(M);
  off := M.Bus.IO.Cops.PoweredOff;
  action := '';
  case Cmd of
    MC_NEW_MACHINE:
      begin
        model := 1;
        name := FreeMachineName(MODEL_KEYS[model]);
        if not AskNewMachine(name, model) then Exit;
        if (model < 0) or (model > High(MODEL_KEYS)) then model := 1;
        if DirectoryExists(MachineDir(name)) then
        begin
          Tell('There is a machine called ' + name + ' already.', 'Choose another name, or open it with Open Machine.');
          Exit;
        end;
        if not MakeMachine(name, MODEL_KEYS[model], path) then
        begin
          Tell('The machine could not be made.', path);
          Exit;
        end;
        action := 'switch:' + name;
      end;
    MC_OPEN_MACHINE:
      begin
        if not ChooseFile('Choose a machine''s folder', MachinesDir, True, path) then Exit;
        path := ExcludeTrailingPathDelimiter(path);
        name := ExtractFileName(path);
        { Only the app's own machine folders can be opened. }
        if (IncludeTrailingPathDelimiter(ExtractFileDir(path)) <> MachinesDir) or
           not FileExists(IncludeTrailingPathDelimiter(path) + 'settings') then
        begin
          Tell('That is not one of the Lisa''s machines.', 'A machine is a folder in ' + MachinesDir +
            ' with a settings file in it.');
          Exit;
        end;
        { That one is open already. }
        if name = ExtractFileName(ExcludeTrailingPathDelimiter(GetCurrentDir)) then Exit;
        action := 'switch:' + name;
      end;
    MC_SCREENSHOT:
      begin
        if AppMode then dir := GetCurrentDir else dir := GetUserDir + 'Desktop';
        if ChooseSaveFile('Save the Lisa''s screen as a PNG picture', dir,
             'Lisa screen ' + FormatDateTime('yyyy-mm-dd hh.nn.ss', Now) + '.png', path) then
          if SavePng(path) then Menu.Note('saved ' + ExtractFileName(path));
      end;
    MC_SHOW_FOLDER: ExecuteProcess('/usr/bin/open', [GetCurrentDir]);
    MC_SHOW_ROMS: ExecuteProcess('/usr/bin/open', [ExcludeTrailingPathDelimiter(UserRomDir)]);
    MC_ROMSET:
      begin
        if Arg = 1 then name := 'apple' else name := 'synthetic';
        if name = RomSet then Exit;
        if name = 'apple' then
        begin
          dir := FindRomDir;
          if dir = '' then dir := UserRomDir;
          path := MissingAppleRoms(dir, Cfg['model']);
          if path <> '' then
          begin
            Tell('Apple''s ROMs are not in the ROM folder.', 'This Lisa needs ' + path +
              '. Put Apple''s ROM files in ' + UserRomDir + ' (Machine, Show ROM Folder ' +
              'opens it), then choose this again.');
            Exit;
          end;
        end
        else if FindSynthDir = '' then
        begin
          Tell('This copy of the app has no built-in ROM.', 'Build it with make synth-rom, then make app.');
          Exit;
        end;
        SetAppRomSet(name);
        action := 'switch:' + CurrentMachine;
      end;
    MC_CLOSE: Close(M);
    MC_COPY_SCREEN:
      begin
        path := GetTempDir + 'lisa-screen.png';
        if SavePng(path) then
          if CopyImageFile(path) then Menu.Note('copied the screen')
          else Menu.Note('could not copy the screen', True);
      end;
    MC_PASTE:
      if Assigned(SDL_GetClipboardText) then
      begin
        p := SDL_GetClipboardText();
        if p <> nil then
        begin
          QueuePaste(StrPas(p));
          SDL_free(p);
        end;
      end;
    MC_INSERT:
      begin
        if not ChooseFile('Choose a floppy disk image', Menu.DiskFolder, False, path) then Exit;
        { DropFile puts it in the drive; it is remembered if that worked. }
        DropFile(M, path);
        if (M.Bus.IO.Fdc.Disk <> nil) and (M.Bus.IO.Fdc.Disk.Path = path) then AddRecentDisk(path);
      end;
    MC_RECENT:
      begin
        path := RecentDisk(Arg);
        if path <> '' then
        begin
          DropFile(M, path);
          AddRecentDisk(path);
        end;
      end;
    MC_EJECT: EjectFloppy(M);
    MC_BLANK: Menu.NewBlank(Arg);
    MC_ATTACH_HD:
      if ChooseFile('Choose a hard disk image', GetCurrentDir, False, path) then
      begin
        Menu.ChangeSetting('hd', path);
        Menu.Note('the Lisa starts up from ' + ExtractFileName(path) + ' next time');
        { at the start-up screen with a blank disk or none: start up now }
        if not off and Menu.CanChangeHd then
        begin
          Menu.ChangeSetting('disk', '');
          RestartRequested := True;
        end;
      end;
    MC_DETACH_HD:
      begin
        Menu.ChangeSetting('hd', '');
        Menu.Note('no hard disk from the next start-up');
      end;
    MC_DISKS_PAGE:
      if not Menu.IsOpen then
      begin
        Menu.Show(mpDisks);
        SDL_ShowCursor(SDL_ENABLE);
      end;
    MC_SETTINGS:
      begin
        Menu.Show(mpSettings);
        SDL_ShowCursor(SDL_ENABLE);
      end;
    MC_MODEL:
      begin
        if (Arg < 0) or (Arg > High(MODEL_KEYS)) or (Cfg['model'] = MODEL_KEYS[Arg]) then Exit;
        { The model decides the hard disk's kind, so a disk that is there
          already would not fit. }
        if (Cfg['hd'] <> '') and FileExists(Cfg['hd']) and
           (IsWidgetModel(Cfg['model']) <> IsWidgetModel(MODEL_KEYS[Arg])) then
        begin
          Tell('This machine''s hard disk does not fit a ' + ModelTitle(MODEL_KEYS[Arg]) + '.',
            'The Lisa 1 and the Lisa 2/5 have a 5 MB ProFile, the Lisa 2/10 and the Macintosh XL ' +
            'a 10 MB Widget. Make a new machine for it with File, New Machine.');
          Exit;
        end;
        action := 'model:' + MODEL_KEYS[Arg];
      end;
    MC_POWER:
      if off then StartUpAgain else M.Bus.IO.Cops.SoftPower;
    MC_RESET:
      if off or Ask('Reset the Lisa?', 'Reset starts the Lisa again at once, without shutting ' +
        'down. Anything not saved is lost, and the Lisa checks its hard disk as it starts.',
        'Reset', 'Cancel') then
        RestartRequested := True;
    MC_SPEED:
      if (Arg >= 0) and (Arg <= High(SPEED_KEYS)) then Menu.ChangeSetting('speed', SPEED_KEYS[Arg]);
    MC_SCALE: Menu.ChangeSetting('scale', IntToStr(Arg));
    MC_DOTS:
      if Arg = 1 then Menu.ChangeSetting('pixels', 'square')
      else Menu.ChangeSetting('pixels', 'lisa');
    MC_FULLSCREEN: ToggleFullScreen;
  end;
  { switching machine or model waits for the Lisa to shut down }
  if action <> '' then
  begin
    if off then AfterPowerOff(M, action)
    else if Ask('Shut down this Lisa first?', 'The Lisa shuts down, putting its files away, ' +
      'and then starts again as you chose.', 'Shut Down', 'Cancel') then
    begin
      FAfterOff := action;
      M.Bus.IO.Cops.SoftPower;
      M.RealTime := False;
    end;
  end;
  FNoteUntil := 0;
end;

{ Applies a changed setting at once; Key '' means all of them. }
procedure TLisaWindow.LiveSetting(const Key: string);
var all: Boolean;
begin
  all := Key = '';
  if all or (Key = 'speed') then
  begin
    Machine.CycleTiming := Cfg['speed'] <> 'turbo';
    Machine.RealTime := (Cfg['speed'] = 'lisa') or (Cfg['speed'] = '2x') or (Cfg['speed'] = '4x');
    Machine.PaceFactor := SpeedFactor(Cfg['speed']);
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

{ Shows S at the foot of the Lisa's screen for Ms milliseconds. }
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
  { Is there anything to start up from: a hard disk with something on it, a
    floppy or a card's disk? }
  any := (M.Bus.IO.HardDisk <> nil) and not M.Bus.IO.HardDisk.Blank;
  for i := 0 to 1 do any := any or (M.Bus.IO.Fdc.Drives[i] <> nil);
  for i := 0 to 2 do any := any or (M.Bus.IO.Cards[i] <> nil);
  if any then
    Toast('F10 or right-click: disks, settings and help.  F12: power', 6000)
  else
    Toast('No system to start up yet. Drop a floppy image on the window, or press F10 to ' +
      'install a system onto a new hard disk', 12000);
end;

procedure TLisaWindow.ToggleFullScreen;
begin
  if not Assigned(SDL_SetWindowFullscreen) then
  begin
    Menu.Note('full screen needs a newer SDL2', True);
    Exit;
  end;
  { ask SDL: the Mac's View menu switches it too }
  if Assigned(SDL_GetWindowFlags) then
    FFullScreen := (SDL_GetWindowFlags(FWin) and SDL_WINDOW_FULLSCREEN_DESKTOP) <> 0;
  FFullScreen := not FFullScreen;
  if FFullScreen then SDL_SetWindowFullscreen(FWin, SDL_WINDOW_FULLSCREEN_DESKTOP)
  else SDL_SetWindowFullscreen(FWin, 0);
  if FFullScreen and not Menu.IsOpen then Toast('Full screen: F11 to leave it', 3000);
end;

{ Callbacks for the menu. }
procedure TLisaWindow.StartUpAgain;
begin
  RestartRequested := True;
end;

procedure TLisaWindow.QuitNow;
begin
  FQuit := True;
end;

{ The window's title: the model, the disks and what the drive is doing. Looked
  at four times a second. }
procedure TLisaWindow.UpdateTitle(M: TLisaMachine);
var t, n: QWord; s, part: string; i, k: Integer; d: TSonyImage;
begin
  t := GetTickCount64;
  if t - FTitleAt < 250 then Exit;
  FTitleAt := t;
  if M.Bus.IO.Cops.PoweredOff and Menu.PoweredOff then Exit;
  { The controller's count has moved: a sector was read or written. }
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
