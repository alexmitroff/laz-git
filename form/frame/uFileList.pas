unit uFileList;

{$mode objfpc}{$H+}

interface

uses
  Classes, Forms, uFileRow, uStatus;

type
  TIndexAction = procedure(const Targets: TFileStatuses; Unstage: Boolean) of object;

  TLazGitFileList = class(TFrame)
    Heading: TLazGitFileRow;
  private
    FStaged: Boolean;
    FOnAction: TIndexAction;
    procedure StageButtonClick(Sender: TObject);
    procedure SaveSelection(Selection: TStringList);
    function AddRow: TLazGitFileRow;
  public
    procedure Configure(Staged: Boolean; OnAction: TIndexAction);
    procedure UpdateFiles(const Files: TFileStatuses);
    procedure ApplyTheme;
  end;

implementation

uses
  Controls, uSettings, uTheme;

{$R *.lfm}

procedure TLazGitFileList.Configure(Staged: Boolean; OnAction: TIndexAction);
begin
  FStaged := Staged;
  FOnAction := OnAction;
  Heading.SetHeading(Staged);
  Heading.StageButton.OnClick := @StageButtonClick;
  Visible := not Staged;
end;

procedure TLazGitFileList.ApplyTheme;
var
  I: Integer;
begin
  Color := GitSettings.Theme.WindowColor(gcrSectionBackground);
  for I := 0 to ControlCount - 1 do
    TLazGitFileRow(Controls[I]).ApplyTheme;
end;

procedure TLazGitFileList.StageButtonClick(Sender: TObject);
var
  Clicked, Row: TLazGitFileRow;
  Targets: TFileStatuses;
  I, Count: Integer;
begin
  if not Assigned(FOnAction) or (ControlCount <= 1) then Exit;
  Clicked := TControl(Sender).Parent as TLazGitFileRow;
  Targets := nil;
  SetLength(Targets, ControlCount - 1);
  Count := 0;
  for I := 1 to ControlCount - 1 do
  begin
    Row := Controls[I] as TLazGitFileRow;
    if (Clicked <> Heading) and (Row <> Clicked) and not Row.Selected then Continue;
    Targets[Count] := Row.FileStatus;
    Inc(Count);
  end;
  SetLength(Targets, Count);
  if Count > 0 then FOnAction(Targets, FStaged);
end;

// Refresh can move a path to a different row or remove it entirely.
procedure TLazGitFileList.SaveSelection(Selection: TStringList);
var
  I: Integer;
  Row: TLazGitFileRow;
begin
  Selection.CaseSensitive := True;
  for I := 1 to ControlCount - 1 do
  begin
    Row := Controls[I] as TLazGitFileRow;
    if Row.Selected then Selection.Add(Row.FileStatus.Path);
  end;
  Selection.Sorted := True;
end;

function TLazGitFileList.AddRow: TLazGitFileRow;
var
  Previous: TControl;
begin
  Previous := Controls[ControlCount - 1];
  Result := TLazGitFileRow.Create(Self);
  Result.Name := '';
  Result.StageButton.OnClick := @StageButtonClick;
  Result.Align := alTop;
  Result.BorderSpacing.Top := Scale96ToFont(2);
  Result.Top := Previous.Top + Previous.Height + 1;
  Result.Parent := Self;
end;

procedure TLazGitFileList.UpdateFiles(const Files: TFileStatuses);
var
  Item: TFileStatus;
  Row: TLazGitFileRow;
  Index: Integer;
  Code: Char;
  Selection: TStringList;
begin
  // Keep the heading at index zero and reuse rows between refreshes.
  Assert((ControlCount > 0) and (Controls[0] = Heading));
  Selection := TStringList.Create;
  DisableAutoSizing;
  try
    SaveSelection(Selection);
    Index := 1;
    for Item in Files do
    begin
      if FStaged then Code := Item.IndexCode else Code := Item.WorkTreeCode;
      if Code = ' ' then Continue;
      if Index < ControlCount then Row := Controls[Index] as TLazGitFileRow
      else Row := AddRow;
      Row.SetFile(Item, FStaged);
      Row.Selected := Selection.IndexOf(Item.Path) >= 0;
      Inc(Index);
    end;
    while ControlCount > Index do Controls[ControlCount - 1].Free;
    Heading.SetCount(Index - 1);
    Visible := not FStaged or (Index > 1);
  finally
    Selection.Free;
    EnableAutoSizing;
  end;
end;

end.
