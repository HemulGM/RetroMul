unit RM.Platforms.SG1000;

interface

uses
  FMXInput, Core.Input.Keyboard, Core.EmulatorRegistry, RM.Input,
  System.SysUtils;

type
  TSG1000Platform = class
  strict private
    class var
      FRegistered: Boolean;
    class function Match(Context: TCoreLoadContext; const SystemId: string; const Encoding: string): TCoreMatch; static;
    class function ExtensionHint(Context: TCoreLoadContext): TCoreMatch; static;
    class function Disk(Context: TCoreLoadContext): TCoreMatch; static;
    class procedure RegisterPlatforms; static;
    class procedure RegisterCore; static;
    class procedure RegisterServices; static;
    class procedure RegisterRuntimeServices; static;
    class procedure LoadLegacyKeys(var Keys: TPlatformInputKeyMap); static;
    class procedure LoadSF7000LegacyKeys(var Keys: TPlatformInputKeyMap); static;
    class procedure RegisterInput; static;
    class procedure RegisterClient; static;
    class procedure LoadGamepadPreset(Input: TInputManager; Port: Integer); static;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  RA.Console, RM.Input.Gamepads, RM.Settings.Catalog,
  RM.Platforms.SG1000.Keyboard, Core.PlatformServices,
  Core.Platforms.Sega8.Adapter, Core.Snapshots, System.StrUtils, Core.Emulation,
  Core.Platforms, HW.Sega8.Console, RM.Platforms.SG1000.Settings,
  RM.Platforms.Presentation, RM.Gamepad.Factory, RM.Platforms.SG1000.Gamepads,
  System.UITypes, RM.Input.Runtime, RM.Keyboard.Input, RM.Session.Runtime,
  RM.Keyboard.Session, RM.Window.Layout, RM.Keyboard.Window, RM.Settings.Runtime,
  RM.Keyboard.Settings, RM.ControlsHelp.Content, RM.Settings.Callouts,
  RM.Settings.Devices, System.Classes, System.IniFiles;

const
  SG1000ScreenScraperId = 109;
  PlatformIconOMV =
    'M5,0 L91,0 L96,44 L96,60 L0,60 L0,44 Z M24,6 L65,6 C66.1,6 67,6.9 67,8 L67,12 C67,13.1 66.1,14 ' +
    '65,14 L24,14 C22.9,14 22,13.1 22,12 L22,8 C22,6.9 22.9,6 24,6 Z M77,7 L86,7 L86,12 L77,12 Z ' +
    'M7,19 L89,19 L89,22.5 L7,22.5 Z M11,28 C13.76,28 16,30.24 16,33 C16,35.76 13.76,38 11,38 C8.24,38 ' +
    '6,35.76 6,33 C6,30.24 8.24,28 11,28 Z M11,41 C13.76,41 16,43.24 16,46 C16,48.76 13.76,51 11,51 ' +
    'C8.24,51 6,48.76 6,46 C6,43.24 8.24,41 11,41 Z M21,28 L27,28 L27,33 L21,33 Z M30,28 L36,28 ' +
    'L36,33 L30,33 Z M39,28 L45,28 L45,33 L39,33 Z M48,28 L54,28 L54,33 L48,33 Z M57,28 L63,28 L63,33 ' +
    'L57,33 Z M21,36 L27,36 L27,41 L21,41 Z M30,36 L36,36 L36,41 L30,41 Z M39,36 L45,36 L45,41 L39,41 ' +
    'Z M48,36 L54,36 L54,41 L48,41 Z M57,36 L63,36 L63,41 L57,41 Z M21,44 L27,44 L27,49 L21,49 Z ' +
    'M30,44 L36,44 L36,49 L30,49 Z M39,44 L45,44 L45,49 L39,49 Z M48,44 L54,44 L54,49 L48,49 Z M57,44 ' +
    'L63,44 L63,49 L57,49 Z M74,41 L74,37 C65,32 72,25 77,25 C85,25 88,34 80,37 L80,41 C94,43 92,50 ' +
    '77,50 C62,50 60,43 74,41 Z M4,54 L92,54 L92,57 L4,57 Z';
  PlatformIconSC3000 =
    'M0,5 L5,0 L91,0 L96,5 L96,51 L91,56 L5,56 L0,51 Z M7,6 L29,6 L29,12 L7,12 Z M85,5 C87.21,5 ' +
    '89,6.79 89,9 C89,11.21 87.21,13 85,13 C82.79,13 81,11.21 81,9 C81,6.79 82.79,5 85,5 Z M71,7 ' +
    'L77,7 L77,11 L71,11 Z M7,17 L15,17 L15,22 L7,22 Z M17.5,17 L25.5,17 L25.5,22 L17.5,22 Z M28,17 ' +
    'L36,17 L36,22 L28,22 Z M38.5,17 L46.5,17 L46.5,22 L38.5,22 Z M49,17 L57,17 L57,22 L49,22 Z ' +
    'M59.5,17 L67.5,17 L67.5,22 L59.5,22 Z M70,17 L78,17 L78,22 L70,22 Z M80.5,17 L88.5,17 L88.5,22 ' +
    'L80.5,22 Z M7,26 L14,26 L14,31 L7,31 Z M17.5,26 L24.5,26 L24.5,31 L17.5,31 Z M28,26 L35,26 ' +
    'L35,31 L28,31 Z M38.5,26 L45.5,26 L45.5,31 L38.5,31 Z M49,26 L56,26 L56,31 L49,31 Z M59.5,26 ' +
    'L66.5,26 L66.5,31 L59.5,31 Z M70,26 L77,26 L77,31 L70,31 Z M80.5,26 L87.5,26 L87.5,31 L80.5,31 ' +
    'Z M8.6,34.5 L15.6,34.5 L15.6,39.5 L8.6,39.5 Z M19.1,34.5 L26.1,34.5 L26.1,39.5 L19.1,39.5 Z ' +
    'M29.6,34.5 L36.6,34.5 L36.6,39.5 L29.6,39.5 Z M40.1,34.5 L47.1,34.5 L47.1,39.5 L40.1,39.5 Z ' +
    'M50.6,34.5 L57.6,34.5 L57.6,39.5 L50.6,39.5 Z M61.1,34.5 L68.1,34.5 L68.1,39.5 L61.1,39.5 Z ' +
    'M71.6,34.5 L78.6,34.5 L78.6,39.5 L71.6,39.5 Z M82.1,34.5 L89.1,34.5 L89.1,39.5 L82.1,39.5 Z ' +
    'M7,43 L20,43 L20,49 L7,49 Z M24,43 L67,43 L67,49 L24,49 Z M71,43 L88,43 L88,49 L71,49 Z';
  PlatformIconSF7000 =
    'M50,50 C50,45.7812004089355 53.4375,42.3437995910645 57.6562004089356,42.3437995910645 L58.1249504089356,42.34' +
    '37995910645 L63.4374504089356,28.1247997283936 C61.5624504089356,27.6560497283936 59.6874504089356,27.34354972' +
    '83936 57.8124504089356,27.3435497283936 C45.3124504089355,27.3435497283936 35.3124504089355,37.4995498657227 3' +
    '5.3124504089355,49.8435516357422 C35.3124504089355,51.8747520446777 35.6249504089355,53.7497520446777 36.09370' +
    '04089355,55.4685516357422 L50.3126983642578,50.1560516357422 C50.0001983642578,50.3123016357422 50.00019836425' +
    '78,50.1560516357422 50.0001983642578,49.9998016357422 Z M53.125,50 C53.125,52.5 55.1562004089355,54.375 57.656' +
    '2004089356,54.375 C60.1562004089356,54.375 62.1874008178711,52.3437995910645 62.1874008178711,50 C62.187400817' +
    '8711,47.6562004089355 60.1562004089356,45.4687995910645 57.6562004089356,45.4687995910645 C55.1562004089355,45' +
    '.4687995910645 53.125,47.5 53.125,50 Z M7.8125,19.5310001373291 L7.8125,80.3119964599609 C7.8125,80.4682464599' +
    '609 7.96875,80.4682464599609 7.96875,80.4682464599609 L19.6877498626709,80.4682464599609 L19.6877498626709,19.' +
    '3742446899414 L7.96875,19.3742446899414 L7.8125,19.5304946899414 Z M65.1559982299805,50 C65.1559982299805,54.2' +
    '187995910645 61.7184982299805,57.5 57.4997978210449,57.5 L57.1872978210449,57.5 L51.8747978210449,71.719001770' +
    '0195 C53.7497978210449,72.1877517700195 55.6247978210449,72.5002517700195 57.4997978210449,72.5002517700195 C6' +
    '9.9998016357422,72.5002517700195 79.9998016357422,62.3442535400391 79.9998016357422,50.0002517700195 C79.99980' +
    '16357422,47.969051361084 79.6873016357422,46.094051361084 79.2185516357422,44.3752517700195 L64.9995498657227,' +
    '49.6877517700195 C65.1557998657227,49.6877517700195 65.1557998657227,49.8440017700195 65.1557998657227,50.0002' +
    '517700195 Z M92.0309982299805,19.375 L22.9690017700195,19.375 L22.9690017700195,80.625 L92.0309982299805,80.62' +
    '5 C92.1872482299805,80.625 92.1872482299805,80.625 92.1872482299805,80.46875 L92.1872482299805,19.530750274658' +
    '2 L92.0309982299805,19.3745002746582 Z M57.5,75.625 C43.4379997253418,75.625 31.875,64.0630035400391 31.875,50' +
    ' C31.875,35.9369964599609 43.4370002746582,24.375 57.5,24.375 C71.5630035400391,24.375 83.2809982299805,35.937' +
    '0002746582 83.2809982299805,50 C83.2809982299805,64.0630035400391 71.718994140625,75.625 57.5,75.625 Z M50.780' +
    '9982299805,53.4379997253418 L36.7189979553223,58.5942001342773 C39.0627975463867,64.0630035400391 43.437797546' +
    '3867,68.4380035400391 48.9069976806641,70.7821960449219 L54.0631980895996,56.7201957702637 C52.6569976806641,5' +
    '5.9389457702637 51.5631980895996,54.8451957702637 50.7819976806641,53.4389953613281 Z M66.0940017700195,29.218' +
    '9998626709 L60.937801361084,43.2809982299805 C62.3440017700195,44.0622482299805 63.5940017700195,45.1559982299' +
    '805 64.2190017700195,46.562198638916 L78.281005859375,41.4059982299805 C76.093505859375,35.937198638916 71.718' +
    '505859375,31.4059982299805 66.0930023193359,29.2179985046387 Z ';
  PlatformIconSG1000 =
    'M63.6800003051758,41.8440017700195 C68.0979995727539,40.6799011230469 70.7738037109375,36.0315017700195 69.492' +
    '5003051758,31.6100006103516 C68.3322982788086,27.074800491333 63.7971992492676,24.3952007293701 59.25849914550' +
    '78,25.6803016662598 C54.7232971191406,26.8405017852783 52.1607971191406,31.4928016662598 53.3248977661133,35.9' +
    '143028259277 C54.6100959777832,40.6799011230469 59.4928970336914,43.0041046142578 63.6798973083496,41.84400177' +
    '00195 Z M46.5859985351562,54.5200004577637 C46.0039672851562,55.4496917724609 47.281307220459,56.5004997253418' +
    ' 47.9804992675781,56.9613990783691 C48.6797180175781,57.3090591430664 50.4258003234863,58.00830078125 50.89070' +
    '12939453,57.0746803283691 C53.4493026733398,52.5394821166992 56.0079002380371,48.1254806518555 58.570400238037' +
    '1,43.6996803283691 C57.054801940918,43.2348403930664 55.4258995056152,42.4262809753418 54.2657012939453,41.258' +
    '2817077637 Z M56.5859985351562,51.0317001342773 L52.6329002380371,58.00830078125 C51.4687995910645,60.10600280' +
    '76172 48.793098449707,59.6371994018555 47.0508995056152,58.7036094665527 C45.3087005615234,57.6567077636719 43' +
    '.6758995056152,55.5669097900391 44.8360977172852,53.5864105224609 L48.9063987731934,46.6059112548828 L48.21109' +
    '00878906,46.6059112548828 C42.7462921142578,46.6059112548828 38.2070922851562,51.0278091430664 38.207092285156' +
    '2,56.6059112548828 C38.2070922851562,62.1918106079102 42.7422943115234,66.6139144897461 48.2110900878906,66.61' +
    '39144897461 C53.7930908203125,66.6139144897461 58.215087890625,62.195915222168 58.215087890625,56.605915069580' +
    '1 C58.215087890625,54.5200157165527 57.633056640625,52.7739143371582 56.5861892700195,51.0317153930664 Z M52.2' +
    '812995910645,38.5906982421875 L34.8362998962402,38.5906982421875 C32.2776985168457,38.5906982421875 30.1840000' +
    '152588,40.6804962158203 30.1840000152588,43.2390975952148 L30.1840000152588,69.9890975952148 C30.1840000152588' +
    ',72.5476989746094 32.2778015136719,74.6452941894531 34.8362998962402,74.6452941894531 L61.5862998962402,74.645' +
    '2941894531 C64.1448974609375,74.6452941894531 66.2386016845703,72.5475921630859 66.2386016845703,69.9890975952' +
    '148 L66.2386016845703,42.8910980224609 C65.5393829345703,43.2348480224609 64.8441009521484,43.5864067077637 64' +
    '.1447982788086,43.7035980224609 C62.9846000671387,44.0551567077637 61.8205986022949,44.1684379577637 60.656497' +
    '9553223,44.0551567077637 L57.7502975463867,49.1723556518555 C59.2619972229004,51.2700576782227 60.191696166992' +
    '2,53.8207550048828 60.1916961669922,56.6098556518555 C60.1916961669922,63.2426567077637 54.843994140625,68.589' +
    '8590087891 48.2116966247559,68.5898590087891 C41.5827980041504,68.5898590087891 36.2316970825195,63.2421569824' +
    '219 36.2316970825195,56.6098594665527 C36.2316970825195,49.9848594665527 41.5832977294922,44.6328582763672 48.' +
    '2116966247559,44.6328582763672 C48.7898178100586,44.6328582763672 49.3718948364258,44.6328582763672 49.9577980' +
    '041504,44.7461395263672 L52.8639984130859,39.6289405822754 C52.6335296630859,39.2851905822754 52.5163383483887' +
    ',38.9336318969727 52.2819671630859,38.5898399353027 Z ';

class procedure TSG1000Platform.LoadGamepadPreset(Input: TInputManager; Port: Integer);
begin
  for var Direction := TEmulatorButton.Up to TEmulatorButton.Right do
    AddStandardDirection(Input, Port, PadAction(Port, Direction), Ord(Direction), True);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.A), TGamepadButton.East);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.B), TGamepadButton.South);
  AddStandardButton(Input, Port, PadAction(Port, TEmulatorButton.Start), TGamepadButton.Start);
end;

class function TSG1000Platform.Match(Context: TCoreLoadContext; const SystemId: string; const Encoding: string): TCoreMatch;
begin
  Result := ImageMatch(Context, SystemId,
    function(const Data: TBytes; Input: TStream): IEmulationCore
    begin
      if SystemId = 'sf7000' then
        Result := TSega8CoreAdapter.Create(Input, Context.Storage, Context.RomName, True, Ord(TSGModel.SF7000))
      else if SystemId = 'omv' then
        Result := TSega8CoreAdapter.Create(Input, Context.Storage, Context.RomName, False, Ord(TSGModel.Multivision))
      else
        Result := TSega8CoreAdapter.Create(Input, Context.Storage, Context.RomName, SystemId = 'sc3000');
    end, True, SystemId, Encoding);
end;

function IsMultivisionSource(Context: TCoreLoadContext): Boolean;
begin
  if Context.SelectedPlatform <> '' then
    Exit(SameText(Context.SelectedPlatform, ROM_SYSTEM_OMV));

  // RomName keeps the outer path after SourceName becomes the archive entry.
  var Path := '/' + Context.RomName.ToLower.Replace('\', '/');
  Result := Path.Contains('/omv/');
end;

class function TSG1000Platform.ExtensionHint(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  var SystemId := '';
  var Encoding := Context.HeaderFormat.Encoding;
  if Context.HasExtension(['.sg']) or
    (not Context.HeaderRecognized and (Length(Context.Data) <= $C000) and
    Context.HasExtension(['.sms']) and (Context.SourceName.Contains('(SG-1000)') or
    SameText(ExtractFileName(ExcludeTrailingPathDelimiter(ExtractFilePath(Context.SourceName))), 'sg1000'))) then
  begin
    SystemId := 'sg1000';
    Encoding := '';
  end
  else if Context.HasExtension(['.sc']) then
  begin
    SystemId := 'sc3000';
    Encoding := '';
  end
  else if Context.HasExtension(['.sf7', '.sf', '.dsk']) then
    SystemId := 'sf7000'
  else if Context.HasExtension(['.mv']) or
    (Context.HasExtension(['.bin']) and IsMultivisionSource(Context)) then
  begin
    SystemId := ROM_SYSTEM_OMV;
    Encoding := '';
  end;
  if SystemId <> '' then
    Result := Match(Context, SystemId, Encoding);
end;

class function TSG1000Platform.Disk(Context: TCoreLoadContext): TCoreMatch;
begin
  Result := nil;
  if not Context.HasExtension(['.dsk']) then
    Exit;
  var Bytes := Context.Data;
  var CPC := (Length(Bytes) >= 256) and
    (Context.Signature(0, 'EXTENDED CPC DSK File') or Context.Signature(0, 'MV - CPCEMU Disk-File'));
  var Folder := Context.RomName.ToLower.Replace('\', '/');
  if ((Length(Bytes) = 163840) and not CPC) or
    ((Length(Bytes) >= 512) and CPC and (Bytes[$30] = 40) and (Bytes[$31] = 1) and
    (Bytes[256 + $14] = 1) and (Bytes[256 + $15] = 16)) or
    Folder.Contains('/sf7000/') or Folder.Contains('/sg1000/') or
    Folder.Contains('(sf-7000)') or Folder.Contains('initial program loader') then
  begin
    // Only claim Sega DSKs here; generic +3 DSKs reach the ZX provider.
    var Format := RecognizeEmulationCore(Context, TCoreLoadStage.Header);
    try
      var Encoding := '';
      if Format <> nil then
        Encoding := Format.Format.Encoding;
      Result := Match(Context, 'sf7000', Encoding);
    finally
      Format.Free;
    end;
  end;
end;

class procedure TSG1000Platform.RegisterPlatforms;
begin
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HomeConsole, 'sg1000', 'SG-1000', 'SG-1000',
    'Sega', 'SG1000 SG-1000 II SK-1100', 'sg1000', ['sg1000'],
    ['.sg', '.sms'],
    'SG1000', 'sg1000', 2, '', SG1000ScreenScraperId);
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Computer, 'sc3000', 'SC-3000', 'SC-3000',
    'Sega', 'SC3000 SC-3000H', 'sc3000', ['sc3000', 'sg1000'],
    ['.sc'],
    'SC3000', 'sc3000', 2, 'sg1000', SG1000ScreenScraperId);
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Computer, 'sf7000', 'SF-7000', 'SF-7000',
    'Sega', 'SF7000 floppy', 'sf7000', ['sf7000', 'sg1000'],
    ['.sf7', '.sf', '.dsk'],
    'SF7000', 'sf7000', 2, 'sg1000', SG1000ScreenScraperId);
  TPlatformRegistry.RegisterPlatform(TPlatformKind.HomeConsole, 'omv', 'Multivision', 'Multivision',
    'Tsukuda Original', 'OMV Othello Multivision', 'omv', ['omv', 'multivision', 'sg1000'],
    ['.mv'],
    'Multivision', 'omv', 2, 'sg1000', SG1000ScreenScraperId);
end;

class procedure TSG1000Platform.RegisterCore;
begin
  RegisterPlatforms;
  var Registration := TEmulationCoreRegistration.Create('SG1000', ['.sg', '.sc', '.sf7', '.sf', '.dsk', '.mv', '.sms']);
  Registration.Add(TCoreLoadStage.Image, 25, Disk);
  Registration.Add(TCoreLoadStage.OverrideHint, 10, ExtensionHint);
  Registration.ExtraArchiveCandidate :=
    function(Context: TCoreLoadContext; const Name: string; Size: UInt64): Boolean
    begin
      Result := SameText(ExtractFileExt(Name), '.bin') and
        (((Size = $2000) and Name.ToLower.Contains('initial program loader')) or
        IsMultivisionSource(Context));
    end;
  Registration.ArchiveImageName :=
    function(const Name: string): string
    begin
      Result := Name;
      if Name.ToLower.Contains('initial program loader') then
        Result := ChangeFileExt(Name, '.sf7');
    end;
  RegisterEmulationCore(Registration);
end;

class procedure TSG1000Platform.RegisterServices;
begin
  RegisterSnapshotPolicy('SG1000', TSnapshotPolicy.Create(3));
  RegisterSnapshotPolicy('SC3000', TSnapshotPolicy.Create(3));
  RegisterSnapshotPolicy('SF7000', TSnapshotPolicy.Create(2));
  RegisterSnapshotPolicy('OMV', TSnapshotPolicy.Create(2));
end;

class procedure TSG1000Platform.RegisterRuntimeServices;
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
  RegisterPlatformServices('sg1000', Service);
  RegisterPlatformServices('sc3000', Service);
  RegisterPlatformServices('sf7000', Service);
  RegisterPlatformServices('omv', Service);
end;

class procedure TSG1000Platform.LoadLegacyKeys(var Keys: TPlatformInputKeyMap);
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

class procedure TSG1000Platform.LoadSF7000LegacyKeys(var Keys: TPlatformInputKeyMap);
begin
  LoadLegacyKeys(Keys);
  // Return is a matrix key on the SF-7000. F10 is the separate HOLD input.
  Keys[0, TEmulatorButton.Start] := vkF10;
end;

procedure FilterSF7000Binding(const Binding: TInputBinding; Ini: TCustomIniFile; var Policy: TInputBindingPolicy);
begin
  if (Binding.Action = PadAction(0, TEmulatorButton.Start)) and
    (Binding.DeviceId = SystemKeyboardId) and (Binding.Kind = TInputElementKind.Key) and
    (Binding.Code = HostKeyToHid(vkReturn)) and Ini.ReadBool('Ports', 'KeyboardEnabled', True) then
    Policy.Enabled := False;
end;

class procedure TSG1000Platform.RegisterInput;
begin
  var Definition := TPlatformInputDefinition.Create([TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left,
      TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Start]);
  Definition.LegacyPorts := 2;
  Definition.LegacySection := 'Keys';
  Definition.AfterLegacyBindings := LoadSharedLegacyBindings;
  Definition.UseSharedBindingRules := True;
  Definition.LoadLegacyKeys := LoadLegacyKeys;
  Definition.LoadGamepadPreset := LoadGamepadPreset;
  RegisterPlatformInput('sg1000', Definition);
  Definition.LegacyButtons := [];
  RegisterPlatformInput('sc3000', Definition);
  Definition.LegacyButtons := Definition.Buttons;
  RegisterPlatformInput('omv', Definition);
  Definition.LoadLegacyKeys := LoadSF7000LegacyKeys;
  Definition.FilterBinding := FilterSF7000Binding;
  RegisterPlatformInput('sf7000', Definition);
end;

class procedure TSG1000Platform.RegisterClient;
begin
  RegisterSettingsProfile('SG1000', TSG1000Settings,
    'Choose the folder for the correct machine. SC-3000 uses computer-style keyboard input. ' +
    'SF-7000 disks can boot with the built-in IPL.');
  RegisterSettingsProfile('SC3000', TSC3000Settings,
    'Choose the folder for the correct machine. SC-3000 uses computer-style keyboard input. ' +
    'SF-7000 disks can boot with the built-in IPL.');
  RegisterSettingsProfile('SF7000', TSF7000Settings,
    'Choose the folder for the correct machine. SC-3000 uses computer-style keyboard input. ' +
    'SF-7000 disks can boot with the built-in IPL.');
  RegisterSettingsProfile('Multivision', TMultivisionSettings,
    'Choose the folder for the correct machine. SC-3000 uses computer-style keyboard input. ' +
    'SF-7000 disks can boot with the built-in IPL.');
  RegisterPlatformKeyboard('sg1000', TSGKeyboard);
  RegisterPlatformKeyboard('sc3000', TSGKeyboard);
  RegisterPlatformKeyboard('sf7000', TSGKeyboard);
  RegisterPlatformKeyboard('omv', TSGKeyboard);
  RegisterPlatformSettingsDevices('sg1000', TPlatformSettingsDevices);
  RegisterPlatformSettingsDevices('sc3000', TPlatformSettingsDevices);
  RegisterPlatformSettingsDevices('sf7000', TPlatformSettingsDevices);
  RegisterPlatformSettingsDevices('omv', TPlatformSettingsDevices);
  RegisterPlatformDeviceCallouts('sg1000', TPlatformDeviceCallouts);
  RegisterPlatformDeviceCallouts('sc3000', TPlatformDeviceCallouts);
  RegisterPlatformDeviceCallouts('sf7000', TPlatformDeviceCallouts);
  RegisterPlatformDeviceCallouts('omv', TPlatformDeviceCallouts);
  RegisterPlatformControlsHelp('sg1000', TPlatformControlsHelp);
  RegisterPlatformControlsHelp('sc3000', TPlatformControlsHelp);
  RegisterPlatformControlsHelp('sf7000', TPlatformControlsHelp);
  RegisterPlatformControlsHelp('omv', TPlatformControlsHelp);
  RegisterPlatformSettingsHandler('sg1000', TKeyboardSettingsHandler);
  RegisterPlatformSettingsHandler('sc3000', TKeyboardSettingsHandler);
  RegisterPlatformSettingsHandler('sf7000', TKeyboardSettingsHandler);
  RegisterPlatformSettingsHandler('omv', TKeyboardSettingsHandler);
  RegisterPlatformWindowLayout('sg1000', TKeyboardWindowLayout);
  RegisterPlatformWindowLayout('sc3000', TKeyboardWindowLayout);
  RegisterPlatformWindowLayout('sf7000', TKeyboardWindowLayout);
  RegisterPlatformWindowLayout('omv', TKeyboardWindowLayout);
  RegisterPlatformSessionHandler('sg1000', TKeyboardSessionHandler);
  RegisterPlatformSessionHandler('sc3000', TKeyboardSessionHandler);
  RegisterPlatformSessionHandler('sf7000', TKeyboardSessionHandler);
  RegisterPlatformSessionHandler('omv', TKeyboardSessionHandler);
  RegisterPlatformInputHandler('sg1000', TKeyboardInputHandler);
  RegisterPlatformInputHandler('sc3000', TKeyboardInputHandler);
  RegisterPlatformInputHandler('sf7000', TKeyboardInputHandler);
  RegisterPlatformInputHandler('omv', TKeyboardInputHandler);
  RegisterInput;
  RegisterPlatformGamepads('sg1000', TGamepadSG1000Standart, []);
  RegisterPlatformGamepads('sc3000', TGamepadSC3000Standart, []);
  RegisterPlatformGamepads('sf7000', TGamepadSF7000Standart, []);
  RegisterPlatformGamepads('omv', TGamepadMultivisionStandart, []);
  RegisterPlatformPresentation('sg1000', 'sg1000', PlatformIconSG1000);
  RegisterPlatformPresentation('sc3000', 'sc3000', PlatformIconSC3000);
  RegisterPlatformPresentation('sf7000', 'sf7000', PlatformIconSF7000);
  RegisterPlatformPresentation('omv', 'omv', PlatformIconOMV);
end;

class procedure TSG1000Platform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterRuntimeServices;
  RegisterServices;
  RegisterCore;
  RegisterClient;
  FRegistered := True;
  RegisterPlatformAchievementMedia('sg1000', RAConsoleSG1000, TPlatformRegistry.Require('sg1000').Extensions);
end;

end.

