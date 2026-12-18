unit Arcade.VS;

interface

uses
  System.SysUtils, Core.Snapshots, Core.Emulation.Types, HW.SegaArcade.Cartridge,
  NES.Console, NES.Controller, Arcade.Nintendo, Arcade.VSClone;

type
  TVSBoard = class(TNintendoBoard)
  private
    FClone: TVSClone;
    FAuxiliary: Boolean;
    FUnits: array[0..1] of TNesConsole;
    FLastSide, FIndex: Integer;
    FPrevious: array[0..3] of Boolean;
    function SecurityRead(Address: Word; out Value: Byte): Boolean;
    procedure Connect(Side: Integer);
    procedure ReadPanel(Side: Integer);
  public
    constructor Create(Cart: TSegaArcadeCartridge); override;
    destructor Destroy; override;
    function ScreenWidth: Integer; override;
    function ScreenHeight: Integer; override;
    function FrameRate: Double; override;
    function Battery: TBytes; override;
    procedure LoadBattery(const Data: TBytes); override;
    procedure Reset; override;
    procedure RunFrame; override;
    procedure SerializeState(State: TStateArchive); override;
  end;

implementation

uses
  System.Math, NES.Types, NES.Consts;

function TVSBoard.SecurityRead(Address: Word; out Value: Byte): Boolean;
const
  // Serial response PROMs 127 and 128. See MAME-NOTICE.txt.
  Prom: array[0..1, 0..31] of Byte = (
    ($FF, $FD, $F5, $F4, $B4, $B4, $A6, $2E, $2F, $6F, $6F, $7D, $D5, $D4, $94, $94,
    $86, $2E, $2F, $6F, $6B, $79, $D1, $D0, $92, $92, $8D, $65, $64, $34, $B0, $A2),
    ($FF, $BF, $B7, $97, $97, $17, $57, $4F, $6F, $6B, $EB, $A9, $B1, $90, $94, $14,
    $56, $4E, $6F, $6B, $EB, $A9, $B1, $90, $D4, $5C, $3E, $26, $87, $83, $13, $00));
begin
  Result := True;
  var Chip := FCart.RomSet.Inputs;
  if Chip = 'supxevs' then
    case Address of
      $54FF:
        begin
          FIndex := FIndex xor 1;
          Value := 5;
        end;
      $5678:
        Value := FIndex and 1;
      $578F:
        Value := $D1 xor ($58 * (FIndex and 1));
      $5567:
        Value := $3E xor (9 * (FIndex and 1));
    else
      Exit(False);
    end
  else if ((Address and $FFFE) = $5E00) or
    ((Chip = 'rbibb') and ((Address and $FFFE) = $5600)) then
  begin
    Value := 0;
    if Odd(Address) then
    begin
      Value := Prom[Ord(Chip = 'tkoboxng'), FIndex and 31];
      FIndex := (FIndex + 1) and 31;
    end
    else
      FIndex := 0;
  end
  else
    Result := False;
end;

procedure TVSBoard.Connect(Side: Integer);
const
  Security: array[0..4] of Byte = (0, $1B, $3D, $1C, $1B);
begin
  var N := TNesConsole.Create;
  FUnits[Side] := N;
  var Flags := FCart.RomSet.Crypto;
  var Mapper := Flags and 255;
  var PRG := FCart['maincpu'];
  var CHR := FCart['gfx1'];
  if (Side = 1) and FAuxiliary then
  begin
    // The main side has only a program in socket 1A.
    // Its reset and IRQ vectors are in the last 8 KiB. It handshakes
    // with the game through the shared SRAM and the two IRQ lines.
    SetLength(PRG, $8000);
    FillChar(PRG[0], Length(PRG), $FF);
    Move(FCart['aux'][0], PRG[$6000], $2000);
    CHR := nil;
    Mapper := 0;
  end
  else if (Side = 1) and (FCart.RomSet.Inputs <> 'vstwin') then
  begin
    PRG := Copy(FCart['sub'], $8000, $8000);
    CHR := FCart['gfx2'];
  end;
  // Gumshoe switches the first 8 KiB socket, the other three stay fixed.
  if Length(PRG) = $A000 then
  begin
    var Raw := PRG;
    PRG := Copy(Raw, 0, $2000) + Copy(Raw, $4000, $6000) +
      Copy(Raw, $2000, $8000);
  end;
  LoadBoardROM(N, FCart, PRG, CHR, Mapper, 8, True);
  N.Bus.VsRAM := @FRAM[0];
  N.Bus.VsSecurity := Security[(Flags shr 10) and 7];
  var Chip := FCart.RomSet.Inputs;
  if Chip = 'vs_smbbl' then
    FClone := TVSClone.Create(N, FCart);
  if (Chip = 'rbibb') or (Chip = 'tkoboxng') or (Chip = 'supxevs') then
    N.Bus.VsProtection := SecurityRead;
  N.Controller1.SwapStartSelect := False;
  N.Controller2.SwapStartSelect := False;
  if (Flags and 512 <> 0) and (Side = 0) then
    BindGun(N);
end;

constructor TVSBoard.Create(Cart: TSegaArcadeCartridge);
begin
  inherited;
  FAuxiliary := Cart.RomSet.Inputs = 'vsaux';
  // Some MDS-04 installations have identical PRG and CHR chips on both
  // sides. Each CPU sees a different cabinet bit and its own IRQ input.
  FLastSide := Ord((Cart.RomSet.Board = 1) or FAuxiliary or (Cart.RomSet.Inputs = 'vstwin'));
  SetLength(FRAM, $800);
  SetLength(FPixels, ScreenWidth * ScreenHeight);
  for var I := 0 to FLastSide do
    Connect(I);
  if FLastSide = 1 then
    for var I := 0 to 1 do
      FUnits[I].Bus.VsPeer := FUnits[1 - I].Bus;
  Reset;
end;

destructor TVSBoard.Destroy;
begin
  FClone.Free;
  for var N in FUnits do
    N.Free;
  inherited;
end;

procedure TVSBoard.Reset;
begin
  FFrameNumber := 0;
  FIndex := 0;
  FGunX := 128;
  FGunY := 120;
  FillChar(FPrevious, SizeOf(FPrevious), 0);
  FillChar(FCoins, SizeOf(FCoins), 0);
  for var I := 0 to FLastSide do
  begin
    FUnits[I].Reset;
    FUnits[I].Bus.VsIRQ := False;
    FUnits[I].Bus.VsCounter := 0;
  end;
  if Assigned(FClone) then
    FClone.Reset;
end;

procedure TVSBoard.ReadPanel(Side: Integer);
const
  Map: array[TNesButton] of TEmulatorButton = (TEmulatorButton.A, TEmulatorButton.B,
    TEmulatorButton.Start, TEmulatorButton.C, TEmulatorButton.Up, TEmulatorButton.Down,
    TEmulatorButton.Left, TEmulatorButton.Right);
begin
  var N := FUnits[Side];
  N.Bus.VsDIP := DIP[Side];
  N.Bus.VsPanel := (Side xor Ord(FAuxiliary)) shl 7;
  if (FCart.RomSet.Board = 0) and (Side = 1) then
    Exit;
  for var Port := 0 to 1 do
  begin
    var P := 2 * Side + Port;
    var Keys := FInput.PortButtons(P);
    var Joy := FInput.PortButtons(P xor ((FCart.RomSet.Crypto shr 8) and 1));
    var Pad := N.Controller1;
    if Port = 1 then
      Pad := N.Controller2;
    for var B := Low(TNesButton) to High(TNesButton) do
      if (B = TNesButton.Start) and (FCart.RomSet.Crypto and $2000 <> 0) then
        Pad.SetButton(B, True)
      else if B in [TNesButton.Select, TNesButton.Start] then
        Pad.SetButton(B, Map[B] in Keys)
      else
        Pad.SetButton(B, Map[B] in Joy);
    if TEmulatorButton.Mode in Keys then
      N.Bus.VsPanel := N.Bus.VsPanel or 4;
    var Coin := TEmulatorButton.Select in Keys;
    if (Side = 0) and (FCoins[Port] > 0) then
      Coin := True;
    if Coin and not FPrevious[P] then
      if Port = 0 then
        N.InsertCoin1
      else
        N.InsertCoin2;
    FPrevious[P] := Coin;
  end;
  if N.Zapper.Enabled then
    Aim(N, True);
end;

procedure TVSBoard.RunFrame;
var
  Sound: array[0..1, 0..1023] of SmallInt;
begin
  for var I := 0 to FLastSide do
    ReadPanel(I);
  if Assigned(FClone) then
  begin
    FClone.Run(FPixels, FSamples);
    FinishFrame;
    Exit;
  end;
  if FLastSide = 0 then
    FUnits[0].RunFrame
  else
  begin
    // The two boards share the clock and a 2 KiB SRAM. Interleave at M2.
    for var N in FUnits do
      N.Ppu.FrameReady := False;
    while not (FUnits[0].Ppu.FrameReady and FUnits[1].Ppu.FrameReady) do
      for var N in FUnits do
        if not N.Ppu.FrameReady then
          N.Clock;
    for var N in FUnits do
    begin
      N.Ppu.RebuildFrame;
      N.CheckCpuState;
    end;
  end;
  var Count := 1024;
  for var I := 0 to FLastSide do
  begin
    var N := FUnits[I];
    Count := Min(Count, N.Apu.PopSamples(Sound[I]));
    if (I = 1) and (ScreenWidth = 256) then
      Continue;
    for var Y := 0 to 239 do
      for var X := 0 to 255 do
        FPixels[Y * ScreenWidth + I * 256 + X] := N.Ppu.Frame[X, Y];
  end;
  SetLength(FSamples, 2 * Count);
  for var I := 0 to Count - 1 do
  begin
    FSamples[2 * I] := Sound[0, I];
    FSamples[2 * I + 1] := Sound[Ord(FCart.RomSet.Board = 1), I];
  end;
  FinishFrame;
end;

function TVSBoard.ScreenWidth: Integer;
begin
  if FCart.RomSet.Board = 0 then
    Exit(256);
  Result := 256 * (FLastSide + 1);
end;

function TVSBoard.ScreenHeight: Integer;
begin
  Result := 240;
end;

function TVSBoard.FrameRate: Double;
begin
  if Assigned(FClone) then
    Exit(56.69);
  Result := NES.Consts.FrameRate(TNesRegion.NTSC);
end;

function TVSBoard.Battery: TBytes;
begin
  Result := Copy(FRAM);
end;

procedure TVSBoard.LoadBattery(const Data: TBytes);
begin
  if Length(Data) = Length(FRAM) then
    Move(Data[0], FRAM[0], Length(FRAM));
end;

procedure TVSBoard.SerializeState(State: TStateArchive);
begin
  inherited;
  if Assigned(FClone) then
    FClone.SerializeState(State);
  State.Field(FIndex, SizeOf(FIndex));
  State.Field(FGunX, SizeOf(FGunX));
  State.Field(FGunY, SizeOf(FGunY));
  State.Field(FPrevious, SizeOf(FPrevious));
  for var I := 0 to FLastSide do
  begin
    var N := FUnits[I];
    State.Field(N.Bus.VsIRQ, SizeOf(Boolean));
    State.Field(N.Bus.VsCounter, 1);
    TransferNES(N, State);
  end;
end;

end.

