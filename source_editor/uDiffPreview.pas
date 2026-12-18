unit uDiffPreview;

{$mode objfpc}{$H+}

interface

uses
  Classes, Controls, Forms, ExtCtrls, StdCtrls, Buttons, SynEdit, SynEditTypes,
  SynEditMiscClasses, SynGutterLineNumber, uComparison, uStatus;

type
  TLazGitDiffPreview = class(TFrame)
    Toolbar, OldPanel, NewPanel: TPanel;
    Title, OldTitle, NewTitle: TLabel;
    PreviousButton, NextButton, CloseButton: TSpeedButton;
    OldEdit, NewEdit: TSynEdit;
    Divider: TSplitter;
    Completion: TTimer;
    procedure Navigate(Sender: TObject);
    procedure Dismiss(Sender: TObject);
    procedure DividerMoved(Sender: TObject);
    procedure CheckResult(Sender: TObject);
  private
    FWorker: TComparisonWorker;
    FRequest: TComparisonRequest;
    FRows: TComparisonLines;
    FPending, FScrolling: Boolean;
    FSplit: Double;
    FChange: Integer;
    FOldNumbers: TSynGutterLineNumber;
    procedure SetupEditor(Edit: TSynEdit);
    procedure Start;
    procedure Display;
    procedure Scroll(Sender: TObject; Changes: TSynStatusChanges);
    procedure LineNumber(Sender: TSynGutterLineNumber; Line: Integer;
      out AText: string; const Info: TSynEditGutterLineInfo);
    procedure KeyPressed(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure FocusChanged(Sender: TObject; LastControl: TControl);
    procedure FocusPreview(Data: PtrInt);
    procedure CloseTab(Data: PtrInt);
    procedure FitPanes(Sender: TObject);
    procedure Preview(const Request: TComparisonRequest);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

procedure PreviewFile(const Root: string; const Item: TFileStatus; Staged, Selected: Boolean);

implementation

uses
  SysUtils, Math, Graphics, LCLType, SrcEditorIntf, EditorSyntaxHighlighterDef,
  SynEditHighlighter, SynEditMarkup, LazIDEIntf, ProjectIntf, Dialogs, uSettings,
  uTheme, uWorkerResult;

{$R *.lfm}

const
  PreviewName = 'LazGitDiffPreview';

type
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
  Numbers: TSynGutterLineNumber;
begin
  if Assigned(SourceEditorManagerIntf) then
    if not SourceEditorManagerIntf.GetEditorControlSettings(Edit) then Edit.Color := clWindow;
  Edit.ReadOnly := True;
  Edit.OnKeyDown := @KeyPressed;
  // The manager owns the markup. Paint it below native selections and search hits.
  Edit.MarkupManager.AddMarkUp(TDiffMarkup.Create(Edit), True);
  Edit.OnStatusChange := @Scroll;
  Numbers := TSynGutterLineNumber(Edit.Gutter.Parts.ByClass[TSynGutterLineNumber, 0]);
  if not Assigned(Numbers) then Exit;
  if Edit = OldEdit then FOldNumbers := Numbers;
  Numbers.Visible := True;
  Numbers.OnFormatLineNumber := @LineNumber;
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
  FRequest.Buffer := '';
  FWorker.Start;
  Completion.Enabled := True;
end;

procedure TLazGitDiffPreview.Preview(const Request: TComparisonRequest);
begin
  Application.RemoveAsyncCalls(Self);
  FRequest := Request;
  FRows := nil;
  OldEdit.Clear;
  NewEdit.Clear;
  Title.Caption := 'Loading diff: ' + Request.Item.Path;
  Title.Hint := Request.Item.Path;
  PreviousButton.Enabled := False;
  NextButton.Enabled := False;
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
  Show;
  BringToFront;
  FitPanes(nil);
  if NewEdit.CanFocus then NewEdit.SetFocus;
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
  FRows := FWorker.Rows;
  FChange := -1;
  FScrolling := True;
  OldEdit.BeginUpdate;
  NewEdit.BeginUpdate;
  try
    OldEdit.Highlighter := Syntax;
    NewEdit.Highlighter := Syntax;
    for Row in FRows do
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
  Title.Caption := FRequest.Item.Path;
  Navigate(NextButton);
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
  for I := 1 to Length(FRows) do
  begin
    Index := (Index + Step + Length(FRows)) mod Length(FRows);
    if not FRows[Index].Changed or ((Index > 0) and FRows[Index - 1].Changed) then Continue;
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

procedure TLazGitDiffPreview.LineNumber(Sender: TSynGutterLineNumber; Line: Integer;
  out AText: string; const Info: TSynEditGutterLineInfo);
var
  Number: Integer;
begin
  AText := '';
  if (Line < 1) or (Line > Length(FRows)) then Exit;
  if Sender = FOldNumbers then Number := FRows[Line - 1].OldNumber
  else Number := FRows[Line - 1].NewNumber;
  if Number > 0 then AText := IntToStr(Number);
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
  if (ARow < 1) or (ARow > Length(View.FRows)) then Exit;
  Row := View.FRows[ARow - 1];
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

procedure PreviewFile(const Root: string; const Item: TFileStatus; Staged, Selected: Boolean);
var
  Editor, Tab: TSourceEditorInterface;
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
  if not Staged then
  begin
    Editor := SourceEditorManagerIntf.SourceEditorIntfWithFilename(
      IncludeTrailingPathDelimiter(Root) + Item.Path);
    if Assigned(Editor) and Editor.Modified then
    begin
      Request.HasBuffer := True;
      Request.Buffer := Editor.SourceText;
    end;
  end;
  if ActivateTab(Tab, View) then View.Preview(Request)
  else MessageDlg('Git', 'Could not open the Git Diff tab.', mtError, [mbOK], 0);
end;

end.
