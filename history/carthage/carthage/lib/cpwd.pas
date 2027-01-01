{ cpwd.pas - the password and group files. /etc/passwd lines are
    name:password:uid:gid:full name:home:shell
  and /etc/group lines name:password:gid:members. The password field is
  empty (no password) or a hash from pwhash below.

  pwhash is not the crypt(3) of 4.4BSD: it is a 32-bit FNV-1a over a
  two-letter salt and the password, run 1000 rounds, written as the salt
  and eight hex digits. It keeps a password from being read off the
  disk at a glance, which is all a 1983 machine with no network needs.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit cpwd;

{$mode objfpc}{$H-}{$R-}{$Q-}

interface

type
  { One line of /etc/passwd, taken apart. The strings are short on purpose:
    the record is often a local variable, and stacks are small. }
  TPasswd = record
    name: string[31];
    passwd: string[31];
    uid, gid: LongInt;
    gecos: string[63];                  { full name }
    dir: string[63];                    { home directory }
    shell: string[63];                  { login shell }
  end;

{ Look an account up by name; False when there is none. }
function getpwnam(const name: ShortString; var pw: TPasswd): Boolean;
{ The same by user number. }
function getpwuid(uid: LongInt; var pw: TPasswd): Boolean;
{ The name of a group, or its number in digits when it has none. }
function getgrname(gid: LongInt): ShortString;
{ The number of the group with this name. }
function getgrgid(const name: ShortString; var gid: LongInt): Boolean;
{ The name of a user, or the number in digits. Remembers the last few. }
function username(uid: LongInt): ShortString;
{ The hash as it is stored in the file, from a password and a two-letter salt. }
function pwhash(const pass, salt: ShortString): ShortString;
{ Does this password fit this stored hash? }
function pwcheck(const pass, hashed: ShortString): Boolean;
{ Cuts the text up to the next colon off the front of s. }
function splitfield(var s: ShortString): ShortString;

implementation

uses cunix;

{ Returns the first colon-separated field and removes it, colon included, so
  that calling it again gives the next field. }
function splitfield(var s: ShortString): ShortString;
var i: LongInt;
begin
  i := Pos(':', s);
  if i = 0 then
  begin
    { No colon left: the rest of the line is the last field. }
    Result := s;
    s := '';
  end
  else
  begin
    Result := Copy(s, 1, i - 1);
    Delete(s, 1, i);
  end;
end;

{ Fills pw from one line of /etc/passwd. False when a number is not a number
  or the name is empty; such lines are skipped. }
function parsepw(line: ShortString; var pw: TPasswd): Boolean;
var f: ShortString;
begin
  pw.name := splitfield(line);
  pw.passwd := splitfield(line);
  f := splitfield(line);
  if not atoi(f, pw.uid) then Exit(False);
  f := splitfield(line);
  if not atoi(f, pw.gid) then Exit(False);
  pw.gecos := splitfield(line);
  pw.dir := splitfield(line);
  pw.shell := splitfield(line);
  { An empty home or shell field means the usual one. }
  if pw.dir = '' then pw.dir := '/';
  if pw.shell = '' then pw.shell := '/bin/sh';
  Result := pw.name <> '';
end;

{ Reads /etc/passwd from the top until a line fits. With a name it looks for
  the name, without one for the user number. }
function scanpw(const name: ShortString; uid: LongInt; var pw: TPasswd): Boolean;
var r: TLineReader; fd: LongInt; line: ShortString;
begin
  Result := False;
  fd := fdopen('/etc/passwd', O_RDONLY);
  if fd < 0 then Exit;
  lrinit(r, fd);
  while lrread(r, line) do
    if parsepw(line, pw) then
      if ((name <> '') and (pw.name = name)) or ((name = '') and (pw.uid = uid)) then
      begin
        Result := True;
        Break;
      end;
  fdclose(fd);
end;

function getpwnam(const name: ShortString; var pw: TPasswd): Boolean;
begin
  { An empty name would turn the search into one by number, so refuse it. }
  Result := (name <> '') and scanpw(name, 0, pw);
end;

function getpwuid(uid: LongInt; var pw: TPasswd): Boolean;
begin
  Result := scanpw('', uid, pw);
end;

{ ls -l and ps ask for the same few names over and over. The last eight
  answers are kept so that each does not mean reading the file again. ncache
  counts how many places are filled. }
var
  cacheuid: array[0..7] of LongInt;
  cachename: array[0..7] of string[31];
  ncache: LongInt;

function username(uid: LongInt): ShortString;
var i: LongInt; pw: TPasswd;
begin
  for i := 0 to ncache - 1 do
    if cacheuid[i] = uid then Exit(cachename[i]);
  if getpwuid(uid, pw) then Result := pw.name else Result := itoa(uid);
  { Once all eight are filled, ncache stays at 8 and i is always 0: a new name
    then only replaces the first one. }
  i := ncache mod 8;
  cacheuid[i] := uid;
  cachename[i] := Result;
  if ncache < 8 then Inc(ncache);
end;

{ The same search for /etc/group. gid goes in when searching by number and
  comes back when searching by name; gname is the name found. }
function scangr(const name: ShortString; var gid: LongInt; var gname: ShortString): Boolean;
var r: TLineReader; fd, g: LongInt; line, n, f: ShortString;
begin
  Result := False;
  fd := fdopen('/etc/group', O_RDONLY);
  if fd < 0 then Exit;
  lrinit(r, fd);
  while lrread(r, line) do
  begin
    n := splitfield(line);
    { The password field is not used. }
    splitfield(line);
    f := splitfield(line);
    if not atoi(f, g) then Continue;
    if ((name <> '') and (n = name)) or ((name = '') and (g = gid)) then
    begin
      gid := g;
      gname := n;
      Result := True;
      Break;
    end;
  end;
  fdclose(fd);
end;

{ One group is enough to remember: most files in a directory share theirs. }
var
  gcachegid: LongInt = -1;
  gcachename: string[31];

function getgrname(gid: LongInt): ShortString;
var g: LongInt;
begin
  if gid = gcachegid then Exit(gcachename);
  g := gid;
  if not scangr('', g, Result) then Result := itoa(gid);
  gcachegid := gid;
  gcachename := Result;
end;

{ Despite its name this goes from a name to a number. }
function getgrgid(const name: ShortString; var gid: LongInt): Boolean;
var n: ShortString;
begin
  Result := scangr(name, gid, n);
end;

{ A number as eight hexadecimal digits, high ones first. }
function hex8(v: LongWord): ShortString;
const h: string[16] = '0123456789abcdef';
var i: LongInt;
begin
  Result := '';
  for i := 7 downto 0 do Result := Result + h[((v shr (i * 4)) and 15) + 1];
end;

function pwhash(const pass, salt: ShortString): ShortString;
var h: LongWord; i, round: LongInt; s: ShortString;
begin
  { The salt is always two letters: a short one is filled up with dots. }
  s := Copy(salt + '..', 1, 2);
  { $811C9DC5 is the starting value of 32-bit FNV-1a and 16777619 its
    multiplier. Range and overflow checks are off, so it wraps at 32 bits. }
  h := $811C9DC5;
  { Going round 1000 times only serves to make guessing slow. }
  for round := 1 to 1000 do
  begin
    for i := 1 to 2 do h := (h xor Ord(s[i])) * 16777619;
    for i := 1 to Length(pass) do h := (h xor Ord(pass[i])) * 16777619;
  end;
  { The salt goes in front so that pwcheck can find it again. }
  Result := s + hex8(h);
end;

function pwcheck(const pass, hashed: ShortString): Boolean;
begin
  { No password set: anything will do. }
  if hashed = '' then Exit(True);
  { Hash the attempt with the salt of the stored one and compare. }
  Result := pwhash(pass, Copy(hashed, 1, 2)) = hashed;
end;

end.
