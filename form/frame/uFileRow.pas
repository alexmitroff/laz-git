unit uFileRow;

{$mode objfpc}{$H+}

interface

uses
  Forms, StdCtrls, Buttons, uTheme;

type
  TLazGitFileRow = class(TFrame)
    FileLabel: TLabel;
    OpenButton: TSpeedButton;
    ReverseButton: TSpeedButton;
    StageButton: TSpeedButton;
    StatusLabel: TLabel;
  private
    FRole: TGitColorRole;
  public
    procedure UseStagedLayout;
    procedure SetFile(const Path: string; Code: Char);
    procedure ApplyTheme;
  end;

implementation

uses
  SysUtils, uSettings;

{$R *.lfm}

procedure TLazGitFileRow.UseStagedLayout;
begin
  ReverseButton.Visible := False;
  StageButton.Caption := 'U';
  StageButton.Hint := 'Unstage file';
end;

procedure TLazGitFileRow.SetFile(const Path: string; Code: Char);
begin
  FileLabel.Caption := ExtractFileName(Path);
  FileLabel.Hint := Path;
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
