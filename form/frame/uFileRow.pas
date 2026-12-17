unit uFileRow;

{$mode objfpc}{$H+}

interface

uses
  Forms, StdCtrls, Buttons, uStatus;

type
  TLazGitFileRow = class(TFrame)
    FileLabel: TLabel;
    OpenButton: TSpeedButton;
    ReverseButton: TSpeedButton;
    StageButton: TSpeedButton;
    StatusLabel: TLabel;
  public
    procedure SetFile(const FileStatus: TFileStatus);
  end;

implementation

uses
  SysUtils;

{$R *.lfm}

procedure TLazGitFileRow.SetFile(const FileStatus: TFileStatus);
begin
  FileLabel.Caption := ExtractFileName(FileStatus.Path);
  FileLabel.Hint := FileStatus.Path;
  if FileStatus.Untracked then
  begin
    StatusLabel.Caption := 'U';
    StatusLabel.Hint := 'Untracked';
  end
  else
  begin
    StatusLabel.Caption := 'M';
    StatusLabel.Hint := 'Modified';
  end;
end;

end.
