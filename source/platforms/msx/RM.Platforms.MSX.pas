unit RM.Platforms.MSX;

interface

uses
  FMXInput, Core.Input.Keyboard, Core.EmulatorRegistry, MSX.Machine, RM.Input,
  System.SysUtils;

type
  TMSXPlatform = class
  strict private
    class var
      FRegistered: Boolean;
    class function ModelHint(Context: TCoreLoadContext): Integer; static;
    class function Match(Context: TCoreLoadContext; Model: TMSXModel; Media: TMSXMediaKind): TCoreMatch; static;
    class function Image(Context: TCoreLoadContext): TCoreMatch; static;
    class function Header(Context: TCoreLoadContext): TCoreMatch; static;
    class procedure RegisterPlatforms; static;
    class procedure RegisterCore; static;
    class procedure RegisterServices; static;
    class procedure RegisterTerminalInput; static;
    class procedure LoadLegacyKeys(var Keys: TPlatformInputKeyMap); static;
    class procedure RegisterInput; static;
    class procedure RegisterClient; static;
    class procedure LoadGamepadPreset(Input: TInputManager; Port: Integer); static;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  RA.Console, RM.Input.Gamepads, RM.Settings.Catalog, RM.Platforms.MSX.Keyboard,
  Core.PlatformServices, Core.Snapshots, System.StrUtils, Core.Emulation,
  Core.Platforms, Core.Platforms.MSX.Adapter, MSX.Cartridge,
  RM.Platforms.MSX.Settings, RM.Platforms.Presentation, RM.Gamepad.Factory,
  RM.Gamepad.TwoButtonPause, System.UITypes, RM.Input.Runtime, RM.Keyboard.Input,
  RM.Session.Runtime, RM.Keyboard.Session, RM.Window.Layout, RM.Keyboard.Window,
  RM.Settings.Runtime, RM.Keyboard.Settings, RM.ControlsHelp.Content,
  RM.Settings.Callouts, RM.Settings.Devices, System.Classes;

const
  PlatformIconMSX1 =
 'M5,0 L91,0 L96,55 L0,55 Z M8,6 L24,6 L24,11 L8,11 Z M52,5 L86,5 C86.55,5 87,5.45 87,6 L87,11 ' +
    'C87,11.55 86.55,12 86,12 L52,12 C51.45,12 51,11.55 51,11 L51,6 C51,5.45 51.45,5 52,5 Z M6,17 ' +
    'L90,17 L90,20.5 L6,20.5 Z M7,25 L13,25 L13,30 L7,30 Z M16,25 L22,25 L22,30 L16,30 Z M25,25 ' +
    'L31,25 L31,30 L25,30 Z M34,25 L40,25 L40,30 L34,30 Z M43,25 L49,25 L49,30 L43,30 Z M52,25 L58,25 ' +
    'L58,30 L52,30 Z M61,25 L67,25 L67,30 L61,30 Z M8.6,33 L14.6,33 L14.6,38 L8.6,38 Z M17.6,33 ' +
    'L23.6,33 L23.6,38 L17.6,38 Z M26.6,33 L32.6,33 L32.6,38 L26.6,38 Z M35.6,33 L41.6,33 L41.6,38 ' +
    'L35.6,38 Z M44.6,33 L50.6,33 L50.6,38 L44.6,38 Z M53.6,33 L59.6,33 L59.6,38 L53.6,38 Z M62.6,33 ' +
    'L68.6,33 L68.6,38 L62.6,38 Z M18,42 L55,42 L55,48 L18,48 Z M77.6,26 L84.4,26 L84.4,32.6 L91,32.6 ' +
    'L91,39.4 L84.4,39.4 L84.4,46 L77.6,46 L77.6,39.4 L71,39.4 L71,32.6 L77.6,32.6 Z';
  PlatformIconMSX2 =
    'M4,0 L92,0 C94.21,0 96,1.79 96,4 L96,56 C96,58.21 94.21,60 92,60 L4,60 C1.79,60 0,58.21 0,56 ' +
    'L0,4 C0,1.79 1.79,0 4,0 Z M8,6 L36,6 C36.55,6 37,6.45 37,7 L37,12 C37,12.55 36.55,13 36,13 ' +
    'L8,13 C7.45,13 7,12.55 7,12 L7,7 C7,6.45 7.45,6 8,6 Z M47,6 L75,6 C75.55,6 76,6.45 76,7 L76,12 ' +
    'C76,12.55 75.55,13 75,13 L47,13 C46.45,13 46,12.55 46,12 L46,7 C46,6.45 46.45,6 47,6 Z M86,6 ' +
    'C87.93,6 89.5,7.57 89.5,9.5 C89.5,11.43 87.93,13 86,13 C84.07,13 82.5,11.43 82.5,9.5 C82.5,7.57 ' +
    '84.07,6 86,6 Z M7,19 L89,19 C90.1,19 91,19.9 91,21 L91,52 C91,53.1 90.1,54 89,54 L7,54 C5.9,54 ' +
    '5,53.1 5,52 L5,21 C5,19.9 5.9,19 7,19 Z M9,23 L64,23 L64,50 L9,50 Z M12,26 L17,26 L17,30 L12,30 ' +
    'Z M20,26 L25,26 L25,30 L20,30 Z M28,26 L33,26 L33,30 L28,30 Z M36,26 L41,26 L41,30 L36,30 Z ' +
    'M44,26 L49,26 L49,30 L44,30 Z M52,26 L57,26 L57,30 L52,30 Z M13.6,33 L18.6,33 L18.6,37 L13.6,37 ' +
    'Z M21.6,33 L26.6,33 L26.6,37 L21.6,37 Z M29.6,33 L34.6,33 L34.6,37 L29.6,37 Z M37.6,33 L42.6,33 ' +
    'L42.6,37 L37.6,37 Z M45.6,33 L50.6,33 L50.6,37 L45.6,37 Z M53.6,33 L58.6,33 L58.6,37 L53.6,37 ' +
    'Z M18,41 L51,41 L51,46 L18,46 Z M68,23 L87,23 L87,50 L68,50 Z M71,26 L76,26 L76,30.5 L71,30.5 ' +
    'Z M78.5,26 L83.5,26 L83.5,30.5 L78.5,30.5 Z M72.6,33 L77.6,33 L77.6,37.5 L72.6,37.5 Z M80.1,33 ' +
    'L85.1,33 L85.1,37.5 L80.1,37.5 Z M71,40 L76,40 L76,44.5 L71,44.5 Z M78.5,40 L83.5,40 L83.5,44.5 ' +
    'L78.5,44.5 Z';
  PlatformIconMSX2Plus =
    'M4,0 L92,0 L96,61 L0,61 Z M10,6 L45,6 L45,12 L10,12 Z M10,16 L45,16 L45,22 L10,22 Z M74.6,4 ' +
    'L81.4,4 L81.4,10.6 L88,10.6 L88,17.4 L81.4,17.4 L81.4,24 L74.6,24 L74.6,17.4 L68,17.4 L68,10.6 ' +
    'L74.6,10.6 Z M5,27 L91,27 L91,30.5 L5,30.5 Z M6,35 L11.5,35 L11.5,40 L6,40 Z M14.5,35 L20,35 ' +
    'L20,40 L14.5,40 Z M23,35 L28.5,35 L28.5,40 L23,40 Z M31.5,35 L37,35 L37,40 L31.5,40 Z M40,35 ' +
    'L45.5,35 L45.5,40 L40,40 Z M48.5,35 L54,35 L54,40 L48.5,40 Z M57,35 L62.5,35 L62.5,40 L57,40 ' +
    'Z M65.5,35 L71,35 L71,40 L65.5,40 Z M7.6,43 L13.1,43 L13.1,48 L7.6,48 Z M16.1,43 L21.6,43 L21.6,48 ' +
    'L16.1,48 Z M24.6,43 L30.1,43 L30.1,48 L24.6,48 Z M33.1,43 L38.6,43 L38.6,48 L33.1,48 Z M41.6,43 ' +
    'L47.1,43 L47.1,48 L41.6,48 Z M50.1,43 L55.6,43 L55.6,48 L50.1,48 Z M58.6,43 L64.1,43 L64.1,48 ' +
    'L58.6,48 Z M67.1,43 L72.6,43 L72.6,48 L67.1,48 Z M18,51 L58,51 L58,56 L18,56 Z M77,35 L82,35 ' +
    'L82,47 L77,47 Z M85,35 L90,35 L90,47 L85,47 Z M77,51 L90,51 L90,56 L77,56 Z';

class procedure TMSXPlatform.LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.East);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Select), TGamepadButton.Select);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
end;

class function TMSXPlatform.ModelHint(Context: TCoreLoadContext): Integer;
begin
  Result := -1;
  var Folder := Context.RomName.ToLower.Replace('\', '/');
  if Folder.Contains('/msx1/') or Folder.Contains('/msx/') then
    Result := Ord(MSX1);
  if Folder.Contains('/msx2/') then
    Result := Ord(MSX2);
  if Folder.Contains('/msx2plus/') or Folder.Contains('/msx2+/') then
    Result := Ord(MSX2Plus);
end;

class function TMSXPlatform.Match(Context: TCoreLoadContext; Model: TMSXModel; Media: TMSXMediaKind): TCoreMatch;
begin
  if Context.SelectedPlatform = 'msx1' then
    Model := MSX1;
  if Context.SelectedPlatform = 'msx2' then
    Model := MSX2;
  if Context.SelectedPlatform = 'msx2plus' then
    Model := MSX2Plus;
  Result := ImageMatch(Context, 'MSX',
    function(const Data: TBytes; Input: TStream): IEmulationCore
    begin
      Result := TMSXCoreAdapter.Create(Data, Model, Context.Storage, Context.RomName, Media);
    end);
  case Model of
    MSX1:
      Result.Format.SystemId := 'msx1';
    MSX2:
      Result.Format.SystemId := 'msx2';
    MSX2Plus:
      Result.Format.SystemId := 'msx2plus';
  end;
end;

class function TMSXPlatform.Image(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Hint := ModelHint(Context);
  var Bytes := Context.Data;
  if Context.HasExtension(['.mx1']) and (Hint < 0) then
    Hint := Ord(MSX1);
  if Context.HasExtension(['.mx2']) and (Hint < 0) then
    Hint := Ord(MSX2);
  if Context.HasExtension(['.mxp']) then
    Hint := Ord(MSX2Plus);
  if Context.HasExtension(['.cas']) then
  begin
    if Hint < 0 then
      Hint := Ord(MSX1);
    Exit(Match(Context, TMSXModel(Hint), CASMedia));
  end;
  if (Hint >= 0) and Context.HasExtension(['.wav']) then
    Exit(Match(Context, TMSXModel(Hint), WAVMedia));
  var Disk := Context.HasExtension(['.dsk']) and (Hint >= 0);
  if Context.HasExtension(['.dsk']) and (Hint < 0) and
    (Length(Bytes) >= 320 * 1024) and (Length(Bytes) <= 86 * 2 * 9 * 512) and
    (Bytes[0] in [$EB, $E9]) and (Bytes[11] = 0) and (Bytes[12] = 2) and
    (Bytes[24] in [8, 9]) and (Bytes[25] = 0) and (Bytes[26] in [1, 2]) and (Bytes[27] = 0) and
    (Length(Bytes) mod (512 * Bytes[24] * Bytes[26]) = 0) then
  begin
    Disk := True;
    Hint := Ord(MSX2);
  end;
  if Disk then
    Exit(Match(Context, TMSXModel(Hint), DiskMedia));
  if (Hint >= 0) and (TMSXCartridge.Recognizes(Bytes) or Context.HasExtension(['.rom', '.mx1', '.mx2', '.mxp'])) then
    Result := Match(Context, TMSXModel(Hint), CartridgeMedia);
end;

class function TMSXPlatform.Header(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Bytes := Context.Data;
  if (Length(Bytes) >= $2000) and (Length(Bytes) <= $800000) and
    (Context.Signature(0, 'AB') or ((Length(Bytes) >= $4010) and Context.Signature($4000, 'AB'))) then
  begin
    Result := Match(Context, MSX1, CartridgeMedia);
  end;
end;

class procedure TMSXPlatform.RegisterPlatforms;
begin
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Computer, 'msx1', 'MSX1', 'MSX1',
    'ASCII / Microsoft', 'MSX TMS9918 AY Z80', 'msx1', ['msx1', 'msx'],
    ['.rom', '.mx1', '.dsk', '.cas', '.wav'],
    'MSX', 'msx1', 2, '', 113);
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Computer, 'msx2', 'MSX2', 'MSX2',
    'ASCII / Microsoft', 'MSX V9938', 'msx2', ['msx2'],
    ['.rom', '.mx2', '.dsk', '.cas', '.wav'],
    'MSX', 'msx2', 2, '', 116);
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Computer, 'msx2plus', 'MSX2+', 'MSX2+',
    'ASCII / Microsoft', 'MSX2+ V9958 YJK MSX MUSIC', 'msx2plus', ['msx2plus', 'msx2+'],
    ['.rom', '.mx2', '.mxp', '.dsk', '.cas', '.wav'],
    'MSX', 'msx2plus', 2, '', 117);
end;

class procedure TMSXPlatform.RegisterCore;
begin
  RegisterPlatforms;
  var Registration := TEmulationCoreRegistration.Create('MSX', ['.mx1', '.mx2', '.mxp', '.cas', '.dsk']);
  Registration.Add(TCoreLoadStage.Image, 10, Image);
  Registration.Add(TCoreLoadStage.Header, 130, Header);
  Registration.ExtraArchiveCandidate :=
    function(Context: TCoreLoadContext; const Name: string; Size: UInt64): Boolean
    begin
      Result := (ModelHint(Context) >= 0) and MatchText(ExtractFileExt(Name), ['.rom', '.wav']);
    end;
  RegisterEmulationCore(Registration);
end;

class procedure TMSXPlatform.RegisterServices;
begin
  RegisterSnapshotPolicy('MSX1', TSnapshotPolicy.Create(16));
  RegisterSnapshotPolicy('MSX2', TSnapshotPolicy.Create(16));
  RegisterSnapshotPolicy('MSX2PLUS', TSnapshotPolicy.Create(16));
end;

class procedure TMSXPlatform.RegisterTerminalInput;
begin
  var Service := Default(TPlatformServices);
  Service.TerminalInput :=
    function(const Core: IEmulationCore): TTerminalInputPolicy
    var
      Keyboard: IEmulationKeyboard;
    begin
      Result := Default(TTerminalInputPolicy);
      Result.ExitKey := $1B;
      Result.AllKeys := Supports(Core, IEmulationKeyboard, Keyboard) and Keyboard.HasKeyboard;
      if Result.AllKeys then
        Result.ExitKey := $7B;
    end;
  RegisterPlatformServices('msx1', Service);
  RegisterPlatformServices('msx2', Service);
  RegisterPlatformServices('msx2plus', Service);
end;

class procedure TMSXPlatform.LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
begin
  Keys[0, TEmulatorButton.Up] := vkUp;
  Keys[0, TEmulatorButton.Down] := vkDown;
  Keys[0, TEmulatorButton.Left] := vkLeft;
  Keys[0, TEmulatorButton.Right] := vkRight;
  Keys[0, TEmulatorButton.A] := vkZ;
  Keys[0, TEmulatorButton.B] := vkX;
  Keys[0, TEmulatorButton.Start] := vkReturn;
  Keys[1, TEmulatorButton.Up] := vkNumpad8;
  Keys[1, TEmulatorButton.Down] := vkNumpad5;
  Keys[1, TEmulatorButton.Left] := vkNumpad4;
  Keys[1, TEmulatorButton.Right] := vkNumpad6;
  Keys[1, TEmulatorButton.A] := vkNumpad1;
  Keys[1, TEmulatorButton.B] := vkNumpad2;
  Keys[1, TEmulatorButton.Start] := vkNumpad0;
end;

class procedure TMSXPlatform.RegisterInput;
begin
  var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left,
      TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Select, TEmulatorButton.Start]);
  Definition.PadDevicesOnly := False;
  Definition.LegacyPorts := 2;
  Definition.LegacySection := 'Controls';
  Definition.AfterLegacyBindings := LoadSharedLegacyBindings;
  Definition.UseSharedBindingRules := True;
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput('msx1', Definition);
  RegisterPlatformInput('msx2', Definition);
  RegisterPlatformInput('msx2plus', Definition);
end;

class procedure TMSXPlatform.RegisterClient;
begin
  RegisterSettingsProfile('MSX', TMSXSettings,
    'Choose the MSX generation required by the software. Disk and tape images use the original ' +
    'machine BIOS with BASIC automatically. For cartridges start with automatic mapper ' +
    'selection. Peripherals include keyboard input and optional devices in the second slot.');
  RegisterPlatformKeyboard('msx1', TMSXKeyboard);
  RegisterPlatformKeyboard('msx2', TMSXKeyboard);
  RegisterPlatformKeyboard('msx2plus', TMSXKeyboard);
  RegisterPlatformSettingsDevices('msx1', TPlatformSettingsDevices);
  RegisterPlatformSettingsDevices('msx2', TPlatformSettingsDevices);
  RegisterPlatformSettingsDevices('msx2plus', TPlatformSettingsDevices);
  RegisterPlatformDeviceCallouts('msx1', TPlatformDeviceCallouts);
  RegisterPlatformDeviceCallouts('msx2', TPlatformDeviceCallouts);
  RegisterPlatformDeviceCallouts('msx2plus', TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp('msx1', TPlatformControlsHelp);
  RegisterPlatformControlsHelp('msx2', TPlatformControlsHelp);
  RegisterPlatformControlsHelp('msx2plus', TPlatformControlsHelp);
  RegisterPlatformSettingsHandler('msx1', TKeyboardSettingsHandler);
  RegisterPlatformSettingsHandler('msx2', TKeyboardSettingsHandler);
  RegisterPlatformSettingsHandler('msx2plus', TKeyboardSettingsHandler);
  RegisterPlatformWindowLayout('msx1', TKeyboardWindowLayout);
  RegisterPlatformWindowLayout('msx2', TKeyboardWindowLayout);
  RegisterPlatformWindowLayout('msx2plus', TKeyboardWindowLayout);
  RegisterPlatformSessionHandler('msx1', TKeyboardSessionHandler);
  RegisterPlatformSessionHandler('msx2', TKeyboardSessionHandler);
  RegisterPlatformSessionHandler('msx2plus', TKeyboardSessionHandler);
  RegisterPlatformInputHandler('msx1', TKeyboardInputHandler);
  RegisterPlatformInputHandler('msx2', TKeyboardInputHandler);
  RegisterPlatformInputHandler('msx2plus', TKeyboardInputHandler);
  RegisterInput;
  RegisterPlatformGamepads('msx1', TGamepadTwoButtonPause, []);
  RegisterPlatformGamepads('msx2', TGamepadTwoButtonPause, []);
  RegisterPlatformGamepads('msx2plus', TGamepadTwoButtonPause, []);
  RegisterPlatformPresentation('msx1', 'msx1', PlatformIconMSX1);
  RegisterPlatformPresentation('msx2', 'msx2', PlatformIconMSX2);
  RegisterPlatformPresentation('msx2plus', 'msx2plus', PlatformIconMSX2Plus);
end;

class procedure TMSXPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterTerminalInput;
  RegisterServices;
  RegisterCore;
  RegisterClient;
  FRegistered := True;
  RegisterPlatformAchievementMedia('msx1', RAConsoleMSX, TPlatformRegistry.Require('msx1').Extensions);
  RegisterPlatformAchievementMedia('msx2', RAConsoleMSX, TPlatformRegistry.Require('msx2').Extensions);
  RegisterPlatformAchievementMedia('msx2plus', RAConsoleMSX, TPlatformRegistry.Require('msx2plus').Extensions);
end;

end.

