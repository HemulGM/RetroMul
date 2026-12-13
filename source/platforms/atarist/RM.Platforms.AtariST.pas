unit RM.Platforms.AtariST;

interface

type
  TSTPlatform = class
  strict private
    class var
      FRegistered: Boolean;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  System.SysUtils, System.Classes, System.UITypes, System.StrUtils,
  Core.Emulation, Core.Snapshots, Core.EmulatorRegistry, Core.Platforms,
  Core.PlatformServices, Core.Archive.Container, Core.Platforms.AtariST.Adapter,
  Core.Input.Keyboard, RM.Settings.Platform, RM.Settings.Builder,
  RM.Settings.Catalog, RM.Settings.Devices, RM.Settings.Callouts,
  RM.Settings.Runtime, RM.Platforms.Presentation, RM.Keyboard, RM.Keyboard.Input,
  RM.Keyboard.Settings, RM.Keyboard.Window, RM.Keyboard.Session,
  RM.Input.Runtime, RM.Session.Runtime, RM.Window.Layout, RM.Gamepad.Factory,
  RM.Gamepad.Base, RM.VirtualController, RM.Input.Gamepads, RM.Input, FMXInput,
  RM.ControlsHelp.Content;

const
  STIcon =
 'M6.75,22 C6.35571575164795,21.9998798370361 6.02884817123413,21.6944885253906 ' +
    '6.0019736289978,21.3011207580566 C5.97509908676147,20.9077529907227 ' +
    '6.25739526748657,20.5607433319092 6.64799976348877,20.5069999694824 L6.75,20.5 ' +
    'L8.49899959564209,20.5 L8.49899959564209,18.0020008087158 L4.25,18.0020008087158 ' +
    'C3.06702256202698,18.0021457672119 2.0859682559967,17.0862045288086 ' +
    '2.00499987602234,15.9060010910034 L2,15.7519998550415 L2,5.25 C2,4.0667462348938 ' +
    '2.91606259346008,3.08580422401428 4.096275806427,3.00498104095459 L4.25,3 L19.7490005493164,3 ' +
    'C20.931978225708,2.99985527992249 21.9130306243896,3.91579699516296 ' +
    '21.9939994812012,5.0959997177124 L21.9989986419678,5.24999952316284 ' +
    'L21.9989986419678,15.7519989013672 C21.9989986419678,16.9352512359619 ' +
    '21.0829372406006,17.9161930084229 19.9027233123779,17.9970169067383 ' +
    'L19.7487239837646,18.0020160675049 L15.4987239837646,18.0020160675049 L15.4987239837646,20.5 ' +
    'L17.2497234344482,20.5 C17.6470279693604,20.4959621429443 17.9785404205322,20.8024749755859 ' +
    '18.0056037902832,21.1988773345947 C18.0326671600342,21.5952796936035 ' +
    '17.7458896636963,21.9440021514893 17.3517227172852,21.9939994812012 L17.25,22 Z ' +
    'M13.9980001449585,18.0020008087158 L9.9980001449585,18.0020008087158 L9.99900054931641,20.5 ' +
    'L13.9990005493164,20.5 Z M19.7479991912842,4.5 L4.25,4.5 C3.87521433830261,4.50001573562622 ' +
    '3.55797100067139,4.77669620513916 3.50699996948242,5.14799976348877 L3.5,5.25 ' +
    'L3.5,15.7519998550415 C3.5,16.1319999694824 3.78200006484985,16.4459991455078 ' +
    '4.14799976348877,16.4949989318848 L4.25,16.5019989013672 L19.7490005493164,16.5019989013672 ' +
    'C20.1237869262695,16.5019836425781 20.4410305023193,16.2253017425537 ' +
    '20.492000579834,15.8539991378784 L20.4990005493164,15.7519989013672 L20.4990005493164,5.25 ' +
    'C20.4990005493164,4.87524557113647 20.2223320007324,4.55799007415771 ' +
    '19.8510303497314,4.50700378417969 Z ';
  Extensions: array[0..2] of string = ('.st', '.msa', '.ipf');
  Buttons: TEmulatorButtons = [TEmulatorButton.Up, TEmulatorButton.Down,
      TEmulatorButton.Left, TEmulatorButton.Right, TEmulatorButton.A];

type
  TSTSettings = class(TSettingsPlatform)
    function HasConfiguration: Boolean; override;
    procedure Configuration(Context: TSettingsPageBuilder); override;
    procedure Peripherals(Context: TSettingsPageBuilder); override;
    function PortOptions(Port: Integer): TSettingsPortOptions; override;
  end;

  TSTKeyboard = class(TScreenKeyboard)
  protected
    function RowCount: Integer; override;
    procedure BuildLayout; override;
  end;

  TSTPad = class(TPlatformGamepad)
  protected
    procedure BuildLayout; override;
  end;

  TSTInput = class(TKeyboardInputHandler)
    class function KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy; override;
  end;

function TSTSettings.HasConfiguration: Boolean;
begin
  Result := True;
end;

procedure TSTSettings.Configuration(Context: TSettingsPageBuilder);
const
  Notice = 'Reopen the disk to apply these settings.';
begin
  Context.Heading('GroupSTMachine', 'System');
  Context.AddChoice('ChoiceSTModel', 'Computer model', Notice, 'Hardware', 'Model',
    SettingChoices(['Atari ST', 'Atari STE'], ['ST', 'STE']), 'ST', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddChoice('ChoiceSTRAM', 'ST RAM', Notice, 'Hardware', 'RamKiB',
    SettingChoices(['512 KiB', '1 MiB', '2 MiB', '4 MiB'], ['512', '1024', '2048', '4096']),
    '1024', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddBoolean('ToggleSTMono', 'Monochrome monitor', Notice, 'Hardware', 'Monochrome',
    False, True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.Heading('GroupSTFirmware', 'Firmware');
  Context.AddChoice('ChoiceSTFirmware', 'Firmware', Notice, 'Firmware', 'SizeKiB',
    SettingChoices(['Auto', 'EmuTOS 1.4 PAL (256 KiB)', 'EmuTOS 1.4 PAL (192 KiB)', 'EmuTOS 0.9.6 PAL (192 KiB)',
        'EmuTOS 1.4 NTSC (256 KiB)', 'EmuTOS 1.4 NTSC (192 KiB)', 'Atari TOS 1.04 UK (192 KiB)', 'Atari TOS 1.02 UK (192 KiB)'],
      ['auto', 'pal256', 'pal192', 'pal096', '256', '192', 'tos104uk', 'tos102uk']),
    'auto', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddPath('PathSTFirmware', 'TOS ROM', 'Leave empty to use the built-in firmware.',
    'Firmware', 'TOS', '', False, True).ApplyMode := TSettingsApplyMode.OnNextLoad;
end;

procedure TSTSettings.Peripherals(Context: TSettingsPageBuilder);
begin
  Context.Heading('GroupSTDrives', 'Disk drives');
  Context.AddBoolean('ToggleSTProtect', 'Write-protect floppy disk',
    'Disk changes are saved separately from the original image.',
    'Hardware', 'ReadOnly', False, True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddBoolean('ToggleSTWritableIPF', 'Allow sector writes to IPF disks',
    'Standard 512-byte sectors can be written when write protection is off.',
    'Hardware', 'WritableIPF', False, True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.Heading('GroupSTKeyboard', 'Keyboard');
  Context.AddBoolean('ToggleSTKeyboard', 'Keyboard', 'Send keyboard input to the emulated computer.',
    'Ports', 'KeyboardEnabled', True, True);
end;

function TSTSettings.PortOptions(Port: Integer): TSettingsPortOptions;
begin
  Result := inherited;
  Result.Labels := ['Joystick', 'None'];
  Result.Values := ['pad', 'none'];
end;

function TSTKeyboard.RowCount: Integer;
begin
  Result := 6;
end;

procedure TSTKeyboard.BuildLayout;
const
  Rows: array[0..3] of string = ('1234567890', 'QWERTYUIOP', 'ASDFGHJKL', 'ZXCVBNM');
begin
  AddKey(vkEscape, 'Esc', 0, 0, 1.3);
  for var I := 0 to 9 do
    AddKey(vkF1 + I, 'F' + IntToStr(I + 1), 0, 1.3 + I * 1.3, 1.3);
  AddKey(vkF11, 'Help', 0, 14.3, 0.9);
  AddKey(vkEnd, 'Undo', 0, 15.2, 0.8);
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
  AddKey(vkSpace, 'Space', 5, 2, 7);
  AddKey(vkLeft, '←', 5, 9, 1.75);
  AddKey(vkUp, '↑', 5, 10.75, 1.75);
  AddKey(vkDown, '↓', 5, 12.5, 1.75);
  AddKey(vkRight, '→', 5, 14.25, 1.75);
end;

procedure TSTPad.BuildLayout;
begin
  AddPad;
  AddButton(TEmulatorButton.A, 'A', TVirtualSide.Right, 126, 219, 64, 64);
end;

class function TSTInput.KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy;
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
  var Confidence := TCoreMatchConfidence.Hint;
  if SameText(ExtractFileExt(Name), '.ipf') then
  begin
    var Header := Context.Prefix(88);
    if (Length(Header) < 88) or not CompareMem(@Header[0], PAnsiChar(AnsiString('CAPS')), 4) or
      not CompareMem(@Header[12], PAnsiChar(AnsiString('INFO')), 4) then
      Exit;
    var Atari := False;
    for var I := 0 to 3 do
      if (Header[72 + 4 * I] = 0) and (Header[73 + 4 * I] = 0) and (Header[74 + 4 * I] = 0) and
        (Header[75 + 4 * I] = 2) then
        Atari := True;
    if not Atari then
      Exit;
    Confidence := TCoreMatchConfidence.Signature;
  end;
  if SameText(ExtractFileExt(Name), '.msa') then
  begin
    var Prefix := Context.Prefix(2);
    if (Length(Prefix) <> 2) or (Prefix[0] <> $0E) or (Prefix[1] <> $0F) then
      Exit;
    Confidence := TCoreMatchConfidence.Signature;
  end;
  var Archive: IArchiveContainer;
  if Context.Stream is TArchiveImageStream then
    Archive := TArchiveImageStream(Context.Stream).Container;
  Result := ImageMatch(Context, STCoreId,
    function(const Data: TBytes; Input: TStream): IEmulationCore
    begin
      Result := TSTAdapter.Create(Data, Name, Context.EffectiveStorage, Archive);
    end, False, STSystemId, '', STDiskLimit);
  Result.Confidence := Confidence;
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
    if Entry.IsDirectory or (Entry.Size > STDiskLimit) or not MatchText(ExtractFileExt(Entry.Name), Extensions) then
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
  var Storage := Context.EffectiveStorage;
  Result := TCoreMatch.Create(STCoreId,
    function: IEmulationCore
    begin
      Result := TSTAdapter.Create(Bytes, Name, Storage, Archive);
    end);
  Result.Format.SystemId := STSystemId;
end;

class procedure TSTPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Computer, STSystemId, 'Atari ST / STE', 'Atari ST', 'Atari',
    'Atari ST STE 520ST 1040STE', STSystemId, ['atarist', 'atariste'], Extensions, STSystemId, STSystemId, 1);
  TPlatformRegistry.RegisterAlias('atariste', STSystemId);
  var Core := TEmulationCoreRegistration.Create(STCoreId, Extensions);
  Core.MaxArchiveImageSize := STDiskLimit;
  Core.Add(TCoreLoadStage.Container, 10, RecognizeArchive);
  Core.Add(TCoreLoadStage.Image, 40, Recognize);
  RegisterEmulationCore(Core);
  var Policy := TSnapshotPolicy.Create(2, 32 * 1024 * 1024);
  Policy.AcceptedVersions := [1];
  RegisterSnapshotPolicy(STCoreId, Policy);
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
  RegisterPlatformServices(STSystemId, Services);
  RegisterPlatformPresentation(STSystemId, STSystemId, STIcon);
  RegisterSettingsPlatform(STSystemId, TSTSettings,
    'The computer starts from drive A. Use the disk menu to change disks.');
  RegisterPlatformKeyboard(STSystemId, TSTKeyboard);
  RegisterPlatformSessionHandler(STSystemId, TKeyboardSessionHandler);
  RegisterPlatformSettingsHandler(STSystemId, TKeyboardSettingsHandler);
  RegisterPlatformWindowLayout(STSystemId, TKeyboardWindowLayout);
  RegisterPlatformInputHandler(STSystemId, TSTInput);
  RegisterPlatformSettingsDevices(STSystemId, TPlatformSettingsDevices);
  RegisterPlatformDeviceCallouts(STSystemId, TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp(STSystemId, TPlatformControlsHelp);
  RegisterPlatformGamepads(STSystemId, TSTPad, []);
  var Def := TPlatformInputDefinition.Create(Buttons);
  Def.LoadGamepadPreset := PadPreset;
  Def.ButtonNames[TEmulatorButton.A] := 'Fire';
  RegisterPlatformInput(STSystemId, Def);
  FRegistered := True;
end;

end.

