unit RM.LibraryNavigation;

interface

uses
  System.SysUtils, System.Types, System.Classes, FMX.Types,
  System.Generics.Collections, FMXInput;

type
  // The text and the action list can overflow independently in one dialog.
  TPictureScroll = record
  private
    FRows, FText: TRectF;
    FStart: TPointF;
    FLineHeight, FRowHeight: Single;
    FCount, FShown, FFirst, FCenter, FMaxText: Integer;
    FTimer: TTimer;
    FStamp: UInt64;
    FLastY, FFraction: Single;
    FOrigin, FPosition, FVelocity, FTarget: Double;
    FSnapping, FInterrupted: Boolean;
    FActive, FDragged, FDragText, FDragRows, FOverText: Boolean;
    function Metrics(out Pitch, Maximum: Double): Boolean;
    procedure Apply(var Choice, TextOffset: Integer);
  public
    procedure Init(Owner: TComponent; OnTick: TNotifyEvent);
    procedure Stop;
    procedure Layout(const Rows, Text: TRectF; RowHeight, LineHeight: Single; Count, Shown, First, Center, MaxText: Integer);
    procedure Press(X, Y: Single; TextOffset: Integer = 0);
    function Move(X, Y: Single; var Choice, TextOffset: Integer): Boolean;
    function Release(Motion: Boolean): Boolean;
    procedure Tick(var Choice, TextOffset: Integer);
    function RowFraction: Single;
    function TextFraction: Single;
    function WheelText: Boolean;
    property Active: Boolean read FActive;
  end;

  // UI actions are deliberately independent of emulated controller bindings.
  TGamepadMenuShortcut = record
  private
    FReady, FHomeDown, FStartConsumed: Boolean;
    FStartDevice: string;
    FStartSince: UInt64;
  public
    function Poll(const Devices: TArray<TInputDevice>; const Values: TArray<TInputValue>; Tick: UInt64; Active: Boolean): Boolean;
    procedure Reset;
    property HomeDown: Boolean read FHomeDown;
  end;

  TLibraryNavigation = class
  private
    FPrevious: TDictionary<string, Cardinal>;
    FStandardShoulders: TList<string>;
    FDevice: TInputDevice;
    FReady: Boolean;
    FHeld: Cardinal;
    FRepeatAt, FRepeatSince: UInt64;
    FGamepadHintsByDefault: Boolean;
  public
    constructor Create(GamepadHintsByDefault: Boolean = False);
    destructor Destroy; override;
    procedure Reset;
    procedure KeyboardUsed;
    procedure PointerUsed;
    function Poll(const Devices: TArray<TInputDevice>; const Values: TArray<TInputValue>; Tick: UInt64; PictureTriggers: Boolean = False; AccelerateShelf: Boolean = False; Music: Boolean = False): Integer;
    class function ShelfRepeatDelay(HeldMS: UInt64): Cardinal; static;
    function Hint(Command: Integer): string;
    class function Decode(const Device: TInputDevice; const Value: TInputValue; PictureTriggers: Boolean = False; Music: Boolean = False): Integer; static;
    property Device: TInputDevice read FDevice;
  end;

function AdvanceLibraryScroll(var Position, Velocity, Target: Double; var Snapping: Boolean; DT, Pitch, Maximum: Double): Boolean;

procedure TrackScrollVelocity(Y: Single; var LastY: Single; var LastTick: UInt64; var Speed: Double);

implementation

uses
  System.Math, RM.Input.Gamepads;

function AdvanceLibraryScroll(var Position, Velocity, Target: Double; var Snapping: Boolean; DT, Pitch, Maximum: Double): Boolean;
begin
  Result := False;
  if not Snapping then
  begin
    var Decay := Exp(-8.5 * DT);
    var Next := Position + Velocity * (1 - Decay) / (8.5 * Pitch);
    Velocity := Velocity * Decay;
    if (Next < 0) or (Next > Maximum) then
      Velocity := 0;
    Position := EnsureRange(Next, 0, Maximum);
    if Abs(Velocity) < 70 then
    begin
      Snapping := True;
      Target := EnsureRange(Double(Round(Position)), 0, Maximum);
    end;
  end
  else
  begin
    var Distance := Position - Target;
    var V := Velocity / Pitch;
    var C := V + 28 * Distance;
    var Decay := Exp(-28 * DT);
    Velocity := (V - 28 * C * DT) * Decay * Pitch;
    Position := EnsureRange(Target + (Distance + C * DT) * Decay, 0, Maximum);
    Result := (Abs(Position - Target) * Pitch < 0.12) and (Abs(Velocity) < 4);
    if Result then
    begin
      Position := Target;
      Velocity := 0;
    end;
  end;
end;

procedure TrackScrollVelocity(Y: Single; var LastY: Single; var LastTick: UInt64; var Speed: Double);
begin
  var Stamp := TThread.GetTickCount64;
  var DT := (Stamp - LastTick) / 1000.0;
  if (DT <= 0) or (Y = LastY) then
    Exit;
  var Sample := EnsureRange((LastY - Y) / DT, -2600.0, 2600.0);
  if (DT > 0.1) or (Speed * Sample < 0) then
    Speed := Sample
  else
    Speed := Speed + (Sample - Speed) * (1 - Exp(-DT / 0.04));
  LastY := Y;
  LastTick := Stamp;
end;

procedure TPictureScroll.Init(Owner: TComponent; OnTick: TNotifyEvent);
begin
  FTimer := TTimer.Create(Owner);
  FTimer.Enabled := False;
  FTimer.Name := 'TimerPictureScroll';
  FTimer.Interval := 8;
  FTimer.OnTimer := OnTick;
end;

procedure TPictureScroll.Stop;
begin
  if FTimer <> nil then
    FTimer.Enabled := False;
  FActive := False;
  FFraction := 0;
  FVelocity := 0;
end;

function TPictureScroll.Metrics(out Pitch, Maximum: Double): Boolean;
begin
  if FDragText then
  begin
    Pitch := FLineHeight;
    Maximum := FMaxText;
  end
  else
  begin
    Pitch := FRowHeight;
    Maximum := FCount - FShown;
  end;
  Result := (FDragText or FDragRows) and (Maximum > 0) and (Pitch > 0);
end;

function TPictureScroll.RowFraction: Single;
begin
  if FDragRows then
    Result := FFraction
  else
    Result := 0;
end;

function TPictureScroll.TextFraction: Single;
begin
  if FDragText then
    Result := FFraction
  else
    Result := 0;
end;

procedure TPictureScroll.Layout(const Rows, Text: TRectF; RowHeight, LineHeight: Single; Count, Shown, First, Center, MaxText: Integer);
begin
  FRows := Rows;
  FText := Text;
  FRowHeight := RowHeight;
  FLineHeight := LineHeight;
  FCount := Count;
  FShown := Shown;
  FFirst := First;
  FCenter := Center;
  FMaxText := MaxText;
end;

procedure TPictureScroll.Press(X, Y: Single; TextOffset: Integer);
begin
  FInterrupted := FTimer.Enabled;
  var WasText := FDragText;
  var Fraction := FFraction;
  Stop;
  FStart := PointF(X, Y);
  FActive := True;
  FDragged := False;
  FDragText := (FMaxText > 0) and FText.Contains(FStart);
  FDragRows := not FDragText and (FCount > FShown) and FRows.Contains(FStart);
  if FDragText then
    FOrigin := TextOffset
  else
    FOrigin := FFirst;
  // A second swipe can take over a moving list without jumping to a whole row.
  if FInterrupted and (WasText = FDragText) and (FDragText or FDragRows) then
  begin
    FFraction := Fraction;
    FOrigin := FOrigin + Fraction;
  end;
  FPosition := FOrigin;
  FLastY := Y;
  FStamp := TThread.GetTickCount64;
end;

procedure TPictureScroll.Apply(var Choice, TextOffset: Integer);
begin
  var First := Round(FPosition);
  FFraction := FPosition - First;
  if FDragText then
    TextOffset := First
  else if First <> FFirst then
  begin
    if First = 0 then
      Choice := 0
    else if First = FCount - FShown then
      Choice := FCount - 1
    else
      Choice := First + FCenter;
    FFirst := First;
  end;
end;

function TPictureScroll.Move(X, Y: Single; var Choice, TextOffset: Integer): Boolean;
begin
  Result := False;
  FOverText := FText.Contains(PointF(X, Y));
  if not FActive then
    Exit;
  var DY := FStart.Y - Y;
  if not FDragged and (Max(Abs(DY), Abs(FStart.X - X)) < 7) then
    Exit;
  FDragged := True;
  var Pitch, Maximum: Double;
  if not Metrics(Pitch, Maximum) then
    Exit;
  TrackScrollVelocity(Y, FLastY, FStamp, FVelocity);
  var Next := EnsureRange(FOrigin + DY / Pitch, 0, Maximum);
  if (Next = 0) or (Next = Maximum) then
    FVelocity := 0;
  Result := Next <> FPosition;
  FPosition := Next;
  Apply(Choice, TextOffset);
end;

function TPictureScroll.Release(Motion: Boolean): Boolean;
begin
  Result := FActive and (FDragged or FInterrupted);
  FActive := False;
  var Pitch, Maximum: Double;
  if Result and FDragged and Motion and Metrics(Pitch, Maximum) then
  begin
    var Stamp := TThread.GetTickCount64;
    if Stamp - FStamp > 100 then
      FVelocity := 0;
    FStamp := Stamp;
    FSnapping := Abs(FVelocity) < 70;
    FTarget := Round(FPosition);
    FTimer.Enabled := (FVelocity <> 0) or (FFraction <> 0);
  end
  else
    Stop;
end;

procedure TPictureScroll.Tick(var Choice, TextOffset: Integer);
begin
  var Pitch, Maximum: Double;
  if FTimer.Enabled and Metrics(Pitch, Maximum) then
  begin
    var Stamp := TThread.GetTickCount64;
    var DT := Min(0.05, (Stamp - FStamp) / 1000.0);
    FStamp := Stamp;
    FTarget := EnsureRange(FTarget, 0, Maximum);
    var Done := AdvanceLibraryScroll(FPosition, FVelocity, FTarget, FSnapping, DT, Pitch, Maximum);
    Apply(Choice, TextOffset);
    if not Done then
      Exit;
  end;
  Stop;
end;

function TPictureScroll.WheelText: Boolean;
begin
  Result := (FMaxText > 0) and (FOverText or (FCount <= FShown));
end;

procedure TGamepadMenuShortcut.Reset;
begin
  FReady := False;
  FHomeDown := False;
  FStartConsumed := False;
  FStartDevice := '';
  FStartSince := 0;
end;

function TGamepadMenuShortcut.Poll(const Devices: TArray<TInputDevice>; const Values: TArray<TInputValue>; Tick: UInt64; Active: Boolean): Boolean;
begin
  Result := False;
  var Home := False;
  var StartDevice := '';
  for var Device in Devices do
    if (Device.Kind = TInputDeviceKind.Controller) and Device.Available then
      for var Raw in Values do
      begin
        var Value: TInputValue;
        if NormalizeGamepadValue(Device, Raw, Value) and
          (Value.Kind = TInputElementKind.Button) and (Value.Value > 0.5) then
          case TGamepadButton(Value.Code) of
            TGamepadButton.Home:
              Home := True;
            TGamepadButton.Start:
              if (StartDevice = '') or (Device.Id = FStartDevice) then
                StartDevice := Device.Id;
          end;
      end;
  if not FReady then
  begin
    FReady := not Home and (StartDevice = '');
    Exit;
  end;
  Result := Active and Home and not FHomeDown;
  FHomeDown := Home;
  if StartDevice <> FStartDevice then
  begin
    FStartDevice := StartDevice;
    FStartSince := Tick;
    FStartConsumed := not Active;
  end;
  if not Active then
    FStartConsumed := True;
  if (StartDevice <> '') and not FStartConsumed and (Tick - FStartSince >= 1000) then
  begin
    Result := Active;
    FStartConsumed := True;
  end;
end;

constructor TLibraryNavigation.Create(GamepadHintsByDefault: Boolean);
begin
  inherited Create;
  FPrevious := TDictionary<string, Cardinal>.Create;
  FStandardShoulders := TList<string>.Create;
  FGamepadHintsByDefault := GamepadHintsByDefault;
  PointerUsed;
end;

destructor TLibraryNavigation.Destroy;
begin
  FStandardShoulders.Free;
  FPrevious.Free;
  inherited;
end;

procedure TLibraryNavigation.Reset;
begin
  FReady := False;
  FHeld := 0;
  FPrevious.Clear;
end;

procedure TLibraryNavigation.KeyboardUsed;
begin
  Reset;
  FDevice := Default(TInputDevice);
  FDevice.Kind := TInputDeviceKind.Keyboard;
end;

procedure TLibraryNavigation.PointerUsed;
begin
  if not FGamepadHintsByDefault then
  begin
    KeyboardUsed;
    Exit;
  end;
  Reset;
  if FDevice.Kind <> TInputDeviceKind.Controller then
  begin
    FDevice := Default(TInputDevice);
    FDevice.Kind := TInputDeviceKind.Controller;
    FDevice.Id := 'mobile:default';
  end;
end;

class function TLibraryNavigation.Decode(const Device: TInputDevice; const Value: TInputValue; PictureTriggers, Music: Boolean): Integer;
begin
  Result := -1;
  if (Device.Kind <> TInputDeviceKind.Controller) or not Device.Available or
    (Value.DeviceId <> Device.Id) then
    Exit;
  var N: TInputValue;
  if NormalizeGamepadValue(Device, Value, N) then
  begin
    // RetroTune needs distinct commands for both triggers and stick presses.
    if Music and (N.Value > 0.55) then
      case N.Kind of
        TInputElementKind.Axis:
          case TGamepadAxis(N.Code) of
            TGamepadAxis.LeftTrigger:
              Exit(12);
            TGamepadAxis.RightTrigger:
              Exit(13);
          end;
        TInputElementKind.Button:
          case TGamepadButton(N.Code) of
            TGamepadButton.LeftTrigger:
              Exit(12);
            TGamepadButton.RightTrigger:
              Exit(13);
            TGamepadButton.LeftStick:
              Exit(14);
            TGamepadButton.RightStick:
              Exit(15);
          end;
      end;
    // L2 and R2 advance the platform only in Big Picture.
    if PictureTriggers and (N.Value > 0.55) and
      (((N.Kind = TInputElementKind.Axis) and
      (N.Code in [Ord(TGamepadAxis.LeftTrigger), Ord(TGamepadAxis.RightTrigger)])) or
      ((N.Kind = TInputElementKind.Button) and
      (N.Code in [Ord(TGamepadButton.LeftTrigger), Ord(TGamepadButton.RightTrigger)]))) then
      Exit(7);
    if N.Kind = TInputElementKind.Hat then
    begin
      if N.Value >= 0 then
        case Round(N.Value) of
          0:
            Result := 10;
          4:
            Result := 11;
          1..3:
            Result := 1;
          5..7:
            Result := 0;
        end;
    end
    else if (N.Kind = TInputElementKind.Axis) and (N.Code in [Ord(TGamepadAxis.LeftX), Ord(TGamepadAxis.DpadX)]) then
    begin
      if N.Value < -0.55 then
        Result := 0;
      if N.Value > 0.55 then
        Result := 1;
    end
    else if (N.Kind = TInputElementKind.Axis) and (N.Code in [Ord(TGamepadAxis.LeftY), Ord(TGamepadAxis.DpadY)]) then
    begin
      if N.Value < -0.55 then
        Result := 10;
      if N.Value > 0.55 then
        Result := 11;
    end
    else if (N.Kind = TInputElementKind.Button) and (N.Value > 0.5) then
      case TGamepadButton(N.Code) of
        TGamepadButton.Up:
          Result := 10;
        TGamepadButton.Down:
          Result := 11;
        TGamepadButton.Left:
          Result := 0;
        TGamepadButton.Right:
          Result := 1;
        TGamepadButton.South:
          Result := 2;
        TGamepadButton.East:
          Result := 3;
        TGamepadButton.West:
          Result := 4;
        TGamepadButton.North:
          Result := 5;
        TGamepadButton.LeftShoulder:
          Result := 6;
        TGamepadButton.RightShoulder:
          Result := 7;
        TGamepadButton.Start:
          Result := 8;
        TGamepadButton.Select:
          Result := 9;
      end;
    Exit;
  end;
  var XInput := Device.Id.Contains(':xinput:');
  var Android := Device.Id.StartsWith('android:');
  var Linux := Device.Id.StartsWith('linux:');
  if Value.Kind = TInputElementKind.Hat then
  begin
    // FMXInput normalizes hats to -1 (neutral), 0..7 clockwise from north.
    if Value.Value >= 0 then
      case Round(Value.Value) of
        0:
          Result := 10;
        4:
          Result := 11;
        1..3:
          Result := 1;
        5..7:
          Result := 0;
      end;
    Exit;
  end;
  if Value.Kind = TInputElementKind.Axis then
  begin
    if (XInput and (Value.Code = 0)) or
      (Android and (Value.Code in [0, 15])) or
      (Linux and (Value.Code in [0, $10])) or
      (not XInput and not Android and not Linux and (Value.Code = $30)) then
    begin
      if Value.Value < -0.55 then
        Result := 0;
      if Value.Value > 0.55 then
        Result := 1;
    end;
    Exit;
  end;
  if (Value.Kind <> TInputElementKind.Button) or (Value.Value <= 0.5) then
    Exit;
  // Backend namespaces take precedence over vendor/product: the OS may already
  // normalize a Sony/Nintendo controller to XInput, evdev or Android keycodes.
  if XInput then
    case Value.Code of
      2:
        Result := 0;
      3:
        Result := 1;
      12:
        Result := 2;
      13:
        Result := 3;
      14:
        Result := 4;
      15:
        Result := 5;
      8:
        Result := 6;
      9:
        Result := 7;
      4:
        Result := 8;
      5:
        Result := 9;
    end
  else if Android then
    case Value.Code of
      21:
        Result := 0;
      22:
        Result := 1;
      96:
        Result := 2;
      97:
        Result := 3;
      99:
        Result := 4;
      100:
        Result := 5;
      102:
        Result := 6;
      103:
        Result := 7;
      108:
        Result := 8;
      109:
        Result := 9;
    end
  else if Linux then
    case Value.Code of
      $222:
        Result := 0;
      $223:
        Result := 1;
      $130:
        Result := 2;
      $131:
        Result := 3;
      $134:
        Result := 4;
      $133:
        Result := 5;
      $136:
        Result := 6;
      $137:
        Result := 7;
      $13B:
        Result := 8;
      $13A:
        Result := 9;
    end
  else
  begin
    // Raw Windows HID uses USB usages, not SDL's zero-based button indices.
    // Restrict corrections to known products; never assume a whole vendor has
    // one layout. Published schemes and limitations: codex-work/design/library-navigation.md.
    var PlayStation := (Device.VendorId = $054C) and
      ((Device.ProductId = $05C4) or (Device.ProductId = $09CC) or
      (Device.ProductId = $0CE6) or (Device.ProductId = $0DF2));
    var Logitech := (Device.VendorId = $046D) and
      ((Device.ProductId = $C216) or (Device.ProductId = $C218) or (Device.ProductId = $C219));
    var BitDo := (Device.VendorId = $2DC8) and
      ((Device.ProductId = $6001) or (Device.ProductId = $6101) or
      (Device.ProductId = $6002) or (Device.ProductId = $6102) or
      (Device.ProductId = $9000) or (Device.ProductId = $9015));
    if PlayStation or Logitech then
      case Value.Code of
        2:
          Result := 2;
        3:
          Result := 3;
        1:
          Result := 4;
        4:
          Result := 5;
        5:
          Result := 6;
        6:
          Result := 7;
        10:
          Result := 8;
        9:
          Result := 9;
      end
    else if BitDo then
      case Value.Code of
        2:
          Result := 2;
        1:
          Result := 3;
        5:
          Result := 4;
        4:
          Result := 5;
        7:
          Result := 6;
        8:
          Result := 7;
        12:
          Result := 8;
        11:
          Result := 9;
      end
    else
      // Switch Pro in raw HID compatibility mode and common USB pads.
      // Unknown HID devices retain this documented fallback, not a claim that
      // USB defines physical meanings for numbered Button-page usages.
      case Value.Code of
        1:
          Result := 2;
        2:
          Result := 3;
        3:
          Result := 4;
        4:
          Result := 5;
        5:
          Result := 6;
        6:
          Result := 7;
        10:
          Result := 8;
        9:
          Result := 9;
      end;
  end;
end;

class function TLibraryNavigation.ShelfRepeatDelay(HeldMS: UInt64): Cardinal;
begin
  // Preserve single steps, then ramp up to about 30 covers/s.
  if HeldMS <= 400 then
    Exit(130);
  if HeldMS >= 2200 then
    Exit(32);
  Result := 130 - (HeldMS - 400) * 98 div 1800;
end;

function TLibraryNavigation.Poll(const Devices: TArray<TInputDevice>; const Values: TArray<TInputValue>; Tick: UInt64; PictureTriggers, AccelerateShelf, Music: Boolean): Integer;
begin
  Result := -1;
  var ActiveMask: Cardinal := 0;
  var AllMasks: Cardinal := 0;
  var Candidate := Default(TInputDevice);
  var CandidateMask: Cardinal := 0;
  var Seen := TList<string>.Create;
  try
    for var D in Devices do
      if (D.Kind = TInputDeviceKind.Controller) and D.Available then
      begin
        Seen.Add(D.Id);
        var Mask: Cardinal := 0;
        var LT: Single := 0;
        for var V in Values do
        begin
          if V.DeviceId <> D.Id then
            Continue;
          if (V.Kind = TInputElementKind.Axis) and (V.Code = 4) then
            LT := V.Value;
          var Action := Decode(D, V, PictureTriggers, Music);
          if Action >= 0 then
            Mask := Mask or (Cardinal(1) shl Action);
        end;
        // Some two-shoulder XInput pads send L as LB and R as a digital LT.
        // A real RB, RT or intermediate LT travel rules out this fallback until disconnect.
        var Standard := Mask and ((1 shl 7) or (1 shl 13)) <> 0;
        if (LT > 0) or Standard then
          if D.Id.StartsWith('windows:xinput:') and not FStandardShoulders.Contains(D.Id) then
          begin
            if Standard or (LT < 1) then
              FStandardShoulders.Add(D.Id)
            else
              Mask := (Mask and not Cardinal(1 shl 12)) or (1 shl 7);
          end;
        if Mask and $C00 = $C00 then
          Mask := Mask and not Cardinal($C00);
        // Opposing directions cancel; never select a direction by enum order.
        if Mask and 3 = 3 then
          Mask := Mask and not Cardinal(3);
        AllMasks := AllMasks or Mask;
        var Previous: Cardinal := 0;
        FPrevious.TryGetValue(D.Id, Previous);
        FPrevious.AddOrSetValue(D.Id, Mask);
        if D.Id = FDevice.Id then
          ActiveMask := Mask;
        // A fresh press wins over another controller's held stick. If two
        // devices actuate in one snapshot, keep the current device if possible.
        if (Mask and not Previous <> 0) and
          ((Candidate.Id = '') or (D.Id = FDevice.Id)) then
        begin
          Candidate := D;
          CandidateMask := Mask;
        end;
      end;
    for var Id in FPrevious.Keys.ToArray do
      if not Seen.Contains(Id) then
        FPrevious.Remove(Id);
    for var I := FStandardShoulders.Count - 1 downto 0 do
      if not Seen.Contains(FStandardShoulders[I]) then
        FStandardShoulders.Delete(I);
    if not FReady then
    begin
      FReady := AllMasks = 0;
      FHeld := ActiveMask;
      Exit;
    end;
    if (Candidate.Id <> '') and (Candidate.Id <> FDevice.Id) then
    begin
      FDevice := Candidate;
      ActiveMask := CandidateMask;
      FHeld := 0;
    end;
    var Pressed := ActiveMask and not FHeld;
    if (ActiveMask and $C03 <> 0) and (ActiveMask = FHeld) and (Tick >= FRepeatAt) then
    begin
      Pressed := ActiveMask and $C03;
      if AccelerateShelf and ((ActiveMask = 1) or (ActiveMask = 2)) then
        FRepeatAt := Tick + ShelfRepeatDelay(Tick - FRepeatSince)
      else
        FRepeatAt := Tick + 130;
    end
    else if ActiveMask <> FHeld then
    begin
      FRepeatSince := Tick;
      FRepeatAt := Tick + 400;
    end;
    FHeld := ActiveMask;
    for var I := 0 to 15 do
      if Pressed and (Cardinal(1) shl I) <> 0 then
        Exit(I);
  finally
    Seen.Free;
  end;
end;

function TLibraryNavigation.Hint(Command: Integer): string;
const
  Keyboard: array[0..9] of string = ('Left', 'Right', 'Enter', 'Esc', 'X', 'Y', 'PgUp', 'PgDn', 'Space', 'F2');
  Xbox: array[0..9] of string = ('D-pad', 'D-pad', 'A', 'B', 'X', 'Y', 'LB', 'RB', 'Start', 'Back');
  Sony: array[0..9] of string = ('D-pad', 'D-pad', 'Cross', 'Circle', 'Square', 'Triangle', 'L1', 'R1', 'Options', 'Share');
  Generic: array[0..9] of string = ('D-pad', 'D-pad', '1', '2', '3', '4', '5', '6', '10', '9');
begin
  if (Command < 0) or (Command > 9) then
    Exit('');
  if FDevice.Kind <> TInputDeviceKind.Controller then
    Exit(Keyboard[Command]);
  if FDevice.Id.Contains(':xinput:') or (FDevice.Id = 'mobile:default') then
    Exit(Xbox[Command]);
  if FDevice.VendorId = $054C then
    Exit(Sony[Command]);
  if (FDevice.VendorId = $046D) and not FDevice.Id.StartsWith('linux:') and
    not FDevice.Id.StartsWith('android:') and
    ((FDevice.ProductId = $C216) or (FDevice.ProductId = $C218) or (FDevice.ProductId = $C219)) then
    case Command of
      2:
        Exit('2');
      3:
        Exit('3');
      4:
        Exit('1');
      5:
        Exit('4');
    end;
  if FDevice.VendorId = $2DC8 then
    case Command of
      2:
        Exit('B');
      3:
        Exit('A');
      4:
        Exit('Y');
      5:
        Exit('X');
      6:
        Exit('L');
      7:
        Exit('R');
      8:
        Exit('Start');
      9:
        Exit('Select');
    end;
  if FDevice.Id.StartsWith('android:') or FDevice.Id.StartsWith('linux:') or FDevice.Id.StartsWith('ios:gc:') or
    ((FDevice.VendorId = $057E) and (FDevice.ProductId = $2009)) then
    Exit(Xbox[Command]);
  Result := Generic[Command];
end;

end.

