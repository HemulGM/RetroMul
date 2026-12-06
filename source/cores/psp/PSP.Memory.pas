unit PSP.Memory;

// Guest address space. Every segment (KUSEG, the uncached 0x40000000 mirror,
// KSEG0, KSEG1) folds to one physical map through `and $1FFFFFFF`; the map is a
// table of 4 KB pages pointing into host buffers. Stores into pages that hold
// decoded code notify the CPU.
{$IFDEF PSP_CHECKED}{$Q-}{$R+}{$ELSE}{$O+}{$Q-}{$R-}{$ENDIF}

interface

uses
  System.SysUtils, PSP.Types;

const
  PSPPageShift = 12;
  PSPPageSize = 1 shl PSPPageShift;
  PSPPageMask = PSPPageSize - 1;
  PSPPageCount = $20000000 shr PSPPageShift;
  // Page marks (CodeMarks): decoded code, and pages a device reads later.
  PSPPageCode = 1;
  PSPPageWatched = 2;
  PSPBootRAMBase = $1FC00000;
  PSPBootRAMSize = $1000;
  PSPMediaRAMSize = $200000;

type
  TPSPCodeWrite = procedure(Address, Size: Cardinal) of object;

  TPSPVRAMFault = procedure of object;

  TPSPMemory = class
  private
    FRAM: TBytes;
    FVRAM: TBytes;
    FScratch: TBytes;
    FBootRAM, FMediaRAM: TBytes;
    FSharedMemory, FMediaView: TPSPMemory;
    FPages: array[0..PSPPageCount - 1] of PByte;
    FCodePages: array[0..PSPPageCount - 1] of Byte;
    FOnCodeWrite: TPSPCodeWrite;
    FFaultAddress: Cardinal;
    FFaults: Integer;
    FHeld: array[0..PSPVRAMSize div PSPPageSize - 1] of Boolean;
    FHeldCount: Integer;
    FOnVRAMFault: TPSPVRAMFault;
    FOnWatchFault: TPSPVRAMFault;
    FWatchAddress, FWatchSize: Cardinal;
    FSyncAddress, FSyncSize: Cardinal;
    FVRAMShift: Integer;
    FWatched: TArray<Integer>;
    FWatchCount: Integer;
    function VRAMOffset(Address: Cardinal): Cardinal;
    function LinearPtr(Address, Size: Cardinal): PByte;
    procedure WatchRange(Address, Size: Cardinal);
    procedure WatchFault(Address, Size: Cardinal);
    function MirrorPtr(Address: Cardinal): PByte;
    function ReadCrossing(Address, Bytes: Cardinal): Cardinal;
    procedure WriteCrossing(Address, Value, Bytes: Cardinal);
    procedure MapRange(Physical, Size: Cardinal; Base: PByte);
    function Unmapped(Address: Cardinal; Write: Boolean): Cardinal;
    procedure CodeWrite(Address, Size: Cardinal);
    procedure NotifyCodeWrite(Address, Size: Cardinal);
    function Fault(Address: Cardinal): PByte;
    procedure FaultRange(Address, Size: Cardinal);
  public
    constructor Create(SharedMemory: TPSPMemory = nil);
    destructor Destroy; override;
    procedure Reset;
    procedure SetVRAMTranslation(Width: Cardinal);
    function Read8(Address: Cardinal): Cardinal; inline;
    function Read16(Address: Cardinal): Cardinal; inline;
    function Read32(Address: Cardinal): Cardinal; inline;
    procedure Write8(Address, Value: Cardinal); inline;
    procedure Write16(Address, Value: Cardinal); inline;
    procedure Write32(Address, Value: Cardinal); inline;
    function ReadFloat(Address: Cardinal): Single; inline;
    procedure WriteFloat(Address: Cardinal; Value: Single); inline;
    // Host pointer for Size bytes starting at Address, or nil when the range
    // leaves its region.
    function Ptr(Address: Cardinal; Size: Cardinal = 1): PByte;
    // As Ptr for reading only: watched pages need not be given back first.
    function ReadPtr(Address: Cardinal; Size: Cardinal = 1): PByte;
    // As Ptr, without bringing back held VRAM pages: for readers that only
    // look after the device gave them back (the GE's CPU rasterizer).
    function HostPtr(Address: Cardinal; Size: Cardinal = 1): PByte;
    function Valid(Address: Cardinal; Size: Cardinal = 1): Boolean;
    function PageBase(Address: Cardinal): PByte; inline;
    procedure ReadBytes(Address: Cardinal; var Buffer; Size: Cardinal);
    procedure WriteBytes(Address: Cardinal; const Buffer; Size: Cardinal);
    procedure Fill(Address: Cardinal; Value: Byte; Size: Cardinal);
    // Tells the CPU that a range was written behind its back (DMA, disc reads).
    procedure Touched(Address, Size: Cardinal);
    procedure Copy(Dest, Source, Size: Cardinal);
    function ReadString(Address: Cardinal; MaxLength: Integer = 1024): string;
    function ReadAnsi(Address: Cardinal; MaxLength: Integer = 1024): RawByteString;
    procedure WriteString(Address: Cardinal; const Value: RawByteString; Capacity: Integer);
    // Pages holding decoded code: stores into them call OnCodeWrite.
    procedure MarkCode(Address: Cardinal); inline;
    procedure ClearCodeMarks;
    function IsCode(Address: Cardinal): Boolean; inline;
    // VRAM pages a device (the GE's GPU renderer) has newer data for: any
    // access to a held page, in any mirror, first calls OnVRAMFault, which
    // must bring back the requested SyncAddress/SyncSize pages and release them.
    procedure HoldVRAM(Page: Integer);
    procedure ReleaseVRAM;
    procedure ReleaseVRAMPage(Page: Integer);
    function VRAMPageAt(Address: Cardinal): Integer;
    property SyncAddress: Cardinal read FSyncAddress;
    property SyncSize: Cardinal read FSyncSize;
    function VRAMHeld(Page: Integer): Boolean; inline;
    property HeldVRAMPages: Integer read FHeldCount;
    // Pages (of the whole map, by physical address) a device still reads:
    // any write to one, by the CPU, the HLE or DMA (stores, WriteN, Ptr),
    // first calls OnVRAMFault, which must finish reading and release them.
    procedure WatchPage(Page: Integer);
    procedure ReleaseWatches;
    property WatchedPages: Integer read FWatchCount;
    // The page table and the code marks themselves, for generated code that
    // reads them (PSP.CPU.JIT).
    function PageTable: PPointer; inline;
    function CodeMarks: PByte; inline;
    property OnCodeWrite: TPSPCodeWrite read FOnCodeWrite write FOnCodeWrite;
    property OnVRAMFault: TPSPVRAMFault read FOnVRAMFault write FOnVRAMFault;
    // When set, a write to a watched page calls it instead of OnVRAMFault: it
    // must finish reading the watched pages and release them (held pages may
    // stay held). WatchAddress and WatchSize are the write's.
    property OnWatchFault: TPSPVRAMFault read FOnWatchFault write FOnWatchFault;
    property WatchAddress: Cardinal read FWatchAddress;
    property WatchSize: Cardinal read FWatchSize;
    property RAM: TBytes read FRAM;
    property VRAM: TBytes read FVRAM;
    property Scratch: TBytes read FScratch;
    property BootRAM: TBytes read FBootRAM;
    property MediaRAM: TBytes read FMediaRAM;
    property FaultAddress: Cardinal read FFaultAddress;
    property Faults: Integer read FFaults;
    property VRAMShift: Integer read FVRAMShift;
  end;

// Depth's linear CPU view (mirror 3) to physical EDRAM bytes.
const
  PSPDepthColor16 = $20;
  PSPDepthShiftMask = $1F;

function PSPDepthOffset(i: Cardinal; Mode: Integer): Cardinal; inline;

implementation

function PSPDepthOffset(i: Cardinal; Mode: Integer): Cardinal;
begin
  var Shift := Mode and PSPDepthShiftMask;
  if Mode and PSPDepthColor16 <> 0 then
  begin
    if Shift = 0 then
      i := i xor $600
    else
      i := i xor ((Cardinal(1) shl (Shift + 3)) or $40);
    Exit(i and (PSPVRAMSize - 1));
  end;
  if Shift = 0 then
  begin
    if (i and $600 = 0) or (i and $600 = $600) then
      i := i xor $600;
  end
  else
  begin
    var Mask := (Cardinal(1) shl Shift) - $20;
    var Bits := ((i and (Mask shr 1) and not Cardinal($3F)) shl 1) or (((not i) and $20) shl 1) or
      ((i shr (Shift - 6)) and $20);
    i := ((i xor (Cardinal(1) shl (Shift + 3))) and not Mask) or Bits;
  end;
  Result := i and (PSPVRAMSize - 1);
end;

constructor TPSPMemory.Create(SharedMemory: TPSPMemory);
begin
  inherited Create;
  FSharedMemory := SharedMemory;
  if SharedMemory = nil then
  begin
    SetLength(FRAM, PSPRAMSize);
    SetLength(FVRAM, PSPVRAMSize);
    SetLength(FScratch, PSPScratchSize);
    SetLength(FBootRAM, PSPBootRAMSize);
  end
  else
  begin
    if SharedMemory.FMediaView <> nil then
      raise EInvalidOpException.Create('PSP: the Media Engine memory is already attached');
    FRAM := SharedMemory.FRAM;
    FVRAM := SharedMemory.FVRAM;
    FScratch := SharedMemory.FScratch;
    FBootRAM := SharedMemory.FBootRAM;
    SetLength(FMediaRAM, PSPMediaRAMSize);
    MapRange(0, PSPMediaRAMSize, @FMediaRAM[0]);
    SharedMemory.FMediaView := Self;
  end;
  MapRange(PSPRAMBase, PSPRAMSize, @FRAM[0]);
  MapRange(PSPBootRAMBase, PSPBootRAMSize, @FBootRAM[0]);
  // ME shares system RAM and boot SRAM, but its low 2 MiB belongs to ME only.
  MapRange(PSPVRAMBase, PSPVRAMSize, @FVRAM[0]);
  MapRange(PSPVRAMBase + 2 * PSPVRAMSize, PSPVRAMSize, @FVRAM[0]);
  SetVRAMTranslation($400);
  if SharedMemory = nil then
    MapRange(PSPScratchBase, PSPScratchSize, @FScratch[0]);
end;

destructor TPSPMemory.Destroy;
begin
  if (FSharedMemory <> nil) and (FSharedMemory.FMediaView = Self) then
    FSharedMemory.FMediaView := nil;
  inherited;
end;

procedure TPSPMemory.MapRange(Physical, Size: Cardinal; Base: PByte);
begin
  var Page := Physical shr PSPPageShift;
  for var i := 0 to Integer(Size shr PSPPageShift) - 1 do
    FPages[Page + Cardinal(i)] := Base + NativeUInt(i) * PSPPageSize;
end;

procedure TPSPMemory.Reset;
begin
  if FSharedMemory <> nil then
  begin
    FillChar(FMediaRAM[0], Length(FMediaRAM), 0);
    ClearCodeMarks;
    Exit;
  end;
  if (FHeldCount > 0) or (FWatchCount > 0) then
  begin
    // Reset replaces every bank, independent of the previous access range.
    FSyncAddress := 0;
    FSyncSize := 0;
    FOnVRAMFault();
  end;
  FillChar(FRAM[0], Length(FRAM), 0);
  FillChar(FVRAM[0], Length(FVRAM), 0);
  FillChar(FScratch[0], Length(FScratch), 0);
  FillChar(FBootRAM[0], Length(FBootRAM), 0);
  ClearCodeMarks;
  FFaults := 0;
  FFaultAddress := 0;
  SetVRAMTranslation($400);
end;

// Width is 0 (no depth permutation) or 512/1024/2048/4096 bytes.
procedure TPSPMemory.SetVRAMTranslation(Width: Cardinal);
begin
  var Shift := 0;
  while Width > 1 do
  begin
    Inc(Shift);
    Width := Width shr 1;
  end;
  if (Shift <> FVRAMShift) and (FHeldCount > 0) then
  begin
    FSyncAddress := PSPVRAMBase;
    FSyncSize := PSPVRAMSize * 4;
    FOnVRAMFault();
  end;
  FVRAMShift := Shift;
end;

// CPU view of mirrors 1 and 3, inverse of the bit permutations probed in
// gpu/ge/edramswizzle.cpp. The lowest five bits stay in place, so aligned
// halfword and word accesses are contiguous too.
function TPSPMemory.VRAMOffset(Address: Cardinal): Cardinal;
begin
  Result := Address and (PSPVRAMSize - 1);
  if (Address and $1FA00000) <> $04200000 then
    Exit;
  if (Address and $400000) <> 0 then
    Result := PSPDepthOffset(Result, FVRAMShift)
  else
    Result := PSPDepthOffset(Result, FVRAMShift or PSPDepthColor16);
end;

function TPSPMemory.MirrorPtr(Address: Cardinal): PByte;
begin
  Result := nil;
  if (Address and $1FA00000) <> $04200000 then
    Exit;
  var i := VRAMOffset(Address);
  if FHeld[i shr PSPPageShift] then
  begin
    FSyncAddress := Address;
    FSyncSize := 1;
    FOnVRAMFault();
  end;
  Result := @FVRAM[i];
end;

function TPSPMemory.Unmapped(Address: Cardinal; Write: Boolean): Cardinal;
begin
  Inc(FFaults);
  FFaultAddress := Address;
  Result := 0;
end;

procedure TPSPMemory.CodeWrite(Address, Size: Cardinal);
begin
  NotifyCodeWrite(Address, Size);
  if FMediaView <> nil then
    FMediaView.NotifyCodeWrite(Address, Size);
  if (FSharedMemory <> nil) and ((Address and $1FFFFFFF) >= PSPMediaRAMSize) then
    FSharedMemory.NotifyCodeWrite(Address, Size);
end;

procedure TPSPMemory.NotifyCodeWrite(Address, Size: Cardinal);
begin
  if not Assigned(FOnCodeWrite) then
    Exit;
  var Physical := Address and $1FFFFFFF;
  if (Physical < PSPVRAMBase) or (Physical >= PSPVRAMBase + 4 * PSPVRAMSize) then
  begin
    FOnCodeWrite(Physical, Size);
    Exit;
  end;
  // The same storage has two executable linear views. Odd views permute
  // 32-byte blocks, so notify each contiguous piece in physical order.
  while Size > 0 do
  begin
    var N := Size;
    if (Physical and $200000) = 0 then
    begin
      if N > PSPVRAMSize - (Physical and (PSPVRAMSize - 1)) then
        N := PSPVRAMSize - (Physical and (PSPVRAMSize - 1));
    end
    else if N > 32 - (Physical and 31) then
      N := 32 - (Physical and 31);
    var Offset := VRAMOffset(Physical);
    FOnCodeWrite(PSPVRAMBase + Offset, N);
    FOnCodeWrite(PSPVRAMBase + 2 * PSPVRAMSize + Offset, N);
    Inc(Physical, N);
    Dec(Size, N);
  end;
end;

function TPSPMemory.PageBase(Address: Cardinal): PByte;
begin
  if (FSharedMemory <> nil) and ((Address and $1FFFFFFF) >= PSPMediaRAMSize) then
    Exit(FSharedMemory.PageBase(Address));
  Result := FPages[(Address and $1FFFFFFF) shr PSPPageShift];
  if Result = nil then
    Result := Fault(Address);
end;

// Synchronize the mapped physical page, then return a linear page base.
// Nonlinear views stay nil and scalar accesses resolve them through MirrorPtr.
function TPSPMemory.Fault(Address: Cardinal): PByte;
begin
  var Physical := Address and $1FFFFFFF;
  if (FHeldCount = 0) or (Physical < PSPVRAMBase) or (Physical >= PSPVRAMBase + 4 * PSPVRAMSize) or
    not FHeld[VRAMOffset(Physical) shr PSPPageShift] then
    Exit(nil);
  FSyncAddress := Address;
  FSyncSize := 1;
  FOnVRAMFault();
  Result := FPages[Physical shr PSPPageShift];
end;

procedure TPSPMemory.FaultRange(Address, Size: Cardinal);
begin
  var Lo := Int64(Address and $1FFFFFFF);
  var Hi := Lo + Size;
  if Size = 0 then
    Hi := Lo + 1;
  if Lo < PSPVRAMBase then
    Lo := PSPVRAMBase;
  if Hi > PSPVRAMBase + 4 * PSPVRAMSize then
    Hi := PSPVRAMBase + 4 * PSPVRAMSize;
  // The supported permutations keep each guest 4 KB page in one physical
  // page, but the bank XOR can change which page that is.
  var Page := Lo shr PSPPageShift;
  while Page < (Hi + PSPPageMask) shr PSPPageShift do
  begin
    if FHeld[VRAMOffset(Cardinal(Page shl PSPPageShift)) shr PSPPageShift] then
    begin
      FSyncAddress := Address;
      FSyncSize := Size;
      if FSyncSize = 0 then
        FSyncSize := 1;
      FOnVRAMFault();
      Exit;
    end;
    Inc(Page);
  end;
end;

procedure TPSPMemory.HoldVRAM(Page: Integer);
begin
  if FHeld[Page] then
    Exit;
  FHeld[Page] := True;
  Inc(FHeldCount);
  for var M := 0 to 1 do
    FPages[(PSPVRAMBase + Cardinal(M) * 2 * PSPVRAMSize) shr PSPPageShift + Cardinal(Page)] := nil;
end;

procedure TPSPMemory.ReleaseVRAMPage(Page: Integer);
begin
  if not FHeld[Page] then
    Exit;
  FHeld[Page] := False;
  Dec(FHeldCount);
  // Odd views remain nonlinear and continue through MirrorPtr.
  for var M := 0 to 1 do
    FPages[(PSPVRAMBase + Cardinal(M) * 2 * PSPVRAMSize) shr PSPPageShift + Cardinal(Page)] :=
      @FVRAM[Page * PSPPageSize];
end;

procedure TPSPMemory.ReleaseVRAM;
begin
  if FHeldCount = 0 then
    Exit;
  for var Page := 0 to High(FHeld) do
    ReleaseVRAMPage(Page);
end;

function TPSPMemory.VRAMPageAt(Address: Cardinal): Integer;
begin
  var A := Address and $1FFFFFFF;
  if (A < PSPVRAMBase) or (A >= PSPVRAMBase + 4 * PSPVRAMSize) then
    Exit(-1);
  Result := Integer(VRAMOffset(A) shr PSPPageShift);
end;

function TPSPMemory.VRAMHeld(Page: Integer): Boolean;
begin
  Result := FHeld[Page];
end;

function TPSPMemory.Read8(Address: Cardinal): Cardinal;
begin
  if (FSharedMemory <> nil) and ((Address and $1FFFFFFF) >= PSPMediaRAMSize) then
    Exit(FSharedMemory.Read8(Address));
  var P := FPages[(Address and $1FFFFFFF) shr PSPPageShift];
  if P = nil then
  begin
    P := MirrorPtr(Address);
    if P <> nil then
      Exit(PByte(P)^);
    P := Fault(Address);
  end;
  if P <> nil then
    Result := P[Address and PSPPageMask]
  else
    Result := Unmapped(Address, False);
end;

// Accesses crossing mapped pages or nonlinear VRAM blocks use the byte
// path. Keep the common, contiguous access in the calling fast routine.
function TPSPMemory.ReadCrossing(Address, Bytes: Cardinal): Cardinal;
begin
  Result := 0;
  for var i := 0 to Bytes - 1 do
    Result := Result or (Read8(Address + i) shl (i * 8));
end;

procedure TPSPMemory.WriteCrossing(Address, Value, Bytes: Cardinal);
begin
  // Synchronize the whole store before changing its first byte: a watch or
  // held page may be reached only by a later byte of an unaligned access.
  if FWatchCount > 0 then
    WatchRange(Address, Bytes);
  if FHeldCount > 0 then
    FaultRange(Address, Bytes);
  for var i := 0 to Bytes - 1 do
    Write8(Address + i, Value shr (i * 8));
end;

function TPSPMemory.Read16(Address: Cardinal): Cardinal;
begin
  if (FSharedMemory <> nil) and ((Address and $1FFFFFFF) >= PSPMediaRAMSize) then
    Exit(FSharedMemory.Read16(Address));
  var P := FPages[(Address and $1FFFFFFF) shr PSPPageShift];
  if P = nil then
  begin
    P := MirrorPtr(Address);
    if P <> nil then
    begin
      if (Address and 31) > 32 - 2 then
        Exit(ReadCrossing(Address, 2));
      Exit(PWord(P)^);
    end;
    P := Fault(Address);
  end;
  if P <> nil then
  begin
    if (Address and PSPPageMask) > PSPPageSize - 2 then
      Exit(ReadCrossing(Address, 2));
    Result := PWord(P + (Address and PSPPageMask))^;
  end
  else
    Result := Unmapped(Address, False);
end;

function TPSPMemory.Read32(Address: Cardinal): Cardinal;
begin
  if (FSharedMemory <> nil) and ((Address and $1FFFFFFF) >= PSPMediaRAMSize) then
    Exit(FSharedMemory.Read32(Address));
  var P := FPages[(Address and $1FFFFFFF) shr PSPPageShift];
  if P = nil then
  begin
    P := MirrorPtr(Address);
    if P <> nil then
    begin
      if (Address and 31) > 32 - 4 then
        Exit(ReadCrossing(Address, 4));
      Exit(PCardinal(P)^);
    end;
    P := Fault(Address);
  end;
  if P <> nil then
  begin
    if (Address and PSPPageMask) > PSPPageSize - 4 then
      Exit(ReadCrossing(Address, 4));
    Result := PCardinal(P + (Address and PSPPageMask))^;
  end
  else
    Result := Unmapped(Address, False);
end;

procedure TPSPMemory.Write8(Address, Value: Cardinal);
begin
  if (FSharedMemory <> nil) and ((Address and $1FFFFFFF) >= PSPMediaRAMSize) then
  begin
    FSharedMemory.Write8(Address, Value);
    Exit;
  end;
  var Page := (Address and $1FFFFFFF) shr PSPPageShift;
  if (FCodePages[Page] and PSPPageWatched) <> 0 then
    WatchFault(Address, 1);
  var P := FPages[Page];
  if P = nil then
  begin
    P := MirrorPtr(Address);
    if P <> nil then
    begin
      PByte(P)^ := Byte(Value);
      if (FCodePages[Page] and PSPPageCode) <> 0 then
        CodeWrite(Address, 1);
      Exit;
    end;
    P := Fault(Address);
  end;
  if P <> nil then
  begin
    P[Address and PSPPageMask] := Byte(Value);
    if (FCodePages[Page] and PSPPageCode) <> 0 then
      CodeWrite(Address, 1);
  end
  else
    Unmapped(Address, True);
end;

procedure TPSPMemory.Write16(Address, Value: Cardinal);
begin
  if (FSharedMemory <> nil) and ((Address and $1FFFFFFF) >= PSPMediaRAMSize) then
  begin
    FSharedMemory.Write16(Address, Value);
    Exit;
  end;
  var Page := (Address and $1FFFFFFF) shr PSPPageShift;
  if (FCodePages[Page] and PSPPageWatched) <> 0 then
    WatchFault(Address, 2);
  var P := FPages[Page];
  if P = nil then
  begin
    P := MirrorPtr(Address);
    if P <> nil then
    begin
      if (Address and 31) > 32 - 2 then
      begin
        WriteCrossing(Address, Value, 2);
        Exit;
      end;
      PWord(P)^ := Word(Value);
      if (FCodePages[Page] and PSPPageCode) <> 0 then
        CodeWrite(Address, 2);
      Exit;
    end;
    P := Fault(Address);
  end;
  if P <> nil then
  begin
    if (Address and PSPPageMask) > PSPPageSize - 2 then
    begin
      WriteCrossing(Address, Value, 2);
      Exit;
    end;
    PWord(P + (Address and PSPPageMask))^ := Word(Value);
    if (FCodePages[Page] and PSPPageCode) <> 0 then
      CodeWrite(Address, 2);
  end
  else
    Unmapped(Address, True);
end;

procedure TPSPMemory.Write32(Address, Value: Cardinal);
begin
  if (FSharedMemory <> nil) and ((Address and $1FFFFFFF) >= PSPMediaRAMSize) then
  begin
    FSharedMemory.Write32(Address, Value);
    Exit;
  end;
  var Page := (Address and $1FFFFFFF) shr PSPPageShift;
  if (FCodePages[Page] and PSPPageWatched) <> 0 then
    WatchFault(Address, 4);
  var P := FPages[Page];
  if P = nil then
  begin
    P := MirrorPtr(Address);
    if P <> nil then
    begin
      if (Address and 31) > 32 - 4 then
      begin
        WriteCrossing(Address, Value, 4);
        Exit;
      end;
      PCardinal(P)^ := Value;
      if (FCodePages[Page] and PSPPageCode) <> 0 then
        CodeWrite(Address, 4);
      Exit;
    end;
    P := Fault(Address);
  end;
  if P <> nil then
  begin
    if (Address and PSPPageMask) > PSPPageSize - 4 then
    begin
      WriteCrossing(Address, Value, 4);
      Exit;
    end;
    PCardinal(P + (Address and PSPPageMask))^ := Value;
    if (FCodePages[Page] and PSPPageCode) <> 0 then
      CodeWrite(Address, 4);
  end
  else
    Unmapped(Address, True);
end;

function TPSPMemory.ReadFloat(Address: Cardinal): Single;
begin
  var V := Read32(Address);
  Result := PSingle(@V)^;
end;

procedure TPSPMemory.WriteFloat(Address: Cardinal; Value: Single);
begin
  Write32(Address, PCardinal(@Value)^);
end;

procedure TPSPMemory.WatchRange(Address, Size: Cardinal);
begin
  if Size = 0 then
    Size := 1;
  var First := (Address and $1FFFFFFF) shr PSPPageShift;
  var Last := (UInt64(Address and $1FFFFFFF) + Size - 1) shr PSPPageShift;
  if Last >= PSPPageCount then
    Last := PSPPageCount - 1;
  for var Page := First to Cardinal(Last) do
    if (FCodePages[Page] and PSPPageWatched) <> 0 then
    begin
      WatchFault(Address, Size);
      Exit;
    end;
end;

procedure TPSPMemory.WatchFault(Address, Size: Cardinal);
begin
  FWatchAddress := Address;
  FWatchSize := Size;
  FSyncAddress := Address;
  FSyncSize := Size;
  if FSyncSize = 0 then
    FSyncSize := 1;
  if Assigned(FOnWatchFault) then
    FOnWatchFault()
  else
    FOnVRAMFault();
end;

procedure TPSPMemory.WatchPage(Page: Integer);
begin
  if (FCodePages[Page] and PSPPageWatched) <> 0 then
    Exit;
  FCodePages[Page] := FCodePages[Page] or PSPPageWatched;
  if FWatchCount = Length(FWatched) then
    SetLength(FWatched, FWatchCount * 2 + 64);
  FWatched[FWatchCount] := Page;
  Inc(FWatchCount);
end;

procedure TPSPMemory.ReleaseWatches;
begin
  for var i := 0 to FWatchCount - 1 do
    FCodePages[FWatched[i]] := FCodePages[FWatched[i]] and not PSPPageWatched;
  FWatchCount := 0;
end;

function TPSPMemory.Ptr(Address: Cardinal; Size: Cardinal): PByte;
begin
  if (FSharedMemory <> nil) and ((Address and $1FFFFFFF) >= PSPMediaRAMSize) then
    Exit(FSharedMemory.Ptr(Address, Size));
  if FWatchCount > 0 then
    WatchRange(Address, Size);
  Result := ReadPtr(Address, Size);
end;

function TPSPMemory.ReadPtr(Address: Cardinal; Size: Cardinal): PByte;
begin
  if (FSharedMemory <> nil) and ((Address and $1FFFFFFF) >= PSPMediaRAMSize) then
    Exit(FSharedMemory.ReadPtr(Address, Size));
  if FHeldCount > 0 then
    FaultRange(Address, Size);
  Result := LinearPtr(Address, Size);
end;

function TPSPMemory.LinearPtr(Address: Cardinal; Size: Cardinal): PByte;
begin
  var Physical := Address and $1FFFFFFF;
  if Size = 0 then
    Size := 1;
  var Last := Physical + Size - 1;
  if (Last < Physical) or (Last > $1FFFFFFF) then
    Exit(nil);
  var P := FPages[Physical shr PSPPageShift];
  if P = nil then
    Exit(nil);
  // Regions are contiguous in host memory; verify the last page belongs to the
  // same buffer at the expected distance.
  var Q := FPages[Last shr PSPPageShift];
  if (Q = nil) or (NativeUInt(Q) - NativeUInt(P) <> NativeUInt((Last shr PSPPageShift) - (Physical shr PSPPageShift)) *
    PSPPageSize) then
    Exit(nil);
  Result := P + (Physical and PSPPageMask);
end;

function TPSPMemory.HostPtr(Address: Cardinal; Size: Cardinal): PByte;
begin
  if (FSharedMemory <> nil) and ((Address and $1FFFFFFF) >= PSPMediaRAMSize) then
    Exit(FSharedMemory.HostPtr(Address, Size));
  var Physical := Address and $1FFFFFFF;
  if (Physical >= PSPVRAMBase) and (Physical < PSPVRAMBase + 4 * PSPVRAMSize) then
  begin
    if (Physical and $200000) <> 0 then
      Exit(nil);
    if Size = 0 then
      Size := 1;
    var Offset := (Physical - PSPVRAMBase) and (PSPVRAMSize - 1);
    if UInt64(Offset) + Size > PSPVRAMSize then
      Exit(nil);
    Exit(@FVRAM[Offset]);
  end;
  Result := LinearPtr(Address, Size);
end;

function TPSPMemory.Valid(Address, Size: Cardinal): Boolean;
begin
  var P := Address and $1FFFFFFF;
  if (P >= PSPVRAMBase) and (P < PSPVRAMBase + 4 * PSPVRAMSize) then
    Exit(UInt64(P) + Size <= PSPVRAMBase + 4 * PSPVRAMSize);
  Result := LinearPtr(Address, Size) <> nil;
end;

procedure TPSPMemory.ReadBytes(Address: Cardinal; var Buffer; Size: Cardinal);
begin
  if Size = 0 then
    Exit;
  var P := ReadPtr(Address, Size);
  if P <> nil then
    Move(P^, Buffer, Size)
  else
    for var i := 0 to Size - 1 do
      PByte(@Buffer)[i] := Read8(Address + i);
end;

procedure TPSPMemory.WriteBytes(Address: Cardinal; const Buffer; Size: Cardinal);
begin
  if Size = 0 then
    Exit;
  var P := Ptr(Address, Size);
  if P <> nil then
  begin
    Move(Buffer, P^, Size);
    var First := (Address and $1FFFFFFF) shr PSPPageShift;
    var Last := ((Address and $1FFFFFFF) + Size - 1) shr PSPPageShift;
    for var Page := First to Last do
      if (FCodePages[Page] and PSPPageCode) <> 0 then
      begin
        CodeWrite(Address, Size);
        Break;
      end;
  end
  else
    for var i := 0 to Size - 1 do
      Write8(Address + i, PByte(@Buffer)[i]);
end;

procedure TPSPMemory.Fill(Address: Cardinal; Value: Byte; Size: Cardinal);
begin
  if Size = 0 then
    Exit;
  var P := Ptr(Address, Size);
  if P <> nil then
  begin
    FillChar(P^, Size, Value);
    var First := (Address and $1FFFFFFF) shr PSPPageShift;
    var Last := ((Address and $1FFFFFFF) + Size - 1) shr PSPPageShift;
    for var Page := First to Last do
      if (FCodePages[Page] and PSPPageCode) <> 0 then
      begin
        CodeWrite(Address, Size);
        Break;
      end;
  end
  else
    for var i := 0 to Size - 1 do
      Write8(Address + i, Value);
end;

procedure TPSPMemory.Touched(Address, Size: Cardinal);
begin
  if Size = 0 then
    Exit;
  var First := (Address and $1FFFFFFF) shr PSPPageShift;
  var Last := ((Address and $1FFFFFFF) + Size - 1) shr PSPPageShift;
  if Last >= PSPPageCount then
    Last := PSPPageCount - 1;
  for var Page := First to Last do
    if (FCodePages[Page] and PSPPageCode) <> 0 then
    begin
      CodeWrite(Address, Size);
      Break;
    end;
end;

procedure TPSPMemory.Copy(Dest, Source, Size: Cardinal);
begin
  if Size = 0 then
    Exit;
  var D := Ptr(Dest, Size);
  var S := ReadPtr(Source, Size);
  if (S <> nil) and (D <> nil) then
  begin
    Move(S^, D^, Size);
    var First := (Dest and $1FFFFFFF) shr PSPPageShift;
    var Last := ((Dest and $1FFFFFFF) + Size - 1) shr PSPPageShift;
    for var Page := First to Last do
      if (FCodePages[Page] and PSPPageCode) <> 0 then
      begin
        CodeWrite(Dest, Size);
        Break;
      end;
  end
  else
    for var i := 0 to Size - 1 do
      Write8(Dest + i, Read8(Source + i));
end;

function TPSPMemory.ReadAnsi(Address: Cardinal; MaxLength: Integer): RawByteString;
begin
  Result := '';
  if (Address = 0) or (MaxLength <= 0) then
    Exit;
  // Most names and paths fit in one linear page. Scan its bytes once,
  // retaining the scalar path for strings crossing pages/nonlinear views.
  var Span := Integer(PSPPageSize - (Address and PSPPageMask));
  if Span > MaxLength then
    Span := MaxLength;
  var P := ReadPtr(Address, Span);
  if P <> nil then
  begin
    var Count := 0;
    while (Count < Span) and (P[Count] <> 0) do
      Inc(Count);
    if (Count < Span) or (Span = MaxLength) then
    begin
      SetString(Result, PAnsiChar(P), Count);
      Exit;
    end;
  end;
  var N := 0;
  while (N < MaxLength) and (Read8(Address + Cardinal(N)) <> 0) do
    Inc(N);
  SetLength(Result, N);
  if N > 0 then
    ReadBytes(Address, Result[1], N);
end;

function TPSPMemory.ReadString(Address: Cardinal; MaxLength: Integer): string;
begin
  Result := string(ReadAnsi(Address, MaxLength));
end;

procedure TPSPMemory.WriteString(Address: Cardinal; const Value: RawByteString; Capacity: Integer);
begin
  if (Address = 0) or (Capacity <= 0) then
    Exit;
  var N := Length(Value);
  if N > Capacity - 1 then
    N := Capacity - 1;
  if N > 0 then
    WriteBytes(Address, Value[1], N);
  Write8(Address + Cardinal(N), 0);
end;

procedure TPSPMemory.MarkCode(Address: Cardinal);
begin
  var Page := (Address and $1FFFFFFF) shr PSPPageShift;
  FCodePages[Page] := FCodePages[Page] or PSPPageCode;
  if FMediaView <> nil then
    FMediaView.FCodePages[Page] := FMediaView.FCodePages[Page] or PSPPageCode;
  if (FSharedMemory <> nil) and ((Address and $1FFFFFFF) >= PSPMediaRAMSize) then
    FSharedMemory.FCodePages[Page] := FSharedMemory.FCodePages[Page] or PSPPageCode;
  var Physical := Address and $1FFFFFFF;
  if (Physical >= PSPVRAMBase) and (Physical < PSPVRAMBase + 4 * PSPVRAMSize) then
  begin
    var Offset := VRAMOffset(Physical);
    for var M := 0 to 1 do
    begin
      var Linear := (PSPVRAMBase + Cardinal(M) * 2 * PSPVRAMSize + Offset) shr PSPPageShift;
      FCodePages[Linear] := FCodePages[Linear] or PSPPageCode;
      var Odd := (PSPVRAMBase + Cardinal(M * 2 + 1) * PSPVRAMSize + (Offset and not Cardinal($FFFF))) shr PSPPageShift;
      for var i := 0 to 15 do
        FCodePages[Odd + Cardinal(i)] := FCodePages[Odd + Cardinal(i)] or PSPPageCode;
    end;
  end;
end;

procedure TPSPMemory.ClearCodeMarks;
begin
  var Peer := FMediaView;
  if FSharedMemory <> nil then
    Peer := FSharedMemory;
  if (Peer = nil) and (FWatchCount = 0) then
  begin
    FillChar(FCodePages, SizeOf(FCodePages), 0);
    Exit;
  end;
  for var Page := 0 to High(FCodePages) do
  begin
    FCodePages[Page] := FCodePages[Page] and not PSPPageCode;
    if Peer <> nil then
      FCodePages[Page] := FCodePages[Page] or (Peer.FCodePages[Page] and PSPPageCode);
  end;
end;

function TPSPMemory.IsCode(Address: Cardinal): Boolean;
begin
  Result := (FCodePages[(Address and $1FFFFFFF) shr PSPPageShift] and PSPPageCode) <> 0;
end;

function TPSPMemory.PageTable: PPointer;
begin
  Result := @FPages[0];
end;

function TPSPMemory.CodeMarks: PByte;
begin
  Result := @FCodePages[0];
end;

end.

