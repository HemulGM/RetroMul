unit Core.Platforms.CPC.Adapter;

interface

uses
  System.Classes, System.SysUtils, System.IniFiles, System.SyncObjs,
  System.Generics.Collections, Core.Storage, Core.Emulation,
  Core.Emulation.Types, Core.InputConfig, Core.Input.Keyboard, Core.Snapshots,
  CPC.Machine;

const
  CPCPlatformId = 'cpc';
  CPCCoreId = 'CPC';

type
  TCPCConfig = class(TEmulatorConfigBase)
  private
    FAutoRun, FWriteProtected: Boolean;
    FModel: TCPCModel;
    FMonitor: TCPCMonitor;
  protected
    procedure LoadCoreSettings(Ini: TCustomIniFile); override;
    procedure SaveCoreSettings(Ini: TCustomIniFile); override;
  end;

  TCPCCoreAdapter = class(TInterfacedObject, IEmulationCore, IEmulationKeyboard, IEmulationInputPorts, IEmulationLiveSettings, IEmulationSnapshotLocation, IEmulationAudioDiagnostics, IEmulationDiscControl, IEmulationAchievements, IEmulationAchievementDisc)
  private
    type
      TCPCWorker = class(TAchievementWorker)
      private
        FOwner: TCPCCoreAdapter;
        FMachine: TCPCMachine;
        FOutputRate: TEmulationFrameRate;
        FDiskLocation, FDiskSavePath: string;
        FDiskImage: TBytes;
        procedure InstallDisk(const Location: string);
        procedure SetDiscLocation(const Location: string);
        procedure TransferSnapshot(State: TStateArchive; var AchievementProgress: TBytes);
        procedure Publish(Running: Boolean);
        function NewMachine(const Overlay: TBytes = nil): TCPCMachine;
        function ReadDiskOverlay(const Path: string): TBytes;
        procedure SaveDiskOverlay;
        procedure Snapshot(const Name: string; Loading: Boolean);
      protected
        procedure Execute; override;
      public
        constructor Create(Owner: TCPCCoreAdapter);
      end;
  private
    FWorker: TCPCWorker;
    FLock: TCriticalSection;
    FWake: TEvent;
    FSnapshots, FDiskCommands: TSnapshotQueue;
    FDiscNames: TList<string>;
    FDiscIndex: Integer;
    FMountedDiskImage: TBytes;
    FHostKeys, FScreenKeys, FPressedKeys: THostKeyboardKeys;
    FInput: TEmulatorInput;
    FInputPorts: TCoreInputPorts;
    FStorage: IStorage;
    FConfig: IEmulatorConfig;
    FSettings: TCPCConfig;
    FSystemROM, FDiskROM: TBytes;
    FRomName, FInitialDiskSavePath: string;
    FWriteProtected: Boolean;
    FMedia: TCPCMedia;
    FModel: TCPCModel;
    FMonitor: TCPCMonitor;
    FAutoRun: Boolean;
    FIdentity: TBytes;
    FSnapshotDirectory, FError, FAudioError: string;
    FPaused, FReset, FAvailable, FAudioEnabled: Boolean;
    FVolume: Single;
    FFrame: TEmulatorFrame;
    procedure AddCompanionDisks;
    function DiskSavePath(const Data: TBytes): string;
    function ReadFirmware(const Name, Resource: string; Size: Integer): TBytes;
  public
    constructor Create(const Data: TBytes; const Storage: IStorage; const RomName: string; Kind: TCPCMediaKind);
    destructor Destroy; override;
    function AchievementROM: TBytes;
    function GetAchievementDiscLocation: string;
    procedure SetAchievementObserver(const Observer: IEmulationAchievementObserver);
    function GetDiscCount: Integer;
    function GetDiscName(Index: Integer): string;
    function GetDiscIndex: Integer;
    procedure ChangeDisc(Index: Integer);
    procedure OpenDisc(const Location: string);
    procedure EjectDisc;
    function GetSystemId: string;
    function GetName: string;
    function GetSupportsSnapshots: Boolean;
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
    procedure SetScreenKeys(const Keys: THostKeyboardKeys);
    function GetHasKeyboard: Boolean;
    procedure SetGamepadInput(const Input: TEmulatorInput);
    function GetInputState: TEmulatorInput;
    procedure ApplyInputPorts(const Ports: TCoreInputPorts);
    procedure ApplyLiveSettings;
    function GetSnapshotDirectory: string;
    procedure SaveSnapshot(const Name: string);
    procedure LoadSnapshot(const Name: string);
    function TryGetFrame(out Frame: TEmulatorFrame): Boolean;
    function TakeError: string;
    function TakeAudioError: string;
    function GetConfig: IEmulatorConfig;
    function IsPaused: Boolean;
  end;

implementation

{$R '..\..\cores\cpc\CPC.Firmware.res' '..\..\cores\cpc\CPC.Firmware.rc'}

uses
  System.Diagnostics, System.Hash, System.Math, System.IOUtils,
  System.RegularExpressions, CPC.Disk, Core.CD.Disc, Core.MediaArchive,
  Core.EmbeddedFirmware, Core.SavePaths, Core.PerformanceHints, PCM.Audio,
  Core.Audio.Output;

const
  FirmwareResources: array[TCPCModel] of string = ('R2765351768CBE010', 'R342478B10FA22839', 'R0BF8F010CA014ED8');
  MonitorKeys: array[TCPCMonitor] of string = ('colour', 'green', 'grey');

procedure TCPCConfig.LoadCoreSettings(Ini: TCustomIniFile);
begin
  FModel := CPCParseModel(Ini.ReadString('Hardware', 'Model', ''), TCPCModel.CPC6128);
  FAutoRun := Ini.ReadBool('Hardware', 'AutoRun', True);
  FWriteProtected := Ini.ReadBool('Hardware', 'DiskWriteProtected', False);
  FMonitor := TCPCMonitor.Colour;
  var MonitorKey := Ini.ReadString('Video', 'Monitor', 'colour');
  for var Monitor := Low(TCPCMonitor) to High(TCPCMonitor) do
    if SameText(MonitorKey, MonitorKeys[Monitor]) then
      FMonitor := Monitor;
end;

procedure TCPCConfig.SaveCoreSettings(Ini: TCustomIniFile);
begin
  Ini.WriteString('Hardware', 'Model', CPCModelNames[FModel]);
  Ini.WriteBool('Hardware', 'AutoRun', FAutoRun);
  Ini.WriteBool('Hardware', 'DiskWriteProtected', FWriteProtected);
  Ini.WriteString('Video', 'Monitor', MonitorKeys[FMonitor]);
end;

constructor TCPCCoreAdapter.Create(const Data: TBytes; const Storage: IStorage; const RomName: string; Kind: TCPCMediaKind);
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FWake := TEvent.Create(nil, False, False, '');
  FSnapshots := TSnapshotQueue.Create;
  FDiskCommands := TSnapshotQueue.Create(False);
  FDiscNames := TList<string>.Create;
  FDiscIndex := -1;
  FRomName := RomName;
  {$IFDEF MSWINDOWS}
  FRomName := FRomName.Replace('/', PathDelim);
  {$ENDIF}
  FStorage := Storage;
  FSettings := TCPCConfig.Create(Storage.ConfigFile(CPCPlatformId), Storage);
  FConfig := FSettings;
  FConfig.Load;
  FModel := FSettings.FModel;
  FMonitor := FSettings.FMonitor;
  FAutoRun := FSettings.FAutoRun;
  FWriteProtected := FSettings.FWriteProtected;
  FInputPorts := LoadCoreInputPorts(Storage, CPCPlatformId, FConfig.FileName);
  FMedia.Kind := Kind;
  FMedia.Data := Data;
  case Kind of
    TCPCMediaKind.Boot:
      FModel := CPCParseModel(TEncoding.UTF8.GetString(Data).Trim.TrimLeft([#$FEFF]), FModel);
    TCPCMediaKind.Snapshot:
      if Length(Data) >= $100 then
      begin
        if (Data[$10] >= 2) and (Integer(Data[$6D]) <= Ord(High(TCPCModel))) then
          FModel := TCPCModel(Data[$6D])
        else if Data[$6B] = 128 then
          FModel := TCPCModel.CPC6128;
      end;
    TCPCMediaKind.Disk:
      begin
        TCPCDisk.Create(Data, True).Free;
        FInitialDiskSavePath := DiskSavePath(Data);
        FMountedDiskImage := Data;
        FDiscIndex := FDiscNames.Add(FRomName);
        AddCompanionDisks;
      end;
  end;
  if (FDiscNames.Count = 0) and (FModel <> TCPCModel.CPC464) then
    FDiscNames.Add('');
  FSystemROM := ReadFirmware(CPCFirmwareNames[FModel], FirmwareResources[FModel], $8000);
  FDiskROM := ReadFirmware(CPCDiskFirmware, 'R34CFAAB7F583D9E0', $4000);
  var Hash := THashSHA2.Create;
  var Options: array[0..4] of Byte;
  Options[0] := Ord(Kind);
  Options[1] := Ord(FModel);
  Options[2] := Ord(FAutoRun);
  Options[3] := Ord(FWriteProtected);
  Options[4] := Ord(FMonitor);
  Hash.Update(Options, SizeOf(Options));
  if Data <> nil then
    Hash.Update(Data);
  Hash.Update(FSystemROM);
  Hash.Update(FDiskROM);
  FSnapshotDirectory := Storage.GameSnapshots(CPCPlatformId, RomName, Hash.HashAsString);
  FIdentity := Hash.HashAsBytes;
  ApplyLiveSettings;
end;

function TCPCCoreAdapter.ReadFirmware(const Name, Resource: string; Size: Integer): TBytes;
begin
  var Folder := TPath.Combine(TPath.Combine(FStorage.Root, 'bios'), CPCPlatformId);
  var Location := TPath.Combine(Folder, Name);
  var Firmware: TStream;
  if FStorage.Exists(Location) then
    Firmware := FStorage.OpenRead(Location)
  else
    Firmware := OpenEmbeddedFirmware(HInstance, Resource);
  try
    if Firmware.Size <> Size then
      raise EReadError.Create('Invalid Amstrad CPC firmware size.');
    Result := ReadRomData(Firmware, Size);
  finally
    Firmware.Free;
  end;
end;

procedure TCPCCoreAdapter.AddCompanionDisks;
begin
  var FileName := FStorage.Describe(FRomName).Name;
  var Match := TRegEx.Match(FileName, '\(Disk ([0-9]+) of ([0-9]+)\)', [roIgnoreCase]);
  if not Match.Success then
    Exit;
  var Current := StrToIntDef(Match.Groups[1].Value, 0);
  var Total := StrToIntDef(Match.Groups[2].Value, 0);
  if (Current < 1) or (Current > Total) or (Total > 32) then
    Exit;
  for var Index := 1 to Total do
  begin
    if Index = Current then
      Continue;
    var Start := Match.Index - 1;
    var Name := FileName.Substring(0, Start) + Format('(Disk %d of %d)', [Index, Total]) +
      FileName.Substring(Start + Match.Length);
    try
      var Location := CDSibling(FStorage, FRomName, Name);
      if Location <> '' then
        FDiscNames.Add(Location);
    except
      on E: EReadError do
        Continue;
    end;
  end;
end;

function TCPCCoreAdapter.DiskSavePath(const Data: TBytes): string;
begin
  var Hash := THashSHA2.Create;
  Hash.Update(Data);
  Result := FStorage.GameSave(CPCPlatformId, FRomName, 'dsk-' + Hash.HashAsString);
end;

destructor TCPCCoreAdapter.Destroy;
begin
  Stop;
  FDiscNames.Free;
  FDiskCommands.Free;
  FSnapshots.Free;
  FWake.Free;
  FLock.Free;
  inherited;
end;

constructor TCPCCoreAdapter.TCPCWorker.Create(Owner: TCPCCoreAdapter);
begin
  inherited Create(True);
  FOwner := Owner;
end;

procedure TCPCCoreAdapter.TCPCWorker.Publish(Running: Boolean);
begin
  var Frame: TEmulatorFrame;
  Frame.Width := CPCWidth;
  Frame.Height := CPCHeight;
  Frame.FrameNumber := FMachine.FrameNumber;
  Frame.Pixels := FMachine.Render;
  FOwner.FLock.Acquire;
  try
    Frame.FramesPerSecond := 0;
    if Running then
      Frame.FramesPerSecond := FOutputRate.Sample;
    FOwner.FFrame := Frame;
    FOwner.FAvailable := True;
  finally
    FOwner.FLock.Release;
  end;
end;

function TCPCCoreAdapter.TCPCWorker.NewMachine(const Overlay: TBytes): TCPCMachine;
begin
  Result := TCPCMachine.Create(FOwner.FModel, FOwner.FSystemROM, FOwner.FDiskROM,
    FOwner.FMedia, FOwner.FAutoRun, FOwner.FWriteProtected, Overlay, FOwner.FRomName);
  Result.SetMonitor(FOwner.FMonitor);
end;

function TCPCCoreAdapter.TCPCWorker.ReadDiskOverlay(const Path: string): TBytes;
begin
  Result := nil;
  if (Path = '') or not FOwner.FStorage.Exists(Path) then
    Exit;
  var Input := FOwner.FStorage.OpenRead(Path);
  try
    Result := ReadRomData(Input, CPCMaxDiskSize);
  finally
    Input.Free;
  end;
end;

procedure TCPCCoreAdapter.TCPCWorker.SaveDiskOverlay;
begin
  if (FMachine = nil) or (FDiskSavePath = '') then
    Exit;
  var Data := FMachine.ChangedDiskImage;
  if Data <> nil then
    FOwner.FStorage.WriteBytes(FDiskSavePath, Data);
end;

procedure TCPCCoreAdapter.TCPCWorker.InstallDisk(const Location: string);
begin
  var Data: TBytes := nil;
  var Path := '';
  if Location <> '' then
  begin
    if SameText(Location, FOwner.FRomName) and (FOwner.FMedia.Kind = TCPCMediaKind.Disk) then
      Data := FOwner.FMedia.Data
    else
    begin
      var Input := FOwner.FStorage.OpenRead(Location);
      try
        if IsMediaArchive(FOwner.FStorage.Describe(Location).Name) then
        begin
          var Archive := OpenMediaArchive(Input, FOwner.FStorage.Describe(Location).Name, FOwner.FStorage);
          if Archive <> nil then
            for var Index := 0 to Archive.Count - 1 do
            begin
              var Entry := Archive.Entries[Index];
              if Entry.IsDirectory or not SameText(ExtractFileExt(Entry.Name), '.dsk') or
                (Entry.Size > CPCMaxDiskSize) then
                Continue;
              Archive.Read(Index, Data);
              if CPCDiskHeader(Data) then
                Break;
              Data := nil;
            end;
        end
        else
          Data := ReadRomData(Input, CPCMaxDiskSize);
      finally
        Input.Free;
      end;
    end;
    if not CPCDiskHeader(Data) then
      raise EReadError.Create('Open an Amstrad CPC disk image.');
    Path := FOwner.DiskSavePath(Data);
  end;
  var DiskImage := ReadDiskOverlay(Path);
  if DiskImage = nil then
    DiskImage := Data;
  var Disk := TCPCDisk.Create(DiskImage, FOwner.FWriteProtected);
  FMachine.ReplaceDisk(Disk, Location);
  FDiskLocation := Location;
  FDiskSavePath := Path;
  FDiskImage := Data;
end;

procedure TCPCCoreAdapter.TCPCWorker.SetDiscLocation(const Location: string);
begin
  FOwner.FLock.Acquire;
  try
    FOwner.FMountedDiskImage := FDiskImage;
    FOwner.FDiscIndex := -1;
    if Location <> '' then
    begin
      var Index := 0;
      while (Index < FOwner.FDiscNames.Count) and
        not SameFileName(FOwner.FDiscNames[Index], Location) do
        Inc(Index);
      if Index = FOwner.FDiscNames.Count then
        Index := FOwner.FDiscNames.Add(Location);
      FOwner.FDiscIndex := Index;
    end;
  finally
    FOwner.FLock.Release;
  end;
end;

procedure TCPCCoreAdapter.TCPCWorker.TransferSnapshot(State: TStateArchive; var AchievementProgress: TBytes);
begin
  var Location := FDiskLocation;
  var Count := Length(Location);
  State.Field(Count, SizeOf(Count));
  if (Count < 0) or (Count > 32768) then
    raise EReadError.Create('Invalid Amstrad CPC disk state.');
  if State.Loading then
    SetLength(Location, Count);
  if Count <> 0 then
    State.Field(Location[1], Count * SizeOf(Char));
  if State.Loading then
    InstallDisk(Location);
  FMachine.TransferState(State);
  if not State.Loading then
    AchievementProgress := CaptureAchievementProgress;
  State.OptionalBytes(AchievementProgress, 16 * 1024 * 1024);
end;

procedure TCPCCoreAdapter.TCPCWorker.Snapshot(const Name: string; Loading: Boolean);
begin
  var Path := ResolveSnapshotPath(FOwner.FSnapshotDirectory, Name);
  var AchievementProgress: TBytes;
  var Transfer: TStateTransfer :=
    procedure(State: TStateArchive)
    begin
      TransferSnapshot(State, AchievementProgress);
    end;
  if Loading then
  begin
    FOutputRate.Reset;
    SaveDiskOverlay;
    var Previous := FMachine;
    var PreviousLocation := FDiskLocation;
    var PreviousSavePath := FDiskSavePath;
    var PreviousDiskImage := FDiskImage;
    FMachine := NewMachine;
    try
      LoadCoreSnapshotHash(Path, CPCCoreId, FOwner.FIdentity, Transfer, FOwner.FStorage);
    except
      FMachine.Free;
      FMachine := Previous;
      FDiskLocation := PreviousLocation;
      FDiskSavePath := PreviousSavePath;
      FDiskImage := PreviousDiskImage;
      raise;
    end;
    Previous.Free;
    if not SameFileName(FDiskLocation, PreviousLocation) then
      SetAchievementObserver(nil);
    RestoreAchievementProgress(AchievementProgress);
    SetDiscLocation(FDiskLocation);
  end
  else
  begin
    SaveCoreSnapshotHash(Path, CPCCoreId, FOwner.FIdentity, Transfer, FOwner.FStorage);
    var Pixels := FMachine.Render;
    SaveSnapshotPreview(Path, CPCWidth, CPCHeight, CPCWidth, @Pixels[0], FOwner.FStorage);
  end;
end;

function JoystickBits(const Buttons: TEmulatorButtons): Byte;
begin
  Result := Ord(TEmulatorButton.Up in Buttons) or (Ord(TEmulatorButton.Down in Buttons) shl 1) or
    (Ord(TEmulatorButton.Left in Buttons) shl 2) or (Ord(TEmulatorButton.Right in Buttons) shl 3) or
    (Ord(TEmulatorButton.A in Buttons) shl 4) or (Ord(TEmulatorButton.B in Buttons) shl 5);
end;

procedure TCPCCoreAdapter.TCPCWorker.Execute;
begin
  var Audio: TPCMAudio := nil;
  var Hints: TEmulationPerformanceHints := nil;
  try
    try
      FDiskSavePath := FOwner.FInitialDiskSavePath;
      if FDiskSavePath <> '' then
      begin
        FDiskLocation := FOwner.FRomName;
        FDiskImage := FOwner.FMedia.Data;
      end;
      FMachine := NewMachine(ReadDiskOverlay(FDiskSavePath));
      SetDiscLocation(FDiskLocation);
      var FrameRate := CPCFrameRate;
      Hints := TEmulationPerformanceHints.Create(Round(1000000000 / FrameRate), CPCCoreId);
      var Format: TPCMAudioFormat;
      Format.SampleRate := CPCSampleRate;
      Format.Channels := 2;
      Format.BlockFrames := CPCSampleBufferFrames;
      Format.BlockCount := 4;
      var ReadAchievementMemory: TEmulationAchievementRead :=
        function(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal
        begin
          Result := FMachine.ReadAchievementMemory(Address, Buffer, Count);
        end;
      var Deadline: Double := TStopwatch.GetTimeStamp;
      var AudioFailed := False;
      var WasPaused := False;
      var Samples: TArray<SmallInt>;
      while not Terminated do
      begin
        FOwner.FDiskCommands.Process(
          procedure(const Location: string; Loading: Boolean)
          begin
            var PreviousLocation := FDiskLocation;
            SaveDiskOverlay;
            InstallDisk(Location);
            if not SameFileName(FDiskLocation, PreviousLocation) then
              ResetAchievements;
            SetDiscLocation(Location);
          end);
        var Loaded := False;
        FOwner.FSnapshots.Process(
          procedure(const Name: string; Loading: Boolean)
          begin
            Snapshot(Name, Loading);
            Loaded := Loading;
          end);
        FOwner.FLock.Acquire;
        var Paused, ResetRequested, AudioEnabled: Boolean;
        var Volume: Single;
        var Joy1, Joy2: Byte;
        var Keys := Default(THostKeyboardKeys);
        try
          Paused := FOwner.FPaused;
          ResetRequested := FOwner.FReset;
          FOwner.FReset := False;
          AudioEnabled := FOwner.FAudioEnabled;
          Volume := FOwner.FVolume;
          Joy2 := 0;
          Joy1 := 0;
          if not SameText(FOwner.FInputPorts.Devices[0], 'none') then
            Joy1 := JoystickBits(FOwner.FInput.Buttons);
          if not SameText(FOwner.FInputPorts.Devices[1], 'none') then
            Joy2 := JoystickBits(FOwner.FInput.Buttons2);
          if FOwner.FInputPorts.KeyboardEnabled then
            for var Code := Low(Keys) to High(Keys) do
              Keys[Code] := FOwner.FHostKeys[Code] or FOwner.FScreenKeys[Code] or FOwner.FPressedKeys[Code];
          if not Paused then
            FOwner.FPressedKeys := Default(THostKeyboardKeys);
        finally
          FOwner.FLock.Release;
        end;
        if ResetRequested then
        begin
          FOutputRate.Reset;
          FMachine.Reset;
          ResetAchievements;
        end;
        if ResetRequested or Loaded or (Paused and not WasPaused) then
        begin
          FOutputRate.Reset;
          if Audio <> nil then
            Audio.Clear;
          Deadline := TStopwatch.GetTimeStamp;
        end;
        if not AudioEnabled then
        begin
          FreeAndNil(Audio);
          AudioFailed := False;
        end;
        if Paused then
        begin
          FOutputRate.Reset;
          if ResetRequested or Loaded or not WasPaused then
            Publish(False);
          Hints.Pause;
          WasPaused := True;
          FOwner.FWake.WaitFor(10);
          Deadline := TStopwatch.GetTimeStamp;
          Continue;
        end;

        WasPaused := False;
        Hints.BeginWork;
        FMachine.SetInput(Keys, Joy1, Joy2);
        FMachine.RunFrame(Samples);
        AchievementFrame(ReadAchievementMemory);
        Publish(True);
        if AudioEnabled and not AudioFailed then
        try
          if Audio = nil then
            Audio := CreateGameAudio(Format);
          for var Index := 0 to High(Samples) do
            Samples[Index] := Round(Samples[Index] * Volume);
          Audio.Submit(Samples, Length(Samples) div Format.Channels);
          if Audio.Error <> '' then
            raise EInOutError.Create(Audio.Error);
        except
          on E: Exception do
          begin
            FreeAndNil(Audio);
            AudioFailed := True;
            FOwner.FLock.Acquire;
            try
              FOwner.FAudioError := E.Message;
            finally
              FOwner.FLock.Release;
            end;
          end;
        end;
        Hints.EndWork;
        Deadline := Deadline + TStopwatch.Frequency / FrameRate;
        if TStopwatch.GetTimeStamp - Deadline > TStopwatch.Frequency div 10 then
          Deadline := TStopwatch.GetTimeStamp;
        Hints.WaitUntil(FOwner.FWake, Round(Deadline));
      end;
    except
      on E: Exception do
      begin
        FOwner.FLock.Acquire;
        try
          FOwner.FError := E.Message;
        finally
          FOwner.FLock.Release;
        end;
      end;
    end;
  finally
    Hints.Free;
    Audio.Free;
    try
      SaveDiskOverlay;
    except
      on E: Exception do
      begin
        FOwner.FLock.Acquire;
        try
          FOwner.FError := E.Message;
        finally
          FOwner.FLock.Release;
        end;
      end;
    end;
    FMachine.Free;
  end;
end;

procedure TCPCCoreAdapter.Start;
begin
  if FWorker <> nil then
    Exit;
  FWorker := TCPCWorker.Create(Self);
  FWorker.Start;
end;

procedure TCPCCoreAdapter.Stop;
begin
  if FWorker <> nil then
  begin
    FWorker.Terminate;
    FWake.SetEvent;
    FreeAndNil(FWorker);
  end;
end;

procedure TCPCCoreAdapter.Pause;
begin
  FLock.Acquire;
  try
    FPaused := True;
  finally
    FLock.Release;
  end;
end;

procedure TCPCCoreAdapter.Resume;
begin
  FLock.Acquire;
  try
    FPaused := False;
    FWake.SetEvent;
  finally
    FLock.Release;
  end;
end;

procedure TCPCCoreAdapter.Reset;
begin
  ClearInput;
  FLock.Acquire;
  try
    FPaused := False;
    FReset := True;
    FWake.SetEvent;
  finally
    FLock.Release;
  end;
end;

procedure TCPCCoreAdapter.SetKeyState(Code: UInt32; Pressed: Boolean);
begin
  Code := Code and $FFFF;
  if Code > High(FHostKeys) then
    Exit;
  FLock.Acquire;
  try
    if Pressed and not FHostKeys[Code] then
      FPressedKeys[Code] := True;
    FHostKeys[Code] := Pressed;
  finally
    FLock.Release;
  end;
end;

procedure TCPCCoreAdapter.SetScreenKeys(const Keys: THostKeyboardKeys);
begin
  FLock.Acquire;
  try
    for var Code := Low(Keys) to High(Keys) do
      if Keys[Code] and not FScreenKeys[Code] then
        FPressedKeys[Code] := True;
    FScreenKeys := Keys;
  finally
    FLock.Release;
  end;
end;

procedure TCPCCoreAdapter.ClearInput;
begin
  FLock.Acquire;
  try
    FHostKeys := Default(THostKeyboardKeys);
    FScreenKeys := Default(THostKeyboardKeys);
    FPressedKeys := Default(THostKeyboardKeys);
    FInput := Default(TEmulatorInput);
  finally
    FLock.Release;
  end;
end;

procedure TCPCCoreAdapter.ApplyInputPorts(const Ports: TCoreInputPorts);
begin
  FLock.Acquire;
  try
    if FInputPorts.KeyboardEnabled and not Ports.KeyboardEnabled then
    begin
      FHostKeys := Default(THostKeyboardKeys);
      FScreenKeys := Default(THostKeyboardKeys);
      FPressedKeys := Default(THostKeyboardKeys);
    end;
    FInputPorts := Ports;
  finally
    FLock.Release;
  end;
end;

procedure TCPCCoreAdapter.ApplyLiveSettings;
begin
  FLock.Acquire;
  try
    FAudioEnabled := FConfig.AudioEnabled;
    FVolume := EnsureRange(FConfig.AudioVolume, 0, 1);
  finally
    FLock.Release;
  end;
end;

procedure TCPCCoreAdapter.SetGamepadInput(const Input: TEmulatorInput);
begin
  FLock.Acquire;
  try
    FInput := Input;
  finally
    FLock.Release;
  end;
end;

function TCPCCoreAdapter.GetInputState: TEmulatorInput;
begin
  FLock.Acquire;
  try
    Result := FInput;
  finally
    FLock.Release;
  end;
end;

function TCPCCoreAdapter.TryGetFrame(out Frame: TEmulatorFrame): Boolean;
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

function TCPCCoreAdapter.GetSnapshotDirectory: string;
begin
  Result := FSnapshotDirectory;
end;

procedure TCPCCoreAdapter.SaveSnapshot(const Name: string);
begin
  FSnapshots.Execute(FWorker, Name, False);
end;

procedure TCPCCoreAdapter.LoadSnapshot(const Name: string);
begin
  FSnapshots.Execute(FWorker, Name, True);
end;

function TCPCCoreAdapter.GetConfig: IEmulatorConfig;
begin
  Result := FConfig;
end;

function TCPCCoreAdapter.TakeError: string;
begin
  FLock.Acquire;
  try
    Result := FError;
    FError := '';
  finally
    FLock.Release;
  end;
end;

function TCPCCoreAdapter.TakeAudioError: string;
begin
  FLock.Acquire;
  try
    Result := FAudioError;
    FAudioError := '';
  finally
    FLock.Release;
  end;
end;

function TCPCCoreAdapter.IsPaused: Boolean;
begin
  FLock.Acquire;
  try
    Result := FPaused;
  finally
    FLock.Release;
  end;
end;

function TCPCCoreAdapter.AchievementROM: TBytes;
begin
  FLock.Acquire;
  try
    Result := Copy(FMountedDiskImage);
  finally
    FLock.Release;
  end;
end;

function TCPCCoreAdapter.GetAchievementDiscLocation: string;
begin
  FLock.Acquire;
  try
    if FDiscIndex < 0 then
      Result := ''
    else
      Result := FDiscNames[FDiscIndex];
  finally
    FLock.Release;
  end;
end;

procedure TCPCCoreAdapter.SetAchievementObserver(const Observer: IEmulationAchievementObserver);
begin
  if FWorker <> nil then
    FWorker.SetAchievementObserver(Observer);
end;

function TCPCCoreAdapter.GetDiscCount: Integer;
begin
  FLock.Acquire;
  try
    Result := FDiscNames.Count;
  finally
    FLock.Release;
  end;
end;

function TCPCCoreAdapter.GetDiscName(Index: Integer): string;
begin
  FLock.Acquire;
  try
    var Location := FDiscNames[Index];
    if Location = '' then
      Result := 'Drive A (empty)'
    else
      Result := FStorage.Describe(Location).Name;
  finally
    FLock.Release;
  end;
end;

function TCPCCoreAdapter.GetDiscIndex: Integer;
begin
  FLock.Acquire;
  try
    Result := FDiscIndex;
  finally
    FLock.Release;
  end;
end;

procedure TCPCCoreAdapter.ChangeDisc(Index: Integer);
begin
  var Location: string;
  FLock.Acquire;
  try
    Location := FDiscNames[Index];
  finally
    FLock.Release;
  end;
  FDiskCommands.Execute(FWorker, Location, False);
end;

procedure TCPCCoreAdapter.OpenDisc(const Location: string);
begin
  {$IFDEF MSWINDOWS}
  FDiskCommands.Execute(FWorker, Location.Replace('/', PathDelim), False);
  {$ELSE}
  FDiskCommands.Execute(FWorker, Location, False);
  {$ENDIF}
end;

procedure TCPCCoreAdapter.EjectDisc;
begin
  FDiskCommands.Execute(FWorker, '', False);
end;

function TCPCCoreAdapter.GetSystemId: string;
begin
  Result := CPCPlatformId;
end;

function TCPCCoreAdapter.GetName: string;
begin
  Result := CPCModelNames[FModel];
end;

function TCPCCoreAdapter.GetHasKeyboard: Boolean;
begin
  FLock.Acquire;
  try
    Result := FInputPorts.KeyboardEnabled;
  finally
    FLock.Release;
  end;
end;

function TCPCCoreAdapter.GetSupportsSnapshots: Boolean;
begin
  Result := True;
end;

function TCPCCoreAdapter.GetHasCoinAcceptor: Boolean;
begin
  Result := False;
end;

procedure TCPCCoreAdapter.InsertCoin1;
begin
end;

procedure TCPCCoreAdapter.InsertCoin2;
begin
end;

end.

