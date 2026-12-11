unit GC.DSP.LLE;

interface

uses
  System.SysUtils, Core.Snapshots, GC.Memory.Types, GC.DSP.Recompiler,
  GC.DSP.Worker, GC.DSP.Accelerator;

const
  GC_DSP_IROM_BYTES = 8192;
  GC_DSP_COEF_BYTES = 4096;

type
  EGameCubeDSPLLE = GC.DSP.Worker.EGameCubeDSPLLE;

  TGameCubeDSPInterrupt = procedure of object;

  TGameCubeDSPLLE = class
  private
    type
      TRegisterWrites = record
        Mask: set of 0..31;
        Values: array[0..31] of Word;
      end;
  private
    FRAM: TGameCubeRAM;
    FBeforeRAM: TGameCubeRAMAccess;
    FInterrupt: TGameCubeDSPInterrupt;
    FCPUMail, FDSPMail: PCardinal;
    FProgramROM: array[0..4095] of Word;
    FCoefficients: array[0..2047] of Word;
    FIRAM, FDRAM: array[0..4095] of Word;
    FRegisters: array[0..31] of Word;
    FMainWrites: set of 0..31;
    FHardware: TGameCubeDSPHardwareRegisters;
    FStack: array[0..3, 0..31] of Word;
    FStackIndex: array[0..3] of Byte;
    FPC: Word;
    FClock: UInt64;
    FHalted, FExternalIRQ: Boolean;
    FAccelerator: TGameCubeDSPAccelerator;
    FRecompiler: TGameCubeDSPRecompiler;
    FWorker: TGameCubeDSPWorker;
    function Fetch(Address: Word): Word;
    function TakeWord: Word;
    function ReadData(Address: Word): Word;
    procedure WriteData(Address, Value: Word);
    procedure DMA(ByteCount: Word);
    procedure Push(Stack: Integer; Value: Word);
    function Pop(Stack: Integer): Word;
    function ReadRegister(Index: Integer): Word;
    procedure WriteRegister(Index: Integer; Value: Word);
    function Accumulator(Index: Integer): Int64;
    function Auxiliary(Index: Integer): Int64; inline;
    function Product: Int64;
    function RoundedProduct: Int64;
    procedure SetProduct(Value: Int64);
    function ExecuteArithmetic(Op: Word): Boolean;
    procedure SetAccumulator(Index: Integer; Value: Int64);
    procedure ArithmeticFlags(Value: Int64; Carry, Overflow: Boolean);
    procedure Add(Index: Integer; Value: Int64; Subtract, WriteResult: Boolean);
    function AdjustAddress(Index, Delta: Integer): Word;
    procedure ChangeAddress(Index, Delta: Integer);
    procedure DecodeExtension(Op: Byte; out Writes: TRegisterWrites);
    function Test(Condition: Integer): Boolean;
    procedure SkipInstruction;
    procedure BeginLoop(Count, Last: Word);
    function BeginCompiledLoop(NextPC, Last: Word; Operand: Cardinal): Word;
    procedure FinishLoop(LastWord: Word);
    procedure Step;
    procedure StepDecoded(Address, Op: Word);
    function ExecuteCompiled(Address, Opcode: Word): NativeUInt;
    function AccessCompiledData(Address, NextPC: Word; Value: Cardinal; FirstAccess: Boolean): Word;
    procedure RunTo(Clock: UInt64);
    function RunNative(Instructions: UInt64): UInt64;
  public
    constructor Create(const RAM: TGameCubeRAM; const ARAM, IROM, Coef: TBytes; CPUMail, DSPMail: PCardinal; BeforeRAM: TGameCubeRAMAccess; Interrupt: TGameCubeDSPInterrupt; Recompiler: Boolean = False; Threaded: Boolean = False);
    destructor Destroy; override;
    procedure Reset;
    procedure ResetProcessor(Clock: UInt64; InitMode: Boolean);
    procedure SetHalt(Halted: Boolean; Clock: UInt64);
    procedure RequestInterrupt;
    procedure Advance(Clock: UInt64);
    function NextEvent: UInt64;
    procedure SerializeState(State: TStateArchive);
    property Halted: Boolean read FHalted;
  end;

implementation

uses
  System.Classes, System.Math, HW.JIT, GC.DSP.Opcodes;

{$R-}
{$Q-}

const
  DSPClocksPerInstruction = 6;
  DSPEventClocks = 24 * DSPClocksPerInstruction;
  Mask40 = Int64($FFFFFFFFFF);
  Sign40 = Int64($8000000000);

function Signed40(Value: Int64): Int64; inline;
begin
  Result := (Value and Mask40 xor Sign40) - Sign40;
end;

constructor TGameCubeDSPLLE.Create(const RAM: TGameCubeRAM; const ARAM, IROM, Coef: TBytes; CPUMail, DSPMail: PCardinal; BeforeRAM: TGameCubeRAMAccess; Interrupt: TGameCubeDSPInterrupt; Recompiler, Threaded: Boolean);
begin
  inherited Create;
  if (Length(IROM) <> GC_DSP_IROM_BYTES) or (Length(Coef) <> GC_DSP_COEF_BYTES) then
    raise EReadError.Create('GameCube DSP LLE requires an 8 KiB instruction ROM and a 4 KiB coefficient ROM.');
  FRAM := RAM;
  FAccelerator := TGameCubeDSPAccelerator.Create(ARAM, @FHardware);
  FBeforeRAM := BeforeRAM;
  FInterrupt := Interrupt;
  FCPUMail := CPUMail;
  FDSPMail := DSPMail;
  for var Index := 0 to High(FProgramROM) do
    FProgramROM[Index] := Word(IROM[2 * Index]) shl 8 or IROM[2 * Index + 1];
  for var Index := 0 to High(FCoefficients) do
    FCoefficients[Index] := Word(Coef[2 * Index]) shl 8 or Coef[2 * Index + 1];
  if Recompiler and JitSupported then
    FRecompiler := TGameCubeDSPRecompiler.Create(@FRegisters[0], @FDRAM[0], Fetch, ExecuteCompiled,
      AccessCompiledData, BeginCompiledLoop, @FStack[0, 0], @FStackIndex[0], @FIRAM[0], @FProgramROM[0]);
  Reset;
  if Threaded then
    FWorker := TGameCubeDSPWorker.Create(RunTo);
end;

destructor TGameCubeDSPLLE.Destroy;
begin
  FWorker.Free;
  FRecompiler.Free;
  FAccelerator.Free;
  inherited;
end;

procedure TGameCubeDSPLLE.Reset;
begin
  if FRecompiler <> nil then
    FRecompiler.InvalidateIRAM;
  FillChar(FIRAM, SizeOf(FIRAM), 0);
  FillChar(FDRAM, SizeOf(FDRAM), 0);
  FillChar(FHardware, SizeOf(FHardware), 0);
  ResetProcessor(0, False);
  FHalted := True;
end;

procedure TGameCubeDSPLLE.ResetProcessor(Clock: UInt64; InitMode: Boolean);
begin
  FPC := $8000;
  FClock := Clock;
  FExternalIRQ := False;
  FAccelerator.Reset;
  FillChar(FRegisters, SizeOf(FRegisters), 0);
  FillChar(FStack, SizeOf(FStack), 0);
  FillChar(FStackIndex, SizeOf(FStackIndex), 0);
  for var Index := 8 to 11 do
    FRegisters[Index] := $FFFF;
  FRegisters[DSPSR] := StatusIE or StatusExternalIE;
  if InitMode then
  begin
    // The host bootstraps the DSP from physical MEM1 at 0x01000000.
    FHardware[$C9] := 2;
    FHardware[$CD] := 0;
    FHardware[$CE] := $100;
    FHardware[$CF] := 0;
    DMA($0400);
    FPC := 0;
  end;
end;

procedure TGameCubeDSPLLE.SetHalt(Halted: Boolean; Clock: UInt64);
begin
  if FHalted <> Halted then
    FClock := Clock;
  FHalted := Halted;
end;

procedure TGameCubeDSPLLE.RequestInterrupt;
begin
  FExternalIRQ := True;
end;

function TGameCubeDSPLLE.Fetch(Address: Word): Word;
begin
  case Address of
    $0000..$0FFF:
      Result := FIRAM[Address];
    $8000..$8FFF:
      Result := FProgramROM[Address and $FFF];
  else
    raise EGameCubeDSPLLE.CreateFmt('Unmapped GameCube DSP instruction address %.4x', [Address]);
  end;
end;

function TGameCubeDSPLLE.TakeWord: Word;
begin
  Result := Fetch(FPC);
  Inc(FPC);
end;

function TGameCubeDSPLLE.ReadData(Address: Word): Word;
begin
  case Address of
    $0000..$0FFF:
      Result := FDRAM[Address];
    $1000..$17FF:
      Result := FCoefficients[Address and $7FF];
    $FFD3:
      Result := FAccelerator.ReadSample(True);
    $FFDD:
      Result := FAccelerator.ReadSample(False);
    $FFFC:
      Result := Word(FDSPMail^ shr 16);
    $FFFD:
      Result := Word(FDSPMail^);
    $FFFE:
      Result := Word(FCPUMail^ shr 16);
    $FFFF:
      begin
        Result := Word(FCPUMail^);
        FCPUMail^ := FCPUMail^ and $7FFFFFFF;
      end;
    $FF00..$FFD2, $FFD4..$FFDC, $FFDE..$FFFB:
      Result := FHardware[Byte(Address)];
  else
    Result := 0;
  end;
end;

procedure TGameCubeDSPLLE.WriteData(Address, Value: Word);
begin
  case Address of
    $0000..$0FFF:
      FDRAM[Address] := Value;
    $FFC9:
      FHardware[$C9] := Value and 3;
    $FFCB:
      DMA(Value);
    $FFD3:
      FAccelerator.WriteSample(Value);
    $FFDC:
      begin
        FAccelerator.Resume;
        FHardware[$DC] := Value;
      end;
    $FFFB:
      if Value and 1 <> 0 then
        FInterrupt;
    $FFFC:
      FDSPMail^ := (FDSPMail^ and $FFFF) or (Cardinal(Value and $7FFF) shl 16);
    $FFFD:
      FDSPMail^ := (FDSPMail^ and $7FFF0000) or Value or $80000000;
    $FFFE, $FFFF:
      ;
    $FF00..$FFC8, $FFCA, $FFCC..$FFD2, $FFD4..$FFDB, $FFDE..$FFFA:
      FHardware[Byte(Address)] := Value;
  end;
end;

procedure TGameCubeDSPLLE.DMA(ByteCount: Word);
begin
  var Main := ((Cardinal(FHardware[$CE]) shl 16) or FHardware[$CF]) and $3FFFFFFF;
  var DSP := FHardware[$CD];
  var Control := FHardware[$C9];
  var Words := Cardinal(ByteCount) div 2;
  if (Words = 0) or (FHardware[$EF] and 1 <> 0) then
    Exit;
  if (UInt64(Main) + Words * 2 > UInt64(FRAM.Size)) or
    (Cardinal(DSP) + Words > Cardinal(Length(FIRAM))) then
    raise EGameCubeDSPLLE.CreateFmt('Invalid GameCube DSP DMA at %.4x (CPU %.8x, %d bytes)', [DSP, Main, ByteCount]);
  if Assigned(FBeforeRAM) then
    FBeforeRAM(Main, Words * 2);
  if (FRecompiler <> nil) and (Control and 3 = 2) then
    FRecompiler.InvalidateIRAM;
  for var Index := 0 to Words - 1 do
  begin
    var Slot: PWord;
    if Control and 2 = 0 then
      Slot := @FDRAM[DSP + Index]
    else
      Slot := @FIRAM[DSP + Index];
    var Address := Main + Index * 2;
    if Control and 1 = 0 then
      Slot^ := Word(FRAM.Data[Address]) shl 8 or FRAM.Data[Address + 1]
    else
    begin
      FRAM.Data[Address] := Byte(Slot^ shr 8);
      FRAM.Data[Address + 1] := Byte(Slot^);
    end;
  end;
end;

procedure TGameCubeDSPLLE.Push(Stack: Integer; Value: Word);
begin
  FStackIndex[Stack] := (FStackIndex[Stack] + 1) and 31;
  FStack[Stack, FStackIndex[Stack]] := FRegisters[12 + Stack];
  FRegisters[12 + Stack] := Value;
end;

function TGameCubeDSPLLE.Pop(Stack: Integer): Word;
begin
  Result := FRegisters[12 + Stack];
  FRegisters[12 + Stack] := FStack[Stack, FStackIndex[Stack]];
  FStackIndex[Stack] := (FStackIndex[Stack] - 1) and 31;
end;

function TGameCubeDSPLLE.ReadRegister(Index: Integer): Word;
begin
  if Index in [12..15] then
    Exit(Pop(Index - 12));
  if (Index >= 30) and (FRegisters[DSPSR] and StatusWide <> 0) then
  begin
    var Value := Accumulator(Index - 30);
    if Value < Low(Integer) then
      Exit($8000);
    if Value > High(Integer) then
      Exit($7FFF);
  end;
  Result := FRegisters[Index];
end;

procedure TGameCubeDSPLLE.WriteRegister(Index: Integer; Value: Word);
begin
  Include(FMainWrites, Index);
  case Index of
    12..15:
      Push(Index - 12, Value);
    16, 17:
      FRegisters[Index] := Word(ShortInt(Byte(Value)));
    DSPCR:
      FRegisters[Index] := Byte(Value);
    DSPSR:
      FRegisters[Index] := Value and $FEFF;
    30, 31:
      if FRegisters[DSPSR] and StatusWide <> 0 then
        SetAccumulator(Index - 30, Int64(SmallInt(Value)) * $10000)
      else
        FRegisters[Index] := Value;
  else
    FRegisters[Index] := Value;
  end;
end;

function TGameCubeDSPLLE.Auxiliary(Index: Integer): Int64;
begin
  Result := Integer((Cardinal(FRegisters[26 + Index]) shl 16) or FRegisters[24 + Index]);
end;

function TGameCubeDSPLLE.Product: Int64;
begin
  Result := Signed40((Int64(Byte(FRegisters[22])) shl 32) +
    ((Int64(FRegisters[21]) + FRegisters[23]) shl 16) + FRegisters[20]);
end;

function TGameCubeDSPLLE.RoundedProduct: Int64;
begin
  var Value := Product;
  Result := Signed40((Value + $7FFF + (Value shr 16 and 1)) and not Int64($FFFF));
end;

procedure TGameCubeDSPLLE.SetProduct(Value: Int64);
begin
  FRegisters[20] := Word(Value);
  FRegisters[21] := Word(Value shr 16);
  FRegisters[22] := Byte(Value shr 32);
  FRegisters[23] := 0;
end;

function TGameCubeDSPLLE.Accumulator(Index: Integer): Int64;
begin
  Result := Signed40((Int64(Byte(FRegisters[16 + Index])) shl 32) or
    (Int64(FRegisters[30 + Index]) shl 16) or FRegisters[28 + Index]);
end;

procedure TGameCubeDSPLLE.SetAccumulator(Index: Integer; Value: Int64);
begin
  Include(FMainWrites, 16 + Index);
  Include(FMainWrites, 28 + Index);
  Include(FMainWrites, 30 + Index);
  FRegisters[16 + Index] := Word(ShortInt(Byte(Value shr 32)));
  FRegisters[30 + Index] := Word(Value shr 16);
  FRegisters[28 + Index] := Word(Value);
end;

procedure TGameCubeDSPLLE.ArithmeticFlags(Value: Int64; Carry, Overflow: Boolean);
begin
  var Flags := FRegisters[DSPSR] and not Word($3F);
  if Carry then
    Flags := Flags or StatusC;
  if Overflow then
    Flags := Flags or StatusV or StatusStickyV;
  if Value = 0 then
    Flags := Flags or StatusZ
  else if Value < 0 then
    Flags := Flags or StatusS;
  if Value <> Integer(Value) then
    Flags := Flags or StatusAS;
  if ((Value shr 30) xor (Value shr 31)) and 1 = 0 then
    Flags := Flags or StatusTB;
  FRegisters[DSPSR] := Flags;
end;

procedure TGameCubeDSPLLE.Add(Index: Integer; Value: Int64; Subtract, WriteResult: Boolean);
begin
  var A := Accumulator(Index);
  var Sum: Int64;
  var Carry: Boolean;
  if Subtract then
  begin
    Sum := A - Value;
    Carry := (A and Mask40) >= (Value and Mask40);
  end
  else
  begin
    Sum := A + Value;
    Carry := ((A and Mask40) + (Value and Mask40)) > Mask40;
  end;
  var ResultValue := Signed40(Sum);
  ArithmeticFlags(ResultValue, Carry, Sum <> ResultValue);
  if WriteResult then
    SetAccumulator(Index, ResultValue);
end;

function TGameCubeDSPLLE.ExecuteArithmetic(Op: Word): Boolean;
begin
  Result := True;
  var Dest := Op shr 8 and 1;
  var Value: Int64;
  if Op and $F700 = $8000 then
    Exit;
  if Op = $8300 then
  begin
    Value := SmallInt(FRegisters[26]);
    Value := Value * Value;
    if FRegisters[DSPSR] and $2000 = 0 then
      Value := Value * 2;
    SetProduct(Value);
    Exit;
  end;
  if Op and $FE00 = $8600 then
  begin
    ArithmeticFlags(Int64(SmallInt(FRegisters[26 + Dest])) * $10000, False, False);
    Exit;
  end;
  if Op and $F700 = $B100 then
  begin
    ArithmeticFlags(Accumulator(Op shr 11 and 1), False, False);
    Exit;
  end;
  if Op and $F700 = $9100 then
  begin
    Dest := Op shr 11 and 1;
    Value := Accumulator(Dest);
    if Value < 0 then
      Value := not ((not Value) shr 16)
    else
      Value := Value shr 16;
    SetAccumulator(Dest, Value);
    ArithmeticFlags(Value, False, False);
    Exit;
  end;
  if Op and $F700 = $A100 then
  begin
    Dest := Op shr 11 and 1;
    Value := Accumulator(Dest);
    if Value < 0 then
    begin
      Value := Signed40(-Value);
      SetAccumulator(Dest, Value);
    end;
    ArithmeticFlags(Value, False, Value = -Sign40);
    Exit;
  end;
  if Op and $E700 = $C100 then
  begin
    Add(Op shr 11 and 1, Int64(SmallInt(FRegisters[26 + (Op shr 12 and 1)])) * $10000, True, False);
    Exit;
  end;
  if (Op and $FC00 = $F800) or (Op and $FE00 = $FE00) then
  begin
    Value := RoundedProduct;
    var Carry := False;
    if Op and $FC00 = $F800 then
    begin
      Value := Signed40(Value + (Auxiliary(Op shr 9 and 1) and not Int64($FFFF)));
      Carry := (Value and Mask40) < (Product and Mask40);
    end;
    SetAccumulator(Dest, Value);
    ArithmeticFlags(Value, Carry, False);
    Exit;
  end;
  if (Op shr 12 = 14) or (Op and $FA00 = $F200) then
  begin
    var Left, Right: SmallInt;
    var Source := Op shr 9 and 1;
    var Target := Op shr 8 and 1;
    if Op shr 12 = 15 then
    begin
      Left := SmallInt(FRegisters[24 + Target]);
      Right := SmallInt(FRegisters[26 + Target]);
    end
    else if Op and $0800 = 0 then
    begin
      Left := SmallInt(FRegisters[24 + Source * 2]);
      Right := SmallInt(FRegisters[25 + Target * 2]);
    end
    else
    begin
      Left := SmallInt(FRegisters[30 + Source]);
      Right := SmallInt(FRegisters[26 + Target]);
    end;
    Value := Int64(Left) * Right;
    if FRegisters[DSPSR] and $2000 = 0 then
      Value := Value * 2;
    if Op and $0400 <> 0 then
      Value := -Value;
    SetProduct(Product + Value);
    Exit;
  end;
  var Family := Op shr 12;
  if (Family in [9..13]) and ((Op and $0600 <> 0) or (Op and $0100 = 0)) then
  begin
    var Left, Right: Int64;
    case Family of
      9:
        begin
          var Axis := Op shr 11 and 1;
          Left := SmallInt(FRegisters[24 + Axis]);
          Right := SmallInt(FRegisters[26 + Axis]);
        end;
      10, 11:
        begin
          var Half0 := Op shr 12 and 1;
          var Half1 := Op shr 11 and 1;
          Left := SmallInt(FRegisters[24 + 2 * Half0]);
          Right := SmallInt(FRegisters[25 + 2 * Half1]);
          if FRegisters[DSPSR] and $8000 <> 0 then
          begin
            if Half0 = 0 then
              Left := FRegisters[24];
            if Half1 = 0 then
              Right := FRegisters[25];
          end;
        end;
    else
      Left := SmallInt(FRegisters[30 + (Op shr 12 and 1)]);
      Right := SmallInt(FRegisters[26 + (Op shr 11 and 1)]);
    end;
    case Op shr 9 and 3 of
      1, 3:
        begin
          Value := Product;
          if Op and $0400 = 0 then
            Value := RoundedProduct;
          SetAccumulator(Dest, Value);
          ArithmeticFlags(Value, False, False);
        end;
      2:
        Add(Dest, Product, False, True);
    end;
    Value := Left * Right;
    if FRegisters[DSPSR] and $2000 = 0 then
      Value := Value * 2;
    SetProduct(Value);
    Exit;
  end;
  if Op and $FC00 = $7000 then
  begin
    Add(Dest, FRegisters[24 + (Op shr 9 and 1)], False, True);
    Exit;
  end;
  if Op and $FE00 = $1400 then
  begin
    Value := Accumulator(Dest);
    var Shift := Op and $3F;
    if Op and $40 = 0 then
      Value := Value shl Shift
    else
    begin
      Shift := (64 - Shift) and 63;
      if Op and $80 = 0 then
        Value := (Value and Mask40) shr Shift
      else if Value >= 0 then
        Value := Value shr Shift
      else
        Value := not ((not Value) shr Shift);
    end;
    Value := Signed40(Value);
    SetAccumulator(Dest, Value);
    ArithmeticFlags(Value, False, False);
    Exit;
  end;
  if (Op and $FC80 = $3480) or (Op and $FC80 = $3880) or
    (Op and $FC80 = $3C80) or (Op and $FFFE = $02CA) then
  begin
    var ShiftReg: Word;
    var Arithmetic: Boolean;
    if Op shr 12 = 0 then
    begin
      Dest := 0;
      ShiftReg := FRegisters[31];
      Arithmetic := Op and 1 <> 0;
    end
    else if Op and $0C00 = $0C00 then
    begin
      ShiftReg := FRegisters[31 - Dest];
      Arithmetic := Op and $0200 <> 0;
    end
    else
    begin
      ShiftReg := FRegisters[26 + (Op shr 9 and 1)];
      Arithmetic := Op and $0800 <> 0;
    end;
    var Shift := Integer(ShiftReg and $3F);
    if (Shift <> 0) and (ShiftReg and $40 <> 0) then
      Dec(Shift, 64);
    if Op shr 12 = 0 then
      Shift := -Shift;
    Value := Accumulator(Dest);
    if Shift >= 0 then
      Value := Value shl Shift
    else if not Arithmetic then
      Value := (Value and Mask40) shr  - Shift
    else if Value >= 0 then
      Value := Value shr  - Shift
    else
      Value := not ((not Value) shr  - Shift);
    Value := Signed40(Value);
    SetAccumulator(Dest, Value);
    ArithmeticFlags(Value, False, False);
    Exit;
  end;
  if Op shr 12 = 3 then
  begin
    var Mid := FRegisters[30 + Dest];
    var Other := FRegisters[26 + (Op shr 9 and 1)];
    case Op and $FC80 of
      $3000:
        Mid := Mid xor Other;
      $3400:
        Mid := Mid and Other;
      $3800:
        Mid := Mid or Other;
    else
      Other := FRegisters[31 - Dest];
      case Op and $FE80 of
        $3080:
          Mid := Mid xor Other;
        $3280:
          Mid := not Mid;
        $3C00:
          Mid := Mid and Other;
        $3E00:
          Mid := Mid or Other;
      else
        Exit(False);
      end;
    end;
    FRegisters[30 + Dest] := Mid;
    Include(FMainWrites, 30 + Dest);
    ArithmeticFlags(Accumulator(Dest), False, False);
    Exit;
  end;
  if Op and $FF = 0 then
    case Op and $F800 of
      $4000, $5000, $6000:
        begin
          Value := Int64(SmallInt(FRegisters[24 + (Op shr 9 and 3)])) * $10000;
          if Op and $F800 = $6000 then
          begin
            SetAccumulator(Dest, Value);
            ArithmeticFlags(Value, False, False);
          end
          else
            Add(Dest, Value, Op and $F800 = $5000, True);
          Exit;
        end;
    end;
  if Op and $FF = 0 then
    case Op and $FE00 of
      $4800, $4A00, $5800, $5A00:
        begin
          Add(Dest, Auxiliary(Op shr 9 and 1), Op and $1000 <> 0, True);
          Exit;
        end;
      $4C00, $5C00:
        begin
          Add(Dest, Accumulator(1 - Dest), Op and $1000 <> 0, True);
          Exit;
        end;
      $4E00, $5E00:
        begin
          Add(Dest, Product, Op and $1000 <> 0, True);
          Exit;
        end;
      $6800, $6A00:
        Value := Auxiliary(Op shr 9 and 1);
      $6C00:
        Value := Accumulator(1 - Dest);
      $6E00:
        Value := Product;
      $7400, $7600, $7800, $7A00:
        begin
          Value := 1;
          if Op and $0200 = 0 then
            Value := $10000;
          Add(Dest, Value, Op and $0800 <> 0, True);
          Exit;
        end;
      $7C00:
        Value := -Accumulator(Dest);
      $7E00:
        Value := -Product;
      $8400:
        begin
          if Op = $8400 then
          begin
            FRegisters[20] := 0;
            FRegisters[21] := $FFF0;
            FRegisters[22] := $00FF;
            FRegisters[23] := $0010;
          end
          else
            ArithmeticFlags(Product, False, False);
          Exit;
        end;
      $F000:
        Value := Accumulator(Dest) shl 16;
      $F400:
        Value := (Accumulator(Dest) and Mask40) shr 16;
      $FC00:
        begin
          Value := Accumulator(Dest);
          Value := (Value + $7FFF + (Value shr 16 and 1)) and not Int64($FFFF);
        end;
    else
      Exit(False);
    end
  else
    Exit(False);
  Value := Signed40(Value);
  SetAccumulator(Dest, Value);
  ArithmeticFlags(Value, False, False);
end;

function TGameCubeDSPLLE.AdjustAddress(Index, Delta: Integer): Word;
begin
  var Old := Integer(FRegisters[Index]);
  var Limit := Integer(FRegisters[8 + Index]);
  if Limit and (Limit + 1) = 0 then
    Result := Word((Old and not Limit) or ((Old + Delta) and Limit))
  else
  begin
    var Next := Old + Delta;
    if Delta = 1 then
    begin
      if (Old and Limit) = Limit then
        Next := Old and not Limit;
    end
    else if Delta = -1 then
    begin
      if Old and Limit = 0 then
        Next := Old or Limit;
    end;
    Result := Word(Next);
  end;
end;

procedure TGameCubeDSPLLE.ChangeAddress(Index, Delta: Integer);
begin
  WriteRegister(Index, AdjustAddress(Index, Delta));
end;

procedure TGameCubeDSPLLE.DecodeExtension(Op: Byte; out Writes: TRegisterWrites);

  procedure Queue(Index: Integer; Value: Word);
  begin
    Include(Writes.Mask, Index);
    Writes.Values[Index] := Value;
    if (Index >= 30) and (FRegisters[DSPSR] and StatusWide <> 0) then
    begin
      Include(Writes.Mask, Index - 2);
      Include(Writes.Mask, Index - 14);
      Writes.Values[Index - 2] := 0;
      Writes.Values[Index - 14] := Word(-Ord(Value and $8000 <> 0));
    end;
  end;

  procedure AddressStep(Index: Integer; Indexed: Boolean);
  begin
    var Delta := 1;
    if Indexed then
      Delta := SmallInt(FRegisters[Index + 4]);
    Queue(Index, AdjustAddress(Index, Delta));
  end;

begin
  Writes.Mask := [];
  var AR := Op and 3;
  case Op shr 4 of
    0:
      case Op and $FC of
        4:
          Queue(AR, AdjustAddress(AR, -1));
        8:
          AddressStep(AR, False);
        12:
          AddressStep(AR, True);
      end;
    1:
      Queue(24 + (Op shr 2 and 3), ReadRegister(28 + AR));
  else
    begin
      var Memory := DSPDecodeMemoryExtension(Op);
      if Memory.LoadAR >= 0 then
      begin
        var Address := FRegisters[Memory.LoadAR];
        var First := ReadData(Address);
        Queue(Memory.LoadDestination, First);
        if Memory.SecondLoadDestination >= 0 then
        begin
          // Both ports see the first value when they address the same 1 Kiword area.
          var Second := First;
          if (Address xor FRegisters[3]) and DSPMemoryAreaMask <> 0 then
            Second := ReadData(FRegisters[3]);
          Queue(Memory.SecondLoadDestination, Second);
        end;
      end;
      if Memory.StoreAR >= 0 then
        WriteData(FRegisters[Memory.StoreAR], ReadRegister(Memory.StoreSource));
      AddressStep(Memory.UpdateAR, Memory.Indexed);
      if Memory.UpdateAR3 then
        AddressStep(3, Memory.IndexedAR3);
    end;
  end;
end;

function TGameCubeDSPLLE.Test(Condition: Integer): Boolean;
begin
  Result := DSPTestCondition(FRegisters[DSPSR], Condition);
end;

procedure TGameCubeDSPLLE.SkipInstruction;
begin
  Inc(FPC, DSPInstructionLength(Fetch(FPC)));
end;

procedure TGameCubeDSPLLE.BeginLoop(Count, Last: Word);
begin
  if Count = 0 then
    FPC := Last + 1
  else
  begin
    Push(0, FPC);
    Push(2, Last);
    Push(3, Count);
  end;
end;

function TGameCubeDSPLLE.BeginCompiledLoop(NextPC, Last: Word; Operand: Cardinal): Word;
begin
  FPC := NextPC;
  var Count := Word(Operand);
  if Operand and $10000 <> 0 then
    Count := ReadRegister(Count);
  BeginLoop(Count, Last);
  FinishLoop(Word(NextPC - 1));
  Result := FPC;
end;

procedure TGameCubeDSPLLE.FinishLoop(LastWord: Word);
begin
  if (FRegisters[15] = 0) or (FRegisters[14] <> LastWord) then
    Exit;
  Dec(FRegisters[15]);
  if FRegisters[15] <> 0 then
    FPC := FRegisters[12]
  else
  begin
    Pop(0);
    Pop(2);
    Pop(3);
  end;
end;

procedure TGameCubeDSPLLE.Step;
begin
  if FExternalIRQ and (FRegisters[DSPSR] and StatusExternalIE <> 0) then
  begin
    Push(0, FPC);
    Push(1, FRegisters[DSPSR]);
    FRegisters[DSPSR] := FRegisters[DSPSR] and not Word(StatusExternalIE);
    FPC := 14;
    FExternalIRQ := False;
  end
  else if (FAccelerator.Interrupts <> 0) and (FRegisters[DSPSR] and StatusIE <> 0) then
  begin
    for var Interrupt := 5 downto 3 do
      if FAccelerator.Interrupts and (1 shl Interrupt) <> 0 then
      begin
        FAccelerator.Acknowledge(Interrupt);
        Push(0, FPC);
        Push(1, FRegisters[DSPSR]);
        FRegisters[DSPSR] := FRegisters[DSPSR] and not Word(StatusIE);
        FPC := 2 * Interrupt;
        Break;
      end;
  end;
  StepDecoded(FPC, Fetch(FPC));
end;

procedure TGameCubeDSPLLE.StepDecoded(Address, Op: Word);
begin
  FPC := Word(Address + 1);
  var OriginalOp := Op;
  var Extension: TRegisterWrites;
  Extension.Mask := [];
  FMainWrites := [];
  if Op >= $3000 then
  begin
    var ExtensionMask: Word := $FF;
    if Op shr 12 = 3 then
      ExtensionMask := $7F;
    if Op and ExtensionMask <> 0 then
      DecodeExtension(Byte(Op and ExtensionMask), Extension);
    Op := Op and not ExtensionMask;
  end;
  var Reg := Op and $1F;
  var Acc := (Op shr 8) and 1;
  case Op and $FFE0 of
    $0040:
      BeginLoop(ReadRegister(Reg), FPC + DSPInstructionLength(Fetch(FPC)) - 1);
    $0060:
      begin
        var Last := TakeWord;
        BeginLoop(ReadRegister(Reg), Last);
      end;
    $0080:
      WriteRegister(Reg, TakeWord);
    $00C0:
      WriteRegister(Reg, ReadData(TakeWord));
    $00E0:
      WriteData(TakeWord, ReadRegister(Reg));
  else
    case Op and $FFF0 of
      $0270:
        if not Test(Op and 15) then
          SkipInstruction;
      $0290, $02B0:
        begin
          var Target := TakeWord;
          if Test(Op and 15) then
          begin
            if Op and $20 <> 0 then
              Push(0, FPC);
            FPC := Target;
          end;
        end;
      $02D0, $02F0:
        if Test(Op and 15) then
        begin
          if Op and $20 <> 0 then
            FRegisters[DSPSR] := Pop(1);
          FPC := Pop(0);
        end;
    else
      case Op and $FEFF of
        $0200, $0280:
          Add(Acc, Int64(SmallInt(TakeWord)) * $10000, Op and $80 <> 0, Op and $80 = 0);
        $0220, $0240, $0260:
          begin
            var Immediate := TakeWord;
            var ResultValue := FRegisters[30 + Acc];
            case Op and $60 of
              $20:
                ResultValue := ResultValue xor Immediate;
              $40:
                ResultValue := ResultValue and Immediate;
              $60:
                ResultValue := ResultValue or Immediate;
            end;
            FRegisters[30 + Acc] := ResultValue;
            ArithmeticFlags(Accumulator(Acc), False, False);
          end;
        $02A0, $02C0:
          begin
            var Immediate := TakeWord;
            var Masked := FRegisters[30 + Acc] and Immediate;
            FRegisters[DSPSR] := FRegisters[DSPSR] and not Word(StatusLZ);
            if ((Op and $60 = $20) and (Masked = 0)) or ((Op and $60 = $40) and (Masked = Immediate)) then
              FRegisters[DSPSR] := FRegisters[DSPSR] or StatusLZ;
          end;
      else
        if Op and $FEF0 = $0210 then
        begin
          var AR := Op and 3;
          WriteRegister(30 + Acc, Fetch(FRegisters[AR]));
          case (Op shr 2) and 3 of
            1:
              ChangeAddress(AR, -1);
            2:
              ChangeAddress(AR, 1);
            3:
              ChangeAddress(AR, SmallInt(FRegisters[4 + AR]));
          end;
        end
        else if Op and $FF00 = $1000 then
          BeginLoop(Byte(Op), FPC + DSPInstructionLength(Fetch(FPC)) - 1)
        else if Op and $FF00 = $1100 then
        begin
          var Last := TakeWord;
          BeginLoop(Byte(Op), Last);
        end
        else if Op and $FC00 = $0400 then
          Add(Acc, Int64(ShortInt(Byte(Op))) * $10000, Op and $0200 <> 0, Op and $0200 = 0)
        else if Op and $F800 = $0800 then
          WriteRegister(24 + (Op shr 8 and 7), Word(ShortInt(Byte(Op))))
        else if Op and $FC00 = $1C00 then
          WriteRegister(Op shr 5 and 31, ReadRegister(Reg))
        else if Op and $F800 = $2000 then
          WriteRegister(24 + (Op shr 8 and 7), ReadData(FRegisters[DSPCR] shl 8 or Byte(Op)))
        else if Op and $FE00 = $2800 then
          WriteData(FRegisters[DSPCR] shl 8 or Byte(Op), FRegisters[16 + Acc])
        else if Op and $FC00 = $2C00 then
          WriteData(FRegisters[DSPCR] shl 8 or Byte(Op), ReadRegister(28 + (Op shr 8 and 3)))
        else if Op and $FF00 = $1600 then
          WriteData(Word(ShortInt(Byte(Op))), TakeWord)
        else if Op and $FF00 = $1700 then
        begin
          if Test(Op and 15) then
          begin
            if Op and 16 <> 0 then
              Push(0, FPC);
            FPC := ReadRegister(Op shr 5 and 7);
          end;
        end
        else if Op and $FC00 = $1800 then
        begin
          var AR := Op shr 5 and 3;
          if Op and $200 = 0 then
            WriteRegister(Reg, ReadData(FRegisters[AR]))
          else
            WriteData(FRegisters[AR], ReadRegister(Reg));
          case Op shr 7 and 3 of
            1:
              ChangeAddress(AR, -1);
            2:
              ChangeAddress(AR, 1);
            3:
              ChangeAddress(AR, SmallInt(FRegisters[4 + AR]));
          end;
        end
        else if Op and $F7FF = $8100 then
        begin
          SetAccumulator(Op shr 11 and 1, 0);
          ArithmeticFlags(0, False, False);
        end
        else if Op = $8200 then
          Add(0, Accumulator(1), True, False)
        else if Op = $8A00 then
          FRegisters[DSPSR] := FRegisters[DSPSR] and not Word($2000)
        else if Op = $8B00 then
          FRegisters[DSPSR] := FRegisters[DSPSR] or $2000
        else if Op = $8C00 then
          FRegisters[DSPSR] := FRegisters[DSPSR] and not Word($8000)
        else if Op = $8D00 then
          FRegisters[DSPSR] := FRegisters[DSPSR] or $8000
        else if Op = $8E00 then
          FRegisters[DSPSR] := FRegisters[DSPSR] and not Word(StatusWide)
        else if Op = $8F00 then
          FRegisters[DSPSR] := FRegisters[DSPSR] or StatusWide
        else if Op and $FF00 = $1200 then
          FRegisters[DSPSR] := FRegisters[DSPSR] and not Word(1 shl ((Op and 7) + 6))
        else if Op and $FF00 = $1300 then
          FRegisters[DSPSR] := FRegisters[DSPSR] or Word(1 shl ((Op and 7) + 6))
        else if Op and $FFFC = 4 then
          ChangeAddress(Op and 3, -1)
        else if Op and $FFFC = 8 then
          ChangeAddress(Op and 3, 1)
        else if Op and $FFFC = $0C then
          ChangeAddress(Op and 3, -Integer(SmallInt(FRegisters[4 + (Op and 3)])))
        else if Op and $FFF0 = $10 then
          ChangeAddress(Op and 3, SmallInt(FRegisters[4 + (Op shr 2 and 3)]))
        else if Op = $21 then
          FHalted := True
        else if (Op and $FFFC <> 0) and (Op <> $8000) and not ExecuteArithmetic(Op) then
          raise EGameCubeDSPLLE.CreateFmt('Unsupported GameCube DSP opcode %.4x at %.4x', [OriginalOp, Address]);
      end;
    end;
  end;
  for var Index := 0 to 31 do
    if Index in Extension.Mask then
    begin
      if Index in FMainWrites then
        FRegisters[Index] := FRegisters[Index] or Extension.Values[Index]
      else
        FRegisters[Index] := Extension.Values[Index];
    end;
  FinishLoop(Address + DSPInstructionLength(Op) - 1);
end;

function TGameCubeDSPLLE.ExecuteCompiled(Address, Opcode: Word): NativeUInt;
begin
  Inc(FClock, DSPClocksPerInstruction);
  StepDecoded(Address, Opcode);
  Result := NativeUInt(FPC) or (NativeUInt(Ord(FHalted)) shl 16);
end;

function TGameCubeDSPLLE.AccessCompiledData(Address, NextPC: Word; Value: Cardinal; FirstAccess: Boolean): Word;
begin
  if FirstAccess then
  begin
    Inc(FClock, DSPClocksPerInstruction);
    FPC := NextPC;
  end;
  if Value = DSPDataPortRead then
    Exit(ReadData(Address));
  WriteData(Address, Word(Value));
  Result := 0;
end;

procedure TGameCubeDSPLLE.Advance(Clock: UInt64);
begin
  if Clock <= FClock then
    Exit;
  if (FWorker <> nil) and not FHalted then
    FWorker.Advance(Clock)
  else
    RunTo(Clock);
end;

function TGameCubeDSPLLE.RunNative(Instructions: UInt64): UInt64;
begin
  Result := 0;
  if (FRecompiler = nil) or FExternalIRQ or (FAccelerator.Interrupts <> 0) then
    Exit;
  var NextPC: Word;
  var Halted: Boolean;
  var ClockBefore := FClock;
  var LoopEnd := -1;
  if FRegisters[15] <> 0 then
    LoopEnd := FRegisters[14];
  Result := FRecompiler.Run(FPC, Instructions, NextPC, Halted, LoopEnd);
  if Result <> 0 then
  begin
    FPC := NextPC;
    FHalted := Halted;
    if FClock = ClockBefore then
      Inc(FClock, Result * DSPClocksPerInstruction);
    if (LoopEnd >= 0) and (FRecompiler.LastNativeWord = LoopEnd) then
      FinishLoop(Word(LoopEnd));
  end;
end;

procedure TGameCubeDSPLLE.RunTo(Clock: UInt64);
begin
  while not FHalted and (Clock - FClock >= DSPClocksPerInstruction) do
  begin
    var Count := RunNative((Clock - FClock) div DSPClocksPerInstruction);
    if Count = 0 then
    begin
      Inc(FClock, DSPClocksPerInstruction);
      Step;
    end;
  end;
  if FHalted then
    FClock := Clock;
end;

function TGameCubeDSPLLE.NextEvent: UInt64;
begin
  if FHalted then
    Exit(High(UInt64));
  Result := FClock + DSPEventClocks;
end;

procedure TGameCubeDSPLLE.SerializeState(State: TStateArchive);
begin
  State.Field(FIRAM, SizeOf(FIRAM));
  State.Field(FDRAM, SizeOf(FDRAM));
  State.Field(FRegisters, SizeOf(FRegisters));
  State.Field(FHardware, SizeOf(FHardware));
  State.Field(FStack, SizeOf(FStack));
  State.Field(FStackIndex, SizeOf(FStackIndex));
  State.Field(FPC, SizeOf(FPC));
  State.Field(FClock, SizeOf(FClock));
  State.Field(FHalted, SizeOf(FHalted));
  State.Field(FExternalIRQ, SizeOf(FExternalIRQ));
  FAccelerator.SerializeState(State);
  if State.Loading then
  begin
    if FRecompiler <> nil then
      FRecompiler.InvalidateIRAM;
    for var Index in FStackIndex do
      if Index > High(FStack[0]) then
        raise EReadError.Create('Invalid GameCube DSP LLE stack index.');
  end;
end;

end.

