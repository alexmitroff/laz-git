program Branches;

{$mode objfpc}{$H+}

uses
  cthreads, SysUtils, uBranches;

var
  Worker: TBranchesWorker;
  Validation: TBranchNameWorker;
  Branch: string;
begin
  if ParamCount = 1 then
  begin
    Validation := TBranchNameWorker.Create(GetCurrentDir, ParamStr(1));
    try
      Validation.Start;
      Validation.WaitFor;
      if Assigned(Validation.FatalException) then raise Exception.Create(Validation.FailureMessage);
      if Validation.Valid then WriteLn('valid') else WriteLn('invalid');
    finally
      Validation.Free;
    end;
    Exit;
  end;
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
