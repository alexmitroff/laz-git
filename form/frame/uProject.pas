unit uProject;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, ExtCtrls, StdCtrls, Buttons, Menus, uMessage, uProjects, uStatus,
  uFileList, uFileRowStaged, uFileRowUnstaged, uBranches, uCommitEditor;

type
  TLazGitProjectFrame = class(TFrame)
    ProjectPanel: TPanel;
    ProjectHeading: TPanel;
    ProjectIcon: TLabel;
    ProjectLabel: TLabel;
    BranchHeading: TPanel;
    BranchIcon: TLabel;
    BranchLabel: TLabel;
    BranchDropdown: TPopupMenu;
    BranchDropdownSeparator: TMenuItem;
    BranchDropdownNewBranch: TMenuItem;
    BranchDropdownNewBranchFromHere: TMenuItem;
    BranchDropdownTimer: TTimer;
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
    procedure BranchLabelClick(Sender: TObject);
    procedure CheckBranches(Sender: TObject);
    procedure NewBranchClick(Sender: TObject);
    procedure BranchMenuButtonClick(Sender: TObject);
    procedure CommitButtonClick(Sender: TObject);
    procedure UndoLastCommitClick(Sender: TObject);
    procedure FitHeading(Sender: TObject);
    procedure MessageChanged(Sender: TObject);
    procedure MessageKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  private
    FProject: TLazGitProject;
    FBranchesWorker: TBranchesWorker;
    FBranches: TStringArray;
    FCurrentBranch, FDefaultBranch: string;
    FBranchCheck: TBranchCheckWorker;
    FSwitchWorker: TBranchSwitchWorker;
    FTargetBranch, FSourceBranch: string;
    FOnActivity: TGitActivityEvent;
    FCompletionTimer: TTimer;
    FRefreshPending: Boolean;
    FStatusWorker: TStatusWorker;
    FIndexWorker: TIndexWorker;
    FDiscardWorker: TDiscardWorker;
    FUndoCheck: TUndoCheckWorker;
    FTemplateWorker: TCommitTemplateWorker;
    FCommitEditor: TLazGitCommitEditor;
    procedure CheckTemplate;
    procedure CommitEditorClosed(Sender: TObject);
    procedure CheckUndo;
    procedure DiscardFiles(const Targets: TFileStatuses);
    procedure CheckDiscard;
    procedure SetActionsEnabled(Value: Boolean);
    procedure UpdateCommitButton;
    procedure CommitFinished(Worker: TIndexWorker);
    procedure OpenFiles(const Targets: TFileStatuses);
    function StartIndex(Worker: TIndexWorker): Boolean;
    procedure ApplyTheme(Sender: TObject; Restore: Boolean);
    procedure CheckStatus(Sender: TObject);
    procedure SwitchBranchClick(Sender: TObject);
    procedure StartSwitch(const Target, Source: string);
    procedure CheckSwitch;
    procedure UpdateBranch(Sender: TObject);
  protected
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    procedure BindProject(Project: TLazGitProject);
    procedure RefreshFiles;
    destructor Destroy; override;
    property OnActivity: TGitActivityEvent read FOnActivity write FOnActivity;
  end;

implementation

uses
  Controls, Dialogs, LazUTF8, LazIDEIntf, uIcons, uSettings, uTheme, uWorkerResult,
  LCLType, uBranch, uDiffPreview, uEditor, uNewBranch;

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
  ChangedFiles.OnDiscard := @DiscardFiles;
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
  FreeAndNil(FCommitEditor);
  if Assigned(FTemplateWorker) then FTemplateWorker.Terminate;
  FTemplateWorker.Free;
  if Assigned(FUndoCheck) then FUndoCheck.Terminate;
  FUndoCheck.Free;
  if Assigned(FDiscardWorker) then
  begin
    if FDiscardWorker.Writing then FDiscardWorker.WaitFor else FDiscardWorker.Terminate;
    FDiscardWorker.Free;
  end;
  if Assigned(BranchDropdownTimer) then BranchDropdownTimer.Enabled := False;
  if Assigned(FBranchesWorker) then FBranchesWorker.Terminate;
  FBranchesWorker.Free;
  if Assigned(FBranchCheck) then FBranchCheck.Terminate;
  FBranchCheck.Free;
  // Let Git finish updating HEAD, the index and the working tree before shutdown.
  if Assigned(FSwitchWorker) then FSwitchWorker.WaitFor;
  FSwitchWorker.Free;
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

procedure TLazGitProjectFrame.SetActionsEnabled(Value: Boolean);
begin
  BranchHeading.Enabled := Value;
  StagedFiles.Enabled := Value;
  ChangedFiles.Enabled := Value;
  UpdateCommitButton;
end;

procedure TLazGitProjectFrame.DiscardFiles(const Targets: TFileStatuses);
begin
  if not Assigned(FProject) or not BranchHeading.Enabled or (Length(Targets) = 0) then Exit;
  FDiscardWorker := TDiscardWorker.Create(FProject.Root, Targets);
  SetActionsEnabled(False);
  FDiscardWorker.Start;
  if not FCompletionTimer.Enabled and Assigned(FOnActivity) then FOnActivity(gaStarted);
  FCompletionTimer.Enabled := True;
end;

procedure TLazGitProjectFrame.CheckDiscard;
var
  Error: string;
  Write: TDiscardWorker;
begin
  if not FDiscardWorker.Finished then Exit;
  if Assigned(FStatusWorker) and not FStatusWorker.Finished then Exit;
  FreeAndNil(FStatusWorker);
  FCompletionTimer.Enabled := False;
  if Assigned(FOnActivity) then FOnActivity(gaFinished);
  Error := FDiscardWorker.FailureMessage;
  if Assigned(FProject) and not FDiscardWorker.Writing and AcceptWorkerResult(FDiscardWorker)
    and FProject.ConfirmDiscard(FDiscardWorker.Targets) then
  begin
    Write := TDiscardWorker.CreateConfirmed(FDiscardWorker);
    FDiscardWorker.Free;
    FDiscardWorker := Write;
    FDiscardWorker.Start;
    if Assigned(FOnActivity) then FOnActivity(gaStarted);
    FCompletionTimer.Enabled := True;
    Exit;
  end;
  // A failed restore can still have updated some files.
  if FDiscardWorker.Writing and Assigned(FProject) then
  begin
    CloseDiffPreview(FProject.Root, FDiscardWorker.Targets);
    if Assigned(LazarusIDE) then LazarusIDE.DoCheckFilesOnDisk;
  end;
  FreeAndNil(FDiscardWorker);
  SetActionsEnabled(True);
  RefreshFiles;
  if Error <> '' then MessageDlg('Discard changes', Error, mtError, [mbOK], 0);
end;

function TLazGitProjectFrame.StartIndex(Worker: TIndexWorker): Boolean;
begin
  Result := Assigned(FProject) and not Assigned(FTemplateWorker)
    and not Assigned(FIndexWorker) and not Assigned(FDiscardWorker)
    and not Assigned(FBranchCheck) and not Assigned(FSwitchWorker) and not Assigned(FUndoCheck);
  if not Result then Exit;
  FIndexWorker := Worker;
  SetActionsEnabled(False);
  FIndexWorker.Start;
  // An index write can take over an active status refresh.
  if not FCompletionTimer.Enabled and Assigned(FOnActivity) then FOnActivity(gaStarted);
  FCompletionTimer.Enabled := True;
end;

procedure TLazGitProjectFrame.RefreshFiles;
begin
  if not Assigned(FProject) then Exit;
  // Coalesce clicks during a lookup or index write into one follow-up read.
  FRefreshPending := Assigned(FStatusWorker) or Assigned(FTemplateWorker)
    or Assigned(FIndexWorker) or Assigned(FDiscardWorker)
    or Assigned(FBranchCheck) or Assigned(FSwitchWorker) or Assigned(FUndoCheck);
  if FRefreshPending then Exit;
  FStatusWorker := TStatusWorker.Create(FProject.Root);
  FStatusWorker.Start;
  if Assigned(FOnActivity) then FOnActivity(gaStarted);
  FCompletionTimer.Enabled := True;
end;

procedure TLazGitProjectFrame.CheckStatus(Sender: TObject);
var
  Error: string;
  Completed: Boolean;
begin
  if Assigned(FTemplateWorker) then
  begin
    CheckTemplate;
    Exit;
  end;
  if Assigned(FUndoCheck) then
  begin
    CheckUndo;
    Exit;
  end;
  if Assigned(FDiscardWorker) then
  begin
    CheckDiscard;
    Exit;
  end;
  Error := '';
  if Assigned(FIndexWorker) then
  begin
    // Discard any read started before the index changed.
    if Assigned(FStatusWorker) and not FStatusWorker.Finished then Exit;
    FreeAndNil(FStatusWorker);
    if not FIndexWorker.Finished then Exit;
    FStatusWorker := FIndexWorker;
    FIndexWorker := nil;
    SetActionsEnabled(True);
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
      UpdateCommitButton;
    end;
    if (FStatusWorker is TCommitWorker) or (FStatusWorker is TUndoWorker) then
      CommitFinished(TIndexWorker(FStatusWorker))
    else if FStatusWorker is TIndexWorker then
      DiffIndexFinished(TIndexWorker(FStatusWorker));
  finally
    FreeAndNil(FStatusWorker);
    if Assigned(FOnActivity) then FOnActivity(gaFinished);
  end;
  if FRefreshPending then RefreshFiles;
  if Error <> '' then MessageDlg('Git', Error, mtError, [mbOK], 0);
end;

procedure TLazGitProjectFrame.Notification(AComponent: TComponent; Operation: TOperation);
begin
  if (Operation = opRemove) and (AComponent = FProject) then FProject := nil;
  inherited Notification(AComponent, Operation);
end;

procedure TLazGitProjectFrame.BranchLabelClick(Sender: TObject);
begin
  if not Assigned(FProject) or Assigned(FBranchesWorker) or not BranchHeading.Enabled then Exit;
  FBranchesWorker := TBranchesWorker.Create(FProject.Root);
  FBranchesWorker.Start;
  BranchDropdownTimer.Enabled := True;
end;

procedure TLazGitProjectFrame.CheckBranches(Sender: TObject);
var
  Anchor: TPoint;
  Item, Items: TMenuItem;
  I: Integer;
begin
  if Assigned(FBranchCheck) or Assigned(FSwitchWorker) then
  begin
    CheckSwitch;
    Exit;
  end;
  if not FBranchesWorker.Finished then Exit;
  BranchDropdownTimer.Enabled := False;
  try
    if not Assigned(FProject) or not BranchHeading.Enabled or not BranchLabel.IsVisible then Exit;
    if not AcceptWorkerResult(FBranchesWorker) then
    begin
      if not FBranchesWorker.Terminated then
        MessageDlg('Git', FBranchesWorker.FailureMessage, mtError, [mbOK], 0);
      Exit;
    end;
    Items := BranchDropdown.Items;
    for I := BranchDropdownSeparator.MenuIndex - 1 downto 0 do Items[I].Free;
    FBranches := FBranchesWorker.Branches;
    FCurrentBranch := FBranchesWorker.CurrentBranch;
    FDefaultBranch := FBranchesWorker.DefaultBranch;
    BranchDropdownSeparator.Visible := Length(FBranches) > 0;
    BranchDropdownNewBranch.Enabled := FDefaultBranch <> '';
    BranchDropdownNewBranchFromHere.Enabled := FCurrentBranch <> '';
    for I := 0 to High(FBranches) do
    begin
      Item := TMenuItem.Create(BranchDropdown);
      Item.Tag := I;
      Item.Caption := StringReplace(FBranches[I], '&', '&&', [rfReplaceAll]);
      Item.Checked := FBranches[I] = FCurrentBranch;
      Item.OnClick := @SwitchBranchClick;
      if Item.Checked then Items.Insert(0, Item)
      else Items.Insert(BranchDropdownSeparator.MenuIndex, Item);
    end;
  finally
    FreeAndNil(FBranchesWorker);
  end;
  Anchor := BranchLabel.ClientToScreen(Point(0, BranchLabel.Height));
  BranchDropdown.PopUp(Anchor.X, Anchor.Y);
end;

procedure TLazGitProjectFrame.NewBranchClick(Sender: TObject);
var
  Dialog: TLazGitNewBranch;
  Source: string;
begin
  if not Assigned(FProject) then Exit;
  if Sender = BranchDropdownNewBranchFromHere then Source := FCurrentBranch
  else Source := FDefaultBranch;
  if Source = '' then Exit;
  Dialog := TLazGitNewBranch.Create(Self);
  try
    Dialog.Configure(FProject.Root, Source, FBranches);
    if (Dialog.ShowModal = mrOK) and Dialog.CreateButton.Enabled then
      StartSwitch(Dialog.NameEdit.Text, FBranches[Dialog.SourceBox.ItemIndex]);
  finally
    Dialog.Free;
  end;
end;

procedure TLazGitProjectFrame.SwitchBranchClick(Sender: TObject);
var
  Target: string;
begin
  Target := FBranches[TMenuItem(Sender).Tag];
  if Target <> FCurrentBranch then StartSwitch(Target, '');
end;

procedure TLazGitProjectFrame.StartSwitch(const Target, Source: string);
begin
  if not Assigned(FProject) or not BranchHeading.Enabled or Assigned(FBranchesWorker) then Exit;
  FTargetBranch := Target;
  FSourceBranch := Source;
  FBranchCheck := TBranchCheckWorker.Create(FProject.Root);
  SetActionsEnabled(False);
  FBranchCheck.Start;
  if Assigned(FOnActivity) then FOnActivity(gaStarted);
  BranchDropdownTimer.Enabled := True;
end;

procedure TLazGitProjectFrame.CheckSwitch;
var
  Error: string;
  Switched: Boolean;
begin
  if (Assigned(FBranchCheck) and not FBranchCheck.Finished) or
    (Assigned(FSwitchWorker) and not FSwitchWorker.Finished) then Exit;
  // Stop before modal warnings enter a nested event loop.
  BranchDropdownTimer.Enabled := False;
  if Assigned(FOnActivity) then FOnActivity(gaFinished);
  Error := '';
  if Assigned(FBranchCheck) then
  begin
    try
      if Assigned(FProject) and FProject.ConfirmBranchSwitch(FBranchCheck, FTargetBranch) then
      begin
        if Assigned(FStatusWorker) then FStatusWorker.Terminate;
        FSwitchWorker := TBranchSwitchWorker.Create(FProject.Root, FTargetBranch, FSourceBranch);
        FSwitchWorker.Start;
        if Assigned(FOnActivity) then FOnActivity(gaStarted);
        BranchDropdownTimer.Enabled := True;
        Exit;
      end;
    finally
      FreeAndNil(FBranchCheck);
    end;
  end
  else
  begin
    if not AcceptWorkerResult(FSwitchWorker) then Error := FSwitchWorker.FailureMessage;
    Switched := FSwitchWorker.Switched;
    FreeAndNil(FSwitchWorker);
    if Assigned(FProject) then FProject.Branch.UpdateDirectory(FProject.Root, True);
    if Switched and Assigned(FProject) then
    begin
      CloseDiffPreview(FProject.Root);
      if Assigned(LazarusIDE) then LazarusIDE.DoCheckFilesOnDisk;
      RefreshBranchEditors(FProject);
    end;
    FRefreshPending := True;
  end;
  SetActionsEnabled(True);
  if FRefreshPending then RefreshFiles;
  if Error <> '' then MessageDlg('Git', Error, mtError, [mbOK], 0);
end;

procedure TLazGitProjectFrame.BranchMenuButtonClick(Sender: TObject);
var
  Anchor: TPoint;
begin
  Anchor := BranchMenuButton.ClientToScreen(Point(BranchMenuButton.Width, BranchMenuButton.Height));
  BranchMenu.PopUp(Anchor.X, Anchor.Y);
end;

procedure TLazGitProjectFrame.UpdateCommitButton;
var
  Ready: Boolean;
begin
  Ready := Assigned(FProject) and BranchHeading.Enabled
    and (FProject.Branch.Caption <> UnknownBranch);
  BranchMenuCommitMenuUndoLastCommit.Enabled := Ready and not Assigned(FCommitEditor);
  CommitButton.Enabled := Ready and ((StagedFiles.ControlCount > 1) or Assigned(FCommitEditor));
end;

procedure TLazGitProjectFrame.UndoLastCommitClick(Sender: TObject);
begin
  if not Assigned(FProject) or not BranchMenuCommitMenuUndoLastCommit.Enabled then Exit;
  FUndoCheck := TUndoCheckWorker.Create(FProject.Root, FProject.Branch.Caption);
  SetActionsEnabled(False);
  FUndoCheck.Start;
  if not FCompletionTimer.Enabled and Assigned(FOnActivity) then FOnActivity(gaStarted);
  FCompletionTimer.Enabled := True;
end;

procedure TLazGitProjectFrame.CheckUndo;
var
  Prompt, Subject: string;
  Worker: TUndoWorker;
begin
  if not FUndoCheck.Finished then Exit;
  if Assigned(FStatusWorker) and not FStatusWorker.Finished then Exit;
  FreeAndNil(FStatusWorker);
  FCompletionTimer.Enabled := False;
  if Assigned(FOnActivity) then FOnActivity(gaFinished);
  Worker := nil;
  try
    if Assigned(FProject) and AcceptWorkerResult(FUndoCheck) then
    begin
      Subject := Copy(FUndoCheck.MessageText, 1, Pos(#10, FUndoCheck.MessageText + #10) - 1);
      Prompt := 'Undo the last commit on "' + FUndoCheck.Branch + '"?' + LineEnding +
        FProject.Root + LineEnding + LineEnding + Copy(FUndoCheck.Head, 1, 12) + '  ' +
        UTF8Copy(Subject, 1, 120) + LineEnding + LineEnding +
        'This moves the local branch back one commit. The changes stay staged.' + LineEnding +
        'Your working files and existing staged edits will be kept.';
      if QuestionDlg('Undo Last Commit', Prompt, mtWarning,
        [mrCancel, 'IsDefault', 'IsCancel', mrOK, 'Undo commit'], 0) = mrOK then
        Worker := TUndoWorker.Create(FUndoCheck);
    end
    else if FUndoCheck.FailureMessage <> '' then
      MessageDlg('Undo Last Commit', FUndoCheck.FailureMessage, mtError, [mbOK], 0);
  finally
    FreeAndNil(FUndoCheck);
  end;
  if Assigned(Worker) then
  begin
    if StartIndex(Worker) then Exit;
    Worker.Free;
  end;
  SetActionsEnabled(True);
  RefreshFiles;
end;

procedure TLazGitProjectFrame.CommitButtonClick(Sender: TObject);
var
  Worker: TCommitWorker;
begin
  if not Assigned(FProject) or not CommitButton.Enabled then Exit;
  if Assigned(FCommitEditor) then
  begin
    FCommitEditor.Activate;
    Exit;
  end;
  if Trim(MessageBox.Text) = '' then
  begin
    FTemplateWorker := TCommitTemplateWorker.Create(FProject.Root, FProject.Branch.Caption);
    SetActionsEnabled(False);
    FTemplateWorker.Start;
    if not FCompletionTimer.Enabled and Assigned(FOnActivity) then FOnActivity(gaStarted);
    FCompletionTimer.Enabled := True;
    Exit;
  end;
  Worker := TCommitWorker.Create(FProject.Root, FProject.Branch.Caption, MessageBox.Text);
  if not StartIndex(Worker) then Worker.Free;
end;

procedure TLazGitProjectFrame.CheckTemplate;
var
  Error: string;
begin
  if not FTemplateWorker.Finished then Exit;
  if Assigned(FStatusWorker) and not FStatusWorker.Finished then Exit;
  if Assigned(FStatusWorker) then FRefreshPending := True;
  FreeAndNil(FStatusWorker);
  FCompletionTimer.Enabled := False;
  if Assigned(FOnActivity) then FOnActivity(gaFinished);
  Error := FTemplateWorker.FailureMessage;
  try
    if Assigned(FProject) and AcceptWorkerResult(FTemplateWorker) and (Trim(MessageBox.Text) = '') then
    begin
      FCommitEditor := TLazGitCommitEditor.Create(Self);
      if FCommitEditor.Open(FTemplateWorker, @CommitEditorClosed) then MessageBox.ReadOnly := True
      else
      begin
        FreeAndNil(FCommitEditor);
        Error := 'Could not open the commit message tab.';
      end;
    end;
  finally
    FreeAndNil(FTemplateWorker);
    SetActionsEnabled(True);
  end;
  if FRefreshPending or (Error <> '') then RefreshFiles;
  if Error <> '' then MessageDlg('Git', Error, mtError, [mbOK], 0);
end;

procedure TLazGitProjectFrame.CommitEditorClosed(Sender: TObject);
var
  Worker: TCommitWorker;
begin
  if Sender <> FCommitEditor then Exit;
  try
    if not Assigned(FProject) or (Trim(FCommitEditor.MessageText) = '') then Exit;
    MessageBox.Text := FCommitEditor.MessageText;
    if FCommitEditor.Snapshot = '' then Exit;
    Worker := TCommitWorker.Create(FProject.Root, FCommitEditor.Branch, MessageBox.Text,
      FCommitEditor.Snapshot);
    if not StartIndex(Worker) then
    begin
      Worker.Free;
      MessageDlg('Git', 'Repository busy. Your message was kept as a draft.', mtInformation, [mbOK], 0);
    end;
  finally
    FreeAndNil(FCommitEditor);
    MessageBox.ReadOnly := False;
    UpdateCommitButton;
  end;
end;

procedure TLazGitProjectFrame.CommitFinished(Worker: TIndexWorker);
begin
  if not Assigned(FProject) then Exit;
  FProject.Branch.UpdateDirectory(FProject.Root, True);
  if not Worker.IndexUpdated then Exit;
  // The user may already be drafting the next commit while a hook runs.
  if Worker is TUndoWorker then
  begin
    if MessageBox.Text = '' then MessageBox.Text := TUndoWorker(Worker).MessageText;
  end
  else if MessageBox.Text = TCommitWorker(Worker).MessageText then MessageBox.Clear;
  CloseDiffPreview(FProject.Root);
  RefreshBranchEditors(FProject);
end;

procedure TLazGitProjectFrame.MessageKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  Shift := Shift * [ssCtrl, ssShift, ssAlt, ssMeta];
  if (Key = VK_ESCAPE) and (Shift = []) then
  begin
    Key := 0;
    MessageBox.Clear;
  end
  else if (Key = VK_RETURN) and (Shift = [ssCtrl]) then
  begin
    Key := 0;
    CommitButtonClick(Sender);
  end;
end;

procedure TLazGitProjectFrame.MessageChanged(Sender: TObject);
begin
  if Assigned(FProject) then FProject.CommitMessage := MessageBox.Text;
  UpdateCommitButton;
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
  UpdateCommitButton;
end;

procedure TLazGitProjectFrame.FitHeading(Sender: TObject);
const
  Ellipsis = '…';
var
  Heading: TLabel;
  FullName, Suffix: string;
  Lo, Hi, Mid: Integer;
begin
  if (FProject = nil) or (Parent = nil) or (csLoading in ComponentState) then Exit;
  Heading := Sender as TLabel;
  FullName := Heading.Hint;
  if Heading = BranchLabel then Suffix := ' ▾' else Suffix := '';
  if (Heading = ProjectLabel) and (ExtractFileName(FullName) <> '') then
    FullName := ExtractFileName(FullName);
  Heading.Canvas.Font.Assign(Heading.Font);
  if Heading.Canvas.TextWidth(FullName + Suffix) <= Heading.ClientWidth then
  begin
    Heading.Caption := FullName + Suffix;
    Exit;
  end;
  Lo := 0;
  Hi := UTF8Length(FullName);
  while Lo < Hi do
  begin
    Mid := (Lo + Hi + 1) div 2;
    if Heading.Canvas.TextWidth(UTF8Copy(FullName, 1, Mid) + Ellipsis + Suffix) <= Heading.ClientWidth then
      Lo := Mid
    else
      Hi := Mid - 1;
  end;
  Heading.Caption := UTF8Copy(FullName, 1, Lo) + Ellipsis + Suffix;
end;

end.
