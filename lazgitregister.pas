unit LazGitRegister;

{$mode objfpc}{$H+}

interface

procedure Register;

implementation

uses
  Forms, LazGitEditor;

procedure Register;
begin
  TLazGitEditor.Create(Application);
end;

end.
