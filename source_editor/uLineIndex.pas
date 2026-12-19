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
    function MergeLines: string;
    function CheckIndex(const Base: string; Creating: Boolean): string;
    function MakePatch(const Base, Target, Mode: string; Creating, Removing: Boolean): string;
  protected
    function WriteIndex(out Output: string): Boolean; override;
  public
    constructor Create(const Request: TComparisonRequest; const Snapshot: TComparisonSnapshot;
      First, Last: Integer);
  end;

implementation

uses
  Classes, SysUtils, StrUtils, uPlatform, uWorker;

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

// Read the exact snapshot, including a possible missing final newline.
function TakeLine(const Text: string; var Offset: Integer; Number: Integer): string;
var
  Stop: Integer;
begin
  if Number = 0 then Exit('');
  if Offset > Length(Text) then raise EConvertError.Create('Incomplete diff snapshot');
  Stop := PosEx(#10, Text, Offset);
  if Stop = 0 then Stop := Length(Text);
  Result := Copy(Text, Offset, Stop - Offset + 1);
  Offset := Stop + 1;
end;

function TLineIndexWorker.MergeLines: string;
var
  OldPos, NewPos, I: Integer;
  Left, Right, Piece, Eol: string;
  Buffer: TStringStream;
  Row: TComparisonLine;
  Selected, NeedsBreak: Boolean;
begin
  OldPos := 1;
  NewPos := 1;
  NeedsBreak := False;
  Eol := #10;
  if Pos(#13#10, FSnapshot.Before) > 0 then Eol := #13#10;
  Buffer := TStringStream.Create('');
  try
    for I := 0 to High(FSnapshot.Rows) do
    begin
      Row := FSnapshot.Rows[I];
      Left := TakeLine(FSnapshot.Before, OldPos, Row.OldNumber);
      Right := TakeLine(FSnapshot.After, NewPos, Row.NewNumber);
      Selected := Row.Changed and (I >= FFirst) and (I <= FLast);
      if Selected xor FUnstageLines then Piece := Right else Piece := Left;
      if Piece = '' then Continue;
      if Selected and not FUnstageLines and (FSnapshot.Before <> '') and Piece.EndsWith(#10) then
      begin
        if Piece.EndsWith(#13#10) then SetLength(Piece, Length(Piece) - 2)
        else SetLength(Piece, Length(Piece) - 1);
        Piece := Piece + Eol;
      end;
      if NeedsBreak then Buffer.WriteString(Eol);
      Buffer.WriteString(Piece);
      NeedsBreak := not Piece.EndsWith(#10);
    end;
    Result := Buffer.DataString;
  finally
    Buffer.Free;
  end;
  if Length(Result) > MaxGitOutputBytes then raise EConvertError.Create('Selected changes too large');
end;

function TLineIndexWorker.CheckIndex(const Base: string; Creating: Boolean): string;
var
  Entry, Current: string;
begin
  if (FItem.Path = '') or not RunGit(FRoot,
    ['--literal-pathspecs', 'ls-files', '--stage', '-z', '--', FItem.Path], '', Entry) then
    raise EInOutError.Create('Cannot check the Git index.');
  if Creating and (Entry = '') then
  begin
    if not FUnstageLines then
      Exit(TGitFilePlatform.RegularMode(IncludeTrailingPathDelimiter(FRoot) + FItem.Path));
    if not RunGit(FRoot, ['--literal-pathspecs', 'ls-tree', '-z', 'HEAD', '--', FItem.Path],
      '', Entry) then raise EInOutError.Create('Cannot read the original file mode.');
  end
  else if Creating or (Entry = '') or not RunGit(FRoot,
    ['cat-file', 'blob', ':0:' + FItem.Path], '', Current) or (Current <> Base) then
    raise EInOutError.Create('Git index changed. Reopen the diff and select the lines again.');
  Result := Copy(Entry, 1, 6);
  if ((Result <> '100644') and (Result <> '100755')) or (Pos(#0, Entry) <> Length(Entry)) then
    raise EInOutError.Create('Line staging requires a regular file.');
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

function TLineIndexWorker.MakePatch(const Base, Target, Mode: string;
  Creating, Removing: Boolean): string;
var
  Patch, A, B: string;
  Offset: Integer;
begin
  // Full context prevents a repeated line from matching at a different offset.
  if not DiffText(FRoot, Base, Target, ['--unified=50000'], Patch) then
    raise EInOutError.Create('Cannot build a patch for the selected lines.');
  Offset := Pos(#10'@@ -', Patch);
  if Offset = 0 then raise EConvertError.Create('Missing Git patch header');
  A := QuotedPath('a/', FItem.Path);
  B := QuotedPath('b/', FItem.Path);
  Result := 'diff --git ' + A + ' ' + B + #10;
  if Creating then
  begin
    Result := Result + 'new file mode ' + Mode + #10;
    A := '/dev/null';
  end
  else if Removing then
  begin
    Result := Result + 'deleted file mode ' + Mode + #10;
    B := '/dev/null';
  end;
  Result := Result + '--- ' + A + #10'+++ ' + B + Copy(Patch, Offset, MaxInt);
end;

function TLineIndexWorker.WriteIndex(out Output: string): Boolean;
var
  Creating, Removing: Boolean;
  Base, Target, Mode, Patch: string;
begin
  if (FFirst < 0) or (FLast < FFirst) or (FLast > High(FSnapshot.Rows)) then
    raise EConvertError.Create('Invalid line selection');
  if FUnstageLines then Base := FSnapshot.After else Base := FSnapshot.Before;
  Target := MergeLines;
  if Base = Target then raise EConvertError.Create('No changed lines selected.');
  Creating := (FUnstageLines and (FItem.IndexCode = 'D')) or
    (not FUnstageLines and (FItem.WorkTreeCode = '?'));
  Removing := (Target = '') and ((FUnstageLines and (FItem.IndexCode = 'A')) or
    (not FUnstageLines and (FItem.WorkTreeCode = 'D')));
  Mode := CheckIndex(Base, Creating);
  Patch := MakePatch(Base, Target, Mode, Creating, Removing);
  Result := RunGit(FRoot, ['apply', '--cached', '--whitespace=nowarn', '-'], Patch, Output);
end;

end.
