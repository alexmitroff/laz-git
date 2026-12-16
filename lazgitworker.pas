unit LazGitWorker;

{$mode objfpc}{$H+}

interface

uses
  Classes;

type
  TGitWorker = class(TThread)
  private
    FExecutable: string;
  protected
    property Executable: string read FExecutable;
    procedure Execute; override;
    procedure Lookup; virtual; abstract;
    function RunGit(const Dir: string; const Args: array of string;
      const Input: string; out Output: string; ExpectedExitCode: Integer = 0): Boolean;
  end;

implementation

uses
  SysUtils, Process, LazGitPlatform;

procedure TGitWorker.Execute;
begin
  TGitProcessPlatform.PrepareThread;
  FExecutable := TGitProcessPlatform.FindGit;
  Lookup;
end;

function TGitWorker.RunGit(const Dir: string; const Args: array of string;
  const Input: string; out Output: string; ExpectedExitCode: Integer): Boolean;
type
  TChunk = array[0..8191] of Byte;
var
  Git: TProcess;
  Chunk: TChunk;
  Count, Sent: SizeInt;
  StartTime: QWord;
  Progress: Boolean;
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
    Git.Execute;
    try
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
            Inc(Sent, Count);
            Progress := True;
          end;
        end;
        if (Sent = Length(Input)) and Assigned(Git.Input) then Git.CloseInput;
        if Git.Output.NumBytesAvailable > 0 then
        begin
          Count := Git.Output.Read(Chunk, SizeOf(Chunk));
          if Count <= 0 then Exit;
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
      Result := Git.ExitCode = ExpectedExitCode;
    finally
      if Git.Running then Git.Terminate(1);
    end;
  finally
    Git.Free;
  end;
end;

end.
