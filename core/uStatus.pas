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

  TDiscardWorker = class(TGitWorker)
  private
    FRoot, FSnapshot: string;
    FTargets: TFileStatuses;
    FWriting: Boolean;
    function MatchesTargets(const Data: string): Boolean;
  protected
    procedure Lookup; override;
  public
    constructor Create(const Root: string; const Targets: TFileStatuses);
    constructor CreateConfirmed(Check: TDiscardWorker);
    property Targets: TFileStatuses read FTargets;
    property Writing: Boolean read FWriting;
  end;

  TStatusWorker = class(TGitWorker)
  private
    FFiles: TFileStatuses;
    FSuccess: Boolean;
  protected
    FRoot: string;
    function OnBranch(const Branch: string): Boolean;
    function StagedSnapshot: string;
    procedure CheckUndoState(const Branch: string);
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
    FVerificationError, FUpdatedText: string;
    function WriteIndex(out Output: string): Boolean; virtual;
    procedure Lookup; override;
  public
    constructor Create(const Root: string; const Targets: TFileStatuses; Unstage: Boolean);
    procedure FinishWrite;
    property Error: string read GetError;
    property IndexUpdated: Boolean read FIndexUpdated;
  end;

  TCommitTemplateWorker = class(TStatusWorker)
  private
    FBranch, FSnapshot, FTemplate: string;
  protected
    procedure Lookup; override;
  public
    constructor Create(const Root, Branch: string);
    property Branch: string read FBranch;
    property Snapshot: string read FSnapshot;
    property Template: string read FTemplate;
  end;

  TCommitWorker = class(TIndexWorker)
  private
    FBranch, FMessage, FSnapshot: string;
  protected
    function WriteIndex(out Output: string): Boolean; override;
  public
    constructor Create(const Root, Branch, MessageText: string; const Snapshot: string = '');
    property MessageText: string read FMessage;
  end;

  TUndoCheckWorker = class(TStatusWorker)
  private
    FBranch, FHead, FParent, FMessage: string;
  protected
    procedure Lookup; override;
  public
    constructor Create(const Root, Branch: string);
    property Branch: string read FBranch;
    property Head: string read FHead;
    property MessageText: string read FMessage;
  end;

  TUndoWorker = class(TIndexWorker)
  private
    FBranch, FHead, FParent, FMessage: string;
  protected
    function WriteIndex(out Output: string): Boolean; override;
  public
    constructor Create(Check: TUndoCheckWorker);
    property MessageText: string read FMessage;
  end;

implementation

uses
  Classes, StrUtils, SysUtils;

constructor TDiscardWorker.Create(const Root: string; const Targets: TFileStatuses);
begin
  inherited Create(True);
  FRoot := Root;
  FTargets := Targets;
end;

constructor TDiscardWorker.CreateConfirmed(Check: TDiscardWorker);
begin
  Create(Check.FRoot, Check.Targets);
  FSnapshot := Check.FSnapshot;
  FWriting := True;
end;

function UnobstructedPath(const Root, Path: string; Deleted: Boolean): Boolean;
var
  Name, Parent: string;
begin
  Result := False;
  Name := IncludeTrailingPathDelimiter(Root) + Path;
  if DirectoryExists(Name) or (Deleted and FileExists(Name, False)) then Exit;
  // Restoring a deletion must never replace a new file or symlink in a parent directory.
  while Length(Name) > Length(Root) do
  begin
    Parent := ExtractFileDir(Name);
    if Parent = Root then Exit(True);
    if (Name = Parent) or FileExists(Parent, False) then Exit;
    Name := Parent;
  end;
end;

function TDiscardWorker.MatchesTargets(const Data: string): Boolean;
var
  Expected: TStringList;
  Item: TFileStatus;
  Offset, Stop, I: SizeInt;
  Path: string;
  Code: Char;
begin
  Result := False;
  Expected := TStringList.Create;
  try
    Expected.CaseSensitive := True;
    Expected.Sorted := True;
    for Item in FTargets do
    begin
      if not (Item.WorkTreeCode in ['M', 'D']) or (Item.Path = '') then Exit;
      Expected.Add(Item.WorkTreeCode + Item.Path);
    end;
    // The raw prefix contains mode, object IDs, status, NUL, literal path, NUL.
    Offset := 1;
    while (Offset <= Length(Data)) and (Data[Offset] = ':') do
    begin
      if Copy(Data, Offset, 4) <> ':100' then Exit;
      Stop := PosEx(#0, Data, Offset);
      if Stop <= Offset then Exit;
      Code := Data[Stop - 1];
      Offset := Stop + 1;
      Stop := PosEx(#0, Data, Offset);
      if Stop <= Offset then Exit;
      Path := Copy(Data, Offset, Stop - Offset);
      I := Expected.IndexOf(Code + Path);
      if (I < 0) or (Expected[I] <> Code + Path) then Exit;
      Expected.Delete(I);
      if not UnobstructedPath(FRoot, Path, Code = 'D') then Exit;
      Offset := Stop + 1;
    end;
    Result := (Expected.Count = 0) and (Offset < Length(Data)) and (Data[Offset] = #0);
  finally
    Expected.Free;
  end;
end;

procedure TDiscardWorker.Lookup;
var
  Args: TStringArray;
  Data: string;
  I, First: Integer;
begin
  if Length(FTargets) = 0 then raise EInOutError.Create('No files selected for discard.');
  // Capture both exact paths and content before confirmation, including binary changes.
  Args := ['--no-optional-locks', '--literal-pathspecs', 'diff', '--raw', '-z', '--patch',
    '--binary', '--no-color', '--no-ext-diff', '--no-textconv', '--no-renames',
    '--ignore-submodules=all', '--'];
  First := Length(Args);
  SetLength(Args, First + Length(FTargets));
  for I := 0 to High(FTargets) do Args[First + I] := FTargets[I].Path;
  if not RunGit(FRoot, Args, '', Data) then
    raise EInOutError.Create('Could not check changes before discard. ' + Trim(Data));
  if not MatchesTargets(Data) or (FWriting and ((FSnapshot = '') or (Data <> FSnapshot))) then
    raise EInOutError.Create('Files changed or cannot be restored safely. Refresh and review the changes.');
  if not FWriting then
  begin
    FSnapshot := Data;
    Exit;
  end;
  Args := Concat(['--literal-pathspecs', 'restore', '--worktree', '--no-recurse-submodules',
    '--'], Copy(Args, First, Length(FTargets)));
  if not RunGit(FRoot, Args, '', Data) then
    raise EInOutError.Create('Could not discard changes. ' + Trim(Data));
end;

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
  FUpdatedText := 'Git index updated';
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
    Result := FUpdatedText + ', but the file list could not be refreshed.' + Result;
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

function TStatusWorker.StagedSnapshot: string;
var
  Head, Changes: string;
begin
  // An unborn branch has no HEAD. Raw diff records include modes and full blob IDs.
  if not RunGit(FRoot, ['rev-parse', '--verify', '--quiet', 'HEAD'], '', Head) then Head := '';
  if not RunGit(FRoot, ['diff', '--cached', '--raw', '--no-abbrev', '--no-renames',
    '--no-ext-diff', '-z', '--'], '', Changes) then
    raise EInOutError.Create('Cannot read staged changes. ' + Trim(Changes));
  if Changes = '' then raise EInOutError.Create('No staged changes to commit.');
  Result := Head + #0 + Changes;
end;

constructor TCommitTemplateWorker.Create(const Root, Branch: string);
begin
  inherited Create(Root);
  FBranch := Branch;
end;

procedure TCommitTemplateWorker.Lookup;
var
  Data: string;
begin
  if not OnBranch(FBranch) then raise EInOutError.Create('Refresh the current branch before committing.');
  FSnapshot := StagedSnapshot;
  if not RunGit(FRoot, ['--no-optional-locks', '-c', 'color.ui=false', 'status', '--long'], '', Data) then
    raise EInOutError.Create('Cannot prepare the commit message. ' + Trim(Data));
  FTemplate := LineEnding + LineEnding +
    '# Enter the commit message above. Close this tab to commit.' + LineEnding +
    '# Lines starting with # are ignored. An empty message cancels the commit.' + LineEnding +
    '#' + LineEnding + '# ' + StringReplace(TrimRight(AdjustLineBreaks(Data)), LineEnding,
      LineEnding + '# ', [rfReplaceAll]);
end;

constructor TCommitWorker.Create(const Root, Branch, MessageText: string; const Snapshot: string);
begin
  inherited Create(Root, nil, False);
  FUpdatedText := 'Commit created';
  FBranch := Branch;
  FMessage := MessageText;
  FSnapshot := Snapshot;
end;

function TStatusWorker.OnBranch(const Branch: string): Boolean;
var
  Data: string;
begin
  Result := RunGit(FRoot, ['rev-parse', '--show-toplevel'], '', Data) and
    (Data = FRoot + #10) and RunGit(FRoot, ['symbolic-ref', '--quiet', 'HEAD'], '', Data)
    and (Data = 'refs/heads/' + Branch + #10);
end;

function TCommitWorker.WriteIndex(out Output: string): Boolean;
var
  Data: string;
begin
  Result := False;
  Output := 'Enter a commit message.';
  if Trim(FMessage) = '' then Exit;
  Output := 'Repository or branch changed. Refresh before committing.';
  if not OnBranch(FBranch) then Exit;
  if FSnapshot <> '' then
  begin
    Output := 'HEAD or the index changed while editing. Review staged files before committing again.';
    if StagedSnapshot <> FSnapshot then Exit;
  end
  // The displayed list can be stale. Exit code 1 means the index differs from HEAD.
  else if not RunGit(FRoot, ['diff', '--cached', '--quiet', '--no-ext-diff', '--'], '', Data, 1) then
  begin
    Output := Trim(Data);
    if Output = '' then Output := 'No staged changes to commit.';
    Exit;
  end;
  // No paths or -a: commit exactly the index, including staged edits from unsaved buffers.
  Result := RunGit(FRoot, ['commit', '--file=-'], FMessage, Output);
  if not Result and (Trim(Output) = '') then Output := 'Git could not create the commit.';
end;

procedure TStatusWorker.CheckUndoState(const Branch: string);
const
  Markers: array[0..6] of string = ('MERGE_HEAD', 'CHERRY_PICK_HEAD', 'REVERT_HEAD',
    'rebase-apply', 'rebase-merge', 'sequencer', 'BISECT_START');
var
  Dir, Marker, Data: string;
begin
  if not OnBranch(Branch) then
    raise EInOutError.Create('Undo requires the selected local branch to be checked out.');
  if not RunGit(FRoot, ['rev-parse', '--absolute-git-dir'], '', Dir) or (Length(Dir) < 2) then
    raise EInOutError.Create('Cannot check repository state.');
  SetLength(Dir, Length(Dir) - 1);
  for Marker in Markers do
    if FileGetAttr(IncludeTrailingPathDelimiter(Dir) + Marker) <> -1 then
      raise EInOutError.Create('Finish the current Git operation before undoing a commit.');
  if not RunGit(FRoot, ['ls-files', '--unmerged', '-z'], '', Data) or (Data <> '') then
    raise EInOutError.Create('Cannot verify that the index is free of conflicts.');
end;

constructor TUndoCheckWorker.Create(const Root, Branch: string);
begin
  inherited Create(Root);
  FBranch := Branch;
end;

procedure TUndoCheckWorker.Lookup;
var
  Data: string;
  First, Last: SizeInt;
begin
  CheckUndoState(FBranch);
  if not RunGit(FRoot, ['--no-replace-objects', 'log', '-1', '--no-show-signature',
    '--format=format:%H%x00%P%x00%B', 'HEAD', '--'], '', Data) then
    raise EInOutError.Create('No commit available to undo. ' + Trim(Data));
  First := Pos(#0, Data);
  Last := PosEx(#0, Data, First + 1);
  if (First < 2) or (Last <= First) then raise EInOutError.Create('Cannot read the last commit.');
  FHead := Copy(Data, 1, First - 1);
  FParent := Copy(Data, First + 1, Last - First - 1);
  if FParent = '' then raise EInOutError.Create('Cannot undo a commit without an available parent.');
  if Pos(' ', FParent) > 0 then raise EInOutError.Create('Undo is unavailable for merge commits.');
  FMessage := TrimRight(Copy(Data, Last + 1, MaxInt));
end;

constructor TUndoWorker.Create(Check: TUndoCheckWorker);
begin
  inherited Create(Check.FRoot, nil, False);
  FUpdatedText := 'Commit undone';
  FBranch := Check.FBranch;
  FHead := Check.FHead;
  FParent := Check.FParent;
  FMessage := Check.FMessage;
end;

function TUndoWorker.WriteIndex(out Output: string): Boolean;
begin
  Output := 'Cannot verify the commit and its parent.';
  if (FHead = '') or (Length(FParent) <> Length(FHead)) then Exit(False);
  CheckUndoState(FBranch);
  // Move only the confirmed ref, atomically rejecting a changed tip. Never rewrite the index.
  Result := RunGit(FRoot, ['update-ref', '--no-deref', '-m', 'LazGit: undo last commit',
    'refs/heads/' + FBranch, FParent, FHead], '', Output);
  if not Result and (Trim(Output) = '') then Output := 'Could not undo the last commit.';
end;

end.
