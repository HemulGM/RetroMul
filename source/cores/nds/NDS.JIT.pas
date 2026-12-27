unit NDS.JIT;

interface

{$Q-}
{$R-}

uses
  System.SysUtils, HW.ARM, HW.JIT;

type
  // Blocks stay within a directly mapped page. IRQ, device and scheduler
  // boundaries remain the console's responsibility, just as for Step.
  TNDSJit = class
  private
    const
      MaxOps = 12;
      HotCount = 24;
      BucketCount = 8192;
      WaysPerBucket = 4;
    type
      PBlock = ^TBlock;
      TEntry = function(Registers, Context: Pointer; Reserved1, Reserved2: NativeUInt): NativeInt;
      TBlock = record
        Entry: Pointer;
        Successor: PBlock;
        PC: Cardinal;
        Source: array[0..1] of Cardinal;
        Cycles, Size, StartLimit: Byte;
        // A cold slot counts visits. After compilation it guards the exact
        // source span, including instructions past the prefetch pair.
        case Boolean of
          False:
            (Heat: Byte);
          True:
            (SourceBytes: Byte);
      end;
      TContext = record
        Pages, CodePage: PByte;
      end;
      TBucket = record
        Ways: array[0..WaysPerBucket - 1] of TBlock;
      end;
      PBucket = ^TBucket;
    var
      FCode: TJitAsm;
      FRecent: array[0..16383] of PBlock;
      FBlocks: array[0..BucketCount - 1] of TBucket;
      FNext: array[0..BucketCount - 1] of Byte;
      FLong: array[0..BucketCount * WaysPerBucket - 1, 0..MaxOps - 1] of Cardinal;
      FContext: TContext;
      FPages: array[0..$3FFF] of PByte;
      FExecuted, FCompiled, FResets, FChained: UInt64;
    procedure Compile(var Block: TBlock; Source: PByte);
    function FindBlock(Key, PC: Cardinal; Size: Integer; Code: PByte): PBlock;
    function CodeMatches(Block: PBlock; Code: PByte): Boolean; inline;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Clear;
    procedure Map(Processor: TARMProcessor);
    function Run(Processor: TARMProcessor; Code: PByte; Budget: Integer): Integer;
    property Executed: UInt64 read FExecuted;
    property Compiled: UInt64 read FCompiled;
    property Resets: UInt64 read FResets;
    property Chained: UInt64 read FChained;
  end;

implementation

uses
  System.Math;

const
  DataAccess = $80;
  TakenBranch = $40;
  MaxPageOffset = $FF8;

constructor TNDSJit.Create;
begin
  inherited Create;
  FContext.Pages := @FPages[0];
  FCode := CreateJitLeafAsm(12 * 1024 * 1024);
end;

procedure TNDSJit.Map(Processor: TARMProcessor);
begin
  // Only writable RAM below the device range is eligible. The console
  // refreshes these mappings with the interpreter's TCM and WRAM caches.
  for var I := 0 to High(FPages) do
    FPages[I] := Processor.MemoryPageRead(I shl 12, True);
end;

destructor TNDSJit.Destroy;
begin
  FCode.Free;
  inherited;
end;

procedure TNDSJit.Clear;
begin
  Inc(FResets);
  FillChar(FRecent, SizeOf(FRecent), 0);
  FillChar(FBlocks, SizeOf(FBlocks), 0);
  FillChar(FNext, SizeOf(FNext), 0);
  if FCode <> nil then
    FCode.Reset;
end;

function RegisterSlot(Index: Integer): TJitOp; inline;
begin
  Result := JMem(jrSelf, Index * SizeOf(Cardinal));
end;

procedure TNDSJit.Compile(var Block: TBlock; Source: PByte);
var
  J: TJitAsm;
  PC, Op: Cardinal;
  Count, Cycles, Last, Step: Integer;
  Status: TJitOp;
  Stop: Boolean;

  function Operand(Index: Integer): TJitOp;
  begin
    if Index = 15 then
      Result := JImm(PC + Cardinal(Step * 2))
    else
      Result := RegisterSlot(Index);
  end;

  procedure ExitBlock(Flags: Integer);
  begin
    J.Leave(JImm((Cycles shl 8) or Flags or Count));
  end;

  // T0 and T1 are the operands, T2 is the low word of the result.
  procedure SetFlags(Kind: Integer);
  begin
    var Arithmetic := Kind in [2, 4, 10, 11];
    if Arithmetic then
      J.Alu(jaAnd, jw32, Status, JImm($0FFFFFFF))
    else
      J.Alu(jaAnd, jw32, Status, JImm($3FFFFFFF));
    var NonZero := J.NewLabel;
    J.Branch(jcNe, jw32, JT2, JImm(0), NonZero);
    J.Alu(jaOr, jw32, Status, JImm($40000000));
    J.Bind(NonZero);
    J.Move(jw32, JT3, JT2);
    J.Alu(jaAnd, jw32, JT3, JImm(-2147483648));
    J.Alu(jaOr, jw32, Status, JT3);
    if not Arithmetic then
      Exit;
    var NoCarry := J.NewLabel;
    if Kind in [2, 10] then
      J.Branch(jcBelow, jw32, JT0, JT1, NoCarry)
    else
      J.Branch(jcAboveEq, jw32, JT2, JT0, NoCarry);
    J.Alu(jaOr, jw32, Status, JImm($20000000));
    J.Bind(NoCarry);
    J.Alu(jaXor, jw32, JT1, JT0);
    if Kind in [4, 11] then
      J.Alu(jaXor, jw32, JT1, JImm(-1));
    J.Alu(jaXor, jw32, JT0, JT2);
    J.Alu(jaAnd, jw32, JT1, JT0);
    J.Shift(jsShr, jw32, jrT1, 3);
    J.Alu(jaAnd, jw32, JT1, JImm($10000000));
    J.Alu(jaOr, jw32, Status, JT1);
  end;

  procedure ALU(Kind, Dest: Integer; const Left, Right: TJitOp; Flags: Boolean; Shift, Amount: Integer);
  begin
    J.Move(jw32, JT1, Right);
    if Amount <> 0 then
      J.Shift(TJitShift(Shift), jw32, jrT1, Amount);
    if Kind in [13, 15] then
      J.Move(jw32, JT2, JT1)
    else
    begin
      J.Move(jw32, JT0, Left);
      J.Move(jw32, JT2, JT0);
    end;
    case Kind of
      0, 8:
        J.Alu(jaAnd, jw32, JT2, JT1);
      1, 9:
        J.Alu(jaXor, jw32, JT2, JT1);
      2, 10:
        J.Alu(jaSub, jw32, JT2, JT1);
      4, 11:
        J.Alu(jaAdd, jw32, JT2, JT1);
      12:
        J.Alu(jaOr, jw32, JT2, JT1);
      14:
        begin
          J.Alu(jaXor, jw32, JT1, JImm(-1));
          J.Alu(jaAnd, jw32, JT2, JT1);
        end;
      15:
        J.Alu(jaXor, jw32, JT2, JImm(-1));
    end;
    if not (Kind in [8..11]) then
      J.Move(jw32, RegisterSlot(Dest), JT2);
    if Flags then
      SetFlags(Kind);
  end;

  function Branch(Target: Cardinal; Condition: Integer; Link: Boolean): Boolean;
  begin
    Result := False;
    if (Target shr 12 <> PC shr 12) or (Target and $FFF > MaxPageOffset) or (Condition > 14) then
      Exit;
    var Skip := J.NewLabel;
    if Condition in [8, 9] then
    begin
      J.Move(jw32, JT0, Status);
      J.Alu(jaAnd, jw32, JT0, JImm($60000000));
      if Condition = 8 then
        J.Branch(jcNe, jw32, JT0, JImm($20000000), Skip)
      else
        J.Branch(jcEq, jw32, JT0, JImm($20000000), Skip);
    end
    else if Condition in [10..13] then
    begin
      // GE/LT compare N and V. GT/LE additionally test Z.
      J.Move(jw32, JT0, Status);
      J.Shift(jsShl, jw32, jrT0, 3);
      J.Alu(jaXor, jw32, JT0, Status);
      J.Alu(jaAnd, jw32, JT0, JImm(-2147483648));
      if Condition >= 12 then
      begin
        J.Move(jw32, JT1, Status);
        J.Alu(jaAnd, jw32, JT1, JImm($40000000));
        J.Alu(jaOr, jw32, JT0, JT1);
      end;
      if Odd(Condition) then
        J.Branch(jcEq, jw32, JT0, JImm(0), Skip)
      else
        J.Branch(jcNe, jw32, JT0, JImm(0), Skip);
    end
    else if Condition <> 14 then
    begin
      var Mask := Cardinal($40000000);
      case Condition shr 1 of
        1:
          Mask := $20000000;
        2:
          Mask := $80000000;
        3:
          Mask := $10000000;
      end;
      if Odd(Condition) then
        J.BranchTest(jcNe, jw32, Status, JImm(Integer(Mask)), Skip)
      else
        J.BranchTest(jcEq, jw32, Status, JImm(Integer(Mask)), Skip);
    end;
    if Link then
      J.Move(jw32, RegisterSlot(14), JImm(PC + 4));
    J.Move(jw32, RegisterSlot(15), JImm(Target));
    J.Leave(JImm(((Cycles + 3) shl 8) or TakenBranch or (Count + 1)));
    J.Bind(Skip);
    Stop := True;
    Result := True;
  end;

  procedure Transfer(const Base: TJitOp; Offset, Dest: Integer; Load, ByteAccess: Boolean;
    Writeback: Integer = 0; Index: Integer = -1; List: Cardinal = 0);
  begin
    var Slow := J.NewLabel;
    var Done := J.NewLabel;
    J.Move(jw32, JT0, Base);
    if Offset <> 0 then
      J.Alu(jaAdd, jw32, JT0, JImm(Offset));
    if Index >= 0 then
      J.Alu(jaAdd, jw32, JT0, RegisterSlot(Index));
    J.Branch(jcAboveEq, jw32, JT0, JImm($04000000), Slow);
    if not ByteAccess then
      J.BranchTest(jcNe, jw32, JT0, JImm(3), Slow);
    J.Move(jw32, JT2, JT0);
    J.Shift(jsShr, jw32, jrT2, 12);
    J.Move(jw64, JT1, JMem(jrCtx, 0));
    J.LoadIndexedPointer(jrT1, jrT1, jrT2);
    J.Branch(jcEq, jw64, JT1, JImm(0), Slow);
    if not Load then
      J.Branch(jcEq, jw64, JT1, JMem(jrCtx, SizeOf(Pointer)), Slow);
    J.Alu(jaAnd, jw32, JT0, JImm($FFF));
    if List <> 0 then
      J.Branch(jcAbove, jw32, JT0, JImm(4096 - Abs(Writeback)), Slow);
    J.Alu(jaAdd, jw64, JT1, JT0);
    var Width := jw32;
    if ByteAccess then
      Width := jw8;
    if List <> 0 then
    begin
      var Disp := 0;
      for var I := 0 to 14 do
        if List and (Cardinal(1) shl I) <> 0 then
        begin
          if Load then
          begin
            J.Move(jw32, JT2, JMem(jrT1, Disp));
            J.Move(jw32, RegisterSlot(I), JT2);
          end
          else
          begin
            J.Move(jw32, JT2, RegisterSlot(I));
            J.Move(jw32, JMem(jrT1, Disp), JT2);
          end;
          Inc(Disp, 4);
        end;
    end
    else if Load then
    begin
      J.Move(Width, JT2, JMem(jrT1, 0));
      J.Move(jw32, RegisterSlot(Dest), JT2);
    end
    else
    begin
      J.Move(jw32, JT2, RegisterSlot(Dest));
      J.Move(Width, JMem(jrT1, 0), JT2);
    end;
    if Writeback <> 0 then
      J.Alu(jaAdd, jw32, Base, JImm(Writeback));
    J.Jump(Done);
    J.Bind(Slow);
    ExitBlock(Last);
    J.Bind(Done);
    if List <> 0 then
      Inc(Cycles, Abs(Writeback) div 4 + Ord(Load))
    else
      Inc(Cycles, 1 + Ord(Load));
  end;

  function Multiple(Base: Integer; List: Cardinal; Load, Descending: Boolean): Boolean;
  begin
    Result := False;
    if (List = 0) or (List and $8000 <> 0) or (Base = 15) or (List and (Cardinal(1) shl Base) <> 0) then
      Exit;
    var Bytes := 0;
    var Bits := List;
    while Bits <> 0 do
    begin
      Inc(Bytes, 4);
      Bits := Bits and (Bits - 1);
    end;
    if Descending then
      Transfer(RegisterSlot(Base), -Bytes, 0, Load, False, -Bytes, -1, List)
    else
      Transfer(RegisterSlot(Base), 0, 0, Load, False, Bytes, -1, List);
    Result := True;
  end;

  function ARM: Boolean;
  begin
    Result := False;
    var Condition := Op shr 28;
    if (Op and $0E000000 = $0A000000) and (Condition <> 15) then
    begin
      var Displacement := Integer(Op and $FFFFFF);
      if Displacement >= $800000 then
        Dec(Displacement, $1000000);
      Exit(Branch(ARMAdd(PC, Cardinal(8 + Displacement * 4)), Condition, Op and $1000000 <> 0));
    end;
    if Condition <> 14 then
      Exit;
    var BaseReg := Integer(Op shr 16 and 15);
    var Left := Operand(BaseReg);
    var Dest := Integer(Op shr 12 and 15);
    var Load := Op and $100000 <> 0;
    if Op and $0FE00000 = $08A00000 then
      Exit(Multiple(BaseReg, Op and $FFFF, Load, False));
    if Op and $0FE00000 = $09200000 then
      Exit(Multiple(BaseReg, Op and $FFFF, Load, True));
    if Dest = 15 then
      Exit;
    if Op and $0E000000 = $04000000 then
    begin
      var Offset := Integer(Op and $FFF);
      if Op and $800000 = 0 then
        Offset := -Offset;
      var Writeback := 0;
      if Op and $01200000 <> $01000000 then
      begin
        if (BaseReg = 15) or (BaseReg = Dest) then
          Exit;
        Writeback := Offset;
      end;
      if Op and $01000000 = 0 then
        Offset := 0;
      Transfer(Left, Offset, Dest, Load, Op and $400000 <> 0, Writeback);
      Exit(True);
    end;
    if (Op and $0FA00FF0 = $07800000) and (Op and 15 <> 15) then
    begin
      Transfer(Left, 0, Dest, Load, Op and $400000 <> 0, 0, Op and 15);
      Exit(True);
    end;
    if Op and $0C000000 <> 0 then
      Exit;
    var Kind := Integer(Op shr 21 and 15);
    var Flags := Op and $100000 <> 0;
    if (Kind in [3, 5..7]) or ((Kind in [8..11]) and not Flags) then
      Exit;
    var LogicalFlags := Flags and not (Kind in [2, 4, 10, 11]);
    if Op and $02000000 <> 0 then
    begin
      var Rotate := Integer(Op shr 8 and 15) * 2;
      if LogicalFlags and (Rotate <> 0) then
        Exit;
      ALU(Kind, Dest, Left, JImm(Integer(ARMRotateRight(Op and 255, Rotate))), Flags, 0, 0);
    end
    else
    begin
      var Shift := Integer(Op shr 5 and 3);
      var Amount := Integer(Op shr 7 and 31);
      if (Op and $10 <> 0) or (Shift = 3) or ((Shift <> 0) and (Amount = 0)) or
        (LogicalFlags and (Amount <> 0)) then
        Exit;
      ALU(Kind, Dest, Left, Operand(Op and 15), Flags, Shift, Amount);
    end;
    Result := True;
  end;

  function Thumb: Boolean;
  const
    ImmediateKind: array[0..3] of Integer = (13, 10, 4, 2);
  begin
    var Dest := Integer(Op and 7);
    var SourceReg := Integer(Op shr 3 and 7);
    var HighReg := Integer(Op shr 8 and 7);
    case Op shr 8 of
      $00..$17:
        begin
          var Amount := Integer(Op shr 6 and 31);
          var Shift := Integer(Op shr 11 and 3);
          if (Amount = 0) and (Shift <> 0) then
            Exit(False);
          if Amount <> 0 then
          begin
            J.Move(jw32, JT3, RegisterSlot(SourceReg));
            if Shift = 0 then
              J.Shift(jsShr, jw32, jrT3, 32 - Amount)
            else if Amount > 1 then
              J.Shift(jsShr, jw32, jrT3, Amount - 1);
            J.Alu(jaAnd, jw32, JT3, JImm(1));
            J.Shift(jsShl, jw32, jrT3, 29);
            J.Alu(jaAnd, jw32, Status, JImm(-536870913));
            J.Alu(jaOr, jw32, Status, JT3);
          end;
          ALU(13, Dest, JT0, RegisterSlot(SourceReg), True, Shift, Amount);
        end;
      $18..$1F:
        begin
          var Right := RegisterSlot(Op shr 6 and 7);
          if Op and $400 <> 0 then
            Right := JImm(Op shr 6 and 7);
          ALU(4 - 2 * Integer(Op shr 9 and 1), Dest, RegisterSlot(SourceReg), Right, True, 0, 0);
        end;
      $20..$3F:
        ALU(ImmediateKind[Op shr 11 and 3], HighReg, RegisterSlot(HighReg), JImm(Op and 255), True, 0, 0);
      $40..$43:
        begin
          var Kind := Integer(Op shr 6 and 15);
          if Kind = 9 then
            ALU(2, Dest, JImm(0), RegisterSlot(SourceReg), True, 0, 0)
          else if Kind in [0, 1, 8, 10..12, 14, 15] then
            ALU(Kind, Dest, RegisterSlot(Dest), RegisterSlot(SourceReg), True, 0, 0)
          else
            Exit(False);
        end;
      $44..$46:
        begin
          Dest := Dest or Integer(Op shr 4 and 8);
          if Dest = 15 then
            Exit(False);
          var R := Operand(Op shr 3 and 15);
          case Op shr 8 of
            $44:
              ALU(4, Dest, RegisterSlot(Dest), R, False, 0, 0);
            $45:
              ALU(10, Dest, RegisterSlot(Dest), R, True, 0, 0);
            $46:
              ALU(13, Dest, JT0, R, False, 0, 0);
          end;
        end;
      $48..$4F:
        Transfer(JImm((PC + 4) and $FFFFFFFC), (Op and 255) * 4, HighReg, True, False);
      $50, $51, $54, $55, $58, $59, $5C, $5D:
        Transfer(RegisterSlot(SourceReg), 0, Dest, Op and $800 <> 0, Op and $400 <> 0, 0, Op shr 6 and 7);
      $60..$7F:
        begin
          var Offset := Integer(Op shr 6 and 31);
          if Op and $1000 = 0 then
            Offset := Offset * 4;
          Transfer(RegisterSlot(SourceReg), Offset, Dest, Op and $800 <> 0, Op and $1000 <> 0);
        end;
      $90..$9F:
        Transfer(RegisterSlot(13), (Op and 255) * 4, HighReg, Op and $800 <> 0, False);
      $A0..$A7:
        ALU(4, HighReg, JImm((PC + 4) and $FFFFFFFC), JImm((Op and 255) * 4), False, 0, 0);
      $A8..$AF:
        ALU(4, HighReg, RegisterSlot(13), JImm((Op and 255) * 4), False, 0, 0);
      $B0:
        ALU(4 - 2 * Integer(Op shr 7 and 1), 13, RegisterSlot(13), JImm((Op and 127) * 4), False, 0, 0);
      $B4, $B5:
        Exit(Multiple(13, (Op and 255) or ((Op and $100) shl 6), False, True));
      $BC:
        Exit(Multiple(13, Op and 255, True, False));
      $C0..$CF:
        Exit(Multiple(HighReg, Op and 255, Op and $800 <> 0, False));
      $D0..$DD:
        Exit(Branch(ARMAdd(PC, Cardinal(4 + 2 * ShortInt(Op))), Op shr 8 and 15, False));
      $E0..$E7:
        Exit(Branch(ARMAdd(PC, Cardinal(4 + 2 * (Integer((Op and $7FF) xor $400) - $400))), 14, False));
    else
      Exit(False);
    end;
    Result := True;
  end;

begin
  J := FCode;
  J.ForgetLabels;
  var Entry := J.Here;
  J.Enter;
  Status := RegisterSlot(16);
  Step := Block.Size;
  PC := Block.PC;
  Count := 0;
  Cycles := 0;
  Stop := False;
  Last := 0;
  while (Count < MaxOps) and not Stop and ((PC and $FFF) + Cardinal(Step) <= MaxPageOffset) do
  begin
    var Before := Cycles;
    if Step = 4 then
    begin
      Op := PCardinal(Source + Count * Step)^;
      if not ARM then
        Break;
    end
    else
    begin
      Op := PWord(Source + Count * Step)^;
      if not Thumb then
        Break;
    end;
    Last := 0;
    Block.StartLimit := Before + 1;
    if Before <> Cycles then
      Last := DataAccess;
    Inc(Cycles);
    Inc(Count);
    Inc(PC, Step);
    if Cycles >= MaxOps then
      Break;
  end;
  ExitBlock(Last);
  J.Flush;
  Block.Cycles := Cycles + 2 * Ord(Stop);
  if Count > 0 then
  begin
    Block.SourceBytes := Count * Step;
    // Keep short blocks and their guards in 32 bytes. Longer guards live
    // in the same slot of a separate array, outside the hot dispatch data.
    if Block.SourceBytes <= SizeOf(Block.Source) then
      Move(Source^, Block.Source[0], Block.SourceBytes)
    else
    begin
      var Index := (NativeUInt(@Block) - NativeUInt(@FBlocks[0])) div SizeOf(TBlock);
      Move(Source^, FLong[Index, 0], Block.SourceBytes);
    end;
    Block.Entry := Entry;
    Inc(FCompiled);
  end
  else
    Block.Heat := HotCount;
end;

function TNDSJit.CodeMatches(Block: PBlock; Code: PByte): Boolean;
begin
  var Bytes := Integer(Block.SourceBytes);
  if Bytes = 2 then
    Exit(PWord(Code)^ = Word(Block.Source[0]));
  if Bytes <= 8 then
    Exit((PCardinal(Code)^ = Block.Source[0]) and
      (PCardinal(Code + Bytes - 4)^ = PCardinal(PByte(@Block.Source[0]) + Bytes - 4)^));
  var Index := (NativeUInt(Block) - NativeUInt(@FBlocks[0])) div SizeOf(TBlock);
  var Stored := PByte(@FLong[Index, 0]);
  if Bytes <= 16 then
    Exit((PUInt64(Code)^ = PUInt64(Stored)^) and
      (PUInt64(Code + Bytes - 8)^ = PUInt64(Stored + Bytes - 8)^));
  Result := CompareMem(Code, Stored, Bytes);
end;

function TNDSJit.FindBlock(Key, PC: Cardinal; Size: Integer; Code: PByte): PBlock;
begin
  Result := nil;
  var Block := FRecent[Key and High(FRecent)];
  if (Block = nil) or (Block.PC <> PC) or (Block.Size <> Size) then
  begin
    var Bucket: PBucket := @FBlocks[Key and High(FBlocks)];
    Block := nil;
    for var I := 0 to High(Bucket.Ways) do
      if (Bucket.Ways[I].PC = PC) and (Bucket.Ways[I].Size = Size) then
      begin
        Block := @Bucket.Ways[I];
        Break;
      end;
    if Block = nil then
    begin
      var Index := Key and High(FBlocks);
      Block := @Bucket.Ways[FNext[Index]];
      FNext[Index] := (FNext[Index] + 1) mod WaysPerBucket;
      Block.Entry := nil;
      Block.Successor := nil;
      Block.PC := PC;
      Block.Size := Size;
      Block.Heat := 1;
      FRecent[Key and High(FRecent)] := Block;
      Exit;
    end;
    FRecent[Key and High(FRecent)] := Block;
  end;
  if Block.Entry = nil then
  begin
    if Block.Heat >= HotCount then
    begin
      // Unsupported instructions can also be overwritten by DMA or another CPU.
      if Size = 4 then
      begin
        if PCardinal(Code)^ = Block.Source[0] then
          Exit;
      end
      else if PWord(Code)^ = Word(Block.Source[0]) then
        Exit;
      Block.Heat := 0;
    end;
    Inc(Block.Heat);
    if Block.Heat < HotCount then
      Exit;
    if not FCode.Room(8192) then
    begin
      Clear;
      Exit;
    end;
    Move(Code^, Block.Source[0], Size);
    Compile(Block^, Code);
    if Block.Entry = nil then
      Exit;
  end;
  Result := Block;
end;

function TNDSJit.Run(Processor: TARMProcessor; Code: PByte; Budget: Integer): Integer;
begin
  Result := 0;
  var PC := Processor.R[15];
  if (FCode = nil) or (PC and $FFF > MaxPageOffset) then
    Exit;
  var Size := 4 - Integer(Processor.PSR shr 4 and 2);
  var Key := (PC shr 1) xor (PC shr 14) xor (PC shr 20);
  var Block := FRecent[Key and High(FRecent)];
  if (Block = nil) or (Block.PC <> PC) or (Block.Size <> Size) or (Block.Entry = nil) then
    Block := FindBlock(Key, PC, Size, Code);
  if (Block = nil) or (Budget < Block.StartLimit) or not Processor.MatchesTwoStage(Code) then
    Exit;
  FContext.CodePage := Code - (PC and $FFF);
  var Sequential := True;
  while Budget >= Block.StartLimit do
  begin
    // The last instruction, like Step, may finish across a deadline. Keep
    // that tick in a single bus slice so edge-triggered events stay ordered.
    if (Budget < Block.Cycles) and (Result + Block.Cycles > 16) then
      Break;
    // Validate the bytes, not just the virtual address: DMA and both CPUs
    // can modify a block through aliases between scheduler slices.
    if not CodeMatches(Block, Code) then
    begin
      Block.Entry := nil;
      Block.Heat := 0;
      Break;
    end;
    var Done := TEntry(Block.Entry)(@Processor.R[0], @FContext, 0, 0);
    if Done = 0 then
      Break;
    if Result > 0 then
      Inc(FChained);
    var Count := Integer(Done and $3F);
    var Cycles := Integer(Done shr 8);
    var Next := PC + Cardinal(Count * Size);
    if Done and TakenBranch <> 0 then
      Next := Processor.R[15];
    // A branch to itself without a body has no further side effects.
    if (Next = PC) and (Count = 1) and (Budget >= Cycles) then
    begin
      Count := Budget div Cycles;
      Cycles := Count * Cycles;
    end;
    Inc(FExecuted, Count);
    Inc(Result, Cycles);
    Dec(Budget, Cycles);
    Sequential := Done and DataAccess = 0;
    Inc(Code, Integer(Next) - Integer(PC));
    PC := Next;
    if (Budget < 2) or (PC and $FFF > MaxPageOffset) then
      Break;
    var Link := Block.Successor;
    if (Link = nil) or (Link.PC <> PC) or (Link.Size <> Size) then
    begin
      Key := (PC shr 1) xor (PC shr 14) xor (PC shr 20);
      Link := FRecent[Key and High(FRecent)];
      if (Link = nil) or (Link.PC <> PC) or (Link.Size <> Size) then
        Break;
      Block.Successor := Link;
    end;
    if (Link = nil) or (Link.Entry = nil) then
      Break;
    Block := Link;
  end;
  if Result > 0 then
    Processor.FinishTwoStage(PC, Code, Sequential);
end;

end.
