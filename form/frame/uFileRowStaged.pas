unit uFileRowStaged;

{$mode objfpc}{$H+}

interface

uses
  uFileRow, uStatus;

type
  TLazGitFileRowStaged = class(TLazGitFileRow)
  protected
    procedure SetActions; override;
  public
    function StatusCode(const Item: TFileStatus): Char; override;
  end;

implementation

uses
  uIcons;

{$R *.lfm}

procedure TLazGitFileRowStaged.SetActions;
begin
  inherited SetActions;
  StyleButton(IndexButton, IconUnstage);
  if IsHeading then IndexButton.Hint := 'Unstage all files';
end;

function TLazGitFileRowStaged.StatusCode(const Item: TFileStatus): Char;
begin
  Result := Item.IndexCode;
end;

end.
