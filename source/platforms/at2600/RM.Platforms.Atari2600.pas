unit RM.Platforms.Atari2600;

interface

uses
  FMXInput, Core.EmulatorRegistry, RM.Input, System.SysUtils;

const
  ROM_SYSTEM_A2600 = 'at2600';

type
  TA2600Platform = class
  strict private
    class var
      FRegistered, FSystemChangerRegistered: Boolean;
    class function Recognize(Context: TCoreLoadContext): TCoreMatch; static;
    class function RecognizeArchive(Context: TCoreLoadContext): TCoreMatch; static;
    class function RecognizeSystemChanger(Context: TCoreLoadContext): TCoreMatch; static;
    class procedure RegisterPlatforms; static;
    class procedure RegisterCore; static;
    class procedure LoadLegacyKeys(var Keys: TPlatformInputKeyMap); static;
    class procedure RegisterInput(const Id: string); static;
    class procedure RegisterClient(const Id, HelpText: string); static;
    class procedure LoadGamepadPreset(Input: TInputManager; Port: Integer); static;
  public
    class procedure RegisterPlatform; static;
    class procedure RegisterSystemChanger; static;
  end;

implementation

uses
  RA.Console, RM.Input.Gamepads, RM.Platforms.Atari2600.Settings,
  RM.Settings.Catalog, RM.Settings.Platform, Core.Emulation, Core.Platforms,
  Core.Platforms.Atari2600.Adapter, RM.Platforms.Presentation,
  RM.Gamepad.Factory, RM.Platforms.Atari2600.Gamepads, RM.Input.Runtime,
  RM.Session.Runtime, RM.Window.Layout, RM.Settings.Runtime,
  RM.ControlsHelp.Content, RM.Settings.Callouts, RM.Settings.Devices,
  System.Classes, System.UITypes, Core.Archive.Container, System.IOUtils,
  Core.Snapshots, Core.InputConfig, Core.PlatformServices, System.IniFiles;

const
  PlatformIcon =
    'M10,25 L90,25 L100,65 L0,65 Z M10,55 L90,55 L90,60 L10,60 Z M20,30 L24,30 L24,48 L20,48 Z M30,30 L34,30 L34,48 L30,48 Z M40,30 L44,30 L44,48 L40,48 Z M50,30 L54,30 L54,48 L50,48 Z M60,30 L64,30 L64,48 L60,48 Z M75,33 L85,33 L85,43 L75,43 Z';

procedure ReadA2600InputPorts(Ini: TCustomIniFile; var Ports: TCoreInputPorts);
begin
  for var Port := 0 to 1 do
  begin
    var Section := 'Paddles' + IntToStr(Port + 1);
    Ports.SetOption(Section + '.Speed', IntToStr(Ini.ReadInteger(Section, 'Speed', 100)));
    Ports.SetOption(Section + '.Mouse', BoolToStr(Ini.ReadBool(Section, 'Mouse', False), True));
    Ports.SetOption(Section + '.MouseSensitivity', IntToStr(Ini.ReadInteger(Section, 'MouseSensitivity', 100)));
    for var Knob := 1 to 2 do
    begin
      var Suffix := IntToStr(Knob);
      for var Key in ['Minimum', 'Maximum', 'DeadZone', 'Invert'] do
      begin
        var DefaultValue: string := '0';
        if Key = 'Maximum' then
          DefaultValue := '100';
        if Key = 'DeadZone' then
          DefaultValue := '2';
        if Key = 'Invert' then
          Ports.SetOption(Section + '.' + Key + Suffix, BoolToStr(Ini.ReadBool(Section, Key + Suffix, False), True))
        else
          Ports.SetOption(Section + '.' + Key + Suffix, Ini.ReadString(Section, Key + Suffix, DefaultValue));
      end;
    end;
  end;
end;

class procedure TA2600Platform.LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.East);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Select), TGamepadButton.Select);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
end;

class function TA2600Platform.RecognizeArchive(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Hint := Context.RomName.ToLower.Replace('\', '/');
  if (Context.Archive = nil) or
    not (Hint.Contains('/at2600/') or Hint.Contains('/atari2600/') or Hint.Contains('/a2600/')) then
    Exit;
  var Archive := Context.Archive;
  try
    var Best := -1;
    var BestScore := Low(Integer);
    var Base := ChangeFileExt(ExtractFileName(Context.RomName), '').ToLower;
    for var I := 0 to Archive.Count - 1 do
    begin
      if Archive.Entries[I].IsDirectory then
        Continue;
      var Name := Archive.Entries[I].Name.ToLower;
      if not (Name.EndsWith('.a26') or Name.EndsWith('.bin') or Name.EndsWith('.rom')) then
        Continue;
      var Score := 0;
      if ExtractFileName(Name).StartsWith(Base) then
        Inc(Score, 1000);
      if Name.Contains('[!]') then
        Inc(Score, 100);
      if Name.Contains('(pal)') then
        Dec(Score, 10);
      if Name.Contains('[a') or Name.Contains('[b') or Name.Contains('[h') or
        Name.Contains('[o') or Name.Contains('[t') then
        Dec(Score, 200);
      if Score > BestScore then
      begin
        Best := I;
        BestScore := Score;
      end;
    end;
    if Best < 0 then
      Exit;
    var Data: TBytes;
    if Archive.Entries[Best].Size > 512 * 1024 then
      raise EReadError.Create('Unsupported Atari 2600 cartridge size');
    var Name := Archive.Entries[Best].Name;
    Archive.Read(Best, Data);
    Context.LoadArchiveEntry(Data, Name);
    Result := Recognize(Context);
  finally
    Archive := nil;
  end;
end;

class function TA2600Platform.Recognize(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Hint := (Context.RomName + ' ' + Context.SourceName).ToLower.Replace('\', '/');
  if Context.HasExtension(['.a26']) or
    ((Hint.Contains('/at2600/') or Hint.Contains('/atari2600/') or Hint.Contains('/a2600/')) and
    Context.HasExtension(['.bin', '.rom', '.a26'])) then
    Result := ImageMatch(Context, 'A2600',
      function(const Data: TBytes; Input: TStream): IEmulationCore
      begin
        try
          Result := TA2600CoreAdapter.Create(Input, Context.Storage, Context.RomName, Context.SourceName);
        except
          on E: EReadError do
          begin
            if Context.HasExtension(['.a26']) then
              raise ECoreInvalidMedia.Create(E.Message);
            raise;
          end;
        end;
      end);
end;

class function TA2600Platform.RecognizeSystemChanger(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Hint := ('/' + Context.RomName + ' /' + Context.SourceName).ToLower.Replace('\', '/');
  if not Context.HasExtension(['.systemchanger']) and
    (not Context.HasExtension(['.a26', '.bin', '.rom']) or
    ((Context.SelectedPlatform <> IntvSystemChangerId) and
    not Hint.Contains('/systemchanger/') and not Hint.Contains('/intv-system-changer/'))) then
    Exit;
  Result := TCoreMatch.Create(IntvSystemChangerCoreId,
    function: IEmulationCore
    begin
      try
        Result := TA2600CoreAdapter.Create(Context.Stream, Context.EffectiveStorage, Context.RomName,
          Context.SourceName, True);
      except
        on E: EReadError do
          raise ECoreInvalidMedia.Create('System Changer: ' + E.Message);
      end;
    end);
  Result.Format.SystemId := IntvSystemChangerId;
end;

class procedure TA2600Platform.RegisterPlatforms;
begin
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HomeConsole, 'at2600', 'Atari 2600', '2600',
    'Atari', 'Atari VCS 2600', 'at2600', ['at2600', 'atari2600', 'a2600'],
    ['.a26', '.bin', '.rom'], '', 'at2600', 2);
  TPlatformRegistry.RegisterAlias('a2600', 'at2600');
  TPlatformRegistry.RegisterAlias('atari2600', 'at2600');
end;

class procedure TA2600Platform.RegisterCore;
begin
  RegisterPlatforms;
  var Policy := TSnapshotPolicy.Create(3);
  Policy.AcceptedVersions := [2];
  RegisterSnapshotPolicy('A2600', Policy);
  RegisterInputPortsReader('at2600', ReadA2600InputPorts);
  var Registration := TEmulationCoreRegistration.Create('A2600', ['.a26', '.bin', '.rom']);
  Registration.Add(TCoreLoadStage.Container, 5, RecognizeArchive);
  Registration.Add(TCoreLoadStage.Image, 5, Recognize);
  RegisterEmulationCore(Registration);
end;

class procedure TA2600Platform.LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
var
  Config: IEmulatorConfig;
begin
  var C := TA2600Config.Create('');
  Config := C;
  for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
  begin
    Keys[0, B] := C.Keys[B];
    Keys[1, B] := C.Keys2[B];
  end;
end;

class procedure TA2600Platform.RegisterInput(const Id: string);
begin
  var JoystickButtons: TEmulatorButtons := [TEmulatorButton.Up, TEmulatorButton.Down,
      TEmulatorButton.Left, TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.Start, TEmulatorButton.Select];
  var Definition := TPlatformInputDefinition.Create(JoystickButtons + [TEmulatorButton.B]);
  Definition.Devices := [TInputDeviceVariant.Create('pad', JoystickButtons),
      TInputDeviceVariant.Create('pad-analog', Definition.Buttons)];
  Definition.PadDevicesOnly := True;
  Definition.AssignmentButtonOrder := TArray<TEmulatorButton>.Create(
    TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right,
    TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Start, TEmulatorButton.Select);
  Definition.ButtonNames[TEmulatorButton.Start] := 'Reset';
  Definition.ButtonNames[TEmulatorButton.Select] := 'Select';
  Definition.ButtonNames[TEmulatorButton.A] := 'Fire';
  Definition.ButtonNames[TEmulatorButton.B] := 'Paddle 2 fire';
  Definition.LegacyPorts := 2;
  Definition.LegacySection := 'Keys';
  Definition.AfterLegacyBindings := LoadSharedLegacyBindings;
  Definition.UseSharedBindingRules := True;
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput(Id, Definition);
end;

class procedure TA2600Platform.RegisterClient(const Id, HelpText: string);
begin
  RegisterSettingsPlatform(Id, TAtari2600Settings, HelpText);
  RegisterPlatformSettingsDevices(Id, TAtari2600SettingsDevices);
  RegisterPlatformDeviceCallouts(Id, TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp(Id, TPlatformControlsHelp);
  RegisterPlatformSettingsHandler(Id, TPlatformSettingsHandler);
  RegisterPlatformWindowLayout(Id, TPlatformWindowLayout);
  RegisterPlatformSessionHandler(Id, TPlatformSessionHandler);
  RegisterPlatformInputHandler(Id, TPlatformInputHandler);
  RegisterInput(Id);
  RegisterPlatformGamepads(Id, TGamepadAtari2600Standart,
    [TGamepadDeviceVariant.Create('pad-analog', TGamepadAtari2600Paddles)]);
  RegisterPlatformPresentation(Id, Id, PlatformIcon);
end;

class procedure TA2600Platform.RegisterSystemChanger;
begin
  if FSystemChangerRegistered then
    Exit;
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HomeConsole, IntvSystemChangerId, 'Intellivision System Changer',
    'System Changer', 'Mattel', 'Mattel Intellivision II System Changer 4610 Portofino Atari 2600',
    'systemchanger', ['systemchanger', 'intv-system-changer'],
    ['.systemchanger', '.a26', '.bin', '.rom'], '', IntvSystemChangerId, 2);
  RegisterSnapshotPolicy(IntvSystemChangerCoreId, TSnapshotPolicy.Create(3));
  RegisterInputPortsReader(IntvSystemChangerId, ReadA2600InputPorts);
  var Service := Default(TPlatformServices);
  Service.TerminalInput :=
    function(const Core: IEmulationCore): TTerminalInputPolicy
    begin
      Result := Default(TTerminalInputPolicy);
      Result.AllKeys := True;
      Result.ExitKey := $1B;
    end;
  RegisterPlatformServices(IntvSystemChangerId, Service);

  var Registration := TEmulationCoreRegistration.Create(IntvSystemChangerCoreId,
    ['.systemchanger', '.a26', '.bin', '.rom']);
  Registration.MaxArchiveImageSize := 512 * 1024;
  Registration.Add(TCoreLoadStage.Source, 5, RecognizeSystemChanger);
  RegisterEmulationCore(Registration);
  RegisterClient(IntvSystemChangerId,
    'Run Atari 2600 cartridges through the System Changer external picture and sound path. ' +
    'Use its Select and Reset switches and configure joysticks or paddle pairs in the controller settings.');
  FSystemChangerRegistered := True;
end;

class procedure TA2600Platform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterCore;
  RegisterClient(ROM_SYSTEM_A2600,
    'Start with automatic cartridge detection. With generic .bin or .rom images, the platform ' +
    'folder identifies the console. Choose the correct TV standard and, for Atari 2600 paddle ' +
    'games, configure the paddle controller.');
  FRegistered := True;
  RegisterPlatformAchievementMedia('at2600', RAConsoleAtari2600, TPlatformRegistry.Require('at2600').Extensions);
end;

end.

