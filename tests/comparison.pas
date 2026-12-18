program Comparison;

{$mode objfpc}{$H+}

uses
  cthreads, SysUtils, uComparison;

procedure CheckBounds(const Actual: TChangeBounds; const Expected: array of Integer);
var
  I: Integer;
begin
  Assert(Length(Actual) = Length(Expected), 'Wrong number of highlight boundaries');
  for I := 0 to High(Expected) do
    Assert(Actual[I] = Expected[I], 'Incorrect highlight column');
end;

procedure CheckInlineChanges(const Rows: TComparisonLines);
begin
  Assert(Length(Rows) = 10);
  CheckBounds(Rows[0].OldBounds, [2, 3, 7, 8]);
  CheckBounds(Rows[0].NewBounds, [2, 3, 7, 8]);
  CheckBounds(Rows[2].OldBounds, []);
  CheckBounds(Rows[2].NewBounds, [9, 11]);
  CheckBounds(Rows[4].OldBounds, [2, 4]);
  CheckBounds(Rows[4].NewBounds, [2, 4]);
  CheckBounds(Rows[6].OldBounds, [2, 6]);
  CheckBounds(Rows[6].NewBounds, []);
  // Git may match "bcd" across a line break on the old side.
  CheckBounds(Rows[8].OldBounds, []);
  CheckBounds(Rows[9].NewBounds, [4, 5]);
end;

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
    if Request.Item.Path = 'spans' then CheckInlineChanges(Worker.Rows);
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
