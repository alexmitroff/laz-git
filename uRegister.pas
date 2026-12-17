unit uRegister;

{$mode objfpc}{$H+}

interface

procedure Register;

implementation

uses
  Classes, Forms, Controls, Graphics, IDEWindowIntf, IDEImagesIntf, MenuIntf,
  IDEOptionsIntf, IDEOptEditorIntf, uEditor, uProjects, uMessage, uForm,
  uSettings, uColors;

// Regenerate with: lazres images/lazgiticons.res images/lazgit*.png
{$R images/lazgiticons.res}

const
  GitWindowName = 'LazGitWindow';

var
  Projects: TLazGitProjects;

procedure CreateGitWindow(Sender: TObject; FormName: string;
  var AForm: TCustomForm; DisableAutoSizing: Boolean);
var
  Bitmap: TBitmap;
begin
  IDEWindowCreators.CreateForm(AForm, TLazGitWindow, DisableAutoSizing, Application);
  TLazGitWindow(AForm).BindProjects(Projects);
  Bitmap := TBitmap.Create;
  try
    IDEImages.Images_16.ResolutionForControl[16, AForm].Resolution.GetBitmap(
      IDEImages.GetImageIndex(GitIconName), Bitmap);
    AForm.Icon.Assign(Bitmap);
  finally
    Bitmap.Free;
  end;
end;

procedure ShowGitWindow(Sender: TObject);
begin
  IDEWindowCreators.ShowForm(GitWindowName, True);
end;

procedure Register;
var
  OptionsGroup: Integer;
begin
  GitSettings.Load;
  OptionsGroup := RegisterIDEOptionsGroup(GroupDebugger + 1, TLazGitSettings)^.Index;
  RegisterIDEOptionsEditor(OptionsGroup, TLazGitColorsFrame, 1);
  RegisterNoIcon([TLazGitMessage]);
  TLazGitEditor.Create(Application);
  Projects := TLazGitProjects.Create(Application);
  IDEWindowCreators.Add(GitWindowName, @CreateGitWindow, nil, '200', '150', '+360', '+480');
  RegisterIDEMenuCommand(itmViewMainWindows, 'ViewLazGit', 'Git', nil,
    @ShowGitWindow, nil, GitIconName);
end;

end.
