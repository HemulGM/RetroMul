unit Core.Platforms.C64.Adapter;

interface

uses
  System.Classes, System.SysUtils, System.IniFiles, System.SyncObjs,
  Core.Storage, Core.Emulation, Core.InputConfig, Core.Input.Keyboard,
  Core.Snapshots, C64.Media, C64.Machine, HW.Sound.SID;

const
  C64PlatformId = 'c64';
  C64CoreId = 'C64';

type
  TC64Config = class(TEmulatorConfigBase)
  private
    FNTSC, FAutoRun, FOpenROMs, FDrive1541, FWriteProtected: Boolean;
    FSIDModel: TSIDModel;
  protected
    procedure LoadCoreSettings(Ini: TCustomIniFile); override;
    procedure SaveCoreSettings(Ini: TCustomIniFile); override;
  end;

  TC64CoreAdapter = class(TInterfacedObject, IEmulationCore, IEmulationKeyboard, IEmulationInputPorts, IEmulationLiveSettings, IEmulationSnapshotLocation, IEmulationAudioDiagnostics)
  private
    type
      TC64Worker = class(TThread)
      private
        FOwner: TC64CoreAdapter;
        FMachine: TC64Machine;
        FOutputRate: TEmulationFrameRate;
        procedure Publish(Running: Boolean);
        function NewMachine(const Overlay: TBytes = nil): TC64Machine;
        function ReadDiskOverlay: TBytes;
        procedure SaveDiskOverlay;
        procedure Snapshot(const Name: string; Loading: Boolean);
      protected
        procedure Execute; override;
      public
        constructor Create(Owner: TC64CoreAdapter);
      end;
  private
    FWorker: TC64Worker;
    FLock: TCriticalSection;
    FWake: TEvent;
    FSnapshots: TSnapshotQueue;
    FHostKeys, FScreenKeys, FPressedKeys: THostKeyboardKeys;
    FInput: TEmulatorInput;
    FInputPorts: TCoreInputPorts;
    FStorage: IStorage;
    FConfig: IEmulatorConfig;
    FSettings: TC64Config;
    FFirmware: TC64Firmware;
    FDriveROM: TBytes;
    FDiskSavePath: string;
    FWriteProtected: Boolean;
    FMedia: TC64Media;
    FNTSC, FAutoRun: Boolean;
    FSIDModel: TSIDModel;
    FIdentity: TBytes;
    FSnapshotDirectory, FError, FAudioError: string;
    FPaused, FReset, FAvailable, FAudioEnabled: Boolean;
    FVolume: Single;
    FFrame: TEmulatorFrame;
    procedure LoadFirmware(OpenROMs: Boolean);
  public
    constructor Create(const Data: TBytes; const Storage: IStorage; const RomName: string; Kind: TC64MediaKind);
    destructor Destroy; override;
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

{$R '..\..\cores\c64\C64.Firmware.res' '..\..\cores\c64\C64.Firmware.rc'}

uses
  System.UITypes, System.Diagnostics, System.Hash, System.Math, System.StrUtils,
  System.IOUtils, C64.Drive1541, C64.Disk1541, Core.EmbeddedFirmware,
  Core.SavePaths, Core.PerformanceHints, PCM.Audio, Core.Audio.Output;

const
  Drive1541Resource = 'RE89D20E067FBE72D';
  OpenROMResources: array[0..2] of string =
    ('RF6FC3D7D62F06E68', 'REABA3AD10DF22D9F', 'R9B278BF87FCAB203');
  CommodoreROMResources: array[0..2] of string =
    ('R812793940A2605EC', 'R4063E85FD5BC1A4C', 'R64A4A12D8348FBB2');

procedure TC64Config.LoadCoreSettings(Ini: TCustomIniFile);
begin
  FNTSC := SameText(Ini.ReadString('Hardware', 'Region', 'PAL'), 'NTSC');
  FSIDModel := TSIDModel.MOS6581;
  if Ini.ReadString('Hardware', 'SID', '6581') = '8580' then
    FSIDModel := TSIDModel.MOS8580;
  FOpenROMs := SameText(Ini.ReadString('Hardware', 'Firmware', 'commodore'), 'openroms');
  FAutoRun := Ini.ReadBool('Hardware', 'AutoRun', True);
  FDrive1541 := not SameText(Ini.ReadString('Hardware', 'DiskMode', '1541'), 'kernal');
  FWriteProtected := Ini.ReadBool('Hardware', 'DiskWriteProtected', False);
end;

procedure TC64Config.SaveCoreSettings(Ini: TCustomIniFile);
begin
  Ini.WriteString('Hardware', 'Region', IfThen(FNTSC, 'NTSC', 'PAL'));
  Ini.WriteString('Hardware', 'SID', IfThen(FSIDModel = TSIDModel.MOS8580, '8580', '6581'));
  Ini.WriteBool('Hardware', 'AutoRun', FAutoRun);
  Ini.WriteString('Hardware', 'Firmware', IfThen(FOpenROMs, 'openroms', 'commodore'));
  Ini.WriteString('Hardware', 'DiskMode', IfThen(FDrive1541, '1541', 'kernal'));
  Ini.WriteBool('Hardware', 'DiskWriteProtected', FWriteProtected);
end;

constructor TC64CoreAdapter.Create(const Data: TBytes; const Storage: IStorage; const RomName: string; Kind: TC64MediaKind);
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FWake := TEvent.Create(nil, False, False, '');
  FSnapshots := TSnapshotQueue.Create;
  FStorage := Storage;
  FSettings := TC64Config.Create(Storage.ConfigFile(C64PlatformId), Storage);
  FSettings.FAutoRun := True;
  FSettings.FDrive1541 := True;
  FConfig := FSettings;
  FConfig.Load;
  FNTSC := FSettings.FNTSC;
  FAutoRun := FSettings.FAutoRun;
  FSIDModel := FSettings.FSIDModel;
  FInputPorts := LoadCoreInputPorts(Storage, C64PlatformId, FConfig.FileName);
  var PhysicalDrive := (Kind = TC64MediaKind.DiskGCR) or
    (FSettings.FDrive1541 and (Kind in [TC64MediaKind.Boot, TC64MediaKind.Disk]));
  FWriteProtected := FSettings.FWriteProtected;
  FMedia := TC64Media.Create(Kind, Data, PhysicalDrive);
  if Kind = TC64MediaKind.DiskGCR then
    TDisk1541.Create(Data, True).Free;
  if PhysicalDrive then
  begin
    var Location := TPath.Combine(TPath.Combine(TPath.Combine(FStorage.Root, 'bios'), C64PlatformId),
      Drive1541FirmwareName);
    var Firmware: TStream;
    if FStorage.Exists(Location) then
      Firmware := FStorage.OpenRead(Location)
    else
      Firmware := OpenEmbeddedFirmware(HInstance, Drive1541Resource);
    try
      if Firmware.Size <> Drive1541FirmwareSize then
        raise EReadError.Create('Invalid 1541 firmware size.');
      FDriveROM := ReadRomData(Firmware, Drive1541FirmwareSize);
    finally
      Firmware.Free;
    end;
    if FMedia.DiskImage <> nil then
    begin
      var DiskHash := THashSHA2.Create;
      DiskHash.Update(Data);
      FDiskSavePath := Storage.GameSave(C64PlatformId, RomName, '1541-' + DiskHash.HashAsString);
    end;
  end;
  var Hash := THashSHA2.Create;
  var Header: array[0..3] of Byte;
  Header[0] := Ord(Kind);
  Header[1] := Ord(FNTSC);
  Header[2] := Ord(FSIDModel);
  Header[3] := Ord(FAutoRun);
  Hash.Update(Header, SizeOf(Header));
  Hash.Update(Data);
  LoadFirmware(FSettings.FOpenROMs);
  for var Index := Low(FFirmware) to High(FFirmware) do
    Hash.Update(FFirmware[Index]);
  if PhysicalDrive then
    Hash.Update(FDriveROM);
  FSnapshotDirectory := Storage.GameSnapshots(C64PlatformId, RomName, Hash.HashAsString);
  FIdentity := Hash.HashAsBytes;
  ApplyLiveSettings;
end;

procedure TC64CoreAdapter.LoadFirmware(OpenROMs: Boolean);
begin
  var Folder := TPath.Combine(TPath.Combine(FStorage.Root, 'bios'), C64PlatformId);
  var Locations: array[0..2] of string;
  var ExternalCount := 0;
  for var Index := Low(Locations) to High(Locations) do
  begin
    var Name := C64CommodoreROMNames[Index];
    if OpenROMs then
      Name := C64OpenROMNames[Index];
    Locations[Index] := TPath.Combine(Folder, Name);
    if FStorage.Exists(Locations[Index]) then
      Inc(ExternalCount);
  end;
  if (ExternalCount <> 0) and (ExternalCount <> Length(Locations)) then
    raise EReadError.Create('Incomplete C64 firmware set.');
  for var Index := Low(FFirmware) to High(FFirmware) do
  begin
    var Firmware: TStream;
    if ExternalCount = 0 then
    begin
      var Resource := CommodoreROMResources[Index];
      if OpenROMs then
        Resource := OpenROMResources[Index];
      Firmware := OpenEmbeddedFirmware(HInstance, Resource);
    end
    else
      Firmware := FStorage.OpenRead(Locations[Index]);
    try
      if Firmware.Size <> C64FirmwareSizes[Index] then
        raise EReadError.Create('Invalid C64 firmware size.');
      FFirmware[Index] := ReadRomData(Firmware, C64FirmwareSizes[Index]);
    finally
      Firmware.Free;
    end;
  end;
end;

destructor TC64CoreAdapter.Destroy;
begin
  Stop;
  FMedia.Free;
  FSnapshots.Free;
  FWake.Free;
  FLock.Free;
  inherited;
end;

constructor TC64CoreAdapter.TC64Worker.Create(Owner: TC64CoreAdapter);
begin
  inherited Create(True);
  FOwner := Owner;
end;

procedure TC64CoreAdapter.TC64Worker.Publish(Running: Boolean);
begin
  var Frame: TEmulatorFrame;
  Frame.Width := C64Width;
  Frame.Height := FMachine.Height;
  Frame.FrameNumber := FMachine.FrameNumber;
  Frame.Pixels := FMachine.Pixels;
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

function TC64CoreAdapter.TC64Worker.NewMachine(const Overlay: TBytes): TC64Machine;
begin
  Result := TC64Machine.Create(FOwner.FFirmware, FOwner.FMedia, FOwner.FNTSC,
    FOwner.FSIDModel, FOwner.FAutoRun, FOwner.FDriveROM, Overlay, FOwner.FWriteProtected);
end;

function TC64CoreAdapter.TC64Worker.ReadDiskOverlay: TBytes;
begin
  Result := nil;
  if (FOwner.FDiskSavePath = '') or not FOwner.FStorage.Exists(FOwner.FDiskSavePath) then
    Exit;
  var Input := FOwner.FStorage.OpenRead(FOwner.FDiskSavePath);
  try
    Result := ReadRomData(Input, Disk1541MaxImage);
  finally
    Input.Free;
  end;
end;

procedure TC64CoreAdapter.TC64Worker.SaveDiskOverlay;
begin
  if (FMachine = nil) or (FOwner.FDiskSavePath = '') then
    Exit;
  var Data := FMachine.ChangedDiskImage;
  if Data <> nil then
    FOwner.FStorage.WriteBytes(FOwner.FDiskSavePath, Data);
end;

procedure TC64CoreAdapter.TC64Worker.Snapshot(const Name: string; Loading: Boolean);
begin
  var Path := ResolveSnapshotPath(FOwner.FSnapshotDirectory, Name);
  var Transfer: TStateTransfer :=
    procedure(State: TStateArchive)
    begin
      FMachine.TransferState(State);
    end;
  if Loading then
  begin
    FOutputRate.Reset;
    var Previous := FMachine;
    FMachine := NewMachine;
    try
      LoadCoreSnapshotHash(Path, C64CoreId, FOwner.FIdentity, Transfer, FOwner.FStorage);
    except
      FMachine.Free;
      FMachine := Previous;
      raise;
    end;
    Previous.Free;
  end
  else
  begin
    SaveCoreSnapshotHash(Path, C64CoreId, FOwner.FIdentity, Transfer, FOwner.FStorage);
    var Pixels := FMachine.Pixels;
    SaveSnapshotPreview(Path, C64Width, FMachine.Height, C64Width, @Pixels[0], FOwner.FStorage);
  end;
end;

function JoystickBits(const Buttons: TEmulatorButtons): Byte;
begin
  Result := Ord(TEmulatorButton.Up in Buttons) or (Ord(TEmulatorButton.Down in Buttons) shl 1) or
    (Ord(TEmulatorButton.Left in Buttons) shl 2) or (Ord(TEmulatorButton.Right in Buttons) shl 3) or
    (Ord(TEmulatorButton.A in Buttons) shl 4);
end;

procedure TC64CoreAdapter.TC64Worker.Execute;
begin
  var Audio: TPCMAudio := nil;
  var Hints: TEmulationPerformanceHints := nil;
  try
    try
      FMachine := NewMachine(ReadDiskOverlay);
      var FrameRate := FMachine.FrameRate;
      Hints := TEmulationPerformanceHints.Create(Round(1000000000 / FrameRate), C64CoreId);
      var Format: TPCMAudioFormat;
      Format.SampleRate := C64SampleRate;
      Format.Channels := 1;
      Format.BlockFrames := 2048;
      Format.BlockCount := 4;
      var Deadline: Double := TStopwatch.GetTimeStamp;
      var AudioFailed := False;
      var WasPaused := False;
      var Samples: TArray<SmallInt>;
      while not Terminated do
      begin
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
            Joy2 := JoystickBits(FOwner.FInput.Buttons);
          if not SameText(FOwner.FInputPorts.Devices[1], 'none') then
            Joy1 := JoystickBits(FOwner.FInput.Buttons2);
          if FOwner.FInputPorts.KeyboardEnabled then
            for var Code := Low(Keys) to High(Keys) do
              Keys[Code] := FOwner.FHostKeys[Code] or FOwner.FScreenKeys[Code] or FOwner.FPressedKeys[Code];
          if not Paused then
            FOwner.FPressedKeys := Default(THostKeyboardKeys);
        finally
          FOwner.FLock.Release;
        end;
        if ResetRequested then
          FMachine.Reset;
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
        Publish(True);
        if AudioEnabled and not AudioFailed then
        try
          if Audio = nil then
            Audio := CreateGameAudio(Format);
          for var Index := 0 to High(Samples) do
            Samples[Index] := Round(Samples[Index] * Volume);
          Audio.Submit(Samples, Length(Samples));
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

procedure TC64CoreAdapter.Start;
begin
  if FWorker <> nil then
    Exit;
  FWorker := TC64Worker.Create(Self);
  FWorker.Start;
end;

procedure TC64CoreAdapter.Stop;
begin
  if FWorker <> nil then
  begin
    FWorker.Terminate;
    FWake.SetEvent;
    FreeAndNil(FWorker);
  end;
end;

procedure TC64CoreAdapter.Pause;
begin
  FLock.Acquire;
  try
    FPaused := True;
  finally
    FLock.Release;
  end;
end;

procedure TC64CoreAdapter.Resume;
begin
  FLock.Acquire;
  try
    FPaused := False;
    FWake.SetEvent;
  finally
    FLock.Release;
  end;
end;

procedure TC64CoreAdapter.Reset;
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

procedure TC64CoreAdapter.SetKeyState(Code: UInt32; Pressed: Boolean);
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

procedure TC64CoreAdapter.SetScreenKeys(const Keys: THostKeyboardKeys);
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

procedure TC64CoreAdapter.ClearInput;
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

procedure TC64CoreAdapter.ApplyInputPorts(const Ports: TCoreInputPorts);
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

procedure TC64CoreAdapter.ApplyLiveSettings;
begin
  FLock.Acquire;
  try
    FAudioEnabled := FConfig.AudioEnabled;
    FVolume := EnsureRange(FConfig.AudioVolume, 0, 1);
  finally
    FLock.Release;
  end;
end;

procedure TC64CoreAdapter.SetGamepadInput(const Input: TEmulatorInput);
begin
  FLock.Acquire;
  try
    FInput := Input;
  finally
    FLock.Release;
  end;
end;

function TC64CoreAdapter.GetInputState: TEmulatorInput;
begin
  FLock.Acquire;
  try
    Result := FInput;
  finally
    FLock.Release;
  end;
end;

function TC64CoreAdapter.TryGetFrame(out Frame: TEmulatorFrame): Boolean;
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

function TC64CoreAdapter.GetSnapshotDirectory: string;
begin
  Result := FSnapshotDirectory;
end;

procedure TC64CoreAdapter.SaveSnapshot(const Name: string);
begin
  FSnapshots.Execute(FWorker, Name, False);
end;

procedure TC64CoreAdapter.LoadSnapshot(const Name: string);
begin
  FSnapshots.Execute(FWorker, Name, True);
end;

function TC64CoreAdapter.GetConfig: IEmulatorConfig;
begin
  Result := FConfig;
end;

function TC64CoreAdapter.TakeError: string;
begin
  FLock.Acquire;
  try
    Result := FError;
    FError := '';
  finally
    FLock.Release;
  end;
end;

function TC64CoreAdapter.TakeAudioError: string;
begin
  FLock.Acquire;
  try
    Result := FAudioError;
    FAudioError := '';
  finally
    FLock.Release;
  end;
end;

function TC64CoreAdapter.IsPaused: Boolean;
begin
  FLock.Acquire;
  try
    Result := FPaused;
  finally
    FLock.Release;
  end;
end;

function TC64CoreAdapter.GetSystemId: string;
begin
  Result := C64PlatformId;
end;

function TC64CoreAdapter.GetName: string;
begin
  Result := 'Commodore 64';
end;

function TC64CoreAdapter.GetHasKeyboard: Boolean;
begin
  FLock.Acquire;
  try
    Result := FInputPorts.KeyboardEnabled;
  finally
    FLock.Release;
  end;
end;

function TC64CoreAdapter.GetSupportsSnapshots: Boolean;
begin
  Result := True;
end;

function TC64CoreAdapter.GetHasCoinAcceptor: Boolean;
begin
  Result := False;
end;

procedure TC64CoreAdapter.InsertCoin1;
begin
end;

procedure TC64CoreAdapter.InsertCoin2;
begin
end;

end.

