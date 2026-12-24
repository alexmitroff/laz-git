unit uChanges;

{$mode objfpc}{$H+}

interface

uses
  Classes, Forms, StdCtrls, ExtCtrls, Buttons, uProjects;

type
  TLazGitChangesFrame = class(TFrame)
    HeaderPanel: TPanel;
    Heading: TLabel;
    Spinner: TLabel;
    SpinnerTimer: TTimer;
    RefreshButton: TSpeedButton;
    procedure AnimateSpinner(Sender: TObject);
    procedure RefreshButtonClick(Sender: TObject);
  private
    FProjects: TLazGitProjects;
    FActiveOperations, FSpinnerFrame: Integer;
    procedure AddProject(Sender: TObject);
    procedure ActivityChanged(Activity: TGitActivity);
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
    Spinner.Font.Name := IconFont;
    Spinner.Font.Height := -Scale96ToFont(16);
    RefreshButton.Font.Name := IconFont;
    RefreshButton.Font.Height := -Scale96ToFont(16);
    RefreshButton.Caption := IconRefresh;
  end;
  FProjects := Projects;
  FProjects.FreeNotification(Self);
  FProjects.OnProjectAdded := @AddProject;
  FProjects.OnActivity := @ActivityChanged;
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
  ProjectFrame.OnActivity := @ActivityChanged;
  ProjectFrame.BindProject(Sender as TLazGitProject);
end;

procedure TLazGitChangesFrame.ActivityChanged(Activity: TGitActivity);
begin
  if Activity = gaStarted then
  begin
    Inc(FActiveOperations);
    if (FActiveOperations <> 1) or not IconsAvailable then Exit;
    FSpinnerFrame := 0;
    SpinnerTimer.Interval := 250;
    SpinnerTimer.Enabled := True;
  end
  else
  begin
    Assert(FActiveOperations > 0, 'Git operation finished without starting');
    Dec(FActiveOperations);
    if FActiveOperations <> 0 then Exit;
    SpinnerTimer.Enabled := False;
    Spinner.Visible := False;
  end;
end;

procedure TLazGitChangesFrame.AnimateSpinner(Sender: TObject);
const
  Frames: array[0..2] of string = (IconHourglassStart, IconHourglassHalf, IconHourglassEnd);
begin
  SpinnerTimer.Interval := 200;
  Spinner.Caption := Frames[FSpinnerFrame];
  FSpinnerFrame := (FSpinnerFrame + 1) mod Length(Frames);
  Spinner.Visible := True;
end;

procedure TLazGitChangesFrame.Notification(AComponent: TComponent; Operation: TOperation);
begin
  if (Operation = opRemove) and (AComponent = FProjects) then FProjects := nil;
  inherited Notification(AComponent, Operation);
end;

destructor TLazGitChangesFrame.Destroy;
begin
  if Assigned(FProjects) then
  begin
    FProjects.OnActivity := nil;
    FProjects.OnProjectAdded := nil;
  end;
  inherited Destroy;
end;

end.
