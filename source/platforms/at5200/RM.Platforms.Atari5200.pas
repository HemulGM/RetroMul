unit RM.Platforms.Atari5200;

interface

uses
  FMXInput, Core.EmulatorRegistry, RM.Input, System.SysUtils;

const
  ROM_SYSTEM_A5200 = 'at5200';

type
  TA5200Platform = class
  strict private
    class var
      FRegistered: Boolean;
    class function Recognize(Context: TCoreLoadContext): TCoreMatch; static;
    class function RecognizeArchive(Context: TCoreLoadContext): TCoreMatch; static;
    class procedure RegisterPlatforms; static;
    class procedure RegisterCore; static;
    class procedure LoadLegacyKeys(var Keys: TPlatformInputKeyMap); static;
    class procedure RegisterInput; static;
    class procedure RegisterClient; static;
    class procedure LoadGamepadPreset(Input: TInputManager; Port: Integer); static;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  RM.Input.Gamepads, RM.Platforms.Atari5200.Settings, RM.Settings.Catalog,
  RM.Settings.Platform, Core.Emulation, Core.Platforms,
  Core.Platforms.Atari5200.Adapter, RM.Platforms.Presentation,
  RM.Gamepad.Factory, RM.Platforms.Atari5200.Gamepads, RM.Input.Runtime,
  RM.Session.Runtime, RM.Window.Layout, RM.Settings.Runtime,
  RM.ControlsHelp.Content, RM.Settings.Callouts, RM.Settings.Devices,
  System.Classes, System.UITypes, Core.Archive.Container, System.IOUtils,
  Core.Snapshots, RM.Platforms.Atari5200.Input;

const
  PlatformIcon =
    'M8,0 L88,0 L96,53 L88,64 L8,64 L0,53 Z M14,6 L82,6 L84,20 L12,20 Z M27,10 L69,10 L69,15 L27,15 ' +
    'Z M32,27 L64,27 C65.1,27 66,27.9 66,29 L66,33 C66,34.1 65.1,35 64,35 L32,35 C30.9,35 30,34.1 ' +
    '30,33 L30,29 C30,27.9 30.9,27 32,27 Z M7,42 L89,42 L90,49 L6,49 Z M18,54 L28,54 L28,59 L18,59 ' +
    'Z M35,54 L45,54 L45,59 L35,59 Z M52,54 L62,54 L62,59 L52,59 Z M69,54 L79,54 L79,59 L69,59 Z';

class procedure TA5200Platform.LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.East);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Select), TGamepadButton.Select);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Mode), TGamepadButton.RightShoulder);
end;

class function TA5200Platform.RecognizeArchive(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Hint := Context.RomName.ToLower.Replace('\', '/');
  if (Context.Archive = nil) or
    not (Hint.Contains('/at5200/') or Hint.Contains('/atari5200/') or Hint.Contains('/a5200/')) then
    Exit;
  var Archive := Context.Archive;
  try
    var Best := -1;
    var BestScore := Low(Integer);
    var Base := ChangeFileExt(ExtractFileName(Context.RomName), '').ToLower;
    for var i := 0 to Archive.Count - 1 do
    begin
      if Archive.Entries[i].IsDirectory then
        Continue;
      var Name := Archive.Entries[i].Name.ToLower;
      if not (Name.EndsWith('.car') or Name.EndsWith('.a52') or Name.EndsWith('.bin') or Name.EndsWith('.rom')) then
        Continue;
      var Score := 0;
      if Name.Contains('(merged)') then
        Inc(Score, 5000);
      if Name.Contains('($') then
        Dec(Score, 5000);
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
        Best := i;
        BestScore := Score;
      end;
    end;
    if Best < 0 then
      Exit;
    var Data: TBytes;
    if Archive.Entries[Best].Size > 40976 then
      raise EReadError.Create('Unsupported Atari 5200 cartridge size');
    var Name := Archive.Entries[Best].Name;
    Archive.Read(Best, Data);
    Context.LoadArchiveEntry(Data, Name);
    Result := Recognize(Context);
  finally
    Archive := nil;
  end;
end;

class function TA5200Platform.Recognize(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Hint := (Context.RomName + ' ' + Context.SourceName).ToLower.Replace('\', '/');
  if Context.HasExtension(['.a52']) or
    (Context.Signature(0, 'CART') and (Length(Context.Data) > 16) and
    (Context.Data[4] = 0) and (Context.Data[5] = 0) and (Context.Data[6] = 0) and
    (Context.Data[7] in [4, 6, 7, 16, 19, 20])) or
    ((Hint.Contains('/at5200/') or Hint.Contains('/atari5200/') or Hint.Contains('/a5200/')) and
    Context.HasExtension(['.bin', '.rom', '.a52', '.car'])) then
    Result := ImageMatch(Context, 'A5200',
      function(const Data: TBytes; Input: TStream): IEmulationCore
      begin
        try
          Result := TA5200CoreAdapter.Create(Input, Context.Storage, Context.RomName, Context.SourceName);
        except
          on E: EReadError do
          begin
            if Context.HasExtension(['.a52']) then
              raise ECoreInvalidMedia.Create(E.Message);
            raise;
          end;
        end;
      end);
end;

class procedure TA5200Platform.RegisterPlatforms;
begin
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HomeConsole, 'at5200', 'Atari 5200', '5200',
    'Atari', 'Atari SuperSystem 5200', 'at5200', ['at5200', 'atari5200', 'a5200'],
    ['.a52', '.car', '.bin', '.rom'], '', 'at5200', 4, '', 40);
  TPlatformRegistry.RegisterAlias('a5200', 'at5200');
  TPlatformRegistry.RegisterAlias('atari5200', 'at5200');
end;

class procedure TA5200Platform.RegisterCore;
begin
  RegisterPlatforms;
  var Policy := TSnapshotPolicy.Create(3);
  Policy.AcceptedVersions := [2];
  RegisterSnapshotPolicy('A5200', Policy);
  var Registration := TEmulationCoreRegistration.Create('A5200', ['.a52', '.car', '.bin', '.rom']);
  Registration.Add(TCoreLoadStage.Container, 5, RecognizeArchive);
  Registration.Add(TCoreLoadStage.Image, 5, Recognize);
  RegisterEmulationCore(Registration);
end;

class procedure TA5200Platform.LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
var
  Config: IEmulatorConfig;
begin
  var C := TA5200Config.Create('');
  Config := C;
  for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
  begin
    Keys[0, B] := C.Keys[B];
    Keys[1, B] := C.Keys2[B];
  end;
end;

class procedure TA5200Platform.RegisterInput;
begin
  var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Mode, TEmulatorButton.Start, TEmulatorButton.Select]);
  Definition.PadDevicesOnly := True;
  Definition.AssignmentButtonOrder := TArray<TEmulatorButton>.Create(
    TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right,
    TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Start, TEmulatorButton.Select,
    TEmulatorButton.Mode);
  Definition.ButtonNames[TEmulatorButton.Start] := 'Start';
  Definition.ButtonNames[TEmulatorButton.Mode] := 'Reset';
  Definition.ButtonNames[TEmulatorButton.B] := 'Top fire';
  Definition.ButtonNames[TEmulatorButton.Select] := 'Pause';
  Definition.ButtonNames[TEmulatorButton.A] := 'Fire';
  Definition.LegacyPorts := 2;
  Definition.LegacySection := 'Keys';
  Definition.AfterLegacyBindings := LoadAtari5200LegacyBindings;
  Definition.AfterLoadBindings := MigrateAtari5200Bindings;
  Definition.FilterBinding := FilterAtari5200Binding;
  Definition.UseSharedBindingRules := True;
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput('at5200', Definition);
end;

class procedure TA5200Platform.RegisterClient;
begin
  RegisterSettingsPlatform('at5200', TAtari5200Settings,
    'Start with automatic cartridge detection. With generic .bin or .rom images, the platform ' +
    'folder identifies the console. Choose the correct TV standard and, for Atari 2600 paddle ' +
    'games, configure the paddle controller.');
  RegisterPlatformSettingsDevices('at5200', TAtari5200SettingsDevices);
  RegisterPlatformDeviceCallouts('at5200', TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp('at5200', TPlatformControlsHelp);
  RegisterPlatformSettingsHandler('at5200', TPlatformSettingsHandler);
  RegisterPlatformWindowLayout('at5200', TPlatformWindowLayout);
  RegisterPlatformSessionHandler('at5200', TPlatformSessionHandler);
  RegisterPlatformInputHandler('at5200', TAtari5200InputHandler);
  RegisterInput;
  RegisterPlatformGamepads('at5200', TGamepadAtari5200Standart,
    [TGamepadDeviceVariant.Create('pad-analog', TGamepadAtari5200Analog)]);
  RegisterPlatformPresentation('at5200', 'at5200', PlatformIcon);
end;

class procedure TA5200Platform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterCore;
  RegisterClient;
  FRegistered := True;
end;

end.

