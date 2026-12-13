unit RM.Platforms.WS;

interface

uses
  FMXInput, Core.EmulatorRegistry, RM.Input, System.SysUtils;

const
  ROM_SYSTEM_WS = 'ws';
  ROM_SYSTEM_WSC = 'wsc';

type
  TWSPlatform = class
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
  Core.Platforms.WS.Adapter, RM.Platforms.WS.Settings, RM.Platforms.Presentation,
  RM.Gamepad.Factory, RM.Platforms.WS.Gamepads, RM.Input.Runtime,
  RM.Session.Runtime, RM.Window.Layout, RM.Settings.Runtime,
  RM.ControlsHelp.Content, RM.Settings.Callouts, RM.Settings.Devices,
  System.Classes, WS.Cartridge, RM.Platforms.WS.Help;

const
  PlatformIcon =
    'M9,0 L88,0 C93,0 96,4 96,9 L96,45 C96,53 90,56 82,56 L13,56 C4,56 0,51 0,43 L0,14 C0,6 3,0 ' +
    '9,0 Z M6.4,11.6 C8.28,11.6 9.8,13.12 9.8,15 C9.8,16.88 8.28,18.4 6.4,18.4 C4.52,18.4 3,16.88 ' +
    '3,15 C3,13.12 4.52,11.6 6.4,11.6 Z M19.6,11.6 C21.48,11.6 23,13.12 23,15 C23,16.88 21.48,18.4 ' +
    '19.6,18.4 C17.72,18.4 16.2,16.88 16.2,15 C16.2,13.12 17.72,11.6 19.6,11.6 Z M13,18.2 C14.88,18.2 ' +
    '16.4,19.72 16.4,21.6 C16.4,23.48 14.88,25 13,25 C11.12,25 9.6,23.48 9.6,21.6 C9.6,19.72 11.12,18.2 ' +
    '13,18.2 Z M13,5 C14.88,5 16.4,6.52 16.4,8.4 C16.4,10.28 14.88,11.8 13,11.8 C11.12,11.8 9.6,10.28 ' +
    '9.6,8.4 C9.6,6.52 11.12,5 13,5 Z M6.4,36.6 C8.28,36.6 9.8,38.12 9.8,40 C9.8,41.88 8.28,43.4 ' +
    '6.4,43.4 C4.52,43.4 3,41.88 3,40 C3,38.12 4.52,36.6 6.4,36.6 Z M19.6,36.6 C21.48,36.6 23,38.12 ' +
    '23,40 C23,41.88 21.48,43.4 19.6,43.4 C17.72,43.4 16.2,41.88 16.2,40 C16.2,38.12 17.72,36.6 ' +
    '19.6,36.6 Z M13,43.2 C14.88,43.2 16.4,44.72 16.4,46.6 C16.4,48.48 14.88,50 13,50 C11.12,50 ' +
    '9.6,48.48 9.6,46.6 C9.6,44.72 11.12,43.2 13,43.2 Z M13,30 C14.88,30 16.4,31.52 16.4,33.4 C16.4,35.28 ' +
    '14.88,36.8 13,36.8 C11.12,36.8 9.6,35.28 9.6,33.4 C9.6,31.52 11.12,30 13,30 Z M29,6 L71,6 C72.66,6 ' +
    '74,7.34 74,9 L74,41 C74,42.66 72.66,44 71,44 L29,44 C27.34,44 26,42.66 26,41 L26,9 C26,7.34 ' +
    '27.34,6 29,6 Z M32,11 L68,11 C68.55,11 69,11.45 69,12 L69,38 C69,38.55 68.55,39 68,39 L32,39 ' +
    'C31.45,39 31,38.55 31,38 L31,12 C31,11.45 31.45,11 32,11 Z M34,48 L39,48 C40.1,48 41,48.9 41,50 ' +
    'L41,50 C41,51.1 40.1,52 39,52 L34,52 C32.9,52 32,51.1 32,50 L32,50 C32,48.9 32.9,48 34,48 Z ' +
    'M50,48 L57,48 C58.1,48 59,48.9 59,50 L59,50 C59,51.1 58.1,52 57,52 L50,52 C48.9,52 48,51.1 ' +
    '48,50 L48,50 C48,48.9 48.9,48 50,48 Z M81,31.2 C83.65,31.2 85.8,33.35 85.8,36 C85.8,38.65 83.65,40.8 ' +
    '81,40.8 C78.35,40.8 76.2,38.65 76.2,36 C76.2,33.35 78.35,31.2 81,31.2 Z M89,21.2 C91.65,21.2 ' +
    '93.8,23.35 93.8,26 C93.8,28.65 91.65,30.8 89,30.8 C86.35,30.8 84.2,28.65 84.2,26 C84.2,23.35 ' +
    '86.35,21.2 89,21.2 Z M79,10 L81.7,10 L81.7,18 L79,18 Z M84,10 L86.7,10 L86.7,18 L84,18 Z M89,10 ' +
    'L91.7,10 L91.7,18 L89,18 Z';
  PlatformIconColor =
    'M12,1 L84,1 C93,1 96,6 96,16 L96,44 C96,55 86,60 77,60 C66,60 62,56 50,56 L27,56 C18,56 14,60 ' +
    '7,56 C1,53 0,46 0,36 L0,19 C0,8 3,1 12,1 Z M6.5,12.5 C8.43,12.5 10,14.07 10,16 C10,17.93 8.43,19.5 ' +
    '6.5,19.5 C4.57,19.5 3,17.93 3,16 C3,14.07 4.57,12.5 6.5,12.5 Z M19.5,12.5 C21.43,12.5 23,14.07 ' +
    '23,16 C23,17.93 21.43,19.5 19.5,19.5 C17.57,19.5 16,17.93 16,16 C16,14.07 17.57,12.5 19.5,12.5 ' +
    'Z M13,19 C14.93,19 16.5,20.57 16.5,22.5 C16.5,24.43 14.93,26 13,26 C11.07,26 9.5,24.43 9.5,22.5 ' +
    'C9.5,20.57 11.07,19 13,19 Z M13,6 C14.93,6 16.5,7.57 16.5,9.5 C16.5,11.43 14.93,13 13,13 C11.07,13 ' +
    '9.5,11.43 9.5,9.5 C9.5,7.57 11.07,6 13,6 Z M6.5,37.5 C8.43,37.5 10,39.07 10,41 C10,42.93 8.43,44.5 ' +
    '6.5,44.5 C4.57,44.5 3,42.93 3,41 C3,39.07 4.57,37.5 6.5,37.5 Z M19.5,37.5 C21.43,37.5 23,39.07 ' +
    '23,41 C23,42.93 21.43,44.5 19.5,44.5 C17.57,44.5 16,42.93 16,41 C16,39.07 17.57,37.5 19.5,37.5 ' +
    'Z M13,44 C14.93,44 16.5,45.57 16.5,47.5 C16.5,49.43 14.93,51 13,51 C11.07,51 9.5,49.43 9.5,47.5 ' +
    'C9.5,45.57 11.07,44 13,44 Z M13,31 C14.93,31 16.5,32.57 16.5,34.5 C16.5,36.43 14.93,38 13,38 ' +
    'C11.07,38 9.5,36.43 9.5,34.5 C9.5,32.57 11.07,31 13,31 Z M31,6 L68,6 C72,6 74,9 74,13 L74,40 ' +
    'L65,50 L31,50 C27,50 25,47 25,43 L25,13 C25,9 27,6 31,6 Z M32,11 L67,11 C68.1,11 69,11.9 69,13 ' +
    'L69,36 C69,37.1 68.1,38 67,38 L32,38 C30.9,38 30,37.1 30,36 L30,13 C30,11.9 30.9,11 32,11 Z ' +
    'M34,42 L39,42 C40.1,42 41,42.9 41,44 L41,44 C41,45.1 40.1,46 39,46 L34,46 C32.9,46 32,45.1 ' +
    '32,44 L32,44 C32,42.9 32.9,42 34,42 Z M46,47 L51,41 L55,41 L50,47 Z M52,47 L57,41 L61,41 L56,47 ' +
    'Z M58,47 L63,41 L67,41 L62,47 Z M81,30.2 C83.65,30.2 85.8,32.35 85.8,35 C85.8,37.65 83.65,39.8 ' +
    '81,39.8 C78.35,39.8 76.2,37.65 76.2,35 C76.2,32.35 78.35,30.2 81,30.2 Z M89,20.2 C91.65,20.2 ' +
    '93.8,22.35 93.8,25 C93.8,27.65 91.65,29.8 89,29.8 C86.35,29.8 84.2,27.65 84.2,25 C84.2,22.35 ' +
    '86.35,20.2 89,20.2 Z M85,8 C87.21,8 89,9.79 89,12 C89,14.21 87.21,16 85,16 C82.79,16 81,14.21 ' +
    '81,12 C81,9.79 82.79,8 85,8 Z M78,46 L87,46 C88.1,46 89,46.9 89,48 L89,49 C89,50.1 88.1,51 ' +
    '87,51 L78,51 C76.9,51 76,50.1 76,49 L76,48 C76,46.9 76.9,46 78,46 Z';
  WS_IMAGE_MAX_SIZE = 64 * 1024 * 1024;

class procedure TWSPlatform.LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.East);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
  AddStandardAxis(Input, Port, PadAction(Port, TEmulatorButton.C), TGamepadAxis.RightX, -1);
  AddStandardAxis(Input, Port, PadAction(Port, TEmulatorButton.X), TGamepadAxis.RightY, -1);
  AddStandardAxis(Input, Port, PadAction(Port, TEmulatorButton.Y), TGamepadAxis.RightX, 1);
  AddStandardAxis(Input, Port, PadAction(Port, TEmulatorButton.Z), TGamepadAxis.RightY, 1);
end;

class function TWSPlatform.Recognize(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Bytes := Context.Data;
  if TWSCartridge.Recognize(Bytes) then
  begin
    var SystemId := 'ws';
    if (Bytes[Length(Bytes) - 9] <> 0) or Context.HasExtension(['.wsc']) then
      SystemId := 'wsc';
    Result := ImageMatch(Context, 'WonderSwan',
      function(const Data: TBytes; Input: TStream): IEmulationCore
      begin
        Result := TWSCoreAdapter.Create(Input, Context.Storage, Context.RomName, Context.SourceName);
      end, True, SystemId, '', WS_IMAGE_MAX_SIZE);
  end;
end;

class procedure TWSPlatform.RegisterPlatforms;
begin
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HandheldConsole, 'ws', 'WonderSwan', 'WS',
    'Bandai', 'WS Pocket monochrome', 'ws', ['ws', 'wonderswan', 'wswan'],
    ['.ws', '.wsc'],
    'WonderSwan', 'ws', 1, '', 45);
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HandheldConsole, 'wsc', 'WonderSwan Color', 'WSC',
    'Bandai', 'WSC Pocket Color', 'wsc', ['wsc', 'wonderswancolor', 'wswanc'],
    ['.ws', '.wsc'],
    'WonderSwan', 'wsc', 1, '', 46);
end;

class procedure TWSPlatform.RegisterCore;
begin
  RegisterPlatforms;
  var Registration := TEmulationCoreRegistration.Create('WS', ['.ws', '.wsc']);
  Registration.Add(TCoreLoadStage.Header, 10, Recognize);
  RegisterEmulationCore(Registration);
end;

class procedure TWSPlatform.RegisterServices;
begin
  RegisterSnapshotPolicy('WS', TSnapshotPolicy.Create(3));
  RegisterSnapshotPolicy('WSC', TSnapshotPolicy.Create(3));
end;

class procedure TWSPlatform.LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
var
  Config: IEmulatorConfig;
begin
  var C := TWSConfig.Create('');
  Config := C;
  for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
    Keys[0, B] := C.Keys[B];
end;

class procedure TWSPlatform.RegisterInput;
begin
  var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left,
      TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Start,
      TEmulatorButton.C, TEmulatorButton.X, TEmulatorButton.Y, TEmulatorButton.Z]);
  Definition.AssignmentButtonOrder := TArray<TEmulatorButton>.Create(
    TEmulatorButton.Up, TEmulatorButton.Right, TEmulatorButton.Down, TEmulatorButton.Left,
    TEmulatorButton.X, TEmulatorButton.Y, TEmulatorButton.Z, TEmulatorButton.C,
    TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Start);
  Definition.ButtonNames[TEmulatorButton.Up] := 'X1 / Up';
  Definition.ButtonNames[TEmulatorButton.Right] := 'X2 / Right';
  Definition.ButtonNames[TEmulatorButton.Down] := 'X3 / Down';
  Definition.ButtonNames[TEmulatorButton.Left] := 'X4 / Left';
  Definition.ButtonNames[TEmulatorButton.X] := 'Y1 / Up';
  Definition.ButtonNames[TEmulatorButton.Y] := 'Y2 / Right';
  Definition.ButtonNames[TEmulatorButton.Z] := 'Y3 / Down';
  Definition.ButtonNames[TEmulatorButton.C] := 'Y4 / Left';
  Definition.LegacyPorts := 1;
  Definition.LegacySection := 'Keys';
  Definition.AfterLegacyBindings := LoadSharedLegacyBindings;
  Definition.UseSharedBindingRules := True;
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput('ws', Definition);
  RegisterPlatformInput('wsc', Definition);
end;

class procedure TWSPlatform.RegisterClient;
begin
  RegisterSettingsProfile('WonderSwan', TWSSettings,
    'Automatic model selection follows the image. Change the model only if the game requires ' +
    'specific hardware. For vertical games, check the screen orientation and bindings for both ' +
    'directional pads.');
  RegisterPlatformSettingsDevices('ws', TPlatformSettingsDevices);
  RegisterPlatformSettingsDevices('wsc', TPlatformSettingsDevices);
  RegisterPlatformDeviceCallouts('ws', TPlatformDeviceCallouts);
  RegisterPlatformDeviceCallouts('wsc', TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp('ws', TWSControlsHelp);
  RegisterPlatformControlsHelp('wsc', TWSControlsHelp);
  RegisterPlatformSettingsHandler('ws', TPlatformSettingsHandler);
  RegisterPlatformSettingsHandler('wsc', TPlatformSettingsHandler);
  RegisterPlatformWindowLayout('ws', TPlatformWindowLayout);
  RegisterPlatformWindowLayout('wsc', TPlatformWindowLayout);
  RegisterPlatformSessionHandler('ws', TPlatformSessionHandler);
  RegisterPlatformSessionHandler('wsc', TPlatformSessionHandler);
  RegisterPlatformInputHandler('ws', TPlatformInputHandler);
  RegisterPlatformInputHandler('wsc', TPlatformInputHandler);
  RegisterInput;
  RegisterPlatformGamepads('ws', TGamepadWSStandart, []);
  RegisterPlatformGamepads('wsc', TGamepadWSCStandart, []);
  RegisterPlatformPresentation('ws', 'ws', PlatformIcon);
  RegisterPlatformPresentation('wsc', 'wsc', PlatformIconColor);
end;

class procedure TWSPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterServices;
  RegisterCore;
  RegisterClient;
  FRegistered := True;
  RegisterPlatformAchievementMedia('ws', RAConsoleWonderSwan, TPlatformRegistry.Require('ws').Extensions);
  RegisterPlatformAchievementMedia('wsc', RAConsoleWonderSwan, TPlatformRegistry.Require('wsc').Extensions);
end;

end.

