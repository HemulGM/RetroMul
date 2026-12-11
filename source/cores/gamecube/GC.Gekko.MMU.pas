unit GC.Gekko.MMU;

interface

uses
  Core.Snapshots, GC.Gekko.Bus;

const
  MSRDataRelocation = $10;
  MSRInstructionRelocation = $20;
  MSRProblemState = $4000;
  FaultPageMissing = $40000000;
  FaultNoExecute = $10000000;
  FaultProtection = $08000000;
  FaultStore = $02000000;
  SegmentDirect = $80000000;
  CacheWriteThrough = $40;
  CacheInhibit = $20;
  MemoryGuarded = $08;
  FirstIBAT = 528;
  FirstDBAT = 536;

type
  TGekkoSpecialRegisters = array[0..1023] of Cardinal;

  PGekkoSpecialRegisters = ^TGekkoSpecialRegisters;

  TGekkoNativePageVisitor = procedure(Effective, Physical, Access: Cardinal) of object;

  TGekkoITLBAccess = record
    NextWay: PByte;
    Replacement: Byte;
  end;

  TGekkoMMU = class
  private
    type
      TPageTranslation = packed record
        VirtualPage: UInt64;
        EntryAddress, EntryLow: Cardinal;
        Valid: Byte;
      end;

      PPageTranslation = ^TPageTranslation;
  private
    FBus: TGekkoBus;
    FMSR: PCardinal;
    FSPR: PGekkoSpecialRegisters;
    FSegments: array[0..15] of Cardinal;
    FTLB: array[Boolean, 0..63, 0..1] of TPageTranslation;
    FTLBNextWay: array[Boolean, 0..63] of Byte;
    FDataTLBGeneration: UInt64;
    FInstructionTLBGeneration: UInt64;
    function GetSegment(Index: Integer): Cardinal; inline;
    procedure SetSegment(Index: Integer; Value: Cardinal); inline;
    function ApplyPage(var Entry: TPageTranslation; Address: Cardinal; Instruction, Writing, Key: Boolean; out Physical, Fault: Cardinal): Boolean;
    function DecodeBAT(RegisterIndex: Integer; out Effective, OffsetMask, Attributes: Cardinal): Boolean; inline;
  public
    constructor Create(Bus: TGekkoBus; MSR: PCardinal; SPR: PGekkoSpecialRegisters);
    procedure Reset;
    procedure Invalidate(Address: Cardinal);
    procedure SerializeSegments(State: TStateArchive);
    procedure SerializeTLB(State: TStateArchive);
    function TryTranslateData(Address, PhysicalRAMSize: Cardinal; Writing: Boolean; out PhysicalAddress: Cardinal): Boolean;
    function TranslateBAT(Address: Cardinal; Instruction, Writing: Boolean; out Physical, Fault: Cardinal; Attributes: PCardinal = nil): Boolean;
    function ReadDataBAT(Index: Integer; out Effective, Physical, Size, Attributes: Cardinal): Boolean;
    function TranslatePage(Address, RAMSize: Cardinal; Instruction, Writing, UseTLB: Boolean; out Physical, Fault: Cardinal; Attributes: PCardinal = nil): Boolean;
    function TranslateInstruction(Address: Cardinal; out Physical, Fault, Attributes: Cardinal): Boolean;
    function ProbeInstruction(Address: Cardinal; out Physical: Cardinal; out Access: TGekkoITLBAccess): Boolean;
    function InstructionGenerationAddress: PUInt64;
    procedure VisitNativeDataPages(RAMSize: Cardinal; const Visit: TGekkoNativePageVisitor);
    property Segments[Index: Integer]: Cardinal read GetSegment write SetSegment;
    property DataTLBGeneration: UInt64 read FDataTLBGeneration;
  end;

implementation

uses
  GC.Memory.Types;

const
  SegmentNoExecute = $10000000;
  SupervisorKey = $40000000;
  PageReferenced = $100;
  PageChanged = $80;

function PageAllowsRead(EntryLow: Cardinal; Key: Boolean): Boolean; inline;
begin
  Result := not Key or (EntryLow and 3 <> 0);
end;

function PageAllowsWrite(EntryLow: Cardinal; Key: Boolean): Boolean; inline;
begin
  var Permission := EntryLow and 3;
  Result := (Permission <> 3) and (not Key or (Permission = 2));
end;

constructor TGekkoMMU.Create(Bus: TGekkoBus; MSR: PCardinal; SPR: PGekkoSpecialRegisters);
begin
  inherited Create;
  FBus := Bus;
  FMSR := MSR;
  FSPR := SPR;
end;

procedure TGekkoMMU.Reset;
begin
  Inc(FDataTLBGeneration);
  Inc(FInstructionTLBGeneration);
  FillChar(FSegments, SizeOf(FSegments), 0);
  FillChar(FTLB, SizeOf(FTLB), 0);
  FillChar(FTLBNextWay, SizeOf(FTLBNextWay), 0);
end;

function TGekkoMMU.GetSegment(Index: Integer): Cardinal;
begin
  Result := FSegments[Index];
end;

procedure TGekkoMMU.SetSegment(Index: Integer; Value: Cardinal);
begin
  if FSegments[Index] <> Value then
  begin
    Inc(FDataTLBGeneration);
    Inc(FInstructionTLBGeneration);
  end;
  FSegments[Index] := Value;
end;

procedure TGekkoMMU.Invalidate(Address: Cardinal);
begin
  Inc(FDataTLBGeneration);
  Inc(FInstructionTLBGeneration);
  var TLBSet := Address shr 12 and $3F;
  for var Way := 0 to 1 do
  begin
    FTLB[False, TLBSet, Way].Valid := 0;
    FTLB[True, TLBSet, Way].Valid := 0;
  end;
end;

procedure TGekkoMMU.SerializeSegments(State: TStateArchive);
begin
  State.Field(FSegments, SizeOf(FSegments));
end;

procedure TGekkoMMU.SerializeTLB(State: TStateArchive);
begin
  if State.Loading then
  begin
    Inc(FDataTLBGeneration);
    Inc(FInstructionTLBGeneration);
  end;
  if State.Version >= 11 then
  begin
    State.Field(FTLB, SizeOf(FTLB));
    State.Field(FTLBNextWay, SizeOf(FTLBNextWay));
    if State.Loading then
      for var Instruction := False to True do
        for var Index := 0 to 63 do
        begin
          FTLBNextWay[Instruction, Index] := FTLBNextWay[Instruction, Index] and 1;
          for var Way := 0 to 1 do
          begin
            var Entry: PPageTranslation := @FTLB[Instruction, Index, Way];
            if (Entry^.EntryAddress and 7 <> 4) or (Entry^.EntryAddress >= FBus.PhysicalRAMSize) then
              Entry^.Valid := 0;
          end;
        end;
  end
  else if State.Loading then
  begin
    FillChar(FTLB, SizeOf(FTLB), 0);
    FillChar(FTLBNextWay, SizeOf(FTLBNextWay), 0);
  end;
end;

function TGekkoMMU.DecodeBAT(RegisterIndex: Integer; out Effective, OffsetMask, Attributes: Cardinal): Boolean;
begin
  var Upper := FSPR^[RegisterIndex];
  var Valid := 2 shr Ord(FMSR^ and MSRProblemState <> 0);
  if Upper and Valid = 0 then
    Exit(False);
  var Block := Upper shr 2 and $7FF;
  if Block and (Block + 1) <> 0 then
    Exit(False);
  OffsetMask := (Block shl 17) or $1FFFF;
  Effective := Upper and not OffsetMask;
  Attributes := FSPR^[RegisterIndex + 1];
  Result := True;
end;

function TGekkoMMU.ReadDataBAT(Index: Integer; out Effective, Physical, Size, Attributes: Cardinal): Boolean;
begin
  var OffsetMask: Cardinal;
  Result := DecodeBAT(FirstDBAT + Index * 2, Effective, OffsetMask, Attributes);
  if Result then
  begin
    Physical := Attributes and not OffsetMask;
    Size := OffsetMask + 1;
  end;
end;

function TGekkoMMU.TranslateBAT(Address: Cardinal; Instruction, Writing: Boolean; out Physical, Fault: Cardinal; Attributes: PCardinal): Boolean;
begin
  var BaseRegister := FirstDBAT;
  if Instruction then
    BaseRegister := FirstIBAT;
  for var Index := 0 to 3 do
  begin
    var Effective, OffsetMask, BATL: Cardinal;
    if not DecodeBAT(BaseRegister + Index * 2, Effective, OffsetMask, BATL) then
      Continue;
    var BlockMask := not OffsetMask;
    if Address and BlockMask <> Effective then
      Continue;
    if Attributes <> nil then
      Attributes^ := BATL;
    Physical := (BATL and BlockMask) or (Address and OffsetMask);
    Fault := 0;
    var Permission := BATL and 3;
    if (Permission = 0) or (Writing and (Permission <> 2)) then
      Fault := FaultProtection
    else if Instruction and (BATL and 8 <> 0) then
      Fault := FaultNoExecute;
    Exit(True);
  end;
  Physical := 0;
  Fault := 0;
  Result := False;
end;

function TGekkoMMU.TranslatePage(Address, RAMSize: Cardinal; Instruction, Writing, UseTLB: Boolean; out Physical, Fault: Cardinal; Attributes: PCardinal): Boolean;
const
  PageValid = $80000000;
  SecondaryHash = $40;
begin
  Result := False;
  Physical := 0;
  Fault := FaultPageMissing;
  if RAMSize < 64 then
    Exit;
  var Segment := FSegments[Address shr 28];
  if Instruction and (Segment and (SegmentDirect or SegmentNoExecute) <> 0) then
  begin
    Fault := FaultNoExecute;
    Exit;
  end;
  if Segment and SegmentDirect <> 0 then
    Exit;
  var Key := Segment and (SupervisorKey shr Ord(FMSR^ and MSRProblemState <> 0)) <> 0;
  var VSID := Segment and $FFFFFF;
  var VirtualPage := (UInt64(VSID) shl 16) or (Address shr 12 and $FFFF);
  var TLBSet := Address shr 12 and $3F;
  if UseTLB then
    for var Way := 0 to 1 do
    begin
      var Cached: PPageTranslation := @FTLB[Instruction, TLBSet, Way];
      if (Cached^.Valid <> 0) and (Cached^.VirtualPage = VirtualPage) then
      begin
        FTLBNextWay[Instruction, TLBSet] := 1 - Way;
        if Attributes <> nil then
          Attributes^ := Cached^.EntryLow;
        Exit(ApplyPage(Cached^, Address, Instruction, Writing, Key, Physical, Fault));
      end;
    end;
  var Hash := VSID xor (Address shr 12 and $FFFF);
  var Table := FSPR^[25];
  var GroupBase := Table and $FFFF0000;
  var GroupMask := ((Table and $1FF) shl 16) or $FFC0;
  var Tag := PageValid or (VSID shl 7) or (Address shr 22 and $3F);
  for var Secondary := 0 to 1 do
  begin
    var Group := GroupBase or ((Hash shl 6) and GroupMask);
    if Group <= RAMSize - 64 then
      for var Index := 0 to 7 do
      begin
        var Entry := Group + Cardinal(Index * 8);
        if FBus.Read32(Entry) <> Tag then
          Continue;
        var EntryData: TPageTranslation;
        EntryData.VirtualPage := VirtualPage;
        EntryData.EntryAddress := Entry + 4;
        EntryData.EntryLow := FBus.Read32(Entry + 4);
        if Attributes <> nil then
          Attributes^ := EntryData.EntryLow;
        EntryData.Valid := 1;
        if not UseTLB then
          Exit(ApplyPage(EntryData, Address, Instruction, Writing, Key, Physical, Fault));
        var Way := FTLBNextWay[Instruction, TLBSet];
        FTLB[Instruction, TLBSet, Way] := EntryData;
        if Instruction then
          Inc(FInstructionTLBGeneration)
        else
          Inc(FDataTLBGeneration);
        FTLBNextWay[Instruction, TLBSet] := 1 - Way;
        Exit(ApplyPage(FTLB[Instruction, TLBSet, Way], Address, Instruction, Writing, Key, Physical, Fault));
      end;
    Hash := not Hash;
    Tag := Tag or SecondaryHash;
  end;
end;

function TGekkoMMU.ApplyPage(var Entry: TPageTranslation; Address: Cardinal; Instruction, Writing, Key: Boolean; out Physical, Fault: Cardinal): Boolean;
begin
  Result := False;
  Physical := 0;
  if not PageAllowsRead(Entry.EntryLow, Key) or (Writing and not PageAllowsWrite(Entry.EntryLow, Key)) then
  begin
    Fault := FaultProtection;
    Exit;
  end;
  if Instruction and (Entry.EntryLow and 8 <> 0) then
  begin
    Fault := FaultNoExecute;
    Exit;
  end;
  Physical := (Entry.EntryLow and $FFFFF000) or (Address and $FFF);
  var History: Cardinal := PageReferenced;
  if Writing then
    History := History or PageChanged;
  if Entry.EntryLow and History <> History then
  begin
    Entry.EntryLow := Entry.EntryLow or History;
    if not Instruction then
      Inc(FDataTLBGeneration);
    var Current := FBus.Read32(Entry.EntryAddress);
    FBus.Write32(Entry.EntryAddress, Current or History);
  end;
  Fault := 0;
  Result := True;
end;

procedure TGekkoMMU.VisitNativeDataPages(RAMSize: Cardinal; const Visit: TGekkoNativePageVisitor);
begin
  if (RAMSize < $1000) or (FMSR^ and MSRDataRelocation = 0) then
    Exit;
  for var SegmentIndex := Low(FSegments) to High(FSegments) do
  begin
    var Segment := FSegments[SegmentIndex];
    if Segment and SegmentDirect <> 0 then
      Continue;
    var VSID := Segment and $FFFFFF;
    var Key := Segment and (SupervisorKey shr Ord(FMSR^ and MSRProblemState <> 0)) <> 0;
    for var TLBSet := 0 to 63 do
      for var Way := 0 to 1 do
      begin
        var Entry := FTLB[False, TLBSet, Way];
        if (Entry.Valid = 0) or (Entry.VirtualPage shr 16 <> VSID) or
          (Entry.VirtualPage and $3F <> UInt64(TLBSet)) then
          Continue;
        if (Way <> 0) and (FTLB[False, TLBSet, 0].Valid <> 0) and
          (FTLB[False, TLBSet, 0].VirtualPage = Entry.VirtualPage) then
          Continue;
        var Effective := (Cardinal(SegmentIndex) shl 28) or (Cardinal(Entry.VirtualPage and $FFFF) shl 12);
        // A BAT match takes priority, including a BAT that denies access.
        var Physical, Fault: Cardinal;
        if TranslateBAT(Effective, False, False, Physical, Fault) then
          Continue;
        Physical := Entry.EntryLow and $FFFFF000;
        if (Physical > RAMSize - $1000) or
          (Entry.EntryLow and (PageReferenced or CacheInhibit or MemoryGuarded) <> PageReferenced) or
          not PageAllowsRead(Entry.EntryLow, Key) then
          Continue;
        var Access: Cardinal := GameCubeRAMRead;
        if (Entry.EntryLow and PageChanged <> 0) and PageAllowsWrite(Entry.EntryLow, Key) then
          Access := Access or GameCubeRAMWrite;
        Visit(Effective, Physical, Access);
      end;
  end;
end;

function TGekkoMMU.TryTranslateData(Address, PhysicalRAMSize: Cardinal; Writing: Boolean; out PhysicalAddress: Cardinal): Boolean;
begin
  if FMSR^ and MSRDataRelocation = 0 then
    Exit(False);
  var Fault: Cardinal;
  if TranslateBAT(Address, False, Writing, PhysicalAddress, Fault) then
    Exit(Fault = 0);
  Result := TranslatePage(Address, PhysicalRAMSize, False, Writing, False, PhysicalAddress, Fault);
end;

function TGekkoMMU.TranslateInstruction(Address: Cardinal; out Physical, Fault, Attributes: Cardinal): Boolean;
begin
  Attributes := 0;
  if FMSR^ and MSRInstructionRelocation = 0 then
  begin
    Physical := Address;
    Fault := 0;
    Exit(True);
  end;
  if TranslateBAT(Address, True, False, Physical, Fault, @Attributes) then
    Exit(Fault = 0);
  Result := TranslatePage(Address, FBus.PhysicalRAMSize, True, False, True, Physical, Fault, @Attributes);
end;

function TGekkoMMU.ProbeInstruction(Address: Cardinal; out Physical: Cardinal; out Access: TGekkoITLBAccess): Boolean;
begin
  Access := Default(TGekkoITLBAccess);
  if FMSR^ and MSRInstructionRelocation = 0 then
  begin
    Physical := Address;
    Exit(True);
  end;
  var Fault, Attributes: Cardinal;
  if TranslateBAT(Address, True, False, Physical, Fault, @Attributes) then
    Exit((Fault = 0) and (Attributes and CacheInhibit = 0));
  // A speculative block boundary must not walk the page table, set R, or
  // replace a way. The ordinary fetch path will do so if execution reaches it.
  var Segment := FSegments[Address shr 28];
  if Segment and (SegmentDirect or SegmentNoExecute) <> 0 then
    Exit(False);
  var Key := Segment and (SupervisorKey shr Ord(FMSR^ and MSRProblemState <> 0)) <> 0;
  var VirtualPage := (UInt64(Segment and $FFFFFF) shl 16) or (Address shr 12 and $FFFF);
  var SetIndex := Address shr 12 and $3F;
  for var Way := 0 to 1 do
  begin
    var Entry := FTLB[True, SetIndex, Way];
    if (Entry.Valid = 0) or (Entry.VirtualPage <> VirtualPage) then
      Continue;
    if (Entry.EntryLow and (PageReferenced or CacheInhibit or MemoryGuarded) <> PageReferenced) or
      not PageAllowsRead(Entry.EntryLow, Key) then
      Exit(False);
    Physical := (Entry.EntryLow and $FFFFF000) or (Address and $FFF);
    Access.NextWay := @FTLBNextWay[True, SetIndex];
    Access.Replacement := 1 - Way;
    Exit(True);
  end;
  Result := False;
end;

function TGekkoMMU.InstructionGenerationAddress: PUInt64;
begin
  Result := @FInstructionTLBGeneration;
end;

end.

