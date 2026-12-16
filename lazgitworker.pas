unit LazGitWorker;

{$mode objfpc}{$H+}

interface

uses
  Classes;

type
  TGitWorker = class(TThread)
  protected
    procedure Execute; override;
    procedure Lookup; virtual; abstract;
    function RunGit(const Exe, Dir: string; const Args: array of string;
      const Input: string; out Output: string; ExpectedExitCode: Integer = 0): Boolean;
  end;

implementation

uses
  SysUtils, Process, BaseUnix;

procedure TGitWorker.Execute;
var
  Signals: TSigSet;
begin
  // An early Git exit must not deliver SIGPIPE to the IDE.
  Signals := Default(TSigSet);
  fpSigAddSet(Signals, SIGPIPE);
  fpSigProcMask(SIG_BLOCK, @Signals, nil);
  Lookup;
end;

function TGitWorker.RunGit(const Exe, Dir: string; const Args: array of string;
  const Input: string; out Output: string; ExpectedExitCode: Integer): Boolean;
type
  TChunk = array[0..8191] of Byte;
var
  Git: TProcess;
  Chunk: TChunk;
  Count, Flags: Integer;
  Sent: SizeInt;
  StartTime: QWord;
  Progress: Boolean;
begin
  Result := False;
  Output := '';
  if Terminated then Exit;
  Git := TProcess.Create(nil);
  try
    Git.Executable := Exe;
    Git.CurrentDirectory := Dir;
    Git.Options := [poUsePipes, poStderrToOutput];
    Git.Parameters.AddStrings(Args);
    Git.Execute;
    try
      // Feed stdin and drain output together, even for buffers larger than a pipe.
      Flags := fpFcntl(Git.Input.Handle, F_GETFL);
      if (Flags < 0) or (fpFcntl(Git.Input.Handle, F_SETFL, Flags or O_NONBLOCK) < 0) then
        RaiseLastOSError;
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
          Count := fpWrite(Git.Input.Handle, Input[Sent + 1], Length(Input) - Sent);
          if Count > 0 then
          begin
            Inc(Sent, Count);
            Progress := True;
          end
          else if not (fpGetErrno in [ESysEAGAIN, ESysEINTR]) then Exit;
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
