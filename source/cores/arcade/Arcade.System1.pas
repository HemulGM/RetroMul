unit Arcade.System1;

interface

uses
  System.SysUtils, HW.Z80, HW.I8751, HW.Sound.SN76489, HW.SegaArcade.Cartridge,
  Core.Snapshots, Arcade.Board;

type
  TSystem1Board = class(TArcadeBoard)
  private
    FMCU: TI8751;
    FBusControl: Byte;
    FMCUTime: Int64;
    FCPU, FSoundCPU: TZ80State;
    FBus, FSoundBus: TZ80ReadAndWriteCallbacks;
    FPSG: array[0..1] of TSN76489;
    FProgram, FOpcodes, FSound, FTiles, FSprites, FMixer: TBytes;
    FPalette: array[0..255] of Cardinal;
    FVideo: array[0..$3FFF] of Byte;
    FCollide: array[0..$43F] of Byte;
    FMixHit, FSpriteHit, FMode, FControl, FLatch, FBank: Byte;
    FSystem2, FRowScroll, FBank44, FEarly, FDials, FTwinStick: Boolean;
    FDial: array[0..1] of Byte;
    FCrop, FCycles, FSoundCycles, FPhase: Integer;
    function MCURead(Address: Word): Byte;
    procedure MCUWrite(Address: Word; Value: Byte);
    procedure MCUControl(Port, Value: Byte);
    function Fetch(Address: Integer; const ROM: TBytes): Byte;
    function Tile(Page, X, Y: Integer): Integer; inline;
    procedure Render(Y: Integer);
  public
    constructor Create(Cart: TSegaArcadeCartridge); override;
    destructor Destroy; override;
    procedure Reset; override;
    procedure RunFrame; override;
    function FrameRate: Double; override;
    function ScreenWidth: Integer; override;
    function ScreenHeight: Integer; override;
    procedure SerializeState(State: TStateArchive); override;
  end;

implementation

uses
  Core.Emulation.Types, HW.Sega315, HW.SegaCrypto;

function TSystem1Board.Fetch(Address: Integer; const ROM: TBytes): Byte;
begin
  if Address < $C000 then
  begin
    if (Address >= $8000) and (Length(FProgram) > $10000) then
      Inc(Address, $8000 + FBank * $4000);
    if Address < Length(ROM) then
      Exit(ROM[Address]);
    Exit($FF);
  end;
  case Address of
    $C000..$DFFF:
      Result := FRAM[Address - $C000];
    $E000..$EFFF:
      Result := FVideo[(Address and $FFF) + ((FControl and 6) shl 11)];
    $F000..$F3FF:
      Result := $7E or FMixHit or FCollide[Address and $3F];
    $F800..$FBFF:
      Result := $7E or FSpriteHit or FCollide[$40 + (Address and $3FF)];
  else
    Result := $FF;
  end;
end;

function ReadData(User: Pointer; Addr: Cardinal): Cardinal;
begin
  Result := TSystem1Board(User).Fetch(Word(Addr), TSystem1Board(User).FProgram);
end;

function ReadOpcode(User: Pointer; Addr: Cardinal): Cardinal;
begin
  Result := TSystem1Board(User).Fetch(Word(Addr), TSystem1Board(User).FOpcodes);
end;

procedure WriteData(User: Pointer; Addr, Data: Cardinal);
begin
  var B := TSystem1Board(User);
  case Addr of
    $C000..$DFFF:
      B.FRAM[Addr - $C000] := Byte(Data);
    $E000..$EFFF:
      B.FVideo[(Addr and $FFF) + ((B.FControl and 6) shl 11)] := Byte(Data);
    $F000..$F3FF:
      B.FCollide[Addr and $3F] := 0;
    $F400..$F7FF:
      B.FMixHit := 0;
    $F800..$FBFF:
      B.FCollide[$40 + (Addr and $3FF)] := 0;
    $FC00..$FFFF:
      B.FSpriteHit := 0;
  end;
end;

function ReadIO(User: Pointer; Addr: Cardinal): Cardinal;
begin
  var B := TSystem1Board(User);
  var K := B.FInput.Buttons;
  if Addr and 4 <> 0 then
    K := B.FInput.Buttons2;
  if B.FDials or B.FTwinStick then
    case Addr and 31 of
      0..7:
        begin
          if B.FDials then
            Exit(B.FDial[(Addr shr 2) and 1]);
          Exit($FF xor (Ord(TEmulatorButton.B in K) or (Ord(TEmulatorButton.Y in K) shl 1) or
            (Ord(TEmulatorButton.C in K) shl 2) or (Ord(TEmulatorButton.Z in K) shl 3) or
            (Ord(TEmulatorButton.Down in K) shl 4) or (Ord(TEmulatorButton.Up in K) shl 5) or
            (Ord(TEmulatorButton.Right in K) shl 6) or (Ord(TEmulatorButton.Left in K) shl 7)));
        end;
      12..15:
        if B.FDials and not B.FSystem2 then
        begin
          if Odd(Addr) then
            Exit(B.DIP[0]);
          Exit($FF);
        end;
    end;
  case Addr and 31 of
    0..7:
      Result := $FF xor (Ord(TEmulatorButton.C in K) or (Ord(TEmulatorButton.B in K) shl 1) or
        (Ord(TEmulatorButton.A in K) shl 2) or (Ord(TEmulatorButton.Down in K) shl 4) or
        (Ord(TEmulatorButton.Up in K) shl 5) or (Ord(TEmulatorButton.Right in K) shl 6) or
        (Ord(TEmulatorButton.Left in K) shl 7));
    8..11:
      Result := $FF xor (Ord((B.FCoins[0] > 0) or (TEmulatorButton.Select in K)) or
        (Ord((B.FCoins[1] > 0) or (TEmulatorButton.Select in B.FInput.Buttons2)) shl 1) or
        (Ord(TEmulatorButton.X in K) shl 2) or (Ord(TEmulatorButton.Mode in K) shl 3) or
        (Ord(TEmulatorButton.Start in K) shl 4) or (Ord(TEmulatorButton.Start in B.FInput.Buttons2) shl 5));
    12, 14:
      Result := B.DIP[0];
    13, 15..19:
      Result := B.DIP[1];
    20, 24:
      Result := B.FLatch;
    21, 25:
      Result := B.FMode;
    22:
      Result := B.FControl;
  else
    Result := $FF;
  end;
  if (B.FDials or B.FTwinStick) and (Addr and 28 = 8) then
  begin
    if B.FDials then
      Result := Result or 4;
    if TEmulatorButton.A in K then
      Result := Result xor $40;
    if TEmulatorButton.A in B.FInput.Buttons2 then
      Result := Result xor $80;
  end;
end;

procedure WriteIO(User: Pointer; Addr, Data: Cardinal);
begin
  var B := TSystem1Board(User);
  case Addr and 31 of
    20, 24:
      begin
        B.FLatch := Byte(Data);
        if Addr and 31 = 20 then
          B.FControl := B.FControl and $7F;
        Z80NonMaskableInterrupt(B.FSoundCPU);
      end;
    21, 25:
      begin
        B.FMode := Byte(Data);
        if Assigned(B.FMCU) then
          B.FMCU.SetIRQ(1, Data and $40 = 0);
        B.FBank := (Data shr 2) and 3;
        if B.FBank44 then
          B.FBank := (B.FBank and 1) or ((Data shr 5) and 2);
      end;
    22, 23:
      begin
        if Odd(Addr) then
        begin
          if Data and $80 <> 0 then
            Exit;
          var Mask := 1 shl ((Data shr 1) and 7);
          if Odd(Data) then
            Data := B.FControl or Mask
          else
            Data := B.FControl and not Mask;
        end;
        B.FControl := Byte(Data);
        if not B.FSystem2 then
          B.FControl := B.FControl and $F9;
      end;
  end;
end;

function ReadSound(User: Pointer; Addr: Cardinal): Cardinal;
begin
  var B := TSystem1Board(User);
  case Addr of
    0..$7FFF:
      Result := B.FSound[Addr];
    $8000..$9FFF:
      Result := B.FRAM[$2000 + (Addr and $7FF)];
    $E000..$FFFF:
      begin
        B.FControl := B.FControl or $80;
        Result := B.FLatch;
      end;
  else
    Result := $FF;
  end;
end;

procedure WriteSound(User: Pointer; Addr, Data: Cardinal);
begin
  var B := TSystem1Board(User);
  case Addr of
    $8000..$9FFF:
      B.FRAM[$2000 + (Addr and $7FF)] := Byte(Data);
    $A000..$BFFF:
      B.FPSG[0].Write(Byte(Data));
    $C000..$DFFF:
      B.FPSG[1].Write(Byte(Data));
  end;
end;

function TSystem1Board.MCURead(Address: Word): Byte;
begin
  case (FBusControl shr 3) and 3 of
    0:
      Result := Fetch(Address, FProgram);
    1:
      Result := FProgram[$10000 + Address];
    2:
      Result := ReadIO(Self, Address);
  else
    Result := $FF;
  end;
end;

procedure TSystem1Board.MCUWrite(Address: Word; Value: Byte);
begin
  case (FBusControl shr 3) and 3 of
    0:
      WriteData(Self, Address, Value);
    2:
      WriteIO(Self, Address, Value);
  end;
end;

procedure TSystem1Board.MCUControl(Port, Value: Byte);
begin
  if Port <> 1 then
    Exit;
  FBusControl := Value;
  Z80Interrupt(FCPU, Ord(not Odd(Value)));
end;

procedure ObserveCycle(User: Pointer; Kind: TZ80BusCycle; Address, Count: Cardinal);
begin
  if Kind = zbcAcknowledge then
    TSystem1Board(User).FMCU.PulseCounter(0);
end;

constructor TSystem1Board.Create(Cart: TSegaArcadeCartridge);
begin
  inherited;
  var Flags := Cart.RomSet.Crypto;
  FSystem2 := Cart.RomSet.Board = 8;
  FTwinStick := Cart.RomSet.Inputs = 'wmatch';
  FDials := (Cart.RomSet.Inputs = 'blockgal') or (Cart.RomSet.Inputs = 'blockgalb');
  FBank44 := Flags and $10000 <> 0;
  FRowScroll := Flags and $40000 <> 0;
  FEarly := Flags and $80000 <> 0;
  if Flags and $100000 <> 0 then
    FCrop := 8;
  SetLength(FRAM, $2800);
  SetLength(FPixels, ScreenWidth * ScreenHeight);
  FProgram := Copy(Cart['maincpu']);
  FSound := Cart['sound'];
  FTiles := Cart['tiles'];
  FSprites := Cart['sprites'];
  FMixer := Cart['lookup'];
  if Flags and $200000 <> 0 then
  begin
    // Korean daughterboard. A4/A5 are transposed on the graphics sockets.
    var Raw := FTiles;
    FTiles := Copy(Raw);
    for var I := 0 to $BFFF do
    begin
      var V := FProgram[I];
      FProgram[I] := (V and $FC) or ((V and 1) shl 1) or ((V and 2) shr 1);
      V := Raw[(I and $FFCF) or ((I and $10) shl 1) or ((I and $20) shr 1)];
      if I shr 14 = 1 then
        FTiles[I] := (V and $DD) or ((V and 2) shl 4) or ((V and $20) shr 4)
      else
        FTiles[I] := (V and $BE) or ((V and 1) shl 6) or ((V and $40) shr 6);
    end;
  end;
  if FDials and FSystem2 then
  begin
    FOpcodes := Copy(FProgram, $10000, $8000);
    SetLength(FProgram, $10000);
  end
  else if Flags and $20000 <> 0 then
    FOpcodes := Copy(FProgram, $20000, $20000)
  else if Flags and $FFFF = 8123 then
  begin
    var Key := Cart['key'];
    FOpcodes := Copy(FProgram);
    for var I := 0 to High(FProgram) do
    begin
      if FDials and (I >= $8000) then
        Break;
      var Address := I;
      if Address >= $8000 then
        Address := $8000 or (I and $3FFF);
      FOpcodes[I] := MC8123(Address, FProgram[I], Key, True);
      FProgram[I] := MC8123(Address, FProgram[I], Key, False);
    end;
  end
  else if Word(Flags) <> 0 then
    DecodeSega315(Word(Flags), FProgram, FOpcodes)
  else
    FOpcodes := FProgram;
  var Colors := Cart['color'];
  for var I := 0 to 255 do
  begin
    var RGB: Cardinal := $FF;
    if Length(Colors) >= $300 then
      for var J := 0 to 2 do
      begin
        var V := Colors[J * 256 + I];
        RGB := (RGB shl 8) or Cardinal(14 * (V and 1) + 31 * ((V shr 1) and 1) +
          67 * ((V shr 2) and 1) + 143 * ((V shr 3) and 1));
      end
    else
      RGB := $FF000000 or Cardinal(((I and 7) * 255 div 7) shl 16) or
        Cardinal((((I shr 3) and 7) * 255 div 7) shl 8) or Cardinal((I shr 6) * 85);
    FPalette[I] := RGB;
  end;
  FBus.UserData := Self;
  FBus.ReadCallback := ReadData;
  FBus.WriteCallback := WriteData;
  FBus.PortReadCallback := ReadIO;
  FBus.PortWriteCallback := WriteIO;
  if Length(Cart['mcu']) = 4096 then
  begin
    FMCU := TI8751.Create(Cart['mcu']);
    FMCU.ReadExternal := MCURead;
    FMCU.WriteExternal := MCUWrite;
    FMCU.WritePort := MCUControl;
    FBus.CycleCallback := ObserveCycle;
  end;
  FSoundBus.UserData := Self;
  FSoundBus.ReadCallback := ReadSound;
  FSoundBus.WriteCallback := WriteSound;
  for var I := 0 to 1 do
    FPSG[I] := TSN76489.Create(SN76489TI);
  Reset;
end;

destructor TSystem1Board.Destroy;
begin
  FMCU.Free;
  for var I := 0 to 1 do
    FPSG[I].Free;
  inherited;
end;

procedure TSystem1Board.Reset;
begin
  FCPU := Default(TZ80State);
  FSoundCPU := Default(TZ80State);
  Z80StateInitialise(FCPU);
  Z80StateInitialise(FSoundCPU);
  Z80Reset(FCPU);
  Z80Reset(FSoundCPU);
  for var I := 0 to 1 do
    FPSG[I].Reset(True);
  FMCUTime := 0;
  FBusControl := $FF;
  if Assigned(FMCU) then
    FMCU.Reset;
  FillChar(FDial, SizeOf(FDial), 0);
  FMode := 0;
  FControl := $80;
  FBank := 0;
  FLatch := 0;
  FPhase := 0;
  FCycles := 0;
  FSoundCycles := 0;
  FFrameNumber := 0;
  FMixHit := 0;
  FSpriteHit := 0;
  FillChar(FCollide, SizeOf(FCollide), 0);
  FillChar(FCoins, SizeOf(FCoins), 0);
end;

function TSystem1Board.Tile(Page, X, Y: Integer): Integer;
begin
  var A := (Page shl 11) + ((Y and $F8) shl 3) + ((X and $F8) shr 2);
  var Code := FVideo[A] or (FVideo[A + 1] shl 8);
  var Plane := Length(FTiles) div 3;
  A := ((((Code shr 4) and $800) or (Code and $7FF)) * 8 + (Y and 7)) mod Plane;
  var Shift := 7 - (X and 7);
  Result := ((Code shr 2) and $7F8) or (((FTiles[A] shr Shift) and 1) shl 2) or
    (((FTiles[A + Plane] shr Shift) and 1) shl 1) or ((FTiles[A + Plane * 2] shr Shift) and 1);
end;

procedure TSystem1Board.Render(Y: Integer);
var
  Row: array[0..255] of Word;
begin
  var Flip := FMode and $80 <> 0;
  FillChar(Row, SizeOf(Row), 0);
  for var N := 0 to 31 do
  begin
    var A := $1000 + N * 16;
    if FRAM[A] = $FF then
      Break;
    var Delta := Y - FRAM[A];
    if Flip then
      Delta := 255 - Y - FRAM[A];
    if (Delta <= 0) or (Delta > FRAM[A + 1] - FRAM[A]) then
      Continue;
    var Bank := FRAM[A + 3];
    var X := (FRAM[A + 2] + ((Bank and 1) shl 8)) shr 1;
    if FSystem2 then
      Inc(X, 7);
    Bank := Integer(((Bank shr 7) or ((Bank shr 5) and 2) or ((Bank shr 3) and 4)) * $8000) mod Length(FSprites);
    var Source := Word((FRAM[A + 6] + (FRAM[A + 7] shl 8)) + Delta * (FRAM[A + 4] + (FRAM[A + 5] shl 8)));
    var Direction := 1 - 2 * (Source shr 15);
    while X < 256 do
    begin
      var Pair := FSprites[Bank + (Source and $7FFF)];
      var Pen := Pair and $F;
      if Odd(X - (FRAM[A + 2] shr 1) - 7 * Ord(FSystem2)) then
      begin
        if Direction < 0 then
          Pen := Pair shr 4;
        Source := Word(Integer(Source) + Direction);
      end
      else if Direction > 0 then
        Pen := Pair shr 4;
      if Pen = 15 then
        Break;
      if Pen <> 0 then
      begin
        var DX := X;
        if Flip then
          DX := 255 - X;
        if Row[DX] <> 0 then
        begin
          FSpriteHit := $80;
          FCollide[$40 + N * 32 + (Row[DX] shr 4)] := 1;
        end;
        Row[DX] := N * 16 + Pen;
      end;
      Inc(X);
    end;
  end;
  var SX := (FVideo[$FFC] or (FVideo[$FFD] shl 8)) + 28;
  var SY := Integer(FVideo[$FBD]);
  if FSystem2 then
  begin
    var A := $7C0;
    if FRowScroll then
      Inc(A, (Y shr 3) * 2);
    SY := FVideo[$7BA];
    if Flip then
    begin
      A := $7F6;
      if FRowScroll then
        A := $7FE - (Y shr 3) * 2;
      SY := -Integer(FVideo[$784]);
    end;
    SX := ((FVideo[A] or (FVideo[A + 1] shl 8)) and $1FF) - 512 + 10;
    if Flip then
      SX := 1034 - SX;
  end
  else if Flip then
  begin
    SX := 640 - (SX and $1FF);
    SY := 764 - SY;
  end;
  var W := 256 - FCrop * 2;
  for var X := FCrop to 255 - FCrop do
  begin
    var BX := ((X * 2 - SX) div 2) and $1FF;
    var BY := (Y + SY) and $1FF;
    var Page := 0;
    if FSystem2 then
      Page := FVideo[$740 + (BX shr 8) * 2 + (BY shr 8) * 4] and 7;
    var Inv := 255 * Ord(Flip);
    var BG := Tile(Page, BX xor Inv, BY xor Inv);
    var FG := Tile(Ord(not FSystem2), X xor Inv, Y xor Inv);
    var S := Row[X];
    var Priority := FMixer[Ord(S = 0) or (Ord(FG and 7 = 0) shl 1) or ((FG shr 7) and 12) or
      (Ord(BG and 7 = 0) shl 4) or ((BG shr 4) and $60)];
    if (Priority and 4 = 0) and (FMode and $10 = 0) then
    begin
      FMixHit := $80;
      FCollide[((Priority and 8) shl 2) or (S shr 4)] := 1;
    end;
    var Pen := 0;
    if FMode and $10 = 0 then
      case Priority and 3 of
        0:
          Pen := S;
        1:
          Pen := $200 or (FG and $1FF);
      else
        Pen := $400 or (BG and $1FF);
      end;
    var Index := Y * W + X - FCrop;
    FPixels[Index] := FPalette[FRAM[$1800 + Pen]];
  end;
end;

procedure TSystem1Board.RunFrame;
begin
  var Count := 0;
  if FDials then
    for var I := 0 to 1 do
    begin
      var K := FInput.PortButtons(I);
      var Delta := 15 * (Ord(TEmulatorButton.Left in K) - Ord(TEmulatorButton.Right in K));
      if FInput.Analog[I].Valid then
        Dec(Delta, FInput.Analog[I].X div 2048);
      FDial[I] := (FDial[I] + Delta) and $FF;
    end;
  var AudioClock := 4000000;
  if FEarly then
    AudioClock := 2500000;
  SetLength(FSamples, 1500);
  for var Y := 0 to 259 do
  begin
    if Assigned(FMCU) then
    begin
      FMCU.SetIRQ(0, Y >= 224);
      // 8 MHz 8751, twelve oscillator clocks per machine cycle.
      for var Slice := 1 to 16 do
      begin
        Inc(FMCUTime, 16);
        while FMCU.Cycles * 6 < FMCUTime do
          FMCU.Step;
        if FBusControl and $40 <> 0 then
          Inc(FCycles, 16)
        else
          while FCycles < Slice * 16 do
            Inc(FCycles, Z80DoInstruction(FCPU, FBus, ReadOpcode));
      end;
    end
    else if Y = 224 then
      Z80Interrupt(FCPU, 1);
    if Y and 63 = 32 then
      Z80Interrupt(FSoundCPU, 1);
    while FCycles < 256 do
      Inc(FCycles, Z80DoInstruction(FCPU, FBus, ReadOpcode, True));
    Dec(FCycles, 256);
    var Budget := AudioClock div 15625;
    while FSoundCycles < Budget do
      Inc(FSoundCycles, Z80DoInstruction(FSoundCPU, FSoundBus, nil, True));
    Dec(FSoundCycles, Budget);
    FPSG[Ord(not FEarly)].Advance(Budget);
    FPSG[Ord(FEarly)].Advance(Budget div 2);
    Inc(FPhase, 44100);
    while FPhase >= 15625 do
    begin
      Dec(FPhase, 15625);
      var V := (FPSG[0].Sample * 2 + FPSG[1].Sample * 3) div 5;
      FSamples[Count] := V;
      FSamples[Count + 1] := V;
      Inc(Count, 2);
    end;
    if Y < 224 then
      Render(Y);
  end;
  SetLength(FSamples, Count);
  FinishFrame;
end;

function TSystem1Board.FrameRate: Double;
begin
  Result := 15625 / 260;
end;

function TSystem1Board.ScreenWidth: Integer;
begin
  Result := 256 - FCrop * 2;
end;

function TSystem1Board.ScreenHeight: Integer;
begin
  Result := 224;
end;

procedure TSystem1Board.SerializeState(State: TStateArchive);
begin
  inherited;
  State.Field(FCPU, SizeOf(FCPU));
  State.Field(FSoundCPU, SizeOf(FSoundCPU));
  if Assigned(FMCU) then
  begin
    State.Field(FBusControl, 1);
    State.Field(FMCUTime, 8);
    FMCU.SerializeState(State);
  end;
  if FDials then
    State.Field(FDial, SizeOf(FDial));
  State.Field(FVideo, SizeOf(FVideo));
  State.Field(FCollide, SizeOf(FCollide));
  State.Field(FMixHit, 1);
  State.Field(FSpriteHit, 1);
  State.Field(FMode, 1);
  State.Field(FControl, 1);
  State.Field(FLatch, 1);
  State.Field(FBank, 1);
  State.Field(FCycles, 4);
  State.Field(FSoundCycles, 4);
  State.Field(FPhase, 4);
  for var I := 0 to 1 do
    FPSG[I].SerializeState(State);
end;

end.

