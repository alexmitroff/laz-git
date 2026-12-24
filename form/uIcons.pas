unit uIcons;

{$mode objfpc}{$H+}

interface

const
  IconFont = 'LazGitIcons';
  // U+E001 through U+E00C, encoded as UTF-8 for LCL captions.
  IconProject = #$EE#$80#$81;
  IconBranch = #$EE#$80#$82;
  IconCommit = #$EE#$80#$83;
  IconMerge = #$EE#$80#$84;
  IconStage = #$EE#$80#$85;
  IconUnstage = #$EE#$80#$86;
  IconDiscard = #$EE#$80#$87;
  IconRefresh = #$EE#$80#$88;
  IconOpen = #$EE#$80#$89;
  IconHourglassStart = #$EE#$80#$8A;
  IconHourglassHalf = #$EE#$80#$8B;
  IconHourglassEnd = #$EE#$80#$8C;

procedure RegisterGitIcons;
function IconsAvailable: Boolean;

implementation

uses
  Classes, SysUtils, uPlatform;

// Regenerate with: lazres images/lazgiticons.res images/lazgit*.png images/lazgiticons.ttf
{$R ../images/lazgiticons.res}

var
  Registered: Boolean;

function IconsAvailable: Boolean;
begin
  Result := Registered;
end;

procedure RegisterGitIcons;
var
  Font: TResourceStream;
begin
  if Registered then Exit;
  try
    Font := TResourceStream.Create(HInstance, 'LAZGITICONS', RT_RCDATA);
    try
      Registered := TGitFontPlatform.RegisterFont(Font.Memory, Font.Size);
    finally
      Font.Free;
    end;
  except
    on EResNotFound do Registered := False;
  end;
end;

end.
