program Stage;

{$mode objfpc}{$H+}

uses
  cthreads, SysUtils, uStatus;

procedure Run(Worker: TStatusWorker);
begin
  Worker.Start;
  Worker.WaitFor;
  if Assigned(Worker.FatalException) then
    raise Exception.Create(Exception(Worker.FatalException).Message);
  if not Worker.Success then raise Exception.Create('Status failed');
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
