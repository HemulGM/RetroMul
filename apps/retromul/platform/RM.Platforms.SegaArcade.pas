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

procedure RegisterSegaArcadeServices(const SystemId, IconData: string; SettingsClass: TSettingsPlatformClass; Extended: Boolean = False; TimeKeys: Boolean = False);

implementation

uses
  System.UITypes, FMXInput, Core.Emulation, Core.Platforms.SegaArcade.Adapter,
  RM.Gamepad.Factory, RM.Input, RM.Input.Gamepads, RM.Input.Runtime,
  RM.Platforms.Presentation, RM.Platforms.SegaArcade.Gamepads,
  RM.Settings.Catalog, RM.Session.Runtime, RM.Window.Layout, RM.Settings.Runtime,
  RM.ControlsHelp.Content, RM.Settings.Callouts, RM.Settings.Devices;

type
  TArcadeTimeInput = class(TPlatformInputHandler)
  public
    class function KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy; override;
  end;

class function TArcadeTimeInput.KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy;
begin
  Result := inherited KeyPolicy(Context);
  Result.ControlKeys := [vkF7, vkF10];
end;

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

procedure LoadExtendedGamepad(Input: TInputManager; Port: Integer);
begin
  LoadGamepadPreset(Input, Port);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.X), TGamepadButton.LeftShoulder);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Y), TGamepadButton.North);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Z), TGamepadButton.RightShoulder);
end;

procedure RegisterSegaArcadeServices(const SystemId, IconData: string; SettingsClass: TSettingsPlatformClass; Extended, TimeKeys: Boolean);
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
  if TimeKeys then
    RegisterPlatformInputHandler(SystemId, TArcadeTimeInput)
  else
    RegisterPlatformInputHandler(SystemId, TPlatformInputHandler);
  var Buttons: TEmulatorButtons := [TEmulatorButton.Up, TEmulatorButton.Down,
      TEmulatorButton.Left, TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B,
      TEmulatorButton.C, TEmulatorButton.Select, TEmulatorButton.Start, TEmulatorButton.Mode];
  if Extended then
    Buttons := Buttons + [TEmulatorButton.X, TEmulatorButton.Y, TEmulatorButton.Z];
  var Definition := TPlatformInputDefinition.Create(Buttons);
  Definition.AssignmentButtonOrder := TArray<TEmulatorButton>.Create(
    TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right,
    TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.C,
    TEmulatorButton.Select, TEmulatorButton.Start, TEmulatorButton.Mode);
  if Extended then
    Definition.AssignmentButtonOrder := Definition.AssignmentButtonOrder +
      TArray<TEmulatorButton>.Create(TEmulatorButton.X, TEmulatorButton.Y, TEmulatorButton.Z);
  Definition.ButtonNames[TEmulatorButton.A] := '1';
  Definition.ButtonNames[TEmulatorButton.B] := '2';
  Definition.ButtonNames[TEmulatorButton.C] := '3';
  Definition.ButtonNames[TEmulatorButton.Select] := 'Coin';
  Definition.ButtonNames[TEmulatorButton.Mode] := 'Service';
  if (SystemId = 'playch10') or (SystemId = 'megaplay') or (SystemId = 'megatech') then
  begin
    Definition.ButtonNames[TEmulatorButton.X] := 'Channel select';
    Definition.ButtonNames[TEmulatorButton.Y] := 'Enter';
    if SystemId = 'playch10' then
      Definition.ButtonNames[TEmulatorButton.Z] := 'Reset';
  end;
  if (SystemId = 'system1') or (SystemId = 'system2') then
    Definition.ButtonNames[TEmulatorButton.X] := 'Test switch';
  Definition.LegacyPorts := 4;
  Definition.LegacySection := 'Keys';
  Definition.AfterLegacyBindings := LoadSharedLegacyBindings;
  Definition.UseSharedBindingRules := True;
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  if Extended then
    Definition.LoadGamepadPreset := LoadExtendedGamepad
  else
    Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput(SystemId, Definition);
  RegisterPlatformGamepads(SystemId, TGamepadSegaArcade, []);
  RegisterPlatformPresentation(SystemId, SystemId, IconData);
end;

end.

