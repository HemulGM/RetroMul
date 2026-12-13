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
    class procedure RegisterClient(const Id, IconData, HelpText: string); static;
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
  Atari2600ScreenScraperId = 26;
  PlatformIcon =
    'M9,0 L87,0 L96,39 L96,54 L0,54 L0,39 Z M15.5,6 L17.5,6 C18.33,6 19,6.67 19,7.5 L19,15.5 C19,16.33 ' +
    '18.33,17 17.5,17 L15.5,17 C14.67,17 14,16.33 14,15.5 L14,7.5 C14,6.67 14.67,6 15.5,6 Z M24.5,6 ' +
    'L26.5,6 C27.33,6 28,6.67 28,7.5 L28,15.5 C28,16.33 27.33,17 26.5,17 L24.5,17 C23.67,17 23,16.33 ' +
    '23,15.5 L23,7.5 C23,6.67 23.67,6 24.5,6 Z M69.5,6 L71.5,6 C72.33,6 73,6.67 73,7.5 L73,15.5 ' +
    'C73,16.33 72.33,17 71.5,17 L69.5,17 C68.67,17 68,16.33 68,15.5 L68,7.5 C68,6.67 68.67,6 69.5,6 ' +
    'Z M78.5,6 L80.5,6 C81.33,6 82,6.67 82,7.5 L82,15.5 C82,16.33 81.33,17 80.5,17 L78.5,17 C77.67,17 ' +
    '77,16.33 77,15.5 L77,7.5 C77,6.67 77.67,6 78.5,6 Z M34,8 L62,8 C62.55,8 63,8.45 63,9 L63,14 ' +
    'C63,14.55 62.55,15 62,15 L34,15 C33.45,15 33,14.55 33,14 L33,9 C33,8.45 33.45,8 34,8 Z M10,22 ' +
    'L86,22 L86,25 L10,25 Z M9,28 L87,28 L87,31 L9,31 Z M8,34 L88,34 L88,37 L8,37 Z M4,40 L92,40 ' +
    'L92,44 L4,44 Z M73,47 L86,47 L86,50 L73,50 Z';
  SystemChangerIcon =
    'M23,0 L93,0 L96,4 L96,62 L92,66 L23,66 L23,49 L0,49 L0,16 L23,16 Z M6,21 L23,21 L23,44 L6,44 ' +
    'Z M33,7 L40,7 L40,17 L33,17 Z M45,7 L52,7 L52,17 L45,17 Z M57,7 L64,7 L64,17 L57,17 Z M77,8 ' +
    'L88,8 L88,15 L77,15 Z M37,24 L82,24 C82.55,24 83,24.45 83,25 L83,32 C83,32.55 82.55,33 82,33 ' +
    'L37,33 C36.45,33 36,32.55 36,32 L36,25 C36,24.45 36.45,24 37,24 Z M29,40 L90,40 L90,44 L29,44 ' +
    'Z M34,50 L41,50 L41,58 L34,58 Z M45,50 L52,50 L52,58 L45,58 Z M56,50 L63,50 L63,58 L56,58 Z ' +
    'M67,50 L74,50 L74,58 L67,58 Z M78,50 L85,50 L85,58 L78,58 Z';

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
    ['.a26', '.bin', '.rom'], '', 'at2600', 2, '', Atari2600ScreenScraperId);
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

class procedure TA2600Platform.RegisterClient(const Id, IconData, HelpText: string);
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
  RegisterPlatformPresentation(Id, Id, IconData);
end;

class procedure TA2600Platform.RegisterSystemChanger;
begin
  if FSystemChangerRegistered then
    Exit;
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HomeConsole, IntvSystemChangerId, 'Intellivision System Changer',
    'System Changer', 'Mattel', 'Mattel Intellivision II System Changer 4610 Portofino Atari 2600',
    'systemchanger', ['systemchanger', 'intv-system-changer'],
    ['.systemchanger', '.a26', '.bin', '.rom'], '', IntvSystemChangerId, 2, '', Atari2600ScreenScraperId);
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
  RegisterClient(IntvSystemChangerId, SystemChangerIcon,
    'Run Atari 2600 cartridges through the System Changer external picture and sound path. ' +
    'Use its Select and Reset switches and configure joysticks or paddle pairs in the controller settings.');
  FSystemChangerRegistered := True;
end;

class procedure TA2600Platform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterCore;
  RegisterClient(ROM_SYSTEM_A2600, PlatformIcon,
    'Start with automatic cartridge detection. With generic .bin or .rom images, the platform ' +
    'folder identifies the console. Choose the correct TV standard and, for Atari 2600 paddle ' +
    'games, configure the paddle controller.');
  FRegistered := True;
  RegisterPlatformAchievementMedia('at2600', RAConsoleAtari2600, TPlatformRegistry.Require('at2600').Extensions);
end;

end.

