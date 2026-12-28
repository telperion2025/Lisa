{ false.pas - do nothing, and fail.
  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program false_;
begin
  { Any exit code but 0 is "false" to the shell. }
  Halt(1);
end.
