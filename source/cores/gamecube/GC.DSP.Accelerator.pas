unit GC.DSP.Accelerator;

interface

uses
  System.SysUtils, Core.Snapshots;

type
  TGameCubeDSPHardwareRegisters = array[Byte] of Word;

  PGameCubeDSPHardwareRegisters = ^TGameCubeDSPHardwareRegisters;

  TGameCubeDSPAccelerator = class
  private
    FHardware: PGameCubeDSPHardwareRegisters;
    FARAM: TBytes;
    FStopped: Boolean;
    FInterrupts: Byte;
    function ReadARAM(Position: Cardinal; Size: Integer): Word;
    function AcceleratorAddress(RegisterIndex: Byte): Cardinal;
    procedure AdvanceAccelerator(Position: Cardinal; Interrupt: Byte);
  public
    constructor Create(const ARAM: TBytes; Hardware: PGameCubeDSPHardwareRegisters);
    procedure Reset;
    procedure Resume;
    procedure Acknowledge(Interrupt: Byte);
    function ReadSample(Raw: Boolean): Word;
    procedure WriteSample(Value: Word);
    procedure SerializeState(State: TStateArchive);
    property Interrupts: Byte read FInterrupts;
  end;

implementation

uses
  System.Math;

{$R-}
{$Q-}

constructor TGameCubeDSPAccelerator.Create(const ARAM: TBytes; Hardware: PGameCubeDSPHardwareRegisters);
begin
  inherited Create;
  FARAM := ARAM;
  FHardware := Hardware;
end;

procedure TGameCubeDSPAccelerator.Reset;
begin
  FStopped := False;
  FInterrupts := 0;
end;

procedure TGameCubeDSPAccelerator.Resume;
begin
  FStopped := False;
end;

procedure TGameCubeDSPAccelerator.Acknowledge(Interrupt: Byte);
begin
  FInterrupts := FInterrupts and not Byte(1 shl Interrupt);
end;

procedure TGameCubeDSPAccelerator.SerializeState(State: TStateArchive);
begin
  State.Field(FStopped, SizeOf(FStopped));
  State.Field(FInterrupts, SizeOf(FInterrupts));
end;

function TGameCubeDSPAccelerator.ReadARAM(Position: Cardinal; Size: Integer): Word;
begin
  Result := 0;
  case Size of
    0:
      if Position shr 1 < Cardinal(Length(FARAM)) then
        Result := (FARAM[Position shr 1] shr ((1 - (Position and 1)) * 4)) and 15;
    1:
      if Position < Cardinal(Length(FARAM)) then
        Result := FARAM[Position];
    2:
      if Position < Cardinal(Length(FARAM) div 2) then
        Result := Word(FARAM[Position * 2]) shl 8 or FARAM[Position * 2 + 1];
  end;
end;

function TGameCubeDSPAccelerator.AcceleratorAddress(RegisterIndex: Byte): Cardinal;
begin
  Result := (Cardinal(FHardware^[RegisterIndex]) shl 16) or FHardware^[RegisterIndex + 1];
end;

procedure TGameCubeDSPAccelerator.AdvanceAccelerator(Position: Cardinal; Interrupt: Byte);
begin
  if Interrupt <> 0 then
  begin
    FInterrupts := FInterrupts or (1 shl Interrupt);
    Position := AcceleratorAddress($D4) or (Position and $80000000);
    if Interrupt = 5 then
      FStopped := True;
  end;
  FHardware^[$D8] := Word(Position shr 16);
  FHardware^[$D9] := Word(Position);
end;

function TGameCubeDSPAccelerator.ReadSample(Raw: Boolean): Word;
const
  PCMDivisors: array[0..3] of Integer = (2048, 1, 65536, 1);

  function Scale(Value: Int64; Divisor: Integer): Integer;
  begin
    if Value < 0 then
      Dec(Value, Divisor - 1);
    Result := Integer(Value div Divisor);
  end;

begin
  var Position := AcceleratorAddress($D8);
  var Last := AcceleratorAddress($D6);
  var Format := FHardware^[$D1];
  var Size := Format and 3;
  var Interrupt: Byte := 0;
  if Raw then
  begin
    Result := ReadARAM(Position and $7FFFFFFF, Size);
    if Position = Last then
      Interrupt := 3;
    AdvanceAccelerator(Position + 1, Interrupt);
    Exit;
  end;
  if FStopped then
    Exit(0);

  var Encoding := Format shr 2 and 3;
  var Sample: Integer;
  if Odd(Encoding) then
    Sample := SmallInt(FHardware^[$DF])
  else
    Sample := SmallInt(ReadARAM(Position, Size));
  var Predictor := (FHardware^[$DA] shr 4) and 7;
  var History1 := Int64(SmallInt(FHardware^[$A0 + Predictor * 2])) * SmallInt(FHardware^[$DB]);
  var History2 := Int64(SmallInt(FHardware^[$A1 + Predictor * 2])) * SmallInt(FHardware^[$DC]);
  if Encoding = 0 then
  begin
    Sample := (((Sample and 15) xor 8) - 8) * (1 shl (FHardware^[$DA] and 15));
    Sample := EnsureRange(Sample + Scale(1024 + History1 + History2, 2048), -32768, 32767);
    Inc(Position);
    if (Position = Last) and (Last and 15 = 0) then
      Position := AcceleratorAddress($D4) + 1
    else if (Position = Last - 1) and (Last and 15 = 1) then
      Position := AcceleratorAddress($D4)
    else if Position and 15 = 0 then
    begin
      FHardware^[$DA] := ReadARAM(Position shr 1, 1) and $7F;
      if Position = Last - 1 then
        Interrupt := 5;
      Inc(Position, 2);
    end
    else if Position = Last + 1 then
      Interrupt := 5;
  end
  else
  begin
    var Divisor := PCMDivisors[Format shr 4 and 3];
    Sample := Scale(Int64(SmallInt(FHardware^[$DE])) * Sample, Divisor) +
      Scale(History1, Divisor) + Scale(History2, Divisor);
    if Encoding <> 1 then
    begin
      if Position = Last then
        Interrupt := 5;
      Inc(Position);
    end;
  end;
  FHardware^[$DC] := FHardware^[$DB];
  FHardware^[$DB] := Word(Sample);
  AdvanceAccelerator(Position, Interrupt);
  Result := Word(Sample);
end;

procedure TGameCubeDSPAccelerator.WriteSample(Value: Word);
begin
  var Position := AcceleratorAddress($D8);
  if Position and $80000000 = 0 then
    Exit;
  var Address := Position and $7FFFFFFF;
  if Address < Cardinal(Length(FARAM) div 2) then
  begin
    FARAM[Address * 2] := Byte(Value shr 8);
    FARAM[Address * 2 + 1] := Byte(Value);
  end;
  var Interrupt: Byte := 0;
  if Address = AcceleratorAddress($D6) then
    Interrupt := 4;
  AdvanceAccelerator(Position + 1, Interrupt);
end;

end.

