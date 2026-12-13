unit RM.Platforms.GameWatch;

interface

uses
  FMXInput, Core.EmulatorRegistry, RM.Input, System.SysUtils;

const
  ROM_SYSTEM_GW = 'gw';

type
  TGWPlatform = class
  strict private
    class var
      FRegistered: Boolean;
    class function Recognize(Context: TCoreLoadContext): TCoreMatch; static;
    class procedure RegisterPlatforms; static;
    class procedure RegisterCore; static;
    class procedure LoadLegacyKeys(var Keys: TPlatformInputKeyMap); static;
    class procedure RegisterInput; static;
    class procedure RegisterClient; static;
    class procedure LoadGamepadPreset(Input: TInputManager; Port: Integer); static;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  RM.Input.Gamepads, GW.Artwork, RM.Platforms.GameWatch.Artwork,
  RM.Settings.Catalog, RM.Settings.Platform, System.StrUtils, Core.Emulation,
  Core.Platforms, Core.Platforms.GameWatch.Adapter, GW.Cartridge,
  RM.Platforms.Presentation, RM.Gamepad.Factory, RM.Platforms.GameWatch.Gamepads,
  RM.Input.Runtime, RM.Session.Runtime, RM.Window.Layout, RM.Settings.Runtime,
  RM.ControlsHelp.Content, RM.Platforms.GameWatch.Help, RM.Settings.Callouts,
  RM.Settings.Devices, RM.Platforms.GameWatch.Devices, System.Classes;

const
  PlatformIcon =
    'M21.875,62.5 C21.875,66.6679992675781 15.625,66.6679992675781 15.625,62.5 C15.625,58.3320007324219 21.875,58.3' +
    '320007324219 21.875,62.5 M65.625,42.1879997253418 C65.625,41.7739410400391 65.4609375,41.3754997253418 65.1679' +
    '6875,41.0825004577637 C64.875,40.7895011901855 64.4765625,40.6254692077637 64.0624694824219,40.6254692077637 L' +
    '35.9374694824219,40.6254692077637 C35.5234107971191,40.6254692077637 35.1249694824219,40.7895278930664 34.8319' +
    '702148438,41.0825004577637 C34.5389709472656,41.3754730224609 34.3749389648438,41.7739105224609 34.37493896484' +
    '38,42.1879997253418 L34.3749389648438,57.8129997253418 C34.3749389648438,58.2270584106445 34.5389976501465,58.' +
    '6254997253418 34.8319702148438,58.9184989929199 C35.124942779541,59.211498260498 35.523380279541,59.3755302429' +
    '199 35.9374694824219,59.3755302429199 L64.0624694824219,59.3755302429199 C64.4765319824219,59.3755302429199 64' +
    '.8749694824219,59.2114715576172 65.16796875,58.9184989929199 C65.4609680175781,58.6255264282227 65.625,58.2270' +
    '889282227 65.625,57.8129997253418 Z M93.75,31.25 L93.75,68.75 C93.75,69.61328125 93.05078125,70.3125 92.1875,7' +
    '0.3125 L7.8125,70.3125 C6.94922018051148,70.3125 6.25,69.61328125 6.25,68.75 L6.25,31.25 C6.25,30.386720657348' +
    '6 6.94922018051148,29.6875 7.8125,29.6875 L92.1875,29.6875 C93.05078125,29.6875 93.75,30.3867206573486 93.75,3' +
    '1.25 Z M18.75,56.25 C15.3008003234863,56.25 12.5,59.0508003234863 12.5,62.5 C12.5,65.9492034912109 15.30080032' +
    '34863,68.75 18.75,68.75 C22.1991996765137,68.75 25,65.9492034912109 25,62.5 C25,59.0507965087891 22.1991996765' +
    '137,56.25 18.75,56.25 Z M68.75,42.1879997253418 C68.75,40.94580078125 68.2578125,39.7504997253418 67.375,38.87' +
    '54997253418 C66.5,37.9926910400391 65.3047027587891,37.5004997253418 64.0625,37.5004997253418 L35.9375,37.5004' +
    '997253418 C34.6953010559082,37.5004997253418 33.5,37.9926910400391 32.625,38.8754997253418 C31.7421894073486,3' +
    '9.7504997253418 31.25,40.94580078125 31.25,42.1879997253418 L31.25,57.8129997253418 C31.25,59.0551986694336 31' +
    '.7421894073486,60.2504997253418 32.625,61.1254997253418 C33.5,62.0083084106445 34.6953010559082,62.50049972534' +
    '18 35.9375,62.5004997253418 L64.0625,62.5004997253418 C65.3047027587891,62.5004997253418 66.5,62.0083084106445' +
    ' 67.375,61.1254997253418 C68.2578125,60.2504997253418 68.75,59.0551986694336 68.75,57.8129997253418 Z M81.25,5' +
    '3.1259994506836 C79.5233993530273,53.1259994506836 78.125,54.5243988037109 78.125,56.2509994506836 C78.125,57.' +
    '9776000976563 79.5233993530273,59.3759994506836 81.25,59.3759994506836 C82.9766006469727,59.3759994506836 84.3' +
    '75,57.9776000976563 84.375,56.2509994506836 C84.375,54.5243988037109 82.9766006469727,53.1259994506836 81.25,5' +
    '3.1259994506836 Z M87.5,46.8759994506836 C85.7733993530273,46.8759994506836 84.375,48.2743988037109 84.375,50.' +
    '0009994506836 C84.375,51.7276000976562 85.7733993530273,53.1259994506836 87.5,53.1259994506836 C89.22660064697' +
    '27,53.1259994506836 90.625,51.7276000976562 90.625,50.0009994506836 C90.625,48.2743988037109 89.2266006469727,' +
    '46.8759994506836 87.5,46.8759994506836 Z M75,46.8759994506836 C73.2733993530273,46.8759994506836 71.875,48.274' +
    '3988037109 71.875,50.0009994506836 C71.875,51.7276000976562 73.2733993530273,53.1259994506836 75,53.1259994506' +
    '836 C76.7266006469727,53.1259994506836 78.125,51.7276000976562 78.125,50.0009994506836 C78.125,48.274398803710' +
    '9 76.7266006469727,46.8759994506836 75,46.8759994506836 Z M14.0620002746582,39.0634994506836 L14.0620002746582' +
    ',35.9384994506836 C14.0620002746582,35.0752182006836 14.7612199783325,34.3759994506836 15.6245002746582,34.375' +
    '9994506836 L21.8745002746582,34.3759994506836 C22.7377796173096,34.3759994506836 23.4370002746582,35.075218200' +
    '6836 23.4370002746582,35.9384994506836 L23.4370002746582,39.0634994506836 L26.5620002746582,39.0634994506836 C' +
    '27.4252796173096,39.0634994506836 28.1245002746582,39.7627182006836 28.1245002746582,40.6259994506836 L28.1245' +
    '002746582,46.8759994506836 C28.1245002746582,47.7392807006836 27.4252796173096,48.4384994506836 26.56200027465' +
    '82,48.4384994506836 L23.4370002746582,48.4384994506836 L23.4370002746582,51.5634994506836 C23.4370002746582,52' +
    '.4267807006836 22.7377796173096,53.1259994506836 21.8745002746582,53.1259994506836 L15.6245002746582,53.125999' +
    '4506836 C14.7612199783325,53.1259994506836 14.0620002746582,52.4267807006836 14.0620002746582,51.5634994506836' +
    ' L14.0620002746582,48.4384994506836 L10.9370002746582,48.4384994506836 C10.0737199783325,48.4384994506836 9.37' +
    '45002746582,47.7392807006836 9.3745002746582,46.8759994506836 L9.3745002746582,40.6259994506836 C9.37450027465' +
    '82,39.7627182006836 10.0737199783325,39.0634994506836 10.9370002746582,39.0634994506836 Z M81.25,40.6259994506' +
    '836 C79.5233993530273,40.6259994506836 78.125,42.0243988037109 78.125,43.7509994506836 C78.125,45.477600097656' +
    '2 79.5233993530273,46.8759994506836 81.25,46.8759994506836 C82.9766006469727,46.8759994506836 84.375,45.477600' +
    '0976562 84.375,43.7509994506836 C84.375,42.0243988037109 82.9766006469727,40.6259994506836 81.25,40.6259994506' +
    '836 Z M20.3120002746582,37.5 L17.1870002746582,37.5 L17.1870002746582,40.625 C17.1870002746582,41.48828125 16.' +
    '4877796173096,42.1875 15.6245002746582,42.1875 L12.4995002746582,42.1875 L12.4995002746582,45.3125 L15.6245002' +
    '746582,45.3125 C16.4877796173096,45.3125 17.1870002746582,46.01171875 17.1870002746582,46.875 L17.187000274658' +
    '2,50 L20.3120002746582,50 L20.3120002746582,46.875 C20.3120002746582,46.01171875 21.0112209320068,45.3125 21.8' +
    '745002746582,45.3125 L24.9995002746582,45.3125 L24.9995002746582,42.1875 L21.8745002746582,42.1875 C21.0112209' +
    '320068,42.1875 20.3120002746582,41.48828125 20.3120002746582,40.625 Z ';

class procedure TGWPlatform.LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.East);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Select), TGamepadButton.Select);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.C), TGamepadButton.LeftShoulder);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.X), TGamepadButton.West);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Y), TGamepadButton.North);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Z), TGamepadButton.RightShoulder);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Mode), TGamepadButton.RightStick);
end;

class function TGWPlatform.Recognize(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  if Context.Archive <> nil then
  begin
    if TGWCartridge.Recognizes(Context.Archive, Context.SourceName) then
      Result := TCoreMatch.Create('GW',
        function: IEmulationCore
        begin
          Result := TGWCoreAdapter.Create(Context.Archive, Context.Storage, Context.RomName, Context.SourceHash);
        end);
    Exit;
  end;
  if TGWCartridge.Recognizes(Context.Stream, Context.SourceName, Context.EffectiveStorage) then
    Result := ImageMatch(Context, 'GW',
      function(const Data: TBytes; Input: TStream): IEmulationCore
      begin
        Result := TGWCoreAdapter.Create(Input, Context.Storage, Context.RomName, Context.SourceName);
      end);
end;

class procedure TGWPlatform.RegisterPlatforms;
begin
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HandheldConsole, 'gw', 'Game N'' Watch', 'G&&W',
    'Nintendo', 'GW MGW LCD Micro Vs', 'gw', ['gw'],
    ['.gw', '.mgw'], '', 'gw', 2, '', 52);
end;

class procedure TGWPlatform.RegisterCore;
begin
  RegisterPlatforms;
  var Registration := TEmulationCoreRegistration.Create('GW', ['.gw', '.mgw']);
  Registration.Add(TCoreLoadStage.Container, 10, Recognize);
  Registration.Add(TCoreLoadStage.Image, 1, Recognize);
  RegisterEmulationCore(Registration);
end;

class procedure TGWPlatform.LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
var
  Config: IEmulatorConfig;
begin
  var C := TGWConfig.Create('');
  Config := C;
  for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
  begin
    Keys[0, B] := C.Keys[B];
    Keys[1, B] := C.Keys2[B];
  end;
end;

class procedure TGWPlatform.RegisterInput;
begin
  var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left,
      TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Select, TEmulatorButton.Start,
      TEmulatorButton.C, TEmulatorButton.X, TEmulatorButton.Y, TEmulatorButton.Z, TEmulatorButton.Mode]);
  Definition.PadDevicesOnly := False;
  Definition.AssignmentButtonOrder := TArray<TEmulatorButton>.Create(
    TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right,
    TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.C, TEmulatorButton.Z,
    TEmulatorButton.Mode, TEmulatorButton.Select, TEmulatorButton.Start, TEmulatorButton.X,
    TEmulatorButton.Y);
  Definition.ButtonNames[TEmulatorButton.Select] := 'Time';
  Definition.ButtonNames[TEmulatorButton.Start] := 'Game A';
  Definition.ButtonNames[TEmulatorButton.C] := 'X';
  Definition.ButtonNames[TEmulatorButton.X] := 'Game B';
  Definition.ButtonNames[TEmulatorButton.Y] := 'Alarm / ACL';
  Definition.ButtonNames[TEmulatorButton.Z] := 'Y';
  Definition.ButtonNames[TEmulatorButton.Mode] := 'Start';
  Definition.LegacyPorts := 2;
  Definition.LegacySection := 'Keys';
  Definition.AfterLegacyBindings := LoadSharedLegacyBindings;
  Definition.UseSharedBindingRules := True;
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput('gw', Definition);
end;

class procedure TGWPlatform.RegisterClient;
begin
  RegisterSettingsPlatform('gw', TSettingsPlatform,
    'Game & Watch can open .gw and .mgw files and catalogued MAME sets. For a catalogued set, ' +
    'keep its artwork and data in the expected archive layout. The SVG screen is part of the ' +
    'game presentation.');
  RegisterPlatformSettingsDevices('gw', TGWSettingsDevices);
  RegisterPlatformDeviceCallouts('gw', TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp('gw', TGWControlsHelp);
  RegisterPlatformSettingsHandler('gw', TPlatformSettingsHandler);
  RegisterPlatformWindowLayout('gw', TPlatformWindowLayout);
  RegisterPlatformSessionHandler('gw', TPlatformSessionHandler);
  RegisterPlatformInputHandler('gw', TPlatformInputHandler);
  RegisterInput;
  RegisterPlatformGamepads('gw', TGamepadGameWatchStandart, []);
  RegisterPlatformPresentation('gw', 'gw', PlatformIcon);
end;

class procedure TGWPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  SetDefaultGWArtworkRenderer(CreateGWArtworkRenderer);
  RegisterCore;
  RegisterClient;
  FRegistered := True;
end;

end.

