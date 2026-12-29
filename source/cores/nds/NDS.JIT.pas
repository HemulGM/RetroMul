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
      {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
      BucketCount = 16384;
      GeometryCapacity = 96;
      {$ELSE}
      BucketCount = 8192;
      GeometryCapacity = 32;
      {$ENDIF}
      WaysPerBucket = 4;
    type
      PBlock = ^TBlock;
      TEntry = function(Registers, Context: Pointer; Reserved1, Reserved2: NativeUInt): NativeInt;
      TBlock = record
        Entry: Pointer;
        Successor: PBlock;
        PC: Cardinal;
        {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
        Boundaries: Word;
        Cycles, Size: Byte;
        // Relative offsets leave both successor hints in the same cache line.
        PrefixOffset, OtherTag: Word;
        OtherDelta: Integer;
        Source: array[0..6] of Cardinal;
        StartLimit, Recheck, TailOffset: Byte;
        {$ELSE}
        Source: array[0..1] of Cardinal;
        Cycles, Size, StartLimit: Byte;
        {$ENDIF}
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
        Port, Value: Cardinal;
        WriteCount, Padding: Cardinal;
        Writes: array[0..GeometryCapacity - 1] of UInt64;
        CacheRegs: PCardinal;
      end;
      TBucket = record
        Ways: array[0..WaysPerBucket - 1] of PBlock;
      end;
      PBucket = ^TBucket;
      TBlockTable = array[0..BucketCount * WaysPerBucket - 1] of TBlock;
      PBlockTable = ^TBlockTable;
    var
      FCode: TJitAsm;
      FARMv5: Boolean;
      FGeometryPorts: Boolean;
      FDelay: array[0..65535] of Byte;
      FRecent: array[0..BucketCount * 2 - 1] of PBlock;
      FStorage: TBytes;
      FBlocks: PBlockTable;
      FUsedBlocks: Integer;
      FBuckets: array[0..BucketCount - 1] of TBucket;
      FNext: array[0..BucketCount - 1] of Byte;
      {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
      FBranchPages: array[0..$7FF] of PByte;
      FSamplePages: array[0..$3FFF] of PByte;
      FPollPages: array[0..$3FFF] of PByte;
      FPollPage: Integer;
      FSampleFirst, FSampleLast: Integer;
      FAudioDue, FPeerPhase: Integer;
      {$ELSE}
      FLong: array[0..BucketCount * WaysPerBucket - 1, 0..MaxOps - 1] of Cardinal;
      {$ENDIF}
      FContext: TContext;
      FPages: array[0..$3FFF] of PByte;
      FExecuted, FCompiled, FResets, FChained: UInt64;
    procedure Compile(var Block: TBlock; Source: PByte);
    function FindBlock(Key, PC: Cardinal; Size: Integer; Code: PByte): PBlock;
    function CodeMatches(Block: PBlock; Code: PByte): Boolean; inline;
    function RunPortable(Processor: TARMProcessor; Code: PByte; Budget: Integer; Strict: Boolean): Integer;
    class procedure FinishMultiply(Processor: TARMProcessor; PC: Cardinal; Code: PByte); static;
  public
    constructor Create(CacheRegs: PCardinal = nil);
    destructor Destroy; override;
    procedure Clear;
    procedure Map(Processor: TARMProcessor; GeometryPorts: Boolean = False);
    property Port: Cardinal read FContext.Port;
    property PortValue: Cardinal read FContext.Value;
    property WriteCount: Cardinal read FContext.WriteCount;
    function GeometryWrite(Index: Integer): UInt64; inline;
    function Ready(PC: Cardinal): Boolean; inline;
    function Run(Processor: TARMProcessor; Code: PByte; Budget: Integer; Strict: Boolean = False): Integer;
    {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    function RunToDevice(Processor: TARMProcessor; Code: PByte; Budget, FirstPage, LastPage, PeerPhase: Integer;
      var AudioDue: Integer): Integer;
    function RunDuringPoll(Processor: TARMProcessor; Budget: Integer; PollPC: Cardinal): Integer;
    {$ENDIF}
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
  ExchangeBranch = $20;
  PortWrite = $10;
  InternalCycles = $10000;
  RefillBranch = $20000;
  MaxPageOffset = $FF8;

constructor TNDSJit.Create(CacheRegs: PCardinal);
begin
  inherited Create;
  // Keep the entry, next link, source guard and timing on one Win64 cache line.
  SetLength(FStorage, SizeOf(TBlockTable) + 63);
  FBlocks := PBlockTable((NativeUInt(@FStorage[0]) + 63) and not NativeUInt(63));
  FContext.Pages := @FPages[0];
  FContext.CacheRegs := CacheRegs;
  {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  FAudioDue := MaxInt;
  FSampleFirst := -1;
  {$ENDIF}
  FCode := CreateJitLeafAsm(BucketCount * 1536, True);
end;

function TNDSJit.GeometryWrite(Index: Integer): UInt64;
begin
  Result := FContext.Writes[Index];
end;

procedure TNDSJit.Map(Processor: TARMProcessor; GeometryPorts: Boolean);
begin
  if (FARMv5 <> Processor.ARMv5) or (GeometryPorts <> FGeometryPorts) then
  begin
    if FCompiled <> 0 then
      Clear;
    FARMv5 := Processor.ARMv5;
    FGeometryPorts := GeometryPorts;
  end;
  // Only writable RAM below the device range is eligible. The console
  // refreshes these mappings with the interpreter's TCM and WRAM caches.
  for var I := 0 to High(FPages) do
    FPages[I] := Processor.MemoryPageRead(I shl 12, True);
  {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  FSampleFirst := -1;
  FPollPage := -1;
  FillChar(FBranchPages, SizeOf(FBranchPages), 0);
  {$ENDIF}
end;

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
function TNDSJit.RunDuringPoll(Processor: TARMProcessor; Budget: Integer; PollPC: Cardinal): Integer;
begin
  // The ARM9 loop only fetches code and reads VCOUNT. Exclude every alias
  // of its instruction page before advancing ARM7 to the next bus deadline.
  Result := 0;
  if (Budget < 3) or not Ready(Processor.R[15]) then
    Exit;
  var Code := Processor.CachedInstruction;
  if Code = nil then
    Exit;
  var Page := Integer(PollPC shr 12 and $3FF);
  if Page <> FPollPage then
  begin
    Move(FPages, FPollPages, SizeOf(FPages));
    for var Bank := 0 to 3 do
      FPollPages[$2000 + Bank * $400 + Page] := nil;
    FPollPage := Page;
  end;
  FContext.Pages := @FPollPages[0];
  Result := Run(Processor, Code, Budget, True);
  FContext.Pages := @FPages[0];
end;

function TNDSJit.RunToDevice(Processor: TARMProcessor; Code: PByte; Budget, FirstPage, LastPage, PeerPhase: Integer;
  var AudioDue: Integer): Integer;
begin
  // All mirrors of a live sample page use the ordinary bus path. No access
  // in the extended chain can change the bytes consumed by the mixer.
  if (FirstPage <> FSampleFirst) or (LastPage <> FSampleLast) then
  begin
    if FSampleFirst < 0 then
      Move(FPages, FSamplePages, SizeOf(FPages))
    else if FSampleFirst <= FSampleLast then
      for var Bank := 0 to 3 do
      begin
        var Start := $2000 + Bank * $400 + FSampleFirst;
        Move(FPages[Start], FSamplePages[Start], (FSampleLast - FSampleFirst + 1) * SizeOf(Pointer));
      end;
    if FirstPage <= LastPage then
      for var Bank := 0 to 3 do
        FillChar(FSamplePages[$2000 + Bank * $400 + FirstPage], (LastPage - FirstPage + 1) * SizeOf(Pointer), 0);
    FSampleFirst := FirstPage;
    FSampleLast := LastPage;
  end;
  FContext.Pages := @FSamplePages[0];
  FAudioDue := AudioDue;
  FPeerPhase := PeerPhase;
  Result := Run(Processor, Code, Budget, True);
  AudioDue := FAudioDue;
  FAudioDue := MaxInt;
  FContext.Pages := @FPages[0];
end;
{$ENDIF}

destructor TNDSJit.Destroy;
begin
  FCode.Free;
  inherited;
end;

procedure TNDSJit.Clear;
begin
  Inc(FResets);
  FillChar(FRecent, SizeOf(FRecent), 0);
  FUsedBlocks := 0;
  FillChar(FBuckets, SizeOf(FBuckets), 0);
  FillChar(FNext, SizeOf(FNext), 0);
  FillChar(FDelay, SizeOf(FDelay), 0);
  if FCode <> nil then
    FCode.Reset;
end;

function RegisterSlot(Index: Integer): TJitOp; inline;
begin
  Result := JMem(jrSelf, Index * SizeOf(Cardinal));
end;

procedure TNDSJit.Compile(var Block: TBlock; Source: PByte);
var
  {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  ExitCount: Integer;
  Exits: array[0..MaxOps - 1] of record
    Slow, Device, Done: TJitLabel;
    Value, Dest: Integer;
  end;
  {$ENDIF}
  J: TJitAsm;
  PC, Op: Cardinal;
  Count, Cycles, Last, Step: Integer;
  OpLimit, ShortCount: Integer;
  TakenLimit: Integer;
  Boundaries: Word;
  CachedSlot: Integer;
  Status: TJitOp;
  Stop, VariableTime: Boolean;
  RAMEnd: Cardinal;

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

  // T2 holds the result. The portable backend also keeps both operands.
  procedure SetFlags(Kind: Integer);
  begin
    var Arithmetic := Kind in [2, 4, 10, 11];
    {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    // The compact ABI keeps the result in R10D. MOV preserves all four
    // arithmetic flags. Pack SF/ZF/CF/OF into the CPSR nibble without jumps.
    if Arithmetic then
    begin
      if Kind in [2, 10] then
        J.EmitX64Bytes([$F5]); // cmc: ARM subtraction reports no borrow
      J.EmitX64Bytes([$0F, $90, $C0, $9F]); // seto al; lahf
      J.Alu(jaAnd, jw32, JT0, JImm($C101));
      // Move carry from bit 8 to 13 and overflow from bit 0 to 12.
      J.EmitX64Bytes([$69, $C0, $21, $10, $00, $00]); // imul eax,eax,$1021
      J.Alu(jaAnd, jw32, JT0, JImm($F000));
      J.Alu(jaAnd, jw32, Status, JImm($0FFFFFFF));
    end
    else
    begin
      J.EmitX64Bytes([$45, $85, $D2, $9F]); // test r10d,r10d; lahf
      J.Alu(jaAnd, jw32, JT0, JImm($C000));
      J.Alu(jaAnd, jw32, Status, JImm($3FFFFFFF));
    end;
    J.Shift(jsShl, jw32, jrT0, 16);
    J.Alu(jaOr, jw32, Status, JT0);
    {$ELSE}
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
    {$ENDIF}
  end;

  function ThumbFlagsNeeded(Mask: Integer): Boolean;
  begin
    // Only look through unconditional, single-cycle operations which cannot
    // leave the block. Each source halfword is covered by its code guard.
    Result := True;
    if Step <> 2 then
      Exit;
    for var I := 1 to Min(MaxOps - Cycles, OpLimit - Count) - 1 do
    begin
      if (PC and $FFF) + Cardinal((I + 1) * 2) > MaxPageOffset then
        Break;
      var Next := PWord(Source + (Count + I) * 2)^;
      case Next shr 11 of
        0..2:
          begin
            if (Next >= $800) and (Next and $7C0 = 0) then
              Break;
            Mask := Mask and not 12;
            if Next and $7C0 <> 0 then
              Mask := Mask and not 2;
          end;
        3, 5..7:
          Exit(False);
        4:
          Mask := Mask and not 12;
      else
        Break;
      end;
      if Mask = 0 then
        Exit(False);
    end;
  end;

  procedure ALU(Kind, Dest: Integer; const Left, Right: TJitOp; Flags: Boolean; Shift, Amount: Integer);
  begin
    {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    // Keep the last destination live in T2. Guest registers stay committed
    // in memory at every possible exit, including a failed page check.
    var Value := Right;
    var Initial := Left;
    if Kind in [13, 15] then
      Initial := Right;
    if (Initial.Kind <> okMem) or (Initial.Reg <> jrSelf) or (Initial.Disp <> CachedSlot) then
      J.Move(jw32, JT2, Initial);
    if Kind in [13, 15] then
    begin
      if Amount <> 0 then
        J.Shift(TJitShift(Shift), jw32, jrT2, Amount);
    end
    else if (Amount <> 0) or (Kind in [3, 5, 6, 14]) then
    begin
      J.Move(jw32, JT1, Right);
      if Amount <> 0 then
        J.Shift(TJitShift(Shift), jw32, jrT1, Amount);
      Value := JT1;
    end;
    {$ELSE}
    var Value := JT1;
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
    {$ENDIF}
    case Kind of
      0, 8:
        J.Alu(jaAnd, jw32, JT2, Value);
      1, 9:
        J.Alu(jaXor, jw32, JT2, Value);
      2, 10:
        J.Alu(jaSub, jw32, JT2, Value);
      {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
      3:
        begin
          J.Alu(jaSub, jw32, JT1, JT2);
          J.Move(jw32, JT2, JT1);
          Kind := 2;
        end;
      5, 6:
        begin
          J.EmitX64Bytes([$0F, $BA, $61, $40, $1D]); // bt [rcx+64],29
          if Kind = 5 then
          begin
            J.EmitX64Bytes([$45, $11, $CA]); // adc r10d,r9d
            Kind := 4;
          end
          else
          begin
            J.EmitX64Bytes([$F5, $45, $19, $CA]); // cmc; sbb r10d,r9d
            Kind := 2;
          end;
        end;
      {$ENDIF}
      4, 11:
        J.Alu(jaAdd, jw32, JT2, Value);
      12:
        J.Alu(jaOr, jw32, JT2, Value);
      14:
        begin
          J.Alu(jaXor, jw32, JT1, JImm(-1));
          J.Alu(jaAnd, jw32, JT2, JT1);
        end;
      15:
        J.Alu(jaXor, jw32, JT2, JImm(-1));
    end;
    CachedSlot := -1;
    if not (Kind in [8..11]) then
    begin
      J.Move(jw32, RegisterSlot(Dest), JT2);
      CachedSlot := Dest * SizeOf(Cardinal);
    end;
    if Flags and ThumbFlagsNeeded(12 + 3 * Ord(Kind in [2, 4, 10, 11])) then
      SetFlags(Kind);
  end;

  {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  function HalfProduct(Dest, Acc: Integer): Boolean;
  begin
    Result := False;
    var Kind := (Op shr 21) and 3;
    var M := Integer(Op and 15);
    var S := Integer(Op shr 8 and 15);
    if (Dest = 15) or (M = 15) or (S = 15) or (Acc = 15) or ((Kind = 2) and (Dest = Acc)) then
      Exit;
    J.LoadSigned16(jrT1, JMem(jrSelf, S * 4 + Integer(Op shr 5 and 2)));
    if Kind = 1 then
    begin
      J.Move(jw32, JT2, RegisterSlot(M));
      J.SignExtend(jw32, jrT2);
      J.SignExtend(jw32, jrT1);
      J.Multiply64(jrT2, jrT1);
      J.Shift(jsSar, jw64, jrT2, 16);
    end
    else
    begin
      J.LoadSigned16(jrT2, JMem(jrSelf, M * 4 + Integer(Op shr 4 and 2)));
      J.Multiply32(jrT2, jrT1);
    end;
    if Kind = 2 then
    begin
      J.SignExtend(jw32, jrT2);
      J.Move(jw32, JT0, RegisterSlot(Dest));
      J.Shift(jsShl, jw64, jrT0, 32);
      J.Move(jw32, JT1, RegisterSlot(Acc));
      J.Alu(jaOr, jw64, JT0, JT1);
      J.Alu(jaAdd, jw64, JT2, JT0);
      J.Move(jw32, RegisterSlot(Acc), JT2);
      J.Shift(jsShr, jw64, jrT2, 32);
    end
    else if (Kind = 0) or ((Kind = 1) and (Op and $20 = 0)) then
    begin
      // SMLAxy/SMLAWy set the sticky Q bit on signed overflow.
      J.Alu(jaAdd, jw32, JT2, RegisterSlot(Acc));
      J.EmitX64Bytes([$0F, $90, $C0]); // seto al
      J.Alu(jaAnd, jw32, JT0, JImm(1));
      J.Shift(jsShl, jw32, jrT0, 27);
      J.Alu(jaOr, jw32, Status, JT0);
    end;
    J.Move(jw32, RegisterSlot(Dest), JT2);
    CachedSlot := Dest * SizeOf(Cardinal);
    Result := True;
  end;

  procedure FinishProduct(Extra: Integer; SignedProduct: Boolean);
  begin
    // Booth timing is based on the original multiplier's significant bytes.
    J.Move(jw32, JT0, JT3);
    if SignedProduct then
    begin
      J.Shift(jsSar, jw32, jrT0, 31);
      J.Alu(jaXor, jw32, JT0, JT3);
    end;
    J.Alu(jaOr, jw32, JT0, JImm(1));
    J.EmitX64Bytes([$0F, $BD, $C0]); // bsr eax,eax
    J.Alu(jaAnd, jw32, JT0, JImm(24));
    J.Shift(jsShl, jw32, jrT0, 5);
    J.Alu(jaAdd, jw32, JT0, JImm(InternalCycles or ((Cycles + 2 + Extra) shl 8) or (Count + 1)));
    J.Leave(JT0);
    Inc(Cycles, 4 + Extra);
    VariableTime := True;
    Stop := True;
  end;

  function Multiply(M, S, Dest, Acc: Integer; Flags: Boolean): Boolean;
  begin
    Result := False;
    if (M = 15) or (S = 15) or (Dest = 15) or (Acc = 15) or (Flags and not FARMv5) then
      Exit;
    J.Move(jw32, JT3, RegisterSlot(S));
    J.Move(jw32, JT2, RegisterSlot(M));
    J.Multiply32(jrT2, jrT3);
    if Acc >= 0 then
      J.Alu(jaAdd, jw32, JT2, RegisterSlot(Acc));
    J.Move(jw32, RegisterSlot(Dest), JT2);
    if Flags then
      SetFlags(13);
    FinishProduct(Ord(Acc >= 0), True);
    Result := True;
  end;

  function LongMultiply(Lo, Hi: Integer): Boolean;
  begin
    Result := False;
    var M := Integer(Op and 15);
    var S := Integer(Op shr 8 and 15);
    if (M = 15) or (S = 15) or (Lo = 15) or (Hi = 15) or (Lo = Hi) or (Op and $100000 <> 0) then
      Exit;
    var SignedProduct := Op and $400000 <> 0;
    var Accumulate := Op and $200000 <> 0;
    J.Move(jw32, JT3, RegisterSlot(S));
    J.Move(jw32, JT2, RegisterSlot(M));
    if SignedProduct then
    begin
      J.SignExtend(jw32, jrT3);
      J.SignExtend(jw32, jrT2);
    end;
    J.Multiply64(jrT2, jrT3);
    if Accumulate then
    begin
      J.Move(jw32, JT1, RegisterSlot(Hi));
      J.Shift(jsShl, jw64, jrT1, 32);
      J.Move(jw32, JT0, RegisterSlot(Lo));
      J.Alu(jaOr, jw64, JT1, JT0);
      J.Alu(jaAdd, jw64, JT2, JT1);
    end;
    J.Move(jw32, RegisterSlot(Lo), JT2);
    J.Shift(jsShr, jw64, jrT2, 32);
    J.Move(jw32, RegisterSlot(Hi), JT2);
    FinishProduct(1 + Ord(Accumulate), SignedProduct);
    Result := True;
  end;

  function ShiftByRegister(Dest, Value, Amount, Kind: Integer; Flags: Boolean): Boolean;
  begin
    Result := False;
    if (Dest = 15) or (Value = 15) or (Amount = 15) or (Kind > 2) then
      Exit;
    var Slow := J.NewLabel;
    J.Move(jw8, JT1, RegisterSlot(Amount));
    // The host masks the count to five bits. ARM defines distinct results
    // for a shift of 32 or more, so leave those cases to the interpreter.
    J.Branch(jcAbove, jw32, JT1, JImm(31), Slow);
    J.Move(jw32, JT2, RegisterSlot(Value));
    if Flags then
      J.EmitX64Bytes([$0F, $BA, $61, $40, $1D]); // carry survives a zero shift
    J.EmitX64Bytes([$49, $89, $C8, $44, $89, $C9]); // mov r8,rcx; mov ecx,r9d
    J.EmitX64Bytes([$41, $D3, Byte($E2 + Kind * 8 + Ord(Kind = 2) * 8)]);
    J.EmitX64Bytes([$4C, $89, $C1]); // mov rcx,r8
    J.Move(jw32, RegisterSlot(Dest), JT2);
    if Flags then
    begin
      J.EmitX64Bytes([$0F, $92, $C0]); // setc al
      J.Alu(jaAnd, jw32, JT0, JImm(1));
      J.Shift(jsShl, jw32, jrT0, 29);
      J.Alu(jaAnd, jw32, Status, JImm(-536870913));
      J.Alu(jaOr, jw32, Status, JT0);
      SetFlags(13);
    end;
    J.Leave(JImm(InternalCycles or ((Cycles + 2) shl 8) or (Count + 1)));
    J.Bind(Slow);
    ExitBlock(Last);
    Inc(Cycles);
    VariableTime := True;
    Stop := True;
    Result := True;
  end;
  {$ENDIF}

  procedure SkipUnless(Condition: Integer; Skip: TJitLabel);
  begin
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
  end;

  function Branch(Target: Cardinal; Condition: Integer; Link: Boolean; Exchange: Boolean = False): Boolean;
  begin
    Result := False;
    if (Condition > 14) or (((Target shr 12 <> PC shr 12) or (Target and $FFF > MaxPageOffset) or Exchange) and
      ((Target < $02000000) or (Target > RAMEnd))) then
      Exit;
    var Skip := J.NewLabel;
    SkipUnless(Condition, Skip);
    if Link then
      if Step = 2 then
        J.Move(jw32, RegisterSlot(14), JImm(PC + 3))
      else
        J.Move(jw32, RegisterSlot(14), JImm(PC + 4));
    if Exchange then
      J.Alu(jaXor, jw32, Status, JImm($20));
    var ExitCode := Cardinal(((Cycles + 3) shl 8) or TakenBranch or (Count + 1));
    if not Exchange and (Target shr 12 = PC shr 12) and (Target and $FFF <= MaxPageOffset) then
      // Same-page branches return the offset in the unused upper 12 bits.
      // The dispatcher keeps the guest PC live until the chain ends.
      ExitCode := ExitCode or (Target shl 20)
    else
    begin
      J.Move(jw32, RegisterSlot(15), JImm(Target));
      ExitCode := ExitCode or RefillBranch;
    end;
    J.Leave(JImm(ExitCode));
    J.Bind(Skip);
    // Keep a conditional fall-through in the same translation. The taken
    // exit has its own PC and timing, including the two refill fetches.
    TakenLimit := Cycles + 3;
    Stop := Condition = 14;
    Result := True;
  end;

  procedure CheckTarget(Slow: TJitLabel);
  begin
    // Keep indirect jumps to devices and unmapped pages in the interpreter.
    J.Branch(jcBelow, jw32, JT3, JImm($02000000), Slow);
    J.Branch(jcAbove, jw32, JT3, JImm(RAMEnd), Slow);
  end;

  procedure Exchange(Extra: Integer);
  begin
    J.Move(jw32, RegisterSlot(15), JT3);
    J.Leave(JImm(((Cycles + Extra + 3) shl 8) or ExchangeBranch or (Count + 1)));
    Stop := True;
  end;

  function JumpRegister(Index: Integer; Link: Boolean): Boolean;
  begin
    Result := False;
    if (Index = 15) or (Link and not FARMv5) then
      Exit;
    var Slow := J.NewLabel;
    J.Move(jw32, JT3, RegisterSlot(Index));
    CheckTarget(Slow);
    if Link then
      J.Move(jw32, RegisterSlot(14), JImm(PC + Cardinal(Step + Ord(Step = 2))));
    Exchange(0);
    J.Bind(Slow);
    ExitBlock(Last);
    Result := True;
  end;

  procedure Transfer(const Base: TJitOp; Offset, Dest: Integer; Load, ByteAccess: Boolean;
    Writeback: Integer = 0; Index: Integer = -1; List: Cardinal = 0; Half: Boolean = False; SignedLoad: Boolean = False;
    IndexShift: Integer = 0);
  begin
    var Slow := J.NewLabel;
    var Done := J.NewLabel;
    CachedSlot := -1;
    var PortExit := FGeometryPorts and not Load and not ByteAccess and not Half and (List = 0) and (Writeback = 0);
    var Device := Slow;
    if PortExit then
      Device := J.NewLabel;
    J.Move(jw32, JT0, Base);
    if Offset <> 0 then
      J.Alu(jaAdd, jw32, JT0, JImm(Offset));
    if IndexShift <> 0 then
    begin
      J.Move(jw32, JT1, RegisterSlot(Index));
      J.Shift(jsShl, jw32, jrT1, IndexShift);
      J.Alu(jaAdd, jw32, JT0, JT1);
    end
    else if Index >= 0 then
      J.Alu(jaAdd, jw32, JT0, RegisterSlot(Index));
    J.Branch(jcAboveEq, jw32, JT0, JImm($04000000), Device);
    if Half then
      J.BranchTest(jcNe, jw32, JT0, JImm(1), Slow)
    else if not ByteAccess then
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
      if List and $8000 <> 0 then
      begin
        J.Move(jw32, JT3, JMem(jrT1, Writeback - 4));
        CheckTarget(Slow);
      end;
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
      if SignedLoad and ByteAccess then
      begin
        J.Move(jw8, JT2, JMem(jrT1, 0));
        J.SignExtend(jw8, jrT2);
      end
      else if SignedLoad then
        J.LoadSigned16(jrT2, JMem(jrT1, 0))
      else if Half then
        J.LoadLow16(jrT2, JMem(jrT1, 0))
      else
        J.Move(Width, JT2, JMem(jrT1, 0));
      J.Move(jw32, RegisterSlot(Dest), JT2);
      CachedSlot := Dest * SizeOf(Cardinal);
    end
    else
    begin
      J.Move(jw32, JT2, RegisterSlot(Dest));
      if Half then
        J.StoreNative16(JMem(jrT1, 0), jrT2)
      else
        J.Move(Width, JMem(jrT1, 0), JT2);
    end;
    if Writeback <> 0 then
      J.Alu(jaAdd, jw32, Base, JImm(Writeback));
    if List and $8000 <> 0 then
      Exchange(Writeback div 4 + 1);
    {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    // Keep mapped RAM accesses contiguous. The slow paths are emitted after
    // the returning instruction and retain their original retirement point.
    Exits[ExitCount].Slow := Slow;
    Exits[ExitCount].Device := Device;
    Exits[ExitCount].Done := Done;
    Exits[ExitCount].Value := (Cycles shl 8) or Last or Count;
    Exits[ExitCount].Dest := Dest;
    Inc(ExitCount);
    {$ELSE}
    if List and $8000 = 0 then
      J.Jump(Done);
    if PortExit then
    begin
      // Geometry consumes the words in issue order before the next bus
      // edge. A device read always exits before it can observe this queue.
      J.Bind(Device);
      J.Branch(jcBelow, jw32, JT0, JImm($04000400), Slow);
      J.Branch(jcAbove, jw32, JT0, JImm($040005CB), Slow);
      J.Alu(jaAnd, jw32, JT0, JImm(-4));
      J.Move(jw32, JMem(jrCtx, 2 * SizeOf(Pointer)), JT0);
      J.Move(jw32, JT2, RegisterSlot(Dest));
      J.Move(jw32, JMem(jrCtx, 2 * SizeOf(Pointer) + 4), JT2);
      J.Leave(JImm(((Cycles + 2) shl 8) or PortWrite or (Count + 1)));
    end;
    J.Bind(Slow);
    ExitBlock(Last);
    {$ENDIF}
    J.Bind(Done);
    if List <> 0 then
      Inc(Cycles, Abs(Writeback) div 4 + Ord(Load))
    else
      Inc(Cycles, 1 + Ord(Load));
  end;

  function Multiple(Base: Integer; List: Cardinal; Load, Descending: Boolean): Boolean;
  begin
    Result := False;
    if (List = 0) or (Base = 15) or (List and (Cardinal(1) shl Base) <> 0) then
      Exit;
    if (List and $8000 <> 0) and (not FARMv5 or not Load or Descending) then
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
    if FARMv5 and (Op and $FE000000 = $FA000000) then
    begin
      var Offset := Integer((Op and $FFFFFF) xor $800000) - $800000;
      Exit(Branch(PC + 8 + Cardinal(Offset * 4) + ((Op shr 23) and 2), 14, True, True));
    end;
    if (Op and $0E000000 = $0A000000) and (Condition <> 15) then
    begin
      var Displacement := Integer(Op and $FFFFFF);
      if Displacement >= $800000 then
        Dec(Displacement, $1000000);
      Exit(Branch(ARMAdd(PC, Cardinal(8 + Displacement * 4)), Condition, Op and $1000000 <> 0));
    end;
    if Condition <> 14 then
      Exit;
    if (Op and $0FFFFFD0 = $012FFF10) and (FARMv5 or (Op and $20 = 0)) then
      Exit(JumpRegister(Op and 15, Op and $20 <> 0));
    var BaseReg := Integer(Op shr 16 and 15);
    var Left := Operand(BaseReg);
    var Dest := Integer(Op shr 12 and 15);
    var Load := Op and $100000 <> 0;
    {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    if FARMv5 and (Op and $0F900090 = $01000080) then
      Exit(HalfProduct(BaseReg, Dest));
    if Op and $0FE00090 = $01A00010 then
      Exit(ShiftByRegister(Dest, Op and 15, Op shr 8 and 15, Op shr 5 and 3, Load));
    // Cache maintenance records the value of CP15 c7. Keep WFI and all
    // mapping changes on the ordinary coprocessor path.
    if FARMv5 and (FContext.CacheRegs <> nil) and (Op and $0FFF0F10 = $0E070F10) and
      (Op and $EF <> $80) and (Dest <> 15) then
    begin
      J.Move(jw64, JT0, JMem(jrCtx, SizeOf(TContext) - SizeOf(Pointer)));
      J.Move(jw32, JT1, RegisterSlot(Dest));
      J.Move(jw32, JMem(jrT0, Integer((Op shr 5) and 7) * 4), JT1);
      Exit(True);
    end;
    if FARMv5 and (Op and $0FFFFFF0 = $0121F000) and (Op and 15 <> 15) then
    begin
      // Only the interrupt mask may change. The scheduler has excluded
      // pending interrupts, and CPU mode changes require register banking.
      var Slow := J.NewLabel;
      var Done := J.NewLabel;
      J.Move(jw32, JT0, Status);
      J.BranchTest(jcNe, jw32, JT0, JImm($07FFFF00), Slow);
      J.Move(jw32, JT1, JT0);
      J.Alu(jaAnd, jw32, JT1, JImm(31));
      J.Branch(jcEq, jw32, JT1, JImm($10), Slow);
      J.Alu(jaXor, jw32, JT0, RegisterSlot(Op and 15));
      J.BranchTest(jcNe, jw32, JT0, JImm($3F), Slow);
      J.Alu(jaAnd, jw32, JT0, JImm($C0));
      J.Alu(jaXor, jw32, Status, JT0);
      J.Jump(Done);
      J.Bind(Slow);
      ExitBlock(Last);
      J.Bind(Done);
      Exit(True);
    end;
    if Op and $0F8000F0 = $00800090 then
      Exit(LongMultiply(Dest, BaseReg));
    if Op and $0FC000F0 = $00000090 then
    begin
      if Op and $200000 = 0 then
        Dest := -1;
      Exit(Multiply(Op and 15, Op shr 8 and 15, BaseReg, Dest, Load));
    end;
    {$ENDIF}
    if Op and $0FE00000 = $08A00000 then
      Exit(Multiple(BaseReg, Op and $FFFF, Load, False));
    if Op and $0FE00000 = $09200000 then
      Exit(Multiple(BaseReg, Op and $FFFF, Load, True));
    if Dest = 15 then
      Exit;
    {$IFDEF CPUX64}
    if (Op and $0F200090 = $01000090) and ((Op and $60 = $20) or (Load and (Op and $40 <> 0))) then
    begin
      var Offset := 0;
      var Index := -1;
      if Op and $400000 <> 0 then
      begin
        Offset := Integer((Op shr 4 and $F0) or (Op and 15));
        if Op and $800000 = 0 then
          Offset := -Offset;
      end
      else
      begin
        if (Op and $800F00 <> $800000) or (Op and 15 = 15) then
          Exit;
        Index := Op and 15;
      end;
      var SignedByte := Op and $60 = $40;
      Transfer(Left, Offset, Dest, Load, SignedByte, 0, Index, 0, not SignedByte, Op and $40 <> 0);
      Exit(True);
    end;
    {$ENDIF}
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
    if (Op and $0FA00070 = $07800000) and (Op and 15 <> 15) then
    begin
      Transfer(Left, 0, Dest, Load, Op and $400000 <> 0, 0, Op and 15, 0, False, False, Op shr 7 and 31);
      Exit(True);
    end;
    if Op and $0FFF0FFF = $010F0000 then
    begin
      J.Move(jw32, JT2, Status);
      J.Move(jw32, RegisterSlot(Dest), JT2);
      CachedSlot := Dest * SizeOf(Cardinal);
      Exit(True);
    end;
    if Op and $0C000000 <> 0 then
      Exit;
    var Kind := Integer(Op shr 21 and 15);
    var Flags := Op and $100000 <> 0;
    {$IF NOT (DEFINED(MSWINDOWS) AND DEFINED(CPUX64))}
    if Kind in [3, 5, 6] then
      Exit;
    {$ENDIF}
    if (Kind = 7) or ((Kind in [8..11]) and not Flags) then
      Exit;
    var LogicalFlags := Flags and not (Kind in [2..6, 10, 11]);
    if Op and $02000000 <> 0 then
    begin
      var Rotate := Integer(Op shr 8 and 15) * 2;
      var Immediate := ARMRotateRight(Op and 255, Rotate);
      if LogicalFlags and (Rotate <> 0) then
        if Immediate and $80000000 <> 0 then
          J.Alu(jaOr, jw32, Status, JImm($20000000))
        else
          J.Alu(jaAnd, jw32, Status, JImm(-536870913));
      ALU(Kind, Dest, Left, JImm(Integer(Immediate)), Flags, 0, 0);
    end
    else
    begin
      var Shift := Integer(Op shr 5 and 3);
      var Amount := Integer(Op shr 7 and 31);
      if (Op and $10 <> 0) or (Shift = 3) or ((Shift <> 0) and (Amount = 0)) or
        (LogicalFlags and (Amount <> 0) and (Op and 15 = 15)) then
        Exit;
      if LogicalFlags and (Amount <> 0) then
      begin
        // The shifter supplies C before the destination overwrites Rm.
        J.Move(jw32, JT3, RegisterSlot(Op and 15));
        if Shift = 0 then
          J.Shift(jsShr, jw32, jrT3, 32 - Amount)
        else if Amount > 1 then
          J.Shift(jsShr, jw32, jrT3, Amount - 1);
        J.Alu(jaAnd, jw32, JT3, JImm(1));
        J.Shift(jsShl, jw32, jrT3, 29);
        J.Alu(jaAnd, jw32, Status, JImm(-536870913));
        J.Alu(jaOr, jw32, Status, JT3);
      end;
      ALU(Kind, Dest, Left, Operand(Op and 15), Flags, Shift, Amount);
    end;
    Result := True;
  end;

  function PredicatedARM: Boolean;
  begin
    var Condition := Op shr 28;
    if (Condition >= 14) or (Op and $0E000000 = $0A000000) then
      Exit(ARM);
    var Skip := J.NewLabel;
    SkipUnless(Condition, Skip);
    Op := (Op and $0FFFFFFF) or $E0000000;
    var Before := Cycles;
    Result := ARM;
    CachedSlot := -1;
    if Result and (Stop or (Cycles <> Before)) then
    begin
      // Failed predicates cost one fetch even on loads, POP and BX. Keep
      // the straight-line path at its original fixed cycle count.
      var Next := J.NewLabel;
      J.Jump(Next);
      J.Bind(Skip);
      J.Leave(JImm(((Before + 1) shl 8) or (Count + 1)));
      J.Bind(Next);
    end
    else
      J.Bind(Skip);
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
          if (Amount <> 0) and ThumbFlagsNeeded(2) then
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
          {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
          if Kind in [2..4] then
            Exit(ShiftByRegister(Dest, Dest, SourceReg, Kind - 2, True));
          if Kind = 13 then
            Exit(Multiply(SourceReg, Dest, Dest, -1, True));
          if Kind in [5, 6] then
          begin
            ALU(Kind, Dest, RegisterSlot(Dest), RegisterSlot(SourceReg), True, 0, 0);
            Exit(True);
          end;
          {$ENDIF}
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
      $47:
        Exit(JumpRegister(Op shr 3 and 15, Op and $80 <> 0));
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
      {$IFDEF CPUX64}
      $56, $57:
        Transfer(RegisterSlot(SourceReg), 0, Dest, True, True, 0, Op shr 6 and 7, 0, False, True);
      $52, $53, $5A, $5B, $5E, $5F:
        Transfer(RegisterSlot(SourceReg), 0, Dest, Op and $800 <> 0, False, 0, Op shr 6 and 7, 0, True, Op and $400 <> 0);
      $80..$8F:
        Transfer(RegisterSlot(SourceReg), Integer(Op shr 6 and 31) * 2, Dest, Op and $800 <> 0, False, 0, -1, 0, True);
      {$ENDIF}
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
      $BD:
        Exit(Multiple(13, (Op and 255) or $8000, True, False));
      $C0..$CF:
        Exit(Multiple(HighReg, Op and 255, Op and $800 <> 0, False));
      $D0..$DD:
        Exit(Branch(ARMAdd(PC, Cardinal(4 + 2 * ShortInt(Op))), Op shr 8 and 15, False));
      $E0..$E7:
        Exit(Branch(ARMAdd(PC, Cardinal(4 + 2 * (Integer((Op and $7FF) xor $400) - $400))), 14, False));
      $F0..$F7:
        begin
          CachedSlot := -1;
          var Offset := Integer((Op and $7FF) xor $400) - $400;
          J.Move(jw32, RegisterSlot(14), JImm(PC + 4 + Cardinal(Offset * 4096)));
        end;
      $E8..$EF, $F8..$FF:
        begin
          // A paired BL/BLX has a constant destination. The first half may
          // also run alone when the scheduler stops between the halfwords.
          if Count = 0 then
          begin
            // A timer can split the pair. LR then contains the high part.
            if (Op and $1000 = 0) and not FARMv5 then
              Exit(False);
            var Slow := J.NewLabel;
            J.Move(jw32, JT3, RegisterSlot(14));
            J.Alu(jaAdd, jw32, JT3, JImm((Op and $7FF) * 2));
            CheckTarget(Slow);
            if Op and $1000 = 0 then
              J.Alu(jaAnd, jw32, JT3, JImm(-4))
            else
              J.Alu(jaOr, jw32, JT3, JImm(1));
            J.Move(jw32, RegisterSlot(14), JImm(PC + 3));
            Exchange(0);
            J.Bind(Slow);
            ExitBlock(Last);
            Exit(True);
          end;
          var HighPart := PWord(Source + (Count - 1) * 2)^;
          if HighPart and $F800 <> $F000 then
            Exit(False);
          var Offset := Integer((HighPart and $7FF) xor $400) - $400;
          var Target := PC + 2 + Cardinal(Offset * 4096) + (Op and $7FF) * 2;
          if Op and $1000 = 0 then
            Exit(FARMv5 and Branch(Target and $FFFFFFFC, 14, True, True));
          Exit(Branch(Target, 14, True));
        end;
    else
      Exit(False);
    end;
    Result := True;
  end;

  procedure EmitSequence(Limit: Integer);
  begin
    J.Enter;
    {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    ExitCount := 0;
    {$ENDIF}
    OpLimit := Limit;
    PC := Block.PC;
    Count := 0;
    CachedSlot := -1;
    Cycles := 0;
    Stop := False;
    VariableTime := False;
    TakenLimit := 0;
    Last := 0;
    while (Count < Limit) and not Stop and ((PC and $FFF) + Cardinal(Step) <= MaxPageOffset) do
    begin
      var Before := Cycles;
      if Step = 4 then
      begin
        Op := PCardinal(Source + Count * Step)^;
        // Let the scheduler see the loop header even when a preceding block
        // branches directly into it. Otherwise each device store exits alone.
        if FARMv5 and (Op and $FFFEFFFF = $E150000C) and (PC and $FFF <= $FE0) and
          (PCardinal(Source + Count * Step + 4)^ = $BA000000) and
          (((PCardinal(Source + Count * Step + 12)^ = $E8B00004) and
          (PCardinal(Source + Count * Step + 28)^ = $BAFFFFF7)) or
          ((PCardinal(Source + Count * Step + 12)^ = $E8A10001) and
          (PCardinal(Source + Count * Step + 16)^ = $BAFFFFFA))) then
          Break;
        if not PredicatedARM then
          Break;
      end
      else
      begin
        Op := PWord(Source + Count * Step)^;
        if not Thumb then
          Break;
      end;
      Last := 0;
      if Limit = MaxOps then
      begin
        Block.StartLimit := Before + 1;
        Boundaries := Boundaries or (1 shl Before);
      end;
      if Before <> Cycles then
        Last := DataAccess;
      Inc(Cycles);
      Inc(Count);
      Inc(PC, Step);
      if not Stop and (Cycles <= 3) and (TakenLimit <= 3) then
        ShortCount := Count;
      if Cycles >= MaxOps then
        Break;
    end;
    if Count <> 0 then
      ExitBlock(Last);
    {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    for var I := 0 to ExitCount - 1 do
    begin
      if Exits[I].Device <> Exits[I].Slow then
      begin
        var Slow := Exits[I].Slow;
        J.Bind(Exits[I].Device);
        J.Branch(jcBelow, jw32, JT0, JImm($04000400), Slow);
        J.Branch(jcAbove, jw32, JT0, JImm($040005CB), Slow);
        J.Alu(jaAnd, jw32, JT0, JImm(-4));
        J.Move(jw32, JT1, JMem(jrCtx, 24));
        J.Branch(jcAboveEq, jw32, JT1, JImm(GeometryCapacity), Slow);
        J.Move(jw32, JT2, RegisterSlot(Exits[I].Dest));
        J.EmitX64Bytes([$42, $89, $44, $CA, $20]); // mov [rdx+r9*8+32],eax
        J.EmitX64Bytes([$46, $89, $54, $CA, $24]); // mov [rdx+r9*8+36],r10d
        J.Alu(jaAdd, jw32, JMem(jrCtx, 24), JImm(1));
        J.Jump(Exits[I].Done);
      end;
      J.Bind(Exits[I].Slow);
      J.Leave(JImm(Exits[I].Value));
    end;
    {$ENDIF}
  end;

begin
  J := FCode;
  J.ForgetLabels;
  var Entry := J.Here;
  Status := RegisterSlot(16);
  Step := Block.Size;
  RAMEnd := $02FFFFF8;
  if not FARMv5 then
    RAMEnd := $03FFFFF8;
  ShortCount := 0;
  Boundaries := 0;
  EmitSequence(MaxOps);
  Block.Cycles := Max(TakenLimit, Cycles + 2 * Ord(Stop and not VariableTime));
  if Count > 0 then
  begin
    Block.SourceBytes := Count * Step;
    if Block.SourceBytes <= SizeOf(Block.Source) then
      Move(Source^, Block.Source[0], Max(8, Integer(Block.SourceBytes)))
    else
    begin
      {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
      // Only long ARM sequences exceed the inline guard. Keep those words
      // after the return in the same arena, with the same invalidation scope.
      PPointer(@Block.Source[0])^ := J.Here;
      for var I := 0 to Count - 1 do
        J.EmitX64DWord(PCardinal(Source + I * 4)^);
      {$ELSE}
      var Index := (NativeUInt(@Block) - NativeUInt(FBlocks)) div SizeOf(TBlock);
      Move(Source^, FLong[Index, 0], Block.SourceBytes);
      {$ENDIF}
    end;
    {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    // Compile a separate prefix. The full block may omit flags that are
    // overwritten later, but an interrupt at the prefix exit must see them.
    Block.PrefixOffset := 0;
    Block.Recheck := 0;
    Block.TailOffset := Max(0, Integer(Block.SourceBytes) - 8);
    Block.Boundaries := Boundaries;
    if (ShortCount >= 1) and (ShortCount < Count) then
    begin
      J.ForgetLabels;
      var Distance := NativeUInt(J.Here) - NativeUInt(Entry);
      if Distance <= High(Word) then
        Block.PrefixOffset := Word(Distance);
      EmitSequence(ShortCount);
    end;
    {$ENDIF}
    J.Flush;
    Block.Entry := Entry;
    Inc(FCompiled);
  end
  else
  begin
    Block.Heat := HotCount;
    FDelay[(Block.PC shr 1) and High(FDelay)] := 128;
  end;
end;

function TNDSJit.Ready(PC: Cardinal): Boolean;
begin
  // A collision only delays compilation. Never execute without a code guard.
  var Index := (PC shr 1) and High(FDelay);
  Result := FDelay[Index] = 0;
  if not Result then
    Dec(FDelay[Index]);
end;

function TNDSJit.CodeMatches(Block: PBlock; Code: PByte): Boolean;
begin
  var Bytes := Integer(Block.SourceBytes);
  if Bytes = 2 then
    Exit(PWord(Code)^ = Word(Block.Source[0]));
  if Bytes <= 8 then
    Exit((PCardinal(Code)^ = Block.Source[0]) and
      (PCardinal(Code + Bytes - 4)^ = PCardinal(PByte(@Block.Source[0]) + Bytes - 4)^));
  {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  var Stored := PByte(@Block.Source[0]);
  if Bytes > SizeOf(Block.Source) then
    Stored := PPointer(Stored)^;
  {$ELSE}
  var Index := (NativeUInt(Block) - NativeUInt(FBlocks)) div SizeOf(TBlock);
  var Stored := PByte(@FLong[Index, 0]);
  {$ENDIF}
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
    var Bucket: PBucket := @FBuckets[Key and High(FBuckets)];
    Block := nil;
    for var I := 0 to High(Bucket.Ways) do
      if (Bucket.Ways[I] <> nil) and (Bucket.Ways[I].PC = PC) and (Bucket.Ways[I].Size = Size) then
      begin
        Block := Bucket.Ways[I];
        Break;
      end;
    if Block = nil then
    begin
      var Index := Key and High(FBuckets);
      Block := Bucket.Ways[FNext[Index]];
      // Allocate in execution order instead of scattering consecutive blocks
      // over the entire hash table. A replacement keeps its stable address.
      if Block = nil then
      begin
        Block := @FBlocks^[FUsedBlocks];
        Inc(FUsedBlocks);
        Bucket.Ways[FNext[Index]] := Block;
      end;
      FNext[Index] := (FNext[Index] + 1) mod WaysPerBucket;
      Block.Entry := nil;
      Block.Successor := nil;
      {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
      Block.OtherTag := $FFFF;
      Block.OtherDelta := 0;
      {$ENDIF}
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
    Block.Source[0] := 0;
    Move(Code^, Block.Source[0], Size);
    Compile(Block^, Code);
    if Block.Entry = nil then
      Exit;
  end;
  Result := Block;
end;

class procedure TNDSJit.FinishMultiply(Processor: TARMProcessor; PC: Cardinal; Code: PByte);
begin
  // Internal clocks make the next fetch nonsequential, but the last bus
  // access was still an instruction fetch, unlike a data transfer.
  Processor.FinishTwoStage(PC, Code, False);
  if Processor.CodeAccessFlag <> nil then
    Processor.CodeAccessFlag^ := True;
end;

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
type
  TDispatchBlock = TNDSJit.TBlock;
{$ENDIF}

function TNDSJit.Run(Processor: TARMProcessor; Code: PByte; Budget: Integer; Strict: Boolean): Integer;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
var
  FetchState: Byte;
asm
  .PARAMS 5
  .PUSHNV RBX
  .PUSHNV RSI
  .PUSHNV RDI
  .PUSHNV R12
  .PUSHNV R13
  .PUSHNV R14
  .PUSHNV R15

  // Keep the CPU, current code pointer, PC, budget and elapsed cycles in
  // registers across compact leaf calls. Cold blocks use the normal builder.
  MOV RBX, RCX
  MOV RSI, RDX
  MOV RDI, R8
  MOV R13D, R9D
  XOR R14D, R14D
  MOV R12D, DWORD PTR [RSI].TARMProcessor.R + 60
  MOV EAX, R12D
  AND EAX, $FFF
  CMP EAX, $FF8
  JA @@Done
  MOV RDX, RDI
  SUB RDX, RAX
  MOV QWORD PTR [RBX].TNDSJit.FContext + 8, RDX
  MOV DWORD PTR [RBX].TNDSJit.FContext + 16, 0
  MOV DWORD PTR [RBX].TNDSJit.FContext + 24, 0
  MOV RCX, RSI
  MOV RDX, RDI
  CALL TARMProcessor.MatchesTwoStage
  TEST AL, AL
  JZ @@Done
  MOV EAX, DWORD PTR [RSI].TARMProcessor.PSR
  SHR EAX, 4
  AND EAX, 2
  MOV R11D, 4
  SUB R11D, EAX
  XOR R15D, R15D
@@Lookup:
  MOV R10, R15
  MOV EAX, R12D
  MOV EDX, R12D
  MOV ECX, R12D
  SHR EAX, 1
  SHR EDX, 14
  SHR ECX, 20
  XOR EAX, EDX
  XOR EAX, ECX
  AND EAX, BucketCount * 2 - 1
  MOV R15, QWORD PTR [RBX+RAX*8].TNDSJit.FRecent
  TEST R15, R15
  JZ @@Cold
  CMP DWORD PTR [R15].TDispatchBlock.PC, R12D
  JNE @@Cold
  CMP BYTE PTR [R15].TDispatchBlock.Size, R11B
  JNE @@Cold
  CMP QWORD PTR [R15], 0
  JE @@Cold
  TEST R10, R10
  JZ @@Block
  // A return often alternates between two callers. The table is a fixed
  // arena, so the signed distance to the previous successor fits in 32 bits.
  MOV RDX, [R10+8]
  TEST RDX, RDX
  JZ @@Remember
  MOV AX, WORD PTR [RDX].TDispatchBlock.PC
  MOV WORD PTR [R10].TDispatchBlock.OtherTag, AX
  SUB RDX, R10
  MOV DWORD PTR [R10].TDispatchBlock.OtherDelta, EDX
@@Remember:
  MOV [R10+8], R15
@@Block:
  MOV R10, [R15]
  MOVZX EAX, BYTE PTR [R15].TDispatchBlock.Cycles
  CMP R13D, EAX
  JGE @@Guard
  CMP Strict, 0
  JNE @@Short
  ADD EAX, R14D
  CMP EAX, 16
  JG @@Short
  MOVZX EAX, BYTE PTR [R15].TDispatchBlock.StartLimit
  CMP R13D, EAX
  JGE @@Guard
@@Short:
  CMP R13D, 3
  JL @@Finish
  MOVZX EAX, WORD PTR [R15].TDispatchBlock.PrefixOffset
  TEST EAX, EAX
  JZ @@NoPrefix
  ADD R10, RAX
@@Guard:
  // For short blocks the last eight-byte comparison starts at zero too.
  // Ignore trailing data outside the translated span on a mismatch.
  MOVZX EAX, BYTE PTR [R15].TDispatchBlock.TailOffset
  CMP EAX, 20
  JA @@External
  MOV RDX, [RDI]
  MOV R8, [RDI+RAX]
  XOR RDX, QWORD PTR [R15].TDispatchBlock.Source
  XOR R8, QWORD PTR [R15+RAX].TDispatchBlock.Source
  OR RDX, R8
  JNZ @@Mismatch
  CMP EAX, 8
  JBE @@Invoke
  MOV RDX, [RDI+8]
  MOV R8, [RDI+RAX-8]
  XOR RDX, QWORD PTR [R15].TDispatchBlock.Source + 8
  XOR R8, QWORD PTR [R15+RAX].TDispatchBlock.Source - 8
  OR RDX, R8
  JNZ @@Stale
  JMP @@Invoke
@@Mismatch:
  TEST EAX, EAX
  JNZ @@Stale
  MOVZX EAX, BYTE PTR [R15].TDispatchBlock.SourceBytes
  MOV ECX, 8
  SUB ECX, EAX
  SHL ECX, 3
  SHL RDX, CL
  TEST RDX, RDX
  JNZ @@Stale
  JMP @@Invoke
@@External:
  ADD EAX, 8
  MOV RDX, QWORD PTR [R15].TDispatchBlock.Source
  MOV R8, [RDI+RAX-8]
  CMP R8, [RDX+RAX-8]
  JNE @@Stale
  XOR ECX, ECX
@@Words:
  MOV R8, [RDI+RCX]
  CMP R8, [RDX+RCX]
  JNE @@Stale
  ADD ECX, 8
  SUB EAX, 8
  CMP EAX, 8
  JA @@Words
@@Invoke:
  LEA RCX, [RSI].TARMProcessor.R
  LEA RDX, [RBX].TNDSJit.FContext
  CALL R10
  TEST EAX, EAX
  JZ @@Device
  MOVZX R11D, BYTE PTR [R15].TDispatchBlock.Size
  MOV EDX, EAX
  AND EDX, 15
  TEST R14D, R14D
  JZ @@First
  INC QWORD PTR [RBX].TNDSJit.FChained
@@First:
  ADD QWORD PTR [RBX].TNDSJit.FExecuted, RDX
  MOVZX ECX, AH
  ADD R14D, ECX
  SUB R13D, ECX
  CMP R14D, DWORD PTR [RBX].TNDSJit.FAudioDue
  JGE @@Mixer
@@Retired:
  TEST AL, $60
  JNZ @@Branch
  IMUL EDX, R11D
  ADD R12D, EDX
  ADD RDI, RDX
  TEST EAX, $10000
  JNZ @@Internal
  TEST AL, $80
  SETZ FetchState
@@Next:
  CMP R13D, 2
  JL @@Finish
  CMP WORD PTR [R15].TDispatchBlock.OtherTag, R12W
  JE @@UseOther
  MOV RAX, QWORD PTR [R15].TDispatchBlock.Successor
  TEST RAX, RAX
  JZ @@Lookup
@@CheckPC:
  CMP DWORD PTR [RAX].TDispatchBlock.PC, R12D
  JNE @@Lookup
  CMP BYTE PTR [RAX].TDispatchBlock.Size, R11B
  JNE @@Lookup
  CMP QWORD PTR [RAX], 0
  JE @@Finish
  MOV R15, RAX
  JMP @@Block
@@UseOther:
  // The tag is only a prediction. Recheck the full PC, mode and code.
  MOVSXD RAX, DWORD PTR [R15].TDispatchBlock.OtherDelta
  ADD RAX, R15
  JMP @@CheckPC
@@Mixer:
  // Find the first instruction end on or after the 32-clock sample edge.
  // The actual exit time also covers conditional exits and variable MUL.
  MOV R8D, DWORD PTR [RBX].TNDSJit.FAudioDue
  MOV R9D, R14D
  SUB R9D, R8D
  // A taken branch has no intermediate boundary in the refill, even if
  // the compiler also emitted instructions for its fall-through.
  TEST AL, $40
  JZ @@BeforeExit
  CMP R9D, 3
  JL @@Peer
@@BeforeExit:
  SUB ECX, R9D
  CMP ECX, MaxOps
  JGE @@Peer
  MOVZX R10D, WORD PTR [R15].TDispatchBlock.Boundaries
  SHR R10D, CL
  BSF ECX, R10D
  JZ @@Peer
  CMP ECX, R9D
  CMOVB R9D, ECX
@@Peer:
  MOV ECX, DWORD PTR [RBX].TNDSJit.FPeerPhase
  SUB ECX, R8D
  CMP BYTE PTR [RBX].TNDSJit.FARMv5, 0
  JE @@ARM7Mix
  AND ECX, 31
  CMP ECX, R9D
  CMOVB R9D, ECX
  AND R9D, -2
  LEA R8D, [R8+R9+64]
  MOV DWORD PTR [RBX].TNDSJit.FAudioDue, R8D
  JMP @@Retired
@@ARM7Mix:
  // ARM7 already counts in bus clocks. The halted ARM9 advances by 16.
  AND ECX, 15
  CMP ECX, R9D
  CMOVB R9D, ECX
  LEA R8D, [R8+R9+32]
  MOV DWORD PTR [RBX].TNDSJit.FAudioDue, R8D
  JMP @@Retired
@@Branch:
  TEST AL, $20
  JNZ @@Exchange
  TEST EAX, RefillBranch
  JNZ @@Refill
  SHR EAX, 20
  AND R12D, $FFFFF000
  OR R12D, EAX
  MOV RDI, QWORD PTR [RBX].TNDSJit.FContext + 8
  ADD RDI, RAX
  MOV FetchState, 1
  JMP @@Next
@@Exchange:
  // Decode the new ISA and align the target directly from BX bit zero.
  MOV R12D, DWORD PTR [RSI].TARMProcessor.R + 60
  MOV EAX, DWORD PTR [RSI].TARMProcessor.PSR
  MOV EDX, R12D
  AND EDX, 1
  LEA R11D, [RDX+RDX-4]
  AND EAX, -33
  SHL EDX, 5
  AND R12D, R11D
  OR EAX, EDX
  NEG R11D
  MOV DWORD PTR [RSI].TARMProcessor.PSR, EAX
  JMP @@TargetPage
@@Refill:
  MOV R12D, DWORD PTR [RSI].TARMProcessor.R + 60
  MOV EAX, DWORD PTR [RSI].TARMProcessor.PSR
  SHR EAX, 4
  AND EAX, 2
  MOV R11D, 4
  SUB R11D, EAX
@@TargetPage:
  // BranchCode maps a full 16 KiB fetch page. The translated block still
  // guards its bytes and protects its current 4 KiB page against stores.
  MOV EDX, R12D
  AND EDX, $FFF
  CMP EDX, $FF8
  JA @@MapBranch
  MOV ECX, R12D
  SHR ECX, 14
  SUB ECX, $800
  CMP ECX, $800
  JAE @@MapBranch
  MOV RAX, QWORD PTR [RBX+RCX*8].TNDSJit.FBranchPages
  TEST RAX, RAX
  JZ @@MapBranch
  LEA RDI, [RAX+R12]
  MOV RAX, RDI
  SUB RAX, RDX
  MOV QWORD PTR [RBX].TNDSJit.FContext + 8, RAX
  MOV FetchState, 1
  JMP @@Next
@@MapBranch:
  MOV RCX, RSI
  CALL TARMProcessor.BranchCode
  TEST RAX, RAX
  JZ @@Done
  MOV R12D, DWORD PTR [RSI].TARMProcessor.R + 60
  MOV RDI, RAX
  MOV EDX, R12D
  AND EDX, $FFF
  SUB RAX, RDX
  MOV QWORD PTR [RBX].TNDSJit.FContext + 8, RAX
  MOV ECX, R12D
  SHR ECX, 14
  SUB ECX, $800
  CMP ECX, $800
  JAE @@UncachedBranch
  MOV RAX, RDI
  SUB RAX, R12
  MOV QWORD PTR [RBX+RCX*8].TNDSJit.FBranchPages, RAX
@@UncachedBranch:
  MOV EAX, DWORD PTR [RSI].TARMProcessor.PSR
  SHR EAX, 4
  AND EAX, 2
  MOV R11D, 4
  SUB R11D, EAX
  MOV FetchState, 1
  JMP @@Next
@@Internal:
  MOV FetchState, 2
  JMP @@Next
@@NoPrefix:
  // A replacement may fit even if the old block never fits this slice.
  // Sample only repeated misses at dispatch entry.
  TEST R14D, R14D
  JNZ @@Finish
  DEC BYTE PTR [R15].TDispatchBlock.Recheck
  JNS @@Finish
  MOV BYTE PTR [R15].TDispatchBlock.Recheck, 15
  MOV RCX, RBX
  MOV RDX, R15
  MOV R8, RDI
  CALL TNDSJit.CodeMatches
  TEST AL, AL
  JNZ @@Finish
@@Stale:
  MOV QWORD PTR [R15], 0
  MOV BYTE PTR [R15].TDispatchBlock.Heat, 0
  JMP @@Finish
@@Device:
  CMP DWORD PTR [RBX].TNDSJit.FContext + 24, GeometryCapacity
  JAE @@Finish
  MOV EAX, R12D
  SHR EAX, 1
  AND EAX, $FFFF
  MOV BYTE PTR [RBX+RAX].TNDSJit.FDelay, 64
  JMP @@Finish
@@Cold:
  TEST R14D, R14D
  JNZ @@Finish
  MOV EAX, DWORD PTR [RBX].TNDSJit.FAudioDue
  DEC EAX
  CMP R13D, EAX
  CMOVG R13D, EAX
  MOV RCX, RBX
  MOV RDX, RSI
  MOV R8, RDI
  MOV R9D, R13D
  MOVZX EAX, Strict
  MOV DWORD PTR [RSP+32], EAX
  CALL TNDSJit.RunPortable
  MOV R14D, EAX
  JMP @@Done
@@Finish:
  TEST R14D, R14D
  JZ @@Done
  MOV RCX, RSI
  MOV EDX, R12D
  MOV R8, RDI
  MOVZX R9D, FetchState
  CALL TARMProcessor.FinishMappedTwoStage
@@Done:
  MOV EAX, R14D
end;
{$ELSE}
begin
  Result := RunPortable(Processor, Code, Budget, Strict);
end;
{$ENDIF}

function TNDSJit.RunPortable(Processor: TARMProcessor; Code: PByte; Budget: Integer; Strict: Boolean): Integer;
begin
  Result := 0;
  var PC := Processor.R[15];
  if (FCode = nil) or (PC and $FFF > MaxPageOffset) then
    Exit;
  var Size := 4 - Integer(Processor.PSR shr 4 and 2);
  var Key := (PC shr 1) xor (PC shr 14) xor (PC shr 20);
  var Block := FRecent[Key and High(FRecent)];
  if (Block <> nil) and (Block.PC = PC) and (Block.Size = Size) and (Block.Entry = nil) and
    (Block.Heat >= HotCount) and (Block.Source[0] = Processor.NextOpcode) then
  begin
    FDelay[(PC shr 1) and High(FDelay)] := 128;
    Exit;
  end;
  if (Block = nil) or (Block.PC <> PC) or (Block.Size <> Size) or (Block.Entry = nil) then
    Block := FindBlock(Key, PC, Size, Code);
  if (Block = nil) or (Budget < Block.StartLimit) or not Processor.MatchesTwoStage(Code) then
    Exit;
  FContext.CodePage := Code - (PC and $FFF);
  FContext.Port := 0;
  var Sequential := True;
  while Budget >= Block.StartLimit do
  begin
    // The last instruction, like Step, may finish across a deadline. Keep
    // that tick in a single bus slice so edge-triggered events stay ordered.
    if (Budget < Block.Cycles) and (Strict or (Result + Block.Cycles > 16)) then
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
    begin
      // Recheck periodically: a store to an IO port can later target RAM.
      FDelay[(PC shr 1) and High(FDelay)] := 64;
      Break;
    end;
    if Result > 0 then
      Inc(FChained);
    var Count := Integer(Done and $F);
    var Cycles := Integer(Done shr 8) and $FF;
    if Done and InternalCycles <> 0 then
    begin
      Inc(FExecuted, Count);
      FinishMultiply(Processor, PC + Cardinal(Count * Size), Code + Count * Size);
      Exit(Result + Cycles);
    end;
    if Done and PortWrite <> 0 then
    begin
      Inc(FExecuted, Count);
      Processor.FinishTwoStage(PC + Cardinal(Count * Size), Code + Count * Size, False);
      Exit(Result + Cycles);
    end;
    if Done and ExchangeBranch <> 0 then
    begin
      Inc(FExecuted, Count);
      Processor.PSR := (Processor.PSR and not Cardinal($20)) or ((Processor.R[15] and 1) shl 5);
      Processor.RefillTwoStage;
      Exit(Result + Cycles);
    end;
    if Done and RefillBranch <> 0 then
    begin
      Inc(FExecuted, Count);
      Processor.RefillTwoStage;
      Exit(Result + Cycles);
    end;
    var Next := PC + Cardinal(Count * Size);
    if Done and TakenBranch <> 0 then
      Next := (PC and $FFFFF000) or (Cardinal(Done) shr 20);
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
