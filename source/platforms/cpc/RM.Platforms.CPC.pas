unit RM.Platforms.CPC;

interface

type
  TCPCPlatform = class
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  System.Classes, System.SysUtils, System.UITypes, FMXInput, RM.Input,
  Core.Emulation, Core.EmulatorRegistry, Core.Platforms, Core.PlatformServices,
  Core.Snapshots, Core.Storage, CPC.Machine, Core.Platforms.CPC.Adapter,
  RA.Console, RM.Settings.Platform, RM.Settings.Builder, RM.Settings.Catalog,
  RM.Settings.Runtime, RM.Settings.Callouts, RM.Settings.Devices,
  RM.Input.Runtime, RM.Input.Gamepads, RM.Keyboard, RM.Keyboard.Input,
  RM.Keyboard.Session, RM.Session.Runtime, RM.Platforms.Presentation,
  RM.Gamepad.Base, RM.Gamepad.Factory, RM.VirtualController, RM.Window.Layout,
  RM.ControlsHelp.Content, FMX.Types;

const
  CPCIcon =
 'M3,0 L93,0 L96,52 L0,52 Z M8,6 L27,6 L27,10 L8,10 Z M43,6 L55,6 L55,10 L43,10 Z M6,15 L11,15 ' +
    'L11,19 L6,19 Z M13.5,15 L18.5,15 L18.5,19 L13.5,19 Z M21,15 L26,15 L26,19 L21,19 Z M28.5,15 ' +
    'L33.5,15 L33.5,19 L28.5,19 Z M36,15 L41,15 L41,19 L36,19 Z M43.5,15 L48.5,15 L48.5,19 L43.5,19 ' +
    'Z M51,15 L56,15 L56,19 L51,19 Z M7.6,21.5 L12.6,21.5 L12.6,25.5 L7.6,25.5 Z M15.1,21.5 L20.1,21.5 ' +
    'L20.1,25.5 L15.1,25.5 Z M22.6,21.5 L27.6,21.5 L27.6,25.5 L22.6,25.5 Z M30.1,21.5 L35.1,21.5 ' +
    'L35.1,25.5 L30.1,25.5 Z M37.6,21.5 L42.6,21.5 L42.6,25.5 L37.6,25.5 Z M45.1,21.5 L50.1,21.5 ' +
    'L50.1,25.5 L45.1,25.5 Z M52.6,21.5 L57.6,21.5 L57.6,25.5 L52.6,25.5 Z M6,28 L11,28 L11,32 L6,32 ' +
    'Z M13.5,28 L18.5,28 L18.5,32 L13.5,32 Z M21,28 L26,28 L26,32 L21,32 Z M28.5,28 L33.5,28 L33.5,32 ' +
    'L28.5,32 Z M36,28 L41,28 L41,32 L36,32 Z M43.5,28 L48.5,28 L48.5,32 L43.5,32 Z M51,28 L56,28 ' +
    'L56,32 L51,32 Z M15,38 L45,38 L45,44 L15,44 Z M63,6 L88,6 C89.1,6 90,6.9 90,8 L90,34 C90,35.1 ' +
    '89.1,36 88,36 L63,36 C61.9,36 61,35.1 61,34 L61,8 C61,6.9 61.9,6 63,6 Z M66,11 L85,11 C85.55,11 ' +
    '86,11.45 86,12 L86,30 C86,30.55 85.55,31 85,31 L66,31 C65.45,31 65,30.55 65,30 L65,12 C65,11.45 ' +
    '65.45,11 66,11 Z M70,17.6 C71.88,17.6 73.4,19.12 73.4,21 C73.4,22.88 71.88,24.4 70,24.4 C68.12,24.4 ' +
    '66.6,22.88 66.6,21 C66.6,19.12 68.12,17.6 70,17.6 Z M81,17.6 C82.88,17.6 84.4,19.12 84.4,21 ' +
    'C84.4,22.88 82.88,24.4 81,24.4 C79.12,24.4 77.6,22.88 77.6,21 C77.6,19.12 79.12,17.6 81,17.6 ' +
    'Z M61,40 L66,40 L66,46 L61,46 Z M69,40 L74,40 L74,46 L69,46 Z M77,40 L82,40 L82,46 L77,46 Z ' +
    'M85,40 L90,40 L90,46 L85,46 Z';

type
  TCPCSettings = class(TSettingsPlatform)
  public
    function HasConfiguration: Boolean; override;
    procedure Configuration(Context: TSettingsPageBuilder); override;
    procedure Peripherals(Context: TSettingsPageBuilder); override;
    function PortOptions(Port: Integer): TSettingsPortOptions; override;
  end;

  TCPCKeyboard = class(TScreenKeyboard)
  protected
    function RowCount: Integer; override;
    procedure BuildLayout; override;
    function KeyCaption(const Caption: string): string; override;
  end;

  TCPCInputHandler = class(TKeyboardInputHandler)
  public
    class function KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy; override;
  end;

  TCPCSessionHandler = class(TKeyboardSessionHandler)
  public
    class function ExclusiveInput(const Context: TSessionRuntimeContext): Boolean; override;
    class function VirtualToggleTargetsPeripheral(const Context: TSessionRuntimeContext): Boolean; override;
    class function ShowPauseShortcut(const Context: TSessionRuntimeContext): Boolean; override;
  end;

  TCPCGamepad = class(TPlatformGamepad)
  protected
    procedure BuildLayout; override;
  end;

  TCPCHelp = class(TPlatformControlsHelp)
  public
    class function Info(const Context: TControlsHelpContext): TControlsHelpInfo; override;
    class function StandardShortcutAvailable(const Context: TControlsHelpContext; const Id: string): Boolean; override;
    class function Shortcuts(const Context: TControlsHelpContext): TArray<TControlsHelpShortcut>; override;
  end;

function TCPCSettings.HasConfiguration: Boolean;
begin
  Result := True;
end;

procedure TCPCSettings.Configuration(Context: TSettingsPageBuilder);
const
  Reopen = 'Reopen the image to apply this setting.';
begin
  Context.Heading('GroupCPCSystem', 'System');
  Context.AddChoice('ChoiceCPCModel', 'Computer model', Reopen, 'Hardware', 'Model',
    SettingChoices(['CPC 464', 'CPC 664', 'CPC 6128'], ['CPC 464', 'CPC 664', 'CPC 6128']),
    'CPC 6128', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddChoice('ChoiceCPCMonitor', 'Monitor type', Reopen, 'Video', 'Monitor',
    SettingChoices(['Colour monitor', 'Green monitor', 'Greyscale monitor'], ['colour', 'green', 'grey']),
    'colour', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddBoolean('ToggleCPCAutoRun', 'Automatically start CPC media',
    'Type a BASIC command when a disk or tape is opened. Reopen the image to apply.',
    'Hardware', 'AutoRun', True, True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddBoolean('ToggleCPCDiskWriteProtected', 'Write-protect floppy disk',
    'Block writes to the mounted floppy disk. Reopen the disk to apply.',
    'Hardware', 'DiskWriteProtected', False, True).ApplyMode := TSettingsApplyMode.OnNextLoad;
end;

procedure TCPCSettings.Peripherals(Context: TSettingsPageBuilder);
begin
  Context.Heading('GroupCPCKeyboard', 'Keyboard');
  Context.AddBoolean('ToggleCPCKeyboard', 'Keyboard',
    'Send keyboard input to the emulated computer.',
    'Ports', 'KeyboardEnabled', True, True);
end;

function TCPCSettings.PortOptions(Port: Integer): TSettingsPortOptions;
begin
  Result := inherited;
  if Port = 0 then
    Result.Caption := 'Joystick port 1'
  else
    Result.Caption := 'Joystick port 2';
  Result.Description := 'Connect a joystick to the emulated computer.';
  Result.Labels := ['Joystick', 'None'];
end;

function TCPCKeyboard.RowCount: Integer;
begin
  Result := 6;
end;

procedure TCPCKeyboard.BuildLayout;
const
  Rows: array[0..3] of string = ('1234567890', 'QWERTYUIOP', 'ASDFGHJKL', 'ZXCVBNM');
begin
  AddKey(vkEscape, 'Esc', 0, 0, 1.4);
  for var Index := 0 to 9 do
    AddKey(vkF1 + Index, 'f' + IntToStr((Index + 1) mod 10), 0, 1.4 + Index * 1.1, 1.1);
  AddKey(vkScroll, 'Tape play/stop', 0, 12.4, 3.6);
  for var Row := Low(Rows) to High(Rows) do
    for var Col := 1 to Length(Rows[Row]) do
      AddKey(Ord(Rows[Row][Col]), Rows[Row][Col], Row + 1, (Col - 1) * 1.05, 1.05);
  AddKey(vkMinus, '-', 1, 10.5, 1.05);
  AddKey(vkEqual, '^', 1, 11.55, 1.05);
  AddKey(vkBack, 'DEL', 1, 12.6, 1.7);
  AddKey(vkDelete, 'CLR', 1, 14.3, 1.7);
  AddKey(vkLeftBracket, '@', 2, 10.5, 1.05);
  AddKey(vkRightBracket, '[', 2, 11.55, 1.05);
  AddKey(vkBackslash, '\', 2, 12.6, 1.05);
  AddKey(vkQuote, ':', 2, 13.65, 1.05);
  AddKey(vkTab, 'Tab', 2, 14.7, 1.3);
  AddKey(vkSemicolon, ';', 3, 9.45, 1.05);
  AddKey(vkF11, ']', 3, 10.5, 1.05);
  AddKey(CPCCapsLock, 'Caps Lock', 3, 11.55, 2.45);
  AddKey(vkReturn, 'Return', 3, 14, 2);
  AddKey(vkComma, ',', 4, 7.35, 1.05);
  AddKey(vkPeriod, '.', 4, 8.4, 1.05);
  AddKey(vkSlash, '/', 4, 9.45, 1.05);
  AddKey(vkShift, 'Shift', 4, 10.5, 2.7, True);
  AddKey(vkControl, 'Ctrl', 4, 13.2, 2.8, True);
  AddKey(vkF12, 'Enter', 5, 0, 2);
  AddKey(vkInsert, 'Copy', 5, 2, 1.5);
  AddKey(vkSpace, 'Space', 5, 3.5, 4.5);
  AddKey(vkLeft, '←', 5, 8, 2);
  AddKey(vkUp, '↑', 5, 10, 2);
  AddKey(vkDown, '↓', 5, 12, 2);
  AddKey(vkRight, '→', 5, 14, 2);
end;

function TCPCKeyboard.KeyCaption(const Caption: string): string;
begin
  Result := Translate(Caption);
end;

class function TCPCSessionHandler.ExclusiveInput(const Context: TSessionRuntimeContext): Boolean;
begin
  Result := inherited ExclusiveInput(Context) and not Context.Host.Activity.HideVirtualPeripheral;
end;

class function TCPCSessionHandler.VirtualToggleTargetsPeripheral(const Context: TSessionRuntimeContext): Boolean;
begin
  Result := inherited ExclusiveInput(Context);
end;

class function TCPCSessionHandler.ShowPauseShortcut(const Context: TSessionRuntimeContext): Boolean;
begin
  Result := not Context.Host.Input.Ports.KeyboardEnabled;
end;

procedure TCPCGamepad.BuildLayout;
begin
  AddPad;
  AddButton(TEmulatorButton.A, 'Fire 1', TVirtualSide.Right, 126, 219, 64, 64);
  AddButton(TEmulatorButton.B, 'Fire 2', TVirtualSide.Right, 49, 255, 64, 64);
end;

class function TCPCInputHandler.KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy;
begin
  Result := inherited KeyPolicy(Context);
  Result.AllowSnapshotsWithKeyboard := False;
  Result.GuestF1 := True;
  Result.ControlKeys := [vkEscape, vkScroll];
end;

class function TCPCHelp.Info(const Context: TControlsHelpContext): TControlsHelpInfo;
begin
  Result := inherited;
  Result.ControllerTitle := Translate('Amstrad CPC');
  Result.Note := Translate('Scroll Lock toggles cassette playback.');
end;

class function TCPCHelp.StandardShortcutAvailable(const Context: TControlsHelpContext; const Id: string): Boolean;
begin
  if Context.KeyboardPeripheral then
  begin
    if Id = 'help' then
      Exit(False);
  end;
  Result := inherited StandardShortcutAvailable(Context, Id);
end;

class function TCPCHelp.Shortcuts(const Context: TControlsHelpContext): TArray<TControlsHelpShortcut>;
begin
  Result := inherited Shortcuts(Context);
  if Context.KeyboardPeripheral then
    Result := Result + [TControlsHelpShortcut.Create('cpc-help', 'Show controls help', 'Ctrl+F1')];
end;

function RecognizeCPC(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  if not Context.HasExtension(CPCExtensions) then
    Exit;
  var Kind: TCPCMediaKind;
  if not CPCMediaKind(ExtractFileExt(Context.SourceName), Context.Prefix(16), Kind) then
    Exit;
  Result := ImageMatch(Context, CPCCoreId,
    function(const Data: TBytes; Input: TStream): IEmulationCore
    begin
      try
        Result := TCPCCoreAdapter.Create(Data, Context.EffectiveStorage, Context.RomName, Kind);
      except
        on E: EReadError do
          raise ECoreInvalidMedia.Create(Translate(E.Message));
      end;
    end, False, CPCPlatformId, '', CPCMaxMediaSize);
end;

procedure LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.East);
end;

class procedure TCPCPlatform.RegisterPlatform;
begin
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Computer, CPCPlatformId, 'Amstrad CPC', 'CPC', 'Amstrad',
    'Amstrad CPC 464 664 6128', CPCPlatformId, ['cpc', 'amstradcpc', 'amstrad cpc'],
    CPCExtensions, 'CPC', CPCPlatformId, 2, '', 65);
  var Registration := TEmulationCoreRegistration.Create(CPCCoreId, CPCExtensions);
  Registration.MaxArchiveImageSize := CPCMaxMediaSize;
  Registration.Add(TCoreLoadStage.Header, 70, RecognizeCPC);
  RegisterEmulationCore(Registration);
  TPlatformRegistry.RegisterAlias('amstradcpc', CPCPlatformId);
  RegisterSnapshotPolicy(CPCCoreId, TSnapshotPolicy.Create(1, $1800000));

  var Services := Default(TPlatformServices);
  Services.FirmwareFiles := [CPCDiskFirmware];
  for var Name in CPCFirmwareNames do
    Services.FirmwareFiles := Services.FirmwareFiles + [Name];
  Services.TerminalInput :=
    function(const Core: IEmulationCore): TTerminalInputPolicy
    begin
      Result := Default(TTerminalInputPolicy);
      Result.AllKeys := True;
      Result.ExitKey := vkEscape;
    end;
  RegisterPlatformServices(CPCPlatformId, Services);
  RegisterPlatformAchievementMedia(CPCPlatformId, RAConsoleAmstradPC, ['.dsk']);
  RegisterPlatformPresentation(CPCPlatformId, CPCPlatformId, CPCIcon);
  RegisterSettingsProfile('CPC', TCPCSettings,
    'CPC firmware is built in. ROMs in bios/cpc override it.');
  RegisterPlatformKeyboard(CPCPlatformId, TCPCKeyboard);
  RegisterPlatformInputHandler(CPCPlatformId, TCPCInputHandler);
  RegisterPlatformSessionHandler(CPCPlatformId, TCPCSessionHandler);
  RegisterPlatformControlsHelp(CPCPlatformId, TCPCHelp);
  RegisterPlatformSettingsDevices(CPCPlatformId, TPlatformSettingsDevices);
  RegisterPlatformDeviceCallouts(CPCPlatformId, TPlatformDeviceCallouts);
  RegisterPlatformSettingsHandler(CPCPlatformId, TPlatformSettingsHandler);
  RegisterPlatformWindowLayout(CPCPlatformId, TPlatformWindowLayout);
  RegisterPlatformGamepads(CPCPlatformId, TCPCGamepad, []);
  var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down,
      TEmulatorButton.Left, TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B]);
  Definition.ButtonNames[TEmulatorButton.A] := 'Fire 1';
  Definition.ButtonNames[TEmulatorButton.B] := 'Fire 2';
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput(CPCPlatformId, Definition);
end;

end.

