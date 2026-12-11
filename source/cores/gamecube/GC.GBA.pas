unit GC.GBA;

interface

uses
  System.SysUtils, Core.Emulation.Types, Core.Snapshots, GC.Interfaces,
  GBA.Console;

type
  TGameCubeLocalGBA = class(TInterfacedObject, IGameCubeJoyBusDevice, IGameCubeLocalJoyBus)
  private
    FConsole: TGBAConsole;
    FHasClock: Boolean;
    FLastClock, FClockRemainder: UInt64;
    FCycleBudget: Int64;
  public
    constructor Create(const ROM, BIOS: TBytes);
    destructor Destroy; override;
    procedure Reset;
    procedure Advance(Clock: UInt64);
    procedure SetInput(const Input: TEmulatorInput; Port: Integer);
    function Exchange(const Request: TBytes; ReplyBytes: Integer; Clock: UInt64): TBytes;
    procedure SerializeState(State: TStateArchive);
  end;

implementation

uses
  System.Classes;

const
  GCCpuClock = 486000000;

constructor TGameCubeLocalGBA.Create(const ROM, BIOS: TBytes);
begin
  inherited Create;
  FConsole := TGBAConsole.Create(ROM, BIOS);
end;

destructor TGameCubeLocalGBA.Destroy;
begin
  FConsole.Free;
  inherited;
end;

procedure TGameCubeLocalGBA.Reset;
begin
  FHasClock := False;
  FLastClock := 0;
  FClockRemainder := 0;
  FCycleBudget := 0;
  FConsole.Reset;
end;

procedure TGameCubeLocalGBA.Advance(Clock: UInt64);
begin
  if not FHasClock then
  begin
    FHasClock := True;
    FLastClock := Clock;
    Exit;
  end;
  if Clock <= FLastClock then
    Exit;
  var Elapsed := Clock - FLastClock;
  FLastClock := Clock;
  var Subsecond := (Elapsed mod GCCpuClock) * GBA_CLOCK + FClockRemainder;
  FClockRemainder := Subsecond mod GCCpuClock;
  Inc(FCycleBudget, Int64((Elapsed div GCCpuClock) * GBA_CLOCK + Subsecond div GCCpuClock));
  FConsole.RunClocks(FCycleBudget);
end;

procedure TGameCubeLocalGBA.SetInput(const Input: TEmulatorInput; Port: Integer);
begin
  var Buttons: TEmulatorButtons := [];
  for var Button := Low(TEmulatorButton) to High(TEmulatorButton) do
    if Input.DigitalButton(Port, Button) then
      Include(Buttons, Button);
  FConsole.SetInput(Buttons);
end;

function TGameCubeLocalGBA.Exchange(const Request: TBytes; ReplyBytes: Integer; Clock: UInt64): TBytes;
begin
  Advance(Clock);
  Result := FConsole.ExchangeJoyBus(Request);
  if Length(Result) > ReplyBytes then
    SetLength(Result, ReplyBytes);
end;

procedure TGameCubeLocalGBA.SerializeState(State: TStateArchive);
begin
  State.Field(FHasClock, SizeOf(FHasClock));
  State.Field(FLastClock, SizeOf(FLastClock));
  State.Field(FClockRemainder, SizeOf(FClockRemainder));
  State.Field(FCycleBudget, SizeOf(FCycleBudget));
  if FClockRemainder >= GCCpuClock then
    raise EReadError.Create('Invalid GameCube GBA link clock');
  FConsole.SerializeState(State);
end;

end.

