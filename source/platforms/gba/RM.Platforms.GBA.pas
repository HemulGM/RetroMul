unit RM.Platforms.GBA;

interface

uses
  FMXInput, Core.EmulatorRegistry, RM.Input, System.SysUtils;

const
  ROM_SYSTEM_GBA = 'gba';

type
  TGBAPlatform = class
  strict private
    class var
      FRegistered: Boolean;
    class function Header(Context: TCoreLoadContext): TCoreMatch; static;
    class function ExtensionHint(Context: TCoreLoadContext): TCoreMatch; static;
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
  RM.Input.Gamepads, RM.Settings.Catalog, Core.Snapshots, Core.PlatformServices,
  System.StrUtils, Core.Emulation, Core.Emulation.Types, Core.Platforms,
  Core.Platforms.GBA.Adapter, GBA.Cartridge, RM.Platforms.GBA.Settings,
  RM.Platforms.Presentation, RM.Gamepad.Factory, RM.Platforms.GBA.Gamepads,
  RM.Input.Runtime, RM.Session.Runtime, RM.Window.Layout, RM.Settings.Runtime,
  RM.ControlsHelp.Content, RM.Settings.Callouts, RM.Settings.Devices,
  System.Classes;

const
  PlatformIcon =
    'M23,0 C36,3 60,3 73,0 C88,0 96,12 96,27 C96,41 89,53 77,53 C62,49 34,49 19,53 C7,53 0,41 0,27 ' +
    'C0,12 8,0 23,0 Z M27,8 L69,8 C70.66,8 72,9.34 72,11 L72,40 C72,41.66 70.66,43 69,43 L27,43 ' +
    'C25.34,43 24,41.66 24,40 L24,11 C24,9.34 25.34,8 27,8 Z M30,13 L66,13 C66.55,13 67,13.45 67,14 ' +
    'L67,37 C67,37.55 66.55,38 66,38 L30,38 C29.45,38 29,37.55 29,37 L29,14 C29,13.45 29.45,13 30,13 ' +
    'Z M9,15.5 L15,15.5 L15,21 L20.5,21 L20.5,27 L15,27 L15,32.5 L9,32.5 L9,27 L3.5,27 L3.5,21 L9,21 ' +
    'Z M79,23.5 C81.49,23.5 83.5,25.51 83.5,28 C83.5,30.49 81.49,32.5 79,32.5 C76.51,32.5 74.5,30.49 ' +
    '74.5,28 C74.5,25.51 76.51,23.5 79,23.5 Z M88,16.9 C90.26,16.9 92.1,18.74 92.1,21 C92.1,23.26 ' +
    '90.26,25.1 88,25.1 C85.74,25.1 83.9,23.26 83.9,21 C83.9,18.74 85.74,16.9 88,16.9 Z M14,37.5 ' +
    'C15.38,37.5 16.5,38.62 16.5,40 C16.5,41.38 15.38,42.5 14,42.5 C12.62,42.5 11.5,41.38 11.5,40 ' +
    'C11.5,38.62 12.62,37.5 14,37.5 Z M20,33.5 C21.38,33.5 22.5,34.62 22.5,36 C22.5,37.38 21.38,38.5 ' +
    '20,38.5 C18.62,38.5 17.5,37.38 17.5,36 C17.5,34.62 18.62,33.5 20,33.5 Z M76,37 L78.7,37 L78.7,43 ' +
    'L76,43 Z M80.7,37 L83.4,37 L83.4,43 L80.7,43 Z M85.4,37 L88.1,37 L88.1,43 L85.4,43 Z';
  GBA_IMAGE_MAX_SIZE = 64 * 1024 * 1024;

class procedure TGBAPlatform.LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.East);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Select), TGamepadButton.Select);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.C), TGamepadButton.LeftShoulder);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Z), TGamepadButton.RightShoulder);
end;

class function TGBAPlatform.Header(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  if IsGBAROM(Context.Data) then
    Result := ImageMatch(Context, 'GBA',
      function(const Data: TBytes; Input: TStream): IEmulationCore
      begin
        Result := TGBACoreAdapter.Create(Input, Context.Storage, Context.RomName);
      end, True, 'gba', '', GBA_IMAGE_MAX_SIZE);
end;

class function TGBAPlatform.ExtensionHint(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  if not Context.HeaderRecognized and Context.HasExtension(['.gba']) then
    Result := ImageMatch(Context, 'GBA',
      function(const Data: TBytes; Input: TStream): IEmulationCore
      begin
        Result := TGBACoreAdapter.Create(Input, Context.Storage, Context.RomName);
      end, True, 'gba', '', GBA_IMAGE_MAX_SIZE);
end;

class procedure TGBAPlatform.RegisterPlatforms;
begin
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HandheldConsole, 'gba', 'Game Boy Advance', 'GBA',
    'Nintendo', 'GBA AGB', 'gba', ['gba'],
    ['.gba'],
    'GBA', 'gba', 1, '', 12);
end;

class procedure TGBAPlatform.RegisterCore;
begin
  RegisterPlatforms;
  var Registration := TEmulationCoreRegistration.Create('GBA', ['.gba']);
  Registration.Add(TCoreLoadStage.Header, 90, Header);
  Registration.Add(TCoreLoadStage.OverrideHint, 20, ExtensionHint);
  RegisterEmulationCore(Registration);
end;

type
  TGBAAchievementMedia = class(TInterfacedObject, IEmulationAchievementMedia)
    function GetConsoleId: Cardinal;
    function IsDisc: Boolean;
    function AcceptsROM(const SourceName: string; Input: TStream): Boolean;
  end;

function TGBAAchievementMedia.IsDisc: Boolean;
begin
  Result := False;
end;

function TGBAAchievementMedia.GetConsoleId: Cardinal;
begin
  Result := 5; // RetroAchievements console ID for Game Boy Advance.
end;

function TGBAAchievementMedia.AcceptsROM(const SourceName: string; Input: TStream): Boolean;
begin
  var Size := Input.Size;
  Result := (Size >= $C0) and (Size <= GBA_ROM_MAX_SIZE);
end;

class procedure TGBAPlatform.RegisterServices;
begin
  var Service := Default(TPlatformServices);
  Service.AchievementMedia := TGBAAchievementMedia.Create;
  RegisterPlatformServices(ROM_SYSTEM_GBA, Service);
  RegisterSnapshotPolicy('GBA', TSnapshotPolicy.Create(6));
end;

class procedure TGBAPlatform.LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
var
  Config: IEmulatorConfig;
begin
  var C := TGBAConfig.Create('');
  Config := C;
  for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
    Keys[0, B] := C.Keys[B];
end;

class procedure TGBAPlatform.RegisterInput;
begin
  var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left,
      TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Select, TEmulatorButton.Start,
      TEmulatorButton.C, TEmulatorButton.Z]);
  Definition.AssignmentButtonOrder := TArray<TEmulatorButton>.Create(
    TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right,
    TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Select, TEmulatorButton.Start,
    TEmulatorButton.C, TEmulatorButton.Z);
  Definition.ButtonNames[TEmulatorButton.C] := 'L';
  Definition.ButtonNames[TEmulatorButton.Z] := 'R';
  Definition.LegacyPorts := 1;
  Definition.LegacySection := 'Keys';
  Definition.AfterLegacyBindings := LoadSharedLegacyBindings;
  Definition.UseSharedBindingRules := True;
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  Definition.LegacyKeyNames[TEmulatorButton.C] := 'L';
  Definition.LegacyKeyNames[TEmulatorButton.Z] := 'R';
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput('gba', Definition);
end;

class procedure TGBAPlatform.RegisterClient;
begin
  RegisterSettingsProfile('GBA', TGBASettings,
    'Leave Save memory on Auto for known cartridges. Override it only when a game needs an ' +
    'unrecognized cartridge save type. Sunlight adjusts the Boktai light sensor. Motion and ' +
    'rumble depend on the game and the input device.');
  RegisterPlatformSettingsDevices('gba', TPlatformSettingsDevices);
  RegisterPlatformDeviceCallouts('gba', TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp('gba', TPlatformControlsHelp);
  RegisterPlatformSettingsHandler('gba', TPlatformSettingsHandler);
  RegisterPlatformWindowLayout('gba', TPlatformWindowLayout);
  RegisterPlatformSessionHandler('gba', TPlatformSessionHandler);
  RegisterPlatformInputHandler('gba', TPlatformInputHandler);
  RegisterInput;
  RegisterPlatformGamepads('gba', TGamepadGBAStandart, []);
  RegisterPlatformPresentation('gba', 'gba', PlatformIcon);
end;

class procedure TGBAPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;

  RegisterServices;
  RegisterCore;
  RegisterClient;
  FRegistered := True;
end;

end.

