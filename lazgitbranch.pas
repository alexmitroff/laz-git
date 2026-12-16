unit LazGitBranch;

{$mode objfpc}{$H+}

interface

uses
  Classes, StdCtrls, ExtCtrls, ComCtrls, LazGitWorker;

type
  TBranchWorker = class(TGitWorker)
  private
    FDirectory, FBranch, FCommit: string;
    FWatchFD: Integer;
    FWatching: Boolean;
    procedure WatchRef(Path: string);
  protected
    procedure Lookup; override;
  public
    constructor Create(const Directory: string; WatchFD: Integer);
    property Branch: string read FBranch;
  end;

  TLazGitBranch = class(TLabel)
  private
    FDirectory, FCommit: string;
    FHasBranch: Boolean;
    FOnBranchChanged: TNotifyEvent;
    FTimer: TTimer;
    FWorker: TBranchWorker;
    FBar: TStatusBar;
    FWatchFD: Integer;
    procedure ScheduleRefresh;
    procedure BarVisibilityChanged(Sender: TObject);
    procedure CheckResult(Sender: TObject);
    procedure SetBranch(const Value: string);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure UpdateBranch(const FileName: string; Force: Boolean);
    property OnBranchChanged: TNotifyEvent read FOnBranchChanged write FOnBranchChanged;
  end;

implementation

uses
  SysUtils, Controls, Math, Graphics, BaseUnix, Linux;

const
  UnknownBranch = '¯\_(ツ)_/¯';

// FPC 3.2.2 on x86-64 maps inotify_init1 to inotify_init, losing O_NONBLOCK.
function InitWatch(Flags: cint): cint; cdecl; external 'c' name 'inotify_init1';

constructor TBranchWorker.Create(const Directory: string; WatchFD: Integer);
begin
  inherited Create(True);
  FDirectory := Directory;
  FWatchFD := WatchFD;
  FBranch := UnknownBranch;
end;

procedure TBranchWorker.WatchRef(Path: string);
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
      FWatching := True;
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

procedure TBranchWorker.Lookup;
var
  Exe, Output: string;
begin
  if FDirectory = '' then Exit;
  Exe := FileSearch('git', GetEnvironmentVariable('PATH'), []);
  if Exe = '' then Exit;
  // Resolve the worktree-specific HEAD and watch it before reading the branch.
  if not RunGit(Exe, FDirectory, ['rev-parse', '--absolute-git-dir'], '', Output) then Exit;
  WatchRef(TrimRight(Output) + '/HEAD');
  // symbolic-ref also works before the first commit. Detached HEAD has no branch.
  if RunGit(Exe, FDirectory, ['symbolic-ref', '--quiet', 'HEAD'], '', Output) then
  begin
    // Linked worktrees keep branch refs in the shared Git directory.
    FBranch := Trim(Output);
    if RunGit(Exe, FDirectory, ['rev-parse', '--path-format=absolute', '--git-path',
      FBranch], '', Output) then WatchRef(TrimRight(Output));
    if Pos('refs/heads/', FBranch) = 1 then Delete(FBranch, 1, Length('refs/heads/'));
    if RunGit(Exe, FDirectory, ['rev-parse', '--verify', '--quiet', 'HEAD'], '', Output) then
      FCommit := Trim(Output);
  end
  else if RunGit(Exe, FDirectory, ['rev-parse', '--short', 'HEAD'], '', Output) then
  begin
    FBranch := Trim(Output);
    FCommit := FBranch;
  end;
end;

constructor TLazGitBranch.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FWatchFD := -1;
  FBar := AOwner as TStatusBar;
  Parent := FBar.Parent;
  Visible := FBar.Visible;
  FBar.AddHandlerOnVisibleChanged(@BarVisibilityChanged);
  AutoSize := False;
  ShowAccelChar := False;
  Alignment := taCenter;
  Layout := tlCenter;
  Font.Assign(FBar.Font);
  // Lazarus addresses its built-in panels by index. Reserve space beside panel 0.
  AnchorParallel(akTop, 0, FBar);
  AnchorParallel(akBottom, 0, FBar);
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 50;
  FTimer.OnTimer := @CheckResult;
  SetBranch(UnknownBranch);
end;

destructor TLazGitBranch.Destroy;
begin
  FTimer.Enabled := False;
  if not (csDestroying in FBar.ComponentState) then
  begin
    FBar.RemoveHandlerOnVisibleChanged(@BarVisibilityChanged);
    FBar.BorderSpacing.Left := 0;
  end;
  FWorker.Free;
  if FWatchFD >= 0 then fpClose(FWatchFD);
  inherited Destroy;
end;

procedure TLazGitBranch.BarVisibilityChanged(Sender: TObject);
begin
  Visible := FBar.Visible;
end;

procedure TLazGitBranch.SetBranch(const Value: string);
begin
  Caption := Value;
  Hint := Value;
  ShowHint := True;
  Canvas.Font.Assign(Font);
  Width := Min(Canvas.TextWidth(Value) + Scale96ToFont(16), Scale96ToFont(220));
  FBar.BorderSpacing.Left := Width;
end;

procedure TLazGitBranch.UpdateBranch(const FileName: string; Force: Boolean);
var
  Dir: string;
begin
  Dir := ExtractFileDir(FileName);
  if not Force and (Dir = FDirectory) then Exit;
  if Dir <> FDirectory then
  begin
    FHasBranch := False;
    SetBranch(UnknownBranch);
  end;
  FDirectory := Dir;
  if Assigned(FWorker) then
  begin
    if FWorker.FDirectory <> Dir then FWorker.Terminate;
    Exit;
  end;
  ScheduleRefresh;
end;

procedure TLazGitBranch.ScheduleRefresh;
begin
  // Git usually replaces HEAD atomically. Discard the old inode's watch.
  if FWatchFD >= 0 then fpClose(FWatchFD);
  FWatchFD := -1;
  FTimer.Interval := 50;
  FTimer.Enabled := True;
end;

procedure TLazGitBranch.CheckResult(Sender: TObject);
type
  TEventBuffer = array[0..511] of Byte;
var
  Event: TEventBuffer;
  Watching, BranchChanged: Boolean;
begin
  if Assigned(FWorker) then
  begin
    if not FWorker.Finished then Exit;
    FWorker.WaitFor;
    if FWorker.Terminated or (FWorker.FDirectory <> FDirectory) then
    begin
      FreeAndNil(FWorker);
      ScheduleRefresh;
      Exit;
    end;
    BranchChanged := FHasBranch and
      ((Caption <> FWorker.Branch) or (FCommit <> FWorker.FCommit));
    FCommit := FWorker.FCommit;
    SetBranch(FWorker.Branch);
    FHasBranch := True;
    Watching := FWorker.FWatching;
    FreeAndNil(FWorker);
    FTimer.Interval := 250;
    FTimer.Enabled := Watching;
    if not Watching and (FWatchFD >= 0) then
    begin
      fpClose(FWatchFD);
      FWatchFD := -1;
    end;
    if BranchChanged and Assigned(FOnBranchChanged) then FOnBranchChanged(Self);
    Exit;
  end;
  if FWatchFD >= 0 then
  begin
    // Allow space for the filename in directory events. Reads never block.
    Event := Default(TEventBuffer);
    if fpRead(FWatchFD, Event, SizeOf(Event)) > 0 then ScheduleRefresh;
    Exit;
  end;
  FWatchFD := InitWatch(IN_NONBLOCK or IN_CLOEXEC);
  FWorker := TBranchWorker.Create(FDirectory, FWatchFD);
  FWorker.Start;
end;

end.
