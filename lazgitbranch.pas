unit LazGitBranch;

{$mode objfpc}{$H+}

interface

uses
  Classes, StdCtrls, ExtCtrls, ComCtrls, LazGitWorker, LazGitPlatform;

const
  UnknownBranch = '¯\_(ツ)_/¯';

type
  TBranchWorker = class(TGitWorker)
  private
    FDirectory, FBranch, FCommit: string;
    FWatcher: TGitWatcher;
  protected
    procedure Lookup; override;
  public
    constructor Create(const Directory: string; Watcher: TGitWatcher);
    property Branch: string read FBranch;
  end;

  TLazGitBranch = class(TLabel)
  private
    FDirectory, FCommit: string;
    FHasBranch: Boolean;
    FOnBranchChanged: TNotifyEvent;
    FOnCaptionChanged: TNotifyEvent;
    FTimer: TTimer;
    FWorker: TBranchWorker;
    FBar: TStatusBar;
    FWatcher: TGitWatcher;
    procedure ScheduleRefresh;
    procedure BarVisibilityChanged(Sender: TObject);
    procedure CheckResult(Sender: TObject);
    procedure SetBranch(const Value: string);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure UpdateBranch(const FileName: string; Force: Boolean);
    property OnBranchChanged: TNotifyEvent read FOnBranchChanged write FOnBranchChanged;
    property OnCaptionChanged: TNotifyEvent read FOnCaptionChanged write FOnCaptionChanged;
  end;

implementation

uses
  SysUtils, Controls, Math, Graphics;

constructor TBranchWorker.Create(const Directory: string; Watcher: TGitWatcher);
begin
  inherited Create(True);
  FDirectory := Directory;
  FWatcher := Watcher;
  FBranch := UnknownBranch;
end;

procedure TBranchWorker.Lookup;
var
  Output: string;
begin
  if (FDirectory = '') or (Executable = '') then Exit;
  // Resolve the worktree-specific HEAD and watch it before reading the branch.
  if not RunGit(FDirectory, ['rev-parse', '--absolute-git-dir'], '', Output) then Exit;
  FWatcher.Watch(IncludeTrailingPathDelimiter(TrimRight(Output)) + 'HEAD');
  // symbolic-ref also works before the first commit. Detached HEAD has no branch.
  if RunGit(FDirectory, ['symbolic-ref', '--quiet', 'HEAD'], '', Output) then
  begin
    // Linked worktrees keep branch refs in the shared Git directory.
    FBranch := Trim(Output);
    if RunGit(FDirectory, ['rev-parse', '--path-format=absolute', '--git-path',
      FBranch], '', Output) then FWatcher.Watch(TrimRight(Output));
    if Pos('refs/heads/', FBranch) = 1 then Delete(FBranch, 1, Length('refs/heads/'));
    if RunGit(FDirectory, ['rev-parse', '--verify', '--quiet', 'HEAD'], '', Output) then
      FCommit := Trim(Output);
  end
  else if RunGit(FDirectory, ['rev-parse', '--short', 'HEAD'], '', Output) then
  begin
    FBranch := Trim(Output);
    FCommit := FBranch;
  end;
end;

constructor TLazGitBranch.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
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
  FWatcher.Free;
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
  if Assigned(FOnCaptionChanged) then FOnCaptionChanged(Self);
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
  FreeAndNil(FWatcher);
  FTimer.Interval := 50;
  FTimer.Enabled := True;
end;

procedure TLazGitBranch.CheckResult(Sender: TObject);
var
  BranchChanged: Boolean;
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
    FreeAndNil(FWorker);
    FTimer.Interval := 250;
    FTimer.Enabled := FWatcher.Active;
    if not FWatcher.Active then FreeAndNil(FWatcher);
    if BranchChanged and Assigned(FOnBranchChanged) then FOnBranchChanged(Self);
    Exit;
  end;
  if Assigned(FWatcher) then
  begin
    if FWatcher.HasChanges then ScheduleRefresh;
    Exit;
  end;
  FWatcher := TGitWatcher.Create;
  FWorker := TBranchWorker.Create(FDirectory, FWatcher);
  FWorker.Start;
end;

end.
