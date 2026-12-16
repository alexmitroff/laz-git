unit LazGitForm;

{$mode objfpc}{$H+}

interface

uses
  Classes, Forms, StdCtrls;

const
  GitIconName = 'lazgit';

type
  TLazGitWindow = class(TForm)
    MessageLabel: TLabel;
  private
    procedure UpdateWindowMenu(Sender: TObject);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

implementation

uses
  Controls, IDEImagesIntf, MenuIntf, LazGitMessage;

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
  if Assigned(mnuWindow) and not Application.Terminated then
    mnuWindow.RemoveHandlerOnShow(@UpdateWindowMenu);
  inherited Destroy;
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
