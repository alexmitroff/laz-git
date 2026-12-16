unit LazGitGutter;

{$mode objfpc}{$H+}

interface

uses
  Classes, Graphics, ExtCtrls, SynEdit, SynGutterBase, LazGitDiff;

type
  TLazGitGutter = class(TSynGutterPartBase)
  private
    FTimer: TTimer;
    FWorker: TDiffWorker;
    FFileName: string;
    FPending: Boolean;
    FChanges: TGutterChanges;
    procedure UpdateDiff(Sender: TObject);
  protected
    function PreferedWidth: Integer; override;
  public
    constructor Create(AnOwner: TComponent); override;
    destructor Destroy; override;
    class procedure Schedule(Edit: TCustomSynEdit; const FileName: string);
    procedure Paint(Canvas: TCanvas; AClip: TRect; FirstLine, LastLine: Integer); override;
  end;

implementation

uses
  SysUtils, Math, SynGutterChanges;

constructor TLazGitGutter.Create(AnOwner: TComponent);
begin
  inherited Create(AnOwner);
  MarkupInfo.Background := clNone;
  OnGutterClick := nil;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.OnTimer := @UpdateDiff;
end;

destructor TLazGitGutter.Destroy;
begin
  FTimer.Enabled := False;
  FWorker.Free;
  inherited Destroy;
end;

function TLazGitGutter.PreferedWidth: Integer;
begin
  Result := 8;
end;

class procedure TLazGitGutter.Schedule(Edit: TCustomSynEdit; const FileName: string);
var
  Strip: TLazGitGutter;
  Native: TSynGutterPartBase;
begin
  Strip := TLazGitGutter(Edit.Gutter.Parts.ByClass[TLazGitGutter, 0]);
  if Strip = nil then
  begin
    Strip := TLazGitGutter.Create(Edit.Gutter.Parts);
    Native := Edit.Gutter.Parts.ByClass[TSynGutterChanges, 0];
    if Assigned(Native) then Strip.Index := Native.Index + 1;
  end;
  Strip.FTimer.Enabled := False;
  if Assigned(Strip.FWorker) then Strip.FWorker.Terminate;
  Strip.FChanges := nil;
  Strip.FFileName := FileName;
  Strip.FPending := True;
  Strip.FTimer.Interval := 300;
  Strip.FTimer.Enabled := True;
  Edit.InvalidateGutter;
end;

procedure TLazGitGutter.UpdateDiff(Sender: TObject);
begin
  if Assigned(FWorker) then
  begin
    if not FWorker.Finished then Exit;
    FWorker.WaitFor;
    if not FPending and not Assigned(FWorker.FatalException) then
      FChanges := FWorker.Changes;
    FreeAndNil(FWorker);
  end;
  if FPending then
  begin
    FPending := False;
    FWorker := TDiffWorker.Create(FFileName, TCustomSynEdit(SynEdit).Text);
    FWorker.Start;
    FTimer.Interval := 25;
    Exit;
  end;
  FTimer.Enabled := False;
  SynEdit.InvalidateGutter;
end;

procedure TLazGitGutter.Paint(Canvas: TCanvas; AClip: TRect; FirstLine, LastLine: Integer);
var
  Row, Line, TopIndex, Y, H, Inset, Radius: Integer;
  SavedColor: TColor;
  SavedStyle: TBrushStyle;

  procedure Triangle(Center: Integer);
  var
    Offset, Span: Integer;
  begin
    Canvas.Brush.Color := RGBToColor(232, 69, 69);
    for Offset := -Radius to Radius do
    begin
      Span := Width - Abs(Offset) * Width div (Radius + 1);
      Canvas.FillRect(Rect(AClip.Left, Center + Offset, AClip.Left + Span, Center + Offset + 1));
    end;
  end;

begin
  if (Length(FChanges) = 0) or (Width < 1) then Exit;
  H := SynEdit.LineHeight;
  TopIndex := GutterArea.TextArea.TopLine - 1;
  Inset := Width div 4;
  Radius := Min(Width div 2, H div 3);
  SavedColor := Canvas.Brush.Color;
  SavedStyle := Canvas.Brush.Style;
  try
    Canvas.Brush.Style := bsSolid;
    // Display rows include wrapping and exclude folded lines.
    for Row := FirstLine to LastLine do
    begin
      Line := ViewedTextBuffer.DisplayView.ViewToTextIndex(TopIndex + Row) + 1;
      if (Line < 1) or (Line > SynEdit.Lines.Count) then Break;
      Y := AClip.Top + (Row - FirstLine) * H;
      if (Line < Length(FChanges)) and (gcAddedOrModified in FChanges[Line]) then
      begin
        Canvas.Brush.Color := RGBToColor(48, 142, 238);
        Canvas.FillRect(Rect(AClip.Left + Inset, Y, AClip.Left + Width - Inset, Y + H));
      end;
      if (Line <= Length(FChanges)) and (gcDeletedAfter in FChanges[Line - 1]) and
         (ViewedTextBuffer.DisplayView.TextToViewIndex(Line - 1).Top = TopIndex + Row) then
        Triangle(Max(Y, GutterArea.TextArea.TextBounds.Top + Radius));
      // A partial repaint may stop just above the deletion boundary.
      if ((Line = SynEdit.Lines.Count) or (Row = LastLine)) and (Line < Length(FChanges)) and
         (gcDeletedAfter in FChanges[Line]) and
         (ViewedTextBuffer.DisplayView.TextToViewIndex(Line - 1).Bottom = TopIndex + Row) then
        Triangle(Y + H);
    end;
  finally
    Canvas.Brush.Color := SavedColor;
    Canvas.Brush.Style := SavedStyle;
  end;
end;

end.
