unit Core.Platforms.Atomiswave.Adapter;

interface

uses
  Core.Emulation.Types, Core.Storage, Core.Archive.Container,
  Core.Platforms.DC.Arcade;

type
  TAtomiswaveCoreAdapter = class(TDCArcadeCoreAdapter, IEmulationGameActions)
  public
    function GetGameActions: TArray<TEmulationGameAction>;
    procedure ExecuteGameAction(const Id: string);
    constructor Create(const Name: string; const Archive: IArchiveContainer; const Storage: IStorage);
  end;

implementation

uses
  Atomiswave.Console;

constructor TAtomiswaveCoreAdapter.Create(const Name: string; const Archive: IArchiveContainer; const Storage: IStorage);
begin
  inherited Create;
  Initialize('atomiswave', 'Sammy Atomiswave', 'Atomiswave', Name, Storage);
  FConsole := TAtomiswaveConsole.Create(Name, Archive, Storage, FOptions.BiosPath, FIdentity);
  PrepareSaves;
end;

function TAtomiswaveCoreAdapter.GetGameActions: TArray<TEmulationGameAction>;
begin
  SetLength(Result, 2);
  Result[0].Id := 'test';
  Result[0].Caption := 'Test switch';
  Result[0].Enabled := True;
  Result[1].Id := 'service';
  Result[1].Caption := 'Service';
  Result[1].Enabled := True;
end;

procedure TAtomiswaveCoreAdapter.ExecuteGameAction(const Id: string);
begin
  if Id = 'test' then
    TAtomiswaveConsole(FConsole).PressTest
  else if Id = 'service' then
    TAtomiswaveConsole(FConsole).PressService;
end;

end.

