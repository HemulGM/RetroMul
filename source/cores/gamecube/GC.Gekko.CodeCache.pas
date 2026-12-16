unit GC.Gekko.CodeCache;

interface

uses
  HW.JIT, GC.Gekko.MMU;

const
  NativeMaxLines = 4;
  NativeMaxInstructions = NativeMaxLines * 8;
  {$IF Defined(CPUX64)}
  NativeCacheSlots = 65536;
  NativeCodeCapacity = 128 * 1024 * 1024;
  NativeBridgeCapacity = 32 * 1024 * 1024;
  {$ELSE}
  NativeCacheSlots = 32768;
  NativeCodeCapacity = 64 * 1024 * 1024;
  NativeBridgeCapacity = 16 * 1024 * 1024;
  {$ENDIF}
  NativeCacheWays = 4;

type
  PNativeBlock = ^TNativeBlock;

  PNativeLineDependency = ^TNativeLineDependency;

  TNativeLineDependency = record
    CacheLine: Pointer;
    Generation: PUInt64;
    LRU: PByte;
    Expected: UInt64;
    ClearLRU, SetLRU: Byte;
    ITLB: TGekkoITLBAccess;
  end;

  TNativeExit = record
    Site, Stub: NativeInt;
    LinkedPC, LinkedMode: Cardinal;
    LinkedEpoch, LinkedITLBGeneration: UInt64;
    LinkedCode: Pointer;
    Indirect: Boolean;
  end;

  TNativeBlock = record
    // Group the entry guards, budgets and binding ahead of the cold
    // exit patches and instruction words. Blocks are not serialized.
    Code: Pointer;
    // The host and the generated bridges consume the same line binding.
    EntryLine: TNativeLineDependency;
    EntryPC, EntryPhysical, EntryInstruction: Cardinal;
    InstructionEpoch, LinkEpoch: UInt64;
    InstructionMode, MonitorControl: Cardinal;
    Cycles: Word;
    Count: Byte;
    LineCount, HashedLines: Byte;
    IsLoop, Analyzed, WaitForLine, SingleStepMonitor, ChangesMSR: Boolean;
    IndirectBridge: Pointer;
    IndirectMode: Cardinal;
    IndirectEpoch, IndirectITLBGeneration: UInt64;
    Exits: array[0..1] of TNativeExit;
    Lines: array[0..NativeMaxLines - 2] of TNativeLineDependency;
    Words: array[0..NativeMaxInstructions - 1] of Cardinal;
  end;

  TGekkoCodeCache = class
  private
    type
      TNativeCache = array[0..NativeCacheSlots - 1] of TNativeBlock;
  private
    const
      VisitThreshold = 48;
  private
    // A collision can only bring compilation forward. Actual block identity
    // and instruction coherency are still checked by Find and Slot.
    FVisits: array[0..262143] of Byte;
    FEagerEntries: Integer;
    FBlocks: ^TNativeCache;
    FLastSlot: array[0..16383] of PNativeBlock;
    FNextWay: array[0..NativeCacheSlots div NativeCacheWays - 1] of Byte;
    FAssembler: TJitAsm;
    function VisitIndex(PC: Cardinal): Cardinal; inline;
    function CacheSet(PC: Cardinal): Cardinal; inline;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Clear;
    procedure ClearBridges;
    function ShouldCompile(PC: Cardinal; Remaining: Integer): Boolean; inline;
    function ExitToken(Block: PNativeBlock; LinkSlot: Integer): Cardinal; inline;
    function ExitSource(Token: Cardinal): PNativeBlock; inline;
    function Slot(PC: Cardinal): PNativeBlock; inline;
    function Find(PC: Cardinal): PNativeBlock; inline;
    property assembler: TJitAsm read FAssembler;
  end;

implementation

constructor TGekkoCodeCache.Create;
begin
  inherited;
  FAssembler := CreateJitAsm(NativeCodeCapacity + NativeBridgeCapacity);
  if FAssembler <> nil then
  begin
    New(FBlocks);
    FAssembler.ReserveAuxiliary(NativeCodeCapacity);
  end;
end;

destructor TGekkoCodeCache.Destroy;
begin
  if FBlocks <> nil then
    Dispose(FBlocks);
  FAssembler.Free;
  inherited;
end;

procedure TGekkoCodeCache.Clear;
begin
  FAssembler.Reset;
  FillChar(FBlocks^, SizeOf(TNativeCache), 0);
  FillChar(FNextWay, SizeOf(FNextWay), 0);
end;

procedure TGekkoCodeCache.ClearBridges;
begin
  for var Index := 0 to High(FBlocks^) do
  begin
    var Block: PNativeBlock := @FBlocks^[Index];
    Block^.IndirectBridge := nil;
    if Block^.Code = nil then
      Continue;
    for var ExitIndex := 0 to High(Block^.Exits) do
    begin
      var Link: ^TNativeExit := @Block^.Exits[ExitIndex];
      if Link^.LinkedCode = nil then
        Continue;
      if Link^.Site >= 0 then
        FAssembler.Redirect(Link^.Site, Link^.Stub);
      Link^.LinkedCode := nil;
    end;
  end;
  FAssembler.ResetAuxiliary;
end;

function TGekkoCodeCache.VisitIndex(PC: Cardinal): Cardinal;
begin
  Result := ((PC shr 2) xor (PC shr 20)) and High(FVisits);
end;

function TGekkoCodeCache.ShouldCompile(PC: Cardinal; Remaining: Integer): Boolean;
const
  EagerLimit = 512;
  LongRunThreshold = 32;
begin
  var Index := VisitIndex(PC);
  if FVisits[Index] >= VisitThreshold then
    Exit(True);
  // Compile small working sets immediately. During bursts of new code,
  // leave infrequent entries to the interpreter until they pay for emission.
  if FEagerEntries < EagerLimit then
    Inc(FEagerEntries)
  else if (Remaining < NativeMaxInstructions) or (FVisits[Index] < LongRunThreshold) then
  begin
    Inc(FVisits[Index]);
    Exit(False);
  end;
  // A full block can be used immediately in a long dispatch. Once admitted
  // it stays eligible even if a subsequent dispatch has a smaller budget.
  FVisits[Index] := VisitThreshold;
  Result := True;
end;

function TGekkoCodeCache.CacheSet(PC: Cardinal): Cardinal;
begin
  Result := (PC shr 2 xor (PC shr 17)) and High(FNextWay);
end;

// Block slots do not move. The low bit of their byte offset selects
// one of the two exits. The caller checks the code identity on reuse.
function TGekkoCodeCache.ExitToken(Block: PNativeBlock; LinkSlot: Integer): Cardinal;
begin
  Assert((LinkSlot = 0) or (LinkSlot = 1));
  Result := Cardinal(NativeUInt(Block) - NativeUInt(FBlocks)) or Cardinal(LinkSlot);
end;

function TGekkoCodeCache.ExitSource(Token: Cardinal): PNativeBlock;
begin
  Assert((Token < SizeOf(TNativeCache)) and ((Token and not Cardinal(1)) mod SizeOf(TNativeBlock) = 0));
  Result := PNativeBlock(PByte(FBlocks) + (Token and not Cardinal(1)));
end;

function TGekkoCodeCache.Slot(PC: Cardinal): PNativeBlock;
begin
  var SetIndex := CacheSet(PC);
  var First := SetIndex * NativeCacheWays;
  for var Way := 0 to NativeCacheWays - 1 do
  begin
    Result := @FBlocks^[First + Cardinal(Way)];
    if Result^.EntryPC = PC then
      Exit;
  end;
  var Way := FNextWay[SetIndex];
  FNextWay[SetIndex] := (Way + 1) and (NativeCacheWays - 1);
  Result := @FBlocks^[First + Way];
  // Publish a hint for the first lookup after compilation. A failed
  // compilation still has nil Code and cannot produce a hit.
  FLastSlot[PC shr 2 and High(FLastSlot)] := Result;
end;

function TGekkoCodeCache.Find(PC: Cardinal): PNativeBlock;
begin
  // Slots have stable addresses but can be reused after a collision.
  var Index := PC shr 2 and High(FLastSlot);
  Result := FLastSlot[Index];
  if (Result <> nil) and (Result^.EntryPC = PC) and (Result^.Code <> nil) then
    Exit;
  // Every compiled entry has a saturated visit counter. Collisions
  // can cause an extra probe but cannot hide a valid block.
  if FVisits[VisitIndex(PC)] < VisitThreshold then
    Exit(nil);
  var First := CacheSet(PC) * NativeCacheWays;
  for var Way := 0 to NativeCacheWays - 1 do
  begin
    var Block: PNativeBlock := @FBlocks^[First + Cardinal(Way)];
    if (Block^.EntryPC = PC) and (Block^.Code <> nil) then
    begin
      FLastSlot[Index] := Block;
      Exit(Block);
    end;
  end;
  Result := nil;
end;

end.

