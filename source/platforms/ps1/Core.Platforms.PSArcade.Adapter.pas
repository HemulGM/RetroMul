unit Core.Platforms.PSArcade.Adapter;

interface

{$I ..\..\Core.Definitions.Inc}

uses
  Core.Platforms.PS1.Video,
  {$IFDEF VULKAN_PRESENT}
  Core.Emulation.Vulkan,
  {$ENDIF}
  System.SysUtils, System.Classes, System.IniFiles, System.SyncObjs,
  Core.Storage, Core.Emulation, Core.Emulation.Types, Core.InputConfig,
  Core.Archive.Container, Core.Snapshots, PS1.Arcade, PS1.Arcade.ROMs;

const
  PSArcadeId = 'psarcade';
  PSArcadeName = 'PS1 Arcade';

type
  TPSArcadeKeys = array[TEmulatorButton] of UInt32;

  TPSArcadeConfig = class(TPS1VideoConfig)
  protected
    procedure LoadCoreSettings(Ini: TCustomIniFile); override;
    procedure SaveCoreSettings(Ini: TCustomIniFile); override;
  public
    FirmwareDirectory: string;
    DIP: Integer;
    Keys: array[0..1] of TPSArcadeKeys;
    constructor Create(const FileName: string; const Storage: IStorage);
  end;

  TPSArcadeWorker = class(TThread)
  private
    FBoard: TPSArcade;
    FStorage: IStorage;
    FIdentity: TBytes;
    FSavePath, FSnapshotPath: string;
    FLock: TCriticalSection;
    FWake: TEvent;
    FSnapshots: TSnapshotQueue;
    FInput: TEmulatorInput;
    FPointerX, FPointerY: Double;
    FPointerValid, FPointerSet: Boolean;
    FAdapterLUID: UInt64;
    FSurface: IEmulationVideoSurface;
    FFrame: TEmulatorFrame;
    FOutputRate: TEmulationFrameRate;
    FCoins: array[0..1] of Integer;
    FFrameReady, FPaused, FReset, FAudioEnabled: Boolean;
    FVolume: Single;
    FError, FAudioError: string;
    procedure SnapshotTransfer(const Name: string; Loading: Boolean);
    procedure RecordError(const MessageText: string; Audio: Boolean = False);
    procedure PublishFrame(Running: Boolean);
  protected
    procedure Execute; override;
  public
    constructor Create(const RomSet: TPSArcadeSet; const ROM: TPSArcadeRegions; const Storage: IStorage; const Identity: TBytes; const SavePath, SnapshotPath: string; DIP: Integer);
    destructor Destroy; override;
    procedure Configure(const Input: TEmulatorInput; Paused, AudioEnabled: Boolean; Volume: Single);
    procedure SetPointer(X, Y: Integer; Valid: Boolean);
    procedure RequestReset;
    procedure InsertCoin(Port: Integer);
    procedure Snapshot(const Name: string; Loading: Boolean);
    function TakeFrame(out Frame: TEmulatorFrame; out Surface: IEmulationVideoSurface): Boolean;
    function TryGetFrame(out Frame: TEmulatorFrame): Boolean;
    function TakeError(Audio: Boolean = False): string;
  end;

  TPSArcadeAdapter = class(TInterfacedObject, IEmulationCore, IEmulationSnapshotLocation, IEmulationVirtualControls, IEmulationInputPorts, IEmulationLiveSettings, IEmulationAudioDiagnostics, IEmulationPointerInput, IEmulationMouseInput
    {$IFDEF VULKAN_PRESENT}, IEmulationVulkanOutput{$ENDIF})
  private
    FRomSet: TPSArcadeSet;
    FROM: TPSArcadeRegions;
    FStorage: IStorage;
    FIdentity: TBytes;
    FSavePath, FSnapshotPath: string;
    FError, FAudioError: string;
    FConfig: IEmulatorConfig;
    FOptions: TPSArcadeConfig;
    FAdapterLUID: UInt64;
    {$IFDEF VULKAN_PRESENT}
    FDirect: TVulkanFrameSlot;
    {$ENDIF}
    FWorker: TPSArcadeWorker;
    FPorts: TCoreInputPorts;
    FKeyboard, FGamepad: TEmulatorInput;
    FPaused: Boolean;
    FMouseTrigger: Boolean;
  public
    constructor Create(const Archive: IArchiveContainer; const RomSet: TPSArcadeSet; const Storage: IStorage; const Location: string);
    destructor Destroy; override;
    function GetSystemId: string;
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
    procedure ApplyLiveSettings;
    function GetInputState: TEmulatorInput;
    procedure SaveSnapshot(const Name: string);
    procedure LoadSnapshot(const Name: string);
    {$IFDEF VULKAN_PRESENT}
    function ConfigureDirectOutput(AdapterLUID: UInt64): Boolean;
    function TryGetVideoFrame(out Video: TEmulationVideoFrame): Boolean;
    function TryPresentDirectFrame(DirectId: UInt64; const Consumer: TVulkanFrameConsumer): Boolean;
    {$ENDIF}
    function TryGetFrame(out Frame: TEmulatorFrame): Boolean;
    function TakeError: string;
    function TakeAudioError: string;
    function GetConfig: IEmulatorConfig;
    function IsPaused: Boolean;
    function GetVirtualButtons: TEmulatorButtons;
    function GetUsesPointer: Boolean;
    procedure SetPointer(X, Y: Integer; Valid: Boolean);
    procedure SendMouseDelta(DX, DY: Integer; Buttons: Byte);
  end;

implementation

uses
  {$IFDEF VULKAN_PRESENT}  PS1.GPU.Vulkan, {$ENDIF}
  System.UITypes, System.Diagnostics, System.Math, Core.SavePaths,
  Core.Platforms.PS1.Playback;

const
  KeyNames: array[TEmulatorButton] of string =
    ('Up', 'Down', 'Left', 'Right', 'A', 'B', 'Select', 'Start', 'C', 'X', 'Y', 'Z', 'Mode');
  KeySections: array[0..1] of string = ('Keys', 'Keys2');

constructor TPSArcadeConfig.Create(const FileName: string; const Storage: IStorage);
const
  P1: TPSArcadeKeys = (vkUp, vkDown, vkLeft, vkRight, vkZ, vkX, vk5, vkReturn, vkC, vkA, vkS, vkD, vkF2);
  P2: TPSArcadeKeys = (vkNumpad8, vkNumpad5, vkNumpad4, vkNumpad6, vkNumpad1, vkNumpad2, vk6,
    vkNumpad0, vkNumpad3, vkNumpad7, vkNumpad9, vkDecimal, 0);
begin
  inherited Create(FileName, Storage);
  DIP := -1;
  Keys[0] := P1;
  Keys[1] := P2;
end;

procedure TPSArcadeConfig.LoadCoreSettings(Ini: TCustomIniFile);
begin
  inherited;
  FirmwareDirectory := Ini.ReadString('PSArcade', 'FirmwareDirectory', '');
  DIP := EnsureRange(Ini.ReadInteger('PSArcade', 'DIP', -1), -1, 15);
  for var Port := 0 to 1 do
    for var Button := Low(TEmulatorButton) to High(TEmulatorButton) do
      Keys[Port, Button] := ReadEmulatorKey(Ini, KeySections[Port], KeyNames[Button], Keys[Port, Button]);
end;

procedure TPSArcadeConfig.SaveCoreSettings(Ini: TCustomIniFile);
begin
  inherited;
  Ini.WriteString('PSArcade', 'FirmwareDirectory', FirmwareDirectory);
  Ini.WriteInteger('PSArcade', 'DIP', DIP);
  for var Port := 0 to 1 do
    for var Button := Low(TEmulatorButton) to High(TEmulatorButton) do
      Ini.WriteString(KeySections[Port], KeyNames[Button], '$' + IntToHex(Keys[Port, Button], 4));
end;

constructor TPSArcadeWorker.Create(const RomSet: TPSArcadeSet; const ROM: TPSArcadeRegions; const Storage: IStorage; const Identity: TBytes; const SavePath, SnapshotPath: string; DIP: Integer);
begin
  inherited Create(True);
  FStorage := Storage;
  FIdentity := Identity;
  FSavePath := SavePath;
  FSnapshotPath := SnapshotPath;
  FLock := TCriticalSection.Create;
  FWake := TEvent.Create(nil, False, False, '');
  FSnapshots := TSnapshotQueue.Create;
  if DIP < 0 then
    if RomSet.BIOSArchive <> '' then
      DIP := 15
    else
      DIP := 0;
  FBoard := TPSArcade.Create(RomSet.Board, ROM, DIP, RomSet.Game);
end;

destructor TPSArcadeWorker.Destroy;
begin
  Terminate;
  if FWake <> nil then
    FWake.SetEvent;
  inherited; // Join before releasing anything the worker uses.
  FBoard.Free;
  FSnapshots.Free;
  FWake.Free;
  FLock.Free;
end;

procedure TPSArcadeWorker.Configure(const Input: TEmulatorInput; Paused, AudioEnabled: Boolean; Volume: Single);
begin
  FLock.Acquire;
  try
    FInput := Input;
    FPaused := Paused;
    FAudioEnabled := AudioEnabled;
    FVolume := Volume;
  finally
    FLock.Release;
  end;
  FWake.SetEvent;
end;

procedure TPSArcadeWorker.RequestReset;
begin
  FLock.Acquire;
  try
    FReset := True;
  finally
    FLock.Release;
  end;
  FWake.SetEvent;
end;

procedure TPSArcadeWorker.SetPointer(X, Y: Integer; Valid: Boolean);
begin
  FLock.Acquire;
  try
    FPointerValid := Valid and (FFrame.Width > 1) and (FFrame.Height > 1);
    if FPointerValid then
    begin
      // The frontend reports pixels in the resampled picture.
      FPointerX := EnsureRange(X, 0, FFrame.Width - 1) / (FFrame.Width - 1);
      FPointerY := EnsureRange(Y, 0, FFrame.Height - 1) / (FFrame.Height - 1);
    end;
    FPointerSet := True;
  finally
    FLock.Release;
  end;
end;

procedure TPSArcadeWorker.InsertCoin(Port: Integer);
begin
  FLock.Acquire;
  try
    // Two frames asserted provide a pulse the guest can observe.
    FCoins[Port] := 2;
  finally
    FLock.Release;
  end;
  FWake.SetEvent;
end;

procedure TPSArcadeWorker.RecordError(const MessageText: string; Audio: Boolean);
begin
  FLock.Acquire;
  try
    if Audio then
      FAudioError := MessageText
    else
      FError := MessageText;
  finally
    FLock.Release;
  end;
end;

function TPSArcadeWorker.TakeError(Audio: Boolean): string;
begin
  FLock.Acquire;
  try
    if Audio then
    begin
      Result := FAudioError;
      FAudioError := '';
    end
    else
    begin
      Result := FError;
      FError := '';
    end;
  finally
    FLock.Release;
  end;
end;

function TPSArcadeWorker.TryGetFrame(out Frame: TEmulatorFrame): Boolean;
begin
  var Surface: IEmulationVideoSurface;
  Result := TakeFrame(Frame, Surface);
  if Result and (Surface <> nil) then
    Frame.Pixels := Surface.ReadPixels;
end;

function TPSArcadeWorker.TakeFrame(out Frame: TEmulatorFrame; out Surface: IEmulationVideoSurface): Boolean;
begin
  FLock.Acquire;
  try
    Result := FFrameReady;
    if Result then
    begin
      Frame := FFrame;
      Surface := FSurface;
      FSurface := nil;
      FFrame.Pixels := nil;
      FFrameReady := False;
    end;
  finally
    FLock.Release;
  end;
end;

procedure TPSArcadeWorker.PublishFrame(Running: Boolean);
begin
  var Console := FBoard.Console;
  var Frame: TEmulatorFrame;
  var Surface := Console.DisplaySurface(Frame.Width, Frame.Height);
  if Surface = nil then
    Console.CopyDisplayPixels(Frame.Pixels, Frame.Width, Frame.Height);
  Frame.FrameNumber := Console.FrameNumber;
  FLock.Acquire;
  try
    Frame.FramesPerSecond := 0;
    if Running then
      Frame.FramesPerSecond := FOutputRate.Sample;
    FSurface := Surface;
    FFrame := Frame;
    FFrameReady := True;
  finally
    FLock.Release;
  end;
end;

procedure TPSArcadeWorker.Snapshot(const Name: string; Loading: Boolean);
begin
  FWake.SetEvent;
  FSnapshots.Execute(Self, Name, Loading);
end;

procedure TPSArcadeWorker.SnapshotTransfer(const Name: string; Loading: Boolean);
begin
  var FileName := ResolveSnapshotPath(FSnapshotPath, Name);
  var Transfer: TStateTransfer := FBoard.SerializeState;
  if Loading then
  begin
    FOutputRate.Reset;
    var Backup := TMemoryStream.Create;
    try
      var Archive := TStateArchive.Create(Backup, False);
      try
        Transfer(Archive);
      finally
        Archive.Free;
      end;
      try
        LoadCoreSnapshot(FileName, PSArcadeId, FIdentity, Transfer, FStorage);
      except
        Backup.Position := 0;
        Archive := TStateArchive.Create(Backup, True);
        try
          Transfer(Archive);
        finally
          Archive.Free;
        end;
        raise;
      end;
    finally
      Backup.Free;
    end;
  end
  else
  begin
    SaveCoreSnapshot(FileName, PSArcadeId, FIdentity, Transfer, FStorage);
    var Frame: TEmulatorFrame;
    FBoard.Console.CopyDisplayPixels(Frame.Pixels, Frame.Width, Frame.Height);
    if Length(Frame.Pixels) > 0 then
      SaveSnapshotPreview(FileName, Frame.Width, Frame.Height, Frame.Width, @Frame.Pixels[0], FStorage);
  end;
end;

procedure TPSArcadeWorker.Execute;
begin
  if Terminated then
    Exit;
  var Audio: TPS1AudioPlayback := nil;
  var AudioFailed := False;
  var EEPROMReady := False;
  var SavedEEPROM: TBytes;
  var Deadline := Double(TStopwatch.GetTimeStamp);
  try
    try
      {$IFDEF VULKAN_PRESENT}
      ConfigurePS1Video(FBoard.Console.GPU, FAdapterLUID);
      {$ENDIF}
      if FStorage.Exists(FSavePath) then
      begin
        SavedEEPROM := FStorage.ReadBytes(FSavePath);
        FBoard.LoadEEPROM(SavedEEPROM);
      end
      else
        SavedEEPROM := FBoard.EEPROM;
      EEPROMReady := True;
      while not Terminated do
      begin
        FSnapshots.Process(
          procedure(const Name: string; Loading: Boolean)
          begin
            SnapshotTransfer(Name, Loading);
            if Loading then
            begin
              FOutputRate.Reset;
              FreeAndNil(Audio);
              PublishFrame(False);
            end;
          end);

        FLock.Acquire;
        var Input: TEmulatorInput;
        var Paused, ResetRequested, SoundEnabled, Coin1, Coin2: Boolean;
        var PointerX, PointerY: Double;
        var PointerValid, PointerSet: Boolean;
        var Volume: Single;
        try
          Input := FInput;
          PointerX := FPointerX;
          PointerY := FPointerY;
          PointerValid := FPointerValid;
          PointerSet := FPointerSet;
          Paused := FPaused;
          ResetRequested := FReset;
          FReset := False;
          SoundEnabled := FAudioEnabled;
          Volume := FVolume;
          Coin1 := FCoins[0] > 0;
          Coin2 := FCoins[1] > 0;
        finally
          FLock.Release;
        end;

        if ResetRequested then
        begin
          FOutputRate.Reset;
          FBoard.Reset;
          FreeAndNil(Audio);
        end;
        if Paused or not SoundEnabled then
          FreeAndNil(Audio);
        if Paused then
        begin
          FOutputRate.Reset;
          Deadline := TStopwatch.GetTimeStamp;
          FWake.WaitFor(10);
          Continue;
        end;

        var Now := TStopwatch.GetTimeStamp;
        if Deadline > Now then
        begin
          FWake.WaitFor(Min(25, Ceil((Deadline - Now) * 1000 / TStopwatch.Frequency)));
          Continue;
        end;
        if Now - Deadline > TStopwatch.Frequency div 4 then
          Deadline := Now;
        FLock.Acquire;
        try
          if Coin1 then
            Dec(FCoins[0]);
          if Coin2 then
            Dec(FCoins[1]);
        finally
          FLock.Release;
        end;
        var Console := FBoard.Console;
        if PointerSet then
          FBoard.SetGunPointer(Round(PointerX * (Console.FrameWidth - 1)),
            Round(PointerY * (Console.FrameHeight - 1)), PointerValid);
        var Samples := FBoard.RunFrame(Input, Coin1, Coin2);
        var FPS := Console.FramesPerSecond;
        Deadline := Deadline + TStopwatch.Frequency / FPS;
        if SoundEnabled and not AudioFailed and (Length(Samples) > 0) then
        try
          if Audio = nil then
            Audio := TPS1AudioPlayback.Create;
          Audio.Enqueue(Samples, Volume);
        except
          on E: Exception do
          begin
            RecordError(E.Message, True);
            AudioFailed := True;
            FreeAndNil(Audio);
          end;
        end;
        PublishFrame(True);
      end;
    except
      on E: Exception do
        RecordError(E.Message);
    end;
    if EEPROMReady then
    try
      var Data := FBoard.EEPROM;
      if (Length(SavedEEPROM) <> Length(Data)) or not CompareMem(@SavedEEPROM[0], @Data[0], Length(Data)) then
      begin
        var Stream := TBytesStream.Create(Data);
        try
          FStorage.WriteAtomic(FSavePath, Stream);
        finally
          Stream.Free;
        end;
      end;
    except
      on E: Exception do
        RecordError(E.Message);
    end;
  finally
    Audio.Free;
  end;
end;

constructor TPSArcadeAdapter.Create(const Archive: IArchiveContainer; const RomSet: TPSArcadeSet; const Storage: IStorage; const Location: string);
begin
  inherited Create;
  FRomSet := RomSet;
  FStorage := Storage;
  if FStorage = nil then
    FStorage := TStorage.Default;
  FOptions := TPSArcadeConfig.Create(FStorage.ConfigFile(PSArcadeId), FStorage);
  FConfig := FOptions;
  FConfig.Load;
  FPorts := LoadCoreInputPorts(FStorage, PSArcadeId, FConfig.FileName);
  FROM := RomSet.Load(Archive, FStorage, Location, FOptions.FirmwareDirectory);
  FIdentity := TEncoding.ASCII.GetBytes(RomSet.Name);
  for var ROM in RomSet.Files do
    FIdentity := FIdentity + TEncoding.ASCII.GetBytes(IntToHex(ROM.CRC, 8));
  var Identity := SnapshotIdentity(FIdentity);
  FSavePath := FStorage.GameSave(PSArcadeId, Location, Identity);
  FSnapshotPath := FStorage.GameSnapshots(PSArcadeId, Location, Identity);
end;

destructor TPSArcadeAdapter.Destroy;
begin
  Stop;
  inherited;
end;

function TPSArcadeAdapter.GetSystemId: string;
begin
  Result := PSArcadeId;
end;

function TPSArcadeAdapter.GetName: string;
begin
  Result := PSArcadeName;
end;

function TPSArcadeAdapter.GetSupportsSnapshots: Boolean;
begin
  Result := True;
end;

function TPSArcadeAdapter.GetSnapshotDirectory: string;
begin
  Result := FSnapshotPath;
end;

function TPSArcadeAdapter.GetHasCoinAcceptor: Boolean;
begin
  Result := True;
end;

procedure TPSArcadeAdapter.InsertCoin1;
begin
  if FWorker <> nil then
    FWorker.InsertCoin(0);
end;

procedure TPSArcadeAdapter.InsertCoin2;
begin
  if FWorker <> nil then
    FWorker.InsertCoin(1);
end;

procedure TPSArcadeAdapter.Start;
begin
  if FWorker <> nil then
    Exit;
  FWorker := TPSArcadeWorker.Create(FRomSet, FROM, FStorage, FIdentity, FSavePath, FSnapshotPath, FOptions.DIP);
  ApplyLiveSettings;
  FWorker.FAdapterLUID := FAdapterLUID;
  FWorker.Start;
end;

procedure TPSArcadeAdapter.Stop;
begin
  if FWorker = nil then
    Exit;
  FWorker.Terminate;
  FWorker.FWake.SetEvent;
  FWorker.WaitFor;
  var Error := FWorker.TakeError;
  if Error <> '' then
    FError := Error;
  var AudioError := FWorker.TakeError(True);
  if AudioError <> '' then
    FAudioError := AudioError;
  {$IFDEF VULKAN_PRESENT}
  FDirect.Clear;
  {$ENDIF}
  FreeAndNil(FWorker);
end;

procedure TPSArcadeAdapter.Pause;
begin
  FPaused := True;
  ApplyLiveSettings;
end;

procedure TPSArcadeAdapter.Resume;
begin
  FPaused := False;
  ApplyLiveSettings;
end;

procedure TPSArcadeAdapter.Reset;
begin
  if FWorker <> nil then
    FWorker.RequestReset;
end;

procedure TPSArcadeAdapter.ClearInput;
begin
  FKeyboard := Default(TEmulatorInput);
  FGamepad := Default(TEmulatorInput);
  FMouseTrigger := False;
  ApplyLiveSettings;
end;

procedure TPSArcadeAdapter.SetKeyState(Code: UInt32; Pressed: Boolean);
begin
  UpdateMappedButtons(Code, Pressed, FOptions.Keys[0], FKeyboard.Buttons);
  UpdateMappedButtons(Code, Pressed, FOptions.Keys[1], FKeyboard.Buttons2);
  ApplyLiveSettings;
end;

procedure TPSArcadeAdapter.SetGamepadInput(const Input: TEmulatorInput);
begin
  FGamepad := Input;
  ApplyLiveSettings;
end;

procedure TPSArcadeAdapter.ApplyInputPorts(const Ports: TCoreInputPorts);
begin
  FPorts := Ports;
  ClearInput;
end;

procedure TPSArcadeAdapter.ApplyLiveSettings;
begin
  if FWorker <> nil then
    FWorker.Configure(GetInputState, FPaused, FConfig.AudioEnabled, FConfig.AudioVolume);
end;

function TPSArcadeAdapter.GetInputState: TEmulatorInput;
begin
  Result := FGamepad;
  if FPorts.KeyboardEnabled then
  begin
    Result.Buttons := Result.Buttons + FKeyboard.Buttons;
    Result.Buttons2 := Result.Buttons2 + FKeyboard.Buttons2;
  end;
  if GetUsesPointer and FMouseTrigger then
    Include(Result.Buttons, TEmulatorButton.A);
  if SameText(FPorts.Devices[0], 'none') then
    Result.Buttons := [];
  if SameText(FPorts.Devices[1], 'none') then
    Result.Buttons2 := [];
end;

function TPSArcadeAdapter.GetUsesPointer: Boolean;
begin
  Result := FRomSet.Game = TPSArcadeGame.PointBlank2;
end;

procedure TPSArcadeAdapter.SetPointer(X, Y: Integer; Valid: Boolean);
begin
  if GetUsesPointer and (FWorker <> nil) then
    FWorker.SetPointer(X, Y, Valid);
end;

procedure TPSArcadeAdapter.SendMouseDelta(DX, DY: Integer; Buttons: Byte);
begin
  if not GetUsesPointer then
    Exit;
  var Pressed := Buttons and 1 <> 0;
  if Pressed = FMouseTrigger then
    Exit;
  FMouseTrigger := Pressed;
  ApplyLiveSettings;
end;

procedure TPSArcadeAdapter.SaveSnapshot(const Name: string);
begin
  if FWorker = nil then
    raise EInvalidOpException.Create('The PS1 arcade core is stopped.');
  FWorker.Snapshot(Name, False);
end;

procedure TPSArcadeAdapter.LoadSnapshot(const Name: string);
begin
  if FWorker = nil then
    raise EInvalidOpException.Create('The PS1 arcade core is stopped.');
  FWorker.Snapshot(Name, True);
end;

{$IFDEF VULKAN_PRESENT}
function TPSArcadeAdapter.ConfigureDirectOutput(AdapterLUID: UInt64): Boolean;
begin
  if FWorker <> nil then
    Exit(False);
  if FOptions.SoftwareRenderer then
    AdapterLUID := 0;
  FAdapterLUID := AdapterLUID;
  Result := FAdapterLUID <> 0;
end;

function TPSArcadeAdapter.TryGetVideoFrame(out Video: TEmulationVideoFrame): Boolean;
begin
  Video := Default(TEmulationVideoFrame);
  var Surface: IEmulationVideoSurface;
  Result := (FWorker <> nil) and FWorker.TakeFrame(Video.Frame, Surface);
  if Result then
    FDirect.Acquire(Surface, Video);
end;

function TPSArcadeAdapter.TryPresentDirectFrame(DirectId: UInt64; const Consumer: TVulkanFrameConsumer): Boolean;
begin
  Result := FDirect.Present(DirectId, Consumer);
end;
{$ENDIF}

function TPSArcadeAdapter.TryGetFrame(out Frame: TEmulatorFrame): Boolean;
begin
  Result := (FWorker <> nil) and FWorker.TryGetFrame(Frame);
end;

function TPSArcadeAdapter.TakeError: string;
begin
  Result := FError;
  FError := '';
  if (Result = '') and (FWorker <> nil) then
    Result := FWorker.TakeError;
end;

function TPSArcadeAdapter.TakeAudioError: string;
begin
  Result := FAudioError;
  FAudioError := '';
  if (Result = '') and (FWorker <> nil) then
    Result := FWorker.TakeError(True);
end;

function TPSArcadeAdapter.GetConfig: IEmulatorConfig;
begin
  Result := FConfig;
end;

function TPSArcadeAdapter.IsPaused: Boolean;
begin
  Result := FPaused;
end;

function TPSArcadeAdapter.GetVirtualButtons: TEmulatorButtons;
begin
  Result := [Low(TEmulatorButton)..High(TEmulatorButton)];
  if FRomSet.BIOSArchive = '' then
    Result := Result - [TEmulatorButton.Y, TEmulatorButton.Z];
end;

end.

