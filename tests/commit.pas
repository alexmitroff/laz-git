program Commit;

{$mode objfpc}{$H+}

uses
  cthreads, SysUtils, uStatus;

var
  Worker: TCommitWorker;
begin
  Worker := TCommitWorker.Create(GetCurrentDir, ParamStr(1), ParamStr(2));
  try
    Worker.Start;
    Worker.WaitFor;
    if Worker.Error <> '' then raise Exception.Create(Worker.Error);
    Assert(Worker.IndexUpdated and Worker.Success);
  finally
    Worker.Free;
  end;
end.
