unit RM.Platforms.BK;

interface

type
  TBKPlatform = class
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  System.Classes, System.SysUtils, System.UITypes, System.StrUtils, FMXInput,
  RM.Input, Core.Emulation, Core.EmulatorRegistry, Core.Platforms,
  Core.PlatformServices, Core.Snapshots, Core.Storage, Core.Archive.Container,
  BK.Media, BK.Floppy, Core.Platforms.BK.Adapter, RM.Settings.Platform,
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
    function PortOptions(Port: Integer): TSettingsPortOptions; override;
  end;

  TBKKeyboard = class(TScreenKeyboard)
  protected
    function RowCount: Integer; override;
    procedure BuildLayout; override;
    function KeyCaption(const Caption: string): string; override;
  end;

  TBKInputHandler = class(TKeyboardInputHandler)
  public
    class function KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy; override;
  end;

  TBKSessionHandler = class(TKeyboardSessionHandler)
  public
    class function ExclusiveInput(const Context: TSessionRuntimeContext): Boolean; override;
    class function VirtualToggleTargetsPeripheral(const Context: TSessionRuntimeContext): Boolean; override;
    class function ShowPauseShortcut(const Context: TSessionRuntimeContext): Boolean; override;
  end;

  TBKGamepad = class(TPlatformGamepad)
  protected
    procedure BuildLayout; override;
  end;

  TBKHelp = class(TPlatformControlsHelp)
  public
    class function Info(const Context: TControlsHelpContext): TControlsHelpInfo; override;
    class function StandardShortcutAvailable(const Context: TControlsHelpContext; const Id: string): Boolean; override;
    class function Shortcuts(const Context: TControlsHelpContext): TArray<TControlsHelpShortcut>; override;
  end;

function TBKSettings.HasConfiguration: Boolean;
begin
  Result := True;
end;

procedure TBKSettings.Configuration(Context: TSettingsPageBuilder);
begin
  Context.Heading('GroupBKSystem', 'System');
  Context.AddChoice('ChoiceBKModel', 'Computer model',
    'Applies to BIN programs. Reopen the program to switch models.',
    'Hardware', 'Model', SettingChoices(['BK-0010 (FOCAL)', 'BK-0010-01 (BASIC)', 'BK-0011M'],
      ['BK-0010', 'BK-0010-01', 'BK-0011M']), 'BK-0010-01', True)
    .ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddChoice('ChoiceBKDiskModel', 'Floppy computer model',
    'Reopen the disk to switch models.',
    'Hardware', 'DiskModel', SettingChoices(['BK-0011M', 'BK-0010-01'],
      ['BK-0011M', 'BK-0010-01']), 'BK-0011M', True)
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
  Context.Heading('GroupBKKeyboard', 'Keyboard');
  Context.AddBoolean('ToggleBKKeyboard', 'Keyboard',
    'Send keyboard input to the emulated computer.',
    'Ports', 'KeyboardEnabled', True, True);
  Context.Heading('GroupBKDiskDrives', 'Disk drives');
  Context.AddBoolean('ToggleBKFloppyWriteProtect', 'Write-protect floppy disk',
    'Block writes to the mounted floppy disk. Reopen the disk to apply.',
    'Hardware', 'DiskWriteProtected', False, True)
    .ApplyMode := TSettingsApplyMode.OnNextLoad;
end;

function TBKSettings.PortOptions(Port: Integer): TSettingsPortOptions;
begin
  Result := inherited;
  Result.Caption := 'BK joystick';
  Result.Description := 'Connect a joystick to the BK parallel port.';
  Result.Labels := ['Joystick', 'None'];
end;

function TBKKeyboard.RowCount: Integer;
begin
  Result := 6;
end;

procedure TBKKeyboard.BuildLayout;
const
  Rows: array[0..3] of string = ('1234567890', 'QWERTYUIOP', 'ASDFGHJKL', 'ZXCVBNM');
begin
  AddKey(vkEscape, 'Stop', 0, 0, 3.2);
  AddKey(vkF1, 'RUS', 0, 3.2, 3.2);
  AddKey(vkF2, 'LAT', 0, 6.4, 3.2);
  AddKey(vkF3, 'Repeat', 0, 9.6, 3.2);
  AddKey(vkF4, 'Clear', 0, 12.8, 3.2);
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
  AddKey(vkReturn, 'Enter', 3, 12, 4);
  AddKey(vkComma, ',', 4, 8.4, 1.2);
  AddKey(vkPeriod, '.', 4, 9.6, 1.2);
  AddKey(vkSlash, '/', 4, 10.8, 1.2);
  AddKey(vkShift, 'Shift', 4, 12, 2, True);
  AddKey(vkControl, 'AR2', 4, 14, 2, True);
  AddKey(vkSpace, 'Space', 5, 0, 8);
  AddKey(vkLeft, '←', 5, 8, 2);
  AddKey(vkUp, '↑', 5, 10, 2);
  AddKey(vkDown, '↓', 5, 12, 2);
  AddKey(vkRight, '→', 5, 14, 2);
end;

function TBKKeyboard.KeyCaption(const Caption: string): string;
begin
  Result := Translate(Caption);
end;

class function TBKSessionHandler.ExclusiveInput(const Context: TSessionRuntimeContext): Boolean;
begin
  Result := inherited ExclusiveInput(Context) and not Context.Host.Activity.HideVirtualPeripheral;
end;

class function TBKSessionHandler.VirtualToggleTargetsPeripheral(const Context: TSessionRuntimeContext): Boolean;
begin
  Result := inherited ExclusiveInput(Context);
end;

class function TBKSessionHandler.ShowPauseShortcut(const Context: TSessionRuntimeContext): Boolean;
begin
  Result := not Context.Host.Input.Ports.KeyboardEnabled;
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
  Result.GuestF1 := True;
  Result.ControlKeys := [vkEscape, vkPause];
end;

class function TBKHelp.Info(const Context: TControlsHelpContext): TControlsHelpInfo;
begin
  Result := inherited;
  Result.ControllerTitle := Translate('Elektronika BK');
  Result.Note := Translate('Pause sends STOP. F1 selects Russian, F2 selects Latin, and Ctrl acts as AR2.');
end;

class function TBKHelp.StandardShortcutAvailable(const Context: TControlsHelpContext; const Id: string): Boolean;
begin
  if Context.KeyboardPeripheral then
  begin
    if Id = 'help' then
      Exit(False);
    if (Id = 'save') or (Id = 'load') then
      Exit(True);
  end;
  Result := inherited StandardShortcutAvailable(Context, Id);
end;

class function TBKHelp.Shortcuts(const Context: TControlsHelpContext): TArray<TControlsHelpShortcut>;
begin
  Result := inherited Shortcuts(Context);
  if Context.KeyboardPeripheral then
    Result := Result + [TControlsHelpShortcut.Create('bk-help', 'Show controls help', 'Ctrl+F1')];
end;

function ArchivedTapeFiles(Context: TCoreLoadContext): TArray<TBKTapeFile>;
begin
  Result := nil;
  if not (Context.Stream is TArchiveImageStream) then
    Exit;
  var Archive := TArchiveImageStream(Context.Stream).Container;
  if Archive = nil then
    Exit;
  var Name := Context.SourceName.Replace(Char(92), '/');
  var Folder := Name.Substring(0, Name.LastIndexOf('/') + 1);
  for var Index := 0 to Archive.Count - 1 do
  begin
    var Entry := Archive.Entries[Index];
    var Member := Entry.Name.Replace(Char(92), '/');
    if Entry.IsDirectory or not SameText(ExtractFileExt(Member), '.ovl') or
      (Entry.Size > BKMaxBINSize) or
      not SameText(Member.Substring(0, Member.LastIndexOf('/') + 1), Folder) then
      Continue;
    TStorage.CheckReadCancelled;
    var Data: TBytes;
    Archive.Read(Index, Data);
    try
      var Image := TBKProgram.Decode(Data);
      var FileImage: TBKTapeFile;
      FileImage.Name := Member.Substring(Member.LastIndexOf('/') + 1);
      FileImage.LoadAddress := Image.LoadAddress;
      FileImage.Data := Image.Data;
      Result := Result + [FileImage];
    except
      on E: EArgumentException do
        Continue;
    end;
  end;
end;

function RecognizeBK(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Profile := Context.HasExtension(['.bk']);
  var Limit := BKMaxBINSize;
  var Disk := Context.HasExtension(['.bkd', '.img', '.dsk']);
  var TapeProgram := TBKTapeProgram.None;
  if Context.HasExtension(['.cod']) then
    TapeProgram := TBKTapeProgram.Basic
  else if Context.HasExtension(['.foc']) then
    TapeProgram := TBKTapeProgram.Focal;
  if Profile then
  begin
    if (Context.Stream.Size < 7) or (Context.Stream.Size > 64) then
      Exit;
  end
  else if Disk then
  begin
    Limit := BKFloppyMaxSize;
    if not TBKFloppy.ValidSize(Context.Stream.Size) then
      Exit;
    if not Context.HasExtension(['.bkd']) and (Context.Stream.Size < 200 * 1024) and
      not SameText(Context.SelectedPlatform, BKPlatformId) then
      Exit;
  end
  else if not Context.HasExtension(['.bin', '.cod', '.foc']) or
    not TBKProgram.Recognize(Context.Prefix(4), Context.Stream.Size) then
    Exit;
  Result := ImageMatch(Context, BKCoreId,
    function(const Data: TBytes; Input: TStream): IEmulationCore
    begin
      var Companions: TArray<TBKTapeFile> := nil;
      if not Disk and not Profile then
        Companions := ArchivedTapeFiles(Context);
      Result := TBKCoreAdapter.Create(Data, Context.EffectiveStorage, Context.RomName, Profile, Disk, TapeProgram, Companions);
    end, False, BKPlatformId, '', Limit);
  if Disk and not Context.HasExtension(['.bkd']) then
    Result.Confidence := TCoreMatchConfidence.Hint;
end;

function RecognizeBKArchive(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Archive := Context.Archive;
  if (Archive = nil) or SameText(Context.ExcludedPlatform, BKPlatformId) then
    Exit;
  var Path := ('/' + Context.RomName.Replace(Char(92), '/') + '/').ToLowerInvariant;
  if (Context.SelectedPlatform <> BKPlatformId) and
    ((Context.SelectedPlatform <> '') or not (Path.Contains('/bk/') or
    Path.Contains('/bk0010/') or Path.Contains('/bk0011m/'))) then
    Exit;

  var ArchiveName := ChangeFileExt(ExtractFileName(Path.TrimRight(['/'])), '');
  var Best := -1;
  var BestScore := -1;
  var Selected: TBytes;
  var SelectedName: string;
  for var Index := 0 to Archive.Count - 1 do
  begin
    TStorage.CheckReadCancelled;
    var Entry := Archive.Entries[Index];
    var Ext := ExtractFileExt(Entry.Name).ToLowerInvariant;
    if Entry.IsDirectory or not MatchText(Ext, ['', '.bin', '.cod', '.foc', '.bkd', '.img', '.dsk']) or
      (Entry.Size > BKFloppyMaxSize) then
      Continue;
    var Data: TBytes;
    Archive.Read(Index, Data);
    var Score: Integer;
    var CandidateName := Entry.Name;
    if MatchText(Ext, ['.bkd', '.img', '.dsk']) then
    begin
      if not TBKFloppy.ValidSize(Length(Data)) then
        Continue;
      Score := 30;
    end
    else
    begin
      try
        var ProgramImage := TBKProgram.Decode(Data);
        if MatchText(Ext, ['.cod', '.foc']) then
          Score := 20
        else
          Score := 10 + 3 * Ord(ProgramImage.Entry < $4000);
        if Ext = '' then
        begin
          Dec(Score);
          if (ProgramImage.LoadAddress = $03EA) and (Length(ProgramImage.Data) >= 6) and
            (ProgramImage.Data[2] = 0) and (ProgramImage.Data[3] = 0) and
            (ProgramImage.Data[4] = Ord('C')) and (ProgramImage.Data[5] = Ord(':')) then
            CandidateName := CandidateName + '.foc'
          else
            CandidateName := CandidateName + '.bin';
        end;
      except
        on E: EArgumentException do
          Continue;
      end;
    end;
    var MemberName := ChangeFileExt(ExtractFileName(Entry.Name.Replace('/', Char(92))), '').ToLowerInvariant;
    if (Length(MemberName) >= 3) and ArchiveName.StartsWith(MemberName) then
      Inc(Score, 2);
    if (Score > BestScore) or ((Score = BestScore) and
      (CompareText(Entry.Name, Archive.Entries[Best].Name) < 0)) then
    begin
      Best := Index;
      BestScore := Score;
      Selected := Data;
      SelectedName := CandidateName;
    end;
  end;
  if Best < 0 then
    Exit;
  Context.LoadArchiveEntry(Selected, SelectedName);
  Result := RecognizeBK(Context);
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
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Computer, BKPlatformId, 'Elektronika BK', 'BK', 'Elektronika',
    'Elektronika BK БК БК-0010 БК-0011М', BKPlatformId,
    ['bk', 'bk0010', 'bk0011m', 'Электроника БК'], ['.bin', '.bk', '.bkd', '.img', '.dsk', '.cod', '.foc'], 'BK', BKPlatformId, 1);
  var Registration := TEmulationCoreRegistration.Create(BKCoreId, ['.bin', '.bk', '.bkd', '.img', '.dsk', '.cod', '.foc']);
  Registration.MaxArchiveImageSize := BKFloppyMaxSize;
  Registration.Add(TCoreLoadStage.Header, 65, RecognizeBK);
  Registration.Add(TCoreLoadStage.Container, 65, RecognizeBKArchive);
  RegisterEmulationCore(Registration);
  RegisterSnapshotPolicy(BKCoreId, TSnapshotPolicy.Create(1, $110000));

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
    'BK firmware is built in. ROMs next to the program, in the BK library folder, or in bios/bk override it.');
  RegisterPlatformKeyboard(BKPlatformId, TBKKeyboard);
  RegisterPlatformInputHandler(BKPlatformId, TBKInputHandler);
  RegisterPlatformSessionHandler(BKPlatformId, TBKSessionHandler);
  RegisterPlatformControlsHelp(BKPlatformId, TBKHelp);
  RegisterPlatformSettingsDevices(BKPlatformId, TPlatformSettingsDevices);
  RegisterPlatformDeviceCallouts(BKPlatformId, TPlatformDeviceCallouts);
  RegisterPlatformSettingsHandler(BKPlatformId, TPlatformSettingsHandler);
  RegisterPlatformWindowLayout(BKPlatformId, TPlatformWindowLayout);
  RegisterPlatformGamepads(BKPlatformId, TBKGamepad, []);
  var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down,
      TEmulatorButton.Left, TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B]);
  Definition.ButtonNames[TEmulatorButton.A] := '1';
  Definition.ButtonNames[TEmulatorButton.B] := '2';
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput(BKPlatformId, Definition);
end;

end.

