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

  // Alternating start and exclusive end columns in SynEdit's one-based UTF-8 bytes.
  TChangeBounds = array of Integer;
  TComparisonLine = record
    OldNumber, NewNumber: Integer;
    OldBounds, NewBounds: TChangeBounds;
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
      '--no-textconv', '--text', '--unified=0', '--inter-hunk-context=0',
      '--word-diff=porcelain', '--word-diff-regex=.', '--', Temp, '-'],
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
    if Terminated then Exit;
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

type
  TWordCursor = record
    Lines: TStrings;
    Row, Index, Stop, Column, Used: Integer;
    OldSide: Boolean;
  end;

procedure StartHunk(out Cursor: TWordCursor; Lines: TStrings;
  Row, Index, Count: Integer; OldSide: Boolean);
begin
  Cursor.Lines := Lines;
  Cursor.Row := Row;
  Cursor.Index := Index;
  Cursor.Stop := Index + Count;
  Cursor.Column := 1;
  Cursor.Used := 0;
  Cursor.OldSide := OldSide;
end;

procedure AddSpan(var Bounds: TChangeBounds; var Used: Integer;
  const Text: string; First, Stop: Integer);
begin
  // In the C locale Git can split a UTF-8 character into separate byte runs.
  while (First > 1) and ((Ord(Text[First]) and $C0) = $80) do Dec(First);
  while (Stop <= Length(Text)) and ((Ord(Text[Stop]) and $C0) = $80) do Inc(Stop);
  if (Used > 0) and (First <= Bounds[Used - 1]) then
  begin
    Bounds[Used - 1] := Max(Bounds[Used - 1], Stop);
    Exit;
  end;
  if Used = Length(Bounds) then SetLength(Bounds, Used * 2 + 2);
  Bounds[Used] := First;
  Bounds[Used + 1] := Stop;
  Inc(Used, 2);
end;

procedure AdvanceLines(var Cursor: TWordCursor; const Rows: TComparisonLines);
begin
  while (Cursor.Index < Cursor.Stop) and
    (Cursor.Column > Length(Cursor.Lines[Cursor.Index])) do
  begin
    if Cursor.OldSide then SetLength(Rows[Cursor.Row].OldBounds, Cursor.Used)
    else SetLength(Rows[Cursor.Row].NewBounds, Cursor.Used);
    Inc(Cursor.Row);
    Inc(Cursor.Index);
    Cursor.Column := 1;
    Cursor.Used := 0;
  end;
end;

// Porcelain's "~" marks an output newline, not which input advanced. Consume
// each side against the original line lengths, including runs spanning lines.
procedure ConsumeRun(var Cursor: TWordCursor; const Rows: TComparisonLines;
  const Patch: string; Start, Stop: Integer; Changed: Boolean);
var
  Text: string;
  Count: Integer;
begin
  while Start < Stop do
  begin
    AdvanceLines(Cursor, Rows);
    if Cursor.Index >= Cursor.Stop then raise EConvertError.Create('Excess Git diff text');
    Text := Cursor.Lines[Cursor.Index];
    Count := Min(Stop - Start, Length(Text) - Cursor.Column + 1);
    Assert(Count > 0);
    if CompareByte(Patch[Start], Text[Cursor.Column], Count) <> 0 then
      raise EConvertError.Create('Unexpected Git diff text');
    if Changed then
    begin
      if Cursor.OldSide then
        AddSpan(Rows[Cursor.Row].OldBounds, Cursor.Used, Text, Cursor.Column, Cursor.Column + Count)
      else
        AddSpan(Rows[Cursor.Row].NewBounds, Cursor.Used, Text, Cursor.Column, Cursor.Column + Count);
    end;
    Inc(Cursor.Column, Count);
    Inc(Start, Count);
  end;
end;

procedure FinishHunk(var Cursor: TWordCursor; const Rows: TComparisonLines);
begin
  AdvanceLines(Cursor, Rows);
  if Cursor.Index <> Cursor.Stop then raise EConvertError.Create('Incomplete Git diff text');
end;

procedure TComparisonWorker.AlignLines(const Patch: string);
var
  Line: string;
  Offset, Stop, A, B, OldCount, NewCount: Integer;
  Left, Right: TWordCursor;
begin
  SetLength(FRows, FOld.Count + FNew.Count);
  StartHunk(Left, FOld, 0, 0, 0, True);
  StartHunk(Right, FNew, 0, 0, 0, False);
  Offset := 1;
  while Offset <= Length(Patch) do
  begin
    if Terminated then Exit;
    Stop := PosEx(#10, Patch, Offset);
    if Stop = 0 then Stop := Length(Patch) + 1;
    if (FCount > 0) and (Stop > Offset) then
      case Patch[Offset] of
        '-': ConsumeRun(Left, FRows, Patch, Offset + 1, Stop, True);
        '+': ConsumeRun(Right, FRows, Patch, Offset + 1, Stop, True);
        ' ': begin
          ConsumeRun(Left, FRows, Patch, Offset + 1, Stop, False);
          ConsumeRun(Right, FRows, Patch, Offset + 1, Stop, False);
        end;
      end;
    Line := Copy(Patch, Offset, Min(80, Stop - Offset));
    Offset := Stop + 1;
    if not StartsStr('@@ -', Line) then Continue;
    FinishHunk(Left, FRows);
    FinishHunk(Right, FRows);
    if not ReadRange(ExtractWord(2, Line, [' ']), A, OldCount) or
       not ReadRange(ExtractWord(3, Line, [' ']), B, NewCount) then
      raise EConvertError.Create('Invalid Git hunk header');
    // Zero-length ranges refer to the line preceding an insertion or deletion.
    if OldCount <> 0 then Dec(A);
    if NewCount <> 0 then Dec(B);
    if A - FOldPos <> B - FNewPos then raise EConvertError.Create('Inconsistent Git hunk');
    Append(A - FOldPos, B - FNewPos, False);
    StartHunk(Left, FOld, FCount, A, OldCount, True);
    StartHunk(Right, FNew, FCount, B, NewCount, False);
    Append(OldCount, NewCount, True);
    if Terminated then Exit;
  end;
  FinishHunk(Left, FRows);
  FinishHunk(Right, FRows);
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
