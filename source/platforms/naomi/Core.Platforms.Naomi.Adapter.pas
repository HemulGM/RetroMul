unit Core.Platforms.Naomi.Adapter;

interface

uses
  System.Classes, Core.Storage, Core.Archive.Container, Naomi.Media,
  Core.Platforms.DC.Arcade;

type
  TNaomiKeys = TDCArcadeKeys;

  TNaomiConfig = TDCArcadeConfig;

  TNaomiWorker = TDCArcadeWorker;

  TNaomiCoreAdapter = class(TDCArcadeCoreAdapter)
  public
    constructor Create(const Game: TNaomiSet; const Archive: IArchiveContainer; const Storage: IStorage; const RomName: string; RawImage: TStream = nil);
  end;

implementation

constructor TNaomiCoreAdapter.Create(const Game: TNaomiSet; const Archive: IArchiveContainer; const Storage: IStorage; const RomName: string; RawImage: TStream);
begin
  inherited Create;
  Initialize('naomi', 'Sega NAOMI', 'Naomi', Game.Name, Storage);
  FConsole := Game.Load(Storage, RomName, FOptions.BiosPath, Archive, FIdentity, RawImage);
  PrepareSaves;
end;

end.

