unit uColors;

{$mode objfpc}{$H+}

interface

uses
  IDEOptionsIntf, IDEOptEditorIntf;

type
  TLazGitColorsFrame = class(TAbstractIDEOptionsEditor)
  public
    function GetTitle: string; override;
    procedure Setup(ADialog: TAbstractOptionsEditorDialog); override;
    procedure ReadSettings(AOptions: TAbstractIDEOptions); override;
    procedure WriteSettings(AOptions: TAbstractIDEOptions); override;
    class function SupportedOptionsClass: TAbstractIDEOptionsClass; override;
  end;

implementation

uses
  uSettings;

{$R *.lfm}

function TLazGitColorsFrame.GetTitle: string;
begin
  Result := 'Colors';
end;

procedure TLazGitColorsFrame.Setup(ADialog: TAbstractOptionsEditorDialog);
begin
end;

procedure TLazGitColorsFrame.ReadSettings(AOptions: TAbstractIDEOptions);
begin
end;

procedure TLazGitColorsFrame.WriteSettings(AOptions: TAbstractIDEOptions);
begin
end;

class function TLazGitColorsFrame.SupportedOptionsClass: TAbstractIDEOptionsClass;
begin
  Result := TLazGitSettings;
end;

end.
