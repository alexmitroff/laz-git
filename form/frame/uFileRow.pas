unit uFileRow;

{$mode objfpc}{$H+}

interface

uses
  Forms, StdCtrls, Buttons, uTheme, uStatus;

type
  TLazGitFileRow = class(TFrame)
    FileLabel: TLabel;
    OpenButton: TSpeedButton;
    ReverseButton: TSpeedButton;
    StageButton: TSpeedButton;
    StatusLabel: TLabel;
  private
    FRole: TGitColorRole;
    FItem: TFileStatus;
  public
    procedure SetFile(const Item: TFileStatus; Staged: Boolean);
    property FileStatus: TFileStatus read FItem;
    procedure ApplyTheme;
  end;

implementation

uses
  SysUtils, uSettings;

{$R *.lfm}

procedure TLazGitFileRow.SetFile(const Item: TFileStatus; Staged: Boolean);
var
  Code: Char;
begin
  FItem := Item;
  FileLabel.Caption := ExtractFileName(Item.Path);
  FileLabel.Hint := Item.Path;
  ReverseButton.Visible := not Staged;
  if Staged then
  begin
    StageButton.Caption := 'U';
    StageButton.Hint := 'Unstage file';
    Code := Item.IndexCode;
  end
  else
  begin
    StageButton.Caption := 'S';
    StageButton.Hint := 'Stage file';
    Code := Item.WorkTreeCode;
  end;
  case Code of
    '?': FRole := gcrUntracked;
    'A', 'C': FRole := gcrAdded;
    'D': FRole := gcrDeleted;
    'R': FRole := gcrRenamed;
    'U': FRole := gcrConflict;
  else
    FRole := gcrModified;
  end;
  if FRole = gcrUntracked then StatusLabel.Caption := 'U'
  else StatusLabel.Caption := 'M';
  case FRole of
    gcrUntracked: StatusLabel.Hint := 'Untracked';
    gcrAdded: StatusLabel.Hint := 'Added';
    gcrDeleted: StatusLabel.Hint := 'Deleted';
    gcrRenamed: StatusLabel.Hint := 'Renamed';
    gcrConflict: StatusLabel.Hint := 'Conflict';
  else
    StatusLabel.Hint := 'Modified';
  end;
  ApplyTheme;
end;

procedure TLazGitFileRow.ApplyTheme;
begin
  Color := GitSettings.Theme.WindowColor(gcrSectionBackground);
  FileLabel.Font.Color := GitSettings.Theme.WindowColor(FRole);
  StatusLabel.Font.Color := FileLabel.Font.Color;
end;

end.
