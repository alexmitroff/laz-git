unit uFileRow;

{$mode objfpc}{$H+}

interface

uses
  Classes, Forms, ExtCtrls, StdCtrls, Buttons, LMessages, uTheme, uStatus;

type
  TLazGitFileRow = class abstract(TFrame)
    NamePanel: TPanel;
    FileLabel: TLabel;
    DirectoryLabel: TLabel;
    OpenButton: TSpeedButton;
    IndexButton: TSpeedButton;
    StatusLabel: TLabel;
    procedure RowClick(Sender: TObject);
  private
    FRole: TGitColorRole;
    FItem: TFileStatus;
    FSelected, FHeading: Boolean;
    FOnSelection: TNotifyEvent;
    procedure SetSelected(Value: Boolean);
    procedure CMMouseEnter(var Message: TLMessage); message CM_MOUSEENTER;
    procedure CMMouseLeave(var Message: TLMessage); message CM_MOUSELEAVE;
    procedure UpdateAppearance;
  protected
    property IsHeading: Boolean read FHeading;
    procedure StyleButton(Button: TSpeedButton; const Icon: string);
    procedure SetActions; virtual;
  public
    property Selected: Boolean read FSelected write SetSelected;
    property OnSelection: TNotifyEvent read FOnSelection write FOnSelection;
    function StatusCode(const Item: TFileStatus): Char; virtual; abstract;
    procedure SetHeading;
    procedure SetCount(Count: Integer);
    procedure SetFile(const Item: TFileStatus);
    property FileStatus: TFileStatus read FItem;
    procedure ApplyTheme;
  end;

implementation

uses
  Graphics, SysUtils, uIcons, uSettings;

procedure TLazGitFileRow.RowClick(Sender: TObject);
begin
  if FHeading then Exit;
  Selected := not Selected;
  if Assigned(FOnSelection) then FOnSelection(Self);
end;

procedure TLazGitFileRow.SetSelected(Value: Boolean);
begin
  if FSelected = Value then Exit;
  FSelected := Value;
  UpdateAppearance;
end;

procedure TLazGitFileRow.StyleButton(Button: TSpeedButton; const Icon: string);
begin
  Button.Font.Color := GitSettings.Theme.WindowTextColor;
  if not IconsAvailable then Exit;
  Button.Font.Name := IconFont;
  // Child alignment can be deferred until the project panel finishes sizing.
  Button.Font.Height := -(Height * 2 div 3);
  Button.Caption := Icon;
end;

procedure TLazGitFileRow.SetActions;
begin
  StyleButton(OpenButton, IconOpen);
  if IsHeading then OpenButton.Hint := 'Open all files';
end;

procedure TLazGitFileRow.SetHeading;
begin
  FHeading := True;
  DirectoryLabel.Visible := False;
  StatusLabel.Constraints.MinWidth := StatusLabel.Width;
  StatusLabel.AutoSize := True;
  SetCount(0);
  ApplyTheme;
end;

procedure TLazGitFileRow.SetCount(Count: Integer);
begin
  Assert(FHeading and (Count >= 0));
  StatusLabel.Caption := IntToStr(Count);
  IndexButton.Enabled := Count > 0;
  UpdateAppearance;
end;

procedure TLazGitFileRow.SetFile(const Item: TFileStatus);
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
  Code := StatusCode(Item);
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
  DirectoryLabel.Caption := ExtractFileDir(Item.Path);
  DirectoryLabel.Visible := DirectoryLabel.Caption <> '';
  DirectoryLabel.Hint := FileLabel.Hint;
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
  I, RightEdge: Integer;
  Button: TSpeedButton;
begin
  if FSelected then Color := GitSettings.Theme.FileSelectionColor
  else if MouseInClient then Color := GitSettings.Theme.FileHoverColor
  else Color := GitSettings.Theme.WindowColor(gcrSectionBackground);
  ShowActions := (FSelected or MouseInClient) and (not FHeading or IndexButton.Enabled);
  DisableAlign;
  try
    // Hidden buttons retain old coordinates when the row is resized.
    RightEdge := StatusLabel.Left;
    for I := ControlCount - 1 downto 0 do
    begin
      if not (Controls[I] is TSpeedButton) then Continue;
      Button := TSpeedButton(Controls[I]);
      Dec(RightEdge, Button.Width);
      if ShowActions and not Button.Visible then Button.Left := RightEdge;
      Button.Visible := ShowActions;
    end;
  finally
    EnableAlign;
  end;
end;

procedure TLazGitFileRow.ApplyTheme;
begin
  UpdateAppearance;
  SetActions;
  DirectoryLabel.Font.Color := GitSettings.Theme.DirectoryTextColor;
  if FHeading then FileLabel.Font.Color := OpenButton.Font.Color
  else FileLabel.Font.Color := GitSettings.Theme.WindowColor(FRole);
  StatusLabel.Font.Color := FileLabel.Font.Color;
end;

end.
