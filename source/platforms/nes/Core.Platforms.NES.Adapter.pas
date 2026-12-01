unit Core.Platforms.NES.Adapter;

interface

uses
  Core.InputConfig, Core.Microphone, System.Classes, System.IniFiles,
  System.SysUtils, System.Types, Core.Storage, Core.Emulation,
  Core.Emulation.Types, NES.Emulation, NES.Input, NES.Types, NES.Controller,
  NES.FamicomKeyboardDevice, NES.FamicomDataRecorder, NES.MiraclePianoDevice,
  NES.Options, Core.Netplay;

type
  TNesZapperMask = NES.Types.TNesZapperMask;

  INesSuborKeyboardCore = interface
    ['{F6D1FDF4-156B-4D55-B331-8AD49498A521}']
    function GetUsesSuborKeyboard: Boolean;
    property UsesSuborKeyboard: Boolean read GetUsesSuborKeyboard;
  end;

  INesPeripheralCore = interface
    ['{E2878EE8-4AED-4E93-A006-7DBD5A63ABED}']
    procedure SetSuborKeys(const Keys: TSuborKeys);
    procedure SetFamicomKeys(const Keys: TFamicomKeys);
    function GetFamicomKeys: TFamicomKeys;
    function UsesFamicomKeyboard: Boolean;
    procedure SetPowerPadButtons(const Buttons: TPowerPadButtons);
    function GetSuborKeys: TSuborKeys;
    function GetSuborIndicators: TSuborIndicators;
    function GetPowerPadButtons: TPowerPadButtons;
    function Zapper: TZapper;
    function ReadZapperLight(const Mask: TNesZapperMask; X, Y: Integer): Boolean;
    procedure SetZapperPositionReader(const ReadPosition: TFunc<TPoint>);
    procedure SetZapperTrigger(Pressed: Boolean);
    function UsesPowerPad: Boolean;
    function UsesFcnsController: Boolean;
    function SetGameinisInfrared(Active: Boolean): Boolean;
  end;

  INesMiraclePianoCore = interface
    ['{3F0B21F3-DC5E-455C-A816-4CF08C887E3A}']
    function UsesMiraclePiano: Boolean;
    procedure SetMiracleKeys(const Keys: TMiracleKeys);
    function GetMiracleKeys: TMiracleKeys;
  end;

  INesSenarioCore = interface
    ['{55091B5D-C6B7-4F50-923F-947F7DFA93C8}']
    function GetSenarioLcd(out TopLine, BottomLine: string): Boolean;
  end;

  INesTapeCore = interface
    ['{0A3514F2-7804-45BB-BFD0-2BACD5DE9AD3}']
    function UsesDataRecorder: Boolean;
    function GetTapeState: TTapeState;
    function GetTapeProgress: TTapeProgress;
    procedure TapeCommand(Action: TTapeAction; const FileName: string = '');
  end;

  INesEmulatorConfig = interface(IEmulatorConfig)
    ['{EDE593B6-24DD-4D4E-B4CA-30E4B33D7688}']
    function GetFourScore: Boolean;
    procedure SetFourScore(const Value: Boolean);
    function GetZapperEnabled: Boolean;
    procedure SetZapperEnabled(const Value: Boolean);
    function GetRegion: TRegionOverride;
    procedure SetRegion(const Value: TRegionOverride);
    function GetKeys: TKeyMap;
    procedure SetKeys(const Value: TKeyMap);
    function GetKeys2: TKeyMap;
    procedure SetKeys2(const Value: TKeyMap);
    function GetKeys3: TKeyMap;
    procedure SetKeys3(const Value: TKeyMap);
    function GetKeys4: TKeyMap;
    procedure SetKeys4(const Value: TKeyMap);
    property FourScore: Boolean read GetFourScore write SetFourScore;
    property ZapperEnabled: Boolean read GetZapperEnabled write SetZapperEnabled;
    property Region: TRegionOverride read GetRegion write SetRegion;
    property Keys: TKeyMap read GetKeys write SetKeys;
    property Keys2: TKeyMap read GetKeys2 write SetKeys2;
    property Keys3: TKeyMap read GetKeys3 write SetKeys3;
    property Keys4: TKeyMap read GetKeys4 write SetKeys4;
    function GetFdsBiosFile: string;
    procedure SetFdsBiosFile(const Value: string);
    function GetFdsWriteProtected: Boolean;
    procedure SetFdsWriteProtected(Value: Boolean);
    property FdsBiosFile: string read GetFdsBiosFile write SetFdsBiosFile;
    property FdsWriteProtected: Boolean read GetFdsWriteProtected write SetFdsWriteProtected;
    function GetOptions: TNesOptions;
    procedure SetOptions(const Value: TNesOptions);
    property Options: TNesOptions read GetOptions write SetOptions;
  end;

  TNesEmulatorConfig = class(TEmulatorConfigBase, INesEmulatorConfig)
  private
    FFourScore: Boolean;
    FZapperEnabled: Boolean;
    FRegion: TRegionOverride;
    FFdsBiosFile: string;
    FFdsWriteProtected: Boolean;
    FOptions: TNesOptions;
    FKeys, FKeys2, FKeys3, FKeys4: TKeyMap;
    procedure LoadKeyMap(Ini: TCustomIniFile; const Section: string; var Keys: TKeyMap);
    procedure SaveKeyMap(Ini: TCustomIniFile; const Section: string; const Keys: TKeyMap);
  protected
    procedure LoadCoreSettings(Ini: TCustomIniFile); override;
    procedure SaveCoreSettings(Ini: TCustomIniFile); override;
  public
    constructor Create(const AFileName: string; const Storage: IStorage = nil);
    function GetFourScore: Boolean;
    procedure SetFourScore(const Value: Boolean);
    function GetZapperEnabled: Boolean;
    procedure SetZapperEnabled(const Value: Boolean);
    function GetRegion: TRegionOverride;
    procedure SetRegion(const Value: TRegionOverride);
    function GetKeys: TKeyMap;
    procedure SetKeys(const Value: TKeyMap);
    function GetKeys2: TKeyMap;
    procedure SetKeys2(const Value: TKeyMap);
    function GetKeys3: TKeyMap;
    procedure SetKeys3(const Value: TKeyMap);
    function GetKeys4: TKeyMap;
    procedure SetKeys4(const Value: TKeyMap);
    function GetFdsBiosFile: string;
    procedure SetFdsBiosFile(const Value: string);
    function GetFdsWriteProtected: Boolean;
    procedure SetFdsWriteProtected(Value: Boolean);
    function GetOptions: TNesOptions;
    procedure SetOptions(const Value: TNesOptions);
  end;

  TNesCoreAdapter = class(TInterfacedObject, IEmulationCore, IEmulationLiveSettings, IEmulationInputPorts, IEmulationSnapshotLocation, IEmulationAudioDiagnostics, INesSuborKeyboardCore, INesPeripheralCore, INesTapeCore, INesMiraclePianoCore, INesSenarioCore, IEmulationDiscControl, IEmulationMicrophoneInput, IEmulationAchievements, INetplayCore)
  private
    FThread: TNesEmulationThread;
    FGamepadInput: TEmulatorInput;
    FDendyPads: array[0..3] of Boolean;
    FPresentedLeft, FPresentedTop, FPresentedWidth, FPresentedHeight: Integer;
    FPresentedScale: Integer;
    FNetplayZapperPosition: TFunc<TPoint>;
    FWideFrame: TArray<Cardinal>;
    FConfig: INesEmulatorConfig;
    FFrameNumber: UInt64;
    FError, FAudioError: string;
    FSenarioLcdTop, FSenarioLcdBottom: string;
    procedure ApplyGamepadInput;
    function GetSystemId: string;
    function GetName: string;
    function GetSupportsSnapshots: Boolean;
    function GetUsesSuborKeyboard: Boolean;
  public
    function AchievementROM: TBytes;
    procedure SetAchievementObserver(const Observer: IEmulationAchievementObserver);
    procedure SetMicrophoneSource(const Source: IMicrophoneSource);
    procedure ApplyLiveSettings;
    function GetDiscCount: Integer;
    function GetDiscName(Index: Integer): string;
    function GetDiscIndex: Integer;
    procedure ChangeDisc(Index: Integer);
    procedure OpenDisc(const Location: string);
    procedure EjectDisc;
    constructor Create(const FileName: string; const ConfigFileName: string = ''); overload;
    constructor Create(Stream: TStream; const Storage: IStorage; const RomName: string; const ConfigFileName: string = ''); overload;
    destructor Destroy; override;
    function GetHasCoinAcceptor: Boolean;
    procedure InsertCoin1;
    procedure InsertCoin2;
    property HasCoinAcceptor: Boolean read GetHasCoinAcceptor;
    procedure Start;
    procedure ConfigureNetplay(const Options: TNetplayOptions);
    function IsNetplayActive: Boolean;
    function UsesDataRecorder: Boolean;
    function GetTapeState: TTapeState;
    function GetTapeProgress: TTapeProgress;
    procedure TapeCommand(Action: TTapeAction; const FileName: string = '');
    procedure Stop;
    procedure Pause;
    procedure Resume;
    procedure Reset;
    procedure ApplyInputPorts(const Ports: TCoreInputPorts);
    procedure ClearInput;
    procedure SetKeyState(Code: UInt32; Pressed: Boolean);
    procedure SetGamepadInput(const Input: TEmulatorInput);
    function GetInputState: TEmulatorInput;
    function GetSuborKeys: TSuborKeys;
    function GetSuborIndicators: TSuborIndicators;
    function GetPowerPadButtons: TPowerPadButtons;
    procedure SetSuborKeys(const Keys: TSuborKeys);
    procedure SetFamicomKeys(const Keys: TFamicomKeys);
    function GetFamicomKeys: TFamicomKeys;
    function UsesFamicomKeyboard: Boolean;
    function UsesMiraclePiano: Boolean;
    procedure SetMiracleKeys(const Keys: TMiracleKeys);
    function GetMiracleKeys: TMiracleKeys;
    function GetSenarioLcd(out TopLine, BottomLine: string): Boolean;
    procedure SetPowerPadButtons(const Buttons: TPowerPadButtons);
    function GetSnapshotDirectory: string;
    procedure SaveSnapshot(const Name: string);
    procedure LoadSnapshot(const Name: string);
    function TryGetFrame(out Frame: TEmulatorFrame): Boolean;
    function TakeError: string;
    function TakeAudioError: string;
    function GetConfig: IEmulatorConfig;
    function IsPaused: Boolean;
    function Zapper: TZapper;
    function ReadZapperLight(const Mask: TNesZapperMask; X, Y: Integer): Boolean;
    procedure SetZapperPositionReader(const ReadPosition: TFunc<TPoint>);
    procedure SetZapperTrigger(Pressed: Boolean);
    function UsesPowerPad: Boolean;
    function UsesFcnsController: Boolean;
    function SetGameinisInfrared(Active: Boolean): Boolean;
  end;

function NesUsesSuborKeyboard(const Core: IEmulationCore): Boolean;

implementation

uses
  System.UITypes, NES.Consts;

{ TNesCoreAdapter }

function TNesCoreAdapter.GetDiscCount: Integer;
begin
  Result := FThread.GetDiscCount;
end;

function TNesCoreAdapter.GetDiscName(Index: Integer): string;
begin
  Result := FThread.GetDiscName(Index);
end;

function TNesCoreAdapter.GetDiscIndex: Integer;
begin
  Result := FThread.GetDiscIndex;
end;

procedure TNesCoreAdapter.ChangeDisc(Index: Integer);
begin
  FThread.ChangeDisc(Index);
end;

procedure TNesCoreAdapter.OpenDisc(const Location: string);
begin
  FThread.OpenDisc(Location);
end;

procedure TNesCoreAdapter.EjectDisc;
begin
  FThread.ChangeDisc(-1);
end;

procedure TNesCoreAdapter.SetMicrophoneSource(const Source: IMicrophoneSource);
begin
  FThread.SetMicrophoneSource(Source);
end;

procedure TNesCoreAdapter.ApplyLiveSettings;
begin
  if FThread <> nil then
  begin
    FThread.ConfigureAudio(FConfig.AudioVolume);
    FThread.ConfigureDiskWriteProtection(FConfig.FdsWriteProtected);
    FThread.ConfigureOptions(FConfig.Options);
  end;
end;

function TNesCoreAdapter.UsesMiraclePiano: Boolean;
begin
  Result := FThread.UsesMiraclePiano;
end;

procedure TNesCoreAdapter.SetMiracleKeys(const Keys: TMiracleKeys);
begin
  FThread.SetMiracleKeys(Keys);
end;

function TNesCoreAdapter.GetMiracleKeys: TMiracleKeys;
begin
  Result := FThread.GetMiracleKeys;
end;

function TNesCoreAdapter.UsesDataRecorder: Boolean;
begin
  Result := FThread.UsesDataRecorder;
end;

function TNesCoreAdapter.GetTapeState: TTapeState;
begin
  Result := FThread.GetTapeState;
end;

function TNesCoreAdapter.GetTapeProgress: TTapeProgress;
begin
  Result := FThread.GetTapeProgress;
end;

procedure TNesCoreAdapter.TapeCommand(Action: TTapeAction; const FileName: string);
begin
  FThread.TapeCommand(Action, FileName);
end;

function NesUsesSuborKeyboard(const Core: IEmulationCore): Boolean;
var
  Peripheral: INesSuborKeyboardCore;
begin
  Result := Supports(Core, INesSuborKeyboardCore, Peripheral) and Peripheral.UsesSuborKeyboard;
end;

constructor TNesCoreAdapter.Create(const FileName, ConfigFileName: string);
begin
  var Storage := TStorage.Default;
  var Stream := Storage.OpenRead(FileName);
  try
    Create(Stream, Storage, FileName, ConfigFileName);
  finally
    Stream.Free;
  end;
end;

constructor TNesCoreAdapter.Create(Stream: TStream; const Storage: IStorage; const RomName, ConfigFileName: string);
begin
  inherited Create;
  var CoreStorage := Storage;
  if CoreStorage = nil then
    CoreStorage := TStorage.Default;
  var ConfigPath := ConfigFileName;
  if ConfigPath = '' then
    ConfigPath := CoreStorage.ConfigFile(ROM_SYSTEM_NES);
  FConfig := TNesEmulatorConfig.Create(ConfigPath, CoreStorage);
  FConfig.Load;
  var Ini := CoreStorage.ReadConfig(ConfigPath);
  try
    var Ports := ReadCoreInputPorts(Ini, 'nes');
    for var i := 0 to 3 do
      FDendyPads[i] := Ports.Devices[i] = 'paddendy';
  finally
    Ini.Free;
  end;
  FThread := TNesEmulationThread.Create(Stream, CoreStorage, RomName,
    FConfig.FourScore, FConfig.Region, FConfig.AudioEnabled, FConfig.AudioVolume, '', '', ConfigPath);
  // Select port 2 before starting the worker. A light gun replaces the pad
  // and changes reads even when the trigger is not pressed.
  // Input ports are configured before the worker caches peripheral capabilities.
end;

destructor TNesCoreAdapter.Destroy;
begin
  Stop;
  FThread.Free;
  inherited;
end;

function TNesCoreAdapter.GetInputState: TEmulatorInput;
const
  Mapping: array[TNesButton] of TEmulatorButton =
    (TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Select,
    TEmulatorButton.Start, TEmulatorButton.Up, TEmulatorButton.Down,
    TEmulatorButton.Left, TEmulatorButton.Right);
var
  Buttons, Buttons2: TNesButtons;
begin
  FThread.GetButtons(Buttons, Buttons2);
  Result := Default(TEmulatorInput);
  for var Button := Low(TNesButton) to High(TNesButton) do
  begin
    if Button in Buttons then
      Include(Result.Buttons, Mapping[Button]);
    if Button in Buttons2 then
      Include(Result.Buttons2, Mapping[Button]);
  end;
end;

function TNesCoreAdapter.GetFamicomKeys: TFamicomKeys;
begin
  Result := FThread.GetFamicomKeys;
end;

function TNesCoreAdapter.UsesFamicomKeyboard: Boolean;
begin
  Result := FThread.UsesFamicomKeyboard;
end;

procedure TNesCoreAdapter.SetFamicomKeys(const Keys: TFamicomKeys);
begin
  FThread.SetFamicomKeys(Keys);
end;

function TNesCoreAdapter.GetSuborKeys: TSuborKeys;
begin
  Result := FThread.GetSuborKeys;
end;

function TNesCoreAdapter.GetSuborIndicators: TSuborIndicators;
begin
  Result := FThread.GetSuborIndicators;
end;

function TNesCoreAdapter.GetPowerPadButtons: TPowerPadButtons;
begin
  Result := FThread.GetPowerPadButtons;
end;

procedure TNesCoreAdapter.ApplyGamepadInput;
const
  Mapping: array[TNesButton] of TEmulatorButton =
    (TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.Select, TEmulatorButton.Start,
    TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right);
var
  Pads: array[0..3] of TEmulatorButtons;
  Buttons, TurboButtons: TNesButtons;
begin
  Pads[0] := FGamepadInput.Buttons;
  Pads[1] := FGamepadInput.Buttons2;
  Pads[2] := FGamepadInput.Buttons3;
  Pads[3] := FGamepadInput.Buttons4;
  for var i := 0 to 3 do
  begin
    Buttons := [];
    for var Button := Low(TNesButton) to High(TNesButton) do
      if Mapping[Button] in Pads[i] then
        Include(Buttons, Button);
    TurboButtons := [];
    if FDendyPads[i] then
    begin
      // NES Dendy uses the common pad's extra upper row: X = Turbo B, Y = Turbo A.
      if TEmulatorButton.X in Pads[i] then
        Include(TurboButtons, TNesButton.B);
      if TEmulatorButton.Y in Pads[i] then
        Include(TurboButtons, TNesButton.A);
    end;
    FThread.SetButtons(INPUT_SCREEN_GAMEPAD, i + 1, Buttons, TurboButtons);
  end;
end;

procedure TNesCoreAdapter.ApplyInputPorts(const Ports: TCoreInputPorts);
begin
  ClearInput;
  if FThread <> nil then
    FThread.InputPorts := Ports;
  for var P := 0 to 3 do
    FDendyPads[P] := Ports.Devices[P] = 'paddendy';
  FConfig.FourScore := Ports.FourScore;
end;

procedure TNesCoreAdapter.ClearInput;
begin
  FGamepadInput := Default(TEmulatorInput);
  FThread.ClearInput;
end;

function TNesCoreAdapter.GetSystemId: string;
begin
  Result := ROM_SYSTEM_NES;
end;

function TNesCoreAdapter.GetName: string;
begin
  if GetDiscCount > 0 then
    Result := 'Famicom Disk System'
  else
    Result := ROM_CORE_ID_NES;
end;

function TNesCoreAdapter.GetSupportsSnapshots: Boolean;
begin
  Result := not FThread.IsNetplayActive;
end;

function TNesCoreAdapter.GetHasCoinAcceptor: Boolean;
begin
  Result := FThread.Console.HasCoinAcceptor;
end;

procedure TNesCoreAdapter.InsertCoin1;
begin
  FThread.InsertCoin1;
end;

procedure TNesCoreAdapter.InsertCoin2;
begin
  FThread.InsertCoin2;
end;

function TNesCoreAdapter.GetUsesSuborKeyboard: Boolean;
begin
  Result := FThread.UsesSuborKeyboard;
end;

function TNesCoreAdapter.IsPaused: Boolean;
begin
  Result := FThread.IsPausd;
end;

procedure TNesCoreAdapter.LoadSnapshot(const Name: string);
begin
  FThread.LoadSnapshot(Name);
  FError := '';
end;

procedure TNesCoreAdapter.Pause;
begin
  FThread.RequestPause;
end;

procedure TNesCoreAdapter.Reset;
begin
  FThread.RequestReset;
  FError := '';
end;

procedure TNesCoreAdapter.Resume;
begin
  FThread.RequestResume;
end;

function TNesCoreAdapter.GetSnapshotDirectory: string;
begin
  Result := FThread.SnapshotDirectory;
end;

procedure TNesCoreAdapter.SaveSnapshot(const Name: string);
begin
  FThread.SaveSnapshot(Name);
end;

procedure TNesCoreAdapter.SetGamepadInput(const Input: TEmulatorInput);
begin
  FGamepadInput := Input;
  ApplyGamepadInput;
end;

procedure TNesCoreAdapter.SetKeyState(Code: UInt32; Pressed: Boolean);
begin
  FThread.SetKey(Code, Pressed, FConfig.Keys, FConfig.Keys2, FConfig.Keys3, FConfig.Keys4);
end;

procedure TNesCoreAdapter.SetSuborKeys(const Keys: TSuborKeys);
begin
  FThread.SetSuborKeys(Keys);
end;

procedure TNesCoreAdapter.SetPowerPadButtons(const Buttons: TPowerPadButtons);
begin
  FThread.SetPowerPadButtons(Buttons);
end;

function TNesCoreAdapter.AchievementROM: TBytes;
begin
  Result := FThread.Console.AchievementROM;
end;

procedure TNesCoreAdapter.SetAchievementObserver(const Observer: IEmulationAchievementObserver);
begin
  if not FThread.IsNetplayActive then
    FThread.SetAchievementObserver(Observer);
end;

function TNesCoreAdapter.IsNetplayActive: Boolean;
begin
  Result := FThread.IsNetplayActive;
end;

procedure TNesCoreAdapter.ConfigureNetplay(const Options: TNetplayOptions);
begin
  FThread.ConfigureNetplay(Options);
end;

procedure TNesCoreAdapter.Start;
begin
  // Emulation pause uses requests, not TThread suspension. Start only a new
  // worker so repeated calls preserve both running and paused states.
  if (FThread <> nil) and FThread.Suspended and not FThread.Finished then
    FThread.Start;
end;

procedure TNesCoreAdapter.Stop;
begin
  if (FThread <> nil) and not FThread.Finished then
    FThread.StopAndSave;
end;

function TNesCoreAdapter.TakeError: string;
begin
  Result := FError;
  FError := '';
end;

function TNesCoreAdapter.TakeAudioError: string;
begin
  Result := FAudioError;
  FAudioError := '';
end;

function TNesCoreAdapter.GetConfig: IEmulatorConfig;
begin
  Result := FConfig;
end;

function TNesCoreAdapter.TryGetFrame(out Frame: TEmulatorFrame): Boolean;
var
  NesFrame: TFrameBuffer;
  Status: TEmulationStatus;
begin
  Result := FThread.TakeSnapshot(NesFrame, Status, FWideFrame);
  FSenarioLcdTop := Status.SenarioLcdTop;
  FSenarioLcdBottom := Status.SenarioLcdBottom;
  FAudioError := Status.AudioError;
  if Status.Error <> '' then
    FError := Status.Error;
  if not Result then
    Exit;

  FPresentedLeft := Status.CropLeft;
  FPresentedTop := Status.CropTop;
  FPresentedScale := Status.FrameScale;
  Frame.Width := (NES_WIDTH - Status.CropLeft - Status.CropRight) * FPresentedScale;
  Frame.Height := (NES_HEIGHT - Status.CropTop - Status.CropBottom) * FPresentedScale;
  FPresentedWidth := Frame.Width;
  FPresentedHeight := Frame.Height;
  if FPresentedScale = 2 then
  begin
    SetLength(Frame.Pixels, Frame.Width * Frame.Height);
    for var Y := 0 to Frame.Height - 1 do
    begin
      var Source := (Y + 2 * Status.CropTop) * VT389_WIDTH + 2 * Status.CropLeft;
      Move(FWideFrame[Source], Frame.Pixels[Y * Frame.Width], Frame.Width * SizeOf(Cardinal));
    end;
  end
  else
    CopyNesFrameRows(NesFrame, Frame.Pixels, Status.CropLeft, Status.CropTop, Frame.Width, Frame.Height);
  Inc(FFrameNumber);
  Frame.FrameNumber := FFrameNumber;
  Frame.FramesPerSecond := Status.FramesPerSecond;
end;

function TNesCoreAdapter.ReadZapperLight(const Mask: TNesZapperMask; X, Y: Integer): Boolean;
begin
  Result := (X >= 0) and (Y >= 0) and (X < FPresentedWidth) and (Y < FPresentedHeight);
  if Result then
    Result := TZapper.ReadMask(Mask, X div FPresentedScale + FPresentedLeft, Y div FPresentedScale + FPresentedTop);
end;

function TNesCoreAdapter.Zapper: TZapper;
begin
  Result := FThread.Console.Zapper;
end;

function TNesCoreAdapter.GetSenarioLcd(out TopLine, BottomLine: string): Boolean;
begin
  Result := Zapper.DrawingTablet;
  TopLine := FSenarioLcdTop;
  BottomLine := FSenarioLcdBottom;
end;

procedure TNesCoreAdapter.SetZapperPositionReader(const ReadPosition: TFunc<TPoint>);
begin
  if not Assigned(ReadPosition) then
  begin
    FNetplayZapperPosition := nil;
    if FThread.IsNetplayActive then
      FThread.SetNetplayPointer(Point(-1, -1), False)
    else
    begin
      Zapper.OnReadLight := nil;
      Zapper.OnReadPosition := nil;
    end;
    Exit;
  end;
  var ReadPixel: TFunc<TPoint> := ReadPosition;
  var ReadPpuPosition: TFunc<TPoint> :=
    function: TPoint
    begin
      Result := ReadPixel();
      if (FPresentedScale <= 0) or (Result.X < 0) or (Result.Y < 0) or
        (Result.X >= FPresentedWidth) or (Result.Y >= FPresentedHeight) then
        Exit(TPoint.Create(-1, -1));
      Result.X := Result.X div FPresentedScale + FPresentedLeft;
      Result.Y := Result.Y div FPresentedScale + FPresentedTop;
    end;
  if FThread.IsNetplayActive then
  begin
    FNetplayZapperPosition := ReadPpuPosition;
    Exit;
  end;
  Zapper.OnReadPosition := ReadPpuPosition;
  Zapper.OnReadLight :=
    function(const Mask: TNesZapperMask): Boolean
    begin
      var Pixel: TPoint := ReadPixel();
      Result := ReadZapperLight(Mask, Pixel.X, Pixel.Y);
    end;
end;

procedure TNesCoreAdapter.SetZapperTrigger(Pressed: Boolean);
begin
  if FThread.IsNetplayActive then
  begin
    var Pixel := Point(-1, -1);
    if Assigned(FNetplayZapperPosition) then
      Pixel := FNetplayZapperPosition();
    FThread.SetNetplayPointer(Pixel, Pressed);
  end
  else
    Zapper.TriggerPressed := Pressed;
end;

function TNesCoreAdapter.SetGameinisInfrared(Active: Boolean): Boolean;
begin
  Result := FThread.SetGameinisInfrared(Active);
end;

function TNesCoreAdapter.UsesFcnsController: Boolean;
begin
  Result := FThread.Console.UsesFcnsController;
end;

function TNesCoreAdapter.UsesPowerPad: Boolean;
begin
  Result := FThread.Console.UsesPowerPad;
end;

{ TNesEmulatorConfig }

constructor TNesEmulatorConfig.Create(const AFileName: string; const Storage: IStorage);
begin
  inherited Create(AFileName, Storage);
  FKeys.A := vkZ;
  FKeys.B := vkX;
  FKeys.Select := vkSpace;
  FKeys.Start := vkReturn;
  FKeys.Up := vkUp;
  FKeys.Down := vkDown;
  FKeys.Left := vkLeft;
  FKeys.Right := vkRight;
  FKeys2.A := vkG;
  FKeys2.B := vkH;
  FKeys2.Select := vkT;
  FKeys2.Start := vkY;
  FKeys2.Up := vkW;
  FKeys2.Down := vkS;
  FKeys2.Left := vkA;
  FKeys2.Right := vkD;
  FKeys3.A := vkN;
  FKeys3.B := vkM;
  FKeys3.Select := vkU;
  FKeys3.Start := vkO;
  FKeys3.Up := vkI;
  FKeys3.Down := vkK;
  FKeys3.Left := vkJ;
  FKeys3.Right := vkL;
  FKeys4.A := vkNumpad1;
  FKeys4.B := vkNumpad3;
  FKeys4.Select := vkNumpad7;
  FKeys4.Start := vkNumpad9;
  FKeys4.Up := vkNumpad8;
  FKeys4.Down := vkNumpad5;
  FKeys4.Left := vkNumpad4;
  FKeys4.Right := vkNumpad6;
  FFourScore := True;
  FZapperEnabled := False;
  FRegion := TRegionOverride.Auto;
  FOptions := TNesOptions.Defaults;
end;

function ReadKey(Ini: TCustomIniFile; const Section, Name: string; DefaultValue: UInt32): UInt32;
begin
  Result := ReadEmulatorKey(Ini, Section, Name, DefaultValue);
end;

procedure TNesEmulatorConfig.LoadKeyMap(Ini: TCustomIniFile; const Section: string; var Keys: TKeyMap);
begin
  Keys.A := ReadKey(Ini, Section, 'A', Keys.A);
  Keys.B := ReadKey(Ini, Section, 'B', Keys.B);
  Keys.Select := ReadKey(Ini, Section, 'Select', Keys.Select);
  Keys.Start := ReadKey(Ini, Section, 'Start', Keys.Start);
  Keys.Up := ReadKey(Ini, Section, 'Up', Keys.Up);
  Keys.Down := ReadKey(Ini, Section, 'Down', Keys.Down);
  Keys.Left := ReadKey(Ini, Section, 'Left', Keys.Left);
  Keys.Right := ReadKey(Ini, Section, 'Right', Keys.Right);
end;

procedure TNesEmulatorConfig.SaveKeyMap(Ini: TCustomIniFile; const Section: string; const Keys: TKeyMap);
begin
  Ini.WriteInteger(Section, 'A', Keys.A);
  Ini.WriteInteger(Section, 'B', Keys.B);
  Ini.WriteInteger(Section, 'Select', Keys.Select);
  Ini.WriteInteger(Section, 'Start', Keys.Start);
  Ini.WriteInteger(Section, 'Up', Keys.Up);
  Ini.WriteInteger(Section, 'Down', Keys.Down);
  Ini.WriteInteger(Section, 'Left', Keys.Left);
  Ini.WriteInteger(Section, 'Right', Keys.Right);
end;

procedure TNesEmulatorConfig.LoadCoreSettings(Ini: TCustomIniFile);
begin
  FOptions.Load(Ini);
  FFdsBiosFile := Ini.ReadString('FDS', 'BIOSFile', '').Trim;
  FFdsWriteProtected := Ini.ReadBool('FDS', 'WriteProtected', False);
  FFourScore := Ini.ReadBool('Input', 'FourScore', FFourScore);
  FZapperEnabled := Ini.ReadBool('Input', 'Zapper', False);
  var Region := Ini.ReadString('Video', 'Region', 'Auto');
  if SameText(Region, 'Dendy') then
    FRegion := TRegionOverride.Dendy
  else if SameText(Region, 'PAL') then
    FRegion := TRegionOverride.PAL
  else if SameText(Region, 'NTSC') then
    FRegion := TRegionOverride.NTSC
  else
    FRegion := TRegionOverride.Auto;
  LoadKeyMap(Ini, 'Controls', FKeys);
  LoadKeyMap(Ini, 'Controls2', FKeys2);
  LoadKeyMap(Ini, 'Controls3', FKeys3);
  LoadKeyMap(Ini, 'Controls4', FKeys4);
end;

procedure TNesEmulatorConfig.SaveCoreSettings(Ini: TCustomIniFile);
begin
  FOptions.Save(Ini);
  Ini.WriteString('FDS', 'BIOSFile', FFdsBiosFile);
  Ini.WriteBool('FDS', 'WriteProtected', FFdsWriteProtected);
  Ini.WriteBool('Input', 'FourScore', FFourScore);
  Ini.WriteBool('Input', 'Zapper', FZapperEnabled);
  case FRegion of
    TRegionOverride.Dendy:
      Ini.WriteString('Video', 'Region', 'Dendy');
    TRegionOverride.NTSC:
      Ini.WriteString('Video', 'Region', 'NTSC');
    TRegionOverride.PAL:
      Ini.WriteString('Video', 'Region', 'PAL');
  else
    Ini.WriteString('Video', 'Region', 'Auto');
  end;
  SaveKeyMap(Ini, 'Controls', FKeys);
  SaveKeyMap(Ini, 'Controls2', FKeys2);
  SaveKeyMap(Ini, 'Controls3', FKeys3);
  SaveKeyMap(Ini, 'Controls4', FKeys4);
end;

function TNesEmulatorConfig.GetOptions: TNesOptions;
begin
  Result := FOptions;
end;

procedure TNesEmulatorConfig.SetOptions(const Value: TNesOptions);
begin
  FOptions := Value;
  FOptions.Normalize;
end;

function TNesEmulatorConfig.GetFourScore: Boolean;
begin
  Result := FFourScore;
end;

function TNesEmulatorConfig.GetFdsBiosFile: string;
begin
  Result := FFdsBiosFile;
end;

procedure TNesEmulatorConfig.SetFdsBiosFile(const Value: string);
begin
  FFdsBiosFile := Value.Trim;
end;

function TNesEmulatorConfig.GetFdsWriteProtected: Boolean;
begin
  Result := FFdsWriteProtected;
end;

procedure TNesEmulatorConfig.SetFdsWriteProtected(Value: Boolean);
begin
  FFdsWriteProtected := Value;
end;

function TNesEmulatorConfig.GetZapperEnabled: Boolean;
begin
  Result := FZapperEnabled;
end;

procedure TNesEmulatorConfig.SetZapperEnabled(const Value: Boolean);
begin
  FZapperEnabled := Value;
end;

function TNesEmulatorConfig.GetRegion: TRegionOverride;
begin
  Result := FRegion;
end;

function TNesEmulatorConfig.GetKeys: TKeyMap;
begin
  Result := FKeys;
end;

function TNesEmulatorConfig.GetKeys2: TKeyMap;
begin
  Result := FKeys2;
end;

function TNesEmulatorConfig.GetKeys3: TKeyMap;
begin
  Result := FKeys3;
end;

function TNesEmulatorConfig.GetKeys4: TKeyMap;
begin
  Result := FKeys4;
end;

procedure TNesEmulatorConfig.SetFourScore(const Value: Boolean);
begin
  FFourScore := Value;
end;

procedure TNesEmulatorConfig.SetRegion(const Value: TRegionOverride);
begin
  FRegion := Value;
end;

procedure TNesEmulatorConfig.SetKeys(const Value: TKeyMap);
begin
  FKeys := Value;
end;

procedure TNesEmulatorConfig.SetKeys2(const Value: TKeyMap);
begin
  FKeys2 := Value;
end;

procedure TNesEmulatorConfig.SetKeys3(const Value: TKeyMap);
begin
  FKeys3 := Value;
end;

procedure TNesEmulatorConfig.SetKeys4(const Value: TKeyMap);
begin
  FKeys4 := Value;
end;

end.

