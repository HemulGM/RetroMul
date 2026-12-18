unit RM.Platforms.SegaCE;

interface

type
  TSystemEPlatform = class
  private
    class var
      FRegistered: Boolean;
  public
    class procedure RegisterPlatform; static;
  end;

  TSystemCPlatform = class
  private
    class var
      FRegistered: Boolean;
  public
    class procedure RegisterPlatform; static;
  end;

  TSystemC2Platform = class
  private
    class var
      FRegistered: Boolean;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  System.SysUtils, RM.Settings.Platform, Core.PlatformServices, RA.Console,
  Core.Emulation, Core.Platforms, Core.Snapshots, Core.EmulatorRegistry,
  Core.Platforms.SegaArcade.Adapter, HW.SegaArcade.RomSets,
  HW.SegaArcade.Cartridge, HW.SegaArcade.Console, SegaCE.Board, SegaCE.SystemE,
  SegaCE.SystemC, RM.Platforms.SegaArcade;

const
  Sections: array[0..2] of string = ('SystemE', 'SystemC', 'SystemC2');
  Names: array[0..2] of string = ('System E', 'System C', 'System C2');
  BoardOutline = 'M0,0 H96 V68 H76 V77 H21 V68 H0 Z M6,6 H18 V36 H6 Z M6,41 H18 V60 H6 Z ' +
    'M25,6 H33 V12 H25 Z M37,6 H45 V12 H37 Z M49,6 H57 V12 H49 Z M61,6 H69 V12 H61 Z ' +
    'M73,6 H81 V12 H73 Z M28,68 H32 V75 H28 Z M40,68 H44 V75 H40 Z M52,68 H56 V75 H52 Z M64,68 H68 V75 H64 Z ';
  Icons: array[0..2] of string = (
    BoardOutline + 'M38,19 H74 V26 H46 V35 H69 V42 H46 V52 H74 V59 H38 Z',
    BoardOutline + 'M38,19 H74 V26 H46 V52 H74 V59 H38 Z',
    BoardOutline + 'M28,19 H53 V26 H35 V52 H53 V59 H28 Z M58,19 H85 V42 H65 V52 H85 V59 H58 V35 H78 V26 H58 Z');

type
  TSegaCEAdapter = class(TSegaArcadeCoreAdapter)
  public
    constructor Create(Context: TCoreLoadContext; Board: Integer);
  end;

  TSystemESettings = class(TSegaArcadeSettings)
  protected
    function DIPSection: string; override;
  end;

  TSystemCSettings = class(TSegaArcadeSettings)
  protected
    function DIPSection: string; override;
  end;

  TSystemC2Settings = class(TSegaArcadeSettings)
  protected
    function DIPSection: string; override;
  end;

function TSystemESettings.DIPSection: string;
begin
  Result := Sections[0];
end;

function TSystemCSettings.DIPSection: string;
begin
  Result := Sections[1];
end;

function TSystemC2Settings.DIPSection: string;
begin
  Result := Sections[2];
end;

constructor TSegaCEAdapter.Create(Context: TCoreLoadContext; Board: Integer);
begin
  inherited Create;
  var Machine: TSegaArcadeMachineClass := TSystemC;
  if Board = 0 then
    Machine := TSystemE;
  Context.Stream.Position := 0;
  var Cart := TSegaArcadeCartridge.Create(Context.Stream, Context.RomName, Context.Storage,
    Names[Board], Sections[Board], IdentifySegaCE, FindSegaCE);
  InitializeCore(Cart, Machine, Context.Storage, Context.RomName, Sections[Board].ToLower,
    'Sega ' + Names[Board], Sections[Board]);
end;

function Recognizer(Board: Integer): TCoreRecognizer;
begin
  Result :=
    function(Context: TCoreLoadContext): TCoreMatch
    begin
      Result := nil;
      var Game: TSegaArcadeRomSet;
      if not IdentifySegaCE(Context.Archive, Context.SourceName, Game) or (Game.Board <> Board) then
        Exit;
      Result := TCoreMatch.Create(Sections[Board],
        function: IEmulationCore
        begin
          Result := TSegaCEAdapter.Create(Context, Board);
        end);
      Result.Format.SystemId := Sections[Board].ToLower;
      if Game.ArchiveProgramMatched then
        Result.AchievementSetName := Game.Name;
    end;
end;

procedure RegisterBoard(Board: Integer; const Alias: string; Settings: TSettingsPlatformClass);
begin
  var Id := Sections[Board].ToLower;
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Arcade, Id, 'Sega ' + Names[Board],
    Names[Board], 'Sega', 'Sega ' + Sections[Board] + ' arcade', Id, [Id, Alias],
    [], Sections[Board], Id, 2, '', 147);
  var Registration := TEmulationCoreRegistration.Create(Sections[Board], []);
  Registration.Add(TCoreLoadStage.Container, 20, Recognizer(Board));
  RegisterEmulationCore(Registration);
  RegisterSnapshotPolicy(Id, TSnapshotPolicy.Create(1));
  RegisterSegaArcadeServices(Id, Icons[Board], Settings);
  RegisterPlatformAchievementMedia(Id, RAConsoleArcade, ['.zip', '.7z']);
end;

class procedure TSystemEPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterBoard(0, 'segae', TSystemESettings);
  FRegistered := True;
end;

class procedure TSystemCPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterBoard(1, 'segac', TSystemCSettings);
  FRegistered := True;
end;

class procedure TSystemC2Platform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterBoard(2, 'segac2', TSystemC2Settings);
  FRegistered := True;
end;

end.

