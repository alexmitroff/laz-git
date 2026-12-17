program Gutter;

{$mode objfpc}{$H+}

uses
  cthreads, SysUtils, uDiff;

var
  Worker: TDiffWorker;
  Buffer, Line: string;
  I: Integer;
begin
  Buffer := '';
  while not EOF do
  begin
    ReadLn(Line);
    Buffer := Buffer + Line + #10;
  end;
  Worker := TDiffWorker.Create(ParamStr(1), Buffer);
  try
    Worker.Start;
    Worker.WaitFor;
    if Assigned(Worker.FatalException) then
      raise Exception.Create(Exception(Worker.FatalException).Message);
    for I := 0 to High(Worker.Changes) do
    begin
      if gcAdded in Worker.Changes[I] then Write('A', I);
      if gcUntracked in Worker.Changes[I] then Write('U', I);
      if gcModified in Worker.Changes[I] then Write('M', I);
      if gcDeletedAfter in Worker.Changes[I] then Write('D', I);
    end;
  finally
    Worker.Free;
  end;
end.
