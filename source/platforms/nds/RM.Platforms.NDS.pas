unit RM.Platforms.NDS;

interface

uses
  FMXInput, Core.EmulatorRegistry;

type
  TNDSPlatform = class
  strict private
    class var
      FRegistered: Boolean;
    class function Source(Context: TCoreLoadContext): TCoreMatch; static;
    class function Header(Context: TCoreLoadContext): TCoreMatch; static;
    class function ExtensionHint(Context: TCoreLoadContext): TCoreMatch; static;
    class procedure LoadGamepadPreset(Input: TInputManager; Port: Integer); static;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  RA.Console, Core.PlatformServices, RM.Input.Gamepads, System.SysUtils,
  System.Classes, Core.Platforms, Core.Emulation, Core.Platforms.NDS.Adapter,
  NDS.Cartridge, RM.Settings.Catalog, RM.Platforms.NDS.Settings,
  RM.Platforms.NDS.Input, RM.Input, RM.Input.Runtime, RM.Session.Runtime,
  RM.Window.Layout, RM.Settings.Runtime, RM.ControlsHelp.Content,
  RM.Settings.Callouts, RM.Settings.Devices, RM.Gamepad.Factory,
  RM.Platforms.NDS.Gamepads, RM.Platforms.Presentation, Core.Snapshots;

const
  PlatformIcon =
 'M8,0 L88,0 C91.31,0 94,2.69 94,6 L94,37 C94,40.31 91.31,43 88,43 L8,43 C4.69,43 2,40.31 2,37 ' +
    'L2,6 C2,2.69 4.69,0 8,0 Z M26,5 L70,5 C71.1,5 72,5.9 72,7 L72,36 C72,37.1 71.1,38 70,38 L26,38 ' +
    'C24.9,38 24,37.1 24,36 L24,7 C24,5.9 24.9,5 26,5 Z M8,19 L12,19 L12,24 L8,24 Z M14,19 L18,19 ' +
    'L18,24 L14,24 Z M78,19 L82,19 L82,24 L78,24 Z M84,19 L88,19 L88,24 L84,24 Z M6,47 L90,47 C93.31,47 ' +
    '96,49.69 96,53 L96,87 C96,90.31 93.31,93 90,93 L6,93 C2.69,93 0,90.31 0,87 L0,53 C0,49.69 2.69,47 ' +
    '6,47 Z M27,53 L69,53 C70.1,53 71,53.9 71,55 L71,83 C71,84.1 70.1,85 69,85 L27,85 C25.9,85 25,84.1 ' +
    '25,83 L25,55 C25,53.9 25.9,53 27,53 Z M9.5,58 L15.5,58 L15.5,64 L21.5,64 L21.5,70 L15.5,70 ' +
    'L15.5,76 L9.5,76 L9.5,70 L3.5,70 L3.5,64 L9.5,64 Z M77.5,62.8 C79.27,62.8 80.7,64.23 80.7,66 ' +
    'C80.7,67.77 79.27,69.2 77.5,69.2 C75.73,69.2 74.3,67.77 74.3,66 C74.3,64.23 75.73,62.8 77.5,62.8 ' +
    'Z M89.5,62.8 C91.27,62.8 92.7,64.23 92.7,66 C92.7,67.77 91.27,69.2 89.5,69.2 C87.73,69.2 86.3,67.77 ' +
    '86.3,66 C86.3,64.23 87.73,62.8 89.5,62.8 Z M83.5,56.8 C85.27,56.8 86.7,58.23 86.7,60 C86.7,61.77 ' +
    '85.27,63.2 83.5,63.2 C81.73,63.2 80.3,61.77 80.3,60 C80.3,58.23 81.73,56.8 83.5,56.8 Z M83.5,68.8 ' +
    'C85.27,68.8 86.7,70.23 86.7,72 C86.7,73.77 85.27,75.2 83.5,75.2 C81.73,75.2 80.3,73.77 80.3,72 ' +
    'C80.3,70.23 81.73,68.8 83.5,68.8 Z M81,80 L87,80 C88.1,80 89,80.9 89,82 L89,82 C89,83.1 88.1,84 ' +
    '87,84 L81,84 C79.9,84 79,83.1 79,82 L79,82 C79,80.9 79.9,80 81,80 Z';

type
  TNDSSessionHandler = class(TPlatformSessionHandler)
    class procedure Connect(const Context: TSessionRuntimeContext); override;
  end;

class procedure TNDSPlatform.LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.East);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Select), TGamepadButton.Select);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.C), TGamepadButton.LeftShoulder);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.X), TGamepadButton.North);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Y), TGamepadButton.West);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Z), TGamepadButton.RightShoulder);
end;

class procedure TNDSSessionHandler.Connect(const Context: TSessionRuntimeContext);
begin
  inherited;
  Context.Host.Video.SetPointerInputEnabled(True, True);
end;

class function TNDSPlatform.Source(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  if Context.HasExtension(['.nds']) then
  begin
    Result := TCoreMatch.Create('NDS',
      function: IEmulationCore
      begin
        var Saved := Context.Stream.Position;
        try
          Result := TNDSCoreAdapter.Create(Context.Stream, Context.Storage, Context.RomName);
        finally
          Context.Stream.Position := Saved;
        end;
      end);
    Result.Format.SystemId := 'nds';
  end;
end;

class function TNDSPlatform.Header(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  if IsNDSROM(Context.Data) then
    Result := ImageMatch(Context, 'NDS',
      function(const Data: TBytes; Input: TStream): IEmulationCore
      begin
        Result := TNDSCoreAdapter.Create(Input, Context.Storage, Context.RomName);
      end,
          False, 'nds', '', NDS_ROM_MAX_SIZE);
end;

class function TNDSPlatform.ExtensionHint(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  if not Context.HeaderRecognized and Context.HasExtension(['.nds']) then
    Result := ImageMatch(Context, 'NDS',
      function(const Data: TBytes; Input: TStream): IEmulationCore
      begin
        Result := TNDSCoreAdapter.Create(Input, Context.Storage, Context.RomName);
      end,
          False, 'nds', '', NDS_ROM_MAX_SIZE);
end;

class procedure TNDSPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HandheldConsole, 'nds', 'Nintendo DS', 'NDS',
    'Nintendo', 'Nintendo DS ARM9 ARM7 stylus', 'nds', ['nds'], ['.nds'], 'NDS', 'nds', 1, '', 15);
  var Registration := TEmulationCoreRegistration.Create('NDS', ['.nds']);
  Registration.MaxArchiveImageSize := NDS_ROM_MAX_SIZE;
  Registration.Add(TCoreLoadStage.Source, 40, Source);
  Registration.Add(TCoreLoadStage.Header, 92, Header);
  Registration.Add(TCoreLoadStage.OverrideHint, 20, ExtensionHint);
  RegisterEmulationCore(Registration);
  RegisterSnapshotPolicy('NDS', TSnapshotPolicy.Create(1, 32 * 1024 * 1024));
  RegisterSettingsProfile('NDS', TNDSSettings,
    'Place the upper screen above or beside the touch screen in Video and Audio. Use touch or ' +
    'pointer input on the lower screen. If an unrecognized game needs a different cartridge ' +
    'save size, change the setting and restart. Existing save files keep their size.');
  RegisterPlatformSettingsDevices('nds', TPlatformSettingsDevices);
  RegisterPlatformDeviceCallouts('nds', TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp('nds', TPlatformControlsHelp);
  RegisterPlatformSettingsHandler('nds', TPlatformSettingsHandler);
  RegisterPlatformWindowLayout('nds', TPlatformWindowLayout);
  RegisterPlatformSessionHandler('nds', TNDSSessionHandler);
  RegisterPlatformInputHandler('nds', TNDSInputHandler);
  var Definition := TPlatformInputDefinition.Create(NDS_BUTTONS);
  Definition.AssignmentButtonOrder := TArray<TEmulatorButton>.Create(
    TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right,
    TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.X, TEmulatorButton.Y,
    TEmulatorButton.Select, TEmulatorButton.Start, TEmulatorButton.C, TEmulatorButton.Z);
  Definition.ButtonNames[TEmulatorButton.C] := 'L';
  Definition.ButtonNames[TEmulatorButton.Z] := 'R';
  Definition.LegacyPorts := 1;
  Definition.LegacySection := 'Keys';
  Definition.AfterLegacyBindings := LoadSharedLegacyBindings;
  Definition.UseSharedBindingRules := True;
  Definition.LegacyKeyNames[TEmulatorButton.C] := 'L';
  Definition.LegacyKeyNames[TEmulatorButton.Z] := 'R';
  Definition.LoadLegacyKeys :=
    procedure(var Keys: TPlatformInputKeyMap)
    begin
      var C := TNDSConfig.Create('', nil);
      var Hold: IEmulatorConfig := C;
      for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
        Keys[0, B] := C.Keys[B];
    end;
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput('nds', Definition);
  RegisterPlatformGamepads('nds', TGamepadNDSStandard, []);
  RegisterPlatformPresentation('nds', 'nds', PlatformIcon);
  FRegistered := True;
  RegisterPlatformAchievementMedia('nds', RAConsoleNintendoDS, TPlatformRegistry.Require('nds').Extensions);
end;

end.

