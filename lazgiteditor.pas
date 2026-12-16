unit LazGitEditor;

{$mode objfpc}{$H+}

interface

uses
  Classes, ExtCtrls, SrcEditorIntf;

type
  TBlameSnapshot = record
    FileName, Buffer: string;
    LineNumber: Integer;
    Revision: QWord;
  end;

  TLazGitEditor = class(TComponent)
  private
    FTimer: TTimer;
    FEditor: TSourceEditorInterface;
    FChangeStamp: Int64;
    FSnapshot: TBlameSnapshot;
    procedure EditorChanged({%H-}Sender: TObject);
    procedure EditorDestroyed(Sender: TObject);
    procedure Capture(Sender: TObject);
    procedure Reset;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    property Snapshot: TBlameSnapshot read FSnapshot;
  end;

implementation

uses
  SynEdit;

constructor TLazGitEditor.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 300;
  FTimer.OnTimer := @Capture;
  SourceEditorManagerIntf.RegisterChangeEvent(semEditorActivate, @EditorChanged);
  SourceEditorManagerIntf.RegisterChangeEvent(semWindowActivate, @EditorChanged);
  SourceEditorManagerIntf.RegisterChangeEvent(semEditorStatus, @EditorChanged);
  SourceEditorManagerIntf.RegisterChangeEvent(semEditorDestroy, @EditorDestroyed);
  EditorChanged(nil);
end;

destructor TLazGitEditor.Destroy;
begin
  if Assigned(SourceEditorManagerIntf) then
  begin
    SourceEditorManagerIntf.UnregisterChangeEvent(semEditorActivate, @EditorChanged);
    SourceEditorManagerIntf.UnregisterChangeEvent(semWindowActivate, @EditorChanged);
    SourceEditorManagerIntf.UnregisterChangeEvent(semEditorStatus, @EditorChanged);
    SourceEditorManagerIntf.UnregisterChangeEvent(semEditorDestroy, @EditorDestroyed);
  end;
  inherited Destroy;
end;

procedure TLazGitEditor.Reset;
begin
  FTimer.Enabled := False;
  FEditor := nil;
  FSnapshot.FileName := '';
  FSnapshot.Buffer := '';
  FSnapshot.LineNumber := 0;
  Inc(FSnapshot.Revision);
end;

procedure TLazGitEditor.EditorDestroyed(Sender: TObject);
begin
  if Sender = FEditor then Reset;
end;

procedure TLazGitEditor.EditorChanged(Sender: TObject);
var
  Editor: TSourceEditorInterface;
  Stamp: Int64;
  Line: Integer;
begin
  if not Assigned(SourceEditorManagerIntf) then
  begin
    Reset;
    Exit;
  end;
  Editor := SourceEditorManagerIntf.ActiveEditor;
  if (Editor = nil) or not (Editor.EditorControl is TCustomSynEdit) then
  begin
    if Assigned(FEditor) then Reset;
    Exit;
  end;
  Stamp := TCustomSynEdit(Editor.EditorControl).ChangeStamp;
  Line := Editor.CursorTextXY.Y;
  if (Editor = FEditor) and (Stamp = FChangeStamp) and
     (Line = FSnapshot.LineNumber) and (Editor.FileName = FSnapshot.FileName) then
    Exit;

  Reset;
  FEditor := Editor;
  FChangeStamp := Stamp;
  FSnapshot.FileName := Editor.FileName;
  FSnapshot.LineNumber := Line;
  FTimer.Enabled := True;
end;

procedure TLazGitEditor.Capture(Sender: TObject);
begin
  FTimer.Enabled := False;
  // Recheck the active editor before copying any text from the IDE.
  EditorChanged(Sender);
  if Assigned(FEditor) and not FTimer.Enabled then
    FSnapshot.Buffer := FEditor.SourceText;
end;

end.
