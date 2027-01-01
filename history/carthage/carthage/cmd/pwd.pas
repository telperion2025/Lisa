{ pwd.pas - print the working directory.
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program pwd;
{$mode objfpc}{$H-}
uses cunix;
begin
  { getcwd works it out by going up to the root (carthage/rtl/sysdir.inc). }
  outln(getcwd);
end.
