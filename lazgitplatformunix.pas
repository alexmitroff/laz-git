unit LazGitPlatformUnix;

{$mode objfpc}{$H+}

interface

type
  TUnixGitFiles = class
  public
    class function CreateTempFile(out FileName: string): THandle; static;
  end;

  TUnixGitProcess = class
  public
    class function FindGit: string; static;
    class procedure PrepareThread; static;
    class procedure PrepareInput(Handle: THandle); static;
    // Positive: bytes written. Zero: retry later. Negative: pipe failed.
    class function WriteInput(Handle: THandle; const Data; Count: SizeInt): SizeInt; static;
  end;

implementation

uses
  SysUtils, BaseUnix;

function MakeTempFile(Template: PChar): cint; cdecl; external 'c' name 'mkstemp';

class function TUnixGitFiles.CreateTempFile(out FileName: string): THandle;
begin
  FileName := GetTempDir + 'lazgit-XXXXXX';
  Result := MakeTempFile(PChar(FileName));
  if Result < 0 then RaiseLastOSError;
end;

class function TUnixGitProcess.FindGit: string;
begin
  Result := FileSearch('git', GetEnvironmentVariable('PATH'), []);
end;

class procedure TUnixGitProcess.PrepareThread;
var
  Signals: TSigSet;
begin
  // An early Git exit must not deliver SIGPIPE to the IDE.
  Signals := Default(TSigSet);
  fpSigAddSet(Signals, SIGPIPE);
  fpSigProcMask(SIG_BLOCK, @Signals, nil);
end;

class procedure TUnixGitProcess.PrepareInput(Handle: THandle);
var
  Flags: Integer;
begin
  Flags := fpFcntl(Handle, F_GETFL);
  if (Flags < 0) or (fpFcntl(Handle, F_SETFL, Flags or O_NONBLOCK) < 0) then
    RaiseLastOSError;
end;

class function TUnixGitProcess.WriteInput(Handle: THandle; const Data; Count: SizeInt): SizeInt;
begin
  Result := fpWrite(Handle, Data, Count);
  if (Result < 0) and (fpGetErrno in [ESysEAGAIN, ESysEINTR]) then Result := 0;
end;

end.
