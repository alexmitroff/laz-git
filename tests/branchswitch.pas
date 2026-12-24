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
    if Assigned(Worker.FatalException) then
    begin
      if Worker.Switched then WriteLn(StdErr, 'Branch changed despite error');
      raise Exception.Create(Worker.FailureMessage);
    end;
    Assert(Worker.Switched);
  finally
    Worker.Free;
  end;
end.
