unit RM.Platforms.DC.Arcade;

interface

uses
  RM.Settings.Builder;

procedure AddDCArcadeMode(Context: TSettingsPageBuilder; const RowId: string);

procedure RegisterDCArcadeControls(const Id: string; Ports: Integer);

implementation

uses
  DC.Arcade, RM.Styles, FMXInput, Core.Emulation, Core.Platforms.DC.Arcade,
  RM.Input, RM.Gamepad.Factory, RM.Input.Gamepads, RM.Input.Runtime,
  RM.Platforms.System32.Gamepads, RM.Settings.Catalog, RM.Settings.Platform,
  RM.Session.Runtime, RM.Window.Layout, RM.Settings.Runtime,
  RM.ControlsHelp.Content, RM.Settings.Callouts, RM.Settings.Devices;

procedure AddDCArcadeMode(Context: TSettingsPageBuilder; const RowId: string);
begin
  Context.AddChoice(RowId, 'Emulation mode', DCArcadeEmulationModeDescription,
    'Core', 'Mode', SettingChoices(['Cycle-accurate', 'Fast'], DC_ARCADE_MODE_KEYS),
    DC_ARCADE_MODE_KEYS[DC_ARCADE_DEFAULT_MODE]);
end;

procedure LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
var
  Config: IEmulatorConfig;
begin
  var C := TDCArcadeConfig.Create('', nil);
  Config := C;
  for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
    for var P := 0 to 3 do
      Keys[P, B] := C.Keys[P, B];
end;

procedure LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var B := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, B), Ord(B), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.West);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.C), TGamepadButton.East);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.X), TGamepadButton.North);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Y), TGamepadButton.LeftShoulder);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Z), TGamepadButton.RightShoulder);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Select), TGamepadButton.Select);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Mode), TGamepadButton.RightStick);
end;

procedure RegisterDCArcadeControls(const Id: string; Ports: Integer);
begin
  RegisterPlatformSettingsDevices(Id, TPlatformSettingsDevices);
  RegisterPlatformDeviceCallouts(Id, TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp(Id, TPlatformControlsHelp);
  RegisterPlatformSettingsHandler(Id, TPlatformSettingsHandler);
  RegisterPlatformWindowLayout(Id, TPlatformWindowLayout);
  RegisterPlatformSessionHandler(Id, TPlatformSessionHandler);
  RegisterPlatformInputHandler(Id, TPlatformInputHandler);
  var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down,
      TEmulatorButton.Left, TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B,
      TEmulatorButton.C, TEmulatorButton.X, TEmulatorButton.Y, TEmulatorButton.Z, TEmulatorButton.Select, TEmulatorButton.Start, TEmulatorButton.Mode]);
  Definition.AssignmentButtonOrder := TArray<TEmulatorButton>.Create(
    TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right,
    TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.C, TEmulatorButton.X,
    TEmulatorButton.Y, TEmulatorButton.Z, TEmulatorButton.Select, TEmulatorButton.Start,
    TEmulatorButton.Mode);
  Definition.ButtonNames[TEmulatorButton.A] := '1';
  Definition.ButtonNames[TEmulatorButton.B] := '2';
  Definition.ButtonNames[TEmulatorButton.C] := '3';
  Definition.ButtonNames[TEmulatorButton.X] := '4';
  Definition.ButtonNames[TEmulatorButton.Y] := '5';
  Definition.ButtonNames[TEmulatorButton.Z] := '6';
  Definition.ButtonNames[TEmulatorButton.Select] := 'Coin';
  Definition.ButtonNames[TEmulatorButton.Mode] := 'Service';
  Definition.LegacyPorts := Ports;
  Definition.LegacySection := 'Keys';
  Definition.AfterLegacyBindings := LoadSharedLegacyBindings;
  Definition.UseSharedBindingRules := True;
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput(Id, Definition);
  RegisterPlatformGamepads(Id, TGamepadSystem32, []);
end;

end.

