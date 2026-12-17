unit uSettings;

{$mode objfpc}{$H+}

interface

uses
  IDEOptionsIntf, uTheme;

type
  TLazGitSettings = class(TAbstractIDEEnvironmentOptions)
  private
    FTheme: TLazGitTheme;
  public
    constructor Create;
    destructor Destroy; override;
    class function GetGroupCaption: string; override;
    class function GetInstance: TAbstractIDEOptions; override;
    procedure Load;
    procedure Save;
    procedure DoAfterWrite(Restore: Boolean); override;
    property Theme: TLazGitTheme read FTheme;
  end;

var
  GitSettings: TLazGitSettings;

implementation

uses
  SysUtils, Graphics, BaseIDEIntf, LazConfigStorage, LazLoggerBase;

const
  SettingsFile = 'lazgit.xml';
  ColorKeys: array[TGitColorRole] of string = (
    'Added', 'Modified', 'Deleted', 'Untracked', 'Renamed', 'Conflict',
    'InlineBlame', 'ProjectBorder', 'ProjectHeading', 'BranchName', 'SectionBackground');

constructor TLazGitSettings.Create;
begin
  inherited Create;
  FTheme := TLazGitTheme.Create;
end;

destructor TLazGitSettings.Destroy;
begin
  FTheme.Free;
  inherited Destroy;
end;

class function TLazGitSettings.GetGroupCaption: string;
begin
  Result := 'Git';
end;

class function TLazGitSettings.GetInstance: TAbstractIDEOptions;
begin
  Result := GitSettings;
end;

procedure TLazGitSettings.Load;
var
  Storage: TConfigStorage;
  Role: TGitColorRole;
  Value: string;
begin
  FTheme.Reset;
  if not Assigned(GetIDEConfigStorage) then Exit;
  try
    Storage := GetIDEConfigStorage(SettingsFile, True);
    try
      for Role := Low(TGitColorRole) to High(TGitColorRole) do
      begin
        Value := Storage.GetValue('Colors/' + ColorKeys[Role], '');
        if Value <> '' then FTheme.Overrides[Role] := StringToColorDef(Value, clDefault);
      end;
    finally
      Storage.Free;
    end;
  except
    on E: Exception do
    begin
      FTheme.Reset;
      DebugLn('LazGit: cannot load ', SettingsFile, ': ', E.Message);
    end;
  end;
end;

procedure TLazGitSettings.Save;
var
  Storage: TConfigStorage;
  Role: TGitColorRole;
begin
  Storage := GetIDEConfigStorage(SettingsFile, True);
  try
    for Role := Low(TGitColorRole) to High(TGitColorRole) do
      Storage.SetDeleteValue('Colors/' + ColorKeys[Role],
        ColorToString(FTheme.Overrides[Role]), ColorToString(clDefault));
    Storage.WriteToDisk;
  finally
    Storage.Free;
  end;
end;

procedure TLazGitSettings.DoAfterWrite(Restore: Boolean);
begin
  if not Restore then Save;
  inherited DoAfterWrite(Restore);
end;

initialization
  GitSettings := TLazGitSettings.Create;

finalization
  FreeAndNil(GitSettings);

end.
