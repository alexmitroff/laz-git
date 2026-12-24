unit uDiffPreview;

{$mode objfpc}{$H+}

interface

uses
  Classes, Controls, Forms, ExtCtrls, StdCtrls, Buttons, SynEdit, SynEditTypes,
  SynEditMiscClasses, Menus, uComparison, uStatus, uFileList;

type
  TDiffPosition = record
    Caret, First, Last: TPoint;
    Top, Left: Integer;
  end;

  TLazGitDiffPreview = class(TFrame)
    Toolbar, OldPanel, NewPanel: TPanel;
    Title, OldTitle, NewTitle: TLabel;
    PreviousButton, NextButton, CloseButton: TSpeedButton;
    LinesButton: TSpeedButton;
    DiffMenu: TPopupMenu;
    DiffMenuSelectedLines: TMenuItem;
    OldEdit, NewEdit: TSynEdit;
    Divider: TSplitter;
    Completion: TTimer;
    procedure PrepareMenu(Sender: TObject);
    procedure ApplyLines(Sender: TObject);
    procedure Navigate(Sender: TObject);
    procedure Dismiss(Sender: TObject);
    procedure DividerMoved(Sender: TObject);
    procedure CheckResult(Sender: TObject);
  private
    FWorker: TComparisonWorker;
    FRequest: TComparisonRequest;
    FSnapshot: TComparisonSnapshot;
    FSource: TLazGitFileList;
    FWriting: TIndexWorker;
    FSelection: TSynEdit;
    FRestoreSelection: TSynEdit;
    FOldPosition, FNewPosition: TDiffPosition;
    FRestore: Boolean;
    FPending, FScrolling: Boolean;
    FSplit: Double;
    FChange: Integer;
    property Rows: TComparisonLines read FSnapshot.Rows;
    function SelectedRows(out First, Last: Integer): Boolean;
    procedure UpdateLineAction(Edit: TSynEdit);
    procedure BindSource(Source: TLazGitFileList);
    procedure SetupEditor(Edit: TSynEdit);
    procedure Start;
    procedure Display;
    procedure UpdateOverviews;
    procedure Scroll(Sender: TObject; Changes: TSynStatusChanges);
    procedure KeyPressed(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FocusChanged(Sender: TObject; LastControl: TControl);
    procedure FocusPreview(Data: PtrInt);
    procedure CloseTab(Data: PtrInt);
    procedure FitPanes(Sender: TObject);
    procedure ClearPreview;
    procedure Preview(const Request: TComparisonRequest; Activate: Boolean);
  protected
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

procedure PreviewFile(Source: TLazGitFileList; const Root: string; const Item: TFileStatus;
  Staged, Selected: Boolean);
procedure DiffIndexFinished(Worker: TIndexWorker);
procedure CloseDiffPreview(const Root: string; const Targets: TFileStatuses = nil);

implementation

uses
  SysUtils, Math, Graphics, LCLType, SrcEditorIntf, EditorSyntaxHighlighterDef,
  SynEditHighlighter, SynEditMarkup, LazIDEIntf, ProjectIntf, Dialogs, uSettings,
  SynGutterLineNumber, SynGutterLineOverview, uDiff, uGutter, uTheme, uWorkerResult, uLineIndex;

{$R *.lfm}

const
  PreviewName = 'LazGitDiffPreview';

type
  TDiffNumbers = class(TSynGutterLineNumber)
  public
    procedure Paint(Canvas: TCanvas; AClip: TRect; FirstLine, LastLine: Integer); override;
  end;

  TDiffMarkup = class(TSynEditMarkup)
  private
    FBounds: TChangeBounds;
    FNormal, FMuted: TColor;
    function NextBoundary(Column: Integer): Integer;
  public
    procedure PrepareMarkupForRow(ARow: Integer); override;
    function GetMarkupAttributeAtRowCol(const ARow: Integer;
      const StartCol: TLazSynDisplayTokenBound;
      const Rtl: TLazSynDisplayRtlInfo): TSynSelectedColor; override;
    procedure GetNextMarkupColAfterRowCol(const ARow: Integer;
      const StartCol: TLazSynDisplayTokenBound; const Rtl: TLazSynDisplayRtlInfo;
      out NextPhys, NextLog: Integer); override;
  end;

// Identify our tab by its owned frame, never by a user's filename or caption.
function FindTab(out View: TLazGitDiffPreview): TSourceEditorInterface;
var
  I: Integer;
  Editor: TSourceEditorInterface;
  Component: TComponent;
begin
  View := nil;
  Result := nil;
  if not Assigned(SourceEditorManagerIntf) then Exit;
  for I := 0 to SourceEditorManagerIntf.SourceEditorCount - 1 do
  begin
    Editor := SourceEditorManagerIntf.SourceEditors[I];
    if not Assigned(Editor) or not Assigned(Editor.EditorControl) then Continue;
    Component := Editor.EditorControl.FindComponent(PreviewName);
    if not (Component is TLazGitDiffPreview) then Continue;
    View := TLazGitDiffPreview(Component);
    Exit(Editor);
  end;
end;

procedure CloseDiffPreview(const Root: string; const Targets: TFileStatuses);
var
  View: TLazGitDiffPreview;
  Item: TFileStatus;
begin
  if (FindTab(View) = nil) or (View.FRequest.Root <> Root) then Exit;
  if Length(Targets) = 0 then View.Dismiss(nil)
  else if not View.FRequest.Staged then
    for Item in Targets do
      if Item.Path = View.FRequest.Item.Path then
      begin
        View.Dismiss(nil);
        Exit;
      end;
end;

function CreateTab: TSourceEditorInterface;
var
  TabName: string;
  ProjectFile: TLazProjectFile;
  Descriptor: TProjectFileDescriptor;
begin
  Result := nil;
  if not Assigned(ProjectFileDescriptors) then Exit;
  Descriptor := FileDescriptorText;
  if not Assigned(Descriptor) then Exit;
  // A relative name creates a virtual buffer. Only the frame holds diff text.
  TabName := LazarusIDE.CreateNewUniqueFilename('Git Diff', '', nil, [], True);
  if (TabName = '') or Assigned(SourceEditorManagerIntf.SourceEditorIntfWithFilename(TabName)) then Exit;
  if LazarusIDE.DoNewEditorFile(Descriptor, TabName, '',
    [nfIsNotPartOfProject, nfOpenInEditor]) <> mrOK then Exit;
  Result := SourceEditorManagerIntf.SourceEditorIntfWithFilename(TabName);
  if not Assigned(Result) or (Result.FileName <> TabName) then Exit(nil);
  // Lazarus marks both objects modified when it creates an empty virtual file.
  Result.ReadOnly := True;
  Result.Modified := False;
  ProjectFile := Result.GetProjectFile;
  if Assigned(ProjectFile) then ProjectFile.ClearModifieds;
end;

constructor TLazGitDiffPreview.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  Name := PreviewName;
  FSplit := 0.5;
  OnResize := @FitPanes;
  SetupEditor(OldEdit);
  SetupEditor(NewEdit);
  Screen.AddHandlerActiveControlChanged(@FocusChanged);
end;

destructor TLazGitDiffPreview.Destroy;
begin
  Screen.RemoveHandlerActiveControlChanged(@FocusChanged);
  Application.RemoveAsyncCalls(Self);
  if Assigned(Completion) then Completion.Enabled := False;
  FWorker.Free;
  inherited Destroy;
end;

procedure TLazGitDiffPreview.SetupEditor(Edit: TSynEdit);
var
  Native, Numbers: TSynGutterLineNumber;
  Overview: TSynGutterLineOverview;
begin
  if Assigned(SourceEditorManagerIntf) then
    if not SourceEditorManagerIntf.GetEditorControlSettings(Edit) then Edit.Color := clWindow;
  Edit.ReadOnly := True;
  Edit.PopupMenu := DiffMenu;
  Edit.OnKeyDown := @KeyPressed;
  // The manager owns the markup. Paint it below native selections and search hits.
  Edit.MarkupManager.AddMarkUp(TDiffMarkup.Create(Edit), True);
  Edit.OnStatusChange := @Scroll;
  Overview := Edit.RightGutter.LineOverviewPart;
  if not Assigned(Overview) then
  begin
    Overview := TSynGutterLineOverview.Create(Edit.RightGutter.Parts);
    Overview.MarkupInfo.Background := Edit.Gutter.Color;
  end;
  Overview.Visible := True;
  Edit.RightGutter.Visible := True;
  Native := TSynGutterLineNumber(Edit.Gutter.Parts.ByClass[TSynGutterLineNumber, 0]);
  if not Assigned(Native) then Exit;
  Numbers := TDiffNumbers.Create(Edit.Gutter.Parts);
  Numbers.Assign(Native);
  Numbers.Index := Native.Index;
  Native.Visible := False;
  Numbers.Visible := True;
end;

procedure TLazGitDiffPreview.FitPanes(Sender: TObject);
begin
  OldPanel.Width := Max(1, Round((ClientWidth - Divider.Width) * FSplit));
end;

procedure TLazGitDiffPreview.DividerMoved(Sender: TObject);
begin
  if ClientWidth > Divider.Width then FSplit := OldPanel.Width / (ClientWidth - Divider.Width);
end;

procedure TLazGitDiffPreview.FocusChanged(Sender: TObject; LastControl: TControl);
begin
  if (Screen.ActiveControl = OldEdit) or (Screen.ActiveControl = NewEdit) then
    UpdateLineAction(TSynEdit(Screen.ActiveControl));
  // The notebook focuses its own SynEdit when switching back to the diff tab.
  if Visible and (Screen.ActiveControl = Owner) then
    Application.QueueAsyncCall(@FocusPreview, 0);
end;

procedure TLazGitDiffPreview.FocusPreview(Data: PtrInt);
begin
  if (Screen.ActiveControl = Owner) and NewEdit.CanFocus then NewEdit.SetFocus;
end;

procedure TLazGitDiffPreview.KeyPressed(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key <> VK_ESCAPE then Exit;
  Key := 0;
  Dismiss(Self);
end;

procedure TLazGitDiffPreview.Dismiss(Sender: TObject);
begin
  // Closing the IDE page can destroy this frame during its own button event.
  Application.RemoveAsyncCalls(Self);
  Application.QueueAsyncCall(@CloseTab, 0);
end;

procedure TLazGitDiffPreview.CloseTab(Data: PtrInt);
var
  Editor: TSourceEditorInterface;
  View: TLazGitDiffPreview;
  Outcome: TModalResult;
begin
  Editor := FindTab(View);
  if (View <> Self) or not Assigned(LazarusIDE) then Exit;
  Outcome := LazarusIDE.DoCloseEditorFile(Editor, [cfSaveFirst]);
  if not (Outcome in [mrOK, mrCancel, mrAbort]) then
    MessageDlg('Git', 'Could not close the Git Diff tab.', mtError, [mbOK], 0);
end;

procedure TLazGitDiffPreview.Start;
begin
  FPending := False;
  FWorker := TComparisonWorker.Create(FRequest);
  FWorker.Start;
  Completion.Enabled := True;
end;

procedure TLazGitDiffPreview.ClearPreview;
begin
  FWriting := nil;
  FSnapshot := Default(TComparisonSnapshot);
  UpdateLineAction(nil);
  UpdateOverviews;
  OldEdit.Clear;
  NewEdit.Clear;
  PreviousButton.Enabled := False;
  NextButton.Enabled := False;
end;

function PositionOf(Edit: TSynEdit): TDiffPosition;
begin
  Result.Caret := Edit.CaretXY;
  Result.First := Edit.BlockBegin;
  Result.Last := Edit.BlockEnd;
  Result.Top := Edit.TopLine;
  Result.Left := Edit.LeftChar;
end;

procedure RestorePosition(Edit: TSynEdit; const Saved: TDiffPosition);
var
  Caret: TPoint;
begin
  Caret := Saved.Caret;
  Caret.Y := Min(Caret.Y, Max(1, Edit.Lines.Count));
  Edit.CaretXY := Caret;
  if Saved.First.Y <= Edit.Lines.Count then
  begin
    Edit.BlockBegin := Saved.First;
    Edit.BlockEnd := Saved.Last;
  end;
  Edit.TopLine := Saved.Top;
  Edit.LeftChar := Saved.Left;
end;

procedure TLazGitDiffPreview.Preview(const Request: TComparisonRequest; Activate: Boolean);
begin
  if Activate then Application.RemoveAsyncCalls(Self);
  FRestore := not Activate;
  if FRestore then
  begin
    FOldPosition := PositionOf(OldEdit);
    FNewPosition := PositionOf(NewEdit);
    FRestoreSelection := FSelection;
  end;
  FRequest := Request;
  ClearPreview;
  if Request.Staged then LinesButton.Caption := 'Unstage Selected Lines'
  else LinesButton.Caption := 'Stage Selected Lines';
  DiffMenuSelectedLines.Caption := LinesButton.Caption;
  LinesButton.Hint := LineStagingError(Request.Item, Request.Staged);
  LinesButton.ShowHint := LinesButton.Hint <> '';
  DiffMenuSelectedLines.Hint := LinesButton.Hint;
  Title.Caption := 'Loading diff: ' + Request.Item.Path;
  Title.Hint := Request.Item.Path;
  if Request.Staged then
  begin
    OldTitle.Caption := 'HEAD';
    NewTitle.Caption := 'Index';
  end
  else
  begin
    OldTitle.Caption := 'Index';
    if Request.HasBuffer then NewTitle.Caption := 'Working tree (unsaved)'
    else NewTitle.Caption := 'Working tree';
  end;
  if Activate then
  begin
    Show;
    BringToFront;
    FitPanes(nil);
    if NewEdit.CanFocus then NewEdit.SetFocus;
  end;
  if Assigned(FWorker) then
  begin
    FWorker.Terminate;
    FPending := True;
  end
  else Start;
end;

procedure TLazGitDiffPreview.CheckResult(Sender: TObject);
begin
  if not FWorker.Finished then Exit;
  Completion.Enabled := False;
  try
    if AcceptWorkerResult(FWorker) then Display
    else if not FWorker.Terminated then
    begin
      Title.Caption := FWorker.FailureMessage;
      Title.Hint := Title.Caption;
    end;
  finally
    FreeAndNil(FWorker);
  end;
  if FPending then Start;
end;

procedure TLazGitDiffPreview.UpdateOverviews;
var
  Removed, Added: TGutterChanges;
  I: Integer;
begin
  Removed := nil;
  Added := nil;
  if Length(Rows) > 0 then
  begin
    // Both panes use aligned display lines, including gaps on the opposite side.
    SetLength(Removed, Length(Rows) + 1);
    SetLength(Added, Length(Rows) + 1);
    for I := 0 to High(Rows) do
    begin
      if not Rows[I].Changed then Continue;
      if Rows[I].OldNumber > 0 then Removed[I + 1] := [gcDeletedLine];
      if Rows[I].NewNumber > 0 then Added[I + 1] := [gcAdded];
    end;
  end;
  TLazGitGutter.SetOverview(OldEdit, Removed);
  TLazGitGutter.SetOverview(NewEdit, Added);
end;

procedure TLazGitDiffPreview.Display;
var
  Row: TComparisonLine;
  Language: TIdeSyntaxHighlighterID;
  Syntax: TSynCustomHighlighter;
begin
  Syntax := nil;
  if Assigned(IdeSyntaxHighlighters) then
  begin
    Language := IdeSyntaxHighlighters.GetIdForFileExtension(ExtractFileExt(FRequest.Item.Path));
    if Language <> IdeHighlighterNoneID then
      Syntax := IdeSyntaxHighlighters.SharedInstances[Language] as TSynCustomHighlighter;
  end;
  FSnapshot := FWorker.Snapshot;
  FChange := -1;
  FScrolling := True;
  OldEdit.BeginUpdate;
  NewEdit.BeginUpdate;
  try
    OldEdit.Highlighter := Syntax;
    NewEdit.Highlighter := Syntax;
    for Row in Rows do
    begin
      if Row.OldNumber = 0 then OldEdit.Lines.Add('')
      else OldEdit.Lines.Add(FWorker.OldLines[Row.OldNumber - 1]);
      if Row.NewNumber = 0 then NewEdit.Lines.Add('')
      else NewEdit.Lines.Add(FWorker.NewLines[Row.NewNumber - 1]);
    end;
  finally
    NewEdit.EndUpdate;
    OldEdit.EndUpdate;
    FScrolling := False;
  end;
  UpdateOverviews;
  Title.Caption := FRequest.Item.Path;
  Navigate(NextButton);
  if FRestore then
  begin
    FScrolling := True;
    try
      RestorePosition(OldEdit, FOldPosition);
      RestorePosition(NewEdit, FNewPosition);
    finally
      FScrolling := False;
    end;
    UpdateLineAction(FRestoreSelection);
  end;
  NextButton.Enabled := FChange >= 0;
  PreviousButton.Enabled := NextButton.Enabled;
  if FChange < 0 then Title.Caption := Title.Caption + ' — No text changes';
end;

procedure TLazGitDiffPreview.Navigate(Sender: TObject);
var
  I, Step, Index: Integer;
begin
  if Sender = PreviousButton then Step := -1 else Step := 1;
  Index := FChange;
  for I := 1 to Length(Rows) do
  begin
    Index := (Index + Step + Length(Rows)) mod Length(Rows);
    if not Rows[Index].Changed or ((Index > 0) and Rows[Index - 1].Changed) then Continue;
    FChange := Index;
    OldEdit.TopLine := Max(1, Index - 2);
    NewEdit.TopLine := OldEdit.TopLine;
    Exit;
  end;
end;

procedure TLazGitDiffPreview.Scroll(Sender: TObject; Changes: TSynStatusChanges);
var
  Source, Target: TSynEdit;
begin
  if FScrolling or (csDestroying in ComponentState) then Exit;
  if scSelection in Changes then UpdateLineAction(Sender as TSynEdit);
  if Changes * [scTopLine, scLeftChar] = [] then Exit;
  Source := Sender as TSynEdit;
  if Source = OldEdit then Target := NewEdit else Target := OldEdit;
  FScrolling := True;
  try
    if scTopLine in Changes then Target.TopLine := Source.TopLine;
    if scLeftChar in Changes then Target.LeftChar := Source.LeftChar;
  finally
    FScrolling := False;
  end;
end;

procedure TDiffNumbers.Paint(Canvas: TCanvas; AClip: TRect; FirstLine, LastLine: Integer);
var
  View: TLazGitDiffPreview;
  Role: TGitColorRole;
  Tint: TColor;
  Row, Line, TopIndex, Number: Integer;
  Cell: TRect;
  Text: string;
  Colors: TSynSelectedColor;
begin
  View := SynEdit.Owner as TLazGitDiffPreview;
  if SynEdit = View.OldEdit then Role := gcrDeleted else Role := gcrAdded;
  Tint := GitSettings.Theme.DiffBackground(Role, SynEdit.Font.Color, MarkupInfoInternal.Background);
  TopIndex := GutterArea.TextArea.TopLine - 1;
  Cell := AClip;
  Gutter.TextDrawer.BeginDrawing(Canvas.Handle);
  try
    for Row := FirstLine to LastLine do
    begin
      Line := ViewedTextBuffer.DisplayView.ViewToTextIndex(TopIndex + Row);
      if (Line < 0) or (Line >= Length(View.Rows)) then Break;
      if Role = gcrDeleted then Number := View.Rows[Line].OldNumber
      else Number := View.Rows[Line].NewNumber;
      if Row = CaretRow then Colors := MarkupInfoCurLineMerged
      else Colors := MarkupInfoInternal;
      Gutter.TextDrawer.SetForeColor(Colors.Foreground);
      Gutter.TextDrawer.Style := Colors.Style;
      if (Number > 0) and View.Rows[Line].Changed then Gutter.TextDrawer.SetBackColor(Tint)
      else Gutter.TextDrawer.SetBackColor(Colors.Background);
      Text := '';
      if (Number > 0) and (ViewedTextBuffer.DisplayView.TextToViewIndex(Line).Top = TopIndex + Row) then
        Text := IntToStr(Number);
      Cell.Bottom := Cell.Top + SynEdit.LineHeight;
      Gutter.TextDrawer.ExtTextOut(Cell.Left, Cell.Top, ETO_OPAQUE or ETO_CLIPPED,
        Cell, PChar(Text), Length(Text));
      Cell.Top := Cell.Bottom;
    end;
  finally
    Gutter.TextDrawer.EndDrawing;
  end;
end;

procedure TDiffMarkup.PrepareMarkupForRow(ARow: Integer);
var
  Role: TGitColorRole;
  Edit: TSynEdit;
  View: TLazGitDiffPreview;
  Row: TComparisonLine;
begin
  FNormal := clNone;
  FBounds := nil;
  Edit := SynEdit as TSynEdit;
  View := Edit.Owner as TLazGitDiffPreview;
  if (ARow < 1) or (ARow > Length(View.Rows)) then Exit;
  Row := View.Rows[ARow - 1];
  if not Row.Changed then Exit;
  if Edit = View.OldEdit then
  begin
    if Row.OldNumber = 0 then Exit;
    FBounds := Row.OldBounds;
    Role := gcrDeleted;
  end
  else
  begin
    if Row.NewNumber = 0 then Exit;
    FBounds := Row.NewBounds;
    Role := gcrAdded;
  end;
  FNormal := GitSettings.Theme.DiffBackground(Role, Edit.Font.Color, Edit.Color);
  if (Row.OldNumber > 0) and (Row.NewNumber > 0) then
    FMuted := GitSettings.Theme.DiffBackground(Role, Edit.Font.Color, Edit.Color, True)
  else FMuted := FNormal;
end;

function TDiffMarkup.NextBoundary(Column: Integer): Integer;
var
  Stop, Mid: Integer;
begin
  Result := 0;
  Stop := Length(FBounds);
  while Result < Stop do
  begin
    Mid := (Result + Stop) div 2;
    if FBounds[Mid] <= Column then Result := Mid + 1 else Stop := Mid;
  end;
end;

function TDiffMarkup.GetMarkupAttributeAtRowCol(const ARow: Integer;
  const StartCol: TLazSynDisplayTokenBound;
  const Rtl: TLazSynDisplayRtlInfo): TSynSelectedColor;
begin
  if FNormal = clNone then Exit(nil);
  Result := MarkupInfo;
  Result.Foreground := clNone;
  if Odd(NextBoundary(StartCol.Logical)) then Result.Background := FNormal
  else Result.Background := FMuted;
end;

procedure TDiffMarkup.GetNextMarkupColAfterRowCol(const ARow: Integer;
  const StartCol: TLazSynDisplayTokenBound; const Rtl: TLazSynDisplayRtlInfo;
  out NextPhys, NextLog: Integer);
var
  Index: Integer;
begin
  NextPhys := -1;
  NextLog := -1;
  Index := NextBoundary(StartCol.Logical);
  if Index < Length(FBounds) then NextLog := FBounds[Index];
end;

function ActivateTab(Editor: TSourceEditorInterface; var View: TLazGitDiffPreview): Boolean;
var
  Window: TSourceEditorWindowInterface;
begin
  Result := False;
  if Editor = nil then Editor := CreateTab;
  if Editor = nil then Exit;
  Window := SourceEditorManagerIntf.SourceWindowWithEditor(Editor);
  if Window = nil then Exit;
  SourceEditorManagerIntf.ActiveEditor := Editor;
  SourceEditorManagerIntf.ShowActiveWindowOnTop(False);
  if View = nil then View := TLazGitDiffPreview.Create(Editor.EditorControl);
  Window.AddControlToEditor(Editor, View, alClient);
  Result := Assigned(View.Parent);
end;

procedure TLazGitDiffPreview.BindSource(Source: TLazGitFileList);
begin
  if FSource = Source then Exit;
  if Assigned(FSource) then FSource.RemoveFreeNotification(Self);
  FSource := Source;
  if Assigned(FSource) then FSource.FreeNotification(Self);
end;

procedure TLazGitDiffPreview.Notification(AComponent: TComponent; Operation: TOperation);
begin
  if (Operation = opRemove) and Assigned(FSource) and (AComponent = FSource) then
  begin
    FSource := nil;
    FWriting := nil;
    if not (csDestroying in ComponentState) then UpdateLineAction(nil);
  end;
  inherited Notification(AComponent, Operation);
end;

function TLazGitDiffPreview.SelectedRows(out First, Last: Integer): Boolean;
var
  I: Integer;
begin
  Result := False;
  if not Assigned(FSource) or Assigned(FWriting)
    or not Assigned(FSelection) or not FSelection.SelAvail then Exit;
  if LineStagingError(FRequest.Item, FRequest.Staged) <> '' then Exit;
  if FSelection.SelectionMode <> smNormal then Exit;
  First := FSelection.BlockBegin.Y - 1;
  Last := FSelection.BlockEnd.Y - 1;
  // A selection ending at the start of the next line excludes that line.
  if (FSelection.BlockEnd.X = 1) and (FSelection.BlockEnd.Y > FSelection.BlockBegin.Y) then
    Dec(Last);
  Last := Min(Last, High(Rows));
  if First < 0 then Exit;
  for I := First to Last do
    if Rows[I].Changed then Exit(True);
end;

procedure TLazGitDiffPreview.UpdateLineAction(Edit: TSynEdit);
var
  First, Last: Integer;
begin
  FSelection := Edit;
  LinesButton.Enabled := SelectedRows(First, Last);
  DiffMenuSelectedLines.Enabled := LinesButton.Enabled;
end;

procedure TLazGitDiffPreview.PrepareMenu(Sender: TObject);
begin
  if DiffMenu.PopupComponent is TSynEdit then UpdateLineAction(TSynEdit(DiffMenu.PopupComponent))
  else UpdateLineAction(nil);
end;

procedure ReadEditorBuffer(var Request: TComparisonRequest); forward;

procedure TLazGitDiffPreview.ApplyLines(Sender: TObject);
var
  First, Last: Integer;
  Worker: TLineIndexWorker;
  Current: TComparisonRequest;
begin
  if not SelectedRows(First, Last) then Exit;
  Current := FRequest;
  ReadEditorBuffer(Current);
  if (Current.HasBuffer <> FRequest.HasBuffer) or (Current.Revision <> FRequest.Revision)
    or (Current.Buffer <> FRequest.Buffer) then
  begin
    Preview(Current, False);
    MessageDlg('Git', 'Editor changed. Review the refreshed diff.', mtInformation, [mbOK], 0);
    Exit;
  end;
  Worker := TLineIndexWorker.Create(FRequest, FSnapshot, First, Last);
  if not FSource.StartIndex(Worker) then
  begin
    MessageDlg('Git', 'An index update is already in progress.', mtInformation, [mbOK], 0);
    Exit;
  end;
  FWriting := Worker;
  UpdateLineAction(FSelection);
end;

procedure ReadEditorBuffer(var Request: TComparisonRequest);
var
  Editor: TSourceEditorInterface;
begin
  if Request.Staged then Exit;
  Editor := SourceEditorManagerIntf.SourceEditorIntfWithFilename(
    IncludeTrailingPathDelimiter(Request.Root) + Request.Item.Path);
  Request.HasBuffer := Assigned(Editor) and Editor.Modified;
  Request.Revision := 0;
  if Assigned(Editor) and (Editor.EditorControl is TCustomSynEdit) then
    Request.Revision := TCustomSynEdit(Editor.EditorControl).ChangeStamp;
  if Request.HasBuffer then Request.Buffer := Editor.SourceText
  else Request.Buffer := '';
end;

procedure DiffIndexFinished(Worker: TIndexWorker);
var
  View: TLazGitDiffPreview;
  Request: TComparisonRequest;
  Item: TFileStatus;
begin
  if not (Worker is TLineIndexWorker) or (FindTab(View) = nil) then Exit;
  if View.FWriting <> Worker then Exit;
  View.FWriting := nil;
  Request := View.FRequest;
  ReadEditorBuffer(Request);
  if Worker.Success then
    for Item in Worker.Files do
      if (Item.Path = Request.Item.Path) and
        ((Request.Staged and (Item.IndexCode <> ' ')) or
        (not Request.Staged and (Item.WorkTreeCode <> ' '))) then
      begin
        Request.Item := Item;
        View.Preview(Request, False);
        Exit;
      end;
  if Worker.Success and (Request.HasBuffer or
    (Request.Staged and (Request.Item.IndexCode = 'M')) or
    (not Request.Staged and (Request.Item.WorkTreeCode = 'M'))) then
  begin
    Request.Item.WorkTreeCode := 'M';
    View.Preview(Request, False);
    Exit;
  end;
  View.ClearPreview;
  if Worker.Success then View.Title.Caption := Request.Item.Path + ' — No text changes'
  else View.Title.Caption := Request.Item.Path + ' — Refresh Changes';
end;

procedure PreviewFile(Source: TLazGitFileList; const Root: string; const Item: TFileStatus;
  Staged, Selected: Boolean);
var
  Tab: TSourceEditorInterface;
  View: TLazGitDiffPreview;
  Request: TComparisonRequest;
begin
  if not Assigned(SourceEditorManagerIntf) or not Assigned(LazarusIDE) then Exit;
  Tab := FindTab(View);
  if not Selected then
  begin
    if Assigned(View) and (View.FRequest.Root = Root) and
      (View.FRequest.Item.Path = Item.Path) and (View.FRequest.Staged = Staged) then
      View.Dismiss(nil);
    Exit;
  end;
  Request := Default(TComparisonRequest);
  Request.Root := Root;
  Request.Item := Item;
  Request.Staged := Staged;
  ReadEditorBuffer(Request);
  if ActivateTab(Tab, View) then
  begin
    View.BindSource(Source);
    View.Preview(Request, True);
  end
  else MessageDlg('Git', 'Could not open the Git Diff tab.', mtError, [mbOK], 0);
end;

end.
