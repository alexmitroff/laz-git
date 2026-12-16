unit LazGitRegister;

{$mode objfpc}{$H+}

interface

procedure Register;

implementation

uses
  Forms, IDEWindowIntf, MenuIntf, LazGitEditor, LazGitForm;

const
  GitWindowName = 'LazGitWindow';

procedure CreateGitWindow(Sender: TObject; FormName: string;
  var AForm: TCustomForm; DisableAutoSizing: Boolean);
begin
  IDEWindowCreators.CreateForm(AForm, TLazGitWindow, DisableAutoSizing, Application);
end;

procedure ShowGitWindow(Sender: TObject);
begin
  IDEWindowCreators.ShowForm(GitWindowName, True);
end;

procedure Register;
begin
  TLazGitEditor.Create(Application);
  IDEWindowCreators.Add(GitWindowName, @CreateGitWindow, nil, '200', '150', '+360', '+480');
  RegisterIDEMenuCommand(itmViewMainWindows, 'ViewLazGit', 'Git', nil, @ShowGitWindow);
end;

end.
