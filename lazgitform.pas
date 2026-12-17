unit LazGitForm;

{$mode objfpc}{$H+}

interface

uses
  Classes, Forms, LazGitProject, LazGitChangesFrame;

const
  GitIconName = 'lazgit';

type
  TLazGitWindow = class(TForm)
    ScrollBox: TScrollBox;
  private
    FChanges: TLazGitChangesFrame;
    procedure UpdateWindowMenu(Sender: TObject);
  public
    procedure BindProjects(Projects: TLazGitProjects);
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

implementation

uses
  Controls, IDEImagesIntf, MenuIntf, LazGitGraphFrame;

{$R *.lfm}

constructor TLazGitWindow.Create(AOwner: TComponent);
var
  Graph: TLazGitGraphFrame;
begin
  inherited Create(AOwner);
  FChanges := TLazGitChangesFrame.Create(Self);
  FChanges.Align := alTop;
  FChanges.Parent := ScrollBox;
  Graph := TLazGitGraphFrame.Create(Self);
  Graph.Top := FChanges.Height;
  Graph.Align := alTop;
  Graph.Parent := ScrollBox;
  // Inactive docked tabs can still appear in the Window menu.
  mnuWindow.AddHandlerOnShow(@UpdateWindowMenu);
end;

destructor TLazGitWindow.Destroy;
begin
  if Assigned(mnuWindow) and not Application.Terminated then
    mnuWindow.RemoveHandlerOnShow(@UpdateWindowMenu);
  inherited Destroy;
end;

procedure TLazGitWindow.BindProjects(Projects: TLazGitProjects);
begin
  FChanges.BindProjects(Projects);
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
