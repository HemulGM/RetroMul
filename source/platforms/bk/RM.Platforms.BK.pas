unit RM.Platforms.BK;

interface

type
  TBKPlatform = class
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  System.Classes, System.SysUtils, System.UITypes, FMXInput, RM.Input,
  Core.Emulation, Core.EmulatorRegistry, Core.Platforms, Core.PlatformServices,
  Core.Snapshots, BK.Media, Core.Platforms.BK.Adapter, RM.Settings.Platform,
  RM.Settings.Builder, RM.Settings.Catalog, RM.Settings.Runtime,
  RM.Settings.Callouts, RM.Settings.Devices, RM.Input.Runtime, RM.Input.Gamepads,
  RM.Keyboard, RM.Keyboard.Input, RM.Keyboard.Session, RM.Session.Runtime,
  RM.Platforms.Presentation, RM.Gamepad.Base, RM.Gamepad.Factory,
  RM.VirtualController, RM.Window.Layout, RM.ControlsHelp.Content, FMX.Types;

const
  BKIcon =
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
  TBKSettings = class(TSettingsPlatform)
  public
    function HasConfiguration: Boolean; override;
    procedure Configuration(Context: TSettingsPageBuilder); override;
    procedure Video(Context: TSettingsPageBuilder); override;
    procedure Peripherals(Context: TSettingsPageBuilder); override;
  end;

  TBKKeyboard = class(TScreenKeyboard)
  protected
    function RowCount: Integer; override;
    procedure BuildLayout; override;
  end;

  TBKInputHandler = class(TKeyboardInputHandler)
  public
    class function KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy; override;
  end;

  TBKGamepad = class(TPlatformGamepad)
  protected
    procedure BuildLayout; override;
  end;

  TBKHelp = class(TPlatformControlsHelp)
  public
    class function Info(const Context: TControlsHelpContext): TControlsHelpInfo; override;
  end;

function TBKSettings.HasConfiguration: Boolean;
begin
  Result := True;
end;

procedure TBKSettings.Configuration(Context: TSettingsPageBuilder);
begin
  Context.AddChoice('ChoiceBKModel', 'Computer model',
    'Applies to BIN programs. Reopen the program to switch models.',
    'Hardware', 'Model', SettingChoices(['БК-0010 (Фокал)', 'БК-0010-01 (Бейсик)', 'БК-0011М'],
      ['BK-0010', 'BK-0010-01', 'BK-0011M']), 'BK-0010-01', True)
    .ApplyMode := TSettingsApplyMode.OnNextLoad;
end;

procedure TBKSettings.Video(Context: TSettingsPageBuilder);
begin
  Context.AddBoolean('ToggleBKColor', 'Color display',
    'Use the 256-pixel color mode. Turn it off for the 512-pixel monochrome mode.',
    'Video', 'Color', False, True);
end;

procedure TBKSettings.Peripherals(Context: TSettingsPageBuilder);
begin
  Context.AddBoolean('ToggleBKKeyboard', 'Keyboard',
    'Send keyboard input to the emulated computer.',
    'Ports', 'KeyboardEnabled', True, True);
end;

function TBKKeyboard.RowCount: Integer;
begin
  Result := 6;
end;

procedure TBKKeyboard.BuildLayout;
const
  Rows: array[0..3] of string = ('1234567890', 'QWERTYUIOP', 'ASDFGHJKL', 'ZXCVBNM');
begin
  AddKey(vkEscape, 'СТОП', 0, 0, 3.2);
  AddKey(vkF1, 'РУС', 0, 3.2, 3.2);
  AddKey(vkF2, 'ЛАТ', 0, 6.4, 3.2);
  AddKey(vkF3, 'ПОВТ', 0, 9.6, 3.2);
  AddKey(vkF4, 'СБР', 0, 12.8, 3.2);
  for var Row := Low(Rows) to High(Rows) do
    for var Col := 1 to Length(Rows[Row]) do
      AddKey(Ord(Rows[Row][Col]), Rows[Row][Col], Row + 1, (Col - 1) * 1.2, 1.2);
  AddKey(vkMinus, '-', 1, 12, 1.2);
  AddKey(vkEqual, '=', 1, 13.2, 1.2);
  AddKey(vkBack, '⌫', 1, 14.4, 1.6);
  AddKey(vkLeftBracket, '[', 2, 12, 1.2);
  AddKey(vkRightBracket, ']', 2, 13.2, 1.2);
  AddKey(vkTab, 'Tab', 2, 14.4, 1.6);
  AddKey(vkSemicolon, ';', 3, 10.8, 1.2);
  AddKey(vkReturn, 'ВВОД', 3, 12, 4);
  AddKey(vkComma, ',', 4, 8.4, 1.2);
  AddKey(vkPeriod, '.', 4, 9.6, 1.2);
  AddKey(vkSlash, '/', 4, 10.8, 1.2);
  AddKey(vkShift, 'ВР', 4, 12, 2, True);
  AddKey(vkControl, 'АР2', 4, 14, 2, True);
  AddKey(vkSpace, 'ПРОБЕЛ', 5, 0, 8);
  AddKey(vkLeft, '←', 5, 8, 2);
  AddKey(vkUp, '↑', 5, 10, 2);
  AddKey(vkDown, '↓', 5, 12, 2);
  AddKey(vkRight, '→', 5, 14, 2);
end;

procedure TBKGamepad.BuildLayout;
begin
  AddPad;
  AddButton(TEmulatorButton.A, '1', TVirtualSide.Right, 126, 219, 64, 64);
  AddButton(TEmulatorButton.B, '2', TVirtualSide.Right, 44, 219, 64, 64);
end;

class function TBKInputHandler.KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy;
begin
  Result := inherited KeyPolicy(Context);
  Result.AllowSnapshotsWithKeyboard := True;
  Result.ControlKeys := [vkEscape, vkPause];
end;

class function TBKHelp.Info(const Context: TControlsHelpContext): TControlsHelpInfo;
begin
  Result := inherited;
  Result.ControllerTitle := 'Электроника БК';
  Result.Note := Translate('Esc or Pause sends STOP. F1 selects Russian, F2 selects Latin, and Ctrl acts as AR2.');
end;

function RecognizeBK(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Profile := Context.HasExtension(['.bk']);
  if Profile then
  begin
    if (Context.Stream.Size < 7) or (Context.Stream.Size > 64) then
      Exit;
  end
  else if not Context.HasExtension(['.bin']) or
    not TBKProgram.Recognize(Context.Prefix(4), Context.Stream.Size) then
    Exit;
  Result := ImageMatch(Context, BKCoreId,
    function(const Data: TBytes; Input: TStream): IEmulationCore
    begin
      Result := TBKCoreAdapter.Create(Data, Context.EffectiveStorage, Context.RomName, Profile);
    end, False, BKPlatformId, '', BKMaxBINSize);
end;

procedure LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.East);
end;

class procedure TBKPlatform.RegisterPlatform;
begin
  TPlatformRegistry.RegisterPlatform(BKPlatformId, 'Электроника БК', 'БК', 'Электроника',
    'Elektronika BK БК БК-0010 БК-0011М', BKPlatformId,
    ['bk', 'bk0010', 'bk0011m', 'Электроника БК'], ['.bin', '.bk'], 'BK', BKPlatformId, 1);
  var Registration := TEmulationCoreRegistration.Create(BKCoreId, ['.bin', '.bk']);
  Registration.MaxArchiveImageSize := BKMaxBINSize;
  Registration.Add(TCoreLoadStage.Header, 65, RecognizeBK);
  RegisterEmulationCore(Registration);
  RegisterSnapshotPolicy(BKCoreId, TSnapshotPolicy.Create(1, $30000));

  var Services := Default(TPlatformServices);
  for var Name in BKFirmwareNames do
    Services.FirmwareFiles := Services.FirmwareFiles + [Name];
  Services.TerminalInput :=
    function(const Core: IEmulationCore): TTerminalInputPolicy
    begin
      Result := Default(TTerminalInputPolicy);
      Result.AllKeys := True;
      Result.ExitKey := vkEscape;
    end;
  RegisterPlatformServices(BKPlatformId, Services);
  RegisterPlatformPresentation(BKPlatformId, BKPlatformId, BKIcon);
  RegisterSettingsProfile('BK', TBKSettings,
    'BK firmware is built in. Optional ROM files next to the program or in bios/bk override it.');
  RegisterPlatformKeyboard(BKPlatformId, TBKKeyboard);
  RegisterPlatformInputHandler(BKPlatformId, TBKInputHandler);
  RegisterPlatformSessionHandler(BKPlatformId, TKeyboardSessionHandler);
  RegisterPlatformControlsHelp(BKPlatformId, TBKHelp);
  RegisterPlatformSettingsDevices(BKPlatformId, TPlatformSettingsDevices);
  RegisterPlatformDeviceCallouts(BKPlatformId, TPlatformDeviceCallouts);
  RegisterPlatformSettingsHandler(BKPlatformId, TPlatformSettingsHandler);
  RegisterPlatformWindowLayout(BKPlatformId, TPlatformWindowLayout);
  RegisterPlatformGamepads(BKPlatformId, TBKGamepad, []);
  var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down,
      TEmulatorButton.Left, TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B]);
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput(BKPlatformId, Definition);
end;

end.

