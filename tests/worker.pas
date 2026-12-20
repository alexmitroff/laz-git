program Worker;

{$mode objfpc}{$H+}

uses
  cthreads, SysUtils, uWorker, uStatus;

type
  TOutputWorker = class(TGitWorker)
  protected
    procedure Lookup; override;
  end;

procedure TOutputWorker.Lookup;
var
  Output: string;
  Size: string;
begin
  Size := IntToStr(MaxGitOutputBytes);
  if not RunGit(GetCurrentDir, [Size, 'streams'], StringOfChar('a', 131072), Output)
    or (Output <> StringOfChar('a', 131072)) then
    raise Exception.Create('Git diagnostics contaminated stdout');
  if not RunGit(GetCurrentDir, [Size], '', Output) or
    (Length(Output) <> MaxGitOutputBytes) then
    raise Exception.Create('Output at the limit must be accepted');
  try
    if RunGit(GetCurrentDir, [Size, 'overflow'], '', Output) then
      raise Exception.Create('Oversized output accepted');
    raise Exception.Create('Expected an output limit error');
  except
    on EGitOutputLimit do
      if Output <> '' then raise Exception.Create('Partial output retained');
  end;
end;

procedure CheckIndexFailure(Unstage: Boolean);
var
  Item: TFileStatus;
  Action: TIndexWorker;
begin
  Item := Default(TFileStatus);
  Item.Path := 'unit.pas';
  Action := TIndexWorker.Create(GetCurrentDir, [Item], Unstage);
  try
    Action.Start;
    Action.WaitFor;
    if Action.Success then raise Exception.Create('Failed refresh accepted');
    if Unstage then
    begin
      if Action.Error <> 'reset failed' then
        raise Exception.Create('Refresh masked the index write error');
    end
    else
    begin
      if not (Action.FatalException is EGitOutputLimit) then
        raise Exception.Create('Expected a status output limit exception');
      if (Pos('Git index updated', Action.Error) <> 1) or
        (Pos(Action.FailureMessage, Action.Error) = 0) then
        raise Exception.Create('Missing write outcome or refresh error');
    end;
  finally
    Action.Free;
  end;
end;

procedure CheckShutdown(const Phase: string);
var
  Item: TFileStatus;
  Action: TIndexWorker;
  Start: QWord;
begin
  Item := Default(TFileStatus);
  Item.Path := Phase;
  Action := TIndexWorker.Create(GetCurrentDir, [Item], False);
  try
    Action.Start;
    Start := GetTickCount64;
    while not FileExists(Phase) do
    begin
      if Action.Finished or (GetTickCount64 - Start > 3000) then
        raise Exception.Create('Did not reach ' + Phase);
      Sleep(5);
    end;
    Start := GetTickCount64;
    Action.FinishWrite;
    if GetTickCount64 - Start > 1500 then
      raise Exception.Create('Shutdown waited for status');
    if Assigned(Action.FatalException) then raise Exception.Create(Action.FailureMessage);
    if not FileExists('written') then raise Exception.Create('Index write interrupted');
    if (Phase = 'writing') and FileExists('refreshing') then
      raise Exception.Create('Shutdown started a new status read');
  finally
    Action.Free;
  end;
end;

var
  Probe: TOutputWorker;
begin
  Probe := TOutputWorker.Create(True);
  try
    Probe.Start;
    Probe.WaitFor;
    if Assigned(Probe.FatalException) then
      raise Exception.Create(Exception(Probe.FatalException).Message);
  finally
    Probe.Free;
  end;
  CheckIndexFailure(False);
  CheckIndexFailure(True);
  CheckShutdown('writing');
  CheckShutdown('refreshing');
end.
