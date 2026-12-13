unit Core.Platforms.BK.Adapter;

interface

uses
  System.Classes, System.SysUtils, System.IniFiles, System.SyncObjs,
  System.Generics.Collections, Core.Storage, Core.Emulation, Core.InputConfig,
  Core.Input.Keyboard, Core.Snapshots, BK.Media, BK.Machine;

const
  BKPlatformId = 'bk';
  BKCoreId = 'BK';

type
  TBKConfig = class(TEmulatorConfigBase)
  private
    FModel, FDiskModel: TBKModel;
    FColor, FDiskWriteProtected: Boolean;
  protected
    procedure LoadCoreSettings(Ini: TCustomIniFile); override;
    procedure SaveCoreSettings(Ini: TCustomIniFile); override;
  end;

  TBKCoreAdapter = class(TInterfacedObject, IEmulationCore, IEmulationKeyboard, IEmulationInputPorts, IEmulationLiveSettings, IEmulationSnapshotLocation, IEmulationAudioDiagnostics)
  private
    type
      TBKWorker = class(TThread)
      private
        FOwner: TBKCoreAdapter;
        FMachine: TBKMachine;
        FOutputRate: TEmulationFrameRate;
        procedure Publish(Color: Boolean; Running: Boolean);
        procedure Snapshot(const Name: string; Loading: Boolean);
      protected
        procedure Execute; override;
      public
        constructor Create(Owner: TBKCoreAdapter);
      end;
  private
    FWorker: TBKWorker;
    FLock: TCriticalSection;
    FWake: TEvent;
    FSnapshots: TSnapshotQueue;
    FKeys: TQueue<TBKKey>;
    FHostKeys, FScreenKeys, FActiveKeys: THostKeyboardKeys;
    FActiveKeyCount: Integer;
    FInput: TEmulatorInput;
    FInputPorts: TCoreInputPorts;
    FStorage: IStorage;
    FConfig: IEmulatorConfig;
    FSettings: TBKConfig;
    FFirmware: TBKFirmware;
    FProgram: TBKProgram;
    FDiskImage, FDiskROM: TBytes;
    FDiskSavePath: string;
    FDiskWriteProtected: Boolean;
    FModel: TBKModel;
    FIdentity: TBytes;
    FSnapshotDirectory, FError, FAudioError: string;
    FPaused, FReset, FAvailable, FColor, FAudioEnabled: Boolean;
    FVolume: Single;
    FFrame: TEmulatorFrame;
    procedure LoadFirmware(const RomName: string);
    procedure UpdateKey(Code: Byte);
  public
    constructor Create(const Data: TBytes; const Storage: IStorage; const RomName: string; BootProfile: Boolean; FloppyImage: Boolean = False; TapeProgram: TBKTapeProgram = TBKTapeProgram.None; const Companions: TArray<TBKTapeFile> = nil);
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

{$R '..\..\cores\bk\BK.Firmware.res' '..\..\cores\bk\BK.Firmware.rc'}

uses
  System.UITypes, System.Diagnostics, System.Hash, System.IOUtils, System.Math,
  BK.Floppy, Core.CD.Disc, Core.EmbeddedFirmware, Core.SavePaths,
  Core.PerformanceHints, Core.EmulatorRegistry, PCM.Audio, Core.Audio.Output;

const
  FirmwareResources: array[Low(BKFirmwareNames)..High(BKFirmwareNames)] of string = (
    'R5237856DC95136B5', 'R5DA9188CFF820157', 'R801725BF2E7F261F',
    'R8597DBFEAE30450C', 'R918554930845907D', 'R421D1AEBEB8FF8F8',
    'R12FC06B2FC387D0E', 'R17177B74702F2CFA', 'R54AFC4A909356D86',
    'R7F2347F754D2A9C1', 'R5B2379205BC15293', 'RD279615EFD3A393E');
  ModelKeys: array[TBKModel] of string = ('BK-0010', 'BK-0010-01', 'BK-0011M');

function ParseModel(const Name: string): TBKModel;
begin
  for var Model := Low(TBKModel) to High(TBKModel) do
    if SameText(Name, ModelKeys[Model]) then
      Exit(Model);
  raise ECoreInvalidMedia.Create('BK profile must contain BK-0010, BK-0010-01 or BK-0011M.');
end;

procedure TBKConfig.LoadCoreSettings(Ini: TCustomIniFile);
begin
  FModel := TBKModel.BK0010Basic;
  var ConfiguredModel := Ini.ReadString('Hardware', 'Model', ModelKeys[FModel]);
  for var Model := Low(TBKModel) to High(TBKModel) do
    if SameText(ConfiguredModel, ModelKeys[Model]) then
      FModel := Model;
  FDiskModel := TBKModel.BK0011M;
  if SameText(Ini.ReadString('Hardware', 'DiskModel', ModelKeys[FDiskModel]), ModelKeys[TBKModel.BK0010Basic]) then
    FDiskModel := TBKModel.BK0010Basic;
  FColor := Ini.ReadBool('Video', 'Color', False);
  FDiskWriteProtected := Ini.ReadBool('Hardware', 'DiskWriteProtected', False);
end;

procedure TBKConfig.SaveCoreSettings(Ini: TCustomIniFile);
begin
  Ini.WriteString('Hardware', 'Model', ModelKeys[FModel]);
  Ini.WriteString('Hardware', 'DiskModel', ModelKeys[FDiskModel]);
  Ini.WriteBool('Video', 'Color', FColor);
  Ini.WriteBool('Hardware', 'DiskWriteProtected', FDiskWriteProtected);
end;

constructor TBKCoreAdapter.Create(const Data: TBytes; const Storage: IStorage; const RomName: string; BootProfile, FloppyImage: Boolean; TapeProgram: TBKTapeProgram; const Companions: TArray<TBKTapeFile>);
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FWake := TEvent.Create(nil, False, False, '');
  FSnapshots := TSnapshotQueue.Create;
  FKeys := TQueue<TBKKey>.Create;

  FStorage := Storage;
  FSettings := TBKConfig.Create(Storage.ConfigFile(BKPlatformId), Storage);
  FSettings.FModel := TBKModel.BK0010Basic;
  FSettings.FDiskModel := TBKModel.BK0011M;
  FConfig := FSettings;
  FConfig.Load;
  FInputPorts := LoadCoreInputPorts(Storage, BKPlatformId, FConfig.FileName);
  FModel := FSettings.FModel;
  if FloppyImage then
  begin
    FModel := FSettings.FDiskModel;
    FDiskImage := Data;
    FDiskWriteProtected := FSettings.FDiskWriteProtected;
  end
  else if BootProfile then
    FModel := ParseModel(TEncoding.UTF8.GetString(Data).Trim.TrimLeft([#$FEFF]).Trim)
  else
  try
    FProgram := TBKProgram.Decode(Data);
  except
    on E: EArgumentException do
      raise ECoreInvalidMedia.Create(E.Message);
  end;

  FProgram.TapeProgram := TapeProgram;
  FProgram.Companions := Companions;
  case TapeProgram of
    TBKTapeProgram.Basic:
      FModel := TBKModel.BK0010Basic;
    TBKTapeProgram.Focal:
      FModel := TBKModel.BK0010;
  end;
  if (FModel <> TBKModel.BK0011M) and (FProgram.LoadAddress + Length(FProgram.Data) > $8000) then
    raise ECoreInvalidMedia.Create('BK BIN program does not fit in the selected computer''s RAM.');
  LoadFirmware(RomName);
  var Hash := THashSHA2.Create;
  var Model := Byte(Ord(FModel));
  Hash.Update(Model, SizeOf(Model));
  Hash.Update(Data);
  for var Index := Low(FFirmware) to High(FFirmware) do
    if Length(FFirmware[Index]) > 0 then
      Hash.Update(FFirmware[Index]);
  if TapeProgram <> TBKTapeProgram.None then
  begin
    var TapeKind := Byte(Ord(TapeProgram));
    Hash.Update(TapeKind, SizeOf(TapeKind));
  end;
  if FDiskROM <> nil then
    Hash.Update(FDiskROM);
  for var FileImage in Companions do
  begin
    Hash.Update(TEncoding.UTF8.GetBytes(FileImage.Name + #0));
    Hash.Update(FileImage.LoadAddress, SizeOf(FileImage.LoadAddress));
    var Size := Length(FileImage.Data);
    Hash.Update(Size, SizeOf(Size));
    Hash.Update(FileImage.Data);
  end;
  FIdentity := Hash.HashAsBytes;
  FSnapshotDirectory := Storage.GameSnapshots(BKPlatformId, RomName, Hash.HashAsString);
  if FloppyImage then
    FDiskSavePath := Storage.GameSave(BKPlatformId, RomName, Hash.HashAsString);
  ApplyLiveSettings;
end;

procedure TBKCoreAdapter.LoadFirmware(const RomName: string);
var
  BIOS, Folder: string;

  function ReadFirmware(Index, Size: Integer): TBytes;
  begin
    var Name := BKFirmwareNames[Index];
    var Location := '';
    try
      Location := CDSibling(FStorage, RomName, Name);
    except
      on E: EReadError do
        Location := '';
    end;
    if Location = '' then
      for var Candidate in [Folder, TPath.Combine(BIOS, BKPlatformId), BIOS] do
      begin
        if Candidate = '' then
          Continue;
        if Candidate.StartsWith('content://', True) then
        begin
          for var Item in FStorage.Files(Candidate) do
            if SameText(FStorage.Describe(Item).Name, Name) then
            begin
              Location := Item;
              Break;
            end;
        end
        else
        begin
          var Path := TPath.Combine(Candidate, Name);
          if FStorage.Exists(Path) then
            Location := Path;
        end;
        if Location <> '' then
          Break;
      end;
    var Input: TStream;
    if Location = '' then
    begin
      Input := OpenEmbeddedFirmware(HInstance, FirmwareResources[Index]);
    end
    else
      Input := FStorage.OpenRead(Location);
    try
      if Input.Size <> Size then
        raise ECoreInvalidMedia.CreateFmt('Invalid BK firmware size for %s (expected %d bytes).', [Name, Size]);
      Result := ReadRomData(Input, Size);
    finally
      Input.Free;
    end;
  end;

begin
  BIOS := TPath.Combine(FStorage.Root, 'bios');
  Folder := FStorage.RomFolder(BKPlatformId);
  if FDiskImage <> nil then
    FDiskROM := ReadFirmware(High(BKFirmwareNames), $1000);
  case FModel of
    TBKModel.BK0010:
      begin
        FFirmware[0] := ReadFirmware(0, $2000);
        FFirmware[1] := ReadFirmware(1, $2000);
        FFirmware[3] := ReadFirmware(2, $1F80);
      end;
    TBKModel.BK0010Basic:
      begin
        FFirmware[0] := ReadFirmware(0, $2000);
        FFirmware[1] := ReadFirmware(3, $2000);
        FFirmware[2] := ReadFirmware(4, $2000);
        FFirmware[3] := ReadFirmware(5, $1F80);
      end;
    TBKModel.BK0011M:
      begin
        var Basic := ReadFirmware(6, $4000);
        FFirmware[0] := Copy(Basic, 0, $2000);
        FFirmware[1] := Copy(Basic, $2000, $2000);
        FFirmware[2] := ReadFirmware(7, $2000);
        FFirmware[3] := ReadFirmware(8, $2000);
        FFirmware[4] := ReadFirmware(9, $2000);
        FFirmware[5] := ReadFirmware(10, $2000);
      end;
  end;
end;

destructor TBKCoreAdapter.Destroy;
begin
  Stop;
  FKeys.Free;
  FSnapshots.Free;
  FWake.Free;
  FLock.Free;
  inherited;
end;

constructor TBKCoreAdapter.TBKWorker.Create(Owner: TBKCoreAdapter);
begin
  inherited Create(True);
  FOwner := Owner;
end;

procedure TBKCoreAdapter.TBKWorker.Publish(Color: Boolean; Running: Boolean);
begin
  var Frame: TEmulatorFrame;
  Frame.Width := BKWidth;
  Frame.Height := BKHeight;
  Frame.FrameNumber := FMachine.FrameNumber;
  Frame.Pixels := FMachine.Render(Color);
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

procedure TBKCoreAdapter.TBKWorker.Snapshot(const Name: string; Loading: Boolean);
begin
  var Path := ResolveSnapshotPath(FOwner.FSnapshotDirectory, Name);
  var Transfer: TStateTransfer :=
    procedure(State: TStateArchive)
    begin
      FMachine.TransferState(State);
    end;
  if Loading then
    LoadCoreSnapshotHash(Path, BKCoreId, FOwner.FIdentity, Transfer, FOwner.FStorage)
  else
  begin
    SaveCoreSnapshotHash(Path, BKCoreId, FOwner.FIdentity, Transfer, FOwner.FStorage);
    FOwner.FLock.Acquire;
    var Color: Boolean;
    try
      Color := FOwner.FColor;
    finally
      FOwner.FLock.Release;
    end;
    var Pixels := FMachine.Render(Color);
    SaveSnapshotPreview(Path, BKWidth, BKHeight, BKWidth, @Pixels[0], FOwner.FStorage);
  end;
end;

procedure TBKCoreAdapter.TBKWorker.Execute;
begin
  var Audio: TPCMAudio := nil;
  var Hints: TEmulationPerformanceHints := nil;
  try
    try
      var Overlay: TBytes := nil;
      if (FOwner.FDiskSavePath <> '') and FOwner.FStorage.Exists(FOwner.FDiskSavePath) then
      begin
        var Input := FOwner.FStorage.OpenRead(FOwner.FDiskSavePath);
        try
          Overlay := ReadRomData(Input, BKFloppyMaxSize);
        finally
          Input.Free;
        end;
      end;
      FMachine := TBKMachine.Create(FOwner.FModel, FOwner.FFirmware, FOwner.FProgram,
        FOwner.FDiskImage, FOwner.FDiskROM, Overlay, FOwner.FDiskWriteProtected);
      FMachine.BootProgram;
      Hints := TEmulationPerformanceHints.Create(BKFrameMicroseconds * 1000, BKCoreId);
      var Format: TPCMAudioFormat;
      Format.SampleRate := BKSampleRate;
      Format.Channels := 1;
      Format.BlockFrames := 2048;
      Format.BlockCount := 4;
      var Deadline: Double := TStopwatch.GetTimeStamp;
      var AudioFailed := False;
      var WasPaused := False;
      var WasColor := False;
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
        var Paused, ResetRequested, Color, AudioEnabled: Boolean;
        var Volume: Single;
        var Buttons: TEmulatorButtons;
        try
          Paused := FOwner.FPaused;
          ResetRequested := FOwner.FReset;
          FOwner.FReset := False;
          Color := FOwner.FColor;
          AudioEnabled := FOwner.FAudioEnabled;
          Volume := FOwner.FVolume;
          Buttons := FOwner.FInput.Buttons;
          if SameText(FOwner.FInputPorts.Devices[0], 'none') then
            Buttons := [];

          // Consume at most one press/release pair per two frames so early
          // input transitions remain observable to a polling guest.
          if not Paused and not ResetRequested and (FOwner.FKeys.Count > 0) then
            FMachine.KeyEvent(FOwner.FKeys.Dequeue);
        finally
          FOwner.FLock.Release;
        end;
        if ResetRequested then
        begin
          FOutputRate.Reset;
          FMachine.Reset;
          FMachine.BootProgram;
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
          if ResetRequested or Loaded or not WasPaused or (Color <> WasColor) then
            Publish(Color, False);
          Hints.Pause;
          WasPaused := True;
          WasColor := Color;
          FOwner.FWake.WaitFor(10);
          Deadline := TStopwatch.GetTimeStamp;
          Continue;
        end;

        WasPaused := False;
        WasColor := Color;
        Hints.BeginWork;
        FMachine.SetJoystick(Ord(TEmulatorButton.Up in Buttons) or
          (Ord(TEmulatorButton.Right in Buttons) shl 1) or
          (Ord(TEmulatorButton.Down in Buttons) shl 2) or
          (Ord(TEmulatorButton.Left in Buttons) shl 3) or
          (Ord(TEmulatorButton.A in Buttons) shl 4) or
          (Ord(TEmulatorButton.B in Buttons) shl 5));
        FMachine.RunFrame(Samples);
        Publish(Color, True);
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
        Deadline := Deadline + TStopwatch.Frequency / BKFrameRate;
        if TStopwatch.GetTimeStamp - Deadline > TStopwatch.Frequency div 10 then
          Deadline := TStopwatch.GetTimeStamp;
        Hints.WaitUntil(FOwner.FWake, Round(Deadline));
      end;
    except
      on E: Exception do
      begin
        FOwner.FLock.Acquire;
        try
          FOwner.FError := BKCoreId + ': ' + E.Message;
        finally
          FOwner.FLock.Release;
        end;
      end;
    end;
  finally
    Hints.Free;
    Audio.Free;
    try
      if (FMachine <> nil) and (FOwner.FDiskSavePath <> '') and not FOwner.FDiskWriteProtected then
      begin
        var Data := FMachine.ChangedDiskImage;
        if Data <> nil then
          FOwner.FStorage.WriteBytes(FOwner.FDiskSavePath, Data);
      end;
    except
      on E: Exception do
      begin
        FOwner.FLock.Acquire;
        try
          FOwner.FError := 'BK floppy save: ' + E.Message;
        finally
          FOwner.FLock.Release;
        end;
      end;
    end;
    FMachine.Free;
  end;
end;

procedure TBKCoreAdapter.Start;
begin
  if FWorker <> nil then
    Exit;
  FWorker := TBKWorker.Create(Self);
  FWorker.Start;
end;

procedure TBKCoreAdapter.Stop;
begin
  if FWorker <> nil then
  begin
    FWorker.Terminate;
    FWake.SetEvent;
    FreeAndNil(FWorker);
  end;
end;

procedure TBKCoreAdapter.Pause;
begin
  FLock.Acquire;
  try
    FPaused := True;
  finally
    FLock.Release;
  end;
end;

procedure TBKCoreAdapter.Resume;
begin
  FLock.Acquire;
  try
    FPaused := False;
    FWake.SetEvent;
  finally
    FLock.Release;
  end;
end;

procedure TBKCoreAdapter.Reset;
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

procedure TBKCoreAdapter.UpdateKey(Code: Byte);
const
  ShiftDigits: string = ')!@#$%^&*(';
var
  Key: TBKKey;
begin
  if not FInputPorts.KeyboardEnabled then
    Exit;
  Key.Pressed := FHostKeys[Code] or FScreenKeys[Code];
  Key.AR2 := FHostKeys[vkMenu] or FScreenKeys[vkMenu] or FHostKeys[vkControl] or FScreenKeys[vkControl];
  var Shift := FHostKeys[vkShift] or FScreenKeys[vkShift];
  case Code of
    vkA..vkZ:
      Key.Code := Code + 32 * Ord(Shift);
    vk0..vk9:
      if Shift then
        Key.Code := Ord(ShiftDigits[Code - vk0 + 1])
      else
        Key.Code := Code;
    vkNumpad0..vkNumpad9:
      Key.Code := Ord('0') + Code - vkNumpad0;
    vkSpace:
      Key.Code := $20;
    vkReturn:
      Key.Code := $0A;
    vkTab:
      Key.Code := $0D;
    vkBack:
      Key.Code := $18;
    vkLeft:
      Key.Code := $08;
    vkRight:
      Key.Code := $19;
    vkUp:
      Key.Code := $1A;
    vkDown:
      Key.Code := $1B;
    vkDelete:
      Key.Code := $13;
    vkEscape, vkPause:
      Key.Code := $FF;
    vkF1:
      Key.Code := $0E; // RUS
      vkF2:
      Key.Code := $0F; // LAT
      vkF3:
      begin
        Key.Code := $01; // Repeat
        Key.AR2 := True;
      end;
    vkF4:
      Key.Code := $0C; // Clear
      vkF7:
      Key.Code := $16;
    vkF8:
      Key.Code := $17;
    vkComma:
      Key.Code := Ord(',') + 16 * Ord(Shift);
    vkPeriod:
      Key.Code := Ord('.') + 16 * Ord(Shift);
    vkSlash, vkDivide:
      Key.Code := Ord('/') + 16 * Ord(Shift);
    vkSemicolon:
      Key.Code := Ord(';') - Ord(Shift);
    vkEqual:
      Key.Code := Ord('=') - 18 * Ord(Shift);
    vkMinus:
      Key.Code := Ord('-') + 50 * Ord(Shift);
    vkMultiply:
      Key.Code := Ord('*');
    vkAdd:
      Key.Code := Ord('+');
    vkSubtract:
      Key.Code := Ord('-');
    vkDecimal:
      Key.Code := Ord('.');
    vkLeftBracket:
      Key.Code := Ord('[');
    vkRightBracket:
      Key.Code := Ord(']');
    vkBackslash:
      Key.Code := $5C;
  else
    Exit;
  end;
  Key.Translate := (Code >= vkA) and (Code <= vkZ);
  // Keep the keyboard's finite host-side transition queue bounded.
  if FKeys.Count >= 128 then
  begin
    FKeys.Clear;
    FActiveKeys := Default(THostKeyboardKeys);
    FActiveKeyCount := 0;
    FKeys.Enqueue(Default(TBKKey));
  end;
  if Key.Code <> $FF then
  begin
    if FActiveKeys[Code] = Key.Pressed then
      Exit;
    FActiveKeys[Code] := Key.Pressed;
    if Key.Pressed then
    begin
      Key.OtherKeyHeld := FActiveKeyCount > 0;
      Inc(FActiveKeyCount);
    end
    else
    begin
      Dec(FActiveKeyCount);
      Key.OtherKeyHeld := FActiveKeyCount > 0;
    end;
  end;
  FKeys.Enqueue(Key);
end;

procedure TBKCoreAdapter.SetKeyState(Code: UInt32; Pressed: Boolean);
begin
  Code := Code and $FFFF;
  if Code > High(FHostKeys) then
    Exit;
  FLock.Acquire;
  try
    if FHostKeys[Code] = Pressed then
      Exit;
    FHostKeys[Code] := Pressed;
    if not FScreenKeys[Code] then
      UpdateKey(Code);
  finally
    FLock.Release;
  end;
end;

procedure TBKCoreAdapter.SetScreenKeys(const Keys: THostKeyboardKeys);
begin
  FLock.Acquire;
  try
    for var Code := Low(Keys) to High(Keys) do
    begin
      var Changed := FScreenKeys[Code] <> Keys[Code];
      FScreenKeys[Code] := Keys[Code];
      if Changed and not FHostKeys[Code] then
        UpdateKey(Code);
    end;
  finally
    FLock.Release;
  end;
end;

procedure TBKCoreAdapter.ClearInput;
begin
  FLock.Acquire;
  try
    FHostKeys := Default(THostKeyboardKeys);
    FScreenKeys := Default(THostKeyboardKeys);
    FActiveKeys := Default(THostKeyboardKeys);
    FActiveKeyCount := 0;
    FInput := Default(TEmulatorInput);
    FKeys.Clear;
    FKeys.Enqueue(Default(TBKKey));
  finally
    FLock.Release;
  end;
end;

procedure TBKCoreAdapter.ApplyInputPorts(const Ports: TCoreInputPorts);
begin
  FLock.Acquire;
  try
    if FInputPorts.KeyboardEnabled and not Ports.KeyboardEnabled then
    begin
      FHostKeys := Default(THostKeyboardKeys);
      FScreenKeys := Default(THostKeyboardKeys);
      FActiveKeys := Default(THostKeyboardKeys);
      FActiveKeyCount := 0;
      FKeys.Clear;
      FKeys.Enqueue(Default(TBKKey));
    end;
    FInputPorts := Ports;
  finally
    FLock.Release;
  end;
end;

procedure TBKCoreAdapter.ApplyLiveSettings;
begin
  FLock.Acquire;
  try
    FAudioEnabled := FConfig.AudioEnabled;
    FVolume := EnsureRange(FConfig.AudioVolume, 0, 1);
    FColor := FSettings.FColor;
  finally
    FLock.Release;
  end;
end;

procedure TBKCoreAdapter.SetGamepadInput(const Input: TEmulatorInput);
begin
  FLock.Acquire;
  try
    FInput := Input;
  finally
    FLock.Release;
  end;
end;

function TBKCoreAdapter.GetInputState: TEmulatorInput;
begin
  FLock.Acquire;
  try
    Result := FInput;
  finally
    FLock.Release;
  end;
end;

function TBKCoreAdapter.TryGetFrame(out Frame: TEmulatorFrame): Boolean;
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

function TBKCoreAdapter.GetSnapshotDirectory: string;
begin
  Result := FSnapshotDirectory;
end;

procedure TBKCoreAdapter.SaveSnapshot(const Name: string);
begin
  FSnapshots.Execute(FWorker, Name, False);
end;

procedure TBKCoreAdapter.LoadSnapshot(const Name: string);
begin
  FSnapshots.Execute(FWorker, Name, True);
end;

function TBKCoreAdapter.GetConfig: IEmulatorConfig;
begin
  Result := FConfig;
end;

function TBKCoreAdapter.TakeError: string;
begin
  FLock.Acquire;
  try
    Result := FError;
    FError := '';
  finally
    FLock.Release;
  end;
end;

function TBKCoreAdapter.TakeAudioError: string;
begin
  FLock.Acquire;
  try
    Result := FAudioError;
    FAudioError := '';
  finally
    FLock.Release;
  end;
end;

function TBKCoreAdapter.IsPaused: Boolean;
begin
  FLock.Acquire;
  try
    Result := FPaused;
  finally
    FLock.Release;
  end;
end;

function TBKCoreAdapter.GetSystemId: string;
begin
  Result := BKPlatformId;
end;

function TBKCoreAdapter.GetName: string;
begin
  Result := ModelKeys[FModel];
end;

function TBKCoreAdapter.GetHasKeyboard: Boolean;
begin
  FLock.Acquire;
  try
    Result := FInputPorts.KeyboardEnabled;
  finally
    FLock.Release;
  end;
end;

function TBKCoreAdapter.GetSupportsSnapshots: Boolean;
begin
  Result := True;
end;

function TBKCoreAdapter.GetHasCoinAcceptor: Boolean;
begin
  Result := False;
end;

procedure TBKCoreAdapter.InsertCoin1;
begin
end;

procedure TBKCoreAdapter.InsertCoin2;
begin
end;

end.

