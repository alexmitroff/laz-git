program Stage;

{$mode objfpc}{$H+}

uses
  cthreads, SysUtils, uStatus, uWorker;

procedure Run(Worker: TGitWorker);
begin
  Worker.Start;
  Worker.WaitFor;
  if Assigned(Worker.FatalException) then
    raise Exception.Create(Exception(Worker.FatalException).Message);
  if (Worker is TStatusWorker) and not TStatusWorker(Worker).Success then
    raise Exception.Create('Status failed');
end;

procedure Discard(const Files: TFileStatuses);
var
  Check, Write: TDiscardWorker;
  Changed: TextFile;
begin
  Check := TDiscardWorker.Create(GetCurrentDir, Files);
  try
    Run(Check);
    if ParamStr(1) = 'stale' then
    begin
      AssignFile(Changed, Files[0].Path);
      Append(Changed);
      WriteLn(Changed, 'new edit');
      CloseFile(Changed);
    end;
    Write := TDiscardWorker.CreateConfirmed(Check);
    try
      Run(Write);
    finally
      Write.Free;
    end;
  finally
    Check.Free;
  end;
end;

var
  Status: TStatusWorker;
  Action: TIndexWorker;
  Item: TFileStatus;
  Targets: TFileStatuses = nil;
  I: Integer;
begin
  Status := TStatusWorker.Create(GetCurrentDir);
  try
    Run(Status);
    SetLength(Targets, ParamCount - 1);
    for I := 2 to ParamCount do
    begin
      for Item in Status.Files do
        if Item.Path = ParamStr(I) then
        begin
          Targets[I - 2] := Item;
          Break;
        end;
      if Targets[I - 2].Path = '' then raise Exception.Create('Missing path: ' + ParamStr(I));
    end;
    if (ParamStr(1) = 'discard') or (ParamStr(1) = 'stale') then
    begin
      Discard(Targets);
      Exit;
    end;
    Action := TIndexWorker.Create(GetCurrentDir, Targets, ParamStr(1) = 'unstage');
    try
      Run(Action);
      if Action.Error <> '' then raise Exception.Create(Action.Error);
    finally
      Action.Free;
    end;
  finally
    Status.Free;
  end;
end.
