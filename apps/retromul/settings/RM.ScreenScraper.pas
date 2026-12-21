unit RM.ScreenScraper;

interface

uses
  System.Classes, System.IniFiles, System.Generics.Collections, System.JSON,
  System.Net.HttpClient, Core.Storage, Core.Platforms;

const
  ScraperSection = 'ScreenScraper';

type
  TScraperOptions = record
    Enabled, Anonymous: Boolean;
    LogosOnly: Boolean; // One-shot action, never persisted as a preference.
    UserName, Password, Language: string;
    class function Read(Ini: TCustomIniFile): TScraperOptions; static;
    function SameAccount(const Other: TScraperOptions): Boolean;
    function SameSettings(const Other: TScraperOptions): Boolean;
  end;

  TScraperJob = record
    Key, Folder, XMLFile, SystemId, ScreenSystemId, Location, Name, RelativePath: string;
    LogoLocation: string;
    Size: Int64;
  end;

  TScraperUpdate = record
    Job: TScraperJob;
    Found, LogosOnly: Boolean;
    Title, Description, Developer, Genre, Players, Image, Thumbnail, Box, Logo, ReleaseDate: string;
  end;

  THiddenLibraryGame = record
    Folder, Path, Title, SystemId, PlatformName, Location: string;
  end;

  TScraperStatus = record
    Error: string;
    Checking: Boolean;
    HTTPStatusCode: Integer;
    Remaining, Limit, FailedRemaining, FailedLimit: Integer;
    class function Empty: TScraperStatus; static;
  end;

  TScraperPlatformEvent = procedure(const SystemId: string) of object;

  TScreenScraperWorker = class(TThread)
  private
    FStorage: IStorage;
    FOptions: TScraperOptions;
    FJobs: TArray<TScraperJob>;
    FUpdates: TList<TScraperUpdate>;
    FHTTP: THTTPClient;
    FAuth: string;
    FStatus: TScraperStatus;
    FRetryAfter: Cardinal;
    FOnPlatformChanged: TScraperPlatformEvent;
    procedure NotifyPlatform(SystemId: string);
    procedure ReceiveData(const Sender: TObject; ContentLength, ReadCount: Int64; var Abort: Boolean);
    procedure CheckCancelled;
    procedure PublishStatus;
    procedure ReadQuota(const Response: TJSONObject);
    function Request(const Endpoint, Params: string): TJSONObject;
    function Lookup(const Job: TScraperJob; out Complete: Boolean): TJSONObject;
    function DownloadArtwork(Game: TJSONValue; const Regions: string; const Types: array of string; out Extension: string): TMemoryStream;
    function Scrape(const Job: TScraperJob; out Complete, Missing: Boolean): TScraperUpdate;
    procedure ProcessJobs(const Jobs: TList<TPair<TScraperJob, string>>; const Misses: TStrings);
  protected
    procedure Execute; override;
  public
    constructor Create(const Storage: IStorage; const Options: TScraperOptions; const Jobs: TArray<TScraperJob>);
    destructor Destroy; override;
    function TakeUpdates: TArray<TScraperUpdate>;
    function Cancelled: Boolean;
    property OnPlatformChanged: TScraperPlatformEvent read FOnPlatformChanged write FOnPlatformChanged;
    property RetryAfter: Cardinal read FRetryAfter;
  end;

function ScreenScraperSystem(const SystemId, FileName: string): string; overload;

function ScreenScraperSystem(const platform: TPlatformInfo; const FileName: string): string; overload;

function ScreenScraperStatus(const Options: TScraperOptions): TScraperStatus;

procedure WriteScraperPassword(Ini: TCustomIniFile; const UserName, Password: string);

procedure RefreshScreenScraperQuota(const Storage: IStorage; const Options: TScraperOptions);

function ScraperApplicationConfigured: Boolean;

function ScraperNativePath(const Folder, Value: string): string;

function ScraperRelativePathKey(const Path: string): string;

function FindLibraryGameList(const Storage: IStorage; const Folder: string): string;

function HiddenLibraryGames(const Storage: IStorage): TArray<THiddenLibraryGame>;

procedure HideLibraryGame(const Storage: IStorage; const SystemId: string; const Rom: TStorageFile);

procedure UnhideLibraryGame(const Storage: IStorage; const Game: THiddenLibraryGame);

implementation

uses
  RM.Version, System.SysUtils, System.IOUtils, System.StrUtils, System.Math,
  System.Hash, System.Generics.Defaults, System.NetEncoding,
  System.Net.URLClient, System.RegularExpressions, Xml.XMLIntf, Xml.XMLDoc,
  Xml.xmldom, Xml.OmniXMLDom, Core.MediaArchive, Core.Archive.Container,
  Core.GameList
  {$IFDEF MSWINDOWS}, RA.Account{$ENDIF}
  {$IFDEF ANDROID}, Core.Storage.Android{$ENDIF};

const
  APIBase = 'https://api.screenscraper.fr/api2/';
  MissCacheFileName = 'screenscraper-misses.txt';
  // Anonymous quota is included in the response to a catalog lookup by game ID.
  AnonymousQuotaQuery = '&gameid=3';
  ApplicationIdVariable = 'RETROMUL_SCREENSCRAPER_DEVID';
  ApplicationPasswordVariable = 'RETROMUL_SCREENSCRAPER_DEVPASSWORD';
  {$IFDEF RETROMUL_SCREENSCRAPER_APPLICATION}
  {$I ../../../credentials/ScreenScraper.Application.inc}
  {$ELSE}
  ScreenScraperApplicationID = '';
  ScreenScraperApplicationPassword = '';
  {$ENDIF}

type
  EScraperCatalogError = class(Exception);

  EScraperHTTP = class(Exception)
    Code: Integer;
    StopsQueue: Boolean;
    constructor Create(Code: Integer; MediaDownload: Boolean = False);
  end;

var
  StatusLock: TObject;
  CatalogWriteLock: TObject;
  MissCacheLock: TObject;
  LastStatus: TScraperStatus;
  StatusOptions: TScraperOptions;
  HasStatus: Boolean;
  QuotaWorker: TScreenScraperWorker;

class function TScraperOptions.Read(Ini: TCustomIniFile): TScraperOptions;
begin
  Result.LogosOnly := False;
  Result.Enabled := Ini.ReadBool(ScraperSection, 'Enabled', False);
  Result.Anonymous := Ini.ReadBool(ScraperSection, 'Anonymous', True);
  Result.UserName := Ini.ReadString(ScraperSection, 'UserName', '').Trim;
  {$IFDEF MSWINDOWS}
  try
    Result.Password := UnprotectAccountSecret('ScreenScraper:' + Result.UserName,
      Ini.ReadString(ScraperSection, 'ProtectedPassword', ''));
  except
    on E: EConvertError do
      Result.Password := '';
  end;
  {$ELSE}
  Result.Password := Ini.ReadString(ScraperSection, 'Password', '');
  {$ENDIF}
  Result.Language := Ini.ReadString('General', 'Language', 'en');
end;

procedure WriteScraperPassword(Ini: TCustomIniFile; const UserName, Password: string);
begin
  {$IFDEF MSWINDOWS}
  if Password <> '' then
    Ini.WriteString(ScraperSection, 'ProtectedPassword', ProtectAccountSecret('ScreenScraper:' + UserName, Password))
  else
    Ini.DeleteKey(ScraperSection, 'ProtectedPassword');
  {$ELSE}
  Ini.WriteString(ScraperSection, 'Password', Password);
  {$ENDIF}
end;

function TScraperOptions.SameAccount(const Other: TScraperOptions): Boolean;
begin
  Result := (Anonymous = Other.Anonymous) and
    (Anonymous or ((UserName = Other.UserName) and (Password = Other.Password)));
end;

function TScraperOptions.SameSettings(const Other: TScraperOptions): Boolean;
begin
  Result := (Enabled = Other.Enabled) and (Language = Other.Language) and SameAccount(Other);
end;

class function TScraperStatus.Empty: TScraperStatus;
begin
  Result.Error := '';
  Result.Checking := False;
  Result.HTTPStatusCode := 0;
  Result.Remaining := -1;
  Result.Limit := -1;
  Result.FailedRemaining := -1;
  Result.FailedLimit := -1;
end;

function ScreenScraperStatus(const Options: TScraperOptions): TScraperStatus;
begin
  TMonitor.Enter(StatusLock);
  try
    if HasStatus and Options.SameAccount(StatusOptions) then
      Result := LastStatus
    else
      Result := TScraperStatus.Empty;
    Result.Checking := (QuotaWorker <> nil) and not QuotaWorker.Finished and
      Options.SameAccount(QuotaWorker.FOptions);
  finally
    TMonitor.Exit(StatusLock);
  end;
end;

procedure ReadApplicationCredentials(out ID, Password: string);
begin
  ID := GetEnvironmentVariable(ApplicationIdVariable);
  Password := GetEnvironmentVariable(ApplicationPasswordVariable);
  if (ID = '') or (Password = '') then
  begin
    ID := ScreenScraperApplicationID;
    Password := ScreenScraperApplicationPassword;
  end;
end;

function ScraperApplicationConfigured: Boolean;
begin
  var ID, Password: string;
  ReadApplicationCredentials(ID, Password);
  Result := (ID <> '') and (Password <> '');
end;

procedure RefreshScreenScraperQuota(const Storage: IStorage; const Options: TScraperOptions);
begin
  TMonitor.Enter(StatusLock);
  try
    if (QuotaWorker <> nil) and not QuotaWorker.Finished then
      Exit;
    FreeAndNil(QuotaWorker);
    QuotaWorker := TScreenScraperWorker.Create(Storage, Options, nil);
    QuotaWorker.Start;
  finally
    TMonitor.Exit(StatusLock);
  end;
end;

function ScreenScraperSystem(const SystemId, FileName: string): string;
begin
  var platform: TPlatformInfo;
  if TPlatformRegistry.Find(SystemId, platform) then
    Result := ScreenScraperSystem(platform, FileName)
  else
    Result := '';
end;

function ScreenScraperSystem(const platform: TPlatformInfo; const FileName: string): string;
begin
  var Id := platform.ScreenScraperId;
  if Assigned(platform.ScreenScraperResolver) then
    Id := platform.ScreenScraperResolver(FileName, Id);
  if Id = 0 then
    Exit('');
  Result := Id.ToString;
end;

function LoadScraperMisses(const Storage: IStorage): TStringList;
begin
  Result := TStringList.Create;
  try
    Result.CaseSensitive := True;
    Result.Sorted := True;
    Result.Duplicates := dupIgnore;
    var FileName := TPath.Combine(Storage.Root, MissCacheFileName);
    if Storage.Exists(FileName) then
      Result.Text := Storage.ReadText(FileName);
  except
    FreeAndNil(Result);
  end;
end;

procedure SaveScraperMisses(const Storage: IStorage; const Misses: TStrings);
begin
  if Misses.Count = 0 then
    Exit;
  TMonitor.Enter(MissCacheLock);
  try
    var Cache := LoadScraperMisses(Storage);
    if Cache = nil then
      Exit;
    try
      var PreviousCount := Cache.Count;
      Cache.AddStrings(Misses);
      if Cache.Count <> PreviousCount then
      try
        Storage.WriteBytes(TPath.Combine(Storage.Root, MissCacheFileName), TEncoding.UTF8.GetBytes(Cache.Text));
      except
          // A cache write error must not stop scraping or library loading.
      end;
    finally
      Cache.Free;
    end;
  finally
    TMonitor.Exit(MissCacheLock);
  end;
end;

function ScraperMissKey(const Storage: IStorage; const Job: TScraperJob): string;
begin
  var Modified: TDateTime := 0;
  try
    Modified := Storage.ModifiedTime(Job.Location);
  except
    // Some storage providers do not supply modification times.
  end;
  Result := THashSHA2.GetHashString(Job.SystemId + #0 + Job.ScreenSystemId + #0 +
    Job.Location + #0 + Job.Name + #0 + Job.Size.ToString + #0 +
    FloatToStr(Modified, TFormatSettings.Invariant));
end;

function ScraperNativePath(const Folder, Value: string): string;
begin
  if Value.Trim = '' then
    Exit('');
  Result := TPath.Combine(Folder, Value.Replace('/', PathDelim).Replace('\', PathDelim));
end;

function ScraperRelativePathKey(const Path: string): string;
begin
  // Match ROMs using the display-name path supplied by directory enumeration,
  // without resolving every gamelist entry through the document provider.
  Result := '';
  for var Part in Path.Replace('\', '/').Split(['/']) do
  begin
    if (Part = '') or (Part = '.') then
      Continue;
    if Part = '..' then
    begin
      if Result = '' then
        Exit('');
      var Separator := Result.LastIndexOf('/');
      if Separator < 0 then
        Result := ''
      else
        Result := Result.Substring(0, Separator);
    end
    else
    begin
      if Result <> '' then
        Result := Result + '/';
      Result := Result + Part;
    end;
  end;
  Result := Result.ToLower;
end;

function JSONValue(Value: TJSONValue; const Path: string): TJSONValue;
begin
  if Value = nil then
    Exit(nil);
  Result := Value.FindValue(Path);
end;

function JSONText(Value: TJSONValue; const Path: string): string;
begin
  var Field := JSONValue(Value, Path);
  if Field is TJSONString then
    Exit(Field.Value);
  if Field is TJSONNumber then
    Exit(Field.Value);
  Result := '';
end;

function PickEntry(Value: TJSONValue; const List, Key, Priorities: string): TJSONValue;
begin
  Result := nil;
  var Entries := JSONValue(Value, List);
  if not (Entries is TJSONArray) then
    Exit;
  for var Priority in Priorities.Split([',']) do
    for var Entry in TJSONArray(Entries) do
      if (Priority = '*') or SameText(JSONText(Entry, Key), Priority) then
        Exit(Entry);
end;

function Encode(const Value: string): string;
begin
  Result := TNetEncoding.URL.Encode(Value);
end;

function CleanGameName(const Value: string): string;
begin
  Result := TRegEx.Replace(Value, '[\(\[].*?[\)\]]', '').Replace('_', ' ').Trim;
end;

function SafeRelativePath(const Value: string): string;
begin
  Result := Value.Replace('\', '/');
  if (Result = '') or TPath.IsPathRooted(Result) or Result.Contains(':') then
    Exit('');
  for var Part in Result.Split(['/']) do
    if (Part = '') or (Part = '.') or (Part = '..') then
      Exit('');
end;

function NodeText(const Node: IXMLNode; const Name: string): string;
begin
  if Node = nil then
    Exit('');
  var Field := Node.ChildNodes.FindNode(Name);
  if Field = nil then
    Exit('');
  Result := Field.Text;
end;

procedure FillField(const Node: IXMLNode; const Name, Value: string);
begin
  if (Value <> '') and (NodeText(Node, Name).Trim = '') then
  begin
    var Field := Node.ChildNodes.FindNode(Name);
    if Field = nil then
      Field := Node.AddChild(Name);
    Field.Text := Value;
  end;
end;

function CatalogLocation(const Job: TScraperJob): string;
begin
  {$IFDEF ANDROID}
  if Job.Folder.StartsWith('content://', True) then
    Exit(TAndroidStorage.FindWritableFile(Job.Folder, 'gamelist.xml').Location);
  {$ENDIF}
  Result := Job.XMLFile;
end;

function FindLibraryGameList(const Storage: IStorage; const Folder: string): string;
begin
  if Folder = '' then
    Exit('');
  {$IFDEF ANDROID}
  if Folder.StartsWith('content://', True) then
    Exit(TAndroidStorage.FindWritableFile(Folder, 'gamelist.xml').Location);
  {$ENDIF}
  Result := TPath.Combine(Folder, 'gamelist.xml');
  if Storage.Exists(Result) then
    Exit;
  // Match exports such as GameList.XML on case-sensitive filesystems.
  for var Location in Storage.Files(Folder) do
  begin
    TStorage.CheckReadCancelled;
    if SameText(ExtractFileName(Location), 'gamelist.xml') then
      Exit(Location);
  end;
  Result := '';
end;

function ExistingArtwork(const Storage: IStorage; const Folder, Relative: string): Boolean;
begin
  if Relative.Trim = '' then
    Exit(False);
  {$IFDEF ANDROID}
  if Folder.StartsWith('content://', True) then
  begin
    var Path := Relative.Replace('\', '/');
    if Path.StartsWith('./') then
      Path := Path.Substring(2);
    if SafeRelativePath(Path) = '' then
      Exit(False);
    var Parts := Path.Split(['/']);
    var Parent := Folder;
    for var I := 0 to High(Parts) - 1 do
    begin
      Parent := TAndroidStorage.FindChild(Parent, Parts[I], True).Location;
      if Parent = '' then
        Exit(False);
    end;
    Exit(TAndroidStorage.FindChild(Parent, Parts[High(Parts)], False).Location <> '');
  end;
  {$ENDIF}
  Result := Storage.Exists(ScraperNativePath(Folder, Relative));
end;

function WriteArtwork(const Storage: IStorage; const Folder, Relative: string; Data: TStream): string;
begin
  {$IFDEF ANDROID}
  if Folder.StartsWith('content://', True) then
  begin
    var Parts := Relative.Substring(2).Split(['/']);
    var Parent := Folder;
    for var I := 0 to High(Parts) - 1 do
      Parent := TAndroidStorage.EnsureChildFolder(Parent, Parts[I]);
    var Name := Parts[High(Parts)];
    var MimeType := 'image/' + ExtractFileExt(Name).Substring(1);
    if MimeType = 'image/jpg' then
      MimeType := 'image/jpeg';
    Exit(TAndroidStorage.WriteFile(Parent, Name, MimeType, Data));
  end;
  {$ENDIF}
  Result := ScraperNativePath(Folder, Relative);
  Storage.WriteAtomic(Result, Data);
end;

procedure WriteCatalog(const Storage: IStorage; const Folder, FileName: string; Data: TStream);
begin
  {$IFDEF ANDROID}
  if Folder.StartsWith('content://', True) then
  begin
    TAndroidStorage.WriteFile(Folder, 'gamelist.xml', 'text/xml', Data);
    Exit;
  end;
  {$ENDIF}
  Storage.WriteAtomic(FileName, Data);
end;

procedure SaveCatalog(const Storage: IStorage; const Folder, FileName: string; const XML: IXMLDocument);
begin
  var Data := TMemoryStream.Create;
  try
    XML.SaveToStream(Data);
    WriteCatalog(Storage, Folder, FileName, Data);
  finally
    Data.Free;
  end;
end;

function LoadCatalog(const Storage: IStorage; const FileName: string): IXMLDocument;
begin
  try
    var Document := TXMLDocument.Create(nil);
    Result := Document;
    Document.DOMVendor := GetDOMVendor(sOmniXmlVendor);
    if (FileName <> '') and Storage.Exists(FileName) then
    begin
      var Input := Storage.OpenRead(FileName);
      try
        Result.LoadFromStream(Input);
      finally
        Input.Free;
      end;
      if (Result.DocumentElement = nil) or (Result.DocumentElement.NodeName <> 'gameList') then
        raise EScraperCatalogError.Create('Invalid gamelist.xml');
    end
    else
    begin
      Result.Active := True;
      Result.Encoding := 'UTF-8';
      Result.AddChild('gameList');
    end;
  except
    on E: EAbort do
      raise;
    on E: Exception do
      raise EScraperCatalogError.Create(E.Message);
  end;
end;

function LoadGameList(const Storage: IStorage; const Job: TScraperJob): IXMLDocument;
begin
  Result := LoadCatalog(Storage, CatalogLocation(Job));
end;

function HiddenLibraryGames(const Storage: IStorage): TArray<THiddenLibraryGame>;

  function RomKey(const Folder, Path: string): string;
  begin
    if Folder.StartsWith('content://', True) then
      Exit(ScraperRelativePathKey(Path));
    Result := ExpandFileName(ScraperNativePath(Folder, Path));
    {$IFDEF MSWINDOWS}
    Result := Result.ToLower;
    {$ENDIF}
  end;

begin
  var Games := TDictionary<string, THiddenLibraryGame>.Create;
  var HiddenEntries := TDictionary<string, TGame>.Create;
  var Catalog := TGameList.Create;
  try
    for var platform in TPlatformRegistry.All do
    begin
      var Folder := Storage.RomFolder(platform.Id);
      var Location := FindLibraryGameList(Storage, Folder);
      if Location = '' then
        Continue;
      try
        var XML := LoadCatalog(Storage, Location);
        Catalog.LoadFromXML(XML.DocumentElement);
      except
        on E: EScraperCatalogError do
          Continue;
      end;
      HiddenEntries.Clear;
      for var Entry in Catalog.Games do
        if Entry.Path <> '' then
        begin
          var Key := RomKey(Folder, Entry.Path);
          if Entry.Hidden then
            HiddenEntries.AddOrSetValue(Key, Entry)
          else
            HiddenEntries.Remove(Key);
        end;
      if HiddenEntries.Count = 0 then
        Continue;
      for var FileInfo in Storage.Roms(platform.Id) do
      begin
        var Entry: TGame;
        if not HiddenEntries.TryGetValue(RomKey(Folder, FileInfo.RelativePath), Entry) then
          Continue;
        var Key := FileInfo.Location;
        {$IFDEF MSWINDOWS}
        Key := Key.ToLower;
        {$ENDIF}
        var Game: THiddenLibraryGame;
        if Games.TryGetValue(Key, Game) and (Game.SystemId <> platform.SharedRomFolder) then
          Continue;
        Game.Folder := Folder;
        Game.Path := Entry.Path;
        Game.Location := FileInfo.Location;
        Game.Title := Entry.Name;
        if Game.Title = '' then
          Game.Title := ChangeFileExt(FileInfo.Name, '');
        Game.SystemId := platform.Id;
        Game.PlatformName := platform.Name;
        Games.AddOrSetValue(Key, Game);
      end;
    end;
    Result := Games.Values.ToArray;
    TArray.Sort<THiddenLibraryGame>(Result, TComparer<THiddenLibraryGame>.Construct(
      function(const Left, Right: THiddenLibraryGame): Integer
      begin
        Result := CompareText(Left.Title, Right.Title);
        if Result = 0 then
          Result := CompareText(Left.PlatformName, Right.PlatformName);
      end));
  finally
    Catalog.Free;
    HiddenEntries.Free;
    Games.Free;
  end;
end;

procedure UnhideLibraryGame(const Storage: IStorage; const Game: THiddenLibraryGame);
begin
  TMonitor.Enter(CatalogWriteLock);
  try
    var Location := FindLibraryGameList(Storage, Game.Folder);
    if Location = '' then
      Exit;
    var XML := LoadCatalog(Storage, Location);
    var Nodes := XML.DocumentElement.ChildNodes;
    var Changed := False;
    for var I := 0 to Nodes.Count - 1 do
    begin
      var Node := Nodes[I];
      if (Node.NodeName = 'game') and (NodeText(Node, 'path') = Game.Path) then
        Changed := (Node.ChildNodes.Delete('hidden') >= 0) or Changed;
    end;
    if not Changed then
      Exit;
    SaveCatalog(Storage, Game.Folder, Location, XML);
  finally
    TMonitor.Exit(CatalogWriteLock);
  end;
end;

function FindGameNode(const Root: IXMLNode; const Job: TScraperJob): IXMLNode;
begin
  Result := nil;
  for var I := Root.ChildNodes.Count - 1 downto 0 do
  begin
    var Candidate := Root.ChildNodes[I];
    if Candidate.NodeName <> 'game' then
      Continue;
    var Path := NodeText(Candidate, 'path');
    {$IFDEF ANDROID}
    if Job.Folder.StartsWith('content://', True) then
    begin
      if ScraperRelativePathKey(Path) = ScraperRelativePathKey(Job.RelativePath) then
        Exit(Candidate);
      Continue;
    end;
    {$ENDIF}
    var Location := ScraperNativePath(Job.Folder, Path);
    if (Location <> '') then
    begin
      {$IFDEF MSWINDOWS}
      if SameText(ExpandFileName(Location), ExpandFileName(Job.Location)) then
        Exit(Candidate);
      {$ELSE}
      if (ExpandFileName(Location) = ExpandFileName(Job.Location)) then
        Exit(Candidate);
      {$ENDIF}
    end;
  end;
end;

procedure HideLibraryGame(const Storage: IStorage; const SystemId: string; const Rom: TStorageFile);
begin
  var Job: TScraperJob;
  Job.Folder := Storage.RomFolder(SystemId);
  Job.Location := Rom.Location;
  Job.RelativePath := SafeRelativePath(Rom.RelativePath);
  if (Job.Folder = '') or (Job.RelativePath = '') or not Storage.Exists(Job.Location) then
    raise EInOutError.Create('ROM file not found.');

  TMonitor.Enter(CatalogWriteLock);
  try
    var Location := FindLibraryGameList(Storage, Job.Folder);
    var XML := LoadCatalog(Storage, Location);
    if Location = '' then
    begin
      {$IFDEF ANDROID}
      if not Job.Folder.StartsWith('content://', True) then
      {$ENDIF}
        Location := TPath.Combine(Job.Folder, 'gamelist.xml');
    end;
    var Node := FindGameNode(XML.DocumentElement, Job);
    if Node = nil then
    begin
      Node := XML.DocumentElement.AddChild('game');
      FillField(Node, 'path', './' + Job.RelativePath);
    end;
    var Field := Node.ChildNodes.FindNode('hidden');
    if Field = nil then
      Field := Node.AddChild('hidden');
    Field.Text := 'true';
    SaveCatalog(Storage, Job.Folder, Location, XML);
  finally
    TMonitor.Exit(CatalogWriteLock);
  end;
end;

constructor EScraperHTTP.Create(Code: Integer; MediaDownload: Boolean);
begin
  inherited Create('ScreenScraper HTTP ' + Code.ToString);
  Self.Code := Code;
  case Code of
    423, 429, 430, 431:
      StopsQueue := True;
    401, 403, 426:
      StopsQueue := not MediaDownload;
  end;
end;

constructor TScreenScraperWorker.Create(const Storage: IStorage; const Options: TScraperOptions; const Jobs: TArray<TScraperJob>);
begin
  inherited Create(True);
  FStorage := Storage;
  FOptions := Options;
  FJobs := Jobs;
  FUpdates := TList<TScraperUpdate>.Create;
  FStatus := ScreenScraperStatus(Options);
  FStatus.Error := '';
  FStatus.HTTPStatusCode := 0;
  FStatus.Checking := False;
end;

destructor TScreenScraperWorker.Destroy;
begin
  inherited;
  FUpdates.Free;
end;

function TScreenScraperWorker.Cancelled: Boolean;
begin
  Result := Terminated;
end;

function TScreenScraperWorker.TakeUpdates: TArray<TScraperUpdate>;
begin
  TMonitor.Enter(FUpdates);
  try
    Result := FUpdates.ToArray;
    FUpdates.Clear;
  finally
    TMonitor.Exit(FUpdates);
  end;
end;

procedure TScreenScraperWorker.NotifyPlatform(SystemId: string);
begin
  if Assigned(FOnPlatformChanged) then
    TThread.Queue(Self,
      procedure
      begin
        if not Terminated then
          FOnPlatformChanged(SystemId);
      end);
end;

procedure TScreenScraperWorker.ReceiveData(const Sender: TObject; ContentLength, ReadCount: Int64; var Abort: Boolean);
begin
  Abort := Terminated or (ReadCount > 16 * 1024 * 1024);
end;

procedure TScreenScraperWorker.CheckCancelled;
begin
  if Terminated then
    Abort;
end;

procedure TScreenScraperWorker.PublishStatus;
begin
  CheckCancelled;
  TMonitor.Enter(StatusLock);
  try
    StatusOptions := FOptions;
    HasStatus := True;
    LastStatus := FStatus;
  finally
    TMonitor.Exit(StatusLock);
  end;
end;

procedure TScreenScraperWorker.ReadQuota(const Response: TJSONObject);
var
  Account: TJSONValue;

  procedure ReadLimits(const UsedKey, LimitKey: string; var Remaining, Limit: Integer);
  begin
    var Used := StrToIntDef(JSONText(Account, UsedKey), -1);
    var Maximum := StrToIntDef(JSONText(Account, LimitKey), -1);
    if (Used >= 0) and (Maximum > 0) then
    begin
      Remaining := Max(0, Maximum - Used);
      Limit := Maximum;
    end;
  end;

begin
  Account := JSONValue(Response, 'response.ssuser');
  if Account = nil then
    Account := JSONValue(Response, 'ssuser');
  ReadLimits('requeststoday', 'maxrequestsperday', FStatus.Remaining, FStatus.Limit);
  ReadLimits('requestskotoday', 'maxrequestskoperday', FStatus.FailedRemaining, FStatus.FailedLimit);
  PublishStatus;
end;

function TScreenScraperWorker.Request(const Endpoint, Params: string): TJSONObject;
begin
  CheckCancelled;
  var Response := FHTTP.Get(APIBase + Endpoint + '?output=json' + FAuth + Params);
  CheckCancelled;
  var ROMLookup := (Endpoint = 'jeuInfos.php') and (Length(FJobs) <> 0);
  if ROMLookup then
  begin
    if FStatus.Remaining > 0 then
      Dec(FStatus.Remaining);
    if (Response.StatusCode = 404) and (FStatus.FailedRemaining > 0) then
      Dec(FStatus.FailedRemaining);
    PublishStatus;
  end;
  if (Response.StatusCode = 404) and ROMLookup then
    Exit(nil);
  if Response.StatusCode <> 200 then
    raise EScraperHTTP.Create(Response.StatusCode);
  var Parsed := TJSONObject.ParseJSONValue(Response.ContentAsString(TEncoding.UTF8));
  if not (Parsed is TJSONObject) then
  begin
    Parsed.Free;
    raise EConvertError.Create('Invalid ScreenScraper response');
  end;
  try
    ReadQuota(TJSONObject(Parsed));
  except
    Parsed.Free;
    raise;
  end;
  Result := TJSONObject(Parsed);
end;

function TScreenScraperWorker.Lookup(const Job: TScraperJob; out Complete: Boolean): TJSONObject;
const
  MaxHashSize = 32 * 1024 * 1024;

  function ROMHash(Input: TStream): string;
  var
    Buffer: array[0..65535] of Byte;
    Count: Integer;
  begin
    var MD5 := THashMD5.Create;
    repeat
      CheckCancelled;
      Count := Input.Read(Buffer, SizeOf(Buffer));
      if Count > 0 then
        MD5.Update(Buffer, Count);
    until Count = 0;
    Result := '&md5=' + MD5.HashAsString;
  end;

begin
  Complete := True;
  var Params := '&systemeid=' + Job.ScreenSystemId;
  var ROMName := Job.Name;
  var ROMSize := Job.Size;
  var Hash := '';
  if (ROMSize > 0) and (ROMSize <= MaxHashSize) then
  begin
    var Input := FStorage.OpenRead(Job.Location);
    try
      if SameText(Job.SystemId, 'omv') and IsMediaArchive(Job.Name) then
      begin
        var Archive := OpenMediaArchive(Input, Job.Name, FStorage);
        var Candidate := -1;
        for var I := 0 to Archive.Count - 1 do
        begin
          var Entry := Archive.Entries[I];
          if Entry.IsDirectory or not MatchText(ExtractFileExt(Entry.Name), ['.bin', '.mv']) then
            Continue;
          if Candidate <> -1 then
          begin
            Candidate := -1;
            Break;
          end;
          Candidate := I;
        end;
        if Candidate >= 0 then
        begin
          var Entry := Archive.Entries[Candidate];
          if (Entry.Size > 0) and (Entry.Size <= MaxHashSize) then
          begin
            var ROM := Archive.OpenRead(Candidate);
            try
              Hash := ROMHash(ROM);
              if Entry.HasCRC then
                Hash := Hash + '&crc=' + IntToHex(Entry.CRC32, 8);
              ROMName := ExtractFileName(Entry.Name.Replace('/', PathDelim).Replace('\', PathDelim));
              ROMSize := Entry.Size;
            finally
              ROM.Free;
            end;
          end;
        end;
        Archive := nil;
        Input.Position := 0;
      end;
      if Hash = '' then
        Hash := ROMHash(Input);
    finally
      Input.Free;
    end;
  end;
  Result := Request('jeuInfos.php', Params + '&romtype=rom&romnom=' + Encode(ROMName) +
    '&romtaille=' + ROMSize.ToString + Hash);
  if JSONValue(Result, 'response.jeu') is TJSONObject then
    Exit;
  var ConfirmedMiss := Result = nil;
  FreeAndNil(Result);
  var Name := CleanGameName(ChangeFileExt(Job.Name, ''));
  if Name <> '' then
  begin
    if (FStatus.Remaining = 0) or (FStatus.FailedRemaining = 0) then
    begin
      Complete := False;
      Exit;
    end;
    Result := Request('jeuInfos.php', Params + '&romtype=jeu&romnom=' + Encode(Name));
    if JSONValue(Result, 'response.jeu') is TJSONObject then
      Exit;
    ConfirmedMiss := ConfirmedMiss and (Result = nil);
    FreeAndNil(Result);
  end;
  if not ConfirmedMiss then
    raise EConvertError.Create('Missing game data in ScreenScraper response');
end;

function TScreenScraperWorker.DownloadArtwork(Game: TJSONValue; const Regions: string; const Types: array of string; out Extension: string): TMemoryStream;
begin
  Result := nil;
  var Entries := JSONValue(Game, 'medias');
  if not (Entries is TJSONArray) then
    Exit;
  var Tried := THashSet<string>.Create;
  try
    // Prefer the ROM region before falling back to another region's HD logo.
    for var Region in Regions.Split([',']) do
      for var Kind in Types do
        for var Media in TJSONArray(Entries) do
        begin
          if not SameText(JSONText(Media, 'type'), Kind) or
            ((Region <> '*') and not SameText(JSONText(Media, 'region'), Region)) then
            Continue;
          var URL := JSONText(Media, 'url');
          Extension := JSONText(Media, 'format').ToLower;
          if not URL.StartsWith('https://', True) or not MatchText(Extension, ['png', 'jpg', 'jpeg', 'webp']) then
            Continue;
          var URI := TURI.Create(URL);
          if not SameText(URI.Host, 'screenscraper.fr') and not URI.Host.EndsWith('.screenscraper.fr', True) then
            Continue;
          // Only send the active account to ScreenScraper hosts.
          URL := TRegEx.Replace(URL, '([?&])(devid|devpassword|ssid|sspassword|softname)=[^&]*', '$1', [roIgnoreCase]);
          while URL.Contains('&&') do
            URL := URL.Replace('&&', '&');
          URL := URL.Replace('?&', '?').TrimRight(['?', '&']);
          if Tried.Contains(URL) then
            Continue;
          Tried.Add(URL);
          if URL.Contains('?') then
            URL := URL + FAuth
          else
            URL := URL + '?' + FAuth.Substring(1);
          CheckCancelled;
          var Data := TMemoryStream.Create;
          try
            var Download := FHTTP.Get(URL, Data);
            CheckCancelled;
            if Download.StatusCode = 404 then
              Continue;
            if Download.StatusCode <> 200 then
              raise EScraperHTTP.Create(Download.StatusCode, True);
            if (Data.Size = 0) or (Data.Size > 16 * 1024 * 1024) or
              not Download.HeaderValue['Content-Type'].StartsWith('image/', True) then
              raise EConvertError.Create('Invalid ScreenScraper artwork');
            Result := Data;
            Data := nil;
            Exit;
          finally
            Data.Free;
          end;
        end;
  finally
    Tried.Free;
  end;
end;

function TScreenScraperWorker.Scrape(const Job: TScraperJob; out Complete, Missing: Boolean): TScraperUpdate;

  function HasLogo(const Node: IXMLNode): Boolean;
  begin
    Result := ExistingArtwork(FStorage, Job.Folder, NodeText(Node, 'logo'));
  end;

  function ArtworkPath(const Directory, Extension: string): string;
  begin
    var Prefix := './media/' + Directory + '/';
    var Relative := SafeRelativePath(Job.RelativePath);
    Result := Prefix + ChangeFileExt(Relative, '.' + Extension);
    if ExistingArtwork(FStorage, Job.Folder, Result) then
    begin
      Result := Prefix + Relative + '.' + Extension;
      var I := 1;
      while ExistingArtwork(FStorage, Job.Folder, Result) do
      begin
        CheckCancelled;
        Result := Prefix + Relative + '-' + I.ToString + '.' + Extension;
        Inc(I);
      end;
    end;
  end;

begin
  Result := Default(TScraperUpdate);
  Result.Job := Job;
  Result.LogosOnly := FOptions.LogosOnly;
  Complete := True;
  Missing := False;
  var Relative := SafeRelativePath(Job.RelativePath);
  if (Relative = '') or not FStorage.Exists(Job.Location) then
    Exit;

  var XML := LoadGameList(FStorage, Job);
  var Node := FindGameNode(XML.DocumentElement, Job);
  if not Result.LogosOnly and GameListNodeHasMetadata(Node) then
    Exit;
  var NeedLogo := not HasLogo(Node);
  if Result.LogosOnly and not NeedLogo then
    Exit;
  var Response := Lookup(Job, Complete);
  if Response = nil then
  begin
    Missing := Complete;
    Exit;
  end;
  var CoverData, LogoData: TMemoryStream;
  CoverData := nil;
  LogoData := nil;
  try
    var Game := JSONValue(Response, 'response.jeu');
    var PreferredRegion := JSONText(Game, 'rom.romregions');
    var Regions := PreferredRegion.ToLower.Replace(' ', '').Trim([',']) + ',us,wor,eu,jp,*';
    var Languages := FOptions.Language + ',en,*';
    var CoverExt, LogoExt: string;
    if not Result.LogosOnly then
      CoverData := DownloadArtwork(Game, Regions, ['box-2D'], CoverExt);
    if NeedLogo then
    try
      LogoData := DownloadArtwork(Game, Regions, ['wheel-hd', 'wheel'], LogoExt);
    except
      on E: EAbort do
        raise;
      on E: Exception do
      begin
        if Result.LogosOnly or ((E is EScraperHTTP) and EScraperHTTP(E).StopsQueue) then
          raise;
        // An optional logo must not discard a successful metadata lookup.
        FStatus.Error := 'ScreenScraper or the ROM folder is unavailable.';
      end;
    end;
    if Result.LogosOnly and (LogoData = nil) then
      Exit;

    TMonitor.Enter(CatalogWriteLock);
    try
      CheckCancelled;
      Node := nil;
      XML := LoadGameList(FStorage, Job);
      Node := FindGameNode(XML.DocumentElement, Job);
      if not Result.LogosOnly and GameListNodeHasMetadata(Node) then
        Exit;
      var Logo := '';
      if (LogoData <> nil) and not HasLogo(Node) then
        Logo := ArtworkPath('wheels', LogoExt);
      if Result.LogosOnly and (Logo = '') then
        Exit;
      if Node = nil then
        Node := XML.DocumentElement.AddChild('game');
      FillField(Node, 'path', './' + Relative);
      if Logo <> '' then
      begin
        var Field := Node.ChildNodes.FindNode('logo');
        if Field = nil then
          Field := Node.AddChild('logo');
        Field.Text := Logo;
      end;
      var Cover := '';
      if not Result.LogosOnly then
      begin
        if CoverData <> nil then
          Cover := ArtworkPath('images', CoverExt);
        Node.Attributes['source'] := 'ScreenScraper';
        var ID := JSONText(Game, 'id');
        if ID <> '' then
          Node.Attributes['id'] := ID;
        var Title := JSONText(PickEntry(Game, 'noms', 'region', Regions), 'text');
        if Title = '' then
          Title := ChangeFileExt(Job.Name, '');
        FillField(Node, 'name', Title);
        FillField(Node, 'desc', JSONText(PickEntry(Game, 'synopsis', 'langue', Languages), 'text'));
        FillField(Node, 'developer', JSONText(Game, 'developpeur.text'));
        FillField(Node, 'publisher', JSONText(Game, 'editeur.text'));
        FillField(Node, 'players', JSONText(Game, 'joueurs.text'));
        var Date := JSONText(PickEntry(Game, 'dates', 'region', Regions), 'text').Replace('-', '');
        if Length(Date) = 4 then
          Date := Date + '0101'
        else if Length(Date) = 6 then
          Date := Date + '01';
        if Length(Date) = 8 then
          FillField(Node, 'releasedate', Date + 'T000000');
        var Score := JSONText(Game, 'note.text');
        if Score <> '' then
          FillField(Node, 'rating', FloatToStr(EnsureRange(StrToFloatDef(Score, 0, TFormatSettings.Invariant) / 20, 0.0, 1.0), TFormatSettings.Invariant));
        var Genres := JSONValue(Game, 'genres');
        if Genres is TJSONArray then
        begin
          var Genre := '';
          for var Entry in TJSONArray(Genres) do
          begin
            var Name := JSONText(PickEntry(Entry, 'noms', 'langue', Languages), 'text');
            if Name <> '' then
            begin
              if Genre <> '' then
                Genre := Genre + ', ';
              Genre := Genre + Name;
            end;
          end;
          FillField(Node, 'genre', Genre);
        end;
        FillField(Node, 'thumbnail', Cover);
      end;
      var Output := TMemoryStream.Create;
      try
        XML.SaveToStream(Output);
        CheckCancelled;
        if Cover <> '' then
          Result.Thumbnail := WriteArtwork(FStorage, Job.Folder, Cover, CoverData);
        if Logo <> '' then
          Result.Logo := WriteArtwork(FStorage, Job.Folder, Logo, LogoData);
        try
          WriteCatalog(FStorage, Job.Folder, Job.XMLFile, Output);
        except
          on E: EAbort do
            raise;
          on E: Exception do
            raise EScraperCatalogError.Create(E.Message);
        end;
      finally
        Output.Free;
      end;
      Result.Found := True;
      Result.Title := NodeText(Node, 'name');
      Result.ReleaseDate := NodeText(Node, 'releasedate');
      Result.Description := NodeText(Node, 'desc');
      Result.Developer := NodeText(Node, 'developer');
      Result.Genre := NodeText(Node, 'genre');
      Result.Players := NodeText(Node, 'players');
    finally
      TMonitor.Exit(CatalogWriteLock);
    end;
  finally
    LogoData.Free;
    CoverData.Free;
    Response.Free;
  end;
end;

procedure TScreenScraperWorker.Execute;
begin
  if Length(FJobs) = 0 then
  begin
    ProcessJobs(nil, nil);
    Exit;
  end;
  var Pending := TList<TPair<TScraperJob, string>>.Create;
  var Misses := TStringList.Create;
  try
    var Cache := LoadScraperMisses(FStorage);
    try
      for var Job in FJobs do
      begin
        if Terminated then
          Exit;
        if FOptions.LogosOnly and (Job.LogoLocation <> '') and FStorage.Exists(Job.LogoLocation) then
          Continue;
        var CacheKey := ScraperMissKey(FStorage, Job);
        if (Cache = nil) or (Cache.IndexOf(CacheKey) < 0) then
          Pending.Add(TPair<TScraperJob, string>.Create(Job, CacheKey));
      end;
    finally
      Cache.Free;
    end;
    if Pending.Count > 0 then
      ProcessJobs(Pending, Misses);
  finally
    try
      SaveScraperMisses(FStorage, Misses);
    finally
      Misses.Free;
      Pending.Free;
    end;
  end;
end;

procedure TScreenScraperWorker.ProcessJobs(const Jobs: TList<TPair<TScraperJob, string>>; const Misses: TStrings);

  procedure RecordFailure(const Error: Exception);
  begin
    // Transport errors can include the request URI and credentials.
    FStatus.Error := 'ScreenScraper or the ROM folder is unavailable.';
    FStatus.HTTPStatusCode := 0;
    if Error is EScraperHTTP then
    begin
      FStatus.Error := Error.Message;
      FStatus.HTTPStatusCode := EScraperHTTP(Error).Code;
    end;
  end;

begin
  try
    var AppID, AppPassword: string;
    ReadApplicationCredentials(AppID, AppPassword);
    if (AppID = '') or (AppPassword = '') then
    begin
      FStatus.Error := 'ScreenScraper developer credentials are missing.';
      PublishStatus;
      Exit;
    end;
    if not FOptions.Anonymous and ((FOptions.UserName = '') or (FOptions.Password = '')) then
    begin
      FStatus.Error := 'Enter your ScreenScraper username and password.';
      PublishStatus;
      Exit;
    end;
    FAuth := '&devid=' + Encode(AppID) + '&devpassword=' + Encode(AppPassword) + '&softname=RetroMul';
    if not FOptions.Anonymous then
      FAuth := FAuth + '&ssid=' + Encode(FOptions.UserName) + '&sspassword=' + Encode(FOptions.Password);
    FHTTP := THTTPClient.Create;
    try
      FHTTP.UserAgent := RetroMulUserAgent;
      FHTTP.HandleRedirects := False;
      FHTTP.ConnectionTimeout := 8000;
      FHTTP.ResponseTimeout := 45000;
      FHTTP.OnReceiveData := ReceiveData;
      if Length(FJobs) = 0 then
      begin
        FStatus := TScraperStatus.Empty;
        if FOptions.Anonymous then
          Request('jeuInfos.php', AnonymousQuotaQuery).Free
        else
          Request('ssuserInfos.php', '').Free;
        if (FStatus.Limit < 0) and (FStatus.FailedLimit < 0) then
        begin
          FStatus.Error := 'ScreenScraper did not report the daily quota.';
          PublishStatus;
        end;
        Exit;
      end;
      if not FOptions.Anonymous then
        Request('ssuserInfos.php', '').Free
      else if (FStatus.Remaining = 0) or (FStatus.FailedRemaining = 0) then
        FStatus := TScraperStatus.Empty;
      var BlockedCatalogs := THashSet<string>.Create;
      try
        var CurrentSystem := '';
        for var Pending in Jobs do
        begin
          CheckCancelled;
          if (FStatus.Remaining = 0) or (FStatus.FailedRemaining = 0) then
            Break;
          var Job := Pending.Key;
          if BlockedCatalogs.Contains(Job.XMLFile) then
            Continue;
          if CurrentSystem <> Job.SystemId then
          begin
            CurrentSystem := Job.SystemId;
            NotifyPlatform(CurrentSystem);
          end;
          var Update: TScraperUpdate;
          var Complete, Missing: Boolean;
          try
            Update := Scrape(Job, Complete, Missing);
          except
            on E: EAbort do
              raise;
            on E: EScraperCatalogError do
            begin
              BlockedCatalogs.Add(Job.XMLFile);
              if FStatus.Error = '' then
                RecordFailure(E);
              Continue;
            end;
            on E: Exception do
            begin
              CheckCancelled;
              if (E is EScraperHTTP) and EScraperHTTP(E).StopsQueue then
                raise;
              // Keep the failed job eligible for retry while the rest of the batch runs.
              RecordFailure(E);
              FRetryAfter := 5 * 60 * 1000;
              Continue;
            end;
          end;
          if not Complete then
            Break;
          if Missing then
            Misses.Add(Pending.Value);
          TMonitor.Enter(FUpdates);
          try
            FUpdates.Add(Update);
          finally
            TMonitor.Exit(FUpdates);
          end;
        end;
        if FStatus.Error <> '' then
          PublishStatus;
      finally
        BlockedCatalogs.Free;
      end;
      if (FStatus.Remaining = 0) or (FStatus.FailedRemaining = 0) then
        FRetryAfter := 60 * 60 * 1000;
    finally
      FHTTP.Free;
    end;
  except
    on E: EAbort do
      Exit;
    on E: Exception do
    begin
      if Terminated then
        Exit;
      FRetryAfter := 5 * 60 * 1000;
      RecordFailure(E);
      if E is EScraperHTTP then
      begin
        var Code := EScraperHTTP(E).Code;
        case Code of
          401, 403, 426:
            FRetryAfter := 0;
          430, 431:
            begin
              if Code = 430 then
                FStatus.Remaining := 0
              else
                FStatus.FailedRemaining := 0;
              FRetryAfter := 60 * 60 * 1000;
            end;
        end;
      end;
      PublishStatus;
    end;
  end;
end;

initialization
  StatusLock := TObject.Create;
  CatalogWriteLock := TObject.Create;
  MissCacheLock := TObject.Create;

finalization
  if QuotaWorker <> nil then
    QuotaWorker.Terminate;
  QuotaWorker.Free;
  MissCacheLock.Free;
  CatalogWriteLock.Free;
  StatusLock.Free;

end.

