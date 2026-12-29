unit Core.Platforms.NDS.Adapter;

interface

{$I ..\..\Core.Definitions.Inc}

uses
  Core.Emulation.Types, System.SysUtils, System.Classes, System.IniFiles,
  System.SyncObjs, System.Types, Core.Storage, Core.Emulation, Core.Snapshots,
  NDS.Console, Core.Platforms.NDS.Display, Core.Microphone;

const
  NDS_BUTTONS: TEmulatorButtons = [TEmulatorButton.Up, TEmulatorButton.Down,
      TEmulatorButton.Left, TEmulatorButton.Right, TEmulatorButton.A, TEmulatorButton.B,
      TEmulatorButton.Select, TEmulatorButton.Start, TEmulatorButton.C, TEmulatorButton.Z,
      TEmulatorButton.X, TEmulatorButton.Y];

type
  TNDSKeyMap = array[TEmulatorButton] of UInt32;

  TNDSConfig = class(TEmulatorConfigBase)
  private
    FKeys: TNDSKeyMap;
  protected
    procedure LoadCoreSettings(Ini: TCustomIniFile); override;
    procedure SaveCoreSettings(Ini: TCustomIniFile); override;
  public
    SaveSize: Integer;
    Language: Integer;
    Nickname: string;
    UseJit: Boolean;
    Renderer, TextureFilter: string;
    Resolution, TextureScale: Integer;
    ScreenMode: TNDSDisplayMode;
    ScreenGap: Integer;
    function DisplayLayout: TNDSDisplayLayout;
    constructor Create(const FileName: string; const Storage: IStorage);
    property Keys: TNDSKeyMap read FKeys;
  end;

  TNDSWorker = class(TAchievementWorker)
  private
    FLock: TCriticalSection;
    FWake: TEvent;
    FConsole: TNDSConsole;
    FStorage: IStorage;
    FSavePath, FSnapshotDirectory: string;
    FSnapshots: TSnapshotQueue;
    FLastBattery: TBytes;
    FInput: TEmulatorButtons;
    FMicrophone: IMicrophoneSource;
    FMicrophoneOverridden, FUseJit: Boolean;
    FRenderer, FTextureFilter: string;
    FResolution, FTextureScale: Integer;
    FTouchX, FTouchY: Integer;
    FPen, FPaused, FReset, FAvailable, FAudioEnabled, FFaulted: Boolean;
    FVolume: Single;
    FFrame, FSpare: TEmulatorFrame;
    FError, FAudioError, FSaveError: string;
    function ExchangeFrame(var Frame: TEmulatorFrame; Recycle: Boolean): Boolean;
    procedure Persist;
  protected
    procedure Execute; override;
  public
    constructor Create(const Data: TBytes; SaveSize: Integer; const Storage: IStorage; const SavePath, SnapshotDirectory: string; Config: TNDSConfig = nil);
    destructor Destroy; override;
    procedure Join;
    procedure StopAndSave;
    procedure Snapshot(const Name: string; Loading: Boolean);
    procedure Configure(const Input: TEmulatorButtons; Paused, AudioEnabled: Boolean; Volume: Single);
    procedure Touch(X, Y: Integer; Pressed: Boolean);
    procedure SetMicrophoneSource(const Source: IMicrophoneSource);
    procedure RequestReset;
    function TryGetFrame(out Frame: TEmulatorFrame): Boolean;
    function TakeError: string;
    function TakeAudioError: string;
    function HasFaulted: Boolean;
  end;

  TNDSCoreAdapter = class(TInterfacedObject, IEmulationCore, IEmulationPointerInput, IEmulationMouseInput, IEmulationLiveSettings, IEmulationGameActions, IEmulationAudioDiagnostics, IEmulationSnapshotLocation, IEmulationVideoRegions, IEmulationAchievements, IEmulationMicrophoneInput)
  private
    FData: TBytes;
    FStorage: IStorage;
    FConfig: IEmulatorConfig;
    FConfigObject: TNDSConfig;
    FWorker: TNDSWorker;
    FMicrophone: IMicrophoneSource;
    FMicrophoneOverridden: Boolean;
    FKeyboard, FGamepad: TEmulatorButtons;
    FPaused, FPointerValid, FPen: Boolean;
    FPointerX, FPointerY: Integer;
    FSourceFrame: TEmulatorFrame;
    FSourceShared: Boolean;
    FPresentedLayout: TNDSDisplayLayout;
    FSavePath, FSnapshotDirectory, FError, FAudioError: string;
    procedure Configure;
  public
    function AchievementROM: TBytes;
    procedure SetAchievementObserver(const Observer: IEmulationAchievementObserver);
    constructor Create(Stream: TStream; const Storage: IStorage; const RomName: string);
    destructor Destroy; override;
    function GetName: string;
    function GetSystemId: string;
    function GetSupportsSnapshots: Boolean;
    function GetSnapshotDirectory: string;
    function GetHasCoinAcceptor: Boolean;
    procedure InsertCoin1;
    procedure InsertCoin2;
    procedure Start;
    procedure Stop;
    procedure Pause;
    procedure Resume;
    procedure Reset;
    procedure ClearInput;
    procedure SetKeyState(Code: UInt32; Pressed: Boolean);
    procedure SetGamepadInput(const Input: TEmulatorInput);
    function GetInputState: TEmulatorInput;
    procedure SaveSnapshot(const Name: string);
    procedure LoadSnapshot(const Name: string);
    function TryGetFrame(out Frame: TEmulatorFrame): Boolean;
    function GetVideoRegions: TArray<TRect>;
    function TakeError: string;
    function TakeAudioError: string;
    function GetConfig: IEmulatorConfig;
    function IsPaused: Boolean;
    function GetUsesPointer: Boolean;
    procedure SetPointer(X, Y: Integer; Valid: Boolean);
    procedure SetMicrophoneSource(const Source: IMicrophoneSource);
    procedure SendMouseDelta(DX, DY: Integer; Buttons: Byte);
    procedure ApplyLiveSettings;
    function GetGameActions: TArray<TEmulationGameAction>;
    procedure ExecuteGameAction(const Id: string);
  end;

implementation

uses
  System.UITypes, System.Math, System.Diagnostics, System.Hash, NDS.Cartridge,
  NDS.Sound, Core.SavePaths, Core.PerformanceHints, PCM.Audio, Core.Audio.Output
  {$IFDEF VULKAN_PRESENT}, NDS.Vulkan, RM.Vulkan.TexScale{$ENDIF};

const
  KeyNames: array[TEmulatorButton] of string =
    ('Up', 'Down', 'Left', 'Right', 'A', 'B', 'Select', 'Start', 'L', 'X', 'Y', 'R', 'Mode');
  ScreenLayoutIds: array[TNDSDisplayMode] of string = ('stacked', 'side-by-side');
  ScreenLayoutCaptions: array[TNDSDisplayMode] of string = ('Stacked', 'Side by side');

constructor TNDSConfig.Create(const FileName: string; const Storage: IStorage);
const
  Defaults: TNDSKeyMap = (vkUp, vkDown, vkLeft, vkRight, vkZ, vkX, vkSpace, vkReturn, vkQ, vkA, vkS, vkW, 0);
begin
  inherited Create(FileName, Storage);
  FKeys := Defaults;
  SaveSize := 0;
  Language := 1;
  Renderer := 'cpu';
  Resolution := 1;
  TextureFilter := 'xbrz';
  ScreenMode := TNDSDisplayMode.Stacked;
  ScreenGap := 0;
end;

function TNDSConfig.DisplayLayout: TNDSDisplayLayout;
begin
  Result := TNDSDisplayLayout.Create(ScreenMode, ScreenGap);
end;

procedure TNDSConfig.LoadCoreSettings(Ini: TCustomIniFile);
begin
  UseJit := SameText(Ini.ReadString('Emulation', 'Execution', 'interpreter'), 'jit');
  Language := EnsureRange(Ini.ReadInteger('System', 'Language', 1), 0, 5);
  Nickname := Ini.ReadString('System', 'Nickname', '');
  Renderer := Ini.ReadString('Video', 'Renderer', 'cpu');
  Resolution := Ini.ReadInteger('Video', 'Resolution', 1);
  TextureScale := Ini.ReadInteger('Video', 'TextureScale', 0);
  TextureFilter := Ini.ReadString('Video', 'TextureFilter', 'xbrz');
  ScreenMode := TNDSDisplayMode.Stacked;
  if SameText(Ini.ReadString('Video', 'ScreenLayout', ScreenLayoutIds[TNDSDisplayMode.Stacked]),
    ScreenLayoutIds[TNDSDisplayMode.SideBySide]) then
    ScreenMode := TNDSDisplayMode.SideBySide;
  ScreenGap := EnsureRange(Ini.ReadInteger('Video', 'ScreenGap', 0), 0, NDS_SCREEN_GAP_MAX);
  SaveSize := Ini.ReadInteger('Cartridge', 'SaveSize', 0);
  case SaveSize of
    0, 512, 8192, 65536, 131072, 262144, 524288, 1048576, 8388608:
      ;
  else
    SaveSize := 0;
  end;
  for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
    FKeys[B] := ReadEmulatorKey(Ini, 'Keys', KeyNames[B], FKeys[B]);
end;

procedure TNDSConfig.SaveCoreSettings(Ini: TCustomIniFile);
begin
  if UseJit then
    Ini.WriteString('Emulation', 'Execution', 'jit')
  else
    Ini.WriteString('Emulation', 'Execution', 'interpreter');
  Ini.WriteString('Video', 'Renderer', Renderer);
  Ini.WriteInteger('Video', 'Resolution', Resolution);
  Ini.WriteInteger('Video', 'TextureScale', TextureScale);
  Ini.WriteString('Video', 'TextureFilter', TextureFilter);
  Ini.WriteInteger('System', 'Language', Language);
  Ini.WriteString('System', 'Nickname', Nickname);
  Ini.WriteString('Video', 'ScreenLayout', ScreenLayoutIds[ScreenMode]);
  Ini.WriteInteger('Video', 'ScreenGap', DisplayLayout.Gap);
  Ini.WriteInteger('Cartridge', 'SaveSize', SaveSize);
  for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
    Ini.WriteInteger('Keys', KeyNames[B], FKeys[B]);
end;

constructor TNDSWorker.Create(const Data: TBytes; SaveSize: Integer; const Storage: IStorage; const SavePath, SnapshotDirectory: string; Config: TNDSConfig);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FLock := TCriticalSection.Create;
  FWake := TEvent.Create(nil, False, False, '');
  FStorage := Storage;
  FSavePath := SavePath;
  FSnapshotDirectory := SnapshotDirectory;
  FSnapshots := TSnapshotQueue.Create;
  if Config <> nil then
  begin
    FUseJit := Config.UseJit;
    FRenderer := Config.Renderer;
    FResolution := Config.Resolution;
    FTextureScale := Config.TextureScale;
    FTextureFilter := Config.TextureFilter;
    FConsole := TNDSConsole.Create(Data, SaveSize, Config.Language, Config.Nickname);
  end
  else
    FConsole := TNDSConsole.Create(Data, SaveSize);
  if FStorage.Exists(FSavePath) then
  begin
    FLastBattery := FStorage.ReadBytes(FSavePath);
    FConsole.Cartridge.LoadBattery(FLastBattery);
  end;
end;

destructor TNDSWorker.Destroy;
begin
  Join;
  inherited;
  FConsole.Free;
  FSnapshots.Free;
  FWake.Free;
  FLock.Free;
end;

procedure TNDSWorker.Join;
begin
  Terminate;
  if FWake <> nil then
    FWake.SetEvent;
  if Suspended then
    Start;
  WaitFor;
end;

procedure TNDSWorker.StopAndSave;
begin
  Join;
  Persist;
end;

procedure TNDSWorker.Snapshot(const Name: string; Loading: Boolean);
begin
  FSnapshots.Execute(Self, Name, Loading);
end;

procedure TNDSWorker.Persist;
begin
  if (FConsole = nil) or not FConsole.Cartridge.Dirty then
    Exit;
  var Data := FConsole.Cartridge.BatteryData;
  if (Length(Data) = Length(FLastBattery)) and CompareMem(@Data[0], @FLastBattery[0], Length(Data)) then
    Exit;
  var Stream := TBytesStream.Create(Data);
  try
    SaveStreamAtomically(Stream, FSavePath, FStorage);
    FLastBattery := Data;
    FSaveError := '';
  finally
    Stream.Free;
  end;
end;

procedure TNDSWorker.Configure(const Input: TEmulatorButtons; Paused, AudioEnabled: Boolean; Volume: Single);
begin
  var Changed: Boolean;
  Volume := EnsureRange(Volume, 0.0, 1.0);
  FLock.Acquire;
  try
    Changed := (FInput <> Input) or (FPaused <> Paused) or
      (FAudioEnabled <> AudioEnabled) or (FVolume <> Volume);
    FInput := Input;
    FPaused := Paused;
    FAudioEnabled := AudioEnabled;
    FVolume := Volume;
  finally
    FLock.Release;
  end;
  if Changed then
    FWake.SetEvent;
end;

procedure TNDSWorker.Touch(X, Y: Integer; Pressed: Boolean);
begin
  FLock.Acquire;
  try
    FTouchX := X;
    FTouchY := Y;
    FPen := Pressed;
  finally
    FLock.Release;
  end;
end;

procedure TNDSWorker.SetMicrophoneSource(const Source: IMicrophoneSource);
begin
  FLock.Acquire;
  try
    FMicrophone := Source;
    FMicrophoneOverridden := True;
  finally
    FLock.Release;
  end;
  FWake.SetEvent;
end;

procedure TNDSWorker.RequestReset;
begin
  FLock.Acquire;
  try
    FReset := True;
  finally
    FLock.Release;
  end;
  FWake.SetEvent;
end;

procedure TNDSWorker.Execute;
const
  FrameRate = NDS_BUS_CLOCK / NDS_FRAME_CLOCKS;
  AudioTargetBlocks = 6; // About 100 ms of stereo PCM, one submission per frame.
var
  Audio: TPCMAudio;
  Performance: TEmulationPerformanceHints;
begin
  var ReadAchievementMemory: TEmulationAchievementRead :=
    function(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal
    begin
      Result := FConsole.ReadAchievementRAM(Address, Buffer, Count);
    end;
  Audio := nil;
  Performance := nil;
  var AudioFailed := False;
  var Priming := False;
  var WasPaused := False;
  var TriedHostMicrophone := False;
  var HostMicrophone, Source: IMicrophoneSource;
  var Deadline: Double := TStopwatch.GetTimeStamp / TStopwatch.Frequency;
  var OutputRate: TEmulationFrameRate;
  {$IFDEF VULKAN_PRESENT}
  var GPU: TNDSVulkan := nil;
  {$ENDIF}
  try
    try
      FConsole.EnableJit(FUseJit);
      {$IFDEF VULKAN_PRESENT}
      if SameText(FRenderer, 'vulkan') or SameText(FRenderer, 'vulkan-lle') or SameText(FRenderer, 'vulkan-hle') then
      try
        GPU := TNDSVulkan.Create(SameText(FRenderer, 'vulkan-hle'), FResolution,
          FTextureScale, TexScaleFilterFromName(FTextureFilter));
        GPU.Attach(FConsole.Video);
      except
        on E: Exception do
        begin
          FreeAndNil(GPU);
          FLock.Acquire;
          try
            FError := 'Nintendo DS Vulkan: ' + E.Message;
          finally
            FLock.Release;
          end;
        end;
      end;
      {$ENDIF}
      Performance := TEmulationPerformanceHints.Create(Round(1000000000.0 / FrameRate), 'Nintendo DS', True);
      {$IFDEF MSWINDOWS}
      Performance.PrioritizeWorker := True;
      {$ENDIF}
      while not Terminated do
      begin
        var RestoredState := False;
        FSnapshots.Process(
          procedure(const Name: string; Loading: Boolean)
          begin
            var Path := ResolveSnapshotPath(FSnapshotDirectory, Name);
            if Loading then
            begin
              // Parse into an independent machine: even a structurally corrupt payload
              // cannot mutate the running console or its persisted backup.
              var Candidate := TNDSConsole.Create(FConsole.Cartridge.Data);
              try
                LoadCoreSnapshot(Path, 'NDS', FConsole.Cartridge.Data,
                  procedure(State: TStateArchive)
                  begin
                    Candidate.SerializeState(State);
                    TransferAchievementProgress(State);
                  end, FStorage);
                Candidate.EnableJit(FUseJit);
                {$IFDEF VULKAN_PRESENT}
                if GPU <> nil then
                  GPU.Attach(Candidate.Video);
                {$ENDIF}
                var Previous := FConsole;
                FConsole := Candidate;
                Candidate := nil;
                Previous.Free;
                FConsole.Cartridge.MarkBatteryDirty;
                RestoredState := True;
              finally
                Candidate.Free;
              end;
              if Audio <> nil then
                Audio.Clear;
              Deadline := TStopwatch.GetTimeStamp / TStopwatch.Frequency;
              OutputRate.Reset;
              var Restored: TEmulatorFrame;
              Restored.Width := 256;
              Restored.Height := 384;
              Restored.FrameNumber := FConsole.FrameNumber;
              Restored.FramesPerSecond := 0;
              SetLength(Restored.Pixels, 256 * 384);
              Move(FConsole.Video.Pixels, Restored.Pixels[0], Length(Restored.Pixels) * 4);
              FLock.Acquire;
              try
                FFrame := Restored;
                FAvailable := True;
              finally
                FLock.Release;
              end;
            end
            else
            begin
              SaveCoreSnapshot(Path, 'NDS', FConsole.Cartridge.Data,
                procedure(State: TStateArchive)
                begin
                  FConsole.SerializeState(State);
                  TransferAchievementProgress(State);
                end, FStorage);
              SaveSnapshotPreview(Path, 256, 384, 256, @FConsole.Video.Pixels[0], FStorage);
            end;
          end);
        var Input: TEmulatorButtons;
        var Paused, Reset, Enabled, Pen, UseHostMicrophone: Boolean;
        var X, Y: Integer;
        var Volume: Single;
        FLock.Acquire;
        try
          Input := FInput;
          Paused := FPaused;
          Reset := FReset;
          FReset := False;
          Enabled := FAudioEnabled;
          Volume := FVolume;
          X := FTouchX;
          Y := FTouchY;
          Pen := FPen;
          Source := FMicrophone;
          UseHostMicrophone := not FMicrophoneOverridden;
        finally
          FLock.Release;
        end;
        if Reset then
        begin
          Persist;
          FConsole.Reset;
          {$IFDEF VULKAN_PRESENT}
          if GPU <> nil then
            GPU.Reset;
          {$ENDIF}
          ResetAchievements;
          if Audio <> nil then
            Audio.Clear;
          Deadline := TStopwatch.GetTimeStamp / TStopwatch.Frequency;
          OutputRate.Reset;
          FLock.Acquire;
          try
            FAvailable := False;
          finally
            FLock.Release;
          end;
        end;
        if not Enabled and (Audio <> nil) then
          FreeAndNil(Audio);
        if (Source <> nil) and (Reset or RestoredState or (Paused <> WasPaused)) then
          Source.Clear;
        if Paused or not UseHostMicrophone or not FConsole.MicrophonePowered then
        begin
          HostMicrophone := nil;
          TriedHostMicrophone := False;
        end
        else if not TriedHostMicrophone then
        begin
          HostMicrophone := OpenHostMicrophone;
          TriedHostMicrophone := True;
        end
        else if RestoredState and (HostMicrophone <> nil) then
          HostMicrophone.Clear;
        if Paused then
        begin
          if not WasPaused then
          begin
            Performance.Pause;
            Persist;
            if Audio <> nil then
              Audio.Clear;
          end;
          WasPaused := True;
          FWake.WaitFor(20);
          Deadline := TStopwatch.GetTimeStamp / TStopwatch.Frequency;
          OutputRate.Reset;
          Continue;
        end;
        WasPaused := False;
        FConsole.SetInput(Input);
        FConsole.SetTouch(X, Y, Pen);
        if UseHostMicrophone then
          FConsole.CaptureMicrophoneFrame(HostMicrophone)
        else
          FConsole.CaptureMicrophoneFrame(Source);
        Performance.BeginWork;
        try
          FConsole.RunFrame;
          AchievementFrame(ReadAchievementMemory);
        finally
          Performance.EndWork;
        end;
        if Terminated then
          Break;
        var Frame: TEmulatorFrame;
        Frame.FrameNumber := FConsole.FrameNumber;
        FLock.Acquire;
        try
          Frame.Pixels := FSpare.Pixels;
          FSpare.Pixels := nil;
        finally
          FLock.Release;
        end;
        {$IFDEF VULKAN_PRESENT}
        if (GPU = nil) or not GPU.ReadFrame(Frame) then
        {$ENDIF}
        begin
          {$IFDEF VULKAN_PRESENT}
          if (GPU <> nil) and (GPU.Error <> '') then
          begin
            FConsole.Video.OnVBlank := nil;
            FConsole.Video.Geometry.OnPrepared := nil;
            FConsole.Video.Display := nil;
            FConsole.Video.CaptureMap := nil;
            FLock.Acquire;
            try
              FError := 'Nintendo DS Vulkan: ' + GPU.Error;
            finally
              FLock.Release;
            end;
            FreeAndNil(GPU);
          end;
          {$ENDIF}
          Frame.Width := 256;
          Frame.Height := 384;
          SetLength(Frame.Pixels, 256 * 384);
          Move(FConsole.Video.Pixels, Frame.Pixels[0], Length(Frame.Pixels) * 4);
        end;
        FLock.Acquire;
        try
          Frame.FramesPerSecond := OutputRate.Sample;
          FFrame := Frame;
          FAvailable := True;
        finally
          FLock.Release;
        end;
        if Enabled and not AudioFailed then
        try
          if Audio = nil then
          begin
            var Format: TPCMAudioFormat;
            Format.SampleRate := NDS_SAMPLE_RATE;
            Format.Channels := 2;
            Format.BlockFrames := 1024;
            Format.BlockCount := 12;
            Audio := CreateGameAudio(Format);
          end;
          var Queue := Audio.QueueState;
          // Refill before starting playback, also after a restore or underrun.
          if Queue.DeviceOpen and (Queue.QueuedBlocks = 0) then
          begin
            Priming := Audio.SetPaused(True);
            if Priming then
              Deadline := TStopwatch.GetTimeStamp / TStopwatch.Frequency;
          end;
          var Samples := Copy(FConsole.Sound.Samples, 0, FConsole.Sound.SampleFrames * 2);
          if Volume <> 1 then
            for var I := 0 to High(Samples) do
              Samples[I] := Round(Samples[I] * Volume);
          Audio.Submit(Samples, Length(Samples) div 2);
          if Priming and (Queue.QueuedBlocks + 1 >= AudioTargetBlocks) then
          begin
            if not Audio.SetPaused(False) then
              raise EInOutError.Create('Nintendo DS audio playback could not start');
            Priming := False;
          end
          else if not Priming and Queue.DeviceOpen then
          begin
            // Follow slow device clock drift without pacing video in bursts.
            var Ahead: Double := (Queue.QueuedBlocks + 1 - AudioTargetBlocks) / FrameRate;
            Deadline := Deadline + EnsureRange(Ahead * 0.01, -0.00025, 0.00025);
          end;
        except
          on E: Exception do
          begin
            FLock.Acquire;
            try
              FAudioError := E.ClassName + ': ' + E.Message;
            finally
              FLock.Release;
            end;
            FreeAndNil(Audio);
            AudioFailed := True;
          end;
        end;
        if FConsole.FrameNumber mod 60 = 0 then
          Persist;
        Deadline := Deadline + 1 / FrameRate;
        while not Terminated do
        begin
          if not Performance.WaitUntil(FWake, Round(Deadline * TStopwatch.Frequency)) then
            Break;
        end;
        var Now: Double := TStopwatch.GetTimeStamp / TStopwatch.Frequency;
        if Deadline < Now - 0.1 then
          Deadline := Now;
      end;
    except
      on E: Exception do
      begin
        FLock.Acquire;
        try
          FFaulted := True;
          FError := E.ClassName + ': ' + E.Message;
        finally
          FLock.Release;
        end;
      end;
    end;
  finally
    HostMicrophone := nil;
    Audio.Free;
    {$IFDEF VULKAN_PRESENT}
    GPU.Free;
    {$ENDIF}
    Performance.Free;
    try
      Persist;
    except
      on E: Exception do
      begin
        FLock.Acquire;
        try
          FSaveError := E.ClassName + ': ' + E.Message;
        finally
          FLock.Release;
        end;
      end;
    end;
  end;
end;

function TNDSWorker.TryGetFrame(out Frame: TEmulatorFrame): Boolean;
begin
  Frame := Default(TEmulatorFrame);
  Result := ExchangeFrame(Frame, False);
end;

function TNDSWorker.ExchangeFrame(var Frame: TEmulatorFrame; Recycle: Boolean): Boolean;
begin
  FLock.Acquire;
  try
    Result := FAvailable;
    if Result then
    begin
      // Only the adapter's private readback can be returned. A frame shared
      // with the frontend may survive a layout change or a snapshot request.
      if Recycle then
        FSpare.Pixels := Frame.Pixels;
      Frame := FFrame;
      FFrame.Pixels := nil;
      FAvailable := False;
    end;
  finally
    FLock.Release;
  end;
end;

function TNDSWorker.TakeError: string;
begin
  FLock.Acquire;
  try
    Result := FError;
    FError := '';
    if Result = '' then
    begin
      Result := FSaveError;
      FSaveError := '';
    end;
  finally
    FLock.Release;
  end;
end;

function TNDSWorker.TakeAudioError: string;
begin
  FLock.Acquire;
  try
    Result := FAudioError;
    FAudioError := '';
  finally
    FLock.Release;
  end;
end;

function TNDSWorker.HasFaulted: Boolean;
begin
  FLock.Acquire;
  try
    Result := FFaulted;
  finally
    FLock.Release;
  end;
end;

constructor TNDSCoreAdapter.Create(Stream: TStream; const Storage: IStorage; const RomName: string);
begin
  inherited Create;
  FStorage := Storage;
  if FStorage = nil then
    FStorage := TStorage.Default;
  if (Stream.Size < $200) or (Stream.Size > NDS_ROM_MAX_SIZE) then
    raise EReadError.Create('Invalid NDS image size');
  SetLength(FData, Stream.Size);
  Stream.Position := 0;
  var Offset := 0;
  while Offset < Length(FData) do
  begin
    TStorage.CheckReadCancelled;
    var Count := Min(65536, Length(FData) - Offset);
    Stream.ReadBuffer(FData[Offset], Count);
    Inc(Offset, Count);
  end;
  if not IsNDSROM(FData) then
    raise EReadError.Create('Invalid Nintendo DS cartridge');
  FConfigObject := TNDSConfig.Create(FStorage.ConfigFile('nds'), FStorage);
  FConfig := FConfigObject;
  FConfig.Load;
  FPresentedLayout := FConfigObject.DisplayLayout;
  var Hash := THashSHA2.Create;
  Hash.Update(FData);
  FSavePath := FStorage.GameSave('nds', RomName, Hash.HashAsString);
  FSnapshotDirectory := FStorage.GameSnapshots('nds', RomName, Hash.HashAsString);
end;

destructor TNDSCoreAdapter.Destroy;
begin
  FWorker.Free;
  inherited;
end;

procedure TNDSCoreAdapter.Configure;
begin
  if FWorker <> nil then
    FWorker.Configure(FKeyboard + FGamepad, FPaused, FConfig.AudioEnabled, FConfig.AudioVolume);
end;

procedure TNDSCoreAdapter.Start;
begin
  if FWorker <> nil then
    Exit;
  FSourceFrame := Default(TEmulatorFrame);
  FSourceShared := False;
  FPresentedLayout := FConfigObject.DisplayLayout;
  FWorker := TNDSWorker.Create(FData, FConfigObject.SaveSize, FStorage, FSavePath, FSnapshotDirectory, FConfigObject);
  Configure;
  FWorker.Touch(FPointerX, FPointerY, FPen and FPointerValid);
  if FMicrophoneOverridden then
    FWorker.SetMicrophoneSource(FMicrophone);
  FWorker.Start;
end;

procedure TNDSCoreAdapter.Stop;
begin
  if FWorker = nil then
    Exit;
  FWorker.StopAndSave;
  FError := FWorker.TakeError;
  FAudioError := FWorker.TakeAudioError;
  FreeAndNil(FWorker);
end;

procedure TNDSCoreAdapter.Pause;
begin
  FPaused := True;
  Configure;
end;

procedure TNDSCoreAdapter.Resume;
begin
  FPaused := False;
  Configure;
end;

procedure TNDSCoreAdapter.Reset;
begin
  FPaused := False;
  if (FWorker <> nil) and (FWorker.Finished or FWorker.HasFaulted) then
  begin
    // An error is published before Execute has finished its final save.
    // Join and persist first; a failed save keeps the old worker for retry.
    Stop;
    FError := '';
    FAudioError := '';
    Start;
    Exit;
  end;
  if FWorker <> nil then
    FWorker.RequestReset;
  Configure;
end;

procedure TNDSCoreAdapter.ClearInput;
begin
  FKeyboard := [];
  FGamepad := [];
  FPen := False;
  if FWorker <> nil then
    FWorker.Touch(0, 0, False);
  Configure;
end;

procedure TNDSCoreAdapter.SetKeyState(Code: UInt32; Pressed: Boolean);
begin
  if Code <> 0 then
    for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
      if (B in NDS_BUTTONS) and (FConfigObject.Keys[B] = Code) then
        if Pressed then
          Include(FKeyboard, B)
        else
          Exclude(FKeyboard, B);
  Configure;
end;

procedure TNDSCoreAdapter.SetGamepadInput(const Input: TEmulatorInput);
begin
  FGamepad := Input.Buttons * NDS_BUTTONS;
  Configure;
end;

function TNDSCoreAdapter.GetInputState: TEmulatorInput;
begin
  Result := Default(TEmulatorInput);
  Result.Buttons := FKeyboard + FGamepad;
end;

function TNDSCoreAdapter.TryGetFrame(out Frame: TEmulatorFrame): Boolean;
begin
  Configure;
  Result := False;
  if FWorker = nil then
    Exit;
  var NewFrame := FWorker.ExchangeFrame(FSourceFrame, not FSourceShared);
  if NewFrame then
    FSourceShared := False;
  var Layout := FConfigObject.DisplayLayout;
  Layout.Scale := FSourceFrame.Width div 256;
  if (Length(FSourceFrame.Pixels) = 0) or (not NewFrame and Layout.SameAs(FPresentedLayout)) then
    Exit;
  Layout.Compose(FSourceFrame, Frame);
  if Pointer(Frame.Pixels) = Pointer(FSourceFrame.Pixels) then
    FSourceShared := True;
  // Pointer coordinates refer to the frame actually delivered to the frontend,
  // including while paused and immediately after a live layout change.
  FPresentedLayout := Layout;
  Result := True;
end;

function TNDSCoreAdapter.GetVideoRegions: TArray<TRect>;
begin
  Result := FPresentedLayout.Screens;
end;

function TNDSCoreAdapter.TakeError: string;
begin
  Result := FError;
  FError := '';
  if (Result = '') and (FWorker <> nil) then
    Result := FWorker.TakeError;
end;

function TNDSCoreAdapter.TakeAudioError: string;
begin
  Result := FAudioError;
  FAudioError := '';
  if (Result = '') and (FWorker <> nil) then
    Result := FWorker.TakeAudioError;
end;

function TNDSCoreAdapter.GetName: string;
begin
  Result := 'Nintendo DS';
end;

function TNDSCoreAdapter.GetSystemId: string;
begin
  Result := 'nds';
end;

function TNDSCoreAdapter.GetSupportsSnapshots: Boolean;
begin
  Result := True;
end;

function TNDSCoreAdapter.GetSnapshotDirectory: string;
begin
  Result := FSnapshotDirectory;
end;

function TNDSCoreAdapter.GetHasCoinAcceptor: Boolean;
begin
  Result := False;
end;

function TNDSCoreAdapter.GetConfig: IEmulatorConfig;
begin
  Result := FConfig;
end;

function TNDSCoreAdapter.IsPaused: Boolean;
begin
  Result := FPaused;
end;

procedure TNDSCoreAdapter.InsertCoin1;
begin
end;

procedure TNDSCoreAdapter.InsertCoin2;
begin
end;

procedure TNDSCoreAdapter.SaveSnapshot(const Name: string);
begin
  if FWorker = nil then
    raise EInvalidOperation.Create('Nintendo DS core is not running');
  FWorker.Snapshot(Name, False);
end;

procedure TNDSCoreAdapter.LoadSnapshot(const Name: string);
begin
  if FWorker = nil then
    raise EInvalidOperation.Create('Nintendo DS core is not running');
  FWorker.Snapshot(Name, True);
end;

function TNDSCoreAdapter.GetUsesPointer: Boolean;
begin
  Result := True;
end;

procedure TNDSCoreAdapter.SetPointer(X, Y: Integer; Valid: Boolean);
begin
  FPointerValid := FPresentedLayout.TouchPoint(X, Y, FPointerX, FPointerY) and Valid;
  if FWorker <> nil then
    FWorker.Touch(FPointerX, FPointerY, FPen and FPointerValid);
end;

procedure TNDSCoreAdapter.SetMicrophoneSource(const Source: IMicrophoneSource);
begin
  FMicrophone := Source;
  FMicrophoneOverridden := True;
  if FWorker <> nil then
    FWorker.SetMicrophoneSource(Source);
end;

procedure TNDSCoreAdapter.SendMouseDelta(DX, DY: Integer; Buttons: Byte);
begin
  FPen := Buttons and 1 <> 0;
  if FWorker <> nil then
    FWorker.Touch(FPointerX, FPointerY, FPen and FPointerValid);
end;

procedure TNDSCoreAdapter.ApplyLiveSettings;
begin
  var Layout := FConfigObject.DisplayLayout;
  Layout.Scale := FPresentedLayout.Scale;
  if not FPresentedLayout.SameAs(Layout) then
  begin
    FPen := False;
    FPointerValid := False;
    if FWorker <> nil then
      FWorker.Touch(0, 0, False);
  end;
  Configure;
end;

function TNDSCoreAdapter.GetGameActions: TArray<TEmulationGameAction>;
begin
  SetLength(Result, Length(ScreenLayoutIds));
  for var Mode := Low(TNDSDisplayMode) to High(TNDSDisplayMode) do
  begin
    var Index := Ord(Mode);
    Result[Index].Id := ScreenLayoutIds[Mode];
    Result[Index].Caption := ScreenLayoutCaptions[Mode];
    Result[Index].Enabled := True;
    Result[Index].GroupCaption := 'Screen arrangement';
    Result[Index].Checked := Mode = FConfigObject.ScreenMode;
  end;
end;

procedure TNDSCoreAdapter.ExecuteGameAction(const Id: string);
begin
  var Mode: TNDSDisplayMode;
  if Id = ScreenLayoutIds[TNDSDisplayMode.Stacked] then
    Mode := TNDSDisplayMode.Stacked
  else if Id = ScreenLayoutIds[TNDSDisplayMode.SideBySide] then
    Mode := TNDSDisplayMode.SideBySide
  else
    raise EArgumentException.Create('Unknown Nintendo DS game action');
  if Mode = FConfigObject.ScreenMode then
    Exit;

  var Ini := FStorage.ReadConfig(FConfig.FileName);
  try
    Ini.WriteString('Video', 'ScreenLayout', ScreenLayoutIds[Mode]);
    FStorage.WriteConfig(Ini);
  finally
    Ini.Free;
  end;
  FConfigObject.ScreenMode := Mode;
  ApplyLiveSettings;
end;

function TNDSCoreAdapter.AchievementROM: TBytes;
begin
  Result := FData;
end;

procedure TNDSCoreAdapter.SetAchievementObserver(const Observer: IEmulationAchievementObserver);
begin
  if FWorker <> nil then
    FWorker.SetAchievementObserver(Observer);
end;

end.

