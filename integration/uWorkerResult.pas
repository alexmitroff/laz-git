unit uWorkerResult;

{$mode objfpc}{$H+}

interface

uses
  uWorker;

// UI timers poll Finished first. Never block the IDE waiting for a running task.
function AcceptWorkerResult(Worker: TGitWorker): Boolean;

implementation

uses
  LazLoggerBase;

function AcceptWorkerResult(Worker: TGitWorker): Boolean;
begin
  if not Worker.Finished then Exit(False);
  Worker.WaitFor;
  if Worker.Terminated then Exit(False);
  Result := not Assigned(Worker.FatalException);
  if not Result then
    DebugLn('LazGit: ', Worker.ClassName, ': ', Worker.FailureMessage);
end;

end.
