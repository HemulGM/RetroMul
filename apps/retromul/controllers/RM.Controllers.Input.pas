unit RM.Controllers.Input;

{$I ..\RM.Mobile.inc}

interface

uses
  System.Classes, System.UITypes, FMX.Types, Core.Emulation, RM.Controllers.Base,
  RM.Input.Runtime, RM.LibraryNavigation
  {$IF not Defined(LINUX)}
    , System.Sensors
  {$ENDIF};

type
  TInputController = class(TMainController)
  private
    FMenuShortcut: TGamepadMenuShortcut;
    {$IFNDEF ISMOBILE}
    F11Down: Boolean;
    {$ENDIF}
    {$IF Defined(LINUX)}
    FShortcutHeld, FShortcutPressed: set of Byte;
    {$ENDIF}
    function RuntimeContext: TInputRuntimeContext;
    function StartActions: TArray<Integer>;
    procedure PeripheralChanged(Sender: TObject);
  public
    procedure InitializePeripherals;
    procedure FinalizePeripherals;
    procedure InitializeHostInput;
    procedure PollRumble;
    procedure SyncMotionSensor;
    procedure PollMotionSensor;
    {$IF not Defined(LINUX)}
    procedure ChooseMotionSensor(Sender: TObject; const Sensors: TSensorArray; var ChoseSensorIndex: Integer);
    {$ENDIF}
    procedure LoadHostInput(const SystemId: string);
    procedure ReloadHostInputBindings;
    procedure PollHostInput;
    procedure FormTouch(Sender: TObject; const Touches: TTouches; const Action: TTouchAction);
    procedure FormKeyDown(Sender: TObject; var Key: Word; var KeyChar: WideChar; Shift: TShiftState);
    procedure FormKeyUp(Sender: TObject; var Key: Word; var KeyChar: WideChar; Shift: TShiftState);
    procedure ForwardKeyState(Code: Word; Pressed: Boolean);
    procedure GamepadChanged(Sender: TObject);
    function CombinedGamepadInput: TEmulatorInput;
    procedure UpdatePeripheralInput;
    procedure UpdatePeripheralFeedback;
    procedure ImageCanvasMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
    procedure ImageCanvasMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Single);
    procedure ImageCanvasMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
    procedure SelectTapeFile(const FileName: string);
  end;

implementation

uses
  System.SysUtils, System.Types, System.IOUtils, System.Math, FMX.Forms,
  FMX.Objects, FMX.Dialogs, FMX.Platform, FMX.VirtualKeyboard, FMX.Edit,
  FMX.OpenDialog, FMXInput, RM.Input, RM.Input.Gamepads, RM.Rumble,
  Core.InputConfig, RM.Gamepad, RM.Dialogs, RM.Styles
  {$IF not Defined(LINUX)}
    , System.Sensors.Components
  {$ENDIF}
  {$IFDEF ANDROID}
    , Androidapi.Helpers, Androidapi.JNI.App,
    Androidapi.JNI.GraphicsContentViewText, Androidapi.JNI.Embarcadero,
    Androidapi.Input, RM.DocumentTransfer.Android
  {$ENDIF};

function IsPhysicalLibraryKeyboard(Key: Word): Boolean;
begin
  {$IFDEF ANDROID}
  Result := False;
  var Event := TJFMXNativeActivity.Wrap(TAndroidHelper.Activity).getLastEvent;
  if Event = nil then
    Exit;
  var Device := Event.getDevice;
  if (Device = nil) or Device.isVirtual or
    (Device.getKeyboardType <> TJInputDevice.JavaClass.KEYBOARD_TYPE_ALPHABETIC) then
    Exit;
  var Source := Event.getSource;
  Result := ((Source and AINPUT_SOURCE_GAMEPAD) <> AINPUT_SOURCE_GAMEPAD) and
    ((Source and AINPUT_SOURCE_JOYSTICK) <> AINPUT_SOURCE_JOYSTICK);
  {$ELSEIF Defined(IOS)}
  // UIKit text insertion can also synthesize Return/Tab. Never select
  // keyboard hints while the on-screen keyboard is supplying text.
  var Keyboard: IFMXVirtualKeyboardService;
  Result := Key <> 0;
  if TPlatformServices.Current.SupportsPlatformService(IFMXVirtualKeyboardService, Keyboard) then
    Result := Result and not (TVirtualKeyboardState.Visible in Keyboard.VirtualKeyboardState);
  {$ELSE}
  Result := True;
  {$ENDIF}
end;

function HostKeyCode(Key: Word; KeyChar: WideChar): Word;
begin
  // Some FMX backends report printable keys through KeyChar alone.
  // Preserve native codes (including numpad keys); use the same fallback
  // on down and up so lowercase/uppercase characters address one held key.
  if Key <> 0 then
    Exit(Key);

  case KeyChar of
    'a'..'z':
      Result := Ord(KeyChar) - Ord('a') + vkA;
    'A'..'Z', '0'..'9':
      Result := Ord(KeyChar);
    ' ':
      Result := vkSpace;
    '!':
      Result := vk1;
    '@':
      Result := vk2;
    '#':
      Result := vk3;
    '$':
      Result := vk4;
    '%':
      Result := vk5;
    '^':
      Result := vk6;
    '&':
      Result := vk7;
    '*':
      Result := vk8;
    '(':
      Result := vk9;
    ')':
      Result := vk0;
    ';', ':':
      Result := vkSemicolon;
    '=', '+':
      Result := vkEqual;
    ',', '<':
      Result := vkComma;
    '-', '_':
      Result := vkMinus;
    '.', '>':
      Result := vkPeriod;
    '/', '?':
      Result := vkSlash;
    '`', '~':
      Result := vkTilde;
    '[', '{':
      Result := vkLeftBracket;
    '\', '|':
      Result := vkBackslash;
    ']', '}':
      Result := vkRightBracket;
    '''', '"':
      Result := vkQuote;
  else
    Result := 0;
  end;
end;

function TInputController.RuntimeContext: TInputRuntimeContext;
begin
  Result.Host := FPlatformHost;
  Result.ScreenInputChanged := PeripheralChanged;
end;

procedure TInputController.InitializePeripherals;
begin
  FState.Input.Gamepad := TScreenGamepad.Create(FView);
  FState.Input.Gamepad.Name := 'ScreenGamepad';
  FState.Input.Gamepad.Parent := FView.LayoutClient;
  FState.Input.Gamepad.Align := TAlignLayout.Bottom;
  FState.Input.Gamepad.OnChange := FView.GamepadChanged;
  FState.Input.Gamepad.Enabled := False;
  FState.Input.Gamepad.Visible := False;
  FState.Input.Gamepad.Margins.Bottom := 100;

  InitializePlatformInputHandlers(RuntimeContext);
end;

procedure TInputController.PeripheralChanged(Sender: TObject);
begin
  PlatformInputHandler(FState.Input.SystemId).ScreenInputChanged(RuntimeContext, Sender);
end;

procedure TInputController.FinalizePeripherals;
begin
  FinalizePlatformInputHandlers(RuntimeContext);
end;

procedure TInputController.PollRumble;
begin
  if FState.Input.Rumble = nil then
    Exit;

  var Levels := Default(TEmulationRumbleLevels);
  if not FState.Session.SnapshotBusy and (FState.Session.Emulation <> nil) and not FState.Session.EmulationFaulted and not FState.Session.OpeningRom and
    not FState.Browser.ViewingLibrary and (FState.Settings.View = nil) and (FState.Help.View = nil) and
    not RetroDialogVisible(FView) and FView.HostInputHasFocus and
    {$IFDEF ISMOBILE}not FState.Mobile.InBackground and {$ENDIF}
    not FState.Session.Emulation.IsPaused then
  begin
    var PortOutput: IEmulationRumblePorts;
    if Supports(FState.Session.Emulation, IEmulationRumblePorts, PortOutput) then
      PortOutput.ReadRumbleLevels(Levels)
    else
    begin
      var Rumble: IEmulationRumbleOutput;
      if Supports(FState.Session.Emulation, IEmulationRumbleOutput, Rumble) and Rumble.HasRumble then
        Levels[0] := Rumble.RumbleLevel;
    end;
  end;
  var DeviceIds := Default(TRumbleDeviceIds);
  for var Port := Low(Levels) to High(Levels) do
    if Levels[Port] <> 0 then
      DeviceIds[Port] := RumbleDeviceId(FState.Input.Manager, Port);
  FState.Input.Rumble.Update(Levels, DeviceIds, TThread.GetTickCount64);
end;

procedure TInputController.SyncMotionSensor;
begin
  {$IF not Defined(LINUX)}
  if FState.Input.MotionSensor = nil then
    Exit;

  var Motion: IEmulationMotionInput;
  var Motion3D: IEmulationMotionInput3D;
  var RotationInput: IEmulationRotationInput;
  var WantsRotation := Supports(FState.Session.Emulation, IEmulationRotationInput, RotationInput) and RotationInput.HasGyroscope;
  var Wanted := Supports(FState.Session.Emulation, IEmulationMotionInput, Motion);
  if Wanted then
    Wanted := Motion.HasAccelerometer;
  Wanted := (Wanted or WantsRotation) and not FState.Session.OpeningRom and not FState.Session.EmulationFaulted and not FState.Session.UserPaused and
    not FState.Session.AutoPaused and not FState.Browser.ViewingLibrary and (FState.Settings.View = nil) and
    (FState.Help.View = nil) and not FView.HelpPageActive and not RetroDialogVisible(FView);
  {$IFDEF ISMOBILE}
  Wanted := Wanted and not FState.Mobile.InBackground;
  {$ENDIF}

  if not Wanted then
  begin
    if FState.Input.MotionAttempted then
    begin
      try
        FState.Input.MotionSensor.Active := False;
      except
      end;
      FState.Input.MotionAttempted := False;
    end;
    if (Motion <> nil) and not Supports(Motion, IEmulationMotionInput3D, Motion3D) then
      Motion.SetAcceleration(0, 0);
    if RotationInput <> nil then
      RotationInput.SetRotation(0);
  end
  else if not FState.Input.MotionAttempted then
  begin
    FState.Input.MotionAttempted := True;
    try
      FState.Input.MotionSensor.Active := True;
    except
      // Desktop machines commonly have no accelerometer. Keep neutral input
      // and avoid retrying a failed sensor every frame.
      try
        FState.Input.MotionSensor.Active := False;
      except
      end;
      if Supports(Motion, IEmulationMotionInput3D, Motion3D) then
        Motion3D.SetAcceleration3D(0, 0, 0, False)
      else if Motion <> nil then
        Motion.SetAcceleration(0, 0);
      if RotationInput <> nil then
        RotationInput.SetRotation(0);
    end;
  end;
  {$ENDIF}
end;

procedure TInputController.PollMotionSensor;
begin
  FView.SyncMotionSensor;
  {$IF not Defined(LINUX)}
  var RotationInput: IEmulationRotationInput;
  if Supports(FState.Session.Emulation, IEmulationRotationInput, RotationInput) and RotationInput.HasGyroscope then
  begin
    var Value: Double := 0;
    if (FState.Input.MotionSensor <> nil) and FState.Input.MotionSensor.Active and (FState.Input.MotionSensor.Sensor <> nil) then
    try
      Value := FState.Input.MotionSensor.Sensor.AngleAccelZ;

      // Android's RTL returns the native gyroscope value in radians/second.
      {$IFDEF ANDROID}
      Value := Value / Pi;
      {$ELSE}
      Value := Value / 180;
      {$ENDIF}

      if IsNan(Value) or IsInfinite(Value) then
        Value := 0;
    except
      Value := 0;
    end;
    RotationInput.SetRotation(Value);
    Exit;
  end;

  var Motion: IEmulationMotionInput;
  if not Supports(FState.Session.Emulation, IEmulationMotionInput, Motion) or not Motion.HasAccelerometer then
    Exit;

  var Motion3D: IEmulationMotionInput3D;
  Supports(Motion, IEmulationMotionInput3D, Motion3D);
  var X, Y, Z: Double;
  var Available := False;
  X := 0;
  Y := 0;
  Z := 0;
  if (FState.Input.MotionSensor <> nil) and FState.Input.MotionSensor.Active and (FState.Input.MotionSensor.Sensor <> nil) then
  try
    // System.Sensors normalizes Android and iOS acceleration to g.
    X := FState.Input.MotionSensor.Sensor.AccelerationX;
    Y := FState.Input.MotionSensor.Sensor.AccelerationY;
    if Motion3D <> nil then
      Z := FState.Input.MotionSensor.Sensor.AccelerationZ;
    Available := not IsNaN(X) and not IsNaN(Y) and not IsNaN(Z) and
      not IsInfinite(X) and not IsInfinite(Y) and not IsInfinite(Z);
    {$IF Defined(ANDROID) or Defined(IOS)} // Native sensor orientation.
    var Rotation := 0;
    {$IFDEF ANDROID}
    // Android sensor axes follow the device's natural orientation, which
    // can be landscape on tablets. Use display rotation rather than shape.
    if TAndroidHelper.Display <> nil then
      Rotation := TAndroidHelper.Display.getRotation;
    {$ELSE}
    var ScreenService: IFMXScreenService;
    if TPlatformServices.Current.SupportsPlatformService(IFMXScreenService, ScreenService) then
      case ScreenService.GetScreenOrientation of
        TScreenOrientation.Landscape:
          Rotation := 1;
        TScreenOrientation.InvertedPortrait:
          Rotation := 2;
        TScreenOrientation.InvertedLandscape:
          Rotation := 3;
      end;
    {$ENDIF}
    var OriginalX := X;
    case Rotation of
      1:
        begin
          X := -Y;
          Y := OriginalX;
        end;
      2:
        begin
          X := -X;
          Y := -Y;
        end;
      3:
        begin
          X := Y;
          Y := -OriginalX;
        end;
    end;
    {$ENDIF}
  except
    Available := False;
    X := 0;
    Y := 0;
    Z := 0;
    try
      FState.Input.MotionSensor.Active := False;
    except
    end;
  end;
  if Motion3D <> nil then
    Motion3D.SetAcceleration3D(X, Y, Z, Available)
  else
    Motion.SetAcceleration(X, Y);
  {$ENDIF}
end;

{$IF not Defined(LINUX)}
procedure TInputController.ChooseMotionSensor(Sender: TObject; const Sensors: TSensorArray; var ChoseSensorIndex: Integer);
begin
  ChoseSensorIndex := -1;
  var Desired := TMotionSensorType.Accelerometer3D;
  var RotationInput: IEmulationRotationInput;
  if Supports(FState.Session.Emulation, IEmulationRotationInput, RotationInput) and RotationInput.HasGyroscope then
    Desired := TMotionSensorType.Gyrometer3D;
  for var i := 0 to High(Sensors) do
    if (Sensors[i] is TCustomMotionSensor) and (TCustomMotionSensor(Sensors[i]).SensorType = Desired) then
    begin
      ChoseSensorIndex := i;
      Break;
    end;
end;
{$ENDIF}

procedure TInputController.InitializeHostInput;
begin
  // Before the first game there is no platform profile to load.
  FState.Input.SystemId := '';
  FState.Input.PrimarySourceId := '';
  FState.Input.Ports := TCoreInputPorts.Defaults;
  FState.Input.GamepadInput := Default(TEmulatorInput);
  FState.Input.PollingFailed := False;
  FState.Input.HostStartDown := False;
  FState.Input.SuppressInputUntilRelease := True;
  FillChar(FState.Input.KeysDown, SizeOf(FState.Input.KeysDown), 0);
  if FState.Input.Manager <> nil then
  begin
    FState.Input.Manager.CancelCapture;
    FState.Input.Manager.ClearBindings;
    if FState.Input.Manager is TGamepadInputManager then
      TGamepadInputManager(FState.Input.Manager).LoadAnalogSettings(nil);
  end;
end;

procedure TInputController.LoadHostInput(const SystemId: string);
begin
  if SystemId = '' then
  begin
    InitializeHostInput;
    Exit;
  end;
  FState.Input.SystemId := SystemId;
  FState.Input.Ports := LoadCoreInputPorts(FState.Session.Storage, SystemId);
  FView.ReloadHostInputBindings;
end;

procedure TInputController.ReloadHostInputBindings;
begin
  if FState.Input.SystemId = '' then
  begin
    InitializeHostInput;
    Exit;
  end;
  // Assignments belong to the active game, independently of the settings page.
  // Connection changes are applied separately on the owning emulation thread.
  var ConfigPath := FState.Session.Storage.ConfigFile(FState.Input.SystemId);
  if FState.Session.Emulation <> nil then
    ConfigPath := FState.Session.Emulation.Config.FileName;
  var Ini := FState.Session.Storage.ReadConfig(ConfigPath);
  try
    FState.Input.PrimarySourceId := Ini.ReadString('Ports', 'Source1', '');
    if FState.Input.Manager = nil then
      Exit;
    var AnalogMigrated: Boolean;
    var Legacy := FState.Session.Storage.ReadConfig(FState.Session.Storage.ConfigFile('config'));
    try
      AnalogMigrated := MigrateAnalogControlSettings(Ini, Legacy);
    finally
      Legacy.Free;
    end;
    var BluetoothMigrated := LoadInputBindings(FState.Input.Manager, Ini, FState.Input.SystemId);
    if AnalogMigrated or BluetoothMigrated then
      FState.Session.Storage.WriteConfig(Ini);
    FState.Input.PrimarySourceId := Ini.ReadString('Ports', 'Source1', '');
    FilterInputBindings(FState.Input.Manager, Ini, FState.Input.SystemId);
    FState.Input.PollingFailed := False;
  finally
    Ini.Free;
  end;
  FState.Input.SuppressInputUntilRelease := True;
  FillChar(FState.Input.KeysDown, SizeOf(FState.Input.KeysDown), 0);
  if not FState.Session.SnapshotBusy and (FState.Session.Emulation <> nil) then
    FState.Session.Emulation.ClearInput;
end;

function TInputController.StartActions: TArray<Integer>;
begin
  Result := nil;
  for var Port := 0 to High(FState.Input.Ports.Devices) do
    if (FState.Input.Ports.Devices[Port] = 'auto') or FState.Input.Ports.Devices[Port].StartsWith('pad') then
      Result := Result + [PadAction(Port, TEmulatorButton.Start)];
end;

procedure TInputController.PollHostInput;
begin
  if FState.Session.SnapshotBusy then
  begin
    if (FState.Input.Manager <> nil) and not FState.Input.PollingFailed and
      RetroDialogVisible(FView) and (FView.HostInputHasFocus or FView.Active) then
    begin
      FState.Input.Manager.Enabled := True;
      FState.Input.Manager.Poll;
      PollRetroDialogInput(FView, FState.Input.Manager, True);
    end;
    Exit;
  end;
  ValidateScreenTouch(RuntimeContext);
  if FView.HelpPageActive and not RetroDialogVisible(FView) then
  begin
    FMenuShortcut.Reset;
    Exit;
  end;
  if (FState.Browser.View <> nil) and
    (not FView.HostInputHasFocus or RetroDialogVisible(FView) or (FState.Settings.View <> nil)) then
    FState.Browser.View.PollLibraryInput(nil, False);
  var MouseInput: IEmulationMouseInput;
  var HasMouse := Supports(FState.Session.Emulation, IEmulationMouseInput, MouseInput);
  if HasMouse and ((FState.Input.Manager = nil) or FState.Input.PollingFailed or not FView.HostInputHasFocus or
    FState.Session.OpeningRom or (FState.Settings.View <> nil) or FState.Browser.ViewingLibrary or
    (FState.Help.View <> nil) or FState.Session.Emulation.IsPaused or FState.Session.EmulationFaulted or
    RetroDialogVisible(FView) or ((FView.Focused <> nil) and (FView.Focused.GetObject is TCustomEdit))) then
    MouseInput.SendMouseDelta(0, 0, 0);
  if (FState.Input.Manager = nil) or FState.Input.PollingFailed then
    Exit;

  var DialogActive := RetroDialogVisible(FView);
  FState.Input.Manager.Enabled := (FView.HostInputHasFocus or (DialogActive and FView.Active)) and
    (not FState.Session.OpeningRom or DialogActive);
  if not FState.Input.Manager.Enabled then
  begin
    {$IF Defined(LINUX)}
    FShortcutHeld := [];
    FShortcutPressed := [];
    {$ENDIF}
    FMenuShortcut.Reset;
    PollRetroDialogInput(FView, nil, False);
    Exit;
  end;

  var MenuActive := not DialogActive and not FState.Browser.ViewingLibrary and
    (FState.Settings.View = nil) and (FState.Help.View = nil) and
    not FState.Session.Reporting and not FState.Session.OpeningRom and (FState.Session.Emulation <> nil) and
    not ((FView.Focused <> nil) and (FView.Focused.GetObject is TCustomEdit));
  var GameplayPoll := MenuActive and not FView.LayoutMobileMenuOverlay.Visible;
  var Gamepads: TGamepadInputManager := nil;
  if FState.Input.Manager is TGamepadInputManager then
    Gamepads := TGamepadInputManager(FState.Input.Manager);
  if GameplayPoll and (Gamepads <> nil) then
  begin
    var Actions: TArray<Integer> := nil;
    if FState.Input.SuppressInputUntilRelease then
      Actions := StartActions;
    Gamepads.PollGameplay(FState.Input.SuppressInputUntilRelease, Actions);
    FState.Input.SuppressInputUntilRelease := False;
  end
  else
    FState.Input.Manager.Poll;
  {$IFDEF ISMOBILE}
  if FView.LayoutMobileMenuOverlay.Visible and not DialogActive then
  begin
    FState.Input.SuppressInputUntilRelease := True;
    FView.PollMobileGameMenu;
    Exit;
  end;
  {$ENDIF}
  var Keys := ReadHostKeys(FState.Input.Manager);
  {$IF Defined(LINUX)}
  // Linux may deliver keys to FMX without exposing the keyboard to evdev.
  // Merge both sources before edge detection, including taps between polls.
  // Snapshot dialogs can clear KeysDown while the physical key is still held.
  // Only a new down event may start another shortcut in that case.
  for var Shortcut in FShortcutHeld do
    Keys[Shortcut] := FState.Input.KeysDown[Shortcut];
  for var Shortcut in FShortcutPressed do
    Keys[Shortcut] := True;
  FShortcutPressed := [];
  {$ENDIF}
  if FMenuShortcut.Poll(FState.Input.Manager.Devices, FState.Input.Manager.Values,
    TThread.GetTickCount64, MenuActive) then
  begin
    {$IFNDEF ISMOBILE}
    if FMenuShortcut.HomeDown then
      FView.LibraryBack(FView)
    else
    {$ENDIF}
      FView.OpenGameMenu;
    FState.Input.SuppressInputUntilRelease := True;
    Exit;
  end;
  if DialogActive then
  begin
    FState.Input.SuppressInputUntilRelease := True;
    PollRetroDialogInput(FView, FState.Input.Manager);
    Exit;
  end;

  if (FState.Help.View <> nil) and FState.Help.View.PollPicture then
    Exit;
  if FState.Settings.View <> nil then
  begin
    FState.Settings.View.Poll;
    Exit;
  end;

  if not FState.Input.Manager.Enabled then
    Exit;

  if FState.Browser.ViewingLibrary then
    FState.Input.SuppressInputUntilRelease := True;
  if FState.Browser.View <> nil then
    FState.Browser.View.PollLibraryInput(FState.Input.Manager, FState.Browser.ViewingLibrary);
  if FState.Browser.ViewingLibrary then
  begin
    FState.Input.SuppressInputUntilRelease := True;
    Exit;
  end;

  if (FView.Focused <> nil) and (FView.Focused.GetObject is TCustomEdit) then
  begin
    if FState.Session.Emulation <> nil then
      FState.Session.Emulation.ClearInput;
    FState.Input.SuppressInputUntilRelease := True;
    FillChar(FState.Input.KeysDown, SizeOf(FState.Input.KeysDown), 0);
    Exit;
  end;

  // Bindings have already been filtered to each port's selected host source.
  // Poll the logical action, so buttons, axes and hats all work alike.
  var StartPressed := False;
  for var Port := 0 to High(FState.Input.Ports.Devices) do
    if ((FState.Input.Ports.Devices[Port] = 'auto') or FState.Input.Ports.Devices[Port].StartsWith('pad')) and
      FState.Input.Manager.IsPressed(PadAction(Port, TEmulatorButton.Start)) then
      StartPressed := True;
  var StartJustPressed := StartPressed and not FState.Input.HostStartDown;
  FState.Input.HostStartDown := StartPressed;

  var Shift: TShiftState := [];
  if Keys[vkShift] then
    Include(Shift, ssShift);
  if Keys[vkControl] then
    Include(Shift, ssCtrl);
  if Keys[vkMenu] then
    Include(Shift, ssAlt);

  FState.Input.DispatchingInput := True;
  try
    for var i := 1 to High(Keys) do
      // Native F11 is handled before focused controls; never replay it as game input.
      if {$IFNDEF ISMOBILE} (i <> vkF11) and {$ENDIF}(Keys[i] <> FState.Input.KeysDown[i]) then
      begin
        var Code := Word(i);
        var Ch: WideChar := #0;
        if Keys[i] then
          FView.FormKeyDown(FView, Code, Ch, Shift)
        else
          FView.FormKeyUp(FView, Code, Ch, Shift);
      end;
  finally
    FState.Input.DispatchingInput := False;
  end;

  if StartJustPressed and (FState.Session.UserPaused or FState.Session.AutoPaused) and
    (FState.Session.Emulation <> nil) and FState.Session.Emulation.IsPaused and
    not FState.Session.EmulationFaulted and not FState.Session.Reporting and
    (FState.Help.View = nil) and not FView.LayoutMobileMenuOverlay.Visible
    {$IFDEF ISMOBILE} and not FState.Mobile.InBackground{$ENDIF} then
  begin
    FView.SwitchPause;
    // Consume the resume press: the game must not immediately pause itself.
    if Gamepads <> nil then
      Gamepads.SuppressCurrentInputs(StartActions);
    FState.Input.GamepadInput := Default(TEmulatorInput);
    FState.Session.Emulation.ClearInput;
    Exit;
  end;

  if (FState.Help.View <> nil) or (FState.Session.Emulation = nil) or FState.Session.Emulation.IsPaused or FState.Session.EmulationFaulted then
    Exit;

  var Input := FView.CombinedGamepadInput;
  if (ssCtrl in Shift) then
    Input := Default(TEmulatorInput);
  FState.Session.Emulation.SetGamepadInput(Input);
  if HasMouse then
  begin
    var DX, DY: Integer;
    var Buttons: Byte;
    ReadRelativeMouse(FState.Input.Manager, DX, DY, Buttons);
    MouseInput.SendMouseDelta(DX, DY, Buttons);
  end;
  var PointerInput: IEmulationPointerInput;
  if Supports(FState.Session.Emulation, IEmulationPointerInput, PointerInput) and PointerInput.UsesPointer then
  begin
    var PixelX := 0;
    var PixelY := 0;
    var Valid := False;
    var Mouse: IFMXMouseService;
    if TPlatformServices.Current.SupportsPlatformService(IFMXMouseService, Mouse) then
    begin
      var Point := FView.ImageCanvas.AbsoluteToLocal(FView.ScreenToClient(Mouse.GetMousePos));
      Valid := TryGetImagePixel(FView.ImageCanvas, Point.X, Point.Y, PixelX, PixelY);
    end;
    PointerInput.SetPointer(PixelX, PixelY, Valid);
  end;
  FView.UpdatePeripheralInput;
  PlatformInputHandler(FState.Input.SystemId).PollInput(RuntimeContext);
end;

procedure TInputController.FormKeyDown(Sender: TObject; var Key: Word; var KeyChar: WideChar; Shift: TShiftState);
begin
  // Do not consume system volume keys in gameplay, dialogs or capture.
  if HostKeyCode(Key, KeyChar) in [vkVolumeUp, vkVolumeDown, vkVolumeMute] then
    Exit;
  if FState.Session.SnapshotBusy or FState.Session.Reporting or FView.HelpPageActive then
    Exit;
  if RetroDialogVisible(FView) then
    Exit;
  {$IFDEF ISMOBILE}
  if FView.LayoutMobileMenuOverlay.Visible then
  begin
    Key := 0;
    KeyChar := #0;
    Exit;
  end;
  {$ENDIF}

  if (FState.Help.View <> nil) and FState.Help.View.PictureKey(HostKeyCode(Key, KeyChar), True) then
  begin
    Key := 0;
    KeyChar := #0;
    Exit;
  end;
  {$IFNDEF ISMOBILE}
  if HostKeyCode(Key, KeyChar) = vkF11 then
  begin
    if not F11Down then
    begin
      F11Down := True;
      FState.Input.KeysDown[vkF11] := True;
      FView.SwitchFullScreen;
    end;
    Key := 0;
    KeyChar := #0;
    Exit;
  end;
  {$ENDIF}
  if FState.Settings.View <> nil then
    Exit;
  if FState.Browser.ViewingLibrary then
  begin
    var LibraryCode := HostKeyCode(Key, KeyChar);
    if (ssCtrl in Shift) and (LibraryCode = vkF) then
      LibraryCode := vkF4;
    if (FState.Browser.View <> nil) and
      FState.Browser.View.LibraryKey(LibraryCode, IsPhysicalLibraryKeyboard(Key), KeyChar) then
    begin
      Key := 0;
      KeyChar := #0;
    end;
    Exit;
  end;

  // F1 must also work on FMX backends without a pollable host keyboard.
  var PictureHelp := (HostKeyCode(Key, KeyChar) = vkF1) and (FState.Browser.View <> nil) and
    FState.Browser.View.GamepadMode and (FState.Session.Emulation <> nil);
  if PictureHelp and not FState.Input.DispatchingInput then
  begin
    var KeyPolicy := PlatformInputHandler(FState.Input.SystemId).KeyPolicy(RuntimeContext);
    if not (KeyPolicy.KeyboardActive and KeyPolicy.GuestF1) or (ssCtrl in Shift) then
    begin
      FView.ControlsHelpClick(FView);
      Key := 0;
      KeyChar := #0;
      Exit;
    end;
  end;
  if (FState.Input.Manager <> nil) and (FState.Session.Emulation <> nil) and not FState.Input.DispatchingInput then
  begin
    if (FState.Session.Emulation <> nil) and ((FView.Focused = nil) or not (FView.Focused.GetObject is TCustomEdit)) then
    begin
      {$IF Defined(LINUX)}
      var Shortcut := HostKeyCode(Key, KeyChar);
      if (Shortcut in [vkF5, vkF6, vkF8, vkEscape]) and FState.Input.Manager.Enabled and
        not FState.Input.Manager.Capturing and not FState.Session.OpeningRom then
      begin
        if not (Shortcut in FShortcutHeld) then
          Include(FShortcutPressed, Shortcut);
        Include(FShortcutHeld, Shortcut);
      end;
      {$ENDIF}
      if FState.Session.Emulation.HasCoinAcceptor and (FState.Input.Manager is TGamepadInputManager) and
        FState.Input.Manager.Enabled and not FState.Input.Manager.Capturing and
        not FState.Session.OpeningRom and not (ssAlt in Shift) and not (ssCtrl in Shift) then
      begin
        var NativeCode := HostKeyCode(Key, KeyChar);
        if (NativeCode <= High(FState.Input.KeysDown)) and not FState.Input.KeysDown[NativeCode] then
          TGamepadInputManager(FState.Input.Manager).QueueKeyPress(HostKeyToHid(NativeCode));
      end;
      Key := 0;
      KeyChar := #0;
    end;
    Exit;
  end;

  Key := HostKeyCode(Key, KeyChar);

  if Key = 0 then
  begin
    KeyChar := #0;
    Exit;
  end;

  var Code: Word := Key;
  var Policy := PlatformInputHandler(FState.Input.SystemId).KeyPolicy(RuntimeContext);
  var KeyboardActive := Policy.KeyboardActive;

  var WasDown: Boolean := False;
  if Code <= High(FState.Input.KeysDown) then
  begin
    WasDown := FState.Input.KeysDown[Code];
    FState.Input.KeysDown[Code] := True;
  end;

  if not WasDown then
  begin
    if FState.Help.View <> nil then
    begin
      if Code in [vkEscape, vkF1] then
        FView.ControlsHelpClose(FView);
      Key := 0;
      KeyChar := #0;
      Exit;
    end
    else if (Code = vkF1) and (not (KeyboardActive and Policy.GuestF1) or (ssCtrl in Shift)) then
    begin
      FView.ControlsHelpClick(FView);
      Key := 0;
      KeyChar := #0;
      Exit;
    end
    else if (Code = vkEscape) and ({$IFNDEF ISMOBILE}FView.FullScreen or {$ENDIF}not KeyboardActive) then
    begin
      if not KeyboardActive and (FState.Browser.View <> nil) and FState.Browser.View.GamepadMode then
      begin
        FView.OpenGameMenu;
        Key := 0;
        KeyChar := #0;
        Exit;
      end
      {$IFNDEF ISMOBILE}
      else if FView.FullScreen then
        FView.SwitchFullScreen
      {$ENDIF}
      else if FState.Session.Emulation <> nil then
      begin
        FView.LibraryBack(FView);
        Key := 0;
        KeyChar := #0;
        Exit;
      end;
    end
    else if (Code = vkO) and (ssCtrl in Shift) and not KeyboardActive then
      FView.OpenRom
    else if (Code = vkR) and (FState.Session.Emulation <> nil) and not KeyboardActive then
    begin
      if ssShift in Shift then
      begin
        FView.ResetConsole(True);
        // InstallCore clears held keys; keep this shortcut down until key-up.
        FState.Input.KeysDown[Code] := True;
        Key := 0;
        KeyChar := #0;
        Exit;
      end;
      FView.ResetConsole(False);
    end
    else if (Code = vkP) and not KeyboardActive then
      FView.SwitchPause
    else if (Code = vkF9) and not KeyboardActive and not Policy.ReserveCaptureShortcuts then
      FView.InsertCoinClick(FView)
    else if (Code = vkF8) and (FState.Session.Emulation <> nil) and not KeyboardActive and not Policy.ReserveCaptureShortcuts then
    begin
      try
        FView.SetStatus(Translate('Screenshot: ') + FView.SaveScreenshot);
      except
        on E: Exception do
          ShowRetroMessage(FView, E.Message);
      end;
    end
    else if (Code in [vkF5, vkF6]) and (FState.Session.Emulation <> nil) and (not KeyboardActive or Policy.AllowSnapshotsWithKeyboard) then
    begin
      try
        if Code = vkF5 then
          FView.SaveSnapshot('Quick')
        else
          FView.LoadSnapshot('Quick');
      except
        on E: Exception do
          ShowRetroMessage(FView, Translate('Snapshot: ') + TranslateCoreMessage(E.Message));
      end;
    end;
  end;

  var ControlKey := Policy.IsControlKey(Code);
  if (FState.Help.View = nil) and (KeyboardActive or not (ssCtrl in Shift) or ControlKey) then
    if (FState.Session.Emulation <> nil) and ((FState.Input.Manager = nil) or ControlKey or Policy.ForwardWithManager) then
      FView.ForwardKeyState(Code, True);

  Key := 0;
  KeyChar := #0;
end;

procedure TInputController.FormKeyUp(Sender: TObject; var Key: Word; var KeyChar: WideChar; Shift: TShiftState);
begin
  if FState.Browser.View <> nil then
    FState.Browser.View.LibraryKeyUp(HostKeyCode(Key, KeyChar));
  if (FState.Help.View <> nil) and FState.Help.View.PictureKey(HostKeyCode(Key, KeyChar), False) then
  begin
    Key := 0;
    KeyChar := #0;
    Exit;
  end;
  {$IF Defined(LINUX)}
  if not FState.Input.DispatchingInput and (Key <= High(Byte)) then
    Exclude(FShortcutHeld, Key);
  {$ENDIF}
  // Do not consume system volume keys in gameplay, dialogs or capture.
  if HostKeyCode(Key, KeyChar) in [vkVolumeUp, vkVolumeDown, vkVolumeMute] then
    Exit;
  {$IFNDEF ISMOBILE}
  if HostKeyCode(Key, KeyChar) = vkF11 then
  begin
    F11Down := False;
    FState.Input.KeysDown[vkF11] := False;
    Key := 0;
    KeyChar := #0;
    Exit;
  end;
  {$ENDIF}

  if FState.Session.Reporting then
    Exit;
  if RetroDialogVisible(FView) then
  begin
    {$IFDEF ANDROID}
    if Key = vkHardwareBack then
      HandleRetroDialogKey(FView, Key, KeyChar);
    {$ENDIF}
    Key := 0;
    KeyChar := #0;
    Exit;
  end;

  if FState.Session.SnapshotBusy then
    Exit;
  if FView.HelpPageActive then
  begin
    if (Key = vkEscape) {$IFDEF ANDROID} or (Key = vkHardwareBack){$ENDIF} then
    begin
      FView.CloseHelpClick(FView);
      Key := 0;
      KeyChar := #0;
    end;
    Exit;
  end;

  {$IFDEF ISMOBILE}
  if FView.LayoutMobileMenuOverlay.Visible then
  begin
    {$IFDEF ANDROID}
    if Key = vkHardwareBack then
      FView.BackMobileGameMenu
    else
    {$ENDIF}
      FView.MobileGameMenuKey(HostKeyCode(Key, KeyChar));
    Key := 0;
    KeyChar := #0;
    Exit;
  end;
  {$ENDIF}

  {$IFDEF ANDROID}
  if Key = vkHardwareBack then
  begin
    if FState.Help.View <> nil then
      FView.ControlsHelpClose(FView)
    else if FState.Settings.View <> nil then
    begin
      var Keyboard: IFMXVirtualKeyboardService;
      if TPlatformServices.Current.SupportsPlatformService(IFMXVirtualKeyboardService, Keyboard) and
        (TVirtualKeyboardState.Visible in Keyboard.VirtualKeyboardState) then
      begin
        FView.Focused := nil;
        Keyboard.HideVirtualKeyboard;
      end
      else
        FView.SettingsClose(FView);
    end
    else if not FState.Browser.ViewingLibrary then
    begin
      Key := 0;
      KeyChar := #0;
      FView.OpenGameMenu;
      Exit;
    end
    else if (FState.Browser.View <> nil) and FState.Browser.View.LibraryKey(vkEscape, False) then
    begin
      // System Back leaves the gamepad presentation before leaving the app.
    end
    else if (FState.Browser.View <> nil) and FState.Browser.View.CloseDetails then
    begin
      // Close the compact game details before leaving the library.
    end
    else
      Exit;
    Key := 0;
    KeyChar := #0;
    Exit;
  end;
  {$ENDIF}

  if FState.Browser.ViewingLibrary and (Key = vkEscape) and
    (FState.Browser.View <> nil) and FState.Browser.View.CloseDetails then
  begin
    Key := 0;
    KeyChar := #0;
    Exit;
  end;

  if (FState.Settings.View <> nil) or FState.Browser.ViewingLibrary then
    Exit;

  if (FState.Input.Manager <> nil) and (FState.Session.Emulation <> nil) and not FState.Input.DispatchingInput then
  begin
    if (FState.Session.Emulation <> nil) and ((FView.Focused = nil) or not (FView.Focused.GetObject is TCustomEdit)) then
    begin
      Key := 0;
      KeyChar := #0;
    end;
    Exit;
  end;

  Key := HostKeyCode(Key, KeyChar);

  if Key = 0 then
  begin
    KeyChar := #0;
    Exit;
  end;

  var Code: Word := Key;
  if Code <= High(FState.Input.KeysDown) then
    FState.Input.KeysDown[Code] := False;

  var Policy := PlatformInputHandler(FState.Input.SystemId).KeyPolicy(RuntimeContext);
  if (FState.Help.View = nil) and (FState.Session.Emulation <> nil) and
    ((FState.Input.Manager = nil) or Policy.IsControlKey(Code) or
    Policy.ForwardWithManager) then
    FView.ForwardKeyState(Code, False);

  Key := 0;
  KeyChar := #0;
end;

procedure TInputController.ForwardKeyState(Code: Word; Pressed: Boolean);
begin
  if FState.Session.SnapshotBusy or (FState.Session.Emulation = nil) then
    Exit;
  if not PlatformInputHandler(FState.Input.SystemId).ForwardKey(RuntimeContext, Code, Pressed) then
    FState.Session.Emulation.SetKeyState(Code, Pressed);
end;

procedure TInputController.GamepadChanged(Sender: TObject);
begin
  FState.Input.GamepadInput.Buttons := FState.Input.Gamepad.Buttons;
  FState.Input.GamepadInput.Analog[0] := FState.Input.Gamepad.AnalogInput;
  if not FState.Session.SnapshotBusy and (FState.Session.Emulation <> nil) then
    FState.Session.Emulation.SetGamepadInput(FView.CombinedGamepadInput);
end;

function TInputController.CombinedGamepadInput: TEmulatorInput;
begin
  Result := FState.Input.GamepadInput;
  var VirtualPad := Result;
  if FState.Input.Manager <> nil then
  begin
    var Host := ReadPadInput(FState.Input.Manager, FState.Input.Ports);
    Result.Buttons := Result.Buttons + Host.Buttons;
    Result.Buttons2 := Host.Buttons2;
    Result.Buttons3 := Host.Buttons3;
    Result.Buttons4 := Host.Buttons4;
    Result.Buttons5 := Host.Buttons5;
    Result.Buttons6 := Host.Buttons6;
    Result.Buttons7 := Host.Buttons7;
    Result.Buttons8 := Host.Buttons8;
    Result.Buttons9 := Host.Buttons9;
    Result.Buttons10 := Host.Buttons10;
    Result.Buttons11 := Host.Buttons11;
    Result.Buttons12 := Host.Buttons12;
    var VirtualAnalog := Result.Analog[0];
    Result.Analog := Host.Analog;
    Result.AnalogButtons := Host.AnalogButtons;
    Result.RelativeButtons := Host.RelativeButtons;
    Result.SteeringAutoCenter := Host.SteeringAutoCenter;
    MergeVirtualAnalogButtons(FState.Input.Manager, VirtualPad, Result);
    if VirtualAnalog.Valid then
      Result.Analog[0] := VirtualAnalog;
  end;

  if FState.Input.Ports.Devices[0] = 'none' then
  begin
    Result.Buttons := [];
    Result.Analog[0].Valid := False;
    Result.AnalogButtons[0] := Default(TEmulatorAnalogButtons);
    Result.RelativeButtons[0] := [];
  end;

  PlatformInputHandler(FState.Input.SystemId).CombineInput(RuntimeContext, Result);
end;

procedure TInputController.UpdatePeripheralInput;
begin
  PlatformInputHandler(FState.Input.SystemId).UpdateInput(RuntimeContext);
end;

procedure TInputController.UpdatePeripheralFeedback;
begin
  if (FState.Session.Emulation = nil) or FState.Session.EmulationFaulted then
    Exit;
  PlatformInputHandler(FState.Input.SystemId).UpdateFeedback(RuntimeContext);
end;

procedure TInputController.FormTouch(Sender: TObject; const Touches: TTouches; const Action: TTouchAction);
var
  Touch: TTouch;
begin
  // FMX may synthesize MouseUp after a cancelled gesture. Android reports
  // Cancel for the event, whereas iOS reports it on the individual touches.
  if Action = TTouchAction.Cancel then
  begin
    CancelScreenTouch(RuntimeContext);
    Exit;
  end;
  for Touch in Touches do
    if Touch.Action = TTouchAction.Cancel then
    begin
      CancelScreenTouch(RuntimeContext);
      Exit;
    end;
end;

procedure TInputController.ImageCanvasMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
begin
  if (Button = TMouseButton.mbLeft) and DispatchScreenTouch(RuntimeContext, TEmulationTouchPhase.Down, X, Y) then
    Exit;
  if (FState.Input.Manager <> nil) or (Button <> TMouseButton.mbLeft) then
    Exit;
  PlatformInputHandler(FState.Input.SystemId).PointerButton(RuntimeContext, X, Y, True);
end;

procedure TInputController.ImageCanvasMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Single);
begin
  DispatchScreenTouch(RuntimeContext, TEmulationTouchPhase.Move, X, Y);
end;

procedure TInputController.ImageCanvasMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Single);
begin
  if (Button = TMouseButton.mbLeft) and DispatchScreenTouch(RuntimeContext, TEmulationTouchPhase.Up, X, Y) then
    Exit;
  if (FState.Input.Manager <> nil) or (Button <> TMouseButton.mbLeft) then
    Exit;
  PlatformInputHandler(FState.Input.SystemId).PointerButton(RuntimeContext, X, Y, False);
end;

procedure TInputController.SelectTapeFile(const FileName: string);
begin
  PlatformInputHandler(FState.Input.SystemId).Command(RuntimeContext, 'tape.select', 0, FileName);
end;

end.

