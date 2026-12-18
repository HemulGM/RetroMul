unit RM.Platforms.Arcade;

interface

type
  TVSUniPlatform = class
  private
    class var
      FRegistered: Boolean;
  public
    class procedure RegisterPlatform; static;
  end;

  TVSDualPlatform = class
  private
    class var
      FRegistered: Boolean;
  public
    class procedure RegisterPlatform; static;
  end;

  TSG1000ArcadePlatform = class
  private
    class var
      FRegistered: Boolean;
  public
    class procedure RegisterPlatform; static;
  end;

  TMDArcadePlatform = class
  private
    class var
      FRegistered: Boolean;
  public
    class procedure RegisterPlatform; static;
  end;

  TMegaPlayPlatform = class
  private
    class var
      FRegistered: Boolean;
  public
    class procedure RegisterPlatform; static;
  end;

  TMegaTechPlatform = class
  private
    class var
      FRegistered: Boolean;
  public
    class procedure RegisterPlatform; static;
  end;

  TPlayChoice10Platform = class
  private
    class var
      FRegistered: Boolean;
  public
    class procedure RegisterPlatform; static;
  end;

  TSystem1Platform = class
  private
    class var
      FRegistered: Boolean;
  public
    class procedure RegisterPlatform; static;
  end;

  TSystem2Platform = class
  private
    class var
      FRegistered: Boolean;
  public
    class procedure RegisterPlatform; static;
  end;

  TSTVPlatform = class
  private
    class var
      FRegistered: Boolean;
  public
    class procedure RegisterPlatform; static;
  end;

implementation

uses
  System.SysUtils, RM.Settings.Builder, RM.Settings.Platform,
  Core.PlatformServices, Core.Emulation, Core.Emulation.Types, Core.Platforms,
  Core.Snapshots, Core.EmulatorRegistry, Core.Platforms.SegaArcade.Adapter,
  HW.SegaArcade.RomSets, HW.SegaArcade.Cartridge, HW.SegaArcade.Console,
  RM.Platforms.SegaArcade, Arcade.Firmware, Arcade.Board, Arcade.VS, Arcade.SG,
  Arcade.MD, Arcade.Mega, Arcade.PlayChoice, Arcade.System1, Arcade.STV;

const
  Ids: array[0..9] of string = (
    'vsuni',
    'vsdual',
    'sg1000a',
    'mdarcade',
    'megaplay',
    'megatech',
    'playch10',
    'system1',
    'system2',
    'stv');
  Names: array[0..9] of string = (
    'Nintendo VS. UniSystem',
    'Nintendo VS. DualSystem',
    'Sega SG-1000 Arcade',
    'Sega Mega Drive Arcade Bootlegs',
    'Sega Mega Play',
    'Sega Mega-Tech',
    'Nintendo PlayChoice-10',
    'Sega System 1',
    'Sega System 2',
    'Sega ST-V');
  Machines: array[0..9] of TSegaArcadeMachineClass = (
    TVSBoard,
    TVSBoard,
    TSGBoard,
    TMDBoard,
    TMegaBoard,
    TMegaBoard,
    TPlayChoiceBoard,
    TSystem1Board,
    TSystem1Board,
    TSTVBoard);
  PCB = 'M0,0 H96 V68 H76 V77 H21 V68 H0 Z M6,6 H18 V36 H6 Z M6,41 H18 V60 H6 Z ' +
    'M26,11 H84 V56 H26 Z M33,18 V49 H77 V18 Z M45,26 H65 V41 H45 Z';

type
  TBoardAdapter = class(TSegaArcadeCoreAdapter)
  public
    constructor Create(Context: TCoreLoadContext; Board: Integer);
  end;

  TGunAdapter = class(TBoardAdapter, IEmulationMouseInput, IEmulationPointerInput, IEmulationTouchInput)
  private
    FAim: TEmulatorAnalogPad;
    FTrigger, FContact: Boolean;
    FContactAim: TEmulatorAnalogPad;
    function GunPosition(X, Y: Integer; Valid: Boolean): TEmulatorAnalogPad;
  public
    function GetUsesPointer: Boolean;
    function GetUsesTouch: Boolean;
    procedure SendTouch(const Event: TEmulationTouchEvent);
    procedure SetPointer(X, Y: Integer; Valid: Boolean);
    procedure SendMouseDelta(DX, DY: Integer; Buttons: Byte);
    procedure ClearInput; override;
    function GetInputState: TEmulatorInput; override;
  end;

  TBoardSettings = class abstract(TSegaArcadeSettings)
  public
    procedure Video(Context: TSettingsPageBuilder); override;
  end;

  TVSUniSettings = class(TBoardSettings)
  protected
    function DIPSection: string; override;
  end;

  TVSDualSettings = class(TBoardSettings)
  protected
    function DIPSection: string; override;
  end;

  TSG1000ArcadeSettings = class(TBoardSettings)
  protected
    function DIPSection: string; override;
  end;

  TMDArcadeSettings = class(TBoardSettings)
  protected
    function DIPSection: string; override;
  end;

  TMegaPlaySettings = class(TBoardSettings)
  protected
    function DIPSection: string; override;
  end;

  TMegaTechSettings = class(TBoardSettings)
  protected
    function DIPSection: string; override;
  end;

  TPlayChoice10Settings = class(TBoardSettings)
  protected
    function DIPSection: string; override;
  end;

  TSystem1Settings = class(TBoardSettings)
  protected
    function DIPSection: string; override;
  end;

  TSystem2Settings = class(TBoardSettings)
  protected
    function DIPSection: string; override;
  end;

  TSTVSettings = class(TBoardSettings)
  public
    procedure Video(Context: TSettingsPageBuilder); override;
  protected
    function DIPSection: string; override;
  end;

function TGunAdapter.GetUsesPointer: Boolean;
begin
  Result := InputPortEnabled(0);
end;

function TGunAdapter.GetUsesTouch: Boolean;
begin
  Result := GetUsesPointer;
end;

procedure TGunAdapter.SendTouch(const Event: TEmulationTouchEvent);
begin
  if Event.Contact <> 0 then
    Exit;
  FContact := Event.Phase in [TEmulationTouchPhase.Down, TEmulationTouchPhase.Move];
  if FContact then
  begin
    FContactAim := GunPosition(Event.X, Event.Y, True);
  end;
  UpdateInput;
end;

procedure TGunAdapter.SetPointer(X, Y: Integer; Valid: Boolean);
begin
  FAim := GunPosition(X, Y, Valid);
  UpdateInput;
end;

function TGunAdapter.GunPosition(X, Y: Integer; Valid: Boolean): TEmulatorAnalogPad;
begin
  if FCart.RomSet.Board = 6 then
    Dec(Y, 240);
  Result := Default(TEmulatorAnalogPad);
  Result.Valid := Valid and (X >= 0) and (Y >= 0) and (X < 256) and (Y < 240);
  if Result.Valid then
  begin
    Result.X := (X * 65535 + 254) div 255 - 32768;
    Result.Y := (Y * 65535 + 238) div 239 - 32768;
  end;
end;

procedure TGunAdapter.SendMouseDelta(DX, DY: Integer; Buttons: Byte);
begin
  FTrigger := Buttons and 1 <> 0;
  UpdateInput;
end;

procedure TGunAdapter.ClearInput;
begin
  FAim.Valid := False;
  FTrigger := False;
  FContact := False;
  inherited;
end;

function TGunAdapter.GetInputState: TEmulatorInput;
begin
  Result := inherited;
  if not GetUsesPointer then
    Exit;
  if FContact then
  begin
    if FContactAim.Valid then
    begin
      Result.Analog[0] := FContactAim;
      Include(Result.Buttons, TEmulatorButton.A);
    end;
    Exit;
  end;
  if FAim.Valid then
    Result.Analog[0] := FAim;
  if FTrigger and FAim.Valid then
    Include(Result.Buttons, TEmulatorButton.A);
end;

procedure TBoardSettings.Video(Context: TSettingsPageBuilder);
begin
  inherited;
  Context.AddBoolean('Row' + DIPSection + 'Rewind', 'Rewind (hold F7)',
    'Keep recent states in memory. Reopen the game to apply.', 'Media', 'Rewind', True);
  Context.AddChoice('Row' + DIPSection + 'Speed', 'Fast-forward speed (hold F10)',
    'Accelerate any media while F10 is held. All hardware clocks are emulated; host audio is muted.',
    'Media', 'FastForwardSpeed', SettingChoices(['1x (normal)', '2x', '4x', '8x'], ['1', '2', '4', '8']), '4');
end;

function TVSUniSettings.DIPSection: string;
begin
  Result := Ids[0];
end;

function TVSDualSettings.DIPSection: string;
begin
  Result := Ids[1];
end;

function TSG1000ArcadeSettings.DIPSection: string;
begin
  Result := Ids[2];
end;

function TMDArcadeSettings.DIPSection: string;
begin
  Result := Ids[3];
end;

function TMegaPlaySettings.DIPSection: string;
begin
  Result := Ids[4];
end;

function TMegaTechSettings.DIPSection: string;
begin
  Result := Ids[5];
end;

function TPlayChoice10Settings.DIPSection: string;
begin
  Result := Ids[6];
end;

function TSystem1Settings.DIPSection: string;
begin
  Result := Ids[7];
end;

function TSystem2Settings.DIPSection: string;
begin
  Result := Ids[8];
end;

function TSTVSettings.DIPSection: string;
begin
  Result := Ids[9];
end;

procedure TSTVSettings.Video(Context: TSettingsPageBuilder);
begin
  inherited;
  Context.Heading('GroupSTVSystem', 'System');
  Context.AddChoice('RowSTVRegion', 'Region', 'Select the console region used by the BIOS.',
    'System', 'Region', SettingChoices(['Japan', 'North America', 'Europe'], ['1', '4', '12']), '1');
  with Context.AddPath('RowSTVBIOS', 'BIOS file', 'Optional 512 KiB BIOS override. A regional BIOS is built in.', 'Hardware', 'BIOS', '', False) do
  begin
    FileFilter := 'Boot ROM (*.bin;*.rom;*.gb)|*.bin;*.rom;*.gb|All files|*.*';
    PickerTitle := 'Choose boot ROM';
  end;
end;

constructor TBoardAdapter.Create(Context: TCoreLoadContext; Board: Integer);
begin
  inherited Create;
  FTimeControls := True;
  if Board >= 3 then
    FExtraButtons := [TEmulatorButton.X, TEmulatorButton.Y, TEmulatorButton.Z];
  var BIOSCRC: Cardinal := 0;
  var BIOSPath := '';
  if (Board = 9) and (Context.Storage <> nil) then
  begin
    var Ini := Context.Storage.ReadConfig(Context.Storage.ConfigFile(Ids[Board]));
    try
      case Ini.ReadInteger('System', 'Region', 1) of
        4:
          BIOSCRC := $D1BE2ADF;
        12:
          BIOSCRC := $F7722DA3;
      end;
      BIOSPath := Ini.ReadString('Hardware', 'BIOS', '');
    finally
      Ini.Free;
    end;
  end;
  Context.Stream.Position := 0;
  var Cart := TSegaArcadeCartridge.Create(Context.Stream, Context.RomName, Context.Storage,
    Names[Board], Ids[Board], IdentifyBoard, FindBoard, BoardFirmware, BIOSCRC, BIOSPath);
  InitializeCore(Cart, Machines[Board], Context.Storage, Context.RomName, Ids[Board],
    Names[Board], Ids[Board]);
end;

function Recognizer(Board: Integer): TCoreRecognizer;
begin
  Result :=
    function(Context: TCoreLoadContext): TCoreMatch
    begin
      Result := nil;
      var Game: TSegaArcadeRomSet;
      if not IdentifyBoard(Context.Archive, Context.SourceName, Game) or (Game.Board <> Board) then
        Exit;
      Result := TCoreMatch.Create(Ids[Board],
        function: IEmulationCore
        begin
          if ((Board = 0) and (Game.Crypto and 512 <> 0)) or (Game.Inputs = 'init_pc_gun') then
            Result := TGunAdapter.Create(Context, Board)
          else
            Result := TBoardAdapter.Create(Context, Board);
        end);
      Result.Format.SystemId := Ids[Board];
    end;
end;

procedure RegisterBoard(Board: Integer; Settings: TSettingsPlatformClass; Players: Integer);
begin
  var Id := Ids[Board];
  var Name := Names[Board];
  var Brand := Name.Split([' '])[0];
  TPlatformRegistry.RegisterPlatform(TPlatformKind.Arcade, Id, Name,
    Name.Substring(Brand.Length + 1), Brand, Name, Id, [Id], [], Id, Id, Players, '', 147);
  var Registration := TEmulationCoreRegistration.Create(Id, []);
  Registration.Add(TCoreLoadStage.Container, 20, Recognizer(Board));
  RegisterEmulationCore(Registration);
  RegisterSnapshotPolicy(Id, TSnapshotPolicy.Create(1));
  var Services := Default(TPlatformServices);
  Services.SetTitle :=
    function(Name: string): string
    begin
      var Game: TSegaArcadeRomSet;
      if FindBoard(Name, Game) and (Game.Board = Board) then
        Exit(Game.Title);
      Result := Name;
    end;
  case Board of
    4..6:
      Services.CompanionArchives := [Id];
    9:
      Services.CompanionArchives := ['stvbios'];
  end;
  RegisterPlatformServices(Id, Services);
  RegisterSegaArcadeServices(Id, PCB, Settings, Board >= 3, True);
end;

class procedure TVSUniPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterBoard(0, TVSUniSettings, 2);
  FRegistered := True;
end;

class procedure TVSDualPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterBoard(1, TVSDualSettings, 4);
  FRegistered := True;
end;

class procedure TSG1000ArcadePlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterBoard(2, TSG1000ArcadeSettings, 2);
  FRegistered := True;
end;

class procedure TMDArcadePlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterBoard(3, TMDArcadeSettings, 2);
  FRegistered := True;
end;

class procedure TMegaPlayPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterBoard(4, TMegaPlaySettings, 2);
  FRegistered := True;
end;

class procedure TMegaTechPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterBoard(5, TMegaTechSettings, 2);
  FRegistered := True;
end;

class procedure TPlayChoice10Platform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterBoard(6, TPlayChoice10Settings, 2);
  FRegistered := True;
end;

class procedure TSystem1Platform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterBoard(7, TSystem1Settings, 2);
  FRegistered := True;
end;

class procedure TSystem2Platform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterBoard(8, TSystem2Settings, 2);
  FRegistered := True;
end;

class procedure TSTVPlatform.RegisterPlatform;
begin
  if FRegistered then
    Exit;
  RegisterBoard(9, TSTVSettings, 4);
  FRegistered := True;
end;

end.

