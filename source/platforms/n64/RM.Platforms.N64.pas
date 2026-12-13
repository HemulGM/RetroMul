unit RM.Platforms.N64;

interface

uses
  Core.EmulatorRegistry, RM.Input, System.IniFiles, FMXInput, System.SysUtils;

const
  ROM_SYSTEM_N64 = 'n64';

type
  TN64Platform = class
  strict private
    class var
      FRegistered: Boolean;
    class function Recognize(Context: TCoreLoadContext): TCoreMatch; static;
    class procedure RegisterPlatforms; static;
    class procedure RegisterRomFormats; static;
    class procedure RegisterCore; static;
    class procedure RegisterServices; static;
    class procedure LoadLegacyKeys(var Keys: TPlatformInputKeyMap); static;
    class procedure LoadLegacyExtras(Input: TInputManager; Ini: TCustomIniFile); static;
    class procedure LoadGamepadPreset(Input: TInputManager; Port: Integer); static;
    class procedure RegisterInput; static;
    class procedure RegisterClient; static;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  RA.Console, Core.PlatformServices, RM.Input.Gamepads, RM.Settings.Catalog,
  N64.RomFormat, Core.Snapshots, System.StrUtils, Core.Emulation, Core.Platforms,
  Core.Platforms.N64.Adapter, RM.Platforms.N64.Settings,
  RM.Platforms.Presentation, RM.Gamepad.Factory, RM.Platforms.N64.Gamepads,
  RM.Input.Runtime, RM.Platforms.N64.Input, RM.Session.Runtime, RM.Window.Layout,
  RM.Settings.Runtime, RM.ControlsHelp.Content, RM.Platforms.N64.Help,
  RM.Settings.Callouts, RM.Platforms.N64.Devices, RM.Settings.Devices,
  System.Classes;

const
  PlatformIcon =
    'M27.3158397674561,3.51704788208008 C29.5481071472168,4.51732587814331 31.1033000946045,6.76070404052734 31.103' +
    '3000946045,9.36762142181396 C31.1033000946045,9.44447231292725 31.1019458770752,9.52117347717285 31.0992450714' +
    '111,9.59770202636719 C32.0988121032715,19.4795894622803 31.2743797302246,24.5072040557861 28.2481937408447,24.' +
    '6341743469238 C25.9204864501953,24.7318382263184 25.2693347930908,23.2615985870361 24.8694725036621,19.4535636' +
    '901855 C24.859338760376,19.3568820953369 24.859338760376,19.3568820953369 24.8492641448975,19.260461807251 C24' +
    '.6367874145508,17.2274055480957 24.4573745727539,16.3199920654297 24.0481128692627,15.7408285140991 C23.568660' +
    '736084,15.691855430603 23.0998287200928,15.5893573760986 22.6485385894775,15.4361152648926 C21.8345546722412,1' +
    '6.6465873718262 21.2565937042236,17.5341377258301 20.916431427002,18.0957126617432 C20.8821907043457,18.152240' +
    '7531738 20.8109321594238,18.6023273468018 20.7404632568359,19.3544654846191 C20.7071304321289,19.7102470397949' +
    ' 20.5762882232666,21.2923851013184 20.5440902709961,21.6556434631348 C20.4500732421875,22.716329574585 20.3552' +
    '188873291,23.6038074493408 20.2378826141357,24.4577808380127 C19.6205387115479,28.9508266448975 18.52080535888' +
    '67,31.5 16.348201751709,31.5 C14.1851139068604,31.5 12.8751258850098,28.9189949035645 11.9654130935669,24.4816' +
    '970825195 C11.5752248764038,22.578483581543 10.9821701049805,18.0939807891846 10.951000213623,18.0091972351074' +
    ' C10.7433948516846,17.4445056915283 10.1015281677246,16.6263999938965 9.03050804138184,15.5896854400635 C8.619' +
    '16255950928,15.6907911300659 8.19679927825928,15.7509613037109 7.76802062988281,15.7686605453491 C7.3723750114' +
    '4409,16.3490943908691 7.19529151916504,17.2596988677979 6.98618507385254,19.2604751586914 C6.97611236572266,19' +
    '.3568801879883 6.97611236572266,19.3568801879883 6.965980052948,19.4535427093506 C6.5661096572876,23.261608123' +
    '7793 5.914963722229,24.7318382263184 3.58725190162659,24.6341743469238 C0.522692263126373,24.50559425354 -0.17' +
    '3681154847145,19.3809967041016 1.10154855251312,9.36762142181396 C1.10154855251312,6.91132974624634 2.48221731' +
    '185913,4.77778148651123 4.50902318954468,3.70271444320679 C4.61549520492554,2.4685320854187 5.65106201171875,1' +
    '.5 6.912841796875,1.5 L10.1736326217651,1.5 C10.2359495162964,1.47396886348724 10.3004350662231,1.451979994773' +
    '86 10.3667697906494,1.43435275554657 C12.707088470459,0.812452673912048 14.507833480835,0.5 15.7834415435791,0' +
    '.5 C17.0660648345947,0.5 18.8797302246094,0.815911293029785 21.2390213012695,1.44470715522766 C21.303901672363' +
    '3,1.46199512481689 21.3670520782471,1.48347175121307 21.4281597137451,1.50884521007538 L21.424072265625,1.5 L2' +
    '4.935302734375,1.5 C26.1330795288086,1.5 27.127010345459,2.37276816368103 27.3158397674561,3.51704788208008 Z ' +
    'M7,8.5 L7,7.5 C7,7.22385740280151 6.77614259719849,7 6.5,7 L5.5,7 C5.22385740280151,7 5,7.22385740280151 5,7.5' +
    ' L5,8.5 L4,8.5 C3.72385764122009,8.5 3.5,8.72385787963867 3.5,9 L3.5,10 C3.5,10.2761421203613 3.72385764122009' +
    ',10.5 4,10.5 L5,10.5 L5,11.5 C5,11.7761421203613 5.22385740280151,12 5.5,12 L6.5,12 C6.77614259719849,12 7,11.' +
    '7761421203613 7,11.5 L7,10.5 L8,10.5 C8.27614212036133,10.5 8.5,10.2761421203613 8.5,10 L8.5,9 C8.5,8.72385787' +
    '963867 8.27614212036133,8.5 8,8.5 L7,8.5 Z M26,7 C26.5522842407227,7 27,6.55228471755981 27,6 C27,5.4477152824' +
    '4019 26.5522842407227,5 26,5 C25.4477157592773,5 25,5.44771528244019 25,6 C25,6.55228471755981 25.447715759277' +
    '3,7 26,7 Z M26,10.5 C26.5522842407227,10.5 27,10.0522842407227 27,9.5 C27,8.94771480560303 26.5522842407227,8.' +
    '5 26,8.5 C25.4477157592773,8.5 25,8.94771480560303 25,9.5 C25,10.0522842407227 25.4477157592773,10.5 26,10.5 Z' +
    ' M24,9 C24.5522842407227,9 25,8.55228519439697 25,8 C25,7.44771528244019 24.5522842407227,7 24,7 C23.447715759' +
    '2773,7 23,7.44771528244019 23,8 C23,8.55228519439697 23.4477157592773,9 24,9 Z M28,9 C28.5522842407227,9 29,8.' +
    '55228519439697 29,8 C29,7.44771528244019 28.5522842407227,7 28,7 C27.4477157592773,7 27,7.44771528244019 27,8 ' +
    'C27,8.55228519439697 27.4477157592773,9 28,9 Z M21.5,11 C22.328426361084,11 23,10.3284273147583 23,9.5 C23,8.6' +
    '715726852417 22.328426361084,8 21.5,8 C20.671573638916,8 20,8.6715726852417 20,9.5 C20,10.3284273147583 20.671' +
    '573638916,11 21.5,11 Z M16,12 C16.5522842407227,12 17,11.5522842407227 17,11 C17,10.4477157592773 16.552284240' +
    '7227,10 16,10 C15.4477157592773,10 15,10.4477157592773 15,11 C15,11.5522842407227 15.4477157592773,12 16,12 Z ' +
    'M16,20.5 C17.9329967498779,20.5 19.5,18.9329967498779 19.5,17 C19.5,15.0670032501221 17.9329967498779,13.5 16,' +
    '13.5 C14.0670032501221,13.5 12.5,15.0670032501221 12.5,17 C12.5,18.9329967498779 14.0670032501221,20.5 16,20.5' +
    ' Z M16,19.5 C14.619288444519,19.5 13.5,18.3807125091553 13.5,17 C13.5,15.619288444519 14.619288444519,14.5 16,' +
    '14.5 C17.3807125091553,14.5 18.5,15.619288444519 18.5,17 C18.5,18.3807125091553 17.3807125091553,19.5 16,19.5 ' +
    'Z M16,18.5 C16.828426361084,18.5 17.5,17.828426361084 17.5,17 C17.5,16.171573638916 16.828426361084,15.5 16,15' +
    '.5 C15.1715726852417,15.5 14.5,16.171573638916 14.5,17 C14.5,17.828426361084 15.1715726852417,18.5 16,18.5 Z ';

class function TN64Platform.Recognize(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var Encoding: string;
  if not N64.RomFormat.TryDetectEncoding(Context.Data, Encoding) then
    Exit;
  Result := ImageMatch(Context, 'N64',
    function(const Data: TBytes; Input: TStream): IEmulationCore
    begin
      Result := TN64CoreAdapter.Create(Input, Context.Storage, Context.RomName);
    end, True, 'n64', Encoding, N64_IMAGE_MAX_SIZE);
end;

class procedure TN64Platform.RegisterPlatforms;
begin
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HomeConsole, 'n64', 'Nintendo 64', 'N64',
    'Nintendo', 'N64', 'n64', ['n64'],
    ['.z64', '.n64', '.v64'],
    'N64', 'n64', 4, '', 14);
end;

class procedure TN64Platform.RegisterCore;
begin
  RegisterPlatforms;
  var Registration := TEmulationCoreRegistration.Create('N64', ['.z64', '.n64', '.v64']);
  Registration.Add(TCoreLoadStage.Header, 60, Recognize);
  RegisterEmulationCore(Registration);
end;

class procedure TN64Platform.RegisterServices;
begin
  var Policy := TSnapshotPolicy.Create(4);
  Policy.VersionError := 'N64 snapshot version %d is unsupported; expected version %d';
  RegisterSnapshotPolicy('N64', Policy);
end;

class procedure TN64Platform.LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
var
  Config: IEmulatorConfig;
begin
  var C := TN64Config.Create('', nil);
  Config := C;
  var Map := C.Keys;
  for var Port := 0 to 3 do
    for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
      Keys[Port, B] := Map[Port, B];
end;

class procedure TN64Platform.LoadLegacyExtras(Input: TInputManager; Ini: TCustomIniFile);
var
  Config: IEmulatorConfig;
begin
  var C := TN64Config.Create('', nil);
  Config := C;
  for var Port := 0 to 3 do
  begin
    var Section := 'Keys';
    if Port > 0 then
      Section := Section + IntToStr(Port + 1);
    AddLegacyInputKey(Input, N64LAction + Port, ReadEmulatorKey(Ini, Section, 'L', C.LKey(Port)));
  end;
end;

class procedure TN64Platform.LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), False);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.West);
  AddStandardTrigger(Input, Port, PadAction(Port, TEmulatorButton.Select), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
  AddStandardAxis(Input, Port, PadAction(Port, TEmulatorButton.C), TGamepadAxis.RightY, 1);
  AddStandardAxis(Input, Port, PadAction(Port, TEmulatorButton.X), TGamepadAxis.RightX, -1);
  AddStandardAxis(Input, Port, PadAction(Port, TEmulatorButton.Y), TGamepadAxis.RightY, -1);
  AddStandardAxis(Input, Port, PadAction(Port, TEmulatorButton.Z), TGamepadAxis.RightX, 1);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Mode), TGamepadButton.RightShoulder);
  AddStandardButton(Input, Port, N64LAction + Port, TGamepadButton.LeftShoulder);
  AddStandardStick(Input, Port, False, [
      N64StickActionOf(Port, TN64StickDirection.Up), N64StickActionOf(Port, TN64StickDirection.Down),
      N64StickActionOf(Port, TN64StickDirection.Left), N64StickActionOf(Port, TN64StickDirection.Right)]);
end;

class procedure TN64Platform.RegisterInput;
begin
  var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left,
      TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Select, TEmulatorButton.Start,
      TEmulatorButton.C, TEmulatorButton.X, TEmulatorButton.Y, TEmulatorButton.Z, TEmulatorButton.Mode]);
  Definition.AssignmentButtonOrder := TArray<TEmulatorButton>.Create(
    TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right,
    TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Y, TEmulatorButton.C,
    TEmulatorButton.X, TEmulatorButton.Z, TEmulatorButton.Start, TEmulatorButton.Mode,
    TEmulatorButton.Select);
  Definition.ButtonNames[TEmulatorButton.Select] := 'Z';
  Definition.ButtonNames[TEmulatorButton.C] := 'CDown';
  Definition.ButtonNames[TEmulatorButton.X] := 'CLeft';
  Definition.ButtonNames[TEmulatorButton.Y] := 'CUp';
  Definition.ButtonNames[TEmulatorButton.Z] := 'CRight';
  Definition.ButtonNames[TEmulatorButton.Mode] := 'R';
  Definition.LegacyPorts := 4;
  Definition.LegacySection := 'Keys';
  Definition.AfterLegacyBindings := LoadSharedLegacyBindings;
  Definition.UseSharedBindingRules := True;
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  Definition.LegacyKeyNames[TEmulatorButton.Select] := 'Z';
  Definition.LegacyKeyNames[TEmulatorButton.C] := 'CDown';
  Definition.LegacyKeyNames[TEmulatorButton.X] := 'CLeft';
  Definition.LegacyKeyNames[TEmulatorButton.Y] := 'CUp';
  Definition.LegacyKeyNames[TEmulatorButton.Z] := 'CRight';
  Definition.LegacyKeyNames[TEmulatorButton.Mode] := 'R';
  Definition.BeforeLegacyBindings := LoadLegacyExtras;
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  Definition.SharedFilterBinding := FilterN64Binding;
  RegisterPlatformInput('n64', Definition);
end;

class procedure TN64Platform.RegisterClient;
begin
  RegisterSettingsProfile('N64', TN64Settings,
    'The CPU and RSP can use the recompiler where it is available. Cartridge save memory can ' +
    'be set manually for an unrecognized image. Restart the game after changing the save ' +
    'memory type.');
  RegisterPlatformSettingsDevices('n64', TN64SettingsDevices);
  RegisterPlatformDeviceCallouts('n64', TN64DeviceCallouts);
  RegisterPlatformControlsHelp('n64', TN64ControlsHelp);
  RegisterPlatformSettingsHandler('n64', TPlatformSettingsHandler);
  RegisterPlatformWindowLayout('n64', TPlatformWindowLayout);
  RegisterPlatformSessionHandler('n64', TPlatformSessionHandler);
  RegisterPlatformInputHandler('n64', TN64InputHandler);
  RegisterInput;
  RegisterPlatformGamepads('n64', TGamepadN64Standart, []);
  RegisterPlatformPresentation('n64', 'n64', PlatformIcon);
end;

class procedure TN64Platform.RegisterRomFormats;
begin
  RegisterRomEncoding(N64_ENCODING_BYTE_SWAPPED,
    function(const Data: TBytes): TBytes
    begin
      Result := N64.RomFormat.NormalizeImage(Data, N64_ENCODING_BYTE_SWAPPED);
    end);
  RegisterRomEncoding(N64_ENCODING_WORD_SWAPPED,
    function(const Data: TBytes): TBytes
    begin
      Result := N64.RomFormat.NormalizeImage(Data, N64_ENCODING_WORD_SWAPPED);
    end);
  RegisterRomNormalizer('n64',
    function(const Data: TBytes; const Format: TRomFormatInfo): TBytes
    begin
      Result := N64.RomFormat.NormalizeImage(Data, Format.Encoding);
    end);
end;

class procedure TN64Platform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterRomFormats;
  RegisterServices;
  RegisterCore;
  RegisterClient;
  FRegistered := True;
  RegisterPlatformAchievementMedia('n64', RAConsoleNintendo64, TPlatformRegistry.Require('n64').Extensions);
end;

end.

