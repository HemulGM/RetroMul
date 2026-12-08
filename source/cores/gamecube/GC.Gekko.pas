unit GC.Gekko;

interface

uses
  System.SysUtils, Core.Snapshots, HW.JIT, GC.Interfaces;

const
  {$IF Defined(MSWINDOWS) and Defined(CPUX64)}
  GameCubeNativeCPUSupported = True;
  {$ELSE}
  GameCubeNativeCPUSupported = False;
  {$ENDIF}

type
  EGekkoInstruction = class(Exception);

  TGekkoBus = class abstract
  public
    function Read8(Address: Cardinal): Byte; virtual; abstract;
    function Read16(Address: Cardinal): Word; virtual;
    function Read32(Address: Cardinal): Cardinal; virtual;
    procedure Write8(Address: Cardinal; Value: Byte); virtual; abstract;
    procedure Write16(Address: Cardinal; Value: Word); virtual;
    procedure Write32(Address, Value: Cardinal); virtual;
    procedure ResetWriteGatherPipe; virtual;
    // This read has no side effects and its value is fixed for the duration of a CPU-only batch.
    function IsStableRAMWord(Address: Cardinal): Boolean; virtual;
    // Direct, unprotected MEM1 remains mapped for the CPU batch.
    function GetNativeRAM(out Size: Cardinal): PByte; virtual;
    procedure TransferLockedCache(MemoryAddress, CacheAddress, Count: Cardinal; Load: Boolean); virtual; abstract;
  end;

  TGekkoRegisters = array[0..31] of Cardinal;

  TGekko = class
  private
    const
      WPAR = 921;
      HID0 = 1008;
      MSRFloatingPoint = $2000;
      InstructionCacheEnable = $8000;
      InstructionCacheLock = $2000;
      InstructionCacheInvalidate = $0800;
      InvalidInstructionTag = High(Cardinal);
      NativeHotVisits = 8;
      NativeMinimumInstructions = 6;
      NativeMaxLines = 4;
      InstructionLineWords = 8;
  private
    type
      TInstructionLine = record
        Tag: Cardinal;
        Words: array[0..7] of Cardinal;
      end;

      PInstructionLine = ^TInstructionLine;

      TNativeBlock = record
        Lines: array[0..NativeMaxLines - 2] of record
          Generation: PUInt64;
          Expected: UInt64;
        end;
        LineCount: Byte;
        Code: Pointer;
        Count, Visits: Byte;
        IsLoop: Boolean;
      end;

      PNativeBlock = ^TNativeBlock;

      TNativeLine = array[0..7] of TNativeBlock;

      PNativeLine = ^TNativeLine;

      TNativeCache = array[0..127, 0..7] of TNativeLine;

      PNativeCache = ^TNativeCache;
  private
    FBus: TGekkoBus;
    FRegisters: TGekkoRegisters;
    FFloat: array[0..31, 0..1] of Double;
    FFPSCR: Cardinal;
    FPC, FLR, FCTR, FCR, FXER, FMSR: Cardinal;
    FSPR: array[0..1023] of Cardinal;
    FSegments: array[0..15] of Cardinal;
    FTicks: UInt64;
    FTimeBaseOffset, FDecrementerDeadline: UInt64;
    FDecrementerPending: Boolean;
    FReservation: Cardinal;
    FHasReservation: Boolean;
    FExternalInterrupt: Boolean;
    FInstructionCache: array[0..127, 0..7] of TInstructionLine;
    FInstructionLRU: array[0..127] of Byte;
    FInstructionGeneration: array[0..127, 0..7] of UInt64;
    FLastInstructionLine: PInstructionLine;
    FNative: TJitAsm;
    FNativeCache: PNativeCache;
    FLastNativeLine: PNativeLine;
    FNativeRAMSize, FNativeBudget: Cardinal;
    FNativeRAMBarrier: PGameCubeRAMRange;
    FNativeRAMVersions: PUInt64;
    procedure ClearNativeCode;
    procedure CompileNativeBlock(WordIndex: Integer; Block: PNativeBlock);
    function RunNativeBlock(Remaining: Integer; Block: PNativeBlock): Integer;
    function ExecuteInstruction(Remaining: Integer): Integer;
    procedure InvalidateInstructionCache;
    procedure InvalidateInstructionLine(Address: Cardinal);
    function FetchInstruction(Address: Cardinal): Cardinal; inline;
    function FetchCachedInstruction(Address, Tag: Cardinal): Cardinal;
    function FindCachedInstructionWay(Tag: Cardinal): Integer;
    function PeekCachedInstruction(Address: Cardinal; out Instruction: Cardinal): Boolean;
    function SkipIdleLoop(Instructions: Integer): Integer;
    function ReadQuantizedBits(Address, Kind: Cardinal; Scale: Integer): UInt64;
    procedure WriteQuantized(Address, Kind: Cardinal; Scale: Integer; const Value: Double);
    procedure PairedTransfer(Instruction, CurrentPC: Cardinal);
    procedure UpdateFloatResultClass(Value: Double; MinimumNormal: UInt64); inline;
    procedure FloatInstruction(Instruction, CurrentPC: Cardinal);
    function CheckFloatingPoint(CurrentPC: Cardinal): Boolean; inline;
    procedure EnterException(Vector: Cardinal);
    function GetRegister(Index: Integer): Cardinal;
    procedure SetRegister(Index: Integer; Value: Cardinal);
    function Base(Reg: Integer): Cardinal;
    procedure Compare(Field: Integer; A, B: Cardinal; Signed: Boolean);
    function BranchCondition(BO, BI: Integer): Boolean;
    function CRBit(Index: Integer): Boolean;
    procedure SetCRBit(Index: Integer; Value: Boolean);
    procedure Extended(Instruction, CurrentPC: Cardinal);
    procedure Unsupported(Instruction, CurrentPC: Cardinal);
  public
    procedure SerializeState(State: TStateArchive);
    constructor Create(Bus: TGekkoBus; NativeBlocks: Boolean = False);
    destructor Destroy; override;
    procedure Reset;
    procedure EnableFloatingPoint;
    procedure Step;
    procedure RunBatch(Instructions: Integer);
    procedure SetNativeRAMBarrier(Barrier: PGameCubeRAMRange);
    procedure SetNativeRAMVersions(Versions: PUInt64);
    function LockedCacheEnabled: Boolean;
    function TryTranslateData(Address, PhysicalRAMSize: Cardinal; Writing: Boolean; out PhysicalAddress: Cardinal): Boolean;
    property Registers[Index: Integer]: Cardinal read GetRegister write SetRegister;
    property PC: Cardinal read FPC write FPC;
    property LR: Cardinal read FLR write FLR;
    property Ticks: UInt64 read FTicks;
    property ExternalInterrupt: Boolean read FExternalInterrupt write FExternalInterrupt;
  end;

implementation

uses
  System.Math;

{$OVERFLOWCHECKS OFF}
{$RANGECHECKS OFF}

const
  XER_SO = $80000000;
  XER_OV = $40000000;
  XER_CA = $20000000;
  FPSCRResultMask = $1F000;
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

function TGekkoBus.Read16(Address: Cardinal): Word;
begin
  Result := Word(Read8(Address)) shl 8;
  Result := Result or Read8(Address + 1);
end;

function TGekkoBus.Read32(Address: Cardinal): Cardinal;
begin
  Result := Cardinal(Read16(Address)) shl 16;
  Result := Result or Read16(Address + 2);
end;

procedure TGekkoBus.Write16(Address: Cardinal; Value: Word);
begin
  Write8(Address, Byte(Value shr 8));
  Write8(Address + 1, Byte(Value));
end;

procedure TGekkoBus.Write32(Address, Value: Cardinal);
begin
  Write16(Address, Word(Value shr 16));
  Write16(Address + 2, Word(Value));
end;

constructor TGekko.Create(Bus: TGekkoBus; NativeBlocks: Boolean);
begin
  inherited Create;
  FBus := Bus;
  if NativeBlocks then
  begin
    FNative := CreateJitLeafAsm(4 * 1024 * 1024);
    if FNative <> nil then
      New(FNativeCache);
  end;
  Reset;
end;

destructor TGekko.Destroy;
begin
  if FNativeCache <> nil then
    Dispose(FNativeCache);
  FNative.Free;
  inherited;
end;

procedure TGekkoBus.ResetWriteGatherPipe;
begin
end;

function TGekkoBus.IsStableRAMWord(Address: Cardinal): Boolean;
begin
  Result := False;
end;

function TGekkoBus.GetNativeRAM(out Size: Cardinal): PByte;
begin
  Size := 0;
  Result := nil;
end;

procedure TGekko.Reset;
begin
  FillChar(FRegisters, SizeOf(FRegisters), 0);
  FillChar(FFloat, SizeOf(FFloat), 0);
  FFPSCR := 0;
  FillChar(FSPR, SizeOf(FSPR), 0);
  FillChar(FSegments, SizeOf(FSegments), 0);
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
  FHasReservation := False;
  FExternalInterrupt := False;
  InvalidateInstructionCache;
end;

procedure TGekko.InvalidateInstructionCache;
begin
  FillChar(FInstructionCache, SizeOf(FInstructionCache), $FF);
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
      FInstructionCache[CacheSet, Way].Tag := InvalidInstructionTag;
      if FNativeCache <> nil then
        Inc(FInstructionGeneration[CacheSet, Way]);
      Break;
    end;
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

function TGekko.FetchCachedInstruction(Address, Tag: Cardinal): Cardinal;
begin
  var CacheSet := (Tag shr 5) and $7F;
  var Way := 0;
  var EmptyWay := -1;
  while (Way < 8) and (FInstructionCache[CacheSet, Way].Tag <> Tag) do
  begin
    if (EmptyWay < 0) and (FInstructionCache[CacheSet, Way].Tag = InvalidInstructionTag) then
      EmptyWay := Way;
    Inc(Way);
  end;
  var State := FInstructionLRU[CacheSet];
  if Way = 8 then
  begin
    if FSPR[HID0] and InstructionCacheLock <> 0 then
      Exit(FBus.Read32(Address));
    Way := EmptyWay;
    if Way < 0 then
    begin
      // The tree stores the less recently used side at each branch.
      var Victim := 1;
      while Victim < 8 do
        Victim := 2 * Victim + Integer(State shr (Victim - 1) and 1);
      Way := Victim - 8;
    end;
    var Line: PInstructionLine := @FInstructionCache[CacheSet, Way];
    for var Index := 0 to 7 do
      Line^.Words[Index] := FBus.Read32(Tag + Cardinal(Index * 4));
    Line^.Tag := Tag;
    if FNativeCache <> nil then
    begin
      Inc(FInstructionGeneration[CacheSet, Way]);
      FillChar(FNativeCache^[CacheSet, Way], SizeOf(TNativeLine), 0);
    end;
  end;
  var Node := 1;
  for var Bit := 2 downto 0 do
  begin
    var Side := Way shr Bit and 1;
    var Mask := 1 shl (Node - 1);
    State := Byte((State and not Mask) or ((1 - Side) * Mask));
    Node := 2 * Node + Side;
  end;
  FInstructionLRU[CacheSet] := State;
  FLastInstructionLine := @FInstructionCache[CacheSet, Way];
  if FNativeCache <> nil then
    FLastNativeLine := @FNativeCache^[CacheSet, Way];
  Result := FLastInstructionLine^.Words[Address shr 2 and 7];
end;

function TGekko.FindCachedInstructionWay(Tag: Cardinal): Integer;
begin
  var CacheSet := (Tag shr 5) and $7F;
  for var Way := 0 to 7 do
    if FInstructionCache[CacheSet, Way].Tag = Tag then
      Exit(Way);
  Result := -1;
end;

function TGekko.PeekCachedInstruction(Address: Cardinal; out Instruction: Cardinal): Boolean;
begin
  if Address and $7FFFFFFF >= $01800000 then
    Exit(False);
  var Tag := Address and $7FFFFFE0;
  if (FLastInstructionLine <> nil) and (FLastInstructionLine^.Tag = Tag) then
  begin
    Instruction := FLastInstructionLine^.Words[Address shr 2 and 7];
    Exit(True);
  end;
  var Way := FindCachedInstructionWay(Tag);
  Result := Way >= 0;
  if Result then
    Instruction := FInstructionCache[(Tag shr 5) and $7F, Way].Words[Address shr 2 and 7];
end;

function TGekko.LockedCacheEnabled: Boolean;
begin
  Result := FSPR[920] and $10000000 <> 0;
end;

function TGekko.TryTranslateData(Address, PhysicalRAMSize: Cardinal; Writing: Boolean; out PhysicalAddress: Cardinal): Boolean;
const
  DataRelocation = $10;
  UserMode = $4000;
  SegmentDirect = $80000000;
  SupervisorKey = $40000000;
  PageValid = $80000000;
  SecondaryHash = $40;
  Referenced = $100;
  Changed = $80;
begin
  Result := False;
  if (FMSR and DataRelocation = 0) or (PhysicalRAMSize < 64) then
    Exit;
  var Segment := FSegments[Address shr 28];
  if Segment and SegmentDirect <> 0 then
    Exit;
  var Key := Segment and (SupervisorKey shr Ord(FMSR and UserMode <> 0)) <> 0;
  var VSID := Segment and $FFFFFF;
  var Hash := VSID xor (Address shr 12 and $FFFF);
  var Table := FSPR[25];
  var GroupBase := Table and $FFFF0000;
  var GroupMask := ((Table and $1FF) shl 16) or $FFC0;
  var Tag := PageValid or (VSID shl 7) or (Address shr 22 and $3F);
  for var Secondary := 0 to 1 do
  begin
    var Group := GroupBase or ((Hash shl 6) and GroupMask);
    if Group <= PhysicalRAMSize - 64 then
      for var Index := 0 to 7 do
      begin
        var Entry := Group + Cardinal(Index * 8);
        if FBus.Read32(Entry) <> Tag then
          Continue;
        var Page := FBus.Read32(Entry + 4);
        var Permission := Page and 3;
        if (Key and (Permission = 0)) or
          (Writing and ((Permission = 3) or (Key and (Permission <> 2)))) then
          Exit;
        PhysicalAddress := (Page and $FFFFF000) or (Address and $FFF);
        var Updated := Page or Referenced;
        if Writing then
          Updated := Updated or Changed;
        if Updated <> Page then
          FBus.Write32(Entry + 4, Updated);
        Exit(True);
      end;
    Hash := not Hash;
    Tag := Tag or SecondaryHash;
  end;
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

procedure TGekko.Unsupported(Instruction, CurrentPC: Cardinal);
begin
  FPC := CurrentPC;
  raise EGekkoInstruction.CreateFmt('Unsupported Gekko instruction %.8x at %.8x', [Instruction, CurrentPC]);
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

procedure TGekko.Extended(Instruction, CurrentPC: Cardinal);
var
  Value, Address: Cardinal;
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
      FMSR := S;
    512:
      begin
        var Shift := 28 - (RT and 28);
        FCR := (FCR and not (Cardinal($F) shl Shift)) or ((FXER shr 28 and $E) shl Shift);
        FXER := FXER and not Cardinal($E0000000);
      end;
    210:
      FSegments[RA and 15] := S;
    242:
      FSegments[B shr 28] := S;
    595:
      FRegisters[RT] := FSegments[RA and 15];
    659:
      FRegisters[RT] := FSegments[B shr 28];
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
        FRegisters[RT] := FSPR[Spr];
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
        HID0:
          begin
            if S and (InstructionCacheEnable or InstructionCacheInvalidate) =
              (InstructionCacheEnable or InstructionCacheInvalidate) then
              InvalidateInstructionCache;
            FSPR[HID0] := S and not Cardinal(InstructionCacheInvalidate);
          end;
      else
        FSPR[Spr] := S;
      end;
    20, 23, 55, 87, 119, 279, 311, 343, 375:
      begin
        Address := Base(RA) + B;
        case XO of
          87, 119:
            Value := FBus.Read8(Address);
          279, 311:
            Value := FBus.Read16(Address);
          343, 375:
            Value := Cardinal(SmallInt(FBus.Read16(Address)));
        else
          Value := FBus.Read32(Address);
        end;
        if XO = 20 then
        begin
          FReservation := Address;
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
        Address := Base(RA) + B;
        if XO = 150 then
        begin
          var Success := FHasReservation and (FReservation = Address);
          FHasReservation := False;
          if Success then
            FBus.Write32(Address, S);
          FCR := (FCR and $0FFFFFFF) or (Cardinal(Ord(Success)) shl 29) or ((FXER shr 31) shl 28);
          Exit;
        end;
        case XO of
          215, 247:
            FBus.Write8(Address, Byte(S));
          407, 439:
            FBus.Write16(Address, Word(S));
        else
          FBus.Write32(Address, S);
        end;
        if (XO = 183) or (XO = 247) or (XO = 439) then
          FRegisters[RA] := Address;
      end;
    534:
      FRegisters[RT] := ReverseBytes(FBus.Read32(Base(RA) + B));
    790:
      FRegisters[RT] := Swap(FBus.Read16(Base(RA) + B));
    662:
      FBus.Write32(Base(RA) + B, ReverseBytes(S));
    918:
      FBus.Write16(Base(RA) + B, Swap(Word(S)));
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
    54, 86, 246, 278, 306, 470, 566, 598, 854:
      Exit;
    982:
      begin
        InvalidateInstructionLine(Base(RA) + B);
        Exit;
      end;
    535, 567, 599, 631, 663, 695, 727, 759:
      begin
        if not CheckFloatingPoint(CurrentPC) then
          Exit;
        Address := Base(RA) + B;
        case XO of
          535, 567:
            begin
              var Bits := SingleLoadBits(FBus.Read32(Address));
              SetDoubleBits(FFloat[RT, 0], Bits);
              SetDoubleBits(FFloat[RT, 1], Bits);
            end;
          599, 631:
            begin
              var Bits := UInt64(FBus.Read32(Address)) shl 32;
              Bits := Bits or FBus.Read32(Address + 4);
              SetDoubleBits(FFloat[RT, 0], Bits);
            end;
          663, 695:
            FBus.Write32(Address, SingleStoreBits(FFloat[RT, 0], False));
          727, 759:
            begin
              var Bits := DoubleBits(FFloat[RT, 0]);
              FBus.Write32(Address, Cardinal(Bits shr 32));
              FBus.Write32(Address + 4, Cardinal(Bits));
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
        FBus.Write32(Base(RA) + B, Cardinal(DoubleBits(FFloat[RT, 0])));
        Exit;
      end;
    1014:
      begin
        Address := (Base(RA) + B) and not Cardinal(31);
        for var Index := 0 to 7 do
          FBus.Write32(Address + Cardinal(Index * 4), 0);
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
  Move(Value, Result, SizeOf(Result));
end;

procedure SetDoubleBits(var Value: Double; Bits: UInt64);
begin
  Move(Bits, Value, SizeOf(Value));
end;

function SingleLoadBits(Value: Cardinal): UInt64;
begin
  if Value and $7F800000 = $7F800000 then
    Exit((UInt64(Value and $80000000) shl 32) or $7FF0000000000000 or
      (UInt64(Value and $007FFFFF) shl 29));
  var Widened: Double := FloatFromBits(Value);
  Result := DoubleBits(Widened);
end;

function DoubleFromBits(Value: UInt64): Double;
begin
  Move(Value, Result, SizeOf(Result));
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
      Exit(SingleLoadBits(FBus.Read32(Address)));
    4:
      Value := FBus.Read8(Address);
    5:
      Value := FBus.Read16(Address);
    6:
      Value := ShortInt(FBus.Read8(Address));
  else
    Value := SmallInt(FBus.Read16(Address));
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
    FBus.Write32(Address, SingleStoreBits(Value, True));
    Exit;
  end;
  var Scaled := Value * DoubleFromBits(UInt64(1023 + Scale) shl 52);
  case Kind of
    4:
      FBus.Write8(Address, Byte(QuantizedInteger(Scaled, 0, 255)));
    5:
      FBus.Write16(Address, Word(QuantizedInteger(Scaled, 0, 65535)));
    6:
      FBus.Write8(Address, Byte(QuantizedInteger(Scaled, -128, 127)));
    7:
      FBus.Write16(Address, Word(QuantizedInteger(Scaled, -32768, 32767)));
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
  if ((Op = 63) and (ExtendedOp in [0, 32])) or
    ((Op = 4) and (ExtendedOp in [0, 32, 64, 96])) then
  begin
    var Lane := (ExtendedOp shr 6) and 1;
    var A := FFloat[RA, Lane];
    var B := FFloat[RB, Lane];
    var Flag: Cardinal;
    if IsNan(A) or IsNan(B) then
      Flag := 1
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
    if not LockedCacheEnabled then
    begin
      Unsupported(Instruction, CurrentPC);
      Exit;
    end;
    var Line := (Base(RA) + FRegisters[RB]) and not Cardinal(31);
    for var WordIndex := 0 to 7 do
      FBus.Write32(Line + Cardinal(WordIndex * 4), 0);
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
    Value := FFloat[RA, 0] + FFloat[RB, 1];
    var Lane := ExtendedOp and 1;
    var Sum: UInt64;
    if IsNaNBits(DoubleBits(Value)) then
      Sum := ArithmeticNaNBits(DoubleBits(FFloat[RA, 0]), DoubleBits(FFloat[RB, 1]), 0) and FloatSingleMask
    else
      Sum := RoundToSingleBits(Value);
    SetDoubleBits(FFloat[RT, Lane xor 1], RoundToSingleBits(FFloat[RC, Lane xor 1]));
    SetDoubleBits(FFloat[RT, Lane], Sum);
    UpdateFloatResultClass(FFloat[RT, Lane], SingleMinimumNormal);
  end
  else if (Op = 63) and not (ExtendedOp and 31 in [18, 20, 21, 23, 25, 28, 29, 30, 31]) then
    case ExtendedOp of
      12:
        begin
          var Bits := RoundToSingleBits(FFloat[RB, 0]);
          SetDoubleBits(FFloat[RT, 0], Bits);
          SetDoubleBits(FFloat[RT, 1], Bits);
          UpdateFloatResultClass(FFloat[RT, 0], SingleMinimumNormal);
        end;
      14, 15:
        begin
          Value := FFloat[RB, 0];
          var Converted := Low(Integer);
          if Value >= 2147483648.0 then
            Converted := High(Integer)
          else if not IsNan(Value) and (Value > -2147483649.0) then
          begin
            var Integral := Trunc(Value);
            if ExtendedOp = 14 then
              case FFPSCR and 3 of
                0:
                  Integral := Round(Value);
                2:
                  if Value > Integral then
                    Inc(Integral);
                3:
                  if Value < Integral then
                    Dec(Integral);
              end;
            Converted := Integer(EnsureRange(Integral, Low(Integer), High(Integer)));
          end;
          var Encoded := UInt64($FFF8000000000000) or Cardinal(Converted);
          if (Converted = 0) and (DoubleBits(Value) shr 63 <> 0) then
            Encoded := Encoded or UInt64($100000000);
          FFloat[RT, 0] := DoubleFromBits(Encoded);
        end;
      26:
        begin
          // The host value is used as the estimate until hardware rounding is modeled.
          Value := 1.0 / Sqrt(FFloat[RB, 0]);
          if IsNaNBits(DoubleBits(Value)) then
            SetDoubleBits(FFloat[RT, 0], ArithmeticNaNBits(DoubleBits(FFloat[RB, 0]), 0, 0))
          else
            FFloat[RT, 0] := Value;
          UpdateFloatResultClass(FFloat[RT, 0], DoubleMinimumNormal);
        end;
      38:
        FFPSCR := FFPSCR or (Cardinal($80000000) shr RT);
      40:
        SetDoubleBits(FFloat[RT, 0], DoubleBits(FFloat[RB, 0]) xor FloatSignBit);
      64:
        begin
          var SourceShift := 28 - (RA and 28);
          var DestShift := 28 - (RT and 28);
          var Field := (FFPSCR shr SourceShift) and $F;
          FCR := (FCR and not (Cardinal($F) shl DestShift)) or (Field shl DestShift);
          // Read-to-clear exception flags, followed by the two derived summary flags.
          FFPSCR := FFPSCR and not (((Cardinal($F) shl SourceShift) and $9FF80700) or $60000000);
          if FFPSCR and $01F80700 <> 0 then
            FFPSCR := FFPSCR or $20000000;
          if FFPSCR and (FFPSCR shr 22) and $F8 <> 0 then
            FFPSCR := FFPSCR or $40000000;
          Exit;
        end;
      70:
        FFPSCR := FFPSCR and not (Cardinal($80000000) shr RT);
      72:
        SetDoubleBits(FFloat[RT, 0], DoubleBits(FFloat[RB, 0]));
      134:
        begin
          var Shift := 28 - (RT and 28);
          FFPSCR := (FFPSCR and not (Cardinal(15) shl Shift)) or ((Instruction shr 12 and 15) shl Shift);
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
        end;
    else
      Unsupported(Instruction, CurrentPC);
    end
  else
  begin
    var Lanes := 1;
    if Op = 4 then
      Lanes := 2;
    var Multiplier: Double := 0;
    var MultiplierBits: UInt64 := 0;
    if (Op = 4) and (ExtendedOp and 31 in [12, 13, 14, 15]) then
    begin
      MultiplierBits := DoubleBits(FFloat[RC, Ord(Odd(ExtendedOp))]);
      Multiplier := DoubleFromBits(MultiplierBits);
    end;
    for var Lane := 0 to Lanes - 1 do
    begin
      var A := FFloat[RA, Lane];
      var B := FFloat[RB, Lane];
      var C := FFloat[RC, Lane];
      case ExtendedOp and 31 of
        12, 13:
          if Op = 4 then
            Value := A * Multiplier
          else
          begin
            Unsupported(Instruction, CurrentPC);
            Exit;
          end;
        14, 15:
          if Op = 4 then
            Value := A * Multiplier + B
          else
          begin
            Unsupported(Instruction, CurrentPC);
            Exit;
          end;
        18:
          Value := A / B;
        20:
          Value := A - B;
        21:
          Value := A + B;
        23:
          begin
            if not IsNaNBits(DoubleBits(FFloat[RA, Lane])) and (A >= 0) then
              SetDoubleBits(FFloat[RT, Lane], DoubleBits(FFloat[RC, Lane]))
            else
              SetDoubleBits(FFloat[RT, Lane], DoubleBits(FFloat[RB, Lane]));
            Continue;
          end;
        24:
          if (Op = 59) or (Op = 4) then
            Value := 1.0 / B
          else
          begin
            Unsupported(Instruction, CurrentPC);
            Exit;
          end;
        25:
          Value := A * C;
        28:
          Value := A * C - B;
        29:
          Value := A * C + B;
        30:
          Value := -(A * C - B);
        31:
          Value := -(A * C + B);
      else
        Unsupported(Instruction, CurrentPC);
        Exit;
      end;
      if IsNaNBits(DoubleBits(Value)) then
      begin
        var ABits := DoubleBits(FFloat[RA, Lane]);
        var BBits := DoubleBits(FFloat[RB, Lane]);
        var CBits := DoubleBits(FFloat[RC, Lane]);
        var ResultBits: UInt64;
        case ExtendedOp and 31 of
          12, 13:
            ResultBits := ArithmeticNaNBits(ABits, MultiplierBits, 0);
          14, 15:
            ResultBits := ArithmeticNaNBits(ABits, BBits, MultiplierBits);
          18, 20, 21:
            ResultBits := ArithmeticNaNBits(ABits, BBits, 0);
          24:
            ResultBits := ArithmeticNaNBits(BBits, 0, 0);
          25:
            ResultBits := ArithmeticNaNBits(ABits, CBits, 0);
        else
          ResultBits := ArithmeticNaNBits(ABits, BBits, CBits);
        end;
        if Op <> 63 then
          ResultBits := ResultBits and FloatSingleMask;
        SetDoubleBits(FFloat[RT, Lane], ResultBits);
      end
      else
      begin
        if Op <> 63 then
          Value := Single(Value);
        FFloat[RT, Lane] := Value;
      end;
    end;
    if Op = 59 then
      SetDoubleBits(FFloat[RT, 1], DoubleBits(FFloat[RT, 0]));
    if ExtendedOp and 31 <> 23 then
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
  FSPR[27] := FMSR and $87C0FFFF;
  FMSR := FMSR and not Cardinal($0004EF32);
  if FMSR and $40 <> 0 then
    Vector := Vector or $FFF00000;
  FPC := Vector;
end;

procedure TGekko.Step;
begin
  ExecuteInstruction(1);
end;

function TGekko.ExecuteInstruction(Remaining: Integer): Integer;
var
  Value, Address, Target: Cardinal;
begin
  if FTicks >= FDecrementerDeadline then
  begin
    Inc(FDecrementerDeadline, UInt64($100000000) * 12);
    FDecrementerPending := True;
  end;
  if FExternalInterrupt and (FMSR and $8000 <> 0) then
    EnterException($500)
  else if FDecrementerPending and (FMSR and $8000 <> 0) then
  begin
    FDecrementerPending := False;
    EnterException($900);
  end;
  var CurrentPC := FPC;
  if CurrentPC and 3 <> 0 then
    raise EGekkoInstruction.CreateFmt('Unaligned Gekko instruction address %.8x', [CurrentPC]);
  var I := FetchInstruction(CurrentPC);
  if (Remaining > 1) and (FLastNativeLine <> nil) and
    (FLastInstructionLine^.Tag = CurrentPC and $7FFFFFE0) and
    (FSPR[HID0] and InstructionCacheEnable <> 0) and (CurrentPC and $7FFFFFFF < $01800000) then
  begin
    var Block: PNativeBlock := @FLastNativeLine^[CurrentPC shr 2 and 7];
    // A cold instruction stays in the interpreter without entering the compiler.
    if (Block^.Code = nil) and (Block^.Visits < NativeHotVisits) then
      Inc(Block^.Visits);
    if (Block^.Code <> nil) or (Block^.Visits = NativeHotVisits) then
    begin
      Result := RunNativeBlock(Remaining, Block);
      if Result <> 0 then
        Exit;
    end;
  end;
  Result := 1;
  Inc(FPC, 4);
  Inc(FTicks);
  var Op := I shr 26;
  var RT := Integer(I shr 21 and 31);
  var RA := Integer(I shr 16 and 31);
  var RB := Integer(I shr 11 and 31);
  var Imm := SignedField(I, 16);
  var S := FRegisters[RT];
  var A := FRegisters[RA];
  case Op of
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
    14:
      FRegisters[RT] := Base(RA) + Imm;
    15:
      FRegisters[RT] := Base(RA) + (Imm shl 16);
    17:
      EnterException($C00);
    16, 18:
      begin
        if Op = 16 then
          Target := SignedField(I and $FFFC, 16)
        else
          Target := SignedField(I and $03FFFFFC, 26);
        if I and 2 = 0 then
          Inc(Target, CurrentPC);
        if I and 1 <> 0 then
          FLR := FPC;
        if (Op = 18) or BranchCondition(RT, RA) then
          FPC := Target;
      end;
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
            FMSR := FSPR[27] and $87C0FFFF;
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
    32..45:
      begin
        Address := Base(RA) + Imm;
        case Op of
          32, 33:
            FRegisters[RT] := FBus.Read32(Address);
          34, 35:
            FRegisters[RT] := FBus.Read8(Address);
          36, 37:
            FBus.Write32(Address, S);
          38, 39:
            FBus.Write8(Address, Byte(S));
          40, 41:
            FRegisters[RT] := FBus.Read16(Address);
          42, 43:
            FRegisters[RT] := Cardinal(SmallInt(FBus.Read16(Address)));
          44, 45:
            FBus.Write16(Address, Word(S));
        end;
        if Odd(Op) then
          FRegisters[RA] := Address;
      end;
    46, 47:
      begin
        Address := Base(RA) + Imm;
        for var Reg := RT to 31 do
        begin
          if Op = 46 then
            FRegisters[Reg] := FBus.Read32(Address)
          else
            FBus.Write32(Address, FRegisters[Reg]);
          Inc(Address, 4);
        end;
      end;
    48..55:
      begin
        if not CheckFloatingPoint(CurrentPC) then
          Exit;
        Address := Base(RA) + Imm;
        case Op of
          48, 49:
            begin
              var Bits := SingleLoadBits(FBus.Read32(Address));
              SetDoubleBits(FFloat[RT, 0], Bits);
              SetDoubleBits(FFloat[RT, 1], Bits);
            end;
          50, 51:
            begin
              var Bits := UInt64(FBus.Read32(Address)) shl 32;
              Bits := Bits or FBus.Read32(Address + 4);
              SetDoubleBits(FFloat[RT, 0], Bits);
            end;
          52, 53:
            FBus.Write32(Address, SingleStoreBits(FFloat[RT, 0], False));
          54, 55:
            begin
              var Bits := DoubleBits(FFloat[RT, 0]);
              FBus.Write32(Address, Cardinal(Bits shr 32));
              FBus.Write32(Address + 4, Cardinal(Bits));
            end;
        end;
        if Odd(Op) then
          FRegisters[RA] := Address;
      end;
    56, 57, 60, 61:
      PairedTransfer(I, CurrentPC);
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
  if (Instructions < MinIdleInstructions) or (FTicks >= FDecrementerDeadline) or
    ((FExternalInterrupt or FDecrementerPending) and (FMSR and ExternalInterruptEnabled <> 0)) or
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
    Inc(FTicks, Instructions - 1);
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
    ((AddressReg <> 0) and (AddressReg = Target)) or
    not FBus.IsStableRAMWord(Base(AddressReg) + SignedField(Load, 16)) then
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
  if FPC = Head then
  begin
    // The device scheduler runs between batches. Stop at the decrementer boundary
    // or at the last whole iteration so the remaining instructions step normally.
    var Skipped := (Instructions - Result) div 3 * 3;
    Inc(FTicks, Skipped);
    Inc(Result, Skipped);
  end;
end;

procedure TGekko.SetNativeRAMBarrier(Barrier: PGameCubeRAMRange);
begin
  if FNativeRAMBarrier = Barrier then
    Exit;
  FNativeRAMBarrier := Barrier;
  ClearNativeCode;
end;

procedure TGekko.SetNativeRAMVersions(Versions: PUInt64);
begin
  if FNativeRAMVersions = Versions then
    Exit;
  FNativeRAMVersions := Versions;
  ClearNativeCode;
end;

procedure TGekko.ClearNativeCode;
begin
  FLastNativeLine := nil;
  if FNative = nil then
    Exit;
  FNative.Reset;
  FillChar(FNativeCache^, SizeOf(TNativeCache), 0);
end;

procedure TGekko.CompileNativeBlock(WordIndex: Integer; Block: PNativeBlock);
const
  MemoryWidths: array[32..45] of Byte = (4, 4, 1, 1, 4, 4, 1, 1, 2, 2, 2, 2, 2, 2);
  LogicOps: array[24..29] of TJitAlu = (jaOr, jaOr, jaXor, jaXor, jaAnd, jaAnd);
  CacheRegisters: array[0..3] of TJitReg = (jrS0, jrS1, jrS2, jrS3);
  T0: TJitOp = (Kind: okReg; Reg: jrT0);
  T1: TJitOp = (Kind: okReg; Reg: jrT1);
  T2: TJitOp = (Kind: okReg; Reg: jrT2);
  Retired: TJitOp = (Kind: okReg; Reg: jrT3);
  Budget: TJitOp = (Kind: okReg; Reg: jrT5);
  Address: TJitOp = (Kind: okReg; Reg: jrT4);
var
  AsmCode: TJitAsm;
  CR, XER, PC, LR, CTR: TJitOp;
  SlowPaths: array[0..NativeMaxLines * InstructionLineWords - 1] of TJitLabel;
  Instructions: array[0..High(SlowPaths)] of Cardinal;
  Count: Integer;
  LoopStart: TJitLabel;
  GuestLocations: array[0..31] of TJitOp;
  CachedGuests: array[0..High(CacheRegisters)] of Integer;
  WrittenGuests: set of 0..31;
  CachedCount: Integer;

  function GuestMemory(Index: Integer): TJitOp;
  begin
    Result := JMem(jrSelf, NativeInt(@FRegisters[Index]) - NativeInt(Self));
  end;

  function GuestReg(Index: Integer): TJitOp;
  begin
    Result := GuestLocations[Index];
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
        12..15:
          begin
            if (Op < 14) or (RA <> 0) then
              Inc(UseCounts[RA]);
            WriteGuest(RT);
          end;
        20, 21, 24..29:
          begin
            Inc(UseCounts[RT]);
            if Op = 20 then
              Inc(UseCounts[RA]);
            WriteGuest(RA);
          end;
        31:
          case Instruction shr 1 and 1023 of
            0, 32:
              begin
                Inc(UseCounts[RA]);
                Inc(UseCounts[RB]);
              end;
            23, 87, 151, 215, 279, 343, 407:
              begin
                if RA <> 0 then
                  Inc(UseCounts[RA]);
                Inc(UseCounts[RB]);
                case Instruction shr 1 and 1023 of
                  151, 215, 407:
                    Inc(UseCounts[RT]);
                else
                  WriteGuest(RT);
                end;
              end;
            19, 339:
              WriteGuest(RT);
            467:
              Inc(UseCounts[RT]);
            40, 104, 266:
              begin
                Inc(UseCounts[RA]);
                if Instruction shr 1 and 1023 <> 104 then
                  Inc(UseCounts[RB]);
                WriteGuest(RT);
              end;
          else
            Inc(UseCounts[RT]);
            if not ((Instruction shr 1 and 1023 = 922) or (Instruction shr 1 and 1023 = 954)) then
              Inc(UseCounts[RB]);
            WriteGuest(RA);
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

  procedure LeaveBlock(const Value: TJitOp);
  begin
    for var Slot := 0 to CachedCount - 1 do
    begin
      var Guest := CachedGuests[Slot];
      if Guest in WrittenGuests then
        AsmCode.Move(jw32, GuestMemory(Guest), GuestLocations[Guest]);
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

  procedure EmitMemory(Op, RT, RA, Index: Integer; const Offset: TJitOp);
  begin
    var Width := MemoryWidths[Op];
    SlowPaths[Index] := AsmCode.NewLabel;
    AsmCode.Move(jw32, Address, GuestBase(RA));
    AsmCode.Alu(jaAdd, jw32, Address, Offset);
    AsmCode.Move(jw32, T1, Address);
    AsmCode.Alu(jaAnd, jw32, T1, JImm($7FFFFFFF));
    AsmCode.Branch(jcAbove, jw32, T1, JImm(FNativeRAMSize - Width), SlowPaths[Index]);
    if Width > 1 then
      AsmCode.BranchTest(jcNe, jw32, T1, JImm(Width - 1), SlowPaths[Index]);
    if FNativeRAMBarrier <> nil then
    begin
      var Disjoint := AsmCode.NewLabel;
      AsmCode.Move(jw64, T2, JImm(NativeInt(FNativeRAMBarrier)));
      AsmCode.Branch(jcAboveEq, jw32, T1, JMem(jrT2, SizeOf(Cardinal)), Disjoint);
      AsmCode.Move(jw32, T0, T1);
      AsmCode.Alu(jaAdd, jw32, T0, JImm(Width));
      AsmCode.Branch(jcAbove, jw32, T0, JMem(jrT2, 0), SlowPaths[Index]);
      AsmCode.Bind(Disjoint);
    end;
    if (FNativeRAMVersions <> nil) and (Op in [36..39, 44, 45]) then
    begin
      // The aligned native store can only affect this page. Slow-path
      // stores are tracked by the bus, including page crossings.
      var Unwatched := AsmCode.NewLabel;
      AsmCode.Move(jw32, T2, T1);
      AsmCode.Shift(jsShr, jw32, jrT2, GameCubeRAMPageShift);
      AsmCode.Shift(jsShl, jw32, jrT2, 3);
      AsmCode.Move(jw64, T0, JImm(NativeInt(FNativeRAMVersions)));
      AsmCode.Alu(jaAdd, jw64, T2, T0);
      AsmCode.Branch(jcEq, jw64, JMem(jrT2, 0), JImm(0), Unwatched);
      AsmCode.Alu(jaAdd, jw64, JMem(jrT2, 0), JImm(1));
      AsmCode.Bind(Unwatched);
    end;
    AsmCode.Alu(jaAdd, jw64, T1, JCtx);
    if Op in [36..39, 44, 45] then
    begin
      AsmCode.Move(jw32, T0, GuestReg(RT));
      case Width of
        4:
          begin
            AsmCode.ByteSwap32(jrT0);
            AsmCode.Move(jw32, JMem(jrT1, 0), T0);
          end;
        2:
          begin
            AsmCode.Move(jw8, JMem(jrT1, 1), T0);
            AsmCode.Shift(jsShr, jw32, jrT0, 8);
            AsmCode.Move(jw8, JMem(jrT1, 0), T0);
          end;
        1:
          AsmCode.Move(jw8, JMem(jrT1, 0), T0);
      end;
    end
    else
    begin
      if Width = 4 then
      begin
        AsmCode.Move(jw32, T0, JMem(jrT1, 0));
        AsmCode.ByteSwap32(jrT0);
      end
      else
      begin
        AsmCode.Move(jw8, T0, JMem(jrT1, 0));
        if Width = 2 then
        begin
          AsmCode.Move(jw8, T2, JMem(jrT1, 1));
          AsmCode.Shift(jsShl, jw32, jrT0, 8);
          AsmCode.Alu(jaOr, jw32, T0, T2);
        end;
      end;
      if Op in [42, 43] then
      begin
        AsmCode.Shift(jsShl, jw32, jrT0, 16);
        AsmCode.Shift(jsSar, jw32, jrT0, 16);
      end;
      AsmCode.Move(jw32, GuestReg(RT), T0);
    end;
    if Odd(Op) then
      AsmCode.Move(jw32, GuestReg(RA), Address);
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
    LeaveBlock(Retired);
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
    begin
      AsmCode.Move(jw32, T0, PC);
      AsmCode.Alu(jaAdd, jw32, T0, JImm((Index + 1) * 4));
      AsmCode.Move(jw32, LR, T0);
    end;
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
      AsmCode.Alu(jaAdd, jw32, Retired, JImm(Count));
      AsmCode.Alu(jaSub, jw32, Budget, JImm(Count));
      AsmCode.Branch(jcAboveEq, jw32, Budget, JImm(Count), LoopStart);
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
      AsmCode.Alu(jaAdd, jw32, PC, JImm(Integer(Target - 4)))
    else
      AsmCode.Move(jw32, PC, JImm(Integer(Target - Cardinal((Index + 1) * 4))));
    AsmCode.Bind(FallThrough);
  end;

  function IsNative(Instruction: Cardinal): Boolean;
  begin
    var Op := Instruction shr 26;
    var XO := Instruction shr 1 and 1023;
    case Op of
      10..16, 18, 20, 21, 24..29, 32..45:
        Result := True;
      19:
        Result := (XO = 16) or (XO = 528);
      31:
        case XO of
          0, 19, 28, 32, 40, 60, 104, 124, 266, 284, 316, 412, 444, 476, 922, 954:
            Result := True;
          23, 87, 151, 215, 279, 343, 407:
            Result := True;
          339, 467:
            Result := ((Instruction shr 11 and 31) = 0) and
              ((Instruction shr 16 and 31) in [1, 8, 9]) and (Instruction and 1 = 0);
        else
          Result := False;
        end;
    else
      Result := False;
    end;
  end;

  procedure EmitExtended(Instruction: Cardinal; RT, RA, Index: Integer);
  begin
    var RB := Integer(Instruction shr 11 and 31);
    var XO := Integer(Instruction shr 1 and 1023);
    case XO of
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
      23:
        EmitMemory(32, RT, RA, Index, GuestReg(RB));
      87:
        EmitMemory(34, RT, RA, Index, GuestReg(RB));
      151:
        EmitMemory(36, RT, RA, Index, GuestReg(RB));
      215:
        EmitMemory(38, RT, RA, Index, GuestReg(RB));
      279:
        EmitMemory(40, RT, RA, Index, GuestReg(RB));
      343:
        EmitMemory(42, RT, RA, Index, GuestReg(RB));
      407:
        EmitMemory(44, RT, RA, Index, GuestReg(RB));
      19:
        begin
          AsmCode.Move(jw32, T0, CR);
          AsmCode.Move(jw32, GuestReg(RT), T0);
          if Instruction and 1 <> 0 then
            EmitCompare(0, T0, JImm(0), jcLt);
        end;
      339, 467:
        begin
          var Special := XER;
          case RA of
            8:
              Special := LR;
            9:
              Special := CTR;
          end;
          if XO = 339 then
          begin
            AsmCode.Move(jw32, T0, Special);
            AsmCode.Move(jw32, GuestReg(RT), T0);
          end
          else
          begin
            AsmCode.Move(jw32, T0, GuestReg(RT));
            AsmCode.Move(jw32, Special, T0);
          end;
        end;
      40, 104, 266:
        begin
          case XO of
            40:
              begin
                AsmCode.Move(jw32, T0, GuestReg(RB));
                AsmCode.Alu(jaSub, jw32, T0, GuestReg(RA));
              end;
            104:
              begin
                AsmCode.Move(jw32, T0, JImm(0));
                AsmCode.Alu(jaSub, jw32, T0, GuestReg(RA));
              end;
            266:
              begin
                AsmCode.Move(jw32, T0, GuestReg(RA));
                AsmCode.Alu(jaAdd, jw32, T0, GuestReg(RB));
              end;
          end;
          AsmCode.Move(jw32, GuestReg(RT), T0);
          if Instruction and 1 <> 0 then
            EmitCompare(0, T0, JImm(0), jcLt);
        end;
    else
      AsmCode.Move(jw32, T0, GuestReg(RT));
      if (XO = 922) or (XO = 954) then
      begin
        var Shift := 16 + 8 * Ord(XO = 954);
        AsmCode.Shift(jsShl, jw32, jrT0, Shift);
        AsmCode.Shift(jsSar, jw32, jrT0, Shift);
      end
      else
      begin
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
  end;

begin
  // A native block may cross resident I-cache lines. Never fetch ahead from RAM:
  // a store in the block can change the bytes a later cache miss would observe.
  Count := 0;
  var Candidate := Default(TNativeBlock);
  var Line := FLastInstructionLine;
  var WordInLine := WordIndex;
  while True do
  begin
    if WordInLine = InstructionLineWords then
    begin
      if Candidate.LineCount = Length(Candidate.Lines) then
        Break;
      var NextPC := FPC + Cardinal(Count * 4);
      if NextPC and $7FFFFFFF >= $01800000 then
        Break;
      var Tag := NextPC and $7FFFFFE0;
      var Way := FindCachedInstructionWay(Tag);
      if Way < 0 then
        Break;
      var CacheSet := (Tag shr 5) and $7F;
      Line := @FInstructionCache[CacheSet, Way];
      if not IsNative(Line^.Words[0]) then
        Break;
      var Generation: PUInt64 := @FInstructionGeneration[CacheSet, Way];
      Candidate.Lines[Candidate.LineCount].Generation := Generation;
      Candidate.Lines[Candidate.LineCount].Expected := Generation^;
      Inc(Candidate.LineCount);
      WordInLine := 0;
    end;
    var Instruction := Line^.Words[WordInLine];
    if not IsNative(Instruction) then
      Break;
    Instructions[Count] := Instruction;
    Inc(Count);
    Inc(WordInLine);
    if Instruction shr 26 in [16, 18, 19] then
      Break;
  end;
  if Count < 2 then
    Exit;
  var EndInstruction := Instructions[Count - 1];
  var EndOp := EndInstruction shr 26;
  var IsLoop := (EndInstruction and 2 = 0) and
    (((EndOp = 16) and (Integer(SignedField(EndInstruction and $FFFC, 16)) = -4 * (Count - 1))) or
    ((EndOp = 18) and (Integer(SignedField(EndInstruction and $03FFFFFC, 26)) = -4 * (Count - 1))));
  // Tiny one-shot fragments cost more to dispatch than interpreting them.
  if not IsLoop and (Count < NativeMinimumInstructions) then
    Exit;
  AsmCode := FNative;
  if not AsmCode.Room(8192) then
  begin
    AsmCode.Reset;
    FillChar(FNativeCache^, SizeOf(TNativeCache), 0);
  end;
  AsmCode.ForgetLabels;
  var Code := AsmCode.Here;
  AsmCode.Enter;
  CR := JMem(jrSelf, NativeInt(@FCR) - NativeInt(Self));
  XER := JMem(jrSelf, NativeInt(@FXER) - NativeInt(Self));
  PC := JMem(jrSelf, NativeInt(@FPC) - NativeInt(Self));
  LR := JMem(jrSelf, NativeInt(@FLR) - NativeInt(Self));
  CTR := JMem(jrSelf, NativeInt(@FCTR) - NativeInt(Self));
  LoopStart := -1;
  CacheGuestRegisters(IsLoop);
  if IsLoop then
  begin
    LoopStart := AsmCode.NewLabel;
    AsmCode.Move(jw32, Retired, JImm(0));
    AsmCode.Move(jw32, Budget, JMem(jrSelf, NativeInt(@FNativeBudget) - NativeInt(Self)));
    AsmCode.Bind(LoopStart);
  end;
  FillChar(SlowPaths, SizeOf(SlowPaths), $FF);
  for var Index := 0 to Count - 1 do
  begin
    var Instruction := Instructions[Index];
    var Op := Integer(Instruction shr 26);
    var RT := Integer(Instruction shr 21 and 31);
    var RA := Integer(Instruction shr 16 and 31);
    var Imm := Integer(SignedField(Instruction, 16));
    case Op of
      10:
        EmitCompare(RT shr 2, GuestReg(RA), JImm(Instruction and $FFFF), jcBelow);
      11:
        EmitCompare(RT shr 2, GuestReg(RA), JImm(Imm), jcLt);
      12, 13:
        begin
          AsmCode.Move(jw32, T0, GuestReg(RA));
          AsmCode.Move(jw32, T1, JImm(Imm));
          AsmCode.Alu(jaAdd, jw64, T0, T1);
          AsmCode.Move(jw64, T1, T0);
          AsmCode.Shift(jsShr, jw64, jrT1, 32);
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
      16, 18, 19:
        EmitBranch(Instruction, Op, RT, RA, Index);
      20, 21:
        begin
          AsmCode.Move(jw32, T0, GuestReg(RT));
          var Shift := Integer(Instruction shr 11 and 31);
          if Shift <> 0 then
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
      32..45:
        EmitMemory(Op, RT, RA, Index, JImm(Imm));
    end;
  end;
  if LoopStart < 0 then
    LeaveBlock(JImm(Count));
  for var Index := 0 to Count - 1 do
    if SlowPaths[Index] >= 0 then
    begin
      AsmCode.Bind(SlowPaths[Index]);
      if LoopStart >= 0 then
        LeaveLoop(Index)
      else
        LeaveBlock(JImm(Index));
    end;
  AsmCode.Flush;
  Candidate.Code := Code;
  Candidate.Count := Count;
  Candidate.IsLoop := IsLoop;
  Block^ := Candidate;
end;

function TGekko.RunNativeBlock(Remaining: Integer; Block: PNativeBlock): Integer;
begin
  Result := 0;
  if Block^.Code <> nil then
    for var Index := 0 to Integer(Block^.LineCount) - 1 do
      if Block^.Lines[Index].Generation^ <> Block^.Lines[Index].Expected then
      begin
        Block^ := Default(TNativeBlock);
        Exit;
      end;
  var Size: Cardinal;
  var RAM := FBus.GetNativeRAM(Size);
  if (RAM = nil) or (Size < 4) then
    Exit;
  if FNativeRAMSize <> Size then
  begin
    // The memory bounds baked into existing blocks no longer apply.
    var Line := FLastNativeLine;
    ClearNativeCode;
    FLastNativeLine := Line;
    FNativeRAMSize := Size;
  end;
  if Block^.Code = nil then
  begin
    Block^.Visits := NativeHotVisits + 1;
    CompileNativeBlock(FPC shr 2 and 7, Block);
    if Block^.Code = nil then
      Exit;
  end;
  if (Block^.Count > Remaining) or (FTicks + Block^.Count > FDecrementerDeadline) then
    Exit;
  if Block^.IsLoop then
  begin
    FNativeBudget := Remaining;
    var TicksToDeadline := FDecrementerDeadline - FTicks;
    if TicksToDeadline < FNativeBudget then
      FNativeBudget := Cardinal(TicksToDeadline);
  end;
  var StartPC := FPC;
  Result := FNative.Invoke(Block^.Code, NativeUInt(Self), NativeUInt(RAM), 0, 0);
  // Retire I-cache accesses in guest order. Guarded native memory can exit
  // before the first instruction on a later line, leaving its PLRU untouched.
  var Offset := InstructionLineWords - Integer(StartPC shr 2 and 7);
  for var Index := 1 to Block^.LineCount do
  begin
    if Result <= Offset then
      Break;
    FetchInstruction(StartPC + Cardinal(Offset * 4));
    Inc(Offset, InstructionLineWords);
  end;
  Inc(FTicks, Result);
  Inc(FPC, Cardinal(Result * 4));
end;

procedure TGekko.RunBatch(Instructions: Integer);
begin
  var Remaining := Instructions - SkipIdleLoop(Instructions);
  if FNative = nil then
  begin
    for var Index := 1 to Remaining do
      ExecuteInstruction(1);
    Exit;
  end;
  while Remaining > 0 do
    Dec(Remaining, ExecuteInstruction(Remaining));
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
  State.Field(FSegments, SizeOf(FSegments));
  State.Field(FTicks, SizeOf(FTicks));
  State.Field(FTimeBaseOffset, SizeOf(FTimeBaseOffset));
  State.Field(FDecrementerDeadline, SizeOf(FDecrementerDeadline));
  State.Field(FDecrementerPending, SizeOf(FDecrementerPending));
  State.Field(FReservation, SizeOf(FReservation));
  State.Field(FHasReservation, SizeOf(FHasReservation));
  State.Field(FExternalInterrupt, SizeOf(FExternalInterrupt));
  State.Field(FInstructionCache, SizeOf(FInstructionCache));
  State.Field(FInstructionLRU, SizeOf(FInstructionLRU));
  if State.Loading then
  begin
    FLastInstructionLine := nil;
    ClearNativeCode;
  end;
end;

end.

