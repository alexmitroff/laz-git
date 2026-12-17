unit uLinux;

{$mode objfpc}{$H+}

interface

type
  TLinuxGitFont = class
  public
    class function RegisterFont(Data: Pointer; Size: SizeInt): Boolean; static;
  end;

  TLinuxGitFiles = class
  public
    class function CreateTempFile(out FileName: string): THandle; static;
  end;

  TLinuxGitProcess = class
  public
    class function FindGit: string; static;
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

function MakeTempFile(Template: PChar): cint; cdecl; external 'c' name 'mkstemp';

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
