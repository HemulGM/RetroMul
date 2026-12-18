unit Arcade.STV;

interface

uses
  System.SysUtils, HW.SegaArcade.Cartridge, HW.EEPROM93Cxx, Core.Snapshots,
  Saturn.Console, Arcade.Board;

type
  TSTVBoard = class(TArcadeBoard)
  private
    FSystem: TSaturnConsole;
    FEEPROM: TSerialEEPROM93Cxx;
    FMaskROM: TBytes;
    FIO: array[0..15] of Byte;
    FSlot: Byte;
    function ReadBoard(Address: Cardinal): Byte;
    procedure WriteBoard(Address: Cardinal; Value: Byte);
  public
    constructor Create(Cart: TSegaArcadeCartridge); override;
    destructor Destroy; override;
    procedure Reset; override;
    procedure RunFrame; override;
    function FrameRate: Double; override;
    function ScreenWidth: Integer; override;
    function ScreenHeight: Integer; override;
    function Battery: TBytes; override;
    procedure LoadBattery(const Data: TBytes); override;
    procedure SerializeState(State: TStateArchive); override;
  end;

implementation

uses
  Core.Emulation.Types;

procedure SwapWords(const Data: TBytes; Offset, Size: Integer);
begin
  for var I := 0 to Size div 2 - 1 do
  begin
    var A := Offset + I * 2;
    var V := Data[A];
    Data[A] := Data[A + 1];
    Data[A + 1] := V;
  end;
end;

constructor TSTVBoard.Create(Cart: TSegaArcadeCartridge);
begin
  inherited;
  var BIOS := Copy(Cart['bios']);
  SwapWords(BIOS, 0, Length(BIOS));
  FMaskROM := Copy(Cart['maincpu']);
  for var I := 0 to High(Cart.RomSet.Files) do
  begin
    var F := Cart.RomSet.Files[I];
    if (I < 31) and (Cart.RomSet.Crypto and (1 shl I) <> 0) then
      SwapWords(FMaskROM, F.Offset, F.Size);
  end;
  FEEPROM := TSerialEEPROM93Cxx.Create;
  var Factory := Copy(Cart['eeprom']);
  if Length(Factory) = 128 then
  begin
    SwapWords(Factory, 0, 128);
    FEEPROM.LoadBattery(Factory);
  end;
  var Region := 1;
  case BIOS[$808] of
    Ord('U'):
      Region := 4;
    Ord('E'):
      Region := 12;
  end;
  FSystem := TSaturnConsole.Create(BIOS, Region);
  FSystem.ExpansionRead := ReadBoard;
  FSystem.ExpansionWrite := WriteBoard;
  Reset;
end;

destructor TSTVBoard.Destroy;
begin
  FSystem.Free;
  FEEPROM.Free;
  inherited;
end;

procedure TSTVBoard.Reset;
begin
  FSlot := 0;
  FFrameNumber := 0;
  FillChar(FCoins, SizeOf(FCoins), 0);
  FillChar(FIO, SizeOf(FIO), 0);
  FIO[8] := $FF;
  FEEPROM.Reset;
  FSystem.Reset;
  FPixels := FSystem.Pixels;
end;

function TSTVBoard.ReadBoard(Address: Cardinal): Byte;
begin
  Result := $FF;
  if Address >= $02000000 then
  begin
    if FSlot = 0 then
      Result := FMaskROM[Address - $02000000];
    Exit;
  end;
  case Address of
    $75:
      Exit((DIP[0] and $40) or $3F);
    $77:
      Exit((DIP[1] and $66) or $18 or Byte(FEEPROM.Output));
  end;
  if not Odd(Address) then
    Exit;
  var Port := (Address shr 1) and 15;
  if (Port < 7) and (FIO[8] and (1 shl Port) = 0) then
    Exit(FIO[Port]);
  var K := FInput.Buttons;
  if Port = 1 then
    K := FInput.Buttons2;
  if Port = 4 then
    K := FInput.Buttons3;
  if Port = 5 then
    K := FInput.Buttons4;
  if FCart.RomSet.Inputs = 'stv6b' then
  begin
    if Port = 4 then
      Exit;
    if Port = 5 then
    begin
      for var I := 0 to 1 do
      begin
        K := FInput.PortButtons(I);
        var Extra := Ord(TEmulatorButton.X in K) or (Ord(TEmulatorButton.Y in K) shl 1) or
          (Ord(TEmulatorButton.Z in K) shl 2);
        Result := Result xor (Extra shl (4 * I));
      end;
      Exit;
    end;
    Exclude(K, TEmulatorButton.X);
  end;
  if Port in [4, 5] then
  begin
    Exclude(K, TEmulatorButton.X);
    if TEmulatorButton.Start in K then
      Include(K, TEmulatorButton.X);
  end;
  case Port of
    0, 1, 4, 5:
      Result := $FF xor (Ord(TEmulatorButton.A in K) or (Ord(TEmulatorButton.B in K) shl 1) or
        (Ord(TEmulatorButton.C in K) shl 2) or (Ord(TEmulatorButton.X in K) shl 3) or
        (Ord(TEmulatorButton.Down in K) shl 4) or (Ord(TEmulatorButton.Up in K) shl 5) or
        (Ord(TEmulatorButton.Right in K) shl 6) or (Ord(TEmulatorButton.Left in K) shl 7));
    2:
      Result := $FF xor (Ord((FCoins[0] > 0) or (TEmulatorButton.Select in K)) or
        (Ord((FCoins[1] > 0) or (TEmulatorButton.Select in FInput.Buttons2)) shl 1) or
        (Ord(TEmulatorButton.Mode in FInput.Buttons2) shl 2) or (Ord(TEmulatorButton.Mode in K) shl 3) or
        (Ord(TEmulatorButton.Start in K) shl 4) or (Ord(TEmulatorButton.Start in FInput.Buttons2) shl 5));
    3, 8, 14:
      Result := FIO[Port];
    13:
      Result := 0;
  end;
end;

procedure TSTVBoard.WriteBoard(Address: Cardinal; Value: Byte);
begin
  case Address of
    $75:
      begin
        FSlot := Value and 3;
        FEEPROM.Lines(Value and 4 <> 0, Value and 8 <> 0, Value and 16 <> 0);
      end;
    $77:
      FSystem.SetSoundReset(Value and 16 <> 0);
  else
    if Odd(Address) then
      FIO[(Address shr 1) and 15] := Value;
  end;
end;

procedure TSTVBoard.RunFrame;
begin
  FSystem.RunFrame;
  FPixels := FSystem.Pixels;
  FSamples := Copy(FSystem.Samples, 0, FSystem.SampleFrames * 2);
  FinishFrame;
end;

function TSTVBoard.FrameRate: Double;
begin
  Result := FSystem.FramesPerSecond;
end;

function TSTVBoard.ScreenWidth: Integer;
begin
  Result := FSystem.FrameWidth;
end;

function TSTVBoard.ScreenHeight: Integer;
begin
  Result := FSystem.FrameHeight;
end;

function TSTVBoard.Battery: TBytes;
begin
  Result := FEEPROM.Battery;
end;

procedure TSTVBoard.LoadBattery(const Data: TBytes);
begin
  if Length(Data) = 128 then
    FEEPROM.LoadBattery(Data);
end;

procedure TSTVBoard.SerializeState(State: TStateArchive);
begin
  State.Field(FFrameNumber, SizeOf(FFrameNumber));
  State.Field(FCoins, SizeOf(FCoins));
  State.Field(DIP, SizeOf(DIP));
  State.Field(FIO, SizeOf(FIO));
  State.Field(FSlot, 1);
  FEEPROM.SerializeState(State);
  FSystem.SerializeState(State);
  FPixels := FSystem.Pixels;
end;

end.

