unit RM.Platforms.GameCube;

interface

type
  TGameCubePlatform = class
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  System.Classes, System.SysUtils, System.IniFiles, System.UITypes, System.Types,
  System.Math, FMX.Types, FMXInput, Core.Emulation, Core.EmulatorRegistry,
  Core.Platforms, Core.PlatformServices, Core.InputConfig, RA.Console,
  RA.DiscHash, Core.Platforms.GC.Adapter, GC.Disc, GC.EXI, GC.Gekko,
  GC.GX.VulkanTextures, RM.Input, RM.Input.Gamepads, RM.Input.Runtime,
  RM.Settings.Builder, RM.Settings.Catalog, RM.Settings.Platform,
  RM.Settings.Devices, RM.Settings.Runtime, RM.Settings.Callouts,
  RM.ControlsHelp.Content, RM.Gamepad.Factory, RM.Gamepad.Base,
  RM.VirtualController, RM.Platforms.Presentation, RM.Session.Runtime,
  RM.Window.Layout, RM.Keyboard, RM.Keyboard.Input, RM.Keyboard.Session,
  RM.Keyboard.Settings, RM.Keyboard.Window, RM.Dialogs;

const
  GCVideoMode = 'GameCube video standard';
  GCVideoModeHint = 'Choose the default video standard used at startup. Reopen the image to apply.';
  GCPlatformHelp = 'Experimental GameCube emulation. Game compatibility is limited.';
  GCKeyboardHelp = 'Use the physical or on-screen keyboard. Press Ctrl+F1 for controls help.';
  FirstStickAction = 4608;
  MicButtonAction = 4640;
  MicButtonLabel = 'GameCube microphone button';
  // Front panels and carry handle of the original GameCube console.
  GameCubeIcon =
    'M8,3 L20,3 L22,1 L29,1 L31,3 L35,3 L41,10 L41,34 L35,40 L8,40 L2,34 L2,10 Z ' +
    'M8,6 L5,10 L37,10 L34,6 Z M5,13 L5,32 L37,32 L37,13 Z ' +
    'M9,17 L14,17 L14,24 L9,24 Z M16,17 L21,17 L21,24 L16,24 Z ' +
    'M23,17 L28,17 L28,24 L23,24 Z M30,17 L35,17 L35,24 L30,24 Z ' +
    'M11,27 L20,27 L20,30 L11,30 Z M23,27 L32,27 L32,30 L23,30 Z M5,35 L9,37 L34,37 L37,35 Z';
  StickNames: array[0..7] of string = ('Stick ↑', 'Stick ↓', 'Stick ←', 'Stick →',
    'C Stick ↑', 'C Stick ↓', 'C Stick ←', 'C Stick →');

type
  TGameCubeKeyboard = class(TScreenKeyboard)
  protected
    function RowCount: Integer; override;
    function ColumnCount: Integer; override;
    procedure BuildLayout; override;
    function KeyCaption(const Caption: string): string; override;
  end;

  TGameCubeKeyboardSession = class(TKeyboardSessionHandler)
  public
    class function ExclusiveInput(const Context: TSessionRuntimeContext): Boolean; override;
    class function VirtualToggleTargetsPeripheral(const Context: TSessionRuntimeContext): Boolean; override;
  end;

  TGameCubeGamepad = class(TPlatformGamepad)
  protected
    procedure BuildLayout; override;
  end;

  TGameCubeSettings = class(TSettingsPlatform)
  public
    function HasConfiguration: Boolean; override;
    function PortOptions(Port: Integer): TSettingsPortOptions; override;
    procedure Configuration(Context: TSettingsPageBuilder); override;
  end;

  TGameCubeSettingsDevices = class(TPlatformSettingsDevices)
  public
    class function Assignments(const Context: TSettingsDeviceContext): TArray<TSettingsDeviceBinding>; override;
  end;

  TGameCubeControlsHelp = class(TPlatformControlsHelp)
  public
    class function Info(const Context: TControlsHelpContext): TControlsHelpInfo; override;
    class function Assignments(const Context: TControlsHelpContext): TArray<TControlsHelpAssignment>; override;
    class function StandardShortcutAvailable(const Context: TControlsHelpContext; const Id: string): Boolean; override;
    class function Shortcuts(const Context: TControlsHelpContext): TArray<TControlsHelpShortcut>; override;
  end;

  TGameCubeInputHandler = class(TKeyboardInputHandler)
  public
    class function KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy; override;
    class procedure CombineInput(const Context: TInputRuntimeContext; var Input: TEmulatorInput); override;
  end;

function TGameCubeKeyboard.RowCount: Integer;
begin
  Result := 6;
end;

function TGameCubeKeyboard.ColumnCount: Integer;
begin
  Result := 18;
end;

function TGameCubeKeyboard.KeyCaption(const Caption: string): string;
begin
  Result := Translate(Caption);
end;

procedure TGameCubeKeyboard.BuildLayout;
const
  Rows: array[0..3] of string = ('1234567890', 'QWERTYUIOP', 'ASDFGHJKL', 'ZXCVBNM');
begin
  AddKey(vkEscape, 'Esc', 0, 0, 1);
  for var Index := 0 to 11 do
    AddKey(vkF1 + Index, 'F' + IntToStr(Index + 1), 0, Index + 1.5, 1);
  AddKey(vkScroll, 'Scroll Lock', 0, 14, 2);
  AddKey(vkInsert, 'Ins', 0, 16, 1);
  AddKey(vkDelete, 'Del', 0, 17, 1);
  for var Row := Low(Rows) to High(Rows) do
    for var Col := 1 to Length(Rows[Row]) do
      AddKey(Ord(Rows[Row][Col]), Rows[Row][Col], Row + 1, Col + 0.5, 1);
  AddKey(vkTilde, '`', 1, 0, 1.5);
  AddKey(vkMinus, '-', 1, 11.5, 1);
  AddKey(vkEqual, '^', 1, 12.5, 1);
  AddKey(vkBackslash, '\', 1, 13.5, 1);
  AddKey(vkBack, 'Backspace', 1, 14.5, 1.5);
  AddKey(vkHome, 'Home', 1, 16, 1);
  AddKey(vkPrior, 'PgUp', 1, 17, 1);
  AddKey(vkTab, 'Tab', 2, 0, 1.5);
  AddKey(vkSnapshot, '@', 2, 11.5, 1);
  AddKey(vkLeftBracket, '[', 2, 12.5, 1);
  AddKey(vkRightBracket, ']', 2, 13.5, 1);
  AddKey(vkEnd, 'End', 2, 16, 1);
  AddKey(vkNext, 'PgDn', 2, 17, 1);
  AddKey(vkCapital, 'Caps', 3, 0, 1.5);
  AddKey(vkSemicolon, ';', 3, 10.5, 1);
  AddKey(vkQuote, ':', 3, 11.5, 1);
  AddKey(vkReturn, 'Enter', 3, 12.5, 3.5);
  AddKey(vkLShift, 'Shift', 4, 0, 1.5, True);
  AddKey(vkComma, ',', 4, 8.5, 1);
  AddKey(vkPeriod, '.', 4, 9.5, 1);
  AddKey(vkSlash, '/', 4, 10.5, 1);
  AddKey(vkOem102, '\', 4, 11.5, 1);
  AddKey(vkRShift, 'Shift', 4, 12.5, 3.5, True);
  AddKey(vkUp, '↑', 4, 16, 1);
  AddKey(vkLControl, 'Ctrl', 5, 0, 1.5, True);
  AddKey(vkLMenu, 'Alt', 5, 1.5, 1.5, True);
  AddKey(vkLWin, '無変換', 5, 3, 1.5);
  AddKey(vkSpace, 'Space', 5, 4.5, 6);
  AddKey(vkRWin, '変換', 5, 10.5, 1.5);
  AddKey(vkApps, 'かな', 5, 12, 1.5);
  AddKey(vkLeft, '←', 5, 15, 1);
  AddKey(vkDown, '↓', 5, 16, 1);
  AddKey(vkRight, '→', 5, 17, 1);
end;

class function TGameCubeKeyboardSession.ExclusiveInput(const Context: TSessionRuntimeContext): Boolean;
begin
  Result := inherited ExclusiveInput(Context) and not Context.Host.Activity.HideVirtualPeripheral;
end;

class function TGameCubeKeyboardSession.VirtualToggleTargetsPeripheral(const Context: TSessionRuntimeContext): Boolean;
begin
  Result := inherited ExclusiveInput(Context);
end;

procedure TGameCubeGamepad.BuildLayout;
begin
  AddButton(TEmulatorButton.C, 'L', TVirtualSide.Left, 16, 8, 92, 32, True);
  AddStick(RectF(20, 54, 138, 172));
  AddPad;
  Find('dpad').Bounds := RectF(102, 188, 206, 292);
  AddButton(TEmulatorButton.Z, 'R', TVirtualSide.Right, 126, 8, 98, 32, True);
  AddButton(TEmulatorButton.Mode, 'Z', TVirtualSide.Right, 126, 46, 98, 30, True);
  AddButton(TEmulatorButton.Start, 'START', TVirtualSide.Right, 16, 46, 92, 30, True);
  AddButton(TEmulatorButton.Y, 'Y', TVirtualSide.Right, 88, 88, 52, 48);
  AddButton(TEmulatorButton.X, 'X', TVirtualSide.Right, 166, 126, 56, 48);
  AddButton(TEmulatorButton.A, 'A', TVirtualSide.Right, 94, 144, 64, 64);
  AddButton(TEmulatorButton.B, 'B', TVirtualSide.Right, 38, 158, 46, 46);
  AddRightStick(RectF(18, 220, 106, 308));
end;

function TGameCubeSettings.HasConfiguration: Boolean;
begin
  Result := True;
end;

function TGameCubeSettings.PortOptions(Port: Integer): TSettingsPortOptions;
begin
  Result := inherited PortOptions(Port);
  Result.Labels := ['Gamepad', GCWaveBirdLabel, GCWaveBirdReceiverLabel, GCSpeedForceLabel, GCBongosLabel,
      GCDanceMatLabel, GCKeyboardLabel, 'None'];
  Result.Values := ['pad', GCWaveBirdPort, GCWaveBirdReceiverPort, GCSpeedForcePort, GCBongosPort,
      GCDanceMatPort, GCKeyboardPort, 'none'];
end;

procedure TGameCubeSettings.Configuration(Context: TSettingsPageBuilder);
begin
  Context.Heading('GroupGameCubeSystem', 'System');
  Context.AddPath('PathGameCubeIPL', 'GameCube IPL (experimental)',
    'Optional descrambled 2 MiB console boot ROM. An empty path boots the disc directly.',
    'Hardware', GCIPLPathKey, '', False, True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddChoice('ChoiceGameCubeVideoMode', GCVideoMode, GCVideoModeHint, 'Hardware', 'VideoMode',
    SettingChoices(['Auto', 'NTSC', 'PAL'], ['auto', 'ntsc', 'pal']), 'auto', True).ApplyMode :=
    TSettingsApplyMode.OnNextLoad;
  Context.AddPath('PathGameCubeDSPROM', 'GameCube DSP instruction ROM (experimental)',
    '8 KiB big-endian instruction ROM for DSP LLE. Select both DSP files to enable it.',
    'Hardware', GCDSPROMKey, '', False, True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddPath('PathGameCubeDSPCoef', 'GameCube DSP coefficient ROM (experimental)',
    '4 KiB big-endian coefficient ROM for DSP LLE.',
    'Hardware', GCDSPCoefKey, '', False, True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  if GameCubeNativeCPUSupported then
    Context.AddBoolean('CheckGameCubeDSPRecompiler', 'GameCube DSP LLE recompiler (experimental)',
      'Compile supported DSP instructions. Requires both DSP ROM files.',
      'Hardware', GCDSPRecompilerKey, False).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddBoolean('CheckGameCubeDSPThread', 'GameCube DSP LLE thread (experimental)',
    'Run DSP LLE on a separate thread. Requires both DSP ROM files.',
    'Hardware', GCDSPThreadKey, False).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddInteger('RowGameCubeJoyBusPort', 'Game Boy Advance link port',
    'Connect a Game Boy Advance to GameCube controller port 1–4. Zero disables the link.',
    'Hardware', GCJoyBusPortKey, 0, 4).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddPath('PathGameCubeJoyBusROM', 'Linked Game Boy Advance cartridge',
    'Use the built-in GBA core with this cartridge. Leave empty to accept a local TCP JoyBus client.',
    'Hardware', GCJoyBusROMKey, '', False, True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddPath('PathGameCubeJoyBusBIOS', 'Linked Game Boy Advance BIOS',
    'Optional 16 KiB BIOS used by the built-in GBA core.',
    'Hardware', GCJoyBusBIOSKey, '', False, True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddText('EditGameCubeBroadbandPeer', 'GameCube Broadband Adapter peer',
    'Enter listen to host a tunnel, a host address to join, or tapserver: followed by the TAP server address. Leave empty to disable the adapter.',
    'Hardware', GCBroadbandPeerKey, '', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddInteger('RowGameCubeBroadbandPort', 'Broadband Adapter TCP port',
    'Use the same port on both RetroMul instances.', 'Hardware', GCBroadbandPortKey,
    GCBroadbandDefaultPort, 65535).ApplyMode := TSettingsApplyMode.OnNextLoad;
  if GameCubeVulkanTexturesSupported then
    Context.AddBoolean('CheckGameCubeVulkanTextures', 'GameCube graphics acceleration (Vulkan)',
      'Use Vulkan to decode large CMPR, I4, I8, IA8, RGB565 and RGB5A3 textures and accelerate supported GX draws. Reopen the image to apply.',
      'Hardware', GCVulkanTexturesKey, GCDefaultVulkanTextures).ApplyMode := TSettingsApplyMode.OnNextLoad;
  if GameCubeNativeCPUSupported then
    Context.AddBoolean('CheckGameCubeNativeCPU', GCNativeCPULabel, GCNativeCPUHint,
      'Hardware', GCNativeCPUKey, GCDefaultNativeCPU).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddBoolean('CheckGameCubeCachedCPU', 'GameCube cached interpreter',
    'Reuse decoded Gekko instructions in the interpreter, including when a native block falls back to it.',
    'Hardware', GCCachedCPUKey, False).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddBoolean('CheckGameCubeMemoryCardA', GCMemoryCardA, GCMemoryCardHint,
    GCMemoryCardSection, GCMemoryCardKeys[0], True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddBoolean('CheckGameCubeMemoryCardB', GCMemoryCardB, GCMemoryCardHint,
    GCMemoryCardSection, GCMemoryCardKeys[1], False).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddChoice('ChoiceGameCubeMicrophone', 'GameCube microphone',
    'Use a memory card slot for voice input. Reopen the image to apply.',
    'Hardware', GCMicrophoneKey, SettingChoices(['Disabled', GCMemoryCardA, GCMemoryCardB],
      ['off', 'a', 'b']), 'off', True).ApplyMode := TSettingsApplyMode.OnNextLoad;
  Context.AddBoolean('CheckGameCubeRumble', 'GameCube controller rumble',
    'Vibrate the gamepad assigned to each GameCube port when requested by the game.', 'Peripherals', 'Rumble', True);
end;

function StickAction(Port, Direction: Integer): Integer;
begin
  Result := FirstStickAction + Port * 8 + Direction;
end;

class function TGameCubeSettingsDevices.Assignments(const Context: TSettingsDeviceContext): TArray<TSettingsDeviceBinding>;
const
  WheelAxes: array[0..5] of string = ('Accelerator (left stick)', 'Brake (left stick)',
    'Steering left', 'Steering right', 'Brake (right stick)', 'Accelerator (right stick)');
begin
  if SameText(Context.Device, GCBongosPort) then
    Result := [
        TSettingsDeviceBinding.Create(PadAction(Context.Port, TEmulatorButton.Y), Translate('Left bongo (upper, Y)')),
        TSettingsDeviceBinding.Create(PadAction(Context.Port, TEmulatorButton.B), Translate('Left bongo (lower, B)')),
        TSettingsDeviceBinding.Create(PadAction(Context.Port, TEmulatorButton.X), Translate('Right bongo (upper, X)')),
        TSettingsDeviceBinding.Create(PadAction(Context.Port, TEmulatorButton.A), Translate('Right bongo (lower, A)')),
        TSettingsDeviceBinding.Create(PadAction(Context.Port, TEmulatorButton.Z), Translate('Clap (R)')),
        TSettingsDeviceBinding.Create(PadAction(Context.Port, TEmulatorButton.Start), Translate('Start'))]
  else
    Result := inherited Assignments(Context);
  if Context.Port = 0 then
    Result := Result + [TSettingsDeviceBinding.Create(MicButtonAction, Translate(MicButtonLabel))];
  if SameText(Context.Device, GCSpeedForcePort) then
  begin
    for var Direction := Low(WheelAxes) to High(WheelAxes) do
      Result := Result + [TSettingsDeviceBinding.Create(StickAction(Context.Port, Direction),
        Translate(WheelAxes[Direction]))];
    Exit;
  end;
  if SameText(Context.Device, 'none') or SameText(Context.Device, GCBongosPort) or
    SameText(Context.Device, GCDanceMatPort) or SameText(Context.Device, GCKeyboardPort) or
    SameText(Context.Device, GCWaveBirdReceiverPort) then
    Exit;
  for var Direction := Low(StickNames) to High(StickNames) do
    Result := Result + [TSettingsDeviceBinding.Create(StickAction(Context.Port, Direction),
      Translate(StickNames[Direction]))];
end;

class function TGameCubeControlsHelp.Info(const Context: TControlsHelpContext): TControlsHelpInfo;
begin
  Result := inherited Info(Context);
  var Port := Context.Ports.Devices[Context.Player];
  if SameText(Port, GCBongosPort) then
  begin
    Result.ControllerTitle := Translate(GCBongosLabel);
    Result.AssignmentCaptionWidth := 150;
  end
  else if SameText(Port, GCDanceMatPort) then
    Result.ControllerTitle := Translate(GCDanceMatLabel)
  else if SameText(Port, GCWaveBirdPort) then
    Result.ControllerTitle := Translate(GCWaveBirdLabel)
  else if SameText(Port, GCWaveBirdReceiverPort) then
    Result.ControllerTitle := Translate(GCWaveBirdReceiverLabel)
  else if SameText(Port, GCKeyboardPort) then
  begin
    Result.ControllerTitle := Translate(GCKeyboardLabel);
    Result.Note := Translate(GCKeyboardHelp);
  end;
end;

class function TGameCubeControlsHelp.Assignments(const Context: TControlsHelpContext): TArray<TControlsHelpAssignment>;
begin
  var Port := Context.Ports.Devices[Context.Player];
  if not SameText(Port, GCBongosPort) then
    Exit(inherited Assignments(Context));
  var Device := Default(TSettingsDeviceContext);
  Device.Device := Port;
  Device.SystemId := Context.SystemId;
  Device.Port := Context.Player;
  var Bindings := TGameCubeSettingsDevices.Assignments(Device);
  Result := nil;
  for var Binding in Bindings do
    if Binding.Action <> MicButtonAction then
      Result := Result + [TControlsHelpAssignment.Create(Binding.Caption, Binding.Action)];
end;

class function TGameCubeControlsHelp.StandardShortcutAvailable(const Context: TControlsHelpContext; const Id: string): Boolean;
begin
  Result := inherited StandardShortcutAvailable(Context, Id) and
    not (Context.KeyboardPeripheral and (Id = 'help'));
end;

class function TGameCubeControlsHelp.Shortcuts(const Context: TControlsHelpContext): TArray<TControlsHelpShortcut>;
begin
  Result := inherited Shortcuts(Context);
  if Context.KeyboardPeripheral then
    Result := Result + [TControlsHelpShortcut.Create('gamecube-keyboard-help', 'Show controls help', 'Ctrl+F1')];
end;

class function TGameCubeInputHandler.KeyPolicy(const Context: TInputRuntimeContext): TInputKeyPolicy;
begin
  Result := inherited KeyPolicy(Context);
  Result.GuestF1 := True;
end;

class procedure TGameCubeInputHandler.CombineInput(const Context: TInputRuntimeContext; var Input: TEmulatorInput);
begin
  var State: IGameCubeControllerInput;
  if not Supports(Context.Host.Core, IGameCubeControllerInput, State) then
    Exit;
  var Manager := Context.Host.Input;
  var CSticks := Default(TGameCubeCSticks);
  if (Manager <> nil) and Manager.HasInputSource then
  begin
    for var Port := 0 to 3 do
    begin
      var X := Manager.ActionAmount(StickAction(Port, 3)) - Manager.ActionAmount(StickAction(Port, 2));
      var Y := Manager.ActionAmount(StickAction(Port, 1)) - Manager.ActionAmount(StickAction(Port, 0));
      Input.Analog[Port].Valid := True;
      Input.Analog[Port].X := Round(24576 * X);
      Input.Analog[Port].Y := Round(24576 * Y);
      X := Manager.ActionAmount(StickAction(Port, 7)) - Manager.ActionAmount(StickAction(Port, 6));
      Y := Manager.ActionAmount(StickAction(Port, 4)) - Manager.ActionAmount(StickAction(Port, 5));
      CSticks[Port, 0] := Round(24576 * X);
      CSticks[Port, 1] := Round(24576 * Y);
    end;
    if Context.Gamepad <> nil then
    begin
      var Left := Context.Gamepad.AnalogInput;
      if Left.Valid then
      begin
        Input.Analog[0].X := EnsureRange(Integer(Input.Analog[0].X) + Left.X, -32768, 32767);
        Input.Analog[0].Y := EnsureRange(Integer(Input.Analog[0].Y) + Left.Y, -32768, 32767);
      end;
    end;
  end;
  if Context.Gamepad <> nil then
  begin
    var Right := Context.Gamepad.RightAnalogInput;
    if Right.Valid then
    begin
      CSticks[0, 0] := EnsureRange(Integer(CSticks[0, 0]) + Right.X, -32768, 32767);
      CSticks[0, 1] := EnsureRange(Integer(CSticks[0, 1]) - Right.Y, -32768, 32767);
    end;
  end;
  State.SetCSticks(CSticks);
  var Microphone: IGameCubeMicrophoneButton;
  if Supports(Context.Host.Core, IGameCubeMicrophoneButton, Microphone) then
    Microphone.SetMicrophoneButton((Manager <> nil) and (Manager.ActionAmount(MicButtonAction) > 0.5));
end;

function RecognizeGameCube(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  if (Context.SelectedPlatform <> '') and not SameText(Context.SelectedPlatform, GCSystemId) then
    Exit;
  if not Context.HasExtension(['.iso', '.gcm', '.gcz', '.ciso', '.wia', '.rvz']) then
    Exit;
  var Header := Context.Prefix($4C);
  if not (TGameCubeDisc.RecognizeHeader(Header) or
    TGameCubeDisc.RecognizeContainer(Header, ExtractFileExt(Context.SourceName))) then
    Exit;
  Result := TCoreMatch.Create(GCCoreId,
    function: IEmulationCore
    begin
      if Context.ArchiveEntry then
        raise ECoreInvalidMedia.Create(Translate(GCDirectImageRequired));
      try
        Result := TGameCubeCoreAdapter.Create(Context.Stream, Context.Storage, Context.RomName,
          function(const Key: string): string
          begin
            Result := TranslateCoreMessage(Key);
          end);
      except
        on E: EGameCubeDisc do
          raise ECoreInvalidMedia.Create(TranslateCoreMessage(E.Message));
        on E: EGameCubeMemoryCard do
          raise ECoreInvalidMedia.Create(TranslateCoreMessage(E.Message));
      end;
    end);
  Result.Format.SystemId := GCSystemId;
  Result.Confidence := TCoreMatchConfidence.Signature;
end;

procedure LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
begin
  Keys[0, TEmulatorButton.Up] := vkUp;
  Keys[0, TEmulatorButton.Down] := vkDown;
  Keys[0, TEmulatorButton.Left] := vkLeft;
  Keys[0, TEmulatorButton.Right] := vkRight;
  Keys[0, TEmulatorButton.A] := Ord('X');
  Keys[0, TEmulatorButton.B] := Ord('Z');
  Keys[0, TEmulatorButton.X] := Ord('S');
  Keys[0, TEmulatorButton.Y] := Ord('A');
  Keys[0, TEmulatorButton.C] := Ord('Q');
  Keys[0, TEmulatorButton.Z] := Ord('E');
  Keys[0, TEmulatorButton.Mode] := Ord('R');
  Keys[0, TEmulatorButton.Start] := vkReturn;
end;

procedure LoadStickKeys(Input: TInputManager; Ini: TCustomIniFile);
const
  Defaults: array[0..7] of Word = (Ord('I'), Ord('K'), Ord('J'), Ord('L'),
    vkNumPad8, vkNumPad2, vkNumPad4, vkNumPad6);
begin
  for var Direction := Low(Defaults) to High(Defaults) do
    AddLegacyInputKey(Input, StickAction(0, Direction), Defaults[Direction]);
  AddLegacyInputKey(Input, MicButtonAction, Ord('M'));
end;

procedure FilterBinding(const Binding: TInputBinding; Ini: TCustomIniFile; var Policy: TInputBindingPolicy);
begin
  if (Binding.Kind = TInputElementKind.Key) and
    (GameCubeKeyboardPortMask(ReadCoreInputPorts(Ini, GCSystemId)) <> 0) then
    Policy.Enabled := False;
  if (Binding.Action >= FirstStickAction) and (Binding.Action < FirstStickAction + 32) then
    Policy.SourceKey := 'Source' + IntToStr((Binding.Action - FirstStickAction) div 8 + 1);
end;

procedure LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), False);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.West);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.X), TGamepadButton.East);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Y), TGamepadButton.North);
  AddStandardTrigger(Input, Port, PadAction(Port, TEmulatorButton.C), True);
  AddStandardTrigger(Input, Port, PadAction(Port, TEmulatorButton.Z), False);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Mode), TGamepadButton.RightShoulder);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
  AddStandardStick(Input, Port, False, [StickAction(Port, 0), StickAction(Port, 1),
      StickAction(Port, 2), StickAction(Port, 3)]);
  AddStandardStick(Input, Port, True, [StickAction(Port, 4), StickAction(Port, 5),
      StickAction(Port, 6), StickAction(Port, 7)]);
end;

function HashGameCubeAchievementMedia(const Input: TStream; const FileName: string; out Digest: string): Boolean;
begin
  try
    var Decoded := TGameCubeDisc.OpenContainer(Input);
    if Decoded = nil then
      Exit(TryHashRAGameCube(Input, Digest));
    try
      Result := TryHashRAGameCube(Decoded, Digest);
    finally
      Decoded.Free;
    end;
  except
    on E: EReadError do
    begin
      Digest := '';
      Result := False;
    end;
  end;
end;

class procedure TGameCubePlatform.RegisterPlatform;
begin
  var Info: TPlatformInfo;
  if TPlatformRegistry.Find(GCSystemId, Info) then
    Exit;
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HomeConsole, GCSystemId, 'Nintendo GameCube',
    'GameCube', 'Nintendo', 'Nintendo GameCube GCN NGC', GCSystemId, [GCSystemId, 'gc', 'gcn', 'ngc'],
    ['.iso', '.gcm', '.gcz', '.ciso', '.wia', '.rvz'], GCCoreId, GCSystemId, 4, '', 13);
  TPlatformRegistry.RegisterAlias('gcn', GCSystemId);
  var Registration := TEmulationCoreRegistration.Create(GCCoreId, []);
  Registration.Add(TCoreLoadStage.Stream, 1, RecognizeGameCube);
  Registration.AddDiscPlatform(GCSystemId, RecognizeGameCube);
  RegisterEmulationCore(Registration);
  var Services := Default(TPlatformServices);
  Services.HashAchievementMedia := HashGameCubeAchievementMedia;
  RegisterPlatformServices(GCSystemId, Services);
  RegisterPlatformAchievementMedia(GCSystemId, RAConsoleGameCube, ['.iso', '.gcm', '.gcz', '.ciso', '.wia', '.rvz'], True);
  RegisterPlatformPresentation(GCSystemId, GCSystemId, GameCubeIcon);
  RegisterSettingsProfile(GCCoreId, TGameCubeSettings, GCPlatformHelp);
  RegisterPlatformSettingsDevices(GCSystemId, TGameCubeSettingsDevices);
  RegisterPlatformDeviceCallouts(GCSystemId, TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp(GCSystemId, TGameCubeControlsHelp);
  RegisterPlatformKeyboard(GCSystemId, TGameCubeKeyboard);
  RegisterPlatformSettingsHandler(GCSystemId, TKeyboardSettingsHandler);
  RegisterPlatformWindowLayout(GCSystemId, TKeyboardWindowLayout);
  RegisterPlatformSessionHandler(GCSystemId, TGameCubeKeyboardSession);
  RegisterPlatformInputHandler(GCSystemId, TGameCubeInputHandler);
  RegisterPlatformGamepads(GCSystemId, TGameCubeGamepad, []);
  var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down,
      TEmulatorButton.Left, TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B,
      TEmulatorButton.X, TEmulatorButton.Y, TEmulatorButton.C, TEmulatorButton.Z,
      TEmulatorButton.Mode, TEmulatorButton.Start]);
  Definition.Devices := [
      TInputDeviceVariant.Create(GCWaveBirdPort, Definition.Buttons),
      TInputDeviceVariant.Create(GCWaveBirdReceiverPort, []),
      TInputDeviceVariant.Create(GCSpeedForcePort, Definition.Buttons),
      TInputDeviceVariant.Create(GCBongosPort, [TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.X,
          TEmulatorButton.Y, TEmulatorButton.Z, TEmulatorButton.Start]),
      TInputDeviceVariant.Create(GCDanceMatPort, [TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left,
          TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Mode, TEmulatorButton.Start]),
      TInputDeviceVariant.Create(GCKeyboardPort, [])];
  Definition.ButtonNames[TEmulatorButton.C] := 'L';
  Definition.ButtonNames[TEmulatorButton.Z] := 'R';
  Definition.ButtonNames[TEmulatorButton.Mode] := 'Z';
  Definition.LegacyPorts := 4;
  Definition.LegacySection := 'Keys';
  Definition.AnalogButtons := [TEmulatorButton.C, TEmulatorButton.Z];
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  Definition.BeforeLegacyBindings := LoadStickKeys;
  Definition.FilterBinding := FilterBinding;
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput(GCSystemId, Definition);
end;

end.

