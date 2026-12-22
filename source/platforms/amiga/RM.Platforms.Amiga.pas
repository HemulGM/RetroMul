unit RM.Platforms.Amiga;

interface

type
  TAmigaPlatform = class
  strict private
    class var
      FRegistered: Boolean;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  System.SysUtils, System.Classes, System.UITypes, System.StrUtils,
  Core.Emulation, Core.Snapshots, Core.EmulatorRegistry, Core.IPF,
  Core.Platforms, Core.PlatformServices, Core.Archive.Container,
  Core.Platforms.Amiga.Adapter, Core.Input.Keyboard, RM.Settings.Platform,
  RM.Settings.Builder, RM.Settings.Catalog, RM.Settings.Devices,
  RM.Settings.Callouts, RM.Settings.Runtime, RM.Platforms.Presentation,
  RM.Keyboard, RM.Keyboard.Input, RM.Keyboard.Settings, RM.Keyboard.Window,
  RM.Keyboard.Session, RM.Input.Runtime, RM.Session.Runtime, RM.Window.Layout,
  RM.Gamepad.Factory, RM.Gamepad.Base, RM.VirtualController, RM.Input.Gamepads,
  RM.Input, FMXInput, RM.ControlsHelp.Content, Amiga.Disk, Amiga.Gayle;

const
  AmigaIcon = 'M0,60 L28,2 L42,2 L70,60 L54,60 L35,20 L16,60 Z M27,52 L35,34 L43,52 Z';
  Extensions: array[0..2] of string = ('.adf', '.ipf', '.hdf');
  MaxHardDisk = 256 * 1024 * 1024;
  Buttons: TEmulatorButtons = [TEmulatorButton.Up, TEmulatorButton.Down,
      TEmulatorButton.Left, TEmulatorButton.Right, TEmulatorButton.A];

type
  TAmigaSettings = class(TSettingsPlatform)
    function HasConfiguration: Boolean; override;
    procedure Configuration(Context: TSettingsPageBuilder); override;
    procedure Peripherals(Context: TSettingsPageBuilder); override;
    function PortOptions(Port: Integer): TSettingsPortOptions; override;
  end;

  TAmigaKeyboard = class(TScreenKeyboard)
  protected
    function RowCount: Integer; override;
    procedure BuildLayout; override;
  end;

  TAmigaPad = class(TPlatformGamepad)
  protected
    procedure BuildLayout; override;
  end;

  TAmigaInput = class(TKeyboardInputHandler)
    class function KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy; override;
  end;

function TAmigaSettings.HasConfiguration: Boolean;
begin
  Result := True;
end;

procedure TAmigaSettings.Configuration(Context: TSettingsPageBuilder);
const
  Notice = 'Reopen the disk to apply these settings.';
begin
  Context.Heading('GroupAmigaMachine', 'System');
  Context.AddChoice('ChoiceAmigaModel', 'Model', Notice, 'Hardware', 'Model',
    SettingChoices(['Automatic', 'A500 · OCS · 512 KiB Chip RAM', 'A500+ · ECS · 1 MiB Chip RAM', 'A600 · ECS · 1 MiB Chip RAM', 'A1200 · AGA · 2 MiB Chip RAM',
        'A500 · Kickstart 1.2', 'A1200 · Kickstart 3.0', 'A600 · Kickstart 1.3'], ['Auto', 'A500', 'A500+', 'A600', 'A1200', 'A500-1.2', 'A1200-3.0', 'A600-1.3']), 'Auto', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddChoice('ChoiceAmigaRegion', 'Region', Notice, 'Hardware', 'Region',
    SettingChoices(['Automatic', 'PAL', 'NTSC'], ['Auto', 'PAL', 'NTSC']), 'Auto', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddChoice('ChoiceAmigaSlow', 'Slow RAM (A500)', Notice, 'Hardware', 'SlowKiB',
    SettingChoices(['None', '512 KiB'], ['0', '512']), '512', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddChoice('ChoiceAmigaFast', 'Fast RAM', Notice, 'Hardware', 'FastKiB',
    SettingChoices(['None', '2 MiB', '4 MiB'], ['0', '2048', '4096']), '0', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddBoolean('ToggleAmigaHLE', 'Kickstart HLE (experimental)',
    'Use the internal floppy bootstrap instead of a ROM. Limited AmigaDOS support.',
    'Firmware', 'HLE', False, True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddPath('PathAmigaFirmware', 'Kickstart ROM', 'Original ROM or 1 MiB AROS (extension first). Leave empty for built-in BIOS.',
    'Firmware', 'Kickstart', '', False, True).ApplyMode := TSettingsApplyMode.OnNextLoad;
end;

procedure TAmigaSettings.Peripherals(Context: TSettingsPageBuilder);
begin
  Context.Heading('GroupAmigaDrives', 'DF0:');
  Context.AddBoolean('ToggleAmigaProtect', 'Write-protect standard ADF disks',
    'Disk changes are saved separately from the original image.',
    'Hardware', 'ReadOnly', True, True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.Heading('GroupAmigaKeyboard', 'Keyboard');
  Context.AddBoolean('ToggleAmigaKeyboard', 'Keyboard', 'Send keyboard input to the emulated computer.',
    'Ports', 'KeyboardEnabled', True, True);
end;

function TAmigaSettings.PortOptions(Port: Integer): TSettingsPortOptions;
begin
  Result := inherited;
  Result.Labels := ['Joystick', 'None'];
  Result.Values := ['pad', 'none'];
end;

function TAmigaKeyboard.RowCount: Integer;
begin
  Result := 6;
end;

procedure TAmigaKeyboard.BuildLayout;
const
  Rows: array[0..3] of string = ('1234567890', 'QWERTYUIOP', 'ASDFGHJKL', 'ZXCVBNM');
begin
  AddKey(vkEscape, 'Esc', 0, 0, 1.3);
  for var I := 0 to 9 do
    AddKey(vkF1 + I, 'F' + IntToStr(I + 1), 0, 1.3 + I * 1.3, 1.3);
  AddKey(vkF11, 'Help', 0, 14.3, 1.7);
  for var Row := 0 to High(Rows) do
    for var Col := 1 to Length(Rows[Row]) do
      AddKey(Ord(Rows[Row][Col]), Rows[Row][Col], Row + 1, (Col - 1) * 1.2, 1.2);
  AddKey(vkMinus, '-', 1, 12, 1);
  AddKey(vkEqual, '=', 1, 13, 1);
  AddKey(vkBack, '⌫', 1, 14, 2);
  AddKey(vkLeftBracket, '[', 2, 12, 1);
  AddKey(vkRightBracket, ']', 2, 13, 1);
  AddKey(vkTab, 'Tab', 2, 14, 2);
  AddKey(vkSemicolon, ';', 3, 11, 1);
  AddKey(vkQuote, '''', 3, 12, 1);
  AddKey(vkReturn, 'Return', 3, 13, 3);
  AddKey(vkComma, ',', 4, 8.4, 1.2);
  AddKey(vkPeriod, '.', 4, 9.6, 1.2);
  AddKey(vkSlash, '/', 4, 10.8, 1.2);
  AddKey(vkShift, 'Shift', 4, 12, 2, True);
  AddKey(vkControl, 'Ctrl', 4, 14, 2, True);
  AddKey(vkMenu, 'Alt', 5, 0, 2, True);
  AddKey(vkSpace, 'Space', 5, 2, 5.5);
  AddKey(vkMultiply, '*', 5, 7.5, 1.5);
  AddKey(vkLeft, '←', 5, 9, 1.75);
  AddKey(vkUp, '↑', 5, 10.75, 1.75);
  AddKey(vkDown, '↓', 5, 12.5, 1.75);
  AddKey(vkRight, '→', 5, 14.25, 1.75);
end;

procedure TAmigaPad.BuildLayout;
begin
  AddPad;
  AddButton(TEmulatorButton.A, 'A', TVirtualSide.Right, 126, 219, 64, 64);
end;

class function TAmigaInput.KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy;
begin
  Result := inherited KeyPolicy(Context);
  Result.AllowSnapshotsWithKeyboard := True;
  if Result.KeyboardActive then
    Result.ControlKeys := [vkF1..vkF11];
end;

procedure PadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.South);
end;

function Recognize(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  if not Context.HasExtension(Extensions) then
    Exit;
  var Name := Context.SourceName;
  if SameText(ExtractFileExt(Name), '.hdf') then
  begin
    if Context.ArchiveEntry or (Context.Stream.Size > MaxHardDisk) or (Context.Stream.Size mod 512 <> 0) or
      not HasRDB(Context.Prefix(8192)) then
      Exit;
    var Storage := Context.EffectiveStorage;
    Result := ImageMatch(Context, AmigaCoreId,
      function(const Data: TBytes; Input: TStream): IEmulationCore
      begin
        Result := TAmigaAdapter.Create(Data, Name, Storage, nil);
      end, False, AmigaSystemId, '', MaxHardDisk);
    Result.Confidence := TCoreMatchConfidence.Signature;
    Exit;
  end;
  if not AmigaMedia(Name, Context.Stream.Size) then
    Exit;
  var Extended := SameText(ExtractFileExt(Name), '.adf') and Context.Signature(0, 'UAE-1ADF');
  if SameText(ExtractFileExt(Name), '.adf') and (Context.Stream.Size <> ADFSize) and not Extended then
    Exit;
  var IPF := SameText(ExtractFileExt(Name), '.ipf');
  if IPF and not MatchesIPF(Context, Context.Prefix(88), AmigaSystemId) then
    Exit;
  var Archive: IArchiveContainer;
  if Context.Stream is TArchiveImageStream then
    Archive := TArchiveImageStream(Context.Stream).Container;
  Result := ImageMatch(Context, AmigaCoreId,
    function(const Data: TBytes; Input: TStream): IEmulationCore
    begin
      Result := TAmigaAdapter.Create(Data, Name, Context.EffectiveStorage, Archive);
    end, False, AmigaSystemId, '', AmigaDiskLimit);
  if IPF or Extended then
    Result.Confidence := TCoreMatchConfidence.Signature
  else
    Result.Confidence := TCoreMatchConfidence.Hint;
end;

function BootPriority(const Name: string): Integer;
begin
  var Lower := Name.ToLower;
  if Lower.Contains('(boot disk') or Lower.Contains('(startup disk') or
    Lower.Contains('(program disk') then
    Exit(3);
  if Lower.Contains('(disk a') or Lower.Contains('(disk 1') or Lower.Contains('(reel 1') then
    Exit(2);
  if Lower.Contains(' disk') or Lower.Contains('(disk ') then
    Exit(0);
  Result := 1;
end;

function RecognizeArchive(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Archive := Context.Archive;
  if Archive = nil then
    Exit;
  var Best := -1;
  for var I := 0 to Archive.Count - 1 do
  begin
    var Entry := Archive.Entries[I];
    if Entry.IsDirectory or not AmigaMedia(Entry.Name, Entry.Size) then
      Continue;
    if (Best < 0) or (BootPriority(Entry.Name) > BootPriority(Archive.Entries[Best].Name)) or
      ((BootPriority(Entry.Name) = BootPriority(Archive.Entries[Best].Name)) and
      (CompareText(Entry.Name, Archive.Entries[Best].Name) < 0)) then
      Best := I;
  end;
  if Best < 0 then
    Exit;
  var Name := Archive.Entries[Best].Name;
  var Bytes: TBytes;
  Archive.Read(Best, Bytes);
  if SameText(ExtractFileExt(Name), '.ipf') then
  begin
    if not MatchesIPF(Context, Bytes, AmigaSystemId) then
      Exit;
  end
  else
  begin
    var Input := TArchiveImageStream.Create(Bytes, Archive, Name);
    try
      var Probe := TCoreLoadContext.Create(Input, Context.Storage, Context.RomName, Name, True);
      try
        var Match := Recognize(Probe);
        if Match = nil then
          Exit;
        Match.Free;
      finally
        Probe.Free;
      end;
    finally
      Input.Free;
    end;
  end;
  var ArchiveName := Context.RomName;
  var Storage := Context.EffectiveStorage;
  Result := TCoreMatch.Create(AmigaCoreId,
    function: IEmulationCore
    begin
      Result := TAmigaAdapter.Create(Bytes, Name, Storage, Archive, ArchiveName);
    end);
  Result.Format.SystemId := AmigaSystemId;
end;

class procedure TAmigaPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Computer, AmigaSystemId, 'Commodore Amiga', 'Amiga', 'Commodore',
    'Amiga A500 A500+ A600 A1200 OCS ECS AGA', AmigaSystemId, ['amiga', 'amiga500', 'amigaocs', 'amigaecs', 'amiga600', 'amiga1200', 'amigaaga'], Extensions, AmigaSystemId, AmigaSystemId, 1, '', 64);
  TPlatformRegistry.RegisterAlias('amiga500', AmigaSystemId);
  TPlatformRegistry.RegisterAlias('amigaocs', AmigaSystemId);
  TPlatformRegistry.RegisterAlias('amigaecs', AmigaSystemId);
  TPlatformRegistry.RegisterAlias('amiga600', AmigaSystemId);
  TPlatformRegistry.RegisterAlias('amiga1200', AmigaSystemId);
  TPlatformRegistry.RegisterAlias('amigaaga', AmigaSystemId);
  var Core := TEmulationCoreRegistration.Create(AmigaCoreId, Extensions);
  Core.MaxArchiveImageSize := AmigaDiskLimit;
  Core.Add(TCoreLoadStage.Container, 10, RecognizeArchive);
  Core.Add(TCoreLoadStage.Image, 40, Recognize);
  RegisterEmulationCore(Core);
  var Policy := TSnapshotPolicy.Create(1, 32 * 1024 * 1024);
  RegisterSnapshotPolicy(AmigaCoreId, Policy);
  var Services := Default(TPlatformServices);
  Services.TerminalInput :=
    function(const Emulation: IEmulationCore): TTerminalInputPolicy
    var
      Keyboard: IEmulationKeyboard;
    begin
      Result := Default(TTerminalInputPolicy);
      Result.AllKeys := Supports(Emulation, IEmulationKeyboard, Keyboard) and Keyboard.HasKeyboard;
      Result.ExitKey := vkF12;
    end;
  RegisterPlatformServices(AmigaSystemId, Services);
  RegisterPlatformPresentation(AmigaSystemId, AmigaSystemId, AmigaIcon);
  RegisterSettingsPlatform(AmigaSystemId, TAmigaSettings,
    'Use the disk menu for DF0. A600 HD and A1200 can boot RDB hard disks up to 256 MiB. F7 rewinds and F10 speeds up.');
  RegisterPlatformKeyboard(AmigaSystemId, TAmigaKeyboard);
  RegisterPlatformSessionHandler(AmigaSystemId, TKeyboardSessionHandler);
  RegisterPlatformSettingsHandler(AmigaSystemId, TKeyboardSettingsHandler);
  RegisterPlatformWindowLayout(AmigaSystemId, TKeyboardWindowLayout);
  RegisterPlatformInputHandler(AmigaSystemId, TAmigaInput);
  RegisterPlatformSettingsDevices(AmigaSystemId, TPlatformSettingsDevices);
  RegisterPlatformDeviceCallouts(AmigaSystemId, TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp(AmigaSystemId, TPlatformControlsHelp);
  RegisterPlatformGamepads(AmigaSystemId, TAmigaPad, []);
  var Def := TPlatformInputDefinition.Create(Buttons);
  Def.LoadGamepadPreset := PadPreset;
  Def.ButtonNames[TEmulatorButton.A] := 'Fire';
  RegisterPlatformInput(AmigaSystemId, Def);
  FRegistered := True;
end;

end.

