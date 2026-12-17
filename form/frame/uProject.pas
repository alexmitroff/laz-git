unit uProject;

{$mode objfpc}{$H+}

interface

uses
  Classes, Forms, ExtCtrls, StdCtrls, uMessage, uProjects;

type
  TLazGitProjectFrame = class(TFrame)
    ProjectPanel: TPanel;
    ProjectLabel: TLabel;
    BranchLabel: TLabel;
    MessageLabel: TLabel;
    MessageBox: TLazGitMessage;
    CommitButton: TButton;
    procedure CommitButtonClick(Sender: TObject);
    procedure FitHeading(Sender: TObject);
    procedure MessageChanged(Sender: TObject);
  private
    FProject: TLazGitProject;
    procedure UpdateBranch(Sender: TObject);
  protected
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    procedure BindProject(Project: TLazGitProject);
    destructor Destroy; override;
  end;

implementation

uses
  Controls, SysUtils, LazUTF8;

{$R *.lfm}

procedure TLazGitProjectFrame.BindProject(Project: TLazGitProject);
begin
  FProject := Project;
  FProject.FreeNotification(Self);
  ProjectLabel.Hint := Project.Root;
  FitHeading(ProjectLabel);
  FProject.Branch.OnCaptionChanged := @UpdateBranch;
  UpdateBranch(nil);
  MessageBox.Text := FProject.CommitMessage;
  AutoSize := True;
end;

destructor TLazGitProjectFrame.Destroy;
begin
  if Assigned(FProject) then FProject.Branch.OnCaptionChanged := nil;
  inherited Destroy;
end;

procedure TLazGitProjectFrame.Notification(AComponent: TComponent; Operation: TOperation);
begin
  if (Operation = opRemove) and (AComponent = FProject) then FProject := nil;
  inherited Notification(AComponent, Operation);
end;

procedure TLazGitProjectFrame.CommitButtonClick(Sender: TObject);
begin
  MessageBox.Clear;
end;

procedure TLazGitProjectFrame.MessageChanged(Sender: TObject);
begin
  if Assigned(FProject) then FProject.CommitMessage := MessageBox.Text;
end;

procedure TLazGitProjectFrame.UpdateBranch(Sender: TObject);
begin
  BranchLabel.Hint := FProject.Branch.Caption;
  FitHeading(BranchLabel);
end;

procedure TLazGitProjectFrame.FitHeading(Sender: TObject);
const
  Ellipsis = '…';
var
  Heading: TLabel;
  FullName: string;
  Lo, Hi, Mid: Integer;
begin
  if (FProject = nil) or (Parent = nil) or (csLoading in ComponentState) then Exit;
  Heading := Sender as TLabel;
  FullName := Heading.Hint;
  if (Heading = ProjectLabel) and (ExtractFileName(FullName) <> '') then
    FullName := ExtractFileName(FullName);
  Heading.Canvas.Font.Assign(Heading.Font);
  if Heading.Canvas.TextWidth(FullName) <= Heading.ClientWidth then
  begin
    Heading.Caption := FullName;
    Exit;
  end;
  Lo := 0;
  Hi := UTF8Length(FullName);
  while Lo < Hi do
  begin
    Mid := (Lo + Hi + 1) div 2;
    if Heading.Canvas.TextWidth(UTF8Copy(FullName, 1, Mid) + Ellipsis) <= Heading.ClientWidth then
      Lo := Mid
    else
      Hi := Mid - 1;
  end;
  Heading.Caption := UTF8Copy(FullName, 1, Lo) + Ellipsis;
end;

end.
