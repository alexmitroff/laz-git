unit uComparison;

{$mode objfpc}{$H+}

interface

uses
  Classes, uWorker, uStatus;

type
  TComparisonRequest = record
    Root, Buffer: string;
    Item: TFileStatus;
    Staged, HasBuffer: Boolean;
  end;

  TComparisonLine = record
    OldNumber, NewNumber: Integer;
    Changed: Boolean;
  end;
  TComparisonLines = array of TComparisonLine;

  TComparisonWorker = class(TGitWorker)
  private
    FRequest: TComparisonRequest;
    FOld, FNew: TStringList;
    FRows: TComparisonLines;
    FCount, FOldPos, FNewPos: Integer;
    function Blob(const Spec: string): string;
    procedure GetContents(out Before, After: string);
    function Compare(const Before, After: string): string;
    procedure Append(OldCount, NewCount: Integer; Changed: Boolean);
    procedure AlignLines(const Patch: string);
  protected
    procedure Lookup; override;
  public
    constructor Create(const Request: TComparisonRequest);
    destructor Destroy; override;
    property OldLines: TStringList read FOld;
    property NewLines: TStringList read FNew;
    property Rows: TComparisonLines read FRows;
  end;

implementation

uses
  SysUtils, StrUtils, Math, uDiff, uPlatform;

const
  MaxPreviewLines = 50000;

constructor TComparisonWorker.Create(const Request: TComparisonRequest);
begin
  inherited Create(True);
  FRequest := Request;
  FOld := TStringList.Create;
  FNew := TStringList.Create;
end;

destructor TComparisonWorker.Destroy;
begin
  // The thread must stop before its line lists are released.
  inherited Destroy;
  FOld.Free;
  FNew.Free;
end;

function TComparisonWorker.Blob(const Spec: string): string;
begin
  if not RunGit(FRequest.Root, ['cat-file', 'blob', Spec], '', Result) then
    raise EInOutError.Create('Cannot read ' + Spec + '. Refresh Changes and try again.');
end;

procedure TComparisonWorker.GetContents(out Before, After: string);
var
  Item: TFileStatus;
  Path: string;
  Code: Char;
begin
  Item := FRequest.Item;
  if FRequest.Staged then Code := Item.IndexCode else Code := Item.WorkTreeCode;
  Path := Item.Path;
  if Code in ['R', 'C'] then Path := Item.OriginalPath;
  Before := '';
  After := '';
  if FRequest.Staged then
  begin
    if Code <> 'A' then Before := Blob('HEAD:' + Path);
    if Code <> 'D' then After := Blob(':0:' + Item.Path);
  end
  else
  begin
    if Code = 'U' then raise EInOutError.Create('Unresolved conflict: no single index version');
    if not (Code in ['?', 'A']) then Before := Blob(':0:' + Path);
    if Code = 'D' then Exit;
    if FRequest.HasBuffer then After := FRequest.Buffer
    else After := TGitFilePlatform.ReadSnapshot(
      IncludeTrailingPathDelimiter(FRequest.Root) + Item.Path, MaxGitOutputBytes);
  end;
end;

function TComparisonWorker.Compare(const Before, After: string): string;
var
  Temp: string;
begin
  Temp := WriteGitTempFile(Before);
  try
    if not RunGit(FRequest.Root, ['diff', '--no-index', '--no-color', '--no-ext-diff',
      '--no-textconv', '--text', '--unified=0', '--inter-hunk-context=0', '--', Temp, '-'],
      After, Result, 1) then raise EInOutError.Create('Cannot compare file versions');
  finally
    if not DeleteFile(Temp) then raise EInOutError.Create('Cannot remove temporary diff file');
  end;
end;

procedure TComparisonWorker.Append(OldCount, NewCount: Integer; Changed: Boolean);
var
  I: Integer;
begin
  if (OldCount < 0) or (NewCount < 0) or (OldCount > FOld.Count - FOldPos)
    or (NewCount > FNew.Count - FNewPos) then
    raise EConvertError.Create('Invalid Git diff range');
  for I := 1 to Max(OldCount, NewCount) do
  begin
    Assert(FCount < Length(FRows));
    FRows[FCount].Changed := Changed;
    if I <= OldCount then
    begin
      Inc(FOldPos);
      FRows[FCount].OldNumber := FOldPos;
    end;
    if I <= NewCount then
    begin
      Inc(FNewPos);
      FRows[FCount].NewNumber := FNewPos;
    end;
    Inc(FCount);
  end;
end;

procedure TComparisonWorker.AlignLines(const Patch: string);
var
  Line: string;
  Offset, Stop, A, B, OldCount, NewCount: Integer;
begin
  SetLength(FRows, FOld.Count + FNew.Count);
  Offset := 1;
  while Offset <= Length(Patch) do
  begin
    if Terminated then Exit;
    Stop := PosEx(#10, Patch, Offset);
    if Stop = 0 then Stop := Length(Patch) + 1;
    Line := Copy(Patch, Offset, Min(80, Stop - Offset));
    Offset := Stop + 1;
    if not StartsStr('@@ -', Line) then Continue;
    if not ReadRange(ExtractWord(2, Line, [' ']), A, OldCount) or
       not ReadRange(ExtractWord(3, Line, [' ']), B, NewCount) then
      raise EConvertError.Create('Invalid Git hunk header');
    // Zero-length ranges refer to the line preceding an insertion or deletion.
    if OldCount <> 0 then Dec(A);
    if NewCount <> 0 then Dec(B);
    if A - FOldPos <> B - FNewPos then raise EConvertError.Create('Inconsistent Git hunk');
    Append(A - FOldPos, B - FNewPos, False);
    Append(OldCount, NewCount, True);
  end;
  if FOld.Count - FOldPos <> FNew.Count - FNewPos then
    raise EConvertError.Create('Incomplete Git diff');
  Append(FOld.Count - FOldPos, FNew.Count - FNewPos, False);
  SetLength(FRows, FCount);
end;

procedure TComparisonWorker.Lookup;
var
  Before, After, Patch: string;

  procedure Load(var Text: string; Lines: TStringList);
  var
    I, Count: Integer;
  begin
    if Pos(#0, Text) > 0 then raise EConvertError.Create('Binary file: no text preview');
    if Length(Text) > MaxGitOutputBytes then raise EConvertError.Create('File too large for diff preview');
    Text := AdjustLineBreaks(Text, tlbsLF);
    Count := 0;
    for I := 1 to Length(Text) do
      if Text[I] = #10 then Inc(Count);
    if Count >= MaxPreviewLines then raise EConvertError.Create('Too many lines for diff preview');
    Lines.Text := Text;
  end;

begin
  GetContents(Before, After);
  if Terminated then Exit;
  Load(Before, FOld);
  Load(After, FNew);
  if Before = After then Patch := ''
  else if (FOld.Count = 0) or (FNew.Count = 0) then
  begin
    SetLength(FRows, FOld.Count + FNew.Count);
    Append(FOld.Count, FNew.Count, True);
    Exit;
  end
  else Patch := Compare(Before, After);
  AlignLines(Patch);
end;

end.
