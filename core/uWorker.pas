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
    function ExchangeData(Git: TProcess; const Input: string; out Output, Errors: string): Boolean;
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
  Pipes, uPlatform;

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

function Drain(Pipe: TInputPipeStream; var Data: string; OtherSize: SizeInt): Boolean;
type
  TChunk = array[0..8191] of Byte;
var
  Chunk: TChunk;
  Count: SizeInt;
begin
  Result := Pipe.NumBytesAvailable > 0;
  if not Result then Exit;
  Chunk := Default(TChunk);
  Count := Pipe.Read(Chunk, SizeOf(Chunk));
  if Count <= 0 then raise EProcess.Create('Cannot read Git output');
  if Count > MaxGitOutputBytes - Length(Data) - OtherSize then
    raise EGitOutputLimit.CreateFmt('Git output exceeded %d MiB',
      [MaxGitOutputBytes div (1024 * 1024)]);
  SetLength(Data, Length(Data) + Count);
  Move(Chunk, Data[Length(Data) - Count + 1], Count);
end;

function TGitWorker.ExchangeData(Git: TProcess; const Input: string;
  out Output, Errors: string): Boolean;
var
  Count, Sent: SizeInt;
  StartTime: QWord;
  Progress: Boolean;
begin
  Result := False;
  Output := '';
  Errors := '';
  // Feed stdin and drain output together, even for buffers larger than a pipe.
  TGitProcessPlatform.PrepareInput(Git.Input.Handle);
  Sent := 0;
  StartTime := GetTickCount64;
  repeat
    if Terminated then Exit;
    if GetTickCount64 - StartTime > 15000 then
      raise EProcess.Create('Git lookup timed out');
    Progress := False;
    if Assigned(Git.Input) and (Sent < Length(Input)) then
    begin
      Count := TGitProcessPlatform.WriteInput(Git.Input.Handle, Input[Sent + 1], Length(Input) - Sent);
      if Count < 0 then Git.CloseInput;
      if Count > 0 then
      begin
        Assert(Count <= Length(Input) - Sent, 'Pipe write exceeded remaining input');
        Inc(Sent, Count);
        Progress := True;
      end;
    end;
    if (Sent = Length(Input)) and Assigned(Git.Input) then Git.CloseInput;
    if Drain(Git.Output, Output, Length(Errors)) then Progress := True;
    if Drain(Git.Stderr, Errors, Length(Output)) then Progress := True;
    if not Progress then
    begin
      if not Git.Running and (Git.Output.NumBytesAvailable = 0)
        and (Git.Stderr.NumBytesAvailable = 0) then Break;
      Sleep(1);
    end;
  until False;
  Result := Sent = Length(Input);
end;

function TGitWorker.RunGit(const Dir: string; const Args: array of string;
  const Input: string; out Output: string; ExpectedExitCode: Integer): Boolean;
var
  Git: TProcess;
  Data, Errors: string;
begin
  Result := False;
  Output := '';
  if Terminated or (FExecutable = '') then Exit;
  Git := TProcess.Create(nil);
  try
    Git.Executable := FExecutable;
    Git.CurrentDirectory := Dir;
    Git.Options := [poUsePipes];
    Git.Parameters.AddStrings(Args);
    TGitProcessPlatform.Start(Git);
    try
      if ExchangeData(Git, Input, Data, Errors) then
        Result := Git.ExitCode = ExpectedExitCode;
      if Result then Output := Data else Output := Errors;
    finally
      TGitProcessPlatform.Stop(Git);
    end;
  finally
    Git.Free;
  end;
end;

end.
