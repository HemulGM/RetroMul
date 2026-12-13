unit RM.Platforms.Jaguar;

interface

uses
  FMXInput, Core.EmulatorRegistry, RM.Input;

type
  TJaguarPlatform = class
  strict private
    class function LoadDisc(Context: TCoreLoadContext): TCoreMatch; static;
    class var
      FRegistered: Boolean;
    class function Source(Context: TCoreLoadContext): TCoreMatch; static;
    class function Recognize(Context: TCoreLoadContext): TCoreMatch; static;
    class function RecognizeArchive(Context: TCoreLoadContext): TCoreMatch; static;
    class procedure LoadKeys(var Keys: TPlatformInputKeyMap); static;
    class procedure LoadGamepadPreset(Input: TInputManager; Port: Integer); static;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  RA.Console, Core.PlatformServices, RM.Input.Gamepads, System.SysUtils,
  System.Classes, System.UITypes, Core.Emulation, Core.Platforms,
  Core.Platforms.Jaguar.Adapter, Jaguar.Jerry, Jaguar.CD, Core.CD.Disc,
  Core.Snapshots, RM.Settings.Catalog, RM.Platforms.Jaguar.Settings,
  RM.Platforms.Jaguar.Gamepads, RM.Platforms.Presentation, RM.Gamepad.Factory,
  RM.Input.Runtime, RM.Platforms.Jaguar.Input, RM.Session.Runtime,
  RM.Settings.Runtime, RM.Window.Layout, RM.ControlsHelp.Content,
  RM.Settings.Callouts, RM.Settings.Devices;

const
  PlatformIcon =
 'M17,7 C27,-2 69,-2 79,7 C90,16 96,37 96,49 C96,59 89,65 79,65 L17,65 C7,65 0,59 0,49 C0,37 ' +
    '6,16 17,7 Z M16,53 L32,53 C33.1,53 34,53.9 34,55 L34,58 C34,59.1 33.1,60 32,60 L16,60 C14.9,60 ' +
    '14,59.1 14,58 L14,55 C14,53.9 14.9,53 16,53 Z M64,53 L80,53 C81.1,53 82,53.9 82,55 L82,58 C82,59.1 ' +
    '81.1,60 80,60 L64,60 C62.9,60 62,59.1 62,58 L62,55 C62,53.9 62.9,53 64,53 Z M28,12 L68,12 C69.1,12 ' +
    '70,12.9 70,14 L70,17 C70,18.1 69.1,19 68,19 L28,19 C26.9,19 26,18.1 26,17 L26,14 C26,12.9 26.9,12 ' +
    '28,12 Z M14,28 C31,34 65,34 82,28 L84,33 C65,40 31,40 12,33 Z M48,40 C50.76,40 53,41.79 53,44 ' +
    'C53,46.21 50.76,48 48,48 C45.24,48 43,46.21 43,44 C43,41.79 45.24,40 48,40 Z M9,39 L11.7,39 ' +
    'L11.7,47 L9,47 Z M14,39 L16.7,39 L16.7,47 L14,47 Z M19,39 L21.7,39 L21.7,47 L19,47 Z M74,39 ' +
    'L76.7,39 L76.7,47 L74,47 Z M79,39 L81.7,39 L81.7,47 L79,47 Z M84,39 L86.7,39 L86.7,47 L84,47 ' +
    'Z';
  JaguarCDIcon =
    'M20,4 C28,-1 68,-1 76,4 L81,27 C90,34 96,54 96,64 C96,73 88,78 80,78 L16,78 C8,78 0,73 0,64 ' +
    'C0,54 6,34 15,27 Z M48,7 C63.46,7 76,18.19 76,32 C76,45.81 63.46,57 48,57 C32.54,57 20,45.81 ' +
    '20,32 C20,18.19 32.54,7 48,7 Z M48,13 C60.15,13 70,21.51 70,32 C70,42.49 60.15,51 48,51 C35.85,51 ' +
    '26,42.49 26,32 C26,21.51 35.85,13 48,13 Z M32,32 C32,13 64,13 64,32 L56,32 C56,23 40,23 40,32 ' +
    'Z M16,65 L32,65 C33.1,65 34,65.9 34,67 L34,70 C34,71.1 33.1,72 32,72 L16,72 C14.9,72 14,71.1 ' +
    '14,70 L14,67 C14,65.9 14.9,65 16,65 Z M64,65 L80,65 C81.1,65 82,65.9 82,67 L82,70 C82,71.1 ' +
    '81.1,72 80,72 L64,72 C62.9,72 62,71.1 62,70 L62,67 C62,65.9 62.9,65 64,65 Z M48,62 C50.21,62 ' +
    '52,63.79 52,66 C52,68.21 50.21,70 48,70 C45.79,70 44,68.21 44,66 C44,63.79 45.79,62 48,62 Z ' +
    'M83,47.2 C85.1,47.2 86.8,48.9 86.8,51 C86.8,53.1 85.1,54.8 83,54.8 C80.9,54.8 79.2,53.1 79.2,51 ' +
    'C79.2,48.9 80.9,47.2 83,47.2 Z';

class procedure TJaguarPlatform.LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.West);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Select), TGamepadButton.Select);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.C), TGamepadButton.East);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.X), TGamepadButton.LeftShoulder);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Y), TGamepadButton.North);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Z), TGamepadButton.RightShoulder);
end;

class function TJaguarPlatform.LoadDisc(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := TCoreMatch.Create('JAGUAR',
    function: IEmulationCore
    begin
      Context.Stream.Position := 0;
      Result := TJaguarCoreAdapter.Create(Context.Stream, Context.EffectiveStorage, Context.RomName, Context.SourceName, Context.TakeDisc);
    end);
  Result.Format.SystemId := 'jaguarcd';
end;

class function TJaguarPlatform.Source(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Hint := (Context.RomName + ' ' + Context.SourceName).ToLower.Replace('\', '/');
  var IsJaguar := Hint.Contains('/jaguarcd/') or Hint.Contains('/jaguar-cd/') or
    Hint.Contains('/atarijaguarcd/');
  if Context.HasExtension(['.m3u']) then
  begin
    if not IsJaguar then
    begin
      try
        IsJaguar := TJaguarCD.IsJaguarDisc(Context.PlaylistDisc('jaguarcd'));
      except
        on E: EReadError do
          Exit;
      end;
    end;
    if not IsJaguar then
      Exit;
    Exit(LoadDisc(Context));
  end;
  if Context.IsDiscSource and (IsJaguar or TJaguarCD.IsJaguarDisc(Context.Disc)) then
  begin
    Result := LoadDisc(Context);
    if IsJaguar then
      Result.Confidence := TCoreMatchConfidence.Hint;
  end;
end;

class function TJaguarPlatform.Recognize(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Hint := (Context.RomName + ' ' + Context.SourceName).ToLower.Replace('\', '/');
  if Context.HasExtension(['.j64']) or
    (Context.HasExtension(['.bin', '.rom']) and
    (Hint.Contains('/jaguar/') or Hint.Contains('/atarijaguar/') or Hint.Contains('/jag/'))) then
    Result := ImageMatch(Context, 'JAGUAR',
      function(const Data: TBytes; Input: TStream): IEmulationCore
      begin
        Result := TJaguarCoreAdapter.Create(Input, Context.EffectiveStorage, Context.RomName, Context.SourceName);
      end, False, 'jaguar', '', $600000);
end;

class function TJaguarPlatform.RecognizeArchive(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Hint := Context.RomName.ToLower.Replace('\', '/');
  if (Context.Archive = nil) or not (Hint.Contains('/jaguar/') or
    Hint.Contains('/atarijaguar/') or Hint.Contains('/jag/')) then
    Exit;
  var Archive := Context.Archive;
  var Best := -1;
  var BestScore := Low(Integer);
  for var i := 0 to Archive.Count - 1 do
  begin
    if Archive.Entries[i].IsDirectory or (Archive.Entries[i].Size > $600000) then
      Continue;
    var Name := Archive.Entries[i].Name.ToLower;
    if not (Name.EndsWith('.j64') or Name.EndsWith('.bin') or Name.EndsWith('.rom')) then
      Continue;
    var Score := 0;
    if Name.EndsWith('.j64') then
      Inc(Score, 1000);
    if Name.Contains('[!]') then
      Inc(Score, 100);
    if Name.Contains('[b') or Name.Contains('[h') or Name.Contains('[o') then
      Dec(Score, 200);
    if Score > BestScore then
    begin
      Best := i;
      BestScore := Score;
    end;
  end;
  if Best < 0 then
    Exit;
  var Data: TBytes;
  Archive.Read(Best, Data);
  Context.LoadArchiveEntry(Data, Archive.Entries[Best].Name);
  Result := Recognize(Context);
end;

class procedure TJaguarPlatform.LoadKeys(var Keys: TPlatformInputKeyMap);
begin
  var C := TJaguarConfig.Create('');
  try
    for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
    begin
      Keys[0, B] := C.Keys[B];
      Keys[1, B] := C.Keys2[B];
    end;
  finally
    C.Free;
  end;
end;

class procedure TJaguarPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HomeConsole, 'jaguar', 'Atari Jaguar', 'Jaguar', 'Atari',
    'Atari Jaguar', 'jaguar', ['jaguar', 'atarijaguar', 'jag'],
    ['.j64', '.bin', '.rom'], 'Jaguar', 'jaguar', 2, '', 27);
  TPlatformRegistry.RegisterAlias('atarijaguar', 'jaguar');
  TPlatformRegistry.RegisterAlias('jag', 'jaguar');
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HomeConsole, 'jaguarcd', 'Atari Jaguar CD', 'Jaguar CD', 'Atari',
    'Atari Jaguar CD', 'jaguarcd', ['jaguarcd', 'jaguar-cd', 'atarijaguarcd'],
    ['.m3u', '.cue', '.chd', '.cdi', '.mds', '.nrg', '.ccd'], 'Jaguar', 'jaguar', 2, '', 171);
  RegisterSnapshotPolicy('JAGUAR', TSnapshotPolicy.Create(2));
  var Registration := TEmulationCoreRegistration.Create('JAGUAR', ['.j64', '.bin', '.rom']);
  // Identify Jaguar's raw audio/data layout before the generic CDI and M3U
  // loaders and the Neo Geo CD fallback. CD extensions are shared by several systems.
  Registration.Add(TCoreLoadStage.Source, 5, Source);
  Registration.Add(TCoreLoadStage.Container, 6, RecognizeArchive);
  Registration.Add(TCoreLoadStage.Header, 100, Recognize);
  Registration.Add(TCoreLoadStage.OverrideHint, 6, Recognize);
  Registration.AddDiscPlatform('jaguarcd', LoadDisc);
  RegisterEmulationCore(Registration);
  RegisterSettingsProfile('Jaguar', TJaguarSettings,
    'Keep Jaguar cartridges and Jaguar CD images in separate folders. The boot mode offers ' +
    'fast startup or the original boot ROM. Changes to boot and video standard apply when the ' +
    'game is reopened.');
  RegisterPlatformPresentation('jaguar', 'jaguar', PlatformIcon);
  RegisterPlatformPresentation('jaguarcd', 'jaguar', JaguarCDIcon);
  for var Id in ['jaguar', 'jaguarcd'] do
  begin
    RegisterPlatformSettingsDevices(Id, TJaguarSettingsDevices);
    RegisterPlatformDeviceCallouts(Id, TPlatformDeviceCallouts);
    RegisterPlatformControlsHelp(Id, TPlatformControlsHelp);
    RegisterPlatformSettingsHandler(Id, TPlatformSettingsHandler);
    RegisterPlatformWindowLayout(Id, TPlatformWindowLayout);
    RegisterPlatformSessionHandler(Id, TPlatformSessionHandler);
    RegisterPlatformInputHandler(Id, TJaguarInputHandler);
    RegisterPlatformGamepads(Id, TGamepadJaguar, []);
    var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down,
        TEmulatorButton.Left, TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B,
        TEmulatorButton.C, TEmulatorButton.Start, TEmulatorButton.Select,
        TEmulatorButton.X, TEmulatorButton.Y, TEmulatorButton.Z]);
    Definition.AssignmentButtonOrder := TArray<TEmulatorButton>.Create(
      TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right,
      TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.C, TEmulatorButton.X,
      TEmulatorButton.Y, TEmulatorButton.Z, TEmulatorButton.Start, TEmulatorButton.Select);
    Definition.ButtonNames[TEmulatorButton.A] := 'A';
    Definition.ButtonNames[TEmulatorButton.B] := 'B';
    Definition.ButtonNames[TEmulatorButton.C] := 'C';
    Definition.ButtonNames[TEmulatorButton.Start] := 'Pause';
    Definition.ButtonNames[TEmulatorButton.Select] := 'Option';
    Definition.LegacyPorts := 2;
    Definition.LegacySection := 'Keys';
    Definition.AfterLegacyBindings := LoadJaguarLegacyBindings;
    Definition.AfterLoadBindings := MigrateJaguarBindings;
    Definition.FilterBinding := FilterJaguarBinding;
    Definition.UseSharedBindingRules := True;
    Definition.LoadLegacyKeys := LoadKeys;
    Definition.LoadGamepadPreset := LoadGamepadPreset;
    RegisterPlatformInput(Id, Definition);
  end;
  FRegistered := True;
  RegisterPlatformAchievementMedia('jaguar', RAConsoleAtariJaguar, TPlatformRegistry.Require('jaguar').Extensions);
  RegisterPlatformAchievementMedia('jaguarcd', RAConsoleAtariJaguarCD, TPlatformRegistry.Require('jaguarcd').Extensions, True);
end;

end.

