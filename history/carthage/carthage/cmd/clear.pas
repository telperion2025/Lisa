{ clear.pas - clear the screen (VT100).
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program clear;
{$mode objfpc}{$H-}
uses cunix;
begin
  { To the top left corner, and erase from there to the end. }
  out(#27'[H'#27'[J');
end.
