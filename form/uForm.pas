unit uForm;

{$mode objfpc}{$H+}

interface

uses
  Classes, Forms, uProjects, uChanges, uGraph;

const
  GitIconName = 'lazgit';

type
  TLazGitWindow = class(TForm)
    ScrollBox: TScrollBox;
  private
    FChanges: TLazGitChangesFrame;
    FGraph: TLazGitGraphFrame;
    procedure ApplyTheme(Sender: TObject; Restore: Boolean);
    procedure UpdateWindowMenu(Sender: TObject);
  public
    procedure BindProjects(Projects: TLazGitProjects);
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

implementation

uses
  Controls, IDEImagesIntf, MenuIntf, uSettings, uTheme;

{$R *.lfm}

constructor TLazGitWindow.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FChanges := TLazGitChangesFrame.Create(Self);
  FChanges.Align := alTop;
  FChanges.Parent := ScrollBox;
  FGraph := TLazGitGraphFrame.Create(Self);
  FGraph.Top := FChanges.Height;
  FGraph.Align := alTop;
  FGraph.Parent := ScrollBox;
  ApplyTheme(nil, False);
  GitSettings.AddHandlerAfterWrite(@ApplyTheme);
  // Inactive docked tabs can still appear in the Window menu.
  mnuWindow.AddHandlerOnShow(@UpdateWindowMenu);
end;

destructor TLazGitWindow.Destroy;
begin
  if Assigned(GitSettings) then GitSettings.RemoveHandlerAfterWrite(@ApplyTheme);
  if Assigned(mnuWindow) and not Application.Terminated then
    mnuWindow.RemoveHandlerOnShow(@UpdateWindowMenu);
  inherited Destroy;
end;

procedure TLazGitWindow.ApplyTheme(Sender: TObject; Restore: Boolean);
begin
  if Restore then Exit;
  ScrollBox.Color := GitSettings.Theme.WindowColor(gcrSectionBackground);
  FChanges.Color := ScrollBox.Color;
  FGraph.Color := ScrollBox.Color;
  FChanges.Heading.Font.Color := GitSettings.Theme.WindowTextColor;
  FChanges.Spinner.Font.Color := FChanges.Heading.Font.Color;
  FChanges.RefreshButton.Font.Color := FChanges.Heading.Font.Color;
  FGraph.Heading.Font.Color := FChanges.Heading.Font.Color;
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
