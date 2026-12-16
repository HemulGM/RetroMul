unit DC.Arcade;

interface

uses
  System.SysUtils, Core.Emulation.Types, Core.Snapshots, DC.Console;

type
  TDCArcadeEmulationMode = (CycleAccurate, Fast);

const
  DC_ARCADE_MODE_KEYS: array[TDCArcadeEmulationMode] of string = ('CycleAccurate', 'Fast');
  DC_ARCADE_DEFAULT_MODE = TDCArcadeEmulationMode.Fast;

type
  TDCArcadeConsole = class abstract
  private
    FEmulationMode: TDCArcadeEmulationMode;
    procedure SetEmulationMode(Value: TDCArcadeEmulationMode);
  protected
    FBoardName: string;
    FVertical: Boolean;
    FPlayers: Integer;
    procedure CreateMachine(const Config: TDCConsoleConfig);
  public
    Machine: TDCConsole;
    destructor Destroy; override;
    procedure SetInput(Player: Integer; const Buttons: TEmulatorButtons; Coin: Boolean); virtual; abstract;
    procedure Reset; virtual; abstract;
    function SaveBattery: TBytes; virtual; abstract;
    procedure LoadBattery(const Data: TBytes); virtual; abstract;
    procedure SerializeState(Archive: TStateArchive); virtual; abstract;
    property EmulationMode: TDCArcadeEmulationMode read FEmulationMode write SetEmulationMode;
    property BoardName: string read FBoardName;
    property Vertical: Boolean read FVertical;
    property Players: Integer read FPlayers;
  end;

implementation

procedure TDCArcadeConsole.CreateMachine(const Config: TDCConsoleConfig);
begin
  Machine := TDCConsole.Create(Config);
  SetEmulationMode(DC_ARCADE_DEFAULT_MODE);
end;

procedure TDCArcadeConsole.SetEmulationMode(Value: TDCArcadeEmulationMode);
begin
  // Host execution policy, deliberately outside the guest snapshot.
  // Never change raster paths while workers are processing the old frame.
  Machine.JoinRender;
  FEmulationMode := Value;
  var Fast := Value = TDCArcadeEmulationMode.Fast;
  Machine.CPU.IdleSkipping := Fast;
  Machine.CPU.FastVectors := Fast;
  {$IF Defined(CPUARM64) and Defined(ANDROID)}
  Machine.CPU.FastArcadeJIT := Fast;
  Machine.Renderer.Reduce3D := Fast;
  Machine.AICA.FastARM := Fast;
  {$ENDIF}
  Machine.Renderer.FastRaster := Fast;
end;

destructor TDCArcadeConsole.Destroy;
begin
  Machine.Free;
  inherited;
end;

end.
