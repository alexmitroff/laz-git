unit LazGitBlame;

{$mode objfpc}{$H+}

interface

uses
  Classes, LazGitWorker;

type
  TBlameSnapshot = record
    FileName, Buffer: string;
    FirstLine, LastLine: Integer;
    Revision: QWord;
  end;

  TBlamePage = array of string;

  TBlameWorker = class(TGitWorker)
  private
    FSnapshot: TBlameSnapshot;
    FPage: TBlamePage;
    procedure ParsePage(const Output: string);
  protected
    procedure Lookup; override;
    procedure Execute; override;
  public
    constructor Create(const Snapshot: TBlameSnapshot);
    property Page: TBlamePage read FPage;
    property Revision: QWord read FSnapshot.Revision;
  end;

implementation

uses
  SysUtils, DateUtils;

const
  MissingGit = '// Git is not installed';
  Untracked = '// The author is unknown';
  Uncommitted = '// You. Right now';

function FormatBlame(Lines: TStringList): string;
var
  Hash, Author, Summary, Zone, Stamp: string;
  Seconds: Int64;
  Offset: Integer;
begin
  Result := '';
  if Lines.Count = 0 then Exit;
  Hash := Copy(Lines[0], 1, Pos(' ', Lines[0]) - 1);
  if (Length(Hash) <> 40) and (Length(Hash) <> 64) then Exit;
  if Hash = StringOfChar('0', Length(Hash)) then Exit(Uncommitted);

  Author := Lines.Values['author'];
  Summary := Lines.Values['summary'];
  Zone := Lines.Values['author-tz'];
  if (Author = '') or (Length(Zone) <> 5) or
     not TryStrToInt64(Lines.Values['author-time'], Seconds) then Exit;

  // Show the calendar date in the author's time zone.
  Offset := StrToIntDef(Copy(Zone, 2, 2), 0) * 60 +
            StrToIntDef(Copy(Zone, 4, 2), 0);
  if Zone[1] = '-' then Offset := -Offset;
  Stamp := FormatDateTime('yyyy-mm-dd', IncMinute(UnixToDateTime(Seconds), Offset));
  Result := '// ' + Author + ' · ' + Stamp + ' · ' + Copy(Hash, 1, 7) +
            ' · ' + Summary;
end;

procedure TBlameWorker.ParsePage(const Output: string);
var
  Lines, Metadata: TStringList;
  Line: string;
  Index: Integer;
begin
  Lines := TStringList.Create;
  Metadata := TStringList.Create;
  try
    Lines.Text := Output;
    Metadata.NameValueSeparator := ' ';
    Index := 0;
    // --line-porcelain emits one block per line, ending with tab-prefixed text.
    for Line in Lines do
    begin
      if Terminated then Exit;
      if (Line <> '') and (Line[1] = #9) then
      begin
        FPage[Index] := FormatBlame(Metadata);
        Inc(Index);
        if Index = Length(FPage) then Break;
        Metadata.Clear;
      end
      else
        Metadata.Add(Line);
    end;
  finally
    Metadata.Free;
    Lines.Free;
  end;
end;

constructor TBlameWorker.Create(const Snapshot: TBlameSnapshot);
begin
  inherited Create(True);
  FSnapshot := Snapshot;
end;

procedure TBlameWorker.Execute;
begin
  try
    inherited Execute;
  finally
    FSnapshot.Buffer := '';
  end;
  if Terminated then FPage := nil;
end;

function FileUsesCRLF(const FileName: string): Boolean;
var
  Handle: THandle;
  Sample: string;
  Count, LF: Integer;
  PreviousCR: Boolean;
begin
  Result := False;
  Handle := FileOpen(FileName, fmOpenRead or fmShareDenyNone);
  if Handle = THandle(-1) then Exit;
  try
    PreviousCR := False;
    Sample := StringOfChar(#0, 4096);
    repeat
      Count := FileRead(Handle, Sample[1], Length(Sample));
      if Count <= 0 then Exit;
      SetLength(Sample, Count);
      LF := Pos(#10, Sample);
      if LF = 1 then Exit(PreviousCR);
      if LF > 1 then Exit(Sample[LF - 1] = #13);
      PreviousCR := Sample[Count] = #13;
    until False;
  finally
    FileClose(Handle);
  end;
end;

procedure TBlameWorker.Lookup;
var
  Exe, Dir, Name, LineRange, Output, Fallback: string;
  I: Integer;
begin
  if (FSnapshot.FirstLine < 1) or (FSnapshot.LastLine < FSnapshot.FirstLine) then Exit;
  SetLength(FPage, FSnapshot.LastLine - FSnapshot.FirstLine + 1);
  Exe := FileSearch('git', GetEnvironmentVariable('PATH'), []);
  if Exe = '' then Fallback := MissingGit
  else if FSnapshot.FileName = '' then Fallback := Untracked
  else
  begin
    Dir := ExtractFileDir(ExpandFileName(FSnapshot.FileName));
    Name := ExtractFileName(FSnapshot.FileName);
    LineRange := IntToStr(FSnapshot.FirstLine) + ',' + IntToStr(FSnapshot.LastLine);
    // SynEdit can place the caret on an empty line after the last newline.
    if (FSnapshot.Buffer = '') or (FSnapshot.Buffer[Length(FSnapshot.Buffer)] = #10) then
      FSnapshot.Buffer := FSnapshot.Buffer + #10;
    // SynEdit can normalize CRLF to LF. Git compares the line endings too.
    if FileUsesCRLF(FSnapshot.FileName) then
      FSnapshot.Buffer := AdjustLineBreaks(FSnapshot.Buffer, tlbsCRLF);
    if RunGit(Exe, Dir, ['blame', '--line-porcelain', '-L', LineRange,
      '--contents', '-', '--', Name], FSnapshot.Buffer, Output) then
    begin
      ParsePage(Output);
      Exit;
    end;
    // Only probe the index and HEAD when blame failed.
    if not RunGit(Exe, Dir, ['--literal-pathspecs', 'ls-files',
      '--error-unmatch', '--', Name], '', Output) then Fallback := Untracked
    else if not RunGit(Exe, Dir, ['cat-file', '-e', 'HEAD:./' + Name], '', Output)
      then Fallback := Uncommitted
    else Exit;
  end;
  for I := 0 to High(FPage) do FPage[I] := Fallback;
end;

end.
