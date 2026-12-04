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
    CPCExtensions, 'CPC', CPCPlatformId, 2);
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

