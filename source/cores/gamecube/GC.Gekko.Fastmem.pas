unit GC.Gekko.Fastmem;

interface

uses
  GC.Gekko.MMU
  {$IF Defined(CPU64BITS) and (Defined(MSWINDOWS) or Defined(LINUX) or Defined(ANDROID))},
  GC.Gekko.Fastmem.Arena{$ENDIF};

const
  FastmemBlockShift = 17;
  FastmemBlockSize = 1 shl FastmemBlockShift;
  FastmemPageShift = 12;
  FastmemPageSize = 1 shl FastmemPageShift;
  FastmemPageSlots = 256;
  FastmemGatherWrite = 4;
  FastmemCachedRAM = 8;
  FastmemCachedAlias = $80000000;
  GatherPhysicalBlock = $0C000000;
  GatherWindowOffset = $8000;
  GatherPipeBytes = 32;

type
  TGekkoFastmem = class
  private
    type
      TBATMapping = packed record
        Physical, Access: Cardinal;
      end;

      TBATMappings = array[0..(High(Cardinal) shr FastmemBlockShift)] of TBATMapping;

      PBATMappings = ^TBATMappings;

      TCachedBAT = record
        Valid: Boolean;
        Mappings: PBATMappings;
        AliasBytes: Cardinal;
      end;

      TPageMapping = packed record
        EffectivePage, Physical, Access, HostMapped: Cardinal;
      end;

      TPageMappings = array[0..FastmemPageSlots - 1] of TPageMapping;
  private
    FMMU: TGekkoMMU;
    FBAT: PBATMappings;
    FPrimaryBAT: TBATMappings;
    FCachedBAT: array[0..7] of TCachedBAT;
    FPages: TPageMappings;
    FGeneration: UInt64;
    FMode, FRAMSize, FCachedAliasBytes: Cardinal;
    FLockedCache, FDataCacheEnabled, FDirty: Boolean;
    {$IF Defined(CPU64BITS) and (Defined(MSWINDOWS) or Defined(LINUX) or Defined(ANDROID))}
    FSection: NativeUInt;
    FArena: TGekkoFastmemArena;
    FArenaBase: PByte;
    procedure RebuildArena;
    procedure UpdateArenaPages(const Previous: TPageMappings);
    {$ENDIF}
    procedure StorePage(Effective, Physical, Access: Cardinal);
    procedure RebuildBAT;
    procedure UpdateCachedAlias;
    procedure RefreshMappings(Rebuild: Boolean);
  public
    constructor Create(MMU: TGekkoMMU);
    destructor Destroy; override;
    procedure Invalidate;
    procedure Refresh(MSR, RAMSize: Cardinal; LockedCache, DataCacheEnabled: Boolean);
    function SelectCachedDataMode(MSR: Cardinal): Boolean;
    function BATTableAddress: Pointer;
    function CachedAliasBytesAddress: Pointer;
    function PageTable: Pointer;
    {$IF Defined(CPU64BITS) and (Defined(MSWINDOWS) or Defined(LINUX) or Defined(ANDROID))}
    procedure SetSection(Section: NativeUInt);
    function ArenaBaseAddress: Pointer;
    property Arena: TGekkoFastmemArena read FArena;
    {$ENDIF}
  end;

implementation

uses
  GC.Memory.Types;

const
  LockedCacheBase = $E0000000;
  LockedCacheMask = $FFFFC000;

constructor TGekkoFastmem.Create(MMU: TGekkoMMU);
begin
  inherited Create;
  FMMU := MMU;
  FBAT := @FPrimaryBAT;
  FDirty := True;
end;

destructor TGekkoFastmem.Destroy;
begin
  for var Bank := Low(FCachedBAT) to High(FCachedBAT) do
    Dispose(FCachedBAT[Bank].Mappings);
  {$IF Defined(CPU64BITS) and (Defined(MSWINDOWS) or Defined(LINUX) or Defined(ANDROID))}
  FArena.Free;
  {$ENDIF}
  inherited;
end;

procedure TGekkoFastmem.Invalidate;
begin
  FDirty := True;
end;

procedure TGekkoFastmem.StorePage(Effective, Physical, Access: Cardinal);
begin
  if FLockedCache and (Effective and LockedCacheMask = LockedCacheBase) then
    Exit;
  var Page := Effective shr FastmemPageShift;
  var Index := Page and (FastmemPageSlots - 1);
  FPages[Index].EffectivePage := Page;
  FPages[Index].Physical := Physical;
  FPages[Index].Access := Access;
end;

procedure TGekkoFastmem.RebuildBAT;
begin
  FillChar(FBAT^, SizeOf(FBAT^), 0);
  if FMode and MSRDataRelocation = 0 then
  begin
    if FRAMSize <> 0 then
      // Both physical aliases of MEM1 are available in real mode.
      for var Index := 0 to (FRAMSize - 1) shr FastmemBlockShift do
      begin
        FBAT^[Index].Physical := Index shl FastmemBlockShift;
        FBAT^[Index].Access := GameCubeRAMRead or GameCubeRAMWrite;
        if FDataCacheEnabled then
          FBAT^[Index].Access := FBAT^[Index].Access or FastmemCachedRAM;
        FBAT^[Index or ($80000000 shr FastmemBlockShift)] := FBAT^[Index];
      end;
    FBAT^[GatherPhysicalBlock shr FastmemBlockShift].Access := FastmemGatherWrite;
    FBAT^[$CC000000 shr FastmemBlockShift].Access := FastmemGatherWrite;
    Exit;
  end;
  // Apply the hardware ranges from lowest to highest priority. A matching
  // BAT shadows the lower-priority ranges even where it denies access.
  for var Index := 3 downto 0 do
  begin
    var Effective, Physical, Size, Attributes: Cardinal;
    if not FMMU.ReadDataBAT(Index, Effective, Physical, Size, Attributes) then
      Continue;
    var First := Effective shr FastmemBlockShift;
    FillChar(FBAT^[First], (Size shr FastmemBlockShift) * SizeOf(TBATMapping), 0);
    if Attributes and 3 = 0 then
      Continue;

    if (Physical < FRAMSize) and (FDataCacheEnabled or (Attributes and (CacheInhibit or MemoryGuarded) = 0)) then
    begin
      var Bytes := FRAMSize - Physical;
      if Bytes > Size then
        Bytes := Size;
      var Access: Cardinal := GameCubeRAMRead;
      if Attributes and 3 = 2 then
        Access := Access or GameCubeRAMWrite;
      if FDataCacheEnabled and (Attributes and (CacheInhibit or CacheWriteThrough) = 0) then
        Access := Access or FastmemCachedRAM;
      for var Block := 0 to Integer((Bytes - 1) shr FastmemBlockShift) do
      begin
        FBAT^[First + Cardinal(Block)].Physical := Physical + (Cardinal(Block) shl FastmemBlockShift);
        FBAT^[First + Cardinal(Block)].Access := Access;
      end;
    end;
    if Attributes and 3 = 2 then
    begin
      if (GatherPhysicalBlock >= Physical) and (GatherPhysicalBlock - Physical < Size) then
        FBAT^[First + ((GatherPhysicalBlock - Physical) shr FastmemBlockShift)].Access := FastmemGatherWrite;
      if (Cardinal($CC000000) >= Physical) and (Cardinal($CC000000) - Physical < Size) then
        FBAT^[First + ((Cardinal($CC000000) - Physical) shr FastmemBlockShift)].Access := FastmemGatherWrite;
    end;
  end;
  if FLockedCache then
    FBAT^[LockedCacheBase shr FastmemBlockShift] := Default(TBATMapping);
end;

{$IF Defined(CPU64BITS) and (Defined(MSWINDOWS) or Defined(LINUX) or Defined(ANDROID))}
procedure TGekkoFastmem.SetSection(Section: NativeUInt);
begin
  if FSection = Section then
    Exit;
  FSection := Section;
  if (Section <> 0) and (FArena = nil) then
    FArena := TGekkoFastmemArena.Create;
  Invalidate;
end;

function TGekkoFastmem.ArenaBaseAddress: Pointer;
begin
  Result := @FArenaBase;
end;

procedure TGekkoFastmem.RebuildArena;
begin
  FArenaBase := nil;
  if FDataCacheEnabled or (FSection = 0) or (FRAMSize and (FastmemBlockSize - 1) <> 0) then
  begin
    if FArena <> nil then
      FArena.Release;
    Exit;
  end;
  if not FArena.Reserve(FSection) then
    Exit;
  var First := 0;
  while First <= High(FBAT^) do
  begin
    var Mapping := FBAT^[First];
    if Mapping.Access and (GameCubeRAMRead or GameCubeRAMWrite) <> 0 then
    begin
      var Next := First + 1;
      while (Next <= High(FBAT^)) and (FBAT^[Next].Access = Mapping.Access) and
        (FBAT^[Next].Physical = Mapping.Physical + Cardinal(Next - First) * FastmemBlockSize) do
        Inc(Next);
      if not FArena.Map(Cardinal(First) shl FastmemBlockShift, Mapping.Physical,
        UInt64(Next - First) * FastmemBlockSize, Mapping.Access and GameCubeRAMWrite = 0) then
      begin
        FArena.Release;
        Exit;
      end;
      First := Next;
    end
    else
      Inc(First);
  end;
  FArenaBase := FArena.Base;
end;

procedure TGekkoFastmem.UpdateArenaPages(const Previous: TPageMappings);
begin
  if FArenaBase = nil then
    Exit;
  for var Index := 0 to High(FPages) do
  begin
    var Old := Previous[Index];
    if Old.HostMapped = 0 then
      Continue;
    var Current := FPages[Index];
    if (Current.EffectivePage = Old.EffectivePage) and (Current.Physical = Old.Physical) and
      (Current.Access = Old.Access) then
      FPages[Index].HostMapped := 1
    else if not FArena.Unmap(Old.EffectivePage shl FastmemPageShift) then
    begin
      // Discard all aliases if a retired DTLB entry cannot be removed.
      FArenaBase := nil;
      FArena.Release;
      Exit;
    end;
  end;
  for var Index := 0 to High(FPages) do
  begin
    var Page := FPages[Index];
    if (Page.Access = 0) or (Page.HostMapped <> 0) or (UInt64(Page.Physical) + FastmemPageSize > FRAMSize) then
      Continue;
    FPages[Index].HostMapped := Ord(FArena.Map(Page.EffectivePage shl FastmemPageShift, Page.Physical,
          FastmemPageSize, Page.Access and GameCubeRAMWrite = 0));
  end;
end;
{$ENDIF}

// With the data cache enabled, hashed accesses use the MMU directly and
// the host arena is inactive. A previously built BAT view can be selected
// without recreating either the page table or the arena at an exception.
function TGekkoFastmem.SelectCachedDataMode(MSR: Cardinal): Boolean;
begin
  if FDirty or not FDataCacheEnabled then
    Exit(False);
  var Mode := MSR and (MSRDataRelocation or MSRProblemState);
  var Bank := Ord(FLockedCache) * 4 or Ord(Mode and MSRDataRelocation <> 0) * 2 or
    Ord(Mode and MSRProblemState <> 0);
  var Info: ^TCachedBAT := @FCachedBAT[Bank];
  if not Info^.Valid then
    Exit(False);
  FMode := Mode;
  FBAT := Info^.Mappings;
  FCachedAliasBytes := Info^.AliasBytes;
  FGeneration := FMMU.DataTLBGeneration;
  Result := True;
end;

procedure TGekkoFastmem.Refresh(MSR, RAMSize: Cardinal; LockedCache, DataCacheEnabled: Boolean);
begin
  var Mode := MSR and (MSRDataRelocation or MSRProblemState);
  var Generation := FMMU.DataTLBGeneration;
  var Rebuild := FDirty or (Mode <> FMode) or (RAMSize <> FRAMSize) or (LockedCache <> FLockedCache) or
    (DataCacheEnabled <> FDataCacheEnabled);
  if not Rebuild and (Generation = FGeneration) then
    Exit;
  if DataCacheEnabled and (RAMSize = FRAMSize) and (LockedCache = FLockedCache) and
    SelectCachedDataMode(MSR) then
    Exit;
  if FDirty or (RAMSize <> FRAMSize) then
    for var Bank := Low(FCachedBAT) to High(FCachedBAT) do
      FCachedBAT[Bank].Valid := False;
  FDirty := False;
  FMode := Mode;
  FRAMSize := RAMSize;
  FLockedCache := LockedCache;
  FDataCacheEnabled := DataCacheEnabled;
  FGeneration := Generation;
  if Rebuild or not DataCacheEnabled then
    RefreshMappings(Rebuild);
end;

procedure TGekkoFastmem.UpdateCachedAlias;
begin
  FCachedAliasBytes := 0;
  if not FDataCacheEnabled then
    Exit;
  var First := Cardinal(FastmemCachedAlias shr FastmemBlockShift);
  var Access := FBAT^[First].Access;
  if Access <> (GameCubeRAMRead or GameCubeRAMWrite or FastmemCachedRAM) then
    Exit;
  for var Block := 0 to Integer(FRAMSize shr FastmemBlockShift) - 1 do
  begin
    var Mapping := FBAT^[First + Cardinal(Block)];
    if (Mapping.Access <> Access) or (Mapping.Physical <> FCachedAliasBytes) then
      Break;
    Inc(FCachedAliasBytes, FastmemBlockSize);
  end;
end;

procedure TGekkoFastmem.RefreshMappings(Rebuild: Boolean);
begin
  {$IF Defined(CPU64BITS) and (Defined(MSWINDOWS) or Defined(LINUX) or Defined(ANDROID))}
  var Previous: TPageMappings;
  if Rebuild then
    FillChar(Previous, SizeOf(Previous), 0)
  else
    Previous := FPages;
  {$ENDIF}
  if Rebuild then
  begin
    if FDataCacheEnabled then
    begin
      // Switching PR or DR changes the selected view without changing the BAT registers.
      // Allocate only the views actually used by the guest.
      var Bank := Ord(FLockedCache) * 4 or Ord(FMode and MSRDataRelocation <> 0) * 2 or
        Ord(FMode and MSRProblemState <> 0);
      var Info: ^TCachedBAT := @FCachedBAT[Bank];
      if Info^.Mappings = nil then
        New(Info^.Mappings);
      FBAT := Info^.Mappings;
      if Info^.Valid then
        FCachedAliasBytes := Info^.AliasBytes
      else
      begin
        RebuildBAT;
        UpdateCachedAlias;
        Info^.AliasBytes := FCachedAliasBytes;
        Info^.Valid := True;
      end;
    end
    else
    begin
      FBAT := @FPrimaryBAT;
      RebuildBAT;
      UpdateCachedAlias;
    end;
    {$IF Defined(CPU64BITS) and (Defined(MSWINDOWS) or Defined(LINUX) or Defined(ANDROID))}
    RebuildArena;
    {$ENDIF}
  end;
  FillChar(FPages, SizeOf(FPages), 0);
  // BAT mappings retain the cache attribute for generated cache accesses.
  // Hashed mappings still use the MMU and cache helpers with D-cache enabled.
  if not FDataCacheEnabled and (FMode and MSRDataRelocation <> 0) then
  begin
    FMMU.VisitNativeDataPages(FRAMSize, StorePage);
    {$IF Defined(CPU64BITS) and (Defined(MSWINDOWS) or Defined(LINUX) or Defined(ANDROID))}
    UpdateArenaPages(Previous);
    {$ENDIF}
  end;
end;

function TGekkoFastmem.BATTableAddress: Pointer;
begin
  Result := @FBAT;
end;

function TGekkoFastmem.CachedAliasBytesAddress: Pointer;
begin
  Result := @FCachedAliasBytes;
end;

function TGekkoFastmem.PageTable: Pointer;
begin
  Result := @FPages[0];
end;

end.

