unit RM.Platforms.ZX;

interface

uses
  FMXInput, Core.Input.Keyboard, Core.EmulatorRegistry, RM.Input,
  System.SysUtils;

type
  TZXPlatform = class
  strict private
    class var
      FRegistered: Boolean;
    class function Source(Context: TCoreLoadContext): TCoreMatch; static;
    class function Image(Context: TCoreLoadContext): TCoreMatch; static;
    class function Preference(const OldName, NewName: string): Integer; static;
    class procedure RegisterPlatforms; static;
    class procedure RegisterCore; static;
    class procedure RegisterServices; static;
    class procedure RegisterTerminalInput; static;
    class procedure LoadLegacyKeys(var Keys: TPlatformInputKeyMap); static;
    class procedure RegisterInput; static;
    class procedure RegisterClient; static;
    class procedure LoadGamepadPreset(Input: TInputManager; Port: Integer); static;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  RM.Input.Gamepads, RM.Settings.Catalog, RM.Platforms.ZX.Keyboard,
  Core.PlatformServices, Core.Snapshots, System.StrUtils, Core.Emulation,
  Core.Platforms, Core.Platforms.ZX.Adapter, RM.Platforms.ZX.Settings,
  RM.Platforms.Presentation, RM.Gamepad.Factory, RM.Platforms.ZX.Gamepads,
  RM.Input.Runtime, RM.Keyboard.Input, RM.Platforms.ZX.Runtime,
  RM.Session.Runtime, RM.Keyboard.Session, RM.Window.Layout, RM.Keyboard.Window,
  RM.Settings.Runtime, RM.Keyboard.Settings, RM.ControlsHelp.Content,
  RM.Platforms.ZX.Help, RM.Settings.Callouts, RM.Settings.Devices,
  System.Classes;

const
  PlatformIcon =
 'M5,0 L91,0 C93.76,0 96,2.24 96,5 L96,54 C96,56.76 93.76,59 91,59 L5,59 C2.24,59 0,56.76 0,54 ' +
    'L0,5 C0,2.24 2.24,0 5,0 Z M7,6 L26,6 L26,11 L7,11 Z M7,17 L13,17 L13,22 L7,22 Z M16,17 L22,17 ' +
    'L22,22 L16,22 Z M25,17 L31,17 L31,22 L25,22 Z M34,17 L40,17 L40,22 L34,22 Z M43,17 L49,17 L49,22 ' +
    'L43,22 Z M52,17 L58,17 L58,22 L52,22 Z M61,17 L67,17 L67,22 L61,22 Z M70,17 L76,17 L76,22 L70,22 ' +
    'Z M79,17 L85,17 L85,22 L79,22 Z M8.6,25 L14.6,25 L14.6,30 L8.6,30 Z M17.6,25 L23.6,25 L23.6,30 ' +
    'L17.6,30 Z M26.6,25 L32.6,25 L32.6,30 L26.6,30 Z M35.6,25 L41.6,25 L41.6,30 L35.6,30 Z M44.6,25 ' +
    'L50.6,25 L50.6,30 L44.6,30 Z M53.6,25 L59.6,25 L59.6,30 L53.6,30 Z M62.6,25 L68.6,25 L68.6,30 ' +
    'L62.6,30 Z M71.6,25 L77.6,25 L77.6,30 L71.6,30 Z M80.6,25 L86.6,25 L86.6,30 L80.6,30 Z M7,33 ' +
    'L13,33 L13,38 L7,38 Z M16,33 L22,33 L22,38 L16,38 Z M25,33 L31,33 L31,38 L25,38 Z M34,33 L40,33 ' +
    'L40,38 L34,38 Z M43,33 L49,33 L49,38 L43,38 Z M52,33 L58,33 L58,38 L52,38 Z M61,33 L67,33 L67,38 ' +
    'L61,38 Z M70,33 L76,33 L76,38 L70,38 Z M79,33 L85,33 L85,38 L79,38 Z M8,45 L19,45 L19,52 L8,52 ' +
    'Z M23,45 L57,45 L57,52 L23,52 Z M61,54 L70,42 L75,42 L66,54 Z M69,54 L78,42 L83,42 L74,54 Z ' +
    'M77,54 L86,42 L91,42 L82,54 Z';

class procedure TZXPlatform.LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.East);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Select), TGamepadButton.Select);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Mode), TGamepadButton.RightShoulder);
end;

class function TZXPlatform.Source(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  if Context.HasExtension(['.mmc', '.ide']) then
    Result := TCoreMatch.Create('ZX',
      function: IEmulationCore
      begin
        Result := TZXCoreAdapter.Create(Context.Stream, Context.Storage, Context.RomName, Context.SourceName);
      end);
end;

class function TZXPlatform.Image(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  if IsZXImageName(Context.SourceName) then
    Result := ImageMatch(Context, 'ZX',
      function(const Data: TBytes; Input: TStream): IEmulationCore
      begin
        var Owned := Data;
        Result := TZXCoreAdapter.CreateOwned(Owned, Context.Storage, Context.RomName, Context.SourceName);
      end);
end;

class function TZXPlatform.Preference(const OldName, NewName: string): Integer;
begin
  Result := -1;
  if not IsZXImageName(OldName) or not IsZXImageName(NewName) then
    Exit;
  var OldDisk := MatchText(ExtractFileExt(OldName), ['.trd', '.scl', '.dsk']);
  var NewDisk := MatchText(ExtractFileExt(NewName), ['.trd', '.scl', '.dsk']);
  if OldDisk and not NewDisk then
    Exit(0);
  if NewDisk and not OldDisk then
    Exit(1);
  if SameText(ExtractFileExt(OldName), '.trd') and SameText(ExtractFileExt(NewName), '.scl') then
    Exit(0);
  if SameText(ExtractFileExt(NewName), '.trd') and SameText(ExtractFileExt(OldName), '.scl') then
    Exit(1);
end;

class procedure TZXPlatform.RegisterPlatforms;
begin
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Computer, 'zx', 'ZX Spectrum', 'ZX',
    'Sinclair', 'ZX Spectrum 48K 128K +2 Pentagon 128K TR-DOS', 'zxspectrum', ['zxspectrum', 'zx', 'spectrum'],
    ['.sna', '.z80', '.tap', '.tzx', '.trd', '.scl', '.dsk', '.mmc', '.ide', '.dck', '.pro', '.kdi'],
    'ZXSpectrum', 'zx', 2, '', 76);
end;

class procedure TZXPlatform.RegisterCore;
begin
  RegisterPlatforms;
  var Registration := TEmulationCoreRegistration.Create('ZX', ['.sna', '.z80', '.tap', '.tzx', '.trd', '.scl', '.dsk', '.dck', '.mmc', '.ide', '.pro', '.kdi']);
  Registration.Add(TCoreLoadStage.Source, 110, Source);
  Registration.Add(TCoreLoadStage.Image, 30, Image);
  Registration.ArchivePreference := Preference;
  RegisterEmulationCore(Registration);
end;

class procedure TZXPlatform.RegisterServices;
begin
  var Policy := TSnapshotPolicy.Create(29);
  Policy.AcceptedVersions := [28];
  RegisterSnapshotPolicy('ZX', Policy);
end;

class procedure TZXPlatform.RegisterTerminalInput;
begin
  var Service := Default(TPlatformServices);
  Service.TerminalInput :=
    function(const Core: IEmulationCore): TTerminalInputPolicy
    var
      Keyboard: IEmulationKeyboard;
    begin
      Result := Default(TTerminalInputPolicy);
      Result.ExitKey := $1B;
      Result.AllKeys := Supports(Core, IEmulationKeyboard, Keyboard) and Keyboard.HasKeyboard;
      if Result.AllKeys then
        Result.ExitKey := $7B;
    end;
  RegisterPlatformServices('zx', Service);
end;

class procedure TZXPlatform.LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
var
  Config: IEmulatorConfig;
begin
  var C := TZXConfig.Create('', nil);
  Config := C;
  for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
    Keys[0, B] := C.Keys[B];
end;

class procedure TZXPlatform.RegisterInput;
begin
  var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left,
      TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Select, TEmulatorButton.Start,
      TEmulatorButton.Mode]);
  Definition.PadDevicesOnly := False;
  Definition.Devices := TArray<TInputDeviceVariant>.Create(TInputDeviceVariant.Create('none', []));
  Definition.AssignmentButtonOrder := TArray<TEmulatorButton>.Create(
    TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right,
    TEmulatorButton.A, TEmulatorButton.Select, TEmulatorButton.Start, TEmulatorButton.B,
    TEmulatorButton.Mode);
  Definition.ButtonNames[TEmulatorButton.A] := 'Fire';
  Definition.ButtonNames[TEmulatorButton.B] := 'Tape play/pause';
  Definition.ButtonNames[TEmulatorButton.Select] := '1';
  Definition.ButtonNames[TEmulatorButton.Start] := 'Enter';
  Definition.ButtonNames[TEmulatorButton.Mode] := 'Tape rewind';
  Definition.LegacyPorts := 1;
  Definition.LegacySection := 'Keys';
  Definition.AfterLegacyBindings := LoadSharedLegacyBindings;
  Definition.UseSharedBindingRules := True;
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput('zx', Definition);
end;

class procedure TZXPlatform.RegisterClient;
begin
  RegisterSettingsProfile('ZXSpectrum', TZXSettings,
    'Select a machine model or a configuration preset before opening media. Tapes use the ' +
    'selected machine. TRD and SCL use a compatible TR-DOS model, and .dsk opens on +3. Enable ' +
    'the emulated keyboard for typed commands or choose a joystick mode for games that support ' +
    'it.');
  RegisterPlatformKeyboard('zx', TZXKeyboard);
  RegisterPlatformSettingsDevices('zx', TPlatformSettingsDevices);
  RegisterPlatformDeviceCallouts('zx', TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp('zx', TZXControlsHelp);
  RegisterPlatformSettingsHandler('zx', TKeyboardSettingsHandler);
  RegisterPlatformWindowLayout('zx', TKeyboardWindowLayout);
  RegisterPlatformSessionHandler('zx', TZXSessionHandler);
  RegisterPlatformInputHandler('zx', TZXInputHandler);
  RegisterInput;
  RegisterPlatformGamepads('zx', TGamepadZX, []);
  RegisterPlatformPresentation('zx', 'zx', PlatformIcon);
end;

class procedure TZXPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterTerminalInput;
  RegisterServices;
  RegisterCore;
  RegisterClient;
  FRegistered := True;
end;

end.

