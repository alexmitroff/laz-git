unit LazGitChangesFrame;

{$mode objfpc}{$H+}

interface

uses
  Classes, Forms, StdCtrls, LazGitProject;

type
  TLazGitChangesFrame = class(TFrame)
    Heading: TLabel;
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
  Controls, Math, LazGitProjectFrame;

{$R *.lfm}

procedure TLazGitChangesFrame.BindProjects(Projects: TLazGitProjects);
var
  I: Integer;
begin
  FProjects := Projects;
  FProjects.FreeNotification(Self);
  FProjects.OnProjectAdded := @AddProject;
  for I := 0 to Projects.Count - 1 do AddProject(Projects[I]);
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
