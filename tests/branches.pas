program Branches;

{$mode objfpc}{$H+}

uses
  cthreads, SysUtils, uBranches;

var
  Worker: TBranchesWorker;
  Branch: string;
begin
  Worker := TBranchesWorker.Create(GetCurrentDir);
  try
    Worker.Start;
    Worker.WaitFor;
    if Assigned(Worker.FatalException) then raise Exception.Create(Worker.FailureMessage);
    WriteLn('current=', Worker.CurrentBranch);
    WriteLn('default=', Worker.DefaultBranch);
    for Branch in Worker.Branches do WriteLn(Branch);
  finally
    Worker.Free;
  end;
end.
