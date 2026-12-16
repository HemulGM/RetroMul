unit Atomiswave.Console;

{$POINTERMATH ON}

interface

uses
  System.SysUtils, System.Classes, Core.Archive.Container, Core.Storage,
  Core.Snapshots, Core.Emulation.Types, DC.Arcade, DC.Maple,
  Atomiswave.Cartridge;

type
  TAtomiswaveConsole = class(TDCArcadeConsole)
  private
    FCart: TAtomiswaveCartridge;
    FPads: array[0..3] of TDCController;
    FTestRequest, FServiceRequest: Integer;
    FTestUntil, FServiceUntil: Int64;
    FCoinUntil: array[0..3] of Int64;
  public
    constructor Create(const Name: string; const Archive: IArchiveContainer; const Storage: IStorage; const BiosPath: string; out Identity: TBytes);
    destructor Destroy; override;
    procedure Reset; override;
    procedure PressTest;
    procedure PressService;
    procedure SetInput(Player: Integer; const Buttons: TEmulatorButtons; Coin: Boolean); override;
    function SaveBattery: TBytes; override;
    procedure LoadBattery(const Data: TBytes); override;
    procedure SerializeState(Archive: TStateArchive); override;
  end;

implementation

uses
  System.SyncObjs, System.DateUtils, DC.Console, DC.Types, Naomi.Layout,
  Core.EmbeddedFirmware, Media.CRC32;

{$R 'Atomiswave.Firmware.res' 'Atomiswave.Firmware.rc'}

type
  TArcadePad = class(TDCController)
  public
    function Handle(Command, Address: Byte; Data: PCardinal; Words: Integer; Reply: PCardinal; out Response: Byte): Integer; override;
  end;

function TArcadePad.Handle(Command, Address: Byte; Data: PCardinal; Words: Integer; Reply: PCardinal; out Response: Byte): Integer;
begin
  Result := inherited;
  if Response = 5 then
    Reply[1] := $FF663F00;
end;

function LoadAtomiswaveBIOS(const Storage: IStorage; const Path: string; out Data: TBytes): Cardinal;
const
  BIOS1 = $D3E80A9F;
  BIOS0 = $719B2B0B;
  InvalidExternal = 'Select a valid awbios.zip with bios1.ic23 or bios0.ic23, or clear the path to use the built-in BIOS.';
  InvalidEmbedded = 'Invalid built-in Atomiswave BIOS';
begin
  if Path = '' then
  begin
    var Stream := OpenEmbeddedFirmware(HInstance, 'RBDD8392D7220D0A6');
    try
      if Stream.Size <> DCFlashSize then
        raise EReadError.Create(InvalidEmbedded);
      SetLength(Data, DCFlashSize);
      Stream.ReadBuffer(Data[0], Length(Data));
    finally
      Stream.Free;
    end;
    Result := CRC32(Data);
    if Result <> BIOS1 then
      raise EReadError.Create(InvalidEmbedded);
    Exit;
  end;

  if not Storage.Exists(Path) then
    raise EReadError.Create(InvalidExternal);
  var Bios := NaomiArchive(Storage, Path);
  var Index := Bios.FindCRC(BIOS1);
  if Index < 0 then
    Index := Bios.FindCRC(BIOS0);
  if (Index < 0) or (Bios.Entries[Index].Size <> DCFlashSize) then
    raise EReadError.Create(InvalidExternal);
  Bios.Read(Index, Data);
  Result := CRC32(Data);
  if (Result <> BIOS1) and (Result <> BIOS0) then
    raise EReadError.Create(InvalidExternal);
end;

constructor TAtomiswaveConsole.Create(const Name: string; const Archive: IArchiveContainer; const Storage: IStorage; const BiosPath: string; out Identity: TBytes);
begin
  inherited Create;
  var Config := Default(TDCConsoleConfig);
  Config.Arcade := True;
  Config.Atomiswave := True;
  Config.Cable := TDCCable.VGA;
  Config.RTCSeconds := Cardinal(SecondsBetween(Now, EncodeDate(1950, 1, 1)));
  var BiosCRC := LoadAtomiswaveBIOS(Storage, BiosPath, Config.BootROM);
  Identity := TEncoding.UTF8.GetBytes(Name + '/' + IntToHex(BiosCRC, 8));
  SetLength(Config.BootROM, DCBootSize);
  FCart := TAtomiswaveCartridge.Create(Name, Archive);
  CreateMachine(Config);
  Machine.Holly.G1 := FCart;
  // The KO effect switches from a textured 3D stage to layered sprites.
  Machine.Renderer.ReduceLayers := SameText(Name, 'rumblef2');
  FBoardName := 'Atomiswave';
  FPlayers := 2;
  if SameText(Name, 'ggisuka') then
    FPlayers := 4;
  for var I := 0 to Players - 1 do
  begin
    FPads[I] := TArcadePad.Create;
    FPads[I].Pad.StickX := 128;
    FPads[I].Pad.StickY := 128;
    FPads[I].Pad.LeftTrigger := 128;
    FPads[I].Pad.RightTrigger := 128;
    Machine.Maple.Attach(I, 0, FPads[I]);
  end;
  Reset;
end;

destructor TAtomiswaveConsole.Destroy;
begin
  FCart.Free;
  inherited;
end;

procedure TAtomiswaveConsole.Reset;
begin
  Machine.Reset;
  Machine.CoinInputs := $0F;
  Machine.ExpansionID := 0;
  FTestUntil := 0;
  FServiceUntil := 0;
  FillChar(FCoinUntil, SizeOf(FCoinUntil), 0);
  for var I := 0 to Players - 1 do
    FPads[I].Pad.Buttons := 0;
  FCart.Reset;
end;

// The UI requests a switch press. Only the emulation thread changes the
// Maple packet, so a pause cannot consume the pulse before the game sees it.
procedure TAtomiswaveConsole.PressTest;
begin
  TInterlocked.Exchange(FTestRequest, 1);
end;

procedure TAtomiswaveConsole.PressService;
begin
  TInterlocked.Exchange(FServiceRequest, 1);
end;

procedure TAtomiswaveConsole.SetInput(Player: Integer; const Buttons: TEmulatorButtons; Coin: Boolean);
const
  Mask: array[TEmulatorButton] of Word = (MapleUp, MapleDown, MapleLeft, MapleRight,
    MapleA, MapleB, 0, MapleStart, MapleC, MapleX, MapleY, MapleZ, $2000);
begin
  if Cardinal(Player) >= Cardinal(Players) then
    Exit;
  var Bits: Word := 0;
  for var B in Buttons do
    Bits := Bits or Mask[B];
  if Player = 0 then
  begin
    if TInterlocked.Exchange(FTestRequest, 0) <> 0 then
      FTestUntil := Machine.FrameCount + 5;
    if TInterlocked.Exchange(FServiceRequest, 0) <> 0 then
      FServiceUntil := Machine.FrameCount + 5;
    if Machine.FrameCount < FTestUntil then
      Bits := Bits or $4000;
    if Machine.FrameCount < FServiceUntil then
      Bits := Bits or $2000;
  end;
  FPads[Player].Pad.Buttons := Bits;
  // JAMMA coin switches are active low, separate from the Maple pad.
  if Coin then
    FCoinUntil[Player] := Machine.FrameCount + 5;
  if Machine.FrameCount < FCoinUntil[Player] then
    Machine.CoinInputs := Machine.CoinInputs and not (1 shl Player)
  else
    Machine.CoinInputs := Machine.CoinInputs or (1 shl Player);
end;

function TAtomiswaveConsole.SaveBattery: TBytes;
begin
  SetLength(Result, DCFlashSize);
  Move(Machine.Memory.Flash^, Result[0], DCFlashSize);
end;

procedure TAtomiswaveConsole.LoadBattery(const Data: TBytes);
begin
  if Length(Data) = DCFlashSize then
    Move(Data[0], Machine.Memory.Flash^, DCFlashSize);
end;

procedure TAtomiswaveConsole.SerializeState(Archive: TStateArchive);
begin
  Machine.SerializeState(Archive);
  FCart.SerializeState(Archive);
  Archive.Field(Machine.CoinInputs, SizeOf(Machine.CoinInputs));
  Archive.Field(Machine.ExpansionID, SizeOf(Machine.ExpansionID));
  Archive.Field(FCoinUntil, SizeOf(FCoinUntil));
  Archive.Field(FTestUntil, SizeOf(FTestUntil));
  Archive.Field(FServiceUntil, SizeOf(FServiceUntil));
end;

end.

