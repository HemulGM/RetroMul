unit Core.Platforms.AtariST.Adapter;

interface

uses
  System.Classes, System.SysUtils, System.IniFiles, System.SyncObjs,
  Core.Emulation, Core.Storage, Core.InputConfig, Core.Input.Keyboard,
  Core.Archive.Container, ST.Disk, ST.Machine, ST.Firmware;

const
  STSystemId = 'atarist';
  STCoreId = 'ATARIST';
  STDiskLimit = 8 * 1024 * 1024;

type
  TSTConfig = class(TEmulatorConfigBase)
  public
    Enhanced, MonoMonitor: Boolean;
    AutoFirmware: Boolean;
    FirmwareProfile: TSTFirmwareProfile;
    FirmwareFile: string;
    ProtectRaw, WritableIPF: Boolean;
    RamKiB: Integer;
  protected
    procedure LoadCoreSettings(Ini: TCustomIniFile); override;
  end;

  TSTAdapter = class(TInterfacedObject, IEmulationCore, IEmulationKeyboard, IEmulationMouseInput, IEmulationDiscControl, IEmulationLiveSettings, IEmulationInputPorts, IEmulationAudioDiagnostics, IEmulationSnapshotLocation)
  private
    FStorage: IStorage;
    FConfig: IEmulatorConfig;
    FMachine: TSTMachine;
    FDisk: TSTDisk;
    FNames: TStringList;
    FArchive: IArchiveContainer;
    FInitialData, FDiskData, FFirmware: TBytes;
    FDiskName, FSnapshotDirectory: string;
    FEnhanced, FMonoMonitor: Boolean;
    FRamKiB: Integer;
    FIndex: Integer;
    FSavePath: string;
    FProtectRaw, FWritableIPF: Boolean;
    FLock: TCriticalSection;
    FWake: TEvent;
    FWorker: TThread;
    FInput: TEmulatorInput;
    FPorts: TCoreInputPorts;
    FHostKeys, FScreenKeys: THostKeyboardKeys;
    FFrame: TEmulatorFrame;
    FPaused, FFresh, FAudioEnabled: Boolean;
    FVolume: Single;
    FError, FAudioError: string;
    procedure Run;
    procedure Snapshot(const Name: string; Loading: Boolean);
    function ReadDisc(Index: Integer; out Data: TBytes): Boolean;
    procedure MountImage(const Data: TBytes; const Name: string; Index: Integer);
    procedure ReplaceDisk(NewDisk: TSTDisk; Index: Integer; const SavePath, DiskName: string; const Data: TBytes);
    procedure KeyChange(Code: Byte; Pressed: Boolean);
  public
    constructor Create(const Data: TBytes; const Name: string; const Storage: IStorage; const Archive: IArchiveContainer);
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
    procedure SetGamepadInput(const Input: TEmulatorInput);
    function GetInputState: TEmulatorInput;
    procedure SetKeyState(Code: UInt32; Pressed: Boolean);
    procedure SetScreenKeys(const Keys: THostKeyboardKeys);
    function GetHasKeyboard: Boolean;
    procedure SendMouseDelta(DX, DY: Integer; Buttons: Byte);
    procedure ApplyLiveSettings;
    procedure ApplyInputPorts(const Ports: TCoreInputPorts);
    procedure SaveSnapshot(const Name: string);
    procedure LoadSnapshot(const Name: string);
    function TryGetFrame(out Frame: TEmulatorFrame): Boolean;
    function TakeError: string;
    function TakeAudioError: string;
    function GetConfig: IEmulatorConfig;
    function IsPaused: Boolean;
    function GetDiscCount: Integer;
    function GetDiscName(Index: Integer): string;
    function GetDiscIndex: Integer;
    procedure ChangeDisc(Index: Integer);
    procedure OpenDisc(const Location: string);
    procedure EjectDisc;
  end;

implementation

uses
  System.Diagnostics, System.UITypes, System.Math, System.StrUtils, PCM.Audio,
  Core.Audio.Output, Core.PerformanceHints, Core.Snapshots, Core.MediaArchive,
  Core.SavePaths, System.Hash;

procedure TSTConfig.LoadCoreSettings(Ini: TCustomIniFile);
begin
  Enhanced := SameText(Ini.ReadString('Hardware', 'Model', 'ST'), 'STE');
  var Profile := Ini.ReadString('Firmware', 'SizeKiB', 'auto');
  AutoFirmware := SameText(Profile, 'auto');
  if Profile = '256' then
    FirmwareProfile := US256
  else if Profile = '192' then
    FirmwareProfile := US192
  else if Profile = 'pal192' then
    FirmwareProfile := UK192
  else if Profile = 'pal096' then
    FirmwareProfile := UK192Legacy
  else if Profile = 'tos102uk' then
    FirmwareProfile := Atari102UK
  else if Profile = 'tos104uk' then
    FirmwareProfile := Atari104UK
  else
    FirmwareProfile := UK256;
  MonoMonitor := Ini.ReadBool('Hardware', 'Monochrome', False);
  WritableIPF := Ini.ReadBool('Hardware', 'WritableIPF', False);
  ProtectRaw := Ini.ReadBool('Hardware', 'ReadOnly', False);
  FirmwareFile := Ini.ReadString('Firmware', 'TOS', '').Trim;
  RamKiB := Ini.ReadInteger('Hardware', 'RamKiB', 1024);
  if (RamKiB <> 512) and (RamKiB <> 1024) and (RamKiB <> 2048) and (RamKiB <> 4096) then
    RamKiB := 1024;
end;

constructor TSTAdapter.Create(const Data: TBytes; const Name: string; const Storage: IStorage; const Archive: IArchiveContainer);
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FWake := TEvent.Create(nil, False, False, '');
  FNames := TStringList.Create;
  FStorage := Storage;
  FArchive := Archive;
  FInitialData := Data;
  FSnapshotDirectory := Storage.GameSnapshots(STSystemId, Name, SnapshotIdentity(Data));
  FNames.Add(Name);
  if Archive <> nil then
    for var Entry in Archive.Names do
      if not SameText(Entry, Name) and MatchText(ExtractFileExt(Entry), ['.ipf', '.st', '.msa']) then
        FNames.Add(Entry);
  var Config := TSTConfig.Create(Storage.ConfigFile(STSystemId), Storage);
  Config.RamKiB := 1024;
  Config.AutoFirmware := True;
  Config.FirmwareProfile := UK256;
  FConfig := Config;
  FConfig.Load;
  FPorts := LoadCoreInputPorts(Storage, STSystemId, FConfig.FileName);
  FProtectRaw := Config.ProtectRaw;
  FWritableIPF := Config.WritableIPF;
  MountImage(Data, Name, 0);
  var ROM: TBytes;
  if Config.AutoFirmware and (Config.FirmwareFile = '') then
    ROM := STFirmware(STBootProfile(FDisk))
  else if Config.FirmwareFile = '' then
    ROM := STFirmware(Config.FirmwareProfile)
  else
  begin
    var Image := Storage.OpenRead(Config.FirmwareFile);
    try
      ROM := ReadRomData(Image, $40000);
    finally
      Image.Free;
    end;
  end;
  FFirmware := ROM;
  FRamKiB := Config.RamKiB;
  FEnhanced := Config.Enhanced;
  FMonoMonitor := Config.MonoMonitor;
  FMachine := TSTMachine.Create(FFirmware, FRamKiB, FEnhanced, FMonoMonitor);
  FMachine.Mount(FDisk);
  ApplyLiveSettings;
end;

destructor TSTAdapter.Destroy;
begin
  Stop;
  FMachine.Free;
  FDisk.Free;
  FNames.Free;
  FWake.Free;
  FLock.Free;
  inherited;
end;

procedure TSTAdapter.Run;
var
  Audio: TPCMAudio;
  Frame: TEmulatorFrame;
  Samples: TArray<SmallInt>;
  Rate: TEmulationFrameRate;
begin
  Rate.Reset;
  Audio := nil;
  var Hints := TEmulationPerformanceHints.Create(20000000, STCoreId);
  var Deadline := Double(TStopwatch.GetTimeStamp);
  var Format: TPCMAudioFormat;
  Format.SampleRate := 44100;
  Format.Channels := 2;
  Format.BlockFrames := 882;
  Format.BlockCount := 4;
  var AudioFailed := False;
  try
    try
      while not TThread.CheckTerminated do
      begin
        var Paused, Enabled: Boolean;
        var Volume: Single;
        var FrameRate := 50.0;
        FLock.Acquire;
        try
          Paused := FPaused;
          Enabled := FAudioEnabled;
          Volume := FVolume;
          if not Paused then
          begin
            Frame.Pixels := nil;
            FMachine.RunFrame(Frame.Pixels, Frame.Width, Frame.Height, Samples);
            if FMachine.CPU.Halted <> 0 then
              raise EInvalidOp.Create('Atari ST CPU halted');
            FrameRate := FMachine.FrameRate;
            Frame.FrameNumber := FMachine.FrameNumber;
            Frame.FramesPerSecond := Rate.Sample;
            FFrame := Frame;
            FFresh := True;
          end;
        finally
          FLock.Release;
        end;
        if Paused or not Enabled then
        begin
          FreeAndNil(Audio);
          AudioFailed := False;
        end;
        if Paused then
        begin
          Rate.Reset;
          FWake.WaitFor(20);
          Deadline := TStopwatch.GetTimeStamp;
          Continue;
        end;
        if Enabled and not AudioFailed then
        try
          if Audio = nil then
            Audio := CreateGameAudio(Format);
          for var I := 0 to High(Samples) do
            Samples[I] := Round(Samples[I] * Volume);
          Audio.Submit(Samples, Length(Samples) div Format.Channels);
          if Audio.Error <> '' then
            raise EInOutError.Create(Audio.Error);
        except
          on E: Exception do
          begin
            FreeAndNil(Audio);
            AudioFailed := True;
            FLock.Acquire;
            try
              FAudioError := E.Message;
            finally
              FLock.Release;
            end;
          end;
        end;
        Deadline := Deadline + TStopwatch.Frequency / FrameRate;
        if TStopwatch.GetTimeStamp - Deadline > TStopwatch.Frequency / 10 then
          Deadline := TStopwatch.GetTimeStamp;
        Hints.WaitUntil(FWake, Round(Deadline));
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
    Audio.Free;
    Hints.Free;
  end;
end;

procedure TSTAdapter.Start;
begin
  if FWorker <> nil then
    Exit;
  FWorker := TThread.CreateAnonymousThread(
    procedure
    begin
      Run;
    end);
  FWorker.FreeOnTerminate := False;
  FWorker.Start;
end;

procedure TSTAdapter.Stop;
begin
  if FWorker = nil then
    Exit;
  FWorker.Terminate;
  FWake.SetEvent;
  FreeAndNil(FWorker);
  if (FDisk <> nil) and FDisk.Dirty and (FSavePath <> '') then
  try
    FStorage.WriteBytes(FSavePath, FDisk.SavedImage);
  except
    on E: Exception do
      FError := E.Message;
  end;
end;

function TSTAdapter.GetSystemId: string;
begin
  Result := STSystemId;
end;

function TSTAdapter.GetName: string;
begin
  Result := 'Atari ST / STE';
end;

function TSTAdapter.GetConfig: IEmulatorConfig;
begin
  Result := FConfig;
end;

function TSTAdapter.GetSupportsSnapshots: Boolean;
begin
  Result := True;
end;

function TSTAdapter.GetHasCoinAcceptor: Boolean;
begin
  Result := False;
end;

procedure TSTAdapter.InsertCoin1;
begin
end;

procedure TSTAdapter.InsertCoin2;
begin
end;

function TSTAdapter.GetSnapshotDirectory: string;
begin
  Result := FSnapshotDirectory;
end;

procedure TSTAdapter.SaveSnapshot(const Name: string);
begin
  Snapshot(Name, False);
end;

procedure TSTAdapter.LoadSnapshot(const Name: string);
begin
  Snapshot(Name, True);
end;

procedure CheckImage(State: TStateArchive; const Data: TBytes);
begin
  var Hash := THashSHA2.Create;
  Hash.Update(Data);
  var Expected := Hash.HashAsBytes;
  var Digest := Copy(Expected);
  State.Field(Digest[0], Length(Digest));
  if not CompareMem(@Expected[0], @Digest[0], Length(Expected)) then
    raise EReadError.Create('Atari ST firmware or disk mismatch');
end;

procedure TSTAdapter.Snapshot(const Name: string; Loading: Boolean);
var
  NewMachine: TSTMachine;
  NewDisk: TSTDisk;
  DiskData: TBytes;
  DiskName, SavePath: string;
  Index: Integer;
  Frame: TEmulatorFrame;
  Keys: THostKeyboardKeys;
  Transfer: TStateTransfer;
begin
  var Path := ResolveSnapshotPath(FSnapshotDirectory, Name);
  NewMachine := nil;
  NewDisk := nil;
  FLock.Acquire;
  try
    if not Loading and (Length(FFrame.Pixels) = 0) then
      raise EInvalidOp.Create('Atari ST has not rendered a frame yet');
    Transfer :=
      procedure(State: TStateArchive)
      begin
        // LoadCoreSnapshot also calls this for rollback. Only the detached
        // machine is modified until the complete payload has been accepted.
        var Machine := FMachine;
        if State.Loading then
        begin
          FreeAndNil(NewMachine);
          FreeAndNil(NewDisk);
          NewMachine := TSTMachine.Create(FFirmware, FRamKiB, FEnhanced, FMonoMonitor);
          Machine := NewMachine;
        end;
        var Options := Byte(Ord(FEnhanced) or (Ord(FMonoMonitor) shl 1));
        var Expected := Options;
        State.Field(Options, SizeOf(Options));
        if Options <> Expected then
          raise EReadError.Create('Atari ST model or monitor mismatch');
        CheckImage(State, FFirmware);

        Index := FIndex;
        State.Field(Index, SizeOf(Index));
        if (Index < -1) or (Index >= FNames.Count) then
          raise EReadError.Create('Atari ST snapshot disk unavailable');
        DiskData := nil;
        DiskName := '';
        SavePath := '';
        if Index >= 0 then
        begin
          if Index = FIndex then
          begin
            DiskData := FDiskData;
            DiskName := FDiskName;
          end
          else
          begin
            // Never open a host path supplied by a snapshot.
            if not ReadDisc(Index, DiskData) then
              raise EReadError.Create('Mount the external Atari ST disk before loading');
            DiskName := FNames[Index];
          end;
          CheckImage(State, DiskData);
          var Image: TBytes;
          var Disk := FDisk;
          if State.Loading then
          begin
            NewDisk := TSTDisk.Create(DiskData, ExtractFileExt(DiskName));
            Disk := NewDisk;
            if not Disk.WriteProtected or FWritableIPF then
            begin
              SavePath := FStorage.GameSave(STSystemId, DiskName, SnapshotIdentity(DiskData));
              Disk.WriteProtected := FProtectRaw;
            end;
          end
          else if FSavePath <> '' then
            Image := Disk.SavedImage;
          var ProtectedDisk := Disk.WriteProtected;
          State.Field(ProtectedDisk, SizeOf(ProtectedDisk));
          var Size := Integer(Length(Image));
          State.Field(Size, SizeOf(Size));
          if State.Loading then
          begin
            if (Size < 0) or (Size > STDiskLimit) or ((Size = 0) <> (SavePath = '')) or
              (ProtectedDisk <> Disk.WriteProtected) then
              raise EReadError.Create('Incompatible Atari ST disk state');
            SetLength(Image, Size);
          end;
          if Size > 0 then
          begin
            State.Field(Image[0], Size);
            if State.Loading then
              Disk.LoadSavedImage(Image, not Disk.WriteProtected);
          end;
        end;
        if State.Loading then
          Machine.Mount(NewDisk);
        Machine.TransferState(State.Field, State.Loading, State.Version);
        if not State.Loading then
          for var I := Low(Keys) to High(Keys) do
            Keys[I] := FHostKeys[I] or FScreenKeys[I];
        State.Field(Keys, SizeOf(Keys));

        if State.Loading then
          Frame := Default(TEmulatorFrame)
        else
          Frame := FFrame;
        State.Field(Frame.Width, SizeOf(Frame.Width));
        State.Field(Frame.Height, SizeOf(Frame.Height));
        if (Frame.Width = 0) and (Frame.Height = 0) and (Machine.FrameNumber = 0) then
          Exit;
        if not (((Frame.Width = 320) and (Frame.Height = 200)) or
          ((Frame.Width = 640) and ((Frame.Height = 200) or (Frame.Height = 400)))) then
          raise EReadError.Create('Invalid Atari ST snapshot frame');
        if State.Loading then
        begin
          SetLength(Frame.Pixels, Frame.Width * Frame.Height);
          Frame.FrameNumber := Machine.FrameNumber;
          Frame.FramesPerSecond := Machine.FrameRate;
        end;
        State.Field(Frame.Pixels[0], Length(Frame.Pixels) * SizeOf(Frame.Pixels[0]));
      end;

    if Loading then
    begin
      LoadCoreSnapshot(Path, STCoreId, FInitialData, Transfer, FStorage);
      if (FDisk <> nil) and FDisk.Dirty and (FSavePath <> '') and (FSavePath <> SavePath) then
        FStorage.WriteBytes(FSavePath, FDisk.SavedImage);
      FMachine.Free;
      FDisk.Free;
      FMachine := NewMachine;
      NewMachine := nil;
      FDisk := NewDisk;
      NewDisk := nil;
      FDiskData := DiskData;
      FDiskName := DiskName;
      FSavePath := SavePath;
      FIndex := Index;
      FFrame := Frame;
      FFresh := Length(Frame.Pixels) > 0;
      // Reconcile saved key presses with the keys still held on the host.
      for var I := Low(Keys) to High(Keys) do
      begin
        var Down := FPorts.KeyboardEnabled and (FHostKeys[I] or FScreenKeys[I]);
        if Keys[I] <> Down then
          KeyChange(I, Down);
      end;
    end
    else
    begin
      SaveCoreSnapshot(Path, STCoreId, FInitialData, Transfer, FStorage);
      SaveSnapshotPreview(Path, Frame.Width, Frame.Height, Frame.Width, @Frame.Pixels[0], FStorage);
    end;
  finally
    NewMachine.Free;
    NewDisk.Free;
    FLock.Release;
  end;
end;

function TSTAdapter.IsPaused: Boolean;
begin
  FLock.Acquire;
  try
    Result := FPaused;
  finally
    FLock.Release;
  end;
end;

procedure TSTAdapter.Pause;
begin
  FLock.Acquire;
  try
    FPaused := True;
  finally
    FLock.Release;
  end;
end;

procedure TSTAdapter.Resume;
begin
  FLock.Acquire;
  try
    FPaused := False;
  finally
    FLock.Release;
  end;
  FWake.SetEvent;
end;

procedure TSTAdapter.Reset;
begin
  ClearInput;
  FLock.Acquire;
  try
    FMachine.Reset;
    FFrame := Default(TEmulatorFrame);
    FFresh := False;
    FPaused := False;
  finally
    FLock.Release;
  end;
end;

procedure TSTAdapter.ApplyLiveSettings;
begin
  FLock.Acquire;
  try
    FAudioEnabled := FConfig.AudioEnabled;
    FVolume := EnsureRange(FConfig.AudioVolume, 0, 1);
  finally
    FLock.Release;
  end;
end;

procedure TSTAdapter.ApplyInputPorts(const Ports: TCoreInputPorts);
begin
  ClearInput;
  FPorts := Ports;
end;

function TSTAdapter.GetHasKeyboard: Boolean;
begin
  Result := FPorts.KeyboardEnabled;
end;

procedure TSTAdapter.KeyChange(Code: Byte; Pressed: Boolean);
const
  Letters: array[0..25] of Byte = ($1E, $30, $2E, $20, $12, $21, $22, $23, $17, $24, $25, $26, $32,
    $31, $18, $19, $10, $13, $1F, $14, $16, $2F, $11, $2D, $15, $2C);
var
  Scan: Byte;
begin
  case Code of
    vkA..vkZ:
      Scan := Letters[Code - vkA];
    vk1..vk9:
      Scan := Code - vk1 + 2;
    vk0:
      Scan := $0B;
    vkF1..vkF10:
      Scan := Code - vkF1 + $3B;
    vkEscape:
      Scan := 1;
    vkMinus:
      Scan := $0C;
    vkEqual:
      Scan := $0D;
    vkBack:
      Scan := $0E;
    vkTab:
      Scan := $0F;
    vkLeftBracket:
      Scan := $1A;
    vkRightBracket:
      Scan := $1B;
    vkReturn:
      Scan := $1C;
    vkControl, vkLControl, vkRControl:
      Scan := $1D;
    vkSemicolon:
      Scan := $27;
    vkQuote:
      Scan := $28;
    vkShift, vkLShift:
      Scan := $2A;
    vkBackslash:
      Scan := $2B;
    vkComma:
      Scan := $33;
    vkPeriod:
      Scan := $34;
    vkSlash:
      Scan := $35;
    vkRShift:
      Scan := $36;
    vkMenu, vkLMenu, vkRMenu:
      Scan := $38;
    vkSpace:
      Scan := $39;
    vkCapital:
      Scan := $3A;
    vkHome:
      Scan := $47;
    vkUp:
      Scan := $48;
    vkLeft:
      Scan := $4B;
    vkRight:
      Scan := $4D;
    vkDown:
      Scan := $50;
    vkInsert:
      Scan := $52;
    vkDelete:
      Scan := $53;
    vkEnd:
      Scan := $61;
    vkNumpad0:
      Scan := $70;
    vkNumpad1..vkNumpad3:
      Scan := $6D + Code - vkNumpad1;
    vkNumpad4..vkNumpad6:
      Scan := $6A + Code - vkNumpad4;
    vkNumpad7..vkNumpad9:
      Scan := $67 + Code - vkNumpad7;
    vkAdd:
      Scan := $4E;
    vkSubtract:
      Scan := $4A;
    vkMultiply:
      Scan := $66;
    vkDivide:
      Scan := $65;
    vkDecimal:
      Scan := $71;
    vkF11:
      Scan := $62; // Help
  else
    Exit;
  end;
  FMachine.Key(Scan, Pressed);
end;

procedure TSTAdapter.SetKeyState(Code: UInt32; Pressed: Boolean);
begin
  // The host handles quick save/load. Screen keys can still send F5/F6.
  if (Code > 255) or not FPorts.KeyboardEnabled or (Code = vkF5) or (Code = vkF6) then
    Exit;
  FLock.Acquire;
  try
    if FHostKeys[Code] <> Pressed then
    begin
      FHostKeys[Code] := Pressed;
      if not FScreenKeys[Code] then
        KeyChange(Code, Pressed);
    end;
  finally
    FLock.Release;
  end;
end;

procedure TSTAdapter.SetScreenKeys(const Keys: THostKeyboardKeys);
begin
  FLock.Acquire;
  try
    if FPorts.KeyboardEnabled then
      for var I := 0 to 255 do
        if (Keys[I] <> FScreenKeys[I]) and not FHostKeys[I] then
          KeyChange(I, Keys[I]);
    FScreenKeys := Keys;
  finally
    FLock.Release;
  end;
end;

procedure TSTAdapter.SendMouseDelta(DX, DY: Integer; Buttons: Byte);
begin
  FLock.Acquire;
  try
    FMachine.Mouse(DX, DY, Buttons);
  finally
    FLock.Release;
  end;
end;

procedure TSTAdapter.SetGamepadInput(const Input: TEmulatorInput);
begin
  FInput := Input;
  var B := Input.Buttons;
  if SameText(FPorts.Devices[0], 'none') then
    B := [];
  FLock.Acquire;
  try
    FMachine.Joystick(Ord(TEmulatorButton.Up in B) or (Ord(TEmulatorButton.Down in B) shl 1) or
      (Ord(TEmulatorButton.Left in B) shl 2) or (Ord(TEmulatorButton.Right in B) shl 3) or
      (Ord(TEmulatorButton.A in B) shl 7));
  finally
    FLock.Release;
  end;
end;

procedure TSTAdapter.ClearInput;
begin
  SetScreenKeys(Default(THostKeyboardKeys));
  for var I := 0 to 255 do
    if FHostKeys[I] then
      SetKeyState(I, False);
  SetGamepadInput(Default(TEmulatorInput));
  SendMouseDelta(0, 0, 0);
end;

function TSTAdapter.GetInputState: TEmulatorInput;
begin
  Result := FInput;
end;

function TSTAdapter.TryGetFrame(out Frame: TEmulatorFrame): Boolean;
begin
  FLock.Acquire;
  try
    Result := FFresh;
    if Result then
      Frame := FFrame;
    FFresh := False;
  finally
    FLock.Release;
  end;
end;

function TSTAdapter.TakeError: string;
begin
  FLock.Acquire;
  try
    Result := FError;
    FError := '';
  finally
    FLock.Release;
  end;
end;

function TSTAdapter.TakeAudioError: string;
begin
  FLock.Acquire;
  try
    Result := FAudioError;
    FAudioError := '';
  finally
    FLock.Release;
  end;
end;

function TSTAdapter.GetDiscCount: Integer;
begin
  Result := FNames.Count;
end;

function TSTAdapter.GetDiscName(Index: Integer): string;
begin
  Result := FNames[Index];
end;

function TSTAdapter.GetDiscIndex: Integer;
begin
  Result := FIndex;
end;

procedure TSTAdapter.MountImage(const Data: TBytes; const Name: string; Index: Integer);
begin
  var Disk := TSTDisk.Create(Data, ExtractFileExt(Name));
  try
    var Path := '';
    if not Disk.WriteProtected or FWritableIPF then
    begin
      Path := FStorage.GameSave(STSystemId, Name, SnapshotIdentity(Data));
      if FStorage.Exists(Path) then
        Disk.LoadSavedImage(FStorage.ReadBytes(Path));
      Disk.WriteProtected := FProtectRaw;
    end;
    ReplaceDisk(Disk, Index, Path, Name, Data);
    Disk := nil;
  finally
    Disk.Free;
  end;
end;

procedure TSTAdapter.ReplaceDisk(NewDisk: TSTDisk; Index: Integer; const SavePath, DiskName: string; const Data: TBytes);
begin
  FLock.Acquire;
  try
    if (FDisk <> nil) and FDisk.Dirty and (FSavePath <> '') then
      FStorage.WriteBytes(FSavePath, FDisk.SavedImage);
    FSavePath := SavePath;
    FDiskData := Data;
    FDiskName := DiskName;
    if FMachine <> nil then
      FMachine.Mount(NewDisk);
    FDisk.Free;
    FDisk := NewDisk;
    FIndex := Index;
  finally
    FLock.Release;
  end;
end;

function TSTAdapter.ReadDisc(Index: Integer; out Data: TBytes): Boolean;
begin
  var Name := FNames[Index];
  var Entry := -1;
  if FArchive <> nil then
    Entry := FArchive.FindName(Name);
  if Index = 0 then
    Data := FInitialData
  else if Entry >= 0 then
  begin
    if FArchive.Entries[Entry].Size > STDiskLimit then
      raise EReadError.Create('Atari ST disk is too large');
    FArchive.Read(Entry, Data);
  end
  else
    Exit(False);
  Result := True;
end;

procedure TSTAdapter.ChangeDisc(Index: Integer);
begin
  if (Index = FIndex) or (Index < 0) or (Index >= FNames.Count) then
    Exit;
  var Data: TBytes;
  if ReadDisc(Index, Data) then
    MountImage(Data, FNames[Index], Index)
  else
    OpenDisc(FNames[Index]);
end;

procedure TSTAdapter.OpenDisc(const Location: string);
begin
  var Index := FNames.IndexOf(Location);
  if (Index >= 0) and (Index = FIndex) then
    Exit;
  var Stream := FStorage.OpenRead(Location);
  var Data: TBytes;
  var Name := FStorage.Describe(Location).Name;
  try
    if IsMediaArchive(Name) then
    begin
      var Container := OpenMediaArchive(Stream, Name, FStorage);
      var Member := -1;
      for var I := 0 to Container.Count - 1 do
      begin
        var Entry := Container.Entries[I];
        if not Entry.IsDirectory and (Entry.Size <= STDiskLimit) and
          MatchText(ExtractFileExt(Entry.Name), ['.ipf', '.st', '.msa']) then
        begin
          Member := I;
          Break;
        end;
      end;
      if Member < 0 then
        raise EReadError.Create('No Atari ST disk in archive');
      Name := Container.Entries[Member].Name;
      Container.Read(Member, Data);
    end
    else
      Data := ReadRomData(Stream, STDiskLimit);
  finally
    Stream.Free;
  end;
  if Index < 0 then
    Index := FNames.Count;
  MountImage(Data, Name, Index);
  if Index = FNames.Count then
    FNames.Add(Location);
end;

procedure TSTAdapter.EjectDisc;
begin
  ReplaceDisk(nil, -1, '', '', nil);
end;

end.

