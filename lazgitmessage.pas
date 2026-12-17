unit LazGitMessage;

{$mode objfpc}{$H+}

interface

uses
  Classes, Controls, StdCtrls;

type
  TLazGitMessage = class(TMemo)
  private
    FResizeQueued: Boolean;
    procedure QueueResize;
    procedure FitText(Data: PtrInt);
  protected
    procedure InitializeWnd; override;
    procedure Change; override;
    procedure Resize; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
  public
    destructor Destroy; override;
  end;

implementation

uses
  Forms, LCLType,
  {$IFDEF LCLGTK2}
  Gtk2, Glib2;
  {$ELSE}
  Graphics, LCLIntf;
  {$ENDIF}

procedure TLazGitMessage.InitializeWnd;
{$IFDEF LCLGTK2}
const
  GTK_WRAP_WORD_CHAR = 3; // Missing from FPC 3.2.2 bindings.
var
  View: PGtkTextView;
{$ENDIF}
begin
  inherited InitializeWnd;
  {$IFDEF LCLGTK2}
  View := PGtkTextView(gtk_bin_get_child(PGtkBin(Handle)));
  gtk_text_view_set_wrap_mode(View, GTK_WRAP_WORD_CHAR);
  gtk_text_view_set_left_margin(View, Scale96ToFont(4));
  gtk_text_view_set_right_margin(View, Scale96ToFont(4));
  {$ENDIF}
  QueueResize;
end;

destructor TLazGitMessage.Destroy;
begin
  Application.RemoveAsyncCalls(Self);
  inherited Destroy;
end;

procedure TLazGitMessage.Change;
begin
  inherited Change;
  QueueResize;
end;

procedure TLazGitMessage.Resize;
begin
  inherited Resize;
  QueueResize;
end;

procedure TLazGitMessage.QueueResize;
begin
  if FResizeQueued or not HandleAllocated or
    (ComponentState * [csDesigning, csDestroying] <> []) then Exit;
  FResizeQueued := True;
  Application.QueueAsyncCall(@FitText, 0);
end;

procedure TLazGitMessage.FitText(Data: PtrInt);
var
  {$IFDEF LCLGTK2}
  View: PGtkTextView;
  Last: TGtkTextIter;
  Y, LineHeight: gint;
  {$ELSE}
  Measure: TControlCanvas;
  TextRect: TRect;
  {$ENDIF}
begin
  FResizeQueued := False;
  if not HandleAllocated or (ClientWidth <= 0) then Exit;
  {$IFDEF LCLGTK2}
  // Use GTK's actual wrapped layout, including an empty line after Enter.
  View := PGtkTextView(gtk_bin_get_child(PGtkBin(Handle)));
  gtk_text_buffer_get_end_iter(gtk_text_view_get_buffer(View), @Last);
  gtk_text_view_get_line_yrange(View, @Last, @Y, @LineHeight);
  Height := Y + LineHeight + 2 * PGtkWidget(Handle)^.style^.ythickness;
  {$ELSE}
  Measure := TControlCanvas.Create;
  try
    Measure.Control := Self;
    Measure.Font.Assign(Font);
    TextRect := Rect(0, 0, ClientWidth, 0);
    DrawText(Measure.Handle, PChar(Text + ' '), -1, TextRect,
      DT_CALCRECT or DT_WORDBREAK or DT_NOPREFIX);
    Height := TextRect.Bottom + Scale96ToFont(6);
  finally
    Measure.Free;
  end;
  {$ENDIF}
end;

procedure TLazGitMessage.KeyDown(var Key: Word; Shift: TShiftState);
var
  Modifiers: TShiftState;
begin
  Modifiers := Shift * [ssCtrl, ssShift, ssAlt, ssMeta];
  if ((Key = VK_ESCAPE) and (Modifiers = [])) or
     ((Key = VK_RETURN) and (Modifiers = [ssCtrl])) then
  begin
    Key := 0;
    Clear;
    Exit;
  end;
  inherited KeyDown(Key, Shift);
end;

end.
