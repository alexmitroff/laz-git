unit uLineIndex;

{$mode objfpc}{$H+}

interface

uses
  uComparison, uStatus;

type
  TLineIndexWorker = class(TIndexWorker)
  private
    FItem: TFileStatus;
    FSnapshot: TComparisonSnapshot;
    FFirst, FLast: Integer;
    FUnstageLines: Boolean;
    FRemoving: Boolean;
    FStart, FStop: Integer;
    FTarget: TSnapshotLines;
    procedure CheckConversions;
    procedure CheckSource;
    function IndexEntry: string;
    procedure VerifyWrite(const Mode: string);
    function SelectedLines(out First, Stop: Integer): TSnapshotLines;
    procedure CheckIndex(Creating: Boolean);
    function MakePatch(const Mode: string; Creating: Boolean): string;
  protected
    function WriteIndex(out Output: string): Boolean; override;
  public
    constructor Create(const Request: TComparisonRequest; const Snapshot: TComparisonSnapshot;
      First, Last: Integer);
  end;

function LineStagingError(const Item: TFileStatus; Staged: Boolean): string;

implementation

uses
  Classes, SysUtils, Math, uWorker, uPlatform;

const
  IntentError = 'Cannot stage selected lines in an intent-to-add file. Stage the whole file first.';

function LineStagingError(const Item: TFileStatus; Staged: Boolean): string;
begin
  Result := '';
  if Staged then Exit;
  case Item.WorkTreeCode of
    '?': Result := 'Cannot stage selected lines in an untracked file. Stage the whole file first.';
    'A': Result := IntentError;
  end;
end;

constructor TLineIndexWorker.Create(const Request: TComparisonRequest;
  const Snapshot: TComparisonSnapshot; First, Last: Integer);
begin
  inherited Create(Request.Root, [Request.Item], Request.Staged);
  FItem := Request.Item;
  FUnstageLines := Request.Staged;
  FSnapshot := Snapshot;
  FFirst := First;
  FLast := Last;
end;

// Replace the half-open index interval [First, Stop) with the selected side.
function TLineIndexWorker.SelectedLines(out First, Stop: Integer): TSnapshotLines;
var
  I, Number, Count: Integer;
  Row: TComparisonLine;
  Piece: string;
begin
  while (FFirst <= FLast) and not FSnapshot.Rows[FFirst].Changed do Inc(FFirst);
  if FFirst > FLast then raise EConvertError.Create('No changed lines selected.');
  while not FSnapshot.Rows[FLast].Changed do Dec(FLast);
  First := FSnapshot.Rows[FFirst].IndexStart;
  if FLast = High(FSnapshot.Rows) then Stop := Length(FSnapshot.Base)
  else Stop := FSnapshot.Rows[FLast + 1].IndexStart;
  Result := nil;
  SetLength(Result, FLast - FFirst + 2);
  Count := 0;
  // Appending after an unterminated line also changes its line ending.
  if (First > 0) and (First = Length(FSnapshot.Base)) and
    not FSnapshot.Base[First - 1].EndsWith(#10) then
  begin
    Dec(First);
    Result[0] := FSnapshot.Base[First] + FSnapshot.Eol;
    Inc(Count);
  end;
  for I := FFirst to FLast do
  begin
    Row := FSnapshot.Rows[I];
    if FUnstageLines then Number := Row.OldNumber else Number := Row.NewNumber;
    if Number = 0 then Continue;
    if Row.Changed then Piece := FSnapshot.Other[Number - 1]
    else Piece := FSnapshot.Base[Row.IndexStart];
    if Row.Changed and not FUnstageLines
      and Piece.EndsWith(#10) then
    begin
      if Piece.EndsWith(#13#10) then SetLength(Piece, Length(Piece) - 2)
      else SetLength(Piece, Length(Piece) - 1);
      Piece := Piece + FSnapshot.Eol;
    end;
    Result[Count] := Piece;
    Inc(Count);
  end;
  SetLength(Result, Count);
  if (Count > 0) and (Stop < Length(FSnapshot.Base)) and not Result[Count - 1].EndsWith(#10) then
    Result[Count - 1] := Result[Count - 1] + FSnapshot.Eol;
end;

procedure TLineIndexWorker.CheckConversions;
const
  // Each check-attr record contains path, attribute name, then value.
  TextValue = 11;
  EolValue = 14;
  CrlfValue = 17;
var
  Data, AutoCRLF: string;
  Fields: TStringArray;
  I: Integer;
  Normalize: Boolean;
begin
  if FSnapshot.AmbiguousEol then
    raise EConvertError.Create('Mixed or unsupported line endings. Stage the whole file.');
  if FUnstageLines or (FItem.WorkTreeCode = 'D') then Exit;
  if not RunGit(FRoot, ['check-attr', '-z', 'filter', 'working-tree-encoding', 'ident',
    'text', 'eol', 'crlf', '--', FItem.Path], '', Data) then
    raise EInOutError.Create('Cannot check Git attributes: ' + Trim(Data));
  Fields := Data.Split([#0]);
  if Length(Fields) <> 19 then raise EConvertError.Create('Invalid Git attributes.');
  for I := 0 to 2 do
    if (Fields[I * 3 + 2] <> 'unspecified') and (Fields[I * 3 + 2] <> 'unset') then
      raise EConvertError.Create('Unsupported Git attribute: ' + Fields[I * 3 + 1]);
  Normalize := (Fields[TextValue] = 'set') or (Fields[TextValue] = 'auto') or
    (Fields[EolValue] = 'lf') or (Fields[EolValue] = 'crlf') or
    (Fields[CrlfValue] = 'set') or (Fields[CrlfValue] = 'input');
  if (Fields[TextValue] = 'unset') or (Fields[CrlfValue] = 'unset') then Normalize := False
  else if (Length(FSnapshot.Base) = 0) and not Normalize then
  begin
    if not RunGit(FRoot, ['config', '--default=false', '--get', 'core.autocrlf'], '', AutoCRLF) then
      raise EInOutError.Create('Cannot check Git line endings.');
    Normalize := not SameText(Trim(AutoCRLF), 'false');
  end;
  if Normalize and (FSnapshot.Eol = #13#10) and (Fields[TextValue] <> 'auto') then
    raise EConvertError.Create('Index line endings conflict with Git attributes.');
  if (Length(FSnapshot.Base) = 0) and not Normalize and (Length(FSnapshot.Other) > 0)
    and FSnapshot.Other[0].EndsWith(#13#10) then FSnapshot.Eol := #13#10;
end;

procedure TLineIndexWorker.CheckSource;
var
  Path, Entry: string;
begin
  Path := FItem.Path;
  if FUnstageLines then
  begin
    if FItem.IndexCode in ['R', 'C'] then Path := FItem.OriginalPath;
    if FItem.IndexCode = 'A' then
    begin
      // HEAD may be unborn. A staged addition must still be absent from it.
      if not RunGit(FRoot, ['cat-file', '--batch-check', '-z'], 'HEAD:' + Path + #0, Entry)
        or (Entry <> 'HEAD:' + Path + ' missing'#10) then
        raise EInOutError.Create('HEAD changed. Reopen the diff.');
      Exit;
    end;
    if not RunGit(FRoot, ['--literal-pathspecs', 'ls-tree', '-z', 'HEAD', '--', Path], '', Entry)
      or (Entry <> FSnapshot.HeadEntry) then
      raise EInOutError.Create('HEAD changed. Reopen the diff.');
    Exit;
  end;
  Path := IncludeTrailingPathDelimiter(FRoot) + Path;
  if FItem.WorkTreeCode = 'D' then
  begin
    if TGitFilePlatform.Missing(Path) then Exit;
  end
  else if TGitFilePlatform.ReadSnapshot(Path, MaxGitOutputBytes) = FSnapshot.Disk then Exit;
  raise EInOutError.Create('Working file changed. Reopen the diff.');
end;

function TLineIndexWorker.IndexEntry: string;
begin
  if (FItem.Path = '') or not RunGit(FRoot,
    ['--literal-pathspecs', 'ls-files', '--stage', '-z', '--', FItem.Path], '', Result) then
    raise EInOutError.Create('Cannot check the Git index.');
end;

procedure TLineIndexWorker.CheckIndex(Creating: Boolean);
var
  Entry, Added, Mode: string;
begin
  Entry := IndexEntry;
  if Creating and (Entry = '') then Entry := FSnapshot.HeadEntry
  else if Creating or (FSnapshot.IndexID = '') or
    (Entry <> FSnapshot.IndexMode + ' ' + FSnapshot.IndexID + ' 0'#9 + FItem.Path + #0) then
    raise EInOutError.Create('Git index changed. Reopen the diff and select the lines again.');
  Mode := Copy(Entry, 1, 6);
  if ((Mode <> '100644') and (Mode <> '100755')) or (Pos(#0, Entry) <> Length(Entry)) then
    raise EInOutError.Create('Line staging requires a regular file.');
  // A stale preview of an empty tracked file can have the same blob ID as intent-to-add.
  if not FUnstageLines and (Length(FSnapshot.Base) = 0) then
  begin
    if not RunGit(FRoot, ['--literal-pathspecs', 'diff-files', '--name-only', '-z',
      '--diff-filter=A', '--', FItem.Path], '', Added) then
      raise EInOutError.Create('Cannot check intent-to-add status.');
    if Added <> '' then raise EInOutError.Create(IntentError);
  end;
end;

function QuotedPath(const Prefix, Path: string): string;
var
  C: Char;
begin
  Result := '"' + Prefix;
  for C in Path do
    case C of
      '"', '\': Result := Result + '\' + C;
      #9: Result := Result + '\t';
      #10: Result := Result + '\n';
      #13: Result := Result + '\r';
      else Result := Result + C;
    end;
  Result := Result + '"';
end;

procedure WriteRange(Buffer: TMemoryStream; Prefix: Char; const Lines: TSnapshotLines;
  First, Stop: Integer);
const
  MissingNewline = #10'\ No newline at end of file'#10;
var
  I: Integer;
begin
  for I := First to Stop - 1 do
  begin
    if Lines[I] = '' then raise EConvertError.Create('Incomplete diff snapshot');
    Buffer.WriteBuffer(Prefix, 1);
    Buffer.WriteBuffer(Lines[I][1], Length(Lines[I]));
    if not Lines[I].EndsWith(#10) then
      Buffer.WriteBuffer(MissingNewline[1], Length(MissingNewline));
    if Buffer.Size > MaxGitOutputBytes then raise EConvertError.Create('Selected patch too large');
  end;
end;

function HunkRange(Start, Count: Integer): string;
begin
  // Empty ranges point to the line before the insertion.
  Result := IntToStr(Start + Ord(Count > 0)) + ',' + IntToStr(Count);
end;

function BuildHunk(const Base, Target: TSnapshotLines; First, Stop: Integer;
  Reverse: Boolean): string;
const
  Context = 3;
var
  Start, Limit, Extra: Integer;
  IndexRange, TargetRange, Header: string;
  Buffer: TMemoryStream;
begin
  Start := Max(0, First - Context);
  Limit := Min(Length(Base), Stop + Context);
  Extra := First - Start + Limit - Stop;
  IndexRange := HunkRange(Start, Stop - First + Extra);
  TargetRange := HunkRange(Start, Length(Target) + Extra);
  Buffer := TMemoryStream.Create;
  try
    WriteRange(Buffer, ' ', Base, Start, First);
    if Reverse then
    begin
      Header := '@@ -' + TargetRange + ' +' + IndexRange + ' @@'#10;
      WriteRange(Buffer, '-', Target, 0, Length(Target));
      WriteRange(Buffer, '+', Base, First, Stop);
    end
    else
    begin
      Header := '@@ -' + IndexRange + ' +' + TargetRange + ' @@'#10;
      WriteRange(Buffer, '-', Base, First, Stop);
      WriteRange(Buffer, '+', Target, 0, Length(Target));
    end;
    WriteRange(Buffer, ' ', Base, Stop, Limit);
    SetString(Result, PChar(Buffer.Memory), Buffer.Size);
    Result := Header + Result;
  finally
    Buffer.Free;
  end;
end;

function TLineIndexWorker.MakePatch(const Mode: string; Creating: Boolean): string;
var
  A, B: string;
begin
  FTarget := SelectedLines(FStart, FStop);
  FRemoving := (FStart = 0) and (FStop = Length(FSnapshot.Base)) and (Length(FTarget) = 0)
    and ((FUnstageLines and (FItem.IndexCode = 'A')) or
    (not FUnstageLines and (FItem.WorkTreeCode = 'D')));
  A := QuotedPath('a/', FItem.Path);
  B := QuotedPath('b/', FItem.Path);
  Result := 'diff --git ' + A + ' ' + B + #10;
  if FRemoving and FUnstageLines then
  begin
    Result := Result + 'new file mode ' + Mode + #10;
    A := '/dev/null';
  end
  else if Creating or FRemoving then
  begin
    Result := Result + 'deleted file mode ' + Mode + #10;
    B := '/dev/null';
  end;
  Result := Result + '--- ' + A + #10'+++ ' + B + #10 +
    BuildHunk(FSnapshot.Base, FTarget, FStart, FStop, FUnstageLines);
end;

procedure TLineIndexWorker.VerifyWrite(const Mode: string);
var
  Entry, ID, Data: string;
  Offset: Integer;

  procedure Match(const Lines: TSnapshotLines; First, Stop: Integer);
  var
    I, Size: Integer;
  begin
    for I := First to Stop - 1 do
    begin
      Size := Length(Lines[I]);
      if (Size > Length(Data) - Offset) or
        not CompareMem(@Data[Offset + 1], @Lines[I][1], Size) then
        raise EInOutError.Create('Unexpected index contents.');
      Inc(Offset, Size);
    end;
  end;

begin
  Entry := IndexEntry;
  if FRemoving and (Entry = '') then Exit;
  ID := Copy(Entry, 8, Pos(#9, Entry) - 10);
  if FRemoving or (ID = '') or (Entry <> Mode + ' ' + ID + ' 0'#9 + FItem.Path + #0)
    or not RunGit(FRoot, ['cat-file', 'blob', ID], '', Data) then
    raise EInOutError.Create('Unexpected index entry.');
  Offset := 0;
  Match(FSnapshot.Base, 0, FStart);
  Match(FTarget, 0, Length(FTarget));
  Match(FSnapshot.Base, FStop, Length(FSnapshot.Base));
  if Offset <> Length(Data) then raise EInOutError.Create('Unexpected index size.');
end;

function TLineIndexWorker.WriteIndex(out Output: string): Boolean;
var
  Creating: Boolean;
  Patch, Mode: string;
  Args: TStringArray;
begin
  Output := LineStagingError(FItem, FUnstageLines);
  if Output <> '' then Exit(False);
  if (FFirst < 0) or (FLast < FFirst) or (FLast > High(FSnapshot.Rows)) then
    raise EConvertError.Create('Invalid line selection');
  Creating := FUnstageLines and (FItem.IndexCode = 'D');
  CheckConversions;
  Mode := FSnapshot.IndexMode;
  if Creating then Mode := Copy(FSnapshot.HeadEntry, 1, 6);
  Patch := MakePatch(Mode, Creating);
  CheckSource;
  CheckIndex(Creating);
  Args := ['apply', '--cached', '--whitespace=nowarn'];
  if FUnstageLines then Args := Concat(Args, ['--reverse']);
  Result := RunGit(FRoot, Args, Patch, Output);
  if Result then
    try
      VerifyWrite(Mode);
    except
      on E: Exception do FVerificationError := E.Message;
    end;
end;

end.
