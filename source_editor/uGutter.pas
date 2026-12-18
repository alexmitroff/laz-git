unit uGutter;

{$mode objfpc}{$H+}

interface

uses
  Classes, Graphics, ExtCtrls, SynEdit, SynGutterBase, uDiff;

type
  TLazGitGutter = class(TSynGutterPartBase)
  private
    FTimer: TTimer;
    FWorker: TDiffWorker;
    FFileName: string;
    FPending: Boolean;
    FChanges: TGutterChanges;
    procedure SetChanges(const Changes: TGutterChanges);
    procedure UpdateDiff(Sender: TObject);
    procedure SettingsChanged(Sender: TObject; Restore: Boolean);
  protected
    function PreferedWidth: Integer; override;
  public
    constructor Create(AnOwner: TComponent); override;
    destructor Destroy; override;
    class procedure Schedule(Edit: TCustomSynEdit; const FileName: string);
    class procedure SetOverview(Edit: TCustomSynEdit; const Changes: TGutterChanges);
    procedure Paint(Canvas: TCanvas; AClip: TRect; FirstLine, LastLine: Integer); override;
  end;

implementation

uses
  SysUtils, Math, SynGutterChanges, SynGutterLineOverview, uTheme, uSettings, uWorkerResult;

type
  TMarker = (mkNone, mkAdded, mkUntracked, mkModified, mkDeleted);
  TMarkerColors = array[mkAdded..mkDeleted] of TColor;

  TLazGitOverview = class(TSynGutterLineOverviewProvider)
  private
    FChanges: TGutterChanges;
    FPixels: array of TMarker;
  protected
    procedure ReCalc; override;
    procedure Paint(Canvas: TCanvas; AClip: TRect; TopOffset: Integer); override;
  public
    procedure Update(const Changes: TGutterChanges);
  end;

function MarkerColors(Edit: TCustomSynEdit): TMarkerColors;
var
  Native: TSynGutterChanges;
  Saved: TColor;
begin
  Native := TSynGutterChanges(Edit.Gutter.Parts.ByClass[TSynGutterChanges, 0]);
  if Assigned(Native) then Saved := Native.SavedColor else Saved := clNone;
  with GitSettings.Theme do
  begin
    Result[mkAdded] := EditorColor(gcrAdded, Edit.Font.Color, Edit.Color, Saved);
    Result[mkUntracked] := EditorColor(gcrUntracked, Edit.Font.Color, Edit.Color, Saved);
    Result[mkModified] := EditorColor(gcrModified, Edit.Font.Color, Edit.Color);
    Result[mkDeleted] := EditorColor(gcrDeleted, Edit.Font.Color, Edit.Color);
  end;
end;

procedure TLazGitOverview.Update(const Changes: TGutterChanges);
begin
  FChanges := Changes;
  if Height <> GutterPart.Height then Height := GutterPart.Height
  else ReCalc;
  if Height > 0 then InvalidatePixelLines(0, Height - 1);
end;

procedure TLazGitOverview.ReCalc;
var
  Line, Y, First, Last: Integer;
  Marker: TMarker;
begin
  FPixels := nil;
  if (Height <= 0) or (Length(FChanges) = 0) then Exit;
  SetLength(FPixels, Height);
  // When lines share a pixel, deletions take priority over edits, then additions.
  for Line := 0 to Min(High(FChanges), TextBuffer.Count) do
  begin
    if [gcAdded, gcUntracked, gcModified, gcDeletedLine] * FChanges[Line] <> [] then
    begin
      if gcDeletedLine in FChanges[Line] then Marker := mkDeleted
      else if gcAdded in FChanges[Line] then Marker := mkAdded
      else if gcUntracked in FChanges[Line] then Marker := mkUntracked
      else Marker := mkModified;
      First := TextLineToPixel(Line);
      Last := Min(Height - 1, Max(First + 1, TextLineToPixelEnd(Line)));
      for Y := First to Last do
        if FPixels[Y] < Marker then FPixels[Y] := Marker;
    end;
    if gcDeletedAfter in FChanges[Line] then
    begin
      First := TextLineToPixel(Line + 1);
      for Y := Max(0, First - 1) to Min(Height - 1, First + 1) do
        FPixels[Y] := mkDeleted;
    end;
  end;
end;

procedure TLazGitOverview.Paint(Canvas: TCanvas; AClip: TRect; TopOffset: Integer);
var
  First, Y, Stop, Third: Integer;
  SavedColor: TColor;
  Colors: TMarkerColors;
begin
  if (Length(FPixels) = 0) or (SynEdit.Lines.Count <= SynEdit.LinesInWindow) then Exit;
  // Lazarus uses the left third for its yellow and green change markers.
  Third := Round((AClip.Right - AClip.Left) / 3);
  Inc(AClip.Left, Third);
  Dec(AClip.Right, Third);
  Y := Max(0, AClip.Top - TopOffset);
  Stop := Min(Length(FPixels), AClip.Bottom - TopOffset);
  SavedColor := Canvas.Brush.Color;
  Colors := MarkerColors(TCustomSynEdit(SynEdit));
  while Y < Stop do
  begin
    First := Y;
    repeat Inc(Y) until (Y = Stop) or (FPixels[Y] <> FPixels[First]);
    if FPixels[First] = mkNone then Continue;
    Canvas.Brush.Color := Colors[FPixels[First]];
    Canvas.FillRect(Rect(AClip.Left, First + TopOffset, AClip.Right, Y + TopOffset));
  end;
  Canvas.Brush.Color := SavedColor;
end;

procedure TLazGitGutter.SetChanges(const Changes: TGutterChanges);
begin
  FChanges := Changes;
  SynEdit.InvalidateGutter;
  SetOverview(TCustomSynEdit(SynEdit), Changes);
end;

class procedure TLazGitGutter.SetOverview(Edit: TCustomSynEdit; const Changes: TGutterChanges);
var
  Overview: TSynGutterLineOverview;
  Provider: TLazGitOverview;
  I: Integer;
begin
  Overview := Edit.RightGutter.LineOverviewPart;
  if Overview = nil then Exit;
  for I := 0 to Overview.Providers.Count - 1 do
    if Overview.Providers[I] is TLazGitOverview then
    begin
      TLazGitOverview(Overview.Providers[I]).Update(Changes);
      Exit;
    end;
  if Length(Changes) = 0 then Exit;
  Provider := TLazGitOverview.Create(Overview.Providers);
  Provider.Priority := 10;
  Provider.Update(Changes);
end;

constructor TLazGitGutter.Create(AnOwner: TComponent);
begin
  inherited Create(AnOwner);
  MarkupInfo.Background := clNone;
  OnGutterClick := nil;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.OnTimer := @UpdateDiff;
  GitSettings.AddHandlerAfterWrite(@SettingsChanged);
end;

destructor TLazGitGutter.Destroy;
begin
  if Assigned(GitSettings) then GitSettings.RemoveHandlerAfterWrite(@SettingsChanged);
  FTimer.Enabled := False;
  FWorker.Free;
  inherited Destroy;
end;

procedure TLazGitGutter.SettingsChanged(Sender: TObject; Restore: Boolean);
begin
  if Restore then Exit;
  SetChanges(FChanges);
  TCustomSynEdit(SynEdit).Invalidate;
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
  Strip.SetChanges(nil);
  Strip.FFileName := FileName;
  Strip.FPending := True;
  Strip.FTimer.Interval := 300;
  Strip.FTimer.Enabled := True;
end;

procedure TLazGitGutter.UpdateDiff(Sender: TObject);
begin
  if Assigned(FWorker) then
  begin
    if not FWorker.Finished then Exit;
    if AcceptWorkerResult(FWorker) and not FPending then
      SetChanges(FWorker.Changes);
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
end;

procedure TLazGitGutter.Paint(Canvas: TCanvas; AClip: TRect; FirstLine, LastLine: Integer);
var
  Row, Line, TopIndex, Y, H, Inset, Radius: Integer;
  SavedColor: TColor;
  Colors: TMarkerColors;
  SavedStyle: TBrushStyle;

  procedure Triangle(Center: Integer);
  var
    Offset, Span: Integer;
  begin
    Canvas.Brush.Color := Colors[mkDeleted];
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
  Colors := MarkerColors(TCustomSynEdit(SynEdit));
  SavedStyle := Canvas.Brush.Style;
  try
    Canvas.Brush.Style := bsSolid;
    // Display rows include wrapping and exclude folded lines.
    for Row := FirstLine to LastLine do
    begin
      Line := ViewedTextBuffer.DisplayView.ViewToTextIndex(TopIndex + Row) + 1;
      if (Line < 1) or (Line > SynEdit.Lines.Count) then Break;
      Y := AClip.Top + (Row - FirstLine) * H;
      if (Line < Length(FChanges)) and ([gcAdded, gcUntracked, gcModified] * FChanges[Line] <> []) then
      begin
        if gcAdded in FChanges[Line] then Canvas.Brush.Color := Colors[mkAdded]
        else if gcUntracked in FChanges[Line] then Canvas.Brush.Color := Colors[mkUntracked]
        else Canvas.Brush.Color := Colors[mkModified];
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
