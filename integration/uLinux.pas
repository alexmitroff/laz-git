unit uLinux;

{$mode objfpc}{$H+}

interface

uses
  Process;

type
  TLinuxGitFont = class
  public
    class function RegisterFont(Data: Pointer; Size: SizeInt): Boolean; static;
  end;

  TLinuxGitFiles = class
  public
    class function RegularMode(const Path: string): string; static;
    class function CreateTempFile(out FileName: string): THandle; static;
    class function ReadSnapshot(const Path: string; Limit: Integer): string; static;
  end;

  TLinuxGitProcess = class
  private
    class procedure CreateGroup(Sender: TObject);
  public
    class function FindGit: string; static;
    class procedure Start(Git: TProcess); static;
    class procedure Stop(Git: TProcess); static;
    class procedure PrepareThread; static;
    class procedure PrepareInput(Handle: THandle); static;
    // Positive: bytes written. Zero: retry later. Negative: pipe failed.
    class function WriteInput(Handle: THandle; const Data; Count: SizeInt): SizeInt; static;
  end;

  TLinuxGitWatcher = class
  private
    FWatchFD: Integer;
    FActive: Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Watch(Path: string);
    function HasChanges: Boolean;
    property Active: Boolean read FActive;
  end;

implementation

uses
  SysUtils, BaseUnix, Linux, Dynlibs;

class function TLinuxGitFiles.RegularMode(const Path: string): string;
var
  Info: Stat;
begin
  Info := Default(Stat);
  if (fpLStat(Path, Info) <> 0) or not fpS_ISREG(Info.st_mode) then
    raise EInOutError.Create('Line staging requires a regular file.');
  if (Info.st_mode and &100) <> 0 then Result := '100755' else Result := '100644';
end;

function MemFdCreate(Name: PChar; Flags: cuint): cint; cdecl; external 'c' name 'memfd_create';

var
  FontFD: cint = -1;

procedure RefreshFontMap;
var
  Pango: TLibHandle;
  DefaultMap: function: Pointer; cdecl;
  ConfigChanged: procedure(Map: Pointer); cdecl;
begin
  // GTK can cache the font map before Lazarus registers design-time packages.
  Pango := LoadLibrary('libpangocairo-1.0.so.0');
  if Pango = NilHandle then Exit;
  try
    Pointer(DefaultMap) := GetProcedureAddress(Pango, 'pango_cairo_font_map_get_default');
    Pointer(ConfigChanged) := GetProcedureAddress(Pango, 'pango_fc_font_map_config_changed');
    if Assigned(DefaultMap) and Assigned(ConfigChanged) then
      ConfigChanged(DefaultMap());
  finally
    UnloadLibrary(Pango);
  end;
end;

class function TLinuxGitFont.RegisterFont(Data: Pointer; Size: SizeInt): Boolean;
const
  MFD_CLOEXEC = 1;
var
  FontConfig: TLibHandle;
  AddFont: function(Config: Pointer; FileName: PChar): cint; cdecl;
  FD: cint;
begin
  if FontFD >= 0 then Exit(True);
  Result := False;
  FontConfig := LoadLibrary('libfontconfig.so.1');
  if FontConfig = NilHandle then Exit;
  try
    Pointer(AddFont) := GetProcedureAddress(FontConfig, 'FcConfigAppFontAddFile');
    if not Assigned(AddFont) then Exit;
    FD := MemFdCreate('LazGitIcons', MFD_CLOEXEC);
    if FD < 0 then Exit;
    // Fontconfig reopens the file on demand. Keep it in memory until IDE exit.
    if (fpWrite(FD, Data^, Size) = Size) and
      (AddFont(nil, PChar('/proc/self/fd/' + IntToStr(FD))) <> 0) then
    begin
      FontFD := FD;
      RefreshFontMap;
      Result := True;
    end
    else
      fpClose(FD);
  finally
    UnloadLibrary(FontConfig);
  end;
end;

class function TLinuxGitFiles.ReadSnapshot(const Path: string; Limit: Integer): string;
var
  FD: cint;
  Info: Stat;
  Count, Offset: SizeInt;
begin
  // A file may have been replaced by a pipe or a symlink since git status.
  FD := fpOpen(PChar(Path), O_RDONLY or O_NONBLOCK or O_NOFOLLOW or O_CLOEXEC);
  if FD < 0 then raise EInOutError.Create('Cannot open working tree file');
  try
    Info := Default(Stat);
    if (fpFStat(FD, Info) <> 0) or not FPS_ISREG(Info.st_mode) then
      raise EInOutError.Create('Only regular files can be compared');
    if Info.st_size > Limit then raise EInOutError.Create('File too large for diff preview');
    Result := '';
    SetLength(Result, Info.st_size);
    Offset := 0;
    while Offset < Length(Result) do
    begin
      Count := fpRead(FD, Result[Offset + 1], Length(Result) - Offset);
      if Count <= 0 then raise EInOutError.Create('Cannot read working tree file');
      Inc(Offset, Count);
    end;
  finally
    fpClose(FD);
  end;
end;

function MakeTempFile(Template: PChar): cint; cdecl; external 'c' name 'mkstemp';
function SetProcessGroup(PID, Group: TPid): cint; cdecl; external 'c' name 'setpgid';

class function TLinuxGitFiles.CreateTempFile(out FileName: string): THandle;
begin
  FileName := GetTempDir + 'lazgit-XXXXXX';
  Result := MakeTempFile(PChar(FileName));
  if Result < 0 then RaiseLastOSError;
end;

class function TLinuxGitProcess.FindGit: string;
begin
  Result := FileSearch('git', GetEnvironmentVariable('PATH'), []);
end;

class procedure TLinuxGitProcess.CreateGroup(Sender: TObject);
begin
  // After fork, only use async-signal-safe calls until exec.
  if SetProcessGroup(0, 0) <> 0 then fpExit(127);
end;

class procedure TLinuxGitProcess.Start(Git: TProcess);
begin
  Git.OnForkEvent := @CreateGroup;
  Git.Execute;
end;

class procedure TLinuxGitProcess.Stop(Git: TProcess);
var
  PID: TPid;
begin
  if not Git.Running then Exit;
  PID := Git.ProcessID;
  // Cancellation can arrive before the child's fork callback runs.
  if (PID <= 1) or (fpKill(-PID, SIGTERM) <> 0) then
  begin
    Git.Terminate(1);
    Exit;
  end;
  // Keep the leader unreaped until the last signal so its PID cannot be reused.
  Sleep(50);
  if (fpKill(-PID, SIGKILL) <> 0) and (fpGetErrno <> ESysESRCH) then
    Git.Terminate(1)
  else
    Git.WaitOnExit;
end;

class procedure TLinuxGitProcess.PrepareThread;
var
  Signals: TSigSet;
begin
  // An early Git exit must not deliver SIGPIPE to the IDE.
  Signals := Default(TSigSet);
  fpSigAddSet(Signals, SIGPIPE);
  fpSigProcMask(SIG_BLOCK, @Signals, nil);
end;

class procedure TLinuxGitProcess.PrepareInput(Handle: THandle);
var
  Flags: Integer;
begin
  Flags := fpFcntl(Handle, F_GETFL);
  if (Flags < 0) or (fpFcntl(Handle, F_SETFL, Flags or O_NONBLOCK) < 0) then
    RaiseLastOSError;
end;

class function TLinuxGitProcess.WriteInput(Handle: THandle; const Data; Count: SizeInt): SizeInt;
begin
  Result := fpWrite(Handle, Data, Count);
  if (Result < 0) and (fpGetErrno in [ESysEAGAIN, ESysEINTR]) then Result := 0;
end;

// FPC 3.2.2 on x86-64 maps inotify_init1 to inotify_init, losing O_NONBLOCK.
function InitWatch(Flags: cint): cint; cdecl; external 'c' name 'inotify_init1';

constructor TLinuxGitWatcher.Create;
begin
  inherited Create;
  FWatchFD := InitWatch(IN_NONBLOCK or IN_CLOEXEC);
end;

destructor TLinuxGitWatcher.Destroy;
begin
  if FWatchFD >= 0 then fpClose(FWatchFD);
  inherited Destroy;
end;

procedure TLinuxGitWatcher.Watch(Path: string);
var
  Parent: string;
  Mask: cuint32;
begin
  if FWatchFD < 0 then Exit;
  Mask := IN_CLOSE_WRITE or IN_MOVE_SELF or IN_DELETE_SELF or IN_ATTRIB;
  while Path <> '' do
  begin
    if inotify_add_watch(FWatchFD, PChar(Path), Mask) >= 0 then
    begin
      FActive := True;
      Exit;
    end;
    // Unborn and packed branches have no loose ref until the next commit.
    if fpGetErrno <> ESysENOENT then Exit;
    Parent := ExtractFileDir(Path);
    if Parent = Path then Exit;
    Path := Parent;
    Mask := IN_CREATE or IN_MOVED_TO or IN_MOVE_SELF or IN_DELETE_SELF;
  end;
end;

function TLinuxGitWatcher.HasChanges: Boolean;
type
  TEventBuffer = array[0..511] of Byte;
var
  Event: TEventBuffer;
begin
  // Allow space for the filename in directory events. Reads never block.
  Event := Default(TEventBuffer);
  Result := FActive and (fpRead(FWatchFD, Event, SizeOf(Event)) > 0);
end;

finalization
  if FontFD >= 0 then fpClose(FontFD);

end.
