unit LazGitBlame;

{$mode objfpc}{$H+}

interface

uses
  Classes;

type
  TBlameSnapshot = record
    FileName, Buffer: string;
    FirstLine, LastLine: Integer;
    Revision: QWord;
  end;

  TBlamePage = array of string;

  TBlameWorker = class(TThread)
  private
    FSnapshot: TBlameSnapshot;
    FPage: TBlamePage;
    function RunGit(const Exe, Dir: string; const Args: array of string;
      const Input: string; out Output: string): Boolean;
    procedure Lookup;
    procedure ParsePage(const Output: string);
  protected
    procedure Execute; override;
  public
    constructor Create(const Snapshot: TBlameSnapshot);
    property Page: TBlamePage read FPage;
    property Revision: QWord read FSnapshot.Revision;
  end;

implementation

uses
  SysUtils, DateUtils, Process, BaseUnix;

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
var
  Signals: TSigSet;
begin
  // An early Git exit must not deliver SIGPIPE to the IDE.
  Signals := Default(TSigSet);
  fpSigAddSet(Signals, SIGPIPE);
  fpSigProcMask(SIG_BLOCK, @Signals, nil);
  try
    Lookup;
  finally
    FSnapshot.Buffer := '';
  end;
  if Terminated then FPage := nil;
end;

function TBlameWorker.RunGit(const Exe, Dir: string; const Args: array of string;
  const Input: string; out Output: string): Boolean;
type
  TChunk = array[0..8191] of Byte;
var
  Git: TProcess;
  Chunk: TChunk;
  Count, Flags: Integer;
  Sent: SizeInt;
  StartTime: QWord;
  Progress: Boolean;
begin
  Result := False;
  Output := '';
  if Terminated then Exit;
  Git := TProcess.Create(nil);
  try
    Git.Executable := Exe;
    Git.CurrentDirectory := Dir;
    Git.Options := [poUsePipes, poStderrToOutput];
    Git.Parameters.AddStrings(Args);
    Git.Execute;
    try
      // Feed stdin and drain output together, even for buffers larger than a pipe.
      Flags := fpFcntl(Git.Input.Handle, F_GETFL);
      if (Flags < 0) or (fpFcntl(Git.Input.Handle, F_SETFL, Flags or O_NONBLOCK) < 0) then
        RaiseLastOSError;
      Sent := 0;
      Chunk := Default(TChunk);
      StartTime := GetTickCount64;
      repeat
        if Terminated then Exit;
        if GetTickCount64 - StartTime > 15000 then
          raise EProcess.Create('Git lookup timed out');
        Progress := False;
        if Sent < Length(Input) then
        begin
          Count := fpWrite(Git.Input.Handle, Input[Sent + 1], Length(Input) - Sent);
          if Count > 0 then
          begin
            Inc(Sent, Count);
            Progress := True;
          end
          else if not (fpGetErrno in [ESysEAGAIN, ESysEINTR]) then Exit;
        end;
        if (Sent = Length(Input)) and Assigned(Git.Input) then Git.CloseInput;
        if Git.Output.NumBytesAvailable > 0 then
        begin
          Count := Git.Output.Read(Chunk, SizeOf(Chunk));
          if Count <= 0 then Exit;
          SetLength(Output, Length(Output) + Count);
          Move(Chunk, Output[Length(Output) - Count + 1], Count);
          Progress := True;
        end;
        if not Progress then
        begin
          if not Git.Running and (Git.Output.NumBytesAvailable = 0) then Break;
          Sleep(5);
        end;
      until False;
      Result := Git.ExitStatus = 0;
    finally
      if Git.Running then Git.Terminate(1);
    end;
  finally
    Git.Free;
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
