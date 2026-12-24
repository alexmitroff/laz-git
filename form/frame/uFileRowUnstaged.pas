unit uFileRowUnstaged;

{$mode objfpc}{$H+}

interface

uses
  Buttons, uFileRow, uStatus;

type
  TLazGitFileRowUnstaged = class(TLazGitFileRow)
    ReverseButton: TSpeedButton;
  protected
    procedure SetActions; override;
  public
    function StatusCode(const Item: TFileStatus): Char; override;
  end;

implementation

uses
  uIcons;

{$R *.lfm}

procedure TLazGitFileRowUnstaged.SetActions;
begin
  inherited SetActions;
  StyleButton(ReverseButton, IconDiscard);
  StyleButton(IndexButton, IconStage);
  if IsHeading then
  begin
    IndexButton.Hint := 'Stage all files';
    ReverseButton.Hint := 'Discard all unstaged modifications and restore deleted files';
  end
  else ReverseButton.Enabled := FileStatus.WorkTreeCode in ['M', 'D'];
end;

function TLazGitFileRowUnstaged.StatusCode(const Item: TFileStatus): Char;
begin
  Result := Item.WorkTreeCode;
end;

end.
