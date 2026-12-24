program BranchCheck;

{$mode objfpc}{$H+}

uses
  cthreads, SysUtils, uBranches;

var
  Check: TBranchCheckWorker;
begin
  Check := TBranchCheckWorker.Create(GetCurrentDir);
  try
    Check.Start;
    Check.WaitFor;
    if Assigned(Check.FatalException) then raise Exception.Create(Check.FailureMessage);
    if not Check.Success then WriteLn('failed')
    else if Check.Conflict <> '' then WriteLn('conflict: ', Check.Conflict)
    else WriteLn('tracked: ', Length(Check.Files));
  finally
    Check.Free;
  end;
end.
