unit GC.Gekko;

interface

{$I ..\..\Core.Definitions.Inc}

uses
  System.SysUtils, Core.Snapshots, HW.JIT, GC.Memory.Types, GC.Gekko.CodeCache,
  GC.Gekko.Bus, GC.Gekko.MMU, GC.Gekko.Decoder, GC.Gekko.DCache,
  GC.Gekko.Fastmem;

const
  GameCubeNativeCPUSupported = JitSupported;

type
  EGekkoInstruction = class(Exception);

  EGekkoDataStorage = class(Exception)
  public
    Address, Status: Cardinal;
    constructor Create(EffectiveAddress, FaultStatus: Cardinal);
  end;

  TGekkoBus = GC.Gekko.Bus.TGekkoBus;

  TGekkoRegisters = array[0..31] of Cardinal;

  // True means the timed FIFO consumed the burst without entering
  // the CPU or changing its mappings. It may still signal an interrupt.
  TGekkoTimedGather = function(Clock: UInt64): Boolean of object;

  TGekkoBufferedRead = function(Address: Cardinal): PByte of object;

  TGekkoBufferedWrite = function(Address: Cardinal; Data: PByte): Boolean of object;

  TGekkoRAMOverlap = function(Address, Count: Cardinal): Boolean of object;

  TGekkoLockedCache = array[0..16383] of Byte;

  PGekkoLockedCache = ^TGekkoLockedCache;

  TGekko = class
  private
    const
      WPAR = 921;
      HID0 = 1008;
      HID2 = 920;
      HID2PSE = $20000000;
      HID2LCE = $10000000;
      HID2LSQE = $80000000;
      ProgramIllegal = $00080000;
      ProgramPrivileged = $00040000;
      MMCR0 = 952;
      PMC1 = 953;
      PMC2 = 954;
      MMCR1 = 956;
      PMC3 = 957;
      PMC4 = 958;
      MSRFloatingPoint = $2000;
      MSRFloatingPointExceptions = $0900;
      InstructionCacheEnable = $8000;
      InstructionCacheLock = $2000;
      InstructionCacheInvalidate = $0800;
      DataCacheEnable = $4000;
      DataCacheLock = $1000;
      DataCacheInvalidate = $0400;
      DataCacheFlushAssist = $0040;
      InvalidInstructionTag = GekkoInvalidCacheTag;
      InstructionLineWords = GekkoInstructionLineWords;
      NativeIndirectSlots = 4096;
  private
    type
      TInstructionLine = record
        Tag: Cardinal;
        Words: TGekkoInstructionWords;
      end;

      PInstructionLine = ^TInstructionLine;

      TInstructionSet = array[0..7] of TInstructionLine;

      PInstructionSet = ^TInstructionSet;

      TNativeIndirectLink = record
        PC: Cardinal;
        Bridge: Pointer;
      end;

      TNativeInstructions = array[0..NativeMaxLines * InstructionLineWords - 1] of Cardinal;

      TNativeCacheOperation = (ncoNone, ncoInvalidateInstruction, ncoInvalidateTranslation, ncoWriteHID0, ncoDataCache,
        ncoTrap, ncoString, ncoEstimate, ncoMemory, ncoFloatException, ncoExactFloat, ncoGatherCommit,
        ncoWriteMSR, ncoProgramException, ncoWriteMonitor, ncoCacheMaintenance);
  private
    // Keep the state touched by every linked block close to the CPU base.
    FPC, FLR, FCTR, FCR, FXER, FMSR: Cardinal;
    FTicks, FNativeLinkEpoch: UInt64;
    FNativeCycleBudget, FNativeInstructionBudget: Cardinal;
    FLastInstructionLine: PInstructionLine;
    FNativeExitToken, FNativeRAMSize: Cardinal;
    FBus: TGekkoBus;
    FInterpreterCache: TGekkoCachedInterpreter;
    FRegisters: TGekkoRegisters;
    FFloat: array[0..31, 0..1] of Double;
    FFPSCR: Cardinal;
    FSPR: TGekkoSpecialRegisters;
    FMMU: TGekkoMMU;
    FTimeBaseOffset, FDecrementerDeadline, FRunDeadline: UInt64;
    FDecrementerPending, FPerformancePending: Boolean;
    FReservation: Cardinal;
    FHasReservation: Boolean;
    FExternalInterrupt, FExecutingInstruction: Boolean;
    FInstructionCache: array[0..127] of TInstructionSet;
    FInstructionLRU: array[0..127] of Byte;
    FInstructionSetFull: array[0..127] of Boolean;
    FInstructionGeneration: array[0..127, 0..7] of UInt64;
    FDCache: TGekkoDataCache;
    FNative: TJitAsm;
    FNativeFusedDouble: Boolean;
    FNativeEntry: Pointer;
    FNativeExitCode: Pointer;
    FNativeIndirectLinks: array[0..NativeIndirectSlots - 1] of TNativeIndirectLink;
    FNativeCache: TGekkoCodeCache;
    FInterpretedFallthrough: Cardinal;
    FNativeDirectRAM, FNativeCacheWriteback: Boolean;
    FNativeMappingMode: Cardinal;
    FNativeInterruptPending: Boolean;
    FNativeCacheAddress, FNativeCacheRetired, FNativeCacheBudget: Cardinal;
    FNativeFloatScratch: array[0..1] of Double;
    FNativeFusedAddend: UInt64;
    FNativePairScale: Double;
    FNativePairData: UInt64;
    FNativePairWidth, FNativePairKind: Cardinal;
    FNativeCacheOperand: Cardinal;
    FNativeCacheOperation, FNativeCacheCommand: Byte;
    FFastmem: TGekkoFastmem;
    FNativeRAMBarrier: PGameCubeRAMRange;
    FTimedGather: TGekkoTimedGather;
    FNativeGatherError: TObject;
    FBufferedRead: TGekkoBufferedRead;
    FBufferedWrite: TGekkoBufferedWrite;
    FNativeRAMOverlap: TGekkoRAMOverlap;
    FNativeLockedCache: PGekkoLockedCache;
    FNativeRAMVersions: PUInt64;
    FNativeRAMAccess, FNativeGatherBuffer: PByte;
    FNativeGatherCount: PInteger;
    FNativeGatherCapacity: Cardinal;
    procedure ClearNativeCode;
    procedure EmitNativeBoundLine(Line: PNativeLineDependency; Hashed: Boolean; PC: Cardinal; Miss: TJitLabel = -1; BindingInT6: Boolean = False);
    procedure BindNativeLine(out Line: TNativeLineDependency; CacheSet, Way: Integer; const ITLB: TGekkoITLBAccess);
    function NativeBlockAddressesValid(Block: PNativeBlock): Boolean;
    function RebindNativeBlock(Block: PNativeBlock; Generation: PUInt64; const ITLB: TGekkoITLBAccess): Boolean;
    procedure PatchNativeLink(Source, Target: PNativeBlock);
    function AnalyzeNativeBlock(WordIndex: Integer; var Candidate: TNativeBlock; out Instructions: TNativeInstructions): Integer;
    procedure CompileNativeBlock(WordIndex: Integer; Block: PNativeBlock);
    procedure EmitNativeBlock(WordIndex: Integer; Block: PNativeBlock);
    function RunNativeBlock(Remaining: Integer; Block: PNativeBlock): Integer;
    function RunNativeChain(Remaining: Integer; Block: PNativeBlock): Integer;
    procedure CompleteNativeCacheOperation;
    function FindNativeEntry(out Target: PNativeBlock): Boolean;
    function ResolveNativeSuccessor: PNativeBlock;
    function ExecuteGuestInstruction(Remaining: Integer): Integer;
    function DispatchFetched(CurrentPC, Physical, I: Cardinal; Cacheable: Boolean; Remaining: Integer): Integer;
    procedure ExecuteDecoded(const Instruction: TGekkoDecodedOpcode; CurrentPC: Cardinal);
    procedure InvalidateInstructionCache;
    procedure InvalidateInstructionLine(Address: Cardinal);
    procedure WriteHID0(Value: Cardinal);
    function FetchInstruction(Address: Cardinal): Cardinal; inline;
    function DataAddress(Address: Cardinal; Writing: Boolean; Attributes: PCardinal = nil): Cardinal; inline;
    function DataCacheEnabled: Boolean; inline;
    function CacheRAMOffset(Physical, Count: Cardinal; out Offset: Cardinal): Boolean;
    procedure DataCacheInstruction(Command: TGekkoDataCacheCommand; Address, CurrentPC: Cardinal);
    function ReadPhysicalData(Physical, Count, Attributes: Cardinal): Cardinal;
    procedure WritePhysicalData(Physical, Value, Count, Attributes: Cardinal);
    function ReadData8(Address: Cardinal): Byte; inline;
    function ReadData16(Address: Cardinal): Word; inline;
    procedure WriteData8(Address: Cardinal; Value: Byte); inline;
    procedure WriteData16(Address: Cardinal; Value: Word); inline;
    procedure WriteData32(Address, Value: Cardinal); inline;
    procedure WriteSplitData(Address, Value: Cardinal; Size: Integer);
    procedure RefreshNativeMemoryMapping;
    procedure InvalidateNativeMapping;
    function DirectRAMBlock(Address: Cardinal; BAT: Integer): Boolean; inline;
    function TryNativeInstructionAddress(Address: Cardinal; out Physical: Cardinal; out ITLB: TGekkoITLBAccess): Boolean; inline;
    function FetchCachedInstruction(Address, Tag: Cardinal): Cardinal;
    function InstructionReplacementWay(CacheSet: Integer): Integer; inline;
    function FindInstructionWay(CacheSet: Integer; Tag: Cardinal): Integer; inline;
    function FindCachedInstructionWay(Tag: Cardinal): Integer; inline;
    function PeekCachedInstruction(Address: Cardinal; out Instruction: Cardinal): Boolean;
    function SkipIdleLoop(Instructions: Integer): Integer;
    function ReadQuantizedBits(Address, Kind: Cardinal; Scale: Integer): UInt64;
    procedure WriteQuantized(Address, Kind: Cardinal; Scale: Integer; const Value: Double);
    procedure PairedTransfer(Instruction, CurrentPC: Cardinal);
    procedure UpdateFloatResultClass(Value: Double; MinimumNormal: UInt64); inline;
    procedure CheckEnabledFloatException(CurrentPC: Cardinal);
    procedure UpdateFloatExceptions(Flags, CurrentPC: Cardinal);
    procedure FloatEstimate(Instruction, CurrentPC: Cardinal);
    procedure FloatInstruction(Instruction, CurrentPC: Cardinal);
    procedure ExactFloat(Instruction, CurrentPC: Cardinal);
    function BinaryFloat(Mode: Cardinal; A, B: UInt64; SinglePrecision: Boolean; CurrentPC: Cardinal; out Raises: Cardinal): UInt64;
    function CheckFloatingPoint(CurrentPC: Cardinal): Boolean; inline;
    procedure EnterException(Vector: Cardinal);
    procedure EnterDataStorageException(InstructionPC: Cardinal; Fault: EGekkoDataStorage);
    procedure TrapInstruction(Instruction, CurrentPC: Cardinal);
    procedure StringTransfer(Instruction, CurrentPC: Cardinal);
    function GetRegister(Index: Integer): Cardinal;
    procedure SetRegister(Index: Integer; Value: Cardinal);
    function Base(Reg: Integer): Cardinal;
    procedure Compare(Field: Integer; A, B: Cardinal; Signed: Boolean);
    function BranchCondition(BO, BI: Integer): Boolean;
    function CRBit(Index: Integer): Boolean;
    procedure SetCRBit(Index: Integer; Value: Boolean);
    procedure ExecuteIndexedMemory(Instruction, CurrentPC: Cardinal);
    procedure ExecuteImmediateMemory(Instruction, CurrentPC: Cardinal);
    procedure Extended(Instruction, CurrentPC: Cardinal);
    procedure EnterProgramException(CurrentPC, Cause: Cardinal);
    function MonitorControl: Cardinal; inline;
    function PerformanceMonitoring: Boolean; inline;
    procedure CountPerformanceEvents(Control, Cycles, LoadStores, Floating: Cardinal);
    procedure UpdatePerformanceMonitor(Instruction, Cycles: Cardinal);
    procedure Unsupported(Instruction, CurrentPC: Cardinal);
  public
    procedure SerializeState(State: TStateArchive);
    constructor Create(Bus: TGekkoBus; NativeBlocks: Boolean = False; CachedInterpreter: Boolean = False);
    destructor Destroy; override;
    procedure Reset;
    procedure EnableFloatingPoint;
    procedure EnableDataCache;
    function ReadData32(Address: Cardinal): Cardinal; inline;
    procedure StartFromResetVector;
    procedure InstallDirectBootMappings;
    procedure Step;
    procedure RunBatch(Instructions: Integer);
    function RunUntil(Deadline: UInt64; MaxInstructions: Integer = High(Integer)): Integer;
    procedure LimitRun(Deadline: UInt64); inline;
    procedure SetBufferedRAM(const Reader: TGekkoBufferedRead; const Writer: TGekkoBufferedWrite; Gather: TGekkoTimedGather = nil);
    procedure SetNativeRAMBarrier(Barrier: PGameCubeRAMRange; Overlap: TGekkoRAMOverlap = nil);
    procedure SetNativeLockedCache(Cache: PGekkoLockedCache);
    procedure SetNativeRAMVersions(Versions: PUInt64; AllowCacheWriteback: Boolean = False);
    procedure SetNativeRAMAccess(Access: PByte);
    procedure SetNativeRAMSection(Section: NativeUInt);
    function LockedCacheEnabled: Boolean;
    function TryTranslateData(Address, PhysicalRAMSize: Cardinal; Writing: Boolean; out PhysicalAddress: Cardinal): Boolean;
    property Registers[Index: Integer]: Cardinal read GetRegister write SetRegister;
    property PC: Cardinal read FPC write FPC;
    property LR: Cardinal read FLR write FLR;
    property Ticks: UInt64 read FTicks;
    property ExecutingInstruction: Boolean read FExecutingInstruction;
    property ExternalInterrupt: Boolean read FExternalInterrupt write FExternalInterrupt;
  end;

implementation

uses
  System.Math, GC.Gekko.Fused
  {$IFDEF GC_FASTMEM_ARENA}, GC.Gekko.Fastmem.Arena{$ENDIF};

{$OVERFLOWCHECKS OFF}
{$RANGECHECKS OFF}

const
  CacheBypass = CacheWriteThrough or CacheInhibit;
  XER_SO = $80000000;
  XER_OV = $40000000;
  XER_CA = $20000000;
  SavedMSRMask = $87C0FFFF;
  ExceptionMSRClear = $0004EF32;
  FPSCRResultMask = $1F000;
  FPSCRInvalidMask = $01F80700;
  FPSCRExceptionMask = $1FF80700;
  FPSCRZeroDivide = $04000000;
  FPSCRInexact = $02000000;
  FPSCRInvalidCompare = $00080000;
  FPSCRInvalidAdd = $00800000;
  FPSCRInvalidInfinityDivide = $00400000;
  FPSCRInvalidZeroDivide = $00200000;
  FPSCRInvalidMultiply = $00100000;
  FPSCRInvalidConversion = $00000100;
  FPSCRSignalingNaN = $01000000;
  FPSCRInvalidSquareRoot = $00000200;
  FPSCRInexactAndRounded = $00060000;
  FPSCRInvalidEnable = $80;
  FPSCRZeroDivideEnable = $10;
  SingleMinimumNormal = UInt64($3810000000000000); // 2^-126 in binary64
  DoubleMinimumNormal = UInt64($0010000000000000);

function SignedField(Value: Cardinal; Bits: Integer): Cardinal;
begin
  var Sign := Cardinal(1) shl (Bits - 1);
  Result := ((Value and (Sign * 2 - 1)) xor Sign) - Sign;
end;

function RotateLeft(Value: Cardinal; Count: Integer): Cardinal;
begin
  Count := Count and 31;
  Result := Value shl Count or Value shr ((32 - Count) and 31);
end;

function RotateMask(First, Last: Integer): Cardinal;
begin
  Result := ($FFFFFFFF shr First) and ($FFFFFFFF shl (31 - Last));
  if First > Last then
    Result := ($FFFFFFFF shr First) or ($FFFFFFFF shl (31 - Last));
end;

function SRA(Value: Cardinal; Count: Integer): Cardinal;
begin
  if Count >= 32 then
    Exit(0 - (Value shr 31));
  Result := (Value xor $80000000) shr Count - ($80000000 shr Count);
end;

constructor EGekkoDataStorage.Create(EffectiveAddress, FaultStatus: Cardinal);
begin
  inherited Create('Gekko data storage exception');
  Address := EffectiveAddress;
  Status := FaultStatus;
end;

constructor TGekko.Create(Bus: TGekkoBus; NativeBlocks, CachedInterpreter: Boolean);
begin
  inherited Create;
  FBus := Bus;
  FMMU := TGekkoMMU.Create(Bus, @FMSR, @FSPR);
  FDCache := TGekkoDataCache.Create(Bus);
  if CachedInterpreter then
    FInterpreterCache := TGekkoCachedInterpreter.Create;
  if NativeBlocks then
  begin
    FNativeCache := TGekkoCodeCache.Create;
    FNative := FNativeCache.assembler;
    if FNative <> nil then
    begin
      FFastmem := TGekkoFastmem.Create(FMMU);
      FNativeFusedDouble := FNative.HasFusedDouble;
    end
    else
      FreeAndNil(FNativeCache);
  end;
  Reset;
end;

destructor TGekko.Destroy;
begin
  FInterpreterCache.Free;
  FDCache.Free;
  FMMU.Free;
  FNativeCache.Free;
  FFastmem.Free;
  inherited;
end;

procedure TGekko.Reset;
begin
  FillChar(FRegisters, SizeOf(FRegisters), 0);
  FillChar(FFloat, SizeOf(FFloat), 0);
  FFPSCR := 0;
  FillChar(FSPR, SizeOf(FSPR), 0);
  FMMU.Reset;
  FPC := 0;
  FLR := 0;
  FCTR := 0;
  FCR := 0;
  FXER := 0;
  FMSR := 0;
  FTicks := 0;
  FTimeBaseOffset := 0;
  FDecrementerDeadline := UInt64($100000000) * 12;
  FDecrementerPending := False;
  FPerformancePending := False;
  FHasReservation := False;
  FExternalInterrupt := False;
  FNativeCacheOperation := Ord(ncoNone);
  FDCache.Reset;
  InvalidateNativeMapping;
  InvalidateInstructionCache;
end;

procedure TGekko.StartFromResetVector;
begin
  FMSR := $40;
  FPC := $FFF00100;
end;

procedure TGekko.InstallDirectBootMappings;
begin
  // The apploader inherits cached MEM1 and the uncached hardware window from the IPL.
  FSPR[HID2] := FSPR[HID2] or HID2PSE or HID2LSQE;
  FSPR[FirstIBAT] := $80001FFF;
  FSPR[FirstIBAT + 1] := $00000002;
  FSPR[FirstDBAT] := $80001FFF;
  FSPR[FirstDBAT + 1] := $00000002;
  FSPR[FirstDBAT + 2] := $C0001FFF;
  FSPR[FirstDBAT + 3] := $0000002A;
  for var Segment := 0 to 15 do
    FMMU.Segments[Segment] := SegmentDirect;
  InvalidateNativeMapping;
  Inc(FNativeLinkEpoch);
end;

procedure TGekko.InvalidateInstructionCache;
begin
  FillChar(FInstructionCache, SizeOf(FInstructionCache), $FF);
  FillChar(FInstructionSetFull, SizeOf(FInstructionSetFull), 0);
  FillChar(FInstructionLRU, SizeOf(FInstructionLRU), 0);
  FLastInstructionLine := nil;
  ClearNativeCode;
end;

procedure TGekko.InvalidateInstructionLine(Address: Cardinal);
begin
  var Tag := Address and $3FFFFFE0;
  var CacheSet := (Tag shr 5) and $7F;
  for var Way := 0 to 7 do
    if FInstructionCache[CacheSet, Way].Tag = Tag then
    begin
      FInstructionSetFull[CacheSet] := False;
      FInstructionCache[CacheSet, Way].Tag := InvalidInstructionTag;
      if FNativeCache <> nil then
        Inc(FInstructionGeneration[CacheSet, Way]);
      Break;
    end;
end;

procedure TGekko.WriteHID0(Value: Cardinal);
begin
  var ModeChanged := (FSPR[HID0] xor Value) and DataCacheEnable <> 0;
  if Value and (InstructionCacheEnable or InstructionCacheInvalidate) =
    (InstructionCacheEnable or InstructionCacheInvalidate) then
    InvalidateInstructionCache;
  if Value and (DataCacheEnable or DataCacheInvalidate) = (DataCacheEnable or DataCacheInvalidate) then
  begin
    FDCache.Reset;
    Value := Value and not Cardinal(DataCacheInvalidate);
  end;
  FSPR[HID0] := Value and not Cardinal(InstructionCacheInvalidate);
  if ModeChanged then
    ClearNativeCode;
end;

function TGekko.FetchInstruction(Address: Cardinal): Cardinal;
begin
  // MEM1's physical and cached aliases share instruction-cache lines.
  if (FSPR[HID0] and InstructionCacheEnable = 0) or (Address and $7FFFFFFF >= $01800000) then
    Exit(FBus.Read32(Address));
  var Tag := Address and $7FFFFFE0;
  if (FLastInstructionLine <> nil) and (FLastInstructionLine^.Tag = Tag) then
    Exit(FLastInstructionLine^.Words[Address shr 2 and 7]);
  Result := FetchCachedInstruction(Address, Tag);
end;

// Decode one complete big-endian cache line. Both fetch paths validate
// their source before calling this routine.
{$IF Defined(MSWINDOWS) and Defined(CPUX64)}
procedure DecodeInstructionLine(Source, Dest: PGekkoInstructionWords);
asm
        .       NOFRAME
        MOV     RAX, [RCX]
        MOV     R8, [RCX + 8]
        MOV     R9, [RCX + 16]
        MOV     R10, [RCX + 24]
        BSWAP   RAX
        BSWAP   R8
        BSWAP   R9
        BSWAP   R10
        ROL     RAX, 32
        ROL     R8, 32
        ROL     R9, 32
        ROL     R10, 32
        MOV     [RDX], RAX
        MOV     [RDX + 8], R8
        MOV     [RDX + 16], R9
        MOV     [RDX + 24], R10
end;
{$ELSE}

procedure DecodeInstructionLine(Source, Dest: PGekkoInstructionWords);
begin
  for var Index := 0 to High(Dest^) do
    Dest^[Index] := SwapGekkoWord(Source^[Index]);
end;
{$ENDIF}

function TGekko.FetchCachedInstruction(Address, Tag: Cardinal): Cardinal;
begin
  var CacheSet := (Tag shr 5) and $7F;
  var Way := FindCachedInstructionWay(Tag);
  var State := FInstructionLRU[CacheSet];
  if Way < 0 then
  begin
    if FSPR[HID0] and InstructionCacheLock <> 0 then
      Exit(FBus.Read32(Address));
    Way := InstructionReplacementWay(CacheSet);
    var Line: PInstructionLine := @FInstructionCache[CacheSet, Way];
    var Data: TGekkoBusCacheLine;
    FBus.ReadCacheLine(Tag, Data);
    DecodeInstructionLine(@Data, @Line^.Words);
    Line^.Tag := Tag;
    if FNativeCache <> nil then
    begin
      Inc(FInstructionGeneration[CacheSet, Way]);
    end;
  end;
  FInstructionLRU[CacheSet] := GekkoCacheTouch(State, Way);
  FLastInstructionLine := @FInstructionCache[CacheSet, Way];
  Result := FLastInstructionLine^.Words[Address shr 2 and 7];
end;

function TGekko.FindCachedInstructionWay(Tag: Cardinal): Integer;
begin
  Result := FindInstructionWay((Tag shr 5) and $7F, Tag);
end;

function TGekko.InstructionReplacementWay(CacheSet: Integer): Integer;
begin
  // Once all eight ways are valid, replacements keep the set full until
  // invalidation or a state load. Preserve first-free order during warmup.
  if not FInstructionSetFull[CacheSet] then
  begin
    Result := FindInstructionWay(CacheSet, InvalidInstructionTag);
    if Result >= 0 then
      Exit;
    FInstructionSetFull[CacheSet] := True;
  end;
  Result := GekkoCacheVictim(FInstructionLRU[CacheSet]);
end;

function TGekko.FindInstructionWay(CacheSet: Integer; Tag: Cardinal): Integer;
begin
  // Check all eight tags without a loop-carried address calculation.
  var Lines: PInstructionSet := @FInstructionCache[CacheSet];
  if Lines^[0].Tag = Tag then
    Exit(0);
  if Lines^[1].Tag = Tag then
    Exit(1);
  if Lines^[2].Tag = Tag then
    Exit(2);
  if Lines^[3].Tag = Tag then
    Exit(3);
  if Lines^[4].Tag = Tag then
    Exit(4);
  if Lines^[5].Tag = Tag then
    Exit(5);
  if Lines^[6].Tag = Tag then
    Exit(6);
  if Lines^[7].Tag = Tag then
    Exit(7);
  Result := -1;
end;

function TGekko.PeekCachedInstruction(Address: Cardinal; out Instruction: Cardinal): Boolean;
begin
  var Physical: Cardinal;
  var ITLB: TGekkoITLBAccess;
  if not TryNativeInstructionAddress(Address, Physical, ITLB) then
    Exit(False);
  var Tag := Physical and $7FFFFFE0;
  if (FLastInstructionLine <> nil) and (FLastInstructionLine^.Tag = Tag) then
  begin
    Instruction := FLastInstructionLine^.Words[Physical shr 2 and 7];
    Exit(True);
  end;
  var Way := FindCachedInstructionWay(Tag);
  Result := Way >= 0;
  if Result then
    Instruction := FInstructionCache[(Tag shr 5) and $7F, Way].Words[Physical shr 2 and 7];
end;

function TGekko.LockedCacheEnabled: Boolean;
begin
  Result := FSPR[HID2] and HID2LCE <> 0;
end;

function TGekko.TryTranslateData(Address, PhysicalRAMSize: Cardinal; Writing: Boolean; out PhysicalAddress: Cardinal): Boolean;
begin
  Result := FMMU.TryTranslateData(Address, PhysicalRAMSize, Writing, PhysicalAddress);
end;

function TGekko.DirectRAMBlock(Address: Cardinal; BAT: Integer): Boolean;
begin
  // The boot mapping covers 256 MiB. The split MEM1 mapping starts
  // with a 16 MiB block and uses a separate BAT above it. Only accept
  // a first BAT with both privilege bits and the exact cached RW mapping.
  var Upper := FSPR[BAT];
  Result := (FSPR[BAT + 1] = 2) and
    (((Upper = $800001FF) and (Address shr 24 = $80)) or
    ((Upper = $80001FFF) and (Address shr 28 = 8)));
end;

function TGekko.DataAddress(Address: Cardinal; Writing: Boolean; Attributes: PCardinal): Cardinal;
begin
  if Attributes <> nil then
    Attributes^ := 0;
  if FMSR and MSRDataRelocation = 0 then
    Exit(Address);
  if DirectRAMBlock(Address, FirstDBAT) then
  begin
    if Attributes <> nil then
      Attributes^ := 2;
    Exit(Address and $0FFFFFFF);
  end;
  if LockedCacheEnabled and (Address and $FFFFC000 = $E0000000) then
    Exit(Address);
  var Fault: Cardinal;
  if FMMU.TranslateBAT(Address, False, Writing, Result, Fault, Attributes) then
  begin
    if Fault = 0 then
      Exit;
  end
  else if FMMU.TranslatePage(Address, FBus.PhysicalRAMSize, False, Writing, True, Result, Fault, Attributes) then
    Exit;
  if Writing then
    Fault := Fault or FaultStore;
  raise EGekkoDataStorage.Create(Address, Fault);
end;

function TGekko.DataCacheEnabled: Boolean;
begin
  Result := FSPR[HID0] and DataCacheEnable <> 0;
end;

procedure TGekko.EnableDataCache;
begin
  WriteHID0(FSPR[HID0] or DataCacheEnable);
end;

function TGekko.CacheRAMOffset(Physical, Count: Cardinal; out Offset: Cardinal): Boolean;
begin
  // The physical and cached MEM1 aliases share tags. Uncached bus windows
  // and the separate HID2 locked-cache window do not use MEM1 cache tags.
  Offset := Physical and $7FFFFFFF;
  var EndOfLine := (UInt64(Offset) + Count + GekkoCacheLineSize - 1) and not UInt64(GekkoCacheLineSize - 1);
  Result := EndOfLine <= FBus.PhysicalRAMSize;
end;

function TGekko.ReadPhysicalData(Physical, Count, Attributes: Cardinal): Cardinal;
begin
  var Offset: Cardinal;
  if DataCacheEnabled and (Attributes and CacheBypass = 0) and CacheRAMOffset(Physical, Count, Offset) then
    Exit(FDCache.Read(Offset, Count, FSPR[HID0] and DataCacheLock <> 0, FSPR[HID0] and DataCacheFlushAssist <> 0));
  case Count of
    1:
      Result := FBus.Read8(Physical);
    2:
      Result := FBus.Read16(Physical);
  else
    Result := FBus.Read32(Physical);
  end;
end;

procedure TGekko.WritePhysicalData(Physical, Value, Count, Attributes: Cardinal);
begin
  var Offset: Cardinal;
  if DataCacheEnabled and (Attributes and CacheBypass = 0) and CacheRAMOffset(Physical, Count, Offset) then
    FDCache.Write(Offset, Value, Count, FSPR[HID0] and DataCacheLock <> 0, FSPR[HID0] and DataCacheFlushAssist <> 0)
  else
    case Count of
      1:
        FBus.Write8(Physical, Byte(Value));
      2:
        FBus.Write16(Physical, Word(Value));
    else
      FBus.Write32(Physical, Value);
    end;
end;

function TGekko.ReadData8(Address: Cardinal): Byte;
begin
  var Attributes: Cardinal;
  var Physical := DataAddress(Address, False, @Attributes);
  Result := Byte(ReadPhysicalData(Physical, 1, Attributes));
end;

function TGekko.ReadData16(Address: Cardinal): Word;
begin
  if (FMSR and MSRDataRelocation <> 0) and (Address and $FFF = $FFF) then
  begin
    Result := Word(ReadData8(Address)) shl 8;
    Result := Result or ReadData8(Address + 1);
  end
  else
  begin
    var Attributes: Cardinal;
    var Physical := DataAddress(Address, False, @Attributes);
    Result := Word(ReadPhysicalData(Physical, 2, Attributes));
  end;
end;

function TGekko.ReadData32(Address: Cardinal): Cardinal;
begin
  if (FMSR and MSRDataRelocation <> 0) and (Address and $FFF > $FFC) then
  begin
    Result := Cardinal(ReadData16(Address)) shl 16;
    Result := Result or ReadData16(Address + 2);
  end
  else
  begin
    var Attributes: Cardinal;
    var Physical := DataAddress(Address, False, @Attributes);
    Result := ReadPhysicalData(Physical, 4, Attributes);
  end;
end;

procedure TGekko.WriteData8(Address: Cardinal; Value: Byte);
begin
  var Attributes: Cardinal;
  var Physical := DataAddress(Address, True, @Attributes);
  WritePhysicalData(Physical, Value, 1, Attributes);
end;

procedure TGekko.WriteData16(Address: Cardinal; Value: Word);
begin
  if (FMSR and MSRDataRelocation <> 0) and (Address and $FFF = $FFF) then
    WriteSplitData(Address, Value, 2)
  else
  begin
    var Attributes: Cardinal;
    var Physical := DataAddress(Address, True, @Attributes);
    WritePhysicalData(Physical, Value, 2, Attributes);
  end;
end;

procedure TGekko.WriteData32(Address, Value: Cardinal);
begin
  if (FMSR and MSRDataRelocation <> 0) and (Address and $FFF > $FFC) then
    WriteSplitData(Address, Value, 4)
  else
  begin
    var Attributes: Cardinal;
    var Physical := DataAddress(Address, True, @Attributes);
    WritePhysicalData(Physical, Value, 4, Attributes);
  end;
end;

procedure TGekko.WriteSplitData(Address, Value: Cardinal; Size: Integer);
begin
  var FirstCount := Integer($1000 - (Address and $FFF));
  var FirstAttributes, SecondAttributes: Cardinal;
  var First := DataAddress(Address, True, @FirstAttributes);
  var Second := DataAddress(Address + Cardinal(FirstCount), True, @SecondAttributes);
  for var Index := 0 to FirstCount - 1 do
    WritePhysicalData(First + Cardinal(Index), Value shr (8 * (Size - 1 - Index)), 1, FirstAttributes);
  for var Index := FirstCount to Size - 1 do
    WritePhysicalData(Second + Cardinal(Index - FirstCount), Value shr (8 * (Size - 1 - Index)), 1, SecondAttributes);
end;

procedure TGekko.DataCacheInstruction(Command: TGekkoDataCacheCommand; Address, CurrentPC: Cardinal);
begin
  var LockedZero := Command = dccZeroLocked;
  var Zeroing := LockedZero or (Command = dccZero);
  if ((Command = dccInvalidate) and (FMSR and MSRProblemState <> 0)) or
    (LockedZero and not LockedCacheEnabled) then
  begin
    FPC := CurrentPC;
    EnterException($700);
    if LockedZero then
      FSPR[27] := FSPR[27] or $80000
    else
      FSPR[27] := FSPR[27] or $40000;
    Exit;
  end;
  var Offset, Attributes: Cardinal;
  var LineAddress := Address and not Cardinal(GekkoCacheLineSize - 1);
  var Writing := Zeroing or (Command = dccInvalidate);
  // BAT mappings and the locked-cache window take precedence over direct-store segments.
  if (FMSR and MSRDataRelocation <> 0) and (FMMU.Segments[Address shr 28] and SegmentDirect <> 0) and
    not (LockedCacheEnabled and (Address and $FFFFC000 = $E0000000)) then
  begin
    var Mapped, Fault: Cardinal;
    if not FMMU.TranslateBAT(LineAddress, False, Writing, Mapped, Fault) then
      Exit;
  end;
  var Physical := DataAddress(LineAddress, Writing, @Attributes);
  if not Zeroing then
  begin
    // Maintenance operates on the physical tag, including through an uncached alias.
    if Physical shr 30 = 3 then
      Physical := Physical and $3FFFFFFF;
    if CacheRAMOffset(Physical, GekkoCacheLineSize, Offset) then
      FDCache.Maintain(Offset, Command);
    Exit;
  end;
  if not DataCacheEnabled or (Attributes and CacheBypass <> 0) then
  begin
    FSPR[19] := Address;
    FPC := CurrentPC;
    EnterException($600);
    Exit;
  end;
  if CacheRAMOffset(Physical, GekkoCacheLineSize, Offset) then
    FDCache.Zero(Offset, FSPR[HID0] and DataCacheFlushAssist <> 0)
  else if LockedCacheEnabled and (Physical and $FFFFC000 = $E0000000) then
    for var WordIndex := 0 to GekkoCacheLineSize div SizeOf(Cardinal) - 1 do
      FBus.Write32(Physical + Cardinal(WordIndex * SizeOf(Cardinal)), 0);
end;

function TGekko.TryNativeInstructionAddress(Address: Cardinal; out Physical: Cardinal; out ITLB: TGekkoITLBAccess): Boolean;
begin
  if (FMSR and MSRInstructionRelocation <> 0) and DirectRAMBlock(Address, FirstIBAT) then
  begin
    ITLB := Default(TGekkoITLBAccess);
    Physical := Address and $0FFFFFFF;
    Exit(Physical < $01800000);
  end;
  Result := FMMU.ProbeInstruction(Address, Physical, ITLB) and (Physical and $7FFFFFFF < $01800000);
end;

procedure TGekko.RefreshNativeMemoryMapping;
begin
  FFastmem.Refresh(FMSR, FNativeRAMSize, LockedCacheEnabled, DataCacheEnabled);
end;

procedure TGekko.InvalidateNativeMapping;
begin
  if FFastmem <> nil then
    FFastmem.Invalidate;
end;

function TGekko.GetRegister(Index: Integer): Cardinal;
begin
  Result := FRegisters[Index];
end;

procedure TGekko.SetRegister(Index: Integer; Value: Cardinal);
begin
  FRegisters[Index] := Value;
end;

function TGekko.Base(Reg: Integer): Cardinal;
begin
  if Reg = 0 then
    Exit(0);
  Result := FRegisters[Reg];
end;

procedure TGekko.Compare(Field: Integer; A, B: Cardinal; Signed: Boolean);
begin
  var Mask: Cardinal;
  if A = B then
    Mask := 2
  else if (Signed and (Integer(A) < Integer(B))) or (not Signed and (A < B)) then
    Mask := 8
  else
    Mask := 4;
  Mask := Mask or (FXER shr 31);
  var Shift := 28 - Field * 4;
  FCR := (FCR and not (Cardinal(15) shl Shift)) or (Mask shl Shift);
end;

function TGekko.CRBit(Index: Integer): Boolean;
begin
  Result := FCR and (Cardinal($80000000) shr Index) <> 0;
end;

procedure TGekko.SetCRBit(Index: Integer; Value: Boolean);
begin
  var Mask := Cardinal($80000000) shr Index;
  if Value then
    FCR := FCR or Mask
  else
    FCR := FCR and not Mask;
end;

function TGekko.BranchCondition(BO, BI: Integer): Boolean;
begin
  if BO and 4 = 0 then
    Dec(FCTR);
  Result := ((BO and 4 <> 0) or ((FCTR <> 0) xor (BO and 2 <> 0))) and
    ((BO and 16 <> 0) or (CRBit(BI) = (BO and 8 <> 0)));
end;

procedure TGekko.EnterProgramException(CurrentPC, Cause: Cardinal);
begin
  FPC := CurrentPC;
  EnterException($700);
  FSPR[27] := FSPR[27] or Cause;
end;

procedure TGekko.Unsupported(Instruction, CurrentPC: Cardinal);
begin
  EnterProgramException(CurrentPC, ProgramIllegal);
end;

function NativeSPRIndex(Instruction: Cardinal): Integer; forward;

function PerformanceSPR(SPR: Integer): Integer;
begin
  case SPR of
    936..938, 940..942:
      Result := SPR + 16;
  else
    Result := SPR;
  end;
end;

function TGekko.MonitorControl: Cardinal;
begin
  // The counter selectors and overflow enables occupy disjoint bit ranges.
  Result := (FSPR[MMCR0] and $DFFF) or (FSPR[MMCR1] and $FFC00000);
end;

function TGekko.PerformanceMonitoring: Boolean;
begin
  Result := MonitorControl <> 0;
end;

function NeedsSingleStepMonitor(Instruction, Control: Cardinal): Boolean; inline;
begin
  if Control and $C000 <> 0 then
    Exit(True);
  var Op := Instruction shr 1 and 1023;
  if (Control = 0) or (Instruction shr 26 <> 31) or
    ((Op <> 339) and (Op <> 371) and (Op <> 467)) then
    Exit(False);
  // Reads must see the preceding prefix. Writes change the value or the
  // selectors before the instruction itself is counted.
  var RegisterIndex := NativeSPRIndex(Instruction);
  if Op <> 467 then
    RegisterIndex := PerformanceSPR(RegisterIndex);
  Result := ((RegisterIndex >= TGekko.MMCR0) and (RegisterIndex <= TGekko.PMC2)) or
    ((RegisterIndex >= TGekko.MMCR1) and (RegisterIndex <= TGekko.PMC4));
end;

type
  TGekkoMonitorEvent = (meLoadStore, meFloat);

  TGekkoMonitorEvents = set of TGekkoMonitorEvent;

function MonitorEvents(Instruction: Cardinal): TGekkoMonitorEvents;
begin
  var Op := Instruction shr 26;
  var XO := Instruction shr 1 and 1023;
  var LoadStore := Op in [32..57, 60, 61];
  var Floating := Op in [48..57, 59..61, 63];
  case Op of
    4:
      begin
        LoadStore := (XO and $1F in [6, 7]) or (XO = 1014);
        Floating := XO <> 1014;
      end;
    31:
      begin
        case XO of
          20, 23, 54, 55, 86, 87, 119, 150, 151, 183, 215, 247, 279, 310, 311, 343, 375, 407, 438, 439, 470, 533, 534, 535, 567, 597, 599, 631, 661, 662, 663, 695, 725, 727, 759, 790, 918, 982, 983, 1014:
            LoadStore := True;
        end;
        case XO of
          535, 567, 599, 631, 663, 695, 727, 759, 983:
            Floating := True;
        end;
      end;
  end;

  Result := [];
  if LoadStore then
    Include(Result, meLoadStore);
  if Floating then
    Include(Result, meFloat);
end;

procedure TGekko.CountPerformanceEvents(Control, Cycles, LoadStores, Floating: Cardinal);
begin
  if Control shr 6 and $7F = 1 then
    Inc(FSPR[PMC1], Cycles);
  case Control and $3F of
    1:
      Inc(FSPR[PMC2], Cycles);
    11:
      Inc(FSPR[PMC2], LoadStores);
  end;
  case Control shr 27 of
    1:
      Inc(FSPR[PMC3], Cycles);
    11:
      Inc(FSPR[PMC3], Floating);
  end;
  if Control shr 22 and 31 = 1 then
    Inc(FSPR[PMC4], Cycles);
end;

procedure TGekko.UpdatePerformanceMonitor(Instruction, Cycles: Cardinal);
begin
  var Control := MonitorControl;
  var Events := MonitorEvents(Instruction);
  CountPerformanceEvents(Control, Cycles, Ord(meLoadStore in Events), Ord(meFloat in Events));
  FPerformancePending := FPerformancePending or
    ((Control and $8000 <> 0) and (FSPR[PMC1] and $80000000 <> 0)) or
    ((Control and $4000 <> 0) and ((FSPR[PMC2] or FSPR[PMC3] or FSPR[PMC4]) and $80000000 <> 0));
end;

function RequiredHID2(Opcode: Cardinal): Cardinal;
begin
  case Opcode of
    4:
      Result := TGekko.HID2PSE;
    56, 57, 60, 61:
      Result := TGekko.HID2PSE or TGekko.HID2LSQE;
  else
    Result := 0;
  end;
end;

function RequiresSupervisor(Instruction: Cardinal): Boolean;
begin
  var XO := Instruction shr 1 and 1023;
  case Instruction shr 26 of
    19:
      Result := XO = 50;
    31:
      case XO of
        83, 146, 210, 242, 306, 470, 566, 595, 659:
          Result := True;
        339, 371:
          begin
            var SPR := NativeSPRIndex(Instruction);
            Result := not (SPR in [1, 8, 9]) and (SPR <> 268) and (SPR <> 269);
          end;
        467:
          Result := not (NativeSPRIndex(Instruction) in [1, 8, 9]);
      else
        Result := False;
      end;
  else
    Result := False;
  end;
end;

function DoubleBits(const Value: Double): UInt64; inline; forward;

procedure SetDoubleBits(var Value: Double; Bits: UInt64); inline; forward;

function SingleLoadBits(Value: Cardinal): UInt64; inline; forward;

function DoubleFromBits(Value: UInt64): Double; forward;

function SingleStoreBits(const Value: Double; FlushDenormals: Boolean): Cardinal; forward;

function FloatFromBits(Value: Cardinal): Single; forward;

function ReverseBytes(Value: Cardinal): Cardinal; inline;
begin
  Result := (Cardinal(Swap(Word(Value))) shl 16) or Swap(Word(Value shr 16));
end;

procedure TGekko.ExecuteIndexedMemory(Instruction, CurrentPC: Cardinal);
begin
  var RT := Integer(Instruction shr 21 and 31);
  var RA := Integer(Instruction shr 16 and 31);
  var B := FRegisters[Instruction shr 11 and 31];
  var S := FRegisters[RT];
  var XO := Integer(Instruction shr 1 and 1023);
  var Address := Base(RA) + B;
  var Value: Cardinal;
  case XO of
    20, 23, 55, 87, 119, 279, 311, 343, 375:
      begin
        case XO of
          87, 119:
            Value := ReadData8(Address);
          279, 311:
            Value := ReadData16(Address);
          343, 375:
            Value := Cardinal(SmallInt(ReadData16(Address)));
        else
          Value := ReadData32(Address);
        end;
        if XO = 20 then
        begin
          FReservation := DataAddress(Address, False) and $3FFFFFFF;
          FHasReservation := True;
        end;
        if XO in [55, 119] then
          FRegisters[RA] := Address;
        if (XO = 311) or (XO = 375) then
          FRegisters[RA] := Address;
        FRegisters[RT] := Value;
      end;
    150, 151, 183, 215, 247, 407, 439:
      begin
        if XO = 150 then
        begin
          var Physical := DataAddress(Address, True);
          var Success := FHasReservation and ((FReservation and $3FFFFFFF) = Physical and $3FFFFFFF);
          FHasReservation := False;
          if Success then
            WriteData32(Address, S);
          FCR := (FCR and $0FFFFFFF) or (Cardinal(Ord(Success)) shl 29) or ((FXER shr 31) shl 28);
          Exit;
        end;
        case XO of
          215, 247:
            WriteData8(Address, Byte(S));
          407, 439:
            WriteData16(Address, Word(S));
        else
          WriteData32(Address, S);
        end;
        if (XO = 183) or (XO = 247) or (XO = 439) then
          FRegisters[RA] := Address;
      end;
    534:
      FRegisters[RT] := ReverseBytes(ReadData32(Address));
    790:
      FRegisters[RT] := Swap(ReadData16(Address));
    662:
      WriteData32(Address, ReverseBytes(S));
    918:
      WriteData16(Address, Swap(Word(S)));
    535, 567, 599, 631, 663, 695, 727, 759:
      begin
        if not CheckFloatingPoint(CurrentPC) then
          Exit;
        case XO of
          535, 567:
            begin
              var Bits := SingleLoadBits(ReadData32(Address));
              SetDoubleBits(FFloat[RT, 0], Bits);
              SetDoubleBits(FFloat[RT, 1], Bits);
            end;
          599, 631:
            begin
              var Bits := UInt64(ReadData32(Address)) shl 32;
              Bits := Bits or ReadData32(Address + 4);
              SetDoubleBits(FFloat[RT, 0], Bits);
            end;
          663, 695:
            WriteData32(Address, SingleStoreBits(FFloat[RT, 0], False));
          727, 759:
            begin
              var Bits := DoubleBits(FFloat[RT, 0]);
              WriteData32(Address, Cardinal(Bits shr 32));
              WriteData32(Address + 4, Cardinal(Bits));
            end;
        end;
        if XO and 32 <> 0 then
          FRegisters[RA] := Address;
        Exit;
      end;
    983:
      begin
        if not CheckFloatingPoint(CurrentPC) then
          Exit;
        WriteData32(Address, Cardinal(DoubleBits(FFloat[RT, 0])));
        Exit;
      end;
  end;
end;

procedure TGekko.Extended(Instruction, CurrentPC: Cardinal);
var
  Value: Cardinal;
  Wide: UInt64;
  SignedWide: Int64;
begin
  var RT := Integer(Instruction shr 21 and 31);
  var RA := Integer(Instruction shr 16 and 31);
  var RB := Integer(Instruction shr 11 and 31);
  var A := FRegisters[RA];
  var B := FRegisters[RB];
  var S := FRegisters[RT];
  var XO := Integer(Instruction shr 1 and 1023);
  var Rc := Instruction and 1 <> 0;
  var Spr := (RB shl 5) or RA;
  case XO of
    4:
      begin
        TrapInstruction(Instruction, CurrentPC);
        Exit;
      end;
    533, 597, 661, 725:
      begin
        StringTransfer(Instruction, CurrentPC);
        Exit;
      end;
    0, 32:
      begin
        Compare(RT shr 2, A, B, XO = 0);
        Exit;
      end;
    19:
      FRegisters[RT] := FCR;
    83:
      FRegisters[RT] := FMSR;
    146:
      begin
        FMSR := S;
        CheckEnabledFloatException(CurrentPC);
      end;
    512:
      begin
        var Shift := 28 - (RT and 28);
        FCR := (FCR and not (Cardinal($F) shl Shift)) or ((FXER shr 28 and $E) shl Shift);
        FXER := FXER and not Cardinal($E0000000);
      end;
    210:
      FMMU.Segments[RA and 15] := S;
    242:
      FMMU.Segments[B shr 28] := S;
    595:
      FRegisters[RT] := FMMU.Segments[RA and 15];
    659:
      FRegisters[RT] := FMMU.Segments[B shr 28];
    144:
      for var Field := 0 to 7 do
        if Instruction and (Cardinal(1) shl (19 - Field)) <> 0 then
        begin
          var Mask := Cardinal($F0000000) shr (4 * Field);
          FCR := (FCR and not Mask) or (S and Mask);
        end;
    339, 371:
      case Spr of
        1:
          FRegisters[RT] := FXER;
        8:
          FRegisters[RT] := FLR;
        9:
          FRegisters[RT] := FCTR;
        22:
          FRegisters[RT] := Cardinal(FDecrementerDeadline div 12 - FTicks div 12 - 1);
        268:
          FRegisters[RT] := Cardinal(FTicks div 12 + FTimeBaseOffset);
        269:
          FRegisters[RT] := Cardinal((FTicks div 12 + FTimeBaseOffset) shr 32);
        287:
          FRegisters[RT] := $00083214;
      else
        FRegisters[RT] := FSPR[PerformanceSPR(Spr)];
      end;
    467:
      case Spr of
        1:
          FXER := S;
        8:
          FLR := S;
        9:
          FCTR := S;
        22:
          begin
            var Tick := FTicks div 12;
            var Old := Cardinal(FDecrementerDeadline div 12 - Tick - 1);
            FDecrementerDeadline := (Tick + UInt64(S) + 1) * 12;
            if (Old shr 31 = 0) and (S shr 31 <> 0) then
              FDecrementerPending := True;
          end;
        284, 285:
          begin
            var Tick := FTicks div 12;
            var TimeBase := Tick + FTimeBaseOffset;
            if Spr = 284 then
              TimeBase := (TimeBase and $FFFFFFFF00000000) or S
            else
              TimeBase := (UInt64(S) shl 32) or Cardinal(TimeBase);
            FTimeBaseOffset := TimeBase - Tick;
          end;
        923:
          begin
            FSPR[923] := S and not Cardinal(3);
            if LockedCacheEnabled and (S and 3 = 2) then
            begin
              var Upper := FSPR[922];
              var Lines := ((Upper and 31) shl 2) or (S shr 2 and 3);
              if Lines = 0 then
                Lines := 128;
              FBus.TransferLockedCache(Upper and not Cardinal(31), S and not Cardinal(31), Lines * 32,
                S and 16 <> 0);
            end;
          end;
        WPAR:
          begin
            // A WPAR write discards the pending bytes before the next FIFO burst.
            FSPR[WPAR] := S and not Cardinal(31);
            FBus.ResetWriteGatherPipe;
          end;
        FirstIBAT..(FirstDBAT + 7):
          begin
            FSPR[Spr] := S;
            InvalidateNativeMapping;
            Inc(FNativeLinkEpoch);
          end;
        HID0:
          WriteHID0(S);
        MMCR0, MMCR1:
          begin
            FSPR[Spr] := S;
            Inc(FNativeLinkEpoch);
          end;
      else
        FSPR[Spr] := S;
      end;
    20, 23, 55, 87, 119, 279, 311, 343, 375, 150, 151, 183, 215, 247, 407, 439, 534, 790, 662, 918, 535, 567, 599, 631, 663, 695, 727, 759, 983:
      begin
        ExecuteIndexedMemory(Instruction, CurrentPC);
        Exit;
      end;
    24, 26, 28, 60, 124, 284, 316, 412, 444, 476, 536, 792, 824, 922, 954:
      begin
        case XO of
          24:
            begin
              Value := 0;
              if B and 32 = 0 then
                Value := S shl (B and 31);
            end;
          26:
            begin
              Value := 0;
              while (Value < 32) and (S and (Cardinal($80000000) shr Value) = 0) do
                Inc(Value);
            end;
          28:
            Value := S and B;
          60:
            Value := S and not B;
          124:
            Value := not (S or B);
          284:
            Value := not (S xor B);
          316:
            Value := S xor B;
          412:
            Value := S or not B;
          444:
            Value := S or B;
          476:
            Value := not (S and B);
          536:
            begin
              Value := 0;
              if B and 32 = 0 then
                Value := S shr (B and 31);
            end;
          792, 824:
            begin
              var Count := RB;
              if XO = 792 then
                Count := Integer(B and 63);
              Value := SRA(S, Count);
              FXER := FXER and not XER_CA;
              if (S and $80000000 <> 0) and
                ((Count >= 32) or (S and ((Cardinal(1) shl Count) - 1) <> 0)) then
                FXER := FXER or XER_CA;
            end;
          922:
            Value := Cardinal(SmallInt(S));
        else
          Value := Cardinal(ShortInt(S));
        end;
        FRegisters[RA] := Value;
        if Rc then
          Compare(0, Value, 0, True);
        Exit;
      end;
    11:
      FRegisters[RT] := Cardinal((UInt64(A) * B) shr 32);
    75:
      FRegisters[RT] := Cardinal((Int64(Integer(A)) * Integer(B)) shr 32);
    54, 86, 470, 1014:
      begin
        var Command: TGekkoDataCacheCommand;
        case XO of
          54:
            Command := dccStore;
          86:
            Command := dccFlush;
          470:
            Command := dccInvalidate;
        else
          Command := dccZero;
        end;
        DataCacheInstruction(Command, Base(RA) + B, CurrentPC);
        Exit;
      end;
    246, 278, 566, 598, 854:
      Exit;
    306:
      begin
        FMMU.Invalidate(B);
        Exit;
      end;
    982:
      begin
        InvalidateInstructionLine(DataAddress(Base(RA) + B, False));
        Exit;
      end;
  else
    begin
      var CarryIn := (FXER shr 29) and 1;
      case XO and 511 of
        8, 40:
          begin
            Wide := UInt64(not A) + B + 1;
            SignedWide := Int64(Integer(B)) - Integer(A);
          end;
        10, 266:
          begin
            Wide := UInt64(A) + B;
            SignedWide := Int64(Integer(A)) + Integer(B);
          end;
        104:
          begin
            Wide := UInt64(not A) + 1;
            SignedWide := -Int64(Integer(A));
          end;
        136:
          begin
            Wide := UInt64(not A) + B + CarryIn;
            SignedWide := Int64(Integer(B)) - Integer(A) + CarryIn - 1;
          end;
        138:
          begin
            Wide := UInt64(A) + B + CarryIn;
            SignedWide := Int64(Integer(A)) + Integer(B) + CarryIn;
          end;
        200, 232:
          begin
            Wide := UInt64(not A) + CarryIn;
            SignedWide := -Int64(Integer(A)) + CarryIn - 1;
            if XO and 511 = 232 then
            begin
              Inc(Wide, $FFFFFFFF);
              Dec(SignedWide);
            end;
          end;
        202, 234:
          begin
            Wide := UInt64(A) + CarryIn;
            SignedWide := Int64(Integer(A)) + CarryIn;
            if XO and 511 = 234 then
            begin
              Inc(Wide, $FFFFFFFF);
              Dec(SignedWide);
            end;
          end;
        235:
          begin
            SignedWide := Int64(Integer(A)) * Integer(B);
            Wide := UInt64(SignedWide);
          end;
        459, 491:
          begin
            if (B = 0) or ((XO and 511 = 491) and (A = $80000000) and (B = $FFFFFFFF)) then
            begin
              SignedWide := Int64(High(Integer)) + 1;
              Wide := 0;
            end
            else if XO and 511 = 459 then
            begin
              Wide := A div B;
              SignedWide := 0;
            end
            else
            begin
              SignedWide := Integer(A) div Integer(B);
              Wide := UInt64(SignedWide);
            end;
          end;
      else
        Unsupported(Instruction, CurrentPC);
        Exit;
      end;
      case XO and 511 of
        8, 10, 136, 138, 200, 202, 232, 234:
          FXER := (FXER and not XER_CA) or (Cardinal(Wide shr 32 and 1) shl 29);
      end;
      if XO and 512 <> 0 then
      begin
        FXER := FXER and not XER_OV;
        if (SignedWide < Low(Integer)) or (SignedWide > High(Integer)) then
          FXER := FXER or XER_OV or XER_SO;
      end;
      FRegisters[RT] := Cardinal(Wide);
    end;
  end;
  if Rc then
    Compare(0, FRegisters[RT], 0, True);
end;

function SingleStoreBits(const Value: Double; FlushDenormals: Boolean): Cardinal;
const
  SingleExponentOffset = 1023 - 127;
  SmallestSingleSubnormalExponent = SingleExponentOffset - 22;
  DoubleImplicitBit = UInt64($0010000000000000);
begin
  var Bits := DoubleBits(Value);
  var Sign := Cardinal(Bits shr 32) and $80000000;
  var Exponent := Integer(Bits shr 52 and $7FF);
  if Exponent <= SingleExponentOffset then
  begin
    if FlushDenormals then
      Exit(Sign);
    if Exponent >= SmallestSingleSubnormalExponent then
    begin
      var Mantissa := DoubleImplicitBit or (Bits and (DoubleImplicitBit - 1));
      var Shift := 52 + SmallestSingleSubnormalExponent - Exponent;
      Exit(Sign or Cardinal(Mantissa shr Shift));
    end;
  end;
  // Stores narrow the register encoding without rounding the fraction.
  var SingleExponent := Cardinal(Exponent and $7F) or (Cardinal(Exponent shr 3) and $80);
  Result := Sign or (SingleExponent shl 23) or (Cardinal(Bits shr 29) and $7FFFFF);
end;

function FloatFromBits(Value: Cardinal): Single;
begin
  Move(Value, Result, SizeOf(Result));
end;

function DoubleBits(const Value: Double): UInt64;
begin
  Result := PUInt64(@Value)^;
end;

procedure SetDoubleBits(var Value: Double; Bits: UInt64);
begin
  PUInt64(@Value)^ := Bits;
end;

function SingleLoadBits(Value: Cardinal): UInt64;
begin
  var Sign := UInt64(Value and $80000000) shl 32;
  var Exponent := Integer(Value shr 23 and $FF);
  var Mantissa := Value and $007FFFFF;
  if Exponent = $FF then
    Exit(Sign or $7FF0000000000000 or (UInt64(Mantissa) shl 29));
  if Exponent = 0 then
  begin
    if Mantissa = 0 then
      Exit(Sign);
    Exponent := 897;
    repeat
      Mantissa := Mantissa shl 1;
      Dec(Exponent);
    until Mantissa and $00800000 <> 0;
    Mantissa := Mantissa and $007FFFFF;
  end
  else
    Inc(Exponent, 896);
  Result := Sign or (UInt64(Exponent) shl 52) or (UInt64(Mantissa) shl 29);
end;

function DoubleFromBits(Value: UInt64): Double;
begin
  PUInt64(@Result)^ := Value;
end;

function QuantizedSize(Kind: Cardinal): Cardinal;
begin
  case Kind of
    0:
      Result := 4;
    4, 6:
      Result := 1;
    5, 7:
      Result := 2;
  else
    Result := 0;
  end;
end;

function TGekko.ReadQuantizedBits(Address, Kind: Cardinal; Scale: Integer): UInt64;
begin
  var Value: Double;
  case Kind of
    0:
      Exit(SingleLoadBits(ReadData32(Address)));
    4:
      Value := ReadData8(Address);
    5:
      Value := ReadData16(Address);
    6:
      Value := ShortInt(ReadData8(Address));
  else
    Value := SmallInt(ReadData16(Address));
  end;
  Value := Value * DoubleFromBits(UInt64(1023 - Scale) shl 52);
  Result := DoubleBits(Value);
end;

function QuantizedInteger(Value: Double; LowValue, HighValue: Integer): Integer;
begin
  if IsNan(Value) or (Value < LowValue) then
    Exit(LowValue);
  if Value > HighValue then
    Exit(HighValue);
  Result := Trunc(Value);
end;

procedure TGekko.WriteQuantized(Address, Kind: Cardinal; Scale: Integer; const Value: Double);
begin
  if Kind = 0 then
  begin
    WriteData32(Address, SingleStoreBits(Value, True));
    Exit;
  end;
  var Scaled := Value * DoubleFromBits(UInt64(1023 + Scale) shl 52);
  case Kind of
    4:
      WriteData8(Address, Byte(QuantizedInteger(Scaled, 0, 255)));
    5:
      WriteData16(Address, Word(QuantizedInteger(Scaled, 0, 65535)));
    6:
      WriteData8(Address, Byte(QuantizedInteger(Scaled, -128, 127)));
    7:
      WriteData16(Address, Word(QuantizedInteger(Scaled, -32768, 32767)));
  end;
end;

procedure TGekko.PairedTransfer(Instruction, CurrentPC: Cardinal);
var
  GQR: Cardinal;
  Loading, Updating, OneElement: Boolean;
begin
  if not CheckFloatingPoint(CurrentPC) then
    Exit;
  var Op := Instruction shr 26;
  var Reg := Integer(Instruction shr 21 and 31);
  var RA := Integer(Instruction shr 16 and 31);
  var Address := Base(RA);
  if Op = 4 then
  begin
    Inc(Address, FRegisters[Instruction shr 11 and 31]);
    GQR := FSPR[912 + Integer(Instruction shr 7 and 7)];
    OneElement := Instruction and $400 <> 0;
    Loading := Instruction and 2 = 0;
    Updating := Instruction and $40 <> 0;
  end
  else
  begin
    Inc(Address, SignedField(Instruction, 12));
    GQR := FSPR[912 + Integer(Instruction shr 12 and 7)];
    OneElement := Instruction and $8000 <> 0;
    Loading := Op < 60;
    Updating := Odd(Op);
  end;
  if Loading then
    GQR := GQR shr 16;
  var Kind := GQR and 7;
  var Scale := Integer(SignedField(GQR shr 8, 6));
  var Size := QuantizedSize(Kind);
  if (Size = 0) or (Updating and (RA = 0)) then
  begin
    Unsupported(Instruction, CurrentPC);
    Exit;
  end;
  if Loading then
  begin
    SetDoubleBits(FFloat[Reg, 0], ReadQuantizedBits(Address, Kind, Scale));
    if OneElement then
      FFloat[Reg, 1] := 1
    else
      SetDoubleBits(FFloat[Reg, 1], ReadQuantizedBits(Address + Size, Kind, Scale));
  end
  else
  begin
    WriteQuantized(Address, Kind, Scale, FFloat[Reg, 0]);
    if not OneElement then
      WriteQuantized(Address + Size, Kind, Scale, FFloat[Reg, 1]);
  end;
  if Updating then
    FRegisters[RA] := Address;
end;

procedure TGekko.UpdateFloatResultClass(Value: Double; MinimumNormal: UInt64);
const
  InfinityBits = UInt64($7FF0000000000000);
var
  ResultClass: Cardinal;
begin
  var Bits: UInt64;
  Move(Value, Bits, SizeOf(Bits));
  var Magnitude := Bits and UInt64($7FFFFFFFFFFFFFFF);
  var Negative := Cardinal(Bits shr 63);
  if Magnitude > InfinityBits then
    ResultClass := $11
  else if Magnitude = 0 then
    ResultClass := 2 or (Negative shl 4)
  else
  begin
    ResultClass := 4 shl Negative;
    if Magnitude < MinimumNormal then
      ResultClass := ResultClass or $10
    else if Magnitude = InfinityBits then
      ResultClass := ResultClass or 1;
  end;
  FFPSCR := (FFPSCR and not Cardinal(FPSCRResultMask)) or (ResultClass shl 12);
end;

const
  FloatSignBit = UInt64($8000000000000000);
  FloatMagnitudeMask = FloatSignBit - 1;
  FloatInfinityBits = UInt64($7FF0000000000000);
  FloatQuietBit = UInt64($0008000000000000);
  FloatSingleMask =not  UInt64((1 shl 29) - 1);

function IsNaNBits(Bits: UInt64): Boolean; inline;
begin
  Result := (Bits and FloatMagnitudeMask) > FloatInfinityBits;
end;

function IsSignalingNaNBits(Bits: UInt64): Boolean; inline;
begin
  Result := IsNaNBits(Bits) and (Bits and FloatQuietBit = 0);
end;

function ArithmeticNaNBits(A, B, C: UInt64): UInt64;
begin
  // PowerPC tests register operands in A, B, C order, including for (A * C) + B.
  if IsNaNBits(A) then
    Exit(A or FloatQuietBit);
  if IsNaNBits(B) then
    Exit(B or FloatQuietBit);
  if IsNaNBits(C) then
    Exit(C or FloatQuietBit);
  Result := FloatInfinityBits or FloatQuietBit;
end;

function RoundToSingleBits(const Value: Double): UInt64;
begin
  Result := DoubleBits(Value);
  if IsNaNBits(Result) then
    Exit((Result or FloatQuietBit) and FloatSingleMask);
  var Rounded: Single := Value;
  var Widened: Double := Rounded;
  Result := DoubleBits(Widened);
end;

function IsFloatEstimate(Instruction: Cardinal): Boolean;
begin
  var Op := Instruction shr 26;
  var XO := Instruction shr 1 and 31;
  Result := ((XO = 24) and (Op in [4, 59])) or ((XO = 26) and (Op in [4, 63]));
end;

const
  // Gekko estimate tables measured by Dolphin; see Common/FloatUtils.cpp.
  SqrtBase: array[0..31] of Integer = (
    $1A7E800, $17CB800, $1552800, $130C000, $10F2000, $0EFF000, $0D2E000, $0B7C000,
    $09E5000, $0867000, $06FF000, $05AB800, $046A000, $0339800, $0218800, $0105800,
    $3FFA000, $3C29000, $38AA000, $3572000, $3279000, $2FB7000, $2D26000, $2AC0000,
    $2881000, $2665000, $2468000, $2287000, $20C1000, $1F12000, $1D79000, $1BF4000);
  SqrtDelta: array[0..31] of Integer = (
    $568, $4F3, $48D, $435, $3E7, $3A2, $365, $32E, $2FC, $2D0, $2A8, $283, $261, $243, $226, $20B,
    $7A4, $700, $670, $5F2, $584, $524, $4CC, $47E, $43A, $3FA, $3C2, $38E, $35E, $332, $30A, $2E6);
  ReciprocalBase: array[0..31] of Integer = (
    $7FF800, $783800, $70EA00, $6A0800, $638800, $5D6200, $579000, $520800,
    $4CC800, $47CA00, $430800, $3E8000, $3A2C00, $360800, $321400, $2E4A00,
    $2AA800, $272C00, $23D600, $209E00, $1D8800, $1A9000, $17AE00, $14F800,
    $124400, $0FBE00, $0D3800, $0ADE00, $088400, $065000, $041C00, $020C00);
  ReciprocalDelta: array[0..31] of Integer = (
    $3E1, $3A7, $371, $340, $313, $2EA, $2C4, $2A0, $27F, $261, $245, $22A, $212, $1FB, $1E5, $1D1,
    $1BE, $1AC, $19B, $18B, $17C, $16E, $15B, $15B, $143, $143, $12D, $12D, $11A, $11A, $108, $106);
  ExponentUnit = Int64($0010000000000000);

function FloatEstimateBits(Bits: UInt64; SquareRoot: Boolean): UInt64;
begin
  var Sign := Bits and FloatSignBit;
  var Mantissa := Bits and (UInt64(ExponentUnit) - 1);
  var Exponent := Int64(Bits and FloatInfinityBits);
  if Bits and FloatMagnitudeMask = 0 then
    Exit(Sign or FloatInfinityBits);
  if Exponent = Int64(FloatInfinityBits) then
  begin
    if Mantissa <> 0 then
      Exit(Bits or FloatQuietBit);
    if not SquareRoot then
      Exit(Sign);
    if Sign = 0 then
      Exit(0);
    Exit(FloatInfinityBits or FloatQuietBit);
  end;
  if SquareRoot then
  begin
    if Sign <> 0 then
      Exit(FloatInfinityBits or FloatQuietBit);
    if Exponent = 0 then
    begin
      repeat
        Dec(Exponent, ExponentUnit);
        Mantissa := Mantissa shl 1;
      until Mantissa and UInt64(ExponentUnit) <> 0;
      Mantissa := Mantissa and (UInt64(ExponentUnit) - 1);
      Inc(Exponent, ExponentUnit);
    end;
    var Index := Integer((UInt64(Exponent and ExponentUnit) or Mantissa) shr 37);
    var Base := Index shr 11;
    var Estimate := SqrtBase[Base] - SqrtDelta[Base] * (Index and $7FF);
    Exponent := ($3FF * ExponentUnit - (Exponent - $3FE * ExponentUnit) div 2) and Int64(FloatInfinityBits);
    Result := UInt64(Exponent) or (UInt64(Estimate) shl 26);
  end
  else
  begin
    if Exponent < 895 * ExponentUnit then
      Exit(Sign or UInt64($47EFFFFFE0000000));
    if Exponent >= 1149 * ExponentUnit then
      Exit(Sign);
    var Index := Integer(Mantissa shr 37);
    var Base := Index shr 10;
    var Estimate := ReciprocalBase[Base] - (ReciprocalDelta[Base] * (Index and $3FF) + 1) div 2;
    Result := Sign or UInt64($7FD * ExponentUnit - Exponent) or (UInt64(Estimate) shl 29);
  end;
end;

procedure TGekko.CheckEnabledFloatException(CurrentPC: Cardinal);
begin
  if (FFPSCR and $40000000 <> 0) and (FMSR and MSRFloatingPointExceptions <> 0) then
  begin
    FPC := CurrentPC;
    EnterException($700);
    FSPR[27] := FSPR[27] or $00100000;
  end;
end;

procedure TGekko.UpdateFloatExceptions(Flags, CurrentPC: Cardinal);
begin
  Flags := Flags and FPSCRExceptionMask;
  if Flags and not FFPSCR <> 0 then
    FFPSCR := FFPSCR or $80000000;
  FFPSCR := (FFPSCR or Flags) and not Cardinal($60000000);
  if FFPSCR and FPSCRInvalidMask <> 0 then
    FFPSCR := FFPSCR or $20000000;
  if FFPSCR and (FFPSCR shr 22) and $F8 <> 0 then
    FFPSCR := FFPSCR or $40000000;
  CheckEnabledFloatException(CurrentPC);
end;

procedure TGekko.FloatEstimate(Instruction, CurrentPC: Cardinal);
begin
  var Op := Instruction shr 26;
  var RT := Integer(Instruction shr 21 and 31);
  var RB := Integer(Instruction shr 11 and 31);
  var SquareRoot := Instruction shr 1 and 31 = 26;
  var Paired := Op = 4;
  var Flags: Cardinal := 0;
  var ClearRound := False;
  var Bits: array[0..1] of UInt64;
  for var Lane := 0 to Ord(Paired) do
  begin
    var Source := DoubleBits(FFloat[RB, Lane]);
    var Magnitude := Source and FloatMagnitudeMask;
    if Magnitude = 0 then
      Flags := Flags or FPSCRZeroDivide
    else if Magnitude > FloatInfinityBits then
    begin
      if Source and FloatQuietBit = 0 then
        Flags := Flags or FPSCRSignalingNaN;
    end
    else if SquareRoot and (Source and FloatSignBit <> 0) then
      Flags := Flags or FPSCRInvalidSquareRoot;
    ClearRound := ClearRound or (Magnitude >= FloatInfinityBits) or (Flags <> 0);
    Bits[Lane] := FloatEstimateBits(Source, SquareRoot);
    if Paired and SquareRoot then
      if Bits[Lane] and FloatMagnitudeMask < FloatInfinityBits then
      begin
        var Inexact, RoundedUp: Boolean;
        Bits[Lane] := SingleLoadBits(GekkoRoundSingle(Bits[Lane], FFPSCR, Inexact, RoundedUp));
      end
      else if IsNaNBits(Bits[Lane]) then
        Bits[Lane] := Bits[Lane] and FloatSingleMask;
  end;
  if ClearRound then
    FFPSCR := FFPSCR and not Cardinal(FPSCRInexactAndRounded);
  if Flags <> 0 then
    UpdateFloatExceptions(Flags, CurrentPC);
  if Paired or
    (((Flags and FPSCRInvalidMask = 0) or (FFPSCR and FPSCRInvalidEnable = 0)) and
    ((Flags and FPSCRZeroDivide = 0) or (FFPSCR and FPSCRZeroDivideEnable = 0))) then
  begin
    SetDoubleBits(FFloat[RT, 0], Bits[0]);
    if Paired then
      SetDoubleBits(FFloat[RT, 1], Bits[1])
    else if not SquareRoot then
      SetDoubleBits(FFloat[RT, 1], Bits[0]);
    if Op = 63 then
      UpdateFloatResultClass(FFloat[RT, 0], DoubleMinimumNormal)
    else
      UpdateFloatResultClass(FFloat[RT, 0], SingleMinimumNormal);
  end;
  if Instruction and 1 <> 0 then
    FCR := (FCR and $F0FFFFFF) or ((FFPSCR shr 4) and $0F000000);
end;

function IsExactFloat(Instruction: Cardinal): Boolean;
begin
  var Op := Instruction shr 26;
  var XO := Instruction shr 1 and 1023;
  Result := (Op in [4, 59, 63]) and
    ((XO and 31 in [28..31]) or ((Op = 4) and (XO and 31 in [12..15, 25])) or
    ((Op = 59) and (XO and 31 = 25)) or ((Op = 63) and (XO = 12)));
end;

procedure TGekko.ExactFloat(Instruction, CurrentPC: Cardinal);
begin
  var Op := Instruction shr 26;
  var XO := Instruction shr 1 and 31;
  var RT := Integer(Instruction shr 21 and 31);
  var RA := Integer(Instruction shr 16 and 31);
  var RB := Integer(Instruction shr 11 and 31);
  var RC := Integer(Instruction shr 6 and 31);
  var SinglePrecision := Op <> 63;
  var RoundSingle := (Op = 63) and (XO = 12);
  var Paired := Op = 4;
  var MultiplyOnly := (XO in [12, 13, 25]) and not RoundSingle;
  var Bits: array[0..1] of UInt64;
  var Suppress := False;
  for var Lane := 0 to Ord(Paired) do
  begin
    var A := DoubleBits(FFloat[RA, Lane]);
    var B := DoubleBits(FFloat[RB, Lane]);
    var C := DoubleBits(FFloat[RC, Lane]);
    if Paired and (XO in [12..15]) then
      C := DoubleBits(FFloat[RC, XO and 1]);
    if MultiplyOnly then
      B := 0;
    if RoundSingle then
    begin
      A := 0;
      C := 0;
    end;
    var AMagnitude := A and FloatMagnitudeMask;
    var BMagnitude := B and FloatMagnitudeMask;
    var CMagnitude := C and FloatMagnitudeMask;
    var Flags: Cardinal := 0;
    var ClearRound := True;
    var Inexact, RoundedUp: Boolean;
    if (AMagnitude > FloatInfinityBits) or (BMagnitude > FloatInfinityBits) or (CMagnitude > FloatInfinityBits) then
    begin
      if IsSignalingNaNBits(A) or IsSignalingNaNBits(B) or IsSignalingNaNBits(C) then
        Flags := FPSCRSignalingNaN;
      Bits[Lane] := ArithmeticNaNBits(A, B, C);
    end
    else
    begin
      if XO in [28, 30] then
        B := B xor FloatSignBit;
      var ProductSign := (A xor C) and FloatSignBit;
      if ((AMagnitude = FloatInfinityBits) and (CMagnitude = 0)) or
        ((CMagnitude = FloatInfinityBits) and (AMagnitude = 0)) then
        Flags := FPSCRInvalidMultiply
      else if (AMagnitude = FloatInfinityBits) or (CMagnitude = FloatInfinityBits) then
      begin
        if (BMagnitude = FloatInfinityBits) and (B and FloatSignBit <> ProductSign) then
          Flags := FPSCRInvalidAdd;
        Bits[Lane] := FloatInfinityBits or ProductSign;
      end
      else if BMagnitude = FloatInfinityBits then
        Bits[Lane] := B
      else
      begin
        ClearRound := False;
        if RoundSingle then
          Bits[Lane] := SingleLoadBits(GekkoRoundSingle(B, FFPSCR, Inexact, RoundedUp))
        else
        begin
          Bits[Lane] := GekkoFusedFinite(A, B, C, SinglePrecision, MultiplyOnly, FFPSCR, Inexact, RoundedUp);
          if SinglePrecision then
            Bits[Lane] := SingleLoadBits(Cardinal(Bits[Lane]));
        end;
        if RoundSingle then
        begin
          FFPSCR := FFPSCR and not Cardinal(FPSCRInexactAndRounded);
          if Inexact then
          begin
            Flags := FPSCRInexact;
            FFPSCR := FFPSCR or $20000;
          end;
          if RoundedUp then
            FFPSCR := FFPSCR or $40000;
        end
        else if (Op = 59) and (XO = 29) then
        begin
          FFPSCR := FFPSCR and not Cardinal(FPSCRInexactAndRounded);
          if Inexact then
            FFPSCR := FFPSCR or $20000;
        end;
      end;
      if Flags and FPSCRInvalidMask <> 0 then
        Bits[Lane] := FloatInfinityBits or FloatQuietBit;
    end;
    if ClearRound and (not MultiplyOnly or IsNaNBits(Bits[Lane])) then
      FFPSCR := FFPSCR and not Cardinal(FPSCRInexactAndRounded);
    if Flags <> 0 then
      UpdateFloatExceptions(Flags, CurrentPC);
    if (Flags and FPSCRInvalidMask <> 0) and (FFPSCR and FPSCRInvalidEnable <> 0) and not Paired then
      Suppress := True;
    if IsNaNBits(Bits[Lane]) then
    begin
      if SinglePrecision or RoundSingle then
        Bits[Lane] := Bits[Lane] and FloatSingleMask;
      if (Op = 59) and (XO = 29) and not Suppress then
        FFPSCR := FFPSCR or $20000;
    end
    else if XO in [30, 31] then
      Bits[Lane] := Bits[Lane] xor FloatSignBit;
  end;
  if not Suppress then
  begin
    SetDoubleBits(FFloat[RT, 0], Bits[0]);
    if Paired then
      SetDoubleBits(FFloat[RT, 1], Bits[1])
    else if (Op = 59) or RoundSingle then
      SetDoubleBits(FFloat[RT, 1], Bits[0]);
    if SinglePrecision or RoundSingle then
      UpdateFloatResultClass(FFloat[RT, 0], SingleMinimumNormal)
    else
      UpdateFloatResultClass(FFloat[RT, 0], DoubleMinimumNormal);
  end;
  if Instruction and 1 <> 0 then
    FCR := (FCR and $F0FFFFFF) or ((FFPSCR shr 4) and $0F000000);
end;

function TGekko.BinaryFloat(Mode: Cardinal; A, B: UInt64; SinglePrecision: Boolean; CurrentPC: Cardinal; out Raises: Cardinal): UInt64;
begin
  var AMagnitude := A and FloatMagnitudeMask;
  var BMagnitude := B and FloatMagnitudeMask;
  var AInfinity := AMagnitude = FloatInfinityBits;
  var BInfinity := BMagnitude = FloatInfinityBits;
  var Sign := (A xor B) and FloatSignBit;
  Raises := 0;
  var ClearRound := False;
  if (AMagnitude > FloatInfinityBits) or (BMagnitude > FloatInfinityBits) then
  begin
    if IsSignalingNaNBits(A) or IsSignalingNaNBits(B) then
      Raises := FPSCRSignalingNaN;
    Result := ArithmeticNaNBits(A, B, 0);
    ClearRound := True;
  end
  else
  begin
    var Inexact, RoundedUp: Boolean;
    var RoundMode := FFPSCR and 7;
    if SinglePrecision then
      RoundMode := RoundMode and 3;
    case Mode of
      18:
        if ((AMagnitude = 0) and (BMagnitude = 0)) or (AInfinity and BInfinity) then
        begin
          if AInfinity then
            Raises := FPSCRInvalidInfinityDivide
          else
            Raises := FPSCRInvalidZeroDivide;
          Result := FloatInfinityBits or FloatQuietBit;
        end
        else if BMagnitude = 0 then
        begin
          Raises := FPSCRZeroDivide;
          Result := Sign or FloatInfinityBits;
        end
        else if AInfinity then
          Result := Sign or FloatInfinityBits
        else if BInfinity then
          Result := Sign
        else
          Result := GekkoDivideFinite(A, B, RoundMode);
      20, 21:
        begin
          if Mode = 20 then
            B := B xor FloatSignBit;
          ClearRound := AInfinity or BInfinity;
          if AInfinity and BInfinity and ((A xor B) and FloatSignBit <> 0) then
          begin
            Raises := FPSCRInvalidAdd;
            Result := FloatInfinityBits or FloatQuietBit;
          end
          else if AInfinity then
            Result := A
          else if BInfinity then
            Result := B
          else
            Result := GekkoFusedFinite(A, B, UInt64($3FF0000000000000), False, False,
              RoundMode, Inexact, RoundedUp);
        end;
    else
      if (AInfinity and (BMagnitude = 0)) or (BInfinity and (AMagnitude = 0)) then
      begin
        Raises := FPSCRInvalidMultiply;
        Result := FloatInfinityBits or FloatQuietBit;
      end
      else if AInfinity or BInfinity then
        Result := Sign or FloatInfinityBits
      else
        Result := GekkoFusedFinite(A, 0, B, False, True, RoundMode, Inexact, RoundedUp);
    end;

    if SinglePrecision and (Result and FloatMagnitudeMask < FloatInfinityBits) then
      Result := SingleLoadBits(GekkoRoundSingle(Result, FFPSCR, Inexact, RoundedUp));
  end;
  if SinglePrecision and IsNaNBits(Result) then
    Result := Result and FloatSingleMask;
  if ClearRound or IsNaNBits(Result) then
    FFPSCR := FFPSCR and not Cardinal(FPSCRInexactAndRounded);
  if Raises <> 0 then
    UpdateFloatExceptions(Raises, CurrentPC);
end;

procedure TGekko.FloatInstruction(Instruction, CurrentPC: Cardinal);
var
  Value: Double;
begin
  var Op := Instruction shr 26;
  var RT := Integer(Instruction shr 21 and 31);
  var RA := Integer(Instruction shr 16 and 31);
  var RB := Integer(Instruction shr 11 and 31);
  var RC := Integer(Instruction shr 6 and 31);
  var ExtendedOp := Integer(Instruction shr 1 and 1023);
  if not ((Op = 4) and (ExtendedOp = 1014)) and not CheckFloatingPoint(CurrentPC) then
    Exit;
  if IsFloatEstimate(Instruction) then
  begin
    FloatEstimate(Instruction, CurrentPC);
    Exit;
  end;
  if IsExactFloat(Instruction) then
  begin
    ExactFloat(Instruction, CurrentPC);
    Exit;
  end;
  if ((Op = 63) and (ExtendedOp in [0, 32])) or
    ((Op = 4) and (ExtendedOp in [0, 32, 64, 96])) then
  begin
    var Lane := (ExtendedOp shr 6) and 1;
    var A := FFloat[RA, Lane];
    var B := FFloat[RB, Lane];
    var Flag: Cardinal;
    var ABits := DoubleBits(A);
    var BBits := DoubleBits(B);
    if IsNaNBits(ABits) or IsNaNBits(BBits) then
    begin
      Flag := 1;
      var Signaling := IsSignalingNaNBits(ABits) or IsSignalingNaNBits(BBits);
      var Flags := Cardinal(Ord(Signaling)) * FPSCRSignalingNaN;
      if (ExtendedOp and 32 <> 0) and (not Signaling or (FFPSCR and FPSCRInvalidEnable = 0)) then
        Flags := Flags or FPSCRInvalidCompare;
      if Flags <> 0 then
        UpdateFloatExceptions(Flags, CurrentPC);
    end
    else if A < B then
      Flag := 8
    else if A > B then
      Flag := 4
    else
      Flag := 2;
    var Shift := 28 - (RT and 28);
    FCR := (FCR and not (Cardinal(15) shl Shift)) or (Flag shl Shift);
    FFPSCR := (FFPSCR and not Cardinal($F000)) or (Flag shl 12);
    Exit;
  end;
  if (Op = 4) and (ExtendedOp = 1014) then
  begin
    DataCacheInstruction(dccZeroLocked, Base(RA) + FRegisters[RB], CurrentPC);
    Exit;
  end
  else if (Op = 4) and (ExtendedOp = 72) then
  begin
    Move(FFloat[RB], FFloat[RT], SizeOf(FFloat[RT]));
  end
  else if (Op = 4) and ((ExtendedOp = 40) or (ExtendedOp = 136) or (ExtendedOp = 264)) then
    for var Lane := 0 to 1 do
    begin
      var Bits := DoubleBits(FFloat[RB, Lane]);
      case ExtendedOp of
        40:
          Bits := Bits xor $8000000000000000;
        136:
          Bits := Bits or $8000000000000000;
        264:
          Bits := Bits and $7FFFFFFFFFFFFFFF;
      end;
      SetDoubleBits(FFloat[RT, Lane], Bits);
    end
  else if (Op = 4) and ((ExtendedOp = 528) or (ExtendedOp = 560) or
    (ExtendedOp = 592) or (ExtendedOp = 624)) then
  begin
    var A := DoubleBits(FFloat[RA, (ExtendedOp shr 6) and 1]);
    var B := DoubleBits(FFloat[RB, (ExtendedOp shr 5) and 1]);
    SetDoubleBits(FFloat[RT, 0], A);
    SetDoubleBits(FFloat[RT, 1], B);
  end
  else if (Op = 4) and (ExtendedOp and 31 in [10, 11]) then
  begin
    var Lane := ExtendedOp and 1;
    var Flags: Cardinal;
    var Sum := BinaryFloat(21, DoubleBits(FFloat[RA, 0]), DoubleBits(FFloat[RB, 1]),
      True, CurrentPC, Flags);
    var CopyBits := DoubleBits(FFloat[RC, Lane xor 1]);
    if CopyBits and FloatMagnitudeMask < FloatInfinityBits then
    begin
      var Inexact, RoundedUp: Boolean;
      CopyBits := SingleLoadBits(GekkoRoundSingle(CopyBits, FFPSCR, Inexact, RoundedUp));
    end
    else if IsNaNBits(CopyBits) then
      CopyBits := (CopyBits or FloatQuietBit) and FloatSingleMask;
    SetDoubleBits(FFloat[RT, Lane xor 1], CopyBits);
    SetDoubleBits(FFloat[RT, Lane], Sum);
    UpdateFloatResultClass(FFloat[RT, Lane], SingleMinimumNormal);
  end
  else if (Op = 63) and not (ExtendedOp and 31 in [18, 20, 21, 23, 25, 28, 29, 30, 31]) then
    case ExtendedOp of
      14, 15:
        begin
          Value := FFloat[RB, 0];
          var Bits := DoubleBits(Value);
          var Flags: Cardinal := 0;
          var Converted := Low(Integer);
          FFPSCR := FFPSCR and not Cardinal(FPSCRInexactAndRounded);
          if IsNaNBits(Bits) then
          begin
            Flags := FPSCRInvalidConversion;
            if Bits and FloatQuietBit = 0 then
              Flags := Flags or FPSCRSignalingNaN;
          end
          else if Value >= 2147483648.0 then
          begin
            Flags := FPSCRInvalidConversion;
            Converted := High(Integer);
          end
          else if Value <= -2147483649.0 then
            Flags := FPSCRInvalidConversion
          else
          begin
            var Integral := Trunc(Value);
            if ExtendedOp = 14 then
              case FFPSCR and 3 of
                0:
                  begin
                    var Fraction := Abs(Value - Integral);
                    if (Fraction > 0.5) or ((Fraction = 0.5) and Odd(Integral)) then
                      Inc(Integral, 1 - 2 * Ord(Value < 0));
                  end;
                2:
                  if Value > Integral then
                    Inc(Integral);
                3:
                  if Value < Integral then
                    Dec(Integral);
              end;
            if (Integral < Low(Integer)) or (Integral > High(Integer)) then
            begin
              Flags := FPSCRInvalidConversion;
              Converted := Integer(EnsureRange(Integral, Low(Integer), High(Integer)));
            end
            else
            begin
              Converted := Integer(Integral);
              if Value <> Converted then
              begin
                Flags := FPSCRInexact;
                FFPSCR := FFPSCR or $20000;
                if Abs(Integral) > Abs(Value) then
                  FFPSCR := FFPSCR or $40000;
              end;
            end;
          end;
          if Flags <> 0 then
            UpdateFloatExceptions(Flags, CurrentPC);
          if (Flags and FPSCRInvalidMask = 0) or (FFPSCR and FPSCRInvalidEnable = 0) then
          begin
            var Encoded := UInt64($FFF8000000000000) or Cardinal(Converted);
            if (Converted = 0) and (Bits and FloatSignBit <> 0) then
              Encoded := Encoded or UInt64($100000000);
            SetDoubleBits(FFloat[RT, 0], Encoded);
          end;
        end;
      38:
        begin
          var Bit := Cardinal($80000000) shr RT;
          if Bit and FPSCRExceptionMask <> 0 then
            UpdateFloatExceptions(Bit, CurrentPC)
          else
          begin
            FFPSCR := FFPSCR or Bit;
            UpdateFloatExceptions(0, CurrentPC);
          end;
        end;
      40:
        SetDoubleBits(FFloat[RT, 0], DoubleBits(FFloat[RB, 0]) xor FloatSignBit);
      64:
        begin
          var SourceShift := 28 - (RA and 28);
          var DestShift := 28 - (RT and 28);
          var Field := (FFPSCR shr SourceShift) and $F;
          FCR := (FCR and not (Cardinal($F) shl DestShift)) or (Field shl DestShift);
          // Read-to-clear exception flags, followed by the two derived summary flags.
          FFPSCR := FFPSCR and not ((Cardinal($F) shl SourceShift) and ($80000000 or FPSCRExceptionMask));
          UpdateFloatExceptions(0, CurrentPC);
          Exit;
        end;
      70:
        begin
          FFPSCR := FFPSCR and not (Cardinal($80000000) shr RT);
          UpdateFloatExceptions(0, CurrentPC);
        end;
      72:
        SetDoubleBits(FFloat[RT, 0], DoubleBits(FFloat[RB, 0]));
      134:
        begin
          var Shift := 28 - (RT and 28);
          FFPSCR := (FFPSCR and not (Cardinal(15) shl Shift)) or ((Instruction shr 12 and 15) shl Shift);
          UpdateFloatExceptions(0, CurrentPC);
        end;
      136:
        SetDoubleBits(FFloat[RT, 0], DoubleBits(FFloat[RB, 0]) or FloatSignBit);
      264:
        SetDoubleBits(FFloat[RT, 0], DoubleBits(FFloat[RB, 0]) and FloatMagnitudeMask);
      583:
        FFloat[RT, 0] := DoubleFromBits($FFF8000000000000 or FFPSCR);
      711:
        begin
          var Mask: Cardinal := 0;
          for var Field := 0 to 7 do
            if Instruction and (Cardinal(1) shl (24 - Field)) <> 0 then
              Mask := Mask or (Cardinal($F0000000) shr (Field * 4));
          FFPSCR := (FFPSCR and not Mask) or (Cardinal(DoubleBits(FFloat[RB, 0])) and Mask);
          UpdateFloatExceptions(0, CurrentPC);
        end;
    else
      Unsupported(Instruction, CurrentPC);
    end
  else
  begin
    var WriteResult := True;
    var Paired := Op = 4;
    var Mode := ExtendedOp and 31;
    if not (Mode in [18, 20, 21, 23, 25]) then
    begin
      Unsupported(Instruction, CurrentPC);
      Exit;
    end;
    for var Lane := 0 to Ord(Paired) do
    begin
      var A := DoubleBits(FFloat[RA, Lane]);
      var B := DoubleBits(FFloat[RB, Lane]);
      if Mode = 23 then
      begin
        if not IsNaNBits(A) and ((A and FloatSignBit = 0) or (A and FloatMagnitudeMask = 0)) then
          B := DoubleBits(FFloat[RC, Lane]);
        SetDoubleBits(FFloat[RT, Lane], B);
        Continue;
      end;
      if Mode = 25 then
        B := DoubleBits(FFloat[RC, Lane]);
      var Flags: Cardinal;
      var Bits := BinaryFloat(Mode, A, B, Op <> 63, CurrentPC, Flags);
      if not Paired and (((Flags and FPSCRInvalidMask <> 0) and (FFPSCR and FPSCRInvalidEnable <> 0)) or
        ((Flags and FPSCRZeroDivide <> 0) and (FFPSCR and FPSCRZeroDivideEnable <> 0))) then
      begin
        WriteResult := False;
        Break;
      end;
      SetDoubleBits(FFloat[RT, Lane], Bits);
    end;
    if WriteResult and (Op = 59) then
      SetDoubleBits(FFloat[RT, 1], DoubleBits(FFloat[RT, 0]));
    if WriteResult and (ExtendedOp and 31 <> 23) then
      if Op = 63 then
        UpdateFloatResultClass(FFloat[RT, 0], DoubleMinimumNormal)
      else
        UpdateFloatResultClass(FFloat[RT, 0], SingleMinimumNormal);
  end;
  if Instruction and 1 <> 0 then
    FCR := (FCR and $F0FFFFFF) or ((FFPSCR shr 4) and $0F000000);
end;

procedure TGekko.EnableFloatingPoint;
begin
  FMSR := FMSR or MSRFloatingPoint;
end;

function TGekko.CheckFloatingPoint(CurrentPC: Cardinal): Boolean;
begin
  Result := FMSR and MSRFloatingPoint <> 0;
  if not Result then
  begin
    // SRR0 points to the instruction that the OS will retry after restoring its FPU context.
    FPC := CurrentPC;
    EnterException($800);
  end;
end;

procedure TGekko.EnterException(Vector: Cardinal);
begin
  FSPR[26] := FPC;
  FSPR[27] := FMSR and SavedMSRMask;
  FMSR := FMSR and not Cardinal(ExceptionMSRClear);
  if FMSR and $40 <> 0 then
    Vector := Vector or $FFF00000;
  FPC := Vector;
end;

procedure TGekko.EnterDataStorageException(InstructionPC: Cardinal; Fault: EGekkoDataStorage);
begin
  FPC := InstructionPC;
  FSPR[19] := Fault.Address;
  FSPR[18] := Fault.Status;
  EnterException($300);
end;

procedure TGekko.TrapInstruction(Instruction, CurrentPC: Cardinal);
begin
  var A := FRegisters[Instruction shr 16 and 31];
  var B: Cardinal;
  if Instruction shr 26 = 3 then
    B := SignedField(Instruction, 16)
  else
    B := FRegisters[Instruction shr 11 and 31];
  var Options := Instruction shr 21 and 31;
  if ((Options and $10 <> 0) and (Integer(A) < Integer(B))) or
    ((Options and $08 <> 0) and (Integer(A) > Integer(B))) or
    ((Options and $04 <> 0) and (A = B)) or
    ((Options and $02 <> 0) and (A < B)) or
    ((Options and $01 <> 0) and (A > B)) then
  begin
    FPC := CurrentPC;
    EnterException($700);
    FSPR[27] := FSPR[27] or $20000;
  end;
end;

procedure TGekko.StringTransfer(Instruction, CurrentPC: Cardinal);
begin
  var XO := Instruction shr 1 and 1023;
  var RegisterIndex := Integer(Instruction shr 21 and 31);
  var Index := Integer(Instruction shr 11 and 31);
  var Address := Base(Integer(Instruction shr 16 and 31));
  var Count := Index;
  if (XO = 533) or (XO = 661) then
  begin
    Inc(Address, FRegisters[Index]);
    Count := Integer(FXER and $7F);
  end
  else if Count = 0 then
    Count := 32;
  if FMSR and 1 <> 0 then
  begin
    FSPR[19] := Address;
    FPC := CurrentPC;
    EnterException($600);
    Exit;
  end;
  if (XO = 533) or (XO = 597) then
    for var ByteIndex := 0 to Count - 1 do
    begin
      var Target := (RegisterIndex + ByteIndex div 4) and 31;
      if ByteIndex and 3 = 0 then
        FRegisters[Target] := 0;
      FRegisters[Target] := FRegisters[Target] or
        (Cardinal(ReadData8(Address + Cardinal(ByteIndex))) shl (24 - (ByteIndex and 3) * 8));
    end
  else
    for var ByteIndex := 0 to Count - 1 do
    begin
      var Source := (RegisterIndex + ByteIndex div 4) and 31;
      WriteData8(Address + Cardinal(ByteIndex), Byte(FRegisters[Source] shr (24 - (ByteIndex and 3) * 8)));
    end;
end;

procedure TGekko.Step;
begin
  FExecutingInstruction := True;
  try
    ExecuteGuestInstruction(1);
  finally
    FExecutingInstruction := False;
  end;
end;

// A fetched entry may require a new slot or a rebind. Keep the
// uncommon path out of the dispatcher used by cold instructions.
function TGekko.DispatchFetched(CurrentPC, Physical, I: Cardinal; Cacheable: Boolean; Remaining: Integer): Integer;
begin
  var NativePhysical: Cardinal;
  var ITLB := Default(TGekkoITLBAccess);
  var Generation: PUInt64 := nil;
  var Expected: UInt64 := 0;
  var Cached := Cacheable and (FSPR[HID0] and InstructionCacheEnable <> 0) and
    (FLastInstructionLine <> nil) and (FLastInstructionLine^.Tag = Physical and $7FFFFFE0) and
    TryNativeInstructionAddress(CurrentPC, NativePhysical, ITLB) and (NativePhysical = Physical);
  if Cached then
  begin
    // Derive the generation pointer only on a dispatcher fallback. Native
    // line transitions need to publish just the last instruction line.
    var CacheSet := Integer(Physical shr 5 and $7F);
    var Way := (NativeInt(FLastInstructionLine) - NativeInt(@FInstructionCache[CacheSet, 0])) div SizeOf(TInstructionLine);
    Generation := @FInstructionGeneration[CacheSet, Way];
    Expected := Generation^;
  end
  else
    ITLB := Default(TGekkoITLBAccess);
  var Block := FNativeCache.Slot(CurrentPC);
  var Monitor := MonitorControl;
  if (Block^.MonitorControl <> Monitor) or (Block^.EntryPC <> CurrentPC) or (Block^.EntryPhysical <> Physical) or
    (Block^.EntryInstruction <> I) or
    (((Block^.EntryLine.Generation <> Generation) or (Block^.EntryLine.Expected <> Expected) or
    (Block^.EntryLine.ITLB.NextWay <> ITLB.NextWay) or (Block^.EntryLine.ITLB.Replacement <> ITLB.Replacement)) and
    not RebindNativeBlock(Block, Generation, ITLB)) then
  begin
    Block^ := Default(TNativeBlock);
    Block^.EntryPC := CurrentPC;
    Block^.MonitorControl := Monitor;
    Block^.SingleStepMonitor := NeedsSingleStepMonitor(I, Monitor);
    Block^.EntryPhysical := Physical;
    Block^.EntryInstruction := I;
    Block^.EntryLine.Generation := Generation;
    Block^.EntryLine.Expected := Expected;
    Block^.EntryLine.ITLB := ITLB;
  end;
  Result := RunNativeChain(Remaining, Block);
end;

function TGekko.ExecuteGuestInstruction(Remaining: Integer): Integer;
begin
  if FTicks >= FDecrementerDeadline then
  begin
    Inc(FDecrementerDeadline, UInt64($100000000) * 12);
    FDecrementerPending := True;
  end;
  if FExternalInterrupt and (FMSR and $8000 <> 0) then
    EnterException($500)
  else if FPerformancePending and (FMSR and $8000 <> 0) then
  begin
    FPerformancePending := False;
    EnterException($F00);
  end
  else if FDecrementerPending and (FMSR and $8000 <> 0) then
  begin
    FDecrementerPending := False;
    EnterException($900);
  end;
  var CurrentPC := FPC;
  if CurrentPC and 3 <> 0 then
    raise EGekkoInstruction.CreateFmt('Unaligned Gekko instruction address %.8x', [CurrentPC]);
  // Count entries, not every word on the interpreter's straight-line path.
  // Otherwise all suffixes of a hot block can reach the threshold together.
  var CanRunNative := (Remaining > 1) and (FNativeCache <> nil) and
    (CurrentPC <> FInterpretedFallthrough) and FNativeCache.ShouldCompile(CurrentPC, Remaining);
  if CanRunNative then
    FInterpretedFallthrough := High(Cardinal);
  var TriedNative := False;
  if CanRunNative and (FSPR[HID0] and InstructionCacheEnable <> 0) then
  begin
    var Entry: PNativeBlock;
    if FindNativeEntry(Entry) then
    begin
      TriedNative := True;
      Result := RunNativeChain(Remaining, Entry);
      if Result <> 0 then
        Exit;
    end;
  end;
  var Physical, Fault, Attributes: Cardinal;
  if (FMSR and MSRInstructionRelocation <> 0) and DirectRAMBlock(CurrentPC, FirstIBAT) then
  begin
    Physical := CurrentPC and $0FFFFFFF;
    Attributes := 2;
  end
  else if not FMMU.TranslateInstruction(CurrentPC, Physical, Fault, Attributes) then
  begin
    EnterException($400);
    FSPR[27] := FSPR[27] or Fault;
    Inc(FTicks);
    Exit(1);
  end;
  var Cacheable := Attributes and CacheInhibit = 0;
  var I: Cardinal;
  if Cacheable then
    I := FetchInstruction(Physical)
  else
    I := FBus.Read32(Physical);
  if CanRunNative and not TriedNative then
  begin
    Result := DispatchFetched(CurrentPC, Physical, I, Cacheable, Remaining);
    if Result <> 0 then
      Exit;
  end;
  Result := 0;
  var Cycles: Cardinal := 0;
  try
    repeat
      Inc(Result);
      Inc(FPC, 4);
      // Record PC + 4 before a taken branch or exception changes the PC.
      FInterpretedFallthrough := FPC;
      // Before JIT admission, these one-cycle integer instructions need no
      // decoded record or privilege check.
      var Op := I shr 26;
      if Op in [14, 15, 16, 18] then
      begin
        Cycles := 1;
        Inc(FTicks);
        var RT := Integer(I shr 21 and 31);
        var RA := Integer(I shr 16 and 31);
        if Op <= 15 then
        begin
          var Imm := Cardinal(Integer(SmallInt(Word(I))));
          if Op = 15 then
            Imm := Imm shl 16;
          FRegisters[RT] := Base(RA) + Imm;
        end
        else
        begin
          if I and 1 <> 0 then
            FLR := FPC;
          if (Op = 18) or BranchCondition(RT, RA) then
          begin
            if Op = 16 then
              FPC := SignedField(I and $FFFC, 16)
            else
              FPC := SignedField(I and $03FFFFFC, 26);
            if I and 2 = 0 then
              Inc(FPC, CurrentPC);
          end;
        end;
      end
      // D-form loads and stores need only the raw word. Paired transfers
      // still go through the general decoder for their HID2 checks.
      else if Op in [32..55] then
      begin
        if Op in [46, 47] then
          Cycles := GekkoInstructionCycles(I)
        else
          Cycles := 1;
        Inc(FTicks, Cycles);
        ExecuteImmediateMemory(I, CurrentPC);
      end
      // Keep the privilege check in ExecuteDecoded for opcode 31 in
      // problem state. Floating-point availability is checked by the handler.
      else if ((Op = 31) and (FMSR and MSRProblemState = 0)) or (Op in [59, 63]) then
      begin
        Cycles := GekkoInstructionCycles(I);
        Inc(FTicks, Cycles);
        if Op = 31 then
          Extended(I, CurrentPC)
        else
          FloatInstruction(I, CurrentPC);
      end
      else
      begin
        var Decoded: TGekkoDecodedOpcode;
        if FInterpreterCache <> nil then
        begin
          var Line: PGekkoInstructionWords := nil;
          if Cacheable and (FSPR[HID0] and InstructionCacheEnable <> 0) and (FLastInstructionLine <> nil) and
            (FLastInstructionLine^.Tag = Physical and $7FFFFFE0) then
            Line := @FLastInstructionLine^.Words;
          Decoded := FInterpreterCache.Decode(Physical, I, Line);
        end
        else
          Decoded := DecodeGekkoOpcode(I);
        Cycles := Decoded.Cycles;
        Inc(FTicks, Cycles);
        ExecuteDecoded(Decoded, CurrentPC);
      end;
      if PerformanceMonitoring then
        UpdatePerformanceMonitor(I, Cycles);

      // Only sequential fallthrough skips native admission. Stop at
      // the same interrupt, budget and device boundaries as RunUntil.
      if (Result >= Remaining) or (FTicks >= FRunDeadline) or (FTicks >= FDecrementerDeadline) or
        (FPC <> FInterpretedFallthrough) or
        ((FMSR and $8000 <> 0) and (FExternalInterrupt or FPerformancePending or FDecrementerPending)) then
        Exit;
      // Recheck the live mapping and tag after every instruction. A
      // cache hit on the last line needs no LRU or TLB update.
      if (FMSR and MSRInstructionRelocation = 0) or (FSPR[HID0] and InstructionCacheEnable = 0) or
        (FLastInstructionLine = nil) or not DirectRAMBlock(FPC, FirstIBAT) then
        Exit;
      CurrentPC := FPC;
      Physical := CurrentPC and $0FFFFFFF;
      if (Physical >= $01800000) or (FLastInstructionLine^.Tag <> Physical and $7FFFFFE0) then
        Exit;
      I := FLastInstructionLine^.Words[Physical shr 2 and 7];
      Cacheable := True;
    until False;
  except
    on E: EGekkoDataStorage do
    begin
      EnterDataStorageException(CurrentPC, E);
      if PerformanceMonitoring then
        UpdatePerformanceMonitor(I, Cycles);
    end;
  end;
end;

procedure TGekko.ExecuteImmediateMemory(Instruction, CurrentPC: Cardinal);
begin
  var Op := Instruction shr 26;
  var RT := Integer(Instruction shr 21 and 31);
  var RA := Integer(Instruction shr 16 and 31);
  var S := FRegisters[RT];
  var Address := Base(RA) + Cardinal(Integer(SmallInt(Word(Instruction))));
  case Op of
    32..45:
      begin
        case Op of
          32, 33:
            FRegisters[RT] := ReadData32(Address);
          34, 35:
            FRegisters[RT] := ReadData8(Address);
          36, 37:
            WriteData32(Address, S);
          38, 39:
            WriteData8(Address, Byte(S));
          40, 41:
            FRegisters[RT] := ReadData16(Address);
          42, 43:
            FRegisters[RT] := Cardinal(SmallInt(ReadData16(Address)));
          44, 45:
            WriteData16(Address, Word(S));
        end;
        if Odd(Op) then
          FRegisters[RA] := Address;
      end;
    46, 47:
      begin
        for var Reg := RT to 31 do
        begin
          if Op = 46 then
            FRegisters[Reg] := ReadData32(Address)
          else
            WriteData32(Address, FRegisters[Reg]);
          Inc(Address, 4);
        end;
      end;
    48..55:
      begin
        if not CheckFloatingPoint(CurrentPC) then
          Exit;
        case Op of
          48, 49:
            begin
              var Bits := SingleLoadBits(ReadData32(Address));
              SetDoubleBits(FFloat[RT, 0], Bits);
              SetDoubleBits(FFloat[RT, 1], Bits);
            end;
          50, 51:
            begin
              var Bits := UInt64(ReadData32(Address)) shl 32;
              Bits := Bits or ReadData32(Address + 4);
              SetDoubleBits(FFloat[RT, 0], Bits);
            end;
          52, 53:
            WriteData32(Address, SingleStoreBits(FFloat[RT, 0], False));
          54, 55:
            begin
              var Bits := DoubleBits(FFloat[RT, 0]);
              WriteData32(Address, Cardinal(Bits shr 32));
              WriteData32(Address + 4, Cardinal(Bits));
            end;
        end;
        if Odd(Op) then
          FRegisters[RA] := Address;
      end;
    56, 57, 60, 61:
      PairedTransfer(Instruction, CurrentPC);
  end;
end;

procedure TGekko.ExecuteDecoded(const Instruction: TGekkoDecodedOpcode; CurrentPC: Cardinal);
var
  Value, Target: Cardinal;
begin
  var I := Instruction.WordValue;
  var Op := Instruction.Opcode;
  var Required := RequiredHID2(Op);
  if FSPR[HID2] and Required <> Required then
  begin
    EnterProgramException(CurrentPC, ProgramIllegal);
    Exit;
  end;
  if (FMSR and MSRProblemState <> 0) and RequiresSupervisor(I) then
  begin
    EnterProgramException(CurrentPC, ProgramPrivileged);
    Exit;
  end;
  var RT := Instruction.RT;
  var RA := Instruction.RA;
  var RB := Instruction.RB;
  var Imm := Instruction.Immediate;
  var S := FRegisters[RT];
  var A := FRegisters[RA];
  case Op of
    3:
      TrapInstruction(I, CurrentPC);
    4:
      if I and $7F in [$0C, $0E, $4C, $4E] then
        PairedTransfer(I, CurrentPC)
      else
        FloatInstruction(I, CurrentPC);
    59, 63:
      FloatInstruction(I, CurrentPC);
    7:
      FRegisters[RT] := Cardinal(Int64(Integer(A)) * Integer(Imm));
    8, 12, 13:
      begin
        var Wide: UInt64;
        if Op = 8 then
          Wide := UInt64(not A) + Imm + 1
        else
          Wide := UInt64(A) + Imm;
        FXER := (FXER and not XER_CA) or (Cardinal(Wide shr 32) shl 29);
        FRegisters[RT] := Cardinal(Wide);
        if Op = 13 then
          Compare(0, Cardinal(Wide), 0, True);
      end;
    10:
      Compare(RT shr 2, A, I and $FFFF, False);
    11:
      Compare(RT shr 2, A, Imm, True);
    17:
      EnterException($C00);
    19:
      case I shr 1 and 1023 of
        0:
          begin
            var Shift := 28 - (RT and 28);
            var Source := 28 - (RA and 28);
            FCR := (FCR and not (Cardinal(15) shl Shift)) or (((FCR shr Source) and 15) shl Shift);
          end;
        16, 528:
          begin
            if I shr 1 and 1023 = 16 then
              Target := FLR
            else
              Target := FCTR;
            if I and 1 <> 0 then
              FLR := FPC;
            if BranchCondition(RT, RA) then
              FPC := Target and not Cardinal(3);
          end;
        50:
          begin
            FPC := FSPR[26] and not Cardinal(3);
            FMSR := FSPR[27] and SavedMSRMask;
          end;
        33:
          SetCRBit(RT, not (CRBit(RA) or CRBit(RB)));
        129:
          SetCRBit(RT, CRBit(RA) and not CRBit(RB));
        150:
          ;
        193:
          SetCRBit(RT, CRBit(RA) xor CRBit(RB));
        225:
          SetCRBit(RT, not (CRBit(RA) and CRBit(RB)));
        257:
          SetCRBit(RT, CRBit(RA) and CRBit(RB));
        289:
          SetCRBit(RT, CRBit(RA) = CRBit(RB));
        417:
          SetCRBit(RT, CRBit(RA) or not CRBit(RB));
        449:
          SetCRBit(RT, CRBit(RA) or CRBit(RB));
      else
        Unsupported(I, CurrentPC);
      end;
    20, 21, 23:
      begin
        var Shift := RB;
        if Op = 23 then
          Shift := Integer(FRegisters[RB] and 31);
        var Mask := RotateMask(Integer(I shr 6 and 31), Integer(I shr 1 and 31));
        Value := RotateLeft(S, Shift) and Mask;
        if Op = 20 then
          Value := Value or (A and not Mask);
        FRegisters[RA] := Value;
        if I and 1 <> 0 then
          Compare(0, Value, 0, True);
      end;
    24:
      FRegisters[RA] := S or (I and $FFFF);
    25:
      FRegisters[RA] := S or (I shl 16);
    26:
      FRegisters[RA] := S xor (I and $FFFF);
    27:
      FRegisters[RA] := S xor (I shl 16);
    28, 29:
      begin
        if Op = 29 then
          Value := S and (I shl 16)
        else
          Value := S and (I and $FFFF);
        FRegisters[RA] := Value;
        Compare(0, Value, 0, True);
      end;
    31:
      Extended(I, CurrentPC);
    56, 57, 60, 61:
      ExecuteImmediateMemory(I, CurrentPC);
  else
    Unsupported(I, CurrentPC);
  end;
end;

function TGekko.SkipIdleLoop(Instructions: Integer): Integer;
const
  MinIdleInstructions = 12;
  ExternalInterruptEnabled = $8000;
  BranchToSelf = $48000000;
begin
  Result := 0;
  var Control := MonitorControl;
  if (Control and $C000 <> 0) or (Instructions < MinIdleInstructions) or (FTicks >= FDecrementerDeadline) or
    ((FExternalInterrupt or FDecrementerPending or FPerformancePending) and (FMSR and ExternalInterruptEnabled <> 0)) or
    (FSPR[HID0] and InstructionCacheEnable = 0) or (FPC and 3 <> 0) then
    Exit;
  var Available := FDecrementerDeadline - FTicks;
  if Available < UInt64(Instructions) then
    Instructions := Integer(Available);
  if Instructions < MinIdleInstructions then
    Exit;

  var Instruction: Cardinal;
  if not PeekCachedInstruction(FPC, Instruction) then
    Exit;
  if Instruction = BranchToSelf then
  begin
    // Execute the first branch to retain the instruction-cache access.
    Step;
    if FTicks >= FRunDeadline then
      Exit(1);
    Instructions := 1 + Integer(Min(UInt64(Instructions - 1), FRunDeadline - FTicks));
    Inc(FTicks, Instructions - 1);
    if Control <> 0 then
      CountPerformanceEvents(Control, Instructions - 1, 0, 0);
    Exit(Instructions);
  end;

  var Head := FPC;
  case Instruction shr 26 of
    32:
      ;
    10, 11:
      Dec(Head, 4);
    16:
      begin
        if Instruction and $FFFF <> $FFF8 then
          Exit;
        Dec(Head, 8);
      end;
  else
    Exit;
  end;

  // A candidate is a non-updating word load, an immediate compare of that word,
  // and a CR-only conditional branch back to the load. Look at cached words
  // without fetching or changing instruction-cache replacement state.
  var Load, Comparison, Branch: Cardinal;
  if not PeekCachedInstruction(Head, Load) or (Load shr 26 <> 32) or
    not PeekCachedInstruction(Head + 4, Comparison) or not (Comparison shr 26 in [10, 11]) or
    not PeekCachedInstruction(Head + 8, Branch) or (Branch shr 26 <> 16) or
    (Branch and $FFFF <> $FFF8) or not (Branch shr 21 and 30 in [4, 12]) then
    Exit;
  var Target := Integer(Load shr 21 and 31);
  var AddressReg := Integer(Load shr 16 and 31);
  if (Comparison shr 16 and 31 <> Cardinal(Target)) or
    (Branch shr 18 and 7 <> Comparison shr 23 and 7) or
    ((AddressReg <> 0) and (AddressReg = Target)) then
    Exit;

  // Only fold a poll when translation cannot change the DTLB or cause an
  // exception, and MEM1 cannot change independently of the CPU and scheduler.
  var Effective := Base(AddressReg) + SignedField(Load, 16);
  var Physical := Effective;
  if FMSR and MSRDataRelocation <> 0 then
  begin
    var Fault: Cardinal;
    if (LockedCacheEnabled and (Effective and $FFFFC000 = $E0000000)) or
      not FMMU.TranslateBAT(Effective, False, False, Physical, Fault) or (Fault <> 0) then
      Exit;
  end;
  if not FBus.IsStableRAMWord(Physical) then
    Exit;

  // The guest may be partway through the loop when a device changes its word.
  // Finish that iteration, then run one complete load/compare/branch before skipping.
  if Head <> FPC then
  begin
    Result := Integer((Head + 12 - FPC) div 4);
    for var Index := 1 to Result do
      Step;
    if FPC <> Head then
      Exit;
  end;
  for var Index := 1 to 3 do
    Step;
  Inc(Result, 3);
  if (FPC = Head) and (FTicks < FRunDeadline) then
  begin
    // The device scheduler runs between batches. Stop at the decrementer boundary
    // or at the last whole iteration so the remaining instructions step normally.
    var Budget := Min(UInt64(Instructions - Result), FRunDeadline - FTicks);
    var Skipped := Integer(Budget div 3 * 3);
    Inc(FTicks, Skipped);
    if Control <> 0 then
      // Each skipped iteration retires one load, one compare and one branch.
      CountPerformanceEvents(Control, Skipped, Skipped div 3, 0);
    Inc(Result, Skipped);
  end;
end;

procedure TGekko.SetNativeLockedCache(Cache: PGekkoLockedCache);
begin
  if FNativeLockedCache = Cache then
    Exit;
  FNativeLockedCache := Cache;
  ClearNativeCode;
end;

procedure TGekko.SetBufferedRAM(const Reader: TGekkoBufferedRead; const Writer: TGekkoBufferedWrite; Gather: TGekkoTimedGather);
begin
  if Assigned(FTimedGather) <> Assigned(Gather) then
    ClearNativeCode;
  FTimedGather := Gather;
  FBufferedRead := Reader;
  FBufferedWrite := Writer;
end;

procedure TGekko.SetNativeRAMBarrier(Barrier: PGameCubeRAMRange; Overlap: TGekkoRAMOverlap);
begin
  FNativeRAMOverlap := Overlap;
  if FNativeRAMBarrier = Barrier then
    Exit;
  FNativeRAMBarrier := Barrier;
  ClearNativeCode;
end;

procedure TGekko.SetNativeRAMVersions(Versions: PUInt64; AllowCacheWriteback: Boolean);
begin
  AllowCacheWriteback := AllowCacheWriteback and (Versions <> nil);
  if (FNativeRAMVersions = Versions) and (FNativeCacheWriteback = AllowCacheWriteback) then
    Exit;
  FNativeRAMVersions := Versions;
  FNativeCacheWriteback := AllowCacheWriteback;
  ClearNativeCode;
end;

procedure TGekko.ClearNativeCode;
begin
  if FNative = nil then
    Exit;
  // This dispatch hint is local to the JIT and is never part of a snapshot.
  FInterpretedFallthrough := High(Cardinal);
  FNativeCache.Clear;
  FillChar(FNativeIndirectLinks, SizeOf(FNativeIndirectLinks), 0);
  {$IFDEF GC_FASTMEM_ARENA}
  if FFastmem.Arena <> nil then
    FFastmem.Arena.ClearFaultSites(FNative.Base);
  {$ENDIF}
  FNativeEntry := FNative.Here;
  FNative.EnterJump;
  FNative.Flush;
end;

procedure TGekko.SetNativeRAMAccess(Access: PByte);
begin
  if FNativeRAMAccess = Access then
    Exit;
  FNativeRAMAccess := Access;
  ClearNativeCode;
end;

procedure TGekko.SetNativeRAMSection(Section: NativeUInt);
begin
  {$IFDEF GC_FASTMEM_ARENA}
  if FFastmem <> nil then
  begin
    FFastmem.SetSection(Section);
    ClearNativeCode;
  end;
  {$ENDIF}
end;

function TGekko.NativeBlockAddressesValid(Block: PNativeBlock): Boolean;
begin
  for var Index := 0 to Integer(Block^.LineCount) - 1 do
    if (Block^.Lines[Index].Generation = nil) or
      (Block^.Lines[Index].Generation^ <> Block^.Lines[Index].Expected) then
      Exit(False);
  Result := (Block^.LineCount = 0) or
    (((Block^.HashedLines = 0) or (Block^.InstructionEpoch = FMMU.InstructionGenerationAddress^)) and
    (Block^.LinkEpoch = FNativeLinkEpoch) and
    (Block^.InstructionMode = (FMSR and (MSRInstructionRelocation or MSRProblemState))));
end;

procedure TGekko.BindNativeLine(out Line: TNativeLineDependency; CacheSet, Way: Integer; const ITLB: TGekkoITLBAccess);
begin
  Line.CacheLine := @FInstructionCache[CacheSet, Way];
  Line.Generation := @FInstructionGeneration[CacheSet, Way];
  Line.Expected := Line.Generation^;
  Line.LRU := @FInstructionLRU[CacheSet];
  Line.ClearLRU := GekkoCacheTouch($FF, Way);
  Line.SetLRU := GekkoCacheTouch(0, Way);
  Line.ITLB := ITLB;
end;

procedure TGekko.EmitNativeBoundLine(Line: PNativeLineDependency; Hashed: Boolean; PC: Cardinal; Miss: TJitLabel; BindingInT6: Boolean);
begin
  // Each compiled fetch follows the way currently bound to this guest line.
  if not BindingInT6 then
    FNative.Move(jw64, JT6, JImm(NativeInt(Line)));
  if Miss >= 0 then
    FNative.Branch(jcEq, jw64, JMem(jrT6, NativeInt(@Line^.CacheLine) - NativeInt(Line)), JImm(0), Miss);
  if Hashed then
  begin
    FNative.Move(jw64, JT1, JMem(jrT6, NativeInt(@Line^.ITLB.NextWay) - NativeInt(Line)));
    FNative.Move(jw8, JT0, JMem(jrT6, NativeInt(@Line^.ITLB.Replacement) - NativeInt(Line)));
    FNative.Move(jw8, JMem(jrT1, 0), JT0);
  end;
  var LastLine := JMem(jrSelf, NativeInt(@FLastInstructionLine) - NativeInt(Self));
  var SameLine := FNative.NewLabel;
  FNative.Move(jw64, JT1, JMem(jrT6, NativeInt(@Line^.CacheLine) - NativeInt(Line)));
  // Linked transitions normally cross a line. Touching the current way
  // again is idempotent and avoids a load and branch in these bridges.
  if not BindingInT6 then
    FNative.Branch(jcEq, jw64, LastLine, JT1, SameLine);
  FNative.Move(jw64, LastLine, JT1);
  // Bits 5..11 index the same set before and after address translation.
  var LRU := JMem(jrSelf, NativeInt(@FInstructionLRU[(PC shr 5) and $7F]) - NativeInt(Self));
  FNative.Move(jw8, JT0, LRU);
  {$IFDEF CPUARM64}
  // AArch64 has byte loads but no byte register ALU. LDRB zero-extends
  // both masks and the LRU value, so the 32-bit operations stay in range.
  FNative.Move(jw8, JT1, JMem(jrT6, NativeInt(@Line^.ClearLRU) - NativeInt(Line)));
  FNative.Alu(jaAnd, jw32, JT0, JT1);
  FNative.Move(jw8, JT1, JMem(jrT6, NativeInt(@Line^.SetLRU) - NativeInt(Line)));
  FNative.Alu(jaOr, jw32, JT0, JT1);
  {$ELSE}
  FNative.Alu(jaAnd, jw8, JT0, JMem(jrT6, NativeInt(@Line^.ClearLRU) - NativeInt(Line)));
  FNative.Alu(jaOr, jw8, JT0, JMem(jrT6, NativeInt(@Line^.SetLRU) - NativeInt(Line)));
  {$ENDIF}
  FNative.Move(jw8, LRU, JT0);
  FNative.Bind(SameLine);
end;

function SameInstructionWords(A, B: PCardinal; Count: Integer): Boolean; inline;
begin
  // Each validated fragment is contained within a single eight-word line.
  {$IFDEF CPUX64}
  if Count = 1 then
    Exit(A^ = B^);
  if Count >= 2 then
  begin
    if PUInt64(A)^ <> PUInt64(B)^ then
      Exit(False);
    if Count > 4 then
    begin
      if PUInt64(PByte(A) + 8)^ <> PUInt64(PByte(B) + 8)^ then
        Exit(False);
      if (Count > 6) and (PUInt64(PByte(A) + 16)^ <> PUInt64(PByte(B) + 16)^) then
        Exit(False);
    end;
    Exit(PUInt64(PByte(A) + (Count - 2) * 4)^ = PUInt64(PByte(B) + (Count - 2) * 4)^);
  end;
  {$ENDIF}
  Result := CompareMem(A, B, Count * SizeOf(Cardinal));
end;

function TGekko.RebindNativeBlock(Block: PNativeBlock; Generation: PUInt64; const ITLB: TGekkoITLBAccess): Boolean;
var
  Bindings: array[0..NativeMaxLines - 2] of TNativeLineDependency;
begin
  if (Generation = nil) or (Block^.EntryLine.Generation = nil) or (Block^.Code = nil) then
    Exit(False);
  if (ITLB.NextWay <> nil) <> (Block^.HashedLines and 1 <> 0) then
    Exit(False);

  // Keep the compiled body when a line is refilled with the same guest
  // instructions. Internal fetch boundaries use the new cache-way binding.
  var EntryITLB := ITLB; // ITLB may refer to the entry we are about to rebind.
  var InstructionIndex := 0;
  var WordIndex := Integer(Block^.EntryPC shr 2 and (InstructionLineWords - 1));
  var Count := Min(Integer(Block^.Count), InstructionLineWords - WordIndex);
  if not SameInstructionWords(@Block^.Words[0], @FLastInstructionLine^.Words[WordIndex], Count) then
    Exit(False);
  // With the same BAT mapping, native code checks each following line
  // on first use. Rebinding only the entry preserves those fetch boundaries.
  if (Block^.HashedLines = 0) and (Block^.LinkEpoch = FNativeLinkEpoch) and
    (Block^.InstructionMode = (FMSR and (MSRInstructionRelocation or MSRProblemState))) then
  begin
    var EntryTag := FLastInstructionLine^.Tag;
    BindNativeLine(Block^.EntryLine, (EntryTag shr 5) and $7F, FindCachedInstructionWay(EntryTag), EntryITLB);
    Exit(True);
  end;
  Inc(InstructionIndex, Count);
  var Address := (Block^.EntryPC and not Cardinal(31)) + 32;
  FillChar(Bindings, SizeOf(Bindings), 0);
  for var Index := 0 to Integer(Block^.LineCount) - 1 do
  begin
    var Physical: Cardinal;
    var Access: TGekkoITLBAccess;
    if not TryNativeInstructionAddress(Address, Physical, Access) then
      Break;
    var Tag := Physical and $7FFFFFE0;
    var Way := FindCachedInstructionWay(Tag);
    if Way < 0 then
      Break;
    if (Access.NextWay <> nil) <> (Block^.HashedLines and (2 shl Index) <> 0) then
      Exit(False);
    BindNativeLine(Bindings[Index], (Tag shr 5) and $7F, Way, Access);
    var Cached := PInstructionLine(Bindings[Index].CacheLine);
    Count := Min(Integer(Block^.Count) - InstructionIndex, InstructionLineWords);
    if not SameInstructionWords(@Block^.Words[InstructionIndex], @Cached^.Words[0], Count) then
      Exit(False);
    Inc(InstructionIndex, Count);
    Inc(Address, 32);
  end;
  var Tag := FLastInstructionLine^.Tag;
  BindNativeLine(Block^.EntryLine, (Tag shr 5) and $7F, FindCachedInstructionWay(Tag), EntryITLB);
  for var Index := 0 to Integer(Block^.LineCount) - 1 do
    Block^.Lines[Index] := Bindings[Index];
  Block^.InstructionEpoch := FMMU.InstructionGenerationAddress^;
  Block^.LinkEpoch := FNativeLinkEpoch;
  Block^.InstructionMode := FMSR and (MSRInstructionRelocation or MSRProblemState);
  Result := True;
end;

function NativeIndexedMemory(XO: Cardinal): Integer;
begin
  case XO of
    23, 534:
      Result := 32;
    55:
      Result := 33;
    87:
      Result := 34;
    119:
      Result := 35;
    151, 662:
      Result := 36;
    183:
      Result := 37;
    215:
      Result := 38;
    247:
      Result := 39;
    279, 790:
      Result := 40;
    311:
      Result := 41;
    343:
      Result := 42;
    375:
      Result := 43;
    407, 918:
      Result := 44;
    439:
      Result := 45;
    535:
      Result := 48;
    567:
      Result := 49;
    599:
      Result := 50;
    631:
      Result := 51;
    663:
      Result := 52;
    695:
      Result := 53;
    727:
      Result := 54;
    759:
      Result := 55;
    983:
      Result := 52;
  else
    Result := 0;
  end;
end;

function IsNativeFloat(Op, XO: Cardinal): Boolean;
begin
  case Op of
    4:
      Result := (XO in [0, 32, 40, 64, 72, 96, 136]) or (XO = 264) or
        (XO = 528) or (XO = 560) or (XO = 592) or (XO = 624) or
        (XO and 31 in [10..15, 18, 20, 21, 23..25, 28..31]);
    59:
      Result := XO and 31 in [18, 20, 21, 24, 25, 28..31];
  else
    Result := (XO in [0, 12, 14, 15, 26, 32, 38, 40, 64, 70, 72, 134, 136]) or (XO = 264) or
      (XO = 583) or (XO = 711) or (XO and 31 in [18, 20, 21, 23, 25, 28..31]);
  end;
end;

function IsPairedIndexed(Instruction: Cardinal): Boolean;
begin
  Result := (Instruction shr 26 = 4) and (Instruction and $7F in [$0C, $0E, $4C, $4E]);
end;

function NativeSPRIndex(Instruction: Cardinal): Integer;
begin
  Result := Integer((Instruction shr 6 and $3E0) or (Instruction shr 16 and 31));
end;

function IsFusedArithmetic(Instruction: Cardinal): Boolean;
begin
  var Op := Instruction shr 26;
  var Mode := Instruction shr 1 and 31;
  Result := ((Op in [4, 59, 63]) and (Mode in [28..31])) or ((Op = 4) and (Mode in [14, 15]));
end;

function IsSingleMultiply(Instruction: Cardinal): Boolean; inline;
begin
  var Op := Instruction shr 26;
  var Mode := Instruction shr 1 and 31;
  Result := ((Op = 59) and (Mode = 25)) or ((Op = 4) and (Mode in [12, 13, 25]));
end;

function ChangesNativeMSR(Instruction: Cardinal): Boolean; inline;
begin
  var Op := Instruction shr 26;
  var XO := Instruction shr 1 and 1023;
  Result := (Op = 17) or ((Op = 19) and (XO = 50)) or ((Op = 31) and (XO = 146));
end;

function EndsNativeState(Instruction: Cardinal): Boolean;
begin
  var Op := Instruction shr 26;
  var XO := Instruction shr 1 and 1023;
  var Spr := NativeSPRIndex(Instruction);
  Result := (IsFloatEstimate(Instruction) and (Op <> 63)) or
    (Op in [3, 17]) or ((Op = 19) and (XO = 50)) or
    ((Op = 4) and (XO = 1014)) or ((Op = 31) and
    ((XO in [4, 146]) or (XO = 306) or (XO = 470) or (XO = 533) or
    (XO = 597) or (XO = 661) or (XO = 725) or (XO = 982) or
    ((XO = 467) and ((Spr = 22) or (Spr = 284) or (Spr = 285) or (Spr = TGekko.MMCR0) or (Spr = TGekko.MMCR1)))));
end;

function TGekko.AnalyzeNativeBlock(WordIndex: Integer; var Candidate: TNativeBlock; out Instructions: TNativeInstructions): Integer;

  function IsNative(Instruction: Cardinal): Boolean;
  begin
    var Op := Instruction shr 26;
    var XO := Instruction shr 1 and 1023;
    case Op of
      4, 59, 63:
        Result := IsPairedIndexed(Instruction) or IsNativeFloat(Op, XO) or IsFloatEstimate(Instruction) or
          ((Op = 4) and (XO = 1014));
      3, 7, 8, 10..18, 20, 21, 23..29, 32..57, 60, 61:
        Result := True;
      19:
        Result := (XO in [0, 16, 33, 50, 129, 150, 193, 225]) or (XO = 257) or (XO = 289) or
          (XO = 417) or (XO = 449) or (XO = 528);
      31:
        case XO of
          0, 4, 11, 19, 20, 24, 26, 28, 32, 54, 60, 75, 83, 86, 124, 144, 146, 150, 246, 278, 284, 306, 316, 412, 444, 470, 476, 512, 533, 536, 566, 597, 598, 661, 725, 792, 824, 854, 922, 954, 982, 1014:
            Result := True;
          339, 371:
            Result := Instruction and 1 = 0;
          467:
            begin
              var SPR := NativeSPRIndex(Instruction);
              Result := (Instruction and 1 = 0) and (SPR <> WPAR) and (SPR <> 923) and
                ((SPR < FirstIBAT) or (SPR > FirstDBAT + 7));
            end;
        else
          Result := (NativeIndexedMemory(XO) <> 0) or
            ((XO and 511 in [8, 10, 40, 104, 136, 138, 200, 202, 232, 234, 235]) or
            (XO and 511 = 266) or (XO and 511 = 459) or (XO and 511 = 491));
        end;
    else
      Result := False;
    end;
  end;

begin
  // An uncached fetch must observe writes to the next instruction. Compile
  // the word already fetched and validate it at every entry.
  if (Candidate.EntryLine.Generation = nil) or Candidate.SingleStepMonitor then
  begin
    Instructions[0] := Candidate.EntryInstruction;
    Exit(Ord(IsNative(Instructions[0])));
  end;
  // A native block may cross resident I-cache lines. Never fetch ahead from RAM:
  // a store in the block can change the bytes a later cache miss would observe.
  var Count := 0;
  var Line := FLastInstructionLine;
  var WordInLine := WordIndex;
  while True do
  begin
    if WordInLine = InstructionLineWords then
    begin
      if Candidate.LineCount = Length(Candidate.Lines) then
        Break;
      var NextPC := FPC + Cardinal(Count * 4);
      var Physical: Cardinal;
      var ITLB: TGekkoITLBAccess;
      if not TryNativeInstructionAddress(NextPC, Physical, ITLB) then
      begin
        Candidate.WaitForLine := True;
        Break;
      end;
      var Tag := Physical and $7FFFFFE0;
      var Way := FindCachedInstructionWay(Tag);
      if Way < 0 then
      begin
        Candidate.WaitForLine := True;
        Break;
      end;
      var CacheSet := (Tag shr 5) and $7F;
      Line := @FInstructionCache[CacheSet, Way];
      if not IsNative(Line^.Words[0]) or NeedsSingleStepMonitor(Line^.Words[0], Candidate.MonitorControl) then
        Break;
      BindNativeLine(Candidate.Lines[Candidate.LineCount], CacheSet, Way, ITLB);
      if ITLB.NextWay <> nil then
        Candidate.HashedLines := Candidate.HashedLines or (2 shl Candidate.LineCount);
      Inc(Candidate.LineCount);
      WordInLine := 0;
    end;
    var Instruction := Line^.Words[WordInLine];
    if not IsNative(Instruction) or NeedsSingleStepMonitor(Instruction, Candidate.MonitorControl) then
      Break;
    Instructions[Count] := Instruction;
    Inc(Count);
    Inc(WordInLine);
    if EndsNativeState(Instruction) or (Instruction shr 26 in [16, 18]) or ((Instruction shr 26 = 19) and
      ((Instruction shr 1 and 1023 = 16) or (Instruction shr 1 and 1023 = 528))) then
      Break;
  end;
  if Count = 0 then
    Exit(0);
  var EndInstruction := Instructions[Count - 1];
  var EndOp := EndInstruction shr 26;
  Candidate.IsLoop := (EndInstruction and 2 = 0) and
    (((EndOp = 16) and (Integer(SignedField(EndInstruction and $FFFC, 16)) = -4 * (Count - 1))) or
    ((EndOp = 18) and (Integer(SignedField(EndInstruction and $03FFFFFC, 26)) = -4 * (Count - 1))));
  Result := Count;
end;

procedure TGekko.CompileNativeBlock(WordIndex: Integer; Block: PNativeBlock);
begin
  var Entry := Block^;
  try
    EmitNativeBlock(WordIndex, Block);
  except
    on EJitBufferOverflow do
    begin
      // An expanded block can exceed its reservation at the end of the arena.
      // Drop the incomplete code and all links before starting with a fresh arena.
      ClearNativeCode;
      Block^ := Entry;
      EmitNativeBlock(WordIndex, Block);
    end;
  end;
end;

type
  TNativeWritebackContext = record
    CPU: TGekko;
    RAM: PByte;
  end;

function NativeLinePending(CPU: TGekko; Address: Cardinal): Boolean; inline;
begin
  // The bounding interval can span unrelated pages between queued EFB
  // copies. Query the actual rows only when the interval test hits.
  Result := (CPU.FNativeRAMBarrier <> nil) and CPU.FNativeRAMBarrier^.Intersects(Address, GekkoCacheLineSize) and
    (not Assigned(CPU.FNativeRAMOverlap) or CPU.FNativeRAMOverlap(Address, GekkoCacheLineSize));
end;

function NativeCacheWriteTarget(CPU: TGekko; RAM: PByte; Address: Cardinal): PByte; inline;
begin
  Result := nil;
  if CPU.FNativeCacheWriteback and CPU.FNativeDirectRAM and
    (UInt64(Address) + GekkoCacheLineSize <= CPU.FNativeRAMSize) and (CPU.FNativeRAMAccess <> nil) and
    (CPU.FNativeRAMAccess[Address shr GameCubeMIPageShift] and GameCubeRAMWrite <> 0) and
    not NativeLinePending(CPU, Address) then
    Result := RAM + Address;
end;

procedure MarkNativeCacheWriteback(CPU: TGekko; Address: Cardinal); inline;
begin
  var Version := PUInt64(PByte(CPU.FNativeRAMVersions) + (Address shr GameCubeRAMPageShift) * SizeOf(UInt64));
  if Version^ <> 0 then
    Inc(Version^);
end;

function NativeEvictCacheLine(Context: Pointer; Address: Cardinal; const Data: TGekkoBusCacheLine): Boolean;
begin
  var Args: ^TNativeWritebackContext := Context;
  var CPU := Args^.CPU;
  if not CPU.FNativeDirectRAM and Assigned(CPU.FBufferedWrite) and CPU.FNativeCacheWriteback and
    (UInt64(Address) + GekkoCacheLineSize <= CPU.FNativeRAMSize) and (CPU.FNativeRAMAccess <> nil) and
    (CPU.FNativeRAMAccess[Address shr GameCubeMIPageShift] and GameCubeRAMWrite <> 0) then
    Exit(CPU.FBufferedWrite(Address, @Data));
  var Target := NativeCacheWriteTarget(Args^.CPU, Args^.RAM, Address);
  Result := Target <> nil;
  if Result then
  begin
    Move(Data, Target^, SizeOf(Data));
    MarkNativeCacheWriteback(Args^.CPU, Address);
  end;
end;

// A BAT-mapped block can keep its translation when a guest instruction line
// moves to another way. Bind only the line the guest has just reached.
function GekkoNativeFetchLine(CPU: TGekko; Block: PNativeBlock; Index: Cardinal; RAM: PByte): Cardinal;
begin
  var PC := Block^.EntryPC + Index * 4;
  var Physical: Cardinal;
  var ITLB: TGekkoITLBAccess;
  // An unchanged BAT or real-mode entry also translates the rest of
  // its 4 KiB page. A boundary still needs the ordinary MMU probe.
  if ((PC xor Block^.EntryPC) < $1000) and (Block^.HashedLines = 0) and
    (Block^.LinkEpoch = CPU.FNativeLinkEpoch) and
    (Block^.InstructionMode = (CPU.FMSR and (MSRInstructionRelocation or MSRProblemState))) then
  begin
    Physical := Block^.EntryPhysical + Index * 4;
    ITLB := Default(TGekkoITLBAccess);
  end
  else if not CPU.TryNativeInstructionAddress(PC, Physical, ITLB) or (ITLB.NextWay <> nil) then
    Exit(0);
  var Tag := Physical and $7FFFFFE0;
  var CacheSet := Integer((Tag shr 5) and $7F);
  var Way := CPU.FindCachedInstructionWay(Tag);
  var First := Integer(Physical shr 2 and 7);
  var Count := Min(Integer(Block^.Count - Index), TGekko.InstructionLineWords - First);
  var Line: TGekko.PInstructionLine;
  var Fetched: TGekkoInstructionWords;
  var Words: PGekkoInstructionWords;
  if Way >= 0 then
    Words := @CPU.FInstructionCache[CacheSet, Way].Words
  else
  begin
    if (RAM = nil) or
      (CPU.FSPR[TGekko.HID0] and (TGekko.InstructionCacheLock or TGekko.InstructionCacheEnable) <> TGekko.InstructionCacheEnable) or
      (UInt64(Tag) + GekkoCacheLineSize > CPU.FNativeRAMSize) or
      ((CPU.FNativeRAMAccess <> nil) and (CPU.FNativeRAMAccess[Tag shr GameCubeMIPageShift] and GameCubeRAMRead = 0)) or
      (CPU.FNativeDirectRAM and NativeLinePending(CPU, Tag)) then
      Exit(0);
    var Bytes := PGekkoInstructionWords(RAM + Tag);
    if not CPU.FNativeDirectRAM then
    begin
      if not Assigned(CPU.FBufferedRead) then
        Exit(0);
      Bytes := PGekkoInstructionWords(CPU.FBufferedRead(Tag));
      if Bytes = nil then
        Exit(0);
    end;
    DecodeInstructionLine(Bytes, @Fetched);
    Words := @Fetched;
  end;
  if not SameInstructionWords(@Words^[First], @Block^.Words[Index], Count) then
  begin
    // Linked callers guard Code. The current call can still retire its
    // completed prefix before the host translates the changed instructions.
    Block^.Code := nil;
    Block^.Analyzed := False;
    Exit(0);
  end;
  if Way < 0 then
  begin
    Way := CPU.InstructionReplacementWay(CacheSet);
    Line := @CPU.FInstructionCache[CacheSet, Way];
    Line^.Tag := Tag;
    Line^.Words := Fetched;
    Inc(CPU.FInstructionGeneration[CacheSet, Way]);
  end
  else
    Line := @CPU.FInstructionCache[CacheSet, Way];
  var Binding: PNativeLineDependency;
  if Index = 0 then
    Binding := @Block^.EntryLine
  else
    Binding := @Block^.Lines[(Integer(Index) + Integer(Block^.EntryPC shr 2 and 7)) div 8 - 1];
  // A line can have been replaced in its original way. Only its
  // generation changes in that case, not the way or replacement masks.
  if Binding^.CacheLine = Line then
    Binding^.Expected := Binding^.Generation^
  else
    CPU.BindNativeLine(Binding^, CacheSet, Way, ITLB);
  if Index = 0 then
    Block^.EntryPhysical := Physical;
  CPU.FInstructionLRU[CacheSet] := GekkoCacheTouch(CPU.FInstructionLRU[CacheSet], Way);
  CPU.FLastInstructionLine := Line;
  Result := 1;
end;

function GekkoNativeSelectDataMode(CPU: TGekko): Cardinal;
begin
  if not CPU.FFastmem.SelectCachedDataMode(CPU.FMSR) then
    Exit(0);
  CPU.FNativeMappingMode := CPU.FMSR and (MSRDataRelocation or MSRProblemState);
  Result := 1;
end;

procedure EmitNativeDataModeGuard(Emitter: TJitAsm; CPU: TGekko; Fallback: TJitLabel);
begin
  var MSRValue := JMem(jrSelf, NativeInt(@CPU.FMSR) - NativeInt(CPU));
  var Ready := Emitter.NewLabel;
  Emitter.Move(jw32, JT0, MSRValue);
  Emitter.Alu(jaAnd, jw32, JT0, JImm(MSRDataRelocation or MSRProblemState));
  Emitter.Branch(jcEq, jw32, JT0, JMem(jrSelf, NativeInt(@CPU.FNativeMappingMode) - NativeInt(CPU)), Ready);
  Emitter.Call(@GekkoNativeSelectDataMode, [JReg(jrSelf)]);
  Emitter.Branch(jcEq, jw32, JT0, JImm(0), Fallback);
  Emitter.Bind(Ready);
end;

function GekkoNativeDataLine(CPU: TGekko; Address: Cardinal; RAM: PByte; Writing: Cardinal): PByte;
begin
  Result := CPU.FDCache.FindNativeLine(Address, Writing <> 0);
  if Result <> nil then
    Exit;
  var Tag := Address and not Cardinal(GekkoCacheLineSize - 1);
  if (UInt64(Tag) + GekkoCacheLineSize > CPU.FNativeRAMSize) or
    ((CPU.FNativeRAMAccess <> nil) and (CPU.FNativeRAMAccess[Tag shr GameCubeMIPageShift] and GameCubeRAMRead = 0)) or
    (CPU.FNativeDirectRAM and NativeLinePending(CPU, Tag)) then
    Exit(nil);
  var Source := RAM + Tag;
  if not CPU.FNativeDirectRAM then
  begin
    if not Assigned(CPU.FBufferedRead) then
      Exit(nil);
    Source := CPU.FBufferedRead(Tag);
    if Source = nil then
      Exit(nil);
  end;
  var HID := CPU.FSPR[TGekko.HID0];
  if HID and TGekko.DataCacheLock <> 0 then
    Exit(nil);
  if CPU.FNativeCacheWriteback then
  begin
    var Args: TNativeWritebackContext;
    Args.CPU := CPU;
    Args.RAM := RAM;
    Result := CPU.FDCache.RefillNativeLine(Address, Writing <> 0,
      HID and TGekko.DataCacheFlushAssist <> 0, Source, NativeEvictCacheLine, @Args);
  end
  else
    Result := CPU.FDCache.RefillNativeLine(Address, Writing <> 0,
      HID and TGekko.DataCacheFlushAssist <> 0, Source, nil, nil);
end;

// dcbz replaces an entire line without reading its previous contents.
// The cached alias covers only writable, contiguous MEM1 mappings. A
// dirty victim still has to pass the same ordering checks as a refill.
function GekkoNativeZeroLine(CPU: TGekko; Address: Cardinal; RAM: PByte): Cardinal;
const
  Zeros: array[0..GekkoCacheLineSize div SizeOf(UInt64) - 1] of UInt64 = (0, 0, 0, 0);
begin
  var Tag := (Address xor Cardinal(FastmemCachedAlias)) and not Cardinal(GekkoCacheLineSize - 1);
  if (UInt64(Tag) + GekkoCacheLineSize > PCardinal(CPU.FFastmem.CachedAliasBytesAddress)^) or
    (CPU.FSPR[TGekko.HID0] and (TGekko.DataCacheEnable or TGekko.DataCacheLock) <> TGekko.DataCacheEnable) then
    Exit(0);
  var Line := CPU.FDCache.FindNativeLine(Tag, True);
  if Line <> nil then
  begin
    FillChar(Line^, GekkoCacheLineSize, 0);
    Exit(1);
  end;
  var FlushAssist := CPU.FSPR[TGekko.HID0] and TGekko.DataCacheFlushAssist <> 0;
  if CPU.FNativeCacheWriteback then
  begin
    var Args: TNativeWritebackContext;
    Args.CPU := CPU;
    Args.RAM := RAM;
    Line := CPU.FDCache.RefillNativeLine(Tag, True, FlushAssist, @Zeros, NativeEvictCacheLine, @Args);
  end
  else
    Line := CPU.FDCache.RefillNativeLine(Tag, True, FlushAssist, @Zeros, nil, nil);
  Result := Ord(Line <> nil);
end;

function GekkoNativeCacheMaintenance(CPU: TGekko; Address, Operation: Cardinal; RAM: PByte): Cardinal;
begin
  // A direct target is safe only while Gekko owns MEM1. Otherwise try
  // the ordered write callback before falling back to the bus.
  var Target := NativeCacheWriteTarget(CPU, RAM, Address);
  var Wrote: Boolean;
  if not CPU.FNativeDirectRAM and Assigned(CPU.FBufferedWrite) then
  begin
    var Args: TNativeWritebackContext;
    Args.CPU := CPU;
    Args.RAM := RAM;
    Exit(Ord(CPU.FDCache.TryMaintainNative(Address, TGekkoDataCacheCommand(Operation), nil, Wrote,
          NativeEvictCacheLine, @Args)));
  end;
  Result := Ord(CPU.FDCache.TryMaintainNative(Address, TGekkoDataCacheCommand(Operation), Target, Wrote));
  if Wrote then
    MarkNativeCacheWriteback(CPU, Address);
end;

function GekkoNativeCachedPair(CPU: TGekko; Address, Writing: Cardinal): Cardinal;
begin
  // The split is valid only for two aligned words in the consecutive MEM1 BAT alias.
  if (Address and (GekkoCacheLineSize - 1) <> GekkoCacheLineSize - SizeOf(Cardinal)) or
    (UInt64(Address) + SizeOf(UInt64) > PCardinal(CPU.FFastmem.CachedAliasBytesAddress)^) then
    Exit(0);
  Result := Ord(CPU.FDCache.TransferResidentPair(Address, CPU.FNativePairData, Writing <> 0));
end;

// A burst becomes visible at the store's guest clock, including all
// completed loop iterations. The dispatcher will retire this prefix once.
function GekkoNativeGather(CPU: TGekko; Elapsed: Cardinal; RAM: PByte): Cardinal;
begin
  var Deadline := CPU.FRunDeadline;
  var Interrupt := CPU.FExternalInterrupt;
  try
    if not CPU.FTimedGather(CPU.FTicks + Elapsed) then
      Exit(0);
    // A published burst may change the next event or MEM1 ownership.
    // Leave after the store in that case, without committing it twice.
    if (CPU.FRunDeadline <> Deadline) or (CPU.FExternalInterrupt <> Interrupt) then
      Exit(2);
    var Size: Cardinal;
    if (CPU.FBus.GetExecutionRAM(Size, CPU.FNativeDirectRAM) <> RAM) or (Size <> CPU.FNativeRAMSize) then
      Exit(2);
    Result := 1;
  except
    // Do not unwind a Delphi exception through generated code. Retire
    // the prefix and propagate it from the dispatcher like a bus exit.
    CPU.FNativeGatherError := TObject(AcquireExceptionObject);
    Result := 2;
  end;
end;

procedure NativeExecuteFP(CPU: TGekko; Instruction, PCOffset, Kind: Cardinal);
begin
  // The emitter checks FP availability and FE0/FE1 before using this continuation.
  var CurrentPC := CPU.FPC + PCOffset;
  if Kind = 0 then
    CPU.FloatInstruction(Instruction, CurrentPC)
  else
    CPU.ExactFloat(Instruction, CurrentPC);
end;

procedure TGekko.EmitNativeBlock(WordIndex: Integer; Block: PNativeBlock);
const
  MemoryWidths: array[32..55] of Byte = (4, 4, 1, 1, 4, 4, 1, 1, 2, 2, 2, 2, 2, 2,
    0, 0, 4, 4, 8, 8, 4, 4, 8, 8);
  LogicOps: array[24..29] of TJitAlu = (jaOr, jaOr, jaXor, jaXor, jaAnd, jaAnd);
  CacheRegisters: array[0..3] of TJitReg = (jrS0, jrS1, jrS2, jrS3);
  T0: TJitOp = (Kind: okReg; Reg: jrT0);
  T1: TJitOp = (Kind: okReg; Reg: jrT1);
  T2: TJitOp = (Kind: okReg; Reg: jrT2);
  Retired: TJitOp = (Kind: okReg; Reg: jrT3);
  CycleBudget: TJitOp = (Kind: okReg; Reg: jrT5);
  Address: TJitOp = (Kind: okReg; Reg: jrT4);
var
  AsmCode: TJitAsm;
  Code: Pointer;
  Candidate: TNativeBlock;
  CR, XER, PC, LR, CTR, MSR, FPSCR, InstructionBudget: TJitOp;
  SlowPaths: array[0..NativeMaxLines * InstructionLineWords - 1] of TJitLabel;
  SlowOperations: array[0..High(SlowPaths)] of TNativeCacheOperation;
  CheckedFP: Boolean;
  FPResumes: array[0..High(SlowPaths)] of TJitLabel;
  GatherPaths, GatherResumes: array[0..High(SlowPaths)] of TJitLabel;
  FetchResumes: array[0..NativeMaxLines - 1] of TJitLabel;
  LineMissPaths: array[0..High(SlowPaths)] of TJitLabel;
  CachedMemory: array[0..High(SlowPaths)] of record
    CheckBAT, Hit, OtherWay, Uncached, Resume: TJitLabel;
    Width, Alignment: Integer;
    Writing, AllowUnaligned: Boolean;
  end;
  Instructions: TNativeInstructions;
  CyclePrefix: array[0..Length(Instructions)] of Cardinal;
  MemoryPrefix, FloatPrefix: array[0..Length(Instructions)] of Integer;
  Count: Integer;
  CachedData: Boolean;
  LoopStart: TJitLabel;
  GuestLocations: array[0..31] of TJitOp;
  CachedGuests: array[0..High(CacheRegisters)] of Integer;
  WrittenGuests: set of 0..31;
  CachedCount: Integer;
  {$IFDEF GC_FASTMEM_ARENA}
  FaultSites: array[0..High(SlowPaths)] of record
    Jump: NativeInt;
    Access: array[0..3] of Pointer;
  end;
  Arena: TGekkoFastmemArena;
  Recoverable: Boolean;
  {$ENDIF}

  procedure CheckFloatingPointEnabled(Slow: TJitLabel);
  begin
    // Changes to MSR end the native block. A disabled FP unit must
    // still fault on the first floating instruction, after its prefix.
    if not CheckedFP then
    begin
      AsmCode.BranchTest(jcEq, jw32, MSR, JImm(MSRFloatingPoint), Slow);
      CheckedFP := True;
    end;
  end;

  function GuestMemory(Index: Integer): TJitOp;
  begin
    Result := JMem(jrSelf, NativeInt(@FRegisters[Index]) - NativeInt(Self));
  end;

  function GuestReg(Index: Integer): TJitOp;
  begin
    Result := GuestLocations[Index];
  end;

  function FloatReg(Index, Lane: Integer): TJitOp;
  begin
    Result := JMem(jrSelf, NativeInt(@FFloat[Index, Lane]) - NativeInt(Self));
  end;

  function FloatScratch(Lane: Integer): TJitOp;
  begin
    Result := JMem(jrSelf, NativeInt(@FNativeFloatScratch[Lane]) - NativeInt(Self));
  end;

  procedure CacheGuestRegisters(KeepLoopRegisters: Boolean);
  var
    UseCounts: array[0..31] of Integer;

    procedure WriteGuest(Index: Integer);
    begin
      Inc(UseCounts[Index]);
      Include(WrittenGuests, Index);
    end;

  begin
    FillChar(UseCounts, SizeOf(UseCounts), 0);
    WrittenGuests := [];
    for var Index := 0 to Count - 1 do
    begin
      var Instruction := Instructions[Index];
      var Op := Instruction shr 26;
      var RT := Integer(Instruction shr 21 and 31);
      var RA := Integer(Instruction shr 16 and 31);
      var RB := Integer(Instruction shr 11 and 31);
      case Op of
        10, 11:
          Inc(UseCounts[RA]);
        7, 8, 12..15:
          begin
            if (Op <= 13) or (RA <> 0) then
              Inc(UseCounts[RA]);
            WriteGuest(RT);
          end;
        20, 21, 23..29:
          begin
            Inc(UseCounts[RT]);
            if Op = 20 then
              Inc(UseCounts[RA]);
            if Op = 23 then
              Inc(UseCounts[RB]);
            WriteGuest(RA);
          end;
        31:
          begin
            var XO := Instruction shr 1 and 1023;
            var Mem := NativeIndexedMemory(XO);
            if Mem <> 0 then
            begin
              if RA <> 0 then
                Inc(UseCounts[RA]);
              Inc(UseCounts[RB]);
              if Mem < 48 then
                if Mem in [36..39, 44, 45] then
                  Inc(UseCounts[RT])
                else
                  WriteGuest(RT);
              if Odd(Mem) then
                WriteGuest(RA);
            end
            else
              case XO of
                0, 32:
                  begin
                    Inc(UseCounts[RA]);
                    Inc(UseCounts[RB]);
                  end;
                19, 83, 339, 371:
                  WriteGuest(RT);
                20, 54, 86, 150, 470, 982, 1014:
                  begin
                    if RA <> 0 then
                      Inc(UseCounts[RA]);
                    Inc(UseCounts[RB]);
                    if XO = 20 then
                      WriteGuest(RT)
                    else if XO = 150 then
                      Inc(UseCounts[RT]);
                  end;
                306:
                  Inc(UseCounts[RB]);
                144, 146, 467:
                  Inc(UseCounts[RT]);
                4, 246, 278, 512, 533, 566, 597, 598, 661, 725, 854:
                  ;
                24, 26, 28, 60, 124, 284, 316, 412, 444, 476, 536, 792, 824, 922, 954:
                  begin
                    Inc(UseCounts[RT]);
                    case XO of
                      26, 824, 922, 954:
                        ;
                    else
                      Inc(UseCounts[RB]);
                    end;
                    WriteGuest(RA);
                  end;
              else
                Inc(UseCounts[RA]);
                if not (XO and 511 in [104, 200, 202, 232, 234]) then
                  Inc(UseCounts[RB]);
                WriteGuest(RT);
              end;
          end;
        32..45:
          begin
            if RA <> 0 then
              Inc(UseCounts[RA]);
            if Op in [36..39, 44, 45] then
              Inc(UseCounts[RT])
            else
              WriteGuest(RT);
            if Odd(Op) then
              WriteGuest(RA);
          end;
        46, 47:
          begin
            if RA <> 0 then
              Inc(UseCounts[RA]);
            for var Reg := RT to 31 do
              if Op = 46 then
                WriteGuest(Reg)
              else
                Inc(UseCounts[Reg]);
          end;
        4, 48..57, 60, 61:
          begin
            if (Op <> 4) or IsPairedIndexed(Instruction) or (Instruction shr 1 and 1023 = 1014) then
            begin
              if RA <> 0 then
                Inc(UseCounts[RA]);
              if Op = 4 then
                Inc(UseCounts[RB]);
              if Odd(Op) or (IsPairedIndexed(Instruction) and (Instruction and $40 <> 0)) then
                WriteGuest(RA);
            end;
          end;
      end;
    end;
    for var Index := 0 to High(GuestLocations) do
      GuestLocations[Index] := GuestMemory(Index);
    CachedCount := 0;
    for var Reg in CacheRegisters do
    begin
      var Best := -1;
      var Score := 2 - Ord(KeepLoopRegisters);
      for var Index := 0 to High(UseCounts) do
      begin
        var Cost := UseCounts[Index] * (1 + Ord(KeepLoopRegisters)) - Ord(Index in WrittenGuests);
        if Cost > Score then
        begin
          Score := Cost;
          Best := Index;
        end;
      end;
      if Best < 0 then
        Break;
      CachedGuests[CachedCount] := Best;
      Inc(CachedCount);
      GuestLocations[Best] := JReg(Reg);
      AsmCode.Move(jw32, GuestLocations[Best], GuestMemory(Best));
      UseCounts[Best] := 0;
    end;
  end;

  procedure TryNativeIndirect;
  begin
    var Fallback := AsmCode.NewLabel;
    if Candidate.ChangesMSR then
    begin
      var MSRValue := JMem(jrSelf, NativeInt(@FMSR) - NativeInt(Self));
      EmitNativeDataModeGuard(AsmCode, Self, Fallback);
      var Ready := AsmCode.NewLabel;
      AsmCode.BranchTest(jcEq, jw32, MSRValue, JImm($8000), Ready);
      AsmCode.Branch(jcNe, jw8, JMem(jrSelf, NativeInt(@FNativeInterruptPending) - NativeInt(Self)), JImm(0), Fallback);
      AsmCode.Bind(Ready);
    end;
    // The branch or exception return has selected and aligned its destination.
    AsmCode.Move(jw32, JT0, PC);
    AsmCode.Alu(jaAdd, jw32, JT0, JImm(Count * 4));

    AsmCode.Move(jw32, JT2, JT0);
    AsmCode.Shift(jsShr, jw32, jrT2, 2);
    AsmCode.Move(jw32, JT1, JT0);
    AsmCode.Shift(jsShr, jw32, jrT1, 10);
    AsmCode.Alu(jaXor, jw32, JT2, JT1);
    AsmCode.Alu(jaAnd, jw32, JT2, JImm(NativeIndirectSlots - 1));
    AsmCode.Shift(jsShl, jw32, jrT2, 3 + Ord(SizeOf(Pointer) = 8));
    AsmCode.Alu(jaAdd, jw64, JT2, JReg(jrSelf));
    AsmCode.Branch(jcNe, jw32, JT0,
      JMem(jrT2, NativeInt(@FNativeIndirectLinks[0].PC) - NativeInt(Self)), Fallback);
    AsmCode.Move(jw64, JT6, JMem(jrT2, NativeInt(@FNativeIndirectLinks[0].Bridge) - NativeInt(Self)));
    AsmCode.Branch(jcEq, jw64, JT6, JImm(0), Fallback);
    AsmCode.Move(jw32, JT4, JImm(Candidate.Cycles));
    AsmCode.Move(jw32, JT5, JImm(Count));
    AsmCode.JumpIndirect(JT6);
    AsmCode.Bind(Fallback);
  end;

  procedure CountMonitorPrefix(Advance: Integer);

    procedure CountEvent(RegisterIndex: Integer; Amount: Cardinal);
    begin
      if Amount <> 0 then
        AsmCode.Alu(jaAdd, jw32, JMem(jrSelf, NativeInt(@FSPR[RegisterIndex]) - NativeInt(Self)), JImm(Amount));
    end;

  begin
    var Control := Candidate.MonitorControl;
    if (Control = 0) or Candidate.SingleStepMonitor or (Advance = 0) then
      Exit;
    // Overflow interrupts and accesses to the counters retire separately.
    // Every linked, partial and unlinked exit commits its own guest prefix.
    var Cycles := CyclePrefix[Advance];
    if Control shr 6 and $7F = 1 then
      CountEvent(PMC1, Cycles);
    case Control and $3F of
      1:
        CountEvent(PMC2, Cycles);
      11:
        CountEvent(PMC2, MemoryPrefix[Advance]);
    end;
    case Control shr 27 of
      1:
        CountEvent(PMC3, Cycles);
      11:
        CountEvent(PMC3, FloatPrefix[Advance]);
    end;
    if Control shr 22 and 31 = 1 then
      CountEvent(PMC4, Cycles);
  end;

  procedure LeaveBlock(const Value: TJitOp; Advance: Integer; LinkSlot: Integer = -1; Indirect: Boolean = False);
  begin
    CountMonitorPrefix(Advance);
    for var Slot := 0 to CachedCount - 1 do
    begin
      var Guest := CachedGuests[Slot];
      if Guest in WrittenGuests then
        AsmCode.Move(jw32, GuestMemory(Guest), GuestLocations[Guest]);
    end;
    if LinkSlot >= 0 then
    begin
      var Link: ^TNativeExit := @Candidate.Exits[LinkSlot];
      Link^.Indirect := Indirect;
      if not Indirect then
      begin
        Link^.Site := AsmCode.FallthroughSite;
        Link^.Stub := AsmCode.Offset;
      end;
      AsmCode.Move(jw32, JMem(jrSelf, NativeInt(@FNativeExitToken) - NativeInt(Self)),
        JImm(FNativeCache.ExitToken(Block, LinkSlot)));
      AsmCode.Move(jw64, JT6, JImm(NativeInt(Code)));
      AsmCode.Move(jw64, JMem(jrSelf, NativeInt(@FNativeExitCode) - NativeInt(Self)), JT6);
      if Indirect then
        TryNativeIndirect;
    end;
    AsmCode.Leave(Value);
  end;

  function GuestBase(Index: Integer): TJitOp;
  begin
    if Index = 0 then
      Exit(JImm(0));
    Result := GuestReg(Index);
  end;

  procedure EmitCompare(Field: Integer; const A, B: TJitOp; Less: TJitCond);
  begin
    var LessLabel := AsmCode.NewLabel;
    var EqualLabel := AsmCode.NewLabel;
    var Finish := AsmCode.NewLabel;
    AsmCode.Branch(jcEq, jw32, A, B, EqualLabel);
    AsmCode.Branch(Less, jw32, A, B, LessLabel);
    AsmCode.Move(jw32, T2, JImm(4));
    AsmCode.Jump(Finish);
    AsmCode.Bind(LessLabel);
    AsmCode.Move(jw32, T2, JImm(8));
    AsmCode.Jump(Finish);
    AsmCode.Bind(EqualLabel);
    AsmCode.Move(jw32, T2, JImm(2));
    AsmCode.Bind(Finish);
    AsmCode.Move(jw32, T1, XER);
    AsmCode.Shift(jsShr, jw32, jrT1, 31);
    AsmCode.Alu(jaOr, jw32, T2, T1);
    var Shift := 28 - Field * 4;
    if Shift <> 0 then
      AsmCode.Shift(jsShl, jw32, jrT2, Shift);
    AsmCode.Alu(jaAnd, jw32, CR, JImm(Integer(not (Cardinal(15) shl Shift))));
    AsmCode.Alu(jaOr, jw32, CR, T2);
  end;

  procedure MarkMemoryAccess(Index, Site: Integer);
  begin
    {$IFDEF GC_FASTMEM_ARENA}
    if Recoverable then
      FaultSites[Index].Access[Site] := AsmCode.Here;
    {$ENDIF}
  end;

  function PairWidth: TJitOp;
  begin
    Result := JMem(jrSelf, NativeInt(@FNativePairWidth) - NativeInt(Self));
  end;

  procedure CallDataCache(Routine: Pointer; const First, Third, Fourth: TJitOp; PreserveAddress: Boolean);
  begin
    var AddressSave := JMem(jrSelf, NativeInt(@FNativeCacheAddress) - NativeInt(Self));
    var RetiredSave := JMem(jrSelf, NativeInt(@FNativeCacheRetired) - NativeInt(Self));
    var BudgetSave := JMem(jrSelf, NativeInt(@FNativeCacheBudget) - NativeInt(Self));
    if PreserveAddress then
      AsmCode.Move(jw32, AddressSave, Address);
    if LoopStart >= 0 then
    begin
      AsmCode.Move(jw32, RetiredSave, Retired);
      AsmCode.Move(jw32, BudgetSave, CycleBudget);
    end;
    AsmCode.Call(Routine, [First, T1, Third, Fourth]);
    if PreserveAddress then
      AsmCode.Move(jw32, Address, AddressSave);
    if LoopStart >= 0 then
    begin
      AsmCode.Move(jw32, Retired, RetiredSave);
      AsmCode.Move(jw32, CycleBudget, BudgetSave);
    end;
  end;

  procedure EmitResidentDataAddress(CheckWays: TJitLabel; IsStore: Boolean);
  begin
    // Naturally aligned scalar and paired accesses are contained in one cache
    // line. Reusing the most recently touched line leaves its PLRU bits intact.
    var Recent: Pointer;
    var TagOffset, DirtyOffset: Integer;
    FDCache.NativeLayout(Recent, TagOffset, DirtyOffset);
    AsmCode.Move(jw32, T2, T1);
    // Scale the set index to an eight-byte pointer in one shift.
    AsmCode.Shift(jsShr, jw32, jrT2, 2);
    AsmCode.Alu(jaAnd, jw32, T2, JImm((GekkoCacheSets - 1) shl 3));
    {$IFDEF CPUX64}
    // The D-cache belongs to this CPU for the lifetime of its native code.
    var Delta := NativeInt(Recent) - NativeInt(Self);
    if (Delta >= Low(Integer)) and (Delta <= High(Integer)) then
    begin
      AsmCode.Alu(jaAdd, jw64, T2, JReg(jrSelf));
      AsmCode.Move(jw64, T2, JMem(jrT2, Integer(Delta)));
    end
    else
    {$ENDIF}
    begin
      AsmCode.Move(jw64, JT6, JImm(NativeInt(Recent)));
      AsmCode.Alu(jaAdd, jw64, T2, JT6);
      AsmCode.Move(jw64, T2, JMem(jrT2, 0));
    end;
    AsmCode.Move(jw32, T0, T1);
    AsmCode.Alu(jaAnd, jw32, T0, JImm(not (GekkoCacheLineSize - 1)));
    AsmCode.Branch(jcNe, jw32, T0, JMem(jrT2, TagOffset), CheckWays);
    if IsStore then
      AsmCode.Move(jw8, JMem(jrT2, DirtyOffset), JImm(1));
    AsmCode.Alu(jaAnd, jw32, T1, JImm(GekkoCacheLineSize - 1));
    AsmCode.Alu(jaAdd, jw64, T1, T2);
  end;

  function EmitWordGroup(First, WordInLine: Integer; var AfterGroup: TJitLabel): Integer;
  begin
    Result := First;
    if not CachedData then
      Exit;
    var BaseReg := Integer(Instructions[First] shr 16 and 31);
    var MinOffset := Integer(SmallInt(Instructions[First]));
    var MaxOffset := MinOffset;
    var Writes := False;
    var Last := First;
    var Limit := Min(Count, First + InstructionLineWords - WordInLine);
    while Last < Limit do
    begin
      var Word := Instructions[Last];
      var Op := Word shr 26;
      if not (Op in [32, 36]) or (Word shr 16 and 31 <> Cardinal(BaseReg)) or
        ((Op = 32) and (BaseReg <> 0) and (Word shr 21 and 31 = Cardinal(BaseReg))) then
        Break;
      var Offset := Integer(SmallInt(Word));
      var NewMin := Min(MinOffset, Offset);
      var NewMax := Max(MaxOffset, Offset);
      if NewMax - NewMin > GekkoCacheLineSize - SizeOf(Cardinal) then
        Break;
      MinOffset := NewMin;
      MaxOffset := NewMax;
      Writes := Writes or (Op = 36);
      Inc(Last);
    end;
    if (Last - First < 2) or (Last >= Count) then
      Exit;
    // Every access must stay in the same resident line of the read/write
    // MEM1 BAT alias. A miss or split uses the ordinary per-instruction path.
    var Single := AsmCode.NewLabel;
    AfterGroup := AsmCode.NewLabel;
    AsmCode.Move(jw32, T1, GuestBase(BaseReg));
    AsmCode.Alu(jaAdd, jw32, T1, JImm(Integer(Cardinal(MinOffset) - FastmemCachedAlias)));
    AsmCode.Move(jw64, T2, JImm(NativeInt(FFastmem.CachedAliasBytesAddress)));
    AsmCode.Branch(jcAboveEq, jw32, T1, JMem(jrT2, 0), Single);
    AsmCode.Move(jw32, T0, T1);
    AsmCode.Alu(jaAnd, jw32, T0, JImm(GekkoCacheLineSize - 1));
    AsmCode.Branch(jcAbove, jw32, T0, JImm(GekkoCacheLineSize - SizeOf(Cardinal) - MaxOffset + MinOffset), Single);
    EmitResidentDataAddress(Single, Writes);
    for var Index := First to Last - 1 do
    begin
      var Word := Instructions[Index];
      var Reg := GuestReg(Integer(Word shr 21 and 31));
      var Memory := JMem(jrT1, Integer(SmallInt(Word)) - MinOffset);
      if Word shr 26 = 32 then
      begin
        AsmCode.Move(jw32, T0, Memory);
        AsmCode.ByteSwap32(jrT0);
        AsmCode.Move(jw32, Reg, T0);
      end
      else
      begin
        AsmCode.Move(jw32, T0, Reg);
        AsmCode.ByteSwap32(jrT0);
        AsmCode.Move(jw32, Memory, T0);
      end;
    end;
    AsmCode.Jump(AfterGroup);
    AsmCode.Bind(Single);
    Result := Last;
  end;

  procedure EmitRAMAddress(Index, Width: Integer; IsStore, KeepPhysical: Boolean);
  begin
    AsmCode.Branch(jcEq, jw8, JMem(jrSelf, NativeInt(@FNativeDirectRAM) - NativeInt(Self)),
      JImm(0), SlowPaths[Index]);
    var Access := GameCubeRAMRead;
    if IsStore then
      Access := GameCubeRAMWrite;
    if FNativeRAMAccess <> nil then
    begin
      // Check MI on the translated physical page. Naturally aligned accesses fit in one page.
      AsmCode.Move(jw32, T2, T1);
      AsmCode.Shift(jsShr, jw32, jrT2, GameCubeMIPageShift);
      AsmCode.Move(jw64, T0, JImm(NativeInt(FNativeRAMAccess)));
      AsmCode.Alu(jaAdd, jw64, T2, T0);
      AsmCode.BranchTest(jcEq, jw8, JMem(jrT2, 0), JImm(Access), SlowPaths[Index]);
    end;
    if FNativeRAMBarrier <> nil then
    begin
      var Disjoint := AsmCode.NewLabel;
      AsmCode.Move(jw64, T2, JImm(NativeInt(FNativeRAMBarrier)));
      AsmCode.Branch(jcAboveEq, jw32, T1, JMem(jrT2, SizeOf(Cardinal)), Disjoint);
      AsmCode.Move(jw32, T0, T1);
      if Width = 0 then
        AsmCode.Alu(jaAdd, jw32, T0, PairWidth)
      else
        AsmCode.Alu(jaAdd, jw32, T0, JImm(Width));
      AsmCode.Branch(jcAbove, jw32, T0, JMem(jrT2, 0), SlowPaths[Index]);
      AsmCode.Bind(Disjoint);
    end;
    if KeepPhysical or ((FNativeRAMVersions <> nil) and IsStore) then
      AsmCode.Move(jw32, T2, T1);
    {$IFDEF GC_FASTMEM_ARENA}
    var PointerReady := -1;
    if not CachedData then
    begin
      var AddBase := AsmCode.NewLabel;
      PointerReady := AsmCode.NewLabel;
      AsmCode.Branch(jcEq, jw64, JT6, JImm(0), AddBase);
      AsmCode.Move(jw64, T1, JT6);
      AsmCode.Alu(jaAdd, jw64, T1, Address);
      AsmCode.Jump(PointerReady);
      AsmCode.Bind(AddBase);
    end;
    {$ENDIF}
    AsmCode.Alu(jaAdd, jw64, T1, JCtx);
    {$IFDEF GC_FASTMEM_ARENA}
    if PointerReady >= 0 then
      AsmCode.Bind(PointerReady);
    {$ENDIF}
    {$IFDEF GC_FASTMEM_ARENA}
    if Recoverable then
      FaultSites[Index].Jump := AsmCode.FallthroughSite;
    {$ENDIF}
  end;

  procedure EmitLockedCacheAddress(Index, Width: Integer; IsStore: Boolean);
  begin
    if FNativeLockedCache = nil then
      Exit;
    // The usual MEM1 alias has already missed. HID2.LCE maps the private
    // window ahead of the BATs, for both scalar and paired transfers.
    var Ordinary := AsmCode.NewLabel;
    AsmCode.Move(jw32, T1, Address);
    AsmCode.Alu(jaSub, jw32, T1, JImm(Integer($E0000000)));
    AsmCode.Branch(jcAboveEq, jw32, T1, JImm(SizeOf(TGekkoLockedCache)), Ordinary);
    AsmCode.BranchTest(jcEq, jw32, JMem(jrSelf, NativeInt(@FSPR[HID2]) - NativeInt(Self)), JImm(HID2LCE), Ordinary);
    // Keep a transfer crossing the end of the window on the bus path.
    if Width = 0 then
    begin
      AsmCode.Move(jw32, T0, T1);
      AsmCode.Alu(jaAdd, jw32, T0, PairWidth);
      AsmCode.Branch(jcAbove, jw32, T0, JImm(SizeOf(TGekkoLockedCache)), SlowPaths[Index]);
    end
    else if Width > 1 then
      AsmCode.Branch(jcAbove, jw32, T1, JImm(SizeOf(TGekkoLockedCache) - Width), SlowPaths[Index]);
    AsmCode.Move(jw64, T2, JImm(NativeInt(FNativeLockedCache)));
    AsmCode.Alu(jaAdd, jw64, T1, T2);
    // A locked store changes MEM1 only when DMA publishes it.
    if IsStore and (FNativeRAMVersions <> nil) then
      AsmCode.Move(jw32, T2, JImm(-1));
    AsmCode.Jump(CachedMemory[Index].Resume);
    AsmCode.Bind(Ordinary);
  end;

  procedure EmitFastmemAddress(Index, Width: Integer; IsStore: Boolean; Alignment: Integer = 0; KeepPhysical: Boolean = False; CacheWordRange: Boolean = False; AllowUnaligned: Boolean = False; GenericCached: Boolean = False; SplitCachedAlias: TJitLabel = -1);

    procedure CheckAlignment(Split: TJitLabel);
    begin
      if Width = 0 then
      begin
        AsmCode.Move(jw32, T0, T1);
        AsmCode.Alu(jaAnd, jw32, T0, JImm(GekkoCacheLineSize - 1));
        AsmCode.Alu(jaAdd, jw32, T0, PairWidth);
        AsmCode.Branch(jcAbove, jw32, T0, JImm(GekkoCacheLineSize), SlowPaths[Index]);
      end
      else
      begin
        if Alignment > 1 then
          AsmCode.BranchTest(jcNe, jw32, T1, JImm(Alignment - 1), SlowPaths[Index]);
        if AllowUnaligned then
        begin
          var Aligned := AsmCode.NewLabel;
          AsmCode.BranchTest(jcEq, jw32, T1, JImm(Width - 1), Aligned);
          AsmCode.Move(jw32, T0, T1);
          AsmCode.Alu(jaAnd, jw32, T0, JImm(GekkoCacheLineSize - 1));
          AsmCode.Branch(jcAbove, jw32, T0, JImm(GekkoCacheLineSize - Width), Split);
          AsmCode.Bind(Aligned);
        end;
      end;
    end;

  begin
    if CachedData and KeepPhysical then
    begin
      AsmCode.Jump(SlowPaths[Index]);
      Exit;
    end;
    if Alignment = 0 then
      Alignment := Width;

    if CachedData and not CacheWordRange and not GenericCached then
    begin
      // The MMU publishes the consecutive read/write BAT blocks mapped to
      // the usual MEM1 alias. Each access still fits in one cache line.
      CachedMemory[Index].CheckBAT := AsmCode.NewLabel;
      CachedMemory[Index].Hit := AsmCode.NewLabel;
      CachedMemory[Index].Uncached := AsmCode.NewLabel;
      CachedMemory[Index].OtherWay := AsmCode.NewLabel;
      CachedMemory[Index].Resume := AsmCode.NewLabel;
      CachedMemory[Index].Width := Width;
      CachedMemory[Index].Alignment := Alignment;
      CachedMemory[Index].Writing := IsStore;
      CachedMemory[Index].AllowUnaligned := AllowUnaligned;
      AsmCode.Move(jw32, T1, Address);
      AsmCode.Alu(jaSub, jw32, T1, JImm(Integer(FastmemCachedAlias)));
      AsmCode.Move(jw64, T2, JImm(NativeInt(FFastmem.CachedAliasBytesAddress)));
      AsmCode.Branch(jcAboveEq, jw32, T1, JMem(jrT2, 0), CachedMemory[Index].CheckBAT);
      if SplitCachedAlias < 0 then
        SplitCachedAlias := SlowPaths[Index];
      CheckAlignment(SplitCachedAlias);
      AsmCode.Bind(CachedMemory[Index].Hit);
      EmitResidentDataAddress(CachedMemory[Index].OtherWay, IsStore);
      if IsStore and (FNativeRAMVersions <> nil) then
        AsmCode.Move(jw32, T2, JImm(-1));
      AsmCode.Bind(CachedMemory[Index].Resume);
      Exit;
    end;

    var Access := GameCubeRAMRead;
    if IsStore then
      Access := GameCubeRAMWrite;
    var CheckPage := SlowPaths[Index];
    if not CachedData then
      CheckPage := AsmCode.NewLabel;
    var CheckPhysical := AsmCode.NewLabel;
    AsmCode.Move(jw32, T1, Address);
    AsmCode.Shift(jsShr, jw32, jrT1, FastmemBlockShift);
    AsmCode.Shift(jsShl, jw32, jrT1, 3);
    AsmCode.Move(jw64, T2, JImm(NativeInt(FFastmem.BATTableAddress)));
    AsmCode.Move(jw64, T2, JMem(jrT2, 0));
    AsmCode.Alu(jaAdd, jw64, T2, T1);
    {$IFDEF GC_FASTMEM_ARENA}
    if not CachedData then
    begin
      AsmCode.Move(jw64, JT6, JImm(NativeInt(FFastmem.ArenaBaseAddress)));
      AsmCode.Move(jw64, JT6, JMem(jrT6, 0));
    end;
    {$ENDIF}
    {$IFDEF GC_FASTMEM_ARENA}
    if Recoverable and IsStore then
    begin
      var CheckPermission := AsmCode.NewLabel;
      var MappedBAT := AsmCode.NewLabel;
      AsmCode.Branch(jcEq, jw64, JT6, JImm(0), CheckPermission);
      // The host view enforces guest BAT write protection for the mapped alias.
      AsmCode.BranchTest(jcEq, jw32, JMem(jrT2, 4), JImm(GameCubeRAMRead), CheckPage);
      AsmCode.Jump(MappedBAT);
      AsmCode.Bind(CheckPermission);
      AsmCode.BranchTest(jcEq, jw32, JMem(jrT2, 4), JImm(Access), CheckPage);
      AsmCode.Bind(MappedBAT);
    end
    else
    {$ENDIF}
      AsmCode.BranchTest(jcEq, jw32, JMem(jrT2, 4), JImm(Access), CheckPage);
    AsmCode.Move(jw32, T1, Address);
    AsmCode.Alu(jaAnd, jw32, T1, JImm(FastmemBlockSize - 1));
    AsmCode.Alu(jaAdd, jw32, T1, JMem(jrT2, 0));
    if not CachedData then
    begin
      AsmCode.Jump(CheckPhysical);
      AsmCode.Bind(CheckPage);
      {$IFDEF GC_FASTMEM_ARENA}
      AsmCode.Move(jw32, JT6, JImm(0));
      {$ENDIF}
      AsmCode.Move(jw32, T1, Address);
      AsmCode.Shift(jsShr, jw32, jrT1, FastmemPageShift);
      AsmCode.Move(jw32, T0, T1);
      AsmCode.Alu(jaAnd, jw32, T0, JImm(FastmemPageSlots - 1));
      AsmCode.Shift(jsShl, jw32, jrT0, 4);
      AsmCode.Move(jw64, T2, JImm(NativeInt(FFastmem.PageTable)));
      AsmCode.Alu(jaAdd, jw64, T2, T0);
      AsmCode.Branch(jcNe, jw32, T1, JMem(jrT2, 0), SlowPaths[Index]);
      AsmCode.BranchTest(jcEq, jw32, JMem(jrT2, 8), JImm(Access), SlowPaths[Index]);
      {$IFDEF GC_FASTMEM_ARENA}
      var CheckPagePhysical := AsmCode.NewLabel;
      AsmCode.Branch(jcEq, jw32, JMem(jrT2, 12), JImm(0), CheckPagePhysical);
      AsmCode.Move(jw64, JT6, JImm(NativeInt(FFastmem.ArenaBaseAddress)));
      AsmCode.Move(jw64, JT6, JMem(jrT6, 0));
      AsmCode.Bind(CheckPagePhysical);
      {$ENDIF}
      AsmCode.Move(jw32, T1, Address);
      AsmCode.Alu(jaAnd, jw32, T1, JImm(FastmemPageSize - 1));
      AsmCode.Alu(jaAdd, jw32, T1, JMem(jrT2, 4));
    end;
    AsmCode.Bind(CheckPhysical);
    if Width = 0 then
    begin
      if FNativeRAMSize < 8 then
        AsmCode.Branch(jcAbove, jw32, PairWidth, JImm(FNativeRAMSize), SlowPaths[Index]);
      AsmCode.Move(jw32, T0, JImm(FNativeRAMSize));
      AsmCode.Alu(jaSub, jw32, T0, PairWidth);
      AsmCode.Branch(jcAbove, jw32, T1, T0, SlowPaths[Index]);
    end
    else
    begin
      if FNativeRAMSize < Cardinal(Width) then
        AsmCode.Jump(SlowPaths[Index])
      else
        AsmCode.Branch(jcAbove, jw32, T1, JImm(FNativeRAMSize - Cardinal(Width)), SlowPaths[Index]);
    end;
    CheckAlignment(SlowPaths[Index]);
    if CachedData then
    begin
      if CacheWordRange then
      begin
        AsmCode.BranchTest(jcEq, jw32, JMem(jrT2, 4), JImm(FastmemCachedRAM), SlowPaths[Index]);
        Exit;
      end;
      AsmCode.BranchTest(jcEq, jw32, JMem(jrT2, 4), JImm(FastmemCachedRAM), CachedMemory[Index].Uncached);
      AsmCode.Jump(CachedMemory[Index].Hit);
      Exit;
    end;
    EmitRAMAddress(Index, Width, IsStore, KeepPhysical);
  end;

  procedure EmitStoreVersion;
  begin
    if FNativeRAMVersions = nil then
      Exit;
    // Publish the page version only after the native store completed.
    var Unwatched := AsmCode.NewLabel;
    if CachedData then
      AsmCode.Branch(jcEq, jw32, T2, JImm(-1), Unwatched);
    AsmCode.Shift(jsShr, jw32, jrT2, GameCubeRAMPageShift);
    AsmCode.Shift(jsShl, jw32, jrT2, 3);
    AsmCode.Move(jw64, T0, JImm(NativeInt(FNativeRAMVersions)));
    AsmCode.Alu(jaAdd, jw64, T2, T0);
    AsmCode.Branch(jcEq, jw64, JMem(jrT2, 0), JImm(0), Unwatched);
    AsmCode.Alu(jaAdd, jw64, JMem(jrT2, 0), JImm(1));
    AsmCode.Bind(Unwatched);
  end;

  procedure EmitGatherAddress(Index: Integer; const Width: TJitOp; Ordinary: TJitLabel);
  begin
    AsmCode.Move(jw32, T1, Address);
    AsmCode.Alu(jaAnd, jw32, T1, JImm((FastmemBlockSize - 1) and not (GatherPipeBytes - 1)));
    AsmCode.Branch(jcNe, jw32, T1, JImm(GatherWindowOffset), Ordinary);
    AsmCode.Move(jw32, T1, Address);
    AsmCode.Shift(jsShr, jw32, jrT1, FastmemBlockShift);
    AsmCode.Shift(jsShl, jw32, jrT1, 3);
    AsmCode.Move(jw64, T2, JImm(NativeInt(FFastmem.BATTableAddress)));
    AsmCode.Move(jw64, T2, JMem(jrT2, 0));
    AsmCode.Alu(jaAdd, jw64, T2, T1);
    AsmCode.BranchTest(jcEq, jw32, JMem(jrT2, 4), JImm(FastmemGatherWrite), Ordinary);
    AsmCode.Move(jw64, T2, JImm(NativeInt(FNativeGatherCount)));
    AsmCode.Move(jw32, T1, JMem(jrT2, 0));
    AsmCode.Move(jw32, T0, JImm(FNativeGatherCapacity));
    AsmCode.Alu(jaSub, jw32, T0, Width);
    AsmCode.Branch(jcAbove, jw32, T1, T0, SlowPaths[Index]);
  end;

  procedure EmitGatherCount(Index, RA: Integer; const Width: TJitOp; Updating: Boolean);
  begin
    AsmCode.Alu(jaAdd, jw32, T1, Width);
    AsmCode.Move(jw32, JMem(jrT2, 0), T1);
    if Updating then
      AsmCode.Move(jw32, GuestReg(RA), Address);
    GatherPaths[Index] := AsmCode.NewLabel;
    AsmCode.Branch(jcAboveEq, jw32, T1, JImm(GatherPipeBytes), GatherPaths[Index]);
    if Assigned(FTimedGather) then
    begin
      GatherResumes[Index] := AsmCode.NewLabel;
      AsmCode.Bind(GatherResumes[Index]);
    end;
  end;

  procedure EmitMemory(Op, RT, RA, Index: Integer; const Offset: TJitOp; Reverse: Boolean = False; StoreFloatInteger: Boolean = False);
  var
    Width: Integer;
    Floating, IsStore: Boolean;

    procedure MemoryMove(ByteIndex: Integer; Width: TJitWidth; const Dst, Src: TJitOp);
    begin
      MarkMemoryAccess(Index, ByteIndex);
      AsmCode.Move(Width, Dst, Src);
    end;

    procedure StoreValue;
    begin
      if Floating then
      begin
        AsmCode.Move(jw64, T0, FloatReg(RT, 0));
        if (Width = 4) and not StoreFloatInteger then
        begin
        // stfs narrows the register encoding without rounding. The
        // single-subnormal range uses the common store encoding.
          var NormalEncoding := AsmCode.NewLabel;
          AsmCode.Move(jw64, JT6, T0);
          AsmCode.Shift(jsShr, jw64, jrT6, 52);
          AsmCode.Alu(jaAnd, jw32, JT6, JImm($7FF));
          AsmCode.Branch(jcBelow, jw32, JT6, JImm(1023 - 127 - 22), NormalEncoding);
          AsmCode.Branch(jcBelowEq, jw32, JT6, JImm(1023 - 127), SlowPaths[Index]);
          AsmCode.Bind(NormalEncoding);
          AsmCode.Move(jw64, JT6, T0);
          AsmCode.Shift(jsShr, jw64, jrT6, 32);
          AsmCode.Alu(jaAnd, jw32, JT6, JImm(Integer($C0000000)));
          AsmCode.Shift(jsShr, jw64, jrT0, 29);
          AsmCode.Alu(jaAnd, jw32, T0, JImm($3FFFFFFF));
          AsmCode.Alu(jaOr, jw32, T0, JT6);
        end;
      end
      else
        AsmCode.Move(jw32, T0, GuestReg(RT));
    end;

    procedure EmitGatherStore(Done: TJitLabel);
    begin
      var Ordinary := AsmCode.NewLabel;
      if Width > 1 then
        AsmCode.BranchTest(jcNe, jw32, Address, JImm(Width - 1), Ordinary);
      EmitGatherAddress(Index, JImm(Width), Ordinary);
      StoreValue;
      AsmCode.Move(jw64, JT6, JImm(NativeInt(FNativeGatherBuffer)));
      AsmCode.Alu(jaAdd, jw64, JT6, T1);
      case Width of
        8:
          begin
            AsmCode.ByteSwap64(jrT0);
            AsmCode.Move(jw64, JMem(jrT6, 0), T0);
          end;
        4:
          begin
            if not Reverse then
              AsmCode.ByteSwap32(jrT0);
            AsmCode.Move(jw32, JMem(jrT6, 0), T0);
          end;
        2:
          begin
            AsmCode.Move(jw8, JMem(jrT6, Ord(not Reverse)), T0);
            AsmCode.Shift(jsShr, jw32, jrT0, 8);
            AsmCode.Move(jw8, JMem(jrT6, Ord(Reverse)), T0);
          end;
        1:
          AsmCode.Move(jw8, JMem(jrT6, 0), T0);
      end;
      EmitGatherCount(Index, RA, JImm(Width), Odd(Op));
      AsmCode.Jump(Done);
      AsmCode.Bind(Ordinary);
    end;

  begin
    Width := MemoryWidths[Op];
    Floating := Op >= 48;
    IsStore := Op in [36..39, 44, 45, 52..55];
    SlowOperations[Index] := ncoMemory;
    SlowPaths[Index] := AsmCode.NewLabel;
    if Floating then
      CheckFloatingPointEnabled(SlowPaths[Index]);
    AsmCode.Move(jw32, Address, GuestBase(RA));
    AsmCode.Alu(jaAdd, jw32, Address, Offset);
    var GatherDone: TJitLabel := -1;
    if IsStore and (FNativeGatherBuffer <> nil) then
    begin
      GatherDone := AsmCode.NewLabel;
      EmitGatherStore(GatherDone);
    end;
    // The guest permits an unaligned scalar transfer within one cache line.
    // A transfer across lines still uses the bus path for both halves.
    if CachedData and not Floating and (Width > 1) then
      EmitFastmemAddress(Index, Width, IsStore, 1, False, False, True)
    else
      EmitFastmemAddress(Index, Width, IsStore);
    if IsStore then
    begin
      StoreValue;
      case Width of
        8:
          begin
            AsmCode.ByteSwap64(jrT0);
            MemoryMove(0, jw64, JMem(jrT1, 0), T0);
          end;
        4:
          begin
            if not Reverse then
              AsmCode.ByteSwap32(jrT0);
            MemoryMove(0, jw32, JMem(jrT1, 0), T0);
          end;
        2:
          begin
            MemoryMove(0, jw8, JMem(jrT1, Ord(not Reverse)), T0);
            AsmCode.Shift(jsShr, jw32, jrT0, 8);
            MemoryMove(1, jw8, JMem(jrT1, Ord(Reverse)), T0);
          end;
        1:
          MemoryMove(0, jw8, JMem(jrT1, 0), T0);
      end;
      EmitStoreVersion;
    end
    else
    begin
      if Width = 8 then
      begin
        MemoryMove(0, jw64, T0, JMem(jrT1, 0));
        AsmCode.ByteSwap64(jrT0);
      end
      else if Width = 4 then
      begin
        MemoryMove(0, jw32, T0, JMem(jrT1, 0));
        if not Reverse then
          AsmCode.ByteSwap32(jrT0);
      end
      else
      begin
        MemoryMove(0, jw8, T0, JMem(jrT1, 0));
        if Width = 2 then
        begin
          MemoryMove(1, jw8, T2, JMem(jrT1, 1));
          if Reverse then
            AsmCode.Shift(jsShl, jw32, jrT2, 8)
          else
            AsmCode.Shift(jsShl, jw32, jrT0, 8);
          AsmCode.Alu(jaOr, jw32, T0, T2);
        end;
      end;
      if Op in [42, 43] then
      begin
        AsmCode.Shift(jsShl, jw32, jrT0, 16);
        AsmCode.Shift(jsSar, jw32, jrT0, 16);
      end;
      if Floating then
      begin
        if Width = 4 then
        begin
          // A host conversion may quiet a signaling NaN. Preserve its bits
          // by taking the existing guest load path for exponent 255.
          AsmCode.Move(jw32, T2, T0);
          AsmCode.Alu(jaAnd, jw32, T2, JImm($7F800000));
          AsmCode.Branch(jcEq, jw32, T2, JImm($7F800000), SlowPaths[Index]);
          AsmCode.Move(jw32, FloatScratch(0), T0);
          AsmCode.WidenSingleToDouble(FloatScratch(0));
          AsmCode.Move(jw64, T0, FloatScratch(0));
          AsmCode.Move(jw64, FloatReg(RT, 1), T0);
        end;
        AsmCode.Move(jw64, FloatReg(RT, 0), T0);
      end
      else
        AsmCode.Move(jw32, GuestReg(RT), T0);
    end;
    if Odd(Op) and (Floating or IsStore or (Offset.Kind = okImm) or (RA <> RT)) then
      AsmCode.Move(jw32, GuestReg(RA), Address);
    if GatherDone >= 0 then
      AsmCode.Bind(GatherDone);
  end;

  procedure LeaveLoop(Advance: Integer);
  begin
    // Every completed iteration starts at the same guest PC. Report all its ticks
    // but advance the guest PC only for the instructions executed in this iteration.
    AsmCode.Move(jw32, T0, Retired);
    AsmCode.Shift(jsShl, jw32, jrT0, 2);
    AsmCode.Alu(jaSub, jw32, PC, T0);
    if Advance <> 0 then
      AsmCode.Alu(jaAdd, jw32, Retired, JImm(Advance));
    AsmCode.Move(jw32, T1, JMem(jrSelf, NativeInt(@FNativeCycleBudget) - NativeInt(Self)));
    AsmCode.Alu(jaSub, jw32, T1, CycleBudget);
    if Advance <> 0 then
      AsmCode.Alu(jaAdd, jw32, T1, JImm(CyclePrefix[Advance]));
    AsmCode.Shift(jsShl, jw64, jrT1, 32);
    AsmCode.Alu(jaOr, jw64, Retired, T1);
    LeaveBlock(Retired, Advance);
  end;

  procedure EmitBranch(Instruction: Cardinal; Op, BO, BI, Index: Integer);
  begin
    // The dispatcher adds the retired instructions to PC, including this branch.
    if Op = 19 then
    begin
      if Instruction shr 1 and 1023 = 16 then
        AsmCode.Move(jw32, Address, LR)
      else
        AsmCode.Move(jw32, Address, CTR);
      AsmCode.Alu(jaAnd, jw32, Address, JImm(-4));
    end;
    if Instruction and 1 <> 0 then
      AsmCode.Move(jw32, LR, JImm(Integer(Candidate.EntryPC + Cardinal((Index + 1) * 4))));
    var FallThrough := AsmCode.NewLabel;
    var Target: Cardinal;
    if Op <> 18 then
    begin
      Target := SignedField(Instruction and $FFFC, 16);
      if BO and 4 = 0 then
      begin
        AsmCode.Alu(jaSub, jw32, CTR, JImm(1));
        if BO and 2 = 0 then
          AsmCode.Branch(jcEq, jw32, CTR, JImm(0), FallThrough)
        else
          AsmCode.Branch(jcNe, jw32, CTR, JImm(0), FallThrough);
      end;
      if BO and 16 = 0 then
      begin
        var CRMask := JImm(Integer(Cardinal($80000000) shr BI));
        if BO and 8 = 0 then
          AsmCode.BranchTest(jcNe, jw32, CR, CRMask, FallThrough)
        else
          AsmCode.BranchTest(jcEq, jw32, CR, CRMask, FallThrough);
      end;
    end
    else
      Target := SignedField(Instruction and $03FFFFFC, 26);
    if LoopStart >= 0 then
    begin
      CountMonitorPrefix(Count);
      AsmCode.Alu(jaAdd, jw32, Retired, JImm(Count));
      AsmCode.Alu(jaSub, jw32, CycleBudget, JImm(Candidate.Cycles));
      var ExitLoop := AsmCode.NewLabel;
      AsmCode.Branch(jcBelow, jw32, CycleBudget, JImm(Candidate.Cycles), ExitLoop);
      AsmCode.Move(jw32, T0, Retired);
      AsmCode.Alu(jaAdd, jw32, T0, JImm(Count));
      AsmCode.Branch(jcBelowEq, jw32, T0, InstructionBudget, LoopStart);
      AsmCode.Bind(ExitLoop);
      LeaveLoop(0);
      AsmCode.Bind(FallThrough);
      LeaveLoop(Count);
      Exit;
    end;
    if Op = 19 then
    begin
      AsmCode.Alu(jaSub, jw32, Address, JImm((Index + 1) * 4));
      AsmCode.Move(jw32, PC, Address);
    end
    else if Instruction and 2 = 0 then
      AsmCode.Move(jw32, PC, JImm(Integer(Candidate.EntryPC + Target - 4)))
    else
      AsmCode.Move(jw32, PC, JImm(Integer(Target - Cardinal((Index + 1) * 4))));
    if Op <> 18 then
    begin
      var LinkSlot := -1;
      if (Candidate.EntryLine.Generation <> nil) and not Candidate.SingleStepMonitor then
        LinkSlot := 1;
      var Indirect := Op = 19;
      LeaveBlock(JImm((Int64(Candidate.Cycles) shl 32) or Count), Count, LinkSlot, Indirect);
    end;
    AsmCode.Bind(FallThrough);
  end;

  procedure EmitWordRange(RT, RA, Index: Integer; const Offset: TJitOp; Loading: Boolean);
  begin
    var Count := 32 - RT;
    var Bytes := 4 * Count;
    var Slow := AsmCode.NewLabel;
    SlowOperations[Index] := ncoMemory;
    SlowPaths[Index] := Slow;
    AsmCode.Move(jw32, Address, GuestBase(RA));
    AsmCode.Alu(jaAdd, jw32, Address, Offset);
    // The slow path handles page crossings, including a fault after
    // some of the registers have already been loaded or stored.
    AsmCode.Move(jw32, T0, Address);
    AsmCode.Alu(jaAnd, jw32, T0, JImm(FastmemPageSize - 1));
    AsmCode.Branch(jcAbove, jw32, T0, JImm(FastmemPageSize - Bytes), Slow);
    EmitFastmemAddress(Index, Bytes, not Loading, 4, False, CachedData);
    if CachedData then
    begin
      if not Loading then
        for var Slot := 0 to CachedCount - 1 do
        begin
          var Guest := CachedGuests[Slot];
          if Guest >= RT then
            AsmCode.Move(jw32, GuestMemory(Guest), GuestLocations[Guest]);
        end;
      var Registers := JAddr(jrSelf, NativeInt(@FRegisters[RT]) - NativeInt(Self));
      CallDataCache(@GekkoDataCacheWordRange, JImm(NativeInt(FDCache)), JImm(Count * 2 + Ord(not Loading)), Registers, False);
      AsmCode.Branch(jcEq, jw32, T0, JImm(0), Slow);
      if Loading then
        for var Slot := 0 to CachedCount - 1 do
        begin
          var Guest := CachedGuests[Slot];
          if Guest >= RT then
            AsmCode.Move(jw32, GuestLocations[Guest], GuestMemory(Guest));
        end;
      Exit;
    end;
    for var WordIndex := 0 to Count - 1 do
    begin
      var Location := JMem(jrT1, WordIndex * 4);
      if Loading then
      begin
        if WordIndex = 0 then
          MarkMemoryAccess(Index, 0);
        AsmCode.Move(jw32, T0, Location);
        AsmCode.ByteSwap32(jrT0);
        AsmCode.Move(jw32, GuestReg(RT + WordIndex), T0);
      end
      else
      begin
        AsmCode.Move(jw32, T0, GuestReg(RT + WordIndex));
        AsmCode.ByteSwap32(jrT0);
        if WordIndex = 0 then
          MarkMemoryAccess(Index, 0);
        AsmCode.Move(jw32, Location, T0);
      end;
    end;
    if not Loading then
      EmitStoreVersion;
  end;

  procedure EmitReservation(RT, RA, RB, Index: Integer; Loading: Boolean);
  begin
    SlowOperations[Index] := ncoMemory;
    SlowPaths[Index] := AsmCode.NewLabel;
    AsmCode.Move(jw32, Address, GuestBase(RA));
    AsmCode.Alu(jaAdd, jw32, Address, GuestReg(RB));
    EmitFastmemAddress(Index, 4, not Loading, 4, True);
    // Both paths compare physical locations, so aliases share a reservation.
    var Reservation := JMem(jrSelf, NativeInt(@FReservation) - NativeInt(Self));
    var HasReservation := JMem(jrSelf, NativeInt(@FHasReservation) - NativeInt(Self));
    if Loading then
    begin
      MarkMemoryAccess(Index, 0);
      AsmCode.Move(jw32, T0, JMem(jrT1, 0));
      AsmCode.ByteSwap32(jrT0);
      AsmCode.Move(jw32, GuestReg(RT), T0);
      AsmCode.Move(jw32, Reservation, T2);
      AsmCode.Move(jw8, HasReservation, JImm(1));
    end
    else
    begin
      var Failed := AsmCode.NewLabel;
      var RecordResult := AsmCode.NewLabel;
      AsmCode.Branch(jcEq, jw8, HasReservation, JImm(0), Failed);
      AsmCode.Branch(jcNe, jw32, Reservation, T2, Failed);
      AsmCode.Move(jw32, T0, GuestReg(RT));
      AsmCode.ByteSwap32(jrT0);
      MarkMemoryAccess(Index, 0);
      AsmCode.Move(jw32, JMem(jrT1, 0), T0);
      EmitStoreVersion;
      AsmCode.Move(jw32, T0, JImm($20000000));
      AsmCode.Jump(RecordResult);
      AsmCode.Bind(Failed);
      AsmCode.Move(jw32, T0, JImm(0));
      AsmCode.Bind(RecordResult);
      AsmCode.Move(jw8, HasReservation, JImm(0));
      AsmCode.Move(jw32, T1, XER);
      AsmCode.Shift(jsShr, jw32, jrT1, 31);
      AsmCode.Shift(jsShl, jw32, jrT1, 28);
      AsmCode.Alu(jaOr, jw32, T0, T1);
      AsmCode.Alu(jaAnd, jw32, CR, JImm($0FFFFFFF));
      AsmCode.Alu(jaOr, jw32, CR, T0);
    end;
  end;

  procedure EmitPairedMemory(Instruction: Cardinal; Op, RT, RA, Index: Integer);
  const
    Kinds: array[0..4] of Integer = (0, 4, 5, 6, 7);
    Widths: array[0..4] of Integer = (4, 1, 2, 1, 2);
    MinValues: array[0..4] of Integer = (0, 0, 0, -128, -32768);
    MaxValues: array[0..4] of Integer = (0, 255, 65535, 127, 32767);
  var
    Kind, Scale, Data, Offset: TJitOp;
    Lanes, FixedWidth: Integer;
    Loading, Updating: Boolean;

    procedure EmitConversion;
    var
      Cases: array[0..4] of TJitLabel;
    begin
      var LastCase := High(Kinds);
      var Done: TJitLabel := -1;
      if FixedWidth <> 0 then
        LastCase := 0
      else
      begin
        Done := AsmCode.NewLabel;
        for var CaseIndex := 0 to LastCase do
        begin
          Cases[CaseIndex] := AsmCode.NewLabel;
          if CaseIndex < LastCase then
            AsmCode.Branch(jcEq, jw32, Kind, JImm(Kinds[CaseIndex]), Cases[CaseIndex]);
        end;
        AsmCode.Jump(Cases[LastCase]);
      end;
      var PairDone := -1;
      {$IFDEF CPUX64}
      if FixedWidth = 8 then
      begin
        if not Loading then
        begin
          AsmCode.StoreSwappedSinglePair(Data, FloatReg(RT, 0));
          Exit;
        end;
        var Nonfinite := AsmCode.NewLabel;
        PairDone := AsmCode.NewLabel;
        AsmCode.Move(jw64, T0, Data);
        AsmCode.WidenSwappedSinglePair(FloatReg(RT, 0), jrT0, Nonfinite);
        AsmCode.Jump(PairDone);
        AsmCode.Bind(Nonfinite);
      end;
      {$ENDIF}
      for var CaseIndex := 0 to LastCase do
      begin
        if Done >= 0 then
          AsmCode.Bind(Cases[CaseIndex]);
        var Width := Widths[CaseIndex];
        for var Lane := 0 to Lanes - 1 do
        begin
          var Dest := FloatReg(RT, Lane);
          var Scratch := FloatScratch(Lane);
          if Loading then
          begin
            AsmCode.Move(jw64, T0, Data);
            if Lane <> 0 then
              AsmCode.Shift(jsShr, jw64, jrT0, Width * 8);
            case Width of
              4:
                begin
                  AsmCode.ByteSwap32(jrT0);
                  AsmCode.Move(jw32, T1, T0);
                  AsmCode.Alu(jaAnd, jw32, T1, JImm($7F800000));
                  var Nonfinite := AsmCode.NewLabel;
                  var Store := AsmCode.NewLabel;
                  AsmCode.Branch(jcEq, jw32, T1, JImm($7F800000), Nonfinite);
                  AsmCode.Move(jw32, Scratch, T0);
                  AsmCode.WidenSingleToDouble(Scratch);
                  AsmCode.Move(jw64, T0, Scratch);
                  AsmCode.Jump(Store);
                  AsmCode.Bind(Nonfinite);
                  // Widen the payload without converting a signaling NaN.
                  AsmCode.Move(jw32, T1, T0);
                  AsmCode.Alu(jaAnd, jw32, T1, JImm(Integer($80000000)));
                  AsmCode.Shift(jsShl, jw64, jrT1, 32);
                  AsmCode.Alu(jaAnd, jw32, T0, JImm($7FFFFF));
                  AsmCode.Shift(jsShl, jw64, jrT0, 29);
                  AsmCode.Alu(jaOr, jw64, T0, T1);
                  AsmCode.Move(jw64, T1, JImm(Int64(FloatInfinityBits)));
                  AsmCode.Alu(jaOr, jw64, T0, T1);
                  AsmCode.Bind(Store);
                  AsmCode.Move(jw64, Dest, T0);
                end;
              2:
                begin
                  AsmCode.ByteSwap32(jrT0);
                  if Kinds[CaseIndex] = 7 then
                    AsmCode.Shift(jsSar, jw32, jrT0, 16)
                  else
                    AsmCode.Shift(jsShr, jw32, jrT0, 16);
                end;
              1:
                if Kinds[CaseIndex] = 6 then
                  AsmCode.SignExtend(jw8, jrT0)
                else
                  AsmCode.Alu(jaAnd, jw32, T0, JImm($FF));
            end;
            if Width <> 4 then
            begin
              AsmCode.Signed32ToDouble(Dest, jrT0);
              AsmCode.AluDouble(jdMul, Dest, Scale);
            end;
          end
          else
          begin
            AsmCode.Move(jw64, T0, Dest);
            if Width = 4 then
            begin
              var Encoded := AsmCode.NewLabel;
              var Flush := AsmCode.NewLabel;
              AsmCode.Move(jw64, T1, T0);
              AsmCode.Shift(jsShl, jw64, jrT1, 1);
              AsmCode.Shift(jsShr, jw64, jrT1, 53);
              AsmCode.Branch(jcBelowEq, jw32, T1, JImm(1023 - 127), Flush);
              AsmCode.Move(jw64, T1, T0);
              AsmCode.Shift(jsShr, jw64, jrT1, 32);
              AsmCode.Alu(jaAnd, jw32, T1, JImm(Integer($C0000000)));
              AsmCode.Shift(jsShr, jw64, jrT0, 29);
              AsmCode.Alu(jaAnd, jw32, T0, JImm($3FFFFFFF));
              AsmCode.Alu(jaOr, jw32, T0, T1);
              AsmCode.Jump(Encoded);
              AsmCode.Bind(Flush);
              AsmCode.Shift(jsShr, jw64, jrT0, 32);
              AsmCode.Alu(jaAnd, jw32, T0, JImm(Integer($80000000)));
              AsmCode.Bind(Encoded);
              AsmCode.ByteSwap32(jrT0);
            end
            else
            begin
              AsmCode.Move(jw64, Scratch, T0);
              AsmCode.AluDouble(jdMul, Scratch, Scale);
              AsmCode.Move(jw64, T0, Scratch);
              AsmCode.Move(jw64, T1, T0);
              AsmCode.Shift(jsShl, jw64, jrT1, 1);
              AsmCode.Move(jw64, T2, JImm(Int64(FloatInfinityBits shl 1)));
              var Negative := AsmCode.NewLabel;
              var SaturateLow := AsmCode.NewLabel;
              var SaturateHigh := AsmCode.NewLabel;
              var Truncate := AsmCode.NewLabel;
              var Encoded := AsmCode.NewLabel;
              AsmCode.Branch(jcAbove, jw64, T1, T2, SaturateLow);
              AsmCode.Branch(jcLt, jw64, T0, JImm(0), Negative);
              AsmCode.Move(jw64, T1, JImm(Int64(DoubleBits(Double(MaxValues[CaseIndex])))));
              AsmCode.Branch(jcAbove, jw64, T0, T1, SaturateHigh);
              AsmCode.Jump(Truncate);
              AsmCode.Bind(Negative);
              AsmCode.Move(jw64, T1, JImm(Int64(DoubleBits(Double(MinValues[CaseIndex])))));
              AsmCode.Branch(jcAbove, jw64, T0, T1, SaturateLow);
              AsmCode.Bind(Truncate);
              AsmCode.DoubleToInt32(jrT0, Scratch);
              AsmCode.Jump(Encoded);
              AsmCode.Bind(SaturateLow);
              AsmCode.Move(jw32, T0, JImm(MinValues[CaseIndex]));
              AsmCode.Jump(Encoded);
              AsmCode.Bind(SaturateHigh);
              AsmCode.Move(jw32, T0, JImm(MaxValues[CaseIndex]));
              AsmCode.Bind(Encoded);
              if Width = 2 then
              begin
                AsmCode.ByteSwap32(jrT0);
                AsmCode.Shift(jsShr, jw32, jrT0, 16);
              end
              else
                AsmCode.Alu(jaAnd, jw32, T0, JImm($FF));
            end;
            if Lane = 0 then
              AsmCode.Move(jw64, Data, T0)
            else
            begin
              AsmCode.Shift(jsShl, jw64, jrT0, Width * 8);
              AsmCode.Alu(jaOr, jw64, Data, T0);
            end;
          end;
        end;
        if (Done >= 0) and (CaseIndex < LastCase) then
          AsmCode.Jump(Done);
      end;
      if Done >= 0 then
        AsmCode.Bind(Done);
      if PairDone >= 0 then
        AsmCode.Bind(PairDone);
    end;

  begin
    var GQR: Integer;
    if Op = 4 then
    begin
      GQR := Integer(Instruction shr 7 and 7);
      Lanes := 2 - Ord(Instruction and $400 <> 0);
      Loading := Instruction and 2 = 0;
      Updating := Instruction and $40 <> 0;
      Offset := GuestReg(Integer(Instruction shr 11 and 31));
    end
    else
    begin
      GQR := Integer(Instruction shr 12 and 7);
      Lanes := 2 - Ord(Instruction and $8000 <> 0);
      Loading := Op < 60;
      Updating := Odd(Op);
      Offset := JImm(Integer(SignedField(Instruction, 12)));
    end;
    var Slow := AsmCode.NewLabel;
    SlowOperations[Index] := ncoMemory;
    SlowPaths[Index] := Slow;
    if Updating and (RA = 0) then
    begin
      AsmCode.Jump(Slow);
      Exit;
    end;
    CheckFloatingPointEnabled(Slow);
    Kind := JMem(jrSelf, NativeInt(@FNativePairKind) - NativeInt(Self));
    Scale := JMem(jrSelf, NativeInt(@FNativePairScale) - NativeInt(Self));
    Data := JMem(jrSelf, NativeInt(@FNativePairData) - NativeInt(Self));
    var FormatRegister := JMem(jrSelf, NativeInt(@FSPR[912 + GQR]) - NativeInt(Self));
    var TypeMask := Cardinal(7) shl (Ord(Loading) * 16);
    // Like Dolphin's constant-GQR path, emit only the floating format when
    // this block observes it. A changed GQR still uses the full guest path.
    FixedWidth := 0;
    if (GQR = 0) and (FSPR[912] and TypeMask = 0) then
    begin
      FixedWidth := Lanes * 4;
      AsmCode.BranchTest(jcNe, jw32, FormatRegister, JImm(TypeMask), Slow);
    end
    else
    begin
      AsmCode.Move(jw32, T0, FormatRegister);
      if Loading then
        AsmCode.Shift(jsShr, jw32, jrT0, 16);
      AsmCode.Move(jw32, T1, T0);
      AsmCode.Alu(jaAnd, jw32, T1, JImm(7));
      AsmCode.Move(jw32, Kind, T1);
      var FloatWidth := AsmCode.NewLabel;
      var WidthReady := AsmCode.NewLabel;
      AsmCode.Branch(jcEq, jw32, T1, JImm(0), FloatWidth);
      AsmCode.Branch(jcBelow, jw32, T1, JImm(4), Slow);
      AsmCode.Alu(jaAnd, jw32, T1, JImm(1));
      AsmCode.Alu(jaAdd, jw32, T1, JImm(1));
      AsmCode.Shift(jsShl, jw32, jrT0, 18);
      AsmCode.Shift(jsSar, jw32, jrT0, 26);
      if Loading then
      begin
        AsmCode.Alu(jaXor, jw32, T0, JImm(-1));
        AsmCode.Alu(jaAdd, jw32, T0, JImm(1));
      end;
      AsmCode.Alu(jaAdd, jw32, T0, JImm(1023));
      AsmCode.Shift(jsShl, jw64, jrT0, 52);
      AsmCode.Move(jw64, Scale, T0);
      AsmCode.Jump(WidthReady);
      AsmCode.Bind(FloatWidth);
      AsmCode.Move(jw32, T1, JImm(4));
      AsmCode.Bind(WidthReady);
      if Lanes = 2 then
        AsmCode.Shift(jsShl, jw32, jrT1, 1);
      AsmCode.Move(jw32, PairWidth, T1);
    end;
    if not Loading then
      EmitConversion;
    AsmCode.Move(jw32, Address, GuestBase(RA));
    AsmCode.Alu(jaAdd, jw32, Address, Offset);
    var GatherDone: TJitLabel := -1;
    if not Loading and (FNativeGatherBuffer <> nil) then
    begin
      var Ordinary := AsmCode.NewLabel;
      GatherDone := AsmCode.NewLabel;
      var TransferWidth := PairWidth;
      if FixedWidth <> 0 then
      begin
        TransferWidth := JImm(FixedWidth);
        AsmCode.BranchTest(jcNe, jw32, Address, JImm(FixedWidth - 1), Ordinary);
      end
      else
      begin
        AsmCode.Move(jw32, T0, PairWidth);
        AsmCode.Alu(jaSub, jw32, T0, JImm(1));
        AsmCode.BranchTest(jcNe, jw32, Address, T0, Ordinary);
      end;
      EmitGatherAddress(Index, TransferWidth, Ordinary);
      AsmCode.Move(jw64, JT6, JImm(NativeInt(FNativeGatherBuffer)));
      AsmCode.Alu(jaAdd, jw64, JT6, T1);
      AsmCode.Move(jw64, T0, Data);
      var StoreDone := AsmCode.NewLabel;
      for var Power := 0 to 3 do
      begin
        var Width := 1 shl Power;
        if (FixedWidth <> 0) and (Width <> FixedWidth) then
          Continue;
        var Next := AsmCode.NewLabel;
        if (FixedWidth = 0) and (Width < 8) then
          AsmCode.Branch(jcNe, jw32, PairWidth, JImm(Width), Next);
        case Width of
          1:
            AsmCode.Move(jw8, JMem(jrT6, 0), T0);
          2:
            AsmCode.StoreNative16(JMem(jrT6, 0), jrT0);
          4:
            AsmCode.Move(jw32, JMem(jrT6, 0), T0);
          8:
            AsmCode.Move(jw64, JMem(jrT6, 0), T0);
        end;
        AsmCode.Jump(StoreDone);
        AsmCode.Bind(Next);
      end;
      AsmCode.Bind(StoreDone);
      EmitGatherCount(Index, RA, TransferWidth, Updating);
      AsmCode.Jump(GatherDone);
      AsmCode.Bind(Ordinary);
    end;
    var SplitCachedAlias: TJitLabel := -1;
    if CachedData and (FixedWidth = 8) then
      SplitCachedAlias := AsmCode.NewLabel;
    EmitFastmemAddress(Index, FixedWidth, not Loading, 1, False, False, FixedWidth <> 0, False, SplitCachedAlias);
    if not Loading then
      AsmCode.Move(jw64, T0, Data);
    var Mem := JMem(jrT1, 0);
    var TransferDone := AsmCode.NewLabel;
    for var Power := 0 to 3 do
    begin
      var Width := 1 shl Power;
      if (FixedWidth <> 0) and (Width <> FixedWidth) then
        Continue;
      var Next := AsmCode.NewLabel;
      if (FixedWidth = 0) and (Width < 8) then
        AsmCode.Branch(jcNe, jw32, PairWidth, JImm(Width), Next);
      MarkMemoryAccess(Index, Power);
      if Loading then
        case Width of
          1:
            AsmCode.Move(jw8, T0, Mem);
          2:
            begin
              AsmCode.LoadBE16(jrT0, Mem, False);
              AsmCode.ByteSwap32(jrT0);
              AsmCode.Shift(jsShr, jw32, jrT0, 16);
            end;
          4:
            AsmCode.Move(jw32, T0, Mem);
          8:
            AsmCode.Move(jw64, T0, Mem);
        end
      else
        case Width of
          1:
            AsmCode.Move(jw8, Mem, T0);
          2:
            AsmCode.StoreNative16(Mem, jrT0);
          4:
            AsmCode.Move(jw32, Mem, T0);
          8:
            AsmCode.Move(jw64, Mem, T0);
        end;
      AsmCode.Jump(TransferDone);
      AsmCode.Bind(Next);
    end;
    AsmCode.Bind(TransferDone);
    if Loading then
      AsmCode.Move(jw64, Data, T0)
    else
      EmitStoreVersion;
    var PairTransferred: TJitLabel := -1;
    if SplitCachedAlias >= 0 then
    begin
      PairTransferred := AsmCode.NewLabel;
      AsmCode.Bind(PairTransferred);
    end;
    if Loading then
    begin
      EmitConversion;
      if Lanes = 1 then
      begin
        AsmCode.Move(jw64, T0, JImm($3FF0000000000000));
        AsmCode.Move(jw64, FloatReg(RT, 1), T0);
      end;
    end;
    if Updating then
      AsmCode.Move(jw32, GuestReg(RA), Address);
    if SplitCachedAlias >= 0 then
    begin
      if GatherDone < 0 then
        GatherDone := AsmCode.NewLabel;
      AsmCode.Jump(GatherDone);
      AsmCode.Bind(SplitCachedAlias);
      CallDataCache(@GekkoNativeCachedPair, JReg(jrSelf), JImm(Ord(not Loading)), JImm(0), Updating);
      AsmCode.Branch(jcEq, jw32, T0, JImm(0), Slow);
      AsmCode.Jump(PairTransferred);
    end;
    if GatherDone >= 0 then
      AsmCode.Bind(GatherDone);
  end;

  procedure EmitFloatRecord;
  begin
    AsmCode.Move(jw32, T0, FPSCR);
    AsmCode.Shift(jsShr, jw32, jrT0, 4);
    AsmCode.Alu(jaAnd, jw32, T0, JImm($0F000000));
    AsmCode.Alu(jaAnd, jw32, CR, JImm(Integer($F0FFFFFF)));
    AsmCode.Alu(jaOr, jw32, CR, T0);
  end;

  procedure EmitNonNaN(const Value: TJitOp; Slow: TJitLabel);
  begin
    AsmCode.Move(jw64, T0, Value);
    AsmCode.Shift(jsShl, jw64, jrT0, 1);
    AsmCode.Move(jw64, T1, JImm(Int64(FloatInfinityBits shl 1)));
    AsmCode.Branch(jcAbove, jw64, T0, T1, Slow);
  end;

  procedure EmitFloatClass(const Value: TJitOp; SinglePrecision: Boolean);
  begin
    var Zero := AsmCode.NewLabel;
    var Subnormal := AsmCode.NewLabel;
    var Infinity := AsmCode.NewLabel;
    var Store := AsmCode.NewLabel;
    AsmCode.Move(jw64, T0, Value);
    AsmCode.Move(jw64, T1, T0);
    AsmCode.Shift(jsShr, jw64, jrT1, 63);
    AsmCode.Shift(jsShl, jw64, jrT0, 1);
    AsmCode.Branch(jcEq, jw64, T0, JImm(0), Zero);
    AsmCode.Move(jw32, T2, JImm(4));
    AsmCode.Shift32ByT1(jsShl, jrT2);
    AsmCode.Move(jw64, T1, JImm(Int64(FloatInfinityBits shl 1)));
    AsmCode.Branch(jcEq, jw64, T0, T1, Infinity);
    if SinglePrecision then
      AsmCode.Move(jw64, T1, JImm(Int64(SingleMinimumNormal shl 1)))
    else
      AsmCode.Move(jw64, T1, JImm(Int64(DoubleMinimumNormal shl 1)));
    AsmCode.Branch(jcBelow, jw64, T0, T1, Subnormal);
    AsmCode.Jump(Store);
    AsmCode.Bind(Zero);
    AsmCode.Move(jw32, T2, T1);
    AsmCode.Shift(jsShl, jw32, jrT2, 4);
    AsmCode.Alu(jaOr, jw32, T2, JImm(2));
    AsmCode.Jump(Store);
    AsmCode.Bind(Infinity);
    AsmCode.Alu(jaOr, jw32, T2, JImm(1));
    AsmCode.Jump(Store);
    AsmCode.Bind(Subnormal);
    AsmCode.Alu(jaOr, jw32, T2, JImm($10));
    AsmCode.Bind(Store);
    AsmCode.Shift(jsShl, jw32, jrT2, 12);
    AsmCode.Alu(jaAnd, jw32, FPSCR, JImm(Integer(not Cardinal(FPSCRResultMask))));
    AsmCode.Alu(jaOr, jw32, FPSCR, T2);
  end;

  procedure EmitFloatCompare(const A, B: TJitOp; Field: Integer; Slow: TJitLabel);

    procedure Sortable(const Value, Dest: TJitOp);
    begin
      AsmCode.Move(jw64, Dest, Value);
      AsmCode.Move(jw64, T2, Dest);
      AsmCode.Shift(jsShl, jw64, jrT2, 1);
      var Nonzero := AsmCode.NewLabel;
      AsmCode.Branch(jcNe, jw64, T2, JImm(0), Nonzero);
      AsmCode.Move(jw64, Dest, JImm(0));
      AsmCode.Bind(Nonzero);
      AsmCode.Move(jw64, T2, Dest);
      AsmCode.Shift(jsSar, jw64, jrT2, 63);
      AsmCode.Move(jw64, JT6, JImm(Low(Int64)));
      AsmCode.Alu(jaOr, jw64, T2, JT6);
      AsmCode.Alu(jaXor, jw64, Dest, T2);
    end;

  begin
    EmitNonNaN(A, Slow);
    EmitNonNaN(B, Slow);
    Sortable(A, T0);
    Sortable(B, T1);
    var Less := AsmCode.NewLabel;
    var Greater := AsmCode.NewLabel;
    var Done := AsmCode.NewLabel;
    AsmCode.Branch(jcBelow, jw64, T0, T1, Less);
    AsmCode.Branch(jcAbove, jw64, T0, T1, Greater);
    AsmCode.Move(jw32, T0, JImm(2));
    AsmCode.Jump(Done);
    AsmCode.Bind(Less);
    AsmCode.Move(jw32, T0, JImm(8));
    AsmCode.Jump(Done);
    AsmCode.Bind(Greater);
    AsmCode.Move(jw32, T0, JImm(4));
    AsmCode.Bind(Done);
    AsmCode.Move(jw32, T1, T0);
    AsmCode.Shift(jsShl, jw32, jrT1, 12);
    AsmCode.Alu(jaAnd, jw32, FPSCR, JImm(Integer(not Cardinal($F000))));
    AsmCode.Alu(jaOr, jw32, FPSCR, T1);
    var Shift := 28 - (Field and 28);
    AsmCode.Shift(jsShl, jw32, jrT0, Shift);
    AsmCode.Alu(jaAnd, jw32, CR, JImm(Integer(not (Cardinal(15) shl Shift))));
    AsmCode.Alu(jaOr, jw32, CR, T0);
  end;

  procedure EmitFloatToInteger(const Src, Dest: TJitOp; TowardZero: Boolean; Slow: TJitLabel);
  begin
    var Negative := AsmCode.NewLabel;
    var Convert := AsmCode.NewLabel;
    var Encode := AsmCode.NewLabel;
    var Store := AsmCode.NewLabel;
    EmitNonNaN(Src, Slow);
    AsmCode.Move(jw64, T0, Src);
    AsmCode.Branch(jcLt, jw64, T0, JImm(0), Negative);
    AsmCode.Move(jw64, T1, JImm(Int64(DoubleBits(Double(High(Integer))))));
    AsmCode.Branch(jcAboveEq, jw64, T0, T1, Slow);
    AsmCode.Jump(Convert);
    AsmCode.Bind(Negative);
    AsmCode.Move(jw64, T1, JImm(Int64(DoubleBits(Double(Low(Integer))))));
    AsmCode.Branch(jcAboveEq, jw64, T0, T1, Slow);
    AsmCode.Bind(Convert);
    if not TowardZero then
    begin
      var Truncate := AsmCode.NewLabel;
      AsmCode.Move(jw32, T1, FPSCR);
      AsmCode.Alu(jaAnd, jw32, T1, JImm(3));
      AsmCode.Branch(jcNe, jw32, T1, JImm(0), Truncate);
      AsmCode.DoubleToInt32(jrT0, Src, True);
      AsmCode.Jump(Encode);
      AsmCode.Bind(Truncate);
    end;
    AsmCode.DoubleToInt32(jrT0, Src);
    if not TowardZero then
    begin
      AsmCode.Branch(jcEq, jw32, T1, JImm(1), Encode);
      var Scratch := FloatScratch(0);
      AsmCode.Signed32ToDouble(Scratch, jrT0);
      AsmCode.Move(jw64, T2, Scratch);
      AsmCode.Move(jw64, JT6, Src);
      AsmCode.Shift(jsShl, jw64, jrT2, 1);
      AsmCode.Shift(jsShl, jw64, jrT6, 1);
      AsmCode.Branch(jcEq, jw64, T2, JT6, Encode);
      var Floor := AsmCode.NewLabel;
      AsmCode.Branch(jcEq, jw32, T1, JImm(3), Floor);
      AsmCode.Branch(jcLt, jw64, Src, JImm(0), Encode);
      AsmCode.Alu(jaAdd, jw32, T0, JImm(1));
      AsmCode.Jump(Encode);
      AsmCode.Bind(Floor);
      AsmCode.Branch(jcGe, jw64, Src, JImm(0), Encode);
      AsmCode.Alu(jaSub, jw32, T0, JImm(1));
    end;
    AsmCode.Bind(Encode);
    // Compare the converted magnitude with the source to update FI, FR and XX.
    var Scratch := FloatScratch(0);
    AsmCode.Signed32ToDouble(Scratch, jrT0);
    AsmCode.Move(jw64, T1, Scratch);
    AsmCode.Move(jw64, T2, Src);
    AsmCode.Shift(jsShl, jw64, jrT1, 1);
    AsmCode.Shift(jsShl, jw64, jrT2, 1);
    AsmCode.Alu(jaAnd, jw32, FPSCR, JImm(Integer(not Cardinal(FPSCRInexactAndRounded))));
    var FlagsDone := AsmCode.NewLabel;
    AsmCode.Branch(jcEq, jw64, T1, T2, FlagsDone);
    var NotRoundedUp := AsmCode.NewLabel;
    AsmCode.Branch(jcBelowEq, jw64, T1, T2, NotRoundedUp);
    AsmCode.Alu(jaOr, jw32, FPSCR, JImm($40000));
    AsmCode.Bind(NotRoundedUp);
    var InexactRecorded := AsmCode.NewLabel;
    AsmCode.BranchTest(jcNe, jw32, FPSCR, JImm(FPSCRInexact), InexactRecorded);
    AsmCode.Alu(jaOr, jw32, FPSCR, JImm(Integer($80000000)));
    AsmCode.Bind(InexactRecorded);
    AsmCode.Alu(jaOr, jw32, FPSCR, JImm(FPSCRInexact or $20000));
    AsmCode.BranchTest(jcEq, jw32, FPSCR, JImm(8), FlagsDone);
    AsmCode.Alu(jaOr, jw32, FPSCR, JImm($40000000));
    AsmCode.Bind(FlagsDone);
    AsmCode.Move(jw64, T1, JImm(Int64($FFF8000000000000)));
    AsmCode.Branch(jcNe, jw32, T0, JImm(0), Store);
    AsmCode.Branch(jcGe, jw64, Src, JImm(0), Store);
    AsmCode.Move(jw64, T1, JImm(Int64($FFF8000100000000)));
    AsmCode.Bind(Store);
    AsmCode.Alu(jaOr, jw64, T0, T1);
    AsmCode.Move(jw64, Dest, T0);
  end;

  procedure EmitFloatSummary;
  begin
    AsmCode.Alu(jaAnd, jw32, FPSCR, JImm(Integer(not Cardinal($60000000))));
    var InvalidDone := AsmCode.NewLabel;
    AsmCode.BranchTest(jcEq, jw32, FPSCR, JImm(FPSCRInvalidMask), InvalidDone);
    AsmCode.Alu(jaOr, jw32, FPSCR, JImm($20000000));
    AsmCode.Bind(InvalidDone);
    var EnabledDone := AsmCode.NewLabel;
    AsmCode.Move(jw32, T0, FPSCR);
    AsmCode.Shift(jsShr, jw32, jrT0, 22);
    AsmCode.Alu(jaAnd, jw32, T0, FPSCR);
    AsmCode.BranchTest(jcEq, jw32, T0, JImm($F8), EnabledDone);
    AsmCode.Alu(jaOr, jw32, FPSCR, JImm($40000000));
    AsmCode.Bind(EnabledDone);
  end;

  procedure EmitFused(Instruction: Cardinal; RT, RA, Index: Integer);
  var
    Slow: TJitLabel;

    procedure SingleExponent(const Source, Dest: TJitOp);
    begin
      AsmCode.Move(jw64, T0, Source);
      AsmCode.BranchTest(jcNe, jw64, T0, JImm($1FFFFFFF), Slow);
      AsmCode.Shift(jsShl, jw64, jrT0, 1);
      var Valid := AsmCode.NewLabel;
      AsmCode.Branch(jcEq, jw64, T0, JImm(0), Valid);
      AsmCode.Shift(jsShr, jw64, jrT0, 53);
      AsmCode.Branch(jcBelow, jw32, T0, JImm(1023 - 126), Slow);
      AsmCode.Branch(jcAbove, jw32, T0, JImm(1023 + 127), Slow);
      AsmCode.Bind(Valid);
      AsmCode.Move(jw32, Dest, T0);
    end;

  begin
    var Op := Instruction shr 26;
    var RB := Integer(Instruction shr 11 and 31);
    var RC := Integer(Instruction shr 6 and 31);
    var Mode := Instruction shr 1 and 31;
    var Lanes := 1 + Ord(Op = 4);
    Slow := AsmCode.NewLabel;
    SlowPaths[Index] := Slow;
    SlowOperations[Index] := ncoExactFloat;
    CheckFloatingPointEnabled(Slow);
    // NI only changes underflow handling. The input and result checks below
    // restrict this hardware path to normal values in the guest format.
    AsmCode.BranchTest(jcNe, jw32, FPSCR, JImm(3), Slow);
    {$IFDEF CPUX64}
    if Op = 4 then
    begin
      var Broadcast := Mode in [14, 15];
      var MultiplierLane := IfThen(Broadcast, Mode and 1, 0);
      AsmCode.FusedSinglePair(FloatReg(RT, 0), FloatReg(RA, 0), FloatReg(RB, 0),
        FloatReg(RC, MultiplierLane), Broadcast, Mode in [28, 30], Mode in [30, 31], Slow);
      EmitFloatClass(FloatReg(RT, 0), True);
      if Instruction and 1 <> 0 then
        EmitFloatRecord;
      Exit;
    end;
    {$ENDIF}
    var Work := JMem(jrSelf, NativeInt(@FNativeFusedAddend) - NativeInt(Self));
    for var Lane := 0 to Lanes - 1 do
    begin
      var A := FloatReg(RA, Lane);
      var B := FloatReg(RB, Lane);
      var CLane := Lane;
      if Mode in [14, 15] then
        CLane := Mode and 1;
      var C := FloatReg(RC, CLane);
      if Op <> 63 then
      begin
        // Binary32 operands need no 25-bit multiplier conversion.
        // The exponent bounds keep the exact sum of products within binary64 precision.
        SingleExponent(A, T2);
        SingleExponent(C, T1);
        AsmCode.Alu(jaAdd, jw32, T2, T1);
        SingleExponent(B, T1);
        var ExactSum := AsmCode.NewLabel;
        // The sum of two normal exponents exceeds any single normal exponent.
        AsmCode.Branch(jcBelowEq, jw32, T2, JImm(1023 + 127), ExactSum);
        AsmCode.Branch(jcEq, jw32, T1, JImm(0), ExactSum);
        AsmCode.Alu(jaAdd, jw32, T1, JImm(1023));
        AsmCode.Alu(jaSub, jw32, T1, T2);
        AsmCode.Branch(jcLt, jw32, T1, JImm(-27), Slow);
        AsmCode.Branch(jcGt, jw32, T1, JImm(5), Slow);
        AsmCode.Bind(ExactSum);
      end
      else
        for var Source in TArray<TJitOp>.Create(A, B, C) do
        begin
          EmitNonNaN(Source, Slow);
          AsmCode.Branch(jcAboveEq, jw64, T0, T1, Slow);
          AsmCode.Move(jw64, T1, JImm(Int64(DoubleMinimumNormal shl 1)));
          AsmCode.Branch(jcBelow, jw64, T0, T1, Slow);
        end;
      if Mode in [28, 30] then
      begin
        AsmCode.Move(jw64, T0, B);
        AsmCode.Move(jw64, T1, JImm(Low(Int64)));
        AsmCode.Alu(jaXor, jw64, T0, T1);
        B := Work;
        AsmCode.Move(jw64, B, T0);
      end;
      var Dest := FloatScratch(Lane);
      AsmCode.FusedDouble(Dest, A, B, C);
      // Leave guest subnormals and zero signs to the exact arithmetic path.
      var Minimum := DoubleMinimumNormal;
      if Op <> 63 then
        Minimum := SingleMinimumNormal;
      AsmCode.Move(jw64, T0, Dest);
      AsmCode.Shift(jsShl, jw64, jrT0, 1);
      var CheckRounded := AsmCode.NewLabel;
      if Op <> 63 then
        AsmCode.Branch(jcEq, jw64, T0, JImm(0), CheckRounded);
      AsmCode.Move(jw64, T1, JImm(Int64(Minimum shl 1)));
      AsmCode.Branch(jcBelow, jw64, T0, T1, Slow);
      AsmCode.Bind(CheckRounded);
      if Op <> 63 then
      begin
        if (Op = 59) and (Mode = 29) then
        begin
          AsmCode.Move(jw64, T0, Dest);
          AsmCode.Move(jw64, Work, T0);
        end;
        AsmCode.RoundDoubleToSingle(Dest);
        if (Op = 59) and (Mode = 29) then
        begin
          AsmCode.Alu(jaAnd, jw32, FPSCR, JImm(Integer(not Cardinal(FPSCRInexactAndRounded))));
          var Exact := AsmCode.NewLabel;
          AsmCode.Move(jw64, T0, Work);
          AsmCode.Branch(jcEq, jw64, T0, Dest, Exact);
          AsmCode.Alu(jaOr, jw32, FPSCR, JImm($20000));
          AsmCode.Bind(Exact);
        end;
      end;
      if Mode in [30, 31] then
      begin
        AsmCode.Move(jw64, T0, Dest);
        AsmCode.Move(jw64, T1, JImm(Low(Int64)));
        AsmCode.Alu(jaXor, jw64, T0, T1);
        AsmCode.Move(jw64, Dest, T0);
      end;
    end;
    for var Lane := 0 to Lanes - 1 do
    begin
      AsmCode.Move(jw64, T0, FloatScratch(Lane));
      AsmCode.Move(jw64, FloatReg(RT, Lane), T0);
    end;
    if Op = 59 then
      AsmCode.Move(jw64, FloatReg(RT, 1), T0);
    EmitFloatClass(FloatReg(RT, 0), Op <> 63);
    if Instruction and 1 <> 0 then
      EmitFloatRecord;
  end;

  procedure EmitSingleMultiply(Instruction: Cardinal; RT, RA, Index: Integer);
  var
    Slow: TJitLabel;

    procedure CheckExponent(const Value: TJitOp);
    begin
      var Valid := AsmCode.NewLabel;
      AsmCode.Move(jw64, T0, Value);
      AsmCode.Shift(jsShl, jw64, jrT0, 1);
      AsmCode.Branch(jcEq, jw64, T0, JImm(0), Valid);
      AsmCode.Shift(jsShr, jw64, jrT0, 53);
      AsmCode.Alu(jaSub, jw32, T0, JImm(1023 - 126));
      AsmCode.Branch(jcAbove, jw32, T0, JImm(126 + 127), Slow);
      AsmCode.Bind(Valid);
    end;

  begin
    var Mode := Instruction shr 1 and 31;
    var RC := Integer(Instruction shr 6 and 31);
    var Lanes := 1 + Ord(Instruction shr 26 = 4);
    Slow := AsmCode.NewLabel;
    SlowPaths[Index] := Slow;
    SlowOperations[Index] := ncoExactFloat;
    CheckFloatingPointEnabled(Slow);
    AsmCode.BranchTest(jcNe, jw32, FPSCR, JImm(3), Slow);
    var Multiplier := JMem(jrSelf, NativeInt(@FNativeFusedAddend) - NativeInt(Self));
    for var Lane := 0 to Lanes - 1 do
    begin
      var C := FloatReg(RC, Lane);
      if Mode in [12, 13] then
        C := FloatReg(RC, Mode and 1);
      var A := FloatReg(RA, Lane);
      var Dest := FloatScratch(Lane);
      // A multiplicand of at most 28 significant bits times Gekko's 25-bit
      // multiplier is exact in binary64. This includes the frsqrte result.
      AsmCode.BranchTest(jcNe, jw64, A, JImm($01FFFFFF), Slow);
      CheckExponent(A);
      CheckExponent(C);
      AsmCode.Move(jw64, T0, C);
      AsmCode.Alu(jaAdd, jw64, T0, JImm($08000000));
      AsmCode.Alu(jaAnd, jw64, T0, JImm(-$10000000));
      AsmCode.Move(jw64, Multiplier, T0);
      AsmCode.Move(jw64, T0, A);
      AsmCode.Move(jw64, Dest, T0);
      AsmCode.AluDouble(jdMul, Dest, Multiplier);
      AsmCode.Move(jw64, T0, Dest);
      AsmCode.Shift(jsShl, jw64, jrT0, 1);
      var Ready := AsmCode.NewLabel;
      AsmCode.Branch(jcEq, jw64, T0, JImm(0), Ready);
      AsmCode.Move(jw64, T1, JImm(Int64(SingleMinimumNormal shl 1)));
      AsmCode.Branch(jcBelow, jw64, T0, T1, Slow);
      AsmCode.Move(jw64, T1, JImm(Int64(UInt64($47EFFFFFE0000000) shl 1)));
      AsmCode.Branch(jcAbove, jw64, T0, T1, Slow);
      AsmCode.RoundDoubleToSingle(Dest);
      AsmCode.Bind(Ready);
    end;
    if Lanes = 1 then
    begin
      AsmCode.Move(jw64, T0, FloatScratch(0));
      AsmCode.Move(jw64, FloatReg(RT, 0), T0);
      AsmCode.Move(jw64, FloatReg(RT, 1), T0);
    end
    else
      for var Lane := 0 to 1 do
      begin
        AsmCode.Move(jw64, T0, FloatScratch(Lane));
        AsmCode.Move(jw64, FloatReg(RT, Lane), T0);
      end;
    EmitFloatClass(FloatReg(RT, 0), True);
    if Instruction and 1 <> 0 then
      EmitFloatRecord;
  end;

  procedure EmitReciprocalSquareRoot(Instruction: Cardinal; RT, Index: Integer);
  begin
    var Slow := AsmCode.NewLabel;
    SlowPaths[Index] := Slow;
    SlowOperations[Index] := ncoEstimate;
    CheckFloatingPointEnabled(Slow);
    var RB := Integer(Instruction shr 11 and 31);
    AsmCode.Move(jw64, T0, FloatReg(RB, 0));
    AsmCode.Move(jw64, T2, T0);
    AsmCode.Shift(jsShr, jw64, jrT2, 52);
    // The biased exponent must lie in 1..2046, with the sign bit clear.
    AsmCode.Alu(jaSub, jw32, T2, JImm(1));
    AsmCode.Branch(jcAbove, jw32, T2, JImm(2045), Slow);

    AsmCode.Shift(jsShr, jw64, jrT0, 37);
    AsmCode.Alu(jaAnd, jw32, T0, JImm($FFFF));
    AsmCode.Move(jw32, JT6, T0);
    AsmCode.Shift(jsShr, jw32, jrT6, 11);
    AsmCode.Shift(jsShl, jw32, jrT6, 2);
    AsmCode.Alu(jaAnd, jw32, T0, JImm($7FF));
    AsmCode.Move(jw64, T1, JImm(NativeInt(@SqrtDelta[0])));
    AsmCode.Alu(jaAdd, jw64, T1, JT6);
    AsmCode.Move(jw32, T1, JMem(jrT1, 0));
    AsmCode.Multiply32(jrT0, jrT1);
    AsmCode.Move(jw64, T1, JImm(NativeInt(@SqrtBase[0])));
    AsmCode.Alu(jaAdd, jw64, T1, JT6);
    AsmCode.Move(jw32, T1, JMem(jrT1, 0));
    AsmCode.Alu(jaSub, jw32, T1, T0);
    AsmCode.Shift(jsShl, jw64, jrT1, 26);

    // Reconstruct the binary64 exponent from the biased input exponent.
    AsmCode.Move(jw32, T0, JImm(3067));
    AsmCode.Alu(jaSub, jw32, T0, T2);
    AsmCode.Shift(jsShr, jw32, jrT0, 1);
    AsmCode.Shift(jsShl, jw64, jrT0, 52);
    AsmCode.Alu(jaOr, jw64, T0, T1);
    AsmCode.Move(jw64, FloatReg(RT, 0), T0);
    AsmCode.Alu(jaAnd, jw32, FPSCR, JImm(Integer(not Cardinal(FPSCRResultMask))));
    AsmCode.Alu(jaOr, jw32, FPSCR, JImm(4 shl 12));
    if Instruction and 1 <> 0 then
      EmitFloatRecord;
  end;

  procedure EmitFloat(Instruction: Cardinal; Op, RT, RA, Index: Integer);
  begin
    var RB := Integer(Instruction shr 11 and 31);
    var RC := Integer(Instruction shr 6 and 31);
    var XO := Integer(Instruction shr 1 and 1023);
    var Paired := Op = 4;
    var Lanes := 1 + Ord(Paired);
    var Slow := AsmCode.NewLabel;
    SlowPaths[Index] := Slow;
    CheckFloatingPointEnabled(Slow);
    if Paired and (XO and 31 = 20) and (RA = RB) then
    begin
      // In round-to-nearest mode finite x - x is +0 even with FPSCR.NI set.
      // Check both lanes before changing the destination or result flags.
      SlowOperations[Index] := ncoFloatException;
      AsmCode.BranchTest(jcNe, jw32, FPSCR, JImm(3), Slow);
      AsmCode.Move(jw64, T1, JImm(Int64(FloatInfinityBits shl 1)));
      for var Lane := 0 to 1 do
      begin
        AsmCode.Move(jw64, T0, FloatReg(RA, Lane));
        AsmCode.Shift(jsShl, jw64, jrT0, 1);
        AsmCode.Branch(jcAboveEq, jw64, T0, T1, Slow);
      end;
      AsmCode.Move(jw32, T0, JImm(0));
      for var Lane := 0 to 1 do
        AsmCode.Move(jw64, FloatReg(RT, Lane), T0);
      AsmCode.Alu(jaAnd, jw32, FPSCR, JImm(Integer(not Cardinal(FPSCRResultMask))));
      AsmCode.Alu(jaOr, jw32, FPSCR, JImm(2 shl 12));
      if Instruction and 1 <> 0 then
        EmitFloatRecord;
      Exit;
    end;
    if (XO in [0, 32]) or (Paired and (XO in [64, 96])) then
    begin
      var Lane := (XO shr 6) and 1;
      SlowOperations[Index] := ncoFloatException;
      EmitFloatCompare(FloatReg(RA, Lane), FloatReg(RB, Lane), RT, Slow);
      Exit;
    end;
    if (Op = 63) and ((XO in [14, 15, 38, 64, 70, 134]) or (XO = 583) or (XO = 711)) then
    begin
      if XO <> 583 then
      begin
        SlowOperations[Index] := ncoFloatException;
        AsmCode.BranchTest(jcNe, jw32, MSR, JImm(MSRFloatingPointExceptions), Slow);
      end;
      case XO of
        14, 15:
          EmitFloatToInteger(FloatReg(RB, 0), FloatReg(RT, 0), XO = 15, Slow);
        38:
          begin
            var Bit := Cardinal($80000000) shr RT;
            if Bit and FPSCRExceptionMask <> 0 then
            begin
              var AlreadySet := AsmCode.NewLabel;
              AsmCode.BranchTest(jcNe, jw32, FPSCR, JImm(Integer(Bit)), AlreadySet);
              Bit := Bit or $80000000;
              AsmCode.Alu(jaOr, jw32, FPSCR, JImm(Integer(Bit)));
              AsmCode.Bind(AlreadySet);
            end
            else
              AsmCode.Alu(jaOr, jw32, FPSCR, JImm(Integer(Bit)));
          end;
        64:
          begin
            var SourceShift := 28 - (RA and 28);
            var DestShift := 28 - (RT and 28);
            AsmCode.Move(jw32, T0, FPSCR);
            AsmCode.Shift(jsShr, jw32, jrT0, SourceShift);
            AsmCode.Alu(jaAnd, jw32, T0, JImm($F));
            AsmCode.Shift(jsShl, jw32, jrT0, DestShift);
            AsmCode.Alu(jaAnd, jw32, CR, JImm(Integer(not (Cardinal($F) shl DestShift))));
            AsmCode.Alu(jaOr, jw32, CR, T0);
            AsmCode.Alu(jaAnd, jw32, FPSCR,
              JImm(Integer(not ((Cardinal($F) shl SourceShift) and ($80000000 or FPSCRExceptionMask)))));
            EmitFloatSummary;
            Exit;
          end;
        70:
          AsmCode.Alu(jaAnd, jw32, FPSCR, JImm(Integer(not (Cardinal($80000000) shr RT))));
        134:
          begin
            var Shift := 28 - (RT and 28);
            AsmCode.Alu(jaAnd, jw32, FPSCR, JImm(Integer(not (Cardinal(15) shl Shift))));
            AsmCode.Alu(jaOr, jw32, FPSCR, JImm(Integer((Instruction shr 12 and 15) shl Shift)));
          end;
        583:
          begin
            AsmCode.Move(jw32, T0, FPSCR);
            AsmCode.Move(jw64, T1, JImm(Int64($FFF8000000000000)));
            AsmCode.Alu(jaOr, jw64, T0, T1);
            AsmCode.Move(jw64, FloatReg(RT, 0), T0);
          end;
        711:
          begin
            var Mask: Cardinal := 0;
            for var Field := 0 to 7 do
              if Instruction and (Cardinal(1) shl (24 - Field)) <> 0 then
                Mask := Mask or (Cardinal($F0000000) shr (Field * 4));
            AsmCode.Move(jw32, T0, FloatReg(RB, 0));
            AsmCode.Alu(jaAnd, jw32, T0, JImm(Integer(Mask)));
            AsmCode.Alu(jaAnd, jw32, FPSCR, JImm(Integer(not Mask)));
            AsmCode.Alu(jaOr, jw32, FPSCR, T0);
          end;
      end;
      if (XO in [38, 70, 134]) or (XO = 711) then
        EmitFloatSummary;
    end
    else if (XO in [40, 72, 136]) or (XO = 264) then
      for var Lane := 0 to Lanes - 1 do
      begin
        AsmCode.Move(jw64, T0, FloatReg(RB, Lane));
        if XO <> 72 then
        begin
          if XO = 264 then
            AsmCode.Move(jw64, T1, JImm(High(Int64)))
          else
            AsmCode.Move(jw64, T1, JImm(Low(Int64)));
          case XO of
            40:
              AsmCode.Alu(jaXor, jw64, T0, T1);
            136:
              AsmCode.Alu(jaOr, jw64, T0, T1);
            264:
              AsmCode.Alu(jaAnd, jw64, T0, T1);
          end;
        end;
        AsmCode.Move(jw64, FloatReg(RT, Lane), T0);
      end
    else if Paired and ((XO = 528) or (XO = 560) or (XO = 592) or (XO = 624)) then
    begin
      AsmCode.Move(jw64, T0, FloatReg(RA, (XO shr 6) and 1));
      AsmCode.Move(jw64, T1, FloatReg(RB, (XO shr 5) and 1));
      AsmCode.Move(jw64, FloatReg(RT, 0), T0);
      AsmCode.Move(jw64, FloatReg(RT, 1), T1);
    end
    else
    begin
      var Mode := XO and 31;
      SlowOperations[Index] := ncoFloatException;
      var SinglePrecision := Op <> 63;
      var ClassifiedLane := 0;
      var Duplicate := Op = 59;
      var CheckSingleUnderflow := SinglePrecision and not (Mode in [10, 11]);
      if Mode <> 23 then
        AsmCode.BranchTest(jcNe, jw32, FPSCR, JImm(7 - 4 * Ord(CheckSingleUnderflow)), Slow);
      if Paired and (Mode in [10, 11]) then
      begin
        ClassifiedLane := Mode and 1;
        var Sum := FloatScratch(ClassifiedLane);
        AsmCode.Move(jw64, T0, FloatReg(RA, 0));
        AsmCode.Move(jw64, Sum, T0);
        AsmCode.AluDouble(jdAdd, Sum, FloatReg(RB, 1));
        AsmCode.Move(jw64, T0, FloatReg(RC, ClassifiedLane xor 1));
        AsmCode.Move(jw64, FloatScratch(ClassifiedLane xor 1), T0);
      end
      else
        for var Lane := 0 to Lanes - 1 do
        begin
          var Dest := FloatScratch(Lane);
          var B := FloatReg(RB, Lane);
          var C := FloatReg(RC, Lane);
          AsmCode.Move(jw64, T0, FloatReg(RA, Lane));
          if Mode = 23 then
          begin
            var Negative := AsmCode.NewLabel;
            var Selected := AsmCode.NewLabel;
            EmitNonNaN(FloatReg(RA, Lane), Slow);
            // Shifted magnitude in T0 also treats negative zero as nonnegative.
            AsmCode.Branch(jcEq, jw64, T0, JImm(0), Selected);
            AsmCode.Branch(jcLt, jw64, FloatReg(RA, Lane), JImm(0), Negative);
            AsmCode.Bind(Selected);
            AsmCode.Move(jw64, T0, C);
            var Done := AsmCode.NewLabel;
            AsmCode.Jump(Done);
            AsmCode.Bind(Negative);
            AsmCode.Move(jw64, T0, B);
            AsmCode.Bind(Done);
            AsmCode.Move(jw64, Dest, T0);
            Continue;
          end;
          AsmCode.Move(jw64, Dest, T0);
          case Mode of
            18:
              begin
                AsmCode.Move(jw64, T1, B);
                AsmCode.Shift(jsShl, jw64, jrT1, 1);
                AsmCode.Branch(jcEq, jw64, T1, JImm(0), Slow);
                AsmCode.AluDouble(jdDiv, Dest, B);
              end;
            20:
              AsmCode.AluDouble(jdSub, Dest, B);
            21:
              AsmCode.AluDouble(jdAdd, Dest, B);
            25:
              AsmCode.AluDouble(jdMul, Dest, C);
          end;
        end;
      if Mode <> 23 then
        for var Lane := 0 to Lanes - 1 do
        begin
          // Keep the guest destination unchanged until both lanes are ready.
          // The slow path supplies PowerPC NaN operand priority and payloads.
          EmitNonNaN(FloatScratch(Lane), Slow);
          if Mode in [10, 11, 20, 21] then
            AsmCode.Branch(jcAboveEq, jw64, T0, T1, Slow);
          if CheckSingleUnderflow then
          begin
            // NI flushes a tiny result before rounding to single precision.
            // Zero and values in the normal range use the same host operation.
            var RoundNormally := AsmCode.NewLabel;
            AsmCode.Move(jw64, T1, JImm(Int64(SingleMinimumNormal shl 1)));
            AsmCode.Branch(jcAboveEq, jw64, T0, T1, RoundNormally);
            AsmCode.Branch(jcEq, jw64, T0, JImm(0), RoundNormally);
            AsmCode.BranchTest(jcNe, jw32, FPSCR, JImm(4), Slow);
            AsmCode.Bind(RoundNormally);
          end;
          if SinglePrecision then
            AsmCode.RoundDoubleToSingle(FloatScratch(Lane));
        end;
      for var Lane := 0 to Lanes - 1 do
      begin
        AsmCode.Move(jw64, T0, FloatScratch(Lane));
        AsmCode.Move(jw64, FloatReg(RT, Lane), T0);
      end;
      if Duplicate then
        AsmCode.Move(jw64, FloatReg(RT, 1), T0);
      if Mode <> 23 then
        EmitFloatClass(FloatReg(RT, ClassifiedLane), SinglePrecision);
    end;
    if Instruction and 1 <> 0 then
      EmitFloatRecord;
  end;

  procedure EmitConditionRegister(XO, RT, RA, RB: Integer);
  begin
    if XO = 150 then // isync
      Exit;
    var Shift := 31 - RT;
    var Mask := Cardinal(1) shl Shift;
    AsmCode.Move(jw32, T0, CR);
    if XO = 0 then // mcrf
    begin
      Shift := 28 - (RT and 28);
      Mask := Cardinal($F) shl Shift;
      AsmCode.Shift(jsShr, jw32, jrT0, 28 - (RA and 28));
      AsmCode.Alu(jaAnd, jw32, T0, JImm($F));
    end
    else
    begin
      AsmCode.Shift(jsShr, jw32, jrT0, 31 - RA);
      AsmCode.Move(jw32, T1, CR);
      AsmCode.Shift(jsShr, jw32, jrT1, 31 - RB);
      if (XO = 129) or (XO = 417) then
        AsmCode.Alu(jaXor, jw32, T1, JImm(1));
      case XO of
        129, 225, 257:
          AsmCode.Alu(jaAnd, jw32, T0, T1);
        193, 289:
          AsmCode.Alu(jaXor, jw32, T0, T1);
      else
        AsmCode.Alu(jaOr, jw32, T0, T1);
      end;
      if (XO in [33, 225]) or (XO = 289) then
        AsmCode.Alu(jaXor, jw32, T0, JImm(1));
      AsmCode.Alu(jaAnd, jw32, T0, JImm(1));
    end;
    AsmCode.Shift(jsShl, jw32, jrT0, Shift);
    AsmCode.Alu(jaAnd, jw32, CR, JImm(Integer(not Mask)));
    AsmCode.Alu(jaOr, jw32, CR, T0);
  end;

  procedure EmitIntegerArithmetic(XO, RT, RA, RB: Integer; Rc: Boolean);
  const
    CarryOperations =[ 8,  10,  136,  138,  200,  202,  232,  234];
  var
    BaseXO: Integer;
    Overflow: Boolean;

    procedure EmitWide(Signed: Boolean);
    begin
      AsmCode.Move(jw32, T0, GuestReg(RA));
      if Signed then
        AsmCode.SignExtend(jw32, jrT0);
      if BaseXO in [8, 40, 104, 136, 200, 232] then
        if Signed then
          AsmCode.Alu(jaXor, jw64, T0, JImm(-1))
        else
          AsmCode.Alu(jaXor, jw32, T0, JImm(-1));
      case BaseXO of
        104:
          AsmCode.Alu(jaAdd, jw64, T0, JImm(1));
        200, 202:
          ;
        232, 234:
          begin
            AsmCode.Move(jw32, T1, JImm(-1));
            if Signed then
              AsmCode.SignExtend(jw32, jrT1);
            AsmCode.Alu(jaAdd, jw64, T0, T1);
          end;
      else
        AsmCode.Move(jw32, T1, GuestReg(RB));
        if Signed then
          AsmCode.SignExtend(jw32, jrT1);
        AsmCode.Alu(jaAdd, jw64, T0, T1);
        if BaseXO in [8, 40] then
          AsmCode.Alu(jaAdd, jw64, T0, JImm(1));
      end;
      if BaseXO in [136, 138, 200, 202, 232, 234] then
      begin
        AsmCode.Move(jw32, T1, XER);
        AsmCode.Shift(jsShr, jw32, jrT1, 29);
        AsmCode.Alu(jaAnd, jw32, T1, JImm(1));
        AsmCode.Alu(jaAdd, jw64, T0, T1);
      end;
    end;

    procedure EmitOverflowCheck;
    begin
      var Fits := AsmCode.NewLabel;
      AsmCode.Move(jw32, T1, T0);
      AsmCode.SignExtend(jw32, jrT1);
      AsmCode.Alu(jaAnd, jw32, XER, JImm(Integer(not Cardinal(XER_OV))));
      AsmCode.Branch(jcEq, jw64, T0, T1, Fits);
      AsmCode.Alu(jaOr, jw32, XER, JImm(Integer(XER_OV or XER_SO)));
      AsmCode.Bind(Fits);
    end;

  begin
    BaseXO := XO and 511;
    Overflow := XO and 512 <> 0;
    case BaseXO of
      11, 75, 235:
        begin
          AsmCode.Move(jw32, T0, GuestReg(RA));
          AsmCode.Move(jw32, T1, GuestReg(RB));
          if BaseXO <> 11 then
          begin
            AsmCode.SignExtend(jw32, jrT0);
            AsmCode.SignExtend(jw32, jrT1);
          end;
          AsmCode.Multiply64(jrT0, jrT1);
          if BaseXO <> 235 then
            AsmCode.Shift(jsShr, jw64, jrT0, 32)
          else if Overflow then
            EmitOverflowCheck;
        end;
      459, 491:
        begin
          var Invalid := AsmCode.NewLabel;
          var Divide := AsmCode.NewLabel;
          var Done := AsmCode.NewLabel;
          AsmCode.Move(jw32, T0, GuestReg(RA));
          AsmCode.Move(jw32, T1, GuestReg(RB));
          if Overflow then
            AsmCode.Alu(jaAnd, jw32, XER, JImm(Integer(not Cardinal(XER_OV))));
          AsmCode.Branch(jcEq, jw32, T1, JImm(0), Invalid);
          if BaseXO = 491 then
          begin
            AsmCode.Branch(jcNe, jw32, T0, JImm(Low(Integer)), Divide);
            AsmCode.Branch(jcEq, jw32, T1, JImm(-1), Invalid);
          end;
          AsmCode.Bind(Divide);
          AsmCode.Divide32(BaseXO = 491);
          AsmCode.Jump(Done);
          AsmCode.Bind(Invalid);
          AsmCode.Move(jw32, T0, JImm(0));
          if Overflow then
            AsmCode.Alu(jaOr, jw32, XER, JImm(Integer(XER_OV or XER_SO)));
          AsmCode.Bind(Done);
        end;
    else
      if Overflow then
      begin
        EmitWide(True);
        EmitOverflowCheck;
      end;
      if not Overflow or (BaseXO in CarryOperations) then
        EmitWide(False);
      if BaseXO in CarryOperations then
      begin
        AsmCode.Move(jw64, T1, T0);
        AsmCode.Shift(jsShr, jw64, jrT1, 32);
        AsmCode.Alu(jaAnd, jw32, T1, JImm(1));
        AsmCode.Shift(jsShl, jw32, jrT1, 29);
        AsmCode.Alu(jaAnd, jw32, XER, JImm(Integer(not Cardinal(XER_CA))));
        AsmCode.Alu(jaOr, jw32, XER, T1);
      end;
    end;
    AsmCode.Move(jw32, GuestReg(RT), T0);
    if Rc then
      EmitCompare(0, T0, JImm(0), jcLt);
  end;

  procedure EmitShift(XO, RT, RB: Integer);
  begin
    AsmCode.Move(jw32, T0, GuestReg(RT));
    if XO = 824 then
      AsmCode.Move(jw32, T1, JImm(RB))
    else
      AsmCode.Move(jw32, T1, GuestReg(RB));
    var Large := AsmCode.NewLabel;
    var Done := AsmCode.NewLabel;
    if XO >= 792 then
    begin
      AsmCode.Alu(jaAnd, jw32, XER, JImm(Integer(not Cardinal(XER_CA))));
      AsmCode.Move(jw32, T2, T0);
      AsmCode.BranchTest(jcNe, jw32, T1, JImm(32), Large);
      AsmCode.Shift32ByT1(jsSar, jrT0);
      AsmCode.Branch(jcGe, jw32, T2, JImm(0), Done);
      AsmCode.Move(jw32, JT6, T0);
      AsmCode.Shift32ByT1(jsShl, jrT6);
      AsmCode.Branch(jcEq, jw32, JT6, T2, Done);
      AsmCode.Alu(jaOr, jw32, XER, JImm(XER_CA));
      AsmCode.Jump(Done);
      AsmCode.Bind(Large);
      AsmCode.Shift(jsSar, jw32, jrT0, 31);
      AsmCode.Branch(jcEq, jw32, T0, JImm(0), Done);
      AsmCode.Alu(jaOr, jw32, XER, JImm(XER_CA));
    end
    else
    begin
      AsmCode.BranchTest(jcNe, jw32, T1, JImm(32), Large);
      if XO = 24 then
        AsmCode.Shift32ByT1(jsShl, jrT0)
      else
        AsmCode.Shift32ByT1(jsShr, jrT0);
      AsmCode.Jump(Done);
      AsmCode.Bind(Large);
      AsmCode.Move(jw32, T0, JImm(0));
    end;
    AsmCode.Bind(Done);
  end;

  procedure EmitCacheOperation(Operation: TNativeCacheOperation);
  begin
    // The block exits before the dispatcher commits the operation. In particular,
    // writing HID0 can reset the executable cache containing this code.
    AsmCode.Move(jw32, JMem(jrSelf, NativeInt(@FNativeCacheOperand) - NativeInt(Self)), T0);
    AsmCode.Move(jw8, JMem(jrSelf, NativeInt(@FNativeCacheOperation) - NativeInt(Self)), JImm(Ord(Operation)));
  end;

  procedure EmitExactFloatCall(Index: Integer);
  begin
    var Slow := AsmCode.NewLabel;
    SlowOperations[Index] := ncoExactFloat;
    SlowPaths[Index] := Slow;
    CheckFloatingPointEnabled(Slow);
    AsmCode.BranchTest(jcNe, jw32, MSR, JImm(MSRFloatingPointExceptions), Slow);
    AsmCode.Move(jw32, T1, JImm(Instructions[Index]));
    CallDataCache(@NativeExecuteFP, JReg(jrSelf), JImm(Index * 4), JImm(1), False);
  end;

  procedure EmitDeferredInstruction(Operation: TNativeCacheOperation; Instruction: Cardinal);
  begin
    AsmCode.Move(jw32, T0, JImm(Instruction));
    EmitCacheOperation(Operation);
  end;

  procedure EmitDataCacheOperation(Command: TGekkoDataCacheCommand; RA, RB: Integer);
  begin
    AsmCode.Move(jw32, T0, GuestBase(RA));
    AsmCode.Alu(jaAdd, jw32, T0, GuestReg(RB));
    EmitCacheOperation(ncoDataCache);
    AsmCode.Move(jw8, JMem(jrSelf, NativeInt(@FNativeCacheCommand) - NativeInt(Self)), JImm(Ord(Command)));
  end;

  procedure EmitCacheMaintenance(RA, RB, Index: Integer; Command: TGekkoDataCacheCommand);
  begin
    var Slow := AsmCode.NewLabel;
    SlowPaths[Index] := Slow;
    SlowOperations[Index] := ncoCacheMaintenance;
    if FNativeRAMSize < GekkoCacheLineSize then
    begin
      AsmCode.Jump(Slow);
      Exit;
    end;
    var Permission := GameCubeRAMRead;
    if Command = dccInvalidate then
    begin
      AsmCode.BranchTest(jcNe, jw32, MSR, JImm(MSRProblemState), Slow);
      Permission := GameCubeRAMWrite;
    end;
    AsmCode.Move(jw32, T1, GuestBase(RA));
    AsmCode.Alu(jaAdd, jw32, T1, GuestReg(RB));
    if Command = dccZero then
    begin
      CallDataCache(@GekkoNativeZeroLine, JReg(jrSelf), JCtx, JImm(0), False);
      AsmCode.Branch(jcEq, jw32, T0, JImm(0), Slow);
      Exit;
    end;
    AsmCode.Move(jw32, T2, T1);
    AsmCode.Shift(jsShr, jw32, jrT2, FastmemBlockShift);
    AsmCode.Shift(jsShl, jw32, jrT2, 3);
    AsmCode.Move(jw64, T0, JImm(NativeInt(FFastmem.BATTableAddress)));
    AsmCode.Move(jw64, T0, JMem(jrT0, 0));
    AsmCode.Alu(jaAdd, jw64, T2, T0);
    AsmCode.BranchTest(jcEq, jw32, JMem(jrT2, 4), JImm(Permission), Slow);
    AsmCode.Alu(jaAnd, jw32, T1, JImm((FastmemBlockSize - 1) and not (GekkoCacheLineSize - 1)));
    AsmCode.Alu(jaAdd, jw32, T1, JMem(jrT2, 0));
    AsmCode.Branch(jcAbove, jw32, T1, JImm(FNativeRAMSize - GekkoCacheLineSize), Slow);
    CallDataCache(@GekkoNativeCacheMaintenance, JReg(jrSelf), JImm(Ord(Command)), JCtx, False);
    AsmCode.Branch(jcEq, jw32, T0, JImm(0), Slow);
  end;

  procedure EmitSpecialRegister(Instruction: Cardinal; RT, Index: Integer; Writing: Boolean);

    procedure DivideByTimebaseRate;
    begin
      AsmCode.Move(jw64, T1, JImm(12));
      AsmCode.DivideUnsigned64;
    end;

    procedure ReadTimebaseTick;
    begin
      AsmCode.Move(jw64, T0, JMem(jrSelf, NativeInt(@FTicks) - NativeInt(Self)));
      AsmCode.Alu(jaAdd, jw64, T0, JImm(CyclePrefix[Index + 1]));
      if LoopStart >= 0 then
      begin
        AsmCode.Move(jw32, T1, JMem(jrSelf, NativeInt(@FNativeCycleBudget) - NativeInt(Self)));
        AsmCode.Alu(jaSub, jw32, T1, CycleBudget);
        AsmCode.Alu(jaAdd, jw64, T0, T1);
      end;
      DivideByTimebaseRate;
    end;

  begin
    var Spr := NativeSPRIndex(Instruction);
    if Writing and (Spr = HID0) then
    begin
      AsmCode.Move(jw32, T0, GuestReg(RT));
      var Current := JMem(jrSelf, NativeInt(@FSPR[HID0]) - NativeInt(Self));
      var Slow := AsmCode.NewLabel;
      SlowPaths[Index] := Slow;
      SlowOperations[Index] := ncoWriteHID0;
      AsmCode.BranchTest(jcNe, jw32, T0, JImm(InstructionCacheInvalidate or DataCacheInvalidate), Slow);
      AsmCode.Move(jw32, T1, Current);
      AsmCode.Alu(jaXor, jw32, T1, T0);
      AsmCode.BranchTest(jcNe, jw32, T1, JImm(InstructionCacheEnable or DataCacheEnable), Slow);
      AsmCode.Move(jw32, Current, T0);
      Exit;
    end;
    var Offset := JMem(jrSelf, NativeInt(@FTimeBaseOffset) - NativeInt(Self));
    var Deadline := JMem(jrSelf, NativeInt(@FDecrementerDeadline) - NativeInt(Self));
    if Spr = 22 then
    begin
      ReadTimebaseTick;
      AsmCode.Move(jw64, JT6, T0);
      AsmCode.Move(jw64, T0, Deadline);
      DivideByTimebaseRate;
      AsmCode.Alu(jaSub, jw64, T0, JT6);
      AsmCode.Alu(jaSub, jw64, T0, JImm(1));
      if Writing then
      begin
        var Store := AsmCode.NewLabel;
        AsmCode.Branch(jcLt, jw32, T0, JImm(0), Store);
        AsmCode.Branch(jcGe, jw32, GuestReg(RT), JImm(0), Store);
        AsmCode.Move(jw8, JMem(jrSelf, NativeInt(@FDecrementerPending) - NativeInt(Self)), JImm(1));
        AsmCode.Bind(Store);
        AsmCode.Move(jw32, T0, GuestReg(RT));
        AsmCode.Alu(jaAdd, jw64, T0, JT6);
        AsmCode.Alu(jaAdd, jw64, T0, JImm(1));
        AsmCode.Move(jw64, T1, JImm(12));
        AsmCode.Multiply64(jrT0, jrT1);
        AsmCode.Move(jw64, Deadline, T0);
      end
      else
        AsmCode.Move(jw32, GuestReg(RT), T0);
      Exit;
    end;
    if not Writing and ((Spr = 268) or (Spr = 269)) then
    begin
      ReadTimebaseTick;
      AsmCode.Alu(jaAdd, jw64, T0, Offset);
      if Spr = 269 then
        AsmCode.Shift(jsShr, jw64, jrT0, 32);
      AsmCode.Move(jw32, GuestReg(RT), T0);
      Exit;
    end;
    if Writing and ((Spr = 284) or (Spr = 285)) then
    begin
      ReadTimebaseTick;
      AsmCode.Move(jw64, T2, T0);
      AsmCode.Alu(jaAdd, jw64, T0, Offset);
      AsmCode.Move(jw32, T1, GuestReg(RT));
      if Spr = 284 then
      begin
        AsmCode.Shift(jsShr, jw64, jrT0, 32);
        AsmCode.Shift(jsShl, jw64, jrT0, 32);
      end
      else
      begin
        AsmCode.Move(jw32, T0, T0);
        AsmCode.Shift(jsShl, jw64, jrT1, 32);
      end;
      AsmCode.Alu(jaOr, jw64, T0, T1);
      AsmCode.Alu(jaSub, jw64, T0, T2);
      AsmCode.Move(jw64, Offset, T0);
      Exit;
    end;
    if Writing and ((Spr = MMCR0) or (Spr = MMCR1)) then
    begin
      EmitDeferredInstruction(ncoWriteMonitor, Instruction);
      Exit;
    end;
    var RegisterIndex := Spr;
    if not Writing then
      RegisterIndex := PerformanceSPR(Spr);
    var Special := JMem(jrSelf, NativeInt(@FSPR[RegisterIndex]) - NativeInt(Self));
    case Spr of
      1:
        Special := XER;
      8:
        Special := LR;
      9:
        Special := CTR;
      287:
        if not Writing then
          Special := JImm($00083214);
    end;
    if Writing then
    begin
      AsmCode.Move(jw32, T0, GuestReg(RT));
      AsmCode.Move(jw32, Special, T0);
    end
    else
    begin
      AsmCode.Move(jw32, T0, Special);
      AsmCode.Move(jw32, GuestReg(RT), T0);
    end;
  end;

  procedure EmitExtended(Instruction: Cardinal; RT, RA, Index: Integer);
  begin
    var RB := Integer(Instruction shr 11 and 31);
    var XO := Integer(Instruction shr 1 and 1023);
    var Mem := NativeIndexedMemory(XO);
    if Mem <> 0 then
    begin
      EmitMemory(Mem, RT, RA, Index, GuestReg(RB), (XO = 534) or (XO = 662) or
        (XO = 790) or (XO = 918), XO = 983);
      Exit;
    end;
    case XO of
      4:
        EmitDeferredInstruction(ncoTrap, Instruction);
      533, 597, 661, 725:
        EmitDeferredInstruction(ncoString, Instruction);
      0:
        begin
          AsmCode.Move(jw32, T0, GuestReg(RA));
          EmitCompare(RT shr 2, T0, GuestReg(RB), jcLt);
        end;
      32:
        begin
          AsmCode.Move(jw32, T0, GuestReg(RA));
          EmitCompare(RT shr 2, T0, GuestReg(RB), jcBelow);
        end;
      19, 83:
        begin
          if XO = 19 then
            AsmCode.Move(jw32, T0, CR)
          else
            AsmCode.Move(jw32, T0, MSR);
          AsmCode.Move(jw32, GuestReg(RT), T0);
          if Instruction and 1 <> 0 then
            EmitCompare(0, T0, JImm(0), jcLt);
        end;
      20, 150:
        EmitReservation(RT, RA, RB, Index, XO = 20);
      146:
        begin
          var Done := AsmCode.NewLabel;
          var Slow := AsmCode.NewLabel;
          SlowPaths[Index] := Slow;
          SlowOperations[Index] := ncoWriteMSR;
          AsmCode.Move(jw32, T0, GuestReg(RT));
          AsmCode.BranchTest(jcEq, jw32, T0, JImm(MSRFloatingPointExceptions), Done);
          AsmCode.BranchTest(jcNe, jw32, FPSCR, JImm($40000000), Slow);
          AsmCode.Bind(Done);
          AsmCode.Move(jw32, MSR, T0);
        end;
      306:
        begin
          AsmCode.Move(jw32, T0, GuestReg(RB));
          EmitCacheOperation(ncoInvalidateTranslation);
        end;
      982:
        begin
          AsmCode.Move(jw32, T0, GuestBase(RA));
          AsmCode.Alu(jaAdd, jw32, T0, GuestReg(RB));
          EmitCacheOperation(ncoInvalidateInstruction);
        end;
      54:
        EmitCacheMaintenance(RA, RB, Index, dccStore);
      86:
        EmitCacheMaintenance(RA, RB, Index, dccFlush);
      470:
        EmitCacheMaintenance(RA, RB, Index, dccInvalidate);
      1014:
        EmitCacheMaintenance(RA, RB, Index, dccZero);
      339, 371, 467:
        EmitSpecialRegister(Instruction, RT, Index, XO = 467);
      11, 75:
        EmitIntegerArithmetic(XO, RT, RA, RB, Instruction and 1 <> 0);
      246, 278, 566, 598, 854:
        ;
      144, 512:
        begin
          var Mask: Cardinal := 0;
          if XO = 144 then
          begin
            for var Field := 0 to 7 do
              if Instruction and (Cardinal(1) shl (19 - Field)) <> 0 then
                Mask := Mask or (Cardinal($F0000000) shr (4 * Field));
            AsmCode.Move(jw32, T0, GuestReg(RT));
            AsmCode.Alu(jaAnd, jw32, T0, JImm(Integer(Mask)));
          end
          else
          begin
            var Shift := 28 - (RT and 28);
            Mask := Cardinal($F) shl Shift;
            AsmCode.Move(jw32, T0, XER);
            AsmCode.Shift(jsShr, jw32, jrT0, 28);
            AsmCode.Alu(jaAnd, jw32, T0, JImm($E));
            AsmCode.Shift(jsShl, jw32, jrT0, Shift);
            AsmCode.Alu(jaAnd, jw32, XER, JImm($1FFFFFFF));
          end;
          AsmCode.Alu(jaAnd, jw32, CR, JImm(Integer(not Mask)));
          AsmCode.Alu(jaOr, jw32, CR, T0);
        end;
      24, 26, 28, 60, 124, 284, 316, 412, 444, 476, 536, 792, 824, 922, 954:
        begin
          case XO of
            24, 536, 792, 824:
              EmitShift(XO, RT, RB);
            26:
              begin
                AsmCode.Move(jw32, T0, GuestReg(RT));
                AsmCode.CountLeadingZeros32(jrT0);
              end;
            922, 954:
              begin
                AsmCode.Move(jw32, T0, GuestReg(RT));
                var Shift := 16 + 8 * Ord(XO = 954);
                AsmCode.Shift(jsShl, jw32, jrT0, Shift);
                AsmCode.Shift(jsSar, jw32, jrT0, Shift);
              end;
          else
            AsmCode.Move(jw32, T0, GuestReg(RT));
            AsmCode.Move(jw32, T1, GuestReg(RB));
            if (XO = 60) or (XO = 412) then
              AsmCode.Alu(jaXor, jw32, T1, JImm(-1));
            case XO of
              28, 60, 476:
                AsmCode.Alu(jaAnd, jw32, T0, T1);
              124, 412, 444:
                AsmCode.Alu(jaOr, jw32, T0, T1);
              284, 316:
                AsmCode.Alu(jaXor, jw32, T0, T1);
            end;
            if (XO = 124) or (XO = 284) or (XO = 476) then
              AsmCode.Alu(jaXor, jw32, T0, JImm(-1));
          end;
          AsmCode.Move(jw32, GuestReg(RA), T0);
          if Instruction and 1 <> 0 then
            EmitCompare(0, T0, JImm(0), jcLt);
        end;
    else
      EmitIntegerArithmetic(XO, RT, RA, RB, Instruction and 1 <> 0);
    end;
  end;

begin
  CachedData := DataCacheEnabled;
  {$IFDEF GC_FASTMEM_ARENA}
  Arena := FFastmem.Arena;
  Recoverable := not CachedData and (Arena <> nil) and Arena.CanRecover;
  if Recoverable then
    FillChar(FaultSites, SizeOf(FaultSites), 0);
  {$ENDIF}
  Candidate := Default(TNativeBlock);
  Candidate.EntryPC := Block^.EntryPC;
  Candidate.EntryPhysical := Block^.EntryPhysical;
  Candidate.EntryInstruction := Block^.EntryInstruction;
  Candidate.MonitorControl := Block^.MonitorControl;
  Candidate.SingleStepMonitor := Block^.SingleStepMonitor;
  Candidate.EntryLine := Block^.EntryLine;
  Candidate.HashedLines := Ord(Candidate.EntryLine.ITLB.NextWay <> nil);
  Candidate.InstructionEpoch := FMMU.InstructionGenerationAddress^;
  Candidate.LinkEpoch := FNativeLinkEpoch;
  Candidate.InstructionMode := FMSR and (MSRInstructionRelocation or MSRProblemState);
  Candidate.Analyzed := True;
  for var Index := 0 to High(Candidate.Exits) do
    Candidate.Exits[Index].Site := -1;
  Count := AnalyzeNativeBlock(WordIndex, Candidate, Instructions);
  if Count = 0 then
  begin
    Block^.Analyzed := True;
    Exit;
  end;
  Move(Instructions[0], Candidate.Words[0], Count * SizeOf(Cardinal));
  if Candidate.EntryLine.Generation <> nil then
  begin
    var Tag := FLastInstructionLine^.Tag;
    BindNativeLine(Candidate.EntryLine, (Tag shr 5) and $7F, FindCachedInstructionWay(Tag), Block^.EntryLine.ITLB);
  end;
  var RequiredRoom := 16384;
  CyclePrefix[0] := 0;
  MemoryPrefix[0] := 0;
  FloatPrefix[0] := 0;
  for var Index := 0 to Count - 1 do
  begin
    CyclePrefix[Index + 1] := CyclePrefix[Index] + GekkoInstructionCycles(Instructions[Index]);
    if (Candidate.MonitorControl <> 0) and not Candidate.SingleStepMonitor then
    begin
      var Events := MonitorEvents(Instructions[Index]);
      MemoryPrefix[Index + 1] := MemoryPrefix[Index] + Ord(meLoadStore in Events);
      FloatPrefix[Index + 1] := FloatPrefix[Index] + Ord(meFloat in Events);
    end;
    if IsPairedIndexed(Instructions[Index]) or (Instructions[Index] shr 26 in [56, 57, 60, 61]) then
      Inc(RequiredRoom, 4096)
    else if Instructions[Index] shr 26 in [4, 46, 47, 59, 63] then
      Inc(RequiredRoom, 1024);
  end;
  Candidate.Cycles := CyclePrefix[Count];
  Candidate.ChangesMSR := ChangesNativeMSR(Instructions[Count - 1]);
  var IsLoop := Candidate.IsLoop;
  AsmCode := FNative;
  if not AsmCode.Room(RequiredRoom) then
  begin
    ClearNativeCode;
  end;
  AsmCode.ForgetLabels;
  Code := AsmCode.Here;
  CR := JMem(jrSelf, NativeInt(@FCR) - NativeInt(Self));
  XER := JMem(jrSelf, NativeInt(@FXER) - NativeInt(Self));
  MSR := JMem(jrSelf, NativeInt(@FMSR) - NativeInt(Self));
  FPSCR := JMem(jrSelf, NativeInt(@FFPSCR) - NativeInt(Self));
  PC := JMem(jrSelf, NativeInt(@FPC) - NativeInt(Self));
  LR := JMem(jrSelf, NativeInt(@FLR) - NativeInt(Self));
  CTR := JMem(jrSelf, NativeInt(@FCTR) - NativeInt(Self));
  InstructionBudget := JMem(jrSelf, NativeInt(@FNativeInstructionBudget) - NativeInt(Self));
  LoopStart := -1;
  CacheGuestRegisters(IsLoop);
  if IsLoop then
  begin
    LoopStart := AsmCode.NewLabel;
    AsmCode.Move(jw32, Retired, JImm(0));
    AsmCode.Move(jw32, CycleBudget, JMem(jrSelf, NativeInt(@FNativeCycleBudget) - NativeInt(Self)));
    AsmCode.Bind(LoopStart);
    if Candidate.LineCount <> 0 then
      EmitNativeBoundLine(@Block^.EntryLine, Candidate.HashedLines and 1 <> 0, Candidate.EntryPC);
  end;
  FillChar(SlowPaths, SizeOf(SlowPaths), $FF);
  FillChar(SlowOperations, SizeOf(SlowOperations), Ord(ncoNone));
  FillChar(GatherPaths, SizeOf(GatherPaths), $FF);
  FillChar(LineMissPaths, SizeOf(LineMissPaths), $FF);
  FillChar(CachedMemory, SizeOf(CachedMemory), $FF);
  var ProgramPaths: array[0..NativeMaxLines * InstructionLineWords - 1] of TJitLabel;
  var ProgramCauses: array[0..NativeMaxLines * InstructionLineWords - 1] of Cardinal;
  FillChar(ProgramPaths, SizeOf(ProgramPaths), $FF);
  var GroupEnd := -1;
  var AfterGroup: TJitLabel := -1;
  CheckedFP := False;
  var CheckedHID2: Cardinal := 0;
  for var Index := 0 to Count - 1 do
  begin
    // Touch the resident line at the fetch boundary, including the instruction
    // that may subsequently leave native code on a guarded data access.
    if (Index = GroupEnd) and (AfterGroup >= 0) then
    begin
      AsmCode.Bind(AfterGroup);
      AfterGroup := -1;
    end;
    var Position := WordIndex + Index;
    if (Position <> 0) and (Position mod InstructionLineWords = 0) then
    begin
      LineMissPaths[Index] := AsmCode.NewLabel;
      var LineIndex := Position div InstructionLineWords - 1;
      if Candidate.HashedLines = 0 then
      begin
        var Binding: PNativeLineDependency := @Block^.Lines[LineIndex];
        AsmCode.Move(jw64, JT6, JImm(NativeInt(Binding)));
        AsmCode.Move(jw64, T1, JMem(jrT6, NativeInt(@Binding^.Generation) - NativeInt(Binding)));
        AsmCode.Branch(jcEq, jw64, T1, JImm(0), LineMissPaths[Index]);
        AsmCode.Move(jw64, T0, JMem(jrT6, NativeInt(@Binding^.Expected) - NativeInt(Binding)));
        AsmCode.Branch(jcNe, jw64, T0, JMem(jrT1, 0), LineMissPaths[Index]);
        EmitNativeBoundLine(Binding, False, Candidate.EntryPC + Cardinal(Index * 4), -1, True);
        FetchResumes[LineIndex] := AsmCode.NewLabel;
        AsmCode.Bind(FetchResumes[LineIndex]);
      end
      else
        EmitNativeBoundLine(@Block^.Lines[LineIndex], Candidate.HashedLines and (2 shl LineIndex) <> 0,
          Candidate.EntryPC + Cardinal(Index * 4), LineMissPaths[Index]);
    end;
    var Instruction := Instructions[Index];
    var Op := Integer(Instruction shr 26);
    var RT := Integer(Instruction shr 21 and 31);
    var RA := Integer(Instruction shr 16 and 31);
    var Imm := Integer(SignedField(Instruction, 16));
    // Guards dominate subsequent paired instructions up to the next mtspr HID2.
    if (Op = 31) and (Instruction shr 1 and 1023 = 467) and (NativeSPRIndex(Instruction) = HID2) then
      CheckedHID2 := 0;
    var Required := RequiredHID2(Op) and not CheckedHID2;
    if Required <> 0 then
    begin
      ProgramPaths[Index] := AsmCode.NewLabel;
      CheckedHID2 := CheckedHID2 or Required;
      ProgramCauses[Index] := ProgramIllegal;
      var HID2Register := JMem(jrSelf, NativeInt(@FSPR[HID2]) - NativeInt(Self));
      AsmCode.Move(jw32, T0, HID2Register);
      AsmCode.Alu(jaAnd, jw32, T0, JImm(Integer(Required)));
      AsmCode.Branch(jcNe, jw32, T0, JImm(Integer(Required)), ProgramPaths[Index]);
    end
    else if RequiresSupervisor(Instruction) then
    begin
      ProgramPaths[Index] := AsmCode.NewLabel;
      ProgramCauses[Index] := ProgramPrivileged;
      AsmCode.BranchTest(jcNe, jw32, MSR, JImm(MSRProblemState), ProgramPaths[Index]);
    end;
    if (Index >= GroupEnd) and (Op in [32, 36]) then
      GroupEnd := EmitWordGroup(Index, Position mod InstructionLineWords, AfterGroup);
    case Op of
      3:
        EmitDeferredInstruction(ncoTrap, Instruction);
      4:
        if Instruction shr 1 and 1023 = 1014 then
          EmitDataCacheOperation(dccZeroLocked, RA, Integer(Instruction shr 11 and 31))
        else if IsPairedIndexed(Instruction) then
          EmitPairedMemory(Instruction, Op, RT, RA, Index)
        else if IsFloatEstimate(Instruction) then
          EmitDeferredInstruction(ncoEstimate, Instruction)
        else if IsSingleMultiply(Instruction) then
          EmitSingleMultiply(Instruction, RT, RA, Index)
        else if FNativeFusedDouble and IsFusedArithmetic(Instruction) then
          EmitFused(Instruction, RT, RA, Index)
        else if IsExactFloat(Instruction) then
          EmitExactFloatCall(Index)
        else
          EmitFloat(Instruction, Op, RT, RA, Index);
      59, 63:
        if IsFloatEstimate(Instruction) then
        begin
          if Op = 63 then
            EmitReciprocalSquareRoot(Instruction, RT, Index)
          else
            EmitDeferredInstruction(ncoEstimate, Instruction);
        end
        else if IsSingleMultiply(Instruction) then
          EmitSingleMultiply(Instruction, RT, RA, Index)
        else if FNativeFusedDouble and IsFusedArithmetic(Instruction) then
          EmitFused(Instruction, RT, RA, Index)
        else if IsExactFloat(Instruction) then
          EmitExactFloatCall(Index)
        else
          EmitFloat(Instruction, Op, RT, RA, Index);
      7:
        begin
          AsmCode.Move(jw32, T0, GuestReg(RA));
          AsmCode.Move(jw32, T1, JImm(Imm));
          AsmCode.Multiply32(jrT0, jrT1);
          AsmCode.Move(jw32, GuestReg(RT), T0);
        end;
      10:
        EmitCompare(RT shr 2, GuestReg(RA), JImm(Instruction and $FFFF), jcBelow);
      11:
        EmitCompare(RT shr 2, GuestReg(RA), JImm(Imm), jcLt);
      8, 12, 13:
        begin
          AsmCode.Move(jw32, T0, GuestReg(RA));
          if Op = 8 then
            AsmCode.Alu(jaXor, jw32, T0, JImm(-1));
          AsmCode.Move(jw32, T1, JImm(Imm));
          AsmCode.Alu(jaAdd, jw64, T0, T1);
          if Op = 8 then
            AsmCode.Alu(jaAdd, jw64, T0, JImm(1));
          AsmCode.Move(jw64, T1, T0);
          AsmCode.Shift(jsShr, jw64, jrT1, 32);
          AsmCode.Alu(jaAnd, jw32, T1, JImm(1));
          AsmCode.Shift(jsShl, jw32, jrT1, 29);
          AsmCode.Alu(jaAnd, jw32, XER, JImm(Integer(not Cardinal(XER_CA))));
          AsmCode.Alu(jaOr, jw32, XER, T1);
          AsmCode.Move(jw32, GuestReg(RT), T0);
          if Op = 13 then
            EmitCompare(0, T0, JImm(0), jcLt);
        end;
      14, 15:
        begin
          AsmCode.Move(jw32, T0, GuestBase(RA));
          if Op = 15 then
            Imm := Imm shl 16;
          AsmCode.Alu(jaAdd, jw32, T0, JImm(Imm));
          AsmCode.Move(jw32, GuestReg(RT), T0);
        end;
      16, 18:
        EmitBranch(Instruction, Op, RT, RA, Index);
      17:
        begin
          AsmCode.Move(jw32, T0, PC);
          AsmCode.Alu(jaAdd, jw32, T0, JImm(Count * 4));
          AsmCode.Move(jw32, JMem(jrSelf, NativeInt(@FSPR[26]) - NativeInt(Self)), T0);
          AsmCode.Move(jw32, T0, MSR);
          AsmCode.Alu(jaAnd, jw32, T0, JImm(Integer(SavedMSRMask)));
          AsmCode.Move(jw32, JMem(jrSelf, NativeInt(@FSPR[27]) - NativeInt(Self)), T0);
          AsmCode.Alu(jaAnd, jw32, MSR, JImm(Integer(not Cardinal(ExceptionMSRClear))));
          var LowVector := AsmCode.NewLabel;
          AsmCode.Move(jw32, T0, JImm($C00 - Count * 4));
          AsmCode.BranchTest(jcEq, jw32, MSR, JImm($40), LowVector);
          AsmCode.Alu(jaAdd, jw32, T0, JImm(Integer($FFF00000)));
          AsmCode.Bind(LowVector);
          AsmCode.Move(jw32, PC, T0);
        end;
      19:
        begin
          var XO := Integer(Instruction shr 1 and 1023);
          if (XO = 16) or (XO = 528) then
            EmitBranch(Instruction, Op, RT, RA, Index)
          else if XO = 50 then
          begin
            AsmCode.Move(jw32, T0, JMem(jrSelf, NativeInt(@FSPR[26]) - NativeInt(Self)));
            AsmCode.Alu(jaAnd, jw32, T0, JImm(-4));
            AsmCode.Alu(jaSub, jw32, T0, JImm(Count * 4));
            AsmCode.Move(jw32, PC, T0);
            AsmCode.Move(jw32, T0, JMem(jrSelf, NativeInt(@FSPR[27]) - NativeInt(Self)));
            AsmCode.Alu(jaAnd, jw32, T0, JImm(Integer(SavedMSRMask)));
            AsmCode.Move(jw32, MSR, T0);
          end
          else
            EmitConditionRegister(XO, RT, RA, Integer(Instruction shr 11 and 31));
        end;
      20, 21, 23:
        begin
          AsmCode.Move(jw32, T0, GuestReg(RT));
          var Shift := Integer(Instruction shr 11 and 31);
          if Op = 23 then
          begin
            var RotateDone := AsmCode.NewLabel;
            AsmCode.Move(jw32, T1, GuestReg(Shift));
            AsmCode.BranchTest(jcEq, jw32, T1, JImm(31), RotateDone);
            AsmCode.Move(jw32, T2, T0);
            AsmCode.Shift32ByT1(jsShl, jrT0);
            AsmCode.Alu(jaXor, jw32, T1, JImm(-1));
            AsmCode.Alu(jaAdd, jw32, T1, JImm(1));
            AsmCode.Shift32ByT1(jsShr, jrT2);
            AsmCode.Alu(jaOr, jw32, T0, T2);
            AsmCode.Bind(RotateDone);
          end
          else if Shift <> 0 then
          begin
            AsmCode.Move(jw32, T1, T0);
            AsmCode.Shift(jsShl, jw32, jrT0, Shift);
            AsmCode.Shift(jsShr, jw32, jrT1, 32 - Shift);
            AsmCode.Alu(jaOr, jw32, T0, T1);
          end;
          var Mask := RotateMask(Integer(Instruction shr 6 and 31), Integer(Instruction shr 1 and 31));
          AsmCode.Alu(jaAnd, jw32, T0, JImm(Integer(Mask)));
          if Op = 20 then
          begin
            AsmCode.Move(jw32, T1, GuestReg(RA));
            AsmCode.Alu(jaAnd, jw32, T1, JImm(Integer(not Mask)));
            AsmCode.Alu(jaOr, jw32, T0, T1);
          end;
          AsmCode.Move(jw32, GuestReg(RA), T0);
          if Instruction and 1 <> 0 then
            EmitCompare(0, T0, JImm(0), jcLt);
        end;
      24..29:
        begin
          AsmCode.Move(jw32, T0, GuestReg(RT));
          var Value := Instruction and $FFFF;
          if Odd(Op) then
            Value := Value shl 16;
          AsmCode.Alu(LogicOps[Op], jw32, T0, JImm(Integer(Value)));
          AsmCode.Move(jw32, GuestReg(RA), T0);
          if Op >= 28 then
            EmitCompare(0, T0, JImm(0), jcLt);
        end;
      31:
        EmitExtended(Instruction, RT, RA, Index);
      32..45, 48..55:
        EmitMemory(Op, RT, RA, Index, JImm(Imm));
      46, 47:
        EmitWordRange(RT, RA, Index, JImm(Imm), Op = 46);
      56, 57, 60, 61:
        EmitPairedMemory(Instruction, Op, RT, RA, Index);
    end;
    FPResumes[Index] := -1;
    if (SlowOperations[Index] in [ncoFloatException, ncoExactFloat]) and
      (SlowPaths[Index] >= 0) then
    begin
      FPResumes[Index] := AsmCode.NewLabel;
      AsmCode.Bind(FPResumes[Index]);
    end;
  end;
  if LoopStart < 0 then
  begin
    var LinkSlot := -1;
    var Last := Instructions[Count - 1];
    var CacheInvalidate := (Last shr 26 = 31) and (Last shr 1 and 1023 = 470);
    if (Candidate.EntryLine.Generation <> nil) and not Candidate.SingleStepMonitor and
      (Candidate.ChangesMSR or CacheInvalidate or not EndsNativeState(Last)) then
      LinkSlot := 0;
    LeaveBlock(JImm((Int64(Candidate.Cycles) shl 32) or Count), Count, LinkSlot,
      (Last shr 26 = 19) and (Last shr 1 and 1023 = 50));
  end;
  for var Index := 0 to Count - 1 do
    if CachedMemory[Index].Resume >= 0 then
    begin
      var Width := CachedMemory[Index].Width;
      var Storing := CachedMemory[Index].Writing;
      AsmCode.Bind(CachedMemory[Index].CheckBAT);
      EmitLockedCacheAddress(Index, Width, Storing);
      EmitFastmemAddress(Index, Width, Storing, CachedMemory[Index].Alignment, False, False,
        CachedMemory[Index].AllowUnaligned, True);
      AsmCode.Bind(CachedMemory[Index].Uncached);
      EmitRAMAddress(Index, Width, Storing, False);
      AsmCode.Jump(CachedMemory[Index].Resume);
      AsmCode.Bind(CachedMemory[Index].OtherWay);
      CallDataCache(@GekkoNativeDataLine, JReg(jrSelf), JCtx, JImm(Ord(Storing)), True);
      AsmCode.Branch(jcEq, jw64, T0, JImm(0), SlowPaths[Index]);
      AsmCode.Move(jw64, T1, T0);
      if Storing and (FNativeRAMVersions <> nil) then
        AsmCode.Move(jw32, T2, JImm(-1));
      AsmCode.Jump(CachedMemory[Index].Resume);
    end;
  for var Index := 0 to Count - 1 do
    if SlowPaths[Index] >= 0 then
    begin
      AsmCode.Bind(SlowPaths[Index]);
      {$IFDEF GC_FASTMEM_ARENA}
      if Recoverable then
        for var FaultAddress in FaultSites[Index].Access do
          if FaultAddress <> nil then
            Arena.AddFaultSite(FaultAddress, FaultSites[Index].Jump, AsmCode.Offset);
      {$ENDIF}
      if FPResumes[Index] >= 0 then
      begin
        var Deferred := AsmCode.NewLabel;
        AsmCode.BranchTest(jcEq, jw32, MSR, JImm(MSRFloatingPoint), Deferred);
        AsmCode.BranchTest(jcNe, jw32, MSR, JImm(MSRFloatingPointExceptions), Deferred);
        AsmCode.Move(jw32, T1, JImm(Instructions[Index]));
        CallDataCache(@NativeExecuteFP, JReg(jrSelf), JImm(Index * 4),
          JImm(Ord(SlowOperations[Index] = ncoExactFloat)), False);
        AsmCode.Jump(FPResumes[Index]);
        AsmCode.Bind(Deferred);
      end;
      var Advance := Index;
      if SlowOperations[Index] <> ncoNone then
      begin
        if SlowOperations[Index] = ncoWriteHID0 then
        begin
          AsmCode.Move(jw32, T0, GuestReg(Integer(Instructions[Index] shr 21 and 31)));
          EmitCacheOperation(ncoWriteHID0);
        end
        else
          EmitDeferredInstruction(SlowOperations[Index], Instructions[Index]);
        Inc(Advance);
      end;
      if LoopStart >= 0 then
        LeaveLoop(Advance)
      else
        LeaveBlock(JImm((Int64(CyclePrefix[Advance]) shl 32) or Advance), Advance);
    end;
  for var Index := 0 to Count - 1 do
    if LineMissPaths[Index] >= 0 then
    begin
      // Refill at the guest fetch boundary. If the code changed or the bus
      // needs a fence, retire the prefix and let the dispatcher fetch it.
      AsmCode.Bind(LineMissPaths[Index]);
      if Candidate.HashedLines = 0 then
      begin
        AsmCode.Move(jw64, T1, JImm(NativeInt(Block)));
        CallDataCache(@GekkoNativeFetchLine, JReg(jrSelf), JImm(Index), JCtx, False);
        AsmCode.Branch(jcNe, jw32, T0, JImm(0), FetchResumes[(WordIndex + Index) div InstructionLineWords - 1]);
      end;
      if LoopStart >= 0 then
        LeaveLoop(Index)
      else
        LeaveBlock(JImm((Int64(CyclePrefix[Index]) shl 32) or Index), Index);
    end;
  for var Index := 0 to Count - 1 do
    if ProgramPaths[Index] >= 0 then
    begin
      AsmCode.Bind(ProgramPaths[Index]);
      EmitDeferredInstruction(ncoProgramException, ProgramCauses[Index]);
      if LoopStart >= 0 then
        LeaveLoop(Index + 1)
      else
        LeaveBlock(JImm((Int64(CyclePrefix[Index + 1]) shl 32) or (Index + 1)), Index + 1);
    end;
  for var Index := 0 to Count - 1 do
    if GatherPaths[Index] >= 0 then
    begin
      AsmCode.Bind(GatherPaths[Index]);
      var Committed := AsmCode.NewLabel;
      if Assigned(FTimedGather) then
      begin
        AsmCode.Move(jw32, T1, JImm(CyclePrefix[Index + 1]));
        if LoopStart >= 0 then
        begin
          AsmCode.Alu(jaAdd, jw32, T1, JMem(jrSelf, NativeInt(@FNativeCycleBudget) - NativeInt(Self)));
          AsmCode.Alu(jaSub, jw32, T1, CycleBudget);
        end;
        CallDataCache(@GekkoNativeGather, JReg(jrSelf), JCtx, JImm(0), False);
        AsmCode.Branch(jcEq, jw32, T0, JImm(1), GatherResumes[Index]);
        AsmCode.Branch(jcNe, jw32, T0, JImm(0), Committed);
      end;
      EmitCacheOperation(ncoGatherCommit);
      AsmCode.Bind(Committed);
      if LoopStart >= 0 then
        LeaveLoop(Index + 1)
      else
        LeaveBlock(JImm((Int64(CyclePrefix[Index + 1]) shl 32) or (Index + 1)), Index + 1);
    end;
  AsmCode.Flush;
  Candidate.Code := Code;
  Candidate.Count := Count;
  Block^ := Candidate;
end;

function TGekko.FindNativeEntry(out Target: PNativeBlock): Boolean;
begin
  Target := FNativeCache.Find(FPC);
  Result := (Target <> nil) and (Target^.EntryLine.Generation <> nil) and
    (Target^.LinkEpoch = FNativeLinkEpoch) and
    ((Target^.HashedLines = 0) or (Target^.InstructionEpoch = FMMU.InstructionGenerationAddress^)) and
    (Target^.InstructionMode = (FMSR and (MSRInstructionRelocation or MSRProblemState)));
  if Result then
  begin
    // Validate a displaced BAT entry using the same guarded refill as
    // a linked branch. Only the current bus owner may refill from MEM1.
    if Target^.EntryLine.Generation^ <> Target^.EntryLine.Expected then
    begin
      if Target^.HashedLines <> 0 then
        Exit(False);
      var Size: Cardinal;
      var RAM := FBus.GetExecutionRAM(Size, FNativeDirectRAM);
      Exit((Size = FNativeRAMSize) and (GekkoNativeFetchLine(Self, Target, 0, RAM) <> 0));
    end;
    var Line: PNativeLineDependency := @Target^.EntryLine;
    if Line^.ITLB.NextWay <> nil then
      Line^.ITLB.NextWay^ := Line^.ITLB.Replacement;
    if FLastInstructionLine <> PInstructionLine(Line^.CacheLine) then
    begin
      FLastInstructionLine := PInstructionLine(Line^.CacheLine);
      Line^.LRU^ := (Line^.LRU^ and Line^.ClearLRU) or
        Line^.SetLRU;
    end;
  end;
end;

function TGekko.ResolveNativeSuccessor: PNativeBlock;
begin
  Result := nil;
  if FSPR[HID0] and InstructionCacheEnable = 0 then
    Exit;
  var Target: PNativeBlock;
  if FindNativeEntry(Target) then
    Exit(Target);
  if (Target = nil) or (Target^.EntryLine.Generation = nil) or (Target^.MonitorControl <> MonitorControl) then
    Exit;
  var Physical: Cardinal;
  var ITLB: TGekkoITLBAccess;
  if (FPC and 3 <> 0) or not TryNativeInstructionAddress(FPC, Physical, ITLB) then
    Exit;
  var Tag := Physical and $7FFFFFE0;
  var Way := FindCachedInstructionWay(Tag);
  if Way < 0 then
    Exit;
  var CacheSet := (Tag shr 5) and $7F;
  var Generation: PUInt64 := @FInstructionGeneration[CacheSet, Way];
  if (Target^.EntryLine.Generation <> Generation) or
    (Target^.EntryLine.Expected <> Generation^) or (Target^.EntryLine.ITLB.NextWay <> ITLB.NextWay) or
    (Target^.EntryLine.ITLB.Replacement <> ITLB.Replacement) then
    Exit;
  if ITLB.NextWay <> nil then
    ITLB.NextWay^ := ITLB.Replacement;
  FetchInstruction(Physical);
  Result := Target;
end;

function TGekko.RunNativeChain(Remaining: Integer; Block: PNativeBlock): Integer;
begin
  Result := 0;
  repeat
    var Monitored := Block^.SingleStepMonitor;
    var Instruction := Block^.EntryInstruction;
    var Retired := RunNativeBlock(Remaining, Block);
    Inc(Result, Retired);
    Dec(Remaining, Retired);
    var Operation := TNativeCacheOperation(FNativeCacheOperation);
    var NextPC := FPC;
    var Mode := FMSR;
    if Operation <> ncoNone then
      CompleteNativeCacheOperation;
    if (Retired <> 0) and (Monitored or (Operation = ncoWriteMonitor)) and PerformanceMonitoring then
    begin
      if Operation = ncoWriteMonitor then
        Instruction := FNativeCacheOperand;
      UpdatePerformanceMonitor(Instruction, GekkoInstructionCycles(Instruction));
    end;
    if Monitored then
      Exit;
    if (Retired = 0) or (Remaining <= 1) or (FTicks >= Min(FDecrementerDeadline, FRunDeadline)) or
      ((FExternalInterrupt or FDecrementerPending or FPerformancePending) and (FMSR and $8000 <> 0)) then
      Exit;
    if Operation <> ncoNone then
    begin
      // Re-enter cached code after a bus call that completed without changing
      // machine state. Resolve the real next PC after processing device events.
      if not (Operation in [ncoMemory, ncoGatherCommit, ncoDataCache, ncoCacheMaintenance]) or
        (FPC <> NextPC) or (FMSR <> Mode) then
        Exit;
      Block := ResolveNativeSuccessor;
      Continue;
    end;
    // A linked chain can return from a different block than the one the host entered.
    var Source := Block;
    // Both the slot and the executable address must still identify the
    // emitting block. Code addresses are unique until the arena is reset.
    if FNativeExitToken <> High(Cardinal) then
    begin
      Source := FNativeCache.ExitSource(FNativeExitToken);
      if Source^.Code <> FNativeExitCode then
        Exit;
    end
    else if Retired <> Block^.Count then
      Exit;
    if (Source^.EntryLine.Generation = nil) or Source^.IsLoop then
      Exit;
    var Next := ResolveNativeSuccessor;
    if (Next <> nil) and (FNativeExitToken <> High(Cardinal)) then
      PatchNativeLink(Source, Next);
    Block := Next;
  until Block = nil;
end;

procedure TGekko.CompleteNativeCacheOperation;
begin
  var Operation := TNativeCacheOperation(FNativeCacheOperation);
  FNativeCacheOperation := Ord(ncoNone);
  try
    case Operation of
      ncoInvalidateInstruction:
        InvalidateInstructionLine(DataAddress(FNativeCacheOperand, False));
      ncoInvalidateTranslation:
        FMMU.Invalidate(FNativeCacheOperand);
      ncoWriteHID0:
        WriteHID0(FNativeCacheOperand);
      ncoWriteMSR:
        begin
          FMSR := FRegisters[FNativeCacheOperand shr 21 and 31];
          CheckEnabledFloatException(Cardinal(FPC - 4));
        end;
      ncoDataCache:
        DataCacheInstruction(TGekkoDataCacheCommand(FNativeCacheCommand), FNativeCacheOperand, Cardinal(FPC - 4));
      ncoCacheMaintenance:
        begin
          var Instruction := FNativeCacheOperand;
          var Address := Base(Integer(Instruction shr 16 and 31)) + FRegisters[Instruction shr 11 and 31];
          var Command: TGekkoDataCacheCommand;
          case Instruction shr 1 and 1023 of
            54:
              Command := dccStore;
            86:
              Command := dccFlush;
            1014:
              Command := dccZero;
          else
            Command := dccInvalidate;
          end;
          DataCacheInstruction(Command, Address, Cardinal(FPC - 4));
        end;
      ncoTrap:
        TrapInstruction(FNativeCacheOperand, Cardinal(FPC - 4));
      ncoProgramException:
        EnterProgramException(Cardinal(FPC - 4), FNativeCacheOperand);
      ncoWriteMonitor:
        begin
          var Instruction := FNativeCacheOperand;
          FSPR[NativeSPRIndex(Instruction)] := FRegisters[Instruction shr 21 and 31];
          Inc(FNativeLinkEpoch);
        end;
      ncoString:
        StringTransfer(FNativeCacheOperand, Cardinal(FPC - 4));
      ncoEstimate:
        if CheckFloatingPoint(Cardinal(FPC - 4)) then
          FloatEstimate(FNativeCacheOperand, Cardinal(FPC - 4));
      ncoExactFloat:
        if CheckFloatingPoint(Cardinal(FPC - 4)) then
          ExactFloat(FNativeCacheOperand, Cardinal(FPC - 4));
      ncoFloatException:
        FloatInstruction(FNativeCacheOperand, Cardinal(FPC - 4));
      ncoGatherCommit:
        FBus.CommitNativeGatherPipe;
      ncoMemory:
        begin
          var Instruction := FNativeCacheOperand;
          var CurrentPC := Cardinal(FPC - 4);
          case Instruction shr 26 of
            4:
              PairedTransfer(Instruction, CurrentPC);
            31:
              ExecuteIndexedMemory(Instruction, CurrentPC);
          else
            ExecuteImmediateMemory(Instruction, CurrentPC);
          end;
        end;
    end;
  except
    on E: EGekkoDataStorage do
      EnterDataStorageException(Cardinal(FPC - 4), E);
  end;
end;

procedure TGekko.PatchNativeLink(Source, Target: PNativeBlock);
begin
  if Target^.SingleStepMonitor or (Source^.MonitorControl <> Target^.MonitorControl) then
    Exit;
  var Link: ^TNativeExit := @Source^.Exits[FNativeExitToken and 1];
  if (Link^.Site < 0) and not Link^.Indirect then
    Exit;
  var IndirectIndex := ((Target^.EntryPC shr 2) xor (Target^.EntryPC shr 10)) and (NativeIndirectSlots - 1);
  var IndirectLink: ^TNativeIndirectLink := @FNativeIndirectLinks[IndirectIndex];
  var Mode := FMSR and (MSRInstructionRelocation or MSRProblemState);
  var ITLBGeneration := FMMU.InstructionGenerationAddress;
  if (Target^.LinkEpoch <> FNativeLinkEpoch) or (Target^.InstructionMode <> Mode) then
    Exit;
  if Link^.Indirect and (Target^.IndirectBridge <> nil) and
    (Target^.IndirectMode = Mode) and (Target^.IndirectEpoch = FNativeLinkEpoch) and
    ((Target^.HashedLines = 0) or (Target^.IndirectITLBGeneration = ITLBGeneration^)) then
  begin
    IndirectLink^.PC := Target^.EntryPC;
    IndirectLink^.Bridge := Target^.IndirectBridge;
    Exit;
  end;
  if not Link^.Indirect and (Link^.LinkedPC = Target^.EntryPC) and (Link^.LinkedMode = Mode) and
    (Link^.LinkedEpoch = FNativeLinkEpoch) and
    (Link^.LinkedCode = Target^.Code) and
    ((Target^.HashedLines = 0) or (Link^.LinkedITLBGeneration = ITLBGeneration^)) then
    Exit;
  if (Target^.HashedLines <> 0) and not NativeBlockAddressesValid(Target) then
    Exit;
  FNative.ForgetLabels;
  if not FNative.BeginAuxiliary(1024) then
  begin
    FillChar(FNativeIndirectLinks, SizeOf(FNativeIndirectLinks), 0);
    FNativeCache.ClearBridges;
    if not FNative.BeginAuxiliary(1024) then
      Exit;
  end;
  {$IFDEF CPUX64}
  // Keep the entry guards of hot bridges on a host fetch boundary.
  // Align before taking the address: padding is never executed.
  FNative.Align(32);
  {$ENDIF}
  var Bridge := FNative.Offset;
  try
    var Fallback := FNative.NewLabel;
    var PC := JMem(jrSelf, NativeInt(@FPC) - NativeInt(Self));
    var CycleBudget := JMem(jrSelf, NativeInt(@FNativeCycleBudget) - NativeInt(Self));
    var InstructionBudget := JMem(jrSelf, NativeInt(@FNativeInstructionBudget) - NativeInt(Self));
    var SourceCycles := JImm(Source^.Cycles);
    var SourceCount := JImm(Source^.Count);
    if Link^.Indirect then
    begin
      SourceCycles := JT4;
      SourceCount := JT5;
      // Every caller of this target shares the bridge and supplies its own budgets.
      FNative.Move(jw32, JT0, SourceCycles);
      FNative.Alu(jaAdd, jw32, JT0, JImm(Target^.Cycles));
      FNative.Branch(jcBelow, jw32, CycleBudget, JT0, Fallback);
      FNative.Move(jw32, JT0, SourceCount);
      FNative.Alu(jaAdd, jw32, JT0, JImm(Target^.Count));
      FNative.Branch(jcBelow, jw32, InstructionBudget, JT0, Fallback);
    end
    else
    begin
      if Source^.Words[Source^.Count - 1] shr 26 in [17, 19] then
        FNative.Branch(jcNe, jw32, PC, JImm(Integer(Target^.EntryPC - Cardinal(Source^.Count * 4))), Fallback);
      FNative.Branch(jcBelow, jw32, CycleBudget, JImm(Source^.Cycles + Target^.Cycles), Fallback);
      FNative.Branch(jcBelow, jw32, InstructionBudget, JImm(Source^.Count + Target^.Count), Fallback);
    end;
    FNative.Move(jw32, JT0, JMem(jrSelf, NativeInt(@FMSR) - NativeInt(Self)));
    FNative.Alu(jaAnd, jw32, JT0, JImm(MSRInstructionRelocation or MSRProblemState));
    FNative.Branch(jcNe, jw32, JT0, JImm(Mode), Fallback);
    if not Link^.Indirect and Source^.ChangesMSR then
    begin
      // Like Dolphin's system-register exits, stay in JIT only when the current
      // data translation and interrupt checks are still valid for this run.
      var NextMSR := JMem(jrSelf, NativeInt(@FMSR) - NativeInt(Self));
      EmitNativeDataModeGuard(FNative, Self, Fallback);
      var NoInterrupt := FNative.NewLabel;
      FNative.BranchTest(jcEq, jw32, NextMSR, JImm($8000), NoInterrupt);
      FNative.Branch(jcNe, jw8, JMem(jrSelf, NativeInt(@FNativeInterruptPending) - NativeInt(Self)),
        JImm(0), Fallback);
      FNative.Bind(NoInterrupt);
    end;
    var Epoch := JMem(jrSelf, NativeInt(@FNativeLinkEpoch) - NativeInt(Self));
    if FNativeLinkEpoch <= High(Integer) then
      FNative.Branch(jcNe, jw64, Epoch, JImm(Int64(FNativeLinkEpoch)), Fallback)
    else
    begin
      FNative.Move(jw64, JT1, JImm(Int64(FNativeLinkEpoch)));
      FNative.Branch(jcNe, jw64, Epoch, JT1, Fallback);
    end;
    // Keep the entry binding in T6 across the code, generation and PLRU checks.
    var Entry: PNativeLineDependency := @Target^.EntryLine;
    FNative.Move(jw64, JT6, JImm(NativeInt(Entry)));
    FNative.Move(jw64, JT1, JImm(NativeInt(Target^.Code)));
    FNative.Branch(jcNe, jw64, JMem(jrT6, NativeInt(@Target^.Code) - NativeInt(Entry)), JT1, Fallback);
    if Target^.HashedLines <> 0 then
    begin
      FNative.Move(jw64, JT0, JImm(NativeInt(ITLBGeneration)));
      FNative.Move(jw64, JT1, JImm(Int64(ITLBGeneration^)));
      FNative.Branch(jcNe, jw64, JMem(jrT0, 0), JT1, Fallback);
    end;
    // Hashed blocks also guard the remaining TLB bindings. BAT blocks
    // validate their internal lines when execution reaches each boundary.
    FNative.Move(jw64, JT0, JMem(jrT6, NativeInt(@Target^.EntryLine.Generation) - NativeInt(Entry)));
    FNative.Move(jw64, JT1, JMem(jrT6, NativeInt(@Target^.EntryLine.Expected) - NativeInt(Entry)));
    var EntryMiss: TJitLabel := Fallback;
    if Target^.HashedLines = 0 then
      EntryMiss := FNative.NewLabel;
    FNative.Branch(jcNe, jw64, JMem(jrT0, 0), JT1, EntryMiss);
    if Target^.HashedLines <> 0 then
      for var Index := 0 to Integer(Target^.LineCount) - 1 do
      begin
        var Line: PNativeLineDependency := @Target^.Lines[Index];
        FNative.Move(jw64, JT0, JMem(jrT6, NativeInt(@Line^.Generation) - NativeInt(Entry)));
        FNative.Branch(jcEq, jw64, JT0, JImm(0), Fallback);
        FNative.Move(jw64, JT1, JMem(jrT6, NativeInt(@Line^.Expected) - NativeInt(Entry)));
        FNative.Branch(jcNe, jw64, JMem(jrT0, 0), JT1, Fallback);
      end;
    // A direct branch within the line just fetched cannot change its
    // replacement state. Indirect bridges are shared by multiple callers.
    var LastPC := Source^.EntryPC + Cardinal((Source^.Count - 1) * 4);
    if Link^.Indirect or Source^.ChangesMSR or (Target^.HashedLines <> 0) or
      ((LastPC xor Target^.EntryPC) >= GekkoCacheLineSize) then
      EmitNativeBoundLine(Entry, Target^.HashedLines and 1 <> 0, Target^.EntryPC, -1, True);
    var Ready := FNative.NewLabel;
    FNative.Bind(Ready);
    FNative.Move(jw32, PC, JImm(Integer(Target^.EntryPC)));
    FNative.Alu(jaSub, jw32, CycleBudget, SourceCycles);
    FNative.Alu(jaSub, jw32, InstructionBudget, SourceCount);
    FNative.Alu(jaAdd, jw64, JMem(jrSelf, NativeInt(@FTicks) - NativeInt(Self)), SourceCycles);
    if Link^.Indirect then
      FNative.Move(jw32, JMem(jrSelf, NativeInt(@FNativeExitToken) - NativeInt(Self)), JImm(-1));
    FNative.JumpTo(NativeInt(Target^.Code) - NativeInt(FNative.Base));
    // Keep the hit path contiguous through the jump to the next block.
    if EntryMiss <> Fallback then
    begin
      FNative.Bind(EntryMiss);
      if Link^.Indirect then
      begin
        FNative.Move(jw32, JMem(jrSelf, NativeInt(@FNativeCacheRetired) - NativeInt(Self)), SourceCount);
        FNative.Move(jw32, JMem(jrSelf, NativeInt(@FNativeCacheBudget) - NativeInt(Self)), SourceCycles);
      end;
      FNative.Call(@GekkoNativeFetchLine, [JReg(jrSelf), JImm(NativeInt(Target)), JImm(0), JCtx]);
      if Link^.Indirect then
      begin
        FNative.Move(jw32, SourceCount, JMem(jrSelf, NativeInt(@FNativeCacheRetired) - NativeInt(Self)));
        FNative.Move(jw32, SourceCycles, JMem(jrSelf, NativeInt(@FNativeCacheBudget) - NativeInt(Self)));
      end;
      FNative.Branch(jcNe, jw32, JT0, JImm(0), Ready);
    end;
    FNative.Bind(Fallback);
    if Link^.Indirect then
    begin
      FNative.Move(jw32, JT0, SourceCycles);
      FNative.Shift(jsShl, jw64, jrT0, 32);
      FNative.Alu(jaOr, jw64, JT0, SourceCount);
      FNative.Leave(JT0);
    end
    else
      FNative.JumpTo(Link^.Stub);
  finally
    FNative.EndAuxiliary;
  end;
  if Link^.Indirect then
  begin
    IndirectLink^.PC := Target^.EntryPC;
    IndirectLink^.Bridge := FNative.Base + Bridge;
    Target^.IndirectBridge := IndirectLink^.Bridge;
    Target^.IndirectMode := Mode;
    Target^.IndirectEpoch := FNativeLinkEpoch;
    Target^.IndirectITLBGeneration := ITLBGeneration^;
  end
  else
  begin
    FNative.Redirect(Link^.Site, Bridge);
    Link^.LinkedPC := Target^.EntryPC;
    Link^.LinkedMode := Mode;
    Link^.LinkedEpoch := FNativeLinkEpoch;
    Link^.LinkedITLBGeneration := ITLBGeneration^;
    Link^.LinkedCode := Target^.Code;
  end;
end;

function TGekko.RunNativeBlock(Remaining: Integer; Block: PNativeBlock): Integer;
begin
  Result := 0;
  if (Block^.Code <> nil) and
    ((Block^.HashedLines <> 0) or (Block^.LinkEpoch <> FNativeLinkEpoch) or
    (Block^.InstructionMode <> (FMSR and (MSRInstructionRelocation or MSRProblemState)))) and
    not NativeBlockAddressesValid(Block) and
    not RebindNativeBlock(Block, Block^.EntryLine.Generation, Block^.EntryLine.ITLB) then
  begin
    Block^.Analyzed := False;
    Block^.Code := nil;
  end;
  var Size: Cardinal;
  var RAM := FBus.GetExecutionRAM(Size, FNativeDirectRAM);
  if (RAM = nil) or (Size < 4) then
    Exit;
  if FNativeRAMSize <> Size then
  begin
    FBus.NativeGatherPipe(FNativeGatherBuffer, FNativeGatherCount, FNativeGatherCapacity);
    // The memory bounds baked into existing blocks no longer apply.
    var Entry := Block^;
    ClearNativeCode;
    Block^.EntryPC := Entry.EntryPC;
    Block^.EntryPhysical := Entry.EntryPhysical;
    Block^.EntryInstruction := Entry.EntryInstruction;
    Block^.MonitorControl := Entry.MonitorControl;
    Block^.SingleStepMonitor := Entry.SingleStepMonitor;
    Block^.EntryLine := Entry.EntryLine;
    FNativeRAMSize := Size;
    InvalidateNativeMapping;
  end;
  if Block^.WaitForLine then
  begin
    var Physical: Cardinal;
    var ITLB: TGekkoITLBAccess;
    var NextPC := FPC + Cardinal(Block^.Count) * 4;
    if TryNativeInstructionAddress(NextPC, Physical, ITLB) and
      (FindCachedInstructionWay(Physical and $7FFFFFE0) >= 0) then
      Block^.Analyzed := False;
  end;
  if not Block^.Analyzed then
    CompileNativeBlock(FPC shr 2 and 7, Block);
  if Block^.Code = nil then
    Exit;
  var Deadline := Min(FDecrementerDeadline, FRunDeadline);
  if (Block^.Count > Remaining) or (FTicks >= Deadline) or (Block^.Cycles > Deadline - FTicks) then
    Exit;
  FNativeExitToken := High(Cardinal);
  FNativeInstructionBudget := Remaining;
  FNativeCycleBudget := Cardinal(Min(Deadline - FTicks, UInt64(High(Integer))));
  FNativeMappingMode := FMSR and (MSRDataRelocation or MSRProblemState);
  FNativeInterruptPending := FExternalInterrupt or FDecrementerPending or FPerformancePending;
  var ExitState: UInt64;
  RefreshNativeMemoryMapping;
  {$IFDEF GC_FASTMEM_ARENA}
  if (FFastmem.Arena <> nil) and (FFastmem.Arena.Base <> nil) then
    ExitState := UInt64(FFastmem.Arena.Invoke(FNative, FNativeEntry, NativeUInt(Self), NativeUInt(RAM), NativeUInt(Block^.Code)))
  else
  {$ENDIF}
    ExitState := UInt64(FNative.Invoke(FNativeEntry, NativeUInt(Self), NativeUInt(RAM), NativeUInt(Block^.Code), 0));
  var Retired := Cardinal(ExitState);
  Inc(FTicks, ExitState shr 32);
  Inc(FPC, Retired * 4);
  Result := Remaining - Integer(FNativeInstructionBudget) + Integer(Retired);
  if FNativeGatherError <> nil then
  begin
    var Error := FNativeGatherError;
    FNativeGatherError := nil;
    raise Error;
  end;
end;

procedure TGekko.RunBatch(Instructions: Integer);
begin
  if Instructions > 0 then
    RunUntil(High(UInt64), Instructions);
end;

procedure TGekko.LimitRun(Deadline: UInt64);
begin
  if Deadline < FRunDeadline then
    FRunDeadline := Deadline;
end;

function TGekko.RunUntil(Deadline: UInt64; MaxInstructions: Integer): Integer;
begin
  Result := 0;
  if (Deadline <= FTicks) or (MaxInstructions <= 0) then
    Exit;
  FRunDeadline := Deadline;
  Result := SkipIdleLoop(Integer(Min(Deadline - FTicks, UInt64(MaxInstructions))));
  // Bus callbacks must see the execution guard for the entire dispatch loop.
  FExecutingInstruction := True;
  try
    while (FTicks < FRunDeadline) and (Result < MaxInstructions) do
      Inc(Result, ExecuteGuestInstruction(MaxInstructions - Result));
  finally
    FExecutingInstruction := False;
  end;
end;

procedure TGekko.SerializeState(State: TStateArchive);
begin
  State.Field(FRegisters, SizeOf(FRegisters));
  State.Field(FFloat, SizeOf(FFloat));
  State.Field(FFPSCR, SizeOf(FFPSCR));
  State.Field(FPC, SizeOf(FPC));
  State.Field(FLR, SizeOf(FLR));
  State.Field(FCTR, SizeOf(FCTR));
  State.Field(FCR, SizeOf(FCR));
  State.Field(FXER, SizeOf(FXER));
  State.Field(FMSR, SizeOf(FMSR));
  State.Field(FSPR, SizeOf(FSPR));
  FMMU.SerializeSegments(State);
  State.Field(FTicks, SizeOf(FTicks));
  State.Field(FTimeBaseOffset, SizeOf(FTimeBaseOffset));
  State.Field(FDecrementerDeadline, SizeOf(FDecrementerDeadline));
  State.Field(FDecrementerPending, SizeOf(FDecrementerPending));
  State.Field(FReservation, SizeOf(FReservation));
  State.Field(FHasReservation, SizeOf(FHasReservation));
  State.Field(FExternalInterrupt, SizeOf(FExternalInterrupt));
  State.Field(FInstructionCache, SizeOf(FInstructionCache));
  State.Field(FInstructionLRU, SizeOf(FInstructionLRU));
  FMMU.SerializeTLB(State);
  if State.Version >= 16 then
    FDCache.SerializeState(State)
  else if State.Loading then
    FDCache.Reset;
  if State.Version >= 19 then
    State.Field(FPerformancePending, SizeOf(FPerformancePending))
  else if State.Loading then
    FPerformancePending := False;
  if State.Loading then
  begin
    // Early archives accessed the uncached hardware window via the bus
    // without a DBAT. Preserve that mapping for their direct-boot states.
    if (State.Version < 11) and (FSPR[FirstDBAT] and $F0000002 = $80000002) and
      (FSPR[FirstDBAT + 1] = $00000002) and (FSPR[FirstDBAT + 2] = 0) and
      (FSPR[FirstDBAT + 3] = 0) then
    begin
      FSPR[FirstDBAT + 2] := $C0001FFF;
      FSPR[FirstDBAT + 3] := $0000002A;
    end;
    InvalidateNativeMapping;
    FillChar(FInstructionSetFull, SizeOf(FInstructionSetFull), 0);
    FLastInstructionLine := nil;
    ClearNativeCode;
  end;
end;

end.

