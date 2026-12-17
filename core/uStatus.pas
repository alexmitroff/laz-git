unit uStatus;

{$mode objfpc}{$H+}

interface

uses
  uWorker;

type
  TFileStatus = record
    Path: string;
    IndexCode, WorkTreeCode: Char;
  end;
  TFileStatuses = array of TFileStatus;

  TStatusWorker = class(TGitWorker)
  private
    FRoot: string;
    FFiles: TFileStatuses;
    FSuccess: Boolean;
  protected
    procedure Lookup; override;
  public
    constructor Create(const Root: string);
    property Files: TFileStatuses read FFiles;
    property Success: Boolean read FSuccess;
  end;

implementation

uses
  StrUtils;

constructor TStatusWorker.Create(const Root: string);
begin
  inherited Create(True);
  FRoot := Root;
end;

procedure TStatusWorker.Lookup;
var
  Output: string;
  Offset, Stop, Count: SizeInt;
  X, Y: Char;
  Conflict: Boolean;
begin
  if not RunGit(FRoot, ['--no-optional-locks', 'status', '--porcelain=v1',
    '-z', '--untracked-files=all'], '', Output) then Exit;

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
    Inc(Count);
    Offset := Stop + 1;
    // With -z the destination comes first, followed by the original path.
    if (X in ['R', 'C']) or (Y in ['R', 'C']) then
    begin
      Stop := PosEx(#0, Output, Offset);
      if Stop = 0 then Exit;
      Offset := Stop + 1;
    end;
  end;
  SetLength(FFiles, Count);
  FSuccess := True;
end;

end.
