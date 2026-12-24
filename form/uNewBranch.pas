unit uNewBranch;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, StdCtrls, ExtCtrls, uBranches;

type
  TLazGitNewBranch = class(TForm)
    SourceLabel: TLabel;
    SourceBox: TComboBox;
    NameLabel: TLabel;
    NameEdit: TEdit;
    ValidationLabel: TLabel;
    CancelButton, CreateButton: TButton;
    ValidationTimer: TTimer;
    procedure NameChanged(Sender: TObject);
    procedure CheckName(Sender: TObject);
  private
    FRoot: string;
    FBranches: TStringArray;
    FWorker: TBranchNameWorker;
  public
    procedure Configure(const Root, Source: string; const Branches: TStringArray);
    destructor Destroy; override;
  end;

implementation

uses
  StrUtils, uWorkerResult;

{$R *.lfm}

procedure TLazGitNewBranch.Configure(const Root, Source: string; const Branches: TStringArray);
var
  Branch: string;
begin
  FRoot := Root;
  FBranches := Branches;
  SourceBox.Items.BeginUpdate;
  try
    SourceBox.Items.Clear;
    for Branch in Branches do
      SourceBox.Items.Add(Branch);
  finally
    SourceBox.Items.EndUpdate;
  end;
  SourceBox.ItemIndex := IndexStr(Source, Branches);
  ValidationLabel.Caption := '';
  ActiveControl := NameEdit;
end;

destructor TLazGitNewBranch.Destroy;
begin
  if Assigned(ValidationTimer) then ValidationTimer.Enabled := False;
  if Assigned(FWorker) then FWorker.Terminate;
  FWorker.Free;
  inherited Destroy;
end;

procedure TLazGitNewBranch.NameChanged(Sender: TObject);
var
  Branch, Candidate: string;
begin
  ValidationTimer.Enabled := False;
  CreateButton.Enabled := False;
  ValidationLabel.Caption := '';
  Candidate := NameEdit.Text;
  if Candidate = '' then Exit;
  for Branch in FBranches do
  begin
    if Candidate = Branch then
    begin
      ValidationLabel.Caption := 'Branch already exists.';
      Exit;
    end;
    if Candidate.StartsWith(Branch + '/') or Branch.StartsWith(Candidate + '/') then
    begin
      ValidationLabel.Caption := 'Name conflicts with an existing branch.';
      Exit;
    end;
  end;
  ValidationTimer.Interval := 150;
  ValidationTimer.Enabled := True;
end;

procedure TLazGitNewBranch.CheckName(Sender: TObject);
begin
  if Assigned(FWorker) then
  begin
    if not FWorker.Finished then Exit;
    if FWorker.BranchName = NameEdit.Text then
    begin
      ValidationTimer.Enabled := False;
      if not AcceptWorkerResult(FWorker) then ValidationLabel.Caption := 'Cannot check branch name.'
      else if not FWorker.Valid then ValidationLabel.Caption := 'Invalid branch name.'
      else
      begin
        ValidationLabel.Caption := 'Branch name available.';
        CreateButton.Enabled := SourceBox.ItemIndex >= 0;
      end;
    end;
    FreeAndNil(FWorker);
    if not ValidationTimer.Enabled then Exit;
  end;
  FWorker := TBranchNameWorker.Create(FRoot, NameEdit.Text);
  FWorker.Start;
  ValidationTimer.Interval := 25;
end;

end.
