unit RM.Platforms.PSArcade;

interface

procedure RegisterPSArcadePlatform;

const
  PSArcadeBoardCaption = 'PS1 arcade board';
  PSArcadeFirmwareCaption = 'Arcade BIOS folder';
  PSArcadeFirmwareHint = 'The supported boards have built-in firmware. Use this folder for optional Capcom BIOS archives. RetroMul also looks beside the game and in its firmware subfolder.';
  PSArcadeDIPCaption = 'Board DIP switches';
  PSArcadeDIPHint = 'Use -1 for board defaults or 0–15 for a switch mask. Reopen the game to apply changes.';
  PSArcadeHelp = 'Open a supported MAME game set directly, including ZIP files that contain the game ZIP. In Point Blank 2, aim with the mouse and use the left mouse button to fire.';

implementation

uses
  FMXInput, Core.Emulation, Core.EmulatorRegistry, Core.Platforms,
  Core.PlatformServices, Core.Snapshots, PS1.Arcade.ROMs,
  Core.Platforms.PSArcade.Adapter, RM.Input, RM.Input.Gamepads, RM.Input.Runtime,
  RM.Gamepad.Factory, RM.Platforms.System32.Gamepads, RM.Platforms.Presentation,
  RM.Settings.Catalog, RM.Settings.Platform, RM.Settings.Builder,
  RM.Settings.Runtime, RM.Settings.Callouts, RM.Settings.Devices,
  RM.ControlsHelp.Content, RM.Session.Runtime, RM.Window.Layout;

const
  PlatformIcon =
    'M14.9979,5 C18.8639,5 21.9979,8.13401 21.9979,12 C21.9979,15.7855 18.9931,18.8691 15.2385,18.9959 ' +
    'L14.9979,19 L9.00211,19 C5.13611,19 2.00211,15.866 2.00211,12 ' +
    'C2.00211,8.21455 5.00689,5.1309 8.76146,5.00406 L9.00211,5 L14.9979,5 Z M14.9979,6.5 L9.00211,6.5 ' +
    'C5.96454,6.5 3.50211,8.96243 3.50211,12 C3.50211,14.9635 5.84589,17.3795 8.7809,17.4956 L9.00211,17.5 ' +
    'L14.9979,17.5 C18.0354,17.5 20.4979,15.0376 20.4979,12 ' +
    'C20.4979,9.03652 18.1541,6.62046 15.2191,6.50437 L14.9979,6.5 Z M7.99999,9 ' +
    'C8.4142,9 8.74999,9.33579 8.74999,9.75 L8.74911,11.248 L10.25,11.2487 ' +
    'C10.6642,11.2487 11,11.5845 11,11.9987 C11,12.413 10.6642,12.7487 10.25,12.7487 L8.74911,12.748 ' +
    'L8.74999,14.25 C8.74999,14.6642 8.4142,15 7.99999,15 C7.58578,15 7.24999,14.6642 7.24999,14.25 ' +
    'L7.24911,12.748 L5.74999,12.7487 C5.33578,12.7487 4.99999,12.413 4.99999,11.9987 ' +
    'C4.99999,11.5845 5.33578,11.2487 5.74999,11.2487 L7.24911,11.248 L7.24999,9.75 ' +
    'C7.24999,9.33579 7.58578,9 7.99999,9 Z M14.75,12.5 C15.4403,12.5 16,13.0596 16,13.75 ' +
    'C16,14.4404 15.4403,15 14.75,15 C14.0596,15 13.5,14.4404 13.5,13.75 ' +
    'C13.5,13.0596 14.0596,12.5 14.75,12.5 Z M16.75,9 C17.4403,9 18,9.55964 18,10.25 ' +
    'C18,10.9404 17.4403,11.5 16.75,11.5 C16.0596,11.5 15.5,10.9404 15.5,10.25 ' +
    'C15.5,9.55964 16.0596,9 16.75,9 Z';

type
  TPSArcadeSettings = class(TSettingsPlatform)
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

function Recognize(Context: TCoreLoadContext): TCoreMatch;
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

procedure LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
var
  Config: IEmulatorConfig;
begin
  var Defaults := TPSArcadeConfig.Create('', nil);
  Config := Defaults;
  for var Port := 0 to 1 do
    for var Button := Low(TEmulatorButton) to High(TEmulatorButton) do
      Keys[Port, Button] := Defaults.Keys[Port, Button];
end;

procedure LoadGamepadPreset(Input: TInputManager; Port: Integer);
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

procedure RegisterPSArcadePlatform;
begin
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Arcade, PSArcadeId, PSArcadeName, PSArcadeName,
    'Namco / Capcom', 'Namco System 11 System 12 Capcom ZN-1 ZN-2 PlayStation',
    PSArcadeId, [PSArcadeId, 'namcos11', 'namcos12', 'capcomzn'], [], 'PSArcade', PSArcadeId, 2);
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
end;

end.

