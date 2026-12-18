unit Arcade.PlayChoice;

interface

uses
  System.SysUtils, Core.Snapshots, HW.SegaArcade.Cartridge, HW.Z80, HW.RP5H01,
  NES.Console, Arcade.Nintendo;

type
  TPlayChoiceBoard = class(TNintendoBoard)
  private
    FNES: TNesConsole;
    FCPU: TZ80State;
    FBus: TZ80ReadAndWriteCallbacks;
    FBios, FTiles, FKey: TBytes;
    FPalette: array[0..255] of Cardinal;
    FOutputs: Word;
    FTime: array[0..3] of Byte;
    FChip: TRP5H01;
    FCycles, FPhase: Integer;
    procedure Render;
    procedure Play;
  public
    constructor Create(Cart: TSegaArcadeCartridge); override;
    destructor Destroy; override;
    procedure RunFrame; override;
    procedure Reset; override;
    function ScreenWidth: Integer; override;
    function ScreenHeight: Integer; override;
    function FrameRate: Double; override;
    procedure SerializeState(State: TStateArchive); override;
  end;

implementation

uses
  System.Classes, Core.Emulation.Types, NES.Controller, NES.Types;

function ReadMem(User: Pointer; Address: Cardinal): Cardinal;
begin
  var B := TPlayChoiceBoard(User);
  case Address of
    $0000..$3FFF, $C000..$DFFF:
      Exit(B.FBios[Address]);
    $8000..$97FF:
      begin
        if (Address and $F800 = $8800) and (B.FOutputs and $8000 = 0) then
          Address := Address and $FBFF;
        Exit(B.FRAM[Address - $8000]);
      end;
    $E000..$FFFF:
      begin
        Result := $E7;
        if B.FOutputs and $7800 = 0 then
          Result := Result or B.FChip.Read(B.FKey);
        Exit;
      end;
  end;
  Result := $FF;
end;

procedure WriteMem(User: Pointer; Address, Data: Cardinal);
begin
  var B := TPlayChoiceBoard(User);
  case Address of
    $8000..$97FF:
      begin
        if (Address >= $9000) and Odd(B.FOutputs) then
          Exit;
        if (Address and $F800 = $8800) and (B.FOutputs and $8000 = 0) then
          Address := Address and $FBFF;
        B.FRAM[Address - $8000] := Byte(Data);
      end;
    $E000..$FFFF:
      if B.FOutputs and $7800 = 0 then
        B.FChip.Write(Byte(Data));
  end;
end;

function ReadPort(User: Pointer; Address: Cardinal): Cardinal;
begin
  var B := TPlayChoiceBoard(User);
  var K := B.FInput.Buttons;
  case Byte(Address) of
    0:
      Result := Ord(TEmulatorButton.X in K) or (Ord(TEmulatorButton.Y in K) shl 1) or
        (Ord(TEmulatorButton.Z in K) shl 2) or (Ord(not B.FNES.NMIDetected) shl 3) or
        (Ord((B.FCoins[1] > 0) or (TEmulatorButton.Select in B.FInput.Buttons2)) shl 5) or
        (Ord(TEmulatorButton.Mode in K) shl 6) or
        (Ord((B.FCoins[0] > 0) or (TEmulatorButton.Select in K)) shl 7);
    1, 2:
      Result := B.DIP[Byte(Address) - 1];
    3:
      begin
        B.FNES.NMIDetected := False;
        Result := 0;
      end;
  else
    Result := $FF;
  end;
end;

procedure WritePort(User: Pointer; Address, Data: Cardinal);
begin
  var B := TPlayChoiceBoard(User);
  var P := Byte(Address);
  if P < 16 then
  begin
    var Bit := 1 shl P;
    var Old := B.FOutputs;
    B.FOutputs := (Old and not Bit) or (Integer(Data and 1) shl P);
    if ((Old xor B.FOutputs) and Bit) <> 0 then
      case P of
        4:
          if not Odd(Data) then
            B.FNES.Reset;
        10:
          if Odd(Data) then
            B.FNES.Ppu.Reset;
      end;
  end
  else if P < 20 then
    B.FTime[P - 16] := Byte(Data);
end;

constructor TPlayChoiceBoard.Create(Cart: TSegaArcadeCartridge);
const
  Weights: array[0..3] of Integer = ($0E, $1F, $43, $8F);
begin
  inherited;
  SetLength(FRAM, $1800);
  SetLength(FPixels, ScreenWidth * ScreenHeight);
  FBios := Cart['bios'];
  FTiles := Cart['menu'];
  FKey := Cart['key'];
  var PROM := Cart['prom'];
  for var I := 0 to 255 do
  begin
    var RGB: Cardinal := $FF;
    for var C := 0 to 2 do
    begin
      var V := 0;
      for var J := 0 to 3 do
        if PROM[C * 256 + I] and (1 shl J) = 0 then
          Inc(V, Weights[J]);
      RGB := (RGB shl 8) or Cardinal(V);
    end;
    FPalette[I] := RGB;
  end;
  FBus.UserData := Self;
  FBus.ReadCallback := ReadMem;
  FBus.WriteCallback := WriteMem;
  FBus.PortReadCallback := ReadPort;
  FBus.PortWriteCallback := WritePort;
  FNES := TNesConsole.Create;
  var Mirror := 1;
  if Cart.RomSet.Inputs = 'init_pc_hrz' then
    Mirror := 0;
  if Cart.RomSet.Inputs = 'init_pcgboard_type2' then
    Mirror := 8;
  LoadBoardROM(FNES, Cart, Cart['maincpu'], Cart['chr'], Cart.RomSet.Crypto, Mirror, False);
  if Cart.RomSet.Inputs = 'init_pc_gun' then
    BindGun(FNES);
  Reset;
end;

destructor TPlayChoiceBoard.Destroy;
begin
  FNES.Free;
  inherited;
end;

procedure TPlayChoiceBoard.Reset;
begin
  FFrameNumber := 0;
  FGunX := 128;
  FGunY := 120;
  FOutputs := 0;
  FCycles := 0;
  FPhase := 0;
  FChip := Default(TRP5H01);
  FCPU := Default(TZ80State);
  Z80StateInitialise(FCPU);
  Z80Reset(FCPU);
  FNES.Reset;
  FNES.NMIDetected := False;
  FillChar(FCoins, SizeOf(FCoins), 0);
end;

procedure TPlayChoiceBoard.Render;
begin
  for var Y := 0 to 239 do
    for var X := 0 to 255 do
    begin
      var I := Y * 256 + X;
      FPixels[I] := $FF000000;
      if Odd(FOutputs) then
      begin
        var A := $1000 + ((Y shr 3) * 32 + (X shr 3)) * 2;
        var Tile := FRAM[A] + ((FRAM[A + 1] and 3) shl 8);
        var Color := FRAM[A + 1] and $F8;
        var Row := Tile * 8 + (Y and 7);
        for var Bit := 0 to 2 do
          Color := Color or (((FTiles[Bit * $2000 + Row] shr (7 - (X and 7))) and 1) shl (2 - Bit));
        FPixels[I] := FPalette[Color];
      end;
      FPixels[I + 61440] := $FF000000;
      if FOutputs and 4 <> 0 then
        FPixels[I + 61440] := FNES.Ppu.Frame[X, Y];
    end;
end;

procedure TPlayChoiceBoard.Play;
const
  Map: array[TNesButton] of TEmulatorButton = (TEmulatorButton.A, TEmulatorButton.B,
    TEmulatorButton.C, TEmulatorButton.Start, TEmulatorButton.Up, TEmulatorButton.Down,
    TEmulatorButton.Left, TEmulatorButton.Right);
var
  Mono: array[0..1023] of SmallInt;
begin
  for var B := Low(TNesButton) to High(TNesButton) do
  begin
    var Mask := B in [TNesButton.Start, TNesButton.Select];
    FNES.Controller1.SetButton(B, (Map[B] in FInput.Buttons) and (not Mask or (FOutputs and 2 <> 0)));
    FNES.Controller2.SetButton(B, (Map[B] in FInput.Buttons2) and not Mask);
  end;
  if FNES.Zapper.Enabled then
    Aim(FNES, FOutputs and 2 <> 0);
  FNES.RunFrame;
  var N := FNES.Apu.PopSamples(Mono);
  SetLength(FSamples, 2 * N);
  for var I := 0 to N - 1 do
  begin
    FSamples[2 * I] := Mono[I] * Ord(FOutputs and 8 <> 0);
    FSamples[2 * I + 1] := FSamples[2 * I];
  end;
end;

procedure TPlayChoiceBoard.RunFrame;
begin
  Inc(FPhase, 4000000);
  var Budget := FPhase div 60;
  FPhase := FPhase mod 60;
  while FCycles < Budget do
    Inc(FCycles, Z80DoInstruction(FCPU, FBus));
  Dec(FCycles, Budget);
  if FOutputs and $100 <> 0 then
    Z80NonMaskableInterrupt(FCPU)
  else if FOutputs and $200 = 0 then
    Z80Reset(FCPU);
  if FOutputs and $30 = $30 then
    Play
  else
  begin
    SetLength(FSamples, 1470);
    FillChar(FSamples[0], Length(FSamples) * 2, 0);
  end;
  Render;
  FinishFrame;
end;

function TPlayChoiceBoard.ScreenWidth: Integer;
begin
  Result := 256;
end;

function TPlayChoiceBoard.ScreenHeight: Integer;
begin
  Result := 480;
end;

function TPlayChoiceBoard.FrameRate: Double;
begin
  Result := 60;
end;

procedure TPlayChoiceBoard.SerializeState(State: TStateArchive);
begin
  inherited;
  State.Field(FGunX, 4);
  State.Field(FGunY, 4);
  State.Field(FOutputs, 2);
  State.Field(FTime, SizeOf(FTime));
  State.Field(FChip, SizeOf(FChip));
  State.Field(FCPU, SizeOf(FCPU));
  State.Field(FCycles, 4);
  State.Field(FPhase, 4);
  State.Field(FNES.NMIDetected, 1);
  TransferNES(FNES, State);
end;

end.

