unit uChanges;

{$mode objfpc}{$H+}

interface

uses
  Classes, Forms, StdCtrls, ExtCtrls, Buttons, uProjects;

type
  TLazGitChangesFrame = class(TFrame)
    HeaderPanel: TPanel;
    Heading: TLabel;
    RefreshButton: TSpeedButton;
    procedure RefreshButtonClick(Sender: TObject);
  private
    FProjects: TLazGitProjects;
    procedure AddProject(Sender: TObject);
  protected
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    procedure BindProjects(Projects: TLazGitProjects);
    destructor Destroy; override;
  end;

implementation

uses
  Controls, Math, uProject, uIcons;

{$R *.lfm}

procedure TLazGitChangesFrame.BindProjects(Projects: TLazGitProjects);
var
  I: Integer;
begin
  if IconsAvailable then
  begin
    RefreshButton.Font.Name := IconFont;
    RefreshButton.Font.Height := -Scale96ToFont(16);
    RefreshButton.Caption := IconRefresh;
  end;
  FProjects := Projects;
  FProjects.FreeNotification(Self);
  FProjects.OnProjectAdded := @AddProject;
  for I := 0 to Projects.Count - 1 do AddProject(Projects[I]);
  FProjects.ScanEditors;
end;

procedure TLazGitChangesFrame.RefreshButtonClick(Sender: TObject);
var
  I: Integer;
begin
  if not Assigned(FProjects) then Exit;
  FProjects.ScanEditors;
  for I := 0 to ControlCount - 1 do
    if Controls[I] is TLazGitProjectFrame then
      TLazGitProjectFrame(Controls[I]).RefreshFiles;
end;

procedure TLazGitChangesFrame.AddProject(Sender: TObject);
var
  ProjectFrame: TLazGitProjectFrame;
begin
  ProjectFrame := TLazGitProjectFrame.Create(Self);
  ProjectFrame.Name := '';
  // Layout can be deferred while the IDE restores a docked window.
  with Controls[ControlCount - 1] do
    ProjectFrame.Top := Max(Self.ClientHeight, Top + Height) + 1;
  ProjectFrame.Align := alTop;
  ProjectFrame.BorderSpacing.Around := Scale96ToFont(8);
  ProjectFrame.Parent := Self;
  ProjectFrame.BindProject(Sender as TLazGitProject);
end;

procedure TLazGitChangesFrame.Notification(AComponent: TComponent; Operation: TOperation);
begin
  if (Operation = opRemove) and (AComponent = FProjects) then FProjects := nil;
  inherited Notification(AComponent, Operation);
end;

destructor TLazGitChangesFrame.Destroy;
begin
  if Assigned(FProjects) then FProjects.OnProjectAdded := nil;
  inherited Destroy;
end;

end.
