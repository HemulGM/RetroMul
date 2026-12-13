unit RM.Platforms.System32;

interface

uses
  FMXInput, Core.EmulatorRegistry, RM.Input;

type
  TSystem32Platform = class
  private
    class var
      FRegistered: Boolean;
    class function Recognize(Context: TCoreLoadContext): TCoreMatch; static;
    class procedure LoadLegacyKeys(var Keys: TPlatformInputKeyMap); static;
    class procedure LoadGamepadPreset(Input: TInputManager; Port: Integer); static;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  Core.PlatformServices, RA.Console, System.Classes, Core.Emulation,
  Core.Platforms, Core.Snapshots, S32.RomSets, Core.Platforms.System32.Adapter,
  RM.Gamepad.Factory, RM.Input.Gamepads, RM.Input.Runtime,
  RM.Platforms.Presentation, RM.Platforms.System32.Gamepads, RM.Settings.Catalog,
  RM.Settings.Platform, RM.Session.Runtime, RM.Window.Layout,
  RM.Settings.Runtime, RM.ControlsHelp.Content, RM.Settings.Callouts,
  RM.Settings.Devices, RM.Settings.Builder;

const
  PlatformIcon =
 'M0,0 L96,0 L96,68 L76,68 L76,77 L21,77 L21,68 L0,68 Z M26,68 L30,68 L30,75 L26,75 Z M34,68 ' +
    'L38,68 L38,75 L34,75 Z M42,68 L46,68 L46,75 L42,75 Z M50,68 L54,68 L54,75 L50,75 Z M58,68 L62,68 ' +
    'L62,75 L58,75 Z M66,68 L70,68 L70,75 L66,75 Z M6,6 L18,6 C18.55,6 19,6.45 19,7 L19,19 C19,19.55 ' +
    '18.55,20 18,20 L6,20 C5.45,20 5,19.55 5,19 L5,7 C5,6.45 5.45,6 6,6 Z M6,25 L18,25 C18.55,25 ' +
    '19,25.45 19,26 L19,60 C19,60.55 18.55,61 18,61 L6,61 C5.45,61 5,60.55 5,60 L5,26 C5,25.45 5.45,25 ' +
    '6,25 Z M25,6 L33,6 L33,12 L25,12 Z M36.5,6 L44.5,6 L44.5,12 L36.5,12 Z M48,6 L56,6 L56,12 L48,12 ' +
    'Z M59.5,6 L67.5,6 L67.5,12 L59.5,12 Z M71,6 L79,6 L79,12 L71,12 Z M82.5,6 L90.5,6 L90.5,12 ' +
    'L82.5,12 Z M25,19 L53.35,19 L53.35,59.5 L25,59.5 L25,51.4 L43.9,51.4 L43.9,43.3 L29.05,43.3 ' +
    'L29.05,35.2 L43.9,35.2 L43.9,27.1 L25,27.1 Z M60,19 L88.35,19 L88.35,43.3 L69.45,43.3 L69.45,51.4 ' +
    'L88.35,51.4 L88.35,59.5 L60,59.5 L60,35.2 L78.9,35.2 L78.9,27.1 L60,27.1 Z';

type
  TSystem32Settings = class(TSettingsPlatform)
  public
    procedure Video(Context: TSettingsPageBuilder); override;
  end;

procedure TSystem32Settings.Video(Context: TSettingsPageBuilder);
begin
  Context.Heading('GroupSystem32DIP', 'System 32 board');
  var A := Context.AddInteger('RowSystem32DIPA', 'Board DIP switches',
    'Use -1 for board defaults, or 0-15 for the four DIP switches. Reopen the game to apply.',
    'System32', 'DIPA', -1, 15);
  A.Min := -1;
  A.ApplyMode := TSettingsApplyMode.OnNextLoad;
  var B := Context.AddInteger('RowSystem32DIPB', 'Second board DIP switches',
    'Use -1 for defaults, or 0-15 for the second PCB in Air Rescue and F1 Exhaust Note.',
    'System32', 'DIPB', -1, 15);
  B.Min := -1;
  B.ApplyMode := TSettingsApplyMode.OnNextLoad;
  var Printer := Context.AddBoolean('RowSystem32PrinterReady', 'Virtual printer ready signal',
    'Permit Kokology CD playback without a physical printer. Paper output is not emulated.',
    'System32', 'CDPrinterReady', True);
  Printer.ApplyMode := TSettingsApplyMode.OnNextLoad;
  var CD := Context.AddPath('RowSystem32CD', 'CD image',
    'Optional Kokology CD image. Leave empty to find a CHD or CUE beside the ROM archive or in its game folder.',
    'System32', 'DiscImage', '', False);
  CD.ApplyMode := TSettingsApplyMode.OnNextLoad;
end;

class function TSystem32Platform.Recognize(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var RomSet: TS32RomSet;
  if TS32RomSet.Identify(Context.Archive, Context.SourceName, RomSet) then
  begin
    Result := TCoreMatch.Create('System32',
      function: IEmulationCore
      begin
        Context.Stream.Position := 0;
        Result := TS32CoreAdapter.Create(Context.Stream, Context.Storage, Context.RomName);
      end);
    Result.Format.SystemId := 'system32';
    if RomSet.ArchiveProgramMatched then
      Result.AchievementSetName := RomSet.Name;
  end;
end;

class procedure TSystem32Platform.LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
var
  Config: IEmulatorConfig;
begin
  var C := TS32Config.Create('', nil);
  Config := C;
  for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
    for var P := 0 to 3 do
      Keys[P, B] := C.Keys[P, B];
end;

class procedure TSystem32Platform.LoadGamepadPreset(Input: TInputManager; Port: Integer);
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

class procedure TSystem32Platform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Arcade, 'system32', 'Sega System 32', 'System 32',
    'Sega', 'Sega System32 System 32 V60 arcade', 'system32', ['system32', 'segas32'],
    [], 'System32', 'system32', 4, '', 147);
  var Registration := TEmulationCoreRegistration.Create('System32', []);
  Registration.Add(TCoreLoadStage.Container, 20, Recognize);
  RegisterEmulationCore(Registration);
  var Policy := TSnapshotPolicy.Create(11);
  Policy.AcceptedVersions := [8, 9, 10];
  RegisterSnapshotPolicy('system32', Policy);
  RegisterSettingsPlatform('system32', TSystem32Settings,
    'Use a complete, recognized arcade ROM set for the matching board. Keep the ROM archive ' +
    'name and the expected names inside it. Some variants require parent set data or ' +
    'board-specific ROMs. The emulation menu offers coin insertion for games with a coin ' +
    'acceptor.');
  RegisterPlatformSettingsDevices('system32', TPlatformSettingsDevices);
  RegisterPlatformDeviceCallouts('system32', TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp('system32', TPlatformControlsHelp);
  RegisterPlatformSettingsHandler('system32', TPlatformSettingsHandler);
  RegisterPlatformWindowLayout('system32', TPlatformWindowLayout);
  RegisterPlatformSessionHandler('system32', TPlatformSessionHandler);
  RegisterPlatformInputHandler('system32', TPlatformInputHandler);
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
  Definition.LegacyPorts := 4;
  Definition.LegacySection := 'Keys';
  Definition.AfterLegacyBindings := LoadSharedLegacyBindings;
  Definition.UseSharedBindingRules := True;
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput('system32', Definition);
  RegisterPlatformGamepads('system32', TGamepadSystem32, []);
  RegisterPlatformPresentation('system32', 'system32', PlatformIcon);
  RegisterPlatformAchievementMedia('system32', RAConsoleArcade, ['.zip', '.7z']);
  FRegistered := True;
end;

end.

