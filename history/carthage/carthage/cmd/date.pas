{ date.pas - print the date and time (UTC; the Lisa's clock has no time
  zone), or set it: date yyyymmddhhmm (the superuser).
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program date;
{$mode objfpc}{$H-}
uses cunix;
const
  { 1 January 1970 was a Thursday, so the week starts there. }
  days: array[0..6] of string[3] = ('Thu', 'Fri', 'Sat', 'Sun', 'Mon', 'Tue', 'Wed');
  mdays: array[1..12] of LongInt = (31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31);

function leap(y: LongInt): Boolean;
begin
  Result := (y mod 4 = 0) and ((y mod 100 <> 0) or (y mod 400 = 0));
end;

{ A number below 100 with two digits. }
function two(n: LongInt): ShortString;
begin
  Result := Copy(itoa(100 + n), 2, 2);
end;

var t, y, mo, d, h, mi, n, i: LongInt; s, ds: ShortString;
begin
  if ParamCount >= 1 then
  begin
    s := ParamStr(1);
    { atoi only serves to check that they are all digits; twelve of them are
      too large for a number, and it does not matter. }
    if (Length(s) <> 12) or not atoi(s, n) then begin errputs('usage: date [yyyymmddhhmm]' + #10); Halt(1); end;
    atoi(Copy(s, 1, 4), y); atoi(Copy(s, 5, 2), mo); atoi(Copy(s, 7, 2), d);
    atoi(Copy(s, 9, 2), h); atoi(Copy(s, 11, 2), mi);
    { The days since 1970: whole years, whole months, then the day. }
    t := 0;
    for i := 1970 to y - 1 do if leap(i) then Inc(t, 366) else Inc(t, 365);
    for i := 1 to mo - 1 do
    begin
      Inc(t, mdays[i]);
      if (i = 2) and leap(y) then Inc(t);
    end;
    t := ((t + d - 1) * 24 + h) * 3600 + mi * 60;
    if settime(t) < 0 then begin perror('date'); Halt(1); end;
  end;
  t := unixtime;
  ds := datestr(t, True);      { Mon dd  yyyy }
  { datestr gives the month and the day in the first seven characters and the
    year in the last four; the time goes between them. }
  s := days[(t div 86400) mod 7] + ' ' + Copy(ds, 1, 7) +
    two((t mod 86400) div 3600) + ':' + two((t mod 3600) div 60) + ':' + two(t mod 60) +
    ' UTC ' + Copy(ds, 9, 4);
  outln(s);
end.
