program Blame;

{$mode objfpc}{$H+}

uses
  cthreads, SysUtils, LazGitBlame;

var
  Snapshot: TBlameSnapshot;
  Worker: TBlameWorker;
  Line: string;
begin
  Snapshot.FileName := ParamStr(1);
  Snapshot.FirstLine := StrToInt(ParamStr(2));
  Snapshot.LastLine := StrToIntDef(ParamStr(3), Snapshot.FirstLine);
  while not EOF do
  begin
    ReadLn(Line);
    Snapshot.Buffer := Snapshot.Buffer + Line + #10;
  end;
  Worker := TBlameWorker.Create(Snapshot);
  try
    Worker.Start;
    if ParamStr(3) = '--cancel' then
    begin
      while not FileExists('started') and not Worker.Finished do Sleep(5);
      Worker.Terminate;
    end;
    Worker.WaitFor;
    if Assigned(Worker.FatalException) then
      raise Exception.Create(Exception(Worker.FatalException).Message);
    for Line in Worker.Page do WriteLn(Line);
  finally
    Worker.Free;
  end;
end.
