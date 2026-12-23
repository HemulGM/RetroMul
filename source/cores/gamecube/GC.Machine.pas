unit GC.Machine;

interface

{$I ..\..\Core.Definitions.Inc}

uses
  System.Classes, System.SysUtils, System.UITypes, GC.Disc, GC.Gekko,
  GC.Gekko.Bus, GC.Video, GC.Interfaces, GC.Audio, GC.EXI, GC.Graphics,
  Core.Snapshots, Core.Storage.Types, GC.GX.Backend, GC.Memory.Types, GC.DVD,
  GC.Timing;

const
  GC_MEM1_SIZE = 24 * 1024 * 1024;

type
  EGameCubeHardware = class(Exception);

  TGameCubeMachine = class(TGekkoBus)
  private
    FTiming: TGameCubeTiming;
    FTimingReady: Boolean;
    FVideoClock: UInt64;
    FGXInterrupts, FPendingPixelFlags: Cardinal;
    FPixelEventLock: TObject;
    FTimingActive, FDispatchingTiming: Boolean;
    FDisc: TGameCubeDisc;
    FCPU: TGekko;
    FMemory: TGameCubeRAM;
    FIPL: TBytes;
    FRAMBase: PByte;
    {$IFDEF VULKAN_PRESENT}
    FPendingMemoryCopy: TGameCubeRAMRange;
    FRAMVersions: TGameCubeRAMVersions;
    {$ENDIF}
    FLockedCache: TGekkoLockedCache;
    FVideo: TGameCubeVideo;
    FDrive: TGameCubeDiscInterface;
    FSerial: TGameCubeSerialInterface;
    FDSP: TGameCubeDSP;
    FEXI: TGameCubeEXI;
    FGX: TGameCubeGX;
    FBootEntry, FPIMask, FPICause, FPIReset: Cardinal;
    FVideoMode: TGameCubeVideoMode;
    FMIRanges: array[0..7] of Word;
    FMIPageAccess: array[0..(GC_MEM1_SIZE shr GameCubeMIPageShift) - 1] of Byte;
    FMIProtection, FMIMask, FMICause: Word;
    FMIAddress: Cardinal;
    procedure AccessRAM(Address, Count: Cardinal); inline;
    {$IFDEF VULKAN_PRESENT}
    procedure ReadAudioRAM(Address, Count: Cardinal);
    {$ENDIF}
    procedure AccessExternalRAM(Address, Count: Cardinal);
    function IsLockedCache(Address, Count: Cardinal): Boolean;
    procedure CheckRAMProtection(Offset, Count: Cardinal; Writing: Boolean);
    function MIRegionAccess(Region: Integer; out StartPage, EndPage: Cardinal): Byte;
    procedure UpdateMIPageAccess;
    function ReadMI(Offset: Cardinal): Word;
    procedure WriteMI(Offset: Cardinal; Value: Word);
    class function MMIOAddress(Address: Cardinal): Cardinal; static;
    function ProcessorInterrupts: Cardinal;
    class function RamOffset(Address, Count: Cardinal): Cardinal; static;
    class function FindRamOffset(Address, Count: Cardinal; out Offset: Cardinal): Boolean; static; inline;
    function CPURamOffset(Address, Count: Cardinal; Writing: Boolean): Cardinal; inline;
    procedure WriteCrossPage(Address, Value, Count: Cardinal);
    procedure CopyFromDisc(Address, Count: Cardinal; DiscOffset: Int64);
    function CallApploader(Address: Cardinal; const Args: array of Cardinal; const CheckCancelled: TProc): Cardinal;
    procedure InitializeLowMemory;
    function IsPAL: Boolean;
    function MappedIPLOffset(Address: Cardinal; out Offset: Cardinal): Boolean; inline;
    procedure Schedule(Event: TGameCubeEventType; Deadline: UInt64; UserData: UInt64 = 0);
    procedure ScheduleSerial;
    procedure ScheduleEXI(Clock: UInt64);
    procedure StartTiming;
    procedure DispatchTiming(Clock: UInt64);
    procedure SynchronizeMMIOTiming(Address: Cardinal);
    procedure OnGX(Deadline, CyclesLate, UserData: UInt64);
    procedure PostPixelEvent(Clock, CyclesIntoFuture: UInt64; Flags: Cardinal);
    procedure OnPixelEvent(Deadline, CyclesLate, UserData: UInt64);
    procedure OnDisc(Deadline, CyclesLate, UserData: UInt64);
    procedure OnDSP(Deadline, CyclesLate, UserData: UInt64);
    procedure OnEXI(Deadline, CyclesLate, UserData: UInt64);
    procedure OnVideo(Deadline, CyclesLate, UserData: UInt64);
    procedure OnSerial(Deadline, CyclesLate, UserData: UInt64);
    procedure OnSerialTransfer(Deadline, CyclesLate, UserData: UInt64);
    procedure OnEXIChannel(Deadline, CyclesLate, UserData: UInt64);
    procedure AdvanceVideo(Clock: UInt64);
    procedure AdvanceDisc(Clock: UInt64);
    procedure SampleInterrupts;
    procedure ScheduleGX;
    procedure GatherBurstPublished(Clock: UInt64);
    {$IFDEF VULKAN_PRESENT}
    function TryTimedGather(Clock: UInt64): Boolean;
    {$ENDIF}
    procedure WriteGather(Value: Cardinal; Size: Integer);
    function RunTimed(MaxInstructions: Integer; Deadline: UInt64; StopAtVideoField: Boolean): Integer;
  public
    procedure SerializeState(State: TStateArchive);
    constructor Create(Image: TStream; VulkanTextures: Boolean = False; NativeCPU: Boolean = False; const ShaderStorage: IStorage = nil; CachedCPU: Boolean = False);
    destructor Destroy; override;
    {$IFDEF VULKAN_PRESENT}
    procedure ConfigureDisplay(const Display: IGXDisplayDevice; Restoring: Boolean = False);
    {$ENDIF}
    function BuildDisplayFrame(const Layout: TGameCubeScanout; Direct: Boolean): TGXScanoutFrame;
    function VulkanTextureDecodes: UInt64;
    function VulkanPointDraws: UInt64;
    function VulkanEFBTextureHits: UInt64;
    function VulkanGeometryDraws: UInt64;
    function VulkanHardwareDraws: UInt64;
    function VulkanVertexDraws: UInt64;
    function VulkanXFDraws: UInt64;
    procedure InstallIPL(const ROM: TBytes);
    procedure ChangeDisc(Media: TGameCubeDisc);
    procedure Boot(const CheckCancelled: TProc = nil);
    procedure Run(Instructions: Integer);
    function RunToVideoField(MaxInstructions: Integer): Integer;
    function RunCyclesToVideoField(MaxCycles: Integer): UInt64;
    procedure UpdatePad(Port: Integer; const State: TGameCubePadState; Device: TGameCubeControllerKind = TGameCubeControllerKind.Pad);
    procedure UpdateKeyboard(Port: Integer; const Keys: TGameCubeKeyboardKeys);
    procedure ConnectJoyBus(Port: Integer; const Device: IGameCubeJoyBusDevice);
    procedure ResetMotorSample;
    function TakeMotorSample: TGameCubeMotorSample;
    function Scanout(out Width, Height: Integer; out Pixels: TArray<TAlphaColor>): Boolean;
    function ReadAchievementMemory(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal;
    function Read8(Address: Cardinal): Byte; override;
    function Read16(Address: Cardinal): Word; override;
    function Read32(Address: Cardinal): Cardinal; override;
    procedure Write8(Address: Cardinal; Value: Byte); override;
    procedure Write16(Address: Cardinal; Value: Word); override;
    procedure Write32(Address, Value: Cardinal); override;
    procedure ResetWriteGatherPipe; override;
    function NativeGatherPipe(out Buffer: PByte; out Count: PInteger; out Capacity: Cardinal): Boolean; override;
    procedure CommitNativeGatherPipe; override;
    function IsStableRAMWord(Address: Cardinal): Boolean; override;
    function GetNativeRAM(out Size: Cardinal): PByte; override;
    function GetExecutionRAM(out Size: Cardinal; out Direct: Boolean): PByte; override;
    procedure ReadCacheLine(Address: Cardinal; out Data: TGekkoBusCacheLine); override;
    procedure WriteCacheLine(Address: Cardinal; const Data: TGekkoBusCacheLine); override;
    procedure TransferLockedCache(MemoryAddress, CacheAddress, Count: Cardinal; Load: Boolean); override;
    property EXI: TGameCubeEXI read FEXI;
    property DSP: TGameCubeDSP read FDSP;
    property CPU: TGekko read FCPU;
    property Disc: TGameCubeDisc read FDisc;
    property Drive: TGameCubeDiscInterface read FDrive;
    property BootEntry: Cardinal read FBootEntry;
    property Video: TGameCubeVideo read FVideo;
    property VideoMode: TGameCubeVideoMode read FVideoMode write FVideoMode;
  end;

implementation

uses
  System.Math, GC.Gekko.MMU;

const
  LockedCacheBase = $E0000000;
  CachedRam = $80000000;
  EFBPhysicalBase = $08000000;
  EFBUncachedBase = $C8000000;
  EFBAddressMask = $FF800003;
  CPBase = $CC000000;
  PEBase = $CC001000;
  GXFifo = $CC008000;
  VideoBase = $CC002000;
  PIBase = $CC003000;
  MIBase = $CC004000;
  DSPBase = $CC005000;
  DiscBase = $CC006000;
  SerialBase = $CC006400;
  EXIBase = $CC006800;
  AIBase = $CC006C00;
  PICauseEXI = $10;
  PICauseAI = $20;
  PICauseDSP = $40;
  PICauseMI = $80;
  PICauseVI = $100;
  PICauseDI = $04;
  PICauseSI = $08;
  PICauseResetSwitch = $10000;
  AppFunctions = $80003100;
  AppReport = $81300000;
  AppTransfer = $81300004;
  AppStack = $81566550;
  AppReturn = $FFFFFFFC;
  // These numeric event IDs are persisted in GameCube snapshots.
  EventGX = TGameCubeEventType(0);
  EventDisc = TGameCubeEventType(1);
  EventDSP = TGameCubeEventType(2);
  EventEXI = TGameCubeEventType(3);
  EventVideo = TGameCubeEventType(4);
  EventSerial = TGameCubeEventType(5);
  EventSerialTransfer = TGameCubeEventType(6);
  EventEXIChannel = TGameCubeEventType(7);
  EventPixelEngine = TGameCubeEventType(8);
  AppInstructionLimit = 2000000;
  AppTransferLimit = 256;

constructor TGameCubeMachine.Create(Image: TStream; VulkanTextures, NativeCPU: Boolean; const ShaderStorage: IStorage; CachedCPU: Boolean);
begin
  inherited Create;
  FPixelEventLock := TObject.Create;
  FTiming := TGameCubeTiming.Create;
  FTiming.RegisterEvent(EventGX, OnGX);
  FTiming.RegisterEvent(EventDisc, OnDisc);
  FTiming.RegisterEvent(EventDSP, OnDSP);
  FTiming.RegisterEvent(EventEXI, OnEXI);
  FTiming.RegisterEvent(EventVideo, OnVideo);
  FTiming.RegisterEvent(EventSerial, OnSerial);
  FTiming.RegisterEvent(EventSerialTransfer, OnSerialTransfer);
  FTiming.RegisterEvent(EventEXIChannel, OnEXIChannel);
  FTiming.RegisterEvent(EventPixelEngine, OnPixelEvent);
  FDisc := TGameCubeDisc.Create(Image);
  FCPU := TGekko.Create(Self, NativeCPU and GameCubeNativeCPUSupported, CachedCPU);
  FVideo := TGameCubeVideo.Create;
  FSerial := TGameCubeSerialInterface.Create;
  FMemory := TGameCubeRAM.Allocate(GC_MEM1_SIZE, NativeCPU and GameCubeNativeCPUSupported);
  FRAMBase := FMemory.Data;
  {$IFDEF VULKAN_PRESENT}
  if VulkanTextures then
    SetLength(FRAMVersions.Pages, GC_MEM1_SIZE shr GameCubeRAMPageShift);
  {$ENDIF}
  FDrive := TGameCubeDiscInterface.Create(FDisc, FMemory, AccessExternalRAM);
  FDSP := TGameCubeDSP.Create(FMemory, AccessExternalRAM);
  FDSP.DiscAudio := FDrive.ReadAudio;
  FEXI := TGameCubeEXI.Create(FMemory, AccessExternalRAM);
  var ShaderTitle := '';
  if VulkanTextures and (ShaderStorage <> nil) then
    ShaderTitle := Format('%s:%d:%d', [FDisc.GameId, FDisc.DiscNumber, FDisc.Revision]);
  FGX := TGameCubeGX.Create(FMemory, VulkanTextures, ShaderStorage, ShaderTitle);
  if NativeCPU and GameCubeNativeCPUSupported then
  begin
    UpdateMIPageAccess;
    FCPU.SetNativeRAMAccess(@FMIPageAccess[0]);
    FCPU.SetNativeLockedCache(@FLockedCache);
    FCPU.SetNativeRAMSection(FMemory.Section);
  end;
  {$IFDEF VULKAN_PRESENT}
  if VulkanTextures then
  begin
    FCPU.SetNativeRAMBarrier(@FPendingMemoryCopy, FGX.PendingCopyTouches);
    FCPU.SetNativeRAMVersions(@FRAMVersions.Pages[0], True);
    if FGX.ParallelFifo then
    begin
      FCPU.SetBufferedRAM(FGX.BufferedLine, FGX.BufferWrite, TryTimedGather);
      FDSP.BeforeAudioRead := ReadAudioRAM;
    end;
    FGX.ConfigureDisplay(nil, @FPendingMemoryCopy, @FRAMVersions);
  end;
  {$ENDIF}
end;

{$IFDEF VULKAN_PRESENT}
procedure TGameCubeMachine.ConfigureDisplay(const Display: IGXDisplayDevice; Restoring: Boolean);
begin
  if FRAMVersions.Pages <> nil then
    FGX.ConfigureDisplay(Display, @FPendingMemoryCopy, @FRAMVersions)
  else
    FGX.ConfigureDisplay(Display, @FPendingMemoryCopy);
  if Restoring and (Display <> nil) then
    FGX.PrepareShaders;
end;
{$ENDIF}

function TGameCubeMachine.BuildDisplayFrame(const Layout: TGameCubeScanout; Direct: Boolean): TGXScanoutFrame;
begin
  Result := FGX.BuildDisplayFrame(Layout, Direct);
end;

function TGameCubeMachine.VulkanTextureDecodes: UInt64;
begin
  Result := FGX.VulkanTextureDecodes;
end;

function TGameCubeMachine.VulkanEFBTextureHits: UInt64;
begin
  Result := FGX.VulkanEFBTextureHits;
end;

function TGameCubeMachine.VulkanPointDraws: UInt64;
begin
  Result := FGX.VulkanPointDraws;
end;

function TGameCubeMachine.VulkanGeometryDraws: UInt64;
begin
  Result := FGX.VulkanGeometryDraws;
end;

function TGameCubeMachine.VulkanHardwareDraws: UInt64;
begin
  Result := FGX.VulkanHardwareDraws;
end;

function TGameCubeMachine.VulkanVertexDraws: UInt64;
begin
  Result := FGX.VulkanVertexDraws;
end;

function TGameCubeMachine.VulkanXFDraws: UInt64;
begin
  Result := FGX.VulkanXFDraws;
end;

destructor TGameCubeMachine.Destroy;
begin
  FGX.Free;
  FTiming.Free;
  FPixelEventLock.Free;
  FEXI.Free;
  FDSP.Free;
  FSerial.Free;
  FDrive.Free;
  FVideo.Free;
  FCPU.Free;
  FDisc.Free;
  inherited;
end;

procedure TGameCubeMachine.ChangeDisc(Media: TGameCubeDisc);
begin
  FDrive.ChangeDisc(Media, FCPU.Ticks);
  if FTimingReady then
    Schedule(EventDisc, FDrive.NextEvent);
  SampleInterrupts;
end;

procedure TGameCubeMachine.InstallIPL(const ROM: TBytes);
begin
  var Image := Copy(ROM);
  FEXI.InstallIPL(Image);
  FIPL := Image;
end;

function TGameCubeMachine.MappedIPLOffset(Address: Cardinal; out Offset: Cardinal): Boolean;
begin
  Offset := Address and $000FFFFF;
  Result := (Address shr 20 = $FFF) and (Length(FIPL) <> 0);
end;

class function TGameCubeMachine.RamOffset(Address, Count: Cardinal): Cardinal;
begin
  if not FindRamOffset(Address, Count, Result) then
    raise EGameCubeHardware.CreateFmt('Unmapped GameCube bus access at %.8x (%d bytes)', [Address, Count]);
end;

class function TGameCubeMachine.FindRamOffset(Address, Count: Cardinal; out Offset: Cardinal): Boolean;
begin
  Offset := Address and $3FFFFFFF;
  Result := (Address shr 30 <> 1) and (Offset < GC_MEM1_SIZE) and (Count <= GC_MEM1_SIZE - Offset);
end;

function TGameCubeMachine.CPURamOffset(Address, Count: Cardinal; Writing: Boolean): Cardinal;
begin
  if FindRamOffset(Address, Count, Result) then
    Exit;
  var Physical: Cardinal;
  if not FCPU.ExecutingInstruction and (Address and $FFF <= $1000 - Count) and
    FCPU.TryTranslateData(Address, GC_MEM1_SIZE, Writing, Physical) and
    (Physical <= GC_MEM1_SIZE - Count) then
    Exit(Physical);
  raise EGameCubeHardware.CreateFmt('Unmapped GameCube bus access at %.8x (%d bytes)', [Address, Count]);
end;

procedure TGameCubeMachine.WriteCrossPage(Address, Value, Count: Cardinal);
begin
  var FirstCount := $1000 - (Address and $FFF);
  var SecondCount := Count - FirstCount;
  var First := CPURamOffset(Address, FirstCount, True);
  var Second := CPURamOffset(Address + FirstCount, SecondCount, True);
  CheckRAMProtection(First, FirstCount, True);
  CheckRAMProtection(Second, SecondCount, True);
  {$IFDEF VULKAN_PRESENT}
  if FRAMVersions.Pages <> nil then
  begin
    FRAMVersions.MarkRange(First, FirstCount);
    FRAMVersions.MarkRange(Second, SecondCount);
  end;
  {$ENDIF}
  for var Index := 0 to FirstCount - 1 do
    FMemory.Data[First + Index] := Byte(Value shr (8 * (Count - 1 - Index)));
  for var Index := 0 to SecondCount - 1 do
    FMemory.Data[Second + Index] := Byte(Value shr (8 * (SecondCount - 1 - Index)));
end;

class function TGameCubeMachine.MMIOAddress(Address: Cardinal): Cardinal;
begin
  Result := Address;
  if (Address >= $0C000000) and (Address < $0D000000) then
    Result := Address or $C0000000;
end;

function TGameCubeMachine.ProcessorInterrupts: Cardinal;
begin
  Result := FPICause or FGXInterrupts;
  if FEXI.InterruptPending then
    Result := Result or PICauseEXI;
  if FDSP.StreamInterruptPending then
    Result := Result or PICauseAI;
  if FDSP.InterruptPending then
    Result := Result or PICauseDSP;
  if FMICause and FMIMask <> 0 then
    Result := Result or PICauseMI;
  if FVideo.InterruptPending then
    Result := Result or PICauseVI;
  if FDrive.InterruptPending then
    Result := Result or PICauseDI;
  if FSerial.InterruptPending then
    Result := Result or PICauseSI;
end;

procedure TGameCubeMachine.AccessRAM(Address, Count: Cardinal);
begin
  {$IFDEF VULKAN_PRESENT}
  // Synchronized reads already checked the worker's frozen EFB range.
  // Its current range can shrink while a delayed copy is being resolved.
  if (FGX <> nil) and not FGX.ResolvingCopies and FPendingMemoryCopy.Intersects(Address, Count) then
    FGX.AccessRAM(Address, Count);
  {$ENDIF}
end;

{$IFDEF VULKAN_PRESENT}
procedure TGameCubeMachine.ReadAudioRAM(Address, Count: Cardinal);
begin
  // AI DMA only reads. Disjoint transfers neither invalidate texture
  // versions nor need exclusive access to the whole memory bus.
  FGX.SynchronizeFifoRead(Address, Count);
  AccessRAM(Address, Count);
end;
{$ENDIF}

procedure TGameCubeMachine.AccessExternalRAM(Address, Count: Cardinal);
begin
  if FGX <> nil then
    FGX.SynchronizeFifo;
  {$IFDEF VULKAN_PRESENT}
  AccessRAM(Address, Count);
  FRAMVersions.MarkRange(Address, Count);
  {$ENDIF}
end;

function TGameCubeMachine.MIRegionAccess(Region: Integer; out StartPage, EndPage: Cardinal): Byte;
begin
  StartPage := FMIRanges[Region * 2];
  EndPage := FMIRanges[Region * 2 + 1];
  Result := FMIProtection shr (Region * 2) and (GameCubeRAMRead or GameCubeRAMWrite);
end;

procedure TGameCubeMachine.UpdateMIPageAccess;
begin
  FillChar(FMIPageAccess, SizeOf(FMIPageAccess), GameCubeRAMRead or GameCubeRAMWrite);
  if FMIProtection = $FF then
    Exit;
  for var Region := 0 to 3 do
  begin
    var StartPage, EndPage: Cardinal;
    var Access := MIRegionAccess(Region, StartPage, EndPage);
    if EndPage > Cardinal(Length(FMIPageAccess)) then
      EndPage := Length(FMIPageAccess);
    if StartPage < EndPage then
      for var Page := StartPage to EndPage - 1 do
        FMIPageAccess[Page] := FMIPageAccess[Page] and Access;
  end;
end;

procedure TGameCubeMachine.CheckRAMProtection(Offset, Count: Cardinal; Writing: Boolean);
begin
  if Writing then
    FGX.SynchronizeFifoWrite
  else
    FGX.SynchronizeFifoRead(Offset, Count);
  AccessRAM(Offset, Count);
  if FMIProtection = $FF then
    Exit;
  var FirstPage := Offset shr GameCubeMIPageShift;
  var LastPage := (Offset + Count - 1) shr GameCubeMIPageShift;
  var Permission := GameCubeRAMRead shl Ord(Writing);
  for var Region := 0 to 3 do
  begin
    var StartPage, EndPage: Cardinal;
    var Access := MIRegionAccess(Region, StartPage, EndPage);
    if (StartPage < EndPage) and (FirstPage < EndPage) and (LastPage >= StartPage) and
      (Access and Permission = 0) then
    begin
      FMICause := FMICause or Word(1 shl Region);
      SampleInterrupts;
      FMIAddress := Offset and not Cardinal(31);
    end;
  end;
end;

function TGameCubeMachine.ReadMI(Offset: Cardinal): Word;
begin
  case Offset of
    $00..$0E:
      Result := FMIRanges[Offset shr 1];
    $10:
      Result := FMIProtection;
    $1C:
      Result := FMIMask;
    $1E:
      Result := FMICause;
    $20:
      Result := Word(Ord(FMICause <> 0) shl 1);
    $22:
      Result := Word(FMIAddress);
    $24:
      Result := Word(FMIAddress shr 16);
  else
    Result := 0;
  end;
end;

procedure TGameCubeMachine.WriteMI(Offset: Cardinal; Value: Word);
begin
  case Offset of
    $00..$0E:
      begin
        FMIRanges[Offset shr 1] := Value and $7FFF;
        UpdateMIPageAccess;
      end;
    $10:
      begin
        FMIProtection := Value and $FF;
        UpdateMIPageAccess;
      end;
    $1C:
      FMIMask := Value and $1F;
    $1E:
      FMICause := FMICause and not Value;
    $20:
      if Value = 0 then
        FMICause := 0;
  end;
end;

function TGameCubeMachine.IsLockedCache(Address, Count: Cardinal): Boolean;
begin
  Result := (Address >= LockedCacheBase) and (Address <= LockedCacheBase + SizeOf(FLockedCache) - Count)
    and FCPU.LockedCacheEnabled;
end;

procedure TGameCubeMachine.ResetWriteGatherPipe;
begin
  FGX.ResetWriteGatherPipe;
end;

function TGameCubeMachine.NativeGatherPipe(out Buffer: PByte; out Count: PInteger; out Capacity: Cardinal): Boolean;
begin
  FGX.NativeGatherPipe(Buffer, Count, Capacity);
  Result := True;
end;

{$IFDEF VULKAN_PRESENT}
function TGameCubeMachine.TryTimedGather(Clock: UInt64): Boolean;
begin
  // Only an already scheduled, timed FIFO can publish without scheduling
  // its first slice or decoding commands inside the CPU's native block.
  Result := FTimingActive and FGX.TimedFifo and FTiming.IsScheduled(EventGX);
  if Result then
  begin
    FGX.CommitGatherPipe(Clock);
    GatherBurstPublished(Clock);
  end;
end;
{$ENDIF}

procedure TGameCubeMachine.CommitNativeGatherPipe;
begin
  FGX.CommitGatherPipe(FCPU.Ticks);
  ScheduleGX;
  GatherBurstPublished(FCPU.Ticks);
end;

procedure TGameCubeMachine.TransferLockedCache(MemoryAddress, CacheAddress, Count: Cardinal; Load: Boolean);
begin
  if not IsLockedCache(CacheAddress, Count) then
    Exit;
  var Ram := RamOffset(MemoryAddress, Count);
  var Cache := CacheAddress - LockedCacheBase;
  if Load and FGX.ResolvingCopies then
    FGX.SynchronizeFifoRead(Ram, Count)
  else
    FGX.SynchronizeFifo;
  AccessRAM(Ram, Count);
  if Load then
    Move(FMemory.Data[Ram], FLockedCache[Cache], Count)
  else
  begin
    {$IFDEF VULKAN_PRESENT}
    if FRAMVersions.Pages <> nil then
      FRAMVersions.MarkRange(Ram, Count);
    {$ENDIF}
    Move(FLockedCache[Cache], FMemory.Data[Ram], Count);
  end;
end;

function TGameCubeMachine.IsStableRAMWord(Address: Cardinal): Boolean;
begin
  Result := (Address and 3 = 0) and (Address and $7FFFFFFF <= GC_MEM1_SIZE - 4) and
    (FMIProtection = $FF);
  if not Result then
    Exit;
  // The idle-loop poll only depends on this word. If GX is still busy,
  // the range check has already excluded its frozen EFB destinations.
  if FGX.ResolvingCopies then
    FGX.SynchronizeFifoRead(Address and $7FFFFFFF, 4)
  else
    FGX.SynchronizeFifo;
  {$IFDEF VULKAN_PRESENT}
  // The bounding range can contain gaps between texture destinations.
  // Inspect the exact rows only after SynchronizeFifoRead leaves GX idle.
  var Offset := Address and $7FFFFFFF;
  Result := FGX.ResolvingCopies or not FPendingMemoryCopy.Intersects(Offset, 4) or
    not FGX.PendingCopyTouches(Offset, 4);
  {$ENDIF}
end;

function TGameCubeMachine.GetNativeRAM(out Size: Cardinal): PByte;
begin
  // The interpreter can run cached, register-only instructions in parallel.
  // Native blocks require direct ownership of MEM1 for their entire run.
  if not FGX.TrySynchronizeFifo(True) then
    Exit(inherited GetNativeRAM(Size));
  Size := GC_MEM1_SIZE;
  Result := FRAMBase;
end;

function TGameCubeMachine.GetExecutionRAM(out Size: Cardinal; out Direct: Boolean): PByte;
begin
  // While GX owns MEM1 the JIT can still refill and evict cache lines
  // through the forwarding callbacks. Uncached access uses the bus.
  Direct := FGX.TrySynchronizeFifo(True);
  Size := GC_MEM1_SIZE;
  Result := FRAMBase;
end;

procedure TGameCubeMachine.ReadCacheLine(Address: Cardinal; out Data: TGekkoBusCacheLine);
begin
  var Offset := Address and $7FFFFFFF;
  if (Offset > GC_MEM1_SIZE - SizeOf(Data)) or (Address and 31 <> 0) or
    (FMIPageAccess[Offset shr GameCubeMIPageShift] and GameCubeRAMRead = 0) then
  begin
    inherited ReadCacheLine(Address, Data);
    Exit;
  end;
  var Line := FGX.BufferedLine(Offset);
  if Line <> nil then
  begin
    Move(Line^, Data, SizeOf(Data));
    Exit;
  end;
  FGX.SynchronizeFifoRead(Offset, SizeOf(Data));
  AccessRAM(Offset, SizeOf(Data));
  Move(FRAMBase[Offset], Data, SizeOf(Data));
end;

procedure TGameCubeMachine.WriteCacheLine(Address: Cardinal; const Data: TGekkoBusCacheLine);
begin
  var Offset := Address and $7FFFFFFF;
  if (Offset > GC_MEM1_SIZE - SizeOf(Data)) or (Address and 31 <> 0) or
    (FMIPageAccess[Offset shr GameCubeMIPageShift] and GameCubeRAMWrite = 0) then
  begin
    inherited WriteCacheLine(Address, Data);
    Exit;
  end;
  if FGX.BufferWrite(Offset, @Data) then
    Exit;
  FGX.SynchronizeFifoWrite;
  AccessRAM(Offset, SizeOf(Data));
  {$IFDEF VULKAN_PRESENT}
  if FRAMVersions.Pages <> nil then
    FRAMVersions.MarkPage(Offset);
  {$ENDIF}
  Move(Data, FRAMBase[Offset], SizeOf(Data));
end;

function TGameCubeMachine.Read8(Address: Cardinal): Byte;
begin
  var ROMOffset: Cardinal;
  if MappedIPLOffset(Address, ROMOffset) then
  begin
    if not FEXI.IPLMapped then
      Exit(0);
    Exit(FIPL[ROMOffset]);
  end;
  var FastOffset := Address and $7FFFFFFF;
  if (FastOffset < GC_MEM1_SIZE) and (FMIProtection = $FF) then
  begin
    FGX.SynchronizeFifoRead(FastOffset, 1);
    AccessRAM(FastOffset, 1);
    Exit((FRAMBase + FastOffset)^);
  end;
  if IsLockedCache(Address, 1) then
    Exit(FLockedCache[Address - LockedCacheBase]);
  var Offset := CPURamOffset(Address, 1, False);
  CheckRAMProtection(Offset, 1, False);
  Result := FMemory.Data[Offset];
end;

function TGameCubeMachine.Read16(Address: Cardinal): Word;
begin
  var ROMOffset: Cardinal;
  if MappedIPLOffset(Address, ROMOffset) and (ROMOffset <= $FFFFE) then
  begin
    if not FEXI.IPLMapped then
      Exit(0);
    Exit(Word(FIPL[ROMOffset]) shl 8 or FIPL[ROMOffset + 1]);
  end;
  var FastOffset := Address and $7FFFFFFF;
  if (FastOffset <= GC_MEM1_SIZE - 2) and (FMIProtection = $FF) and (Address and 1 = 0) then
  begin
    FGX.SynchronizeFifoRead(FastOffset, 2);
    AccessRAM(FastOffset, 2);
    Exit(Swap(PWord(FRAMBase + FastOffset)^));
  end;
  Address := MMIOAddress(Address);
  SynchronizeMMIOTiming(Address);
  if (Address >= CPBase) and (Address < CPBase + $80) then
    Exit(FGX.ReadCP(Address - CPBase, FCPU.Ticks));
  if (Address >= PEBase) and (Address < PEBase + $80) then
    Exit(FGX.ReadPE(Address - PEBase));
  if (Address >= VideoBase) and (Address < VideoBase + $80) then
  begin
    if FTimingActive then
      AdvanceVideo(FCPU.Ticks);
    Exit(FVideo.ReadReg(Address - VideoBase));
  end;
  if (Address >= MIBase) and (Address < MIBase + $80) then
    Exit(ReadMI(Address - MIBase));
  if (Address >= DSPBase) and (Address < DSPBase + $40) then
  begin
    Result := FDSP.ReadReg(Address - DSPBase, FCPU.Ticks);
    Schedule(EventDSP, FDSP.NextEvent);
    SampleInterrupts;
    Exit;
  end;
  if IsLockedCache(Address, 2) then
    Exit(inherited Read16(Address));
  if Address and $FFF = $FFF then
    Exit(inherited Read16(Address));
  var Offset := CPURamOffset(Address, 2, False);
  CheckRAMProtection(Offset, 2, False);
  Result := Word(FMemory.Data[Offset]) shl 8 or FMemory.Data[Offset + 1];
end;

function SwapWordBytes(Value: Cardinal): Cardinal; inline;
begin
  Result := (Value shl 24) or ((Value and $0000FF00) shl 8) or
    ((Value and $00FF0000) shr 8) or (Value shr 24);
end;

function TGameCubeMachine.Read32(Address: Cardinal): Cardinal;
begin
  var ROMOffset: Cardinal;
  if MappedIPLOffset(Address, ROMOffset) and (ROMOffset <= $FFFFC) then
  begin
    if not FEXI.IPLMapped then
      Exit(0);
    Exit(GameCubeBE32(FIPL, ROMOffset));
  end;
  var FastOffset := Address and $7FFFFFFF;
  if (FastOffset <= GC_MEM1_SIZE - 4) and (FMIProtection = $FF) and (Address and 3 = 0) then
  begin
    FGX.SynchronizeFifoRead(FastOffset, 4);
    AccessRAM(FastOffset, 4);
    Exit(SwapWordBytes(PCardinal(FRAMBase + FastOffset)^));
  end;
  if (Address and EFBAddressMask = EFBPhysicalBase) or (Address and EFBAddressMask = EFBUncachedBase) then
  begin
    DispatchTiming(FCPU.Ticks);
    Exit(FGX.ReadEFB(Address));
  end;
  Address := MMIOAddress(Address);
  SynchronizeMMIOTiming(Address);
  if (Address >= VideoBase) and (Address <= VideoBase + $7C) then
    Exit(inherited Read32(Address));
  if (Address >= DiscBase) and (Address <= DiscBase + $24) then
  begin
    AdvanceDisc(FCPU.Ticks);
    SampleInterrupts;
    Exit(FDrive.ReadReg(Address - DiscBase));
  end;
  if (Address >= SerialBase) and (Address <= SerialBase + $FC) then
  begin
    if FTimingActive then
    begin
      AdvanceVideo(FCPU.Ticks);
      FSerial.PollUntil(FCPU.Ticks);
    end;
    Result := FSerial.ReadReg(Address - SerialBase);
    ScheduleSerial;
    SampleInterrupts;
    Exit;
  end;
  if (Address >= EXIBase) and (Address < EXIBase + $3C) then
  begin
    Result := FEXI.ReadReg(Address - EXIBase, FCPU.Ticks);
    ScheduleEXI(FCPU.Ticks);
    SampleInterrupts;
    Exit;
  end;
  if (Address >= AIBase) and (Address <= AIBase + $0C) then
  begin
    Result := FDSP.ReadAI(Address - AIBase, FCPU.Ticks);
    Schedule(EventDSP, FDSP.NextEvent);
    SampleInterrupts;
    Exit;
  end;
  case Address of
    PIBase:
      begin
        FGXInterrupts := FGX.Interrupts;
        SampleInterrupts;
        Exit(ProcessorInterrupts);
      end;
    PIBase + $04:
      Exit(FPIMask);
    PIBase + $0C, PIBase + $10, PIBase + $14:
      Exit(FGX.ReadPI((Address - PIBase - $0C) shr 2));
    PIBase + $24:
      Exit(FPIReset);
    PIBase + $2C:
      Exit($20000000);
  end;
  if ((Address >= CPBase) and (Address <= CPBase + $7C)) or
    ((Address >= PEBase) and (Address <= PEBase + $7C)) or
    ((Address >= MIBase) and (Address <= MIBase + $7C)) or
    ((Address >= DSPBase) and (Address <= DSPBase + $3C)) then
    Exit(inherited Read32(Address));
  if IsLockedCache(Address, 4) then
    Exit(inherited Read32(Address));
  if Address and $FFF > $FFC then
    Exit(inherited Read32(Address));
  var Offset := CPURamOffset(Address, 4, False);
  CheckRAMProtection(Offset, 4, False);
  Result := FMemory.ReadBE32(Offset);
end;

procedure TGameCubeMachine.Write8(Address: Cardinal; Value: Byte);
begin
  var FastOffset := Address and $7FFFFFFF;
  if (FastOffset < GC_MEM1_SIZE) and (FMIProtection = $FF) then
  begin
    if FGX.ResolvingCopies and FGX.BufferStore(FastOffset, Value, 1) then
      Exit;
    FGX.SynchronizeFifoWrite;
    AccessRAM(FastOffset, 1);
    {$IFDEF VULKAN_PRESENT}
    if FRAMVersions.Pages <> nil then
      FRAMVersions.MarkPage(FastOffset);
    {$ENDIF}
    (FRAMBase + FastOffset)^ := Value;
    Exit;
  end;
  if MMIOAddress(Address) and not Cardinal(31) = GXFifo then
  begin
    DispatchTiming(FCPU.Ticks);
    WriteGather(Value, 1);
    Exit;
  end;
  if IsLockedCache(Address, 1) then
  begin
    FLockedCache[Address - LockedCacheBase] := Value;
    Exit;
  end;
  var Offset := CPURamOffset(Address, 1, True);
  if FGX.ResolvingCopies and (FMIPageAccess[Offset shr GameCubeMIPageShift] and GameCubeRAMWrite <> 0) and
    FGX.BufferStore(Offset, Value, 1) then
    Exit;
  CheckRAMProtection(Offset, 1, True);
  {$IFDEF VULKAN_PRESENT}
  if FRAMVersions.Pages <> nil then
    FRAMVersions.MarkPage(Offset);
  {$ENDIF}
  FMemory.Data[Offset] := Value;
end;

procedure TGameCubeMachine.Write16(Address: Cardinal; Value: Word);
begin
  var FastOffset := Address and $7FFFFFFF;
  if (FastOffset <= GC_MEM1_SIZE - 2) and (FMIProtection = $FF) and (Address and 1 = 0) then
  begin
    if FGX.ResolvingCopies and FGX.BufferStore(FastOffset, Swap(Value), 2) then
      Exit;
    FGX.SynchronizeFifoWrite;
    AccessRAM(FastOffset, 2);
    {$IFDEF VULKAN_PRESENT}
    if FRAMVersions.Pages <> nil then
      FRAMVersions.MarkPage(FastOffset);
    {$ENDIF}
    PWord(FRAMBase + FastOffset)^ := Swap(Value);
    Exit;
  end;
  Address := MMIOAddress(Address);
  SynchronizeMMIOTiming(Address);
  if Address and not Cardinal(31) = GXFifo then
  begin
    WriteGather(Value, 2);
    Exit;
  end;
  if (Address >= CPBase) and (Address < CPBase + $80) then
  begin
    FGX.WriteCP(Address - CPBase, Value, FCPU.Ticks);
    if FGX.TimedFifo or FGX.ClockedWorker then
    begin
      FGXInterrupts := FGX.SampleFifoInterrupts;
      SampleInterrupts;
      ScheduleGX;
    end
    else
      Schedule(EventGX, FCPU.Ticks);
    Exit;
  end;
  if (Address >= PEBase) and (Address < PEBase + $80) then
  begin
    FGX.WritePE(Address - PEBase, Value);
    FGXInterrupts := (FGXInterrupts and not Cardinal($600)) or FGX.PixelInterrupts;
    SampleInterrupts;
    Exit;
  end;
  if (Address >= VideoBase) and (Address < VideoBase + $80) then
  begin
    if FTimingActive then
      AdvanceVideo(FCPU.Ticks);
    if (Address = VideoBase + 2) and (Value and 3 <> 1) then
      FSerial.CancelPolling;
    FVideo.WriteReg(Address - VideoBase, Value);
    Schedule(EventVideo, FCPU.Ticks + FVideo.ClocksToEvent);
    ScheduleSerial;
    SampleInterrupts;
    Exit;
  end;
  if (Address >= MIBase) and (Address < MIBase + $80) then
  begin
    WriteMI(Address - MIBase, Value);
    SampleInterrupts;
    Exit;
  end;
  if (Address >= DSPBase) and (Address < DSPBase + $40) then
  begin
    FDSP.WriteReg(Address - DSPBase, Value, FCPU.Ticks);
    Schedule(EventDSP, FDSP.NextEvent);
    SampleInterrupts;
    Exit;
  end;
  if IsLockedCache(Address, 2) then
  begin
    inherited Write16(Address, Value);
    Exit;
  end;
  if Address and $FFF = $FFF then
  begin
    WriteCrossPage(Address, Value, 2);
    Exit;
  end;
  var Offset := CPURamOffset(Address, 2, True);
  if FGX.ResolvingCopies and (FMIPageAccess[Offset shr GameCubeMIPageShift] and GameCubeRAMWrite <> 0) and
    FGX.BufferStore(Offset, Swap(Value), 2) then
    Exit;
  CheckRAMProtection(Offset, 2, True);
  {$IFDEF VULKAN_PRESENT}
  if FRAMVersions.Pages <> nil then
    FRAMVersions.MarkPage(Offset);
  {$ENDIF}
  FMemory.Data[Offset] := Byte(Value shr 8);
  FMemory.Data[Offset + 1] := Byte(Value);
end;

procedure TGameCubeMachine.Write32(Address, Value: Cardinal);
begin
  var FastOffset := Address and $7FFFFFFF;
  if (FastOffset <= GC_MEM1_SIZE - 4) and (FMIProtection = $FF) and (Address and 3 = 0) then
  begin
    if FGX.ResolvingCopies and FGX.BufferStore(FastOffset, SwapWordBytes(Value), 4) then
      Exit;
    FGX.SynchronizeFifoWrite;
    AccessRAM(FastOffset, 4);
    {$IFDEF VULKAN_PRESENT}
    if FRAMVersions.Pages <> nil then
      FRAMVersions.MarkPage(FastOffset);
    {$ENDIF}
    PCardinal(FRAMBase + FastOffset)^ := SwapWordBytes(Value);
    Exit;
  end;
  if (Address and EFBAddressMask = EFBPhysicalBase) or (Address and EFBAddressMask = EFBUncachedBase) then
  begin
    DispatchTiming(FCPU.Ticks);
    FGX.WriteEFB(Address, Value);
    Exit;
  end;
  Address := MMIOAddress(Address);
  SynchronizeMMIOTiming(Address);
  if Address and not Cardinal(31) = GXFifo then
  begin
    WriteGather(Value, 4);
    Exit;
  end;
  if ((Address >= CPBase) and (Address <= CPBase + $7C)) or
    ((Address >= PEBase) and (Address <= PEBase + $7C)) or
    ((Address >= VideoBase) and (Address <= VideoBase + $7C)) or
    ((Address >= MIBase) and (Address <= MIBase + $7C)) or
    ((Address >= DSPBase) and (Address <= DSPBase + $3C)) then
  begin
    inherited Write32(Address, Value);
    Exit;
  end;
  if (Address >= DiscBase) and (Address <= DiscBase + $24) then
  begin
    if FTimingActive then
      AdvanceDisc(FCPU.Ticks);
    FDrive.WriteReg(Address - DiscBase, Value, FCPU.Ticks);
    Schedule(EventDisc, FDrive.NextEvent);
    SampleInterrupts;
    Exit;
  end;
  if (Address >= SerialBase) and (Address <= SerialBase + $FC) then
  begin
    if FTimingActive then
    begin
      AdvanceVideo(FCPU.Ticks);
      FSerial.PollUntil(FCPU.Ticks);
    end;
    FSerial.WriteReg(Address - SerialBase, Value, FCPU.Ticks);
    ScheduleSerial;
    SampleInterrupts;
    Exit;
  end;
  if (Address >= EXIBase) and (Address < EXIBase + $3C) then
  begin
    FEXI.WriteReg(Address - EXIBase, Value, FCPU.Ticks);
    ScheduleEXI(FCPU.Ticks);
    SampleInterrupts;
    Exit;
  end;
  if (Address >= AIBase) and (Address <= AIBase + $0C) then
  begin
    FDSP.WriteAI(Address - AIBase, Value, FCPU.Ticks);
    Schedule(EventDSP, FDSP.NextEvent);
    SampleInterrupts;
    Exit;
  end;
  if IsLockedCache(Address, 4) then
  begin
    inherited Write32(Address, Value);
    Exit;
  end;
  case Address of
    PIBase:
      FPICause := (FPICause and not Value) or PICauseResetSwitch;
    PIBase + $04:
      FPIMask := Value;
    PIBase + $0C, PIBase + $10, PIBase + $14:
      FGX.WritePI((Address - PIBase - $0C) shr 2, Value);
    PIBase + $18:
      if Value and 1 <> 0 then
        FGX.AbortFIFO;
    PIBase + $24:
      begin
        // PI resets the drive controller and spins up the currently inserted disc.
        if Value and 4 = 0 then
        begin
          if FTimingActive then
            FDSP.Advance(FCPU.Ticks);
          FDrive.ResetDrive(True);
          Schedule(EventDisc, FDrive.NextEvent);
          Schedule(EventDSP, FDSP.NextEvent);
        end;
        FPIReset := Value;
      end;
  else
    begin
      if Address and $FFF > $FFC then
      begin
        WriteCrossPage(Address, Value, 4);
        Exit;
      end;
      var Offset := CPURamOffset(Address, 4, True);
      if FGX.ResolvingCopies and (FMIPageAccess[Offset shr GameCubeMIPageShift] and GameCubeRAMWrite <> 0) and
        FGX.BufferStore(Offset, SwapWordBytes(Value), 4) then
        Exit;
      CheckRAMProtection(Offset, 4, True);
      {$IFDEF VULKAN_PRESENT}
      if FRAMVersions.Pages <> nil then
        FRAMVersions.MarkPage(Offset);
      {$ENDIF}
      FMemory.Data[Offset] := Byte(Value shr 24);
      FMemory.Data[Offset + 1] := Byte(Value shr 16);
      FMemory.Data[Offset + 2] := Byte(Value shr 8);
      FMemory.Data[Offset + 3] := Byte(Value);
    end;
  end;
  if (Address >= PIBase) and (Address < PIBase + $30) and not (FGX.TimedFifo or FGX.ClockedWorker) then
    Schedule(EventGX, FCPU.Ticks);
end;

procedure TGameCubeMachine.CopyFromDisc(Address, Count: Cardinal; DiscOffset: Int64);
begin
  var Offset := RamOffset(Address, Count);
  AccessRAM(Offset, Count);
  {$IFDEF VULKAN_PRESENT}
  if FRAMVersions.Pages <> nil then
    FRAMVersions.MarkRange(Offset, Count);
  {$ENDIF}
  FDisc.ReadInto(DiscOffset, FMemory.Data[Offset], Integer(Count));
end;

function TGameCubeMachine.IsPAL: Boolean;
begin
  Result := (FVideoMode = TGameCubeVideoMode.PAL) or
    ((FVideoMode = TGameCubeVideoMode.Automatic) and
    (FDisc.Header[3] in [Ord('P'), Ord('D'), Ord('F'), Ord('I'), Ord('S'), Ord('U'), Ord('X'), Ord('Y')]));
end;

procedure TGameCubeMachine.InitializeLowMemory;
begin
  CopyFromDisc(CachedRam, $20, 0);
  Write32($80000020, $0D15EA5E);
  Write32($80000024, 1);
  Write32($80000028, GC_MEM1_SIZE);
  Write32($8000002C, 3);
  Write32($80000C00, $4C000064);
  Write32($800000D0, $01000000);
  Write32($800000F0, GC_MEM1_SIZE);
  Write32($800000F8, 162000000);
  Write32($800000FC, 486000000);
  Write32($800000CC, Ord(IsPAL));
  FVideo.Reset(IsPAL);
end;

function TGameCubeMachine.CallApploader(Address: Cardinal; const Args: array of Cardinal; const CheckCancelled: TProc): Cardinal;
begin
  if (Address = 0) or (Address and 3 <> 0) then
    raise EGameCubeDisc.Create('Invalid GameCube apploader function address');
  for var Arg := 0 to High(Args) do
    FCPU.Registers[3 + Arg] := Args[Arg];
  FCPU.PC := Address;
  FCPU.LR := AppReturn;
  var Instructions := 0;
  while FCPU.PC <> AppReturn do
  begin
    if (Instructions and $7FF = 0) and Assigned(CheckCancelled) then
      CheckCancelled();
    if Instructions = AppInstructionLimit then
      raise EGameCubeDisc.Create('GameCube apploader did not return');
    FCPU.Step;
    Inc(Instructions);
    if FDrive.NextEvent <= FCPU.Ticks then
      FDrive.Advance(FCPU.Ticks);
  end;
  FGX.SynchronizeFifo;
  Result := FCPU.Registers[3];
end;

procedure TGameCubeMachine.Boot(const CheckCancelled: TProc);
begin
  FBootEntry := 0;
  FPIMask := 0;
  FPIReset := 5;
  FPICause := PICauseResetSwitch;
  FGX.Reset;
  FGX.PixelEvent := nil;
  FPendingPixelFlags := 0;
  FillChar(FMIRanges, SizeOf(FMIRanges), 0);
  FMIProtection := $FF;
  UpdateMIPageAccess;
  FMIMask := 0;
  FMICause := 0;
  FMIAddress := 0;
  FTimingReady := False;
  FTiming.Clear;
  FDrive.Reset;
  FDSP.Reset;
  FCPU.Reset;
  FEXI.Reset(FCPU.Ticks);
  FSerial.Reset;
  FillChar(FLockedCache, SizeOf(FLockedCache), 0);
  {$IFDEF VULKAN_PRESENT}
  Inc(FRAMVersions.Global);
  {$ENDIF}
  FillChar(FMemory.Data[0], FMemory.Size, 0);
  if Length(FIPL) <> 0 then
  begin
    FDrive.ResetDrive(False);
    FVideo.Reset(IsPAL, True);
    FCPU.StartFromResetVector;
    FBootEntry := FCPU.PC;
    Exit;
  end;
  // The apploader inherits the IPL floating-point environment and enabled D-cache.
  FCPU.EnableFloatingPoint;
  FCPU.EnableDataCache;
  FCPU.InstallDirectBootMappings;
  InitializeLowMemory;
  var Entry: Cardinal;
  var Loader := FDisc.ReadApploader(Entry);
  var Offset := RamOffset(GC_APPLOADER_ADDRESS, Length(Loader));
  Move(Loader[0], FMemory.Data[Offset], Length(Loader));

  // The IPL passes a variadic report callback. The bootstrap discards its
  // output, so the callback can return directly.
  Write32(AppReport, $4E800020);
  FCPU.Registers[1] := AppStack;
  CallApploader(Entry, [AppFunctions, AppFunctions + 4, AppFunctions + 8], CheckCancelled);
  var Initialize := FCPU.ReadData32(AppFunctions);
  var Transfer := FCPU.ReadData32(AppFunctions + 4);
  var Close := FCPU.ReadData32(AppFunctions + 8);
  CallApploader(Initialize, [AppReport], CheckCancelled);

  var TransferCount := 0;
  while CallApploader(Transfer, [AppTransfer, AppTransfer + 4, AppTransfer + 8], CheckCancelled) <> 0 do
  begin
    Inc(TransferCount);
    if TransferCount > AppTransferLimit then
      raise EGameCubeDisc.Create('Too many GameCube apploader transfers');
    CopyFromDisc(FCPU.ReadData32(AppTransfer), FCPU.ReadData32(AppTransfer + 4), FCPU.ReadData32(AppTransfer + 8));
  end;

  Entry := CallApploader(Close, [], CheckCancelled);
  if (Entry < CachedRam + $3100) or (Entry >= CachedRam + GC_MEM1_SIZE) or
    (Entry and 3 <> 0) then
    raise EGameCubeDisc.Create('Invalid GameCube executable entry point');
  FBootEntry := Entry;
  FCPU.PC := Entry;
end;

procedure TGameCubeMachine.Schedule(Event: TGameCubeEventType; Deadline, UserData: UInt64);
begin
  if FTimingReady and FTiming.Reschedule(Event, Deadline, UserData) and FTimingActive then
    FCPU.LimitRun(Deadline);
end;

procedure TGameCubeMachine.ScheduleSerial;
begin
  Schedule(EventSerialTransfer, FSerial.NextTransferEvent);
  Schedule(EventSerial, FSerial.NextPollAt);
end;

procedure TGameCubeMachine.ScheduleEXI(Clock: UInt64);
begin
  Schedule(EventEXI, FEXI.NextPeripheralEvent);
  for var Channel := 0 to GCEXIChannelCount - 1 do
    Schedule(EventEXIChannel, FEXI.NextChannelEvent(Channel, Clock), UInt64(Channel));
end;

procedure TGameCubeMachine.StartTiming;
begin
  FTiming.Clear;
  FVideoClock := FCPU.Ticks;
  FTimingReady := True;
  FGX.PixelEvent := PostPixelEvent;
  FGX.ConfigureFifoTiming(True, False, FVideoClock);
  Schedule(EventGX, FVideoClock);
  Schedule(EventDisc, FDrive.NextEvent);
  Schedule(EventDSP, FDSP.NextEvent);
  ScheduleEXI(FVideoClock);
  Schedule(EventVideo, FVideoClock + FVideo.ClocksToEvent);
  ScheduleSerial;
end;

procedure TGameCubeMachine.SampleInterrupts;
begin
  if FTimingActive then
    FCPU.ExternalInterrupt := ProcessorInterrupts and FPIMask <> 0;
end;

procedure TGameCubeMachine.ScheduleGX;
begin
  if not FTimingReady or FTiming.IsScheduled(EventGX) then
    Exit;
  FGX.BeginFifoSlice(FCPU.Ticks);
  Schedule(EventGX, FCPU.Ticks + GXFifoTimeSlot, GXFifoTimeSlot);
end;

procedure TGameCubeMachine.GatherBurstPublished(Clock: UInt64);
begin
  var CommandIRQ := FGX.PublishedCommandInterrupt;
  if FGXInterrupts and $800 <> CommandIRQ then
  begin
    FGXInterrupts := (FGXInterrupts and not Cardinal($800)) or CommandIRQ;
    SampleInterrupts;
    if FTimingActive and FCPU.ExternalInterrupt then
      FCPU.LimitRun(Clock);
  end;
end;

procedure TGameCubeMachine.WriteGather(Value: Cardinal; Size: Integer);
begin
  if FGX.WritePipe(Value, Size, FCPU.Ticks) then
  begin
    ScheduleGX;
    GatherBurstPublished(FCPU.Ticks);
  end;
end;

procedure TGameCubeMachine.AdvanceVideo(Clock: UInt64);
begin
  while FVideoClock < Clock do
  begin
    var Span := Min(Clock - FVideoClock, UInt64(FVideo.ClocksToEvent));
    var PreviousField := FVideo.FrameNumber;
    FVideo.Advance(Cardinal(Span));
    Inc(FVideoClock, Span);
    if FVideo.FrameNumber <> PreviousField then
    begin
      FSerial.SynchronizeJoyBus(FVideoClock);
      if FSerial.NextPollAt < FVideoClock then
        FSerial.PollUntil(FVideoClock - 1);
      FSerial.BeginPollField(FVideoClock, FVideo.HalfLineClocks);
      ScheduleSerial;
    end;
  end;
end;

procedure TGameCubeMachine.AdvanceDisc(Clock: UInt64);
begin
  if FDrive.NextEvent > Clock then
    Exit;
  // Consume elapsed streaming audio before the disc command can change tracks.
  if FTimingActive and (Clock <> 0) then
  begin
    FDSP.Advance(Clock - 1);
    Schedule(EventDSP, FDSP.NextEvent);
  end;
  FDrive.Advance(Clock);
  Schedule(EventDisc, FDrive.NextEvent);
end;

procedure TGameCubeMachine.DispatchTiming(Clock: UInt64);
begin
  if not FTimingActive or FDispatchingTiming then
    Exit;
  FDispatchingTiming := True;
  try
    FTiming.DispatchDue(Clock);
  finally
    FDispatchingTiming := False;
  end;
end;

procedure TGameCubeMachine.SynchronizeMMIOTiming(Address: Cardinal);
begin
  if Address and $FFFF0000 = CPBase then
    DispatchTiming(FCPU.Ticks);
end;

procedure TGameCubeMachine.OnGX(Deadline, CyclesLate, UserData: UInt64);
begin
  var Clock := Deadline + CyclesLate;
  var Delay := FGX.AdvanceFifo(Clock, CyclesLate, UserData);
  if Delay <> 0 then
    Schedule(EventGX, Clock + Delay, Delay);
  FGXInterrupts := FGX.SampleFifoInterrupts;
end;

procedure TGameCubeMachine.PostPixelEvent(Clock, CyclesIntoFuture: UInt64; Flags: Cardinal);
const
  MinPixelEventDelay = 500;
begin
  TMonitor.Enter(FPixelEventLock);
  try
    if FPendingPixelFlags = 0 then
    begin
      if FGX.ClockedWorker and not FGX.DeterministicFifo then
        FTiming.Post(EventPixelEngine, 0, 0, True)
      else
        FTiming.Post(EventPixelEngine, Clock + Max(UInt64(MinPixelEventDelay), CyclesIntoFuture), 0);
    end;
    if Flags and GXPublishToken <> 0 then
      FPendingPixelFlags := FPendingPixelFlags and not Cardinal($FFFF);
    FPendingPixelFlags := FPendingPixelFlags or Flags;
  finally
    TMonitor.Exit(FPixelEventLock);
  end;
end;

procedure TGameCubeMachine.OnPixelEvent(Deadline, CyclesLate, UserData: UInt64);
begin
  var Flags := Cardinal(UserData);
  // Snapshots through version 18 stored each Token or Finish as its own event.
  if Flags = 0 then
  begin
    TMonitor.Enter(FPixelEventLock);
    try
      Flags := FPendingPixelFlags;
      FPendingPixelFlags := 0;
    finally
      TMonitor.Exit(FPixelEventLock);
    end;
  end;
  FGX.AcceptPixelEvent(Flags);
  FGXInterrupts := (FGXInterrupts and not Cardinal($600)) or FGX.PixelInterrupts;
end;

procedure TGameCubeMachine.OnDisc(Deadline, CyclesLate, UserData: UInt64);
begin
  AdvanceDisc(Deadline);
end;

procedure TGameCubeMachine.OnDSP(Deadline, CyclesLate, UserData: UInt64);
begin
  FDSP.Advance(Deadline);
  Schedule(EventDSP, FDSP.NextEvent);
end;

procedure TGameCubeMachine.OnEXI(Deadline, CyclesLate, UserData: UInt64);
begin
  FEXI.AdvancePeripherals(Deadline);
  Schedule(EventEXI, FEXI.NextPeripheralEvent);
end;

procedure TGameCubeMachine.OnVideo(Deadline, CyclesLate, UserData: UInt64);
begin
  AdvanceVideo(Deadline);
  Schedule(EventVideo, FVideoClock + FVideo.ClocksToEvent);
end;

procedure TGameCubeMachine.OnSerial(Deadline, CyclesLate, UserData: UInt64);
begin
  FSerial.PollUntil(Deadline);
  Schedule(EventSerial, FSerial.NextPollAt);
end;

procedure TGameCubeMachine.OnSerialTransfer(Deadline, CyclesLate, UserData: UInt64);
begin
  FSerial.AdvanceTransfer(Deadline);
  Schedule(EventSerialTransfer, FSerial.NextTransferEvent);
end;

procedure TGameCubeMachine.OnEXIChannel(Deadline, CyclesLate, UserData: UInt64);
begin
  if UserData >= GCEXIChannelCount then
    raise EGameCubeHardware.Create('Invalid GameCube EXI event channel');
  FEXI.AdvanceChannel(Integer(UserData), Deadline);
  Schedule(EventEXIChannel, FEXI.NextChannelEvent(Integer(UserData), Deadline), UserData);
end;

procedure TGameCubeMachine.Run(Instructions: Integer);
begin
  RunTimed(Instructions, High(UInt64), False);
end;

function TGameCubeMachine.RunToVideoField(MaxInstructions: Integer): Integer;
begin
  Result := RunTimed(MaxInstructions, High(UInt64), True);
end;

function TGameCubeMachine.RunCyclesToVideoField(MaxCycles: Integer): UInt64;
begin
  if MaxCycles <= 0 then
    Exit(0);
  var Start := FCPU.Ticks;
  RunTimed(High(Integer), Start + Cardinal(MaxCycles), True);
  Result := FCPU.Ticks - Start;
end;

function TGameCubeMachine.RunTimed(MaxInstructions: Integer; Deadline: UInt64; StopAtVideoField: Boolean): Integer;
begin
  if (MaxInstructions <= 0) or (FCPU.Ticks >= Deadline) then
    Exit(0);
  var Remaining := MaxInstructions;
  var Field := FVideo.FrameNumber;
  if not FTimingReady then
    StartTiming;
  FTimingActive := True;
  try
    repeat
      var Clock := FCPU.Ticks;
      DispatchTiming(Clock);
      SampleInterrupts;
      if (Remaining <= 0) or (Clock >= Deadline) or (StopAtVideoField and (FVideo.FrameNumber <> Field)) then
        Break;
      Dec(Remaining, FCPU.RunUntil(Min(Deadline, FTiming.NextDeadline(Clock)), Remaining));
    until False;
    AdvanceVideo(FCPU.Ticks);
    FGXInterrupts := FGX.Interrupts;
    SampleInterrupts;
    Result := MaxInstructions - Remaining;
  finally
    FTimingActive := False;
  end;
end;

procedure TGameCubeMachine.UpdatePad(Port: Integer; const State: TGameCubePadState; Device: TGameCubeControllerKind);
begin
  FSerial.UpdatePad(Port, State, FCPU.Ticks, Device);
end;

procedure TGameCubeMachine.UpdateKeyboard(Port: Integer; const Keys: TGameCubeKeyboardKeys);
begin
  FSerial.UpdateKeyboard(Port, Keys, FCPU.Ticks);
end;

procedure TGameCubeMachine.ConnectJoyBus(Port: Integer; const Device: IGameCubeJoyBusDevice);
begin
  FSerial.ConnectJoyBus(Port, Device);
end;

procedure TGameCubeMachine.ResetMotorSample;
begin
  FSerial.ResetMotorSample(FCPU.Ticks);
end;

function TGameCubeMachine.TakeMotorSample: TGameCubeMotorSample;
begin
  Result := FSerial.TakeMotorSample(FCPU.Ticks);
end;

function TGameCubeMachine.Scanout(out Width, Height: Integer; out Pixels: TArray<TAlphaColor>): Boolean;
begin
  var Layout: TGameCubeScanout;
  Result := FVideo.DescribeScanout(FMemory.Size, Layout);
  Width := Layout.Width;
  Height := Layout.Height;
  Pixels := nil;
  if Result then
  begin
    var Frame := BuildDisplayFrame(Layout, False);
    Pixels := Frame.Pixels;
  end
  else
    FGX.SynchronizeFifo;
end;

function TGameCubeMachine.ReadAchievementMemory(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal;
begin
  FGX.SynchronizeFifo;
  if (Buffer = nil) or (Address >= GC_MEM1_SIZE) then
    Exit(0);
  Result := GC_MEM1_SIZE - Address;
  if Count < Result then
    Result := Count;
  if Result <> 0 then
  begin
    AccessRAM(Address, Result);
    Move((FRAMBase + Address)^, Buffer^, Result);
  end;
end;

procedure TGameCubeMachine.SerializeState(State: TStateArchive);
begin
  FGX.SynchronizeFifo;
  {$IFDEF VULKAN_PRESENT}
  FGX.ResolveMemoryCopy;
  {$ENDIF}
  State.Field(FLockedCache, SizeOf(FLockedCache));
  State.Field(FBootEntry, SizeOf(FBootEntry));
  State.Field(FPIMask, SizeOf(FPIMask));
  State.Field(FPICause, SizeOf(FPICause));
  State.Field(FPIReset, SizeOf(FPIReset));
  State.Field(FMIRanges, SizeOf(FMIRanges));
  State.Field(FMIProtection, SizeOf(FMIProtection));
  State.Field(FMIMask, SizeOf(FMIMask));
  State.Field(FMICause, SizeOf(FMICause));
  State.Field(FMIAddress, SizeOf(FMIAddress));
  if State.Loading then
    UpdateMIPageAccess;
  {$IFDEF VULKAN_PRESENT}
  if State.Loading then
    Inc(FRAMVersions.Global);
  {$ENDIF}
  State.Field(FMemory.Data[0], FMemory.Size);
  FCPU.SerializeState(State);
  FVideo.SerializeState(State);
  FDrive.SerializeState(State);
  FSerial.SerializeState(State);
  if State.Loading then
    ResetMotorSample;
  FDSP.SerializeState(State);
  FEXI.SerializeState(State);
  FGX.SerializeState(State);
  if State.Version >= 14 then
  begin
    State.Field(FTimingReady, SizeOf(FTimingReady));
    FTiming.SerializeState(State, FCPU.Ticks);
  end
  else if State.Loading then
  begin
    FTimingReady := False;
    FTiming.Clear;
  end;
  if State.Version >= 19 then
    State.Field(FPendingPixelFlags, SizeOf(FPendingPixelFlags))
  else if State.Loading then
    FPendingPixelFlags := 0;
  if State.Loading then
  begin
    FVideoClock := FCPU.Ticks;
    if FTimingReady then
      FGX.PixelEvent := PostPixelEvent
    else
      FGX.PixelEvent := nil;
    FGX.ConfigureFifoTiming(FTimingReady, State.Version >= 18, FVideoClock);
    FGXInterrupts := FGX.Interrupts;
    if State.Version = 14 then
    begin
      ScheduleSerial;
      ScheduleEXI(FCPU.Ticks);
    end;
  end;
end;

end.

