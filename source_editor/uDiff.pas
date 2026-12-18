unit uDiff;

{$mode objfpc}{$H+}

interface

uses
  uWorker;

type
  // Lines are one-based. A deletion after line zero precedes the first line.
  TGutterChange = (gcAdded, gcUntracked, gcModified, gcDeletedAfter, gcDeletedLine);
  TGutterChanges = array of set of TGutterChange;

  TDiffWorker = class(TGitWorker)
  private
    FFileName, FBuffer: string;
    FChanges: TGutterChanges;
    procedure ParseDiff(const Output: string);
  protected
    procedure Lookup; override;
  public
    constructor Create(const FileName, Buffer: string);
    property Changes: TGutterChanges read FChanges;
  end;

function ReadRange(const Value: string; out First, Count: Integer): Boolean;

implementation

uses
  Classes, SysUtils, StrUtils, uPlatform;

constructor TDiffWorker.Create(const FileName, Buffer: string);
begin
  inherited Create(True);
  FFileName := FileName;
  FBuffer := Buffer;
end;

function ReadRange(const Value: string; out First, Count: Integer): Boolean;
var
  Comma: Integer;
begin
  // Unified diff omits the count for a single line.
  Comma := Pos(',', Value);
  Count := 1;
  if Comma = 0 then Exit(TryStrToInt(Copy(Value, 2), First));
  Result := TryStrToInt(Copy(Value, 2, Comma - 2), First) and
    TryStrToInt(Copy(Value, Comma + 1), Count);
end;

procedure TDiffWorker.ParseDiff(const Output: string);
var
  Lines: TStringList;
  Line: string;
  OldFirst, OldCount, First, Count, I: Integer;
begin
  Lines := TStringList.Create;
  try
    Lines.Text := Output;
    for Line in Lines do
    begin
      if Terminated then Exit;
      if not StartsStr('@@ -', Line) then Continue;
      if not ReadRange(ExtractWord(2, Line, [' ']), OldFirst, OldCount) or
         not ReadRange(ExtractWord(3, Line, [' ']), First, Count) then Continue;
      // An empty new range names the line before the deletion.
      if Count = 0 then
        Include(FChanges[First], gcDeletedAfter)
      else
      begin
        // Pair replacements in order. Surplus new lines are additions.
        for I := 0 to Count - 1 do
          if I < OldCount then Include(FChanges[First + I], gcModified)
          else Include(FChanges[First + I], gcAdded);
        if OldCount > Count then
          Include(FChanges[First + Count - 1], gcDeletedAfter);
      end;
    end;
  finally
    Lines.Free;
  end;
end;

procedure TDiffWorker.Lookup;
var
  Dir, Name, Original, Output, Temp: string;
  I, LineCount: Integer;
  Kind: TGutterChange;
begin
  if (FFileName = '') or (Executable = '') then Exit;
  Dir := ExtractFileDir(ExpandFileName(FFileName));
  Name := ExtractFileName(FFileName);
  LineCount := 0;
  for I := 1 to Length(FBuffer) do
    if FBuffer[I] = #10 then Inc(LineCount);
  if (FBuffer <> '') and (FBuffer[Length(FBuffer)] <> #10) then Inc(LineCount);
  SetLength(FChanges, LineCount + 1);

  if not RunGit(Dir, ['cat-file', 'blob', 'HEAD:./' + Name], '', Original) then
  begin
    // Include staged additions and untracked files, but not paths outside Git.
    if RunGit(Dir, ['--literal-pathspecs', 'ls-files', '-t', '--cached', '--others',
      '--exclude-standard', '--', Name], '', Output) and (Output <> '') then
    begin
      if Output[1] = '?' then Kind := gcUntracked else Kind := gcAdded;
      for I := 1 to LineCount do Include(FChanges[I], Kind);
    end;
    Exit;
  end;
  if Terminated or (Original = FBuffer) then Exit;

  // Only the committed blob goes into a private temporary file. Send edits on stdin.
  Temp := WriteGitTempFile(Original);
  try
    // --no-index returns 1 when differences exist.
    if RunGit(Dir, ['diff', '--no-index', '--no-color', '--no-ext-diff',
      '--no-textconv', '--text', '--ignore-cr-at-eol', '--unified=0',
      '--inter-hunk-context=0', '--', Temp, '-'], FBuffer, Output, 1) then
      ParseDiff(Output);
  finally
    DeleteFile(Temp);
  end;
end;

end.
