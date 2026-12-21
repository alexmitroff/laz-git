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
    Revision: Int64;
  end;

  // Alternating start and exclusive end columns in SynEdit's one-based UTF-8 bytes.
  TChangeBounds = array of Integer;
  TComparisonLine = record
    OldNumber, NewNumber: Integer;
    IndexStart: Integer; // Index lines preceding this row, even at alignment gaps.
    OldBounds, NewBounds: TChangeBounds;
    Changed: Boolean;
  end;
  TComparisonLines = array of TComparisonLine;
  TSnapshotLines = array of string;
  TComparisonSnapshot = record
    IndexID, IndexMode, HeadSpec, HeadEntry, Disk, Eol: string;
    AmbiguousEol: Boolean;
    Base, Other: TSnapshotLines;
    Rows: TComparisonLines;
  end;

  TComparisonWorker = class(TGitWorker)
  private
    FRequest: TComparisonRequest;
    FOld, FNew: TStringList;
    FSnapshot: TComparisonSnapshot;
    FCount, FOldPos, FNewPos: Integer;
    function Blob(const Spec: string; out Mode, ID: string): string;
    procedure GetContents(out Before, After: string);
    procedure LoadLines(var Text: string; Lines: TStringList; out Raw: TSnapshotLines);
    procedure Append(OldCount, NewCount: Integer; Changed: Boolean);
    procedure AlignLines(const Patch: string);
  protected
    procedure Lookup; override;
  public
    constructor Create(const Request: TComparisonRequest);
    destructor Destroy; override;
    property OldLines: TStringList read FOld;
    property NewLines: TStringList read FNew;
    property Snapshot: TComparisonSnapshot read FSnapshot;
    property Rows: TComparisonLines read FSnapshot.Rows;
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

function TComparisonWorker.Blob(const Spec: string; out Mode, ID: string): string;
var
  Response: string;
  HeaderEnd, Separator, Size: Integer;
begin
  // One lookup returns the ID and exact bytes together. NUL input permits multiline paths.
  if not RunGit(FRequest.Root, ['cat-file', '-z',
    '--batch=%(objectmode) %(objectname) %(objecttype) %(objectsize)'], Spec + #0, Response) then
    raise EInOutError.Create('Cannot read ' + Spec + ': ' + Trim(Response));
  HeaderEnd := Pos(#10, Response);
  Separator := Pos(' blob ', Response);
  if (Separator < 9) or (HeaderEnd <= Separator + 6) or
    not TryStrToInt(Copy(Response, Separator + 6, HeaderEnd - Separator - 6), Size) or
    (Size < 0) or (Size <> Length(Response) - HeaderEnd - 1) or not Response.EndsWith(#10) then
    raise EInOutError.Create('Cannot read ' + Spec + '. Refresh Changes and try again.');
  Mode := Copy(Response, 1, 6);
  ID := Copy(Response, 8, Separator - 8);
  Result := Copy(Response, HeaderEnd + 1, Size);
end;

procedure TComparisonWorker.GetContents(out Before, After: string);
const
  UTF8Bom = #$EF#$BB#$BF;
var
  Item: TFileStatus;
  Path, Mode, ID: string;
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
    FSnapshot.HeadSpec := 'HEAD:' + Path;
    // A staged addition must still be absent, even when HEAD is unborn.
    if Code = 'A' then FSnapshot.HeadEntry := FSnapshot.HeadSpec + ' missing'#10
    else
    begin
      Before := Blob(FSnapshot.HeadSpec, Mode, ID);
      FSnapshot.HeadEntry := Mode + ' ' + ID + ' blob'#10;
    end;
    if Code <> 'D' then After := Blob(':0:' + Item.Path, FSnapshot.IndexMode, FSnapshot.IndexID);
  end
  else
  begin
    if Code = 'U' then raise EInOutError.Create('Unresolved conflict: no single index version');
    if Code <> '?' then Before := Blob(':0:' + Path, FSnapshot.IndexMode, FSnapshot.IndexID);
    if Code = 'D' then Exit;
    FSnapshot.Disk := TGitFilePlatform.ReadSnapshot(
      IncludeTrailingPathDelimiter(FRequest.Root) + Item.Path, MaxGitOutputBytes);
    After := FSnapshot.Disk;
    if FRequest.HasBuffer then
    begin
      After := FRequest.Buffer;
      // Lazarus can omit the file signature from SourceText.
      if FSnapshot.Disk.StartsWith(UTF8Bom) and not After.StartsWith(UTF8Bom) then
        After := UTF8Bom + After;
    end;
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
    Assert(FCount < Length(Rows));
    Rows[FCount].Changed := Changed;
    if FRequest.Staged then Rows[FCount].IndexStart := FNewPos
    else Rows[FCount].IndexStart := FOldPos;
    if I <= OldCount then
    begin
      Inc(FOldPos);
      Rows[FCount].OldNumber := FOldPos;
    end;
    if I <= NewCount then
    begin
      Inc(FNewPos);
      Rows[FCount].NewNumber := FNewPos;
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
  SetLength(FSnapshot.Rows, FOld.Count + FNew.Count);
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
        '-': ConsumeRun(Left, Rows, Patch, Offset + 1, Stop, True);
        '+': ConsumeRun(Right, Rows, Patch, Offset + 1, Stop, True);
        ' ': begin
          ConsumeRun(Left, Rows, Patch, Offset + 1, Stop, False);
          ConsumeRun(Right, Rows, Patch, Offset + 1, Stop, False);
        end;
      end;
    Line := Copy(Patch, Offset, Min(80, Stop - Offset));
    Offset := Stop + 1;
    if not StartsStr('@@ -', Line) then Continue;
    FinishHunk(Left, Rows);
    FinishHunk(Right, Rows);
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
  FinishHunk(Left, Rows);
  FinishHunk(Right, Rows);
  if FOld.Count - FOldPos <> FNew.Count - FNewPos then
    raise EConvertError.Create('Incomplete Git diff');
  Append(FOld.Count - FOldPos, FNew.Count - FNewPos, False);
  SetLength(FSnapshot.Rows, FCount);
end;

// Inspect each input separately: LF in the index and CRLF on disk is valid.
function InspectText(const Text: string; var Ambiguous: Boolean; Preview: Boolean = True): string;
var
  I, LF, CRLF, BareCR: Integer;
begin
  if Length(Text) > MaxGitOutputBytes then raise EConvertError.Create('File too large for diff preview');
  LF := 0;
  CRLF := 0;
  BareCR := 0;
  for I := 1 to Length(Text) do
    case Text[I] of
      #0: if Preview then raise EConvertError.Create('Binary file: no text preview');
      #10: if (I > 1) and (Text[I - 1] = #13) then Inc(CRLF) else Inc(LF);
      #13: if (I = Length(Text)) or (Text[I + 1] <> #10) then Inc(BareCR);
    end;
  if Preview and (LF + CRLF + BareCR >= MaxPreviewLines) then
    raise EConvertError.Create('Too many lines for diff preview');
  if (BareCR > 0) or ((LF > 0) and (CRLF > 0)) then Ambiguous := True;
  if CRLF > 0 then Result := #13#10 else Result := #10;
end;

// Keep exact line endings for patches and normalized text for display.
procedure TComparisonWorker.LoadLines(var Text: string; Lines: TStringList; out Raw: TSnapshotLines);
var
  I, First, Stop: Integer;
  Normalized: string;
begin
  Normalized := AdjustLineBreaks(Text, tlbsLF);
  // FPC can leave bare CRs intact when normalization does not change the length.
  if FSnapshot.AmbiguousEol then Normalized := StringReplace(Normalized, #13, #10, [rfReplaceAll]);
  Lines.Text := Normalized;
  Raw := nil;
  SetLength(Raw, Lines.Count);
  First := 1;
  for I := 0 to Lines.Count - 1 do
  begin
    Stop := First + Length(Lines[I]);
    if (Stop <= Length(Text)) and (Text[Stop] = #13) then Inc(Stop);
    if (Stop <= Length(Text)) and (Text[Stop] = #10) then Inc(Stop);
    Raw[I] := Copy(Text, First, Stop - First);
    First := Stop;
  end;
  Text := Normalized;
end;

procedure TComparisonWorker.Lookup;
var
  Before, After, Patch: string;
begin
  GetContents(Before, After);
  if Terminated then Exit;
  FSnapshot.Eol := InspectText(Before, FSnapshot.AmbiguousEol);
  InspectText(After, FSnapshot.AmbiguousEol);
  // With unsaved edits, only the buffer is displayed. Still check disk line endings.
  if FRequest.HasBuffer then InspectText(FSnapshot.Disk, FSnapshot.AmbiguousEol, False);
  if FRequest.Staged then
  begin
    LoadLines(Before, FOld, FSnapshot.Other);
    LoadLines(After, FNew, FSnapshot.Base);
  end
  else
  begin
    LoadLines(Before, FOld, FSnapshot.Base);
    LoadLines(After, FNew, FSnapshot.Other);
  end;
  if Before = After then Patch := ''
  else if (FOld.Count = 0) or (FNew.Count = 0) then
  begin
    SetLength(FSnapshot.Rows, FOld.Count + FNew.Count);
    Append(FOld.Count, FNew.Count, True);
    Exit;
  end
  else if not DiffText(FRequest.Root, Before, After, ['--unified=0', '--inter-hunk-context=0',
    '--word-diff=porcelain', '--word-diff-regex=.'], Patch) then
    raise EInOutError.Create('Cannot compare file versions');
  AlignLines(Patch);
end;

end.
