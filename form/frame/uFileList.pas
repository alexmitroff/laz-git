unit uFileList;

{$mode objfpc}{$H+}

interface

uses
  Classes, Forms, uFileRow, uStatus;

type
  TIndexAction = function(Worker: TIndexWorker): Boolean of object;
  TOpenAction = procedure(const Targets: TFileStatuses) of object;

  TLazGitFileList = class(TFrame)
  private
    FHeading: TLazGitFileRow;
    FStaged: Boolean;
    FRoot: string;
    FOnIndex: TIndexAction;
    FOnOpen, FOnDiscard: TOpenAction;
    procedure RowSelected(Sender: TObject);
    procedure BindActions(Row: TLazGitFileRow);
    procedure ActionClick(Sender: TObject);
    procedure SaveSelection(Selection: TStringList);
    function AddRow: TLazGitFileRow;
  public
    property Heading: TLazGitFileRow read FHeading;
    property OnDiscard: TOpenAction read FOnDiscard write FOnDiscard;
    function StartIndex(Worker: TIndexWorker): Boolean;
    procedure Configure(const Root: string; AHeading: TLazGitFileRow;
      OnIndex: TIndexAction; OnOpen: TOpenAction);
    procedure UpdateFiles(const Files: TFileStatuses);
    procedure ApplyTheme;
  end;

implementation

uses
  Controls, uSettings, uTheme, uFileRowStaged, uFileRowUnstaged, uDiffPreview;

type
  TFileRowClass = class of TLazGitFileRow;

{$R *.lfm}

procedure TLazGitFileList.Configure(const Root: string; AHeading: TLazGitFileRow;
  OnIndex: TIndexAction; OnOpen: TOpenAction);
begin
  Assert(Assigned(AHeading) and (AHeading.Parent = Self));
  FHeading := AHeading;
  FRoot := Root;
  FStaged := Heading is TLazGitFileRowStaged;
  FOnIndex := OnIndex;
  FOnOpen := OnOpen;
  Heading.SetHeading;
  BindActions(Heading);
  Visible := not FStaged;
end;

procedure TLazGitFileList.RowSelected(Sender: TObject);
var
  Row: TLazGitFileRow;
begin
  Row := Sender as TLazGitFileRow;
  PreviewFile(Self, FRoot, Row.FileStatus, FStaged, Row.Selected);
end;

function TLazGitFileList.StartIndex(Worker: TIndexWorker): Boolean;
begin
  // The project owns accepted writes, even if the diff tab closes.
  Result := Assigned(FOnIndex) and FOnIndex(Worker);
  if not Result then Worker.Free;
end;

procedure TLazGitFileList.BindActions(Row: TLazGitFileRow);
begin
  Row.IndexButton.OnClick := @ActionClick;
  Row.OpenButton.OnClick := @ActionClick;
  if Row is TLazGitFileRowUnstaged then
    TLazGitFileRowUnstaged(Row).ReverseButton.OnClick := @ActionClick;
end;

procedure TLazGitFileList.ApplyTheme;
var
  I: Integer;
begin
  Color := GitSettings.Theme.WindowColor(gcrSectionBackground);
  for I := 0 to ControlCount - 1 do
    TLazGitFileRow(Controls[I]).ApplyTheme;
end;

procedure TLazGitFileList.ActionClick(Sender: TObject);
var
  Clicked, Row: TLazGitFileRow;
  Targets: TFileStatuses;
  I, Count: Integer;
  Discard: Boolean;
begin
  if ControlCount <= 1 then Exit;
  Clicked := TControl(Sender).Parent as TLazGitFileRow;
  Discard := (Clicked is TLazGitFileRowUnstaged) and
    (Sender = TLazGitFileRowUnstaged(Clicked).ReverseButton);
  Targets := nil;
  SetLength(Targets, ControlCount - 1);
  Count := 0;
  for I := 1 to ControlCount - 1 do
  begin
    Row := Controls[I] as TLazGitFileRow;
    if (Clicked <> Heading) and (Row <> Clicked) and not Row.Selected then Continue;
    if Discard and not TLazGitFileRowUnstaged(Row).ReverseButton.Enabled then Continue;
    Targets[Count] := Row.FileStatus;
    Inc(Count);
  end;
  SetLength(Targets, Count);
  if Count = 0 then Exit;
  if Discard and Assigned(FOnDiscard) then FOnDiscard(Targets)
  else if (Sender = Clicked.OpenButton) and Assigned(FOnOpen) then FOnOpen(Targets)
  else if Sender = Clicked.IndexButton then
    if not StartIndex(TIndexWorker.Create(FRoot, Targets, FStaged)) then Exit;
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
  Result := TFileRowClass(Heading.ClassType).Create(Self);
  Result.Name := '';
  Result.OnSelection := @RowSelected;
  BindActions(Result);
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
  CanDiscard: Boolean;
  Selection: TStringList;
begin
  // Keep the heading at index zero and reuse rows between refreshes.
  Assert((ControlCount > 0) and (Controls[0] = Heading));
  Selection := TStringList.Create;
  DisableAutoSizing;
  try
    SaveSelection(Selection);
    Index := 1;
    CanDiscard := False;
    for Item in Files do
    begin
      if Heading.StatusCode(Item) = ' ' then Continue;
      if Index < ControlCount then Row := Controls[Index] as TLazGitFileRow
      else Row := AddRow;
      Row.SetFile(Item);
      if Item.WorkTreeCode in ['M', 'D'] then CanDiscard := True;
      Row.Selected := Selection.IndexOf(Item.Path) >= 0;
      Inc(Index);
    end;
    while ControlCount > Index do Controls[ControlCount - 1].Free;
    Heading.SetCount(Index - 1);
    if not FStaged then TLazGitFileRowUnstaged(Heading).ReverseButton.Enabled := CanDiscard;
    Visible := not FStaged or (Index > 1);
  finally
    Selection.Free;
    EnableAutoSizing;
  end;
end;

end.
