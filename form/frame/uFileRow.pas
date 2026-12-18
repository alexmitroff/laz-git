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
    FSelected: Boolean;
    procedure SetSelected(Value: Boolean);
    procedure CMMouseEnter(var Message: TLMessage); message CM_MOUSEENTER;
    procedure CMMouseLeave(var Message: TLMessage); message CM_MOUSELEAVE;
    procedure UpdateBackground;
  public
    property Selected: Boolean read FSelected write SetSelected;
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
  Selected := not Selected;
end;

procedure TLazGitFileRow.SetSelected(Value: Boolean);
begin
  if FSelected = Value then Exit;
  FSelected := Value;
  UpdateBackground;
end;

procedure TLazGitFileRow.SetFile(const Item: TFileStatus; Staged: Boolean);
var
  Code: Char;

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
  SetAction(OpenButton, IconOpen, 'O');
  SetAction(ReverseButton, IconDiscard, 'R');
  ReverseButton.Visible := not Staged;
  if Staged then
  begin
    SetAction(StageButton, IconUnstage, 'U');
    StageButton.Hint := 'Unstage file';
    Code := Item.IndexCode;
  end
  else
  begin
    SetAction(StageButton, IconStage, 'S');
    StageButton.Hint := 'Stage file';
    Code := Item.WorkTreeCode;
  end;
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
  UpdateBackground;
end;

procedure TLazGitFileRow.CMMouseLeave(var Message: TLMessage);
begin
  inherited;
  UpdateBackground;
end;

procedure TLazGitFileRow.UpdateBackground;
begin
  if FSelected then Color := GitSettings.Theme.FileSelectionColor
  else if MouseInClient then Color := GitSettings.Theme.FileHoverColor
  else Color := GitSettings.Theme.WindowColor(gcrSectionBackground);
end;

procedure TLazGitFileRow.ApplyTheme;
begin
  UpdateBackground;
  OpenButton.Font.Color := GitSettings.Theme.WindowTextColor;
  ReverseButton.Font.Color := OpenButton.Font.Color;
  StageButton.Font.Color := OpenButton.Font.Color;
  FileLabel.Font.Color := GitSettings.Theme.WindowColor(FRole);
  StatusLabel.Font.Color := FileLabel.Font.Color;
end;

end.
