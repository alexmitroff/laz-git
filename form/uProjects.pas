unit uProjects;

{$mode objfpc}{$H+}

interface

uses
  Classes, ExtCtrls, uBranch, uWorker;

type
  TLazGitProject = class(TComponent)
  private
    FRoot, FMessage: string;
    FBranch: TBranchTracker;
  public
    constructor Create(AOwner: TComponent; const ARoot: string); reintroduce;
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
    FRoots, FPending, FKnown: TStringList;
    FTimer, FDiscoveryTimer: TTimer;
    FWorker: TRootWorker;
    FLastDirectory: string;
    FOnProjectAdded: TNotifyEvent;
    procedure ScanEditors(Sender: TObject);
    procedure EditorOpened(Sender: TObject);
    procedure EditorStatus(Sender: TObject);
    procedure CheckResult(Sender: TObject);
    function GetProject(Index: Integer): TLazGitProject;
    function GetCount: Integer;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    property Count: Integer read GetCount;
    property Projects[Index: Integer]: TLazGitProject read GetProject; default;
    property OnProjectAdded: TNotifyEvent read FOnProjectAdded write FOnProjectAdded;
  end;

implementation

uses
  SysUtils, SrcEditorIntf, uWorkerResult;

constructor TLazGitProject.Create(AOwner: TComponent; const ARoot: string);
begin
  inherited Create(AOwner);
  FRoot := ARoot;
  FBranch := TBranchTracker.Create(Self);
  FBranch.UpdateDirectory(FRoot, False);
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
  FKnown := TStringList.Create;
  FKnown.CaseSensitive := True;
  FKnown.Sorted := True;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 25;
  FTimer.OnTimer := @CheckResult;
  with SourceEditorManagerIntf do
  begin
    RegisterChangeEvent(semEditorCreate, @EditorOpened);
    RegisterChangeEvent(semEditorActivate, @EditorOpened);
    RegisterChangeEvent(semEditorStatus, @EditorStatus);
  end;
  ScanEditors(nil);
  // External git init does not trigger an editor change event.
  FDiscoveryTimer := TTimer.Create(Self);
  FDiscoveryTimer.Interval := 2000;
  FDiscoveryTimer.OnTimer := @ScanEditors;
end;

destructor TLazGitProjects.Destroy;
begin
  FreeAndNil(FDiscoveryTimer);
  FreeAndNil(FTimer);
  if Assigned(SourceEditorManagerIntf) then
  begin
    SourceEditorManagerIntf.UnregisterChangeEvent(semEditorCreate, @EditorOpened);
    SourceEditorManagerIntf.UnregisterChangeEvent(semEditorActivate, @EditorOpened);
    SourceEditorManagerIntf.UnregisterChangeEvent(semEditorStatus, @EditorStatus);
  end;
  FWorker.Free;
  FKnown.Free;
  FPending.Free;
  FRoots.Free;
  inherited Destroy;
end;

procedure TLazGitProjects.ScanEditors(Sender: TObject);
var
  I: Integer;
begin
  if not Assigned(SourceEditorManagerIntf) then Exit;
  with SourceEditorManagerIntf do
    for I := 0 to SourceEditorCount - 1 do EditorOpened(SourceEditors[I]);
end;

function TLazGitProjects.GetCount: Integer;
begin
  Result := FRoots.Count;
end;

function TLazGitProjects.GetProject(Index: Integer): TLazGitProject;
begin
  Result := TLazGitProject(FRoots.Objects[Index]);
end;

procedure TLazGitProjects.EditorStatus(Sender: TObject);
begin
  // Save As can move an existing editor into another working tree.
  if (Sender is TSourceEditorInterface) and
    (ExtractFileDir(TSourceEditorInterface(Sender).FileName) <> FLastDirectory) then
    EditorOpened(Sender);
end;

procedure TLazGitProjects.EditorOpened(Sender: TObject);
begin
  if not (Sender is TSourceEditorInterface) then Exit;
  FLastDirectory := ExtractFileDir(TSourceEditorInterface(Sender).FileName);
  if (FLastDirectory = '') or (FKnown.IndexOf(FLastDirectory) >= 0) or
    (FPending.IndexOf(FLastDirectory) >= 0) then Exit;
  FPending.Add(FLastDirectory);
  FTimer.Enabled := True;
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
    if Root <> '' then FKnown.Add(FPending[0]);
    FPending.Delete(0);
    if (Root <> '') and (FRoots.IndexOf(Root) < 0) then
    begin
      Project := TLazGitProject.Create(Self, Root);
      FRoots.AddObject(Root, Project);
      if Assigned(FOnProjectAdded) then FOnProjectAdded(Project);
    end;
  end;
  FTimer.Enabled := FPending.Count > 0;
  if not FTimer.Enabled then Exit;
  FWorker := TRootWorker.Create(True);
  FWorker.FDirectory := FPending[0];
  FWorker.Start;
end;

end.
