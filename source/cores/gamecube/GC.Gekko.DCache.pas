unit GC.Gekko.DCache;

interface

uses
  Core.Snapshots, GC.Gekko.Bus;

const
  GekkoCacheLineSize = 32;
  GekkoCacheSets = 128;
  GekkoCacheWays = 8;
  GekkoInvalidCacheTag = High(Cardinal);

type
  TGekkoNativeWriteback = function(Context: Pointer; Address: Cardinal; const Data: TGekkoBusCacheLine): Boolean;

  TGekkoDataCacheCommand = (dccStore, dccFlush, dccInvalidate, dccZero, dccZeroLocked);

  TGekkoDataCache = class
  private
    type
      // Native code uses the line pointer as the data base. Keep Data first.
      TLine = record
        Data: TGekkoBusCacheLine;
        Tag: Cardinal;
        Dirty: Byte;
      end;

      PLine = ^TLine;

      TCacheSet = array[0..GekkoCacheWays - 1] of TLine;

      PCacheSet = ^TCacheSet;
  private
    FBus: TGekkoBus;
    FLines: array[0..GekkoCacheSets - 1] of TCacheSet;
    FLRU: array[0..GekkoCacheSets - 1] of Byte;
    // Speculative only. Aliases, eviction and invalidation are handled by
    // verifying the full tag before using the suggested way.
    FNativeWayHint: array[0..16383] of Byte;
    // True only after a search proved the set has no free way.
    FSetFull: array[0..GekkoCacheSets - 1] of Boolean;
    FMissingLine: TLine;
    FRecentLine: array[0..GekkoCacheSets - 1] of PLine;
    procedure ResetRecent;
    function FindWay(CacheSet: Integer; Tag: Cardinal): Integer;
    function FindResident(Tag: Cardinal): PLine;
    function ReplacementWay(CacheSet: Integer; FlushAssist: Boolean): Integer; inline;
    function Acquire(Address: Cardinal; Locked, FlushAssist, Fill: Boolean): PLine;
    procedure WriteBack(var Line: TLine);
  public
    constructor Create(Bus: TGekkoBus);
    procedure Reset;
    function Read(Address, Count: Cardinal; Locked, FlushAssist: Boolean): Cardinal;
    procedure Write(Address, Value, Count: Cardinal; Locked, FlushAssist: Boolean);
    procedure Zero(Address: Cardinal; FlushAssist: Boolean);
    procedure Maintain(Address: Cardinal; Command: TGekkoDataCacheCommand);
    function TryMaintainNative(Address: Cardinal; Command: TGekkoDataCacheCommand; Target: PByte; out Wrote: Boolean; Writeback: TGekkoNativeWriteback = nil; Context: Pointer = nil): Boolean;
    function FindNativeLine(Address: Cardinal; Writing: Boolean): PByte;
    function RefillNativeLine(Address: Cardinal; Writing, FlushAssist: Boolean; Source: PByte; Writeback: TGekkoNativeWriteback; Context: Pointer): PByte;
    function TransferResidentPair(Address: Cardinal; var Data: UInt64; Writing: Boolean): Boolean;
    procedure NativeLayout(out Recent: Pointer; out TagOffset, DirtyOffset: Integer);
    procedure SerializeState(State: TStateArchive);
  end;

function GekkoCacheVictim(State: Byte): Integer;

function GekkoCacheTouch(State: Byte; Way: Integer): Byte;

function GekkoDataCacheWordRange(Cache: TGekkoDataCache; Address, Transfer: Cardinal; Registers: PCardinal): Cardinal;

implementation

uses
  System.Classes;

var
  VictimWay: array[0..127] of Byte;

procedure InitVictims;
begin
  for var State := 0 to High(VictimWay) do
  begin
    var Node := 1;
    while Node < GekkoCacheWays do
      Node := 2 * Node + ((State shr (Node - 1)) and 1);
    VictimWay[State] := Node - GekkoCacheWays;
  end;
end;

function GekkoCacheVictim(State: Byte): Integer;
begin
  Result := VictimWay[State and $7F];
end;

function TouchWay(State: Byte; Way: Integer): Byte; inline;
const
  PathMask: array[0..7] of Byte = (11, 11, 19, 19, 37, 37, 69, 69);
  OtherPath: array[0..7] of Byte = (11, 3, 17, 1, 36, 4, 64, 0);
begin
  Result := (State and not PathMask[Way]) or OtherPath[Way];
end;

function GekkoCacheTouch(State: Byte; Way: Integer): Byte;
begin
  Result := TouchWay(State, Way);
end;

function TGekkoDataCache.FindResident(Tag: Cardinal): PLine;
begin
  var CacheSet := (Tag div GekkoCacheLineSize) and (GekkoCacheSets - 1);
  Result := FRecentLine[CacheSet];
  if Result^.Tag = Tag then
    Exit;
  var Way := FindWay(CacheSet, Tag);
  if Way < 0 then
    Exit(nil);
  FLRU[CacheSet] := TouchWay(FLRU[CacheSet], Way);
  Result := @FLines[CacheSet, Way];
  FRecentLine[CacheSet] := Result;
end;

procedure TGekkoDataCache.NativeLayout(out Recent: Pointer; out TagOffset, DirtyOffset: Integer);
begin
  Recent := @FRecentLine[0];
  TagOffset := NativeInt(@FLines[0, 0].Tag) - NativeInt(@FLines[0, 0]);
  DirtyOffset := NativeInt(@FLines[0, 0].Dirty) - NativeInt(@FLines[0, 0]);
end;

function TGekkoDataCache.FindNativeLine(Address: Cardinal; Writing: Boolean): PByte;
begin
  // The generated access already checked the most recently touched line.
  var Tag := Address and not Cardinal(GekkoCacheLineSize - 1);
  var CacheSet := (Tag div GekkoCacheLineSize) and (GekkoCacheSets - 1);
  var Slot := (Tag div GekkoCacheLineSize) and High(FNativeWayHint);
  var Way := Integer(FNativeWayHint[Slot]);
  var Line: PLine := @FLines[CacheSet, Way];
  if Line^.Tag <> Tag then
  begin
    Way := FindWay(CacheSet, Tag);
    if Way < 0 then
      Exit(nil);
    FNativeWayHint[Slot] := Way;
    Line := @FLines[CacheSet, Way];
  end;
  FLRU[CacheSet] := TouchWay(FLRU[CacheSet], Way);
  FRecentLine[CacheSet] := Line;
  if Writing then
    Line^.Dirty := 1;
  Result := PByte(@Line^.Data) + (Address - Tag);
end;

function TGekkoDataCache.RefillNativeLine(Address: Cardinal; Writing, FlushAssist: Boolean; Source: PByte; Writeback: TGekkoNativeWriteback; Context: Pointer): PByte;
begin
  var Tag := Address and not Cardinal(GekkoCacheLineSize - 1);
  var CacheSet := (Tag div GekkoCacheLineSize) and (GekkoCacheSets - 1);
  var Way := ReplacementWay(CacheSet, FlushAssist);
  var Line: PLine := @FLines[CacheSet, Way];
  // A dirty victim has to reach the synchronized bus.
  if Line^.Dirty <> 0 then
  begin
    if not Assigned(Writeback) or not Writeback(Context, Line^.Tag, Line^.Data) then
      Exit(nil);
  end;
  // Fixed 32-byte transfer in guest byte order.
  // Source is an aligned line, either in MEM1 or in a pending GX batch.
  var Src := Source;
  var Dst := PByte(@Line^.Data);
  PUInt64(Dst)^ := PUInt64(Src)^;
  PUInt64(Dst + 8)^ := PUInt64(Src + 8)^;
  PUInt64(Dst + 16)^ := PUInt64(Src + 16)^;
  PUInt64(Dst + 24)^ := PUInt64(Src + 24)^;
  Line^.Tag := Tag;
  FNativeWayHint[(Tag div GekkoCacheLineSize) and High(FNativeWayHint)] := Way;
  FLRU[CacheSet] := TouchWay(FLRU[CacheSet], Way);
  FRecentLine[CacheSet] := Line;
  Line^.Dirty := Ord(Writing);
  Result := PByte(@Line^.Data) + (Address - Tag);
end;

function TGekkoDataCache.TransferResidentPair(Address: Cardinal; var Data: UInt64; Writing: Boolean): Boolean;
begin
  var FirstTag := Address and not Cardinal(GekkoCacheLineSize - 1);
  var First := FindResident(FirstTag);
  if First = nil then
    Exit(False);
  var Second := FindResident(FirstTag + GekkoCacheLineSize);
  if Second = nil then
    Exit(False);
  if Writing then
  begin
    First^.Data[High(First^.Data)] := Cardinal(Data);
    Second^.Data[0] := Cardinal(Data shr 32);
    First^.Dirty := 1;
    Second^.Dirty := 1;
  end
  else
    Data := UInt64(First^.Data[High(First^.Data)]) or (UInt64(Second^.Data[0]) shl 32);
  Result := True;
end;

function TGekkoDataCache.TryMaintainNative(Address: Cardinal; Command: TGekkoDataCacheCommand; Target: PByte; out Wrote: Boolean; Writeback: TGekkoNativeWriteback; Context: Pointer): Boolean;
begin
  Wrote := False;
  var Line := FindResident(Address);
  if Line = nil then
    Exit(True);
  if (Line^.Dirty <> 0) and (Command <> dccInvalidate) then
  begin
    if Target <> nil then
    begin
      Move(Line^.Data, Target^, SizeOf(Line^.Data));
      Wrote := True;
    end
    else if not Assigned(Writeback) or not Writeback(Context, Address, Line^.Data) then
      Exit(False);
    Line^.Dirty := 0;
  end;
  if Command <> dccStore then
  begin
    FSetFull[(Line^.Tag div GekkoCacheLineSize) and (GekkoCacheSets - 1)] := False;
    Line^.Tag := GekkoInvalidCacheTag;
    Line^.Dirty := 0;
  end;
  Result := True;
end;

function GekkoDataCacheWordRange(Cache: TGekkoDataCache; Address, Transfer: Cardinal; Registers: PCardinal): Cardinal;
const
  WordsPerLine = GekkoCacheLineSize div SizeOf(Cardinal);
var
  Lines: array[0..32 div WordsPerLine] of TGekkoDataCache.PLine;
begin
  // The generated caller has already checked alignment, permissions and the
  // containing BAT page. Defer the whole operation if any of its lines misses.
  var Count := Integer(Transfer shr 1);
  var Offset := Integer((Address and (GekkoCacheLineSize - 1)) div SizeOf(Cardinal));
  var Tag := Address and not Cardinal(GekkoCacheLineSize - 1);
  var LastLine := (Offset + Count - 1) div WordsPerLine;
  for var Index := 0 to LastLine do
  begin
    Lines[Index] := Cache.FindResident(Tag + Cardinal(Index * GekkoCacheLineSize));
    if Lines[Index] = nil then
      Exit(0);
  end;
  var RegisterIndex := 0;
  for var Index := 0 to LastLine do
  begin
    var Line := Lines[Index];
    var Limit := Offset + Count - RegisterIndex;
    if Limit > WordsPerLine then
      Limit := WordsPerLine;
    if Transfer and 1 <> 0 then
    begin
      for var WordIndex := Offset to Limit - 1 do
      begin
        Line^.Data[WordIndex] := SwapGekkoWord(Registers^);
        Inc(Registers);
        Inc(RegisterIndex);
      end;
      Line^.Dirty := 1;
    end
    else
      for var WordIndex := Offset to Limit - 1 do
      begin
        Registers^ := SwapGekkoWord(Line^.Data[WordIndex]);
        Inc(Registers);
        Inc(RegisterIndex);
      end;
    Offset := 0;
  end;
  Result := 1;
end;

constructor TGekkoDataCache.Create(Bus: TGekkoBus);
begin
  inherited Create;
  FBus := Bus;
  ResetRecent;
end;

procedure TGekkoDataCache.ResetRecent;
begin
  FillChar(FSetFull, SizeOf(FSetFull), 0);
  // A line address is always aligned, so the invalid tag cannot match.
  FMissingLine.Tag := GekkoInvalidCacheTag;
  for var Index := 0 to High(FRecentLine) do
    FRecentLine[Index] := @FMissingLine;
end;

procedure TGekkoDataCache.Reset;
begin
  FillChar(FLines, SizeOf(FLines), 0);
  FillChar(FLRU, SizeOf(FLRU), 0);
  ResetRecent;
  for var CacheSet := 0 to GekkoCacheSets - 1 do
    for var Way := 0 to GekkoCacheWays - 1 do
      FLines[CacheSet, Way].Tag := GekkoInvalidCacheTag;
end;

function TGekkoDataCache.FindWay(CacheSet: Integer; Tag: Cardinal): Integer;
begin
  var Lines: PCacheSet := @FLines[CacheSet];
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

procedure TGekkoDataCache.Writeback(var Line: TLine);
begin
  if Line.Dirty = 0 then
    Exit;
  FBus.WriteCacheLine(Line.Tag, Line.Data);
  Line.Dirty := 0;
end;

function TGekkoDataCache.ReplacementWay(CacheSet: Integer; FlushAssist: Boolean): Integer;
begin
  if not FlushAssist and not FSetFull[CacheSet] then
  begin
    Result := FindWay(CacheSet, GekkoInvalidCacheTag);
    if Result >= 0 then
      Exit;
    FSetFull[CacheSet] := True;
  end;
  Result := GekkoCacheVictim(FLRU[CacheSet]);
end;

function TGekkoDataCache.Acquire(Address: Cardinal; Locked, FlushAssist, Fill: Boolean): PLine;
begin
  var Tag := Address and not Cardinal(GekkoCacheLineSize - 1);
  var CacheSet := (Tag div GekkoCacheLineSize) and (GekkoCacheSets - 1);
  Result := FindResident(Tag);
  if (Result <> nil) or Locked then
    Exit;
  var Way := ReplacementWay(CacheSet, FlushAssist);
  Result := @FLines[CacheSet, Way];
  Writeback(Result^);
  var Data: TGekkoBusCacheLine;
  if Fill then
    FBus.ReadCacheLine(Tag, Data)
  else
    FillChar(Data, SizeOf(Data), 0);
  Result^.Data := Data;
  Result^.Tag := Tag;
  FLRU[CacheSet] := TouchWay(FLRU[CacheSet], Way);
  FRecentLine[CacheSet] := Result;
end;

function TGekkoDataCache.Read(Address, Count: Cardinal; Locked, FlushAssist: Boolean): Cardinal;
begin
  if Count = 0 then
    Exit(0);
  var Offset := Address and (GekkoCacheLineSize - 1);
  var Line := Acquire(Address, Locked, FlushAssist, True);
  if (Line <> nil) and (Count <= GekkoCacheLineSize - Offset) then
  begin
    var Data := PByte(@Line^.Data) + Offset;
    case Count of
      1:
        Exit(Data^);
      2:
        Exit(Swap(PWord(Data)^));
      4:
        Exit(SwapGekkoWord(PCardinal(Data)^));
    end;
  end;
  Result := 0;
  while Count <> 0 do
  begin
    repeat
      var Value: Byte;
      if Line = nil then
        Value := FBus.Read8(Address)
      else
        Value := PByte(@Line^.Data)[Offset];
      Result := (Result shl 8) or Value;
      Inc(Address);
      Inc(Offset);
      Dec(Count);
    until (Count = 0) or (Offset = GekkoCacheLineSize);
    if Count <> 0 then
    begin
      Line := Acquire(Address, Locked, FlushAssist, True);
      Offset := 0;
    end;
  end;
end;

procedure TGekkoDataCache.Write(Address, Value, Count: Cardinal; Locked, FlushAssist: Boolean);
begin
  if Count = 0 then
    Exit;
  var Offset := Address and (GekkoCacheLineSize - 1);
  var Line := Acquire(Address, Locked, FlushAssist, True);
  if (Line <> nil) and (Count <= GekkoCacheLineSize - Offset) and (Count in [1, 2, 4]) then
  begin
    var Data := PByte(@Line^.Data) + Offset;
    case Count of
      1:
        Data^ := Byte(Value);
      2:
        PWord(Data)^ := Swap(Word(Value));
      4:
        PCardinal(Data)^ := SwapGekkoWord(Value);
    end;
    Line^.Dirty := 1;
    Exit;
  end;
  while Count <> 0 do
  begin
    repeat
      Dec(Count);
      var Part := Byte(Value shr (Count * 8));
      if Line = nil then
        FBus.Write8(Address, Part)
      else
      begin
        PByte(@Line^.Data)[Offset] := Part;
        Line^.Dirty := 1;
      end;
      Inc(Address);
      Inc(Offset);
    until (Count = 0) or (Offset = GekkoCacheLineSize);
    if Count <> 0 then
    begin
      Line := Acquire(Address, Locked, FlushAssist, True);
      Offset := 0;
    end;
  end;
end;

procedure TGekkoDataCache.Zero(Address: Cardinal; FlushAssist: Boolean);
begin
  var Line := Acquire(Address, False, FlushAssist, False);
  FillChar(Line^.Data, SizeOf(Line^.Data), 0);
  Line^.Dirty := 1;
end;

procedure TGekkoDataCache.Maintain(Address: Cardinal; Command: TGekkoDataCacheCommand);
begin
  var Tag := Address and not Cardinal(GekkoCacheLineSize - 1);
  var CacheSet := (Tag div GekkoCacheLineSize) and (GekkoCacheSets - 1);
  var Way := FindWay(CacheSet, Tag);
  if Way < 0 then
    Exit;
  var Line: PLine := @FLines[CacheSet, Way];
  FLRU[CacheSet] := TouchWay(FLRU[CacheSet], Way);
  FRecentLine[CacheSet] := Line;
  if Command <> dccInvalidate then
    Writeback(Line^);
  if Command <> dccStore then
  begin
    FSetFull[CacheSet] := False;
    Line^.Tag := GekkoInvalidCacheTag;
    Line^.Dirty := 0;
  end;
end;

procedure TGekkoDataCache.SerializeState(State: TStateArchive);
type
  // Preserve the packed, tag-first snapshot layout independently of TLine.
  TStoredLine = packed record
    Tag: Cardinal;
    Data: TGekkoBusCacheLine;
    Dirty: Byte;
  end;
var
  StoredLines: array[0..GekkoCacheSets - 1, 0..GekkoCacheWays - 1] of TStoredLine;

  procedure CopyWords(const Source: TGekkoBusCacheLine; out Data: TGekkoBusCacheLine);
  begin
    for var WordIndex := 0 to High(Data) do
      Data[WordIndex] := SwapGekkoWord(Source[WordIndex]);
  end;

begin
  // Snapshots store numeric PPC words. Live cache lines keep guest byte order
  // so generated loads and stores can use the same representation as MEM1.
  if not State.Loading then
  begin
    for var CacheSet := 0 to GekkoCacheSets - 1 do
      for var Way := 0 to GekkoCacheWays - 1 do
      begin
        StoredLines[CacheSet, Way].Tag := FLines[CacheSet, Way].Tag;
        StoredLines[CacheSet, Way].Dirty := FLines[CacheSet, Way].Dirty;
        CopyWords(FLines[CacheSet, Way].Data, StoredLines[CacheSet, Way].Data);
      end;
  end;
  State.Field(StoredLines, SizeOf(StoredLines));
  State.Field(FLRU, SizeOf(FLRU));
  if not State.Loading then
    Exit;
  for var CacheSet := 0 to GekkoCacheSets - 1 do
    for var Way := 0 to GekkoCacheWays - 1 do
    begin
      FLines[CacheSet, Way].Tag := StoredLines[CacheSet, Way].Tag;
      FLines[CacheSet, Way].Dirty := StoredLines[CacheSet, Way].Dirty;
    end;
  ResetRecent;
  var Limit := FBus.PhysicalRAMSize;
  for var CacheSet := 0 to GekkoCacheSets - 1 do
  begin
    if FLRU[CacheSet] >= 128 then
      raise EReadError.Create('Invalid Gekko data cache replacement state');
    for var Way := 0 to GekkoCacheWays - 1 do
    begin
      var Line: PLine := @FLines[CacheSet, Way];
      if Line^.Tag = GekkoInvalidCacheTag then
        Line^.Dirty := 0
      else if (Line^.Tag and (GekkoCacheLineSize - 1) <> 0) or
        (UInt64(Line^.Tag) + GekkoCacheLineSize > Limit) or (Line^.Dirty > 1) or
        (Integer(Line^.Tag div GekkoCacheLineSize and (GekkoCacheSets - 1)) <> CacheSet) or
        (FindWay(CacheSet, Line^.Tag) <> Way) then
        raise EReadError.Create('Invalid Gekko data cache line');
      CopyWords(StoredLines[CacheSet, Way].Data, Line^.Data);
    end;
  end;
end;

initialization
  InitVictims;

end.

