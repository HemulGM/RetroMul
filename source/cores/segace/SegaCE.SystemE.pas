unit SegaCE.SystemE;

interface

uses
  System.SysUtils, Core.Snapshots, HW.SegaArcade.Cartridge, HW.Sega8.VDP,
  HW.Sound.SN76489, HW.Z80, SegaCE.Board;

type
  TSystemE = class(TSegaCEBoard)
  private
    FCPU: TZ80State;
    FBus: TZ80ReadAndWriteCallbacks;
    FVDP: array[0..1] of TSMSVDP;
    FHidden: array[0..1] of TBytes;
    FOpcodes: TBytes;
    FSecond: TSN76489;
    FBank, FPPI: Byte;
    FWheel: Integer;
    FDial: array[0..1] of Word;
    function Fetch(Address: Word; const ROM: TBytes): Byte;
    function ReadPort(Port: Byte): Byte;
    procedure WritePort(Port, Value: Byte);
  protected
    procedure ClockAudio(Ticks: Integer; out Left, Right: Integer); override;
  public
    constructor Create(Cart: TSegaArcadeCartridge); override;
    destructor Destroy; override;
    procedure Reset; override;
    procedure RunFrame; override;
    function ScreenWidth: Integer; override;
    function ScreenHeight: Integer; override;
    procedure SerializeState(State: TStateArchive); override;
    property CPU: TZ80State read FCPU;
  end;

implementation

uses
  System.Math, System.Classes, Core.Emulation.Types, HW.SegaCrypto;

// 315-5177 address-dependent even-bit wiring.
function Decode5177(Address: Integer; Value: Byte; Opcode: Boolean): Byte;
const
  Masks: array[0..127] of Byte = (
    $04, $54, $51, $15, $40, $44, $01, $51, $55, $10, $44, $41,
    $05, $55, $50, $14, $41, $45, $00, $50, $54, $11, $45, $40,
    $04, $54, $51, $15, $40, $44, $01, $51, $55, $10, $44, $41,
    $05, $55, $50, $14, $41, $45, $00, $50, $54, $11, $45, $40,
    $04, $54, $51, $15, $40, $44, $01, $51, $55, $10, $44, $41,
    $05, $55, $50, $14, $04, $54, $51, $15, $40, $44, $01, $51,
    $55, $10, $44, $41, $05, $55, $50, $14, $41, $45, $00, $50,
    $54, $11, $45, $40, $04, $54, $51, $15, $40, $44, $01, $51,
    $55, $10, $44, $41, $05, $55, $50, $14, $41, $45, $00, $50,
    $54, $11, $45, $40, $04, $54, $51, $15, $40, $44, $01, $51,
    $55, $10, $44, $41, $05, $55, $50, $14);
  Wiring: array[0..127] of Byte = (
    $E4, $E4, $E4, $E4, $B4, $B4, $B4, $B4, $B4, $6C, $6C, $6C,
    $6C, $6C, $27, $27, $27, $27, $D8, $D8, $D8, $D8, $D8, $C6,
    $C6, $C6, $C6, $C6, $E1, $E1, $E1, $E1, $E1, $78, $78, $78,
    $78, $78, $9C, $9C, $9C, $9C, $B1, $B1, $B1, $B1, $B1, $C9,
    $C9, $C9, $C9, $C9, $39, $39, $39, $39, $39, $8D, $8D, $8D,
    $8D, $8D, $2D, $2D, $9C, $9C, $9C, $9C, $B1, $B1, $B1, $B1,
    $B1, $C9, $C9, $C9, $C9, $C9, $39, $39, $39, $39, $8D, $8D,
    $8D, $8D, $8D, $2D, $2D, $2D, $2D, $2D, $D2, $D2, $D2, $D2,
    $D2, $72, $72, $72, $72, $72, $36, $36, $36, $36, $4E, $4E,
    $4E, $4E, $4E, $1E, $1E, $1E, $1E, $1E, $93, $93, $93, $93,
    $93, $63, $63, $63, $63, $63, $87, $87);
begin
  var Row := ((Address shr 8) and 64) or ((Address shr 7) and 32) or
    ((Address shr 5) and 16) or ((Address shr 3) and 8) or
    ((Address shr 1) and 4) or ((Address and 1) shl 1) or Ord(not Opcode);
  Result := Value and $AA;
  for var I := 0 to 3 do
    Result := Result or (((Value shr (((Wiring[Row] shr (I * 2)) and 3) * 2)) and 1) shl (I * 2));
  Result := Result xor Masks[Row];
end;

function TSystemE.Fetch(Address: Word; const ROM: TBytes): Byte;
begin
  if Address >= $C000 then
    Exit(FRAM[Address and $3FFF]);
  if Address < $8000 then
    Exit(ROM[Address]);
  var Offset := $10000 + (FBank and 15) * $4000 + (Address and $3FFF);
  if Offset >= Length(ROM) then
    Exit($FF);
  Result := ROM[Offset];
end;

function ReadMemory(User: Pointer; Address: Cardinal): Cardinal;
begin
  Result := TSystemE(User).Fetch(Word(Address), TSystemE(User).FProgram);
end;

function ReadOpcode(User: Pointer; Address: Cardinal): Cardinal;
begin
  Result := TSystemE(User).Fetch(Word(Address), TSystemE(User).FOpcodes);
end;

procedure WriteMemory(User: Pointer; Address, Value: Cardinal);
begin
  var Board := TSystemE(User);
  if Address >= $C000 then
    Board.FRAM[Address and $3FFF] := Byte(Value)
  else if Address >= $8000 then
    Board.FHidden[Ord(Board.FBank and $20 = 0)][Address and $3FFF] := Byte(Value);
end;

function PortIn(User: Pointer; Address: Cardinal): Cardinal;
begin
  Result := TSystemE(User).ReadPort(Byte(Address));
end;

procedure PortOut(User: Pointer; Address, Value: Cardinal);
begin
  TSystemE(User).WritePort(Byte(Address), Byte(Value));
end;

constructor TSystemE.Create(Cart: TSegaArcadeCartridge);
begin
  inherited;
  SetLength(FRAM, $4000);
  for var I := 0 to 1 do
  begin
    FVDP[I] := TSMSVDP.Create(True);
    SetLength(FHidden[I], $4000);
  end;
  FSecond := TSN76489.Create(SN76489Sega);
  FBus.UserData := Self;
  FBus.ReadCallback := ReadMemory;
  FBus.WriteCallback := WriteMemory;
  FBus.PortReadCallback := PortIn;
  FBus.PortWriteCallback := PortOut;
  var Key := Cart['maincpu:key'];
  FOpcodes := FProgram;
  if (Length(Key) = $2000) or (Cart.RomSet.Name = 'astrofl') then
  begin
    FOpcodes := Copy(FProgram);
    FProgram := Copy(FProgram);
    var Last := $7FFF;
    if Cart.RomSet.Name = 'opaopa' then
      Last := High(FProgram);
    for var I := 0 to Last do
    begin
      var Address := I;
      if Address >= $8000 then
        Address := $8000 or (I and $3FFF);
      if Length(Key) = 0 then
      begin
        FOpcodes[I] := Decode5177(Address, FProgram[I], True);
        FProgram[I] := Decode5177(Address, FProgram[I], False);
      end
      else
      begin
        FOpcodes[I] := MC8123(Address, FProgram[I], Key, True);
        FProgram[I] := MC8123(Address, FProgram[I], Key, False);
      end;
    end;
  end;
  Reset;
end;

destructor TSystemE.Destroy;
begin
  FSecond.Free;
  for var I := 0 to 1 do
    FVDP[I].Free;
  inherited;
end;

procedure TSystemE.Reset;
begin
  inherited;
  FCPU := Default(TZ80State);
  Z80StateInitialise(FCPU);
  Z80Reset(FCPU);
  FillChar(FRAM[0], Length(FRAM), 0);
  FWheel := 128;
  FBank := 0;
  FPPI := 0;
  for var I := 0 to 1 do
  begin
    FDial[I] := 0;
    FVDP[I].Reset;
    FillChar(FHidden[I][0], $4000, 0);
  end;
  FSecond.Reset(True);
end;

function TSystemE.ReadPort(Port: Byte): Byte;
begin
  var B := FInput.Buttons;
  if Port = $E2 then
    B := FInput.Buttons2;
  case Port of
    $7E:
      Result := FVDP[0].VCounter(FLine, False);
    $BA, $BE:
      Result := FVDP[(Port shr 2) and 1].ReadData;
    $BB, $BF:
      Result := FVDP[(Port shr 2) and 1].ReadStatus;
    $E0:
      Result := Service(IfThen(FCart.RomSet.Name = 'hangonjr', 4, 6));
    $E1, $E2:
      Result := $FF xor (Ord(TEmulatorButton.Up in B) or
        (Ord(TEmulatorButton.Down in B) shl 1) or
        (Ord(TEmulatorButton.Left in B) shl 2) or
        (Ord(TEmulatorButton.Right in B) shl 3) or
        (Ord(TEmulatorButton.A in B) shl 4) or (Ord(TEmulatorButton.B in B) shl 5));
    $F2, $F3:
      Result := DIP[Port and 1];
    $F8:
      begin
        if FCart.RomSet.Name = 'hangonjr' then
        begin
          if FPPI and 1 = 0 then
            Exit(FWheel);
          Exit(255 * Ord(TEmulatorButton.A in B));
        end;
        var Axis := (FPPI shr 3) and 1;
        if Axis = 1 then
          B := FInput.Buttons2;
        if FPPI and 4 = 0 then
          Exit(Byte(FDial[Axis]));
        Result := (FDial[Axis] shr 8) or (Ord(TEmulatorButton.A in B) * $C0) or
          (Ord(TEmulatorButton.B in B) * $90);
      end;
    $FA:
      Result := FPPI and $EF;
  else
    Result := $FF;
  end;
end;

procedure TSystemE.WritePort(Port, Value: Byte);
begin
  case Port of
    $7B:
      FPSG.Write(Value);
    $7E, $7F:
      FSecond.Write(Value);
    $BA, $BE:
      FVDP[(Port shr 2) and 1].WriteData(Value);
    $BB, $BF:
      FVDP[(Port shr 2) and 1].WriteControl(Value);
    $F7:
      begin
        for var I := 0 to 1 do
          if (FBank xor Value) and ($80 shr I) <> 0 then
            FVDP[I].SwapVRAM(FHidden[I]);
        FBank := Value;
      end;
    $FA, $FB:
      begin
        if Port = $FA then
          FPPI := Value
        else if Value and $80 = 0 then
        begin
          var Bit := 1 shl ((Value shr 1) and 7);
          FPPI := (FPPI and not Bit) or ((Value and 1) * Bit);
        end
        else
          FPPI := 0;
        for var I := 0 to 1 do
          if FPPI and (2 shr I) <> 0 then
            FDial[I] := 0;
      end;
  end;
end;

procedure TSystemE.ClockAudio(Ticks: Integer; out Left, Right: Integer);
begin
  FSecond.Advance(Ticks);
  Left := (Integer(FPSG.Sample) + FSecond.Sample) div 2;
  Right := Left;
end;

procedure TSystemE.RunFrame;
begin
  FCount := 0;
  for var I := 0 to 1 do
  begin
    var B := FInput.Buttons;
    if I = 1 then
      B := FInput.Buttons2;
    var D := Ord(TEmulatorButton.Right in B) - Ord(TEmulatorButton.Left in B);
    FDial[I] := (FDial[I] + 24 * D) and $FFF;
    if I = 0 then
      FWheel := EnsureRange(FWheel + IfThen(D = 0, Sign(128 - FWheel) * 4, D * 4), 32, 224);
  end;
  for var Y := 0 to 261 do
  begin
    FLine := Y;
    // The 315-5124 latches horizontal scroll before it signals the line
    // interrupt. The handler reads this line's V counter and prepares the
    // next line, so neither the IRQ nor its register writes may slip a line.
    for var I := 0 to 1 do
    begin
      if Y < 192 then
        FVDP[I].RenderLine(Y);
      if Y = 193 then
        FVDP[I].VBlank;
      FVDP[I].EndLine(Y, 262);
    end;
    if Y < 192 then
      for var X := 0 to 255 do
        FPixels[Y * 256 + X] := FVDP[Ord(FVDP[1].Opaque(X))].Pixels[Y * 256 + X];
    while FCycles < 342 do
    begin
      Z80Interrupt(FCPU, Ord(FVDP[1].Interrupt));
      Inc(FCycles, Z80DoInstruction(FCPU, FBus, ReadOpcode));
    end;
    Dec(FCycles, 342);
    AudioLine;
  end;
  FinishFrame;
end;

function TSystemE.ScreenWidth: Integer;
begin
  Result := 256;
end;

function TSystemE.ScreenHeight: Integer;
begin
  Result := 192;
end;

procedure TSystemE.SerializeState(State: TStateArchive);
begin
  inherited;
  State.Field(FCPU, SizeOf(FCPU));
  State.Field(FBank, SizeOf(FBank));
  State.Field(FPPI, SizeOf(FPPI));
  State.Field(FWheel, SizeOf(FWheel));
  State.Field(FDial, SizeOf(FDial));
  for var I := 0 to 1 do
  begin
    FVDP[I].SerializeState(State);
    State.Field(FHidden[I][0], $4000);
  end;
  FSecond.SerializeState(State);
  if (FCPU.RegisterMode > 2) or (FCPU.InterruptMode > 2) or
    (FWheel < 32) or (FWheel > 224) then
    raise EReadError.Create('System E');
end;

end.

