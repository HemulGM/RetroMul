unit Core.Storage;

interface

uses
  System.SysUtils, System.Classes, System.IniFiles, Core.Storage.Types
  {$IFDEF IOS}, iOSapi.Foundation{$ENDIF};

const
  ROM_EXTENSION_BIN = '.bin';
  ROM_EXTENSION_M3U = '.m3u';
  ROM_EXTENSION_CUE = '.cue';
  ROM_EXTENSION_ISO = '.iso';
  ROM_EXTENSION_GDI = '.gdi';

type
  TStorageFile = Core.Storage.Types.TStorageFile;

  TStorageSnapshot = Core.Storage.Types.TStorageSnapshot;

  TStorageSelection = Core.Storage.Types.TStorageSelection;

  TStorageSelectionCallback = Core.Storage.Types.TStorageSelectionCallback;

  IStoragePicker = Core.Storage.Types.IStoragePicker;

  IStorage = Core.Storage.Types.IStorage;

  // Short-lived view for probing several optional files in one directory.
  TStorageFolder = record
  private
    FStorage: IStorage;
    FLocation: string;
    FItems, FFolders: TArray<TStorageFile>;
    FListed, FFoldersListed: Boolean;
    function ListEntries(Directories: Boolean; Recursive: Boolean = False): TArray<TStorageFile>;
  public
    class function Open(const Storage: IStorage; const Location: string): TStorageFolder; static;
    class function ForMedia(const Storage: IStorage; const RomName, SystemId: string): TStorageFolder; static;
    function ContainingDocument(const Document: string): TStorageFolder;
    function Files: TArray<TStorageFile>;
    function FindFile(const Name: string): string;
    function FindArchive(const BaseName: string): string;
    function FindFolder(const Name: string): string;
  end;

  // Keep the display name and opaque location together for the entire scan.
  TRomFolderIndex = record
  private
    FItems: TArray<TStorageFile>;
  public
    class function Read(const Storage: IStorage; const Location: string): TRomFolderIndex; static;
    function Find(const SystemId: string): string;
  end;

  TStorage = class(TInterfacedObject, IStorage)
  private
    FRoot: string;
    FPicker: IStoragePicker;
    FCheckRomFileSize: Boolean;
    FMaxRomFileSize: Int64;
    function GetRoot: string;
    function GetCheckRomFileSize: Boolean;
    procedure SetCheckRomFileSize(Value: Boolean);
    function GetMaxRomFileSize: Int64;
    procedure SetMaxRomFileSize(Value: Int64);
  public
    constructor Create(const Root: string = ''; const Picker: IStoragePicker = nil);
    class function Default: IStorage; static;
    // Keep the returned scope alive on the calling thread during loading.
    class function BeginReadCancellation(const CheckCancelled: TProc): IInterface; static;
    class procedure CheckReadCancelled; static;
    // Opens an independent cursor on the same immutable local file when supported.
    // The caller owns the result. Other stream types return nil.
    class function TryOpenIndependentRead(Input: TStream): TStream; static;
    // Construction-only, thread-local scope. Retained config paths outlive it.
    class function BeginGameSettings(const Storage: IStorage; const RomName: string): IInterface; static;
    function RomFolder(const SystemId: string): string;
    procedure SetRomFolder(const SystemId, Value: string);
    function DetectRomFolder(const Location, SystemId: string): string;
    function OpenRead(const Location: string): TStream; virtual;
    function OpenWrite(const Location: string): TStream;
    function Exists(const Location: string): Boolean;
    function ModifiedTime(const Location: string): TDateTime;
    function FolderExists(const Location: string): Boolean;
    procedure EnsureFolder(const Location: string);
    function Files(const Location: string; Recursive: Boolean = False): TArray<string>;
    function Folders(const Location: string): TArray<string>;
    procedure Delete(const Location: string);
    procedure Replace(const Source, Target: string);
    procedure WriteAtomic(const Location: string; Stream: TStream);
    function ReadBytes(const Location: string): TBytes;
    procedure WriteBytes(const Location: string; const Data: TBytes);
    function ReadText(const Location: string): string;
    function ConfigFile(const SystemId: string): string;
    function ReadConfig(const Location: string): TMemIniFile;
    procedure WriteConfig(Ini: TMemIniFile);
    function SaveRoot: string;
    function SnapshotRoot: string;
    function ScreenshotFile(const RomName: string): string;
    function TemporaryFile(const Extension: string): string;
    function GamePath(const Root, RomName, Identity, Extension: string): string;
    function GameSave(const SystemId, RomName, Identity: string): string;
    function GameSnapshots(const SystemId, RomName, Identity: string): string;
    function Snapshots(const SystemId, RomName, Identity: string): TArray<TStorageSnapshot>;
    function Roms(const SystemId: string): TArray<TStorageFile>;
    function Describe(const Location: string): TStorageFile;
    procedure SelectRom(const Callback: TStorageSelectionCallback);
    property CheckRomFileSize: Boolean read GetCheckRomFileSize write SetCheckRomFileSize;
    property MaxRomFileSize: Int64 read GetMaxRomFileSize write SetMaxRomFileSize;
  end;

{$IFDEF IOS}
// Keep document-provider grants alive for cores and restore them on next launch.
function RememberIOSDocumentURL(const URL: NSURL): string;
{$ENDIF}

function ReadRomData(Stream: TStream; MaxSize: Integer = 64 * 1024 * 1024): TBytes;

function GameConfigFile(const Storage: IStorage; const SystemId, RomName: string): string;

function NativeStoragePath(const Location: string): string;

function SameStorageDocument(const Left, Right: string): Boolean;

function LocalParentFolder(const Location: string): string;

function FindRomCompanion(const Storage: IStorage; const RomName, PlatformFolder: string; const Names: array of string): string;

implementation

uses
  Core.PlatformServices, System.IOUtils, System.StrUtils,
  System.Generics.Collections, Core.Platforms, Core.CD.Disc, Core.CD.Physical,
  Core.MediaArchive,
  {$IFDEF ANDROID}
  Core.Storage.Android, Androidapi.JNIBridge, {$ENDIF}
  {$IFDEF IOS} Macapi.Helpers, {$ENDIF}
  {$IFDEF MSWINDOWS} Winapi.Windows, {$ELSE} Posix.Stdio, Posix.Unistd, {$ENDIF}
  System.Types, System.Hash;

const
  DEFAULT_MAX_ROM_FILE_SIZE = 64 * 1024 * 1024;

type
  TGameSettingsScope = class(TInterfacedObject)
  private
    FPrevious: TGameSettingsScope;
  public
    Root, RomName: string;
    constructor Create(const Storage: IStorage; const Game: string);
    destructor Destroy; override;
  end;

  TReadCancellationScope = class(TInterfacedObject)
  private
    FPrevious: TReadCancellationScope;
  public
    CheckCancelled: TProc;
    constructor Create(const Check: TProc);
    destructor Destroy; override;
  end;

  {$IFDEF MSWINDOWS}
  TStorageHandleStream = class(THandleStream)
  public
    destructor Destroy; override;
  end;
  {$ENDIF}

  TCancellableReadStream = class(TStream)
  private
    FSource: TStream;
    FCheckCancelled: TProc;
  protected
    function GetSize: Int64; override;
  public
    constructor Create(Source: TStream; const Check: TProc);
    destructor Destroy; override;
    function Read(var Buffer; Count: Longint): Longint; override;
    function Write(const Buffer; Count: Longint): Longint; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; override;
  end;

threadvar
  ReadCancellationScope: TReadCancellationScope;
  GameSettingsScope: TGameSettingsScope;

function GameConfigPath(const Root, ConfigPath, RomName: string): string;
begin
  var Identity := THashSHA2.GetHashString(RomName);
  Result := TPath.Combine(TPath.Combine(TPath.Combine(Root, 'game-settings'), Identity), TPath.GetFileName(ConfigPath));
end;

function GameConfigFile(const Storage: IStorage; const SystemId, RomName: string): string;
begin
  if RomName = '' then
    raise EArgumentException.Create('Game location is empty');
  Result := GameConfigPath(Storage.Root, Storage.ConfigFile(SystemId), RomName);
end;

constructor TGameSettingsScope.Create(const Storage: IStorage; const Game: string);
begin
  inherited Create;
  var ActualStorage := Storage;
  if ActualStorage = nil then
    ActualStorage := TStorage.Default;
  Root := ActualStorage.Root;
  RomName := Game;
  FPrevious := GameSettingsScope;
  GameSettingsScope := Self;
end;

destructor TGameSettingsScope.Destroy;
begin
  GameSettingsScope := FPrevious;
  inherited;
end;

class function TStorage.BeginGameSettings(const Storage: IStorage; const RomName: string): IInterface;
begin
  Result := TGameSettingsScope.Create(Storage, RomName);
end;

function ReadRomData(Stream: TStream; MaxSize: Integer): TBytes;
begin
  if Stream = nil then
    raise EArgumentNilException.Create('Stream');

  var Buffer: array[0..65535] of Byte;
  var Memory := TMemoryStream.Create;
  try
    while True do
    begin
      var Count := Stream.Read(Buffer, SizeOf(Buffer));
      if Count = 0 then
        Break;

      if Memory.Size + Count > MaxSize then
        raise EReadError.CreateFmt('ROM exceeds %d bytes', [MaxSize]);

      Memory.WriteBuffer(Buffer, Count);
    end;
    SetLength(Result, Memory.Size);
    if Length(Result) > 0 then
      Move(Memory.Memory^, Result[0], Length(Result));
  finally
    Memory.Free;
  end;
end;

constructor TReadCancellationScope.Create(const Check: TProc);
begin
  inherited Create;
  CheckCancelled := Check;
  FPrevious := ReadCancellationScope;
  ReadCancellationScope := Self;
end;

destructor TReadCancellationScope.Destroy;
begin
  ReadCancellationScope := FPrevious;
  inherited;
end;

constructor TCancellableReadStream.Create(Source: TStream; const Check: TProc);
begin
  inherited Create;
  FSource := Source;
  FCheckCancelled := Check;
end;

destructor TCancellableReadStream.Destroy;
begin
  FSource.Free;
  inherited;
end;

function TCancellableReadStream.GetSize: Int64;
begin
  FCheckCancelled();
  Result := FSource.Size;
end;

function TCancellableReadStream.Read(var Buffer; Count: Longint): Longint;
begin
  FCheckCancelled();
  Result := FSource.Read(Buffer, Count);
end;

function TCancellableReadStream.Write(const Buffer; Count: Longint): Longint;
begin
  raise EWriteError.Create('Read-only stream');
end;

function TCancellableReadStream.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  FCheckCancelled();
  Result := FSource.Seek(Offset, Origin);
end;

class function TStorage.BeginReadCancellation(const CheckCancelled: TProc): IInterface;
begin
  Result := TReadCancellationScope.Create(CheckCancelled);
end;

class procedure TStorage.CheckReadCancelled;
begin
  if (ReadCancellationScope <> nil) and Assigned(ReadCancellationScope.CheckCancelled) then
    ReadCancellationScope.CheckCancelled();
end;

{$IFDEF IOS}
type
  TIOSDocumentGrant = record
    OriginalPath, CurrentPath: string;
    URL: NSURL;
    Scoped: Boolean;
  end;

var
  IOSDocumentGrants: TList<TIOSDocumentGrant>;
  IOSGrantsLoaded: Boolean;

function IOSBookmarkFile: string;
begin
  Result := TPath.Combine(TPath.GetHomePath, 'Library/Application Support/RetroMul/document-access.ini');
end;

procedure LoadIOSDocumentGrants;
begin
  // Called under the grants monitor, including before the first worker starts.
  if IOSGrantsLoaded then
    Exit;
  IOSGrantsLoaded := True;
  var Ini := TMemIniFile.Create(IOSBookmarkFile, TEncoding.UTF8);
  var Sections := TStringList.Create;
  try
    var Updated := False;
    Ini.ReadSections(Sections);
    for var Section in Sections do
    try
      var Data := TNSData.Wrap(TNSData.Alloc.initWithBase64EncodedString(
          StrToNSStr(Ini.ReadString(Section, 'Bookmark', '')), 0));
      if Data = nil then
        Continue;
      var Stale := False;
      var URL := TNSURL.Wrap(TNSURL.OCClass.URLByResolvingBookmarkData(Data,
          NSURLBookmarkResolutionWithoutUI, nil, @Stale, nil));
      if URL = nil then
        Continue;
      var Grant := Default(TIOSDocumentGrant);
      Grant.URL := URL;
      Grant.Scoped := URL.startAccessingSecurityScopedResource;
      Grant.CurrentPath := NSStrToStr(URL.path);
      if not Grant.Scoped and not TFile.Exists(Grant.CurrentPath) and
        not TDirectory.Exists(Grant.CurrentPath) then
        Continue;
      Grant.OriginalPath := Ini.ReadString(Section, 'Path', Grant.CurrentPath);
      IOSDocumentGrants.Add(Grant);
      if Stale then
      begin
        Data := URL.bookmarkDataWithOptions(NSURLBookmarkCreationMinimalBookmark, nil, nil, nil);
        if Data <> nil then
        begin
          Ini.WriteString(Section, 'Bookmark', NSStrToStr(Data.base64EncodedStringWithOptions(0)));
          Updated := True;
        end;
      end;
    except
      // A removed document must not prevent opening other games or choosing again.
    end;
    if Updated then
      Ini.UpdateFile;
  finally
    Sections.Free;
    Ini.Free;
  end;
end;

function RememberIOSDocumentURL(const URL: NSURL): string;
begin
  if URL = nil then
    raise EArgumentNilException.Create('Document URL');
  Result := NSStrToStr(URL.path);
  if Result = '' then
    raise EInOutError.Create('The document picker returned an empty path');
  TMonitor.Enter(IOSDocumentGrants);
  try
    LoadIOSDocumentGrants;
    for var Existing in IOSDocumentGrants do
      if (Result = Existing.CurrentPath) or
        Result.StartsWith(IncludeTrailingPathDelimiter(Existing.CurrentPath)) then
      begin
        Result := Existing.OriginalPath + Result.Substring(Length(Existing.CurrentPath));
        Exit;
      end;
    var Grant := Default(TIOSDocumentGrant);
    Grant.OriginalPath := Result;
    Grant.CurrentPath := Result;
    Grant.URL := URL;
    Grant.Scoped := URL.startAccessingSecurityScopedResource;
    try
      if not Grant.Scoped and not TFile.Exists(Result) and not TDirectory.Exists(Result) then
        raise EInOutError.Create('Cannot access the selected document. Please choose it again.');
      var Data := URL.bookmarkDataWithOptions(NSURLBookmarkCreationMinimalBookmark, nil, nil, nil);
      if Data = nil then
        raise EInOutError.Create('Cannot preserve access to the selected document');
      ForceDirectories(ExtractFilePath(IOSBookmarkFile));
      var Ini := TMemIniFile.Create(IOSBookmarkFile, TEncoding.UTF8);
      try
        var Section := THashSHA2.GetHashString(Result);
        Ini.WriteString(Section, 'Path', Result);
        Ini.WriteString(Section, 'Bookmark', NSStrToStr(Data.base64EncodedStringWithOptions(0)));
        Ini.UpdateFile;
      finally
        Ini.Free;
      end;
      IOSDocumentGrants.Add(Grant);
    except
      if Grant.Scoped then
        URL.stopAccessingSecurityScopedResource;
      raise;
    end;
  finally
    TMonitor.Exit(IOSDocumentGrants);
  end;
end;

function IOSGrantedPath(const Location: string; ToNative: Boolean): string;
begin
  Result := Location;
  TMonitor.Enter(IOSDocumentGrants);
  try
    LoadIOSDocumentGrants;
    var BestLength := 0;
    for var Grant in IOSDocumentGrants do
    begin
      var Source := Grant.OriginalPath;
      var Target := Grant.CurrentPath;
      if not ToNative then
      begin
        Source := Grant.CurrentPath;
        Target := Grant.OriginalPath;
      end;
      if (Length(Source) > BestLength) and
        ((Location = Source) or Location.StartsWith(IncludeTrailingPathDelimiter(Source))) then
      begin
        BestLength := Length(Source);
        Result := Target + Location.Substring(BestLength);
      end;
    end;
  finally
    TMonitor.Exit(IOSDocumentGrants);
  end;
end;
{$ENDIF}

function NativeStoragePath(const Location: string): string;
begin
  {$IFDEF MSWINDOWS}
  Result := Location.Replace('/', '\');
  if Result.StartsWith('\\?\') then
    Exit;

  Result := ExpandFileName(Result);
  if Result.StartsWith('\\') then
    Result := '\\?\UNC\' + Copy(Result, 3, MaxInt)
  else
    Result := '\\?\' + Result;
  {$ELSE}
  {$IFDEF IOS}
  Result := IOSGrantedPath(Location, True);
  {$ELSE}
  Result := Location;
  {$ENDIF}
  {$ENDIF}
end;

function LogicalStoragePath(const Location: string): string;
begin
  Result := Location;
  {$IFDEF IOS}
  Result := IOSGrantedPath(Location, False);
  {$ENDIF}
  {$IFDEF MSWINDOWS}
  if Result.StartsWith('\\?\UNC\', True) then
    Result := '\\' + Copy(Result, 9, MaxInt)
  else if Result.StartsWith('\\?\') then
    Result := Copy(Result, 5, MaxInt);
  {$ENDIF}
end;

function SafeName(const Value: string): string;
begin
  Result := Value.Trim;
  if (Result = '') or (Result = '.') or (Result = '..') or
    (Pos('/', Result) > 0) or (Pos('\', Result) > 0) or (Pos(':', Result) > 0) then
    raise EArgumentException.Create('Invalid storage name: ' + Value);
end;

{ TStorage }

constructor TStorage.Create(const Root: string; const Picker: IStoragePicker);
begin
  inherited Create;
  FCheckRomFileSize := True;
  FMaxRomFileSize := DEFAULT_MAX_ROM_FILE_SIZE;
  FRoot := Root;
  if FRoot = '' then
  begin
    FRoot := TPath.GetDocumentsPath;
    if (FRoot = '') or not TPath.IsPathRooted(FRoot) then
      FRoot := TPath.GetHomePath;
    if (FRoot = '') or not TPath.IsPathRooted(FRoot) then
      raise EInOutError.Create('Cannot determine storage directory');

    FRoot := TPath.Combine(FRoot, 'RetroMul');
  end;
  FRoot := ExpandFileName(FRoot);
  FPicker := Picker;
  var Ini := ReadConfig(ConfigFile('config'));
  try
    // Migrate the former root once; only individual platform folders persist.
    var LegacyRoot := Ini.ReadString('General', 'Path', '');
    if LegacyRoot <> '' then
    begin
      var Index := TRomFolderIndex.Read(Self, LegacyRoot);
      for var platform in TPlatformRegistry.All do
        if not Ini.ValueExists('RomFolders', platform.Id) then
          Ini.WriteString('RomFolders', platform.Id, Index.Find(platform.Id));
      Ini.DeleteKey('General', 'Path');
      WriteConfig(Ini);
    end;
  finally
    Ini.Free;
  end;
end;

class function TStorage.Default: IStorage;
begin
  // Independent instances avoid mutable global settings shared between workers.
  Result := TStorage.Create;
end;

function TStorage.GetRoot: string;
begin
  Result := FRoot;
end;

function TStorage.RomFolder(const SystemId: string): string;
begin
  var platform := TPlatformRegistry.Require(SystemId);
  var Ini := ReadConfig(ConfigFile('config'));
  try
    Result := Ini.ReadString('RomFolders', platform.Id, '').Trim;
    if (Result = '') and (platform.SharedRomFolder <> '') then
      Result := Ini.ReadString('RomFolders', platform.SharedRomFolder, '').Trim;
    {$IFDEF IOS}
    // An app update can move the iOS container. Resolve bundled user folders
    // from today's Documents path and respect explicitly cleared settings.
    if (Result = '') and not Ini.ValueExists('RomFolders', platform.Id) then
    begin
      var LocalFolder := TPath.Combine(TPath.Combine(FRoot, 'ROMs'), platform.Id);
      if TDirectory.Exists(LocalFolder) then
        Result := LocalFolder;
    end;
    {$ENDIF}
  finally
    Ini.Free;
  end;
end;

function SameStorageDocument(const Left, Right: string): Boolean;
begin
  {$IFDEF ANDROID}
  if Left.StartsWith('content://', True) then
    Exit(TAndroidStorage.SameDocument(Left, Right));
  {$ENDIF}
  Result := Left = Right;
end;

function LocalParentFolder(const Location: string): string;
begin
  // A document ID is opaque. It cannot grant access to a parent directory.
  if Location.StartsWith('content://', True) then
    Exit('');
  Result := ExtractFilePath(Location);
end;

class function TStorageFolder.Open(const Storage: IStorage; const Location: string): TStorageFolder;
begin
  Result := Default(TStorageFolder);
  Result.FStorage := Storage;
  Result.FLocation := Location;
end;

class function TStorageFolder.ForMedia(const Storage: IStorage; const RomName, SystemId: string): TStorageFolder;
begin
  if RomName.StartsWith('content://', True) then
    Result := Open(Storage, Storage.RomFolder(SystemId))
  else
    Result := Open(Storage, ExtractFilePath(RomName.Replace('/', PathDelim)));
end;

function TStorageFolder.ListEntries(Directories, Recursive: Boolean): TArray<TStorageFile>;
begin
  if FLocation = '' then
    Exit(nil);
  {$IFDEF ANDROID}
  if (FStorage is TStorage) and FLocation.StartsWith('content://', True) then
  begin
    // Keep display names and URIs from one cursor. A stale folder grant must
    // not prevent using embedded firmware or opening an unrelated document.
    try
      Exit(TAndroidStorage.Enumerate(FLocation, Recursive, Directories));
    except
      on E: EJNI do
        if E.Message.Contains('SecurityException') or E.Message.Contains('FileNotFoundException') then
          Exit(nil)
        else
          raise;
    end;
  end;
  {$ENDIF}
  var Paths: TArray<string>;
  if Directories then
    Paths := FStorage.Folders(FLocation)
  else
    Paths := FStorage.Files(FLocation, Recursive);
  SetLength(Result, Length(Paths));
  for var I := 0 to High(Paths) do
    Result[I] := FStorage.Describe(Paths[I]);
end;

function TStorageFolder.ContainingDocument(const Document: string): TStorageFolder;
begin
  // Only the platform tree is relevant. Never guess a parent URI or search
  // every other platform when a nested game has no adjacent firmware.
  if not Document.StartsWith('content://', True) or not FLocation.StartsWith('content://', True) then
    Exit(Self);
  for var Item in Files do
    if SameStorageDocument(Item.Location, Document) then
      Exit(Self);
  Result := Default(TStorageFolder);
  var All := ListEntries(False, True);
  for var Source in All do
    if SameStorageDocument(Source.Location, Document) then
    begin
      var Prefix := Source.RelativePath.Substring(0, Length(Source.RelativePath) - Length(Source.Name));
      Result := Self;
      var Count := 0;
      for var I := 0 to High(All) do
        if All[I].RelativePath = Prefix + All[I].Name then
        begin
          All[Count] := All[I];
          Inc(Count);
        end;
      SetLength(All, Count);
      Result.FItems := All;
      Exit;
    end;
end;

function TStorageFolder.Files: TArray<TStorageFile>;
begin
  if not FListed then
  begin
    FItems := ListEntries(False);
    FListed := True;
  end;
  Result := FItems;
end;

function TStorageFolder.FindFile(const Name: string): string;
begin
  Result := '';
  if (FLocation = '') or (Name = '') then
    Exit;
  if FLocation.StartsWith('content://', True) then
  begin
    for var Item in Files do
      if Item.Name = Name then
        Exit(Item.Location)
      else if (Result = '') and SameText(Item.Name, Name) then
        Result := Item.Location;
    Exit;
  end;
  var Path := TPath.Combine(FLocation, Name);
  if FStorage.Exists(Path) then
    Result := Path;
end;

function TStorageFolder.FindFolder(const Name: string): string;
begin
  Result := '';
  if (FLocation = '') or (Name = '') then
    Exit;
  if FLocation.StartsWith('content://', True) then
  begin
    if not FFoldersListed then
    begin
      FFolders := ListEntries(True);
      FFoldersListed := True;
    end;
    for var Item in FFolders do
      if SameText(Item.Name, Name) then
        Exit(Item.Location);
  end
  else
  begin
    var Path := TPath.Combine(FLocation, Name);
    if FStorage.FolderExists(Path) then
      Result := Path;
  end;
end;

function TStorageFolder.FindArchive(const BaseName: string): string;
begin
  for var Extension in MediaArchiveExtensions do
  begin
    Result := FindFile(BaseName + Extension);
    if Result <> '' then
      Exit;
  end;
  Result := '';
end;

function FindRomCompanion(const Storage: IStorage; const RomName, PlatformFolder: string; const Names: array of string): string;
begin
  var local := TStorageFolder.Open(Storage, LocalParentFolder(RomName));
  var platform := TStorageFolder.Open(Storage, PlatformFolder);
  // Filename priority precedes directory priority for disc BIOS aliases.
  for var Name in Names do
  begin
    Result := local.FindFile(Name);
    if Result = '' then
      Result := platform.FindFile(Name);
    if Result <> '' then
      Exit;
  end;
  Result := '';
end;

class function TRomFolderIndex.Read(const Storage: IStorage; const Location: string): TRomFolderIndex;
begin
  {$IFDEF ANDROID}
  if Location.StartsWith('content://', True) then
  begin
    // The child cursor already includes DISPLAY_NAME. Describing each URI
    // separately would require a provider round trip for every comparison.
    Result.FItems := TAndroidStorage.Enumerate(Location, False, True);
    Exit;
  end;
  {$ENDIF}
  var Children := Storage.Folders(Location);
  SetLength(Result.FItems, Length(Children));
  for var I := 0 to High(Children) do
  begin
    Result.FItems[I].Location := Children[I];
    Result.FItems[I].Name := ExtractFileName(ExcludeTrailingPathDelimiter(Children[I]));
  end;
end;

function TRomFolderIndex.Find(const SystemId: string): string;
begin
  // Alias order is significant: prefer a platform's own folder.
  var platform := TPlatformRegistry.Require(SystemId);
  for var Alias in platform.DetectableFolderNames do
    for var Child in FItems do
      if SameText(Child.Name, Alias) then
        Exit(Child.Location);
  Result := '';
end;

function TStorage.DetectRomFolder(const Location, SystemId: string): string;
begin
  Result := TRomFolderIndex.Read(Self, Location).Find(SystemId);
end;

function TStorage.GetCheckRomFileSize: Boolean;
begin
  Result := FCheckRomFileSize;
end;

procedure TStorage.SetCheckRomFileSize(Value: Boolean);
begin
  FCheckRomFileSize := Value;
end;

function TStorage.GetMaxRomFileSize: Int64;
begin
  Result := FMaxRomFileSize;
end;

procedure TStorage.SetMaxRomFileSize(Value: Int64);
begin
  if Value <= 0 then
    raise EArgumentOutOfRangeException.Create('MaxRomFileSize must be positive (bytes)');

  FMaxRomFileSize := Value;
end;

procedure TStorage.SetRomFolder(const SystemId, Value: string);
begin
  var Ini := ReadConfig(ConfigFile('config'));
  try
    Ini.WriteString('RomFolders', TPlatformRegistry.Require(SystemId).Id, Value.Trim);
    Ini.DeleteKey('General', 'Path');
    WriteConfig(Ini);
  finally
    Ini.Free;
  end;
end;

{$IFDEF MSWINDOWS}
function ReopenStorageFile(Original: THandle; DesiredAccess, ShareMode, Flags: DWORD): THandle; stdcall; external kernel32 name 'ReOpenFile';

destructor TStorageHandleStream.Destroy;
begin
  CloseHandle(Handle);
  inherited;
end;
{$ENDIF}

class function TStorage.TryOpenIndependentRead(Input: TStream): TStream;
begin
  Result := nil;
  {$IFDEF MSWINDOWS}
  var Check: TProc;
  if Input is TCancellableReadStream then
  begin
    Check := TCancellableReadStream(Input).FCheckCancelled;
    Check();
    Input := TCancellableReadStream(Input).FSource;
  end;
  if (Input = nil) or (Input.ClassType <> TFileStream) then
    Exit;
  // ReOpenFile keeps file identity and gets its own position. Deny concurrent
  // writers, as for a normal read opened by this storage.
  var Handle := ReopenStorageFile(TFileStream(Input).Handle, GENERIC_READ, FILE_SHARE_READ or FILE_SHARE_DELETE, 0);
  if Handle = INVALID_HANDLE_VALUE then
    Exit;
  try
    Result := TStorageHandleStream.Create(Handle);
  except
    CloseHandle(Handle);
    raise;
  end;
  if Assigned(Check) then
  try
    Result := TCancellableReadStream.Create(Result, Check);
  except
    Result.Free;
    raise;
  end;
  {$ENDIF}
end;

function TStorage.OpenRead(const Location: string): TStream;
begin
  CheckReadCancelled;
  if IsOpticalCDLocation(Location) then
    Exit(TPhysicalCDSource.Create(Location));
  {$IFDEF ANDROID}
  if Location.StartsWith('content://') then
    Result := TAndroidStorage.OpenUri(Location)
  else
  {$ENDIF}
    Result := TFileStream.Create(NativeStoragePath(Location), fmOpenRead or fmShareDenyWrite);
  if (ReadCancellationScope <> nil) and Assigned(ReadCancellationScope.CheckCancelled) then
    Result := TCancellableReadStream.Create(Result, ReadCancellationScope.CheckCancelled);
end;

function TStorage.OpenWrite(const Location: string): TStream;
begin
  {$IFDEF ANDROID}
  if Location.StartsWith('content://') then
    Exit(TAndroidStorage.OpenWriteUri(Location));
  {$ENDIF}
  EnsureFolder(ExtractFilePath(ExpandFileName(Location)));
  Result := TFileStream.Create(NativeStoragePath(Location), fmCreate);
end;

function TStorage.Exists(const Location: string): Boolean;
begin
  var Drive := OpticalCDDrive(Location);
  if Drive <> '' then
    Exit(OpticalCDDriveExists(Drive));
  {$IFDEF ANDROID}
  if Location.StartsWith('content://') then
    Exit(TAndroidStorage.Exists(Location));
  {$ENDIF}
  Result := TFile.Exists(NativeStoragePath(Location));
end;

function TStorage.ModifiedTime(const Location: string): TDateTime;
begin
  {$IFDEF ANDROID}
  if Location.StartsWith('content://') then
    Exit(TAndroidStorage.ModifiedTime(Location));
  {$ENDIF}
  Result := TFile.GetLastWriteTime(NativeStoragePath(Location));
end;

function TStorage.FolderExists(const Location: string): Boolean;
begin
  {$IFDEF ANDROID}
  if Location.StartsWith('content://') then
    Exit(TAndroidStorage.Exists(Location));
  {$ENDIF}
  Result := TDirectory.Exists(NativeStoragePath(Location));
end;

procedure TStorage.EnsureFolder(const Location: string);
begin
  TDirectory.CreateDirectory(NativeStoragePath(Location));
end;

function TStorage.Files(const Location: string; Recursive: Boolean): TArray<string>;
begin
  {$IFDEF ANDROID}
  if Location.StartsWith('content://') then
  begin
    var Items := TAndroidStorage.Enumerate(Location, Recursive);
    SetLength(Result, Length(Items));
    for var i := 0 to High(Items) do
      Result[i] := Items[i].Location;
    Exit;
  end;
  {$ENDIF}
  if not FolderExists(Location) then
    Exit(nil);
  var Option := TSearchOption.soTopDirectoryOnly;
  if Recursive then
    Option := TSearchOption.soAllDirectories;
  Result := TDirectory.GetFiles(NativeStoragePath(Location), '*', Option);
  for var i := 0 to High(Result) do
    Result[i] := LogicalStoragePath(Result[i]);
end;

function TStorage.Folders(const Location: string): TArray<string>;
begin
  {$IFDEF ANDROID}
  if Location.StartsWith('content://') then
  begin
    var Items := TAndroidStorage.Enumerate(Location, False, True);
    SetLength(Result, Length(Items));
    for var i := 0 to High(Items) do
      Result[i] := Items[i].Location;
    Exit;
  end;
  {$ENDIF}
  if not FolderExists(Location) then
    Exit(nil);
  Result := TDirectory.GetDirectories(NativeStoragePath(Location));
  for var i := 0 to High(Result) do
    Result[i] := LogicalStoragePath(Result[i]);
end;

procedure TStorage.Delete(const Location: string);
begin
  if Exists(Location) then
    TFile.Delete(NativeStoragePath(Location));
end;

procedure TStorage.Replace(const Source, Target: string);
begin
  {$IFDEF MSWINDOWS}
  var SourcePath := NativeStoragePath(Source);
  var TargetPath := NativeStoragePath(Target);
  var Started := TThread.GetTickCount64;
  repeat
    if MoveFileEx(PChar(SourcePath), PChar(TargetPath), MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then
      Exit;
    var ErrorCode := GetLastError;
    // An open handle that denies deletion can briefly block the atomic rename.
    if ((ErrorCode <> ERROR_ACCESS_DENIED) and (ErrorCode <> ERROR_SHARING_VIOLATION)) or
      (TThread.GetTickCount64 - Started >= 200) then
      RaiseLastOSError(ErrorCode);
    TThread.Sleep(10);
  until False;
  {$ELSE}
  var Src := UTF8String(NativeStoragePath(Source));
  var Dst := UTF8String(NativeStoragePath(Target));
  if Posix.Stdio.__rename(PAnsiChar(Src), PAnsiChar(Dst)) <> 0 then
    RaiseLastOSError;
  {$ENDIF}
end;

procedure TStorage.WriteAtomic(const Location: string; Stream: TStream);
begin
  if Location.StartsWith('content://') then
    raise ENotSupportedException.Create('Document providers do not guarantee atomic replacement; use OpenWrite for document export');

  // Keep the temporary basename short even for nested snapshot staging files.
  var Temporary := TPath.Combine(ExtractFilePath(Location),
    TGUID.NewGuid.ToString.Replace('{', '').Replace('}', '').Replace('-', '') + '.tmp');
  try
    var Output := OpenWrite(Temporary);
    try
      Stream.Position := 0;
      Output.CopyFrom(Stream, Stream.Size);
      {$IFDEF MSWINDOWS}
      if not FlushFileBuffers(TFileStream(Output).Handle) then
        RaiseLastOSError;
      {$ELSE}
      if fsync(TFileStream(Output).Handle) <> 0 then
        RaiseLastOSError;
      {$ENDIF}
    finally
      Output.Free;
    end;
    Replace(Temporary, Location);
  finally
    Delete(Temporary);
  end;
end;

function TStorage.ReadBytes(const Location: string): TBytes;
begin
  var Input := OpenRead(Location);
  try
    Result := ReadRomData(Input);
  finally
    Input.Free;
  end;
end;

procedure TStorage.WriteBytes(const Location: string; const Data: TBytes);
begin
  var Stream := TBytesStream.Create(Data);
  try
    WriteAtomic(Location, Stream);
  finally
    Stream.Free;
  end;
end;

function TStorage.ReadText(const Location: string): string;
begin
  var Data := ReadBytes(Location);
  var Encoding: TEncoding := nil;
  var Offset := TEncoding.GetBufferEncoding(Data, Encoding, TEncoding.UTF8);
  Result := Encoding.GetString(Data, Offset, Length(Data) - Offset);
end;

function TStorage.ConfigFile(const SystemId: string): string;
begin
  var SettingsId := SystemId;
  var platform: TPlatformInfo;
  if TPlatformRegistry.Find(SystemId, platform) then
    SettingsId := platform.SettingsCoreId;
  Result := TPath.Combine(FRoot, SafeName(SettingsId) + '.ini');
  if (GameSettingsScope <> nil) and (GameSettingsScope.RomName <> '') and
    SameText(GameSettingsScope.Root, FRoot) and not SameText(SettingsId, 'config') then
  begin
    var Specific := GameConfigPath(FRoot, Result, GameSettingsScope.RomName);
    if Exists(Specific) then
      Result := Specific;
  end;
end;

function TStorage.ReadConfig(const Location: string): TMemIniFile;
begin
  // TMemIniFile never reads/writes a physical file here: all I/O goes through storage.
  Result := TMemIniFile.Create('', TEncoding.UTF8);
  try
    Result.Rename(Location, False);
    if Exists(Location) then
    begin
      var Lines := TStringList.Create;
      try
        Lines.Text := ReadText(Location);
        Result.SetStrings(Lines);
      finally
        Lines.Free;
      end;
    end;
  except
    Result.Free;
    raise;
  end;
end;

procedure TStorage.WriteConfig(Ini: TMemIniFile);
begin
  var Lines := TStringList.Create;
  try
    Ini.GetStrings(Lines);
    WriteBytes(Ini.FileName, TEncoding.UTF8.GetBytes(Lines.Text));
  finally
    Lines.Free;
  end;
end;

function TStorage.SaveRoot: string;
begin
  Result := TPath.Combine(FRoot, 'saves');
end;

function TStorage.SnapshotRoot: string;
begin
  Result := TPath.Combine(FRoot, 'snapshots');
end;

function TStorage.ScreenshotFile(const RomName: string): string;
begin
  var Name := ChangeFileExt(ExtractFileName(RomName), '');
  for var i := 1 to Length(Name) do
    if (Ord(Name[i]) < 32) or CharInSet(Name[i], ['<', '>', ':', '"', '/', '\', '|', '?', '*']) then
      Name[i] := '_';
  if Name = '' then
    Name := 'Game';
  Result := TPath.Combine(TPath.Combine(FRoot, 'screenshots'), Copy(Name, 1, 80) + '_' +
    FormatDateTime('yyyymmdd_hhnnss_zzz', Now) + '_' + TGUID.NewGuid.ToString + '.png');
end;

function TStorage.TemporaryFile(const Extension: string): string;
begin
  if (Pos('/', Extension) > 0) or (Pos('\', Extension) > 0) then
    raise EArgumentException.Create('Invalid temporary file extension');

  Result := TPath.Combine(TPath.Combine(FRoot, 'cache'), TGUID.NewGuid.ToString + Extension);
end;

function TStorage.GamePath(const Root, RomName, Identity, Extension: string): string;
begin
  Result := '';
  var Candidates := Files(Root);
  if Extension = '' then
    Candidates := Folders(Root);
  for var Path in Candidates do
  begin
    var Name := ExtractFileName(Path);
    if SameText(Name, Identity + Extension) or EndsText('_' + Identity + Extension, Name) then
    begin
      if Result <> '' then
        raise EInOutError.Create('Multiple saves for game ' + Identity);

      Result := Path;
    end;
  end;
  if Result <> '' then
    Exit;

  var Title := ChangeFileExt(ExtractFileName(RomName), '').Trim;
  for var i := 1 to Length(Title) do
    if (Ord(Title[i]) < 32) or CharInSet(Title[i], ['<', '>', ':', '"', '/', '\', '|', '?', '*']) then
      Title[i] := '_';
  Title := Copy(Title, 1, 80).Trim;
  if Title = '' then
    Title := 'Game';
  Result := TPath.Combine(Root, Title + '_' + SafeName(Identity) + Extension);
end;

function GameIdentity(const SystemId, Identity: string): string;
begin
  Result := Identity;
  if not PlatformServices(SystemId).UnprefixedSaveIdentity and not StartsText(UpperCase(SystemId) + '-', Identity) then
    Result := UpperCase(SafeName(SystemId)) + '-' + Identity;
end;

function TStorage.GameSave(const SystemId, RomName, Identity: string): string;
begin
  Result := GamePath(SaveRoot, RomName, GameIdentity(SystemId, Identity), '.sav');
end;

function TStorage.GameSnapshots(const SystemId, RomName, Identity: string): string;
begin
  Result := GamePath(SnapshotRoot, RomName, GameIdentity(SystemId, Identity), '');
end;

function TStorage.Snapshots(const SystemId, RomName, Identity: string): TArray<TStorageSnapshot>;
begin
  var List := TList<TStorageSnapshot>.Create;
  try
    for var Path in Files(GameSnapshots(SystemId, RomName, Identity)) do
      if SameText(ExtractFileExt(Path), '.snapshot') then
      begin
        var Item := System.Default(TStorageSnapshot);
        Item.Name := ChangeFileExt(ExtractFileName(Path), '');
        Item.Location := Path;
        Item.PreviewLocation := ChangeFileExt(Path, '.png');
        if not Exists(Item.PreviewLocation) then
          Item.PreviewLocation := ChangeFileExt(Path, '.bmp'); // Read legacy previews.
        if not Exists(Item.PreviewLocation) then
          Item.PreviewLocation := '';
        Item.Modified := ModifiedTime(Path);
        List.Add(Item);
      end;
    Result := List.ToArray;
  finally
    List.Free;
  end;
end;

function TStorage.Describe(const Location: string): TStorageFile;
begin
  {$IFDEF ANDROID}
  if Location.StartsWith('content://') then
    Exit(TAndroidStorage.Describe(Location));
  {$ENDIF}
  Result := System.Default(TStorageFile);
  Result.Location := Location;
  var Drive := OpticalCDDrive(Location);
  if Drive <> '' then
  begin
    Result.Name := 'CD ' + ExtractFileName(Drive.Replace(':', ''));
    Exit;
  end;
  Result.Name := ExtractFileName(Location);
  Result.Size := TFile.GetSize(NativeStoragePath(Location));
end;

function TStorage.Roms(const SystemId: string): TArray<TStorageFile>;
begin
  var Folder := RomFolder(SystemId);
  if Folder = '' then
    Exit(nil);
  var Items := TList<TStorageFile>.Create;
  var Extensions := TStringList.Create;
  var CueNames := TStringList.Create;
  var PlaylistDiscs := TStringList.Create;
  var TrackFiles := TStringList.Create;
  try
    TrackFiles.CaseSensitive := False;
    TrackFiles.Sorted := True;
    TrackFiles.Duplicates := dupIgnore;
    PlaylistDiscs.Sorted := True;
    PlaylistDiscs.Duplicates := dupIgnore;
    {$IFDEF MSWINDOWS}
    PlaylistDiscs.CaseSensitive := False;
    {$ELSE}
    PlaylistDiscs.CaseSensitive := True;
    {$ENDIF}
    CueNames.CaseSensitive := False;
    CueNames.Sorted := True;
    CueNames.Duplicates := dupIgnore;
    // Each configured folder only contributes formats supported by its platform.
    Extensions.CaseSensitive := False;
    Extensions.Sorted := True;
    Extensions.Duplicates := dupIgnore;
    var platform := TPlatformRegistry.Require(SystemId);
    var Shared := (platform.SharedRomFolder <> '') and
      SameFileName(ExcludeTrailingPathDelimiter(Folder), ExcludeTrailingPathDelimiter(RomFolder(platform.SharedRomFolder)));
    for var Extension in platform.Extensions do
      if not Shared or not IsMediaArchive(Extension) then
        Extensions.Add(Extension);
    var Candidates: TArray<TStorageFile>;
    {$IFDEF ANDROID}
    if Folder.StartsWith('content://', True) then
      Candidates := TAndroidStorage.Enumerate(Folder, True)
    else
    {$ENDIF}
    begin
      var Locations := Files(Folder, True);
      SetLength(Candidates, Length(Locations));
      for var i := 0 to High(Locations) do
      begin
        Candidates[i] := Describe(Locations[i]);
        Candidates[i].RelativePath := ExtractRelativePath(IncludeTrailingPathDelimiter(ExpandFileName(Folder)),
            ExpandFileName(Locations[i])).Replace('\', '/');
      end;
    end;
    var Services := PlatformServices(SystemId);
    var Features := Services.LibraryFeatures;
    var DiscSystem := TLibraryFeature.CueTracks in Features;
    if TLibraryFeature.Playlists in Features then
      for var Candidate in Candidates do
        if SameText(ExtractFileExt(Candidate.Name), ROM_EXTENSION_M3U) then
        try
          var Stream := OpenRead(Candidate.Location);
          try
            for var Disc in ReadCDPlaylist(Stream, Self, Candidate.Location, SystemId) do
              PlaylistDiscs.Add(Disc);
          finally
            Stream.Free;
          end;
        except
          on E: EAbort do
            raise;
          // Keep malformed playlists visible so opening them reports the error.
          // Their individual discs also remain available.
          on E: Exception do
            Continue;
        end;
    for var Candidate in Candidates do
      if SameText(ExtractFileExt(Candidate.Name), ROM_EXTENSION_CUE) then
        CueNames.Add(ChangeFileExt(Candidate.RelativePath, ''));
    // The track files of a Dreamcast GDI belong to its library entry.
    if TLibraryFeature.GdiTracks in Features then
      for var Candidate in Candidates do
        if SameText(ExtractFileExt(Candidate.Name), ROM_EXTENSION_GDI) then
        try
          var Directory := Candidate.RelativePath.Substring(0, Length(Candidate.RelativePath) - Length(Candidate.Name));
          var Stream := OpenRead(Candidate.Location);
          try
            for var Track in ReadGDITrackNames(Stream) do
              TrackFiles.Add(Directory + Track);
          finally
            Stream.Free;
          end;
        except
          on E: EAbort do
            raise;
          on E: Exception do
            Continue;
        end;
    for var Candidate in Candidates do
    begin
      var Item := Candidate;
      if PlaylistDiscs.IndexOf(Item.Location) >= 0 then
        Continue;
      if Extensions.IndexOf(ExtractFileExt(Item.Name)) < 0 then
        Continue;
      if MatchText(Item.Name, Services.FirmwareFiles) then
        Continue;
      if (Length(Services.CompanionArchives) > 0) and IsMediaArchive(Item.Name) and
        MatchText(ChangeFileExt(Item.Name, ''), Services.CompanionArchives) then
        Continue;
      if TrackFiles.IndexOf(Item.RelativePath) >= 0 then
        Continue;
      // A PlayStation or Dreamcast CUE is the library entry for its paired
      // data/audio files. Match complete names, so Game.cue never hides an
      // unrelated Game2.bin.
      if DiscSystem and
        (SameText(ExtractFileExt(Item.Name), ROM_EXTENSION_BIN) or
        SameText(ExtractFileExt(Item.Name), ROM_EXTENSION_ISO)) then
      begin
        var BaseName := ChangeFileExt(Item.Name, '');
        var Directory := Item.RelativePath.Substring(0, Length(Item.RelativePath) - Length(Item.Name));
        if CueNames.IndexOf(Directory + BaseName) >= 0 then
          Continue;
        if SameText(ExtractFileExt(Item.Name), ROM_EXTENSION_BIN) and BaseName.EndsWith(')') then
        begin
          var TrackStart := BaseName.ToLower.LastIndexOf(' (track ');
          var TrackNumber: Integer;
          if (TrackStart > 0) and
            TryStrToInt(BaseName.Substring(TrackStart + 8, Length(BaseName) - TrackStart - 9), TrackNumber) and
            (TrackNumber > 0) and (CueNames.IndexOf(Directory + BaseName.Substring(0, TrackStart)) >= 0) then
            Continue;
        end;
      end;
      Items.Add(Item);
    end;
    Result := Items.ToArray;
  finally
    TrackFiles.Free;
    PlaylistDiscs.Free;
    CueNames.Free;
    Extensions.Free;
    Items.Free;
  end;
end;

procedure TStorage.SelectRom(const Callback: TStorageSelectionCallback);
begin
  if FPicker = nil then
    raise ENotSupportedException.Create('No storage picker is configured');

  FPicker.Select(False, Callback);
end;

{$IFDEF IOS}
initialization
  IOSDocumentGrants := TList<TIOSDocumentGrant>.Create;

finalization
  for var Grant in IOSDocumentGrants do
    if Grant.Scoped then
      Grant.URL.stopAccessingSecurityScopedResource;
  IOSDocumentGrants.Free;
{$ENDIF}

end.

