unit RM.Platforms.NGP;

interface

uses
  FMXInput, Core.EmulatorRegistry, RM.Input, System.SysUtils;

const
  ROM_SYSTEM_NGP = 'ngp';
  ROM_SYSTEM_NGPC = 'ngpc';

type
  TNGPPlatform = class
  strict private
    class var
      FRegistered: Boolean;
    class function Recognize(Context: TCoreLoadContext): TCoreMatch; static;
    class procedure RegisterPlatforms; static;
    class procedure RegisterCore; static;
    class procedure RegisterServices; static;
    class procedure LoadLegacyKeys(var Keys: TPlatformInputKeyMap); static;
    class procedure RegisterInput; static;
    class procedure RegisterClient; static;
    class procedure LoadGamepadPreset(Input: TInputManager; Port: Integer); static;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  RA.Console, Core.PlatformServices, RM.Input.Gamepads, RM.Settings.Catalog,
  Core.Snapshots, System.StrUtils, Core.Emulation, Core.Platforms,
  Core.Platforms.NGP.Adapter, RM.Platforms.NGP.Settings,
  RM.Platforms.Presentation, RM.Gamepad.Factory, RM.Platforms.NGP.Gamepads,
  RM.Input.Runtime, RM.Session.Runtime, RM.Window.Layout, RM.Settings.Runtime,
  RM.ControlsHelp.Content, RM.Settings.Callouts, RM.Settings.Devices,
  System.Classes;

const
  PlatformIconNGP =
    'M7,3 L28,3 L32,0 L64,0 L68,3 L89,3 C93,3 96,6 96,10 L96,46 C96,53 90,58 83,58 L13,58 C6,58 ' +
    '0,53 0,46 L0,10 C0,6 3,3 7,3 Z M29,7 L67,7 C68.66,7 70,8.34 70,10 L70,45 C70,46.66 68.66,48 ' +
    '67,48 L29,48 C27.34,48 26,46.66 26,45 L26,10 C26,8.34 27.34,7 29,7 Z M32,12 L64,12 C64.55,12 ' +
    '65,12.45 65,13 L65,42 C65,42.55 64.55,43 64,43 L32,43 C31.45,43 31,42.55 31,42 L31,13 C31,12.45 ' +
    '31.45,12 32,12 Z M13,19 C17.97,19 22,23.03 22,28 C22,32.97 17.97,37 13,37 C8.03,37 4,32.97 ' +
    '4,28 C4,23.03 8.03,19 13,19 Z M13,24 C15.21,24 17,25.79 17,28 C17,30.21 15.21,32 13,32 C10.79,32 ' +
    '9,30.21 9,28 C9,25.79 10.79,24 13,24 Z M78,27.5 C80.49,27.5 82.5,29.51 82.5,32 C82.5,34.49 ' +
    '80.49,36.5 78,36.5 C75.51,36.5 73.5,34.49 73.5,32 C73.5,29.51 75.51,27.5 78,27.5 Z M88,20.7 ' +
    'C90.37,20.7 92.3,22.63 92.3,25 C92.3,27.37 90.37,29.3 88,29.3 C85.63,29.3 83.7,27.37 83.7,25 ' +
    'C83.7,22.63 85.63,20.7 88,20.7 Z M77,10 L83,10 C84.1,10 85,10.9 85,12 L85,12 C85,13.1 84.1,14 ' +
    '83,14 L77,14 C75.9,14 75,13.1 75,12 L75,12 C75,10.9 75.9,10 77,10 Z M8,45 L11,45 L11,51 L8,51 ' +
    'Z M13.5,45 L16.5,45 L16.5,51 L13.5,51 Z M19,45 L22,45 L22,51 L19,51 Z';
  PlatformIconNGPC =
    'M10,4 L23,4 L29,0 L67,0 L73,4 L86,4 C93,4 96,11 96,20 L96,42 C96,55 82,61 71,57 L65,53 L31,53 ' +
    'L25,57 C14,61 0,55 0,42 L0,20 C0,11 3,4 10,4 Z M34,6 L62,6 C65.87,6 69,9.13 69,13 L69,40 C69,43.87 ' +
    '65.87,47 62,47 L34,47 C30.13,47 27,43.87 27,40 L27,13 C27,9.13 30.13,6 34,6 Z M34,12 L62,12 ' +
    'C63.1,12 64,12.9 64,14 L64,39 C64,40.1 63.1,41 62,41 L34,41 C32.9,41 32,40.1 32,39 L32,14 C32,12.9 ' +
    '32.9,12 34,12 Z M13,17 C17.97,17 22,21.03 22,26 C22,30.97 17.97,35 13,35 C8.03,35 4,30.97 4,26 ' +
    'C4,21.03 8.03,17 13,17 Z M13,22 C15.21,22 17,23.79 17,26 C17,28.21 15.21,30 13,30 C10.79,30 ' +
    '9,28.21 9,26 C9,23.79 10.79,22 13,22 Z M78,25.3 C80.6,25.3 82.7,27.4 82.7,30 C82.7,32.6 80.6,34.7 ' +
    '78,34.7 C75.4,34.7 73.3,32.6 73.3,30 C73.3,27.4 75.4,25.3 78,25.3 Z M88,18.7 C90.37,18.7 92.3,20.63 ' +
    '92.3,23 C92.3,25.37 90.37,27.3 88,27.3 C85.63,27.3 83.7,25.37 83.7,23 C83.7,20.63 85.63,18.7 ' +
    '88,18.7 Z M7,42 L10,41 L13,48 L10,49 Z M12,42 L15,41 L18,48 L15,49 Z M17,42 L20,41 L23,48 L20,49 ' +
    'Z M81,38.7 C82.82,38.7 84.3,40.18 84.3,42 C84.3,43.82 82.82,45.3 81,45.3 C79.18,45.3 77.7,43.82 ' +
    '77.7,42 C77.7,40.18 79.18,38.7 81,38.7 Z';
  NGP_IMAGE_MAX_SIZE = 64 * 1024 * 1024;

class procedure TNGPPlatform.LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.East);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
end;

class function TNGPPlatform.Recognize(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Bytes := Context.Data;
  if (Length(Bytes) >= $40) and (Length(Bytes) <= $400000) and
    (Context.Signature(0, 'COPYRIGHT BY SNK CORPORATION') or Context.Signature(0, ' LICENSED BY SNK CORPORATION')) and
    (Bytes[$23] in [$00, $10]) then
  begin
    var SystemId := 'ngp';
    if Bytes[$23] = $10 then
      SystemId := 'ngpc';
    Result := ImageMatch(Context, 'NeoGeoPocket',
      function(const Data: TBytes; Input: TStream): IEmulationCore
      begin
        Result := TNGPCoreAdapter.Create(Input, Context.Storage, Context.RomName);
      end, True, SystemId, '', NGP_IMAGE_MAX_SIZE);
  end;
end;

class procedure TNGPPlatform.RegisterPlatforms;
begin
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HandheldConsole, 'ngp', 'Neo Geo Pocket', 'NGP',
    'SNK', 'NGP Pocket monochrome', 'ngp', ['ngp', 'neogeopocket'],
    ['.ngp', '.ngc'],
    'NeoGeoPocket', 'ngp', 1, '', 25);
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HandheldConsole, 'ngpc', 'Neo Geo Pocket Color', 'NGPC',
    'SNK', 'NGPC Pocket Color', 'ngpc', ['ngpc', 'neogeopocketcolor'],
    ['.ngp', '.ngc'],
    'NeoGeoPocket', 'ngpc', 1, '', 82);
end;

class procedure TNGPPlatform.RegisterCore;
begin
  RegisterPlatforms;
  var Registration := TEmulationCoreRegistration.Create('NGP', ['.ngp', '.ngc']);
  Registration.Add(TCoreLoadStage.Header, 10, Recognize);
  RegisterEmulationCore(Registration);
end;

class procedure TNGPPlatform.RegisterServices;
begin
  RegisterSnapshotPolicy('NGP', TSnapshotPolicy.Create(2));
  RegisterSnapshotPolicy('NGPC', TSnapshotPolicy.Create(2));
end;

class procedure TNGPPlatform.LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
var
  Config: IEmulatorConfig;
begin
  var C := TNGPConfig.Create('');
  Config := C;
  for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
    Keys[0, B] := C.Keys[B];
end;

class procedure TNGPPlatform.RegisterInput;
begin
  var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left,
      TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Start]);
  Definition.ButtonNames[TEmulatorButton.Start] := 'Option';
  Definition.LegacyPorts := 1;
  Definition.LegacySection := 'Keys';
  Definition.AfterLegacyBindings := LoadSharedLegacyBindings;
  Definition.UseSharedBindingRules := True;
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput('ngp', Definition);
  RegisterPlatformInput('ngpc', Definition);
end;

class procedure TNGPPlatform.RegisterClient;
begin
  RegisterSettingsProfile('NeoGeoPocket', TNGPSettings,
    'Use the Pocket or Pocket Color folder for the appropriate system. Keep original dumps ' +
    'when firmware or cartridge detection behaves unexpectedly. Save progress in the game when ' +
    'it supports cartridge save memory.');
  RegisterPlatformSettingsDevices('ngp', TPlatformSettingsDevices);
  RegisterPlatformSettingsDevices('ngpc', TPlatformSettingsDevices);
  RegisterPlatformDeviceCallouts('ngp', TPlatformDeviceCallouts);
  RegisterPlatformDeviceCallouts('ngpc', TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp('ngp', TPlatformControlsHelp);
  RegisterPlatformControlsHelp('ngpc', TPlatformControlsHelp);
  RegisterPlatformSettingsHandler('ngp', TPlatformSettingsHandler);
  RegisterPlatformSettingsHandler('ngpc', TPlatformSettingsHandler);
  RegisterPlatformWindowLayout('ngp', TPlatformWindowLayout);
  RegisterPlatformWindowLayout('ngpc', TPlatformWindowLayout);
  RegisterPlatformSessionHandler('ngp', TPlatformSessionHandler);
  RegisterPlatformSessionHandler('ngpc', TPlatformSessionHandler);
  RegisterPlatformInputHandler('ngp', TPlatformInputHandler);
  RegisterPlatformInputHandler('ngpc', TPlatformInputHandler);
  RegisterInput;
  RegisterPlatformGamepads('ngp', TGamepadNGPStandart, []);
  RegisterPlatformGamepads('ngpc', TGamepadNGPCStandart, []);
  RegisterPlatformPresentation('ngp', 'ngp', PlatformIconNGP);
  RegisterPlatformPresentation('ngpc', 'ngpc', PlatformIconNGPC);
end;

class procedure TNGPPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterServices;
  RegisterCore;
  RegisterClient;
  FRegistered := True;
  RegisterPlatformAchievementMedia('ngp', RAConsoleNeoGeoPocket, TPlatformRegistry.Require('ngp').Extensions);
  RegisterPlatformAchievementMedia('ngpc', RAConsoleNeoGeoPocket, TPlatformRegistry.Require('ngpc').Extensions);
end;

end.

