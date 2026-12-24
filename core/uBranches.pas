unit uBranches;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uWorker, uStatus;

type
  TBranchesWorker = class(TGitWorker)
  private
    FRoot, FCurrentBranch, FDefaultBranch: string;
    FBranches: TStringArray;
  protected
    procedure Lookup; override;
  public
    constructor Create(const Root: string);
    property Branches: TStringArray read FBranches;
    property CurrentBranch: string read FCurrentBranch;
    property DefaultBranch: string read FDefaultBranch;
  end;

  TBranchNameWorker = class(TGitWorker)
  private
    FRoot, FName: string;
    FValid: Boolean;
  protected
    procedure Lookup; override;
  public
    constructor Create(const Root, BranchName: string);
    property BranchName: string read FName;
    property Valid: Boolean read FValid;
  end;

  TBranchCheckWorker = class(TStatusWorker)
  private
    FConflict: string;
  protected
    procedure Lookup; override;
  public
    property Root: string read FRoot;
    property Conflict: string read FConflict;
  end;

  TBranchSwitchWorker = class(TGitWorker)
  private
    FRoot, FTarget, FSource: string;
    FSwitched: Boolean;
  protected
    procedure Lookup; override;
  public
    constructor Create(const Root, Target, Source: string);
    property Switched: Boolean read FSwitched;
  end;

implementation

uses
  StrUtils;

constructor TBranchesWorker.Create(const Root: string);
begin
  inherited Create(True);
  FRoot := Root;
end;

procedure TBranchesWorker.Lookup;
const
  Heads = 'refs/heads/';
  Origin = 'refs/remotes/origin/';
var
  Output, Line, Ref, Target, Preferred: string;
  Count, Separator: SizeInt;
begin
  // Full refs keep branch names unambiguous even when a tag has the same name.
  if not RunGit(FRoot, ['for-each-ref', '--sort=refname', '--format=%(HEAD)%(refname)%09%(symref)',
    Heads, Origin + 'HEAD'], '', Output) then
    raise EInOutError.Create('Cannot list local branches: ' + Trim(Output));

  Count := 0;
  Preferred := '';
  // Git ref names cannot contain tabs or line breaks.
  for Line in Output.Split([#10], TStringSplitOptions.ExcludeEmpty) do
  begin
    if Terminated then Exit;
    Separator := Pos(#9, Line);
    if (Separator < 3) or not (Line[1] in [' ', '*']) then
      raise EConvertError.Create('Invalid Git branch record');
    Ref := Copy(Line, 2, Separator - 2);
    if Ref = Origin + 'HEAD' then
    begin
      Target := Copy(Line, Separator + 1, MaxInt);
      if Target.StartsWith(Origin) then Preferred := Copy(Target, Length(Origin) + 1, MaxInt);
    end
    else if Ref.StartsWith(Heads) then
    begin
      if Count = Length(FBranches) then SetLength(FBranches, Count * 2 + 16);
      FBranches[Count] := Copy(Ref, Length(Heads) + 1, MaxInt);
      if Line[1] = '*' then FCurrentBranch := FBranches[Count];
      Inc(Count);
    end;
  end;
  SetLength(FBranches, Count);
  if Count = 0 then Exit;
  if IndexStr(Preferred, FBranches) >= 0 then FDefaultBranch := Preferred
  else if IndexStr('main', FBranches) >= 0 then FDefaultBranch := 'main'
  else if IndexStr('master', FBranches) >= 0 then FDefaultBranch := 'master'
  else FDefaultBranch := FBranches[0];
end;

constructor TBranchNameWorker.Create(const Root, BranchName: string);
begin
  inherited Create(True);
  FRoot := Root;
  FName := BranchName;
end;

procedure TBranchNameWorker.Lookup;
var
  Output: string;
begin
  // --branch can expand previous-checkout shorthand. Only accept literal names.
  FValid := RunGit(FRoot, ['check-ref-format', '--branch', FName], '', Output)
    and (Output = FName + #10);
end;

procedure TBranchCheckWorker.Lookup;
var
  Item: TFileStatus;
begin
  // One record per tracked path, even when both the index and worktree changed.
  ReadStatus('--untracked-files=no');
  if not Success then Exit;
  for Item in Files do
    if Item.WorkTreeCode = 'U' then
    begin
      FConflict := Item.Path;
      Exit;
    end;
end;

constructor TBranchSwitchWorker.Create(const Root, Target, Source: string);
begin
  inherited Create(True);
  FRoot := Root;
  FTarget := Target;
  FSource := Source;
end;

procedure TBranchSwitchWorker.Lookup;
var
  Args: TStringArray;
  Output, Head: string;
begin
  // A local branch may have disappeared since the menu opened. Never guess a remote.
  Args := ['switch', '--no-guess', '--no-overwrite-ignore', '--no-recurse-submodules'];
  if FSource = '' then Args := Concat(Args, ['--', FTarget])
  else Args := Concat(Args, ['-c', FTarget, '--', 'refs/heads/' + FSource]);
  FSwitched := RunGit(FRoot, Args, '', Output);
  if not FSwitched then
  begin
    // A post-checkout hook can fail after Git has already changed branches.
    FSwitched := RunGit(FRoot, ['symbolic-ref', '--quiet', 'HEAD'], '', Head)
      and (Head = 'refs/heads/' + FTarget + #10);
    if Trim(Output) = '' then Output := 'Could not switch to "' + FTarget + '".';
    raise EInOutError.Create(Trim(Output));
  end;
end;

end.
