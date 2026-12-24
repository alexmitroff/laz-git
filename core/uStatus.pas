unit uStatus;

{$mode objfpc}{$H+}

interface

uses
  uWorker;

type
  TFileStatus = record
    Path, OriginalPath: string;
    IndexCode, WorkTreeCode: Char;
  end;
  TFileStatuses = array of TFileStatus;

  TStatusWorker = class(TGitWorker)
  private
    FFiles: TFileStatuses;
    FSuccess: Boolean;
  protected
    FRoot: string;
    procedure ReadStatus(const UntrackedOption: string);
    procedure Lookup; override;
  public
    constructor Create(const Root: string);
    property Files: TFileStatuses read FFiles;
    property Success: Boolean read FSuccess;
  end;

  TIndexWorker = class(TStatusWorker)
  private
    const
      Writing = 0;
      Refreshing = 1;
      Closing = 2;
  private
    FPhase: LongInt;
    FTargets: TFileStatuses;
    FUnstage: Boolean;
    FIndexUpdated: Boolean;
    FError: string;
    function GetError: string;
  protected
    FVerificationError: string;
    function WriteIndex(out Output: string): Boolean; virtual;
    procedure Lookup; override;
  public
    constructor Create(const Root: string; const Targets: TFileStatuses; Unstage: Boolean);
    procedure FinishWrite;
    property Error: string read GetError;
    property IndexUpdated: Boolean read FIndexUpdated;
  end;

implementation

uses
  StrUtils, SysUtils;

constructor TStatusWorker.Create(const Root: string);
begin
  inherited Create(True);
  FRoot := Root;
end;

procedure TStatusWorker.Lookup;
begin
  ReadStatus('--untracked-files=all');
end;

procedure TStatusWorker.ReadStatus(const UntrackedOption: string);
var
  Output: string;
  Offset, Stop, Count: SizeInt;
  X, Y: Char;
  Conflict: Boolean;
begin
  if not RunGit(FRoot, ['--no-optional-locks', 'status', '--porcelain=v1',
    '-z', UntrackedOption], '', Output) then Exit;

  Offset := 1;
  Count := 0;
  while Offset <= Length(Output) do
  begin
    // NUL-delimited XY records preserve whitespace and non-ASCII paths.
    Stop := PosEx(#0, Output, Offset);
    if Terminated or (Stop < Offset + 4) or (Output[Offset + 2] <> ' ') then Exit;
    X := Output[Offset];
    Y := Output[Offset + 1];
    Conflict := (X = 'U') or (Y = 'U') or ((X = Y) and (X in ['A', 'D']));
    if Count = Length(FFiles) then SetLength(FFiles, Count * 2 + 16);
    with FFiles[Count] do
    begin
      Path := Copy(Output, Offset + 3, Stop - Offset - 3);
      // Conflicts and untracked paths appear only in Changed Files.
      if Conflict or (X = '?') then IndexCode := ' ' else IndexCode := X;
      if Conflict then WorkTreeCode := 'U' else WorkTreeCode := Y;
    end;
    Offset := Stop + 1;
    // With -z the destination comes first, followed by the original path.
    if (X in ['R', 'C']) or (Y in ['R', 'C']) then
    begin
      Stop := PosEx(#0, Output, Offset);
      if Stop = 0 then Exit;
      FFiles[Count].OriginalPath := Copy(Output, Offset, Stop - Offset);
      Offset := Stop + 1;
    end;
    Inc(Count);
  end;
  SetLength(FFiles, Count);
  FSuccess := True;
end;

constructor TIndexWorker.Create(const Root: string; const Targets: TFileStatuses;
  Unstage: Boolean);
begin
  inherited Create(Root);
  FPhase := Writing;
  FTargets := Targets;
  FUnstage := Unstage;
end;

procedure TIndexWorker.FinishWrite;
begin
  // Never interrupt an index write. Only the subsequent status read is disposable.
  if InterlockedExchange(FPhase, Closing) = Refreshing then Terminate;
  WaitFor;
end;

function TIndexWorker.GetError: string;
begin
  Assert(Finished, 'Index outcome read before completion');
  Assert(not FIndexUpdated or (FError = ''), 'Successful index write retained a write error');
  // A failed refresh must not invite a second attempt at a successful write.
  if FError <> '' then Exit(FError);
  Result := FailureMessage;
  if FIndexUpdated and not Success then
  begin
    if Result <> '' then Result := LineEnding + Result;
    Result := 'Git index updated, but the file list could not be refreshed.' + Result;
  end;
  if FVerificationError <> '' then
    Result := Trim('Git index updated, but verification failed: ' + FVerificationError +
      LineEnding + Result);
end;

function TIndexWorker.WriteIndex(out Output: string): Boolean;
var
  Args: TStringArray;
  Item: TFileStatus;
  Count: Integer;
  Code: Char;
begin
  // Never issue a pathless reset: it would unstage the entire repository.
  Output := 'No valid files selected for Git index update.';
  Result := False;
  if Length(FTargets) = 0 then Exit;
  if FUnstage then Args := ['--literal-pathspecs', 'reset', '-q', '--']
  else Args := ['--literal-pathspecs', 'add', '--'];
  Count := Length(Args);
  SetLength(Args, Count + 2 * Length(FTargets));
  for Item in FTargets do
  begin
    if Item.Path = '' then Exit;
    Args[Count] := Item.Path;
    Inc(Count);
    if FUnstage then Code := Item.IndexCode else Code := Item.WorkTreeCode;
    // Only a rename on the selected side changes both paths.
    if Code <> 'R' then Continue;
    if Item.OriginalPath = '' then Exit;
    Args[Count] := Item.OriginalPath;
    Inc(Count);
  end;
  SetLength(Args, Count);
  Result := RunGit(FRoot, Args, '', Output);
end;

procedure TIndexWorker.Lookup;
var
  Output: string;
begin
  if Length(FTargets) = 1 then FError := 'Could not update Git index for ' + FTargets[0].Path
  else FError := 'Could not update Git index for selected files.';
  try
    FIndexUpdated := WriteIndex(Output);
    if FIndexUpdated then FError := ''
    else if Trim(Output) <> '' then FError := Trim(Output);
  except
    on E: Exception do
      if E.Message <> '' then FError := E.Message;
  end;
  if InterlockedCompareExchange(FPhase, Refreshing, Writing) = Writing then
    inherited Lookup;
end;

end.
