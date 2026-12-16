unit LazGitOverlay;

{$mode objfpc}{$H+}

interface

uses
  Classes, SynEdit, SynEditTypes;

type
  TLazGitOverlay = class(TComponent)
  private
    FEdit: TCustomSynEdit;
    FLine: Integer;
    FText: string;
    procedure Paint(Sender: TObject; EventType: TSynPaintEvent; const Clip: TRect);
  protected
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    destructor Destroy; override;
    procedure Show(Edit: TCustomSynEdit; Line: Integer; const Text: string);
    procedure Clear;
  end;

implementation

uses
  Graphics, LCLIntf, Types;

function MutedColor(Foreground, Background: TColor): TColor;
begin
  Foreground := ColorToRGB(Foreground);
  Background := ColorToRGB(Background);
  Result := RGBToColor(
    (Red(Foreground) + Red(Background)) div 2,
    (Green(Foreground) + Green(Background)) div 2,
    (Blue(Foreground) + Blue(Background)) div 2);
end;

destructor TLazGitOverlay.Destroy;
begin
  Clear;
  inherited Destroy;
end;

procedure TLazGitOverlay.Notification(AComponent: TComponent; Operation: TOperation);
begin
  if (Operation = opRemove) and (AComponent = FEdit) then FEdit := nil;
  inherited Notification(AComponent, Operation);
end;

procedure TLazGitOverlay.Clear;
begin
  if not Assigned(FEdit) then Exit;
  FEdit.UnregisterPaintEventHandler(@Paint);
  FEdit.RemoveFreeNotification(Self);
  FEdit.InvalidateLine(FLine);
  FEdit := nil;
  FText := '';
end;

procedure TLazGitOverlay.Show(Edit: TCustomSynEdit; Line: Integer; const Text: string);
begin
  if (Edit = FEdit) and (Line = FLine) and (Text = FText) then Exit;
  if (Edit <> FEdit) or (Text = '') then Clear;
  if (Edit = nil) or (Text = '') then Exit;
  if FEdit = nil then
  begin
    FEdit := Edit;
    FEdit.FreeNotification(Self);
    FEdit.RegisterPaintEventHandler(@Paint, [peAfterPaint]);
  end
  else if FLine <> Line then
    FEdit.InvalidateLine(FLine);
  FLine := Line;
  FText := Text;
  FEdit.InvalidateLine(FLine);
end;

procedure TLazGitOverlay.Paint(Sender: TObject; EventType: TSynPaintEvent;
  const Clip: TRect);
var
  Pos, Origin: TPoint;
  Bounds, Visible: TRect;
  Canvas: TCanvas;
  SavedFont: TFont;
  SavedStyle: TBrushStyle;
begin
  if (Sender <> FEdit) or (EventType <> peAfterPaint) or
     (FEdit.CaretY <> FLine) or (FLine < 1) or (FLine > FEdit.Lines.Count) then Exit;

  // SynEdit maps UTF-8 byte positions through tabs, folding and scrolling.
  Pos := FEdit.LogicalToPhysicalPos(Point(Length(FEdit.Lines[FLine - 1]) + 1, FLine));
  Pos := FEdit.RowColumnToPixels(Pos);
  Inc(Pos.X, 3 * FEdit.CharWidth);
  Origin := FEdit.ScreenXYToPixels(Point(FEdit.LeftChar, 1));
  Bounds := Rect(Origin.X, Pos.Y, Origin.X + FEdit.CharsInWindow * FEdit.CharWidth,
    Pos.Y + FEdit.LineHeight);
  if (Pos.X >= Bounds.Right) or not IntersectRect(Visible, Bounds, Clip) then Exit;

  Canvas := FEdit.Canvas;
  SavedFont := TFont.Create;
  SavedFont.Assign(Canvas.Font);
  SavedStyle := Canvas.Brush.Style;
  Canvas.SaveHandleState;
  try
    IntersectClipRect(Canvas.Handle, Visible.Left, Visible.Top, Visible.Right, Visible.Bottom);
    Canvas.Font.Assign(FEdit.Font);
    Canvas.Font.Color := MutedColor(FEdit.Font.Color, FEdit.Color);
    Canvas.Brush.Style := bsClear;
    Inc(Pos.Y, (FEdit.LineHeight - Canvas.TextHeight('Mg')) div 2);
    Canvas.TextOut(Pos.X, Pos.Y, FText);
  finally
    Canvas.Font.Assign(SavedFont);
    Canvas.Brush.Style := SavedStyle;
    Canvas.RestoreHandleState;
    SavedFont.Free;
  end;
end;

end.
