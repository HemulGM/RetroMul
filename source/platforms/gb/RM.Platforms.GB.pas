unit RM.Platforms.GB;

interface

uses
  FMXInput, Core.EmulatorRegistry, RM.Input, System.SysUtils;

const
  ROM_SYSTEM_GB = 'gb';

type
  TGBPlatform = class
  strict private
    class var
      FRegistered: Boolean;
    class function GBX(Context: TCoreLoadContext): TCoreMatch; static;
    class function Header(Context: TCoreLoadContext): TCoreMatch; static;
    class function MMM01(Context: TCoreLoadContext): TCoreMatch; static;
    class procedure RegisterPlatforms; static;
    class procedure RegisterRomFormats; static;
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
  RA.Console, Core.PlatformServices, RM.Input.Gamepads, GB.Cartridge,
  RM.Settings.Catalog, RM.Platforms.GB.RomFormat, GB.RomFormat, Core.Snapshots,
  System.StrUtils, Core.Emulation, Core.Platforms, Core.Platforms.GB.Adapter,
  RM.Platforms.GB.Settings, RM.Platforms.Presentation, RM.Gamepad.Factory,
  RM.Platforms.GB.Gamepads, GB.Joypad, RM.Input.Runtime, RM.Session.Runtime,
  RM.Window.Layout, RM.Settings.Runtime, RM.ControlsHelp.Content,
  RM.Settings.Callouts, RM.Settings.Devices, RM.Settings.PalettePreview,
  RM.Platforms.GB.PalettePreview, System.Classes;

const
  PlatformIcon =
    'M4,0 L60,0 C62.2,0 64,1.8 64,4 L64,78 C64,88 56,96 46,96 L4,96 C1.8,96 0,94.2 0,92 L0,4 C0,1.8 ' +
    '1.8,0 4,0 Z M10,8 L54,8 C56.21,8 58,9.79 58,12 L58,41 C58,43.21 56.21,45 54,45 L10,45 C7.79,45 ' +
    '6,43.21 6,41 L6,12 C6,9.79 7.79,8 10,8 Z M16,13 L48,13 C49.1,13 50,13.9 50,15 L50,38 C50,39.1 ' +
    '49.1,40 48,40 L16,40 C14.9,40 14,39.1 14,38 L14,15 C14,13.9 14.9,13 16,13 Z M12.5,50 L19.5,50 ' +
    'L19.5,56.5 L26,56.5 L26,63.5 L19.5,63.5 L19.5,70 L12.5,70 L12.5,63.5 L6,63.5 L6,56.5 L12.5,56.5 ' +
    'Z M42,59 C44.76,59 47,61.24 47,64 C47,66.76 44.76,69 42,69 C39.24,69 37,66.76 37,64 C37,61.24 ' +
    '39.24,59 42,59 Z M54,53 C56.76,53 59,55.24 59,58 C59,60.76 56.76,63 54,63 C51.24,63 49,60.76 ' +
    '49,58 C49,55.24 51.24,53 54,53 Z M16,79 L25,75 L27,79 L18,83 Z M30,79 L39,75 L41,79 L32,83 ' +
    'Z M42,81 L45,80 L49,88 L46,89 Z M47,79 L50,78 L54,86 L51,87 Z M52,77 L55,76 L59,84 L56,85 Z';
  GB_IMAGE_MAX_SIZE = 64 * 1024 * 1024;

class procedure TGBPlatform.LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.East);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Select), TGamepadButton.Select);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
end;

class function TGBPlatform.GBX(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Bytes := Context.Data;
  var Footer := ReadGBXFooter(Bytes);
  if not Footer.Present then
    Exit;
  var Header := 0;
  if Footer.Mapper = 'MMM1' then
    Header := Integer(Footer.ROMSize) - $8000;
  var IsColor := Bytes[Header + GB_ROM_CGB_FLAG_OFFSET] in [GB_ROM_CGB_SUPPORTED_FLAG, GB_ROM_CGB_ONLY_FLAG];
  if not IsColor then
    Result := ImageMatch(Context, 'GB',
      function(const Data: TBytes; Input: TStream): IEmulationCore
      begin
        Result := TGBCoreAdapter.Create(Input, Context.Storage, Context.RomName);
      end, True, 'gb', '', GB_IMAGE_MAX_SIZE);
end;

class function TGBPlatform.Header(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Bytes := Context.Data;
  if (Length(Bytes) >= GB_ROM_HEADER_SIZE) and CompareMem(@Bytes[GB_ROM_LOGO_OFFSET], @GB_ROM_LOGO[0], SizeOf(GB_ROM_LOGO)) then
  begin
    var IsColor := Bytes[GB_ROM_CGB_FLAG_OFFSET] in [GB_ROM_CGB_SUPPORTED_FLAG, GB_ROM_CGB_ONLY_FLAG];
    if not IsColor then
      Result := ImageMatch(Context, 'GB',
        function(const Data: TBytes; Input: TStream): IEmulationCore
        begin
          Result := TGBCoreAdapter.Create(Input, Context.Storage, Context.RomName);
        end, True, 'gb', '', GB_IMAGE_MAX_SIZE);
  end;
end;

class function TGBPlatform.MMM01(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Bytes := Context.Data;
  if (Length(Bytes) >= GB_ROM_MIN_SIZE) and
    (Bytes[Length(Bytes) - $8000 + GB_ROM_CARTRIDGE_TYPE_OFFSET] in [$0B..$0D]) and
    CompareMem(@Bytes[Length(Bytes) - $8000 + GB_ROM_LOGO_OFFSET], @GB_ROM_LOGO[0], SizeOf(GB_ROM_LOGO)) then
    Result := ImageMatch(Context, 'GB',
      function(const Data: TBytes; Input: TStream): IEmulationCore
      begin
        Result := TGBCoreAdapter.Create(Input, Context.Storage, Context.RomName);
      end, True, 'gb', '', GB_IMAGE_MAX_SIZE);
end;

class procedure TGBPlatform.RegisterPlatforms;
begin
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HandheldConsole, 'gb', 'Game Boy', 'GB',
    'Nintendo', 'GB DMG MGB', 'gb', ['gb'],
    ['.gb', '.gbx'],
    'GameBoy', 'gb', 1, '', 9);
end;

class procedure TGBPlatform.RegisterCore;
begin
  RegisterPlatforms;
  var Registration := TEmulationCoreRegistration.Create('GB', ['.gb', '.gbx']);
  Registration.Add(TCoreLoadStage.Header, 70, GBX);
  Registration.Add(TCoreLoadStage.Header, 110, Header);
  Registration.Add(TCoreLoadStage.Header, 111, MMM01);
  RegisterEmulationCore(Registration);
end;

class procedure TGBPlatform.RegisterServices;
begin
  RegisterSnapshotPolicy('GB', TSnapshotPolicy.Create(5));
end;

class procedure TGBPlatform.LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
var
  Config: IEmulatorConfig;

  procedure CopyGB(const Map: TGBKeyMap);
  begin
    Keys[0, TEmulatorButton.A] := Map.A;
    Keys[0, TEmulatorButton.B] := Map.B;
    Keys[0, TEmulatorButton.Select] := Map.Select;
    Keys[0, TEmulatorButton.Start] := Map.Start;
    Keys[0, TEmulatorButton.Up] := Map.Up;
    Keys[0, TEmulatorButton.Down] := Map.Down;
    Keys[0, TEmulatorButton.Left] := Map.Left;
    Keys[0, TEmulatorButton.Right] := Map.Right;
  end;

begin
  var C := TGBEmulatorConfig.Create('');
  Config := C;
  CopyGB(C.GetKeys);
end;

class procedure TGBPlatform.RegisterInput;
begin
  var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left,
      TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Select, TEmulatorButton.Start]);
  Definition.LegacyPorts := 1;
  Definition.LegacySection := 'Controls';
  Definition.AfterLegacyBindings := LoadSharedLegacyBindings;
  Definition.UseSharedBindingRules := True;
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput('gb', Definition);
end;

class procedure TGBPlatform.RegisterClient;
begin
  RegisterSettingsProfile('GameBoy', TGameBoySettings,
    'The palette changes how monochrome games look. Game Boy Color also has LCD color ' +
    'correction. Boot ROM settings choose the startup sequence. CPU speed above 100% can ' +
    'change game timing as well as reduce slowdown.');
  RegisterPlatformPalettePreview('gb', TGameBoyPalettePreview);
  RegisterPlatformSettingsDevices('gb', TPlatformSettingsDevices);
  RegisterPlatformDeviceCallouts('gb', TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp('gb', TPlatformControlsHelp);
  RegisterPlatformSettingsHandler('gb', TPlatformSettingsHandler);
  RegisterPlatformWindowLayout('gb', TPlatformWindowLayout);
  RegisterPlatformSessionHandler('gb', TPlatformSessionHandler);
  RegisterPlatformInputHandler('gb', TPlatformInputHandler);
  RegisterInput;
  RegisterPlatformGamepads('gb', TGamepadGBStandart, []);
  RegisterPlatformPresentation('gb', 'gb', PlatformIcon);
end;

class procedure TGBPlatform.RegisterRomFormats;
begin
  RM.Platforms.GB.RomFormat.RegisterGBXReader;
end;

class procedure TGBPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterRomFormats;
  RegisterServices;
  RegisterCore;
  RegisterClient;
  FRegistered := True;
  RegisterPlatformAchievementMedia('gb', RAConsoleGameBoy, TPlatformRegistry.Require('gb').Extensions);
end;

end.

