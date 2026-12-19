unit uProject;

{$mode objfpc}{$H+}

interface

uses
  Classes, Forms, ExtCtrls, StdCtrls, Buttons, Menus, uMessage, uProjects, uStatus,
  uFileList, uFileRowStaged, uFileRowUnstaged;

type
  TLazGitProjectFrame = class(TFrame)
    ProjectPanel: TPanel;
    ProjectHeading: TPanel;
    ProjectIcon: TLabel;
    ProjectLabel: TLabel;
    BranchHeading: TPanel;
    BranchIcon: TLabel;
    BranchLabel: TLabel;
    BranchMenuButton: TSpeedButton;
    BranchMenu: TPopupMenu;
    BranchMenuCommitMenu: TMenuItem;
    BranchMenuCommitMenuUndoLastCommit: TMenuItem;
    MessageLabel: TLabel;
    MessageBox: TLazGitMessage;
    CommitButton: TButton;
    StagedFiles: TLazGitFileList;
    StagedHeading: TLazGitFileRowStaged;
    ChangedFiles: TLazGitFileList;
    ChangedHeading: TLazGitFileRowUnstaged;
    procedure BranchMenuButtonClick(Sender: TObject);
    procedure CommitButtonClick(Sender: TObject);
    procedure FitHeading(Sender: TObject);
    procedure MessageChanged(Sender: TObject);
  private
    FProject: TLazGitProject;
    FCompletionTimer: TTimer;
    FRefreshPending: Boolean;
    FStatusWorker: TStatusWorker;
    FIndexWorker: TIndexWorker;
    procedure OpenFiles(const Targets: TFileStatuses);
    function StartIndex(Worker: TIndexWorker): Boolean;
    procedure ApplyTheme(Sender: TObject; Restore: Boolean);
    procedure CheckStatus(Sender: TObject);
    procedure UpdateBranch(Sender: TObject);
  protected
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    procedure BindProject(Project: TLazGitProject);
    procedure RefreshFiles;
    destructor Destroy; override;
  end;

implementation

uses
  Controls, Dialogs, SysUtils, LazUTF8, LazIDEIntf, uIcons, uSettings, uTheme, uWorkerResult,
  uDiffPreview;

{$R *.lfm}

procedure TLazGitProjectFrame.BindProject(Project: TLazGitProject);

  procedure SetIcon(LabelControl: TLabel; const Icon: string);
  begin
    LabelControl.Visible := IconsAvailable;
    if not LabelControl.Visible then Exit;
    LabelControl.Font.Name := IconFont;
    LabelControl.Font.Height := -Scale96ToFont(16);
    LabelControl.Caption := Icon;
  end;

begin
  SetIcon(ProjectIcon, IconProject);
  SetIcon(BranchIcon, IconBranch);
  FProject := Project;
  FProject.FreeNotification(Self);
  ProjectLabel.Hint := Project.Root;
  FitHeading(ProjectLabel);
  FProject.Branch.OnCaptionChanged := @UpdateBranch;
  UpdateBranch(nil);
  MessageBox.Text := FProject.CommitMessage;
  StagedFiles.Configure(Project.Root, StagedHeading, @StartIndex, @OpenFiles);
  ChangedFiles.Configure(Project.Root, ChangedHeading, @StartIndex, @OpenFiles);
  ApplyTheme(nil, False);
  GitSettings.AddHandlerAfterWrite(@ApplyTheme);
  AutoSize := True;
  FCompletionTimer := TTimer.Create(Self);
  FCompletionTimer.Enabled := False;
  FCompletionTimer.Interval := 50;
  FCompletionTimer.OnTimer := @CheckStatus;
  RefreshFiles;
end;

destructor TLazGitProjectFrame.Destroy;
begin
  FreeAndNil(FCompletionTimer);
  if Assigned(GitSettings) then GitSettings.RemoveHandlerAfterWrite(@ApplyTheme);
  if Assigned(FProject) then FProject.Branch.OnCaptionChanged := nil;
  if Assigned(FStatusWorker) then FStatusWorker.Terminate;
  if Assigned(FIndexWorker) then FIndexWorker.FinishWrite;
  FIndexWorker.Free;
  FStatusWorker.Free;
  inherited Destroy;
end;

procedure TLazGitProjectFrame.ApplyTheme(Sender: TObject; Restore: Boolean);
begin
  if Restore then Exit;
  Color := GitSettings.Theme.WindowColor(gcrSectionBackground);
  ProjectPanel.Color := Color;
  ProjectPanel.BevelColor := GitSettings.Theme.WindowColor(gcrProjectBorder);
  ProjectLabel.Font.Color := GitSettings.Theme.WindowColor(gcrProjectHeading);
  BranchLabel.Font.Color := GitSettings.Theme.WindowColor(gcrBranchName);
  ProjectIcon.Font.Color := ProjectLabel.Font.Color;
  BranchIcon.Font.Color := BranchLabel.Font.Color;
  MessageLabel.Font.Color := GitSettings.Theme.WindowTextColor;
  BranchMenuButton.Font.Color := MessageLabel.Font.Color;
  StagedFiles.ApplyTheme;
  ChangedFiles.ApplyTheme;
end;

procedure TLazGitProjectFrame.OpenFiles(const Targets: TFileStatuses);
var
  Root, FileName, FirstFailure: string;
  Item: TFileStatus;
  Failed, Opened: Integer;
  Outcome: TModalResult;
begin
  if not Assigned(FProject) or not Assigned(LazarusIDE) then Exit;
  Root := IncludeTrailingPathDelimiter(FProject.Root);
  Failed := 0;
  Opened := 0;
  FirstFailure := '';
  for Item in Targets do
  begin
    // Both lists open the working tree path, including the destination of a rename.
    FileName := Root + Item.Path;
    if FileExists(FileName) then
    begin
      Outcome := LazarusIDE.DoOpenEditorFile(FileName, -1, -1,
        [ofOnlyIfExists, ofRegularFile, ofDoNotLoadResource]);
      if Outcome in [mrCancel, mrAbort] then Exit;
      if Outcome = mrOK then
      begin
        Inc(Opened);
        Continue;
      end;
    end
    else if (Item.WorkTreeCode = 'D') or (Item.IndexCode = 'D') then Continue;
    if Failed = 0 then FirstFailure := Item.Path;
    Inc(Failed);
  end;
  if Failed > 0 then
  begin
    if Failed > 1 then FirstFailure := Format('%s and %d more files', [FirstFailure, Failed - 1]);
    MessageDlg('Git', 'Could not open ' + FirstFailure, mtError, [mbOK], 0);
  end
  else if Opened = 0 then
    MessageDlg('Git', 'No selected files exist in the working tree.', mtInformation, [mbOK], 0);
end;

function TLazGitProjectFrame.StartIndex(Worker: TIndexWorker): Boolean;
begin
  Result := Assigned(FProject) and not Assigned(FIndexWorker);
  if not Result then Exit;
  FIndexWorker := Worker;
  StagedFiles.Enabled := False;
  ChangedFiles.Enabled := False;
  FIndexWorker.Start;
  FCompletionTimer.Enabled := True;
end;

procedure TLazGitProjectFrame.RefreshFiles;
begin
  if not Assigned(FProject) then Exit;
  // Coalesce clicks during a lookup or index write into one follow-up read.
  FRefreshPending := Assigned(FStatusWorker) or Assigned(FIndexWorker);
  if FRefreshPending then Exit;
  FStatusWorker := TStatusWorker.Create(FProject.Root);
  FStatusWorker.Start;
  FCompletionTimer.Enabled := True;
end;

procedure TLazGitProjectFrame.CheckStatus(Sender: TObject);
var
  Error: string;
  Completed: Boolean;
begin
  Error := '';
  if Assigned(FIndexWorker) then
  begin
    // Discard any read started before the index changed.
    if Assigned(FStatusWorker) and not FStatusWorker.Finished then Exit;
    FreeAndNil(FStatusWorker);
    if not FIndexWorker.Finished then Exit;
    FStatusWorker := FIndexWorker;
    FIndexWorker := nil;
    StagedFiles.Enabled := True;
    ChangedFiles.Enabled := True;
  end;
  if not FStatusWorker.Finished then Exit;
  FCompletionTimer.Enabled := False;
  try
    Completed := AcceptWorkerResult(FStatusWorker);
    if FStatusWorker is TIndexWorker then
      Error := TIndexWorker(FStatusWorker).Error;
    if Completed and FStatusWorker.Success then
    begin
      // A hidden list keeps its old position while the message editor grows.
      if not StagedFiles.Visible then StagedFiles.Top := ChangedFiles.Top - 1;
      StagedFiles.UpdateFiles(FStatusWorker.Files);
      ChangedFiles.UpdateFiles(FStatusWorker.Files);
    end;
    if FStatusWorker is TIndexWorker then
      DiffIndexFinished(TIndexWorker(FStatusWorker));
  finally
    FreeAndNil(FStatusWorker);
  end;
  if FRefreshPending then RefreshFiles;
  if Error <> '' then MessageDlg('Git', Error, mtError, [mbOK], 0);
end;

procedure TLazGitProjectFrame.Notification(AComponent: TComponent; Operation: TOperation);
begin
  if (Operation = opRemove) and (AComponent = FProject) then FProject := nil;
  inherited Notification(AComponent, Operation);
end;

procedure TLazGitProjectFrame.BranchMenuButtonClick(Sender: TObject);
var
  Anchor: TPoint;
begin
  Anchor := BranchMenuButton.ClientToScreen(Point(BranchMenuButton.Width, BranchMenuButton.Height));
  BranchMenu.PopUp(Anchor.X, Anchor.Y);
end;

procedure TLazGitProjectFrame.CommitButtonClick(Sender: TObject);
begin
  MessageBox.Clear;
end;

procedure TLazGitProjectFrame.MessageChanged(Sender: TObject);
begin
  if Assigned(FProject) then FProject.CommitMessage := MessageBox.Text;
end;

procedure TLazGitProjectFrame.UpdateBranch(Sender: TObject);
const
  MaxBranchChars = 15;
  SuffixChars = MaxBranchChars div 2;
  PrefixChars = MaxBranchChars - SuffixChars;
var
  Branch: string;
  BranchLength: Integer;
begin
  Branch := FProject.Branch.Caption;
  BranchLabel.Hint := Branch;
  FitHeading(BranchLabel);
  BranchLength := UTF8Length(Branch);
  if BranchLength > MaxBranchChars then
    Branch := UTF8Copy(Branch, 1, PrefixChars) + '...' +
      UTF8Copy(Branch, BranchLength - SuffixChars + 1, SuffixChars);
  CommitButton.Caption := 'Commit to "' + StringReplace(Branch, '&', '&&', [rfReplaceAll]) + '"';
end;

procedure TLazGitProjectFrame.FitHeading(Sender: TObject);
const
  Ellipsis = '…';
var
  Heading: TLabel;
  FullName: string;
  Lo, Hi, Mid: Integer;
begin
  if (FProject = nil) or (Parent = nil) or (csLoading in ComponentState) then Exit;
  Heading := Sender as TLabel;
  FullName := Heading.Hint;
  if (Heading = ProjectLabel) and (ExtractFileName(FullName) <> '') then
    FullName := ExtractFileName(FullName);
  Heading.Canvas.Font.Assign(Heading.Font);
  if Heading.Canvas.TextWidth(FullName) <= Heading.ClientWidth then
  begin
    Heading.Caption := FullName;
    Exit;
  end;
  Lo := 0;
  Hi := UTF8Length(FullName);
  while Lo < Hi do
  begin
    Mid := (Lo + Hi + 1) div 2;
    if Heading.Canvas.TextWidth(UTF8Copy(FullName, 1, Mid) + Ellipsis) <= Heading.ClientWidth then
      Lo := Mid
    else
      Hi := Mid - 1;
  end;
  Heading.Caption := UTF8Copy(FullName, 1, Lo) + Ellipsis;
end;

end.
