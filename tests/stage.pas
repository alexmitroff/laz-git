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
begin
  Status := TStatusWorker.Create(GetCurrentDir);
  try
    Run(Status);
    for Item in Status.Files do
      if Item.Path = ParamStr(2) then
      begin
        Action := TIndexWorker.Create(GetCurrentDir, Item, ParamStr(1) = 'unstage');
        try
          Run(Action);
          if Action.Error <> '' then raise Exception.Create(Action.Error);
        finally
          Action.Free;
        end;
        Exit;
      end;
    raise Exception.Create('Missing path: ' + ParamStr(2));
  finally
    Status.Free;
  end;
end.
