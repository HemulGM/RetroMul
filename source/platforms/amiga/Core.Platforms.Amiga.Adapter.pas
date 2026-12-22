unit Core.Platforms.Amiga.Adapter;

interface

uses
  System.Classes, System.SysUtils, System.IniFiles, System.SyncObjs,
  Core.Emulation, Core.Storage, Core.InputConfig, Core.Input.Keyboard,
  Core.Archive.Container, Amiga.Disk, Amiga.Machine;

const
  AmigaSystemId = 'amiga';
  AmigaCoreId = 'AMIGA';
  AmigaDiskLimit = 8 * 1024 * 1024;

type
  TAmigaConfig = class(TEmulatorConfigBase)
  public
    Model: TAmigaModel;
    NTSC, ProtectRaw, AutoModel, AutoRegion, LegacyROM, HLE: Boolean;
    FirmwareFile: string;
    SlowKiB, FastKiB: Integer;
    constructor Create(const FileName: string; const Storage: IStorage);
  protected
    procedure LoadCoreSettings(Ini: TCustomIniFile); override;
  end;

  TAmigaAdapter = class(TInterfacedObject, IEmulationCore, IEmulationKeyboard, IEmulationMouseInput, IEmulationDiscControl, IEmulationLiveSettings, IEmulationInputPorts, IEmulationAudioDiagnostics, IEmulationSnapshotLocation, IEmulationMediaCheck)
  private
    FStorage: IStorage;
    FConfig: IEmulatorConfig;
    FMachine: TAmigaMachine;
    FDisk: TAmigaDisk;
    FNames: TStringList;
    FArchive: IArchiveContainer;
    FInitialData, FDiskData, FFirmware: TBytes;
    FDiskName, FSnapshotDirectory: string;
    FModel: TAmigaModel;
    FNTSC, FRewind, FFast: Boolean;
    FSlowKiB, FFastKiB: Integer;
    FHistory: TArray<TBytes>;
    FIndex: Integer;
    FSavePath, FHardPath: string;
    FProtectRaw: Boolean;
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
    procedure TimeStep;
    procedure Run;
    procedure Snapshot(const Name: string; Loading: Boolean);
    function ReadDisc(Index: Integer; out Data: TBytes): Boolean;
    procedure MountImage(const Data: TBytes; const Name: string; Index: Integer);
    procedure ReplaceDisk(NewDisk: TAmigaDisk; Index: Integer; const SavePath, DiskName: string; const Data: TBytes);
    procedure KeyChange(Code: Byte; Pressed: Boolean);
    procedure RestoreInput(const Keys: THostKeyboardKeys);
  public
    constructor Create(const Data: TBytes; const Name: string; const Storage: IStorage; const Archive: IArchiveContainer; const ArchiveName: string = '');
    destructor Destroy; override;
    function GetSystemId: string;
    function GetName: string;
    function GetSupportsSnapshots: Boolean;
    function BootVirusName: string;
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

function AmigaMedia(const Name: string; Size: Int64): Boolean;

implementation

uses
  System.Diagnostics, System.UITypes, System.Math, System.StrUtils, PCM.Audio,
  Core.Audio.Output, Core.PerformanceHints, Core.Snapshots, Core.MediaArchive,
  Core.SavePaths, System.Hash, Amiga.Firmware;

function AmigaMedia(const Name: string; Size: Int64): Boolean;
begin
  var Ext := ExtractFileExt(Name);
  Result := (SameText(Ext, '.adf') and (Size >= 1932) and (Size <= AmigaDiskLimit)) or
    (SameText(Ext, '.ipf') and (Size >= 88) and (Size <= AmigaDiskLimit));
end;

constructor TAmigaConfig.Create(const FileName: string; const Storage: IStorage);
begin
  inherited Create(FileName, Storage);
  // The first Load creates the INI without calling LoadCoreSettings.
  AutoModel := True;
  AutoRegion := True;
  ProtectRaw := True;
  SlowKiB := 512;
end;

procedure TAmigaConfig.LoadCoreSettings(Ini: TCustomIniFile);
begin
  Model := A500;
  var Profile := Ini.ReadString('Hardware', 'Model', 'Auto').Trim;
  AutoModel := SameText(Profile, 'Auto') or Profile.IsEmpty;
  LegacyROM := MatchText(Profile, ['A500-1.2', 'A1200-3.0', 'A600-1.3']);
  if SameText(Profile, 'A500+') then
    Model := A500Plus
  else if MatchText(Profile, ['A600', 'A600-1.3']) then
    Model := A600
  else if MatchText(Profile, ['A1200', 'A1200-3.0']) then
    Model := A1200;
  var Region := Ini.ReadString('Hardware', 'Region', 'Auto').Trim;
  AutoRegion := Region.IsEmpty or SameText(Region, 'Auto');
  NTSC := SameText(Region, 'NTSC');
  ProtectRaw := Ini.ReadBool('Hardware', 'ReadOnly', True);
  HLE := Ini.ReadBool('Firmware', 'HLE', False);
  FirmwareFile := Ini.ReadString('Firmware', 'Kickstart', '').Trim;
  SlowKiB := Ini.ReadInteger('Hardware', 'SlowKiB', 512);
  if (Model <> A500) or (SlowKiB <> 512) then
    SlowKiB := 0;
  FastKiB := Ini.ReadInteger('Hardware', 'FastKiB', 0);
  if (FastKiB <> 2048) and (FastKiB <> 4096) then
    FastKiB := 0;
end;

// A1200 ROM packages can contain separate 16-bit chips in programmer
// byte order. Identify the high lane from the reset header, not filenames.
function JoinROM(Hi, Lo: TBytes): TBytes;
begin
  if (Length(Hi) <> $40000) or (Length(Lo) <> $40000) then
    raise EArgumentException.Create('Select a single Kickstart ROM.');
  if (Hi[0] <> $11) and (Hi[1] <> $11) then
  begin
    var Temp := Hi;
    Hi := Lo;
    Lo := Temp;
  end;
  var Swap := Ord(Hi[0] <> $11);
  SetLength(Result, $80000);
  for var I := 0 to $1FFFF do
  begin
    Result[4 * I] := Hi[2 * I + Swap];
    Result[4 * I + 1] := Hi[2 * I + 1 - Swap];
    Result[4 * I + 2] := Lo[2 * I + Swap];
    Result[4 * I + 3] := Lo[2 * I + 1 - Swap];
  end;
end;

function LoadKickstart(const Storage: IStorage; const FileName: string; AllowPair: Boolean): TBytes;
begin
  if not Storage.Exists(FileName) then
    raise EArgumentException.Create('Select a Kickstart ROM in Amiga settings.');
  var Image := Storage.OpenRead(FileName);
  try
    if IsMediaArchive(Storage.Describe(FileName).Name) then
    begin
      var Container := OpenMediaArchive(Image, FileName, Storage);
      var Member := -1;
      var Second := -1;
      for var I := 0 to Container.Count - 1 do
      begin
        var Entry := Container.Entries[I];
        if not Entry.IsDirectory and ((Entry.Size = $40000) or (Entry.Size = $80000)) and
          MatchText(ExtractFileExt(Entry.Name), ['.rom', '.bin']) then
        begin
          if Member < 0 then
            Member := I
          else if AllowPair and (Second < 0) then
            Second := I
          else
            raise EArgumentException.Create('Select a single Kickstart ROM.');
        end;
      end;
      if Member < 0 then
        raise EArgumentException.Create('Select a 256 or 512 KiB Kickstart ROM.');
      Container.Read(Member, Result);
      if Second >= 0 then
      begin
        var Bytes: TBytes;
        Container.Read(Second, Bytes);
        Result := JoinROM(Result, Bytes);
      end;
    end
    else if (Image.Size <> $40000) and (Image.Size <> $80000) and (Image.Size <> $100000) then
      raise EArgumentException.Create('Select a 256 or 512 KiB Kickstart ROM.')
    else
      Result := ReadRomData(Image, $100000);
  finally
    Image.Free;
  end;
end;

function DetectNTSC(const Name, ArchiveName: string): Boolean;
begin
  // Prefer an explicit video standard over a release territory. A shared
  // (USA, Europe) release or an untagged image retains the PAL default.
  for var Source in [ExtractFileName(Name), ExtractFileName(ArchiveName)] do
  begin
    var Tags := Source.ToUpperInvariant;
    if Tags.Contains('(NTSC)') or Tags.Contains('[NTSC]') then
      Exit(True);
    if Tags.Contains('(PAL)') or Tags.Contains('[PAL]') then
      Exit(False);
  end;
  var Tags := ExtractFileName(Name).ToUpperInvariant;
  if Tags.Contains('(EUROPE)') or Tags.Contains('(USA, EUROPE)') then
    Exit(False);
  Result := Tags.Contains('(USA)') or ExtractFileName(ArchiveName).ToUpperInvariant.Contains('(USA)');
end;

function DetectModel(const Name, ArchiveName: string; const ROM: TBytes; HardDisk: Boolean): TAmigaModel;
begin
  // Prefer an explicitly supplied ROM over media hints in automatic mode.
  if Length(ROM) >= 16 then
  begin
    var Version := (Word(ROM[12]) shl 8) or ROM[13];
    var Revision := (Word(ROM[14]) shl 8) or ROM[15];
    case Version of
      33, 34:
        Exit(A500);
      37:
        if Revision >= 299 then
          Exit(A600)
        else
          Exit(A500Plus);
      39:
        if Revision = 106 then
          Exit(A1200);
      40:
        if Revision = 68 then
          Exit(A1200);
    end;
  end;

  // ADF/IPF do not require a chipset identifier. Prefer the member's
  // explicit hardware tags, then check the name of its container.
  var Tags := (ExtractFileName(Name) + ' ' + ExtractFileName(ArchiveName)).ToUpperInvariant;
  for var Token in Tags.Replace('A500 PLUS', 'A500+').Split([' ', '.', '_', '-', '(', ')', '[', ']', ','], TStringSplitOptions.ExcludeEmpty) do
  begin
    if MatchStr(Token, ['AGA', 'A1200']) then
      Exit(A1200);
    if Token = 'A600' then
      Exit(A600);
    if HardDisk and (Token = 'ECS') then
      Exit(A600);
    if not HardDisk then
    begin
      if MatchStr(Token, ['A500+', 'A500PLUS', 'ECS']) then
        Exit(A500Plus);
      if MatchStr(Token, ['A500', 'OCS']) then
        Exit(A500);
    end;
  end;
  if HardDisk then
    Exit(A1200);
  Result := A500;
end;

constructor TAmigaAdapter.Create(const Data: TBytes; const Name: string; const Storage: IStorage; const Archive: IArchiveContainer; const ArchiveName: string);
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FWake := TEvent.Create(nil, False, False, '');
  FNames := TStringList.Create;
  FStorage := Storage;
  FArchive := Archive;
  FInitialData := Data;
  FSnapshotDirectory := Storage.GameSnapshots(AmigaSystemId, Name, SnapshotIdentity(Data));
  var HardDisk := SameText(ExtractFileExt(Name), '.hdf');
  if not HardDisk then
    FNames.Add(Name);
  if Archive <> nil then
    for var I := 0 to Archive.Count - 1 do
    begin
      var Entry := Archive.Entries[I];
      if not Entry.IsDirectory and AmigaMedia(Entry.Name, Entry.Size) and not SameText(Entry.Name, Name) then
        FNames.Add(Entry.Name);
    end;
  var Config := TAmigaConfig.Create(Storage.ConfigFile(AmigaSystemId), Storage);
  FConfig := Config;
  FConfig.Load;
  FPorts := LoadCoreInputPorts(Storage, AmigaSystemId, FConfig.FileName);
  FProtectRaw := Config.ProtectRaw;
  var UseHLE := Config.HLE;
  if (Config.FirmwareFile <> '') and not UseHLE then
    FFirmware := LoadKickstart(Storage, Config.FirmwareFile, Config.AutoModel or (Config.Model = A1200));
  if Config.AutoModel then
    Config.Model := DetectModel(Name, ArchiveName, FFirmware, HardDisk);
  if HardDisk then
  begin
    if not (Config.Model in [A600, A1200]) then
      raise EArgumentException.Create('Select A600 with HD Kickstart or A1200 for HDF.');
    FIndex := -1;
    FHardPath := Storage.GameSave(AmigaSystemId, Name, SnapshotIdentity(Data));
  end
  else
    MountImage(Data, Name, 0);
  if UseHLE and HardDisk then
    raise EArgumentException.Create('Kickstart HLE supports floppy disks only.');
  if UseHLE then
    FFirmware := AmigaHLEFirmware(Config.Model, Config.LegacyROM)
  else if Config.FirmwareFile = '' then
    FFirmware := AmigaFirmware(Config.Model, Config.LegacyROM);
  if Config.Model = A500 then
    FSlowKiB := Config.SlowKiB;
  FFastKiB := Config.FastKiB;
  FModel := Config.Model;
  if Config.AutoRegion then
    FNTSC := DetectNTSC(Name, ArchiveName)
  else
    FNTSC := Config.NTSC;
  FMachine := TAmigaMachine.Create(FFirmware, FSlowKiB, FFastKiB, FNTSC, FModel);
  if HardDisk then
  begin
    if (FModel = A600) and ((Length(FFirmware) <> $80000) or ((FFirmware[12] = 0) and (FFirmware[13] = 37) and
      ((Word(FFirmware[14]) shl 8) or FFirmware[15] < 300))) then
      raise EArgumentException.Create('Select A600 with HD Kickstart or A1200 for HDF.');
    FMachine.Gayle.Attach(Data);
    if Storage.Exists(FHardPath) then
      FMachine.Gayle.Disk.RestoreChanges(Storage.ReadBytes(FHardPath), False);
  end;
  FMachine.Mount(FDisk);
  ApplyLiveSettings;
end;

destructor TAmigaAdapter.Destroy;
begin
  Stop;
  FMachine.Free;
  FDisk.Free;
  FNames.Free;
  FWake.Free;
  FLock.Free;
  inherited;
end;

// History is local to the mounted disk. Include its writable sector image.
procedure TAmigaAdapter.TimeStep;
begin
  if not FRewind and (FMachine.FrameNumber mod 10 <> 0) then
    Exit;
  var Stream := TBytesStream.Create;
  try
    if FRewind then
    begin
      var Last := High(FHistory);
      Stream.WriteBuffer(FHistory[Last][0], Length(FHistory[Last]));
      Stream.Position := 0;
      SetLength(FHistory, Last);
    end;
    var State := TStateArchive.Create(Stream, FRewind, 1);
    try
      if (FDisk <> nil) and not FDisk.WriteProtected then
      begin
        var Bytes := FDisk.SavedImage;
        State.Field(Bytes[0], Length(Bytes));
        if FRewind then
          FDisk.LoadSavedImage(Bytes, True);
      end;
      FMachine.TransferState(State.Field, FRewind);
      var Keys: THostKeyboardKeys;
      for var I := Low(Keys) to High(Keys) do
        Keys[I] := FHostKeys[I] or FScreenKeys[I];
      State.Field(Keys, SizeOf(Keys));
      if FRewind then
        RestoreInput(Keys);
    finally
      State.Free;
    end;
    if not FRewind then
    begin
      var Total := Stream.Size;
      for var Item in FHistory do
        Inc(Total, Length(Item));
      while (Length(FHistory) > 0) and ((Length(FHistory) >= 60) or (Total > 64 * 1024 * 1024)) do
      begin
        Dec(Total, Length(FHistory[0]));
        Delete(FHistory, 0, 1);
      end;
      SetLength(FHistory, Length(FHistory) + 1);
      FHistory[High(FHistory)] := Copy(Stream.Bytes, 0, Stream.Size);
    end;
  finally
    Stream.Free;
  end;
end;

procedure TAmigaAdapter.Run;
var
  Audio: TPCMAudio;
  Frame: TEmulatorFrame;
  Samples: TArray<SmallInt>;
  Rate: TEmulationFrameRate;
begin
  Rate.Reset;
  Audio := nil;
  var Hints := TEmulationPerformanceHints.Create(20000000, AmigaCoreId);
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
          Enabled := FAudioEnabled and not FRewind and not FFast;
          Volume := FVolume;
          if not Paused then
          begin
            if FRewind and (Length(FHistory) = 0) then
              Paused := True
            else
            begin
              TimeStep;
              Frame.Pixels := nil;
              FMachine.RunFrame(Frame.Pixels, Frame.Width, Frame.Height, Samples);
              if FMachine.CPU.Halted <> 0 then
                raise EInvalidOp.Create('Amiga CPU halted');
              FrameRate := FMachine.FrameRate * IfThen(FFast and not FRewind, 4, 1);
              Frame.FrameNumber := FMachine.FrameNumber;
              Frame.FramesPerSecond := Rate.Sample;
              FFrame := Frame;
              FFresh := True;
            end;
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

procedure TAmigaAdapter.Start;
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

procedure TAmigaAdapter.Stop;
begin
  if FWorker = nil then
    Exit;
  FWorker.Terminate;
  FWake.SetEvent;
  FreeAndNil(FWorker);
  if (FHardPath <> '') and FMachine.Gayle.Disk.Dirty then
  try
    FStorage.WriteBytes(FHardPath, FMachine.Gayle.Disk.Changes);
  except
    on E: Exception do
      FError := E.Message;
  end;
  if (FDisk <> nil) and FDisk.Dirty and (FSavePath <> '') then
  try
    FStorage.WriteBytes(FSavePath, FDisk.SavedImage);
  except
    on E: Exception do
      FError := E.Message;
  end;
end;

function TAmigaAdapter.GetSystemId: string;
begin
  Result := AmigaSystemId;
end;

function TAmigaAdapter.GetName: string;
begin
  Result := 'Commodore Amiga';
end;

function TAmigaAdapter.GetConfig: IEmulatorConfig;
begin
  Result := FConfig;
end;

function TAmigaAdapter.GetSupportsSnapshots: Boolean;
begin
  Result := True;
end;

function TAmigaAdapter.GetHasCoinAcceptor: Boolean;
begin
  Result := False;
end;

procedure TAmigaAdapter.InsertCoin1;
begin
end;

procedure TAmigaAdapter.InsertCoin2;
begin
end;

function TAmigaAdapter.BootVirusName: string;
begin
  Result := '';
  if FDisk <> nil then
    Result := FDisk.BootVirusName;
end;

function TAmigaAdapter.GetSnapshotDirectory: string;
begin
  Result := FSnapshotDirectory;
end;

procedure TAmigaAdapter.SaveSnapshot(const Name: string);
begin
  Snapshot(Name, False);
end;

procedure TAmigaAdapter.LoadSnapshot(const Name: string);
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
    raise EReadError.Create('Amiga firmware or disk mismatch');
end;

procedure TAmigaAdapter.Snapshot(const Name: string; Loading: Boolean);
var
  NewMachine: TAmigaMachine;
  NewDisk: TAmigaDisk;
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
      raise EInvalidOp.Create('Amiga has not rendered a frame yet');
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
          NewMachine := TAmigaMachine.Create(FFirmware, FSlowKiB, FFastKiB, FNTSC, FModel);
          if FHardPath <> '' then
            NewMachine.Gayle.Attach(FInitialData);
          Machine := NewMachine;
        end;
        var Options := FSlowKiB + FFastKiB + Ord(FNTSC) + (Ord(FModel) shl 16);
        const HasPrefetch = $40000000;
        const HasAutoConfig = $20000000;
        var Expected := Options;
        if FModel <> A1200 then
          Options := Options or HasPrefetch;
        if FFastKiB > 0 then
          Options := Options or HasAutoConfig;
        State.Field(Options, SizeOf(Options));
        var LegacyFast := Options and HasAutoConfig = 0;
        if FFastKiB > 0 then
          Options := Options and not HasAutoConfig;
        if (Options <> Expected) and ((FModel = A1200) or (Options <> (Expected or HasPrefetch))) then
          raise EReadError.Create('Amiga model, memory or region mismatch');
        CheckImage(State, FFirmware);

        Index := FIndex;
        State.Field(Index, SizeOf(Index));
        if (Index < -1) or (Index >= FNames.Count) then
          raise EReadError.Create('Amiga snapshot disk unavailable');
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
              raise EReadError.Create('Mount the external Amiga disk before loading');
            DiskName := FNames[Index];
          end;
          CheckImage(State, DiskData);
          var Disk := FDisk;
          if State.Loading then
          begin
            NewDisk := TAmigaDisk.Create(DiskData);
            Disk := NewDisk;
            if not Disk.Preserved then
            begin
              SavePath := FStorage.GameSave(AmigaSystemId, DiskName, SnapshotIdentity(DiskData));
              Disk.WriteProtected := FProtectRaw;
            end;
          end;
          var ProtectedDisk := Disk.WriteProtected;
          State.Field(ProtectedDisk, SizeOf(ProtectedDisk));
          if ProtectedDisk <> Disk.WriteProtected then
            raise EReadError.Create('Incompatible Amiga disk state');
          if not Disk.Preserved then
          begin
            var Image := Disk.SavedImage;
            State.Field(Image[0], Length(Image));
            if State.Loading then
              Disk.LoadSavedImage(Image, not Disk.WriteProtected);
          end;
        end;
        if State.Loading then
          Machine.Mount(NewDisk);
        Machine.TransferState(State.Field, State.Loading, Options and HasPrefetch = 0, LegacyFast);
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
        if not Machine.ValidFrameSize(Frame.Width, Frame.Height) then
          raise EReadError.Create('Invalid Amiga snapshot frame');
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
      LoadCoreSnapshot(Path, AmigaCoreId, FInitialData, Transfer, FStorage);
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
      FHistory := nil;
      FSavePath := SavePath;
      FIndex := Index;
      FFrame := Frame;
      FFresh := Length(Frame.Pixels) > 0;
      RestoreInput(Keys);
    end
    else
    begin
      SaveCoreSnapshot(Path, AmigaCoreId, FInitialData, Transfer, FStorage);
      SaveSnapshotPreview(Path, Frame.Width, Frame.Height, Frame.Width, @Frame.Pixels[0], FStorage);
    end;
  finally
    NewMachine.Free;
    NewDisk.Free;
    FLock.Release;
  end;
end;

function TAmigaAdapter.IsPaused: Boolean;
begin
  FLock.Acquire;
  try
    Result := FPaused;
  finally
    FLock.Release;
  end;
end;

procedure TAmigaAdapter.Pause;
begin
  FLock.Acquire;
  try
    FPaused := True;
  finally
    FLock.Release;
  end;
end;

procedure TAmigaAdapter.Resume;
begin
  FLock.Acquire;
  try
    FPaused := False;
  finally
    FLock.Release;
  end;
  FWake.SetEvent;
end;

procedure TAmigaAdapter.Reset;
begin
  ClearInput;
  FLock.Acquire;
  try
    FHistory := nil;
    FMachine.Reset;
    FFrame := Default(TEmulatorFrame);
    FFresh := False;
    FPaused := False;
  finally
    FLock.Release;
  end;
end;

procedure TAmigaAdapter.ApplyLiveSettings;
begin
  FLock.Acquire;
  try
    FAudioEnabled := FConfig.AudioEnabled;
    FVolume := EnsureRange(FConfig.AudioVolume, 0, 1);
  finally
    FLock.Release;
  end;
end;

procedure TAmigaAdapter.ApplyInputPorts(const Ports: TCoreInputPorts);
begin
  ClearInput;
  FPorts := Ports;
end;

function TAmigaAdapter.GetHasKeyboard: Boolean;
begin
  Result := FPorts.KeyboardEnabled;
end;

procedure TAmigaAdapter.KeyChange(Code: Byte; Pressed: Boolean);
const
  Rows: array[0..3] of string = ('1234567890', 'QWERTYUIOP', 'ASDFGHJKL', 'ZXCVBNM');
  Base: array[0..3] of Byte = (1, $10, $20, $31);
begin
  var Scan := Byte($FF);
  for var I := 0 to 3 do
  begin
    var P := Pos(Char(Code), Rows[I]);
    if P > 0 then
      Scan := Base[I] + P - 1;
  end;
  case Code of
    vkF1..vkF10:
      Scan := Code - vkF1 + $50;
    vkF11:
      Scan := $5F;
    vkEscape:
      Scan := $45;
    vkMinus:
      Scan := $0B;
    vkEqual:
      Scan := $0C;
    vkBack:
      Scan := $41;
    vkTab:
      Scan := $42;
    vkLeftBracket:
      Scan := $1A;
    vkRightBracket:
      Scan := $1B;
    vkReturn:
      Scan := $44;
    vkControl, vkLControl, vkRControl:
      Scan := $63;
    vkSemicolon:
      Scan := $29;
    vkQuote:
      Scan := $2A;
    vkShift, vkLShift:
      Scan := $60;
    vkBackslash:
      Scan := $0D;
    vkComma:
      Scan := $38;
    vkPeriod:
      Scan := $39;
    vkSlash:
      Scan := $3A;
    vkRShift:
      Scan := $61;
    vkMenu, vkLMenu:
      Scan := $64;
    vkRMenu:
      Scan := $65;
    vkSpace:
      Scan := $40;
    vkCapital:
      Scan := $62;
    vkUp:
      Scan := $4C;
    vkDown:
      Scan := $4D;
    vkRight:
      Scan := $4E;
    vkLeft:
      Scan := $4F;
    vkDelete:
      Scan := $46;
    vkDivide:
      Scan := $5C;
    vkMultiply:
      Scan := $5D;
    vkAdd:
      Scan := $5E;
    vkSubtract:
      Scan := $4A;
    vkDecimal:
      Scan := $3C;
    vkNumpad0:
      Scan := $0F;
    vkNumpad1..vkNumpad9:
      Scan := $1D + ((Code - vkNumpad1) div 3) * 16 + (Code - vkNumpad1) mod 3;
  end;
  if Scan = $FF then
    Exit;
  FMachine.Key(Scan, Pressed);
end;

procedure TAmigaAdapter.RestoreInput(const Keys: THostKeyboardKeys);
begin
  for var I := Low(Keys) to High(Keys) do
  begin
    var Down := FPorts.KeyboardEnabled and (FHostKeys[I] or FScreenKeys[I]);
    if Keys[I] <> Down then
      KeyChange(I, Down);
  end;
  SetGamepadInput(FInput);
end;

procedure TAmigaAdapter.SetKeyState(Code: UInt32; Pressed: Boolean);
begin
  if (Code = vkF7) or (Code = vkF10) then
  begin
    FLock.Acquire;
    try
      if Code = vkF7 then
        FRewind := Pressed
      else
        FFast := Pressed;
    finally
      FLock.Release;
    end;
    Exit;
  end;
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

procedure TAmigaAdapter.SetScreenKeys(const Keys: THostKeyboardKeys);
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

procedure TAmigaAdapter.SendMouseDelta(DX, DY: Integer; Buttons: Byte);
begin
  FLock.Acquire;
  try
    FMachine.Mouse(DX, DY, Buttons);
  finally
    FLock.Release;
  end;
end;

procedure TAmigaAdapter.SetGamepadInput(const Input: TEmulatorInput);
begin
  var B := Input.Buttons;
  if SameText(FPorts.Devices[0], 'none') then
    B := [];
  FLock.Acquire;
  try
    FInput := Input;
    FMachine.Joystick(Ord(TEmulatorButton.Up in B) or (Ord(TEmulatorButton.Down in B) shl 1) or
      (Ord(TEmulatorButton.Left in B) shl 2) or (Ord(TEmulatorButton.Right in B) shl 3) or
      (Ord(TEmulatorButton.A in B) shl 7));
  finally
    FLock.Release;
  end;
end;

procedure TAmigaAdapter.ClearInput;
begin
  SetKeyState(vkF7, False);
  SetKeyState(vkF10, False);
  SetScreenKeys(Default(THostKeyboardKeys));
  for var I := 0 to 255 do
    if FHostKeys[I] then
      SetKeyState(I, False);
  SetGamepadInput(Default(TEmulatorInput));
  SendMouseDelta(0, 0, 0);
end;

function TAmigaAdapter.GetInputState: TEmulatorInput;
begin
  Result := FInput;
end;

function TAmigaAdapter.TryGetFrame(out Frame: TEmulatorFrame): Boolean;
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

function TAmigaAdapter.TakeError: string;
begin
  FLock.Acquire;
  try
    Result := FError;
    FError := '';
  finally
    FLock.Release;
  end;
end;

function TAmigaAdapter.TakeAudioError: string;
begin
  FLock.Acquire;
  try
    Result := FAudioError;
    FAudioError := '';
  finally
    FLock.Release;
  end;
end;

function TAmigaAdapter.GetDiscCount: Integer;
begin
  Result := FNames.Count;
end;

function TAmigaAdapter.GetDiscName(Index: Integer): string;
begin
  Result := FNames[Index];
end;

function TAmigaAdapter.GetDiscIndex: Integer;
begin
  Result := FIndex;
end;

procedure TAmigaAdapter.MountImage(const Data: TBytes; const Name: string; Index: Integer);
begin
  var Disk := TAmigaDisk.Create(Data);
  try
    var Path := '';
    if not Disk.Preserved then
    begin
      Path := FStorage.GameSave(AmigaSystemId, Name, SnapshotIdentity(Data));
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

procedure TAmigaAdapter.ReplaceDisk(NewDisk: TAmigaDisk; Index: Integer; const SavePath, DiskName: string; const Data: TBytes);
begin
  FLock.Acquire;
  try
    if (FDisk <> nil) and FDisk.Dirty and (FSavePath <> '') then
      FStorage.WriteBytes(FSavePath, FDisk.SavedImage);
    if FMachine <> nil then
      FMachine.Mount(NewDisk);
    FHistory := nil;
    FSavePath := SavePath;
    FDiskData := Data;
    FDiskName := DiskName;
    FDisk.Free;
    FDisk := NewDisk;
    FIndex := Index;
  finally
    FLock.Release;
  end;
end;

function TAmigaAdapter.ReadDisc(Index: Integer; out Data: TBytes): Boolean;
begin
  var Name := FNames[Index];
  var Entry := -1;
  if FArchive <> nil then
    Entry := FArchive.FindName(Name);
  if (Index = 0) and (FHardPath = '') then
    Data := FInitialData
  else if Entry >= 0 then
  begin
    if FArchive.Entries[Entry].Size > AmigaDiskLimit then
      raise EReadError.Create('Amiga disk is too large');
    FArchive.Read(Entry, Data);
  end
  else
    Exit(False);
  Result := True;
end;

procedure TAmigaAdapter.ChangeDisc(Index: Integer);
begin
  if (Index = FIndex) or (Index < 0) or (Index >= FNames.Count) then
    Exit;
  var Data: TBytes;
  if ReadDisc(Index, Data) then
    MountImage(Data, FNames[Index], Index)
  else
    OpenDisc(FNames[Index]);
end;

procedure TAmigaAdapter.OpenDisc(const Location: string);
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
        if not Entry.IsDirectory and AmigaMedia(Entry.Name, Entry.Size) then
        begin
          Member := I;
          Break;
        end;
      end;
      if Member < 0 then
        raise EReadError.Create('No Amiga disk in archive');
      Name := Container.Entries[Member].Name;
      Container.Read(Member, Data);
    end
    else if AmigaMedia(Name, Stream.Size) then
      Data := ReadRomData(Stream, AmigaDiskLimit)
    else
      raise EReadError.Create('Select an ADF or IPF for DF0.');
  finally
    Stream.Free;
  end;
  if Index < 0 then
    Index := FNames.Count;
  MountImage(Data, Name, Index);
  if Index = FNames.Count then
    FNames.Add(Location);
end;

procedure TAmigaAdapter.EjectDisc;
begin
  ReplaceDisk(nil, -1, '', '', nil);
end;

end.

