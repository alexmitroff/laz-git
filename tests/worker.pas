program Worker;

{$mode objfpc}{$H+}

uses
  cthreads, SysUtils, uWorker;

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
end.
