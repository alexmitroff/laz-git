unit uPlatform;

{$mode objfpc}{$H+}

interface

{$IF DEFINED(LINUX)}
uses
  uLinux;

type
  TGitProcessPlatform = TLinuxGitProcess;
  TGitFilePlatform = TLinuxGitFiles;
  TGitFontPlatform = TLinuxGitFont;
  TGitWatcher = TLinuxGitWatcher;
{$ELSEIF DEFINED(DARWIN)}
uses
  uDarwin;

type
  TGitProcessPlatform = TDarwinGitProcess;
  TGitFilePlatform = TDarwinGitFiles;
  TGitFontPlatform = TDarwinGitFont;
  TGitWatcher = TDarwinGitWatcher;
{$ELSEIF DEFINED(WINDOWS)}
uses
  uWindows;

type
  TGitProcessPlatform = TWindowsGitProcess;
  TGitFilePlatform = TWindowsGitFiles;
  TGitFontPlatform = TWindowsGitFont;
  TGitWatcher = TWindowsGitWatcher;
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
