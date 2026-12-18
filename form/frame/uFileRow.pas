unit uFileRow;

{$mode objfpc}{$H+}

interface

uses
  Forms, StdCtrls, Buttons, LMessages, uTheme, uStatus;

type
  TLazGitFileRow = class(TFrame)
    FileLabel: TLabel;
    OpenButton: TSpeedButton;
    ReverseButton: TSpeedButton;
    StageButton: TSpeedButton;
    StatusLabel: TLabel;
    procedure RowClick(Sender: TObject);
  private
    FRole: TGitColorRole;
    FItem: TFileStatus;
    FSelected, FStaged, FHeading: Boolean;
    procedure SetActions(Staged: Boolean);
    procedure SetSelected(Value: Boolean);
    procedure CMMouseEnter(var Message: TLMessage); message CM_MOUSEENTER;
    procedure CMMouseLeave(var Message: TLMessage); message CM_MOUSELEAVE;
    procedure UpdateAppearance;
  public
    property Selected: Boolean read FSelected write SetSelected;
    procedure SetHeading(Staged: Boolean);
    procedure SetCount(Count: Integer);
    procedure SetFile(const Item: TFileStatus; Staged: Boolean);
    property FileStatus: TFileStatus read FItem;
    procedure ApplyTheme;
  end;

implementation

uses
  Graphics, SysUtils, uIcons, uSettings;

{$R *.lfm}

procedure TLazGitFileRow.RowClick(Sender: TObject);
begin
  if not FHeading then Selected := not Selected;
end;

procedure TLazGitFileRow.SetSelected(Value: Boolean);
begin
  if FSelected = Value then Exit;
  FSelected := Value;
  UpdateAppearance;
end;

procedure TLazGitFileRow.SetActions(Staged: Boolean);

  procedure SetAction(Button: TSpeedButton; const Icon, Fallback: string);
  begin
    if IconsAvailable then
    begin
      Button.Font.Name := IconFont;
      // Child alignment can be deferred until the project panel finishes sizing.
      Button.Font.Height := -(Height * 2 div 3);
      Button.Caption := Icon;
    end
    else
      Button.Caption := Fallback;
  end;

begin
  FStaged := Staged;
  SetAction(OpenButton, IconOpen, 'O');
  SetAction(ReverseButton, IconDiscard, 'R');
  if Staged then
  begin
    SetAction(StageButton, IconUnstage, 'U');
    StageButton.Hint := 'Unstage file';
  end
  else
  begin
    SetAction(StageButton, IconStage, 'S');
    StageButton.Hint := 'Stage file';
  end;
end;

procedure TLazGitFileRow.SetHeading(Staged: Boolean);
begin
  FHeading := True;
  SetActions(Staged);
  FileLabel.Font.Style := [fsBold];
  OpenButton.Hint := 'Open all files';
  if Staged then
  begin
    FileLabel.Caption := 'Staged Files';
    StageButton.Hint := 'Unstage all files';
  end
  else
  begin
    FileLabel.Caption := 'Changed Files';
    StageButton.Hint := 'Stage all files';
  end;
  StatusLabel.Constraints.MinWidth := StatusLabel.Width;
  StatusLabel.AutoSize := True;
  SetCount(0);
  ApplyTheme;
end;

procedure TLazGitFileRow.SetCount(Count: Integer);
begin
  Assert(FHeading and (Count >= 0));
  StatusLabel.Caption := IntToStr(Count);
  StageButton.Enabled := Count > 0;
  UpdateAppearance;
end;

procedure TLazGitFileRow.SetFile(const Item: TFileStatus; Staged: Boolean);
var
  Code: Char;

  procedure SetStatus(Role: TGitColorRole; Letter: Char; const HintText: string);
  begin
    FRole := Role;
    StatusLabel.Caption := Letter;
    StatusLabel.Hint := HintText;
  end;

begin
  FItem := Item;
  FileLabel.Caption := ExtractFileName(Item.Path);
  FileLabel.Hint := Item.Path;
  SetActions(Staged);
  if Staged then Code := Item.IndexCode else Code := Item.WorkTreeCode;
  case Code of
    '?': SetStatus(gcrUntracked, 'U', 'Untracked');
    'A': SetStatus(gcrAdded, 'A', 'Added');
    'C': SetStatus(gcrAdded, 'C', 'Copied');
    'D': SetStatus(gcrDeleted, 'D', 'Deleted');
    'R': SetStatus(gcrRenamed, 'R', 'Renamed');
    'T': SetStatus(gcrModified, 'T', 'Type changed');
    'U': SetStatus(gcrConflict, '!', 'Conflict');
  else
    SetStatus(gcrModified, 'M', 'Modified');
  end;
  if (Code in ['R', 'C']) and (Item.OriginalPath <> '') then
    FileLabel.Hint := Item.OriginalPath + ' → ' + Item.Path;
  if Code = 'D' then FileLabel.Font.Style := FileLabel.Font.Style + [fsStrikeOut]
  else FileLabel.Font.Style := FileLabel.Font.Style - [fsStrikeOut];
  ApplyTheme;
end;

// LCL forwards child mouse messages to the frame, but not their OnMouseEnter events.
procedure TLazGitFileRow.CMMouseEnter(var Message: TLMessage);
begin
  inherited;
  UpdateAppearance;
end;

procedure TLazGitFileRow.CMMouseLeave(var Message: TLMessage);
begin
  inherited;
  UpdateAppearance;
end;

procedure TLazGitFileRow.UpdateAppearance;
var
  ShowActions: Boolean;
begin
  if FSelected then Color := GitSettings.Theme.FileSelectionColor
  else if MouseInClient then Color := GitSettings.Theme.FileHoverColor
  else Color := GitSettings.Theme.WindowColor(gcrSectionBackground);
  ShowActions := (FSelected or MouseInClient) and (not FHeading or StageButton.Enabled);
  DisableAlign;
  try
    // Hidden buttons retain old coordinates when the row is resized.
    if ShowActions and not StageButton.Visible then
    begin
      StageButton.Left := StatusLabel.Left - StageButton.Width;
      ReverseButton.Left := StageButton.Left - ReverseButton.Width;
      OpenButton.Left := ReverseButton.Left - OpenButton.Width;
    end;
    OpenButton.Visible := ShowActions;
    ReverseButton.Visible := ShowActions and not FStaged;
    StageButton.Visible := ShowActions;
  finally
    EnableAlign;
  end;
end;

procedure TLazGitFileRow.ApplyTheme;
begin
  UpdateAppearance;
  OpenButton.Font.Color := GitSettings.Theme.WindowTextColor;
  ReverseButton.Font.Color := OpenButton.Font.Color;
  StageButton.Font.Color := OpenButton.Font.Color;
  if FHeading then FileLabel.Font.Color := OpenButton.Font.Color
  else FileLabel.Font.Color := GitSettings.Theme.WindowColor(FRole);
  StatusLabel.Font.Color := FileLabel.Font.Color;
end;

end.
