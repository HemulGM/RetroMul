unit Core.Platforms.GC.Adapter;

interface

{$I ..\..\Core.Definitions.Inc}

uses
  System.Classes, System.SysUtils, System.IniFiles, System.SyncObjs,
  Core.Emulation, Core.Emulation.Types, Core.Storage, Core.InputConfig,
  Core.PerformanceHints, Core.Snapshots, PCM.Audio, Core.Audio.Output,
  GC.Machine, GC.Disc, GC.Video, GC.Interfaces, GC.EXI, GC.Broadband, GC.GBA,
  Core.Microphone, Core.Input.Keyboard, GC.GX.Backend{$IFDEF VULKAN_PRESENT},
  GC.GX.VulkanTextures, RM.Vulkan.Compute, Core.Emulation.Vulkan{$ENDIF};

const
  GCSystemId = 'gamecube';
  GCCoreId = 'GameCube';
  GCLaunchError = 'GameCube emulation stopped. Details: %s';
  GCDirectImageRequired = 'Open a GameCube ISO, GCM, GCZ, CISO, WIA or RVZ file directly.';
  GCMemoryCardA = 'Memory card A';
  GCMemoryCardB = 'Memory card B';
  GCMemoryCardHint = 'Connect a virtual memory card. Reopen the image to apply.';
  GCMemoryCardSection = 'MemoryCards';
  GCMemoryCardKeys: array[0..1] of string = ('SlotA', 'SlotB');
  GCVulkanTexturesKey = 'VulkanTextures';
  {$IF Defined(MSWINDOWS) and Defined(CPUX64)}
  GCDefaultVulkanTextures = True;
  GCDefaultNativeCPU = True;
  {$ELSE}
  GCDefaultVulkanTextures = False;
  GCDefaultNativeCPU = False;
  {$ENDIF}
  GCIPLPathKey = 'IPL';
  GCDSPROMKey = 'DSPInstructionROM';
  GCDSPCoefKey = 'DSPCoefficientROM';
  GCDSPRecompilerKey = 'DSPRecompiler';
  GCDSPThreadKey = 'DSPThread';
  GCBroadbandPeerKey = 'BroadbandPeer';
  GCBroadbandPortKey = 'BroadbandPort';
  GCBroadbandDefaultPort = 6590;
  GCJoyBusPortKey = 'JoyBusPort';
  GCJoyBusROMKey = 'JoyBusROM';
  GCJoyBusBIOSKey = 'JoyBusBIOS';
  GCNativeCPUKey = 'NativeCPU';
  GCCachedCPUKey = 'CachedCPU';
  GCNativeCPULabel = 'GameCube CPU recompiler (experimental)';
  GCNativeCPUHint = 'Compile frequently executed GameCube CPU instructions. Performance varies by game. Reopen the image to apply.';
  GCMicrophoneKey = 'MicrophoneSlot';
  GCSpeedForcePort = 'speed-force';
  GCSpeedForceLabel = 'Logitech Speed Force steering wheel';
  GCBongosPort = 'bongos';
  GCBongosLabel = 'DK Bongos';
  GCDanceMatPort = 'dance-mat';
  GCDanceMatLabel = 'GameCube dance mat';
  GCKeyboardPort = 'keyboard';
  GCKeyboardLabel = 'GameCube ASCII keyboard';
  GCWaveBirdPort = 'pad-wavebird';
  GCWaveBirdLabel = 'Nintendo WaveBird';
  GCWaveBirdReceiverPort = 'wavebird-receiver';
  GCWaveBirdReceiverLabel = 'WaveBird receiver only';

type
  TGameCubeConfig = class(TEmulatorConfigBase)
  private
    FVideoMode: TGameCubeVideoMode;
    FIPLPath, FDSPROMPath, FDSPCoefPath: string;
    FDSPRecompiler, FDSPThread: Boolean;
    FBroadbandPeer, FJoyBusROMPath, FJoyBusBIOSPath: string;
    FBroadbandPort, FJoyBusPort: Integer;
    FMicrophoneSlot: TGameCubeMicrophoneSlot;
    FCards: array[0..1] of Boolean;
    FRumble, FVulkanTextures, FNativeCPU, FCachedCPU: Boolean;
  protected
    procedure LoadCoreSettings(Ini: TCustomIniFile); override;
    procedure SaveCoreSettings(Ini: TCustomIniFile); override;
  public
    constructor Create(const FileName: string; const Storage: IStorage);
  end;

  TGameCubeTranslate = reference to function(const Key: string): string;

  TGameCubeCSticks = array[0..3, 0..1] of SmallInt;

  IGameCubeControllerInput = interface
    ['{15EBC9D4-FE54-4A62-874B-A4F85F623E7A}']
    procedure SetCSticks(const Sticks: TGameCubeCSticks);
  end;

  IGameCubeMicrophoneButton = interface
    ['{37111793-69F9-4564-9264-30855FF87A0D}']
    procedure SetMicrophoneButton(Pressed: Boolean);
  end;

  TGameCubeCoreAdapter = class(TInterfacedObject, IEmulationCore, IEmulationInputPorts, IGameCubeControllerInput, IEmulationAudioDiagnostics, IEmulationSnapshotLocation, IEmulationRumblePorts, IEmulationLiveSettings, IEmulationAchievements, IEmulationMicrophoneInput, IGameCubeMicrophoneButton, IEmulationKeyboard, IEmulationDiscControl{$IFDEF VULKAN_PRESENT}, IEmulationVulkanOutput{$ENDIF})
  private
    type
      TMedia = record
        Location, Name: string;
        Disc: TGameCubeDisc;
      end;

      TWorker = class(TAchievementWorker)
      private
        FOwner: TGameCubeCoreAdapter;
        FInputPortsCommand: TInputPortsCommand;
        FOutputRate: TGameCubeFrameRate;
        FAudio: TPCMAudio;
        FAudioRate, FAudioUsed: Integer;
        FAudioFailed: Boolean;
        FCapture: IMicrophoneSource;
        FMicrophoneOpenAttempted: Boolean;
        FAudioSamples: array[0..1023] of SmallInt;
        procedure UpdateMicrophone(Machine: TGameCubeMachine; const Source: IMicrophoneSource; Running, Overridden, Pressed: Boolean);
        procedure UpdateControllers(Machine: TGameCubeMachine; const Input: TEmulatorInput; const Sticks: TGameCubeCSticks; const Ports: TCoreInputPorts; KeyboardPorts: Byte; const KeyboardKeys: TGameCubeKeyboardKeys);
        procedure ConnectInputPorts(const Ports: TCoreInputPorts);
        procedure SubmitBufferedAudio;
        procedure SubmitPCM(const Samples: array of SmallInt; Rate: Integer);
        procedure ClearAudio;
        procedure ReportError(const MessageText: string);
        procedure CheckTerminated;
        procedure CheckSnapshotTerminated;
        function ScanFrame(Machine: TGameCubeMachine; out Frame: TEmulatorFrame): Boolean;
        procedure PublishFrame(const Frame: TEmulatorFrame); overload;
      {$IFDEF VULKAN_PRESENT}
        procedure PublishFrame(const Frame: TEmulatorFrame; const PackedXFB: TGameCubeXFBFrame; DirectId: UInt64); overload;
      {$ENDIF}
        procedure PresentVideoField(Machine: TGameCubeMachine);
        procedure Snapshot(const Name: string; Loading: Boolean);
        procedure HashImage;
        procedure ApplyMediaRequest;
      protected
        procedure RunMachine(Hints: TEmulationPerformanceHints);
        procedure Execute; override;
      public
        constructor Create(Owner: TGameCubeCoreAdapter);
        destructor Destroy; override;
        procedure ApplyInputPorts(const Ports: TCoreInputPorts);
      end;
  private
    FInput: TEmulatorInput;
    FCSticks: TGameCubeCSticks;
    FPorts: TCoreInputPorts;
    FKeyboardPorts: Byte;
    FHostKeys, FScreenKeys: THostKeyboardKeys;
    FKeyboardKeys: TGameCubeKeyboardKeys;
    FStream: TStream;
    FMedia: TArray<TMedia>;
    FMediaDone: TEvent;
    FDiscIndex, FRequestedDisc: Integer;
    FMediaRequested: Boolean;
    FMediaError: string;
    FMachine: TGameCubeMachine;
    FWorker: TWorker;
    FLock, FLifecycle: TCriticalSection;
    FSnapshots: TSnapshotQueue;
    FSnapshotDirectory: string;
    FImageHash, FIPL, FDSPROM, FDSPCoef: TBytes;
    FConfig: IEmulatorConfig;
    FSettings: TGameCubeConfig;
    FBroadbandLink: IGameCubeEthernetLink;
    FBroadbandMAC: TGameCubeMAC;
    FJoyBusLink: IGameCubeJoyBusDevice;
    FJoyBusPort: Integer;
    FIntegratedGBA: TGameCubeLocalGBA;
    FJoyBusROM, FJoyBusBIOS: TBytes;
    FFrame: TEmulatorFrame;
    {$IFDEF VULKAN_PRESENT}
    FDisplay: IGameCubeDisplayDevice;
    FDirectSurface: IGXDeviceFrame;
    FDirectId, FPendingDirectId: UInt64;
    FPendingXFB: TGameCubeXFBFrame;
    {$ENDIF}
    FFramePending, FPaused, FReset: Boolean;
    FError, FAudioError: string;
    FStorage: IStorage;
    FCardPaths: array[0..1] of string;
    FVolatileCards: array[0..1] of Boolean;
    FVulkanTexturesEnabled, FNativeCPUEnabled, FCachedCPUEnabled: Boolean;
    FAllowHostMicrophone, FMicrophoneOverridden, FMicrophoneButton: Boolean;
    FMicrophoneSource: IMicrophoneSource;
    FRumbleEnabled, FRumbleFlush: Boolean;
    FRumbleSample: TGameCubeMotorSample;
    FTranslate: TGameCubeTranslate;
    procedure SetInputPortsLocked(const Ports: TCoreInputPorts);
    procedure RebuildKeyboardReport;
    procedure FlushCards;
    procedure RequestDisc(Index: Integer);
    procedure RefreshDiscIndex;
    function ResolveMedia(Identity: UInt64): TGameCubeDisc;
    procedure ClearRumble;
    procedure PublishRumble(const Sample: TGameCubeMotorSample);
    function Text(const Key: string): string;
  public
    constructor Create(Input: TStream; const Storage: IStorage; const RomName: string; const Translate: TGameCubeTranslate);
    destructor Destroy; override;
    function GetName: string;
    function GetSystemId: string;
    function GetSupportsSnapshots: Boolean;
    function GetSnapshotDirectory: string;
    function GetHasCoinAcceptor: Boolean;
    procedure InsertCoin1;
    procedure InsertCoin2;
    function GetDiscCount: Integer;
    function GetDiscName(Index: Integer): string;
    function GetDiscIndex: Integer;
    procedure ChangeDisc(Index: Integer);
    procedure OpenDisc(const Location: string);
    procedure EjectDisc;
    procedure Start;
    procedure Stop;
    procedure Pause;
    procedure Resume;
    procedure Reset;
    procedure ClearInput;
    procedure SetKeyState(Code: UInt32; Pressed: Boolean);
    procedure SetScreenKeys(const Keys: THostKeyboardKeys);
    function GetHasKeyboard: Boolean;
    procedure SetGamepadInput(const Input: TEmulatorInput);
    procedure SetCSticks(const Sticks: TGameCubeCSticks);
    procedure SetMicrophoneButton(Pressed: Boolean);
    procedure SetMicrophoneSource(const Source: IMicrophoneSource);
    function GetInputState: TEmulatorInput;
    procedure ApplyInputPorts(const Ports: TCoreInputPorts);
    procedure ApplyLiveSettings;
    procedure ReadRumbleLevels(out Levels: TEmulationRumbleLevels);
    function AchievementROM: TBytes;
    procedure SetAchievementObserver(const Observer: IEmulationAchievementObserver);
    procedure SaveSnapshot(const Name: string);
    procedure LoadSnapshot(const Name: string);
    function TryGetFrame(out Frame: TEmulatorFrame): Boolean;
    {$IFDEF VULKAN_PRESENT}
    function ConfigureDirectOutput(AdapterLUID: UInt64): Boolean;
    function TryGetVideoFrame(out Video: TEmulationVideoFrame): Boolean;
    function TryPresentDirectFrame(DirectId: UInt64; const Consumer: TVulkanFrameConsumer): Boolean;
    {$ENDIF}
    function TakeError: string;
    function TakeAudioError: string;
    function GetConfig: IEmulatorConfig;
    function IsPaused: Boolean;
  end;

function GameCubeKeyboardPortMask(const Ports: TCoreInputPorts): Byte;

implementation

uses
  GC.DSP.LLE,
  {$IF (Defined(MSWINDOWS) or Defined(LINUX)) and Defined(CPUX64)}
  RM.Vulkan.Loader,
  {$ENDIF}
  System.UITypes, System.Math, System.Diagnostics, System.IOUtils, System.Hash,
  Core.SavePaths, GC.Audio, GC.Broadband.Transport, GC.LinkTransport;

const
  VideoModeNames: array[TGameCubeVideoMode] of string = ('auto', 'ntsc', 'pal');
  MicrophoneSlots: array[TGameCubeMicrophoneSlot] of string = ('off', 'a', 'b');
  ButtonBits: array[TEmulatorButton] of Word = ($0008, $0004, $0001, $0002,
    $0100, $0200, 0, $1000, $0040, $0400, $0800, $0020, $0010);
  CPUClock = 486000000;
  MaxSliceCycles = 262144;
  RumbleSampleInterval = 8;

function GameCubeKeyboardPortMask(const Ports: TCoreInputPorts): Byte;
begin
  Result := 0;
  for var Port := 0 to 3 do
    if SameText(Ports.Devices[Port], GCKeyboardPort) then
      Result := Result or Byte(1 shl Port);
end;

function GameCubeKeyCode(Code: Byte): Byte;
begin
  case Code of
    vkHome:
      Result := $06;
    vkEnd:
      Result := $07;
    vkPrior:
      Result := $08;
    vkNext:
      Result := $09;
    vkScroll:
      Result := $0A;
    vkA..vkZ:
      Result := $10 + Code - vkA;
    vk1..vk9:
      Result := $2A + Code - vk1;
    vkNumPad1..vkNumPad9:
      Result := $2A + Code - vkNumPad1;
    vk0, vkNumPad0:
      Result := $33;
    vkMinus, vkSubtract:
      Result := $34;
    vkEqual:
      Result := $35;
    vkBackslash:
      Result := $36;
    vkSnapshot, vkPause:
      Result := $37;
    vkLeftBracket:
      Result := $38;
    vkSemicolon, vkAdd:
      Result := $39;
    vkQuote, vkMultiply:
      Result := $3A;
    vkRightBracket:
      Result := $3B;
    vkComma:
      Result := $3C;
    vkPeriod, vkDecimal:
      Result := $3D;
    vkSlash, vkDivide:
      Result := $3E;
    vkOem102:
      Result := $3F;
    vkF1..vkF12:
      Result := $40 + Code - vkF1;
    vkEscape:
      Result := $4C;
    vkInsert:
      Result := $4D;
    vkDelete:
      Result := $4E;
    vkTilde:
      Result := $4F;
    vkBack:
      Result := $50;
    vkTab:
      Result := $51;
    vkCapital:
      Result := $53;
    vkShift, vkLShift:
      Result := $54;
    vkRShift:
      Result := $55;
    vkControl, vkLControl, vkRControl:
      Result := $56;
    vkMenu, vkLMenu, vkRMenu:
      Result := $57;
    vkLWin:
      Result := $58;
    vkSpace:
      Result := $59;
    vkRWin:
      Result := $5A;
    vkApps:
      Result := $5B;
    vkLeft:
      Result := $5C;
    vkDown:
      Result := $5D;
    vkUp:
      Result := $5E;
    vkRight:
      Result := $5F;
    vkReturn:
      Result := $61;
  else
    Result := 0;
  end;
end;

constructor TGameCubeConfig.Create(const FileName: string; const Storage: IStorage);
begin
  inherited Create(FileName, Storage);
  FCards[0] := True;
  FRumble := True;
  FVulkanTextures := GCDefaultVulkanTextures;
  FNativeCPU := GCDefaultNativeCPU;
end;

procedure TGameCubeConfig.LoadCoreSettings(Ini: TCustomIniFile);
begin
  for var Slot := 0 to 1 do
    FCards[Slot] := Ini.ReadBool(GCMemoryCardSection, GCMemoryCardKeys[Slot], Slot = 0);
  FMicrophoneSlot := TGameCubeMicrophoneSlot.Disconnected;
  var SlotName := Ini.ReadString('Hardware', GCMicrophoneKey, 'off');
  for var Slot := Low(TGameCubeMicrophoneSlot) to High(TGameCubeMicrophoneSlot) do
    if SameText(SlotName, MicrophoneSlots[Slot]) then
      FMicrophoneSlot := Slot;
  FRumble := Ini.ReadBool('Peripherals', 'Rumble', True);
  FVulkanTextures := Ini.ReadBool('Hardware', GCVulkanTexturesKey, GCDefaultVulkanTextures);
  FNativeCPU := Ini.ReadBool('Hardware', GCNativeCPUKey, GCDefaultNativeCPU);
  FCachedCPU := Ini.ReadBool('Hardware', GCCachedCPUKey, False);
  FIPLPath := Ini.ReadString('Hardware', GCIPLPathKey, '');
  FDSPROMPath := Ini.ReadString('Hardware', GCDSPROMKey, '');
  FDSPCoefPath := Ini.ReadString('Hardware', GCDSPCoefKey, '');
  FDSPRecompiler := Ini.ReadBool('Hardware', GCDSPRecompilerKey, False);
  FDSPThread := Ini.ReadBool('Hardware', GCDSPThreadKey, False);
  FBroadbandPeer := Trim(Ini.ReadString('Hardware', GCBroadbandPeerKey, ''));
  FBroadbandPort := EnsureRange(Ini.ReadInteger('Hardware', GCBroadbandPortKey, GCBroadbandDefaultPort), 1, 65535);
  FJoyBusPort := EnsureRange(Ini.ReadInteger('Hardware', GCJoyBusPortKey, 0), 0, 4);
  FJoyBusROMPath := Ini.ReadString('Hardware', GCJoyBusROMKey, '');
  FJoyBusBIOSPath := Ini.ReadString('Hardware', GCJoyBusBIOSKey, '');
  FVideoMode := TGameCubeVideoMode.Automatic;
  var Name := Ini.ReadString('Hardware', 'VideoMode', 'auto');
  for var Mode := Low(TGameCubeVideoMode) to High(TGameCubeVideoMode) do
    if SameText(Name, VideoModeNames[Mode]) then
      FVideoMode := Mode;
end;

procedure TGameCubeConfig.SaveCoreSettings(Ini: TCustomIniFile);
begin
  Ini.WriteString('Hardware', 'VideoMode', VideoModeNames[FVideoMode]);
  Ini.WriteString('Hardware', GCMicrophoneKey, MicrophoneSlots[FMicrophoneSlot]);
  Ini.WriteBool('Hardware', GCVulkanTexturesKey, FVulkanTextures);
  Ini.WriteBool('Hardware', GCNativeCPUKey, FNativeCPU);
  Ini.WriteBool('Hardware', GCCachedCPUKey, FCachedCPU);
  Ini.WriteString('Hardware', GCIPLPathKey, FIPLPath);
  Ini.WriteString('Hardware', GCDSPROMKey, FDSPROMPath);
  Ini.WriteString('Hardware', GCDSPCoefKey, FDSPCoefPath);
  Ini.WriteBool('Hardware', GCDSPRecompilerKey, FDSPRecompiler);
  Ini.WriteBool('Hardware', GCDSPThreadKey, FDSPThread);
  Ini.WriteString('Hardware', GCBroadbandPeerKey, FBroadbandPeer);
  Ini.WriteInteger('Hardware', GCBroadbandPortKey, FBroadbandPort);
  Ini.WriteInteger('Hardware', GCJoyBusPortKey, FJoyBusPort);
  Ini.WriteString('Hardware', GCJoyBusROMKey, FJoyBusROMPath);
  Ini.WriteString('Hardware', GCJoyBusBIOSKey, FJoyBusBIOSPath);
  for var Slot := 0 to 1 do
    Ini.WriteBool(GCMemoryCardSection, GCMemoryCardKeys[Slot], FCards[Slot]);
  Ini.WriteBool('Peripherals', 'Rumble', FRumble);
end;

function StickAxis(Value: SmallInt): Byte;
begin
  Result := Byte((Integer(Value) + 32768) shr 8);
end;

function PadState(const Input: TEmulatorInput; const CSticks: TGameCubeCSticks; Port: Integer; const Device: string; out Kind: TGameCubeControllerKind): TGameCubePadState;

  function Axis(Value: Integer): Byte;
  begin
    // The GameCube stick bindings use +/- 96 counts. Use the full wheel and pedal range.
    if Kind = TGameCubeControllerKind.SpeedForce then
      Value := Value * 4 div 3;
    Result := StickAxis(SmallInt(EnsureRange(Value, -32768, 32767)));
  end;

begin
  Result := Default(TGameCubePadState);
  Kind := TGameCubeControllerKind.Pad;
  if SameText(Device, GCSpeedForcePort) then
    Kind := TGameCubeControllerKind.SpeedForce
  else if SameText(Device, GCBongosPort) then
    Kind := TGameCubeControllerKind.Bongos
  else if SameText(Device, GCDanceMatPort) then
    Kind := TGameCubeControllerKind.DanceMat
  else if SameText(Device, GCWaveBirdPort) or SameText(Device, GCWaveBirdReceiverPort) then
    Kind := TGameCubeControllerKind.WaveBird;
  Result.Connected := not (SameText(Device, 'none') or SameText(Device, GCWaveBirdReceiverPort));
  if not Result.Connected then
    Exit;
  for var Button := Low(TEmulatorButton) to High(TEmulatorButton) do
    if Input.DigitalButton(Port, Button) then
      Result.Buttons := Result.Buttons or ButtonBits[Button];
  Result.StickX := 128;
  Result.StickY := 128;
  if Input.Analog[Port].Valid then
  begin
    Result.StickX := Axis(Input.Analog[Port].X);
    Result.StickY := Axis(-Integer(Input.Analog[Port].Y));
  end;
  Result.CStickX := StickAxis(CSticks[Port, 0]);
  Result.CStickY := Axis(CSticks[Port, 1]);
  Result.TriggerL := Byte(Round(Input.ButtonAmount(Port, TEmulatorButton.C) * 255));
  Result.TriggerR := Byte(Round(Input.ButtonAmount(Port, TEmulatorButton.Z) * 255));
  if Result.TriggerL >= 230 then
    Result.Buttons := Result.Buttons or $0040;
  if Result.TriggerR >= 230 then
    Result.Buttons := Result.Buttons or $0020;
end;

constructor TGameCubeCoreAdapter.TWorker.Create(Owner: TGameCubeCoreAdapter);
begin
  inherited Create(True);
  FOwner := Owner;
  FreeOnTerminate := False;
  FInputPortsCommand := TInputPortsCommand.Create;
  FInputPortsCommand.Apply(nil, Owner.FPorts);
end;

destructor TGameCubeCoreAdapter.TWorker.Destroy;
begin
  FInputPortsCommand.Free;
  inherited;
end;

procedure TGameCubeCoreAdapter.TWorker.ApplyInputPorts(const Ports: TCoreInputPorts);
begin
  FInputPortsCommand.Apply(Self, Ports);
end;

procedure TGameCubeCoreAdapter.TWorker.CheckTerminated;
begin
  if Terminated then
    Abort;
end;

procedure TGameCubeCoreAdapter.TWorker.CheckSnapshotTerminated;
begin
  if Terminated then
    raise EInvalidOpException.Create('Emulation stopped before completing the snapshot');
end;

procedure TGameCubeCoreAdapter.TWorker.ClearAudio;
begin
  FAudioUsed := 0;
  FreeAndNil(FAudio);
end;

procedure TGameCubeCoreAdapter.TWorker.SubmitBufferedAudio;
begin
  if FAudioUsed = 0 then
    Exit;
  if FAudio = nil then
  begin
    var Format := Default(TPCMAudioFormat);
    Format.SampleRate := FAudioRate;
    Format.Channels := 2;
    Format.BlockFrames := Length(FAudioSamples) div 2;
    Format.BlockCount := 4;
    FAudio := CreateGameAudio(Format);
  end;
  FAudio.Submit(FAudioSamples, FAudioUsed div 2);
  if FAudio.Error <> '' then
    raise EInOutError.Create(FAudio.Error);
  FAudioUsed := 0;
end;

procedure TGameCubeCoreAdapter.TWorker.SubmitPCM(const Samples: array of SmallInt; Rate: Integer);
begin
  if FAudioFailed or not FOwner.FConfig.AudioEnabled then
  begin
    ClearAudio;
    Exit;
  end;
  try
    if FAudioRate <> Rate then
    begin
      ClearAudio;
      FAudioRate := Rate;
    end;
    var Volume := FOwner.FConfig.AudioVolume;
    for var Sample in Samples do
    begin
      FAudioSamples[FAudioUsed] := Round(Sample * Volume);
      Inc(FAudioUsed);
      if FAudioUsed = Length(FAudioSamples) then
        SubmitBufferedAudio;
    end;
    // A short burst ends a stream segment, which might have no subsequent PCM.
    if Length(Samples) < GameCubePCMBurstSamples then
      SubmitBufferedAudio;
  except
    on E: Exception do
    begin
      ClearAudio;
      FAudioFailed := True;
      FOwner.FLock.Acquire;
      try
        FOwner.FAudioError := E.Message;
      finally
        FOwner.FLock.Release;
      end;
    end;
  end;
end;

procedure TGameCubeCoreAdapter.TWorker.ReportError(const MessageText: string);
begin
  FOwner.FLock.Acquire;
  try
    if FOwner.FError = '' then
      FOwner.FError := MessageText;
    FOwner.ClearRumble;
  finally
    FOwner.FLock.Release;
  end;
end;

function TGameCubeCoreAdapter.TWorker.ScanFrame(Machine: TGameCubeMachine; out Frame: TEmulatorFrame): Boolean;
begin
  Frame := Default(TEmulatorFrame);
  Result := Machine.Scanout(Frame.Width, Frame.Height, Frame.Pixels);
  if Result then
    Frame.FrameNumber := Machine.Video.FrameNumber;
end;

procedure TGameCubeCoreAdapter.TWorker.PublishFrame(const Frame: TEmulatorFrame);
begin
  {$IFDEF VULKAN_PRESENT}
  PublishFrame(Frame, Default(TGameCubeXFBFrame), 0);
  {$ELSE}
  FOwner.FLock.Acquire;
  try
    FOwner.FFrame := Frame;
    FOwner.FFramePending := Length(Frame.Pixels) <> 0;
  finally
    FOwner.FLock.Release;
  end;
  {$ENDIF}
end;

{$IFDEF VULKAN_PRESENT}
procedure TGameCubeCoreAdapter.TWorker.PublishFrame(const Frame: TEmulatorFrame; const PackedXFB: TGameCubeXFBFrame; DirectId: UInt64);
begin
  FOwner.FLock.Acquire;
  try
    FOwner.FFrame := Frame;
    FOwner.FPendingXFB := PackedXFB;
    FOwner.FPendingDirectId := DirectId;
    FOwner.FFramePending := (Length(Frame.Pixels) <> 0) or not PackedXFB.IsEmpty;
  finally
    FOwner.FLock.Release;
  end;
end;
{$ENDIF}

procedure TGameCubeCoreAdapter.TWorker.PresentVideoField(Machine: TGameCubeMachine);
var
  Frame: TEmulatorFrame;
begin
  {$IFDEF VULKAN_PRESENT}
  var Owner := FOwner;
  if Owner.FDisplay <> nil then
  begin
    // VI writes the back buffer. Keep the published surface available
    // while resolving XFB rows, waiting on producer fences and converting.
    var Layout: TGameCubeScanout;
    var Scanout := Default(TGXScanoutFrame);
    if Machine.Video.DescribeScanout(GC_MEM1_SIZE, Layout) then
      Scanout := Machine.BuildDisplayFrame(Layout, True);
    var Available := (Scanout.Surface <> nil) or (Scanout.Pixels <> nil);
    if Available then
    begin
      Frame := Default(TEmulatorFrame);
      Frame.Width := Layout.Width;
      Frame.Height := Layout.Height;
      Frame.FrameNumber := Machine.Video.FrameNumber;
      Frame.Pixels := Scanout.Pixels;
      Frame.FramesPerSecond := FOutputRate.Update(Frame, Scanout.PackedXFB,
        TStopwatch.GetTimeStamp, TStopwatch.Frequency);
    end;

    // Acquiring the gate also retires any consumer of the previous slot
    // before the next field can reuse it. Never publish an old snapshot ID.
    Owner.FDisplay.Enter;
    try
      Owner.FDirectSurface := Scanout.Surface;
      if Available then
      begin
        var DirectId: UInt64 := 0;
        if Scanout.Surface <> nil then
        begin
          Inc(Owner.FDirectId);
          DirectId := Owner.FDirectId;
        end;
        PublishFrame(Frame, Scanout.PackedXFB, DirectId);
        Exit;
      end;
    finally
      Owner.FDisplay.Leave;
    end;
  end;
  {$ENDIF}
  var Available := ScanFrame(Machine, Frame);
  Frame.FramesPerSecond := FOutputRate.Update(Frame, Default(TGameCubeXFBFrame),
    TStopwatch.GetTimeStamp, TStopwatch.Frequency);
  if Available then
    PublishFrame(Frame);
end;

{$IFDEF VULKAN_PRESENT}
type
  TGameCubeDisplayDevice = class(TInterfacedObject, IGameCubeDisplayDevice, IEmulationVulkanQueue)
  private
    FCompute: TVulkanCompute;
    FGate: TCriticalSection;
  public
    constructor Create(AdapterLUID: UInt64);
    destructor Destroy; override;
    function GetCompute: TVulkanCompute;
    procedure Enter;
    function TryEnter: Boolean;
    procedure Leave;
  end;

constructor TGameCubeDisplayDevice.Create(AdapterLUID: UInt64);
begin
  inherited Create;
  FGate := TCriticalSection.Create;
  {$IFDEF CPUX64}
  try
    FCompute := TVulkanCompute.CreateForPresentation(AdapterLUID, False, True);
  except
    on E: EVulkanError do
      FCompute := TVulkanCompute.CreateForPresentation(AdapterLUID);
  end;
  {$ELSE}
  FCompute := TVulkanCompute.CreateForPresentation(AdapterLUID);
  {$ENDIF}
end;

destructor TGameCubeDisplayDevice.Destroy;
begin
  FCompute.Free;
  FGate.Free;
  inherited;
end;

function TGameCubeDisplayDevice.GetCompute: TVulkanCompute;
begin
  Result := FCompute;
end;

procedure TGameCubeDisplayDevice.Enter;
begin
  FGate.Acquire;
end;

function TGameCubeDisplayDevice.TryEnter: Boolean;
begin
  Result := FGate.TryEnter;
end;

procedure TGameCubeDisplayDevice.Leave;
begin
  FGate.Release;
end;
{$ENDIF}

procedure TGameCubeCoreAdapter.TWorker.HashImage;
begin
  if Length(FOwner.FImageHash) <> 0 then
    Exit;
  var Disc := FOwner.FMachine.Disc;
  var Hash := THashSHA2.Create;
  var Buffer: TBytes;
  SetLength(Buffer, 1024 * 1024);
  TMonitor.Enter(Disc.MediaLock);
  try
    var Stream := Disc.DataStream;
    var PreviousPosition := Stream.Position;
    try
      Stream.Position := 0;
      var Remaining := Stream.Size;
      while Remaining <> 0 do
      begin
        CheckSnapshotTerminated;
        var Count := Integer(Min(Remaining, Length(Buffer)));
        Stream.ReadBuffer(Buffer[0], Count);
        Hash.Update(Buffer[0], Count);
        Dec(Remaining, Count);
      end;
    finally
      Stream.Position := PreviousPosition;
    end;
  finally
    TMonitor.Exit(Disc.MediaLock);
  end;
  if Length(FOwner.FIPL) <> 0 then
    Hash.Update(FOwner.FIPL[0], Length(FOwner.FIPL));
  if Length(FOwner.FDSPROM) <> 0 then
  begin
    Hash.Update(FOwner.FDSPROM[0], Length(FOwner.FDSPROM));
    Hash.Update(FOwner.FDSPCoef[0], Length(FOwner.FDSPCoef));
  end;
  if Length(FOwner.FJoyBusROM) <> 0 then
  begin
    Hash.Update(FOwner.FJoyBusROM[0], Length(FOwner.FJoyBusROM));
    if Length(FOwner.FJoyBusBIOS) <> 0 then
      Hash.Update(FOwner.FJoyBusBIOS[0], Length(FOwner.FJoyBusBIOS));
  end;
  FOwner.FImageHash := Hash.HashAsBytes;
end;

procedure TGameCubeCoreAdapter.TWorker.Snapshot(const Name: string; Loading: Boolean);
begin
  var Owner := FOwner;
  var Path := ResolveSnapshotPath(Owner.FSnapshotDirectory, Name);
  HashImage;
  CheckSnapshotTerminated;
  var Frame: TEmulatorFrame;
  if not Loading then
  begin
    SaveCoreSnapshotHash(Path, GCCoreId, Owner.FImageHash,
      procedure(State: TStateArchive)
      begin
        {$IFDEF VULKAN_PRESENT}
        if Owner.FDisplay <> nil then
          Owner.FDisplay.Enter;
        try
        {$ENDIF}
          Owner.FMachine.SerializeState(State);
        {$IFDEF VULKAN_PRESENT}
            finally
          if Owner.FDisplay <> nil then
            Owner.FDisplay.Leave;
        end;
        {$ENDIF}
        var Progress := CaptureAchievementProgress;
        State.OptionalBytes(Progress, 16 * 1024 * 1024);
      end, Owner.FStorage);
    if ScanFrame(Owner.FMachine, Frame) then
      SaveSnapshotPreview(Path, Frame.Width, Frame.Height, Frame.Width, @Frame.Pixels[0], Owner.FStorage);
    Exit;
  end;

  var Previous := Owner.FMachine;
  var Candidate := TGameCubeMachine.Create(Owner.FStream, Owner.FVulkanTexturesEnabled,
    Owner.FNativeCPUEnabled, Owner.FStorage, Owner.FCachedCPUEnabled);
  Candidate.Drive.OnResolveDisc := Owner.ResolveMedia;
  var IntegratedGBA: TGameCubeLocalGBA := nil;
  var CandidateJoyBus := Owner.FJoyBusLink;
  try
    Candidate.VideoMode := Previous.VideoMode;
    Candidate.InstallIPL(Owner.FIPL);
    if Owner.FBroadbandLink <> nil then
      Candidate.EXI.MountBroadband(Owner.FBroadbandLink, Owner.FBroadbandMAC);
    if Owner.FIntegratedGBA <> nil then
    begin
      IntegratedGBA := TGameCubeLocalGBA.Create(Owner.FJoyBusROM, Owner.FJoyBusBIOS);
      CandidateJoyBus := IntegratedGBA;
    end;
    if CandidateJoyBus <> nil then
      Candidate.ConnectJoyBus(Owner.FJoyBusPort - 1, CandidateJoyBus);
    if Length(Owner.FDSPROM) <> 0 then
      Candidate.DSP.InstallLLE(Owner.FDSPROM, Owner.FDSPCoef, Owner.FSettings.FDSPRecompiler, Owner.FSettings.FDSPThread);
    {$IFDEF VULKAN_PRESENT}
    // Build the replacement machine's pipelines while the snapshot is
    // being read. The old display and machine remain valid on failure.
    Candidate.ConfigureDisplay(Owner.FDisplay, True);
    {$ENDIF}
    var Progress: TBytes;
    LoadCoreSnapshotHash(Path, GCCoreId, Owner.FImageHash,
      procedure(State: TStateArchive)
      begin
        Candidate.SerializeState(State);
        State.OptionalBytes(Progress, 16 * 1024 * 1024);
      end, Owner.FStorage);
    if Candidate.BootEntry = 0 then
      raise EReadError.Create('GameCube snapshot has no booted game.');
    {$IFDEF VULKAN_PRESENT}
    if Owner.FDisplay = nil then
    {$ENDIF}
      ScanFrame(Candidate, Frame);
    CheckSnapshotTerminated;
    Owner.FlushCards;
    ClearAudio;
    FOutputRate.Reset;
    if FCapture <> nil then
      FCapture.Clear;
    Candidate.DSP.PCM := SubmitPCM;
    // The guest gets the exact saved card. A different card image stays in
    // this session so that loading an older snapshot cannot rewind disk saves.
    for var Slot := Low(Owner.FCardPaths) to High(Owner.FCardPaths) do
    begin
      var Before := Previous.EXI.Card(Slot);
      var After := Candidate.EXI.Card(Slot);
      if (After <> nil) and ((Before = nil) or (Length(Before.Data) <> Length(After.Data)) or
        not CompareMem(@Before.Data[0], @After.Data[0], Length(After.Data))) then
        Owner.FVolatileCards[Slot] := True;
    end;
    {$IFDEF VULKAN_PRESENT}
    if Owner.FDisplay <> nil then
      Owner.FDisplay.Enter;
    try
      Owner.FDirectSurface := nil;
    {$ENDIF}
      Owner.FMachine := Candidate;
      Owner.RefreshDiscIndex;
      Owner.FIntegratedGBA := IntegratedGBA;
      Owner.FJoyBusLink := CandidateJoyBus;
      Candidate := nil;
      Previous.Free;
    {$IFDEF VULKAN_PRESENT}
    finally
      if Owner.FDisplay <> nil then
        Owner.FDisplay.Leave;
    end;
    {$ENDIF}
    Owner.FLock.Acquire;
    try
      Owner.ClearRumble;
    finally
      Owner.FLock.Release;
    end;
    RestoreAchievementProgress(Progress);
    {$IFDEF VULKAN_PRESENT}
    if Owner.FDisplay <> nil then
    begin
      // Do not leave an old pending frame when the restored VI is disabled.
      PublishFrame(Default(TEmulatorFrame));
      PresentVideoField(Owner.FMachine);
    end
    else
    {$ENDIF}
      PublishFrame(Frame);
  finally
    Candidate.Free;
  end;
end;

procedure TGameCubeCoreAdapter.TWorker.UpdateMicrophone(Machine: TGameCubeMachine; const Source: IMicrophoneSource; Running, Overridden, Pressed: Boolean);
begin
  if not Running or not Machine.EXI.MicrophoneActive then
  begin
    if FCapture <> nil then
      FCapture.Clear;
    FCapture := nil;
    FMicrophoneOpenAttempted := False;
  end
  else if Overridden then
  begin
    if (FCapture <> nil) and (FCapture <> Source) then
      FCapture.Clear;
    FCapture := Source;
  end
  else if FOwner.FAllowHostMicrophone and not FMicrophoneOpenAttempted then
  begin
    FMicrophoneOpenAttempted := True;
    FCapture := OpenHostMicrophone;
  end;
  Machine.EXI.SetMicrophoneInput(FCapture, Running and Pressed);
end;

procedure TGameCubeCoreAdapter.TWorker.UpdateControllers(Machine: TGameCubeMachine; const Input: TEmulatorInput; const Sticks: TGameCubeCSticks; const Ports: TCoreInputPorts; KeyboardPorts: Byte; const KeyboardKeys: TGameCubeKeyboardKeys);
begin
  if FOwner.FIntegratedGBA <> nil then
    FOwner.FIntegratedGBA.SetInput(Input, FOwner.FJoyBusPort - 1);
  for var Port := 0 to 3 do
    if KeyboardPorts and (1 shl Port) <> 0 then
      Machine.UpdateKeyboard(Port, KeyboardKeys)
    else
    begin
      var Kind: TGameCubeControllerKind;
      var Pad := PadState(Input, Sticks, Port, Ports.Devices[Port], Kind);
      Machine.UpdatePad(Port, Pad, Kind);
    end;
end;

procedure TGameCubeCoreAdapter.TWorker.ConnectInputPorts(const Ports: TCoreInputPorts);
begin
  var Owner := FOwner;
  Owner.FLock.Acquire;
  try
    Owner.SetInputPortsLocked(Ports);
    UpdateControllers(Owner.FMachine, Owner.FInput, Owner.FCSticks, Ports, Owner.FKeyboardPorts,
      Owner.FKeyboardKeys);
  finally
    Owner.FLock.Release;
  end;
end;

procedure TGameCubeCoreAdapter.TWorker.ApplyMediaRequest;
begin
  var Owner := FOwner;
  Owner.FLock.Acquire;
  var Disc: TGameCubeDisc := nil;
  try
    if not Owner.FMediaRequested then
      Exit;
    var Index := Owner.FRequestedDisc;
    if Index = 0 then
      Disc := Owner.FMachine.Disc
    else if Index > 0 then
      Disc := Owner.FMedia[Index].Disc;
    Owner.FMediaRequested := False;
  finally
    Owner.FLock.Release;
  end;
  try
    Owner.FMachine.ChangeDisc(Disc);
    Owner.RefreshDiscIndex;
  except
    on E: Exception do
      Owner.FMediaError := E.Message;
  end;
  Owner.FMediaDone.SetEvent;
end;

procedure TGameCubeCoreAdapter.TWorker.Execute;
begin
  {$IF Defined(MSWINDOWS) and Defined(CPUX64)}
  var Hints := TEmulationPerformanceHints.Create(Round(1.0E9 / FOwner.FMachine.Video.Rate), GCCoreId, True);
  try
    Hints.PrioritizeWorker := True;
    Hints.BeginWork;
    RunMachine(Hints);
  finally
    Hints.Free;
  end;
  {$ELSE}
  RunMachine(nil);
  {$ENDIF}
end;

procedure TGameCubeCoreAdapter.TWorker.RunMachine(Hints: TEmulationPerformanceHints);
begin
  SetExceptionMask([exInvalidOp, exDenormalized, exZeroDivide, exOverflow, exUnderflow, exPrecision]);
  var Owner := FOwner;
  var Machine := Owner.FMachine;
  try
    var Clock := TStopwatch.StartNew;
    var Deadline: Double := 0;
    var BootNeeded := True;
    var WasPaused := False;
    var NextSave: Int64 := 1000;
    var NextRumble: Int64 := 0;
    var SnapshotAction: TSnapshotAction := Snapshot;
    var PortAction: TInputPortsAction := ConnectInputPorts;
    var ReadAchievementMemory: TEmulationAchievementRead :=
      function(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal
      begin
        Result := Machine.ReadAchievementMemory(Address, Buffer, Count);
      end;
    Machine.DSP.PCM := SubmitPCM;
    while not Terminated do
    begin
      FInputPortsCommand.Process(PortAction);
      Owner.FLock.Acquire;
      var Paused, FlushRumble, OverrideMicrophone, Pressed: Boolean;
      var Source: IMicrophoneSource;
      var Input: TEmulatorInput;
      var Ports: TCoreInputPorts;
      var Sticks: TGameCubeCSticks;
      var KeyboardPorts: Byte;
      var KeyboardKeys: TGameCubeKeyboardKeys;
      try
        Paused := Owner.FPaused;
        BootNeeded := BootNeeded or Owner.FReset;
        Owner.FReset := False;
        FlushRumble := Owner.FRumbleFlush;
        Owner.FRumbleFlush := False;
        Input := Owner.FInput;
        Ports := Owner.FPorts;
        Sticks := Owner.FCSticks;
        KeyboardPorts := Owner.FKeyboardPorts;
        KeyboardKeys := Owner.FKeyboardKeys;
        OverrideMicrophone := Owner.FMicrophoneOverridden;
        Pressed := Owner.FMicrophoneButton;
        Source := Owner.FMicrophoneSource;
      finally
        Owner.FLock.Release;
      end;
      if (Hints <> nil) and (Paused <> WasPaused) then
      begin
        if Paused then
          Hints.Pause
        else
          Hints.BeginWork;
        WasPaused := Paused;
      end;
      if BootNeeded then
      begin
        ClearAudio;
        {$IFDEF VULKAN_PRESENT}
        if Owner.FDisplay <> nil then
        begin
          Owner.FDisplay.Enter;
          try
            Owner.FDirectSurface := nil;
          finally
            Owner.FDisplay.Leave;
          end;
        end;
        {$ENDIF}
        Machine.Boot(CheckTerminated);
        Owner.RefreshDiscIndex;
        UpdateControllers(Machine, Input, Sticks, Ports, KeyboardPorts, KeyboardKeys);
        ResetAchievements;
        BootNeeded := False;
        Deadline := Clock.Elapsed.TotalSeconds;
      end;
      if FlushRumble then
        Machine.ResetMotorSample;
      ApplyMediaRequest;
      Owner.FSnapshots.Process(SnapshotAction);
      Machine := Owner.FMachine;
      UpdateMicrophone(Machine, Source, not Paused, OverrideMicrophone, Pressed);
      UpdateControllers(Machine, Input, Sticks, Ports, KeyboardPorts, KeyboardKeys);
      var Elapsed := Clock.ElapsedMilliseconds;
      if Elapsed >= NextSave then
      begin
        Owner.FlushCards;
        NextSave := Elapsed + 1000;
      end;
      if Paused then
      begin
        FOutputRate.Reset;
        if FAudio <> nil then
          ClearAudio;
        Sleep(5);
        Deadline := Clock.Elapsed.TotalSeconds;
        Continue;
      end;
      if Elapsed >= NextRumble then
      begin
        Owner.PublishRumble(Machine.TakeMotorSample);
        NextRumble := Elapsed + RumbleSampleInterval;
      end;
      var PreviousFrame := Machine.Video.FrameNumber;
      var ElapsedCycles := Machine.RunCyclesToVideoField(MaxSliceCycles);
      Owner.RefreshDiscIndex;
      if PreviousFrame <> Machine.Video.FrameNumber then
      begin
        AchievementFrame(ReadAchievementMemory);
        PresentVideoField(Machine);
      end;
      Deadline := Deadline + ElapsedCycles / CPUClock;
      var Remaining := Deadline - Clock.Elapsed.TotalSeconds;
      if Remaining > 0.002 then
        Sleep(1)
      else if Remaining < -0.05 then
        Deadline := Clock.Elapsed.TotalSeconds;
    end;
  except
    on E: Exception do
      if not Terminated then
        ReportError(E.Message);
  end;
  Owner.FMachine.DSP.PCM := nil;
  UpdateMicrophone(Owner.FMachine, nil, False, False, False);
  Owner.FLock.Acquire;
  try
    Owner.ClearRumble;
  finally
    Owner.FLock.Release;
  end;
  ClearAudio;
  try
    Owner.FlushCards;
  except
    on E: Exception do
      ReportError(E.Message);
  end;
end;

procedure TGameCubeCoreAdapter.ClearRumble;
begin
  // Caller owns FLock. Clear host history while preserving the guest motor latch.
  FRumbleSample := Default(TGameCubeMotorSample);
  FRumbleFlush := True;
end;

procedure TGameCubeCoreAdapter.PublishRumble(const Sample: TGameCubeMotorSample);
begin
  FLock.Acquire;
  try
    if FPaused or not FRumbleEnabled or FRumbleFlush then
      Exit;
    // Drop intervals from when the frontend was hidden or polling was suspended.
    if FRumbleSample.Elapsed >= CPUClock div 10 then
      FRumbleSample := Default(TGameCubeMotorSample);
    Inc(FRumbleSample.Elapsed, Sample.Elapsed);
    Move(Sample.Strength, FRumbleSample.Strength, SizeOf(FRumbleSample.Strength));
    for var Port := Low(Sample.StrengthTicks) to High(Sample.StrengthTicks) do
    begin
      if Sample.Stopped and (1 shl Port) <> 0 then
        FRumbleSample.StrengthTicks[Port] := 0;
      Inc(FRumbleSample.StrengthTicks[Port], Sample.StrengthTicks[Port]);
    end;
  finally
    FLock.Release;
  end;
end;

procedure TGameCubeCoreAdapter.ReadRumbleLevels(out Levels: TEmulationRumbleLevels);
begin
  Levels := Default(TEmulationRumbleLevels);
  FLock.Acquire;
  try
    if not FRumbleEnabled or FPaused or (FWorker = nil) or FWorker.Finished or FWorker.Terminated then
      Exit;
    for var Port := Low(FRumbleSample.StrengthTicks) to High(FRumbleSample.StrengthTicks) do
      if FRumbleSample.Elapsed <> 0 then
        Levels[Port] := Byte((FRumbleSample.StrengthTicks[Port] + FRumbleSample.Elapsed div 2) div
            FRumbleSample.Elapsed)
      else
        Levels[Port] := FRumbleSample.Strength[Port];
    FRumbleSample.Elapsed := 0;
    FillChar(FRumbleSample.StrengthTicks, SizeOf(FRumbleSample.StrengthTicks), 0);
  finally
    FLock.Release;
  end;
end;

procedure TGameCubeCoreAdapter.FlushCards;
begin
  for var Slot := 0 to 1 do
  begin
    var Card := FMachine.EXI.Card(Slot);
    if (Card <> nil) and Card.Dirty and not FVolatileCards[Slot] and (FCardPaths[Slot] <> '') then
    begin
      FStorage.WriteBytes(FCardPaths[Slot], Card.Data);
      Card.MarkSaved;
    end;
  end;
end;

function ReadGameCubeROM(const Storage: IStorage; const Path: string; Size: Integer): TBytes;
begin
  var Stream := Storage.OpenRead(Path);
  try
    if Stream.Size <> Size then
      raise EReadError.CreateFmt('GameCube ROM must contain exactly %d bytes: %s', [Size, Path]);
    SetLength(Result, Size);
    Stream.ReadBuffer(Result[0], Size);
  finally
    Stream.Free;
  end;
end;

constructor TGameCubeCoreAdapter.Create(Input: TStream; const Storage: IStorage; const RomName: string; const Translate: TGameCubeTranslate);
begin
  inherited Create;
  FTranslate := Translate;
  FStorage := Storage;
  if FStorage = nil then
    FStorage := TStorage.Default;
  FLock := TCriticalSection.Create;
  FLifecycle := TCriticalSection.Create;
  FSnapshots := TSnapshotQueue.Create;
  FMediaDone := TEvent.Create(nil, True, False, '');
  SetLength(FMedia, 1);
  FMedia[0].Location := RomName;
  FMedia[0].Name := ExtractFileName(RomName);
  FStream := TStorage.TryOpenIndependentRead(Input);
  if (FStream = nil) and (RomName <> '') then
    FStream := FStorage.OpenRead(RomName);
  if FStream = nil then
    raise EReadError.Create(GCDirectImageRequired);
  var ConfigFile := GameConfigFile(FStorage, GCSystemId, RomName);
  FSettings := TGameCubeConfig.Create(ConfigFile, FStorage);
  FConfig := FSettings;
  FSettings.Load;
  FVulkanTexturesEnabled := FSettings.FVulkanTextures;
  FNativeCPUEnabled := FSettings.FNativeCPU;
  FCachedCPUEnabled := FSettings.FCachedCPU;
  FMachine := TGameCubeMachine.Create(FStream, FVulkanTexturesEnabled, FNativeCPUEnabled, FStorage, FCachedCPUEnabled);
  FMachine.Drive.OnResolveDisc := ResolveMedia;
  if FMedia[0].Name = '' then
    FMedia[0].Name := FMachine.Disc.GameId;
  if FSettings.FBroadbandPeer <> '' then
  begin
    const TAPServerPrefix = 'tapserver:';
    var Peer := FSettings.FBroadbandPeer;
    var TAPServer := SameText(Copy(Peer, 1, Length(TAPServerPrefix)), TAPServerPrefix);
    if TAPServer then
      Delete(Peer, 1, Length(TAPServerPrefix));
    if Peer = '' then
      raise EReadError.Create('Enter a GameCube Broadband Adapter peer address.');
    FBroadbandLink := TGameCubeBufferedEthernetLink.Create(TGameCubeEthernetTunnel.Create(Peer,
        FSettings.FBroadbandPort, TAPServer));
    var IdentityMAC := TGUID.NewGuid;
    Move(IdentityMAC, FBroadbandMAC, SizeOf(FBroadbandMAC));
    FBroadbandMAC[0] := (FBroadbandMAC[0] and $FC) or 2;
    FMachine.EXI.MountBroadband(FBroadbandLink, FBroadbandMAC);
  end;
  FJoyBusPort := FSettings.FJoyBusPort;
  var Identity := SnapshotIdentity(FMachine.Disc.Header);
  if FJoyBusPort <> 0 then
  begin
    if FSettings.FJoyBusROMPath <> '' then
    begin
      var ROMFile := FStorage.OpenRead(FSettings.FJoyBusROMPath);
      try
        FJoyBusROM := ReadRomData(ROMFile, 32 * 1024 * 1024);
      finally
        ROMFile.Free;
      end;
      if FSettings.FJoyBusBIOSPath <> '' then
        FJoyBusBIOS := ReadGameCubeROM(FStorage, FSettings.FJoyBusBIOSPath, 16 * 1024);
      FIntegratedGBA := TGameCubeLocalGBA.Create(FJoyBusROM, FJoyBusBIOS);
      FJoyBusLink := FIntegratedGBA;
      var GBAHash := THashSHA2.Create;
      GBAHash.Update(FJoyBusROM[0], Length(FJoyBusROM));
      if Length(FJoyBusBIOS) <> 0 then
        GBAHash.Update(FJoyBusBIOS[0], Length(FJoyBusBIOS));
      Identity := Identity + '-gba-' + Copy(GBAHash.HashAsString, 1, 16);
    end
    else
      FJoyBusLink := TGameCubeJoyBusServer.Create;
    FMachine.ConnectJoyBus(FJoyBusPort - 1, FJoyBusLink);
  end;
  if FSettings.FIPLPath <> '' then
  begin
    var IPLFile := FStorage.OpenRead(FSettings.FIPLPath);
    try
      if IPLFile.Size <> GCIPLSize then
        raise EReadError.Create('A descrambled GameCube IPL must be exactly 2 MiB.');
      SetLength(FIPL, GCIPLSize);
      IPLFile.ReadBuffer(FIPL[0], Length(FIPL));
    finally
      IPLFile.Free;
    end;
    FMachine.InstallIPL(FIPL);
    var FirmwareHash := THashSHA2.Create;
    FirmwareHash.Update(FIPL[0], Length(FIPL));
    Identity := Identity + '-' + Copy(FirmwareHash.HashAsString, 1, 16);
  end;
  if (FSettings.FDSPROMPath <> '') or (FSettings.FDSPCoefPath <> '') then
  begin
    if (FSettings.FDSPROMPath = '') or (FSettings.FDSPCoefPath = '') then
      raise EReadError.Create('Select both DSP ROM files to enable GameCube DSP LLE.');
    FDSPROM := ReadGameCubeROM(FStorage, FSettings.FDSPROMPath, GC_DSP_IROM_BYTES);
    FDSPCoef := ReadGameCubeROM(FStorage, FSettings.FDSPCoefPath, GC_DSP_COEF_BYTES);
    FMachine.DSP.InstallLLE(FDSPROM, FDSPCoef, FSettings.FDSPRecompiler, FSettings.FDSPThread);
    var DSPHash := THashSHA2.Create;
    DSPHash.Update(FDSPROM[0], Length(FDSPROM));
    DSPHash.Update(FDSPCoef[0], Length(FDSPCoef));
    Identity := Identity + '-dsp-' + Copy(DSPHash.HashAsString, 1, 16);
  end;
  FSnapshotDirectory := FStorage.GameSnapshots(GCSystemId, RomName, Identity);
  FRumbleEnabled := FSettings.FRumble;
  FMachine.VideoMode := FSettings.FVideoMode;
  FAllowHostMicrophone := FSettings.FMicrophoneSlot <> TGameCubeMicrophoneSlot.Disconnected;
  FMachine.EXI.MountMicrophone(FSettings.FMicrophoneSlot);
  var CardFolder := TPath.Combine(FStorage.SaveRoot, GCSystemId);
  for var Slot := 0 to 1 do
    if FSettings.FCards[Slot] and (Ord(FSettings.FMicrophoneSlot) <> Slot + 1) then
    begin
      FCardPaths[Slot] := TPath.Combine(CardFolder, GCMemoryCardKeys[Slot] + '.raw');
      var CardData: TBytes := nil;
      if FStorage.Exists(FCardPaths[Slot]) then
      begin
        var CardFile := FStorage.OpenRead(FCardPaths[Slot]);
        try
          if (CardFile.Size = 0) or (CardFile.Size > 16 * 1024 * 1024) then
            raise EGameCubeMemoryCard.Create('Invalid GameCube memory card size.');
          CardData := ReadRomData(CardFile, 16 * 1024 * 1024);
        finally
          CardFile.Free;
        end;
      end;
      FMachine.EXI.MountCard(Slot, CardData, Ord(FMachine.Disc.Header[3] = Ord('J')));
    end;
  ApplyInputPorts(LoadCoreInputPorts(FStorage, GCSystemId, ConfigFile));
end;

destructor TGameCubeCoreAdapter.Destroy;
begin
  if FLifecycle <> nil then
    Stop;
  {$IFDEF VULKAN_PRESENT}
  if FDisplay <> nil then
    FDisplay.Enter;
  try
  {$ENDIF}
    FMachine.Free;
  {$IFDEF VULKAN_PRESENT}
  finally
    if FDisplay <> nil then
      FDisplay.Leave;
  end;
  {$ENDIF}
  for var Media in FMedia do
    Media.Disc.Free;
  FMediaDone.Free;
  FStream.Free;
  FSnapshots.Free;
  FLifecycle.Free;
  FLock.Free;
  inherited;
end;

function TGameCubeCoreAdapter.GetDiscCount: Integer;
begin
  FLock.Acquire;
  try
    Result := Length(FMedia);
  finally
    FLock.Release;
  end;
end;

function TGameCubeCoreAdapter.GetDiscName(Index: Integer): string;
begin
  FLock.Acquire;
  try
    if (Index < 0) or (Index >= Length(FMedia)) then
      raise EArgumentOutOfRangeException.Create('Invalid GameCube disc index.');
    Result := FMedia[Index].Name;
  finally
    FLock.Release;
  end;
end;

function TGameCubeCoreAdapter.GetDiscIndex: Integer;
begin
  FLock.Acquire;
  try
    Result := FDiscIndex;
  finally
    FLock.Release;
  end;
end;

procedure TGameCubeCoreAdapter.RefreshDiscIndex;
begin
  var Disc := FMachine.Drive.MountedDisc;
  FLock.Acquire;
  try
    FDiscIndex := -1;
    if Disc = FMachine.Disc then
      FDiscIndex := 0
    else if Disc <> nil then
      for var Index := 1 to High(FMedia) do
        if FMedia[Index].Disc = Disc then
        begin
          FDiscIndex := Index;
          Break;
        end;
  finally
    FLock.Release;
  end;
end;

function TGameCubeCoreAdapter.ResolveMedia(Identity: UInt64): TGameCubeDisc;
begin
  FLock.Acquire;
  try
    for var Index := 1 to High(FMedia) do
      if FMedia[Index].Disc.MediaIdentity = Identity then
        Exit(FMedia[Index].Disc);
    Result := nil;
  finally
    FLock.Release;
  end;
end;

procedure TGameCubeCoreAdapter.RequestDisc(Index: Integer);
begin
  FLock.Acquire;
  try
    if (Index < -1) or (Index >= Length(FMedia)) then
      raise EArgumentOutOfRangeException.Create('Invalid GameCube disc index.');
    FMediaError := '';
    FMediaDone.ResetEvent;
    FRequestedDisc := Index;
    FMediaRequested := True;
  finally
    FLock.Release;
  end;
  if FWorker = nil then
    Exit;
  while FMediaDone.WaitFor(50) <> wrSignaled do
    if FWorker.Finished then
      raise EInvalidOpException.Create('The GameCube emulation thread has stopped.');
  if FMediaError <> '' then
    raise EReadError.Create(FMediaError);
end;

procedure TGameCubeCoreAdapter.ChangeDisc(Index: Integer);
begin
  FLifecycle.Acquire;
  try
    if Index < 0 then
      raise EArgumentOutOfRangeException.Create('Invalid GameCube disc index.');
    RequestDisc(Index);
  finally
    FLifecycle.Release;
  end;
end;

procedure TGameCubeCoreAdapter.OpenDisc(const Location: string);
begin
  FLifecycle.Acquire;
  try
    for var Index := 0 to High(FMedia) do
      if FMedia[Index].Location = Location then
      begin
        RequestDisc(Index);
        Exit;
      end;
    var Name := FStorage.Describe(Location).Name;
    var Disc := TGameCubeDisc.Create(FStorage.OpenRead(Location), True);
    var Index: Integer;
    try
      FLock.Acquire;
      try
        Index := Length(FMedia);
        SetLength(FMedia, Index + 1);
        FMedia[Index].Location := Location;
        FMedia[Index].Name := Name;
        FMedia[Index].Disc := Disc;
        Disc := nil;
      finally
        FLock.Release;
      end;
    finally
      Disc.Free;
    end;
    RequestDisc(Index);
  finally
    FLifecycle.Release;
  end;
end;

procedure TGameCubeCoreAdapter.EjectDisc;
begin
  FLifecycle.Acquire;
  try
    RequestDisc(-1);
  finally
    FLifecycle.Release;
  end;
end;

function TGameCubeCoreAdapter.Text(const Key: string): string;
begin
  if Assigned(FTranslate) then
    Result := FTranslate(Key)
  else
    Result := Key;
end;

function TGameCubeCoreAdapter.GetName: string;
begin
  Result := GCCoreId;
end;

function TGameCubeCoreAdapter.GetSystemId: string;
begin
  Result := GCSystemId;
end;

function TGameCubeCoreAdapter.GetSupportsSnapshots: Boolean;
begin
  Result := True;
end;

function TGameCubeCoreAdapter.GetSnapshotDirectory: string;
begin
  Result := FSnapshotDirectory;
end;

function TGameCubeCoreAdapter.GetHasCoinAcceptor: Boolean;
begin
  Result := False;
end;

procedure TGameCubeCoreAdapter.InsertCoin1;
begin
end;

procedure TGameCubeCoreAdapter.InsertCoin2;
begin
end;

procedure TGameCubeCoreAdapter.Start;
begin
  FLifecycle.Acquire;
  try
    if FWorker <> nil then
      Exit;
    FLock.Acquire;
    try
      FReset := False;
      FFramePending := False;
      {$IFDEF VULKAN_PRESENT}
      FPendingXFB := Default(TGameCubeXFBFrame);
      {$ENDIF}
      FError := '';
      FAudioError := '';
      ClearRumble;
      FWorker := TWorker.Create(Self);
      FWorker.Start;
    finally
      FLock.Release;
    end;
  finally
    FLifecycle.Release;
  end;
end;

procedure TGameCubeCoreAdapter.Stop;
begin
  // Let an active snapshot see termination while Stop waits for its caller.
  FLock.Acquire;
  try
    if FWorker <> nil then
      FWorker.Terminate;
    ClearRumble;
  finally
    FLock.Release;
  end;
  FLifecycle.Acquire;
  try
    if FWorker = nil then
      Exit;
    FWorker.Terminate;
    FWorker.WaitFor;
    var Worker := FWorker;
    FLock.Acquire;
    try
      FWorker := nil;
    finally
      FLock.Release;
    end;
    Worker.Free;
  finally
    FLifecycle.Release;
  end;
end;

procedure TGameCubeCoreAdapter.Pause;
begin
  FLock.Acquire;
  try
    FPaused := True;
    ClearRumble;
  finally
    FLock.Release;
  end;
end;

procedure TGameCubeCoreAdapter.Resume;
begin
  FLock.Acquire;
  try
    FPaused := False;
    ClearRumble;
  finally
    FLock.Release;
  end;
end;

procedure TGameCubeCoreAdapter.Reset;
begin
  FLock.Acquire;
  try
    FReset := True;
    FFramePending := False;
    ClearRumble;
  finally
    FLock.Release;
  end;
  FLifecycle.Acquire;
  try
    if (FWorker <> nil) and FWorker.Finished then
    begin
      Stop;
      Start;
    end;
  finally
    FLifecycle.Release;
  end;
end;

function TGameCubeCoreAdapter.TakeAudioError: string;
begin
  FLock.Acquire;
  try
    Result := FAudioError;
    FAudioError := '';
  finally
    FLock.Release;
  end;
end;

function TGameCubeCoreAdapter.IsPaused: Boolean;
begin
  FLock.Acquire;
  try
    Result := FPaused;
  finally
    FLock.Release;
  end;
end;

procedure TGameCubeCoreAdapter.ClearInput;
begin
  FLock.Acquire;
  try
    FInput := Default(TEmulatorInput);
    FCSticks := Default(TGameCubeCSticks);
    FHostKeys := Default(THostKeyboardKeys);
    FScreenKeys := Default(THostKeyboardKeys);
    FKeyboardKeys := Default(TGameCubeKeyboardKeys);
    FMicrophoneButton := False;
  finally
    FLock.Release;
  end;
end;

procedure TGameCubeCoreAdapter.RebuildKeyboardReport;
begin
  var ScanCodes: set of Byte := [];
  var HostKeys: THostKeyboardKeys;
  for var Code := Low(HostKeys) to High(HostKeys) do
    HostKeys[Code] := FHostKeys[Code] or FScreenKeys[Code];
  // The host can report both generic and side-specific Shift for one physical key.
  if HostKeys[vkLShift] or HostKeys[vkRShift] then
    HostKeys[vkShift] := False;
  for var Code := Low(HostKeys) to High(HostKeys) do
    if HostKeys[Code] then
    begin
      var Scan := GameCubeKeyCode(Code);
      if Scan <> 0 then
        Include(ScanCodes, Scan);
    end;
  FKeyboardKeys := Default(TGameCubeKeyboardKeys);
  var Index := 0;
  for var Scan in ScanCodes do
  begin
    if Index = Length(FKeyboardKeys) then
    begin
      // The ASCII keyboard reports a rollover error for more than three keys.
      FillChar(FKeyboardKeys, SizeOf(FKeyboardKeys), 1);
      Exit;
    end;
    FKeyboardKeys[Index] := Scan;
    Inc(Index);
  end;
end;

procedure TGameCubeCoreAdapter.SetKeyState(Code: UInt32; Pressed: Boolean);
begin
  if (Code > High(FHostKeys)) or (GameCubeKeyCode(Byte(Code)) = 0) then
    Exit;
  FLock.Acquire;
  try
    if (FKeyboardPorts <> 0) and (FHostKeys[Code] <> Pressed) then
    begin
      FHostKeys[Code] := Pressed;
      RebuildKeyboardReport;
    end;
  finally
    FLock.Release;
  end;
end;

procedure TGameCubeCoreAdapter.SetScreenKeys(const Keys: THostKeyboardKeys);
begin
  FLock.Acquire;
  try
    if (FKeyboardPorts <> 0) and not CompareMem(@FScreenKeys, @Keys, SizeOf(Keys)) then
    begin
      FScreenKeys := Keys;
      RebuildKeyboardReport;
    end;
  finally
    FLock.Release;
  end;
end;

function TGameCubeCoreAdapter.GetHasKeyboard: Boolean;
begin
  FLock.Acquire;
  try
    Result := FKeyboardPorts <> 0;
  finally
    FLock.Release;
  end;
end;

procedure TGameCubeCoreAdapter.SetGamepadInput(const Input: TEmulatorInput);
begin
  FLock.Acquire;
  try
    FInput := Input;
  finally
    FLock.Release;
  end;
end;

procedure TGameCubeCoreAdapter.SetCSticks(const Sticks: TGameCubeCSticks);
begin
  FLock.Acquire;
  try
    FCSticks := Sticks;
  finally
    FLock.Release;
  end;
end;

procedure TGameCubeCoreAdapter.SetMicrophoneButton(Pressed: Boolean);
begin
  FLock.Acquire;
  try
    FMicrophoneButton := Pressed;
  finally
    FLock.Release;
  end;
end;

procedure TGameCubeCoreAdapter.SetMicrophoneSource(const Source: IMicrophoneSource);
begin
  FLock.Acquire;
  try
    FMicrophoneSource := Source;
    FMicrophoneOverridden := True;
  finally
    FLock.Release;
  end;
end;

function TGameCubeCoreAdapter.GetInputState: TEmulatorInput;
begin
  FLock.Acquire;
  try
    Result := FInput;
  finally
    FLock.Release;
  end;
end;

procedure TGameCubeCoreAdapter.SetInputPortsLocked(const Ports: TCoreInputPorts);
begin
  FPorts := Ports;
  FKeyboardPorts := GameCubeKeyboardPortMask(Ports);
  if FKeyboardPorts = 0 then
  begin
    FHostKeys := Default(THostKeyboardKeys);
    FScreenKeys := Default(THostKeyboardKeys);
    FKeyboardKeys := Default(TGameCubeKeyboardKeys);
  end;
  ClearRumble;
end;

procedure TGameCubeCoreAdapter.ApplyInputPorts(const Ports: TCoreInputPorts);
begin
  FLifecycle.Acquire;
  try
    if FWorker <> nil then
      FWorker.ApplyInputPorts(Ports)
    else
    begin
      FLock.Acquire;
      try
        SetInputPortsLocked(Ports);
      finally
        FLock.Release;
      end;
    end;
  finally
    FLifecycle.Release;
  end;
end;

procedure TGameCubeCoreAdapter.ApplyLiveSettings;
begin
  FLock.Acquire;
  try
    if FRumbleEnabled <> FSettings.FRumble then
    begin
      FRumbleEnabled := FSettings.FRumble;
      ClearRumble;
    end;
  finally
    FLock.Release;
  end;
end;

function TGameCubeCoreAdapter.TryGetFrame(out Frame: TEmulatorFrame): Boolean;
begin
  {$IFDEF VULKAN_PRESENT}
  var Video: TEmulationVideoFrame;
  Result := TryGetVideoFrame(Video);
  if Result then
    Video.ResolvePixels;
  Frame := Video.Frame;
  {$ELSE}
  Frame := Default(TEmulatorFrame);
  FLock.Acquire;
  try
    Result := FFramePending;
    if Result then
      Frame := FFrame;
    FFramePending := False;
  finally
    FLock.Release;
  end;
  {$ENDIF}
end;

{$IFDEF VULKAN_PRESENT}
function XFBFallback(PackedXFB: TGameCubeXFBFrame): TVideoFrameFallback;
begin
  // Capture the packed copy only, never the worker or a borrowed GPU surface.
  Result :=
    function: TArray<TAlphaColor>
    begin
      Result := PackedXFB.DecodePixels;
    end;
end;

function TGameCubeCoreAdapter.TryGetVideoFrame(out Video: TEmulationVideoFrame): Boolean;
begin
  Video := Default(TEmulationVideoFrame);
  var PackedXFB: TGameCubeXFBFrame;
  FLock.Acquire;
  try
    Result := FFramePending;
    if Result then
    begin
      Video.Frame := FFrame;
      Video.DirectId := FPendingDirectId;
      PackedXFB := FPendingXFB;
      FFrame := Default(TEmulatorFrame);
      FPendingXFB := Default(TGameCubeXFBFrame);
      FPendingDirectId := 0;
      FFramePending := False;
    end;
  finally
    FLock.Release;
  end;
  if Result and not PackedXFB.IsEmpty then
    Video.LoadPixels := XFBFallback(PackedXFB);
end;

function TGameCubeCoreAdapter.ConfigureDirectOutput(AdapterLUID: UInt64): Boolean;
begin
  Result := False;
  if not FVulkanTexturesEnabled then
    Exit;
  FLifecycle.Acquire;
  try
    if FWorker <> nil then
      Exit;
    if FDisplay = nil then
      FDisplay := TGameCubeDisplayDevice.Create(AdapterLUID);
    FMachine.ConfigureDisplay(FDisplay);
    Result := True;
  finally
    FLifecycle.Release;
  end;
end;

function TGameCubeCoreAdapter.TryPresentDirectFrame(DirectId: UInt64; const Consumer: TVulkanFrameConsumer): Boolean;
begin
  Result := False;
  if (DirectId = 0) or (FDisplay = nil) or not FDisplay.TryEnter then
    Exit;
  try
    var VulkanFrame: IGXVulkanFrame;
    if (FDirectId = DirectId) and Supports(FDirectSurface, IGXVulkanFrame, VulkanFrame) then
      Result := Consumer(FDisplay, VulkanFrame.Buffer);
  finally
    FDisplay.Leave;
  end;
end;
{$ENDIF}

function TGameCubeCoreAdapter.TakeError: string;
begin
  FLock.Acquire;
  try
    Result := FError;
    FError := '';
  finally
    FLock.Release;
  end;
  if Result <> '' then
    Result := Format(Text(GCLaunchError), [Text(Result)]);
end;

function TGameCubeCoreAdapter.GetConfig: IEmulatorConfig;
begin
  Result := FConfig;
end;

function TGameCubeCoreAdapter.AchievementROM: TBytes;
begin
  Result := nil;
end;

procedure TGameCubeCoreAdapter.SetAchievementObserver(const Observer: IEmulationAchievementObserver);
begin
  FLock.Acquire;
  try
    if FWorker <> nil then
      FWorker.SetAchievementObserver(Observer);
  finally
    FLock.Release;
  end;
end;

procedure TGameCubeCoreAdapter.SaveSnapshot(const Name: string);
begin
  FLifecycle.Acquire;
  try
    FSnapshots.Execute(FWorker, Name, False);
  finally
    FLifecycle.Release;
  end;
end;

procedure TGameCubeCoreAdapter.LoadSnapshot(const Name: string);
begin
  FLifecycle.Acquire;
  try
    if (FWorker <> nil) and FWorker.Finished then
    begin
      Stop;
      Start;
    end;
    FSnapshots.Execute(FWorker, Name, True);
  finally
    FLifecycle.Release;
  end;
end;

procedure RegisterGameCubeSnapshotPolicy;
begin
  var Policy := TSnapshotPolicy.Create(21, 96 * 1024 * 1024);
  Policy.AcceptedVersions := [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20];
  RegisterSnapshotPolicy(GCCoreId, Policy);
end;

initialization
  RegisterGameCubeSnapshotPolicy;

end.

