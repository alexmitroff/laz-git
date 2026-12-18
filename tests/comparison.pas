program Comparison;

{$mode objfpc}{$H+}

uses
  cthreads, SysUtils, uComparison;

var
  Request: TComparisonRequest;
  Worker: TComparisonWorker;
  Row: TComparisonLine;
begin
  Request.Root := GetCurrentDir;
  Request.Staged := ParamStr(1) = 'staged';
  Request.Item.Path := ParamStr(2);
  Request.Item.IndexCode := ParamStr(3)[1];
  Request.Item.WorkTreeCode := ParamStr(3)[2];
  Request.Item.OriginalPath := ParamStr(4);
  Request.HasBuffer := ParamCount = 5;
  Request.Buffer := ParamStr(5);
  Worker := TComparisonWorker.Create(Request);
  try
    Worker.Start;
    Worker.WaitFor;
    if Assigned(Worker.FatalException) then raise Exception.Create(Worker.FailureMessage);
    for Row in Worker.Rows do
    begin
      if Row.Changed then Write('*') else Write('=');
      if Row.OldNumber > 0 then Write(Row.OldNumber, ':', Worker.OldLines[Row.OldNumber - 1]);
      Write('|');
      if Row.NewNumber > 0 then Write(Row.NewNumber, ':', Worker.NewLines[Row.NewNumber - 1]);
      WriteLn;
    end;
  finally
    Worker.Free;
  end;
end.
