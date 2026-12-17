unit LazGitEditor;

{$mode objfpc}{$H+}
{$modeswitch advancedrecords}

interface

uses
  Classes, ExtCtrls, SrcEditorIntf, LazGitBlame, LazGitOverlay, LazGitBranch;

type
  TPartialBlameCache = record
    Snapshot: TBlameSnapshot;
    Page: TBlamePage;
    function Covers(First, Last: Integer): Boolean;
    function AnnotationFor(Line: Integer): string;
  end;

  TLazGitEditor = class(TComponent)
  private
    FTimer, FCompletion: TTimer;
    FWorker: TBlameWorker;
    FOverlay: TLazGitOverlay;
    FBranch: TLazGitBranch;
    FOnBranchCaption: TNotifyEvent;
    FCache: TPartialBlameCache;
    FCaretLine: Integer;
    FModified: Boolean;
    FEditor: TSourceEditorInterface;
    FChangeStamp: Int64;
    procedure PublishBranch(Sender: TObject);
    function GetBranchName: string;
    procedure EditorChanged({%H-}Sender: TObject);
    procedure RefreshBranch(Sender: TObject);
    procedure BranchChanged(Sender: TObject);
    procedure EditorDestroyed(Sender: TObject);
    procedure Capture(Sender: TObject);
    procedure CheckResult(Sender: TObject);
    procedure Reset;
    function GetAnnotation: string;
  protected
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    property Snapshot: TBlameSnapshot read FCache.Snapshot;
    property Annotation: string read GetAnnotation;
    property BranchName: string read GetBranchName;
    property OnBranchCaption: TNotifyEvent read FOnBranchCaption write FOnBranchCaption;
  end;

implementation

uses
  SysUtils, Math, SynEdit, ComCtrls, LazGitGutter;

function TPartialBlameCache.Covers(First, Last: Integer): Boolean;
begin
  Result := (First >= Snapshot.FirstLine) and (Last <= Snapshot.LastLine);
end;

function TPartialBlameCache.AnnotationFor(Line: Integer): string;
var
  Index: Integer;
begin
  Index := Line - Snapshot.FirstLine;
  if (Index >= 0) and (Index < Length(Page)) then
    Result := Page[Index]
  else
    Result := '';
end;

constructor TLazGitEditor.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FOverlay := TLazGitOverlay.Create(Self);
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 300;
  FTimer.OnTimer := @Capture;
  FCompletion := TTimer.Create(Self);
  FCompletion.Enabled := False;
  FCompletion.Interval := 25;
  FCompletion.OnTimer := @CheckResult;
  SourceEditorManagerIntf.RegisterChangeEvent(semEditorActivate, @EditorChanged);
  SourceEditorManagerIntf.RegisterChangeEvent(semWindowActivate, @EditorChanged);
  SourceEditorManagerIntf.RegisterChangeEvent(semWindowFocused, @RefreshBranch);
  SourceEditorManagerIntf.RegisterChangeEvent(semEditorStatus, @EditorChanged);
  SourceEditorManagerIntf.RegisterChangeEvent(semEditorDestroy, @EditorDestroyed);
  EditorChanged(nil);
end;

destructor TLazGitEditor.Destroy;
begin
  if Assigned(FBranch) then
  begin
    FBranch.OnBranchChanged := nil;
    FBranch.OnCaptionChanged := nil;
  end;
  FTimer.Enabled := False;
  FCompletion.Enabled := False;
  if Assigned(SourceEditorManagerIntf) then
  begin
    SourceEditorManagerIntf.UnregisterChangeEvent(semEditorActivate, @EditorChanged);
    SourceEditorManagerIntf.UnregisterChangeEvent(semWindowActivate, @EditorChanged);
    SourceEditorManagerIntf.UnregisterChangeEvent(semWindowFocused, @RefreshBranch);
    SourceEditorManagerIntf.UnregisterChangeEvent(semEditorStatus, @EditorChanged);
    SourceEditorManagerIntf.UnregisterChangeEvent(semEditorDestroy, @EditorDestroyed);
  end;
  FWorker.Free;
  inherited Destroy;
end;

procedure TLazGitEditor.Reset;
begin
  FOverlay.Clear;
  FTimer.Enabled := False;
  if Assigned(FWorker) then FWorker.Terminate;
  FCache.Page := nil;
  FCaretLine := 0;
  FEditor := nil;
  FCache.Snapshot.FileName := '';
  FCache.Snapshot.FirstLine := 0;
  FCache.Snapshot.LastLine := 0;
  Inc(FCache.Snapshot.Revision);
end;

function TLazGitEditor.GetAnnotation: string;
begin
  Result := FCache.AnnotationFor(FCaretLine);
end;

procedure TLazGitEditor.EditorDestroyed(Sender: TObject);
begin
  if Sender = FEditor then
  begin
    Reset;
    PublishBranch(nil);
  end;
end;

procedure TLazGitEditor.Notification(AComponent: TComponent; Operation: TOperation);
begin
  if (Operation = opRemove) and (AComponent = FBranch) then
  begin
    FBranch := nil;
    PublishBranch(nil);
  end;
  inherited Notification(AComponent, Operation);
end;

function TLazGitEditor.GetBranchName: string;
begin
  if Assigned(FEditor) and Assigned(FBranch) then Result := FBranch.Caption
  else Result := UnknownBranch;
end;

procedure TLazGitEditor.PublishBranch(Sender: TObject);
begin
  if Assigned(FOnBranchCaption) then FOnBranchCaption(Self);
end;

procedure TLazGitEditor.BranchChanged(Sender: TObject);
begin
  if (Sender <> FBranch) or not Assigned(FEditor) then Exit;
  // The buffer can be identical on two branches with different histories.
  Reset;
  EditorChanged(nil);
end;

procedure TLazGitEditor.RefreshBranch(Sender: TObject);
var
  Window: TSourceEditorWindowInterface;
  Bar: TComponent;
  Branch: TLazGitBranch;
begin
  Window := SourceEditorManagerIntf.ActiveSourceWindow;
  if (Window = nil) or (Window.ActiveEditor = nil) then Exit;
  Bar := Window.FindComponent('StatusBar');
  if not (Bar is TStatusBar) then Exit;
  Branch := TLazGitBranch(Bar.FindComponent('LazGitBranchLabel'));
  if Branch = nil then
  begin
    Branch := TLazGitBranch.Create(Bar);
    Branch.Name := 'LazGitBranchLabel';
  end;
  if Branch <> FBranch then
  begin
    if Assigned(FBranch) then
    begin
      FBranch.OnBranchChanged := nil;
      FBranch.OnCaptionChanged := nil;
      FBranch.RemoveFreeNotification(Self);
    end;
    FBranch := Branch;
    FBranch.FreeNotification(Self);
    FBranch.OnBranchChanged := @BranchChanged;
    FBranch.OnCaptionChanged := @PublishBranch;
  end;
  Branch.UpdateBranch(Window.ActiveEditor.FileName, Sender <> nil);
end;

procedure TLazGitEditor.EditorChanged(Sender: TObject);
var
  Editor: TSourceEditorInterface;
  Edit: TCustomSynEdit;
  First, Last, Height: Integer;
  DocumentChanged, FileChanged: Boolean;
begin
  if not Assigned(SourceEditorManagerIntf) then
  begin
    Reset;
    Exit;
  end;
  Editor := SourceEditorManagerIntf.ActiveEditor;
  if (Editor = nil) or not (Editor.EditorControl is TCustomSynEdit) then
  begin
    if Assigned(FEditor) then
    begin
      Reset;
      PublishBranch(nil);
    end;
    Exit;
  end;
  Edit := TCustomSynEdit(Editor.EditorControl);
  Height := Max(1, Edit.LinesInWindow);
  First := Max(1, Edit.TopLine);
  Last := Max(First, Edit.ScreenXYToTextXY(Point(1, Height + 1)).Y);
  FileChanged := (Editor <> FEditor) or (Editor.FileName <> Snapshot.FileName);
  DocumentChanged := FileChanged or (Edit.ChangeStamp <> FChangeStamp);
  if not DocumentChanged and (Edit.Modified = FModified) and FCache.Covers(First, Last) then
  begin
    FCaretLine := Editor.CursorTextXY.Y;
    FOverlay.Show(Edit, FCaretLine, Annotation);
    Exit;
  end;

  Reset;
  FEditor := Editor;
  if FileChanged then
  begin
    RefreshBranch(nil);
    PublishBranch(nil);
  end;
  FChangeStamp := Edit.ChangeStamp;
  FModified := Edit.Modified;
  FCaretLine := Editor.CursorTextXY.Y;
  FCache.Snapshot.FileName := Editor.FileName;
  FCache.Snapshot.FirstLine := Max(1, First - Height);
  FCache.Snapshot.LastLine := Max(Last, Min(Edit.Lines.Count, Last + Height));
  FTimer.Enabled := True;
  if DocumentChanged then TLazGitGutter.Schedule(Edit, Editor.FileName);
end;

procedure TLazGitEditor.Capture(Sender: TObject);
var
  Request: TBlameSnapshot;
begin
  FTimer.Enabled := False;
  // Recheck the active editor before copying any text from the IDE.
  EditorChanged(Sender);
  if not Assigned(FEditor) or FTimer.Enabled then Exit;
  // A cancelled worker may still be closing its Git process.
  if Assigned(FWorker) then Exit;
  Request := Snapshot;
  Request.Buffer := FEditor.SourceText;
  FWorker := TBlameWorker.Create(Request);
  FWorker.Start;
  FCompletion.Enabled := True;
end;

procedure TLazGitEditor.CheckResult(Sender: TObject);
var
  Current: Boolean;
begin
  if not FWorker.Finished then Exit;
  FCompletion.Enabled := False;
  FWorker.WaitFor;
  EditorChanged(Sender);
  Current := FWorker.Revision = Snapshot.Revision;
  if Current then
  begin
    FCache.Page := FWorker.Page;
    FOverlay.Show(TCustomSynEdit(FEditor.EditorControl), FCaretLine, Annotation);
  end;
  FreeAndNil(FWorker);
  if not Current and Assigned(FEditor) and not FTimer.Enabled then Capture(Sender);
end;

end.
