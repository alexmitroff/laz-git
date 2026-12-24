unit uProjects;

{$mode objfpc}{$H+}

interface

uses
  Classes, ExtCtrls, uBranch, uBranches, uWorker, uStatus;

type
  TGitActivity = (gaStarted, gaFinished);
  TGitActivityEvent = procedure(Activity: TGitActivity) of object;

  TLazGitProject = class(TComponent)
  private
    FRoot, FMessage: string;
    FBranch: TBranchTracker;
    function UnsavedFiles(const Targets: TFileStatuses): string;
  public
    constructor Create(AOwner: TComponent; const ARoot: string); reintroduce;
    function ContainsFile(const FileName: string): Boolean;
    function ConfirmDiscard(const Targets: TFileStatuses): Boolean;
    function ConfirmBranchSwitch(Check: TBranchCheckWorker; const Target: string): Boolean;
    property Root: string read FRoot;
    property Branch: TBranchTracker read FBranch;
    property CommitMessage: string read FMessage write FMessage;
  end;

  TRootWorker = class(TGitWorker)
  private
    FDirectory, FRoot: string;
  protected
    procedure Lookup; override;
  end;

  TLazGitProjects = class(TComponent)
  private
    FRoots, FPending: TStringList;
    FTimer: TTimer;
    FWorker: TRootWorker;
    FOnProjectAdded: TNotifyEvent;
    FOnActivity: TGitActivityEvent;
    procedure SetOnActivity(Handler: TGitActivityEvent);
    procedure EditorOpened(Sender: TObject);
    procedure CheckResult(Sender: TObject);
    function GetProject(Index: Integer): TLazGitProject;
    function GetCount: Integer;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure ScanEditors;
    property Count: Integer read GetCount;
    property Projects[Index: Integer]: TLazGitProject read GetProject; default;
    property OnProjectAdded: TNotifyEvent read FOnProjectAdded write FOnProjectAdded;
    property OnActivity: TGitActivityEvent read FOnActivity write SetOnActivity;
  end;

implementation

uses
  SysUtils, Controls, Dialogs, LazFileUtils, SrcEditorIntf, uWorkerResult;

constructor TLazGitProject.Create(AOwner: TComponent; const ARoot: string);
begin
  inherited Create(AOwner);
  FRoot := ARoot;
  FBranch := TBranchTracker.Create(Self);
  FBranch.UpdateDirectory(FRoot, False);
end;

function TLazGitProject.ContainsFile(const FileName: string): Boolean;
var
  Directory, Marker: string;
begin
  Result := False;
  if not FileIsInPath(FileName, FRoot) then Exit;
  // Nested repositories and linked worktrees own their own editor buffers.
  Directory := ExtractFileDir(FileName);
  while FileIsInPath(Directory, FRoot) do
  begin
    Marker := IncludeTrailingPathDelimiter(Directory) + '.git';
    if DirectoryExists(Marker) or FileExists(Marker) then Exit;
    Directory := ExtractFileDir(Directory);
  end;
  Result := CompareFilenames(Directory, FRoot) = 0;
end;

function TLazGitProject.UnsavedFiles(const Targets: TFileStatuses): string;
var
  I, J: Integer;
  Editor: TSourceEditorInterface;
  Path: string;
begin
  Result := '';
  for I := 0 to SourceEditorManagerIntf.SourceEditorCount - 1 do
  begin
    Editor := SourceEditorManagerIntf.SourceEditors[I];
    if not Assigned(Editor) or not Editor.Modified or not FilenameIsAbsolute(Editor.FileName) then Continue;
    Path := GetPhysicalFilename(Editor.FileName, pfeOriginal);
    if not ContainsFile(Path) then Continue;
    Path := ExtractRelativePath(IncludeTrailingPathDelimiter(FRoot), Path);
    if Length(Targets) > 0 then
    begin
      J := 0;
      while (J < Length(Targets)) and (CompareFilenames(Targets[J].Path, Path) <> 0) do Inc(J);
      if J = Length(Targets) then Continue;
    end;
    Result := Result + LineEnding + Path;
  end;
end;

function TLazGitProject.ConfirmDiscard(const Targets: TFileStatuses): Boolean;
var
  Paths, Unsaved: string;
  I: Integer;
begin
  Result := False;
  if not Assigned(SourceEditorManagerIntf) or (Length(Targets) = 0) then Exit;
  Unsaved := UnsavedFiles(Targets);
  if Unsaved <> '' then
  begin
    MessageDlg('Cannot discard changes', 'These files have unsaved editor changes:' +
      LineEnding + Unsaved, mtWarning, [mbOK], 0);
    Exit;
  end;
  Paths := '';
  for I := 0 to High(Targets) do
  begin
    if I = 10 then
    begin
      Paths := Paths + LineEnding + Format('and %d more files', [Length(Targets) - I]);
      Break;
    end;
    Paths := Paths + LineEnding + Targets[I].Path;
  end;
  Result := QuestionDlg('Discard changes', 'Discard unstaged changes in ' + FRoot + '?' +
    LineEnding + Paths + LineEnding + LineEnding +
    'Deleted files will be restored. Staged changes and untracked files will be kept.' +
    LineEnding + 'This cannot be undone.', mtWarning,
    [mrCancel, 'IsDefault', 'IsCancel', mrOK, 'Discard changes'], 0) = mrOK;
  if Result then Result := UnsavedFiles(Targets) = '';
end;

function TLazGitProject.ConfirmBranchSwitch(Check: TBranchCheckWorker; const Target: string): Boolean;
var
  Unsaved, Changes: string;
  Count: Integer;
begin
  Result := False;
  if not Assigned(Check) or not Check.Finished or Check.Terminated or (Check.Root <> FRoot) then Exit;
  if not AcceptWorkerResult(Check) or not Check.Success then
  begin
    MessageDlg('Cannot switch branch', 'Could not check repository status.', mtError, [mbOK], 0);
    Exit;
  end;
  if Check.Conflict <> '' then
  begin
    MessageDlg('Cannot switch branch', 'Resolve conflicts before switching branches.' +
      LineEnding + Check.Conflict, mtWarning, [mbOK], 0);
    Exit;
  end;
  if not Assigned(SourceEditorManagerIntf) then Exit;
  Unsaved := UnsavedFiles(nil);
  if Unsaved <> '' then
  begin
    MessageDlg('Cannot switch branch', 'Save or discard unsaved changes before switching branches:' +
      LineEnding + Unsaved, mtWarning, [mbOK], 0);
    Exit;
  end;
  Count := Length(Check.Files);
  if Count = 0 then Exit(True);
  if Count = 1 then Changes := '1 tracked file has uncommitted changes.'
  else Changes := Format('%d tracked files have uncommitted changes.', [Count]);
  Result := QuestionDlg('Switch branch', Changes + LineEnding +
    'These changes may carry over to "' + Target + '".', mtWarning,
    [mrCancel, 'IsDefault', 'IsCancel', mrOK, 'Switch branch'], 0) = mrOK;
end;

procedure TRootWorker.Lookup;
var
  Output: string;
begin
  if RunGit(FDirectory, ['rev-parse', '--show-toplevel'], '', Output) then
  begin
    if Output.EndsWith(LineEnding) then SetLength(Output, Length(Output) - Length(LineEnding));
    FRoot := Output;
  end;
end;

constructor TLazGitProjects.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FRoots := TStringList.Create;
  FRoots.CaseSensitive := True;
  FPending := TStringList.Create;
  FPending.CaseSensitive := True;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 25;
  FTimer.OnTimer := @CheckResult;
  SourceEditorManagerIntf.RegisterChangeEvent(semEditorCreate, @EditorOpened);
end;

destructor TLazGitProjects.Destroy;
begin
  if Assigned(SourceEditorManagerIntf) then
    SourceEditorManagerIntf.UnregisterChangeEvent(semEditorCreate, @EditorOpened);
  if Assigned(FTimer) then SetOnActivity(nil);
  FreeAndNil(FTimer);
  FWorker.Free;
  FPending.Free;
  FRoots.Free;
  inherited Destroy;
end;

procedure TLazGitProjects.SetOnActivity(Handler: TGitActivityEvent);
begin
  // The Git window can open or close while editor discovery is running.
  if FTimer.Enabled and Assigned(FOnActivity) then FOnActivity(gaFinished);
  FOnActivity := Handler;
  if FTimer.Enabled and Assigned(FOnActivity) then FOnActivity(gaStarted);
end;

procedure TLazGitProjects.EditorOpened(Sender: TObject);
var
  Directory: string;
begin
  if not (Sender is TSourceEditorInterface) then Exit;
  Directory := ExtractFileDir(TSourceEditorInterface(Sender).FileName);
  if (Directory = '') or (FPending.IndexOf(Directory) >= 0) then Exit;
  FPending.Add(Directory);
  if not FTimer.Enabled and Assigned(FOnActivity) then FOnActivity(gaStarted);
  FTimer.Enabled := True;
end;

procedure TLazGitProjects.ScanEditors;
var
  I: Integer;
begin
  if not Assigned(SourceEditorManagerIntf) then Exit;
  // A new git init can change the root even for a previously resolved folder.
  for I := 0 to SourceEditorManagerIntf.SourceEditorCount - 1 do
    EditorOpened(SourceEditorManagerIntf.SourceEditors[I]);
end;

function TLazGitProjects.GetCount: Integer;
begin
  Result := FRoots.Count;
end;

function TLazGitProjects.GetProject(Index: Integer): TLazGitProject;
begin
  Result := TLazGitProject(FRoots.Objects[Index]);
end;

procedure TLazGitProjects.CheckResult(Sender: TObject);
var
  Root: string;
  Project: TLazGitProject;
begin
  // Resolve one directory at a time, even when Lazarus restores many tabs.
  if Assigned(FWorker) then
  begin
    if not FWorker.Finished then Exit;
    Root := '';
    if AcceptWorkerResult(FWorker) then Root := FWorker.FRoot;
    Assert((FPending.Count > 0) and (FPending[0] = FWorker.FDirectory),
      'Repository lookup no longer matches the discovery queue');
    FreeAndNil(FWorker);
    FPending.Delete(0);
    if (Root <> '') and (FRoots.IndexOf(Root) < 0) then
    begin
      Project := TLazGitProject.Create(Self, Root);
      FRoots.AddObject(Root, Project);
      if Assigned(FOnProjectAdded) then FOnProjectAdded(Project);
    end;
  end;
  FTimer.Enabled := FPending.Count > 0;
  if not FTimer.Enabled then
  begin
    if Assigned(FOnActivity) then FOnActivity(gaFinished);
    Exit;
  end;
  FWorker := TRootWorker.Create(True);
  FWorker.FDirectory := FPending[0];
  FWorker.Start;
end;

end.
