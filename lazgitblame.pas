unit LazGitBlame;

{$mode objfpc}{$H+}

interface

// Blocking lookup for a worker thread. LineNumber is one-based.
function BlameLine(const FileName, Buffer: string; LineNumber: Integer): string;

implementation

uses
  Classes, SysUtils, DateUtils, Process;

const
  MissingGit = '// Git is not installed';
  Untracked = '// The author is unknown';
  Uncommitted = '// You. Right now';

function FormatBlame(const Output: string): string;
var
  Lines: TStringList;
  Hash, Author, Summary, Zone, Stamp: string;
  Seconds: Int64;
  Offset: Integer;
begin
  Result := '';
  Lines := TStringList.Create;
  try
    Lines.Text := Output;
    if Lines.Count = 0 then Exit;
    Hash := Copy(Lines[0], 1, Pos(' ', Lines[0]) - 1);
    if (Length(Hash) <> 40) and (Length(Hash) <> 64) then Exit;
    if Hash = StringOfChar('0', Length(Hash)) then Exit(Uncommitted);

    Lines.NameValueSeparator := ' ';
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
  finally
    Lines.Free;
  end;
end;

function BlameLine(const FileName, Buffer: string; LineNumber: Integer): string;
type
  TChunk = array[0..8191] of Byte;
var
  Git: TProcess;
  Exe, Dir, Name, N, Output: string;
  Data: TStringStream;
  Chunk: TChunk;
  Count: Integer;
  LF: Char;
begin
  Result := '';
  if LineNumber < 1 then Exit;
  Exe := FileSearch('git', GetEnvironmentVariable('PATH'), []);
  if Exe = '' then Exit(MissingGit);
  if FileName = '' then Exit(Untracked);
  Dir := ExtractFileDir(ExpandFileName(FileName));
  Name := ExtractFileName(FileName);
  if not RunCommandInDir(Dir, Exe, ['--literal-pathspecs', 'ls-files',
    '--error-unmatch', '--', Name], Output) then Exit(Untracked);

  // A newly staged file has an index entry but no history in HEAD.
  if not RunCommandInDir(Dir, Exe, ['cat-file', '-e', 'HEAD:./' + Name], Output)
    then Exit(Uncommitted);
  N := IntToStr(LineNumber);
  Git := TProcess.Create(nil);
  try
    Git.Executable := Exe;
    Git.CurrentDirectory := Dir;
    Git.Options := [poUsePipes, poStderrToOutput];
    Git.Parameters.AddStrings(['blame', '--line-porcelain', '-L', N + ',' + N,
      '--contents', '-', '--', Name]);
    Git.Execute;
    try
      if Buffer <> '' then Git.Input.WriteBuffer(Buffer[1], Length(Buffer));
      // SynEdit can place the caret on an empty line after the last newline.
      if (Buffer = '') or (Buffer[Length(Buffer)] = #10) then
      begin
        LF := #10;
        Git.Input.WriteBuffer(LF, 1);
      end;
    finally
      Git.CloseInput;
    end;
    Chunk := Default(TChunk);
    Data := TStringStream.Create('');
    try
      repeat
        Count := Git.Output.Read(Chunk, SizeOf(Chunk));
        if Count > 0 then Data.WriteBuffer(Chunk, Count);
      until Count <= 0;
      Git.WaitOnExit;
      if Git.ExitStatus = 0 then Result := FormatBlame(Data.DataString);
    finally
      Data.Free;
    end;
  finally
    Git.Free;
  end;
end;

end.
