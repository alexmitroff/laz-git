unit uIcons;

{$mode objfpc}{$H+}

interface

const
  IconFont = 'LazGitIcons';
  // U+E001 through U+E009, encoded as UTF-8 for LCL captions.
  IconProject = #$EE#$80#$81;
  IconBranch = #$EE#$80#$82;
  IconCommit = #$EE#$80#$83;
  IconMerge = #$EE#$80#$84;
  IconStage = #$EE#$80#$85;
  IconUnstage = #$EE#$80#$86;
  IconDiscard = #$EE#$80#$87;
  IconRefresh = #$EE#$80#$88;
  IconOpen = #$EE#$80#$89;

function RegisterGitIcons: Boolean;

implementation

uses
  Classes, SysUtils, uPlatform;

// Regenerate with: lazres images/lazgiticons.res images/lazgit*.png images/lazgiticons.ttf
{$R ../images/lazgiticons.res}

function RegisterGitIcons: Boolean;
var
  Font: TResourceStream;
begin
  try
    Font := TResourceStream.Create(HInstance, 'LAZGITICONS', RT_RCDATA);
    try
      Result := TGitFontPlatform.RegisterFont(Font.Memory, Font.Size);
    finally
      Font.Free;
    end;
  except
    on EResNotFound do Result := False;
  end;
end;

end.
