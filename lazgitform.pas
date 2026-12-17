unit LazGitForm;

{$mode objfpc}{$H+}

interface

uses
  Classes, Forms, StdCtrls, LazGitEditor;

const
  GitIconName = 'lazgit';

type
  TLazGitWindow = class(TForm)
    BranchLabel: TLabel;
    MessageLabel: TLabel;
    procedure FitBranch(Sender: TObject);
  private
    FEditor: TLazGitEditor;
    procedure UpdateBranch(Sender: TObject);
    procedure UpdateWindowMenu(Sender: TObject);
  protected
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    procedure BindEditor(Editor: TLazGitEditor);
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

implementation

uses
  Controls, IDEImagesIntf, MenuIntf, LazGitMessage, LazUTF8;

{$R *.lfm}

constructor TLazGitWindow.Create(AOwner: TComponent);
var
  MessageBox: TLazGitMessage;
begin
  inherited Create(AOwner);
  MessageBox := TLazGitMessage.Create(Self);
  MessageBox.Top := ClientHeight;
  MessageBox.Align := alTop;
  MessageBox.BorderSpacing.Around := Scale96ToFont(8);
  MessageBox.Height := Scale96ToFont(22);
  MessageBox.WordWrap := True;
  MessageBox.WantReturns := True;
  MessageBox.WantTabs := False;
  MessageBox.Parent := Self;
  ActiveControl := MessageBox;
  // Inactive docked tabs can still appear in the Window menu.
  mnuWindow.AddHandlerOnShow(@UpdateWindowMenu);
end;

destructor TLazGitWindow.Destroy;
begin
  if Assigned(FEditor) then FEditor.OnBranchCaption := nil;
  if Assigned(mnuWindow) and not Application.Terminated then
    mnuWindow.RemoveHandlerOnShow(@UpdateWindowMenu);
  inherited Destroy;
end;

procedure TLazGitWindow.BindEditor(Editor: TLazGitEditor);
begin
  FEditor := Editor;
  FEditor.FreeNotification(Self);
  FEditor.OnBranchCaption := @UpdateBranch;
  UpdateBranch(Editor);
end;

procedure TLazGitWindow.Notification(AComponent: TComponent; Operation: TOperation);
begin
  if (Operation = opRemove) and (AComponent = FEditor) then FEditor := nil;
  inherited Notification(AComponent, Operation);
end;

procedure TLazGitWindow.UpdateBranch(Sender: TObject);
begin
  BranchLabel.Hint := FEditor.BranchName;
  FitBranch(BranchLabel);
end;

procedure TLazGitWindow.FitBranch(Sender: TObject);
const
  Ellipsis = '…';
var
  FullName: string;
  Lo, Hi, Mid: Integer;
begin
  if not Assigned(BranchLabel) or (csLoading in ComponentState) then Exit;
  FullName := BranchLabel.Hint;
  BranchLabel.Canvas.Font.Assign(BranchLabel.Font);
  if BranchLabel.Canvas.TextWidth(FullName) <= BranchLabel.ClientWidth then
  begin
    BranchLabel.Caption := FullName;
    Exit;
  end;
  Lo := 0;
  Hi := UTF8Length(FullName);
  while Lo < Hi do
  begin
    Mid := (Lo + Hi + 1) div 2;
    if BranchLabel.Canvas.TextWidth(UTF8Copy(FullName, 1, Mid) + Ellipsis) <= BranchLabel.ClientWidth then
      Lo := Mid
    else
      Hi := Mid - 1;
  end;
  BranchLabel.Caption := UTF8Copy(FullName, 1, Lo) + Ellipsis;
end;

procedure TLazGitWindow.UpdateWindowMenu(Sender: TObject);

  procedure SetWindowIcon(Section: TIDEMenuSection);
  var
    I: Integer;
  begin
    if Section = nil then Exit;
    for I := 0 to Section.Count - 1 do
      if Section[I].UserTag = PtrUInt(Self) then
      begin
        Section[I].ImageIndex := IDEImages.GetImageIndex(GitIconName);
        Break;
      end;
  end;

begin
  // Lazarus rebuilds both lists on each click and stores the form in UserTag.
  SetWindowIcon(itmWindowLists);
  SetWindowIcon(itmCenterWindowLists);
end;

end.
