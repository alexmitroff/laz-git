unit uTheme;

{$mode objfpc}{$H+}

interface

uses
  Graphics;

type
  TGitColorRole = (gcrAdded, gcrModified, gcrDeleted, gcrUntracked,
    gcrRenamed, gcrConflict, gcrInlineBlame, gcrProjectBorder,
    gcrProjectHeading, gcrBranchName, gcrSectionBackground);

  TLazGitTheme = class
  private
    function Resolve(Role: TGitColorRole; Foreground, Background, SavedColor: TColor): TColor;
  public
    // clDefault follows the current theme. Black is a valid explicit override.
    Overrides: array[TGitColorRole] of TColor;
    constructor Create;
    procedure Reset(Role: TGitColorRole); overload;
    procedure Reset; overload;
    function EditorColor(Role: TGitColorRole; Foreground, Background: TColor;
      SavedColor: TColor = clNone): TColor;
    function WindowColor(Role: TGitColorRole): TColor;
    function WindowTextColor: TColor;
    function FileHoverColor: TColor;
    function DirectoryTextColor: TColor;
    function FileSelectionColor: TColor;
    function DiffBackground(Role: TGitColorRole; Foreground, Background: TColor;
      Muted: Boolean = False): TColor;
  end;

implementation

uses
  GraphUtil, LCLIntf;

constructor TLazGitTheme.Create;
begin
  inherited Create;
  Reset;
end;

procedure TLazGitTheme.Reset(Role: TGitColorRole);
begin
  Overrides[Role] := clDefault;
end;

procedure TLazGitTheme.Reset;
var
  Role: TGitColorRole;
begin
  for Role := Low(TGitColorRole) to High(TGitColorRole) do Reset(Role);
end;

function TLazGitTheme.EditorColor(Role: TGitColorRole; Foreground, Background: TColor;
  SavedColor: TColor): TColor;
begin
  if (Foreground = clDefault) or (Foreground = clNone) then Foreground := clWindowText;
  if (Background = clDefault) or (Background = clNone) then Background := clWindow;
  Result := Resolve(Role, Foreground, Background, SavedColor);
end;

function TLazGitTheme.WindowTextColor: TColor;
begin
  if Overrides[gcrSectionBackground] = clDefault then Result := clBtnText
  else if ColorToGray(Overrides[gcrSectionBackground]) < 128 then Result := clWhite
  else Result := clBlack;
end;

function TLazGitTheme.WindowColor(Role: TGitColorRole): TColor;
var
  Background: TColor;
begin
  Background := Overrides[gcrSectionBackground];
  if Background = clDefault then Background := clBtnFace;
  Result := Resolve(Role, WindowTextColor, Background, clNone);
end;

function TLazGitTheme.FileHoverColor: TColor;
var
  Background: TColor;
begin
  Background := ColorToRGB(WindowColor(gcrSectionBackground));
  if ColorToGray(Background) < 128 then Result := GetHighLightColor(Background, 18)
  else Result := GetShadowColor(Background, -18);
end;

function BlendQuarter(Base, Tint: TColor): TColor;
begin
  Base := ColorToRGB(Base);
  Tint := ColorToRGB(Tint);
  Result := RGBToColor(
    (Red(Base) * 3 + Red(Tint)) div 4,
    (Green(Base) * 3 + Green(Tint)) div 4,
    (Blue(Base) * 3 + Blue(Tint)) div 4);
end;

function TLazGitTheme.DirectoryTextColor: TColor;
begin
  Result := BlendQuarter(WindowTextColor, WindowColor(gcrSectionBackground));
end;

function TLazGitTheme.FileSelectionColor: TColor;
begin
  Result := BlendQuarter(WindowColor(gcrSectionBackground), clHighlight);
end;

function TLazGitTheme.DiffBackground(Role: TGitColorRole; Foreground, Background: TColor;
  Muted: Boolean): TColor;
begin
  if Background = clDefault then Background := clWindow;
  Result := BlendQuarter(Background, EditorColor(Role, Foreground, Background));
  if Muted then Result := BlendQuarter(Background, Result);
end;

function TLazGitTheme.Resolve(Role: TGitColorRole; Foreground, Background,
  SavedColor: TColor): TColor;
var
  Dark: Boolean;
begin
  if Overrides[Role] <> clDefault then Exit(Overrides[Role]);
  Dark := ColorToGray(Background) < 128;
  case Role of
    gcrAdded, gcrUntracked:
      if (SavedColor <> clNone) and (SavedColor <> clDefault) then Result := SavedColor
      else if Dark then Result := RGBToColor(86, 211, 100)
      else Result := clGreen;
    gcrModified:
      if Dark then Result := RGBToColor(88, 166, 255)
      else Result := RGBToColor(20, 99, 185);
    gcrDeleted:
      if Dark then Result := RGBToColor(255, 123, 114)
      else Result := RGBToColor(192, 40, 40);
    gcrRenamed:
      if Dark then Result := RGBToColor(188, 140, 255)
      else Result := RGBToColor(116, 56, 160);
    gcrConflict:
      if Dark then Result := RGBToColor(255, 166, 87)
      else Result := RGBToColor(166, 76, 0);
    gcrInlineBlame:
      begin
        Foreground := ColorToRGB(Foreground);
        Background := ColorToRGB(Background);
        Result := RGBToColor(
          (Red(Foreground) + Red(Background)) div 2,
          (Green(Foreground) + Green(Background)) div 2,
          (Blue(Foreground) + Blue(Background)) div 2);
      end;
    gcrProjectBorder: Result := clBtnShadow;
    gcrProjectHeading, gcrBranchName: Result := Foreground;
    gcrSectionBackground: Result := Background;
  end;
end;

end.
