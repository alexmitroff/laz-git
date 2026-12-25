unit uCommitEditor;

{$mode objfpc}{$H+}

interface

uses
  Classes, Controls, Forms, SynEdit, SrcEditorIntf, ProjectIntf, uStatus;

type
  TLazGitCommitEditor = class(TComponent)
  private
    FTab: TSourceEditorInterface;
    FEdit: TSynEdit;
    FBranch, FSnapshot, FMessage: string;
    FOnClose: TNotifyEvent;
    FClosingProject: Boolean;
    procedure EditorDestroyed(Sender: TObject);
    procedure FocusChanged(Sender: TObject; LastControl: TControl);
    procedure FocusEditor(Data: PtrInt);
    procedure Finish(Data: PtrInt);
    function ProjectClosing(Sender: TObject; Project: TLazProject): TModalResult;
  public
    function Open(Worker: TCommitTemplateWorker; OnClose: TNotifyEvent): Boolean;
    procedure Activate;
    destructor Destroy; override;
    property Branch: string read FBranch;
    property Snapshot: string read FSnapshot;
    property MessageText: string read FMessage;
  end;

implementation

uses
  SysUtils, LazIDEIntf, uEditor;

function TLazGitCommitEditor.Open(Worker: TCommitTemplateWorker; OnClose: TNotifyEvent): Boolean;
var
  Window: TSourceEditorWindowInterface;
begin
  Result := False;
  FTab := CreateVirtualTab('Git Commit Message');
  if not Assigned(FTab) then Exit;
  Window := SourceEditorManagerIntf.SourceWindowWithEditor(FTab);
  if not Assigned(Window) then Exit;
  FBranch := Worker.Branch;
  FSnapshot := Worker.Snapshot;
  FOnClose := OnClose;
  // Keep the virtual file clean: closing the tab must never prompt for Save As.
  FEdit := TSynEdit.Create(FTab.EditorControl);
  FEdit.Name := 'LazGitCommitMessage';
  SourceEditorManagerIntf.GetEditorControlSettings(FEdit);
  FEdit.Text := Worker.Template;
  FEdit.CaretXY := Point(1, 1);
  FEdit.ClearUndo;
  Window.AddControlToEditor(FTab, FEdit, alClient);
  SourceEditorManagerIntf.RegisterChangeEvent(semEditorDestroy, @EditorDestroyed);
  LazarusIDE.AddHandlerOnProjectClose(@ProjectClosing);
  Screen.AddHandlerActiveControlChanged(@FocusChanged);
  Activate;
  Result := True;
end;

procedure TLazGitCommitEditor.Activate;
begin
  if not Assigned(FTab) then Exit;
  SourceEditorManagerIntf.ActiveEditor := FTab;
  SourceEditorManagerIntf.ShowActiveWindowOnTop(False);
  Application.QueueAsyncCall(@FocusEditor, 0);
end;

procedure TLazGitCommitEditor.FocusChanged(Sender: TObject; LastControl: TControl);
begin
  if Assigned(FTab) and (Screen.ActiveControl = FTab.EditorControl) then
    Application.QueueAsyncCall(@FocusEditor, 0);
end;

procedure TLazGitCommitEditor.FocusEditor(Data: PtrInt);
begin
  if Assigned(FTab) and (SourceEditorManagerIntf.ActiveEditor = FTab) and FEdit.CanFocus then
    FEdit.SetFocus;
end;

function TLazGitCommitEditor.ProjectClosing(Sender: TObject; Project: TLazProject): TModalResult;
begin
  FClosingProject := True;
  Result := mrOK;
end;

procedure TLazGitCommitEditor.EditorDestroyed(Sender: TObject);
var
  Lines: TStringList;
  I: Integer;
begin
  if Sender <> FTab then Exit;
  FTab := nil;
  Lines := TStringList.Create;
  try
    for I := 0 to FEdit.Lines.Count - 1 do
      if not FEdit.Lines[I].StartsWith('#') then Lines.Add(FEdit.Lines[I]);
    FMessage := TrimRight(Lines.Text);
  finally
    Lines.Free;
  end;
  // Let Lazarus finish destroying the page before starting any Git work.
  Application.QueueAsyncCall(@Finish, 0);
end;

procedure TLazGitCommitEditor.Finish(Data: PtrInt);
begin
  if FClosingProject or Application.Terminated or not Assigned(LazarusIDE) or
    LazarusIDE.IDEIsClosing then FSnapshot := '';
  FOnClose(Self);
end;

destructor TLazGitCommitEditor.Destroy;
begin
  Application.RemoveAsyncCalls(Self);
  Screen.RemoveHandlerActiveControlChanged(@FocusChanged);
  if Assigned(LazarusIDE) then LazarusIDE.RemoveHandlerOnProjectClose(@ProjectClosing);
  if Assigned(SourceEditorManagerIntf) then
    SourceEditorManagerIntf.UnregisterChangeEvent(semEditorDestroy, @EditorDestroyed);
  inherited Destroy;
end;

end.
