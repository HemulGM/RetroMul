unit GC.Gekko.CodeCache;

interface

uses
  HW.JIT, GC.Gekko.MMU;

const
  NativeMaxLines = 4;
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
    EntryPC, EntryPhysical, EntryInstruction: Cardinal;
    EntryGeneration: PUInt64;
    EntryExpected: UInt64;
    EntryITLB: TGekkoITLBAccess;
    EntryLine: TNativeLineDependency;
    InstructionEpoch, LinkEpoch: UInt64;
    InstructionMode, MonitorControl: Cardinal;
    Exits: array[0..1] of TNativeExit;
    Lines: array[0..NativeMaxLines - 2] of TNativeLineDependency;
    Words: array[0..NativeMaxLines * 8 - 1] of Cardinal;
    LineCount, HashedLines: Byte;
    Code: Pointer;
    IndirectBridge: Pointer;
    IndirectMode: Cardinal;
    IndirectEpoch, IndirectITLBGeneration: UInt64;
    Cycles: Word;
    Count: Byte;
    IsLoop, Analyzed, WaitForLine, SingleStepMonitor, ChangesMSR: Boolean;
  end;

  TGekkoCodeCache = class
  private
    type
      TNativeCache = array[0..NativeCacheSlots - 1] of TNativeBlock;
  private
    FBlocks: ^TNativeCache;
    FLastSlot: array[0..16383] of PNativeBlock;
    FNextWay: array[0..NativeCacheSlots div NativeCacheWays - 1] of Byte;
    FAssembler: TJitAsm;
    function CacheSet(PC: Cardinal): Cardinal; inline;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Clear;
    procedure ClearBridges;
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

function TGekkoCodeCache.CacheSet(PC: Cardinal): Cardinal;
begin
  Result := (PC shr 2 xor (PC shr 17)) and High(FNextWay);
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
end;

function TGekkoCodeCache.Find(PC: Cardinal): PNativeBlock;
begin
  // Slots have stable addresses but can be reused after a collision.
  var Index := PC shr 2 and High(FLastSlot);
  Result := FLastSlot[Index];
  if (Result <> nil) and (Result^.EntryPC = PC) and (Result^.Code <> nil) then
    Exit;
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

