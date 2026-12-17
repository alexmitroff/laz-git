unit uColors;

{$mode objfpc}{$H+}

interface

uses
  Forms, ExtCtrls, StdCtrls, IDEOptionsIntf, IDEOptEditorIntf, uTheme, uColorRow;

type
  TLazGitColorsFrame = class(TAbstractIDEOptionsEditor)
    ColorList: TScrollBox;
    Footer: TPanel;
    ResetAllButton: TButton;
    procedure ResetAllButtonClick(Sender: TObject);
  private
    FRows: array[TGitColorRole] of TLazGitColorRow;
  public
    function GetTitle: string; override;
    procedure Setup(ADialog: TAbstractOptionsEditorDialog); override;
    procedure ReadSettings(AOptions: TAbstractIDEOptions); override;
    procedure WriteSettings(AOptions: TAbstractIDEOptions); override;
    class function SupportedOptionsClass: TAbstractIDEOptionsClass; override;
  end;

implementation

uses
  Controls, uSettings;

{$R *.lfm}

function TLazGitColorsFrame.GetTitle: string;
begin
  Result := 'Colors';
end;

procedure TLazGitColorsFrame.Setup(ADialog: TAbstractOptionsEditorDialog);
const
  Captions: array[TGitColorRole] of string = (
    'Added', 'Modified', 'Deleted', 'Untracked', 'Renamed', 'Conflict',
    'Inline blame', 'Project border', 'Project heading', 'Branch name', 'Section background');
var
  Defaults: TLazGitTheme;
  Role: TGitColorRole;
  Row: TLazGitColorRow;
begin
  Defaults := TLazGitTheme.Create;
  try
    for Role := Low(TGitColorRole) to High(TGitColorRole) do
    begin
      Row := TLazGitColorRow.Create(Self);
      Row.Name := '';
      Row.RoleLabel.Caption := Captions[Role];
      Row.Selector.DefaultColorColor := Defaults.WindowColor(Role);
      Row.BorderSpacing.Bottom := Scale96ToFont(4);
      Row.Top := Ord(Role) * (Row.Height + Row.BorderSpacing.Bottom);
      Row.Align := alTop;
      Row.Parent := ColorList;
      FRows[Role] := Row;
    end;
  finally
    Defaults.Free;
  end;
end;

procedure TLazGitColorsFrame.ReadSettings(AOptions: TAbstractIDEOptions);
var
  Role: TGitColorRole;
begin
  for Role := Low(TGitColorRole) to High(TGitColorRole) do
    FRows[Role].Selector.Selected := TLazGitSettings(AOptions).Theme.Overrides[Role];
end;

procedure TLazGitColorsFrame.WriteSettings(AOptions: TAbstractIDEOptions);
var
  Role: TGitColorRole;
begin
  for Role := Low(TGitColorRole) to High(TGitColorRole) do
    TLazGitSettings(AOptions).Theme.Overrides[Role] := FRows[Role].Selector.Selected;
end;

procedure TLazGitColorsFrame.ResetAllButtonClick(Sender: TObject);
var
  Role: TGitColorRole;
begin
  for Role := Low(TGitColorRole) to High(TGitColorRole) do FRows[Role].Reset;
end;

class function TLazGitColorsFrame.SupportedOptionsClass: TAbstractIDEOptionsClass;
begin
  Result := TLazGitSettings;
end;

end.
