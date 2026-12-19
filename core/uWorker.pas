unit uWorker;

{$mode objfpc}{$H+}

interface

uses
  Classes, Process, SysUtils;

const
  MaxGitOutputBytes = 16 * 1024 * 1024;

type
  EGitOutputLimit = class(EProcess);

  TGitWorker = class(TThread)
  private
    FExecutable: string;
    function ExchangeData(Git: TProcess; const Input: string; out Output: string): Boolean;
  protected
    property Executable: string read FExecutable;
    procedure Execute; override;
    procedure Lookup; virtual; abstract;
    function RunGit(const Dir: string; const Args: array of string;
      const Input: string; out Output: string; ExpectedExitCode: Integer = 0): Boolean;
    function DiffText(const Dir, Before, After: string; const Options: TStringArray;
      out Patch: string): Boolean;
  public
    property Terminated;
    function FailureMessage: string;
  end;

implementation

uses
  uPlatform;

function TGitWorker.DiffText(const Dir, Before, After: string; const Options: TStringArray;
  out Patch: string): Boolean;
var
  Temp: string;
  Args: TStringArray;
begin
  // Only the original goes into a private temporary file. Send edits on stdin.
  Temp := WriteGitTempFile(Before);
  try
    Args := ['diff', '--no-index', '--no-color', '--no-ext-diff', '--no-textconv', '--text'];
    Args := Concat(Args, Options, ['--', Temp, '-']);
    // --no-index returns 1 when differences exist.
    Result := RunGit(Dir, Args, After, Patch, 1);
  finally
    if not DeleteFile(Temp) then raise EInOutError.Create('Cannot remove temporary diff file');
  end;
end;

function TGitWorker.FailureMessage: string;
begin
  Assert(Finished, 'Worker failure read before completion');
  Result := '';
  if not Assigned(FatalException) then Exit;
  if FatalException is Exception then Result := Exception(FatalException).Message;
  if Result = '' then Result := FatalException.ClassName;
end;

procedure TGitWorker.Execute;
begin
  TGitProcessPlatform.PrepareThread;
  FExecutable := TGitProcessPlatform.FindGit;
  Lookup;
end;

function TGitWorker.ExchangeData(Git: TProcess; const Input: string;
  out Output: string): Boolean;
type
  TChunk = array[0..8191] of Byte;
var
  Chunk: TChunk;
  Count, Sent: SizeInt;
  StartTime: QWord;
  Progress: Boolean;
begin
  Result := False;
  Output := '';
  // Feed stdin and drain output together, even for buffers larger than a pipe.
  TGitProcessPlatform.PrepareInput(Git.Input.Handle);
  Sent := 0;
  Chunk := Default(TChunk);
  StartTime := GetTickCount64;
  repeat
    if Terminated then Exit;
    if GetTickCount64 - StartTime > 15000 then
      raise EProcess.Create('Git lookup timed out');
    Progress := False;
    if Sent < Length(Input) then
    begin
      Count := TGitProcessPlatform.WriteInput(Git.Input.Handle, Input[Sent + 1], Length(Input) - Sent);
      if Count < 0 then Exit;
      if Count > 0 then
      begin
        Assert(Count <= Length(Input) - Sent, 'Pipe write exceeded remaining input');
        Inc(Sent, Count);
        Progress := True;
      end;
    end;
    if (Sent = Length(Input)) and Assigned(Git.Input) then Git.CloseInput;
    if Git.Output.NumBytesAvailable > 0 then
    begin
      Count := Git.Output.Read(Chunk, SizeOf(Chunk));
      if Count <= 0 then Exit;
      // stdout and stderr share this pipe. Never parse a truncated Git response.
      if Count > MaxGitOutputBytes - Length(Output) then
      begin
        Output := '';
        raise EGitOutputLimit.CreateFmt('Git output exceeded %d MiB',
          [MaxGitOutputBytes div (1024 * 1024)]);
      end;
      SetLength(Output, Length(Output) + Count);
      Move(Chunk, Output[Length(Output) - Count + 1], Count);
      Progress := True;
    end;
    if not Progress then
    begin
      if not Git.Running and (Git.Output.NumBytesAvailable = 0) then Break;
      Sleep(5);
    end;
  until False;
  Result := True;
end;

function TGitWorker.RunGit(const Dir: string; const Args: array of string;
  const Input: string; out Output: string; ExpectedExitCode: Integer): Boolean;
var
  Git: TProcess;
begin
  Result := False;
  Output := '';
  if Terminated or (FExecutable = '') then Exit;
  Git := TProcess.Create(nil);
  try
    Git.Executable := FExecutable;
    Git.CurrentDirectory := Dir;
    Git.Options := [poUsePipes, poStderrToOutput];
    Git.Parameters.AddStrings(Args);
    TGitProcessPlatform.Start(Git);
    try
      if ExchangeData(Git, Input, Output) then
        Result := Git.ExitCode = ExpectedExitCode;
    finally
      TGitProcessPlatform.Stop(Git);
    end;
  finally
    Git.Free;
  end;
end;

end.
