unit RM.Platforms.Intellivision;

interface

uses
  Core.EmulatorRegistry, FMXInput, RM.Input;

type
  TIntvPlatform = class
  strict private
    class var
      FRegistered: Boolean;
    class function CreateMatch(Context: TCoreLoadContext): TCoreMatch; static;
    class function Header(Context: TCoreLoadContext): TCoreMatch; static;
    class function ExtensionHint(Context: TCoreLoadContext): TCoreMatch; static;
    class procedure LoadLegacyKeys(var Keys: TPlatformInputKeyMap); static;
    class procedure LoadGamepadPreset(Input: TInputManager; Port: Integer); static;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  RA.Console, System.Classes, System.IniFiles, System.SysUtils, System.StrUtils,
  System.Types, System.UITypes, FMX.Types, Core.Emulation, Core.Emulation.Types,
  Core.Platforms, Core.PlatformServices, Core.Snapshots, Core.Storage,
  Core.Archive.Container, Core.CD.Disc, INTV.Cartridge, INTV.LuigiImage,
  INTV.PlayCable, Core.Platforms.Intellivision.Adapter, RM.Input.Gamepads,
  RM.Input.Runtime, RM.Gamepad, RM.Gamepad.Base, RM.Gamepad.Factory,
  RM.VirtualController, RM.Platforms.Presentation, RM.Session.Runtime,
  RM.Window.Layout, RM.Settings.Platform, RM.Settings.Builder,
  RM.Settings.Catalog, RM.Settings.Runtime, RM.ControlsHelp.Content,
  RM.Settings.Callouts, RM.Settings.Devices;

const
  ConsolePath =
 'M5,0 L91,0 L96,7 L96,60 L92,64 L4,64 L0,60 L0,7 Z M8,6 L28,6 C29.66,6 31,7.34 31,9 L31,48 C31,49.66 ' +
    '29.66,51 28,51 L8,51 C6.34,51 5,49.66 5,48 L5,9 C5,7.34 6.34,6 8,6 Z M9,10 L13,10 L13,14 L9,14 ' +
    'Z M16,10 L20,10 L20,14 L16,14 Z M23,10 L27,10 L27,14 L23,14 Z M9,17 L13,17 L13,21 L9,21 Z M16,17 ' +
    'L20,17 L20,21 L16,21 Z M23,17 L27,17 L27,21 L23,21 Z M9,24 L13,24 L13,28 L9,28 Z M16,24 L20,24 ' +
    'L20,28 L16,28 Z M23,24 L27,24 L27,28 L23,28 Z M18,31 C22.42,31 26,34.58 26,39 C26,43.42 22.42,47 ' +
    '18,47 C13.58,47 10,43.42 10,39 C10,34.58 13.58,31 18,31 Z M68,6 L88,6 C89.66,6 91,7.34 91,9 ' +
    'L91,48 C91,49.66 89.66,51 88,51 L68,51 C66.34,51 65,49.66 65,48 L65,9 C65,7.34 66.34,6 68,6 ' +
    'Z M69,10 L73,10 L73,14 L69,14 Z M76,10 L80,10 L80,14 L76,14 Z M83,10 L87,10 L87,14 L83,14 Z ' +
    'M69,17 L73,17 L73,21 L69,21 Z M76,17 L80,17 L80,21 L76,21 Z M83,17 L87,17 L87,21 L83,21 Z M69,24 ' +
    'L73,24 L73,28 L69,28 Z M76,24 L80,24 L80,28 L76,28 Z M83,24 L87,24 L87,28 L83,28 Z M78,31 C82.42,31 ' +
    '86,34.58 86,39 C86,43.42 82.42,47 78,47 C73.58,47 70,43.42 70,39 C70,34.58 73.58,31 78,31 Z ' +
    'M36,7 L39.8,7 L39.8,26 L36,26 Z M42.8,7 L46.6,7 L46.6,26 L42.8,26 Z M49.6,7 L53.4,7 L53.4,26 ' +
    'L49.6,26 Z M56.4,7 L60.2,7 L60.2,26 L56.4,26 Z M36,32 L60,32 L60,37 L36,37 Z M36,42 L46,42 ' +
    'L46,49 L36,49 Z M51,42 L60,42 L60,49 L51,49 Z M5,55 L91,55 L91,59 L5,59 Z';
  MaxMappingBytes = 64 * 1024;
  FirmwareNames: array[0..18] of string =
    ('exec.bin', 'grom.bin', 'miniexec.bin', 'minigrom.bin', 'ecs.bin',
    'ivoice.bin', 'sp0256-012.bin', '012.bin', 'kbd-master.bin', 'kbd-6502.bin', 'kbd-font.bin',
    'kbd-exec.bin', 'kbd-grom.bin', 'kbd-basic.bin', 'wbexec.bin', 'wbgrom.bin',
    'exec2.bin', 'ro-3-9506-010.ic6', 'searsexc.bin');
  KeypadOrder: array[0..11] of Byte = (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 0, 11);

type
  TIntvGamepad = class(TPlatformGamepad)
  protected
    procedure BuildLayout; override;
  end;

  TIntvInputHandler = class(TPlatformInputHandler)
  public
    class function KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy; override;
    class procedure CombineInput(const Context: TInputRuntimeContext; var Input: TEmulatorInput); override;
  end;

  TIntvHelp = class(TPlatformControlsHelp)
  public
    class function Info(const Context: TControlsHelpContext): TControlsHelpInfo; override;
  end;

  TIntvSettings = class(TSettingsPlatform)
  public
    function PlayerCount(Draft: TMemIniFile): Integer; override;
    function PeripheralPortCount(Draft: TMemIniFile): Integer; override;
    procedure Video(Context: TSettingsPageBuilder); override;
    procedure Peripherals(Context: TSettingsPageBuilder); override;
  end;

procedure TIntvGamepad.BuildLayout;
begin
  AddStick(RectF(40, 140, 184, 284));
  AddButton(TEmulatorButton.A, 'Top', TVirtualSide.Left, 28, 68, 52, 52);
  AddButton(TEmulatorButton.B, 'L', TVirtualSide.Left, 88, 68, 52, 52);
  AddButton(TEmulatorButton.C, 'R', TVirtualSide.Left, 148, 68, 52, 52);
  for var Index := 0 to High(KeypadOrder) do
  begin
    var Digit := KeypadOrder[Index];
    var Caption := IntToStr(Digit);
    if Digit = 10 then
      Caption := 'Clear'
    else if Digit = 11 then
      Caption := 'Enter';
    var X := 24 + (Index mod 3) * 64;
    var Y := 40 + (Index div 3) * 60;
    AddAuxiliaryButton(Digit, Caption, TVirtualSide.Right, RectF(X, Y, X + 56, Y + 52));
  end;
end;

class function TIntvInputHandler.KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy;
begin
  Result := inherited;
  Result.KeyboardActive := (Context.Host = nil) or Context.Host.Input.Ports.KeyboardEnabled;
  Result.ForwardWithManager := True;
  Result.AllowSnapshotsWithKeyboard := True;
end;

class procedure TIntvInputHandler.CombineInput(const Context: TInputRuntimeContext; var Input: TEmulatorInput);
begin
  var Keypad: IIntvKeypadInput;
  if (Context.Host = nil) or not Supports(Context.Host.Core, IIntvKeypadInput, Keypad) then
    Exit;
  var Mask: Word := 0;
  if Context.Gamepad <> nil then
    Mask := Context.Gamepad.AuxiliaryButtons and $FFF;
  Keypad.SetVirtualKeypad(Mask);
end;

class function TIntvHelp.Info(const Context: TControlsHelpContext): TControlsHelpInfo;
begin
  Result := inherited;
  Result.ControllerTitle := 'Intellivision';
  Result.Note := Translate('Player 1 keypad uses 0–9, Q (Clear), and Enter. Player 2 uses numpad 0–9, E (Clear), and R (Enter).');
end;

function TIntvSettings.PlayerCount(Draft: TMemIniFile): Integer;
begin
  Result := 2;
  if SameText(Draft.ReadString('Hardware', 'ECSInput', 'Keyboard'), 'Controllers') and
    not SameText(Draft.ReadString('Hardware', 'ECS', 'Auto'), 'Off') then
    Result := 4;
end;

function TIntvSettings.PeripheralPortCount(Draft: TMemIniFile): Integer;
begin
  Result := PlayerCount(Draft);
end;

procedure TIntvSettings.Video(Context: TSettingsPageBuilder);
begin
  Context.AddChoice('RowIntvRegion', 'NTSC / PAL',
    'Select the video standard and frame timing. Changing the region requires reopening the game.',
    'Video', 'Region', SettingChoices(['NTSC', 'PAL'], ['NTSC', 'PAL']),
    'NTSC').ApplyMode := TSettingsApplyMode.OnNextLoad;
end;

procedure TIntvSettings.Peripherals(Context: TSettingsPageBuilder);
begin
  Context.AddChoice('RowIntvModel', 'Console model',
    'Intellivision II uses the extended EXEC, and Sears uses searsexc.bin. INTV88 adds STIC 1A and expanded memory. ' +
    'TutorVision also uses wbexec.bin and wbgrom.bin.',
    'Hardware', 'Model', SettingChoices(['Standard', 'Intellivision II', 'Sears Super Video Arcade', 'INTV88', 'TutorVision'],
      ['Standard', 'Intellivision II', 'Sears Super Video Arcade', 'INTV88', 'TutorVision']), 'Standard').ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddChoice('RowIntvECS', 'Entertainment Computer System',
    'The ECS adds memory, sound and input ports. Its firmware is built in.',
    'Hardware', 'ECS', SettingChoices(['Automatic', 'Enabled', 'Disabled'], ['Auto', 'On', 'Off']),
    'Auto').ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddChoice('RowIntvECSInput', 'ECS input device', 'Choose the device connected to the ECS input ports.',
    'Hardware', 'ECSInput', SettingChoices(['Keyboard', 'Two controllers', 'Piano'],
      ['Keyboard', 'Controllers', 'Piano']), 'Keyboard').ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddChoice('RowIntvVoice', 'Intellivoice',
    'The SP0256-012 speech firmware is built in.',
    'Hardware', 'Intellivoice', SettingChoices(['Automatic', 'Enabled', 'Disabled'], ['Auto', 'On', 'Off']),
    'Auto').ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddChoice('RowIntvKeyboardComponent', 'Keyboard Component',
    'Use the original Keyboard Component firmware with its own processor, keyboard and text display.',
    'Hardware', 'KeyboardComponent', SettingChoices(['Disabled', 'Enabled'], ['Off', 'On']),
    'Off').ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddPath('RowIntvKeyboardTape', 'Keyboard Component tape',
    'Optional digital tape image. Reopen the cartridge to insert it.',
    'Hardware', 'KeyboardTape', '', False, True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddPath('RowIntvKeyboardTapeAudio', 'Keyboard Component tape audio',
    'Optional WAV recording synchronized with the digital tape image.',
    'Hardware', 'KeyboardTapeAudio', '', False, True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddChoice('RowIntvKeyboardMicrophone', 'Keyboard Component microphone',
    'Record onto cassette audio track B when the emulated drive selects audio recording.',
    'Hardware', 'KeyboardMicrophone', SettingChoices(['Disabled', 'Enabled'], ['0', '1']),
    '0', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddBoolean('RowIntvKeyboard', 'Physical keyboard',
    'Player 1 keypad uses 0–9, Q (Clear), and Enter. Player 2 uses numpad 0–9, E (Clear), and R (Enter).',
    'Ports', 'KeyboardEnabled', True, True);
end;

function ReadMapping(Context: TCoreLoadContext): string;
begin
  Result := '';
  var Input: TStream := nil;
  if Context.Stream is TArchiveImageStream then
  begin
    var Image := TArchiveImageStream(Context.Stream);
    var Entry := Image.Container.FindName(ChangeFileExt(Image.MemberName, '.cfg'));
    if Entry >= 0 then
    begin
      if Image.Container.Entries[Entry].Size > MaxMappingBytes then
        raise ECoreInvalidMedia.Create('Intellivision cartridge configuration is too large');
      Input := Image.Container.OpenRead(Entry);
    end;
  end
  else if Context.RomName <> '' then
  begin
    var Storage := Context.EffectiveStorage;
    var Name := ChangeFileExt(ExtractFileName(Context.SourceName), '.cfg');
    var Location := '';
    try
      Location := CDSibling(Storage, Context.RomName, Name);
    except
      on E: EReadError do
        Exit;
    end;
    Input := Storage.OpenRead(Location);
  end;
  if Input = nil then
    Exit;
  try
    if Input.Size > MaxMappingBytes then
      raise ECoreInvalidMedia.Create('Intellivision cartridge configuration is too large');
    var Bytes := ReadRomData(Input);
    var Encoding := TEncoding.UTF8;
    var Offset := TEncoding.GetBufferEncoding(Bytes, Encoding);
    Result := Encoding.GetString(Bytes, Offset, Length(Bytes) - Offset);
  finally
    Input.Free;
  end;
end;

class function TIntvPlatform.CreateMatch(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := ImageMatch(Context, IntvCoreId,
    function(const Data: TBytes; Input: TStream): IEmulationCore
    begin
      var Mapping := '';
      if Context.HasExtension(['.kiosk']) and not TIntvKiosk.IsImage(Data) then
        raise ECoreInvalidMedia.Create('Invalid Intellivision kiosk signature');
      if Context.HasExtension(['.luigi']) and not TLuigiImage.IsContainer(Data) then
        raise ECoreInvalidMedia.Create('Invalid LUIGI signature');
      if Context.HasExtension(['.playcable']) and not TIntvPlayCable.IsImage(Data) then
        raise ECoreInvalidMedia.Create('Invalid PlayCable signature');
      if not TIntvPlayCable.IsImage(Data) and not TIntvCartridge.HasContainerHeader(Data) then
        Mapping := ReadMapping(Context);
      Result := TIntvCoreAdapter.Create(Data, Context.EffectiveStorage, Context.RomName, Mapping);
    end, False, IntvPlatformId, '', IntvCartSizeLimit);
end;

class function TIntvPlatform.Header(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  if not Context.HasExtension(['.int', '.itv', '.rom', '.bin', '.cc3', '.luigi', '.playcable', '.kiosk']) then
    Exit;
  if (Context.Stream.Size <= IntvCartSizeLimit) and
    (TIntvPlayCable.IsImage(Context.Prefix(4)) or TIntvCartridge.HasContainerHeader(Context.Prefix(53))) then
    Result := CreateMatch(Context);
end;

class function TIntvPlatform.ExtensionHint(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  if (Context.Stream.Size > IntvCartSizeLimit) or
    MatchText(ExtractFileName(Context.SourceName), FirmwareNames) then
    Exit;
  if Context.HasExtension(['.int', '.itv', '.cc3', '.luigi', '.playcable', '.kiosk']) then
    Exit(CreateMatch(Context));
  var Name := ('/' + Context.RomName + ' ' + Context.SourceName).ToLower.Replace('\', '/');
  if Context.HasExtension(['.rom', '.bin']) and ((Context.SelectedPlatform = IntvPlatformId) or
    Name.Contains('/intellivision/') or Name.Contains('/intv/')) and
    not TIntvCartridge.HasContainerHeader(Context.Prefix(53)) then
  begin
    Result := CreateMatch(Context);
    Result.Confidence := TCoreMatchConfidence.Hint;
  end;
end;

class procedure TIntvPlatform.LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
begin
  var Defaults: TIntvKeyMap;
  TIntvConfig.DefaultKeys(Defaults);
  for var Port := 0 to 1 do
    for var Button := Low(TEmulatorButton) to High(TEmulatorButton) do
      Keys[Port, Button] := Defaults[Port, Button];
end;

class procedure TIntvPlatform.LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.East);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.C), TGamepadButton.LeftShoulder);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Select), TGamepadButton.Select);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.X), TGamepadButton.West);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Y), TGamepadButton.North);
end;

class procedure TIntvPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HomeConsole, IntvPlatformId, 'Intellivision', 'Intellivision', 'Mattel',
    'Mattel Intellivision INTV', IntvPlatformId, ['intellivision', 'intv'],
    ['.int', '.itv', '.rom', '.bin', '.cc3', '.luigi', '.playcable', '.kiosk'], 'Intellivision', IntvPlatformId, 4, '', 115);
  TPlatformRegistry.RegisterAlias('intv', IntvPlatformId);
  var SnapshotPolicy := TSnapshotPolicy.Create(8);
  SnapshotPolicy.AcceptedVersions := [1, 2, 3, 4, 5, 6, 7, 8];
  RegisterSnapshotPolicy(IntvCoreId, SnapshotPolicy);

  var Registration := TEmulationCoreRegistration.Create(IntvCoreId, ['.int', '.itv', '.rom', '.bin', '.cc3', '.luigi', '.playcable', '.kiosk']);
  Registration.MaxArchiveImageSize := IntvCartSizeLimit;
  Registration.Add(TCoreLoadStage.Header, 95, Header);
  Registration.Add(TCoreLoadStage.OverrideHint, 10, ExtensionHint);
  RegisterEmulationCore(Registration);

  var Service := Default(TPlatformServices);
  SetLength(Service.FirmwareFiles, Length(FirmwareNames));
  for var Index := 0 to High(FirmwareNames) do
    Service.FirmwareFiles[Index] := FirmwareNames[Index];
  Service.TerminalInput :=
    function(const Core: IEmulationCore): TTerminalInputPolicy
    begin
      Result := Default(TTerminalInputPolicy);
      Result.AllKeys := True;
      Result.ExitKey := $1B;
    end;
  RegisterPlatformServices(IntvPlatformId, Service);

  RegisterSettingsProfile('Intellivision', TIntvSettings,
    'Standard, Intellivision II, Sears, TutorVision, ECS, Intellivoice and Keyboard Component firmware is built in. Optional firmware files override built-in images.');
  RegisterPlatformSettingsDevices(IntvPlatformId, TPlatformSettingsDevices);
  RegisterPlatformDeviceCallouts(IntvPlatformId, TPlatformDeviceCallouts);
  RegisterPlatformSettingsHandler(IntvPlatformId, TPlatformSettingsHandler);
  RegisterPlatformWindowLayout(IntvPlatformId, TPlatformWindowLayout);
  RegisterPlatformSessionHandler(IntvPlatformId, TPlatformSessionHandler);
  RegisterPlatformControlsHelp(IntvPlatformId, TIntvHelp);
  RegisterPlatformInputHandler(IntvPlatformId, TIntvInputHandler);
  RegisterPlatformGamepads(IntvPlatformId, TIntvGamepad, []);
  RegisterPlatformPresentation(IntvPlatformId, IntvPlatformId, ConsolePath);

  var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down,
      TEmulatorButton.Left, TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B,
      TEmulatorButton.C, TEmulatorButton.Start, TEmulatorButton.Select, TEmulatorButton.X, TEmulatorButton.Y]);
  Definition.PadDevicesOnly := False;
  Definition.AssignmentButtonOrder := TArray<TEmulatorButton>.Create(
    TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right,
    TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.C, TEmulatorButton.X,
    TEmulatorButton.Y, TEmulatorButton.Select, TEmulatorButton.Start);
  Definition.ButtonNames[TEmulatorButton.A] := 'Top';
  Definition.ButtonNames[TEmulatorButton.B] := 'Lower left';
  Definition.ButtonNames[TEmulatorButton.C] := 'Lower right';
  Definition.ButtonNames[TEmulatorButton.Start] := 'Enter';
  Definition.ButtonNames[TEmulatorButton.Select] := 'Clear';
  Definition.ButtonNames[TEmulatorButton.X] := '1';
  Definition.ButtonNames[TEmulatorButton.Y] := '2';
  Definition.LegacyPorts := 2;
  Definition.LegacySection := 'Keys';
  Definition.AfterLegacyBindings := LoadSharedLegacyBindings;
  Definition.UseSharedBindingRules := True;
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput(IntvPlatformId, Definition);
  FRegistered := True;
  RegisterPlatformAchievementMedia('intellivision', RAConsoleIntellivision, TPlatformRegistry.Require('intellivision').Extensions);
end;

end.

