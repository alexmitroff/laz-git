unit LazGitPlatform;

{$mode objfpc}{$H+}

interface

{$IFDEF UNIX}
uses
  LazGitPlatformUnix;

type
  TGitProcessPlatform = TUnixGitProcess;
{$ELSE}
  {$FATAL Git process support is not implemented for this target}
{$ENDIF}

implementation

end.
