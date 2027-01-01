{ macmenus.pas - the Mac app's menu bar and its dialogs (roadmap M10).

  On macOS the window gets a real menu bar, beside the application and
  Window menus SDL2 makes: File, Edit, Disks, Machine, Speed and View.
  The items do what lisarun's own F10 menu does (winmenu.pas), through
  display.pas: a click queues a command (MC_ below) that the window picks
  up with NextCommand between frames, so the emulation never runs inside
  a Cocoa callback. Check marks and greyed items come from MenuState,
  which the window keeps up to date.

  The items have no Command-key equivalents on purpose: the Command key is
  the Lisa's Apple key, which the Lisa's applications use for their own
  shortcuts, and a menu would take those keys first. The F-keys stay as
  they are (F8 insert, F9 eject, F10 lisarun's menu, F12 power).

  The dialogs (open and save panels, alerts, a name and model for a new
  machine) are Cocoa's, run modally: the Lisa stops while one is up.

  On other hosts the unit is stubs: no menu bar, NextCommand is never
  True, the dialogs return False (the F10 menu does all of this there).

  Written in Objective-Pascal (Free Pascal's objectivec1 mode switch and
  its CocoaAll unit).

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit macmenus;

{$mode objfpc}{$H+}
{$ifdef darwin}{$modeswitch objectivec1}{$endif}

interface

uses SysUtils, Classes{$ifdef darwin}, CocoaAll, appdirs{$endif};

const
  MC_NONE = 0;
  { File }
  MC_NEW_MACHINE = 1; MC_OPEN_MACHINE = 2; MC_SCREENSHOT = 3; MC_SHOW_FOLDER = 4;
  MC_CLOSE = 5;
  { Edit }
  MC_COPY_SCREEN = 10; MC_PASTE = 11;
  { Disks }
  MC_INSERT = 20; MC_EJECT = 21; MC_BLANK = 22; MC_ATTACH_HD = 23; MC_DETACH_HD = 24;
  MC_RECENT = 25; MC_DISKS_PAGE = 26;
  { Machine }
  MC_MODEL = 30; MC_POWER = 31; MC_RESET = 32; MC_SETTINGS = 33; MC_SHOW_ROMS = 34;
  { Arg 0 the built-in ROM S, 1 Apple's }
  MC_ROMSET = 35;
  { Speed: Arg 0 lisa, 1 2x, 2 4x, 3 turbo }
  MC_SPEED = 40;
  { View }
  MC_SCALE = 50; MC_DOTS = 51; MC_FULLSCREEN = 52;

  MODEL_KEYS: array[0..3] of string = ('lisa1', '2/5', '2/10', 'macxl');
  SPEED_KEYS: array[0..3] of string = ('lisa', '2x', '4x', 'turbo');

type
  { What the menus show checked or greyed; the window sets it. }
  TMacMenuState = record
    AppMode: Boolean;           { opened as the app: machines can be made and opened }
    PoweredOff: Boolean;
    CanChangeHd: Boolean;    { off, or nothing on any disk (TWinMenu.CanChangeHd) }
    Running: Boolean;
    Model: string;              { a MODEL_KEYS entry, '' for lisarun's default machine }
    RomSet: string;             { 'synthetic' or 'apple' }
    Speed: string;
    Scale: Integer;
    Square: Boolean;            { square dots shown }
    SquareOnly: Boolean;        { the Mac XL screen: always square }
    FloppyIn: Boolean;
    HardDisk: Boolean;
    FullScreen: Boolean;
  end;

var
  MenuState: TMacMenuState;

{ Adds the menus to the menu bar SDL2 made (call after the window is open). }
procedure InstallMenus;
{ The next menu command, if one was chosen. }
function NextCommand(out Cmd, Arg: Integer): Boolean;
{ An open panel: a file (or, with Folders, a folder). }
function ChooseFile(const Title, StartDir: string; Folders: Boolean; out Path: string): Boolean;
{ A save panel. }
function ChooseSaveFile(const Title, StartDir, Name: string; out Path: string): Boolean;
{ An alert with two buttons; True for the first (Yes). }
function Ask(const Msg, Info, Yes, No: string): Boolean;
{ An alert with OK. }
procedure Tell(const Msg, Info: string);
{ A new machine's name and model (an index into MODEL_KEYS). }
function AskNewMachine(var Name: string; var Model: Integer): Boolean;
{ Puts a PNG file on the clipboard as a picture. }
function CopyImageFile(const PngPath: string): Boolean;
{ The recently used disk image the MC_RECENT item Arg stands for. }
function RecentDisk(Arg: Integer): string;

implementation

{$ifdef darwin}

{ The Cocoa object the menus call: one method for every item, one that greys
  and checks them, and one that fills Insert Recent when it is about to be
  shown. }
type
  TLisaMenuTarget = objcclass(NSObject, NSMenuDelegateProtocol)
    procedure doCommand(sender: id); message 'doCommand:';
    function validateMenuItem(item: NSMenuItem): ObjCBOOL; override;
    procedure menuNeedsUpdate(menu: NSMenu); message 'menuNeedsUpdate:';
  end;

var
  { The one target object, the commands chosen but not taken yet (as tags),
    and the recent disks shown. }
  Target: TLisaMenuTarget;
  Queue: array of Integer;
  RecentMenu: NSMenu;
  Recent: TStringList;

{ Strings to and from Cocoa's. }
function S2NS(const S: string): NSString;
begin
  Result := NSString.stringWithUTF8String(PChar(S));
end;

function NS2S(S: NSString): string;
begin
  if S = nil then Result := '' else Result := StrPas(S.UTF8String);
end;

{ An item was chosen: queue its tag. }
procedure TLisaMenuTarget.doCommand(sender: id);
var n: Integer;
begin
  n := Length(Queue);
  SetLength(Queue, n + 1);
  Queue[n] := NSMenuItem(sender).tag;
end;

{ Cocoa asks this for each item just before a menu is shown. }
function TLisaMenuTarget.validateMenuItem(item: NSMenuItem): ObjCBOOL;
var cmd, arg: Integer; ok, on_: Boolean;
begin
  { A tag is the command times 100 plus its argument. }
  cmd := item.tag div 100;
  arg := item.tag mod 100;
  ok := True;
  on_ := False;
  { ok: can be chosen now. on_: has a check mark. }
  with MenuState do
    case cmd of
      MC_NEW_MACHINE, MC_OPEN_MACHINE, MC_SHOW_FOLDER: ok := AppMode;
      MC_PASTE: ok := Running;
      MC_INSERT, MC_RECENT: ok := not FloppyIn;
      MC_EJECT: ok := FloppyIn;
      MC_ATTACH_HD: ok := CanChangeHd;
      MC_DETACH_HD: ok := PoweredOff and HardDisk;
      MC_MODEL:
        begin
          ok := AppMode or PoweredOff;
          on_ := Model = MODEL_KEYS[arg];
        end;
      MC_ROMSET:
        begin
          ok := AppMode;
          on_ := (arg = 1) = (RomSet = 'apple');
        end;
      MC_SPEED: on_ := Speed = SPEED_KEYS[arg];
      MC_SCALE: on_ := Scale = arg;
      MC_DOTS:
        begin
          ok := not SquareOnly;
          on_ := (arg = 1) = (Square or SquareOnly);
        end;
      MC_FULLSCREEN: on_ := FullScreen;
    end;
  if on_ then item.setState(NSOnState) else item.setState(NSOffState);
  if ok then Result := ObjCBOOL(1) else Result := ObjCBOOL(0);
end;

{ Build Insert Recent afresh from the list on disk. }
procedure TLisaMenuTarget.menuNeedsUpdate(menu: NSMenu);
var i: Integer; it: NSMenuItem;
begin
  menu.removeAllItems;
  if Recent = nil then Recent := TStringList.Create;
  RecentDisks(Recent);
  if Recent.Count = 0 then
  begin
    it := NSMenuItem.alloc.initWithTitle_action_keyEquivalent(S2NS('No Recent Disks'), nil, S2NS(''));
    it.setEnabled(False);
    menu.addItem(it);
    it.release;
    Exit;
  end;
  for i := 0 to Recent.Count - 1 do
  begin
    it := NSMenuItem.alloc.initWithTitle_action_keyEquivalent(
      S2NS(ExtractFileName(Recent[i])), objcselector('doCommand:'), S2NS(''));
    it.setTarget(Target);
    it.setTag(MC_RECENT * 100 + i);
    it.setToolTip(S2NS(Recent[i]));
    menu.addItem(it);
    it.release;
  end;
end;

function RecentDisk(Arg: Integer): string;
begin
  Result := '';
  if (Recent <> nil) and (Arg >= 0) and (Arg < Recent.Count) then Result := Recent[Arg];
end;

{ A menu whose items are greyed by validateMenuItem. }
function NewMenu(const Title: string): NSMenu;
begin
  Result := NSMenu.alloc.initWithTitle(S2NS(Title));
  Result.setAutoenablesItems(True);
end;

{ Adds an item; the tag says what it does. }
procedure Item(Menu: NSMenu; const Title: string; Cmd: Integer; Arg: Integer = 0);
var it: NSMenuItem;
begin
  it := NSMenuItem.alloc.initWithTitle_action_keyEquivalent(S2NS(Title),
    objcselector('doCommand:'), S2NS(''));
  it.setTarget(Target);
  it.setTag(Cmd * 100 + Arg);
  Menu.addItem(it);
  it.release;
end;

procedure Separator(Menu: NSMenu);
begin
  Menu.addItem(NSMenuItem.separatorItem);
end;

{ Puts a menu into the menu bar at a place. }
procedure AddToBar(Bar: NSMenu; Menu: NSMenu; At: Integer);
var it: NSMenuItem;
begin
  it := NSMenuItem.alloc.initWithTitle_action_keyEquivalent(Menu.title, nil, S2NS(''));
  it.setSubmenu(Menu);
  if At > Bar.numberOfItems then At := Bar.numberOfItems;
  Bar.insertItem_atIndex(it, At);
  it.release;
  Menu.release;
end;

procedure InstallMenus;
var pool: NSAutoreleasePool; bar, m, sub: NSMenu; it: NSMenuItem; at: Integer;
begin
  { Cocoa's temporary objects are freed with this pool. }
  pool := NSAutoreleasePool.alloc.init;
  try
    Target := TLisaMenuTarget.alloc.init;
    { SDL2 has made the bar already; make one if it has not. }
    bar := NSApplication.sharedApplication.mainMenu;
    if bar = nil then
    begin
      bar := NSMenu.alloc.initWithTitle(S2NS(''));
      NSApplication.sharedApplication.setMainMenu(bar);
    end;
    { after the application menu, before SDL's Window menu }
    at := 1;

    m := NewMenu('File');
    Item(m, 'New Machine...', MC_NEW_MACHINE);
    Item(m, 'Open Machine...', MC_OPEN_MACHINE);
    Separator(m);
    Item(m, 'Save Screenshot...', MC_SCREENSHOT);
    Item(m, 'Show Machine Folder', MC_SHOW_FOLDER);
    Separator(m);
    Item(m, 'Close Window', MC_CLOSE);
    AddToBar(bar, m, at); Inc(at);

    m := NewMenu('Edit');
    Item(m, 'Copy Screen', MC_COPY_SCREEN);
    Item(m, 'Paste Text as Keystrokes', MC_PASTE);
    AddToBar(bar, m, at); Inc(at);

    { Insert Recent is a submenu, so it is put together by hand. }
    m := NewMenu('Disks');
    Item(m, 'Insert Floppy...', MC_INSERT);
    sub := NewMenu('Insert Recent');
    sub.setDelegate(Target);
    RecentMenu := sub;
    it := NSMenuItem.alloc.initWithTitle_action_keyEquivalent(S2NS('Insert Recent'), nil, S2NS(''));
    it.setSubmenu(sub);
    m.addItem(it);
    it.release;
    sub.release;
    Item(m, 'Eject Floppy', MC_EJECT);
    Separator(m);
    Item(m, 'New Blank 400K Floppy', MC_BLANK, 1);
    Item(m, 'New Blank 800K Floppy', MC_BLANK, 2);
    Separator(m);
    Item(m, 'Attach Hard Disk...', MC_ATTACH_HD);
    Item(m, 'Detach Hard Disk', MC_DETACH_HD);
    Separator(m);
    Item(m, 'Disks and Installers (F10)', MC_DISKS_PAGE);
    AddToBar(bar, m, at); Inc(at);

    m := NewMenu('Machine');
    Item(m, 'Lisa 1', MC_MODEL, 0);
    Item(m, 'Lisa 2/5', MC_MODEL, 1);
    Item(m, 'Lisa 2/10', MC_MODEL, 2);
    Item(m, 'Macintosh XL', MC_MODEL, 3);
    Separator(m);
    Item(m, 'Power Button (F12)', MC_POWER);
    Item(m, 'Reset', MC_RESET);
    Separator(m);
    Item(m, 'Built-in ROM (ROM S)', MC_ROMSET, 0);
    Item(m, 'Apple''s ROMs (from the ROM Folder)', MC_ROMSET, 1);
    Item(m, 'Show ROM Folder', MC_SHOW_ROMS);
    Separator(m);
    Item(m, 'Settings...', MC_SETTINGS);
    AddToBar(bar, m, at); Inc(at);

    m := NewMenu('Speed');
    Item(m, 'Lisa Speed', MC_SPEED, 0);
    Item(m, 'Twice as Fast', MC_SPEED, 1);
    Item(m, 'Four Times as Fast', MC_SPEED, 2);
    Item(m, 'As Fast as Possible', MC_SPEED, 3);
    AddToBar(bar, m, at); Inc(at);

    m := NewMenu('View');
    Item(m, 'Actual Size', MC_SCALE, 1);
    Item(m, 'Double Size', MC_SCALE, 2);
    Item(m, 'Triple Size', MC_SCALE, 3);
    Separator(m);
    Item(m, 'Lisa Dots (4:3 Screen)', MC_DOTS, 0);
    Item(m, 'Square Dots', MC_DOTS, 1);
    Separator(m);
    Item(m, 'Full Screen', MC_FULLSCREEN);
    AddToBar(bar, m, at);
  finally
    pool.release;
  end;
end;

{ Takes the oldest command off the queue. }
function NextCommand(out Cmd, Arg: Integer): Boolean;
var t: Integer;
begin
  Result := Length(Queue) > 0;
  Cmd := MC_NONE; Arg := 0;
  if not Result then Exit;
  t := Queue[0];
  Delete(Queue, 0, 1);
  Cmd := t div 100;
  Arg := t mod 100;
end;

function ChooseFile(const Title, StartDir: string; Folders: Boolean; out Path: string): Boolean;
var pool: NSAutoreleasePool; p: NSOpenPanel;
begin
  pool := NSAutoreleasePool.alloc.init;
  try
    p := NSOpenPanel.openPanel;
    p.setMessage(S2NS(Title));
    p.setCanChooseFiles(not Folders);
    p.setCanChooseDirectories(Folders);
    p.setAllowsMultipleSelection(False);
    if (StartDir <> '') and DirectoryExists(StartDir) then
      p.setDirectoryURL(NSURL.fileURLWithPath(S2NS(StartDir)));
    { 1 is the OK button (NSModalResponseOK). }
    Result := p.runModal = 1;
    if Result then Path := NS2S(p.URL.path) else Path := '';
  finally
    pool.release;
  end;
end;

function ChooseSaveFile(const Title, StartDir, Name: string; out Path: string): Boolean;
var pool: NSAutoreleasePool; p: NSSavePanel;
begin
  pool := NSAutoreleasePool.alloc.init;
  try
    p := NSSavePanel.savePanel;
    p.setMessage(S2NS(Title));
    p.setNameFieldStringValue(S2NS(Name));
    if (StartDir <> '') and DirectoryExists(StartDir) then
      p.setDirectoryURL(NSURL.fileURLWithPath(S2NS(StartDir)));
    Result := p.runModal = 1;
    if Result then Path := NS2S(p.URL.path) else Path := '';
  finally
    pool.release;
  end;
end;

function Ask(const Msg, Info, Yes, No: string): Boolean;
var pool: NSAutoreleasePool; a: NSAlert;
begin
  pool := NSAutoreleasePool.alloc.init;
  try
    a := NSAlert.alloc.init;
    a.setMessageText(S2NS(Msg));
    a.setInformativeText(S2NS(Info));
    a.addButtonWithTitle(S2NS(Yes));
    a.addButtonWithTitle(S2NS(No));
    Result := a.runModal = 1000;     { NSAlertFirstButtonReturn }
    a.release;
  finally
    pool.release;
  end;
end;

procedure Tell(const Msg, Info: string);
var pool: NSAutoreleasePool; a: NSAlert;
begin
  pool := NSAutoreleasePool.alloc.init;
  try
    a := NSAlert.alloc.init;
    a.setMessageText(S2NS(Msg));
    a.setInformativeText(S2NS(Info));
    a.addButtonWithTitle(S2NS('OK'));
    a.runModal;
    a.release;
  finally
    pool.release;
  end;
end;

function AskNewMachine(var Name: string; var Model: Integer): Boolean;
var
  pool: NSAutoreleasePool; a: NSAlert; v: NSView; tf: NSTextField; pop: NSPopUpButton;
  i: Integer;
begin
  pool := NSAutoreleasePool.alloc.init;
  try
    a := NSAlert.alloc.init;
    a.setMessageText(S2NS('New Machine'));
    a.setInformativeText(S2NS('A new Lisa with its own hard disk, kept in its own folder. ' +
      'Its hard disk starts blank: the Disks menu''s Disks and Installers installs the ' +
      'Office System or the Workshop onto it from their floppies.'));
    a.addButtonWithTitle(S2NS('Create'));
    a.addButtonWithTitle(S2NS('Cancel'));
    { The alert gets a small view of its own: a text field for the name and,
      under it, a pop-up menu of the models. }
    v := NSView.alloc.initWithFrame(NSMakeRect(0, 0, 300, 58));
    pop := NSPopUpButton.alloc.initWithFrame_pullsDown(NSMakeRect(0, 0, 300, 26), False);
    for i := 0 to High(MODEL_KEYS) do pop.addItemWithTitle(S2NS(ModelTitle(MODEL_KEYS[i])));
    if (Model >= 0) and (Model <= High(MODEL_KEYS)) then pop.selectItemAtIndex(Model);
    tf := NSTextField.alloc.initWithFrame(NSMakeRect(0, 32, 300, 24));
    tf.setStringValue(S2NS(Name));
    v.addSubview(tf);
    v.addSubview(pop);
    a.setAccessoryView(v);
    a.window.setInitialFirstResponder(tf);
    Result := a.runModal = 1000;
    if Result then
    begin
      Name := Trim(NS2S(tf.stringValue));
      Model := pop.indexOfSelectedItem;
    end;
    tf.release; pop.release; v.release; a.release;
  finally
    pool.release;
  end;
end;

function CopyImageFile(const PngPath: string): Boolean;
var pool: NSAutoreleasePool; img: NSImage; pb: NSPasteboard;
begin
  pool := NSAutoreleasePool.alloc.init;
  try
    img := NSImage.alloc.initWithContentsOfFile(S2NS(PngPath));
    Result := img <> nil;
    if Result then
    { Replace what is on the clipboard with the picture. }
    begin
      pb := NSPasteboard.generalPasteboard;
      pb.clearContents;
      Result := pb.writeObjects(NSArray.arrayWithObject(img));
      img.release;
    end;
  finally
    pool.release;
  end;
end;

{ Everywhere but on a Mac: nothing to do. }
{$else}

procedure InstallMenus;
begin
end;

function NextCommand(out Cmd, Arg: Integer): Boolean;
begin
  Cmd := MC_NONE; Arg := 0;
  Result := False;
end;

function ChooseFile(const Title, StartDir: string; Folders: Boolean; out Path: string): Boolean;
begin
  Path := '';
  Result := False;
end;

function ChooseSaveFile(const Title, StartDir, Name: string; out Path: string): Boolean;
begin
  Path := '';
  Result := False;
end;

function Ask(const Msg, Info, Yes, No: string): Boolean;
begin
  Result := True;
end;

procedure Tell(const Msg, Info: string);
begin
  WriteLn(StdErr, Msg, ' ', Info);
end;

function AskNewMachine(var Name: string; var Model: Integer): Boolean;
begin
  Result := False;
end;

function CopyImageFile(const PngPath: string): Boolean;
begin
  Result := False;
end;

function RecentDisk(Arg: Integer): string;
begin
  Result := '';
end;

{$endif}

end.
