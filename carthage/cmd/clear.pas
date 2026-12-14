{ clear.pas - clear the screen (VT100).
  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program clear;
{$mode objfpc}{$H-}
uses cunix;
begin
  out(#27'[H'#27'[J');
end.
