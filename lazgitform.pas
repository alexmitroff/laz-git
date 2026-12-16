unit LazGitForm;

{$mode objfpc}{$H+}

interface

uses
  Classes, Forms;

const
  GitIconName = 'lazgit';

type
  TLazGitWindow = class(TForm)
  private
    procedure UpdateWindowMenu(Sender: TObject);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

implementation

uses
  IDEImagesIntf, MenuIntf;

{$R *.lfm}

constructor TLazGitWindow.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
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
