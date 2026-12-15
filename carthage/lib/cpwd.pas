{ cpwd.pas - the password and group files. /etc/passwd lines are
    name:password:uid:gid:full name:home:shell
  and /etc/group lines name:password:gid:members. The password field is
  empty (no password) or a hash from pwhash below.

  pwhash is not the crypt(3) of 4.4BSD: it is a 32-bit FNV-1a over a
  two-letter salt and the password, run 1000 rounds, written as the salt
  and eight hex digits. It keeps a password from being read off the
  disk at a glance, which is all a 1983 machine with no network needs.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit cpwd;

{$mode objfpc}{$H-}{$R-}{$Q-}

interface

type
  TPasswd = record
    name: string[31];
    passwd: string[31];
    uid, gid: LongInt;
    gecos: string[63];
    dir: string[63];
    shell: string[63];
  end;

function getpwnam(const name: ShortString; var pw: TPasswd): Boolean;
function getpwuid(uid: LongInt; var pw: TPasswd): Boolean;
function getgrname(gid: LongInt): ShortString;
function getgrgid(const name: ShortString; var gid: LongInt): Boolean;
function username(uid: LongInt): ShortString;
function pwhash(const pass, salt: ShortString): ShortString;
function pwcheck(const pass, hashed: ShortString): Boolean;
function splitfield(var s: ShortString): ShortString;

implementation

uses cunix;

function splitfield(var s: ShortString): ShortString;
var i: LongInt;
begin
  i := Pos(':', s);
  if i = 0 then
  begin
    Result := s;
    s := '';
  end
  else
  begin
    Result := Copy(s, 1, i - 1);
    Delete(s, 1, i);
  end;
end;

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
  if pw.dir = '' then pw.dir := '/';
  if pw.shell = '' then pw.shell := '/bin/sh';
  Result := pw.name <> '';
end;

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
  Result := (name <> '') and scanpw(name, 0, pw);
end;

function getpwuid(uid: LongInt; var pw: TPasswd): Boolean;
begin
  Result := scanpw('', uid, pw);
end;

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
  i := ncache mod 8;
  cacheuid[i] := uid;
  cachename[i] := Result;
  if ncache < 8 then Inc(ncache);
end;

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

function getgrgid(const name: ShortString; var gid: LongInt): Boolean;
var n: ShortString;
begin
  Result := scangr(name, gid, n);
end;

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
  s := Copy(salt + '..', 1, 2);
  h := $811C9DC5;
  for round := 1 to 1000 do
  begin
    for i := 1 to 2 do h := (h xor Ord(s[i])) * 16777619;
    for i := 1 to Length(pass) do h := (h xor Ord(pass[i])) * 16777619;
  end;
  Result := s + hex8(h);
end;

function pwcheck(const pass, hashed: ShortString): Boolean;
begin
  if hashed = '' then Exit(True);
  Result := pwhash(pass, Copy(hashed, 1, 2)) = hashed;
end;

end.
