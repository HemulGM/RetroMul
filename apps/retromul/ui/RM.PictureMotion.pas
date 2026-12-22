unit RM.PictureMotion;

interface

uses
  System.Classes, System.Types, FMX.Controls, FMX.Graphics, FMX.Objects;

type
  TPictureTransition = (ptScreen, ptEnter, ptReturn, ptSection, ptOpen, ptClose, ptMenu);

  TPictureLayer = (plPage, plSection, plDialog);

procedure InstallPictureMotion(Form: TComponent; Overlay: TPaintBox);

procedure SetPictureAnimation(Context: TComponent; Enabled: Boolean);

procedure PictureTransition(Source: TControl; Kind: TPictureTransition; Direction: Integer = 1);

procedure PaintPictureBackdrop(Source: TControl; Image: TBitmap);

procedure PictureTransform(Control: TControl; Canvas: TCanvas; Layer: TPictureLayer);

procedure SlidePictureContent(Control: TControl; Direction: Integer);

procedure TransformPictureContent(Control: TControl; Canvas: TCanvas);

function PictureListPosition(Control: TControl; Target: Single; Immediate: Boolean): Single;

function PictureFocus(Control: TControl; const Target: TRectF; DurationMS: Integer = 100): TRectF;

implementation

uses
  System.Math, System.Math.Vectors, System.Diagnostics, System.SysUtils,
  System.Generics.Collections, FMX.Types, FMX.DisplayLink, FMX.Platform;

const
  AnimatorName = 'PictureAnimator';
  Duration: array[TPictureTransition] of Integer = (220, 240, 140, 160, 180, 140, 160);
  ScrollDuration = 145;

type
  TControlTrack = record
    Control: TControl;
    Origin, Target: TRectF;
    Started, SlideStarted, ScrollStarted: Double;
    FocusDuration, Direction: Integer;
    ScrollFrom, ScrollTarget: Single;
    FocusSlope, ScrollSlope: Single;
    HasScroll: Boolean;
    function Scrolled(Now: Double): Single;
    function Position(Now: Double): TRectF;
  end;

  TPictureAnimator = class(TComponent)
  private
    FEnabled, FCapturing, FSubscribed: Boolean;
    FOverlay: TPaintBox;
    FTimer: TTimer;
    FLink: IFMXDisplayLinkService;
    FImage, FSpare: TBitmap;
    FKind: TPictureTransition;
    FDirection: Integer;
    FRequested, FStarted: Double;
    FSize: TSizeF;
    FTracks: TList<TControlTrack>;
    procedure Clock(Active: Boolean);
    procedure Frame(const Time, DeltaTime: Double);
    procedure Tick(Sender: TObject);
    procedure Stop;
    procedure Draw(Canvas: TCanvas; const Bounds: TRectF);
    procedure Paint(Sender: TObject; Canvas: TCanvas);
    procedure Start(Source: TControl; Kind: TPictureTransition; Direction: Integer);
    function Progress: Single;
    function TrackIndex(Control: TControl): Integer;
    function Focus(Control: TControl; const Target: TRectF; DurationMS: Integer): TRectF;
  protected
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

function Millis: Double; inline;
begin
  Result := TStopwatch.GetTimeStamp * 1000.0 / TStopwatch.Frequency;
end;

function Ease(T: Double): Single;
begin
  T := 1 - EnsureRange(T, 0.0, 1.0);
  Result := 1 - T * T * T;
end;

function Animator(Context: TComponent): TPictureAnimator;
begin
  Result := nil;
  if Context is TControl then
  begin
    var Root := TControl(Context).Root;
    if Root = nil then
      Exit;
    Context := Root.GetObject;
  end;
  if (Context <> nil) and not (csDestroying in Context.ComponentState) then
    Result := TPictureAnimator(Context.FindComponent(AnimatorName));
end;

constructor TPictureAnimator.Create(AOwner: TComponent);
begin
  inherited;
  Name := AnimatorName;
  FEnabled := True;
  FTracks := TList<TControlTrack>.Create;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 8;
  FTimer.OnTimer := Tick;
end;

destructor TPictureAnimator.Destroy;
begin
  Clock(False);
  FLink := nil;
  FreeAndNil(FTracks);
  FImage.Free;
  FSpare.Free;
  inherited;
end;

procedure TPictureAnimator.Notification(AComponent: TComponent; Operation: TOperation);
begin
  inherited;
  if (Operation <> opRemove) or (FTracks = nil) then
    Exit;
  for var I := FTracks.Count - 1 downto 0 do
    if FTracks[I].Control = AComponent then
      FTracks.Delete(I);
end;

procedure TPictureAnimator.Clock(Active: Boolean);
begin
  if FSubscribed = Active then
    Exit;
  {$IF Defined(ANDROID) or Defined(MACOS)}
  if Active and (FLink = nil) then
    TPlatformServices.Current.SupportsPlatformService(IFMXDisplayLinkService, FLink);
  {$ENDIF}
  if FLink = nil then
    FTimer.Enabled := Active
  else if Active then
    FLink.Subscribe(Frame)
  else
    FLink.Unsubscribe(Frame);
  FSubscribed := Active;
end;

procedure TPictureAnimator.Frame(const Time, DeltaTime: Double);
begin
  Tick(nil);
end;

procedure TPictureAnimator.Stop;
begin
  Clock(False);
  for var Track in FTracks do
    Track.Control.Repaint;
  FTracks.Clear;
  FOverlay.Visible := False;
  FStarted := 0;
end;

procedure TPictureAnimator.Tick(Sender: TObject);
begin
  var Now := Millis;
  var Active := False;
  if FOverlay.Visible then
  begin
    if (FOverlay.Width <> FSize.Width) or (FOverlay.Height <> FSize.Height) or
      // A minimized window can stop painting before the first frame.
    ((FStarted = 0) and (Now - FRequested > 1000)) or
      ((FStarted <> 0) and (Now - FStarted >= Duration[FKind])) then
      FOverlay.Visible := False
    else
    begin
      Active := True;
      FOverlay.Repaint;
    end;
  end;
  for var I := 0 to FTracks.Count - 1 do
  begin
    var Track := FTracks[I];
    if (Track.Started = 0) and (Track.SlideStarted = 0) and (Track.ScrollStarted = 0) then
      Continue;
    if Now - Track.Started >= Track.FocusDuration then
      Track.Started := 0;
    if Now - Track.SlideStarted >= Duration[ptSection] then
      Track.SlideStarted := 0;
    if Now - Track.ScrollStarted >= ScrollDuration then
      Track.ScrollStarted := 0;
    FTracks[I] := Track;
    if (Track.Started <> 0) or (Track.SlideStarted <> 0) or (Track.ScrollStarted <> 0) then
      Active := True;
    Track.Control.Repaint;
  end;
  Clock(Active);
end;

function TPictureAnimator.Progress: Single;
begin
  if FStarted = 0 then
    Exit(0);
  Result := Ease((Millis - FStarted) / Duration[FKind]);
end;

procedure TPictureAnimator.Draw(Canvas: TCanvas; const Bounds: TRectF);
begin
  var R := Bounds;
  var P := Progress;
  case FKind of
    ptScreen, ptSection, ptMenu:
      R.Offset(-FDirection * R.Width * 0.04 * P, 0);
    ptReturn:
      R.Inflate(-R.Width * 0.015 * P, -R.Height * 0.015 * P);
    ptClose:
      R.Inflate(-R.Width * 0.03 * P, -R.Height * 0.03 * P);
  end;
  Canvas.DrawBitmap(FImage, FImage.BoundsF, R, 1 - P);
end;

procedure TPictureAnimator.Paint(Sender: TObject; Canvas: TCanvas);
begin
  if FStarted = 0 then
    FStarted := Millis;
  Draw(Canvas, FOverlay.LocalRect);
end;

procedure TPictureAnimator.Start(Source: TControl; Kind: TPictureTransition; Direction: Integer);
begin
  if not FEnabled or FCapturing or not Source.ParentedVisible or
    (Source.Width < 2) or (Source.Height < 2) then
    Exit;
  FTracks.Clear;
  // Several actions can run in a single input event, e.g. close a menu and
  // open settings. Keep the last displayed frame rather than the interim UI.
  if not FOverlay.Visible or (FStarted <> 0) then
  begin
    var Scale := Min(1.0, Min(1280 / Source.Width, 1280 / Source.Height));
    FCapturing := True;
    try
      try
        if FSpare = nil then
          FSpare := TBitmap.Create;
        FSpare.SetSize(Max(1, Round(Source.Width * Scale)), Max(1, Round(Source.Height * Scale)));
        if not FSpare.Canvas.BeginScene then
        begin
          Stop;
          Exit;
        end;
        try
          FSpare.Canvas.Clear($FF090B1A);
          var Saved := FSpare.Canvas.SaveState;
          try
            Source.PaintTo(FSpare.Canvas, FSpare.BoundsF);
          finally
            FSpare.Canvas.RestoreState(Saved);
          end;
          if FOverlay.Visible then
            Draw(FSpare.Canvas, FSpare.BoundsF);
        finally
          FSpare.Canvas.EndScene;
        end;
        var Previous := FImage;
        FImage := FSpare;
        FSpare := Previous;
      except
        // Snapshot allocation can fail during graphics context recreation.
        Stop;
        Exit;
      end;
    finally
      FCapturing := False;
    end;
  end
  else if (FKind = ptClose) and (Kind = ptOpen) then
    Kind := ptMenu;
  FKind := Kind;
  FDirection := Direction;
  FRequested := Millis;
  FStarted := 0;
  FOverlay.Visible := True;
  FSize := TSizeF.Create(FOverlay.Width, FOverlay.Height);
  FOverlay.BringToFront;
  FOverlay.Repaint;
  Clock(True);
end;

// Cubic Hermite interpolation with zero velocity at the destination.
// A held arrow should not bring the list to a halt on each repeat.
function SmoothStep(T: Double; Slope: Single): Single;
begin
  T := EnsureRange(T, 0.0, 1.0);
  Result := T * T * (3 - 2 * T) + Slope * T * Sqr(1 - T);
end;

function ContinuedSlope(T: Double; Slope, Distance, Remaining: Single): Single;
begin
  if (T >= 1) or (Abs(Remaining) < 0.001) then
    Exit(0);
  var Speed := (1 - T) * (6 * T + Slope * (1 - 3 * T));
  // Reverse from rest, and cap the tangent to avoid overshooting.
  Result := EnsureRange(Speed * Distance / Remaining, 0.0, 3.0);
end;

function TControlTrack.Scrolled(Now: Double): Single;
begin
  if ScrollStarted = 0 then
    Exit(ScrollTarget);
  Result := ScrollFrom + (ScrollTarget - ScrollFrom) * SmoothStep((Now - ScrollStarted) / ScrollDuration, ScrollSlope);
end;

function TControlTrack.Position(Now: Double): TRectF;
begin
  if Started = 0 then
    Exit(Target);
  var P := SmoothStep((Now - Started) / FocusDuration, FocusSlope);
  Result := RectF(Origin.Left + (Target.Left - Origin.Left) * P,
    Origin.Top + (Target.Top - Origin.Top) * P, Origin.Right + (Target.Right - Origin.Right) * P,
    Origin.Bottom + (Target.Bottom - Origin.Bottom) * P);
end;

function TPictureAnimator.TrackIndex(Control: TControl): Integer;
begin
  for var I := 0 to FTracks.Count - 1 do
    if FTracks[I].Control = Control then
      Exit(I);
  Control.FreeNotification(Self);
  var Track := Default(TControlTrack);
  Track.Control := Control;
  Result := FTracks.Add(Track);
end;

function TPictureAnimator.Focus(Control: TControl; const Target: TRectF; DurationMS: Integer): TRectF;
begin
  Result := Target;
  if not FEnabled or FCapturing then
    Exit;
  var I := TrackIndex(Control);
  var Track := FTracks[I];
  if Track.Target.IsEmpty or (DurationMS <= 0) then
  begin
    Track.Target := Target;
    Track.Started := 0;
    FTracks[I] := Track;
    Exit;
  end;
  var Now := Millis;
  Result := Track.Position(Now);
  if Track.Target <> Target then
  begin
    // Retain the quick ease-out on the library, keyboard and player.
    if DurationMS = 100 then
      Track.FocusSlope := 3
    else if (Track.Started <> 0) and (Track.FocusDuration = DurationMS) then
    begin
      var T := (Now - Track.Started) / DurationMS;
      var Delta := Target.CenterPoint - Result.CenterPoint;
      var Previous := Track.Target.CenterPoint - Track.Origin.CenterPoint;
      if Abs(Delta.Y) >= Abs(Delta.X) then
        Track.FocusSlope := ContinuedSlope(T, Track.FocusSlope, Previous.Y, Delta.Y)
      else
        Track.FocusSlope := ContinuedSlope(T, Track.FocusSlope, Previous.X, Delta.X);
    end
    else
      Track.FocusSlope := 0;
    Track.Origin := Result;
    Track.Target := Target;
    Track.FocusDuration := DurationMS;
    Track.Started := Now;
    FTracks[I] := Track;
    Clock(True);
  end;
end;

procedure InstallPictureMotion(Form: TComponent; Overlay: TPaintBox);
begin
  var A := TPictureAnimator.Create(Form);
  A.FOverlay := Overlay;
  Overlay.OnPaint := A.Paint;
end;

procedure SetPictureAnimation(Context: TComponent; Enabled: Boolean);
begin
  var A := Animator(Context);
  if A = nil then
    Exit;
  A.FEnabled := Enabled;
  if not Enabled then
  begin
    A.Stop;
    FreeAndNil(A.FImage);
    FreeAndNil(A.FSpare);
  end;
end;

procedure PictureTransition(Source: TControl; Kind: TPictureTransition; Direction: Integer);
begin
  var A := Animator(Source);
  if A <> nil then
    A.Start(Source, Kind, Direction);
end;

procedure PaintPictureBackdrop(Source: TControl; Image: TBitmap);
begin
  if not Image.Canvas.BeginScene then
    Exit;
  try
    // A modal already captured the underlying page. Downsample that frame
    // for the blur instead of painting a second copy of all controls.
    var A := Animator(Source);
    if (A <> nil) and A.FOverlay.Visible and (A.FStarted = 0) and (A.FKind = ptOpen) then
      Image.Canvas.DrawBitmap(A.FImage, A.FImage.BoundsF, Image.BoundsF, 1)
    else
      Source.PaintTo(Image.Canvas, Image.BoundsF);
  finally
    Image.Canvas.EndScene;
  end;
end;

procedure PictureTransform(Control: TControl; Canvas: TCanvas; Layer: TPictureLayer);
begin
  var A := Animator(Control);
  if (A = nil) or not A.FOverlay.Visible then
    Exit;
  var Remaining := 1 - A.Progress;
  var Scale: Single := 1;
  var X: Single := 0;
  case A.FKind of
    ptEnter:
      if Layer = plPage then
        Scale := 1 - 0.03 * Remaining;
    ptOpen:
      if Layer = plDialog then
        Scale := 1 - 0.06 * Remaining;
    ptSection:
      if Layer = plSection then
        X := 0.035 * Remaining * A.FDirection;
    ptMenu:
      if Layer = plDialog then
        X := 0.045 * Remaining * A.FDirection;
  end;
  if (Scale = 1) and (X = 0) then
    Exit;
  Canvas.SetMatrix(TMatrix.CreateScaling(Scale, Scale) *
    TMatrix.CreateTranslation(Control.Width * ((1 - Scale) * 0.5 + X), Control.Height * (1 - Scale) * 0.5) *
    Canvas.Matrix);
end;

// A filter changes only the contents of a page. Keep the screen overlay
// and the current focus track out of this transition.
procedure SlidePictureContent(Control: TControl; Direction: Integer);
begin
  var A := Animator(Control);
  if (A = nil) or not A.FEnabled or not Control.ParentedVisible then
    Exit;
  var I := A.TrackIndex(Control);
  var Track := A.FTracks[I];
  Track.HasScroll := False;
  Track.ScrollStarted := 0;
  Track.Direction := Direction;
  Track.SlideStarted := Millis;
  A.FTracks[I] := Track;
  A.Clock(True);
  Control.Repaint;
end;

procedure TransformPictureContent(Control: TControl; Canvas: TCanvas);
begin
  var A := Animator(Control);
  if (A = nil) or not A.FEnabled or A.FCapturing then
    Exit;
  var Track := A.FTracks[A.TrackIndex(Control)];
  if Track.SlideStarted = 0 then
    Exit;
  var Remaining := 1 - Ease((Millis - Track.SlideStarted) / Duration[ptSection]);
  var DX := Min(Control.Width * 0.012, 22.0) * Track.Direction * Remaining;
  Canvas.SetMatrix(TMatrix.CreateTranslation(DX, 0) * Canvas.Matrix);
end;

function PictureListPosition(Control: TControl; Target: Single; Immediate: Boolean): Single;
begin
  Result := Target;
  var A := Animator(Control);
  if (A = nil) or not A.FEnabled or A.FCapturing then
    Exit;
  var I := A.TrackIndex(Control);
  var Track := A.FTracks[I];
  var Now := Millis;
  if Immediate or not Track.HasScroll or (Abs(Target - Track.ScrollTarget) > 1) then
  begin
    Track.HasScroll := True;
    Track.ScrollStarted := 0;
    Track.ScrollTarget := Target;
  end
  else if Target <> Track.ScrollTarget then
  begin
    var Current := Track.Scrolled(Now);
    if Track.ScrollStarted = 0 then
      Track.ScrollSlope := 0
    else
      Track.ScrollSlope := ContinuedSlope((Now - Track.ScrollStarted) / ScrollDuration,
        Track.ScrollSlope, Track.ScrollTarget - Track.ScrollFrom, Target - Current);
    Track.ScrollFrom := Current;
    Track.ScrollTarget := Target;
    Track.ScrollStarted := Now;
    A.Clock(True);
  end;
  A.FTracks[I] := Track;
  Result := Track.Scrolled(Now);
end;

function PictureFocus(Control: TControl; const Target: TRectF; DurationMS: Integer): TRectF;
begin
  var A := Animator(Control);
  if A = nil then
    Exit(Target);
  Result := A.Focus(Control, Target, DurationMS);
end;

end.

