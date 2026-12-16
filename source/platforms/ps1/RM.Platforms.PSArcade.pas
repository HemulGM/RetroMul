unit RM.Platforms.PSArcade;

interface

uses
  Core.EmulatorRegistry, RM.Input, FMXInput;

type
  TPSArcadePlatform = class
  strict private
    class var
      FRegistered: Boolean;
    class function Recognize(Context: TCoreLoadContext): TCoreMatch; static;
    class procedure LoadLegacyKeys(var Keys: TPlatformInputKeyMap); static;
    class procedure LoadGamepadPreset(Input: TInputManager; Port: Integer); static;
  public
    class procedure RegisterPlatform; static;
  end;

const
  PSArcadeBoardCaption = 'PS1 arcade board';
  PSArcadeFirmwareCaption = 'Arcade BIOS folder';
  PSArcadeFirmwareHint = 'The supported boards have built-in firmware. Use this folder for optional Capcom BIOS archives. RetroMul also looks beside the game and in its firmware subfolder.';
  PSArcadeDIPCaption = 'Board DIP switches';
  PSArcadeDIPHint = 'Use -1 for board defaults or 0–15 for a switch mask. Reopen the game to apply changes.';
  PSArcadeHelp = 'Open a supported MAME game set directly, including ZIP files that contain the game ZIP. In Point Blank 2, aim with the mouse and use the left mouse button to fire.';

implementation

uses
  Core.Emulation, Core.Platforms, Core.PlatformServices, Core.Snapshots,
  PS1.Arcade.ROMs, Core.Platforms.PSArcade.Adapter, RM.Input.Gamepads,
  RM.Input.Runtime, RM.Gamepad.Factory, RM.Platforms.System32.Gamepads,
  RM.Platforms.Presentation, RM.Settings.Catalog, RM.Platforms.PS1.Settings,
  RM.Settings.Builder, RM.Settings.Runtime, RM.Settings.Callouts,
  RM.Settings.Devices, RM.ControlsHelp.Content, RM.Session.Runtime,
  RM.Window.Layout;

const
  PlatformIcon =
    'M24,0 L72,0 C81,0 87,5 87,15 L87,44 L96,56 L96,71 L86,75 L82,91 L86,96 L10,96 L14,91 L10,75 ' +
    'L0,71 L0,56 L9,44 L9,15 C9,5 15,0 24,0 Z M23,7 L73,7 C76.31,7 79,9.69 79,13 L79,40 C79,43.31 ' +
    '76.31,46 73,46 L23,46 C19.69,46 17,43.31 17,40 L17,13 C17,9.69 19.69,7 23,7 Z M36,14 L44,27 ' +
    'L28,27 Z M60,14.5 C63.59,14.5 66.5,17.41 66.5,21 C66.5,24.59 63.59,27.5 60,27.5 C56.41,27.5 ' +
    '53.5,24.59 53.5,21 C53.5,17.41 56.41,14.5 60,14.5 Z M30,31 L41,31 L41,41 L30,41 Z M54,33 L57,30 ' +
    'L60,33 L63,30 L66,33 L63,36 L66,39 L63,42 L60,39 L57,42 L54,39 L57,36 Z M12,66 L12,62 L20,62 ' +
    'L20,59 C12,54 18,48 23,48 C30,48 33,55 26,59 L26,62 L35,62 L35,66 Z M52,50.2 C54.1,50.2 55.8,51.9 ' +
    '55.8,54 C55.8,56.1 54.1,57.8 52,57.8 C49.9,57.8 48.2,56.1 48.2,54 C48.2,51.9 49.9,50.2 52,50.2 ' +
    'Z M63,50.2 C65.1,50.2 66.8,51.9 66.8,54 C66.8,56.1 65.1,57.8 63,57.8 C60.9,57.8 59.2,56.1 59.2,54 ' +
    'C59.2,51.9 60.9,50.2 63,50.2 Z M74,50.2 C76.1,50.2 77.8,51.9 77.8,54 C77.8,56.1 76.1,57.8 74,57.8 ' +
    'C71.9,57.8 70.2,56.1 70.2,54 C70.2,51.9 71.9,50.2 74,50.2 Z M48,60.2 C50.1,60.2 51.8,61.9 51.8,64 ' +
    'C51.8,66.1 50.1,67.8 48,67.8 C45.9,67.8 44.2,66.1 44.2,64 C44.2,61.9 45.9,60.2 48,60.2 Z M59,60.2 ' +
    'C61.1,60.2 62.8,61.9 62.8,64 C62.8,66.1 61.1,67.8 59,67.8 C56.9,67.8 55.2,66.1 55.2,64 C55.2,61.9 ' +
    '56.9,60.2 59,60.2 Z M70,60.2 C72.1,60.2 73.8,61.9 73.8,64 C73.8,66.1 72.1,67.8 70,67.8 C67.9,67.8 ' +
    '66.2,66.1 66.2,64 C66.2,61.9 67.9,60.2 70,60.2 Z M13,70 L83,70 L83,74 L13,74 Z M25,79 L52,79 ' +
    'C53.1,79 54,79.9 54,81 L54,87 C54,88.1 53.1,89 52,89 L25,89 C23.9,89 23,88.1 23,87 L23,81 C23,79.9 ' +
    '23.9,79 25,79 Z M61,79 L66,79 L66,89 L61,89 Z M70,79 L75,79 L75,89 L70,89 Z';

type
  TPSArcadeSettings = class(TPS1VideoSettings)
  public
    function HasConfiguration: Boolean; override;
    procedure Configuration(Context: TSettingsPageBuilder); override;
  end;

function TPSArcadeSettings.HasConfiguration: Boolean;
begin
  Result := True;
end;

procedure TPSArcadeSettings.Configuration(Context: TSettingsPageBuilder);
begin
  Context.Heading('GroupPSArcadeBoard', PSArcadeBoardCaption);
  var Firmware := Context.AddPath('RowPSArcadeFirmware', PSArcadeFirmwareCaption,
    PSArcadeFirmwareHint, 'PSArcade', 'FirmwareDirectory', '', True);
  Firmware.ApplyMode := TSettingsApplyMode.OnNextLoad;
  var DIP := Context.AddInteger('RowPSArcadeDIP', PSArcadeDIPCaption, PSArcadeDIPHint, 'PSArcade', 'DIP', -1, 15);
  DIP.Min := -1;
  DIP.ApplyMode := TSettingsApplyMode.OnNextLoad;
end;

class function TPSArcadePlatform.Recognize(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var RomSet: TPSArcadeSet;
  var Archive := Context.Archive;
  if TPSArcadeSet.Identify(Archive, Context.SourceName, RomSet, Context.Storage) then
  begin
    Result := TCoreMatch.Create(PSArcadeId,
      function: IEmulationCore
      begin
        Result := TPSArcadeAdapter.Create(Archive, RomSet, Context.Storage, Context.RomName);
      end);
    Result.Format.SystemId := PSArcadeId;
  end;
end;

class procedure TPSArcadePlatform.LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
var
  Config: IEmulatorConfig;
begin
  var Defaults := TPSArcadeConfig.Create('', nil);
  Config := Defaults;
  for var Port := 0 to 1 do
    for var Button := Low(TEmulatorButton) to High(TEmulatorButton) do
      Keys[Port, Button] := Defaults.Keys[Port, Button];
end;

class procedure TPSArcadePlatform.LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Button := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Button), Ord(Button), True);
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

class procedure TPSArcadePlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Arcade, PSArcadeId, PSArcadeName, PSArcadeName,
    'Namco / Capcom', 'Namco System 11 System 12 Capcom ZN-1 ZN-2 PlayStation',
    PSArcadeId, [PSArcadeId, 'namcos11', 'namcos12', 'capcomzn'], [], 'PSArcade', PSArcadeId, 2, '', 75);
  var Registration := TEmulationCoreRegistration.Create(PSArcadeId, []);
  Registration.Add(TCoreLoadStage.Container, 20, Recognize);
  RegisterEmulationCore(Registration);
  var Services := Default(TPlatformServices);
  Services.CompanionArchives := ['coh1000c', 'coh3002c'];
  RegisterPlatformServices(PSArcadeId, Services);
  var Policy := TSnapshotPolicy.Create(3);
  Policy.AcceptedVersions := [1, 2];
  RegisterSnapshotPolicy(PSArcadeId, Policy);
  RegisterPlatformPresentation(PSArcadeId, PSArcadeId, PlatformIcon);
  RegisterSettingsPlatform(PSArcadeId, TPSArcadeSettings, PSArcadeHelp);
  RegisterPlatformSettingsDevices(PSArcadeId, TPlatformSettingsDevices);
  RegisterPlatformDeviceCallouts(PSArcadeId, TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp(PSArcadeId, TPlatformControlsHelp);
  RegisterPlatformSettingsHandler(PSArcadeId, TPlatformSettingsHandler);
  RegisterPlatformWindowLayout(PSArcadeId, TPlatformWindowLayout);
  RegisterPlatformSessionHandler(PSArcadeId, TPlatformSessionHandler);
  RegisterPlatformInputHandler(PSArcadeId, TPlatformInputHandler);
  var Definition := TPlatformInputDefinition.Create([Low(TEmulatorButton)..High(TEmulatorButton)]);
  Definition.AssignmentButtonOrder := TArray<TEmulatorButton>.Create(
    TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right,
    TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.C, TEmulatorButton.X,
    TEmulatorButton.Y, TEmulatorButton.Z, TEmulatorButton.Select, TEmulatorButton.Start, TEmulatorButton.Mode);
  Definition.ButtonNames[TEmulatorButton.A] := '1';
  Definition.ButtonNames[TEmulatorButton.B] := '2';
  Definition.ButtonNames[TEmulatorButton.C] := '3';
  Definition.ButtonNames[TEmulatorButton.X] := '4';
  Definition.ButtonNames[TEmulatorButton.Y] := '5';
  Definition.ButtonNames[TEmulatorButton.Z] := '6';
  Definition.ButtonNames[TEmulatorButton.Select] := 'Coin';
  Definition.ButtonNames[TEmulatorButton.Mode] := 'Service';
  Definition.LegacyPorts := 2;
  Definition.LegacySection := 'Keys';
  Definition.AfterLegacyBindings := LoadSharedLegacyBindings;
  Definition.UseSharedBindingRules := True;
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput(PSArcadeId, Definition);
  RegisterPlatformGamepads(PSArcadeId, TGamepadSystem32, []);
  FRegistered := True;
end;

end.

