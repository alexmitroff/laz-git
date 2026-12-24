program BranchSwitch;

{$mode objfpc}{$H+}

uses
  cthreads, SysUtils, uBranches;

var
  Worker: TBranchSwitchWorker;
begin
  Worker := TBranchSwitchWorker.Create(GetCurrentDir, ParamStr(1), ParamStr(2));
  try
    Worker.Start;
    Worker.WaitFor;
    if Assigned(Worker.FatalException) then raise Exception.Create(Worker.FailureMessage);
  finally
    Worker.Free;
  end;
end.
