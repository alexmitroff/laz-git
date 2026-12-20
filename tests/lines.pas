program Lines;

{$mode objfpc}{$H+}

uses
  cthreads, SysUtils, uComparison, uLineIndex;

var
  Request: TComparisonRequest;
  Snapshot: TComparisonSnapshot;
  Diff: TComparisonWorker;
  WriteLines: TLineIndexWorker;
begin
  Request.Root := GetCurrentDir;
  Request.Item.Path := ParamStr(1);
  Request.Staged := ParamStr(2) = 'unstage';
  Request.Item.IndexCode := ParamStr(3)[1];
  if Request.Item.IndexCode in ['R', 'C'] then Request.Item.OriginalPath := ParamStr(7);
  Request.Item.WorkTreeCode := ParamStr(3)[2];
  Request.HasBuffer := ParamStr(6) = 'buffer';
  if Request.HasBuffer then Request.Buffer := ParamStr(7);
  Diff := TComparisonWorker.Create(Request);
  try
    Diff.Start;
    Diff.WaitFor;
    if Assigned(Diff.FatalException) then raise Exception.Create(Diff.FailureMessage);
    Snapshot := Diff.Snapshot;
  finally
    Diff.Free;
  end;
  if ParamStr(6) = 'stale' then Snapshot.IndexID := StringOfChar('0', Length(Snapshot.IndexID));
  if ParamStr(6) = 'mode' then Snapshot.IndexMode := '100755';
  if ParamStr(6) = 'disk' then Snapshot.Disk := 'previous version';
  if ParamStr(6) = 'head' then Snapshot.HeadEntry := 'previous version';
  WriteLines := TLineIndexWorker.Create(Request, Snapshot, StrToInt(ParamStr(4)) - 1,
    StrToInt(ParamStr(5)) - 1);
  try
    WriteLines.Start;
    WriteLines.WaitFor;
    if not WriteLines.IndexUpdated or not WriteLines.Success or (WriteLines.Error <> '') then
      raise Exception.Create(WriteLines.Error);
  finally
    WriteLines.Free;
  end;
end.
