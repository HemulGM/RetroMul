unit RM.Platforms.SegaArcade;

interface

uses
  RM.Settings.Platform, RM.Settings.Builder;

type
  TSegaArcadeSettings = class abstract(TSettingsPlatform)
  protected
    function DIPSection: string; virtual; abstract;
  public
    procedure Video(Context: TSettingsPageBuilder); override;
  end;

procedure RegisterSegaArcadeServices(const SystemId, IconData: string; SettingsClass: TSettingsPlatformClass);

implementation

uses
  FMXInput, Core.Emulation, Core.Platforms.SegaArcade.Adapter,
  RM.Gamepad.Factory, RM.Input, RM.Input.Gamepads, RM.Input.Runtime,
  RM.Platforms.Presentation, RM.Platforms.SegaArcade.Gamepads,
  RM.Settings.Catalog, RM.Session.Runtime, RM.Window.Layout, RM.Settings.Runtime,
  RM.ControlsHelp.Content, RM.Settings.Callouts, RM.Settings.Devices;

procedure TSegaArcadeSettings.Video(Context: TSettingsPageBuilder);
begin
  var Section := DIPSection;
  Context.Heading('Group' + Section + 'DIP', 'DIP switches');
  var A := Context.AddInteger('Row' + Section + 'DIPA', 'DIP bank A',
    'Use -1 for game defaults, or 0-255 to set all eight switches. Reopen the game to apply.',
    Section, 'DIPA', -1, 255);
  A.Min := -1;
  A.ApplyMode := TSettingsApplyMode.OnNextLoad;
  var B := Context.AddInteger('Row' + Section + 'DIPB', 'DIP bank B',
    'Use -1 for game defaults, or 0-255 to set all eight switches. Reopen the game to apply.',
    Section, 'DIPB', -1, 255);
  B.Min := -1;
  B.ApplyMode := TSettingsApplyMode.OnNextLoad;
end;

procedure LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
var
  Config: IEmulatorConfig;
begin
  var C := TSegaArcadeConfig.Create('', nil, '');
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
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Select), TGamepadButton.Select);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Mode), TGamepadButton.RightStick);
end;

procedure RegisterSegaArcadeServices(const SystemId, IconData: string; SettingsClass: TSettingsPlatformClass);
begin
  RegisterSettingsPlatform(SystemId, SettingsClass,
    'Use a complete, recognized arcade ROM set for the matching board. Keep the ROM archive ' +
    'name and the expected names inside it. Some variants require parent set data or ' +
    'board-specific ROMs. The emulation menu offers coin insertion for games with a coin ' +
    'acceptor.');
  RegisterPlatformSettingsDevices(SystemId, TPlatformSettingsDevices);
  RegisterPlatformDeviceCallouts(SystemId, TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp(SystemId, TPlatformControlsHelp);
  RegisterPlatformSettingsHandler(SystemId, TPlatformSettingsHandler);
  RegisterPlatformWindowLayout(SystemId, TPlatformWindowLayout);
  RegisterPlatformSessionHandler(SystemId, TPlatformSessionHandler);
  RegisterPlatformInputHandler(SystemId, TPlatformInputHandler);
  var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down,
      TEmulatorButton.Left, TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B,
      TEmulatorButton.C, TEmulatorButton.Select, TEmulatorButton.Start, TEmulatorButton.Mode]);
  Definition.AssignmentButtonOrder := TArray<TEmulatorButton>.Create(
    TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right,
    TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.C,
    TEmulatorButton.Select, TEmulatorButton.Start, TEmulatorButton.Mode);
  Definition.ButtonNames[TEmulatorButton.A] := '1';
  Definition.ButtonNames[TEmulatorButton.B] := '2';
  Definition.ButtonNames[TEmulatorButton.C] := '3';
  Definition.ButtonNames[TEmulatorButton.Select] := 'Coin';
  Definition.ButtonNames[TEmulatorButton.Mode] := 'Service';
  Definition.LegacyPorts := 4;
  Definition.LegacySection := 'Keys';
  Definition.AfterLegacyBindings := LoadSharedLegacyBindings;
  Definition.UseSharedBindingRules := True;
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput(SystemId, Definition);
  RegisterPlatformGamepads(SystemId, TGamepadSegaArcade, []);
  RegisterPlatformPresentation(SystemId, SystemId, IconData);
end;

end.

