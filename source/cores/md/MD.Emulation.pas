unit MD.Emulation;

interface

uses
  Core.Emulation.Timing, Core.Microphone, Core.InputConfig, Core.Storage,
  Core.Snapshots, System.SysUtils, System.Classes, System.SyncObjs,
  Core.Emulation.Types, MD.Console;

const
  MD_SAMPLE_RATE = 44100;
  AUDIO_BLOCK_SAMPLES = 2048;
  AUDIO_BLOCK_COUNT = 4;

type
  TMDWorker = class(TAchievementWorker)
  private
    FInputPortsCommand: TInputPortsCommand;
    function GetInputPorts: TCoreInputPorts;
    procedure SetInputPorts(const Ports: TCoreInputPorts);
  private
    FSnapshots: TSnapshotQueue;
    FSnapshotDirectory: string;
    FLock: TCriticalSection;
    FWake: TEvent;
    FData: TBytes;
    FSavePath: string;
    FDiscLocation, FCartridgeExtension: string;
    FStorage: IStorage;
    FInput, FInput2, FInput3, FInput4: TMDButtons;
    FPause, FReset, FAudioEnabled: Boolean;
    FVolume: Single;
    FCramDots: Boolean;
    FCDAudioEnabled, F32XAudioEnabled, FMicrophoneEnabled: Boolean;
    FCDVolume, F32XVolume: Integer;
    FMicrophone: IMicrophoneSource;
    FUseHostMicrophone: Boolean;
    FFrame: TEmulatorFrame;
    FOutputRate: TEmulationFrameRate;
    FAvailable: Boolean;
    FError, FAudioError, FFinalSaveError: string;
    FPendingBattery: TBytes;
    procedure SetError(const Value: string);
  protected
    procedure Execute; override;
  public
    constructor Create(const Data: TBytes; const SavePath: string; const Storage: IStorage = nil; const DiscLocation: string = ''; const CartridgeExtension: string = '');
    destructor Destroy; override;
    procedure WakeSetEvent;
    procedure Configure(const Input: TMDButtons; Paused, AudioEnabled: Boolean; Volume: Single; const Input2: TMDButtons = []; const Input3: TMDButtons = []; const Input4: TMDButtons = []; CramDots: Boolean = True);
    procedure ConfigureExpansionVolume(CDVolume, Volume32X: Integer);
    procedure ConfigureExpansion(CDAudio, Audio32X, Microphone: Boolean; const Source: IMicrophoneSource; UseHostMicrophone: Boolean = False);
    procedure SaveSnapshot(const Name: string);
    procedure LoadSnapshot(const Name: string);
  public
    property InputPorts: TCoreInputPorts read GetInputPorts write SetInputPorts;
  public
    property SnapshotDirectory: string read FSnapshotDirectory write FSnapshotDirectory;
    procedure RequestReset;
    function TryGetFrame(out Frame: TEmulatorFrame): Boolean;
    function TakeError: string;
    function TakeAudioError: string;
    procedure StopAndSave;
  end;

implementation

uses
  MD.Cartridge, Core.SavePaths, Core.PerformanceHints, System.IOUtils,
  System.UITypes, System.Diagnostics, System.Math, PCM.Audio, Core.Audio.Output, Core.CD.Disc,
  MD.Firmware;

{ TMDWorker }

function TMDWorker.GetInputPorts: TCoreInputPorts;
begin
  Result := FInputPortsCommand.GetPorts;
end;

procedure TMDWorker.SetInputPorts(const Ports: TCoreInputPorts);
begin
  FInputPortsCommand.Apply(Self, Ports, FWake);
end;

constructor TMDWorker.Create(const Data: TBytes; const SavePath: string; const Storage: IStorage; const DiscLocation, CartridgeExtension: string);
begin
  inherited Create(True);
  FInputPortsCommand := TInputPortsCommand.Create;
  FStorage := Storage;
  if FStorage = nil then
    FStorage := TStorage.Default;
  FreeOnTerminate := False;
  FSnapshots := TSnapshotQueue.Create;
  FLock := TCriticalSection.Create;
  FWake := TEvent.Create(nil, False, False, '');
  FCramDots := True;
  FCDVolume := 100;
  F32XVolume := 100;
  FCDAudioEnabled := True;
  F32XAudioEnabled := True;
  FData := Copy(Data);
  FSavePath := SavePath;
  FDiscLocation := DiscLocation;
  FCartridgeExtension := CartridgeExtension;
end;

destructor TMDWorker.Destroy;
begin
  Terminate;
  if FWake <> nil then
    FWake.SetEvent;
  inherited Destroy;
  FInputPortsCommand.Free;
  FSnapshots.Free;
  FWake.Free;
  FLock.Free;
end;

procedure TMDWorker.Configure(const Input: TMDButtons; Paused, AudioEnabled: Boolean; Volume: Single; const Input2, Input3, Input4: TMDButtons; CramDots: Boolean);
begin
  FLock.Acquire;
  try
    FInput := Input;
    FInput2 := Input2;
    FInput3 := Input3;
    FInput4 := Input4;
    FPause := Paused;
    FAudioEnabled := AudioEnabled;
    FVolume := Volume;
    FCramDots := CramDots;
  finally
    FLock.Release;
  end;
end;

procedure TMDWorker.ConfigureExpansionVolume(CDVolume, Volume32X: Integer);
begin
  FLock.Acquire;
  try
    FCDVolume := EnsureRange(CDVolume, 0, 100);
    F32XVolume := EnsureRange(Volume32X, 0, 100);
  finally
    FLock.Release;
  end;
end;

procedure TMDWorker.ConfigureExpansion(CDAudio, Audio32X, Microphone: Boolean; const Source: IMicrophoneSource; UseHostMicrophone: Boolean);
begin
  FLock.Acquire;
  try
    FCDAudioEnabled := CDAudio;
    F32XAudioEnabled := Audio32X;
    FMicrophoneEnabled := Microphone;
    FMicrophone := Source;
    FUseHostMicrophone := UseHostMicrophone;
  finally
    FLock.Release;
  end;
end;

procedure TMDWorker.SaveSnapshot(const Name: string);
begin
  FSnapshots.Execute(Self, Name, False);
end;

procedure TMDWorker.LoadSnapshot(const Name: string);
begin
  FSnapshots.Execute(Self, Name, True);
end;

procedure TMDWorker.RequestReset;
begin
  FLock.Acquire;
  try
    FReset := True;
    FAvailable := False;
  finally
    FLock.Release;
  end;
  FWake.SetEvent;
end;

procedure TMDWorker.SetError(const Value: string);
begin
  FLock.Acquire;
  try
    if FError = '' then
      FError := Value
    else
      FError := FError + SLineBreak + Value;
  finally
    FLock.Release;
  end;
end;

function TMDWorker.TakeError: string;
begin
  FLock.Acquire;
  try
    Result := FError;
    FError := '';
  finally
    FLock.Release;
  end;
end;

function TMDWorker.TakeAudioError: string;
begin
  FLock.Acquire;
  try
    Result := FAudioError;
    FAudioError := '';
  finally
    FLock.Release;
  end;
end;

procedure TMDWorker.StopAndSave;
begin
  Terminate;
  WakeSetEvent;
  if Suspended then
    Start;
  WaitFor;
  // Preserve failed SRAM/EEPROM until an explicit retry succeeds. The worker is stopped.
  if Length(FPendingBattery) > 0 then
  try
    FStorage.WriteBytes(FSavePath, FPendingBattery);
    FPendingBattery := nil;
    FFinalSaveError := '';
  except
    on E: Exception do
      raise EInOutError.Create('Mega Drive save: ' + E.Message);
  end;

  if FFinalSaveError <> '' then
    raise EInOutError.Create('Mega Drive save: ' + FFinalSaveError);
end;

function TMDWorker.TryGetFrame(out Frame: TEmulatorFrame): Boolean;
begin
  FLock.Acquire;
  try
    Result := FAvailable;
    if Result then
    begin
      Frame := FFrame;
      FAvailable := False;
    end;
  finally
    FLock.Release;
  end;
end;

procedure TMDWorker.WakeSetEvent;
begin
  FWake.SetEvent;
end;

procedure TMDWorker.Execute;

  procedure SaveBattery(Console: TMDConsole; var LastBattery: TBytes);
  begin
    if (Console = nil) or not Console.BatteryDirty then
      Exit;

    var Data := Console.BatteryData;
    if Length(Data) = 0 then
      Exit;

    var Unchanged := Length(Data) = Length(LastBattery);
    if Unchanged then
      for var i := 0 to High(Data) do
        if Data[i] <> LastBattery[i] then
        begin
          Unchanged := False;
          Break;
        end;

    if Unchanged then
      Exit;

    var Stream := TBytesStream.Create(Data);
    try
      FPendingBattery := Copy(Data);
      SaveStreamAtomically(Stream, FSavePath, FStorage);
      FPendingBattery := nil;
      LastBattery := Data;
    finally
      Stream.Free;
    end;
  end;

begin
  var Paused, ResetRequested, Enabled, WasPaused, WasEnabled: Boolean;
  var Volume: Single;
  var Microphone: IMicrophoneSource;
  var HostMicrophone: IMicrophoneSource;
  var TriedHostMicrophone := False;
  var MicEnabled, UseHostMicrophone: Boolean;
  var MicSamples: TArray<SmallInt>;
  var Frame: TEmulatorFrame;
  var Samples: TArray<SmallInt>;
  var Deadline: Double;
  var LastBattery: TBytes;
  var AudioFailed := False;
  var Console: TMDConsole := nil;
  var ReadAchievementMemory: TEmulationAchievementRead :=
    function(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal
    begin
      Result := Console.ReadAchievementRAM(Address, Buffer, Count);
    end;
  var Audio: TPCMAudio := nil;
  var FrameHints: TEmulationPerformanceHints := nil;
  try
    try
      if FDiscLocation <> '' then
      begin
        var Stream := FStorage.OpenRead(FDiscLocation);
        var Disc: TCDDisc;
        try
          Disc := TCDDisc.Create(Stream, FStorage, FDiscLocation);
        finally
          Stream.Free;
        end;
        var BIOSName := 'cd_u';
        var Sector: TBytes;
        try
          var Identity := Disc.Identity;
          if (Length(Identity) <> Length(FData)) or not CompareMem(@Identity[0], @FData[0], Length(FData)) then
            raise EReadError.Create('Sega CD disc identity changed');
          Disc.ReadData(Disc.Track(1).StartLBA, Sector);
          var Region := UpperCase(TEncoding.ASCII.GetString(Sector, $1F0, 16));
          if Region.Contains('U') then
            BIOSName := 'cd_u'
          else if Region.Contains('E') then
            BIOSName := 'cd_e'
          else if Region.Contains('J') then
            BIOSName := 'cd_j';
        except
          Disc.Free;
          raise;
        end;
        var BIOS: TBytes;
        try
          BIOS := LoadMDFirmware(BIOSName);
        except
          Disc.Free;
          raise;
        end;
        Console := TMDConsole.Create(BIOS, ROM_EXTENSION_MD, Disc);
      end
      else
        Console := TMDConsole.Create(FData, FCartridgeExtension);
      Console.ConfigureInputPorts(InputPorts);
      FrameHints := TEmulationPerformanceHints.Create(Round(1000000000.0 / Console.FramesPerSecond), ROM_CORE_ID_MD);
      if FStorage.Exists(FSavePath) then
      begin
        LastBattery := FStorage.ReadBytes(FSavePath);
        Console.LoadBattery(LastBattery);
      end;
      var Format: TPCMAudioFormat;
      Format.SampleRate := MD_SAMPLE_RATE;
      Format.Channels := 2;
      Format.BlockFrames := AUDIO_BLOCK_SAMPLES;
      Format.BlockCount := AUDIO_BLOCK_COUNT;
      Deadline := TStopwatch.GetTimeStamp;
      WasPaused := False;
      WasEnabled := False;
      while not Terminated do
      begin
        FInputPortsCommand.Process(
          procedure(const Ports: TCoreInputPorts)
          begin
            Console.ConfigureInputPorts(Ports);
          end);
        FSnapshots.Process(
          procedure(const Name: string; Loading: Boolean)
          begin
            FrameHints.Pause;
            var Path := ResolveSnapshotPath(FSnapshotDirectory, Name);
            var Transfer: TStateTransfer :=
              procedure(State: TStateArchive)
              begin
                Console.SerializeState(State);
                TransferAchievementProgress(State);
              end;
            if Loading then
            begin
              FOutputRate.Reset;
              LoadCoreSnapshot(Path, ROM_CORE_ID_MD, FData, Transfer, FStorage);
              Console.ConfigureInputPorts(InputPorts);
              if Microphone <> nil then
                Microphone.Clear;
              Console.MarkBatteryDirty;
              if Audio <> nil then
                Audio.Clear;
              Frame.Width := Console.Width;
              Frame.Height := Console.Height;
              Frame.FrameNumber := Console.FrameNumber;
              Frame.FramesPerSecond := 0;
              Frame.Pixels := nil;
              SetLength(Frame.Pixels, Frame.Width * Frame.Height);
              for var Y := 0 to Frame.Height - 1 do
                for var X := 0 to Frame.Width - 1 do
                  Frame.Pixels[Y * Frame.Width + X] := Console.Pixels[Y * 320 + X];
              FLock.Acquire;
              try
                FFrame := Frame;
                FAvailable := True;
              finally
                FLock.Release;
              end;
            end
            else
            begin
              SaveCoreSnapshot(Path, ROM_CORE_ID_MD, FData, Transfer, FStorage);
              SaveSnapshotPreview(Path, Console.Width, Console.Height, 320, @Console.Pixels[0], FStorage);
            end;
            Deadline := TStopwatch.GetTimeStamp;
          end);
        var Input, Input2, Input3, Input4: TMDButtons;
        FLock.Acquire;
        try
          Input := FInput;
          Input2 := FInput2;
          Input3 := FInput3;
          Input4 := FInput4;
          Paused := FPause;
          Enabled := FAudioEnabled;
          Volume := FVolume;
          Console.CramDots := FCramDots;
          Console.CDVolume := FCDVolume;
          Console.Volume32X := F32XVolume;
          Console.CDAudioEnabled := FCDAudioEnabled;
          Console.Audio32XEnabled := F32XAudioEnabled;
          Microphone := FMicrophone;
          MicEnabled := FMicrophoneEnabled and (FDiscLocation <> '');
          UseHostMicrophone := FUseHostMicrophone and MicEnabled and not Paused and (Microphone = nil);
          ResetRequested := FReset;
          FReset := False;
        finally
          FLock.Release;
        end;
        if (Microphone <> nil) and (Paused or ResetRequested or not MicEnabled) then
          Microphone.Clear;
        if not UseHostMicrophone then
        begin
          HostMicrophone := nil;
          TriedHostMicrophone := False;
        end
        else
        begin
          if not TriedHostMicrophone then
          begin
            HostMicrophone := OpenHostMicrophone;
            TriedHostMicrophone := True;
          end;
          Microphone := HostMicrophone;
          if ResetRequested and (Microphone <> nil) then
            Microphone.Clear;
        end;
        if ResetRequested then
        begin
          FOutputRate.Reset;
          FrameHints.Pause;
          SaveBattery(Console, LastBattery);
          Console.Reset;
          ResetAchievements;
          if Audio <> nil then
            Audio.Clear;
          Deadline := TStopwatch.GetTimeStamp;
        end;
        if Paused then
        begin
          FOutputRate.Reset;
          FrameHints.Pause;
          if not WasPaused then
          begin
            if Audio <> nil then
              Audio.Clear;
            SaveBattery(Console, LastBattery);
          end;
          WasPaused := True;
          FWake.WaitFor(10);
          Deadline := TStopwatch.GetTimeStamp;
          Continue;
        end;

        WasPaused := False;
        FrameHints.TargetDurationNanos := Round(1000000000.0 / Console.FramesPerSecond);
        FrameHints.BeginWork;
        Console.SetInput(Input, Input2, Input3, Input4);
        Console.RunFrame;
        AchievementFrame(ReadAchievementMemory);

        if Terminated then
          Break;

        SetLength(MicSamples, Console.SampleFrames);
        if Length(MicSamples) > 0 then
          FillChar(MicSamples[0], Length(MicSamples) * SizeOf(SmallInt), 0);
        if MicEnabled and (Microphone <> nil) then
          Microphone.ReadSamples(MicSamples);

        Frame.Width := Console.Width;
        Frame.Height := Console.Height;
        Frame.FrameNumber := Console.FrameNumber;
        // Allocate a new publication buffer: previously delivered frames remain immutable.
        Frame.Pixels := nil;
        SetLength(Frame.Pixels, Frame.Width * Frame.Height);
        for var Y := 0 to Frame.Height - 1 do
          Move(Console.Pixels[Y * 320], Frame.Pixels[Y * Frame.Width],
            Frame.Width * SizeOf(Frame.Pixels[0]));
        FLock.Acquire;
        try
          Frame.FramesPerSecond := FOutputRate.Sample;
          FFrame := Frame;
          FAvailable := True;
        finally
          FLock.Release;
        end;
        if Enabled and not AudioFailed then
        try
          if Audio = nil then
            Audio := CreateGameAudio(Format);
          SetLength(Samples, Console.SampleFrames * 2);
          for var i := 0 to High(Samples) do
            Samples[i] := EnsureRange(Round((Integer(Console.Samples[i]) + MicSamples[i div 2]) * Volume),
                Integer(Low(SmallInt)), Integer(High(SmallInt)));
          Audio.Submit(Samples, Console.SampleFrames);
          if Audio.Error <> '' then
            raise EInOutError.Create(Audio.Error);
        except
          on E: Exception do
          begin
            FLock.Acquire;
            try
              FAudioError := 'Mega Drive audio: ' + E.Message;
            finally
              FLock.Release;
            end;
            FreeAndNil(Audio);
            AudioFailed := True;
          end;
        end
        else if not Enabled then
        begin
          if WasEnabled and (Audio <> nil) then
            Audio.Clear;
          AudioFailed := False; // A later explicit audio enable may retry the device.
        end;
        FrameHints.EndWork;
        WasEnabled := Enabled;
        if Console.FrameNumber mod 120 = 0 then
          SaveBattery(Console, LastBattery);
        Deadline := Deadline + TStopwatch.Frequency / Console.FramesPerSecond;
        if TStopwatch.GetTimeStamp - Deadline > TStopwatch.Frequency div 10 then
          Deadline := TStopwatch.GetTimeStamp;
        FrameHints.WaitUntil(FWake, Round(Deadline));
      end;
    except
      on E: Exception do
        SetError('Mega Drive: ' + E.Message);
    end;
  finally
    FrameHints.Free;
    try
      SaveBattery(Console, LastBattery);
    except
      on E: Exception do
        FFinalSaveError := E.Message; // StopAndSave reports this and retains pending data.
    end;
    Audio.Free;
    Console.Free;
  end;
end;

end.

