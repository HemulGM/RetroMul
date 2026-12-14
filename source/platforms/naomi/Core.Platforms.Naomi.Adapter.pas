unit Core.Platforms.Naomi.Adapter;

interface

{$I ..\..\Core.Definitions.Inc}

uses
  {$IFDEF VULKAN_PRESENT}
  Core.Emulation.Vulkan,
  {$ENDIF}
  Core.Emulation.Types, System.SysUtils, System.Classes, System.SyncObjs,
  System.IniFiles, System.Types, Core.Storage, Core.Emulation, Core.InputConfig,
  Core.Archive.Container, Core.Snapshots, Naomi.Console, Naomi.Media,
  Core.Platforms.DC.Playback;

type
  TNaomiKeys = array[TEmulatorButton] of UInt32;

  TNaomiConfig = class(TEmulatorConfigBase)
  protected
    procedure LoadCoreSettings(Ini: TCustomIniFile); override;
    procedure SaveCoreSettings(Ini: TCustomIniFile); override;
  public
    BiosPath: string;
    Recompiler: Boolean;
    Keys: array[0..3] of TNaomiKeys;
    constructor Create(const FileName: string; const Storage: IStorage);
  end;

  TNaomiWorker = class(TAchievementWorker)
  private
    FConsole: TNaomiConsole;
    FRecompiler: Boolean;
    FStorage: IStorage;
    FIdentity: TBytes;
    FSavePath, FSnapshotDirectory, FCoreId: string;
    FSnapshots: TSnapshotQueue;
    FAudioEnabled: Boolean;
    FVolume: Single;
    FAudioError: string;
    FLock: TCriticalSection;
    FWake: TEvent;
    FInput: TEmulatorInput;
    FCoins: array[0..1] of Boolean;
    FPause, FReset, FAvailable: Boolean;
    FFrame: TEmulatorFrame;
    FSurface: IEmulationVideoSurface;
    {$IFDEF VULKAN_PRESENT}
    FAdapterLUID: UInt64;
    {$ENDIF}
    FOutputRate: TEmulationFrameRate;
    FError: string;
    function CopyFrame(out Frame: TEmulatorFrame; out Surface: IEmulationVideoSurface): Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(Console: TNaomiConsole; const Storage: IStorage; const Identity: TBytes; const SavePath, SnapshotDirectory, CoreId: string);
    destructor Destroy; override;
    procedure Configure(const Input: TEmulatorInput; Paused, Reset, AudioEnabled, Recompiler: Boolean; Volume: Single);
    procedure InsertCoin(Player: Integer);
    procedure Stop;
    function TryGetFrame(out Frame: TEmulatorFrame): Boolean;
    function TakeFrame(out Frame: TEmulatorFrame; out Surface: IEmulationVideoSurface): Boolean;
    procedure Snapshot(const Name: string; Loading: Boolean);
    function TakeAudioError: string;
    function TakeError: string;
  end;

  TNaomiCoreAdapter = class(TInterfacedObject, IEmulationCore, IEmulationLiveSettings, IEmulationVirtualControls, IEmulationInputPorts, IEmulationAudioDiagnostics, IEmulationSnapshotLocation, IEmulationAchievements, IEmulationArcadeAchievements
    {$IFDEF VULKAN_PRESENT}, IEmulationVulkanOutput{$ENDIF})
  private
    FConsole: TNaomiConsole;
    FSetName: string;
    FStorage: IStorage;
    FIdentity: TBytes;
    FSavePath, FSnapshotDirectory: string;
    FWorker: TNaomiWorker;
    {$IFDEF VULKAN_PRESENT}
    FAdapterLUID: UInt64;
    FDirect: TVulkanFrameSlot;
    {$ENDIF}
    FConfig: IEmulatorConfig;
    FOptions: TNaomiConfig;
    FKeyboard, FGamepad: TEmulatorInput;
    FPorts: TCoreInputPorts;
    FPaused: Boolean;
    FError, FAudioError: string;
    procedure Configure;
  public
    procedure ApplyLiveSettings;
    constructor Create(const Game: TNaomiSet; const Archive: IArchiveContainer; const Storage: IStorage; const RomName: string; RawImage: TStream = nil);
    destructor Destroy; override;
    function GetSystemId: string;
    function AchievementROM: TBytes;
    function AchievementSetName: string;
    procedure SetAchievementObserver(const Observer: IEmulationAchievementObserver);
    function GetName: string;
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
    procedure ApplyInputPorts(const Ports: TCoreInputPorts);
    function GetInputState: TEmulatorInput;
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
    function GetVirtualButtons: TEmulatorButtons;
  end;

implementation

uses
  {$IFDEF VULKAN_PRESENT}
  RM.Vulkan.Scanout, DC.PVR.Scanout,
  {$ENDIF}
  System.UITypes, System.Diagnostics, System.Math, Core.SavePaths;

const
  KeyNames: array[TEmulatorButton] of string = ('Up', 'Down', 'Left', 'Right', 'A', 'B', 'Select', 'Start', 'C', 'X', 'Y', 'Z', 'Mode');

procedure TNaomiCoreAdapter.ApplyLiveSettings;
begin
  Configure;
end;

constructor TNaomiConfig.Create(const FileName: string; const Storage: IStorage);
const
  P1: TNaomiKeys = (vkUp, vkDown, vkLeft, vkRight, vkZ, vkX, vk5, vkReturn, vkC, vkA, vkS, vkD, vkF2);
  P2: TNaomiKeys = (vkNumpad8, vkNumpad5, vkNumpad4, vkNumpad6, vkNumpad1, vkNumpad2, vk6, vkNumpad0, vkNumpad3, vkNumpad7, vkNumpad9, vkDecimal, 0);
begin
  inherited Create(FileName, Storage);
  Recompiler := True;
  Keys[0] := P1;
  Keys[1] := P2;
end;

procedure TNaomiConfig.LoadCoreSettings(Ini: TCustomIniFile);
begin
  BiosPath := Ini.ReadString('Naomi', 'BiosPath', '');
  Recompiler := not SameText(Ini.ReadString('Emulation', 'Execution', 'jit'), 'interpreter');
  for var P := 0 to 3 do
  begin
    var Section := 'Keys';
    if P > 0 then
      Section := Section + IntToStr(P + 1);
    for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
      Keys[P, B] := ReadEmulatorKey(Ini, Section, KeyNames[B], Keys[P, B]);
  end;
end;

procedure TNaomiConfig.SaveCoreSettings(Ini: TCustomIniFile);
begin
  Ini.WriteString('Naomi', 'BiosPath', BiosPath);
  if Recompiler then
    Ini.WriteString('Emulation', 'Execution', 'jit')
  else
    Ini.WriteString('Emulation', 'Execution', 'interpreter');
  for var P := 0 to 3 do
  begin
    var Section := 'Keys';
    if P > 0 then
      Section := Section + IntToStr(P + 1);
    for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
      Ini.WriteInteger(Section, KeyNames[B], Keys[P, B]);
  end;
end;

constructor TNaomiWorker.Create(Console: TNaomiConsole; const Storage: IStorage; const Identity: TBytes; const SavePath, SnapshotDirectory, CoreId: string);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FConsole := Console;
  FStorage := Storage;
  FIdentity := Identity;
  FSavePath := SavePath;
  FSnapshotDirectory := SnapshotDirectory;
  FCoreId := CoreId;
  FSnapshots := TSnapshotQueue.Create;
  FLock := TCriticalSection.Create;
  FWake := TEvent.Create(nil, False, False, '');
end;

destructor TNaomiWorker.Destroy;
begin
  Stop;
  FSnapshots.Free;
  FWake.Free;
  FLock.Free;
  inherited;
end;

procedure TNaomiWorker.Stop;
begin
  Terminate;
  FWake.SetEvent;
  WaitFor;
end;

procedure TNaomiWorker.Configure(const Input: TEmulatorInput; Paused, Reset, AudioEnabled, Recompiler: Boolean; Volume: Single);
begin
  FLock.Acquire;
  try
    FInput := Input;
    FPause := Paused;
    FReset := FReset or Reset;
    FAudioEnabled := AudioEnabled;
    FRecompiler := Recompiler;
    FVolume := Volume;
  finally
    FLock.Release;
  end;
  FWake.SetEvent;
end;

procedure TNaomiWorker.InsertCoin(Player: Integer);
begin
  FLock.Acquire;
  try
    FCoins[Player - 1] := True;
  finally
    FLock.Release;
  end;
end;

function TNaomiWorker.TryGetFrame(out Frame: TEmulatorFrame): Boolean;
begin
  var Surface: IEmulationVideoSurface;
  Result := TakeFrame(Frame, Surface);
  if Result and (Surface <> nil) then
    Frame.Pixels := Surface.ReadPixels;
end;

function TNaomiWorker.TakeFrame(out Frame: TEmulatorFrame; out Surface: IEmulationVideoSurface): Boolean;
begin
  FLock.Acquire;
  try
    Result := FAvailable;
    if Result then
    begin
      Frame := FFrame;
      Surface := FSurface;
      FAvailable := False;
    end;
  finally
    FLock.Release;
  end;
end;

function TNaomiWorker.TakeError: string;
begin
  FLock.Acquire;
  try
    Result := FError;
    FError := '';
  finally
    FLock.Release;
  end;
end;

procedure TNaomiWorker.Snapshot(const Name: string; Loading: Boolean);
begin
  FWake.SetEvent;
  FSnapshots.Execute(Self, Name, Loading);
end;

function TNaomiWorker.TakeAudioError: string;
begin
  FLock.Acquire;
  try
    Result := FAudioError;
    FAudioError := '';
  finally
    FLock.Release;
  end;
end;

function Switches(const Buttons: TEmulatorButtons): Word;
const
  Mask: array[TEmulatorButton] of Word = ($2000, $1000, $0800, $0400, $0200, $0100,
    0, $8000, $0080, $0040, $0020, $0010, $4000);
begin
  Result := 0;
  for var B in Buttons do
    Result := Result or Mask[B];
end;

function TNaomiWorker.CopyFrame(out Frame: TEmulatorFrame; out Surface: IEmulationVideoSurface): Boolean;
begin
  var PVR := FConsole.Machine.PVR;
  var W := PVR.FrameWidth;
  var H := PVR.FrameHeight;
  Frame.Width := W;
  Frame.Height := H;
  if FConsole.Vertical then
  begin
    Frame.Width := H;
    Frame.Height := W;
  end;
  Surface := PVR.Surface;
  if Surface <> nil then
    Exit(True);
  var Pixels := PVR.Frame;
  Result := (W > 0) and (H > 0) and (Int64(W) * H = Length(Pixels));
  if not Result then
    Exit;
  SetLength(Frame.Pixels, Length(Pixels));
  if FConsole.Vertical then
    for var X := 0 to W - 1 do
      for var Y := 0 to H - 1 do
        Frame.Pixels[(W - 1 - X) * H + Y] := Pixels[Y * W + X]
  else
    Move(Pixels[0], Frame.Pixels[0], Length(Pixels) * SizeOf(Cardinal));
end;

procedure TNaomiWorker.Execute;
var
  Audio: TDCAudioPlayback;
  AudioFailed: Boolean;
  LastBattery, PendingBattery: TBytes;
  Writer: TThread;
  BatteryReady: Boolean;
  Publish: TProc<Boolean>;
  PreviousCoin: array[0..1] of Boolean;

  procedure SaveBattery(Final: Boolean);
  begin
    if not BatteryReady then
      Exit;
    // Keep at most one immutable copy in flight. Storage flushes to disk,
    // which can take much longer than a frame. Join it before shutdown.
    if Writer <> nil then
    begin
      if not Final and not Writer.Finished then
        Exit;
      Writer.WaitFor;
      try
        if Writer.FatalException = nil then
          LastBattery := PendingBattery
        else if not Final then
          raise EWriteError.Create('NAOMI save: ' + Exception(Writer.FatalException).Message);
      finally
        FreeAndNil(Writer);
        PendingBattery := nil;
      end;
    end;
    var Data := FConsole.SaveBattery;
    if (Length(Data) = Length(LastBattery)) and CompareMem(@Data[0], @LastBattery[0], Length(Data)) then
      Exit;
    if Final then
      FStorage.WriteBytes(FSavePath, Data)
    else
    begin
      PendingBattery := Data;
      Writer := TThread.CreateAnonymousThread(
        procedure
        begin
          FStorage.WriteBytes(FSavePath, PendingBattery);
        end);
      Writer.FreeOnTerminate := False;
      Writer.Start;
    end;
  end;

  procedure ClearAudio;
  begin
    if Audio <> nil then
      Audio.Clear;
  end;

  procedure Pad(Player: Integer; const Buttons: TEmulatorButtons; Pulse: Boolean);
  begin
    var Coin := TEmulatorButton.Select in Buttons;
    if Pulse or (Coin and not PreviousCoin[Player]) then
      FConsole.IO.Coins[Player] := (FConsole.IO.Coins[Player] + 1) and $3FFF;
    PreviousCoin[Player] := Coin;
    FConsole.IO.Buttons[Player] := Switches(Buttons);
  end;

begin
  Publish :=
    procedure(Running: Boolean)
    begin
      var Frame: TEmulatorFrame;
      var Surface: IEmulationVideoSurface;
      if not CopyFrame(Frame, Surface) then
        Exit;
      Frame.FrameNumber := FConsole.Machine.FrameCount;
      Frame.FramesPerSecond := 0;
      if Running then
        Frame.FramesPerSecond := FOutputRate.Sample;
      FLock.Acquire;
      try
        FFrame := Frame;
        FSurface := Surface;
        FAvailable := True;
      finally
        FLock.Release;
      end;
    end;
  Audio := nil;
  AudioFailed := False;
  Writer := nil;
  BatteryReady := False;
  FillChar(PreviousCoin, SizeOf(PreviousCoin), 0);
  var Console := FConsole.Machine;
  {$IFDEF VULKAN_PRESENT}
  var Scanout := CreatePackedScanout(FAdapterLUID, PVRScanShader, SizeOf(TPVRScanParams));
  Console.PVR.SetScanout(Scanout, FConsole.Vertical);
  Console.Renderer.ISP := CreateRasterBatch(Scanout, PVRISPShader, SizeOf(TPVRISPParams), True);
  {$ENDIF}
  var ReadMemory: TEmulationAchievementRead :=
    function(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal
    begin
      Result := Console.ReadAchievementRAM(Address, Buffer, Count);
    end;
  try
    try
      if FStorage.Exists(FSavePath) then
      begin
        LastBattery := FStorage.ReadBytes(FSavePath);
        FConsole.LoadBattery(LastBattery);
      end;
      BatteryReady := True;
      var Deadline := TStopwatch.GetTimeStamp;
      while not Terminated do
      begin
        FSnapshots.Process(
          procedure(const Name: string; Loading: Boolean)
          begin
            var Path := ResolveSnapshotPath(FSnapshotDirectory, Name);
            var Transfer: TStateTransfer :=
              procedure(State: TStateArchive)
              begin
                FConsole.SerializeState(State);
                TransferAchievementProgress(State);
              end;
            if Loading then
            begin
              FOutputRate.Reset;
              LoadCoreSnapshot(Path, FCoreId, FIdentity, Transfer, FStorage);
              if Audio <> nil then
                Audio.Clear;
              Publish(False);
            end
            else
            begin
              SaveCoreSnapshot(Path, FCoreId, FIdentity, Transfer, FStorage);
              var Preview: TEmulatorFrame;
              var Surface: IEmulationVideoSurface;
              if CopyFrame(Preview, Surface) then
              begin
                if Surface <> nil then
                  Preview.Pixels := Surface.ReadPixels;
                SaveSnapshotPreview(Path, Preview.Width, Preview.Height, Preview.Width, @Preview.Pixels[0], FStorage);
              end;
            end;
            Deadline := TStopwatch.GetTimeStamp;
          end);
        FLock.Acquire;
        var Enabled := FAudioEnabled;
        var Recompiler := FRecompiler;
        var Volume := FVolume;
        var Input := FInput;
        var Paused := FPause;
        var Reset := FReset;
        var Coin1 := FCoins[0];
        var Coin2 := FCoins[1];
        FReset := False;
        FCoins[0] := False;
        FCoins[1] := False;
        FLock.Release;
        if Reset then
        begin
          FOutputRate.Reset;
          FConsole.Reset;
          ResetAchievements;
          ClearAudio;
        end;
        Pad(0, Input.Buttons, Coin1);
        Pad(1, Input.Buttons2, Coin2);
        Console.CPU.Recompiler := Recompiler;
        if Paused then
        begin
          FOutputRate.Reset;
          ClearAudio;
          FWake.WaitFor(20);
          Deadline := TStopwatch.GetTimeStamp;
          Continue;
        end;
        Console.RunFrame;
        var Samples := Console.AICA.TakeSamples;
        if Console.Halted then
          raise EInvalidOpException.Create('NAOMI requested a restart');
        AchievementFrame(ReadMemory);
        Publish(True);
        if Enabled and not AudioFailed then
        try
          if Audio = nil then
            Audio := TDCAudioPlayback.Create;
          Audio.Enqueue(Samples, Volume);
        except
          on E: Exception do
          begin
            FLock.Acquire;
            try
              FAudioError := 'NAOMI audio: ' + E.Message;
            finally
              FLock.Release;
            end;
            FreeAndNil(Audio);
            AudioFailed := True;
          end;
        end
        else if not Enabled then
        begin
          ClearAudio;
          AudioFailed := False;
        end;
        if Console.FrameCount mod 120 = 0 then
          SaveBattery(False);
        Inc(Deadline, Round(TStopwatch.Frequency / 60));
        var Now := TStopwatch.GetTimeStamp;
        if Now - Deadline > TStopwatch.Frequency div 4 then
          Deadline := Now;
        while not Terminated and (Now < Deadline) do
        begin
          FWake.WaitFor(Max(1, Integer((Deadline - Now) * 1000 div TStopwatch.Frequency)));
          Now := TStopwatch.GetTimeStamp;
        end;
      end;
    except
      on E: Exception do
      begin
        FLock.Acquire;
        try
          FError := E.Message;
        finally
          FLock.Release;
        end;
      end;
    end;
  finally
    try
      try
        SaveBattery(True);
      except
        on E: Exception do
        begin
          FLock.Acquire;
          try
            FError := 'NAOMI save: ' + E.Message;
          finally
            FLock.Release;
          end;
        end;
      end;
    finally
      Console.Renderer.Wait;
      Console.Renderer.ISP := nil;
      Console.PVR.SetScanout(nil, False);
      Audio.Free;
    end;
  end;
end;

constructor TNaomiCoreAdapter.Create(const Game: TNaomiSet; const Archive: IArchiveContainer; const Storage: IStorage; const RomName: string; RawImage: TStream);
begin
  inherited Create;
  FStorage := Storage;
  FSetName := Game.Name;
  FOptions := TNaomiConfig.Create(Storage.ConfigFile(GetSystemId), Storage);
  FConfig := FOptions;
  FConfig.Load;
  FPorts := LoadCoreInputPorts(Storage, GetSystemId, GetConfig.FileName);
  FConsole := Game.Load(Storage, RomName, FOptions.BiosPath, Archive, FIdentity, RawImage);
  var Key := SnapshotIdentity(FIdentity);
  var SaveName := Game.Name + '.zip';
  FSavePath := Storage.GameSave(GetSystemId, SaveName, Key);
  FSnapshotDirectory := Storage.GameSnapshots(GetSystemId, SaveName, Key);
end;

destructor TNaomiCoreAdapter.Destroy;
begin
  Stop;
  FConsole.Free;
  inherited;
end;

procedure TNaomiCoreAdapter.Configure;
begin
  if FWorker <> nil then
    FWorker.Configure(GetInputState, FPaused, False, FConfig.AudioEnabled, FOptions.Recompiler, FConfig.AudioVolume);
end;

procedure TNaomiCoreAdapter.Start;
begin
  if FWorker <> nil then
    Exit;

  // Continue Game requests Pause before starting the worker and restoring state.
  // Preserve that request; only Resume should release an existing pause.
  FWorker := TNaomiWorker.Create(FConsole, FStorage, FIdentity, FSavePath, FSnapshotDirectory, GetSystemId);
  Configure;
  {$IFDEF VULKAN_PRESENT}
  FWorker.FAdapterLUID := FAdapterLUID;
  {$ENDIF}
  FWorker.Start;
end;

procedure TNaomiCoreAdapter.Stop;
begin
  {$IFDEF VULKAN_PRESENT}
  FDirect.Clear;
  {$ENDIF}
  if FWorker = nil then
    Exit;

  FWorker.Stop;
  var AudioError := FWorker.TakeAudioError;
  if AudioError <> '' then
    FAudioError := AudioError;
  var Error := FWorker.TakeError;
  if Error <> '' then
    FError := Error;
  FreeAndNil(FWorker);
end;

procedure TNaomiCoreAdapter.Pause;
begin
  FPaused := True;
  Configure;
end;

procedure TNaomiCoreAdapter.Resume;
begin
  FPaused := False;
  Configure;
end;

procedure TNaomiCoreAdapter.Reset;
begin
  if FWorker <> nil then
    FWorker.Configure(GetInputState, FPaused, True, FConfig.AudioEnabled, FOptions.Recompiler, FConfig.AudioVolume);
end;

procedure TNaomiCoreAdapter.InsertCoin1;
begin
  if FWorker <> nil then
    FWorker.InsertCoin(1);
end;

procedure TNaomiCoreAdapter.InsertCoin2;
begin
  if FWorker <> nil then
    FWorker.InsertCoin(2);
end;

procedure TNaomiCoreAdapter.ApplyInputPorts(const Ports: TCoreInputPorts);
begin
  FPorts := Ports;
  for var I := 0 to 3 do
    FPorts.Devices[I] := FPorts.Devices[I].Trim.ToLower;
  ClearInput;
end;

procedure TNaomiCoreAdapter.ClearInput;
begin
  FKeyboard := Default(TEmulatorInput);
  FGamepad := Default(TEmulatorInput);
  Configure;
end;

procedure TNaomiCoreAdapter.SetKeyState(Code: UInt32; Pressed: Boolean);
begin
  for var B := Low(TEmulatorButton) to High(TEmulatorButton) do
  begin
    if (Code <> 0) and (Code = FOptions.Keys[0, B]) then
    begin
      if Pressed then
        Include(FKeyboard.Buttons, B)
      else
        Exclude(FKeyboard.Buttons, B);
    end;
    if (Code <> 0) and (Code = FOptions.Keys[1, B]) then
      if Pressed then
        Include(FKeyboard.Buttons2, B)
      else
        Exclude(FKeyboard.Buttons2, B);
  end;
  Configure;
end;

procedure TNaomiCoreAdapter.SetGamepadInput(const Input: TEmulatorInput);
begin
  FGamepad := Input;
  Configure;
end;

function TNaomiCoreAdapter.GetInputState: TEmulatorInput;
begin
  Result := FGamepad;
  if FPorts.KeyboardEnabled then
  begin
    Result.Buttons := Result.Buttons + FKeyboard.Buttons;
    Result.RelativeButtons[0] := Result.RelativeButtons[0] + FKeyboard.Buttons;
    Result.Buttons2 := Result.Buttons2 + FKeyboard.Buttons2;
  end;
  if FPorts.Devices[0] = 'none' then
    Result.Buttons := [];
  if FPorts.Devices[1] = 'none' then
    Result.Buttons2 := [];
end;

function TNaomiCoreAdapter.AchievementROM: TBytes;
begin
  Result := nil;
end;

function TNaomiCoreAdapter.AchievementSetName: string;
begin
  Result := FSetName;
end;

procedure TNaomiCoreAdapter.SetAchievementObserver(const Observer: IEmulationAchievementObserver);
begin
  if FWorker <> nil then
    FWorker.SetAchievementObserver(Observer);
end;

function TNaomiCoreAdapter.GetSystemId: string;
begin
  Result := 'naomi';
end;

function TNaomiCoreAdapter.GetName: string;
begin
  Result := 'Sega NAOMI';
end;

function TNaomiCoreAdapter.GetSupportsSnapshots: Boolean;
begin
  Result := True;
end;

function TNaomiCoreAdapter.GetSnapshotDirectory: string;
begin
  Result := FSnapshotDirectory;
end;

function TNaomiCoreAdapter.GetHasCoinAcceptor: Boolean;
begin
  Result := True;
end;

function TNaomiCoreAdapter.IsPaused: Boolean;
begin
  Result := FPaused;
end;

{$IFDEF VULKAN_PRESENT}
function TNaomiCoreAdapter.ConfigureDirectOutput(AdapterLUID: UInt64): Boolean;
begin
  Result := (FWorker = nil) and (AdapterLUID <> 0);
  if Result then
    FAdapterLUID := AdapterLUID;
end;

function TNaomiCoreAdapter.TryGetVideoFrame(out Video: TEmulationVideoFrame): Boolean;
begin
  Video := Default(TEmulationVideoFrame);
  Configure;
  var Surface: IEmulationVideoSurface;
  Result := (FWorker <> nil) and FWorker.TakeFrame(Video.Frame, Surface);
  if Result then
    FDirect.Acquire(Surface, Video);
end;

function TNaomiCoreAdapter.TryPresentDirectFrame(DirectId: UInt64; const Consumer: TVulkanFrameConsumer): Boolean;
begin
  Result := FDirect.Present(DirectId, Consumer);
end;
{$ENDIF}

function TNaomiCoreAdapter.TryGetFrame(out Frame: TEmulatorFrame): Boolean;
begin
  Configure;
  Result := (FWorker <> nil) and FWorker.TryGetFrame(Frame);
end;

function TNaomiCoreAdapter.TakeError: string;
begin
  Result := FError;
  FError := '';
  if (Result = '') and (FWorker <> nil) then
    Result := FWorker.TakeError;
end;

function TNaomiCoreAdapter.TakeAudioError: string;
begin
  Result := FAudioError;
  FAudioError := '';
  if (Result = '') and (FWorker <> nil) then
    Result := FWorker.TakeAudioError;
end;

function TNaomiCoreAdapter.GetConfig: IEmulatorConfig;
begin
  Result := FConfig;
end;

function TNaomiCoreAdapter.GetVirtualButtons: TEmulatorButtons;
begin
  Result := [TEmulatorButton.Up, TEmulatorButton.Down, TEmulatorButton.Left, TEmulatorButton.Right,
      TEmulatorButton.A, TEmulatorButton.B, TEmulatorButton.C, TEmulatorButton.X, TEmulatorButton.Y, TEmulatorButton.Z,
      TEmulatorButton.Select, TEmulatorButton.Start, TEmulatorButton.Mode];
end;

procedure TNaomiCoreAdapter.SaveSnapshot(const Name: string);
begin
  if FWorker = nil then
    raise EInvalidOpException.Create('NAOMI core is stopped');

  FWorker.Snapshot(Name, False);
end;

procedure TNaomiCoreAdapter.LoadSnapshot(const Name: string);
begin
  if FWorker = nil then
    raise EInvalidOpException.Create('NAOMI core is stopped');

  FWorker.Snapshot(Name, True);
end;

end.

