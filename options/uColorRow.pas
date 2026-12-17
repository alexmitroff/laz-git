unit uColorRow;

{$mode objfpc}{$H+}

interface

uses
  Classes, Forms, StdCtrls, ColorBox;

type
  TLazGitColorRow = class(TFrame)
    RoleLabel: TLabel;
    Selector: TColorBox;
    ResetButton: TButton;
    procedure ResetButtonClick(Sender: TObject);
  public
    procedure Reset;
  end;

implementation

uses
  Graphics;

{$R *.lfm}

procedure TLazGitColorRow.Reset;
begin
  if Selector.Selected <> clDefault then Selector.Selected := clDefault;
end;

procedure TLazGitColorRow.ResetButtonClick(Sender: TObject);
begin
  Reset;
end;

end.
