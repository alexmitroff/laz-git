unit LazGitPlatform;

{$mode objfpc}{$H+}

interface

{$IFDEF LINUX}
uses
  LazGitPlatformLinux;

type
  TGitProcessPlatform = TLinuxGitProcess;
  TGitFilePlatform = TLinuxGitFiles;
  TGitWatcher = TLinuxGitWatcher;
{$ELSE}
  {$FATAL LazGit platform support is not implemented for this target}
{$ENDIF}

// Returns a closed file ready for Git. The caller must delete it after use.
function WriteGitTempFile(const Contents: string): string;

implementation

uses
  SysUtils;

function WriteGitTempFile(const Contents: string): string;
var
  Handle: THandle;
begin
  Handle := TGitFilePlatform.CreateTempFile(Result);
  try
    try
      if (Contents <> '') and
         (FileWrite(Handle, Contents[1], Length(Contents)) <> Length(Contents)) then
        raise EInOutError.Create('Could not write Git temporary file');
    finally
      FileClose(Handle);
    end;
  except
    DeleteFile(Result);
    raise;
  end;
end;

end.
