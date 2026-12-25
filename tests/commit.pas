program Commit;

{$mode objfpc}{$H+}

uses
  cthreads, SysUtils, Process, uStatus;

function PrepareMessage: string;
var
  Template: TCommitTemplateWorker;
  Output: string;
begin
  Template := TCommitTemplateWorker.Create(GetCurrentDir, ParamStr(1));
  try
    Template.Start;
    Template.WaitFor;
    if Assigned(Template.FatalException) then raise Exception.Create(Template.FailureMessage);
    Assert(Pos('file', Template.Template) > 0);
    Assert(Template.Snapshot <> '');
    Result := Template.Snapshot;
    if ParamStr(3) = 'restage' then
      if not RunCommand('git', ['add', '--', 'file'], Output) then
        raise Exception.Create('Could not change the index');
  finally
    Template.Free;
  end;
end;

var
  Worker: TCommitWorker;
  Snapshot: string;
begin
  if ParamCount > 2 then Snapshot := PrepareMessage else Snapshot := '';
  Worker := TCommitWorker.Create(GetCurrentDir, ParamStr(1), ParamStr(2), Snapshot);
  try
    Worker.Start;
    Worker.WaitFor;
    if Worker.Error <> '' then raise Exception.Create(Worker.Error);
    Assert(Worker.IndexUpdated and Worker.Success);
  finally
    Worker.Free;
  end;
end.
