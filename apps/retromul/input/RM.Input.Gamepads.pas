unit RM.Input.Gamepads;

interface

uses
  System.SysUtils, System.Generics.Collections, System.IniFiles, FMXInput;

{$SCOPEDENUMS ON}
type
  TGamepadButton = FMXInput.TGamepadButton;

  TGamepadAxis = FMXInput.TGamepadAxis;

  TGamepadProfile = (Unknown, XInput, Android, Evdev, SonyHid, LogitechHid, Apple);

  TGamepadBackend = class(TInputBackend)
  private
    FNative: TInputBackend;
    FOwnsNative: Boolean;
    FSlots: array[0..11] of string;
    FGameplayPoll, FCaptureHeld: Boolean;
    FKeyPresses: set of Byte;
    FLastRawValues, FLastValues: TArray<TInputValue>;
    FStartBindings: TArray<TInputBinding>;
    FBlockedDigital: TDictionary<string, Boolean>;
    FBlockedStart: TList<TInputBinding>;
    procedure SyncDevices;
    procedure CaptureDigital(const Values: TArray<TInputValue>);
    procedure CaptureStart(const Values: TArray<TInputValue>; const Bindings: TArray<TInputBinding>);
    function FilterDigital(const Values: TArray<TInputValue>): TArray<TInputValue>;
    function FilterStart(const Values: TArray<TInputValue>): TArray<TInputValue>;
  public
    constructor Create(Native: TInputBackend; OwnsNative: Boolean = True);
    destructor Destroy; override;
    procedure Refresh; override;
    procedure RefreshIfNeeded; override;
    function Poll: TArray<TInputValue>; override;
    procedure Reset; override;
    function ResolveSource(const Id: string): string;
    function SetRumble(const DeviceId: string; LowFrequency, HighFrequency: Word; DurationMs: UInt16): Boolean; override;
    procedure StopRumble(const DeviceId: string = ''); override;
  end;

  TAnalogButtonRamp = record
    Started: UInt64;
    Down: Boolean;
  end;

  TGamepadInputManager = class(TInputManager)
  private
    FGamepads: TGamepadBackend;
    FRamps: TDictionary<Integer, TAnalogButtonRamp>;
    FRampDuration: Integer;
    function AnalogStartBindings(const Actions: TArray<Integer>): TArray<TInputBinding>;
  protected
    function AnalogTick: UInt64; virtual;
  public
    AnalogRampMilliseconds: Integer;
    SteeringAutoCenter: Boolean;
    constructor Create(Native: TInputBackend);
    destructor Destroy; override;
    procedure QueueKeyPress(Hid: Integer);
    procedure PollGameplay(CaptureHeld: Boolean; const StartActions: TArray<Integer>);
    procedure SuppressCurrentInputs(const StartActions: TArray<Integer>);
    procedure ResetAnalogRamps;
    procedure LoadAnalogSettings(Ini: TCustomIniFile);
    function DigitalAnalogAmount(Action: Integer; Down: Boolean): Single;
    function ResolveSource(const Id: string): string;
  end;

function GamepadProfile(const Device: TInputDevice): TGamepadProfile;

function NormalizeGamepadValue(const Device: TInputDevice; const Raw: TInputValue; out Value: TInputValue): Boolean;

function StandardGamepadId(Port: Integer): string;

function StandardGamepadPort(const Id: string): Integer;

function IsStandardGamepadId(const Id: string): Boolean;

function StandardGamepadSource(const PhysicalId: string): string;

function ResolveGamepadSource(Input: TInputManager; const Id: string): string;

function XInputBindingCaption(const Binding: TInputBinding): string;

function StandardGamepadCaption(const Binding: TInputBinding): string;

// Constructors operate on opaque action IDs; console layouts belong to the
// platform registration modules.
procedure AddStandardButton(Input: TInputManager; Port, Action: Integer; Button: TGamepadButton);

procedure AddStandardAxis(Input: TInputManager; Port, Action: Integer; Axis: TGamepadAxis; Direction: Integer);

procedure AddStandardTrigger(Input: TInputManager; Port, Action: Integer; Left: Boolean);

procedure AddStandardStick(Input: TInputManager; Port: Integer; Right: Boolean; const Actions: array of Integer);

procedure AddStandardDirection(Input: TInputManager; Port, Action: Integer; Direction: Integer; Stick: Boolean);

implementation

uses
  System.Math, System.Classes;

procedure AddStandardButton(Input: TInputManager; Port, Action: Integer; Button: TGamepadButton);
begin
  Input.AddBinding(TInputBinding.Create(Action, TInputValue.Create(StandardGamepadId(Port), TInputElementKind.Button, Ord(Button), 1)));
end;

procedure AddStandardAxis(Input: TInputManager; Port, Action: Integer; Axis: TGamepadAxis; Direction: Integer);
begin
  var B := Default(TInputBinding);
  B.Action := Action;
  B.DeviceId := StandardGamepadId(Port);
  B.Kind := TInputElementKind.Axis;
  B.Code := Ord(Axis);
  B.Direction := Direction;
  B.PressThreshold := 0.55;
  B.ReleaseThreshold := 0.40;
  if Axis in [TGamepadAxis.LeftTrigger, TGamepadAxis.RightTrigger] then
    B.AxisOrigin := -1;
  Input.AddBinding(B);
end;

procedure AddStandardTrigger(Input: TInputManager; Port, Action: Integer; Left: Boolean);
begin
  if Left then
  begin
    AddStandardAxis(Input, Port, Action, TGamepadAxis.LeftTrigger, 1);
    AddStandardButton(Input, Port, Action, TGamepadButton.LeftTrigger);
  end
  else
  begin
    AddStandardAxis(Input, Port, Action, TGamepadAxis.RightTrigger, 1);
    AddStandardButton(Input, Port, Action, TGamepadButton.RightTrigger);
  end;
end;

procedure AddStandardStick(Input: TInputManager; Port: Integer; Right: Boolean; const Actions: array of Integer);
begin
  if Length(Actions) <> 4 then
    raise EArgumentException.Create('Stick needs up/down/left/right actions');
  var X := TGamepadAxis.LeftX;
  var Y := TGamepadAxis.LeftY;
  if Right then
  begin
    X := TGamepadAxis.RightX;
    Y := TGamepadAxis.RightY;
  end;
  AddStandardAxis(Input, Port, Actions[0], Y, -1);
  AddStandardAxis(Input, Port, Actions[1], Y, 1);
  AddStandardAxis(Input, Port, Actions[2], X, -1);
  AddStandardAxis(Input, Port, Actions[3], X, 1);
end;

procedure AddStandardDirection(Input: TInputManager; Port, Action: Integer; Direction: Integer; Stick: Boolean);
const
  Buttons: array[0..3] of TGamepadButton = (TGamepadButton.Up, TGamepadButton.Down, TGamepadButton.Left, TGamepadButton.Right);
  Hats: array[0..3] of Integer = (0, 4, 6, 2);
begin
  AddStandardButton(Input, Port, Action, Buttons[Direction]);
  var Axis := TGamepadAxis.DpadX;
  var Sign := 1;
  if Direction < 2 then
    Axis := TGamepadAxis.DpadY;
  if Direction in [0, 2] then
    Sign := -1;
  AddStandardAxis(Input, Port, Action, Axis, Sign);
  var B := TInputBinding.Create(Action, TInputValue.Create(StandardGamepadId(Port), TInputElementKind.Hat, 0, Hats[Direction]));
  Input.AddBinding(B);
  if Stick then
  begin
    Axis := TGamepadAxis.LeftX;
    if Direction < 2 then
      Axis := TGamepadAxis.LeftY;
    AddStandardAxis(Input, Port, Action, Axis, Sign);
  end;
end;

const
  SlotPrefix = 'retromul:gamepad:slot:';
  SourcePrefix = 'retromul:gamepad:source:';

function StandardGamepadId(Port: Integer): string;
begin
  Result := SlotPrefix + IntToStr(Port + 1);
end;

function StandardGamepadPort(const Id: string): Integer;
begin
  Result := -1;
  if Id.StartsWith(SlotPrefix) then
    Result := StrToIntDef(Id.Substring(Length(SlotPrefix)), 0) - 1;
  if (Result < 0) or (Result > 11) then
    Result := -1;
end;

function StandardGamepadSource(const PhysicalId: string): string;
begin
  Result := SourcePrefix + PhysicalId;
end;

function IsStandardGamepadId(const Id: string): Boolean;
begin
  Result := (StandardGamepadPort(Id) >= 0) or Id.StartsWith(SourcePrefix);
end;

function HasElement(const D: TInputDevice; Kind: TInputElementKind; Code: Integer): Boolean;
begin
  for var E in D.Elements do
    if (E.Kind = Kind) and (E.Code = Code) then
      Exit(True);
  Result := False;
end;

function GamepadProfile(const Device: TInputDevice): TGamepadProfile;
begin
  Result := TGamepadProfile.Unknown;
  if Device.Kind <> TInputDeviceKind.Controller then
    Exit;
  // Backend namespaces take precedence: Sony in XInput/evdev is already translated.
  if Device.Id.Contains(':xinput:') then
    Exit(TGamepadProfile.XInput);
  if Device.Id.StartsWith('ios:gc:') then
    Exit(TGamepadProfile.Apple);
  if Device.Id.StartsWith('android:') then
    Exit(TGamepadProfile.Android);
  if Device.Id.StartsWith('linux:') then
    Exit(TGamepadProfile.Evdev);
  if Device.VendorId = $054C then
    case Device.ProductId of
      $05C4, $09CC, $0CE6, $0DF2:
        Exit(TGamepadProfile.SonyHid);
    end;
  if Device.VendorId = $046D then
    case Device.ProductId of
      $C216, $C218, $C219:
        Exit(TGamepadProfile.LogitechHid);
    end;
end;

function NormalizeGamepadValue(const Device: TInputDevice; const Raw: TInputValue; out Value: TInputValue): Boolean;
var
  Code: Integer;
  Profile: TGamepadProfile;

  procedure Button(B: TGamepadButton);
  begin
    Code := Ord(B);
  end;

  procedure Axis(A: TGamepadAxis);
  begin
    Code := Ord(A);
  end;

begin
  Value := Raw;
  Code := -1;
  if (Raw.DeviceId <> Device.Id) or not Device.Available then
    Exit(False);
  Profile := GamepadProfile(Device);
  if Profile = TGamepadProfile.Unknown then
    Exit(False);
  if Profile = TGamepadProfile.Apple then
    Exit(((Raw.Kind = TInputElementKind.Button) and (Raw.Code >= 0) and (Raw.Code <= Ord(High(TGamepadButton)))) or
      ((Raw.Kind = TInputElementKind.Axis) and (Raw.Code >= 0) and (Raw.Code <= Ord(High(TGamepadAxis)))));
  if Raw.Kind = TInputElementKind.Hat then
  begin
    Value.Code := 0;
    Exit(True);
  end;
  if Raw.Kind = TInputElementKind.Button then
  begin
    case Profile of
      TGamepadProfile.XInput:
        case Raw.Code of
          0:
            Button(TGamepadButton.Up);
          1:
            Button(TGamepadButton.Down);
          2:
            Button(TGamepadButton.Left);
          3:
            Button(TGamepadButton.Right);
          4:
            Button(TGamepadButton.Start);
          5:
            Button(TGamepadButton.Select);
          6:
            Button(TGamepadButton.LeftStick);
          7:
            Button(TGamepadButton.RightStick);
          8:
            Button(TGamepadButton.LeftShoulder);
          9:
            Button(TGamepadButton.RightShoulder);
          10:
            Button(TGamepadButton.Home);
          12:
            Button(TGamepadButton.South);
          13:
            Button(TGamepadButton.East);
          14:
            Button(TGamepadButton.West);
          15:
            Button(TGamepadButton.North);
        end;
      TGamepadProfile.Android:
        case Raw.Code of
          19:
            Button(TGamepadButton.Up);
          20:
            Button(TGamepadButton.Down);
          21:
            Button(TGamepadButton.Left);
          22:
            Button(TGamepadButton.Right);
          96:
            Button(TGamepadButton.South);
          97:
            Button(TGamepadButton.East);
          99:
            Button(TGamepadButton.West);
          100:
            Button(TGamepadButton.North);
          102:
            Button(TGamepadButton.LeftShoulder);
          103:
            Button(TGamepadButton.RightShoulder);
          104:
            if not HasElement(Device, TInputElementKind.Axis, 17) and not HasElement(Device, TInputElementKind.Axis, 23) then
              Button(TGamepadButton.LeftTrigger);
          105:
            if not HasElement(Device, TInputElementKind.Axis, 18) and not HasElement(Device, TInputElementKind.Axis, 22) then
              Button(TGamepadButton.RightTrigger);
          106:
            Button(TGamepadButton.LeftStick);
          107:
            Button(TGamepadButton.RightStick);
          108:
            Button(TGamepadButton.Start);
          109:
            Button(TGamepadButton.Select);
          3, 82, 110:
            Button(TGamepadButton.Home);
        end;
      TGamepadProfile.Evdev:
        case Raw.Code of
          $130:
            Button(TGamepadButton.South);
          $131:
            Button(TGamepadButton.East);
          $134:
            Button(TGamepadButton.West);
          $133:
            Button(TGamepadButton.North);
          $136:
            Button(TGamepadButton.LeftShoulder);
          $137:
            Button(TGamepadButton.RightShoulder);
          $138:
            if not HasElement(Device, TInputElementKind.Axis, 2) then
              Button(TGamepadButton.LeftTrigger);
          $139:
            if not HasElement(Device, TInputElementKind.Axis, 5) then
              Button(TGamepadButton.RightTrigger);
          $13A:
            Button(TGamepadButton.Select);
          $13B:
            Button(TGamepadButton.Start);
          $13C:
            Button(TGamepadButton.Home);
          $13D:
            Button(TGamepadButton.LeftStick);
          $13E:
            Button(TGamepadButton.RightStick);
          $220:
            Button(TGamepadButton.Up);
          $221:
            Button(TGamepadButton.Down);
          $222:
            Button(TGamepadButton.Left);
          $223:
            Button(TGamepadButton.Right);
        end;
      TGamepadProfile.SonyHid, TGamepadProfile.LogitechHid:
        case Raw.Code of
          1:
            Button(TGamepadButton.West);
          2:
            Button(TGamepadButton.South);
          3:
            Button(TGamepadButton.East);
          4:
            Button(TGamepadButton.North);
          5:
            Button(TGamepadButton.LeftShoulder);
          6:
            Button(TGamepadButton.RightShoulder);
          7:
            if (Profile <> TGamepadProfile.SonyHid) or not HasElement(Device, TInputElementKind.Axis, $33) then
              Button(TGamepadButton.LeftTrigger);
          8:
            if (Profile <> TGamepadProfile.SonyHid) or not HasElement(Device, TInputElementKind.Axis, $34) then
              Button(TGamepadButton.RightTrigger);
          9:
            Button(TGamepadButton.Select);
          10:
            Button(TGamepadButton.Start);
          11:
            Button(TGamepadButton.LeftStick);
          12:
            Button(TGamepadButton.RightStick);
          13:
            Button(TGamepadButton.Home);
        end;
    end;
  end
  else if Raw.Kind = TInputElementKind.Axis then
  begin
    case Profile of
      TGamepadProfile.XInput:
        case Raw.Code of
          0:
            Axis(TGamepadAxis.LeftX);
          1:
            begin
              Axis(TGamepadAxis.LeftY);
              Value.Value := -Raw.Value;
            end;
          2:
            Axis(TGamepadAxis.RightX);
          3:
            begin
              Axis(TGamepadAxis.RightY);
              Value.Value := -Raw.Value;
            end;
          4:
            begin
              Axis(TGamepadAxis.LeftTrigger);
              Value.Value := Raw.Value * 2 - 1;
            end;
          5:
            begin
              Axis(TGamepadAxis.RightTrigger);
              Value.Value := Raw.Value * 2 - 1;
            end;
        end;
      TGamepadProfile.Android:
        case Raw.Code of
          0:
            Axis(TGamepadAxis.LeftX);
          1:
            Axis(TGamepadAxis.LeftY);
          11:
            Axis(TGamepadAxis.RightX);
          14:
            Axis(TGamepadAxis.RightY);
          12:
            if not HasElement(Device, TInputElementKind.Axis, 11) then
              Axis(TGamepadAxis.RightX);
          13:
            if not HasElement(Device, TInputElementKind.Axis, 14) then
              Axis(TGamepadAxis.RightY);
          17:
            Axis(TGamepadAxis.LeftTrigger);
          18:
            Axis(TGamepadAxis.RightTrigger);
          23:
            if not HasElement(Device, TInputElementKind.Axis, 17) then
              Axis(TGamepadAxis.LeftTrigger);
          22:
            if not HasElement(Device, TInputElementKind.Axis, 18) then
              Axis(TGamepadAxis.RightTrigger);
          15:
            Axis(TGamepadAxis.DpadX);
          16:
            Axis(TGamepadAxis.DpadY);
        end;
      TGamepadProfile.Evdev:
        case Raw.Code of
          0:
            Axis(TGamepadAxis.LeftX);
          1:
            Axis(TGamepadAxis.LeftY);
          3:
            Axis(TGamepadAxis.RightX);
          4:
            Axis(TGamepadAxis.RightY);
          2:
            Axis(TGamepadAxis.LeftTrigger);
          5:
            Axis(TGamepadAxis.RightTrigger);
          $10:
            Axis(TGamepadAxis.DpadX);
          $11:
            Axis(TGamepadAxis.DpadY);
        end;
      TGamepadProfile.SonyHid:
        case Raw.Code of
          $30:
            Axis(TGamepadAxis.LeftX);
          $31:
            Axis(TGamepadAxis.LeftY);
          $32:
            Axis(TGamepadAxis.RightX);
          $35:
            Axis(TGamepadAxis.RightY);
          $33:
            Axis(TGamepadAxis.LeftTrigger);
          $34:
            Axis(TGamepadAxis.RightTrigger);
        end;
      TGamepadProfile.LogitechHid:
        case Raw.Code of
          $30:
            Axis(TGamepadAxis.LeftX);
          $31:
            Axis(TGamepadAxis.LeftY);
        end;
    end;
    Value.Value := EnsureRange(Value.Value, -1.0, 1.0);
  end;
  Value.Code := Code;
  Result := Code >= 0;
end;

constructor TGamepadBackend.Create(Native: TInputBackend; OwnsNative: Boolean);
begin
  inherited Create;
  if Native = nil then
    raise EArgumentNilException.Create('Native');
  FNative := Native;
  FOwnsNative := OwnsNative;
  FBlockedDigital := TDictionary<string, Boolean>.Create;
  FBlockedStart := TList<TInputBinding>.Create;
  DeviceListMode := Native.DeviceListMode;
  SyncDevices;
end;

destructor TGamepadBackend.Destroy;
begin
  FBlockedStart.Free;
  FBlockedDigital.Free;
  if FOwnsNative then
    FNative.Free;
  inherited;
end;

procedure TGamepadBackend.SyncDevices;
begin
  FDevices := FNative.Devices;
  for var I := 0 to High(FSlots) do
  begin
    var Found := False;
    for var D in FDevices do
      if (D.Id = FSlots[I]) and D.Available and (GamepadProfile(D) <> TGamepadProfile.Unknown) then
        Found := True;
    if not Found then
      FSlots[I] := '';
  end;
  for var D in FDevices do
    if D.Available and (GamepadProfile(D) <> TGamepadProfile.Unknown) then
    begin
      var Found := False;
      for var Id in FSlots do
        if Id = D.Id then
          Found := True;
      if not Found then
        for var I := 0 to High(FSlots) do
          if FSlots[I] = '' then
          begin
            FSlots[I] := D.Id;
            Break;
          end;
    end;
end;

procedure TGamepadBackend.Refresh;
begin
  FNative.Refresh;
  SyncDevices;
end;

procedure TGamepadBackend.RefreshIfNeeded;
begin
  FNative.RefreshIfNeeded;
  SyncDevices;
end;

procedure TGamepadBackend.Reset;
begin
  FKeyPresses := [];
  FNative.Reset;
end;

function DigitalDown(const Value: TInputValue): Boolean;
begin
  Result := (Value.Kind in [TInputElementKind.Key, TInputElementKind.Button]) and
    (Value.Value > 0.5);
end;

function SameInput(const Binding: TInputBinding; const Value: TInputValue): Boolean;
begin
  Result := (Binding.Kind = Value.Kind) and (Binding.Code = Value.Code) and
    (Binding.DeviceId = Value.DeviceId);
end;

function AnalogStartDown(const Binding: TInputBinding; Value, Threshold: Single): Boolean;
begin
  if Binding.Kind = TInputElementKind.Axis then
  begin
    var Travel := 1.0 - Binding.AxisOrigin * Binding.Direction;
    Result := (Travel > 0) and ((Value - Binding.AxisOrigin) * Binding.Direction >= Threshold * Travel);
  end
  else
  begin
    var Direction := Round(Value);
    // Match FMXInput's hat binding, including a cardinal direction held diagonally.
    Result := (Direction >= 0) and ((Direction = Binding.Direction) or
      (((Binding.Direction and 1) = 0) and
      (((Direction + 1) mod 8 = Binding.Direction) or ((Direction + 7) mod 8 = Binding.Direction))));
  end;
end;

procedure TGamepadBackend.CaptureDigital(const Values: TArray<TInputValue>);
begin
  FBlockedDigital.Clear;
  for var Value in Values do
    if DigitalDown(Value) then
      FBlockedDigital.AddOrSetValue(InputValueKey(Value.DeviceId, Value.Kind, Value.Code), True);
end;

procedure TGamepadBackend.CaptureStart(const Values: TArray<TInputValue>; const Bindings: TArray<TInputBinding>);
begin
  FBlockedStart.Clear;
  for var Binding in Bindings do
    for var Value in Values do
      if SameInput(Binding, Value) and AnalogStartDown(Binding, Value.Value, Binding.PressThreshold) then
      begin
        FBlockedStart.Add(Binding);
        Break;
      end;
end;

function TGamepadBackend.FilterDigital(const Values: TArray<TInputValue>): TArray<TInputValue>;
begin
  if FBlockedDigital.Count = 0 then
    Exit(Values);
  var PreviouslyHeld := FBlockedDigital.Keys.ToArray;
  for var Key in PreviouslyHeld do
    FBlockedDigital[Key] := False;
  SetLength(Result, Length(Values));
  var Count := 0;
  for var Value in Values do
  begin
    if DigitalDown(Value) then
    begin
      var Key := InputValueKey(Value.DeviceId, Value.Kind, Value.Code);
      if FBlockedDigital.ContainsKey(Key) then
      begin
        FBlockedDigital[Key] := True;
        Continue;
      end;
    end;
    Result[Count] := Value;
    Inc(Count);
  end;
  SetLength(Result, Count);
  // An absent value (sparse keyboard, unplugged device) also means released.
  for var Key in PreviouslyHeld do
    if not FBlockedDigital[Key] then
      FBlockedDigital.Remove(Key);
end;

function TGamepadBackend.FilterStart(const Values: TArray<TInputValue>): TArray<TInputValue>;
begin
  if FBlockedStart.Count = 0 then
    Exit(Values);
  for var I := FBlockedStart.Count - 1 downto 0 do
  begin
    var Binding := FBlockedStart[I];
    var StillHeld := False;
    for var Value in Values do
      if SameInput(Binding, Value) and AnalogStartDown(Binding, Value.Value, Binding.ReleaseThreshold) then
      begin
        StillHeld := True;
        Break;
      end;
    if not StillHeld then
      FBlockedStart.Delete(I);
  end;
  SetLength(Result, Length(Values));
  var Count := 0;
  for var Value in Values do
  begin
    var Blocked := False;
    for var Binding in FBlockedStart do
      if SameInput(Binding, Value) then
      begin
        Blocked := True;
        Break;
      end;
    if not Blocked then
    begin
      Result[Count] := Value;
      Inc(Count);
    end;
  end;
  SetLength(Result, Count);
end;

function TGamepadBackend.Poll: TArray<TInputValue>;
begin
  // Keep raw values first so manual capture always records the native source.
  // Alias streams are values only: device pickers still list each real pad once.
  Result := FNative.Poll;
  // A short tap can end before the next device poll. Merge only with
  // the aggregate keyboard, never with an individually selected device.
  if FGameplayPoll and not FCaptureHeld and (FKeyPresses <> []) then
  begin
    for var V in Result do
      if (V.Kind = TInputElementKind.Key) and (V.DeviceId = SystemKeyboardId) and
        (V.Value > 0.5) and (V.Code >= 0) and (V.Code <= 255) then
        Exclude(FKeyPresses, Byte(V.Code));
    for var K in FKeyPresses do
      Result := Result + [TInputValue.Create(SystemKeyboardId, TInputElementKind.Key, K, 1)];
  end;
  FKeyPresses := [];
  if FGameplayPoll then
  begin
    FLastRawValues := Result;
    if FCaptureHeld then
      CaptureDigital(Result);
    // Suppress the native button before it can create slot and source aliases.
    Result := FilterDigital(Result);
  end;
  SyncDevices;
  var Extra := TList<TInputValue>.Create;
  try
    for var V in Result do
      for var D in FDevices do
        if D.Id = V.DeviceId then
        begin
          var N: TInputValue;
          if not NormalizeGamepadValue(D, V, N) then
            Break;
          N.DeviceId := StandardGamepadSource(D.Id);
          Extra.Add(N);
          for var I := 0 to High(FSlots) do
            if FSlots[I] = D.Id then
            begin
              N.DeviceId := StandardGamepadId(I);
              Extra.Add(N);
              Break;
            end;
          Break;
        end;
    Result := Result + Extra.ToArray;
  finally
    Extra.Free;
  end;
  if FGameplayPoll then
  begin
    FLastValues := Result;
    if FCaptureHeld then
      CaptureStart(Result, FStartBindings);
    Result := FilterStart(Result);
  end;
end;

function TGamepadBackend.ResolveSource(const Id: string): string;
begin
  Result := Id;
  var Port := StandardGamepadPort(Id);
  if Port >= 0 then
    Exit(FSlots[Port]);
  if Id.StartsWith(SourcePrefix) then
    Result := Id.Substring(Length(SourcePrefix));
end;

function TGamepadBackend.SetRumble(const DeviceId: string; LowFrequency, HighFrequency: Word; DurationMs: UInt16): Boolean;
begin
  var Id := ResolveSource(DeviceId);
  Result := (Id <> '') and FNative.SetRumble(Id, LowFrequency, HighFrequency, DurationMs);
end;

procedure TGamepadBackend.StopRumble(const DeviceId: string);
begin
  var Id := ResolveSource(DeviceId);
  if (DeviceId = '') or (Id <> '') then
    FNative.StopRumble(Id);
end;

constructor TGamepadInputManager.Create(Native: TInputBackend);
begin
  FGamepads := TGamepadBackend.Create(Native);
  inherited Create(FGamepads);
  FRamps := TDictionary<Integer, TAnalogButtonRamp>.Create;
  LoadAnalogSettings(nil);
end;

destructor TGamepadInputManager.Destroy;
begin
  FRamps.Free;
  inherited;
end;

function TGamepadInputManager.AnalogStartBindings(const Actions: TArray<Integer>): TArray<TInputBinding>;
begin
  Result := nil;
  for var Binding in Bindings do
    if Binding.Kind in [TInputElementKind.Axis, TInputElementKind.Hat] then
      for var Action in Actions do
        if Binding.Action = Action then
        begin
          Result := Result + [Binding];
          Break;
        end;
end;

procedure TGamepadInputManager.QueueKeyPress(Hid: Integer);
begin
  if (Hid > 0) and (Hid <= 255) then
    Include(FGamepads.FKeyPresses, Byte(Hid));
end;

procedure TGamepadInputManager.PollGameplay(CaptureHeld: Boolean; const StartActions: TArray<Integer>);
begin
  if CaptureHeld then
    FGamepads.FStartBindings := AnalogStartBindings(StartActions);
  FGamepads.FGameplayPoll := True;
  FGamepads.FCaptureHeld := CaptureHeld;
  try
    Poll;
  finally
    FGamepads.FGameplayPoll := False;
    FGamepads.FCaptureHeld := False;
    FGamepads.FStartBindings := nil;
  end;
end;

procedure TGamepadInputManager.SuppressCurrentInputs(const StartActions: TArray<Integer>);
begin
  // A Start press that resumed the game belongs to this poll. The next one may
  // already contain a new key press that should reach the game.
  FGamepads.CaptureDigital(FGamepads.FLastRawValues);
  FGamepads.CaptureStart(FGamepads.FLastValues, AnalogStartBindings(StartActions));
end;

function TGamepadInputManager.AnalogTick: UInt64;
begin
  Result := TThread.GetTickCount64;
end;

procedure TGamepadInputManager.LoadAnalogSettings(Ini: TCustomIniFile);
begin
  AnalogRampMilliseconds := 160;
  SteeringAutoCenter := False;
  if Ini <> nil then
  begin
    AnalogRampMilliseconds := EnsureRange(Ini.ReadInteger('AnalogControls', 'ButtonRampMs', 160), 0, 5000);
    SteeringAutoCenter := Ini.ReadBool('AnalogControls', 'SteeringAutoCenter', False);
  end;
  ResetAnalogRamps;
end;

procedure TGamepadInputManager.ResetAnalogRamps;
begin
  FRamps.Clear;
end;

function TGamepadInputManager.DigitalAnalogAmount(Action: Integer; Down: Boolean): Single;
begin
  var Duration := EnsureRange(AnalogRampMilliseconds, 0, 5000);
  if (FRampDuration <> Duration) or not Enabled or Capturing then
  begin
    FRamps.Clear;
    FRampDuration := Duration;
  end;
  if not Enabled or Capturing then
    Down := False;
  if not Down then
  begin
    FRamps.Remove(Action);
    Exit(0);
  end;
  if Duration = 0 then
    Exit(1);
  var Tick := AnalogTick;
  var Ramp: TAnalogButtonRamp;
  if not FRamps.TryGetValue(Action, Ramp) then
  begin
    Ramp.Started := Tick;
    Ramp.Down := True;
    FRamps.Add(Action, Ramp);
  end;
  Result := Min(1.0, (Tick - Ramp.Started) / Duration);
end;

function TGamepadInputManager.ResolveSource(const Id: string): string;
begin
  Result := FGamepads.ResolveSource(Id);
end;

function ResolveGamepadSource(Input: TInputManager; const Id: string): string;
begin
  if Input is TGamepadInputManager then
    Exit(TGamepadInputManager(Input).ResolveSource(Id));
  if Id.StartsWith(SourcePrefix) then
    Exit(Id.Substring(Length(SourcePrefix)));
  if StandardGamepadPort(Id) >= 0 then
    Exit('');
  Result := Id;
end;

function XInputBindingCaption(const Binding: TInputBinding): string;
const
  Buttons: array[TGamepadButton] of string = ('A', 'B', 'X', 'Y', 'LB', 'RB',
    'LT', 'RT', 'Back', 'Start', 'LS', 'RS', 'Home', '↑', '↓', '←', '→');
  Axes: array[TGamepadAxis] of string = ('LS X', 'LS Y', 'RS X', 'RS Y', 'LT', 'RT', 'D-pad X', 'D-pad Y');
begin
  Result := '';
  if not Binding.DeviceId.StartsWith('windows:xinput:') then
    Exit;
  var Device := Default(TInputDevice);
  Device.Id := Binding.DeviceId;
  Device.Kind := TInputDeviceKind.Controller;
  Device.Available := True;
  var Value: TInputValue;
  if not NormalizeGamepadValue(Device, TInputValue.Create(Device.Id, Binding.Kind,
    Binding.Code, Binding.Direction), Value) then
    Exit;
  if Value.Kind = TInputElementKind.Button then
    Result := Buttons[TGamepadButton(Value.Code)]
  else if Value.Kind = TInputElementKind.Axis then
  begin
    Result := Axes[TGamepadAxis(Value.Code)];
    if Binding.Direction < 0 then
      Result := Result + ' (−)'
    else if (Binding.Direction > 0) and (Binding.Code < 4) then
      Result := Result + ' (+)';
  end;
end;

function StandardGamepadCaption(const Binding: TInputBinding): string;
const
  Buttons: array[TGamepadButton] of string = ('A / Cross', 'B / Circle', 'X / Square', 'Y / Triangle',
    'L1', 'R1', 'L2', 'R2', 'Select / Back', 'Start', 'L3', 'R3', 'Home', '↑', '↓', '←', '→');
  Axes: array[TGamepadAxis] of string = ('LS X', 'LS Y', 'RS X', 'RS Y', 'L2', 'R2', 'D-pad X', 'D-pad Y');
begin
  Result := '';
  if not IsStandardGamepadId(Binding.DeviceId) then
    Exit;
  if (Binding.Kind = TInputElementKind.Button) and (Binding.Code >= 0) and (Binding.Code <= Ord(High(TGamepadButton))) then
    Result := Buttons[TGamepadButton(Binding.Code)]
  else if (Binding.Kind = TInputElementKind.Axis) and (Binding.Code >= 0) and (Binding.Code <= Ord(High(TGamepadAxis))) then
    Result := Axes[TGamepadAxis(Binding.Code)] + ' ' + IntToStr(Binding.Direction)
  else if Binding.Kind = TInputElementKind.Hat then
    Result := 'D-pad ' + IntToStr(Binding.Direction);
end;

end.

