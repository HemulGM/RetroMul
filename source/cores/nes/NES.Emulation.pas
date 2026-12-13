unit NES.Emulation;

interface

uses
  Core.Storage, Core.Microphone, Core.Emulation.Types, System.Classes,
  System.Types, System.SysUtils, System.SyncObjs, NES.Types, NES.Console,
  NES.Input, PCM.Audio, Core.Audio.Output, NES.AudioDiagnostics, NES.Controller, Core.InputConfig,
  NES.FamicomKeyboardDevice, NES.FamicomDataRecorder, NES.MiraclePianoDevice,
  NES.Options, Core.Netplay, NES.Netplay;

const
  NES_SAMPLE_RATE = 44100;
  AUDIO_BLOCK_SAMPLES = 1024;
  AUDIO_BLOCK_COUNT = 4;

type
  TEmulationStatus = record
    Region: TNesRegion;
    FrameNumber: UInt64;
    FramesPerSecond: Double;
    AudioQueue: TPCMAudioQueueState;
    AudioError, Error: string;
    TapeState: TTapeState;
    TapeProgress: TTapeProgress;
    DiskSide: Integer;
    PlaybackSpeed: Integer;
    CropLeft, CropRight, CropTop, CropBottom: Integer;
    FrameScale: Integer;
    DiskNames: TArray<string>;
    SenarioLcdTop, SenarioLcdBottom: string;
  end;

  // The core and audio backend belong to Execute after Start. The UI only exchanges
  // input, commands and completed frame copies through FLock; it never runs NES code.
  TNesEmulationThread = class(TThread)
  private
    FConsole: TNesConsole;
    FNetplayOptions: TNetplayOptions;
    FNetplay: TNesNetplay;
    FNetplaySubor: TSuborKeyboard;
    FNetplayFamicom: TFamicomKeyboard;
    FNetplayPointer: TPoint;
    FNetplayTrigger, FNetplayReset: Boolean;
    FNetplayDiskChange: SmallInt;
    FNetplayTapeAction: Byte;
    FNetplayFcnsKeys, FNetplayFcnsAlternateKeys: Word;
    FMmc3IrqRevision: TMmc3IrqRevision;
    FAchievementObserver: IEmulationAchievementObserver;
    FPendingAchievementProgress: TBytes;
    FInputPortsCommand: TInputPortsCommand;
    FStorage: IStorage;
    FAudio: TPCMAudio;
    FMicrophone: IMicrophoneSource;
    FMicrophoneOverridden: Boolean;
    FAudioFormat: TPCMAudioFormat;
    FAudioEnabled: Boolean;
    FAudioVolume: Single;
    FDiskWriteProtected: Boolean;
    FOptions: TNesOptions;
    FOptionsPending: Boolean;
    FDiagnostics: TAudioDiagnostics;
    FInput: TNesInput;
    FPendingCoins: array[0..1] of Integer;
    FLock: TCriticalSection;
    FWake: TEvent;
    FRomPath: string;
    FSaveDirectory: string;
    FSnapshotDirectory: string;
    FTapeDirectory: string;
    FSelectedTapeFile: string;
    FSnapshotLock: TCriticalSection;
    FSnapshotDone: TEvent;
    FSnapshotPending, FSnapshotLoading: Boolean;
    FSnapshotTape, FUsesDataRecorder: Boolean;
    FSnapshotDisk: Boolean;
    FTapeAction: TTapeAction;
    FSnapshotName, FSnapshotError: string;
    FPowerPad: array[1..12] of Boolean;
    FScreenPowerPad: TPowerPadButtons;
    FPowerPadShortcuts: array[1..4] of Boolean;
    FResetRequested, FPauseRequested, FResumeRequested: Boolean;
    FRequestedPaused: Boolean;
    FFrame: TFrameBuffer;
    FWideFrame: TArray<Cardinal>;
    FWideFrameReady: Boolean;
    FFramePending: Boolean;
    FUsesSuborKeyboard: Boolean;
    FUsesFamicomKeyboard: Boolean;
    FUsesMiraclePiano: Boolean;
    FUsesGameinisInfrared: Boolean;
    FGameinisIrActive, FGameinisIrFell: Boolean;
    FMiracleKeys: TMiracleKeys;
    FStatus: TEmulationStatus;
    FRunFrameMs: Double;
    FPaused: Boolean;
    function NetplayActive: Boolean;
    function LocalFamicomKeyboard: TFamicomKeyboard;
    function LocalSuborKeyboard: TSuborKeyboard;
    function CapturePowerPadButtons: TPowerPadButtons;
    function CaptureNetplayInput(const Microphone: IMicrophoneSource): TNesNetplayInput;
    procedure RequestCoin(Player: Integer);
    function GetPaused: Boolean;
    procedure RunEmulation;
    procedure SnapshotCommand(const Name: string; Loading: Boolean);
    procedure WorkerCommand(const Name: string; Loading, Tape: Boolean; Action: TTapeAction; Disk: Boolean = False);
    procedure CaptureFrame;
    procedure UpdateDiskStatus;
    function ProcessSnapshot: Boolean;
    function AchievementObserver: IEmulationAchievementObserver;
    procedure RestorePendingAchievementProgress(const Observer: IEmulationAchievementObserver);
    function GetInputPorts: TCoreInputPorts;
    procedure SetInputPorts(const Ports: TCoreInputPorts);
  protected
    procedure Execute; override;
    procedure TerminatedSet; override;
  public
    // Validates the ROM before replacing the current session. Call Start once.
    constructor Create(const FileName: string; FourScoreEnabled: Boolean = False; RegionOverride: TRegionOverride = TRegionOverride.Auto; AudioEnabled: Boolean = True; AudioVolume: Single = 1; const SaveDirectory: string = ''; const SnapshotRoot: string = ''; const InputConfigFile: string = ''); overload;
    constructor Create(Stream: TStream; const Storage: IStorage; const RomName: string; FourScoreEnabled: Boolean = False; RegionOverride: TRegionOverride = TRegionOverride.Auto; AudioEnabled: Boolean = True; AudioVolume: Single = 1; const SaveDirectory: string = ''; const SnapshotRoot: string = ''; const InputConfigFile: string = ''); overload;
    destructor Destroy; override;
    procedure SetMicrophoneSource(const Source: IMicrophoneSource);
    procedure ConfigureAudio(Volume: Single);
    procedure ConfigureDiskWriteProtection(Value: Boolean);
    procedure ConfigureOptions(const Options: TNesOptions);
    procedure ConfigureNetplay(const Options: TNetplayOptions);
    procedure SetNetplayPointer(const Position: TPoint; Trigger: Boolean);
    procedure StopAndSave;
    procedure SetKey(Code: UInt32; Pressed: Boolean; const Keys, Keys2: TKeyMap); overload;
    procedure SetKey(Code: UInt32; Pressed: Boolean; const Keys, Keys2, Keys3, Keys4: TKeyMap); overload;
    procedure SetSuborKeys(const Keys: TSuborKeys);
    procedure SetMiracleKeys(const Keys: TMiracleKeys);
    function GetMiracleKeys: TMiracleKeys;
    procedure SetFamicomKeys(const Keys: TFamicomKeys);
    function GetFamicomKeys: TFamicomKeys;
    procedure SetPowerPadButtons(const Buttons: TPowerPadButtons);
    procedure GetButtons(out Buttons, Buttons2: TNesButtons);
    function GetSuborKeys: TSuborKeys;
    function GetSuborIndicators: TSuborIndicators;
    function GetPowerPadButtons: TPowerPadButtons;
    procedure ClearInput;
    function SetGameinisInfrared(Active: Boolean): Boolean;
    procedure SetButtons(Source: UInt32; Player: Integer; const Buttons: TNesButtons; const TurboButtons: TNesButtons = []);
    procedure InsertCoin1;
    procedure InsertCoin2;
    procedure SetAchievementObserver(const Observer: IEmulationAchievementObserver);
    procedure RequestReset;
    procedure RequestPause;
    procedure RequestResume;
    function TakeSnapshot(var Frame: TFrameBuffer; out Status: TEmulationStatus): Boolean; overload;
    function TakeSnapshot(var Frame: TFrameBuffer; out Status: TEmulationStatus; var WideFrame: TArray<Cardinal>): Boolean; overload;
    procedure SaveDiagnostics(const Prefix: string);
    // Synchronous commands executed by the worker at a frame boundary.
    procedure SaveSnapshot(const Name: string);
    procedure LoadSnapshot(const Name: string);
    procedure TapeCommand(Action: TTapeAction; const FileName: string = '');
    function GetDiscCount: Integer;
    function GetDiscName(Index: Integer): string;
    function GetDiscIndex: Integer;
    procedure ChangeDisc(Index: Integer);
    procedure OpenDisc(const Location: string);
    function GetTapeState: TTapeState;
    function GetTapeProgress: TTapeProgress;
    property UsesDataRecorder: Boolean read FUsesDataRecorder;
    property SnapshotDirectory: string read FSnapshotDirectory;
    property RunFrameMs: Double read FRunFrameMs;
    property UsesSuborKeyboard: Boolean read FUsesSuborKeyboard;
    property UsesMiraclePiano: Boolean read FUsesMiraclePiano;
    property UsesFamicomKeyboard: Boolean read FUsesFamicomKeyboard;
    property IsPausd: Boolean read GetPaused;
    property IsNetplayActive: Boolean read NetplayActive;
    property Console: TNesConsole read FConsole;
    property InputPorts: TCoreInputPorts read GetInputPorts write SetInputPorts;
  end;

implementation

uses
  System.Diagnostics, System.Math, System.IOUtils, System.UITypes, NES.Consts,
  Core.SavePaths, Core.Snapshots, Core.PerformanceHints, PCM.Audio.Null,
  NES.Mapper.Fcns;

constructor TNesEmulationThread.Create(const FileName: string; FourScoreEnabled: Boolean; RegionOverride: TRegionOverride; AudioEnabled: Boolean; AudioVolume: Single; const SaveDirectory, SnapshotRoot, InputConfigFile: string);
begin
  var Storage := TStorage.Default;
  var Stream := Storage.OpenRead(FileName);
  try
    Create(Stream, Storage, FileName, FourScoreEnabled, RegionOverride,
      AudioEnabled, AudioVolume, SaveDirectory, SnapshotRoot, InputConfigFile);
  finally
    Stream.Free;
  end;
end;

constructor TNesEmulationThread.Create(Stream: TStream; const Storage: IStorage; const RomName: string; FourScoreEnabled: Boolean; RegionOverride: TRegionOverride; AudioEnabled: Boolean; AudioVolume: Single; const SaveDirectory, SnapshotRoot, InputConfigFile: string);
begin
  inherited Create(True);
  FInputPortsCommand := TInputPortsCommand.Create;
  FStorage := Storage;
  if FStorage = nil then
    FStorage := TStorage.Default;
  FreeOnTerminate := False;
  FAudioEnabled := AudioEnabled;
  FAudioVolume := EnsureRange(AudioVolume, 0.0, 1.0);
  FLock := TCriticalSection.Create;
  FSnapshotLock := TCriticalSection.Create;
  FSnapshotDone := TEvent.Create(nil, True, False, '');
  FWake := TEvent.Create(nil, False, False, '');
  FInput := TNesInput.Create;
  FAudioFormat.SampleRate := NES_SAMPLE_RATE;
  FAudioFormat.Channels := 1;
  FAudioFormat.BlockFrames := AUDIO_BLOCK_SAMPLES;
  FAudioFormat.BlockCount := AUDIO_BLOCK_COUNT;
  FDiagnostics := TAudioDiagnostics.Create(FAudioFormat, FStorage);
  FRomPath := RomName;
  FSaveDirectory := SaveDirectory;
  if FSaveDirectory = '' then
    FSaveDirectory := FStorage.SaveRoot;
  FConsole := TNesConsole.Create(FourScoreEnabled, FStorage);
  var ConfigPath := InputConfigFile;
  if ConfigPath = '' then
    ConfigPath := FStorage.ConfigFile(ROM_SYSTEM_NES);

  // Preserve the legacy Zapper option when port 2 still follows automatic selection.
  var PortIni := FStorage.ReadConfig(ConfigPath);
  var Ports := ReadCoreInputPorts(PortIni);
  Ports.FourScore := FourScoreEnabled;
  try
    FDiskWriteProtected := PortIni.ReadBool('FDS', 'WriteProtected', False);
    FConsole.ConfigureDiskSystem(PortIni.ReadString('FDS', 'BIOSFile', ''), FDiskWriteProtected);
    FMmc3IrqRevision := ReadMmc3IrqRevision(PortIni);
    FConsole.LoadRom(Stream, RomName, RegionOverride, FMmc3IrqRevision);
    FOptions.Load(PortIni);
    FConsole.Ppu.SetCustomPalette(LoadNesPalette(FStorage, FOptions.PaletteFile));
    FConsole.ConfigureOptions(FOptions);
    if (FConsole.DiskSystem <> nil) and not FOptions.FdsAutoLoad then
      FConsole.DiskSystem.Eject;
    if (Ports.Devices[1] = 'auto') and PortIni.ReadBool('Input', 'Zapper', False) then
      Ports.Devices[1] := 'zapper';
  finally
    PortIni.Free;
  end;

  FConsole.ApplyInputPorts(Ports);
  FInputPortsCommand.Apply(Self, Ports, FWake);
  FUsesSuborKeyboard := FConsole.SuborKeyboard.Connected;
  FUsesFamicomKeyboard := FConsole.FamicomKeyboard.Connected;
  FUsesMiraclePiano := FConsole.UsesMiraclePiano;
  FUsesGameinisInfrared := FConsole.UsesGameinisInfrared;
  FUsesDataRecorder := FConsole.DataRecorder.Connected;
  var SnapshotBase := SnapshotRoot;
  if SnapshotBase = '' then
    SnapshotBase := FStorage.SnapshotRoot;
  FSnapshotDirectory := FStorage.GamePath(SnapshotBase, RomName, FConsole.RomIdentity, '');
  FTapeDirectory := FStorage.GamePath(FSaveDirectory, RomName, FConsole.RomIdentity, '');

  if FUsesDataRecorder then
  begin
    var Ini := FStorage.ReadConfig(ConfigPath);
    try
      var TapePath := Ini.ReadString('Ports', 'TapeFile', '');
      if TapePath = '' then
        TapePath := TPath.Combine(FTapeDirectory, 'data.tape');
      FConsole.DataRecorder.LoadTape(TapePath, True);
    finally
      Ini.Free;
    end;
  end;

  FStatus.TapeProgress := FConsole.DataRecorder.GetProgress;
  FStatus.TapeProgress.DefaultFile := True;
  FStatus.Region := FConsole.Region;
  UpdateDiskStatus;
  FConsole.Apu.SetSampleRate(NES_SAMPLE_RATE);
end;

procedure TNesEmulationThread.UpdateDiskStatus;
begin
  // Called before Start or with FLock held by the worker.
  FStatus.DiskSide := -1;
  FStatus.DiskNames := nil;
  var Floppy := FConsole.PcFloppy;
  if Floppy <> nil then
  begin
    if Floppy.Inserted then
      FStatus.DiskSide := 0;
    if Floppy.Name <> '' then
      FStatus.DiskNames := [Floppy.Name]
    else
      FStatus.DiskNames := [Floppy.DriveName];
    Exit;
  end;
  var Disk := FConsole.DiskSystem;
  if Disk = nil then
    Exit;
  FStatus.DiskSide := Disk.Side;
  SetLength(FStatus.DiskNames, Disk.Media.SideCount);
  for var i := 0 to High(FStatus.DiskNames) do
    FStatus.DiskNames[i] := Disk.Media.SideName(i);
end;

function TNesEmulationThread.GetDiscCount: Integer;
begin
  FLock.Enter;
  try
    Result := Length(FStatus.DiskNames);
  finally
    FLock.Leave;
  end;
end;

function TNesEmulationThread.GetDiscName(Index: Integer): string;
begin
  FLock.Enter;
  try
    if (Index < 0) or (Index >= Length(FStatus.DiskNames)) then
      raise EArgumentOutOfRangeException.Create('FDS side index');
    Result := FStatus.DiskNames[Index];
  finally
    FLock.Leave;
  end;
end;

function TNesEmulationThread.GetDiscIndex: Integer;
begin
  FLock.Enter;
  try
    Result := FStatus.DiskSide;
  finally
    FLock.Leave;
  end;
end;

procedure TNesEmulationThread.ChangeDisc(Index: Integer);
begin
  if (Index < -1) or (Index >= GetDiscCount) then
    raise EArgumentOutOfRangeException.Create('FDS side index');
  if NetplayActive then
  begin
    FLock.Enter;
    try
      if Index < 0 then
        FNetplayDiskChange := -1
      else
        FNetplayDiskChange := Index + 1;
    finally
      FLock.Leave;
    end;
    Exit;
  end;
  WorkerCommand(IntToStr(Index), False, False, TapeStop, True);
end;

procedure TNesEmulationThread.OpenDisc(const Location: string);
begin
  WorkerCommand(Location, True, False, TapeStop, True);
end;

procedure TNesEmulationThread.SetMicrophoneSource(const Source: IMicrophoneSource);
begin
  FLock.Enter;
  try
    FMicrophone := Source;
    FMicrophoneOverridden := True;
  finally
    FLock.Leave;
  end;
  FWake.SetEvent;
end;

procedure TNesEmulationThread.ConfigureAudio(Volume: Single);
begin
  FLock.Enter;
  try
    FAudioVolume := EnsureRange(Volume, 0.0, 1.0);
  finally
    FLock.Leave;
  end;
  FWake.SetEvent;
end;

function TNesEmulationThread.NetplayActive: Boolean;
begin
  Result := FNetplayOptions.Role <> TNetplayRole.Disabled;
end;

procedure TNesEmulationThread.ConfigureNetplay(const Options: TNetplayOptions);
begin
  if not Suspended or Finished or NetplayActive then
    raise ENetplay.Create('Configure LAN netplay before starting the NES core');
  if (Options.Role = TNetplayRole.Disabled) or (Options.Port = 0) then
    raise ENetplay.Create('Invalid LAN netplay endpoint');
  if not FConsole.HasCartridge then
    raise ENetplay.Create('No NES game is loaded');
  if FUsesSuborKeyboard then
  begin
    FNetplaySubor := TSuborKeyboard.Create;
    FNetplaySubor.Model := FConsole.SuborKeyboard.Model;
  end;
  if FUsesFamicomKeyboard then
    FNetplayFamicom := TFamicomKeyboard.Create;
  FNetplayPointer := Point(-1, -1);
  FDiskWriteProtected := False;
  FConsole.SetDiskWriteProtection(False);
  FOptions := TNesOptions.Defaults;
  FOptions.CoreMode := TNesCoreMode.CycleAccurate;
  FOptionsPending := False;
  FConsole.ConfigureOptions(FOptions);
  FConsole.Ppu.SetCustomPalette(nil);
  FNetplayOptions := Options;
end;

procedure TNesEmulationThread.SetNetplayPointer(const Position: TPoint; Trigger: Boolean);
begin
  FLock.Enter;
  try
    FNetplayPointer := Position;
    FNetplayTrigger := Trigger;
  finally
    FLock.Leave;
  end;
end;

function TNesEmulationThread.LocalSuborKeyboard: TSuborKeyboard;
begin
  Result := FNetplaySubor;
  if Result = nil then
    Result := FConsole.SuborKeyboard;
end;

function TNesEmulationThread.LocalFamicomKeyboard: TFamicomKeyboard;
begin
  Result := FNetplayFamicom;
  if Result = nil then
    Result := FConsole.FamicomKeyboard;
end;

function TNesEmulationThread.CaptureNetplayInput(const Microphone: IMicrophoneSource): TNesNetplayInput;
begin
  Result := Default(TNesNetplayInput);
  FLock.Enter;
  try
    for var Button := Low(TNesButton) to High(TNesButton) do
    begin
      if FInput.IsPressed(1, Button) then
        Result.Pad := Result.Pad or (1 shl Ord(Button));
      if FInput.IsPressed(2, Button) then
        Result.ExtraPad := Result.ExtraPad or (1 shl Ord(Button));
    end;
    if FConsole.UsesPowerPad then
      Result.PowerPad := CapturePowerPadButtons;
    if FUsesSuborKeyboard then
      Result.SuborKeys := LocalSuborKeyboard.GetPressedKeys;
    if FUsesFamicomKeyboard then
      Result.FamicomKeys := LocalFamicomKeyboard.GetPressedKeys;
    if FUsesMiraclePiano then
      Result.PianoKeys := FMiracleKeys + FConsole.MiraclePiano.GetPressedKeys;
    Result.FcnsKeys := FNetplayFcnsKeys;
    Result.FcnsAlternateKeys := FNetplayFcnsAlternateKeys;
    if (FNetplayPointer.X >= 0) and (FNetplayPointer.X <= High(SmallInt)) and
      (FNetplayPointer.Y >= 0) and (FNetplayPointer.Y <= High(SmallInt)) then
    begin
      Result.Flags := Result.Flags or NES_NETPLAY_POINTER;
      Result.PointerX := FNetplayPointer.X;
      Result.PointerY := FNetplayPointer.Y;
    end;
    if FNetplayTrigger then
      Result.Flags := Result.Flags or NES_NETPLAY_TRIGGER;
    if FGameinisIrActive then
      Result.Flags := Result.Flags or NES_NETPLAY_IR_ACTIVE;
    if FGameinisIrFell then
      Result.Flags := Result.Flags or NES_NETPLAY_IR_FELL;
    if FNetplayReset then
      Result.Flags := Result.Flags or NES_NETPLAY_RESET;
    FGameinisIrFell := False;
    FNetplayReset := False;
    for var Player := Low(FPendingCoins) to High(FPendingCoins) do
      if FPendingCoins[Player] > 0 then
      begin
        Result.Coins := Result.Coins or (1 shl Player);
        Dec(FPendingCoins[Player]);
      end;
    Result.DiskChange := FNetplayDiskChange;
    FNetplayDiskChange := 0;
    Result.TapeAction := FNetplayTapeAction;
    FNetplayTapeAction := 0;
  finally
    FLock.Leave;
  end;
  if Microphone <> nil then
    Result.Microphone := FConsole.SampleMicrophoneLevel(Microphone);
end;

procedure TNesEmulationThread.ConfigureOptions(const Options: TNesOptions);
begin
  if NetplayActive then
    Exit;
  FLock.Enter;
  try
    FOptions := Options;
    FOptions.Normalize;
    FOptionsPending := True;
  finally
    FLock.Leave;
  end;
  FWake.SetEvent;
end;

procedure TNesEmulationThread.ConfigureDiskWriteProtection(Value: Boolean);
begin
  if NetplayActive then
    Exit;
  FLock.Enter;
  try
    FDiskWriteProtected := Value;
  finally
    FLock.Leave;
  end;
  FWake.SetEvent;
end;

procedure TNesEmulationThread.StopAndSave;
begin
  Terminate;
  if Suspended then
    Start;
  WaitFor;
  // Retry on the caller after joining, propagating any disk error to the UI.
  // Execute's final save also covers owners that just destroy the thread.
  if not NetplayActive then
  begin
    FConsole.SaveBattery;
    FConsole.DataRecorder.Stop;
  end;
end;

destructor TNesEmulationThread.Destroy;
begin
  // TThread.Destroy also handles a suspended thread / failed constructor.
  // Wake first, and join before freeing anything Execute can still access.
  Terminate;
  inherited;
  FInputPortsCommand.Free;
  FNetplaySubor.Free;
  FNetplayFamicom.Free;
  FConsole.Free;
  FDiagnostics.Free;
  FInput.Free;
  FWake.Free;
  FLock.Free;
  FSnapshotDone.Free;
  FSnapshotLock.Free;
end;

function TNesEmulationThread.GetInputPorts: TCoreInputPorts;
begin
  Result := FInputPortsCommand.GetPorts;
end;

procedure TNesEmulationThread.SetInputPorts(const Ports: TCoreInputPorts);
begin
  if NetplayActive then
    Exit;
  FInputPortsCommand.Apply(Self, Ports, FWake);
end;

procedure TNesEmulationThread.SaveSnapshot(const Name: string);
begin
  SnapshotCommand(Name, False);
end;

procedure TNesEmulationThread.LoadSnapshot(const Name: string);
begin
  SnapshotCommand(Name, True);
end;

procedure TNesEmulationThread.SnapshotCommand(const Name: string; Loading: Boolean);
begin
  ValidateSnapshotName(Name);

  WorkerCommand(Name, Loading, False, TapeStop);
end;

procedure TNesEmulationThread.TapeCommand(Action: TTapeAction; const FileName: string);
begin
  if not FUsesDataRecorder then
    raise ENesException.Create('No data recorder connected');

  if NetplayActive and (Action <= TapeForward) then
  begin
    if (FileName <> '') and (Action = TapePlay) then
      raise ENetplay.Create('Select the cassette on both computers before playing it');
    FLock.Enter;
    try
      FNetplayTapeAction := Ord(Action) + 1;
    finally
      FLock.Leave;
    end;
    Exit;
  end;
  WorkerCommand(FileName, False, True, Action);
end;

function TNesEmulationThread.GetTapeState: TTapeState;
begin
  FLock.Enter;
  try
    Result := FStatus.TapeState;
  finally
    FLock.Leave;
  end;
end;

function TNesEmulationThread.GetTapeProgress: TTapeProgress;
begin
  FLock.Enter;
  try
    Result := FStatus.TapeProgress;
  finally
    FLock.Leave;
  end;
end;

procedure TNesEmulationThread.WorkerCommand(const Name: string; Loading, Tape: Boolean; Action: TTapeAction; Disk: Boolean);
begin
  if NetplayActive and not ((Disk and Loading) or
    (Tape and (Action in [TapeSaveAs, TapeSelectFile, TapeDefaultFile]))) then
    raise ENetplay.Create('Snapshots are unavailable during LAN netplay');
  FSnapshotLock.Enter;
  try
    if Suspended or Terminated or Finished then
      raise ENesException.Create('Emulation worker is not running');

    FLock.Enter;
    try
      if NetplayActive and (FStatus.FrameNumber = 0) then
        raise ENetplay.Create('Connect the other player before changing media');
      FSnapshotDone.ResetEvent;
      FSnapshotName := Name;
      FSnapshotLoading := Loading;
      FSnapshotTape := Tape;
      FSnapshotDisk := Disk;
      FTapeAction := Action;
      FSnapshotError := '';
      FSnapshotPending := True;
    finally
      FLock.Leave;
    end;
    FWake.SetEvent;
    case WaitForSnapshotCommand(Self, FSnapshotDone, FLock, FSnapshotPending, not (Tape or Disk)) of
      wrTimeout:
        raise ENesException.Create('Emulation did not start the snapshot in time');
      wrSignaled:
        ;
    else
      raise ENesException.Create('Emulation stopped before completing the command');
    end;

    FLock.Enter;
    try
      if FSnapshotError <> '' then
        raise ENesException.Create(FSnapshotError);
    finally
      FLock.Leave;
    end;
  finally
    FSnapshotLock.Leave;
  end;
end;

function TNesEmulationThread.ProcessSnapshot: Boolean;
begin
  Result := False;
  var Name: string;
  var Loading: Boolean;
  var Tape: Boolean;
  var Disk: Boolean;
  var Action: TTapeAction;
  FLock.Enter;
  try
    if not FSnapshotPending then
      Exit;

    Name := FSnapshotName;
    Loading := FSnapshotLoading;
    Tape := FSnapshotTape;
    Disk := FSnapshotDisk;
    Action := FTapeAction;
    FSnapshotPending := False;
  finally
    FLock.Leave;
  end;
  var ErrorText := '';
  try
    if Disk then
    begin
      if Loading then
      begin
        if NetplayActive then
          FNetplay.SelectDisk(Name)
        else
          FConsole.OpenDisk(Name, FSaveDirectory);
      end
      else if FConsole.PcFloppy <> nil then
        FConsole.PcFloppy.Inserted := StrToInt(Name) >= 0
      else if FConsole.DiskSystem = nil then
        raise ENesException.Create('No NES disk drive is connected')
      else if StrToInt(Name) < 0 then
      begin
        FConsole.SaveBattery;
        FConsole.DiskSystem.Eject;
      end
      else
      begin
        FConsole.SaveBattery;
        FConsole.DiskSystem.InsertSide(StrToInt(Name));
      end;
    end
    else if Tape then
    begin
      var TapePath := FSelectedTapeFile;
      if TapePath = '' then
        TapePath := TPath.Combine(FTapeDirectory, 'data.tape');
      case Action of
        TapePlay, TapeRecord:
          begin
            if Name <> '' then
              TapePath := Name;
            if FConsole.DataRecorder.GetProgress.FileName <> TapePath then
              FConsole.DataRecorder.LoadTape(TapePath, Action = TapeRecord);
            if Action = TapePlay then
              FConsole.DataRecorder.ResumeTape
            else
            begin
              FStorage.EnsureFolder(ExtractFilePath(ExpandFileName(TapePath)));
              FConsole.DataRecorder.RecordTape(TapePath);
            end;
          end;
        TapeStop:
          FConsole.DataRecorder.Stop;
        TapeSaveAs:
          begin
            if NetplayActive and FConsole.DataRecorder.Recording then
              raise ENetplay.Create('Stop the recording before exporting the cassette');
            FConsole.DataRecorder.SaveCopy(Name);
          end;
        TapeRewind, TapeForward:
          begin
            var Progress := FConsole.DataRecorder.GetProgress;
            var Step := Int64(Progress.TapeBytes div 20);
            if Step < 1 then
              Step := 1;
            if Action = TapeRewind then
              Step := -Step;
            FConsole.DataRecorder.SeekRelative(Step);
          end;
        TapeSelectFile:
          begin
            if Name = '' then
              raise ENesException.Create('A cassette filename is required');

            if NetplayActive then
              FNetplay.SelectTape(Name, False)
            else
              FConsole.DataRecorder.LoadTape(Name, True);
            FSelectedTapeFile := Name;
          end;
        TapeDefaultFile:
          begin
            var DefaultTape := TPath.Combine(FTapeDirectory, 'data.tape');
            if NetplayActive then
              FNetplay.SelectTape(DefaultTape, True)
            else
              FConsole.DataRecorder.LoadTape(DefaultTape, True);
            FSelectedTapeFile := '';
          end;
      end;
    end
    else
    begin
      var Path := ResolveSnapshotPath(FSnapshotDirectory, Name);
      if Loading then
      begin
        var Progress: TBytes;
        FConsole.LoadSnapshot(Path, Progress);
        var Observer := AchievementObserver;
        if Observer <> nil then
        begin
          FPendingAchievementProgress := nil;
          Observer.RestoreProgress(Progress);
        end
        else
          FPendingAchievementProgress := Progress;
        FAudio.Clear;
        FLock.Enter;
        try
          FDiagnostics.Clear;
          CaptureFrame;
          FStatus.Error := '';
        finally
          FLock.Leave;
        end;
        Result := True;
      end
      else
      begin
        var Observer := AchievementObserver;
        var Progress := FPendingAchievementProgress;
        if Observer <> nil then
        begin
          RestorePendingAchievementProgress(Observer);
          Progress := Observer.CaptureProgress;
        end;
        FConsole.SaveSnapshot(Path, Progress);
      end;
    end;
  except
    on E: Exception do
      ErrorText := E.Message;
  end;
  FLock.Enter;
  try
    FSnapshotError := ErrorText;
    UpdateDiskStatus;
    FStatus.TapeState := FConsole.DataRecorder.TransportState;
    FStatus.TapeProgress := FConsole.DataRecorder.GetProgress;
    FStatus.TapeProgress.DefaultFile := FSelectedTapeFile = '';
  finally
    FLock.Leave;
  end;
  FSnapshotDone.SetEvent;
end;

procedure TNesEmulationThread.TerminatedSet;
begin
  inherited;
  if FWake <> nil then
    FWake.SetEvent;
end;

procedure TNesEmulationThread.SetKey(Code: UInt32; Pressed: Boolean; const Keys, Keys2: TKeyMap);
begin
  SetKey(Code, Pressed, Keys, Keys2, Default(TKeyMap), Default(TKeyMap));
end;

procedure TNesEmulationThread.SetKey(Code: UInt32; Pressed: Boolean; const Keys, Keys2, Keys3, Keys4: TKeyMap);
const
  PadKeys: array[1..12] of UInt32 = (vk1, vk2, vk3, vk4, vk5, vk6, vk7, vk8, vk9, vk0, vkMinus, vkEqual);
begin
  if Code = 0 then
    Exit;

  FLock.Enter;
  try
    if NetplayActive then
    begin
      if FConsole.UsesFcnsController and TMapperFcns.UpdateHostKey(Code, Pressed,
        FNetplayFcnsKeys, FNetplayFcnsAlternateKeys) then
        Exit;
    end
    else if FConsole.SetFcnsHostKey(Code, Pressed) then
      Exit;
    if FUsesMiraclePiano then
    begin
      var PianoKey := TMiraclePianoDevice.HostKey(Code);
      if PianoKey >= 0 then
      begin
        if Pressed then
          Include(FMiracleKeys, TMiracleKey(PianoKey))
        else
          Exclude(FMiracleKeys, TMiracleKey(PianoKey));
        Exit;
      end;
      // Piano notes own the letter keys. Menu controls stay accessible.
      var MenuKey: TNesButton;
      case Code of
        vkReturn:
          MenuKey := TNesButton.Start;
        vkTab:
          MenuKey := TNesButton.Select;
        vkBack:
          MenuKey := TNesButton.B;
        vkUp:
          MenuKey := TNesButton.Up;
        vkDown:
          MenuKey := TNesButton.Down;
        vkLeft:
          MenuKey := TNesButton.Left;
        vkRight:
          MenuKey := TNesButton.Right;
      else
        Exit;
      end;
      FInput.SetButton(INPUT_KEYBOARD, 1, MenuKey, Pressed);
      if Code = vkReturn then
        FInput.SetButton(INPUT_KEYBOARD, 1, TNesButton.A, Pressed);
      Exit;
    end;

    if FUsesSuborKeyboard then
      LocalSuborKeyboard.SetHostKey(Code, Pressed);

    if FUsesFamicomKeyboard then
      LocalFamicomKeyboard.SetHostKey(Code, Pressed);

    FInput.SetKey(1, Code, Pressed, Keys);
    FInput.SetKey(2, Code, Pressed, Keys2);
    FInput.SetKey(3, Code, Pressed, Keys3);
    FInput.SetKey(4, Code, Pressed, Keys4);
    if Code = Keys.A then
      FPowerPadShortcuts[1] := Pressed;
    if Code = Keys.B then
      FPowerPadShortcuts[2] := Pressed;
    if Code = Keys.Left then
      FPowerPadShortcuts[3] := Pressed;
    if Code = Keys.Right then
      FPowerPadShortcuts[4] := Pressed;
    for var Button := Low(PadKeys) to High(PadKeys) do
      if Code = PadKeys[Button] then
        FPowerPad[Button] := Pressed;
  finally
    FLock.Leave;
  end;
end;

procedure TNesEmulationThread.SetSuborKeys(const Keys: TSuborKeys);
begin
  FLock.Enter;
  try
    if FUsesSuborKeyboard then
      LocalSuborKeyboard.SetScreenKeys(Keys);
  finally
    FLock.Leave;
  end;
end;

procedure TNesEmulationThread.SetMiracleKeys(const Keys: TMiracleKeys);
begin
  FLock.Enter;
  try
    if FUsesMiraclePiano then
      FConsole.MiraclePiano.SetScreenKeys(Keys);
  finally
    FLock.Leave;
  end;
end;

function TNesEmulationThread.GetMiracleKeys: TMiracleKeys;
begin
  FLock.Enter;
  try
    Result := FMiracleKeys + FConsole.MiraclePiano.GetPressedKeys;
  finally
    FLock.Leave;
  end;
end;

procedure TNesEmulationThread.SetFamicomKeys(const Keys: TFamicomKeys);
begin
  FLock.Enter;
  try
    if FUsesFamicomKeyboard then
      LocalFamicomKeyboard.SetScreenKeys(Keys);
  finally
    FLock.Leave;
  end;
end;

function TNesEmulationThread.GetFamicomKeys: TFamicomKeys;
begin
  FLock.Enter;
  try
    Result := LocalFamicomKeyboard.GetPressedKeys;
  finally
    FLock.Leave;
  end;
end;

procedure TNesEmulationThread.SetPowerPadButtons(const Buttons: TPowerPadButtons);
begin
  FLock.Enter;
  try
    FScreenPowerPad := Buttons;
  finally
    FLock.Leave;
  end;
end;

function TNesEmulationThread.SetGameinisInfrared(Active: Boolean): Boolean;
begin
  Result := FUsesGameinisInfrared;
  if not Result then
    Exit;

  FLock.Enter;
  try
    if FGameinisIrActive and not Active then
      FGameinisIrFell := True;
    FGameinisIrActive := Active;
  finally
    FLock.Leave;
  end;
end;

procedure TNesEmulationThread.ClearInput;
begin
  FLock.Enter;
  try
    FInput.Clear;
    FMiracleKeys := [];
    FConsole.MiraclePiano.ClearInput;
    if NetplayActive then
    begin
      FNetplayFcnsKeys := 0;
      FNetplayFcnsAlternateKeys := 0;
      FNetplayPointer := Point(-1, -1);
      FNetplayTrigger := False;
      if FGameinisIrActive then
        FGameinisIrFell := True;
      if FNetplaySubor <> nil then
        FNetplaySubor.Clear;
      if FNetplayFamicom <> nil then
        FNetplayFamicom.Clear;
    end
    else
    begin
      FConsole.ClearFcnsInput;
      FConsole.SuborKeyboard.Clear;
      FConsole.FamicomKeyboard.Clear;
      FGameinisIrFell := False;
    end;
    FGameinisIrActive := False;
    FScreenPowerPad := [];
    FillChar(FPowerPad, SizeOf(FPowerPad), 0);
    FillChar(FPowerPadShortcuts, SizeOf(FPowerPadShortcuts), 0);
  finally
    FLock.Leave;
  end;
end;

procedure TNesEmulationThread.SetButtons(Source: UInt32; Player: Integer; const Buttons, TurboButtons: TNesButtons);
begin
  FLock.Enter;
  try
    for var Button := Low(TNesButton) to High(TNesButton) do
      FInput.SetButton(Source, Player, Button, Button in Buttons);
    FInput.SetTurboButton(Source, Player, TNesButton.A, TNesButton.A in TurboButtons);
    FInput.SetTurboButton(Source, Player, TNesButton.B, TNesButton.B in TurboButtons);
  finally
    FLock.Leave;
  end;
end;

procedure TNesEmulationThread.GetButtons(out Buttons, Buttons2: TNesButtons);
begin
  FLock.Enter;
  try
    Buttons := [];
    Buttons2 := [];
    for var Button := Low(TNesButton) to High(TNesButton) do
    begin
      if FInput.IsPressed(1, Button) then
        Include(Buttons, Button);
      if FInput.IsPressed(2, Button) then
        Include(Buttons2, Button);
    end;
  finally
    FLock.Leave;
  end;
end;

function TNesEmulationThread.GetSuborKeys: TSuborKeys;
begin
  FLock.Enter;
  try
    Result := LocalSuborKeyboard.GetPressedKeys;
  finally
    FLock.Leave;
  end;
end;

function TNesEmulationThread.GetSuborIndicators: TSuborIndicators;
begin
  FLock.Enter;
  try
    Result := FConsole.SuborKeyboard.Indicators;
  finally
    FLock.Leave;
  end;
end;

function TNesEmulationThread.CapturePowerPadButtons: TPowerPadButtons;
begin
  Result := FScreenPowerPad;
  for var Button := Low(FPowerPad) to High(FPowerPad) do
    if FPowerPad[Button] then
      Include(Result, Button);
  for var Button := Low(FPowerPadShortcuts) to High(FPowerPadShortcuts) do
    if FPowerPadShortcuts[Button] then
      Include(Result, Button);
end;

function TNesEmulationThread.GetPowerPadButtons: TPowerPadButtons;
begin
  FLock.Enter;
  try
    Result := CapturePowerPadButtons;
  finally
    FLock.Leave;
  end;
end;

procedure TNesEmulationThread.RequestCoin(Player: Integer);
begin
  if not FConsole.HasCoinAcceptor then
    Exit;

  FLock.Enter;
  try
    if FPendingCoins[Player] < High(Integer) then
      Inc(FPendingCoins[Player]);
  finally
    FLock.Leave;
  end;
  FWake.SetEvent;
end;

procedure TNesEmulationThread.InsertCoin1;
begin
  RequestCoin(0);
end;

procedure TNesEmulationThread.InsertCoin2;
begin
  RequestCoin(1);
end;

function TNesEmulationThread.AchievementObserver: IEmulationAchievementObserver;
begin
  FLock.Enter;
  try
    Result := FAchievementObserver;
  finally
    FLock.Leave;
  end;
end;

procedure TNesEmulationThread.SetAchievementObserver(const Observer: IEmulationAchievementObserver);
var
  Previous: IEmulationAchievementObserver;
begin
  FLock.Enter;
  try
    Previous := FAchievementObserver;
    FAchievementObserver := Observer;
  finally
    FLock.Leave;
  end;
  Previous := nil;
end;

procedure TNesEmulationThread.RestorePendingAchievementProgress(const Observer: IEmulationAchievementObserver);
begin
  if Length(FPendingAchievementProgress) <> 0 then
  begin
    Observer.RestoreProgress(FPendingAchievementProgress);
    FPendingAchievementProgress := nil;
  end;
end;

procedure TNesEmulationThread.RequestReset;
begin
  FLock.Enter;
  try
    if NetplayActive then
    begin
      FNetplayReset := True;
      Exit;
    end;
    FillChar(FPendingCoins, SizeOf(FPendingCoins), 0);
    FResetRequested := True;
    FRequestedPaused := False;
    FPauseRequested := False;
    FResumeRequested := False;
    FStatus.Error := '';
    FFramePending := False;
  finally
    FLock.Leave;
  end;
  FWake.SetEvent;
end;

procedure TNesEmulationThread.RequestPause;
begin
  if NetplayActive then
    Exit;
  FLock.Enter;
  try
    FPauseRequested := True;
    FRequestedPaused := True;
    FResumeRequested := False;
  finally
    FLock.Leave;
  end;
  FWake.SetEvent;
end;

procedure TNesEmulationThread.RequestResume;
begin
  FLock.Enter;
  try
    FResumeRequested := True;
    FRequestedPaused := False;
    FPauseRequested := False;
  finally
    FLock.Leave;
  end;
  FWake.SetEvent;
end;

function TNesEmulationThread.GetPaused: Boolean;
begin
  FLock.Enter;
  try
    // Report the latest host request even while the worker is between frame
    // boundaries. A fault still holds the core paused until reset/state load.
    Result := FRequestedPaused or (FStatus.Error <> '');
  finally
    FLock.Leave;
  end;
end;

procedure TNesEmulationThread.CaptureFrame;
begin
  if FConsole.Zapper.DrawingTablet then
  begin
    FStatus.SenarioLcdTop := FConsole.SenarioLcdLine(0);
    FStatus.SenarioLcdBottom := FConsole.SenarioLcdLine(1);
  end;
  FFrame := FConsole.Ppu.Frame;
  FWideFrameReady := FConsole.Ppu.WideFrameReady;
  if FWideFrameReady then
  begin
    var Source := FConsole.Ppu.WideFrame;
    SetLength(FWideFrame, Length(Source));
    Move(Source[0], FWideFrame[0], Length(Source) * SizeOf(Cardinal));
  end;
  FFramePending := True;
end;

function TNesEmulationThread.TakeSnapshot(var Frame: TFrameBuffer; out Status: TEmulationStatus): Boolean;
begin
  var Unused: TArray<Cardinal>;
  Result := TakeSnapshot(Frame, Status, Unused);
end;

function TNesEmulationThread.TakeSnapshot(var Frame: TFrameBuffer; out Status: TEmulationStatus; var WideFrame: TArray<Cardinal>): Boolean;
begin
  FLock.Enter;
  try
    Status := FStatus;
    Status.CropLeft := FOptions.CropLeft;
    Status.CropRight := FOptions.CropRight;
    Status.CropTop := FOptions.CropTop;
    Status.CropBottom := FOptions.CropBottom;
    Result := FFramePending;
    if Result then
    begin
      Frame := FFrame;
      Status.FrameScale := 1;
      if FWideFrameReady then
      begin
        // Exchange the mailbox with the consumer's reusable buffer.
        var Previous := WideFrame;
        WideFrame := FWideFrame;
        FWideFrame := Previous;
        Status.FrameScale := 2;
      end;
      FFramePending := False;
    end;
  finally
    FLock.Leave;
  end;
end;

procedure TNesEmulationThread.SaveDiagnostics(const Prefix: string);
begin
  var Snapshot: TAudioDiagnostics;
  var AudioError: string;
  FLock.Enter;
  try
    Snapshot := FDiagnostics.Clone;
    AudioError := FStatus.AudioError;
  finally
    FLock.Leave;
  end;
  try
    // File I/O never blocks the emulation thread.
    Snapshot.Save(Prefix, FRomPath, AudioError);
  finally
    Snapshot.Free;
  end;
end;

procedure TNesEmulationThread.Execute;
begin
  if Terminated then
    Exit;

  try
    if NetplayActive then
      FNetplay := TNesNetplay.Create(FConsole, FNetplayOptions, FMmc3IrqRevision,
        function: Boolean
        begin
          Result := Terminated;
        end)
    else
      FConsole.LoadBattery(FSaveDirectory);
    try
      // Native backends may require initialization and teardown on the same thread.
      if FAudioEnabled then
        FAudio := CreateGameAudio(FAudioFormat)
      else
        FAudio := TPCMAudio.Create(FAudioFormat, TPCMAudioBackendNull.Create(FAudioFormat));
      try
        FLock.Enter;
        try
          FStatus.AudioError := FAudio.Error;
          FStatus.AudioQueue := FAudio.QueueState;
          FStatus.TapeState := FConsole.DataRecorder.TransportState;
          FStatus.TapeProgress := FConsole.DataRecorder.GetProgress;
          FStatus.TapeProgress.DefaultFile := FSelectedTapeFile = '';
        finally
          FLock.Leave;
        end;
        RunEmulation;
      finally
        FreeAndNil(FAudio);
      end;
    finally
      FreeAndNil(FNetplay);
      if not NetplayActive then
      begin
        FConsole.SaveBattery;
        FConsole.DataRecorder.Stop;
      end;
    end;
  except
    on E: Exception do
    begin
      if NetplayActive and Terminated then
        Exit;
      FLock.Enter;
      try
        FStatus.Error := E.Message;
      finally
        FLock.Leave;
      end;
    end;
  end;
end;

procedure TNesEmulationThread.RunEmulation;
begin
  var ReadAchievementMemory: TEmulationAchievementRead :=
    function(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal
    begin
      Result := FConsole.ReadAchievementMemory(Address, Buffer, Count);
    end;
  var Samples: TArray<SmallInt>;
  SetLength(Samples, FAudioFormat.BlockFrames);
  var FramePeriod: Int64;
  var NextFrame := TStopwatch.GetTimeStamp;
  var FpsStart := NextFrame;
  var Frames := 0;
  var PlaybackSpeed := 1;
  var LastDiskSide := FStatus.DiskSide;
  var Options: TNesOptions;
  FPaused := False;
  var UsesMicrophone := FConsole.UsesKaraokeMicrophone;
  var DefaultMicrophone: IMicrophoneSource := nil;
  var TriedDefaultMicrophone := False;
  var Failed := False;
  var NextSave := TStopwatch.GetTimeStamp + TStopwatch.Frequency * 5;
  var FrameHints := TEmulationPerformanceHints.Create(Round(1000000000.0 / FrameRate(FConsole.Region)), ROM_CORE_ID_NES);
  try
    while not Terminated do
    begin
      try
        FLock.Enter;
        try
          FConsole.SetDiskWriteProtection(FDiskWriteProtected);
          if FOptionsPending then
          begin
            FConsole.ConfigureOptions(FOptions);
            FOptionsPending := False;
            // Crop changes must also publish while paused, without advancing CPU.
            CaptureFrame;
          end;
          Options := FOptions;
        finally
          FLock.Leave;
        end;
        FInputPortsCommand.Process(
          procedure(const Ports: TCoreInputPorts)
          begin
            FLock.Enter;
            try
              FConsole.ApplyInputPorts(Ports);
              FUsesSuborKeyboard := FConsole.SuborKeyboard.Connected;
              FUsesFamicomKeyboard := FConsole.FamicomKeyboard.Connected;
              FUsesMiraclePiano := FConsole.UsesMiraclePiano;
              FUsesDataRecorder := FConsole.DataRecorder.Connected;
              FStatus.TapeState := FConsole.DataRecorder.TransportState;
              FStatus.TapeProgress := FConsole.DataRecorder.GetProgress;
            finally
              FLock.Leave;
            end;
          end);
        if ProcessSnapshot then
        begin
          FrameHints.Pause;
          NextFrame := TStopwatch.GetTimeStamp;
          FpsStart := NextFrame;
          Frames := 0;
          if Failed then
          begin
            FLock.Enter;
            try
              FPaused := FRequestedPaused;
            finally
              FLock.Leave;
            end;
          end;
          Failed := False;
        end;
        var Microphone: IMicrophoneSource := nil;
        var UseDefaultMicrophone := False;
        var AudioVolume: Single;
        var PianoKeys: TMiracleKeys;
        var ResetRequested: Boolean;
        var PauseRequested: Boolean;
        var ResumeRequested: Boolean;
        FLock.Enter;
        try
          if UsesMicrophone then
          begin
            Microphone := FMicrophone;
            UseDefaultMicrophone := not FMicrophoneOverridden;
          end;
          AudioVolume := FAudioVolume;
          ResetRequested := FResetRequested;
          FResetRequested := False;
          PauseRequested := FPauseRequested;
          FPauseRequested := False;
          ResumeRequested := FResumeRequested;
          FResumeRequested := False;
          if not NetplayActive then
          begin
            FInput.Apply(1, FConsole.Controller1);
            FInput.Apply(2, FConsole.Controller2);
            if FUsesMiraclePiano then
            begin
              for var Button := Low(TNesButton) to High(TNesButton) do
                FConsole.Controller2.SetButton(Button, FInput.IsPressed(1, Button) or FInput.IsPressed(2, Button));
            end;
            PianoKeys := FMiracleKeys + FConsole.MiraclePiano.GetPressedKeys;
            FInput.Apply(3, FConsole.Controller3);
            FInput.Apply(4, FConsole.Controller4);
            var Panels := CapturePowerPadButtons;
            for var Button := Low(TPowerPadButton) to High(TPowerPadButton) do
              FConsole.Controller2.SetPowerPadButton(Button, Button in Panels);
          end;
        finally
          FLock.Leave;
        end;

        if ResetRequested then
        begin
          FrameHints.Pause;
          FAudio.Clear;
          FConsole.Reset;
          FPendingAchievementProgress := nil;
          var Observer := AchievementObserver;
          if Observer <> nil then
            Observer.Reset;
          FLock.Enter;
          try
            FDiagnostics.Clear;
            FStatus := Default(TEmulationStatus);
            FStatus.Region := FConsole.Region;
            FStatus.AudioError := FAudio.Error;
            FFramePending := False;
          finally
            FLock.Leave;
          end;
          NextFrame := TStopwatch.GetTimeStamp;
          FpsStart := NextFrame;
          Frames := 0;
          FPaused := False;
          Failed := False;
        end;

        if ResumeRequested and FPaused and not Failed then
        begin
          FPaused := False;
          NextFrame := TStopwatch.GetTimeStamp;
          FpsStart := NextFrame;
          Frames := 0;
        end;

        if PauseRequested then
        begin
          FrameHints.Pause;
          FAudio.Clear;
          FPaused := True;
          FConsole.SaveBattery;
        end;

        if FPaused then
        begin
          FrameHints.Pause;
          FConsole.SetMicrophoneSource(nil);
          DefaultMicrophone := nil;
          TriedDefaultMicrophone := False;
          FWake.WaitFor(INFINITE);
          Continue;
        end;

        if UsesMicrophone then
        begin
          if UseDefaultMicrophone then
          begin
            if not TriedDefaultMicrophone then
            begin
              DefaultMicrophone := OpenHostMicrophone;
              TriedDefaultMicrophone := True;
            end;
            Microphone := DefaultMicrophone;
          end
          else
            DefaultMicrophone := nil;
          if NetplayActive then
          begin
            if UseDefaultMicrophone then
              Microphone := DefaultMicrophone;
          end
          else
            FConsole.SetMicrophoneSource(Microphone);
        end;

        // Fast loading changes only the host deadline. Every CPU/PPU/disk
        // cycle is still executed, including IRQ, DMA and serial writes.
        var Speed := 1;
        var Disk := FConsole.DiskSystem;
        if Options.FdsFastForward and (Disk <> nil) and Disk.ReadActive then
          Speed := Options.FdsLoadSpeed;
        if Speed <> PlaybackSpeed then
        begin
          PlaybackSpeed := Speed;
          FAudio.Clear;
          NextFrame := TStopwatch.GetTimeStamp;
        end;
        FramePeriod := Round(TStopwatch.Frequency / (FrameRate(FConsole.Region) * Speed));
        var ClockNow := TStopwatch.GetTimeStamp;
        if ClockNow < NextFrame then
        begin
          FrameHints.WaitUntil(FWake, NextFrame);
          Continue;
        end;

        if Terminated then
          Break;

        if FNetplay <> nil then
          FNetplay.ApplyFrame(CaptureNetplayInput(Microphone));

        FrameHints.TargetDurationNanos := Round(1000000000.0 / (FrameRate(FConsole.Region) * Speed));
        FrameHints.BeginWork;
        if FNetplay = nil then
        begin
          // Consume one request per slot per emulated frame. Pausing keeps requests.
          FLock.Enter;
          try
            if FUsesGameinisInfrared then
            begin
              FConsole.SetGameinisInfrared(FGameinisIrActive, FGameinisIrFell);
              FGameinisIrFell := False;
            end;
            if FPendingCoins[0] > 0 then
            begin
              FConsole.InsertCoin1;
              Dec(FPendingCoins[0]);
            end;
            if FPendingCoins[1] > 0 then
            begin
              FConsole.InsertCoin2;
              Dec(FPendingCoins[1]);
            end;
          finally
            FLock.Leave;
          end;
          if FUsesMiraclePiano then
            FConsole.MiraclePiano.ApplyKeys(PianoKeys);
        end;

        var T1 := TStopwatch.GetTimeStamp;
        FConsole.RunFrame;
        var Observer := AchievementObserver;
        if Observer <> nil then
        begin
          RestorePendingAchievementProgress(Observer);
          Observer.Frame(ReadAchievementMemory);
        end;
        Observer := nil;
        // Automatic changes originate inside BIOS assistance. Preserve the
        // same persistence boundary as the manual side-change command.
        var CurrentDisk := FConsole.DiskSystem;
        if not NetplayActive and (CurrentDisk <> nil) and (CurrentDisk.Side <> LastDiskSide) then
        begin
          FConsole.SaveBattery;
          LastDiskSide := CurrentDisk.Side;
        end;
        var T2 := TStopwatch.GetTimeStamp;
        FRunFrameMs := (T2 - T1) * 1000.0 / TStopwatch.Frequency;
        var Count: Integer;
        repeat
          Count := FConsole.Apu.PopSamples(Samples);
          // Drain, but do not queue accelerated audio. It would retain the
          // old wall-clock duration and delay sound after the load completes.
          if (Count > 0) and (Speed = 1) then
          begin
            if FUsesMiraclePiano then
              FConsole.MiraclePiano.MixAudio(Samples, Count, NES_SAMPLE_RATE);
            for var i := 0 to Count - 1 do
              Samples[i] := Round(Samples[i] * AudioVolume);
            FAudio.Submit(Samples, Count);
            FLock.Enter;
            try
              FDiagnostics.Capture(FConsole, FAudio, Samples, Count);
            finally
              FLock.Leave;
            end;
          end;
        until Count = 0;
        FrameHints.EndWork;
        Inc(Frames);
        ClockNow := TStopwatch.GetTimeStamp;
        if not NetplayActive and (ClockNow >= NextSave) then
        begin
          FConsole.SaveBattery;
          NextSave := ClockNow + TStopwatch.Frequency * 5;
        end;

        FLock.Enter;
        try
          // One bounded mailbox: a slow UI skips old frames instead of queuing them.
          CaptureFrame;
          Inc(FStatus.FrameNumber);
          UpdateDiskStatus;
          FInput.AdvanceTurbo;
          FStatus.TapeProgress := FConsole.DataRecorder.GetProgress;
          FStatus.TapeProgress.DefaultFile := FSelectedTapeFile = '';
          FStatus.TapeState := FConsole.DataRecorder.TransportState;
          FStatus.AudioError := FAudio.Error;
          FStatus.AudioQueue := FAudio.QueueState;
          if ClockNow - FpsStart >= TStopwatch.Frequency then
          begin
            FStatus.FramesPerSecond := Frames * TStopwatch.Frequency / (ClockNow - FpsStart);
            Frames := 0;
            FpsStart := ClockNow;
          end;
          FStatus.PlaybackSpeed := Speed;
        finally
          FLock.Leave;
        end;

        Inc(NextFrame, FramePeriod);
        // Discard stale deadlines without adding an idle frame when already late.
        if ClockNow - NextFrame > FramePeriod * 3 then
          NextFrame := ClockNow;
      except
        on E: Exception do
        begin
          if NetplayActive then
            raise;
          FrameHints.Pause;
          FAudio.Clear;
          FPaused := True;
          FLock.Enter;
          Failed := True;
          try
            // A reset submitted during the failed frame supersedes its error.
            if not FResetRequested then
              FStatus.Error := E.Message;
          finally
            FLock.Leave;
          end;
        end;
      end;
    end;
  finally
    FConsole.SetMicrophoneSource(nil);
    FrameHints.Free;
  end;
end;

end.

