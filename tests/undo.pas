program Undo;

{$mode objfpc}{$H+}

uses
  cthreads, SysUtils, Process, uStatus;

var
  Check: TUndoCheckWorker;
  Worker: TUndoWorker;
  Output: string;
begin
  Check := TUndoCheckWorker.Create(GetCurrentDir, ParamStr(1));
  try
    Check.Start;
    Check.WaitFor;
    if Assigned(Check.FatalException) then raise Exception.Create(Check.FailureMessage);
    WriteLn(Check.MessageText);
    if ParamStr(2) = 'advance' then
      if not RunCommand('git', ['commit', '--allow-empty', '-qm', 'newer'], Output) then
        raise Exception.Create('Could not advance HEAD');
    Worker := TUndoWorker.Create(Check);
    try
      Worker.Start;
      Worker.WaitFor;
      if Worker.Error <> '' then raise Exception.Create(Worker.Error);
      Assert(Worker.IndexUpdated and Worker.Success);
    finally
      Worker.Free;
    end;
  finally
    Check.Free;
  end;
end.
