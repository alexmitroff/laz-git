unit uProject;

{$mode objfpc}{$H+}

interface

uses
  Classes, Forms, ExtCtrls, StdCtrls, Buttons, Menus, uMessage, uProjects, uStatus;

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
    StagedFiles: TPanel;
    StagedHeading: TLabel;
    ChangedFiles: TPanel;
    ChangedHeading: TLabel;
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
    procedure StageButtonClick(Sender: TObject);
    procedure ApplyTheme(Sender: TObject; Restore: Boolean);
    procedure CheckStatus(Sender: TObject);
    procedure UpdateFiles(Panel: TPanel; const Files: TFileStatuses; Staged: Boolean);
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
  Controls, Dialogs, SysUtils, LazUTF8, uFileRow, uIcons, uSettings, uTheme, uWorkerResult;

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

  procedure UpdateList(Panel: TPanel);
  var
    I: Integer;
  begin
    Panel.Color := Color;
    for I := 1 to Panel.ControlCount - 1 do
      TLazGitFileRow(Panel.Controls[I]).ApplyTheme;
  end;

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
  StagedHeading.Font.Color := MessageLabel.Font.Color;
  ChangedHeading.Font.Color := MessageLabel.Font.Color;
  UpdateList(StagedFiles);
  UpdateList(ChangedFiles);
end;

function ActionFiles(Clicked: TLazGitFileRow): TFileStatuses;
var
  Panel: TWinControl;
  Row: TLazGitFileRow;
  I, Count: Integer;
begin
  Panel := Clicked.Parent;
  Result := nil;
  SetLength(Result, Panel.ControlCount - 1);
  Count := 0;
  for I := 1 to Panel.ControlCount - 1 do
  begin
    Row := Panel.Controls[I] as TLazGitFileRow;
    if (Row <> Clicked) and not Row.Selected then Continue;
    Result[Count] := Row.FileStatus;
    Inc(Count);
  end;
  SetLength(Result, Count);
end;

procedure TLazGitProjectFrame.StageButtonClick(Sender: TObject);
var
  Row: TLazGitFileRow;
begin
  if not Assigned(FProject) or Assigned(FIndexWorker) then Exit;
  Row := TControl(Sender).Parent as TLazGitFileRow;
  FIndexWorker := TIndexWorker.Create(FProject.Root, ActionFiles(Row),
    Row.Parent = StagedFiles);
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
      UpdateFiles(StagedFiles, FStatusWorker.Files, True);
      UpdateFiles(ChangedFiles, FStatusWorker.Files, False);
    end;
  finally
    FreeAndNil(FStatusWorker);
  end;
  if FRefreshPending then RefreshFiles;
  if Error <> '' then MessageDlg('Git', Error, mtError, [mbOK], 0);
end;

// Refresh can move a path to a different row or remove it entirely.
procedure SaveSelection(Panel: TPanel; Selection: TStringList);
var
  I: Integer;
  Row: TLazGitFileRow;
begin
  Selection.CaseSensitive := True;
  for I := 1 to Panel.ControlCount - 1 do
  begin
    Row := Panel.Controls[I] as TLazGitFileRow;
    if Row.Selected then Selection.Add(Row.FileStatus.Path);
  end;
  Selection.Sorted := True;
end;

procedure TLazGitProjectFrame.UpdateFiles(Panel: TPanel;
  const Files: TFileStatuses; Staged: Boolean);
var
  Item: TFileStatus;
  Row: TLazGitFileRow;
  Index: Integer;
  Code: Char;
  Selection: TStringList;
begin
  // Keep the heading at index zero and reuse rows between refreshes.
  Assert((Panel.ControlCount > 0) and
    ((Staged and (Panel.Controls[0] = StagedHeading)) or
     (not Staged and (Panel.Controls[0] = ChangedHeading))),
    'File list does not match its heading');
  Selection := TStringList.Create;
  Panel.DisableAutoSizing;
  try
    SaveSelection(Panel, Selection);
    Index := 1;
    for Item in Files do
    begin
      if Staged then Code := Item.IndexCode else Code := Item.WorkTreeCode;
      if Code = ' ' then Continue;
      if Index < Panel.ControlCount then
        Row := Panel.Controls[Index] as TLazGitFileRow
      else
      begin
        Row := TLazGitFileRow.Create(Panel);
        Row.Name := '';
        Row.StageButton.OnClick := @StageButtonClick;
        Row.Align := alTop;
        Row.BorderSpacing.Top := Scale96ToFont(2);
        with Panel.Controls[Index - 1] do Row.Top := Top + Height + 1;
        Row.Parent := Panel;
      end;
      Row.SetFile(Item, Staged);
      Row.Selected := Selection.IndexOf(Item.Path) >= 0;
      Inc(Index);
    end;
    while Panel.ControlCount > Index do Panel.Controls[Panel.ControlCount - 1].Free;
  finally
    Selection.Free;
    Panel.EnableAutoSizing;
  end;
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
