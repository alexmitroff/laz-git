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
    FRoots, FPending: TStringList;
    FTimer: TTimer;
    FWorker: TRootWorker;
    FOnProjectAdded: TNotifyEvent;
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
  FreeAndNil(FTimer);
  FWorker.Free;
  FPending.Free;
  FRoots.Free;
  inherited Destroy;
end;

procedure TLazGitProjects.EditorOpened(Sender: TObject);
var
  Directory: string;
begin
  if not (Sender is TSourceEditorInterface) then Exit;
  Directory := ExtractFileDir(TSourceEditorInterface(Sender).FileName);
  if (Directory = '') or (FPending.IndexOf(Directory) >= 0) then Exit;
  FPending.Add(Directory);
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
  if not FTimer.Enabled then Exit;
  FWorker := TRootWorker.Create(True);
  FWorker.FDirectory := FPending[0];
  FWorker.Start;
end;

end.
