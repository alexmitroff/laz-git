unit LazGitBranch;

{$mode objfpc}{$H+}

interface

uses
  Classes, StdCtrls, ExtCtrls, ComCtrls, LazGitWorker;

type
  TBranchWorker = class(TGitWorker)
  private
    FDirectory, FBranch: string;
  protected
    procedure Lookup; override;
  public
    constructor Create(const Directory: string);
    property Branch: string read FBranch;
  end;

  TLazGitBranch = class(TLabel)
  private
    FDirectory: string;
    FTimer: TTimer;
    FWorker: TBranchWorker;
    FBar: TStatusBar;
    procedure BarVisibilityChanged(Sender: TObject);
    procedure CheckResult(Sender: TObject);
    procedure SetBranch(const Value: string);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure UpdateBranch(const FileName: string; Force: Boolean);
  end;

implementation

uses
  SysUtils, Controls, Math, Graphics;

const
  UnknownBranch = '¯\_(ツ)_/¯';

constructor TBranchWorker.Create(const Directory: string);
begin
  inherited Create(True);
  FDirectory := Directory;
  FBranch := UnknownBranch;
end;

procedure TBranchWorker.Lookup;
var
  Exe, Output: string;
begin
  if FDirectory = '' then Exit;
  Exe := FileSearch('git', GetEnvironmentVariable('PATH'), []);
  if Exe = '' then Exit;
  // symbolic-ref also works before the first commit. Detached HEAD has no branch.
  if RunGit(Exe, FDirectory, ['symbolic-ref', '--quiet', '--short', 'HEAD'], '', Output) then
    FBranch := Trim(Output)
  else if RunGit(Exe, FDirectory, ['rev-parse', '--short', 'HEAD'], '', Output) then
    FBranch := Trim(Output);
end;

constructor TLazGitBranch.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FBar := AOwner as TStatusBar;
  Parent := FBar.Parent;
  Visible := FBar.Visible;
  FBar.AddHandlerOnVisibleChanged(@BarVisibilityChanged);
  AutoSize := False;
  ShowAccelChar := False;
  Alignment := taCenter;
  Layout := tlCenter;
  Font.Assign(FBar.Font);
  // Lazarus addresses its built-in panels by index. Reserve space beside panel 0.
  AnchorParallel(akTop, 0, FBar);
  AnchorParallel(akBottom, 0, FBar);
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 50;
  FTimer.OnTimer := @CheckResult;
  SetBranch(UnknownBranch);
end;

destructor TLazGitBranch.Destroy;
begin
  FTimer.Enabled := False;
  if not (csDestroying in FBar.ComponentState) then
  begin
    FBar.RemoveHandlerOnVisibleChanged(@BarVisibilityChanged);
    FBar.BorderSpacing.Left := 0;
  end;
  FWorker.Free;
  inherited Destroy;
end;

procedure TLazGitBranch.BarVisibilityChanged(Sender: TObject);
begin
  Visible := FBar.Visible;
end;

procedure TLazGitBranch.SetBranch(const Value: string);
begin
  Caption := Value;
  Hint := Value;
  ShowHint := True;
  Canvas.Font.Assign(Font);
  Width := Min(Canvas.TextWidth(Value) + Scale96ToFont(16), Scale96ToFont(220));
  FBar.BorderSpacing.Left := Width;
end;

procedure TLazGitBranch.UpdateBranch(const FileName: string; Force: Boolean);
var
  Dir: string;
begin
  Dir := ExtractFileDir(FileName);
  if not Force and (Dir = FDirectory) then Exit;
  if Dir <> FDirectory then SetBranch(UnknownBranch);
  FDirectory := Dir;
  if Assigned(FWorker) then
  begin
    if FWorker.FDirectory <> Dir then FWorker.Terminate;
    Exit;
  end;
  FTimer.Enabled := True;
end;

procedure TLazGitBranch.CheckResult(Sender: TObject);
begin
  if Assigned(FWorker) then
  begin
    if not FWorker.Finished then Exit;
    FWorker.WaitFor;
    if (FWorker.FDirectory = FDirectory) and not FWorker.Terminated then
    begin
      SetBranch(FWorker.Branch);
      FTimer.Enabled := False;
    end;
    FreeAndNil(FWorker);
  end;
  if not FTimer.Enabled then Exit;
  FWorker := TBranchWorker.Create(FDirectory);
  FWorker.Start;
end;

end.
