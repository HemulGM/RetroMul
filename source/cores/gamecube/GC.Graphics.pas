unit GC.Graphics;

interface

{$I ..\..\Core.Definitions.Inc}

uses
  Core.Storage.Types, System.Classes, System.Generics.Collections, System.Math,
  System.SyncObjs, System.SysUtils, GC.Raster, GC.GX.Backend, Core.Snapshots,
  HW.JIT, GC.Video, GC.Memory.Types, GC.Gekko.Bus;

type
  EGameCubeGX = GC.Raster.EGameCubeGX;

  PGXAttribute = ^TGXAttribute;

  TGXAttribute = record
    Mode, Count, Kind, ElementSize, Fraction, Indices: Integer;
  end;

  TGXVector = TGXXFVector;

  TGXPixelEvent = procedure(Clock, CyclesIntoFuture: UInt64; Flags: Cardinal) of object;

const
  GXPublishToken = $10000;
  GXTokenInterrupt = $20000;
  GXFinishInterrupt = $40000;
  GXFifoTimeSlot = 1000;

type
  TGameCubeGX = class
  private
    type
      TGatherBurst = array[0..31] of Byte;

      TVertexRegisters = array[0..255] of Cardinal;

      TVertexAttributes = array[0..11] of TGXAttribute;

      TFifoParser = record
        Opcode, VertexIndex: Byte;
        Parameter, ListAddress: Cardinal;
        BPMask, TLUTSource, TLUTLoad: Cardinal;
        PEValues: array[0..2] of Cardinal;
        CopySize, CopyBase, CopyStride, CopyControl: Cardinal;
        Pending, VertexBytes, XFBytes, DrawClocks: Integer;
        InlineVertices: Boolean;
      end;

      TPreparedPixelEvent = record
        Flags: Cardinal;
        Delay, Clocks: UInt64;
      end;

      TFifoWorker = class(TThread)
      private
        type
          TFifoInput = record
            Publish, DecodeOnly, PixelPrepared: Boolean;
            FirstOp, LimitOp: Integer;
            Clock: UInt64;
            ExceptionMask: TArithmeticExceptionMask;
            RoundMode: TRoundingMode;
            Burst: TGatherBurst;
            Prepared, Snapshot: TBytes;
          end;
      private
        FOwner: TGameCubeGX;
        FWake, FDone: TEvent;
        FProduced: Int64;
        FForcedThrough, FClockBalance: Int64;
        FClocked: Integer;
        FProducerWaiting: Integer;
        FQueue: TArray<TFifoInput>;
        FConsumed: Int64;
        FWorkerWaiting, FDecoderActive: Integer;
        FError: TObject;
        FStarted: Boolean;
        procedure Wake;
        function CanConsume(Ticket: Int64): Boolean;
        procedure WaitForConsumption(Ticket: Int64);
        procedure Drain(Through: Int64 = High(Int64));
      protected
        procedure Execute; override;
      public
        constructor Create(Owner: TGameCubeGX);
        destructor Destroy; override;
        procedure Enqueue(Burst: PByte; const Prepared, Snapshot: TBytes; DecodeOnly: Boolean = False; PixelPrepared: Boolean = False);
        function CaughtUp: Boolean; inline;
        procedure ConfigureClock(Enabled: Boolean; Balance: Int64);
        function AdvanceClock(Clocks: Int64): UInt64;
        procedure Finish;
      end;

      TVertexFetch = record
        Index, Offset, ComponentSize, NormalFraction: Integer;
        ArrayBase, ArrayStride: Cardinal;
      end;

      TVertexFormat = packed record
        VCDLow, VCDHigh, VAT0, VAT1, VAT2: Cardinal;
        TexGenerators: Integer;
      end;

      TScanFormat = record
        VCDLow, VCDHigh, VAT0, VAT1, VAT2: Cardinal;
        Stride: Integer;
        InlineVertices, Valid: Boolean;
      end;

      PGXRawVertex = ^TGXRawVertex;

      TVertexLoadContext = record
        Input, Output, RAM: Pointer;
        Count: Integer;
        RAMSize: Cardinal;
        ArrayBase, ArrayStride: array[0..11] of Cardinal;
        PositionMatrix: Integer;
        Defaults: TGXRawVertex;
      end;
  private
    FRAM: TGameCubeRAM;
    FRaster: TGXBackend;
    FPI: array[0..2] of Cardinal;
    FCP: array[0..63] of Word;
    FPE: array[0..63] of Word;
    FBP: array[0..255] of Cardinal;
    FVertex: TVertexRegisters;
    FXF: TGXXFRegisters;
    FGather: packed record
      Burst: TGatherBurst;
      Spill: array[0..7] of Byte;
    end;
    FGatherCount: Integer;
    // Immutable until the next fence. A line index names its latest CPU
    // value, including writes that the decoder has not reached yet.
    FOpAddress: TArray<Cardinal>;
    FOpData: TArray<TGatherBurst>;
    FLatest: TArray<Word>;
    FWrittenPages: TBytes;
    FOpCount, FPublishedOps: Integer;
    FWorkerCopies: TGameCubeRAMRange;
    FWorkerRegions: array[0..15] of TGameCubeRAMRange;
    FWorkerRegionCount: Integer;
    FXFBPrefetch: TGatherBurst;
    FXFBPrefetched: Boolean;
    FFifoWorker: TFifoWorker;
    FFifoDeterministic, FFifoProducerActive, FParallelFifo: Boolean;
    FTimedFifo, FClockedWorker, FCountFifoCycles, FRestoredWorkerClocked: Boolean;
    FFifoCycles, FDecodeStartCycles, FCPUClockBalance, FRestoredFifoBalance: Int64;
    FWorkerClock: UInt64;
    FWorkerMinDistance, FWorkerMaxDistance, FFifoClockPercent: Integer;
    FCommandIRQ: Integer;
    FFifoProducerParser: TFifoParser;
    FFifoProducerRegisters: TVertexRegisters;
    // The timing scan has its own register image, independent of the decoder.
    FScanFormats: array[0..7] of TScanFormat;
    FFifoSnapshot: TBytes;
    FFifoSnapshotOffset: Integer;
    FFifoInFlight, FPixelEventsPrepared: Boolean;
    FQueuedVertexBytes: Integer;
    FFifoRAMFirst, FFifoRAMLimit: Cardinal;
    {$IFDEF VULKAN_PRESENT}
    FPendingEFBCopy: PGameCubeRAMRange;
    {$ENDIF}
    FOpcode, FVertexIndex: Byte;
    FPendingWord, FDisplayAddress, FXFAddress, FXFRemaining: Cardinal;
    FBytesPending, FDisplayDepth: Integer;
    FToken, FPipeMasks: Word;
    FInputClock, FDecodeClock: UInt64;
    FPixelEvent: TGXPixelEvent;
    FTokenIRQ, FFinishIRQ: Boolean;
    FDrawVertices: TArray<TGXRasterVertex>;
    FRawVertices: TArray<TGXRawVertex>;
    FWaitForFanXF: Boolean;
    FStripRunInput: array[0..8191] of Byte;
    FStripRunRaw: TArray<TGXRawVertex>;
    FStripRunVertices: TArray<TGXRasterVertex>;
    FDeferredXF: TGXXFRegisters;
    FDeferredVertexCount: Integer;
    FDeferredXFSaved: Boolean;
    FDeferXF: Boolean;
    FDrawBuffer: array[0..255] of Byte;
    FAttributes: TVertexAttributes;
    FMatrixFlags: Cardinal;
    FVertexFetch: array[0..11] of TVertexFetch;
    FVertexFetchCount, FVertexColorCount, FTexGeneratorCount: Integer;
    FPositionMatrix: Integer;
    FTextureMatrices, FMatrixOffsets: array[0..7] of Integer;
    FNeedsEmbossNormals: Boolean;
    FDrawPos, FDrawSize, FVerticesLeft: Integer;
    FVertexJitEnabled, FVertexSpanSafe: Boolean;
    FVertexRAMFirst, FVertexRAMLimit: Cardinal;
    FVertexJit: TJitAsm;
    FVertexLoaders: TDictionary<TVertexFormat, Pointer>;
    FVertexCode: Pointer;
    FVertexPlanValid: Boolean;
    FVertexPlanVAT: Byte;
    FVertexLoad: TVertexLoadContext;
    class function VertexLayout(const Registers: TVertexRegisters; VATIndex: Integer; out Attributes: TVertexAttributes; out MatrixFlags: Cardinal): Integer; static;
    procedure StartDraw;
    procedure PreserveDeferredXF; inline;
    procedure PrepareVertexFetch;
    procedure PrepareVertexLoader(const Format: TVertexFormat);
    function CompileVertexLoader: Pointer;
    function LoadNativeVertices(Data: PByte; Count: Integer; ReadAddress: Cardinal): Integer;
    {$IFDEF VULKAN_PRESENT}
    function VertexReadsPendingEFB(ReadAddress, Count: Cardinal): Boolean;
    function IndexedVerticesPending(Data: PByte; Count: Integer): Boolean;
    {$ENDIF}
    function LightGain(const Registers: TGXXFRegisters; Control: Cardinal; Index: Integer; const Position, Normal: TGXVector): Single;
    function LitColor(const Registers: TGXXFRegisters; Channel: Integer; VertexColor: Cardinal; const Position, Normal: TGXVector): Cardinal;
    function DecodeVertex: TGXRawVertex;
    function TransformVertex(const Raw: TGXRawVertex; const Registers: TGXXFRegisters): TGXRasterVertex;
    procedure MaterializeVertices(Count: Integer; const Registers: TGXXFRegisters);
    procedure FinishDraw;
    function TryDrawTriangleRun(Data, Tail: PByte; ReadAddress: Cardinal): Integer;
    procedure MaterializeStripRun(Count: Integer; const Registers: TGXXFRegisters);
    procedure CompleteDrawVertex;
    function FifoRegister(Offset: Cardinal): Cardinal; inline;
    procedure SetFifoRegister(Offset, Value: Cardinal); inline;
    function FifoAtBreakpoint: Boolean;
    function NextPointer(Address, First, Last: Cardinal): Cardinal;
    procedure ConsumeFifo(Latched: PByte = nil; LatchedAddress: Cardinal = 0; const Prepared: TBytes = nil);
    function VertexFifoSpan(ReadAddress, MaxBytes: Cardinal): Cardinal; inline;
    procedure StoreGather(Address: Cardinal; const Burst: TGatherBurst); inline;
    procedure FlushGather;
    procedure PublishGather(const Burst: TGatherBurst; Decode: Boolean = True);
    procedure PrefetchBeforeDisplayCopy;
    procedure DiscardPartialFifoCommand;
    procedure QueueFifoInput(Burst: PByte);
    function RunFifoOnCPU(Clock, Clocks: UInt64): UInt64;
    procedure SynchronizeProducerRegisters; inline;
    procedure SynchronizeCPRegister(Clock: UInt64);
    procedure PreprocessFifo(out Prepared, Snapshot: TBytes; out Pixel: TPreparedPixelEvent);
    function FifoParser: TFifoParser;
    function ScanFifo(Data: PByte; Size, Depth: Integer; var State: TFifoParser; var Registers: TVertexRegisters; var Snapshot: TBytes; var Used: Integer; var Pixel: TPreparedPixelEvent; PublishAhead: Boolean; TimingOnly: Boolean = False): Boolean;
    function TryPublishPreparedBurst: Boolean;
    procedure PublishBatch;
    procedure ExecuteBatch(First, Limit: Integer);
    function TryParallelBurst(Address: Cardinal): Boolean;
    function ReserveTextureCopy(const State: TFifoParser): Boolean;
    function WorkerCopyTouches(Address, Count: Cardinal): Boolean; inline;
    function PendingWrites(Address, Count: Cardinal): Boolean;
    function TryQueueTimedBurst(const Burst: TGatherBurst): Boolean;
    function CanAdvanceFifoProducer: Boolean;
    procedure DecodePreparedBurst(const Burst: TGatherBurst);
    procedure PublishPreparedPixel(const Pixel: TPreparedPixelEvent);
    function TakeFifoSnapshot(Size: Cardinal): PByte;
    procedure UpdateFifoReadAllowance;
    procedure StartCommand(Opcode: Byte);
    procedure ConsumeCommands(Data: PByte; Count: Integer; ReadAddress: Cardinal);
    procedure ParseWord(Value: Cardinal);
    procedure LoadIndexedXF(Value: Cardinal);
    function FifoWatermarkStatus: Word;
    procedure PublishCommandInterrupt;
    function CommandInterrupts: Cardinal;
    procedure PublishPixelEvent(Flags: Cardinal);
    procedure WriteBP(Value: Cardinal);
  public
    procedure SerializeState(State: TStateArchive);
    constructor Create(const RAM: TGameCubeRAM; VulkanTextures: Boolean = False; const ShaderStorage: IStorage = nil; const ShaderTitle: string = ''; Backend: TGXBackend = nil);
    destructor Destroy; override;
    {$IFDEF VULKAN_PRESENT}
    procedure ConfigureDisplay(const Display: IGXDisplayDevice; PendingMemoryCopy: PGameCubeRAMRange = nil; RAMVersions: PGameCubeRAMVersions = nil);
    procedure PrepareShaders;
    procedure ResolveMemoryCopy;
    procedure AccessRAM(Address, Count: Cardinal);
    function PendingCopyTouches(Address, Count: Cardinal): Boolean;
    {$ENDIF}
    function BuildDisplayFrame(const Layout: TGameCubeScanout; Direct: Boolean): TGXScanoutFrame;
    function VulkanTextureDecodes: UInt64;
    function VulkanPointDraws: UInt64;
    function VulkanEFBTextureHits: UInt64;
    function VulkanGeometryDraws: UInt64;
    function VulkanHardwareDraws: UInt64;
    function VulkanVertexDraws: UInt64;
    function VulkanXFDraws: UInt64;
    procedure Reset;
    procedure SynchronizeFifo;
    procedure ResetWriteGatherPipe;
    procedure AbortFIFO;
    function ReadPI(Index: Integer): Cardinal;
    procedure WritePI(Index: Integer; Value: Cardinal);
    function ReadCP(Offset: Cardinal; Clock: UInt64 = 0): Word;
    procedure WriteCP(Offset: Cardinal; Value: Word; Clock: UInt64 = 0);
    procedure AcceptPixelEvent(Flags: Cardinal);
    function PixelInterrupts: Cardinal;
    function AdvanceFifo(Clock, CyclesLate: UInt64; Clocks: UInt64 = 0): UInt64;
    procedure ConfigureFifoTiming(Enabled, Restored: Boolean; Clock: UInt64);
    function SampleFifoInterrupts: Cardinal;
    function PublishedCommandInterrupt: Cardinal; inline;
    procedure BeginFifoSlice(Clock: UInt64);
    function ReadPE(Offset: Cardinal): Word;
    procedure WritePE(Offset: Cardinal; Value: Word);
    function ReadEFB(Address: Cardinal): Cardinal;
    procedure WriteEFB(Address, Value: Cardinal);
    procedure NativeGatherPipe(out Buffer: PByte; out Count: PInteger; out Capacity: Cardinal);
    procedure CommitGatherPipe(Clock: UInt64);
    function WritePipe(Value: Cardinal; Size: Integer; Clock: UInt64 = 0): Boolean;
    function Interrupts: Cardinal;
    function TrySynchronizeFifo(ForRAMAccess: Boolean = False): Boolean; inline;
    procedure SynchronizeFifoRead(Address, Count: Cardinal); inline;
    procedure SynchronizeFifoWrite; inline;
    property PixelEvent: TGXPixelEvent read FPixelEvent write FPixelEvent;
    function ResolvingCopies: Boolean; inline;
    function BufferedLine(Address: Cardinal): PByte;
    function BufferStore(Address, Value, Size: Cardinal): Boolean;
    function BufferWrite(Address: Cardinal; Data: PByte): Boolean;
    property ParallelFifo: Boolean read FParallelFifo;
    property TimedFifo: Boolean read FTimedFifo;
    property ClockedWorker: Boolean read FClockedWorker;
    property DeterministicFifo: Boolean read FFifoDeterministic;
  end;

implementation

uses
  GC.Disc;

const
  FIFOBase = $20;
  FIFOEnd = $24;
  FIFOHighWater = $28;
  FIFOLowWater = $2C;
  FIFODistance = $30;
  FIFOWrite = $34;
  FIFORead = $38;
  FIFOBreakpoint = $3C;
  FIFOAddressMask = $03FFFFE0;
  FIFOLatched = High(Cardinal);
  CPReadEnable = $01;
  CPBreakpointEnable = $02;
  CPLink = $10;
  CPBreakpointInterrupt = $20;
  CPOver = $01;
  CPUnder = $02;
  CPReadIdle = $04;
  CPCommandIdle = $08;
  CPBreakpointHit = $10;
  PEIRQToken = $04;
  PEIRQFinish = $08;

const
  // Publish contiguous slices of the same arena. The one-based forwarding
  // index remains valid until Finish, even after the consumer passes a job.
  ParallelBatchSize = 64;
  ParallelArenaSize = 32768; // One-based offsets must fit in FLatest (Word).
  DefaultGXWorkerMinDistance = -200000;
  DefaultGXWorkerMaxDistance = 200000;

constructor TGameCubeGX.TFifoWorker.Create(Owner: TGameCubeGX);
begin
  FOwner := Owner;
  // Both rings are powers of two. Capacity for the whole arena keeps
  // a slow draw from blocking publication of the next batch.
  if Owner.FParallelFifo then
    SetLength(FQueue, ParallelArenaSize div ParallelBatchSize)
  else
    SetLength(FQueue, 64);
  FWake := TEvent.Create(nil, False, False, '');
  FDone := TEvent.Create(nil, False, False, '');
  inherited Create(False);
  FStarted := True;
end;

destructor TGameCubeGX.TFifoWorker.Destroy;
begin
  if FStarted then
  begin
    Terminate;
    FWake.SetEvent;
    WaitFor;
  end;
  FError.Free;
  FDone.Free;
  FWake.Free;
  inherited;
end;

procedure TGameCubeGX.TFifoWorker.Enqueue(Burst: PByte; const Prepared, Snapshot: TBytes; DecodeOnly, PixelPrepared: Boolean);
begin
  var Ticket := FProduced;
  if Ticket - TInterlocked.Read(FConsumed) >= Length(FQueue) then
    WaitForConsumption(Ticket - Length(FQueue) + 1);
  var Slot := Integer(Ticket and High(FQueue));
  FQueue[Slot].Publish := Burst <> nil;
  FQueue[Slot].DecodeOnly := DecodeOnly;
  FQueue[Slot].PixelPrepared := PixelPrepared;
  FQueue[Slot].Clock := FOwner.FInputClock;
  if FOwner.FParallelFifo and FOwner.FTimedFifo then
  begin
    FQueue[Slot].FirstOp := FOwner.FPublishedOps;
    FQueue[Slot].LimitOp := FOwner.FOpCount;
    FOwner.FPublishedOps := FOwner.FOpCount;
  end;
  FQueue[Slot].Prepared := Prepared;
  FQueue[Slot].Snapshot := Snapshot;
  FQueue[Slot].ExceptionMask := GetExceptionMask;
  FQueue[Slot].RoundMode := GetRoundMode;
  if Burst <> nil then
    Move(Burst^, FQueue[Slot].Burst[0], SizeOf(TGatherBurst));
  TInterlocked.Exchange(FProduced, Ticket + 1);
  Wake;
end;

procedure TGameCubeGX.TFifoWorker.Wake;
begin
  if (FWorkerWaiting <> 0) and (TInterlocked.Exchange(FWorkerWaiting, 0) <> 0) then
    FWake.SetEvent;
end;

function TGameCubeGX.TFifoWorker.CanConsume(Ticket: Int64): Boolean;
begin
  Result := (Ticket < TInterlocked.Read(FProduced)) and
    ((TInterlocked.CompareExchange(FClocked, 0, 0) = 0) or
    (Ticket < TInterlocked.Read(FForcedThrough)) or
    (TInterlocked.Read(FClockBalance) >= FOwner.FWorkerMinDistance));
end;

procedure TGameCubeGX.TFifoWorker.ConfigureClock(Enabled: Boolean; Balance: Int64);
begin
  TInterlocked.Exchange(FClockBalance, Balance);
  TInterlocked.Exchange(FClocked, Ord(Enabled));
  Wake;
end;

function TGameCubeGX.TFifoWorker.AdvanceClock(Clocks: Int64): UInt64;
begin
  var Balance := TInterlocked.Add(FClockBalance, Clocks);
  var Previous := Balance - Clocks;
  if CaughtUp and (Previous >= 0) then
  begin
    TInterlocked.Exchange(FClockBalance, 0);
    Exit(0);
  end;
  if Balance < FOwner.FWorkerMinDistance then
    Exit(UInt64(FOwner.FWorkerMinDistance - Balance) + GXFifoTimeSlot);
  if Previous < FOwner.FWorkerMinDistance then
    Wake;
  // A FIFO fence uses a ticket and can drain even while the decoder is ahead.
  if not CaughtUp and (Balance >= FOwner.FWorkerMaxDistance) then
  begin
    TInterlocked.Exchange(FProducerWaiting, 1);
    try
      while not CaughtUp and (TInterlocked.Read(FClockBalance) >= FOwner.FWorkerMaxDistance) do
        if FDone.WaitFor(INFINITE) <> wrSignaled then
          raise EGameCubeGX.Create('GameCube FIFO timing wait failed');
    finally
      TInterlocked.Exchange(FProducerWaiting, 0);
    end;
  end;
  Result := GXFifoTimeSlot;
end;

procedure TGameCubeGX.TFifoWorker.WaitForConsumption(Ticket: Int64);
begin
  if TInterlocked.Read(FConsumed) >= Ticket then
    Exit;
  TInterlocked.Exchange(FForcedThrough, Ticket);
  // A clocked decoder can be waiting for guest cycles. Offer the work to
  // the CPU immediately so a fence does not spin waiting for those cycles.
  if (FOwner.FParallelFifo and FOwner.FTimedFifo) or (TInterlocked.CompareExchange(FClocked, 0, 0) <> 0) then
    Drain(Ticket)
  else
    for var Spin := 0 to 15 do
    begin
      if TInterlocked.Read(FConsumed) >= Ticket then
        Exit;
      TThread.SpinWait(1);
    end;
  if FOwner.FParallelFifo then
    for var Spin := 0 to 511 do
    begin
      if TInterlocked.Read(FConsumed) >= Ticket then
        Exit;
      TThread.SpinWait(1);
    end;
  if TInterlocked.Read(FConsumed) >= Ticket then
    Exit;
  TInterlocked.Exchange(FProducerWaiting, 1);
  Wake;
  try
    // Recheck after announcing the wait so a completion cannot be missed.
    while TInterlocked.Read(FConsumed) < Ticket do
      if FDone.WaitFor(INFINITE) <> wrSignaled then
        raise EGameCubeGX.Create('GameCube FIFO completion wait failed');
  finally
    TInterlocked.Exchange(FProducerWaiting, 0);
  end;
end;

function TGameCubeGX.TFifoWorker.CaughtUp: Boolean;
begin
  Result := TInterlocked.Read(FConsumed) = FProduced;
end;

procedure TGameCubeGX.TFifoWorker.Finish;
begin
  WaitForConsumption(FProduced);
  var Error := FError;
  if Error <> nil then
  begin
    FError := nil;
    raise Error;
  end;
end;

procedure TGameCubeGX.TFifoWorker.Drain(Through: Int64);
begin
  if TInterlocked.CompareExchange(FDecoderActive, 1, 0) <> 0 then
    Exit;
  var OnProducer := Through <> High(Int64);
  var ExceptionMask: TArithmeticExceptionMask := [];
  var RoundMode := rmNearest;
  if OnProducer then
  begin
    ExceptionMask := GetExceptionMask;
    RoundMode := GetRoundMode;
  end;
  try
    var ReadTicket := FConsumed;
    repeat
      var Ready := Min(TInterlocked.Read(FProduced), Through);
      if (ReadTicket >= Ready) or not CanConsume(ReadTicket) then
        Exit;
      while (ReadTicket < Ready) and CanConsume(ReadTicket) and not Terminated do
      begin
        var Slot := Integer(ReadTicket and High(FQueue));
        // A failure is surfaced at the next fence. Discard later inputs so
        // they cannot change guest state after the failing transaction.
        if FError = nil then
        try
          SetExceptionMask(FQueue[Slot].ExceptionMask);
          SetRoundMode(FQueue[Slot].RoundMode);
          var CountCycles := TInterlocked.CompareExchange(FClocked, 0, 0) <> 0;
          if not FOwner.FTimedFifo then
          begin
            FOwner.FDecodeClock := FQueue[Slot].Clock;
            FOwner.FFifoCycles := 0;
            FOwner.FDecodeStartCycles := 0;
            FOwner.FCountFifoCycles := CountCycles;
          end;
          if FQueue[Slot].Publish and not FQueue[Slot].DecodeOnly then
            FOwner.PublishGather(FQueue[Slot].Burst)
          else
          begin
            FOwner.FFifoSnapshot := FQueue[Slot].Snapshot;
            FOwner.FFifoSnapshotOffset := 0;
            FOwner.FPixelEventsPrepared := FQueue[Slot].PixelPrepared;
            try
              if FOwner.FParallelFifo and FOwner.FTimedFifo then
                FOwner.ExecuteBatch(FQueue[Slot].FirstOp, FQueue[Slot].LimitOp)
              else if FQueue[Slot].DecodeOnly then
                FOwner.DecodePreparedBurst(FQueue[Slot].Burst)
              else
                FOwner.ConsumeFifo(nil, 0, FQueue[Slot].Prepared);
            finally
              FOwner.FPixelEventsPrepared := False;
              FOwner.FFifoSnapshot := nil;
              FOwner.FFifoSnapshotOffset := 0;
            end;
          end;
          if not FQueue[Slot].DecodeOnly then
            FOwner.PublishCommandInterrupt;
        except
          FError := AcquireExceptionObject;
        end;
        if TInterlocked.CompareExchange(FClocked, 0, 0) <> 0 then
        begin
          TInterlocked.Add(FClockBalance, FOwner.FFifoCycles * 100 div FOwner.FFifoClockPercent);
          FOwner.FCountFifoCycles := False;
        end;
        FQueue[Slot].Prepared := nil;
        FQueue[Slot].Snapshot := nil;
        Inc(ReadTicket);
        TInterlocked.Exchange(FConsumed, ReadTicket);
        // A timed producer needs only its target ticket. Waking it after
        // every intermediate batch just sends it back to sleep.
        if (FProducerWaiting <> 0) and
          (not FOwner.FParallelFifo or (ReadTicket >= TInterlocked.Read(FForcedThrough))) then
          FDone.SetEvent;
      end;
    until Terminated;
  finally
    if OnProducer then
    begin
      SetExceptionMask(ExceptionMask);
      SetRoundMode(RoundMode);
    end;
    TInterlocked.Exchange(FDecoderActive, 0);
  end;
end;

procedure TGameCubeGX.TFifoWorker.Execute;
begin
  while not Terminated do
  begin
    Drain;
    // Cover adjacent write-gather bursts, then let the event wake the
    // worker while Gekko is busy with the next batch.
    for var Spin := 0 to 63 + 128 * Ord(FOwner.FParallelFifo) do
    begin
      if CanConsume(TInterlocked.Read(FConsumed)) then
        Break;
      TThread.SpinWait(1);
    end;
    if not CanConsume(TInterlocked.Read(FConsumed)) then
    begin
      TInterlocked.Exchange(FWorkerWaiting, 1);
      // The producer may have filled the queue between Drain and the wait.
      if not Terminated and not CanConsume(TInterlocked.Read(FConsumed)) then
        FWake.WaitFor(INFINITE);
      TInterlocked.Exchange(FWorkerWaiting, 0);
    end;
  end;
end;

procedure TGameCubeGX.QueueFifoInput(Burst: PByte);
begin
  var Prepared, Snapshot: TBytes;
  var Pixel := Default(TPreparedPixelEvent);
  if (Burst = nil) and FFifoDeterministic and (FQueuedVertexBytes < SizeOf(TGatherBurst)) then
    PreprocessFifo(Prepared, Snapshot, Pixel);
  PublishPreparedPixel(Pixel);
  // Only a continuation strictly inside the same draw can avoid the RAM
  // fence. Its only MEM1 write is the publication of this FIFO burst.
  if (Burst <> nil) and (FQueuedVertexBytes > SizeOf(TGatherBurst)) then
    Dec(FQueuedVertexBytes, SizeOf(TGatherBurst))
  else
    FQueuedVertexBytes := 0;
  FFifoWorker.Enqueue(Burst, Prepared, Snapshot, False, (Pixel.Flags <> 0) and Assigned(FPixelEvent));
  FFifoInFlight := True;
end;

function TGameCubeGX.CanAdvanceFifoProducer: Boolean;
begin
  Result := False;
  if (FCP[1] and (CPReadEnable or CPBreakpointEnable or CPLink) <> (CPReadEnable or CPLink)) or
    (FifoRegister(FIFODistance) <> 0) then
    Exit;
  var First := FPI[0];
  var Last := FPI[1];
  if (First > Last) or (UInt64(Last) + SizeOf(TGatherBurst) > UInt64(FRAM.Size)) or
    (FPI[2] < First) or (FPI[2] > Last) or (FPI[2] <> FifoRegister(FIFORead)) or
    (First <> FifoRegister(FIFOBase) and FIFOAddressMask) or
    (Last <> FifoRegister(FIFOEnd) and FIFOAddressMask) then
    Exit;
  FFifoRAMFirst := First;
  FFifoRAMLimit := Last + SizeOf(TGatherBurst);
  Result := True;
end;

procedure TGameCubeGX.UpdateFifoReadAllowance;
begin
  FQueuedVertexBytes := 0;
  {$IFDEF VULKAN_PRESENT}
  // A continuation that fetches indexed vertices can publish a pending copy.
  if (FPendingEFBCopy <> nil) and (FPendingEFBCopy^.Limit <> 0) then
    Exit;
  {$ENDIF}
  if (FOpcode in [$80..$BF]) and (FBytesPending = 0) and (FVerticesLeft <> 0) and CanAdvanceFifoProducer then
    FQueuedVertexBytes := FVerticesLeft * FDrawSize - FDrawPos;
end;

function TGameCubeGX.ResolvingCopies: Boolean;
begin
  Result := FFifoInFlight and FParallelFifo and FTimedFifo;
end;

procedure TGameCubeGX.SynchronizeFifoRead(Address, Count: Cardinal);
begin
  if not FFifoInFlight or FFifoProducerActive then
    Exit;
  if FParallelFifo and FTimedFifo then
  begin
    // Include both the initial snapshot and all texture destinations
    // reserved since then. Do not read the worker's live list.
    if not WorkerCopyTouches(Address, Count) and not PendingWrites(Address, Count) then
      Exit;
  end
  else if (FQueuedVertexBytes <> 0) and
    ((Address >= FFifoRAMLimit) or (UInt64(Address) + Count <= FFifoRAMFirst)) then
    Exit;
  SynchronizeFifo;
end;

procedure TGameCubeGX.SynchronizeFifoWrite;
begin
  // The producer has already published the burst and captured its MEM1 inputs.
  if not FFifoProducerActive then
    SynchronizeFifo;
end;

procedure TGameCubeGX.SynchronizeFifo;
begin
  if FFifoInFlight then
  begin
    try
      // Finish the unpublished tail here. It cannot overlap Gekko past
      // this fence, and publishing it would only wake the worker to wait.
      FFifoWorker.Finish;
      if FPublishedOps < FOpCount then
      begin
        FPixelEventsPrepared := True;
        try
          ExecuteBatch(FPublishedOps, FOpCount);
        finally
          FPixelEventsPrepared := False;
        end;
      end;
    finally
      for var Index := 0 to FOpCount - 1 do
      begin
        var Address := FOpAddress[Index];
        if Address <> FIFOLatched then
        begin
          FLatest[Address shr 5] := 0;
          FWrittenPages[Address shr 12] := 0;
        end;
      end;
      FOpCount := 0;
      FPublishedOps := 0;
      FFifoProducerActive := False;
      FFifoInFlight := False;
    end;
    if not (FParallelFifo and FTimedFifo) then
      UpdateFifoReadAllowance;
  end;
end;

function TGameCubeGX.TrySynchronizeFifo(ForRAMAccess: Boolean): Boolean;
begin
  if not FFifoInFlight or (ForRAMAccess and FFifoProducerActive) then
    Exit(True);
  // A published batch may be complete while its successor is still being
  // filled. Native direct stores cannot bypass either group.
  if FOpCount <> 0 then
    Exit(False);
  Result := FFifoWorker.CaughtUp;
  if Result then
    SynchronizeFifo;
end;

constructor TGameCubeGX.Create(const RAM: TGameCubeRAM; VulkanTextures: Boolean; const ShaderStorage: IStorage; const ShaderTitle: string; Backend: TGXBackend);
begin
  inherited Create;
  FRAM := RAM;
  FRaster := Backend;
  if FRaster = nil then
    FRaster := CreateGXBackend(RAM, VulkanTextures, ShaderStorage, ShaderTitle);
  FVertexJitEnabled := JitSupported and
    (GetEnvironmentVariable('RETROMUL_GC_VERTEX_LOADER') <> '0');
  if RAM.Size <> 0 then
    FVertexLoad.RAM := @FRAM.Data[0];
  FVertexLoad.RAMSize := RAM.Size;
  FFifoDeterministic := GetEnvironmentVariable('RETROMUL_GC_FIFO_DETERMINISTIC') = '1';
  FWorkerMinDistance := Min(0, StrToIntDef(GetEnvironmentVariable('RETROMUL_GC_FIFO_MIN_DISTANCE'),
      DefaultGXWorkerMinDistance));
  FWorkerMaxDistance := Max(1, StrToIntDef(GetEnvironmentVariable('RETROMUL_GC_FIFO_MAX_DISTANCE'),
      DefaultGXWorkerMaxDistance));
  FFifoClockPercent := EnsureRange(StrToIntDef(GetEnvironmentVariable('RETROMUL_GC_FIFO_CLOCK_PERCENT'), 100), 1, 1000);
  var WorkerSetting := GetEnvironmentVariable('RETROMUL_GC_FIFO_WORKER');
  {$IF Defined(WIN64) and Defined(CPUX64)}
  // Gekko owns CP timing and forwards pending stores. The decoder owns
  // raster state and commits stores to MEM1 in the guest command order.
  if (WorkerSetting = '') and VulkanTextures and (Backend = nil) and not FFifoDeterministic then
  begin
    var ParallelSetting := GetEnvironmentVariable('RETROMUL_GC_PARALLEL_GX');
    FParallelFifo := (ParallelSetting = '1') or ((ParallelSetting = '') and (TThread.ProcessorCount >= 4));
    if FParallelFifo then
    begin
      SetLength(FOpAddress, ParallelArenaSize);
      SetLength(FOpData, ParallelArenaSize);
      SetLength(FLatest, (FRAM.Size + 31) shr 5);
      SetLength(FWrittenPages, (FRAM.Size + 4095) shr 12);
    end
    else
      WorkerSetting := '0';
  end;
  {$ENDIF}
  if WorkerSetting <> '0' then
  try
    FFifoWorker := TFifoWorker.Create(Self);
  except
    on E: EThread do
    begin
      FFifoWorker := nil;
      FParallelFifo := False;
    end;
  end;
end;

destructor TGameCubeGX.Destroy;
begin
  // An owner can release the machine between fields. Commit any stores
  // not yet handed to the worker before releasing the shared RAM.
  try
    if FOpCount <> 0 then
      SynchronizeFifo;
  finally
    FFifoWorker.Free;
    FVertexLoaders.Free;
    FVertexJit.Free;
    FRaster.Free;
    inherited;
  end;
end;

procedure TGameCubeGX.Reset;
begin
  SynchronizeFifo;
  ConfigureFifoTiming(False, False, 0);
  FCommandIRQ := 0;
  FFifoCycles := 0;
  FQueuedVertexBytes := 0;
  FVertexCode := nil;
  FVertexPlanValid := False;
  FRaster.Reset;
  FillChar(FPI, SizeOf(FPI), 0);
  FillChar(FCP, SizeOf(FCP), 0);
  FillChar(FPE, SizeOf(FPE), 0);
  FillChar(FBP, SizeOf(FBP), 0);
  FillChar(FVertex, SizeOf(FVertex), 0);
  FillChar(FXF, SizeOf(FXF), 0);
  FXF[$F0] := $3F800000;
  FXF[$F5] := $3F800000;
  FXF[$FA] := $3F800000;
  FXF[$5F4] := $3F800000;
  FXF[$5F9] := $3F800000;
  FXF[$5FE] := $3F800000;
  FGatherCount := 0;
  FOpcode := 0;
  FBytesPending := 0;
  FXFRemaining := 0;
  FDisplayDepth := 0;
  FToken := 0;
  FPipeMasks := 0;
  FTokenIRQ := False;
  FFinishIRQ := False;
  FBP[$4E] := $100;
  FBP[$53] := $595000;
  FBP[$54] := $000015;
  FBP[$FE] := $FFFFFF;
  FBP[$F3] := $3F0000;
  FBP[$F6] := 4;
  FBP[$F7] := 14;
end;

procedure TGameCubeGX.SynchronizeProducerRegisters;
begin
  // In timed parallel mode Gekko owns PI, CP, the gather pipe and PE
  // interrupts. The timing scan reserves texture writes and posts PE events.
  if not (FParallelFifo and FTimedFifo) then
    SynchronizeFifo;
end;

function TGameCubeGX.ReadPI(Index: Integer): Cardinal;
begin
  SynchronizeProducerRegisters;
  Result := FPI[Index];
end;

{$IFDEF VULKAN_PRESENT}
procedure TGameCubeGX.ConfigureDisplay(const Display: IGXDisplayDevice; PendingMemoryCopy: PGameCubeRAMRange; RAMVersions: PGameCubeRAMVersions);
begin
  SynchronizeFifo;
  FQueuedVertexBytes := 0;
  FPendingEFBCopy := PendingMemoryCopy;
  FWaitForFanXF := Display <> nil;
  FRaster.ConfigureDisplay(Display, PendingMemoryCopy, RAMVersions);
end;

procedure TGameCubeGX.PrepareShaders;
begin
  SynchronizeFifo;
  FRaster.PrepareShaders;
end;

procedure TGameCubeGX.ResolveMemoryCopy;
begin
  SynchronizeFifo;
  FRaster.ResolveMemoryCopy;
end;

function TGameCubeGX.PendingCopyTouches(Address, Count: Cardinal): Boolean;
begin
  // Only inspect the pending list when the decoder is idle.
  Result := FFifoInFlight or FRaster.PendingCopyTouches(Address, Count);
end;

procedure TGameCubeGX.AccessRAM(Address, Count: Cardinal);
begin
  SynchronizeFifo;
  FRaster.AccessRAM(Address, Count);
end;

{$ENDIF}

function TGameCubeGX.BuildDisplayFrame(const Layout: TGameCubeScanout; Direct: Boolean): TGXScanoutFrame;
begin
  SynchronizeFifo;
  Result := FRaster.BuildDisplayFrame(Layout, Direct);
end;

function TGameCubeGX.VulkanTextureDecodes: UInt64;
begin
  SynchronizeFifo;
  Result := FRaster.Statistics.TextureDecodes;
end;

function TGameCubeGX.VulkanEFBTextureHits: UInt64;
begin
  SynchronizeFifo;
  Result := FRaster.Statistics.EFBTextureHits;
end;

function TGameCubeGX.VulkanPointDraws: UInt64;
begin
  SynchronizeFifo;
  Result := FRaster.Statistics.PointDraws;
end;

function TGameCubeGX.VulkanGeometryDraws: UInt64;
begin
  SynchronizeFifo;
  Result := FRaster.Statistics.GeometryDraws;
end;

function TGameCubeGX.VulkanHardwareDraws: UInt64;
begin
  SynchronizeFifo;
  Result := FRaster.Statistics.HardwareDraws;
end;

function TGameCubeGX.VulkanVertexDraws: UInt64;
begin
  SynchronizeFifo;
  Result := FRaster.Statistics.VertexDraws;
end;

function TGameCubeGX.VulkanXFDraws: UInt64;
begin
  SynchronizeFifo;
  Result := FRaster.Statistics.XFDraws;
end;

procedure TGameCubeGX.WritePI(Index: Integer; Value: Cardinal);
begin
  SynchronizeProducerRegisters;
  FQueuedVertexBytes := 0;
  FPI[Index] := Value and $03FFFFE0;
end;

function TGameCubeGX.FifoRegister(Offset: Cardinal): Cardinal;
begin
  Result := FCP[Offset shr 1] or (Cardinal(FCP[(Offset shr 1) + 1]) shl 16);
end;

procedure TGameCubeGX.SetFifoRegister(Offset, Value: Cardinal);
begin
  FCP[Offset shr 1] := Word(Value);
  FCP[(Offset shr 1) + 1] := Word(Value shr 16);
end;

function TGameCubeGX.FifoAtBreakpoint: Boolean;
begin
  Result := (FCP[1] and CPBreakpointEnable <> 0) and
    ((FifoRegister(FIFORead) xor FifoRegister(FIFOBreakpoint)) and FIFOAddressMask = 0);
end;

procedure TGameCubeGX.ResetWriteGatherPipe;
begin
  SynchronizeProducerRegisters;
  FQueuedVertexBytes := 0;
  FGatherCount := 0;
end;

procedure TGameCubeGX.DiscardPartialFifoCommand;
begin
  FVertexCode := nil;
  FVertexPlanValid := False;
  FOpcode := 0;
  FBytesPending := 0;
  FXFRemaining := 0;
  FVerticesLeft := 0;
  FDeferXF := False;
  FDeferredVertexCount := 0;
  FDrawPos := 0;
end;

procedure TGameCubeGX.AbortFIFO;
begin
  SynchronizeFifo;
  ResetWriteGatherPipe;
  DiscardPartialFifoCommand;
  FCP[0] := FCP[0] and not Word(CPOver or CPUnder);
  FCP[1] := CPLink;
  FCP[8 shr 1] := 0;
  FCP[$0A shr 1] := 0;
  SetFifoRegister(FIFOHighWater, $03FFFFE0);
  SetFifoRegister(FIFOLowWater, 0);
end;

function TGameCubeGX.ReadCP(Offset: Cardinal; Clock: UInt64): Word;
begin
  if Offset in [0, FIFODistance + 2, FIFORead + 2] then
    SynchronizeCPRegister(Clock)
  else
    SynchronizeProducerRegisters;
  if Offset = 0 then
  begin
    Result := (FCP[0] and not Word(CPOver or CPUnder)) or FifoWatermarkStatus;
    if FifoRegister(FIFODistance) = 0 then
      Result := Result or CPReadIdle or CPCommandIdle;
    if FifoAtBreakpoint then
      Result := Result or CPBreakpointHit or CPReadIdle or CPCommandIdle;
  end
  else if Offset = $0E then
    Result := FToken
  else
    Result := FCP[Offset shr 1];
end;

procedure TGameCubeGX.WriteCP(Offset: Cardinal; Value: Word; Clock: UInt64);
begin
  if (Offset in [FIFODistance + 2, FIFORead + 2]) or
    ((Offset = 2) and (Value and CPReadEnable = 0) and (FCP[1] and CPReadEnable <> 0)) then
    SynchronizeCPRegister(Clock)
  else
    SynchronizeProducerRegisters;
  FInputClock := Clock;
  FQueuedVertexBytes := 0;
  case Offset of
    0:
      ;
    2:
      begin
        FCP[1] := Value and $3F;
        PublishCommandInterrupt;
        if not FTimedFifo and (Value and CPReadEnable <> 0) and
          (FifoRegister(FIFODistance) >= 32) then
        begin
          if FFifoWorker <> nil then
            QueueFifoInput(nil)
          else
          begin
            FDecodeClock := Clock;
            ConsumeFifo;
          end;
        end;
      end;
    4:
      FCP[0] := FCP[0] and not (Value and 3);
    FIFOBase, FIFOBase + 2, FIFOEnd, FIFOEnd + 2:
      begin
        var Mask := if Offset and 2 = 0 then Word(FIFOAddressMask)else Word(FIFOAddressMask shr 16);
        Value := Value and Mask;
        // A stopped CP can be pointed at another ring while a partially
        // fetched command still refers to the previous ring.
        if (FCP[1] and CPReadEnable = 0) and (FCP[Offset shr 1] <> Value) then
        begin
          SynchronizeFifo;
          DiscardPartialFifoCommand;
        end;
        FCP[Offset shr 1] := Value;
      end;
  else
    FCP[Offset shr 1] := Value;
  end;
  if not FFifoInFlight or (FParallelFifo and FTimedFifo) then
    PublishCommandInterrupt;
end;

function TGameCubeGX.ReadPE(Offset: Cardinal): Word;
begin
  if not (FParallelFifo and FTimedFifo) or (Offset in [$10..$2E]) then
    SynchronizeFifo;
  case Offset of
    $0A:
      Result := FPipeMasks; // The interrupt acknowledge bits are write-only.
      $0E:
      Result := FToken;
    $10, $12, $14, $16:
      Result := FRaster.ReadBoundingBox((Offset - $10) shr 1);
    $18, $1A, $1C, $1E, $20, $22, $24, $26, $28, $2A, $2C, $2E:
      begin
        FRaster.FlushSmallDraws(FBP);
        var Metric := FRaster.ReadPixelMetric(TGXPixelMetric((Offset - $18) shr 2));
        Result := Word(Metric shr ((Offset and 2) * 8));
      end;
  else
    Result := FPE[Offset shr 1];
  end;
end;

procedure TGameCubeGX.WritePE(Offset: Cardinal; Value: Word);
begin
  SynchronizeProducerRegisters;
  if Offset = $0A then
  begin
    FPipeMasks := Value and 3;
    if Value and PEIRQToken <> 0 then
      FTokenIRQ := False;
    if Value and PEIRQFinish <> 0 then
      FFinishIRQ := False;
  end
  else if (Offset <> $0E) and ((Offset < $10) or (Offset > $2E)) then
    FPE[Offset shr 1] := Value;
end;

function TGameCubeGX.Interrupts: Cardinal;
begin
  // The decoder cannot change CP watermarks or issue PE events in a batch.
  if not (FParallelFifo and FTimedFifo) then
    SynchronizeFifo;
  Result := CommandInterrupts or PixelInterrupts;
end;

function TGameCubeGX.CommandInterrupts: Cardinal;
begin
  Result := 0;
  if FCP[1] and CPReadEnable = 0 then
    Exit;
  if (FifoWatermarkStatus and (FCP[1] shr 2) <> 0) or
    ((FCP[1] and CPBreakpointInterrupt <> 0) and FifoAtBreakpoint) then
    Result := $800;
end;

function TGameCubeGX.FifoWatermarkStatus: Word;
begin
  var Distance := FifoRegister(FIFODistance);
  Result := 0;
  if Distance > FifoRegister(FIFOHighWater) then
    Result := CPOver;
  if Distance < FifoRegister(FIFOLowWater) then
    Result := Result or CPUnder;
end;

procedure TGameCubeGX.PublishCommandInterrupt;
begin
  TInterlocked.Exchange(FCommandIRQ, Integer(CommandInterrupts));
end;

function TGameCubeGX.PublishedCommandInterrupt: Cardinal;
begin
  Result := Cardinal(TInterlocked.CompareExchange(FCommandIRQ, 0, 0));
end;

function TGameCubeGX.SampleFifoInterrupts: Cardinal;
begin
  if TrySynchronizeFifo then
    Result := CommandInterrupts
  else
    Result := PublishedCommandInterrupt;
  Result := Result or PixelInterrupts;
end;

function TGameCubeGX.PixelInterrupts: Cardinal;
begin
  Result := 0;
  if FTokenIRQ and (FPipeMasks and 1 <> 0) then
    Result := Result or $200;
  if FFinishIRQ and (FPipeMasks and 2 <> 0) then
    Result := Result or $400;
end;

function TGameCubeGX.ReadEFB(Address: Cardinal): Cardinal;
begin
  SynchronizeFifo;
  Result := FRaster.ReadEFB(Address shr 2 and $3FF, Address shr 12 and $3FF,
    Address and $400000 <> 0, FBP[$43] and 7, FPE[4] and 3, FBP[$43] shr 3 and 7);
end;

procedure TGameCubeGX.WriteEFB(Address, Value: Cardinal);
begin
  SynchronizeFifo;
  FRaster.WriteEFB(Address shr 2 and $3FF, Address shr 12 and $3FF,
    Address and $400000 <> 0, Value, FBP[$43] and 7, FPE[0], FPE[1], FPE[2], FPE[3], FBP[$43] shr 3 and 7);
end;

function TGameCubeGX.NextPointer(Address, First, Last: Cardinal): Cardinal;
begin
  if Address = Last then
    Result := First
  else
    Result := Address + 32;
end;

procedure TGameCubeGX.NativeGatherPipe(out Buffer: PByte; out Count: PInteger; out Capacity: Cardinal);
begin
  Buffer := @FGather.Burst[0];
  Count := @FGatherCount;
  Capacity := SizeOf(FGather);
end;

procedure TGameCubeGX.CommitGatherPipe(Clock: UInt64);
begin
  FInputClock := Clock;
  Assert((FGatherCount >= SizeOf(TGatherBurst)) and (FGatherCount <= SizeOf(FGather)));
  Dec(FGatherCount, SizeOf(TGatherBurst));
  FlushGather;
  if FGatherCount <> 0 then
    Move(FGather.Spill[0], FGather.Burst[0], FGatherCount);
end;

function TGameCubeGX.WritePipe(Value: Cardinal; Size: Integer; Clock: UInt64): Boolean;
begin
  FInputClock := Clock;
  Result := False;
  var Offset := FGatherCount;
  if (Size in [1, 2, 4]) and (Offset + Size <= SizeOf(TGatherBurst)) then
  begin
    case Size of
      1:
        FGather.Burst[Offset] := Byte(Value);
      2:
        begin
          FGather.Burst[Offset] := Byte(Value shr 8);
          FGather.Burst[Offset + 1] := Byte(Value);
        end;
      4:
        begin
          FGather.Burst[Offset] := Byte(Value shr 24);
          FGather.Burst[Offset + 1] := Byte(Value shr 16);
          FGather.Burst[Offset + 2] := Byte(Value shr 8);
          FGather.Burst[Offset + 3] := Byte(Value);
        end;
    end;
    Inc(Offset, Size);
    FGatherCount := Offset;
    if Offset = SizeOf(TGatherBurst) then
    begin
      CommitGatherPipe(Clock);
      Result := True;
    end;
    Exit;
  end;

  // A store may straddle bursts. Publish the first before accepting the tail.
  for var Index := Size - 1 downto 0 do
  begin
    FGather.Burst[FGatherCount] := Byte(Value shr (Index * 8));
    Inc(FGatherCount);
    if FGatherCount = SizeOf(TGatherBurst) then
    begin
      CommitGatherPipe(Clock);
      Result := True;
    end;
  end;
end;

procedure TGameCubeGX.ConfigureFifoTiming(Enabled, Restored: Boolean; Clock: UInt64);
begin
  SynchronizeFifo;
  FTimedFifo := Enabled and ((FFifoWorker = nil) or FFifoDeterministic or FParallelFifo);
  FClockedWorker := Enabled and not FTimedFifo;
  FCPUClockBalance := 0;
  if Restored and FTimedFifo and not FRestoredWorkerClocked then
    FCPUClockBalance := FRestoredFifoBalance;
  var Balance: Int64 := 0;
  if Restored and FClockedWorker and FRestoredWorkerClocked and (FWorkerClock <= Clock) then
    Balance := FRestoredFifoBalance
  else
    FWorkerClock := Clock;
  if FFifoWorker <> nil then
    FFifoWorker.ConfigureClock(FClockedWorker, Balance);
  PublishCommandInterrupt;
end;

procedure TGameCubeGX.BeginFifoSlice(Clock: UInt64);
begin
  if FClockedWorker then
    FWorkerClock := Clock;
end;

function TGameCubeGX.AdvanceFifo(Clock, CyclesLate, Clocks: UInt64): UInt64;
begin
  if FClockedWorker then
  begin
    Result := FFifoWorker.AdvanceClock(Int64(Clock - FWorkerClock));
    FWorkerClock := Clock;
    Exit;
  end;
  if not FTimedFifo then
    Exit(0);
  if Clocks = 0 then
    Clocks := GXFifoTimeSlot; // Initialization and snapshots through version 20.
  Result := RunFifoOnCPU(Clock, Clocks + CyclesLate);
end;

function TGameCubeGX.RunFifoOnCPU(Clock, Clocks: UInt64): UInt64;
begin
  FDecodeClock := Clock;
  FFifoCycles := FCPUClockBalance +
    Int64(Min(Clocks, UInt64(High(Integer)))) * FFifoClockPercent div 100;
  FDecodeStartCycles := FFifoCycles;
  FCountFifoCycles := True;
  try
    ConsumeFifo;
  finally
    FCountFifoCycles := False;
  end;
  PublishCommandInterrupt;
  // Deterministic preprocessing gives the worker every readable FIFO burst.
  if FFifoDeterministic and (FFifoWorker <> nil) then
    FCPUClockBalance := 0
  else
    FCPUClockBalance := Min(FFifoCycles, Int64(0));
  Result := 0;
  if FCPUClockBalance < 0 then
    Result := UInt64(-FCPUClockBalance) + GXFifoTimeSlot;
end;

procedure TGameCubeGX.SynchronizeCPRegister(Clock: UInt64);
begin
  var InFlightAtEntry := ResolvingCopies;
  if not InFlightAtEntry then
    SynchronizeFifo;
  if FTimedFifo then
  begin
    RunFifoOnCPU(Clock, GXFifoTimeSlot);
    // A native block starting with queued work already uses forwarding.
    // Otherwise it may have direct MEM1 access until the block returns.
    if FParallelFifo and not InFlightAtEntry then
      SynchronizeFifo;
  end
  else if FClockedWorker then
    FFifoWorker.AdvanceClock(GXFifoTimeSlot);
end;

procedure TGameCubeGX.FlushGather;
begin
  var StartAfterFence := FFifoInFlight and not FFifoProducerActive;
  if FTimedFifo then
  begin
    PublishGather(FGather.Burst, False);
    Exit;
  end;
  if (FFifoWorker <> nil) and TryPublishPreparedBurst then
    Exit;
  if FFifoDeterministic and (FFifoWorker <> nil) then
  begin
    // A continuation that cannot reach the end of the primitive has no
    // command side effects. Let the worker publish these bursts in order.
    if FQueuedVertexBytes > SizeOf(TGatherBurst) then
    begin
      QueueFifoInput(@FGather.Burst[0]);
      Exit;
    end;
    SynchronizeFifo;
    if StartAfterFence and TryPublishPreparedBurst then
      Exit;
    PublishGather(FGather.Burst, False);
    PublishCommandInterrupt;
    if (FCP[1] and (CPLink or CPReadEnable) = (CPLink or CPReadEnable)) and not FifoAtBreakpoint then
      QueueFifoInput(nil);
    Exit;
  end;
  if FFifoProducerActive then
    SynchronizeFifo;
  // An unlinked gather is a CPU memory transaction (for example display
  // list recording). A stopped CP cannot consume a published burst either.
  if (FFifoWorker = nil) or (not FFifoInFlight and
    ((FCP[1] and (CPLink or CPReadEnable) <> (CPLink or CPReadEnable)) or FifoAtBreakpoint)) then
  begin
    FDecodeClock := FInputClock;
    PublishGather(FGather.Burst);
    PublishCommandInterrupt;
  end
  else
    QueueFifoInput(@FGather.Burst[0]);
end;

procedure TGameCubeGX.StoreGather(Address: Cardinal; const Burst: TGatherBurst);
begin
  FRaster.AccessRAM(Address, SizeOf(Burst));
  FRaster.NoteRAMWrite(Address, SizeOf(Burst));
  Move(Burst[0], FRAM.Data[Address], SizeOf(Burst));
end;

procedure TGameCubeGX.PublishGather(const Burst: TGatherBurst; Decode: Boolean);
begin
  var Address := FPI[2];
  if Address > Cardinal(FRAM.Size - SizeOf(Burst)) then
    raise EGameCubeGX.Create('Invalid GameCube GX FIFO write pointer');
  if not (FParallelFifo and FTimedFifo) or not BufferWrite(Address, @Burst[0]) then
  begin
    if FParallelFifo and FTimedFifo then
      SynchronizeFifo;
    StoreGather(Address, Burst);
  end;
  // Display list recording can redirect the unlinked PI pointer above its wrap address.
  FPI[2] := NextPointer(Address, FPI[0], FPI[1]);
  if FCP[1] and CPLink <> 0 then
  begin
    SetFifoRegister(FIFOWrite, FPI[2]);
    var Distance := FifoRegister(FIFODistance) + SizeOf(Burst);
    SetFifoRegister(FIFODistance, Distance);
    if not Decode then
    begin
      if FTimedFifo and (FParallelFifo or not FFifoInFlight) then
        PublishCommandInterrupt;
      Exit;
    end;
    // With no older work this publication is already the CP's fetched burst.
    // Older commands could overwrite a later burst before the CP reaches it.
    if Distance = SizeOf(Burst) then
      ConsumeFifo(@Burst[0], Address)
    else
      ConsumeFifo;
  end;
end;

function TGameCubeGX.VertexFifoSpan(ReadAddress, MaxBytes: Cardinal): Cardinal;
begin
  Result := 0;
  if (MaxBytes < 2 * SizeOf(TGatherBurst)) or (not FDeferXF and (FFifoWorker <> nil) and not FParallelFifo) or
    (FVertexCode = nil) or not FVertexSpanSafe or
    not (FOpcode in [$80..$BF]) or (FBytesPending <> 0) or (FVerticesLeft = 0) then
    Exit;
  // Do not fetch past the last vertex of a draw. Commands or an EFB write
  // can change the next unread FIFO burst there.
  var VertexBytes := FVerticesLeft * FDrawSize - FDrawPos - 1;
  if VertexBytes > 0 then
    Result := Min(MaxBytes, Cardinal(VertexBytes)) and not Cardinal(SizeOf(TGatherBurst) - 1);
  {$IFDEF VULKAN_PRESENT}
  if (Result <> 0) and VertexReadsPendingEFB(ReadAddress, Result) then
    Result := 0;
  {$ENDIF}
end;

procedure TGameCubeGX.PrefetchBeforeDisplayCopy;
begin
  // The timed decoder batches multiple PI writes. Model one CP read ahead
  // of the synchronous XFB write, without hiding the write from MEM1.
  if not FTimedFifo or FXFBPrefetched or (FFifoCycles < 0) or
    (FCP[1] and CPLink = 0) or (FifoRegister(FIFODistance) < 2 * SizeOf(TGatherBurst)) then
    Exit;
  var Address := NextPointer(FifoRegister(FIFORead) and FIFOAddressMask,
    FifoRegister(FIFOBase) and FIFOAddressMask, FifoRegister(FIFOEnd) and FIFOAddressMask);
  if (FCP[1] and CPBreakpointEnable <> 0) and
    (Address = FifoRegister(FIFOBreakpoint) and FIFOAddressMask) then
    Exit;
  // Both addresses are burst-aligned. Reject disjoint ranges using the
  // maximum XFB row count so scale and clipping stay in the rasterizer.
  var Destination := (FBP[$4B] and $1FFFFF) shl 5;
  var Stride := (FBP[$4D] and $3FF) shl 5;
  if (Stride = 0) or (Address < Destination) or
    (Address >= Destination + 1023 * Stride + GXMaxDrawWidth * 2) then
    Exit;
  FRaster.AccessRAM(Address, SizeOf(FXFBPrefetch));
  Move(FRAM.Data[Address], FXFBPrefetch[0], SizeOf(FXFBPrefetch));
  FXFBPrefetched := True;
end;

procedure TGameCubeGX.ConsumeFifo(Latched: PByte; LatchedAddress: Cardinal; const Prepared: TBytes);
var
  Burst: TGatherBurst;
begin
  if FCP[1] and CPReadEnable = 0 then
    Exit;
  var First := FifoRegister(FIFOBase) and FIFOAddressMask;
  var Last := FifoRegister(FIFOEnd) and FIFOAddressMask;
  var Remaining := FifoRegister(FIFODistance);
  if Remaining < 32 then
    Exit;
  if (First > Last) or (Last > Cardinal(FRAM.Size - 32)) or
    (Remaining > Last - First + 32) then
    raise EGameCubeGX.Create('Invalid GameCube GX FIFO range');
  var Address := FifoRegister(FIFORead) and FIFOAddressMask;
  var StopAddress := High(Cardinal);
  if FCP[1] and CPBreakpointEnable <> 0 then
    StopAddress := FifoRegister(FIFOBreakpoint) and FIFOAddressMask;
  FXFBPrefetched := False;
  var PreparedOffset := 0;
  while (Remaining >= 32) and (Address <> StopAddress) and
    (not FTimedFifo or FXFBPrefetched or (FFifoCycles >= 0) or (FFifoDeterministic and (FFifoWorker <> nil))) do
  begin
    if (Address < First) or (Address > Last) then
      raise EGameCubeGX.Create('Invalid GameCube GX FIFO read pointer');
    if FParallelFifo and FTimedFifo and not FXFBPrefetched and (Latched = nil) then
    begin
      if TryParallelBurst(Address) then
      begin
        Dec(Remaining, SizeOf(Burst));
        Address := NextPointer(Address, First, Last);
        SetFifoRegister(FIFORead, Address);
        SetFifoRegister(FIFODistance, Remaining);
        Continue;
      end;
      SynchronizeFifo;
    end;
    if FXFBPrefetched then
    begin
      FXFBPrefetched := False;
      Burst := FXFBPrefetch;
      Latched := @Burst[0];
      LatchedAddress := Address;
    end;
    var Bytes := Cardinal(SizeOf(Burst));
    // A vertex continuation cannot charge draw cycles before the last vertex.
    if (not FTimedFifo or (FFifoWorker = nil) or FParallelFifo) and (Latched = nil) and (PreparedOffset = Length(Prepared)) then
    begin
      var Limit := Last + SizeOf(Burst);
      if StopAddress > Address then
        Limit := Min(Limit, StopAddress);
      Bytes := Max(Bytes, VertexFifoSpan(Address, Min(Remaining, Limit - Address)));
    end;
    if PreparedOffset < Length(Prepared) then
    begin
      ConsumeCommands(@Prepared[PreparedOffset], SizeOf(Burst), FIFOLatched);
      Inc(PreparedOffset, SizeOf(Burst));
      if PreparedOffset = Length(Prepared) then
      begin
        if FFifoSnapshotOffset <> Length(FFifoSnapshot) then
          raise EGameCubeGX.Create('GameCube GX FIFO snapshot was not fully consumed');
        FFifoSnapshot := nil;
        FFifoSnapshotOffset := 0;
        FPixelEventsPrepared := False;
      end;
    end
    else if Bytes > SizeOf(Burst) then
      ConsumeCommands(@FRAM.Data[Address], Bytes, Address)
    else if (Latched <> nil) and (Address = LatchedAddress) then
    begin
      ConsumeCommands(Latched, SizeOf(Burst), FIFOLatched);
      Latched := nil;
    end
    else
    begin
      // An EFB copy can modify FIFO RAM, including the next unread burst.
      FRaster.AccessRAM(Address, SizeOf(Burst));
      Move(FRAM.Data[Address], Burst[0], SizeOf(Burst));
      if not (FTimedFifo and FFifoDeterministic and (FFifoWorker <> nil) and Assigned(FPixelEvent) and
        TryQueueTimedBurst(Burst)) then
      begin
        if FTimedFifo and FFifoInFlight then
          SynchronizeFifo;
        ConsumeCommands(@Burst[0], SizeOf(Burst), FIFOLatched);
      end;
    end;
    Dec(Remaining, Bytes);
    Address := NextPointer(Address + Bytes - SizeOf(Burst), First, Last);
    SetFifoRegister(FIFORead, Address);
    SetFifoRegister(FIFODistance, Remaining);
  end;
end;

function GXFloat(Bits: Cardinal): Single; inline;
begin
  Result := PSingle(@Bits)^;
end;

function ValueSize(Kind: Integer): Integer;
begin
  if Kind < 2 then
    Exit(1);
  if Kind < 4 then
    Exit(2);
  Result := 4;
end;

class function TGameCubeGX.VertexLayout(const Registers: TVertexRegisters; VATIndex: Integer; out Attributes: TVertexAttributes; out MatrixFlags: Cardinal): Integer;
const
  ColorSizes: array[0..7] of Byte = (2, 3, 4, 2, 3, 4, 0, 0);
begin
  var A := Registers[$70 + VATIndex];
  var B := Registers[$80 + VATIndex];
  var C := Registers[$90 + VATIndex];
  var Lo := Registers[$50];
  var Hi := Registers[$60];
  MatrixFlags := Lo and $1FF;
  Result := 0;
  for var Index := 0 to 8 do
    Inc(Result, (MatrixFlags shr Index) and 1);
  for var Index := 0 to 11 do
  begin
    var Attr: PGXAttribute := @Attributes[Index];
    Attr^.Indices := 1;
    Attr^.Fraction := 0;
    if Index < 4 then
      Attr^.Mode := (Lo shr (9 + Index * 2)) and 3
    else
      Attr^.Mode := (Hi shr ((Index - 4) * 2)) and 3;
    if Attr^.Mode = 0 then
      Continue;
    case Index of
      0:
        begin
          Attr^.Count := 2 + Integer(A and 1);
          Attr^.Kind := Integer(A shr 1 and 7);
          Attr^.Fraction := Integer(A shr 4 and 31);
          Attr^.ElementSize := ValueSize(Attr^.Kind) * Attr^.Count;
        end;
      1:
        begin
          Attr^.Count := 3;
          if A and $200 <> 0 then
          begin
            Attr^.Count := 9;
            if A and $80000000 <> 0 then
              Attr^.Indices := 3;
          end;
          Attr^.Kind := Integer(A shr 10 and 7);
          Attr^.ElementSize := ValueSize(Attr^.Kind) * Attr^.Count;
        end;
      2, 3:
        begin
          Attr^.Kind := Integer(A shr (14 + (Index - 2) * 4) and 7);
          Attr^.ElementSize := ColorSizes[Attr^.Kind];
          if Attr^.ElementSize = 0 then
            raise EGameCubeGX.Create('Invalid GameCube GX vertex color format');
        end;
    else
      begin
        var Spec: Cardinal;
        case Index of
          4:
            Spec := A shr 21;
          5..7:
            Spec := B shr ((Index - 5) * 9);
          8:
            Spec := (B shr 27 and 15) or (C shl 4);
        else
          Spec := C shr (5 + (Index - 9) * 9);
        end;
        Attr^.Count := 1 + Integer(Spec and 1);
        Attr^.Kind := Integer(Spec shr 1 and 7);
        Attr^.Fraction := Integer(Spec shr 4 and 31);
        Attr^.ElementSize := ValueSize(Attr^.Kind) * Attr^.Count;
      end;
    end;
    if (Attr^.Kind < 2) and (A and $40000000 = 0) then
      Attr^.Fraction := 0;
    case Attr^.Mode of
      1:
        Inc(Result, Attr^.ElementSize);
      2:
        Inc(Result, Attr^.Indices);
      3:
        Inc(Result, 2 * Attr^.Indices);
    end;
  end;
end;

procedure TGameCubeGX.StartDraw;
begin
  if FVerticesLeft = 0 then
    Exit;
  var VATIndex := FOpcode and 7;
  if not FVertexPlanValid or (VATIndex <> FVertexPlanVAT) then
  begin
    FVertexPlanValid := False;
    FDrawSize := VertexLayout(FVertex, VATIndex, FAttributes, FMatrixFlags);
    if FDrawSize = 0 then
    begin
      FOpcode := 0;
      Exit;
    end;
    if FDrawSize > SizeOf(FDrawBuffer) then
      raise EGameCubeGX.Create('Invalid GameCube GX vertex descriptor');
    PrepareVertexFetch;
    if FVertexJitEnabled then
    begin
      var Format: TVertexFormat;
      Format.VCDLow := FVertex[$50];
      Format.VCDHigh := FVertex[$60];
      Format.VAT0 := FVertex[$70 + VATIndex];
      Format.VAT1 := FVertex[$80 + VATIndex];
      Format.VAT2 := FVertex[$90 + VATIndex];
      Format.TexGenerators := FTexGeneratorCount;
      PrepareVertexLoader(Format);
    end;
    FVertexPlanVAT := VATIndex;
    FVertexPlanValid := True;
  end;
  SetLength(FDrawVertices, FVerticesLeft);
  FDrawPos := 0;
  FDeferredVertexCount := 0;
  var Primitive := FOpcode and $F8;
  FDeferXF := (Primitive in [$80, $88, $90, $98, $A0, $A8, $B0, $B8]) and
    FRaster.CanTransformVertices(GXTriangleCount(Primitive, FVerticesLeft), Integer(FBP[0] shr 10 and 15) + 1,
    FVerticesLeft, FXF, Primitive);
  if FDeferXF then
    SetLength(FRawVertices, FVerticesLeft);
end;

procedure TGameCubeGX.PrepareVertexFetch;
begin
  // CP/XF registers remain stable while the FIFO consumes a primitive's vertices.
  // Keep the serialized descriptor as the source for rebuilding this plan.
  var Offset := Integer(FMatrixFlags and 1);
  FPositionMatrix := Integer(FVertex[$30] and 63);
  FVertexColorCount := Integer(FXF[$1009] and 3);
  FTexGeneratorCount := Min(8, Integer(FXF[$103F] and 15));
  FNeedsEmbossNormals := False;
  for var Index := 0 to 7 do
  begin
    FMatrixOffsets[Index] := -1;
    if FMatrixFlags shr (Index + 1) and 1 <> 0 then
    begin
      FMatrixOffsets[Index] := Offset;
      Inc(Offset);
    end;
    if Index < 4 then
      FTextureMatrices[Index] := Integer(FVertex[$30] shr (6 + Index * 6) and 63)
    else
      FTextureMatrices[Index] := Integer(FVertex[$40] shr ((Index - 4) * 6) and 63);
    FNeedsEmbossNormals := FNeedsEmbossNormals or
      ((Index < FTexGeneratorCount) and (FXF[$1040 + Index] shr 4 and 7 = 1));
  end;
  FVertexFetchCount := 0;
  for var Index := 0 to High(FAttributes) do
  begin
    var Attr: PGXAttribute := @FAttributes[Index];
    if Attr.Mode = 0 then
      Continue;
    var Fetch: ^TVertexFetch := @FVertexFetch[FVertexFetchCount];
    Fetch.Index := Index;
    Fetch.Offset := Offset;
    Fetch.ComponentSize := ValueSize(Attr.Kind);
    Fetch.NormalFraction := 0;
    if (Index = 1) and (Attr.Kind < 4) then
      Fetch.NormalFraction := Fetch.ComponentSize * 8 - 1 - (Attr.Kind and 1);
    Fetch.ArrayBase := FVertex[$A0 + Index] and $03FFFFFF;
    Fetch.ArrayStride := FVertex[$B0 + Index] and $FF;
    if Attr.Mode = 1 then
      Inc(Offset, Attr.ElementSize)
    else
      Inc(Offset, (Attr.Mode - 1) * Attr.Indices);
    Inc(FVertexFetchCount);
  end;
  if Offset <> FDrawSize then
    raise EReadError.Create('GameCube GX vertex plan does not match the saved draw size.');
end;

procedure TGameCubeGX.PrepareVertexLoader(const Format: TVertexFormat);
begin
  FVertexCode := nil;
  if FAttributes[0].Mode = 0 then
    Exit;
  if FVertexJit = nil then
  begin
    FVertexJit := CreateJitLeafAsm(2 * 1024 * 1024);
    if FVertexJit = nil then
    begin
      FVertexJitEnabled := False;
      Exit;
    end;
    FVertexLoaders := TDictionary<TVertexFormat, Pointer>.Create;
  end;
  if not FVertexLoaders.TryGetValue(Format, FVertexCode) then
  begin
    if not FVertexJit.Room(8192) then
    begin
      FVertexLoaders.Clear;
      FVertexJit.Reset;
    end;
    FVertexCode := CompileVertexLoader;
    FVertexLoaders.Add(Format, FVertexCode);
  end;

  // Format code contains offsets and conversions only. CP arrays and XF
  // matrix defaults can change without changing VCD/VAT.
  FVertexLoad.Defaults := Default(TGXRawVertex);
  FVertexLoad.Defaults.PositionMatrix := -1;
  FVertexLoad.Defaults.Colors[0] := $FFFFFFFF;
  FVertexLoad.Defaults.Colors[1] := $FFFFFFFF;
  FVertexLoad.PositionMatrix := FPositionMatrix;
  for var Index := 0 to FTexGeneratorCount - 1 do
    FVertexLoad.Defaults.TextureMatrices[Index] := Byte(FTextureMatrices[Index]);
  FVertexRAMFirst := High(Cardinal);
  FVertexRAMLimit := 0;
  FVertexSpanSafe := True;
  for var Slot := 0 to FVertexFetchCount - 1 do
  begin
    var Fetch := FVertexFetch[Slot];
    var Attr: PGXAttribute := @FAttributes[Fetch.Index];
    if Attr.Mode >= 2 then
    begin
      FVertexLoad.ArrayBase[Fetch.Index] := Fetch.ArrayBase;
      FVertexLoad.ArrayStride[Fetch.Index] := Fetch.ArrayStride;
      // CP bases are 26-bit and indices are at most 16-bit with an 8-bit stride.
      // Split NBT includes the byte offset of the last vector in ElementSize.
      var MaxIndex := (Cardinal(1) shl ((Attr.Mode - 1) * 8)) - 1;
      var Limit := Fetch.ArrayBase + MaxIndex * Fetch.ArrayStride + Cardinal(Attr.ElementSize);
      FVertexRAMFirst := Min(FVertexRAMFirst, Fetch.ArrayBase);
      FVertexRAMLimit := Max(FVertexRAMLimit, Limit);
      // Retire one FIFO burst at a time when an index could fault.
      FVertexSpanSafe := FVertexSpanSafe and (Limit <= FVertexLoad.RAMSize);
    end;
  end;
end;

function TGameCubeGX.CompileVertexLoader: Pointer;
const
  Expand5: array[0..31] of Byte = (0, 8, 16, 24, 32, 41, 49, 57, 65, 74, 82, 90, 98, 106, 115, 123, 131, 139, 148, 156, 164, 172, 180, 189, 197, 205, 213, 222, 230, 238, 246, 255);
  Expand6: array[0..63] of Byte = (0, 4, 8, 12, 16, 20, 24, 28, 32, 36, 40, 44, 48, 52, 56, 60, 64, 68, 72, 76, 80, 85, 89, 93, 97, 101, 105, 109, 113, 117, 121, 125, 129, 133, 137, 141, 145, 149, 153, 157, 161, 165, 170, 174, 178, 182, 186, 190, 194, 198, 202, 206, 210, 214, 218, 222, 226, 230, 234, 238, 242, 246, 250, 255);
var
  Jit: TJitAsm;
  NextVertex, Done: TJitLabel;
  Raw: PGXRawVertex;

  function Context(Field: Pointer): TJitOp;
  begin
    Result := JMem(jrSelf, PByte(Field) - PByte(@FVertexLoad));
  end;

  function Destination(Field: Pointer): TJitOp;
  begin
    Result := JMem(jrS1, PByte(Field) - PByte(Raw));
  end;

  procedure FetchAttribute(InputOffset, Mode, Index, Extra, Required: Integer);
  begin
    if Mode = 1 then
    begin
      Jit.Move(jw64, JT0, JAddr(jrS0, InputOffset));
      Exit;
    end;
    if Mode = 2 then
      Jit.Move(jw8, JT1, JMem(jrS0, InputOffset))
    else
      Jit.LoadBE16(jrT1, JMem(jrS0, InputOffset), False);
    if Index = 0 then
      Jit.Branch(jcEq, jw32, JT1, JImm((1 shl ((Mode - 1) * 8)) - 1), NextVertex);
    Jit.Move(jw32, JT2, Context(@FVertexLoad.ArrayStride[Index]));
    Jit.Multiply32(jrT1, jrT2);
    Jit.Alu(jaAdd, jw32, JT1, Context(@FVertexLoad.ArrayBase[Index]));
    if Extra <> 0 then
      Jit.Alu(jaAdd, jw32, JT1, JImm(Extra));
    // CP bases are 26-bit and stride is 8-bit, so the end fits in 32 bits.
    Jit.Move(jw32, JT2, JT1);
    Jit.Alu(jaAdd, jw32, JT2, JImm(Required));
    Jit.Branch(jcAbove, jw32, JT2, Context(@FVertexLoad.RAMSize), Done);
    Jit.Move(jw64, JT0, JS3);
    Jit.Alu(jaAdd, jw64, JT0, JT1);
  end;

  procedure EmitComponent(const Target: TJitOp; Offset, Kind, Fraction: Integer);
  begin
    var Source := JMem(jrT0, Offset);
    case Kind of
      0, 1:
        begin
          Jit.Move(jw8, JT1, Source);
          if Kind = 1 then
            Jit.SignExtend(jw8, jrT1);
        end;
      2, 3:
        Jit.LoadBE16(jrT1, Source, Kind = 3);
    else
      Jit.Move(jw32, JT1, Source);
      Jit.ByteSwap32(jrT1);
      Jit.Move(jw32, Target, JT1);
      Exit;
    end;
    Jit.StoreFixed32(Target, jrT1, Fraction);
  end;

  procedure EmitRGB24;
  begin
    Jit.LoadBE16(jrT4, JMem(jrT0, 0), False);
    Jit.Shift(jsShl, jw32, jrT4, 8);
    Jit.Move(jw8, JT2, JMem(jrT0, 2));
    Jit.Alu(jaOr, jw32, JT4, JT2);
  end;

  procedure EmitColorChannel(InputShift, Bits, OutputShift: Integer);
  begin
    Jit.Move(jw32, JT2, JT4);
    if InputShift <> 0 then
      Jit.Shift(jsShr, jw32, jrT2, InputShift);
    Jit.Alu(jaAnd, jw32, JT2, JImm((1 shl Bits) - 1));
    if Bits = 4 then
    begin
      Jit.Move(jw32, JT3, JT2);
      Jit.Shift(jsShl, jw32, jrT3, 4);
      Jit.Alu(jaOr, jw32, JT2, JT3);
    end
    else
    begin
      if Bits = 5 then
        Jit.Move(jw64, JT3, JImm(NativeUInt(@Expand5[0])))
      else
        Jit.Move(jw64, JT3, JImm(NativeUInt(@Expand6[0])));
      Jit.Alu(jaAdd, jw64, JT3, JT2);
      Jit.Move(jw8, JT2, JMem(jrT3, 0));
    end;
    if OutputShift <> 0 then
      Jit.Shift(jsShl, jw32, jrT2, OutputShift);
    Jit.Alu(jaOr, jw32, JT5, JT2);
  end;

  procedure EmitColor(Kind: Integer; const Target: TJitOp);
  begin
    case Kind of
      0, 3, 4:
        begin
          if Kind = 4 then
            EmitRGB24
          else
            Jit.LoadBE16(jrT4, JMem(jrT0, 0), False);
          if Kind = 0 then
          begin
            Jit.Move(jw32, JT5, JImm($FF000000));
            EmitColorChannel(11, 5, 16);
            EmitColorChannel(5, 6, 8);
            EmitColorChannel(0, 5, 0);
          end
          else
          begin
            var Bits := 4 + 2 * Ord(Kind = 4);
            Jit.Move(jw32, JT5, JImm(0));
            EmitColorChannel(Bits * 3, Bits, 16);
            EmitColorChannel(Bits * 2, Bits, 8);
            EmitColorChannel(Bits, Bits, 0);
            EmitColorChannel(0, Bits, 24);
          end;
        end;
      1, 2, 5:
        begin
          if Kind = 1 then
          begin
            EmitRGB24;
            Jit.Move(jw32, JT5, JT4);
          end
          else
          begin
            Jit.Move(jw32, JT5, JMem(jrT0, 0));
            Jit.ByteSwap32(jrT5);
            Jit.Move(jw32, JT4, JT5);
            Jit.Shift(jsShr, jw32, jrT5, 8);
          end;
          if Kind = 5 then
          begin
            Jit.Shift(jsShl, jw32, jrT4, 24);
            Jit.Alu(jaOr, jw32, JT5, JT4);
          end
          else
            Jit.Alu(jaOr, jw32, JT5, JImm($FF000000));
        end;
    end;
    Jit.Move(jw32, Target, JT5);
  end;

begin
  Jit := FVertexJit;
  Raw := @FVertexLoad.Defaults;
  Jit.Align(16);
  Jit.ForgetLabels;
  Result := Jit.Here;
  Jit.Enter;
  Jit.Move(jw64, JS0, Context(@FVertexLoad.Input));
  Jit.Move(jw64, JS1, Context(@FVertexLoad.Output));
  Jit.Move(jw32, JS2, Context(@FVertexLoad.Count));
  Jit.Move(jw64, JS3, Context(@FVertexLoad.RAM));
  var Loop := Jit.NewLabel;
  NextVertex := Jit.NewLabel;
  Done := Jit.NewLabel;
  Jit.Bind(Loop);

  // The template also supplies the defined result of a skipped position index.
  var Offset := 0;
  if Jit.HasVectors then
    while Offset + 16 <= SizeOf(TGXRawVertex) do
    begin
      Jit.VectorLoad(jv0, Context(PByte(Raw) + Offset));
      Jit.VectorStore(JMem(jrS1, Offset), jv0);
      Inc(Offset, 16);
    end
  else
    while Offset + 8 <= SizeOf(TGXRawVertex) do
    begin
      Jit.Move(jw64, JT0, Context(PByte(Raw) + Offset));
      Jit.Move(jw64, JMem(jrS1, Offset), JT0);
      Inc(Offset, 8);
    end;
  while Offset < SizeOf(TGXRawVertex) do
  begin
    Jit.Move(jw32, JT0, Context(PByte(Raw) + Offset));
    Jit.Move(jw32, JMem(jrS1, Offset), JT0);
    Inc(Offset, 4);
  end;
  for var Index := 0 to FTexGeneratorCount - 1 do
    if FMatrixOffsets[Index] >= 0 then
    begin
      Jit.Move(jw8, JT1, JMem(jrS0, FMatrixOffsets[Index]));
      Jit.Alu(jaAnd, jw32, JT1, JImm(63));
      Jit.Move(jw8, Destination(@Raw.TextureMatrices[Index]), JT1);
    end;

  for var Slot := 0 to FVertexFetchCount - 1 do
  begin
    var Fetch := FVertexFetch[Slot];
    var Index := Fetch.Index;
    var Attr := FAttributes[Index];
    var Size := Fetch.ComponentSize;
    if Index = 1 then
    begin
      var Split := (Attr.Indices = 3) and (Attr.Mode <> 1);
      if not Split then
        FetchAttribute(Fetch.Offset, Attr.Mode, Index, 0, Attr.ElementSize);
      for var Vector := 0 to Attr.Count div 3 - 1 do
      begin
        var SourceOffset := Vector * 3 * Size;
        if Split then
        begin
          FetchAttribute(Fetch.Offset + Vector * (Attr.Mode - 1), Attr.Mode, Index, SourceOffset, 3 * Size);
          SourceOffset := 0;
        end;
        for var Component := 0 to 2 do
          EmitComponent(Destination(PByte(@Raw.Normals[Vector]) + 4 * Component),
            SourceOffset + Component * Size, Attr.Kind, Fetch.NormalFraction);
      end;
      Continue;
    end;
    FetchAttribute(Fetch.Offset, Attr.Mode, Index, 0, Attr.ElementSize);
    if Index in [2, 3] then
      EmitColor(Attr.Kind, Destination(@Raw.Colors[Index - 2]))
    else
    begin
      var Output: PByte := @Raw.Position;
      if Index >= 4 then
        Output := @Raw.TexCoords[Index - 4];
      for var Component := 0 to Attr.Count - 1 do
        EmitComponent(Destination(Output + 4 * Component), Component * Size, Attr.Kind, Attr.Fraction);
    end;
  end;

  if (FAttributes[2].Mode <> 0) and (FAttributes[3].Mode = 0) then
  begin
    Jit.Move(jw32, JT1, Destination(@Raw.Colors[0]));
    Jit.Move(jw32, Destination(@Raw.Colors[1]), JT1);
  end;
  if FMatrixFlags and 1 <> 0 then
  begin
    Jit.Move(jw8, JT1, JMem(jrS0, 0));
    Jit.Alu(jaAnd, jw32, JT1, JImm(63));
  end
  else
    Jit.Move(jw32, JT1, Context(@FVertexLoad.PositionMatrix));
  Jit.Move(jw32, Destination(@Raw.PositionMatrix), JT1);

  Jit.Bind(NextVertex);
  Jit.Alu(jaAdd, jw64, JS0, JImm(FDrawSize));
  Jit.Alu(jaAdd, jw64, JS1, JImm(SizeOf(TGXRawVertex)));
  Jit.Alu(jaSub, jw32, JS2, JImm(1));
  Jit.Branch(jcNe, jw32, JS2, JImm(0), Loop);
  Jit.Bind(Done);
  Jit.Move(jw32, JT0, Context(@FVertexLoad.Count));
  Jit.Alu(jaSub, jw32, JT0, JS2);
  Jit.Leave(JT0);
  Jit.Flush;
end;

{$IFDEF VULKAN_PRESENT}
function TGameCubeGX.IndexedVerticesPending(Data: PByte; Count: Integer): Boolean;
begin
  // The maximum span of a 16-bit index often crosses a pending EFB copy
  // even when every vertex in this draw reads an unrelated part of MEM1.
  for var Slot := 0 to FVertexFetchCount - 1 do
  begin
    var Fetch: ^TVertexFetch := @FVertexFetch[Slot];
    var Attr: PGXAttribute := @FAttributes[Fetch.Index];
    if Attr.Mode < 2 then
      Continue;
    var Width := Attr.Mode - 1;
    var MaxIndex := (Cardinal(1) shl (Width * 8)) - 1;
    if not FRaster.PendingCopyTouches(Fetch.ArrayBase,
      MaxIndex * Fetch.ArrayStride + Cardinal(Attr.ElementSize)) then
      Continue;
    var Element := Data + Fetch.Offset;
    for var Vertex := 0 to Count - 1 do
    begin
      var Source := Element;
      for var Part := 0 to Attr.Indices - 1 do
      begin
        var Index := Cardinal(Source^);
        if Width = 2 then
          Index := (Index shl 8) or Source[1];
        // For split NBT, conservatively include all three vectors per index.
        if FRaster.PendingCopyTouches(Fetch.ArrayBase + Index * Fetch.ArrayStride, Attr.ElementSize) then
          Exit(True);
        Inc(Source, Width);
      end;
      Inc(Element, FDrawSize);
    end;
  end;
  Result := False;
end;

function TGameCubeGX.VertexReadsPendingEFB(ReadAddress, Count: Cardinal): Boolean;
begin
  Result := (FPendingEFBCopy <> nil) and
    (((ReadAddress <> FIFOLatched) and FPendingEFBCopy^.Intersects(ReadAddress, Count)) or
    ((FVertexRAMLimit > FVertexRAMFirst) and
    FPendingEFBCopy^.Intersects(FVertexRAMFirst, FVertexRAMLimit - FVertexRAMFirst)));
end;
{$ENDIF}

function TGameCubeGX.LoadNativeVertices(Data: PByte; Count: Integer; ReadAddress: Cardinal): Integer;
var
  Raw: array[0..15] of TGXRawVertex;
begin
  {$IFDEF VULKAN_PRESENT}
  // An overlapping array read can publish a copy into another vertex.
  // Keep the interpreter's per-read ordering when either input can overlap.
  var InputBytes := Cardinal(Count * FDrawSize);
  if VertexReadsPendingEFB(ReadAddress, InputBytes) then
  begin
    if (ReadAddress <> FIFOLatched) and FRaster.PendingCopyTouches(ReadAddress, InputBytes) then
      Exit(0);
    if IndexedVerticesPending(Data, Count) then
      Exit(0);
  end;
  {$ENDIF}
  var Start := Length(FDrawVertices) - FVerticesLeft;
  if FDeferXF then
    FVertexLoad.Output := @FRawVertices[Start]
  else
  begin
    Count := Min(Count, Length(Raw));
    FVertexLoad.Output := @Raw[0];
  end;
  FVertexLoad.Input := Data;
  FVertexLoad.Count := Count;
  Result := FVertexJit.Invoke(FVertexCode, NativeUInt(@FVertexLoad), 0, 0, 0);
  if Result = 0 then
    Exit;
  if not FDeferXF then
    for var Index := 0 to Result - 1 do
      FDrawVertices[Start + Index] := TransformVertex(Raw[Index], FXF);
  // Keep the FIFO scratch in the same state as the scalar parser for snapshots.
  if Data <> @FDrawBuffer[0] then
    Move((Data + (Result - 1) * FDrawSize)^, FDrawBuffer[0], FDrawSize);
  FDrawPos := 0;
  Dec(FVerticesLeft, Result);
  if FVerticesLeft = 0 then
    FinishDraw;
end;

function ReadComponent(Ptr: PByte; Kind, Fraction: Integer): Single;
begin
  case Kind of
    0:
      Result := Ptr^;
    1:
      Result := ShortInt(Ptr^);
    2:
      Result := Word(Ptr^) shl 8 or (Ptr + 1)^;
    3:
      Result := SmallInt(Word(Ptr^) shl 8 or (Ptr + 1)^);
  else
    Exit(GXFloat(Cardinal(Ptr^) shl 24 or Cardinal((Ptr + 1)^) shl 16 or
        Cardinal((Ptr + 2)^) shl 8 or (Ptr + 3)^));
  end;
  if Fraction <> 0 then
    Result := Result / (Cardinal(1) shl Fraction);
end;

function VertexColor(Ptr: PByte; Kind: Integer): Cardinal;
begin
  var R, G, B: Cardinal;
  var A: Cardinal := 255;
  case Kind of
    0:
      begin
        var Color := Word(Ptr^) shl 8 or (Ptr + 1)^;
        R := (Color shr 11) * 255 div 31;
        G := (Color shr 5 and 63) * 255 div 63;
        B := (Color and 31) * 255 div 31;
      end;
    3:
      begin
        R := (Ptr^ shr 4) * 17;
        G := (Ptr^ and 15) * 17;
        B := ((Ptr + 1)^ shr 4) * 17;
        A := ((Ptr + 1)^ and 15) * 17;
      end;
    4:
      begin
        var Color := Cardinal(Ptr^) shl 16 or Cardinal((Ptr + 1)^) shl 8 or (Ptr + 2)^;
        R := (Color shr 18) * 255 div 63;
        G := (Color shr 12 and 63) * 255 div 63;
        B := (Color shr 6 and 63) * 255 div 63;
        A := (Color and 63) * 255 div 63;
      end;
  else
    R := Ptr^;
    G := (Ptr + 1)^;
    B := (Ptr + 2)^;
    if Kind = 5 then
      A := (Ptr + 3)^;
  end;
  Result := A shl 24 or R shl 16 or G shl 8 or B;
end;

function Dot(const A, B: TGXVector): Single; inline;
begin
  Result := A.X * B.X + A.Y * B.Y + A.Z * B.Z;
end;

function UnitVector(const A: TGXVector): TGXVector;
begin
  Result := A;
  var Squared := Dot(A, A);
  if Squared > 0 then
  begin
    var Scale := 1 / Sqrt(Squared);
    Result.X := A.X * Scale;
    Result.Y := A.Y * Scale;
    Result.Z := A.Z * Scale;
  end;
end;

type
  TXFFloats = array[0..High(TGXXFRegisters)] of Single;

function TGameCubeGX.LightGain(const Registers: TGXXFRegisters; Control: Cardinal; Index: Integer; const Position, Normal: TGXVector): Single;
var
  Direction, Axis, Distance, Cosine: TGXVector;
begin
  var Diffuse := Control shr 7 and 3;
  var Attenuation := Control shr 9 and 3;
  if (Attenuation and 1 = 0) and (Diffuse in [0, 3]) then
    Exit(1);
  var Base := $600 + Index * 16;
  Direction.X := TXFFloats(Registers)[Base + 10] - Position.X;
  Direction.Y := TXFFloats(Registers)[Base + 11] - Position.Y;
  Direction.Z := TXFFloats(Registers)[Base + 12] - Position.Z;
  var DistanceSquared := Dot(Direction, Direction);
  if DistanceSquared > 0 then
  begin
    var Scale := 1 / Sqrt(DistanceSquared);
    Direction.X := Direction.X * Scale;
    Direction.Y := Direction.Y * Scale;
    Direction.Z := Direction.Z * Scale;
  end;
  if (DistanceSquared = 0) and (Attenuation in [0, 2]) then
    Direction := Normal;
  var NormalDot := Dot(Normal, Direction);
  Result := 1;
  if Attenuation in [1, 3] then
  begin
    Axis.X := TXFFloats(Registers)[Base + 13];
    Axis.Y := TXFFloats(Registers)[Base + 14];
    Axis.Z := TXFFloats(Registers)[Base + 15];
    Cosine.X := TXFFloats(Registers)[Base + 4];
    Cosine.Y := TXFFloats(Registers)[Base + 5];
    Cosine.Z := TXFFloats(Registers)[Base + 6];
    Distance.X := TXFFloats(Registers)[Base + 7];
    Distance.Y := TXFFloats(Registers)[Base + 8];
    Distance.Z := TXFFloats(Registers)[Base + 9];
    var CosineTerm, DistanceTerm: Single;
    if Attenuation = 3 then
    begin
      CosineTerm := Max(0, Dot(Direction, Axis));
      DistanceTerm := Distance.X + Distance.Y * Sqrt(DistanceSquared) + Distance.Z * DistanceSquared;
    end
    else
    begin
      CosineTerm := 0;
      if NormalDot >= 0 then
        CosineTerm := Max(0, Dot(Normal, Axis));
      if Diffuse <> 0 then
        Distance := UnitVector(Distance);
      DistanceTerm := Distance.X + CosineTerm * (Distance.Y + CosineTerm * Distance.Z);
    end;
    Result := Max(0, Cosine.X + CosineTerm * (Cosine.Y + CosineTerm * Cosine.Z));
    if DistanceTerm <> 0 then
      Result := Result / DistanceTerm
    else
      Result := Ord(Result > 0);
  end;
  case Diffuse of
    1:
      Result := Result * NormalDot;
    2:
      Result := Result * Max(0, NormalDot);
  end;
end;

function TGameCubeGX.LitColor(const Registers: TGXXFRegisters; Channel: Integer; VertexColor: Cardinal; const Position, Normal: TGXVector): Cardinal;
var
  Lights: array[0..3] of Single;
  Material, Ambient: Cardinal;
begin
  // Matching color and alpha controls share the light directions and attenuation.
  var Combined := Registers[$100E + Channel] = Registers[$1010 + Channel];
  if Combined and (Registers[$100E + Channel] and 2 = 0) then
  begin
    if Registers[$100E + Channel] and 1 <> 0 then
      Exit(VertexColor);
    Material := Registers[$100C + Channel];
    Exit((Material shr 8) or (Material shl 24));
  end;
  Result := 0;
  for var Portion := 0 to Ord(not Combined) do
  begin
    var Control := Registers[$100E + Channel + Portion * 2];
    if Control and 1 <> 0 then
      Material := VertexColor
    else
    begin
      Material := Registers[$100C + Channel];
      Material := (Material shr 8) or (Material shl 24);
    end;
    var LowShift := Portion * 24;
    var HighShift := 16 + (Portion + Ord(Combined)) * 8;
    var Bits: Cardinal := $00FFFFFF;
    if Portion = 1 then
      Bits := Cardinal($FF000000);
    if Control and 2 = 0 then
    begin
      Result := Result or (Material and Bits);
      Continue;
    end;
    if Control and $40 <> 0 then
      Ambient := VertexColor
    else
    begin
      Ambient := Registers[$100A + Channel];
      Ambient := (Ambient shr 8) or (Ambient shl 24);
    end;
    for var Shift := LowShift div 8 to HighShift div 8 do
      Lights[Shift] := Ambient shr (Shift * 8) and $FF;
    var Mask := (Control shr 2 and $F) or (Control shr 7 and $F0);
    for var Index := 0 to 7 do
      if Mask and (1 shl Index) <> 0 then
      begin
        var Gain := LightGain(Registers, Control, Index, Position, Normal);
        var Color := Registers[$603 + Index * 16];
        Color := (Color shr 8) or (Color shl 24);
        for var Shift := LowShift div 8 to HighShift div 8 do
          Lights[Shift] := Lights[Shift] + (Color shr (Shift * 8) and $FF) * Gain;
      end;
    for var Shift := LowShift div 8 to HighShift div 8 do
    begin
      var Intensity := Trunc(EnsureRange(Lights[Shift], 0, 255));
      var Value := (Material shr (Shift * 8) and $FF) * Cardinal(Intensity + (Intensity shr 7)) shr 8;
      Result := Result or (Value shl (Shift * 8));
    end;
  end;
end;

function TGameCubeGX.DecodeVertex: TGXRawVertex;
var
  NormalIndices: PByte;
begin
  Result := Default(TGXRawVertex);
  Result.PositionMatrix := -1;
  if FAttributes[0].Mode = 0 then
    Exit;
  var Matrix := FPositionMatrix;
  if FMatrixFlags and 1 <> 0 then
    Matrix := FDrawBuffer[0] and 63;
  for var Index := 0 to FTexGeneratorCount - 1 do
  begin
    var Offset := FMatrixOffsets[Index];
    if Offset >= 0 then
      Result.TextureMatrices[Index] := FDrawBuffer[Offset] and 63
    else
      Result.TextureMatrices[Index] := FTextureMatrices[Index];
  end;
  Result.Colors[0] := $FFFFFFFF;
  Result.Colors[1] := $FFFFFFFF;
  for var Slot := 0 to FVertexFetchCount - 1 do
  begin
    var Fetch: ^TVertexFetch := @FVertexFetch[Slot];
    var Index := Fetch.Index;
    var Attr := FAttributes[Index];
    var Data: PByte := @FDrawBuffer[Fetch.Offset];
    NormalIndices := nil;
    if Attr.Mode <> 1 then
    begin
      var Stride := Attr.Mode - 1;
      var ArrayIndex := Cardinal(Data^);
      if Stride = 2 then
        ArrayIndex := (ArrayIndex shl 8) or (Data + 1)^;
      if (Index = 0) and (ArrayIndex = (Cardinal(1) shl (Stride * 8)) - 1) then
        Exit;
      var Address := Fetch.ArrayBase + ArrayIndex * Fetch.ArrayStride;
      var Required := Attr.ElementSize;
      if (Index = 1) and (Attr.Indices = 3) then
      begin
        Required := 3 * Fetch.ComponentSize;
        NormalIndices := Data;
      end;
      if UInt64(Address) + Cardinal(Required) > UInt64(FRAM.Size) then
        raise EGameCubeGX.Create('GameCube GX vertex array exceeds MEM1');
      FRaster.AccessRAM(Address, Required);
      Data := @FRAM.Data[Address];
    end;
    if Index = 0 then
    begin
      var Size := Fetch.ComponentSize;
      Result.Position.X := ReadComponent(Data, Attr.Kind, Attr.Fraction);
      Result.Position.Y := ReadComponent(Data + Size, Attr.Kind, Attr.Fraction);
      if Attr.Count = 3 then
        Result.Position.Z := ReadComponent(Data + Size * 2, Attr.Kind, Attr.Fraction);
    end
    else if Index = 1 then
    begin
      var Size := Fetch.ComponentSize;
      var Fraction := Fetch.NormalFraction;
      for var Vector := 0 to Attr.Count div 3 - 1 do
      begin
        if (Vector <> 0) and (NormalIndices <> nil) then
        begin
          var Stride := Attr.Mode - 1;
          var PointerAt := NormalIndices + Vector * Stride;
          var ArrayIndex := Cardinal(PointerAt^);
          if Stride = 2 then
            ArrayIndex := (ArrayIndex shl 8) or (PointerAt + 1)^;
          var Address := Fetch.ArrayBase + ArrayIndex * Fetch.ArrayStride + Cardinal(Vector * 3 * Size);
          if UInt64(Address) + Cardinal(3 * Size) > UInt64(FRAM.Size) then
            raise EGameCubeGX.Create('GameCube GX normal array exceeds MEM1');
          FRaster.AccessRAM(Address, 3 * Size);
          Data := @FRAM.Data[Address];
        end;
        Result.Normals[Vector].X := ReadComponent(Data, Attr.Kind, Fraction);
        Result.Normals[Vector].Y := ReadComponent(Data + Size, Attr.Kind, Fraction);
        Result.Normals[Vector].Z := ReadComponent(Data + 2 * Size, Attr.Kind, Fraction);
        Inc(Data, 3 * Size);
      end;
    end
    else if Index in [2, 3] then
      Result.Colors[Index - 2] := VertexColor(Data, Attr.Kind)
    else if Index >= 4 then
    begin
      Result.TexCoords[Index - 4].S := ReadComponent(Data, Attr.Kind, Attr.Fraction);
      if Attr.Count = 2 then
        Result.TexCoords[Index - 4].T := ReadComponent(Data + Fetch.ComponentSize, Attr.Kind, Attr.Fraction);
    end;
  end;
  if FAttributes[3].Mode = 0 then
    Result.Colors[1] := Result.Colors[0];
  Result.PositionMatrix := Matrix;
end;

function XFTransformRow(const Registers: TGXXFRegisters; Row: Integer; X, Y, Z: Single): Single; inline;
begin
  Result := X * TXFFloats(Registers)[Row] + Y * TXFFloats(Registers)[Row + 1] +
    Z * TXFFloats(Registers)[Row + 2] + TXFFloats(Registers)[Row + 3];
end;

function TGameCubeGX.TransformVertex(const Raw: TGXRawVertex; const Registers: TGXXFRegisters): TGXRasterVertex;
var
  Normals: array[0..2] of TGXVector;
begin
  Result := Default(TGXRasterVertex);
  if Raw.PositionMatrix < 0 then
    Exit;
  var X := Raw.Position.X;
  var Y := Raw.Position.Y;
  var Z := Raw.Position.Z;
  var Position: TGXVector;
  var M := Raw.PositionMatrix * 4;
  Position.X := XFTransformRow(Registers, M, X, Y, Z);
  Position.Y := XFTransformRow(Registers, M + 4, X, Y, Z);
  Position.Z := XFTransformRow(Registers, M + 8, X, Y, Z);
  Result.Color := Raw.Colors[0];
  Result.Color1 := Raw.Colors[1];
  if (FVertexColorCount <> 0) or FNeedsEmbossNormals then
  begin
    // Unlit color channels use the material directly. Emboss texgen
    // still consumes the transformed tangent and binormal.
    var Controls := Registers[$100E] or Registers[$1010];
    if FVertexColorCount > 1 then
      Controls := Controls or Registers[$100F] or Registers[$1011];
    var Lit := (FVertexColorCount <> 0) and (Controls and 2 <> 0);
    var N := $400 + (Raw.PositionMatrix and 31) * 3;
    for var Index := Ord(not Lit) to 2 * Ord(FNeedsEmbossNormals) do
    begin
      var Input := Raw.Normals[Index];
      Normals[Index].X := Input.X * TXFFloats(Registers)[N] + Input.Y * TXFFloats(Registers)[N + 1] + Input.Z * TXFFloats(Registers)[N + 2];
      Normals[Index].Y := Input.X * TXFFloats(Registers)[N + 3] + Input.Y * TXFFloats(Registers)[N + 4] + Input.Z * TXFFloats(Registers)[N + 5];
      Normals[Index].Z := Input.X * TXFFloats(Registers)[N + 6] + Input.Y * TXFFloats(Registers)[N + 7] + Input.Z * TXFFloats(Registers)[N + 8];
    end;
    if FVertexColorCount > 0 then
    begin
      if Lit then
        Normals[0] := UnitVector(Normals[0])
      else
        Normals[0] := Default(TGXVector);
      Result.Color := LitColor(Registers, 0, Raw.Colors[0], Position, Normals[0]);
      if FVertexColorCount > 1 then
        Result.Color1 := LitColor(Registers, 1, Raw.Colors[1], Position, Normals[0]);
    end;
  end;
  for var Index := 0 to FTexGeneratorCount - 1 do
  begin
    var Specification := Registers[$1040 + Index];
    var A, B, C: Single;
    A := 0;
    B := 0;
    C := 1;
    var Row := Specification shr 7 and 31;
    if Row = 0 then
    begin
      A := X;
      B := Y;
      if Specification and 4 <> 0 then
        C := Z;
    end
    else if Row in [1, 3, 4] then
    begin
      var Vector := 0;
      if Row > 1 then
        Vector := Row - 2;
      A := Raw.Normals[Vector].X;
      B := Raw.Normals[Vector].Y;
      if Specification and 4 <> 0 then
        C := Raw.Normals[Vector].Z;
    end
    else if Row in [5..12] then
    begin
      A := Raw.TexCoords[Row - 5].S;
      B := Raw.TexCoords[Row - 5].T;
    end;
    var Coord: TGXTexCoord;
    case Specification shr 4 and 7 of
      1:
        begin
          var Light := $60A + Integer(Specification shr 15 and 7) * 16;
          var Direction: TGXVector;
          Direction.X := TXFFloats(Registers)[Light] - Position.X;
          Direction.Y := TXFFloats(Registers)[Light + 1] - Position.Y;
          Direction.Z := TXFFloats(Registers)[Light + 2] - Position.Z;
          Direction := UnitVector(Direction);
          Coord := Result.TexCoords[Specification shr 12 and 7];
          Coord.S := Coord.S + Dot(Direction, Normals[1]);
          Coord.T := Coord.T + Dot(Direction, Normals[2]);
          Result.TexCoords[Index] := Coord;
          Continue;
        end;
      2, 3:
        begin
          var Color := Result.Color;
          if Specification shr 4 and 7 = 3 then
            Color := Result.Color1;
          Result.TexCoords[Index].S := (Color shr 16 and $FF) / 255;
          Result.TexCoords[Index].T := (Color shr 8 and $FF) / 255;
          Result.TexCoords[Index].Q := 1;
          Continue;
        end;
    end;
    var U := Integer(Raw.TextureMatrices[Index]) * 4;
    Coord.S := XFTransformRow(Registers, U, A, B, C);
    Coord.T := XFTransformRow(Registers, U + 4, A, B, C);
    Coord.Q := 1;
    if Specification and 2 <> 0 then
      Coord.Q := XFTransformRow(Registers, U + 8, A, B, C);
    if Registers[$1012] and 1 <> 0 then
    begin
      var Post := Registers[$1050 + Index];
      A := Coord.S;
      B := Coord.T;
      C := Coord.Q;
      if Post and $100 <> 0 then
      begin
        var Length := Sqrt(A * A + B * B + C * C);
        if Length > 0 then
        begin
          A := A / Length;
          B := B / Length;
          C := C / Length;
        end;
      end;
      U := $500 + Integer(Post and 63) * 4;
      Coord.S := XFTransformRow(Registers, U, A, B, C);
      Coord.T := XFTransformRow(Registers, U + 4, A, B, C);
      Coord.Q := XFTransformRow(Registers, U + 8, A, B, C);
    end;
    Result.TexCoords[Index] := Coord;
  end;

  var VX := Position.X;
  var VY := Position.Y;
  var VZ := Position.Z;
  var PX := VX * TXFFloats(Registers)[$1020];
  var PY := VY * TXFFloats(Registers)[$1022];
  var PZ := VZ * TXFFloats(Registers)[$1024] + TXFFloats(Registers)[$1025];
  var W: Single := 1;
  if Registers[$1026] = 0 then
  begin
    W := -VZ;
    PX := PX + VZ * TXFFloats(Registers)[$1021];
    PY := PY + VZ * TXFFloats(Registers)[$1023];
  end
  else
  begin
    PX := PX + TXFFloats(Registers)[$1021];
    PY := PY + TXFFloats(Registers)[$1023];
  end;
  Result.X := PX;
  Result.Y := PY;
  Result.Z := PZ;
  Result.W := W;
end;

procedure TGameCubeGX.MaterializeVertices(Count: Integer; const Registers: TGXXFRegisters);
begin
  for var Index := 0 to Count - 1 do
    FDrawVertices[Index] := TransformVertex(FRawVertices[Index], Registers);
end;

procedure TGameCubeGX.PreserveDeferredXF;
begin
  // Only a snapshot needs the last deferred primitive on the CPU. Draws
  // sharing XF state can keep using the live registers until the first write.
  if (FDeferredVertexCount <> 0) and not FDeferredXFSaved then
  begin
    FDeferredXF := FXF;
    FDeferredXFSaved := True;
  end;
end;

procedure TGameCubeGX.FinishDraw;
begin
  if not FPixelEventsPrepared and FCountFifoCycles then
    Dec(FFifoCycles, 6 + Length(FDrawVertices) * 12);
  var Deferred := FDeferXF;
  FDeferXF := False;
  if FRaster.SubmitPrimitive(FOpcode and $F8, FDrawVertices, FRawVertices, FXF, FBP,
    Deferred, FDisplayDepth <> 0, MaterializeVertices) then
  begin
    FWaitForFanXF := False;
    FDeferredVertexCount := Length(FRawVertices);
    FDeferredXFSaved := False;
  end;
  FOpcode := 0;
end;

procedure TGameCubeGX.CompleteDrawVertex;
begin
  if (FVertexCode <> nil) and (LoadNativeVertices(@FDrawBuffer[0], 1, FIFOLatched) <> 0) then
    Exit;
  var Index := Length(FDrawVertices) - FVerticesLeft;
  var Raw := DecodeVertex;
  if FDeferXF then
    FRawVertices[Index] := Raw
  else
    FDrawVertices[Index] := TransformVertex(Raw, FXF);
  FDrawPos := 0;
  Dec(FVerticesLeft);
  if FVerticesLeft = 0 then
    FinishDraw;
end;

function CommandParameterBytes(Opcode: Byte): Integer; inline;
begin
  case Opcode of
    $00, $44, $48:
      Result := 0;
    $08:
      Result := 5;
    $80..$BF:
      Result := 2;
    $10, $20, $28, $30, $38, $40, $61:
      Result := 4;
  else
    Result := -1;
  end;
end;

procedure TGameCubeGX.StartCommand(Opcode: Byte);
begin
  var Bytes := CommandParameterBytes(Opcode);
  if Bytes = 0 then
  begin
    if not FPixelEventsPrepared and FCountFifoCycles then
      Dec(FFifoCycles, 6);
    Exit;
  end;
  if Bytes < 0 then
    raise EGameCubeGX.CreateFmt('Unsupported GameCube GX FIFO command %.2x', [Opcode]);
  FBytesPending := Bytes;
  FOpcode := Opcode;
  FPendingWord := 0;
end;

procedure TGameCubeGX.MaterializeStripRun(Count: Integer; const Registers: TGXXFRegisters);
begin
  for var Index := 0 to Count - 1 do
    FStripRunVertices[Index] := TransformVertex(FStripRunRaw[Index], Registers);
end;

function TGameCubeGX.TryDrawTriangleRun(Data, Tail: PByte; ReadAddress: Cardinal): Integer;
const
  MinPrimitives = 4;
  MaxPrimitives = 64;
  MaxPrimitiveVertices = 16;
begin
  Result := 0;
  var Opcode := Data^;
  var Fan := Opcode and $F8 = $A0;
  // Until a draw actually uses XF, the asynchronous presenter can fall
  // back to the CPU. Keep fan centers shared on that path.
  if Fan and FWaitForFanXF then
    Exit;
  var Stages := Integer(FBP[0] shr 10 and 15) + 1;
  if not FVertexPlanValid or (FVertexPlanVAT <> (Opcode and 7)) or (FVertexCode = nil) or
    not FVertexSpanSafe or (FDrawSize = 0) or (Stages >= 5) then
    Exit;

  var TriangleBytes := 3 * FDrawSize;
  var MaxBytes := Min(Tail - Data, MaxPrimitives * (3 + 4 * FDrawSize));
  if MaxBytes < MinPrimitives * (3 + TriangleBytes) then
    Exit;
  {$IFDEF VULKAN_PRESENT}
  if (ReadAddress <> FIFOLatched) and (FPendingEFBCopy <> nil) and
    FPendingEFBCopy^.Intersects(ReadAddress, Cardinal(MaxBytes)) and
    FRaster.PendingCopyTouches(ReadAddress, Cardinal(MaxBytes)) then
    Exit;
  {$ENDIF}

  // Identical opcodes keep the VAT and topology fixed. Restart the fan
  // center or strip parity at every header, preserving GX triangle order.
  var Limit := Data + MaxBytes;
  var Next := Data;
  var RunCount := 0;
  var Written := 0;
  var GuestVertices := 0;
  var LastCount := 0;
  while (Limit - Next >= 3 + TriangleBytes) and (Next[0] = Opcode) and
    (Next[1] = 0) and (Next[2] in [3..MaxPrimitiveVertices]) and (RunCount < MaxPrimitives) do
  begin
    var PrimitiveVertices := Integer(Next[2]);
    var Bytes := 3 + PrimitiveVertices * FDrawSize;
    if (Limit - Next < Bytes) or (Written + (PrimitiveVertices - 2) * TriangleBytes > Length(FStripRunInput)) then
      Break;
    var Vertices := Next + 3;
    Move(Vertices^, FStripRunInput[Written], TriangleBytes);
    Inc(Written, TriangleBytes);
    for var C := 3 to PrimitiveVertices - 1 do
    begin
      if Fan then
      begin
        Move(Vertices^, FStripRunInput[Written], FDrawSize);
        Move((Vertices + (C - 1) * FDrawSize)^, FStripRunInput[Written + FDrawSize], FDrawSize);
      end
      else
      begin
        var Reverse := C and 1;
        Move((Vertices + (C - 2 + Reverse) * FDrawSize)^, FStripRunInput[Written], FDrawSize);
        Move((Vertices + (C - 1 - Reverse) * FDrawSize)^, FStripRunInput[Written + FDrawSize], FDrawSize);
      end;
      Move((Vertices + C * FDrawSize)^, FStripRunInput[Written + 2 * FDrawSize], FDrawSize);
      Inc(Written, TriangleBytes);
    end;
    LastCount := PrimitiveVertices;
    Inc(GuestVertices, PrimitiveVertices);
    Inc(RunCount);
    Inc(Next, Bytes);
  end;
  if RunCount < MinPrimitives then
    Exit;

  var VertexCount := Written div FDrawSize;
  if not FRaster.CanTransformVertices(VertexCount div 3, Stages, VertexCount, FXF, $90) then
    Exit;
  {$IFDEF VULKAN_PRESENT}
  if VertexReadsPendingEFB(FIFOLatched, 0) and IndexedVerticesPending(@FStripRunInput[0], VertexCount) then
    Exit;
  {$ENDIF}
  SetLength(FStripRunRaw, VertexCount);
  FVertexLoad.Input := @FStripRunInput[0];
  FVertexLoad.Output := @FStripRunRaw[0];
  FVertexLoad.Count := VertexCount;
  if FVertexJit.Invoke(FVertexCode, NativeUInt(@FVertexLoad), 0, 0, 0) <> VertexCount then
    Exit;

  SetLength(FStripRunVertices, VertexCount);
  if not FPixelEventsPrepared and FCountFifoCycles then
    Dec(FFifoCycles, 6 * RunCount + 12 * GuestVertices);
  if FRaster.SubmitPrimitive($90, FStripRunVertices, FStripRunRaw, FXF, FBP, True, True, MaterializeStripRun) then
    FWaitForFanXF := False;

  // The FIFO snapshot still describes the last guest primitive, rather than the
  // temporary triangle list sent to the backend.
  SetLength(FDrawVertices, LastCount);
  var First := VertexCount - 3 * (LastCount - 2);
  SetLength(FRawVertices, LastCount);
  Move(FStripRunRaw[First], FRawVertices[0], 3 * SizeOf(TGXRawVertex));
  // Each additional vertex ends the next expanded triangle.
  for var Index := 3 to LastCount - 1 do
    FRawVertices[Index] := FStripRunRaw[First + (Index - 2) * 3 + 2];
  FDeferredVertexCount := LastCount;
  FDeferredXFSaved := False;
  Move((Next - FDrawSize)^, FDrawBuffer[0], FDrawSize);
  FPendingWord := Cardinal(LastCount);
  FDrawPos := 0;
  Result := Next - Data;
end;

procedure TGameCubeGX.ConsumeCommands(Data: PByte; Count: Integer; ReadAddress: Cardinal);
begin
  var Live := ReadAddress <> FIFOLatched;
  var Tail := Data + Count;
  var Start := Data;
  while Data < Tail do
  begin
    if FOpcode = 0 then
    begin
      if Live then
        FRaster.AccessRAM(ReadAddress + Cardinal(Data - Start), 1)
      else
        while (Tail - Data >= SizeOf(Cardinal)) and (Data^ = 0) do
        begin
          var Padding: Cardinal;
          Move(Data^, Padding, SizeOf(Padding));
          if Padding <> 0 then
            Break;
          Inc(Data, SizeOf(Cardinal));
          if not FPixelEventsPrepared and FCountFifoCycles then
            Dec(FFifoCycles, 6 * SizeOf(Cardinal));
        end;
      if Data = Tail then
        Break;
      if (FDisplayDepth <> 0) and (Data^ and $F8 in [$98, $A0]) then
      begin
        var GroupAddress := if Live then ReadAddress + Cardinal(Data - Start)else FIFOLatched;
        var Bytes := TryDrawTriangleRun(Data, Tail, GroupAddress);
        if Bytes <> 0 then
        begin
          Inc(Data, Bytes);
          Continue;
        end;
      end;
      StartCommand(Data^);
      Inc(Data);
      Continue;
    end;

    var Available := Integer(Tail - Data);
    if (FOpcode = $11) and (FBytesPending = 4) and (Available >= 8) and (FXFAddress < $1009) then
    begin
      // Ordinary XF registers have no per-word side effects. Leave writes
      // to format-dependent registers and partial words to ParseWord.
      var Words := Min(Min(Cardinal(Available div 4), FXFRemaining), $1009 - FXFAddress);
      if Live then
        FRaster.AccessRAM(ReadAddress + Cardinal(Data - Start), Words * 4);
      PreserveDeferredXF;
      for var WordIndex := 1 to Words do
      begin
        FXF[FXFAddress] := SwapGekkoWord(PCardinal(Data)^);
        Inc(FXFAddress);
        Inc(Data, 4);
      end;
      Dec(FXFRemaining, Words);
      if FXFRemaining = 0 then
      begin
        FOpcode := 0;
        FBytesPending := 0;
        FPendingWord := 0;
      end;
      Continue;
    end;
    if (FOpcode >= $80) and (FBytesPending = 0) then
    begin
      if (FVertexCode <> nil) and (FDrawPos = 0) and (Available >= FDrawSize) then
      begin
        var Size := FDrawSize;
        var LiveAddress := if Live then ReadAddress + Cardinal(Data - Start)else FIFOLatched;
        var Loaded := LoadNativeVertices(Data, Min(Available div Size, FVerticesLeft), LiveAddress);
        if Loaded <> 0 then
        begin
          Inc(Data, Loaded * Size);
          Continue;
        end;
      end;
      var Bytes := Min(Available, FDrawSize - FDrawPos);
      if Bytes <= 0 then
        raise EGameCubeGX.Create('Invalid GameCube GX vertex FIFO position');
      if Live then
        FRaster.AccessRAM(ReadAddress + Cardinal(Data - Start), Bytes);
      Move(Data^, FDrawBuffer[FDrawPos], Bytes);
      Inc(FDrawPos, Bytes);
      Inc(Data, Bytes);
      if FDrawPos = FDrawSize then
        CompleteDrawVertex;
      Continue;
    end;

    if (FOpcode = $08) and (FBytesPending = 5) then
    begin
      if Live then
        FRaster.AccessRAM(ReadAddress + Cardinal(Data - Start), 1);
      FVertexIndex := Data^;
      Dec(FBytesPending);
      Inc(Data);
      Continue;
    end;

    // Parameters have no side effects until their final byte is available.
    var Bytes := Min(Available, FBytesPending);
    if (Bytes < 1) or (Bytes > 4) then
      raise EGameCubeGX.Create('Invalid GameCube GX FIFO command position');
    if Live then
      FRaster.AccessRAM(ReadAddress + Cardinal(Data - Start), Bytes);
    case Bytes of
      1:
        FPendingWord := (FPendingWord shl 8) or Data^;
      2:
        FPendingWord := (FPendingWord shl 16) or (Cardinal(Data^) shl 8) or (Data + 1)^;
      3:
        FPendingWord := (FPendingWord shl 24) or (Cardinal(Data^) shl 16) or
          (Cardinal((Data + 1)^) shl 8) or (Data + 2)^;
      4:
        FPendingWord := (Cardinal(Data^) shl 24) or (Cardinal((Data + 1)^) shl 16) or
          (Cardinal((Data + 2)^) shl 8) or (Data + 3)^;
    end;
    Inc(Data, Bytes);
    Dec(FBytesPending, Bytes);
    if FBytesPending <> 0 then
      Continue;

    if FOpcode >= $80 then
    begin
      FVerticesLeft := Integer(FPendingWord);
      if FVerticesLeft = 0 then
        FOpcode := 0
      else
        StartDraw;
    end
    else
    begin
      var Parameter := FPendingWord;
      FPendingWord := 0;
      ParseWord(Parameter);
    end;
  end;
end;

function IndexedXFAddress(Base, Stride, Value: Cardinal): Cardinal; inline;
begin
  Result := (Base and $03FFFFFF) + (Value shr 16) * (Stride and $FF);
end;

function InlineVertexAttributes(const Attributes: array of TGXAttribute): Boolean;
begin
  for var Attribute in Attributes do
    if Attribute.Mode >= 2 then
      Exit(False);
  Result := True;
end;

function TGameCubeGX.FifoParser: TFifoParser;
begin
  Result := Default(TFifoParser);
  Result.Opcode := FOpcode;
  Result.PEValues[0] := FBP[$45];
  Result.PEValues[1] := FBP[$47];
  Result.PEValues[2] := FBP[$48];
  Result.CopySize := FBP[$4A];
  Result.CopyBase := FBP[$4B];
  Result.CopyStride := FBP[$4D];
  Result.CopyControl := FBP[$52];
  Result.DrawClocks := 6 + Length(FDrawVertices) * 12;
  Result.VertexIndex := FVertexIndex;
  Result.Parameter := FPendingWord;
  Result.ListAddress := FDisplayAddress;
  Result.Pending := FBytesPending;
  Result.BPMask := FBP[$FE];
  Result.TLUTSource := FBP[$64];
  Result.TLUTLoad := FBP[$65];
  if (FOpcode >= $80) and (FBytesPending = 0) then
  begin
    Result.Opcode := 0;
    Result.VertexBytes := FVerticesLeft * FDrawSize - FDrawPos;
    Result.InlineVertices := InlineVertexAttributes(FAttributes);
  end
  else if FOpcode = $11 then
  begin
    Result.Opcode := 0;
    Result.XFBytes := Integer(FXFRemaining - 1) * 4 + FBytesPending;
  end;
end;

function TGameCubeGX.TryPublishPreparedBurst: Boolean;
var
  Snapshot: TBytes;
begin
  Result := False;
  if FFifoInFlight and not FFifoProducerActive and not TrySynchronizeFifo then
    Exit;
  {$IFDEF VULKAN_PRESENT}
  // Publishing a burst must not resolve an EFB copy on the CPU producer.
  if (FPendingEFBCopy <> nil) and FPendingEFBCopy^.Intersects(FPI[2], SizeOf(TGatherBurst)) then
    Exit;
  {$ENDIF}
  if not FFifoProducerActive then
  begin
    if not CanAdvanceFifoProducer then
      Exit;
    FFifoProducerParser := FifoParser;
    FFifoProducerRegisters := FVertex;
  end;

  var Used := 0;
  var Pixel := Default(TPreparedPixelEvent);
  try
    if not ScanFifo(@FGather.Burst[0], SizeOf(TGatherBurst), 0, FFifoProducerParser, FFifoProducerRegisters,
      Snapshot, Used, Pixel, True) then
      Exit;
  except
    on E: EGameCubeGX do
      Exit;
  end;
  SetLength(Snapshot, Used);

  // The queued decoder uses the latched command bytes and the indexed XF
  // snapshot. PI and CP stay on the producer until a command needs live RAM.
  PublishGather(FGather.Burst, False);
  SetFifoRegister(FIFORead, FPI[2]);
  SetFifoRegister(FIFODistance, 0);
  PublishCommandInterrupt;
  var PixelPrepared := FFifoDeterministic and Assigned(FPixelEvent) and (Pixel.Flags <> 0);
  if PixelPrepared then
    PublishPreparedPixel(Pixel);
  FFifoWorker.Enqueue(@FGather.Burst[0], nil, Snapshot, True, PixelPrepared);
  FQueuedVertexBytes := 0;
  FFifoProducerActive := True;
  FFifoInFlight := True;
  Result := True;
end;

procedure TGameCubeGX.PublishBatch;
begin
  FFifoWorker.Enqueue(nil, nil, nil, True, True);
end;

procedure TGameCubeGX.ExecuteBatch(First, Limit: Integer);
begin
  while First < Limit do
  begin
    var Start := First;
    Inc(First);
    if FOpAddress[Start] = FIFOLatched then
    begin
      // Stop at every MEM1 update. Adjacent command bytes are immutable
      // and the vertex loader can consume them in one pass.
      while (First < Limit) and (FOpAddress[First] = FIFOLatched) do
        Inc(First);
      ConsumeCommands(@FOpData[Start][0], (First - Start) * SizeOf(TGatherBurst), FIFOLatched);
    end
    else
      StoreGather(FOpAddress[Start], FOpData[Start]);
  end;
end;

// Only the producer reads this hazard list. Reserve the destination
// before exposing a texture copy to the decoder. Subsequent CPU reads,
// buffered stores and FIFO fetches must all respect the same range.
function TGameCubeGX.ReserveTextureCopy(const State: TFifoParser): Boolean;
begin
  // Display copies can prefetch the next burst on the calling thread.
  if State.CopyControl and $4000 <> 0 then
    Exit(False);
  var Stride := (State.CopyStride and $3FF) shl 5;
  if Stride = 0 then
    Exit(True);
  var First := (State.CopyBase and $1FFFFF) shl 5;
  // Bound the bytes written by CopyTexture, including the last
  // padded tile and all intervening strides. EFB clipping can only
  // reduce this range.
  var Format := (State.CopyControl shr 4 and 7) or (State.CopyControl and 8);
  var BlockW, BlockH, BlockSize: Integer;
  if not GXTextureCopyLayout(Format, BlockW, BlockH, BlockSize) then
    Exit(False);
  var Step := 1 + Ord(State.CopyControl and $200 <> 0);
  var LastRow := (State.CopySize shr 10 and $3FF) div Cardinal(BlockH * Step);
  var LastColumn := (State.CopySize and $3FF) div Cardinal(BlockW * Step);
  var Limit := First + LastRow * Stride + (LastColumn + 1) * Cardinal(BlockSize);
  if Limit > Cardinal(FRAM.Size) then
    Exit(False);
  for var Index := 0 to FWorkerRegionCount - 1 do
    if (First >= FWorkerRegions[Index].First) and (Limit <= FWorkerRegions[Index].Limit) then
      Exit(True);
  if FWorkerRegionCount = Length(FWorkerRegions) then
    Exit(False);
  if (FWorkerCopies.Limit = 0) or (First < FWorkerCopies.First) then
    FWorkerCopies.First := First;
  FWorkerCopies.Limit := Max(FWorkerCopies.Limit, Limit);
  // A negative count means the combined range is already conservative.
  if FWorkerRegionCount >= 0 then
  begin
    FWorkerRegions[FWorkerRegionCount].First := First;
    FWorkerRegions[FWorkerRegionCount].Limit := Limit;
    Inc(FWorkerRegionCount);
  end;
  Result := True;
end;

function TGameCubeGX.WorkerCopyTouches(Address, Count: Cardinal): Boolean;
begin
  if not FWorkerCopies.Intersects(Address, Count) then
    Exit(False);
  for var Index := 0 to FWorkerRegionCount - 1 do
    if FWorkerRegions[Index].Intersects(Address, Count) then
      Exit(True);
  Result := FWorkerRegionCount < 0;
end;

function TGameCubeGX.PendingWrites(Address, Count: Cardinal): Boolean;
begin
  if (Count = 0) or (Address >= Cardinal(FRAM.Size)) then
    Exit(False);
  var Last := Cardinal(Min(UInt64(FRAM.Size), UInt64(Address) + Count) - 1);
  if (Address shr 5) = (Last shr 5) then
    Exit(FLatest[Address shr 5] <> 0);
  for var Page := Address shr 12 to Last shr 12 do
    if FWrittenPages[Page] <> 0 then
      for var Line := Max(Address shr 5, Page shl 7) to Min(Last shr 5, (Page shl 7) + 127) do
        if FLatest[Line] <> 0 then
          Exit(True);
  Result := False;
end;

function TGameCubeGX.BufferedLine(Address: Cardinal): PByte;
begin
  Result := nil;
  if (FOpCount = 0) or (Address and 31 <> 0) or (UInt64(Address) + SizeOf(TGatherBurst) > UInt64(FRAM.Size)) or
    WorkerCopyTouches(Address, SizeOf(TGatherBurst)) then
    Exit;
  // Only Gekko reads the forwarding index. The selected bytes cannot
  // change until the next fence, even if the worker has stored the line.
  var Slot := FLatest[Address shr 5];
  if Slot = 0 then
    Result := FRAM.Data + Address
  else
    Result := @FOpData[Slot - 1][0];
end;

function TGameCubeGX.BufferStore(Address, Value, Size: Cardinal): Boolean;
begin
  if (Size > SizeOf(Value)) or ((Address and 31) + Size > 32) then
    Exit(False);
  var Base := Address and not Cardinal(31);
  var Line := BufferedLine(Base);
  if (Line = nil) or not BufferWrite(Base, Line) then
    Exit(False);
  Move(Value, FOpData[FOpCount - 1][Address - Base], Size);
  Result := True;
end;

function TGameCubeGX.BufferWrite(Address: Cardinal; Data: PByte): Boolean;
begin
  if (FOpCount = 0) or (FOpCount = Length(FOpData)) or (Address and 31 <> 0) or
    (UInt64(Address) + SizeOf(TGatherBurst) > UInt64(FRAM.Size)) or
    WorkerCopyTouches(Address, SizeOf(TGatherBurst)) then
    Exit(False);
  FOpAddress[FOpCount] := Address;
  Move(Data^, FOpData[FOpCount][0], SizeOf(TGatherBurst));
  Inc(FOpCount);
  FLatest[Address shr 5] := FOpCount;
  FWrittenPages[Address shr 12] := 1;
  Result := True;
end;

function TGameCubeGX.TryParallelBurst(Address: Cardinal): Boolean;
begin
  Result := False;
  if FOpCount = Length(FOpData) then
    SynchronizeFifo;
  if FOpCount = 0 then
  begin
    // Take the initial snapshot while GX is idle. Only the producer adds
    // new destinations, even if the worker has already resolved a copy.
    FWorkerRegionCount := 0;
    FWorkerCopies := Default(TGameCubeRAMRange);
    FFifoProducerParser := FifoParser;
    FFifoProducerRegisters := FVertex;
    {$IFDEF VULKAN_PRESENT}
    if FPendingEFBCopy <> nil then
      FWorkerCopies := FPendingEFBCopy^;
    if FWorkerCopies.Limit <> 0 then
      FWorkerRegionCount := FRaster.PendingCopyRanges(FWorkerRegions);
    {$ENDIF}
  end;
  if WorkerCopyTouches(Address, SizeOf(TGatherBurst)) then
    Exit;
  var Data := FRAM.Data + Address;
  var Slot := FLatest[Address shr 5];
  if Slot <> 0 then
    Data := @FOpData[Slot - 1][0];
  // Only the final vertex charges the draw and can expose a new command.
  if FFifoProducerParser.VertexBytes > SizeOf(TGatherBurst) then
    Dec(FFifoProducerParser.VertexBytes, SizeOf(TGatherBurst))
  else
  begin
    var Snapshot: TBytes;
    var Used := 0;
    var Pixel := Default(TPreparedPixelEvent);
    try
      if not ScanFifo(Data, SizeOf(TGatherBurst), 0, FFifoProducerParser, FFifoProducerRegisters,
        Snapshot, Used, Pixel, False, True) then
        Exit;
    except
      on E: EGameCubeGX do
        Exit;
    end;
    // Commit only after the entire burst passes the timing scan.
    // The queued decoder updates BP with FPixelEventsPrepared set.
    if Pixel.Flags <> 0 then
      FPixelEvent(FDecodeClock, (UInt64(FDecodeStartCycles - FFifoCycles) + Pixel.Delay) * 100 div UInt64(FFifoClockPercent),
        Pixel.Flags);
    Dec(FFifoCycles, Int64(Pixel.Clocks));
  end;
  FOpAddress[FOpCount] := FIFOLatched;
  Move(Data^, FOpData[FOpCount][0], SizeOf(TGatherBurst));
  Inc(FOpCount);
  FFifoInFlight := True;
  if FOpCount - FPublishedOps >= ParallelBatchSize then
    PublishBatch;
  Result := True;
end;

function TGameCubeGX.TryQueueTimedBurst(const Burst: TGatherBurst): Boolean;
begin
  Result := False;
  if not FFifoProducerActive then
  begin
    FFifoProducerParser := FifoParser;
    FFifoProducerRegisters := FVertex;
    FFifoRAMFirst := FifoRegister(FIFOBase) and FIFOAddressMask;
    FFifoRAMLimit := (FifoRegister(FIFOEnd) and FIFOAddressMask) + SizeOf(Burst);
  end;
  var Parser := FFifoProducerParser;
  var Registers := FFifoProducerRegisters;
  var Snapshot: TBytes;
  var Used := 0;
  var Pixel := Default(TPreparedPixelEvent);
  try
    if not ScanFifo(@Burst[0], SizeOf(Burst), 0, Parser, Registers, Snapshot, Used, Pixel, True) then
      Exit;
  except
    on E: EGameCubeGX do
      Exit;
  end;
  FFifoProducerParser := Parser;
  FFifoProducerRegisters := Registers;
  SetLength(Snapshot, Used);
  if Pixel.Flags <> 0 then
    FPixelEvent(FDecodeClock, (UInt64(FDecodeStartCycles - FFifoCycles) + Pixel.Delay) * 100 div UInt64(FFifoClockPercent),
      Pixel.Flags);
  Dec(FFifoCycles, Int64(Pixel.Clocks));
  FFifoWorker.Enqueue(@Burst[0], nil, Snapshot, True, True);
  FFifoProducerActive := True;
  FFifoInFlight := True;
  Result := True;
end;

function BPVideoEvent(RegisterIndex, Value: Cardinal): Cardinal;
begin
  case RegisterIndex of
    $45:
      if Value and 2 <> 0 then
        Exit(GXFinishInterrupt);
    $47:
      Exit(GXPublishToken or Word(Value));
    $48:
      Exit(GXPublishToken or GXTokenInterrupt or Word(Value));
  end;
  Result := 0;
end;

procedure TGameCubeGX.PublishPreparedPixel(const Pixel: TPreparedPixelEvent);
begin
  if (Pixel.Flags <> 0) and Assigned(FPixelEvent) then
    FPixelEvent(FInputClock, Pixel.Delay, Pixel.Flags);
end;

procedure TGameCubeGX.DecodePreparedBurst(const Burst: TGatherBurst);
begin
  ConsumeCommands(@Burst[0], SizeOf(Burst), FIFOLatched);
  if FFifoSnapshotOffset <> Length(FFifoSnapshot) then
    raise EGameCubeGX.Create('GameCube GX FIFO snapshot was not fully consumed');
end;

function TGameCubeGX.ScanFifo(Data: PByte; Size, Depth: Integer; var State: TFifoParser; var Registers: TVertexRegisters; var Snapshot: TBytes; var Used: Integer; var Pixel: TPreparedPixelEvent; PublishAhead, TimingOnly: Boolean): Boolean;
const
  MaxSnapshot = 1024 * 1024;

  function Capture(Address, Size: Cardinal): Boolean;
  begin
    if (Address > Cardinal(FRAM.Size)) or (Size > Cardinal(FRAM.Size) - Address) or
      (Size > Cardinal(MaxSnapshot - Used)) then
      Exit(False);
    if TimingOnly then
    begin
      // Only display lists are dereferenced by the timing scan. Indexed
      // data and palettes are read later, after earlier writes on GX.
      if (State.Opcode = $41) and (WorkerCopyTouches(Address, Size) or PendingWrites(Address, Size)) then
        Exit(False);
      Inc(Used, Size);
      Exit(True);
    end;
    // The producer has not yet written the current burst. A dependency on the
    // ring must be read by the ordered execution path after publication.
    if PublishAhead and (Size <> 0) and
      (Address < FFifoRAMLimit) and (UInt64(Address) + Size > FFifoRAMFirst) then
      Exit(False);
    if Size <> 0 then
    begin
      {$IFDEF VULKAN_PRESENT}
      if PublishAhead and (FPendingEFBCopy <> nil) and FPendingEFBCopy^.Intersects(Address, Size) then
        Exit(False);
      {$ENDIF}
      if not PublishAhead then
        FRaster.AccessRAM(Address, Size);
      if Used + Integer(Size) > Length(Snapshot) then
        SetLength(Snapshot, Max(Used + Integer(Size), Min(MaxSnapshot, Max(256, Length(Snapshot) * 2))));
      Move(FRAM.Data[Address], Snapshot[Used], Size);
      Inc(Used, Size);
    end;
    Result := True;
  end;

begin
  var Cursor := 0;
  while Cursor < Size do
  begin
    if State.VertexBytes <> 0 then
    begin
      var Bytes := Min(Size - Cursor, State.VertexBytes);
      // The decoder may unpack inline vertices while the producer owns MEM1.
      // Keep draw completion and indexed vertex fetches on the fenced path.
      if PublishAhead and (not State.InlineVertices or (Bytes = State.VertexBytes)) then
        Exit(False);
      Inc(Cursor, Bytes);
      Dec(State.VertexBytes, Bytes);
      if State.VertexBytes = 0 then
        Inc(Pixel.Clocks, UInt64(State.DrawClocks));
      Continue;
    end;
    if State.XFBytes <> 0 then
    begin
      var Bytes := Min(Size - Cursor, State.XFBytes);
      Inc(Cursor, Bytes);
      Dec(State.XFBytes, Bytes);
      Continue;
    end;
    if State.Opcode = 0 then
    begin
      State.Opcode := Data[Cursor];
      Inc(Cursor);
      State.Pending := CommandParameterBytes(State.Opcode);
      if State.Pending < 0 then
        Exit(False);
      if State.Pending = 0 then
      begin
        State.Opcode := 0;
        Inc(Pixel.Clocks, 6);
        Continue;
      end;
      State.Parameter := 0;
    end;
    if (Cursor < Size) and (State.Opcode = $08) and (State.Pending = 5) then
    begin
      State.VertexIndex := Data[Cursor];
      Inc(Cursor);
      Dec(State.Pending);
    end;
    // A complete parameter replaces all four bytes of the shift register.
    if (State.Pending = 4) and (Size - Cursor >= 4) then
    begin
      State.Parameter := SwapGekkoWord(PCardinal(Data + Cursor)^);
      Inc(Cursor, 4);
      State.Pending := 0;
    end
    else if (State.Pending = 2) and (Size - Cursor >= 2) then
    begin
      State.Parameter := (State.Parameter shl 16) or (Cardinal(Data[Cursor]) shl 8) or Data[Cursor + 1];
      Inc(Cursor, 2);
      State.Pending := 0;
    end;
    while (Cursor < Size) and (State.Pending <> 0) do
    begin
      State.Parameter := (State.Parameter shl 8) or Data[Cursor];
      Inc(Cursor);
      Dec(State.Pending);
    end;
    if State.Pending <> 0 then
      Break;
    var Value := State.Parameter;
    case State.Opcode of
      $08:
        begin
          Inc(Pixel.Clocks, 12);
          Registers[State.VertexIndex] := Value;
        end;
      $10:
        begin
          var Words := (Integer(Value shr 16 and 15) + 1);
          Inc(Pixel.Clocks, 18 + UInt64(Words) * 6);
          State.XFBytes := Words * 4;
        end;
      $20, $28, $30, $38:
        begin
          Inc(Pixel.Clocks, 6);
          var Index := 12 + ((State.Opcode - $20) shr 3);
          var Words := (Value shr 12 and 15) + 1;
          var Address := IndexedXFAddress(Registers[$A0 + Index], Registers[$B0 + Index], Value);
          if (Value and $FFF) + Words > Cardinal(Length(FXF)) then
            Exit(False);
          if not Capture(Address, Words * 4) then
            Exit(False);
        end;
      $40:
        begin
          State.ListAddress := Value and $03FFFFFF;
          State.Opcode := $41;
          State.Pending := 4;
          State.Parameter := 0;
          Continue;
        end;
      $41:
        begin
          {$IFDEF VULKAN_PRESENT}
          // Leaving a nested list may flush queued raster work.
          if PublishAhead and (FPendingEFBCopy <> nil) and (FPendingEFBCopy^.Limit <> 0) then
            Exit(False);
          {$ENDIF}
          Inc(Pixel.Clocks, 6);
          if (Depth = 8) or not Capture(State.ListAddress, Value) then
            Exit(False);
          if Value <> 0 then
          begin
            var List := Default(TFifoParser);
            List.BPMask := State.BPMask;
            List.TLUTSource := State.TLUTSource;
            List.TLUTLoad := State.TLUTLoad;
            List.PEValues := State.PEValues;
            List.CopySize := State.CopySize;
            List.CopyBase := State.CopyBase;
            List.CopyStride := State.CopyStride;
            List.CopyControl := State.CopyControl;
            // Recursion may grow Snapshot. Walk MEM1 on the producer; earlier
            // prepared bursts cannot write it, and the ring is excluded.
            if not ScanFifo(@FRAM.Data[State.ListAddress], Integer(Value), Depth + 1, List, Registers, Snapshot, Used, Pixel, PublishAhead, TimingOnly) then
              Exit(False);
            State.BPMask := List.BPMask;
            State.TLUTSource := List.TLUTSource;
            State.TLUTLoad := List.TLUTLoad;
            State.PEValues := List.PEValues;
            State.CopySize := List.CopySize;
            State.CopyBase := List.CopyBase;
            State.CopyStride := List.CopyStride;
            State.CopyControl := List.CopyControl;
          end;
        end;
      $61:
        begin
          Inc(Pixel.Clocks, 12);
          var RegisterIndex := Value shr 24;
          // A single PE event can be timed by the producer. Keep the
          // synchronous decoder for callbacks without a guest clock,
          // nested lists and bursts containing several event writes.
          if TimingOnly and (RegisterIndex in [$45, $47, $48]) and
            ((Depth <> 0) or not FCountFifoCycles or not Assigned(FPixelEvent) or (Pixel.Flags <> 0)) then
            Exit(False);
          // Only the parallel timing scan guards later MEM1 reads.
          if ((RegisterIndex = $52) and not TimingOnly) or (PublishAhead and (RegisterIndex in [$55, $56, $E0..$E7])) then
            Exit(False);
          case RegisterIndex of
            $45, $47, $48:
              begin
                var Slot := Integer(RegisterIndex) - $45 - Ord(RegisterIndex <> $45);
                var NewValue := (State.PEValues[Slot] and not State.BPMask) or (Value and State.BPMask);
                State.PEValues[Slot] := NewValue;
                var Flags := BPVideoEvent(RegisterIndex, NewValue);
                if Flags <> 0 then
                begin
                  if Pixel.Flags = 0 then
                    Pixel.Delay := Pixel.Clocks;
                  if Flags and GXPublishToken <> 0 then
                    Pixel.Flags := Pixel.Flags and not Cardinal($FFFF);
                  Pixel.Flags := Pixel.Flags or Flags;
                end;
              end;
            $4A:
              State.CopySize := (State.CopySize and not State.BPMask) or (Value and State.BPMask);
            $4B:
              State.CopyBase := (State.CopyBase and not State.BPMask) or (Value and State.BPMask);
            $4D:
              State.CopyStride := (State.CopyStride and not State.BPMask) or (Value and State.BPMask);
            $52:
              begin
                State.CopyControl := (State.CopyControl and not State.BPMask) or (Value and State.BPMask);
                // A nested list may overwrite its own remaining commands.
                if (Depth <> 0) or not ReserveTextureCopy(State) then
                  Exit(False);
              end;
            $64:
              State.TLUTSource := (State.TLUTSource and not State.BPMask) or (Value and State.BPMask);
            $65:
              begin
                State.TLUTLoad := (State.TLUTLoad and not State.BPMask) or (Value and State.BPMask);
                var Address, Offset, Count: Cardinal;
                if FRaster.TLUTUploadRange(State.TLUTSource, State.TLUTLoad, Address, Offset, Count) and
                  not Capture(Address, Count) then
                  Exit(False);
              end;
          end;
          if RegisterIndex = $FE then
            State.BPMask := Value and $FFFFFF
          else
            State.BPMask := $FFFFFF;
        end;
      $80..$BF:
        if Value <> 0 then
        begin
          var VAT := State.Opcode and 7;
          var Layout: ^TScanFormat := @FScanFormats[VAT];
          if not Layout.Valid or (Layout.VCDLow <> Registers[$50]) or (Layout.VCDHigh <> Registers[$60]) or
            (Layout.VAT0 <> Registers[$70 + VAT]) or (Layout.VAT1 <> Registers[$80 + VAT]) or
            (Layout.VAT2 <> Registers[$90 + VAT]) then
          begin
            var Attributes: TVertexAttributes;
            var Flags: Cardinal;
            Layout.Stride := VertexLayout(Registers, VAT, Attributes, Flags);
            Layout.InlineVertices := InlineVertexAttributes(Attributes);
            Layout.VCDLow := Registers[$50];
            Layout.VCDHigh := Registers[$60];
            Layout.VAT0 := Registers[$70 + VAT];
            Layout.VAT1 := Registers[$80 + VAT];
            Layout.VAT2 := Registers[$90 + VAT];
            Layout.Valid := True;
          end;
          State.VertexBytes := Integer(Value) * Layout.Stride;
          State.DrawClocks := 6 + Integer(Value) * 12;
          if State.VertexBytes = 0 then
            Inc(Pixel.Clocks, UInt64(State.DrawClocks));
          if PublishAhead then
          begin
            State.InlineVertices := Layout.InlineVertices;
            if (State.VertexBytes = 0) or not State.InlineVertices then
              Exit(False);
          end;
        end;
    end;
    State.Opcode := 0;
  end;
  Result := (Depth = 0) or ((State.Opcode = 0) and (State.VertexBytes = 0) and (State.XFBytes = 0));
end;

procedure TGameCubeGX.PreprocessFifo(out Prepared, Snapshot: TBytes; out Pixel: TPreparedPixelEvent);
const
  MaxBursts = 64;
var
  Registers: TVertexRegisters;
  Parser: TFifoParser;
  Input: array[0..MaxBursts - 1] of TGatherBurst;
  SnapshotData: TBytes;
  Used: Integer;
begin
  Prepared := nil;
  Snapshot := nil;
  Pixel := Default(TPreparedPixelEvent);
  var First := FifoRegister(FIFOBase) and FIFOAddressMask;
  var Last := FifoRegister(FIFOEnd) and FIFOAddressMask;
  var Address := FifoRegister(FIFORead) and FIFOAddressMask;
  var Distance := FifoRegister(FIFODistance);
  if (First > Last) or (Address < First) or (Address > Last) or
    (UInt64(Last) + SizeOf(TGatherBurst) > UInt64(FRAM.Size)) or
    (Distance > Last - First + SizeOf(TGatherBurst)) then
    Exit;
  var StopAddress := High(Cardinal);
  if FCP[1] and CPBreakpointEnable <> 0 then
    StopAddress := FifoRegister(FIFOBreakpoint) and FIFOAddressMask;
  var Limit := Min(Cardinal(MaxBursts), Distance div SizeOf(TGatherBurst));
  if (Limit = 0) or (Address = StopAddress) then
    Exit;

  Registers := FVertex;
  Parser := FifoParser;
  Used := 0;
  var Offset := 0;
  if Parser.VertexBytes >= Integer(Limit * SizeOf(TGatherBurst)) then
    Exit;

  for var Index := 1 to Limit do
  begin
    if Address = StopAddress then
      Break;
    var OldUsed := Used;
    var OldPixel := Pixel;
    try
      FRaster.AccessRAM(Address, SizeOf(TGatherBurst));
      Move(FRAM.Data[Address], Input[Index - 1][0], SizeOf(TGatherBurst));
      if not ScanFifo(@Input[Index - 1][0], SizeOf(TGatherBurst), 0, Parser, Registers, SnapshotData, Used, Pixel, False) then
      begin
        Used := OldUsed;
        Pixel := OldPixel;
        Break;
      end;
    except
      // Only the execution parser reports malformed commands to the guest.
      on E: EGameCubeGX do
      begin
        Used := OldUsed;
        Pixel := OldPixel;
        Break;
      end;
    end;
    Inc(Offset, SizeOf(TGatherBurst));
    Address := NextPointer(Address, First, Last);
  end;
  // The decoder needs the prepared bytes when either external data or PE events were captured.
  if (Used = 0) and (Pixel.Flags = 0) then
    Exit;
  SetLength(Prepared, Offset);
  Move(Input[0][0], Prepared[0], Offset);
  SetLength(SnapshotData, Used);
  Snapshot := SnapshotData;
end;

function TGameCubeGX.TakeFifoSnapshot(Size: Cardinal): PByte;
begin
  if Size > Cardinal(Length(FFifoSnapshot) - FFifoSnapshotOffset) then
    raise EGameCubeGX.Create('GameCube GX FIFO snapshot is truncated');
  Result := @FFifoSnapshot[FFifoSnapshotOffset];
  Inc(FFifoSnapshotOffset, Size);
end;

procedure TGameCubeGX.LoadIndexedXF(Value: Cardinal);
begin
  var ArrayIndex := 12 + ((FOpcode - $20) shr 3);
  var Address := IndexedXFAddress(FVertex[$A0 + ArrayIndex], FVertex[$B0 + ArrayIndex], Value);
  var Dest := Value and $FFF;
  var Count := ((Value shr 12) and 15) + 1;
  if (Address > Cardinal(FRAM.Size) - Count * 4) or (Dest + Count > Cardinal(Length(FXF))) then
    raise EGameCubeGX.Create('Invalid GameCube indexed XF load');
  PreserveDeferredXF;
  if (Dest <= $1009) and (Dest + Count > $1009) then
    FVertexPlanValid := False;
  if FFifoSnapshot = nil then
  begin
    FRaster.AccessRAM(Address, Count * 4);
    for var Index: Cardinal := 0 to Count - 1 do
      FXF[Dest + Index] := FRAM.ReadBE32(Address + Index * 4);
  end
  else
  begin
    var Data := TakeFifoSnapshot(Count * 4);
    for var Index: Cardinal := 0 to Count - 1 do
    begin
      FXF[Dest + Index] := (Cardinal(Data[0]) shl 24) or (Cardinal(Data[1]) shl 16) or
        (Cardinal(Data[2]) shl 8) or Data[3];
      Inc(Data, 4);
    end;
  end;
end;

procedure TGameCubeGX.ParseWord(Value: Cardinal);
begin
  case FOpcode of
    $08:
      begin
        if not FPixelEventsPrepared and FCountFifoCycles then
          Dec(FFifoCycles, 12);
        if (FVertex[FVertexIndex] <> Value) and ((FVertexIndex in [$30, $40, $50, $60]) or
          (FVertexIndex in [$70..$77, $80..$87, $90..$97, $A0..$AB, $B0..$BB])) then
          FVertexPlanValid := False;
        FVertex[FVertexIndex] := Value;
      end;
    $10:
      begin
        FXFRemaining := (Value shr 16 and 15) + 1;
        if not FPixelEventsPrepared and FCountFifoCycles then
          Dec(FFifoCycles, 18 + 6 * FXFRemaining);
        FXFAddress := Value and $FFFF;
        FOpcode := $11;
        FBytesPending := 4;
        Exit;
      end;
    $11:
      begin
        if FXFAddress < Cardinal(Length(FXF)) then
        begin
          PreserveDeferredXF;
          if (FXF[FXFAddress] <> Value) and
            ((FXFAddress = $1009) or ((FXFAddress >= $103F) and (FXFAddress <= $1047))) then
            FVertexPlanValid := False;
          FXF[FXFAddress] := Value;
        end;
        Inc(FXFAddress);
        Dec(FXFRemaining);
        if FXFRemaining <> 0 then
        begin
          FBytesPending := 4;
          Exit;
        end;
      end;
    $20, $28, $30, $38:
      begin
        if not FPixelEventsPrepared and FCountFifoCycles then
          Dec(FFifoCycles, 6);
        LoadIndexedXF(Value);
      end;
    $40:
      begin
        FDisplayAddress := Value and $03FFFFFF;
        FOpcode := $41;
        FBytesPending := 4;
        Exit;
      end;
    $41:
      begin
        if not FPixelEventsPrepared and FCountFifoCycles then
          Dec(FFifoCycles, 6);
        var Address := FDisplayAddress;
        if (FDisplayDepth = 8) or (Address > Cardinal(FRAM.Size)) or
          (Value > Cardinal(FRAM.Size) - Address) then
          raise EGameCubeGX.Create('Invalid GameCube GX display list');
        FOpcode := 0;
        // Nested lists run synchronously. Guest CPU and DMA cannot modify
        // sampled MEM1 between their commands; GX copies invalidate the scope.
        if FDisplayDepth = 0 then
          FRaster.SetTextureMemoryScope(True);
        Inc(FDisplayDepth);
        try
          if Value <> 0 then
          begin
            if FFifoSnapshot <> nil then
              ConsumeCommands(TakeFifoSnapshot(Value), Integer(Value), FIFOLatched)
            else
              ConsumeCommands(@FRAM.Data[Address], Integer(Value), Address);
          end;
          if FOpcode <> 0 then
            raise EGameCubeGX.Create('Truncated GameCube GX display list');
        finally
          Dec(FDisplayDepth);
          if FDisplayDepth = 0 then
          try
            FRaster.FlushSmallDraws(FBP);
          finally
            FRaster.SetTextureMemoryScope(False);
          end;
        end;
      end;
    $61:
      begin
        if not FPixelEventsPrepared and FCountFifoCycles then
          Dec(FFifoCycles, 12);
        WriteBP(Value);
      end;
  end;
  FOpcode := 0;
end;

procedure TGameCubeGX.AcceptPixelEvent(Flags: Cardinal);
begin
  if Flags and GXPublishToken <> 0 then
    FToken := Word(Flags);
  FTokenIRQ := FTokenIRQ or (Flags and GXTokenInterrupt <> 0);
  FFinishIRQ := FFinishIRQ or (Flags and GXFinishInterrupt <> 0);
end;

procedure TGameCubeGX.PublishPixelEvent(Flags: Cardinal);
begin
  if (Flags = 0) or FPixelEventsPrepared then
    Exit;
  if Assigned(FPixelEvent) then
  begin
    var Spent: UInt64 := 0;
    if not FPixelEventsPrepared and FCountFifoCycles then
      Spent := UInt64(Max(Int64(0), FDecodeStartCycles - FFifoCycles));
    if FTimedFifo then
      Spent := Spent * 100 div UInt64(FFifoClockPercent);
    FPixelEvent(FDecodeClock, Spent, Flags);
  end
  else
    AcceptPixelEvent(Flags);
end;

procedure TGameCubeGX.WriteBP(Value: Cardinal);
begin
  var RegisterIndex := Value shr 24;
  if RegisterIndex = $FE then
  begin
    FBP[$FE] := Value and $FFFFFF;
    Exit;
  end;
  var Old := FBP[RegisterIndex];
  var Mask := FBP[$FE];
  var NewValue := (Old and not Mask) or (Value and Mask);
  // Writes with side effects, including copies into RAM or TLUT, order the batch
  // even when the value written is the same as the last register value.
  if (FDisplayDepth <> 0) and ((NewValue <> Old) or
    (RegisterIndex in [$45, $47, $48, $52, $55, $56, $57, $65, $E0..$E7])) then
    FRaster.FlushSmallDraws(FBP);
  if (RegisterIndex >= $E0) and (RegisterIndex <= $E7) and (NewValue and $800000 <> 0) then
  begin
    FRaster.WriteKonst(RegisterIndex - $E0, NewValue);
    FBP[$FE] := $FFFFFF;
    Exit;
  end;
  FBP[RegisterIndex] := NewValue;
  FBP[$FE] := $FFFFFF;
  case RegisterIndex of
    $45, $47, $48:
      PublishPixelEvent(BPVideoEvent(RegisterIndex, NewValue));
    $52:
      begin
        if NewValue and $4000 <> 0 then
          PrefetchBeforeDisplayCopy;
        FRaster.CopyBuffer(FBP);
      end;
    $55, $56:
      FRaster.WriteBoundingBox(RegisterIndex - $55, NewValue);
    $57:
      FRaster.ClearPixelMetrics;
    $65:
      begin
        var Snapshot: PByte := nil;
        if FFifoSnapshot <> nil then
        begin
          var Address, Offset, Count: Cardinal;
          if FRaster.TLUTUploadRange(FBP[$64], NewValue, Address, Offset, Count) then
            Snapshot := TakeFifoSnapshot(Count);
        end;
        FRaster.LoadTLUT(FBP[$64], NewValue, Snapshot);
      end;
  end;
end;

procedure TGameCubeGX.SerializeState(State: TStateArchive);
begin
  SynchronizeFifo;
  // The archive stores the original homogeneous vertex format, even after an
  // XF packet has been queued on the device. Materialize only when requested.
  if State.Loading then
  begin
    FQueuedVertexBytes := 0;
    FVertexCode := nil;
    FVertexPlanValid := False;
    FDeferXF := False;
    FDeferredVertexCount := 0;
  end
  else if FDeferXF then
  begin
    MaterializeVertices(Length(FDrawVertices) - FVerticesLeft, FXF);
    FDeferXF := False;
  end
  else if FDeferredVertexCount <> 0 then
  begin
    if FDeferredXFSaved then
      MaterializeVertices(FDeferredVertexCount, FDeferredXF)
    else
      MaterializeVertices(FDeferredVertexCount, FXF);
    FDeferredVertexCount := 0;
  end;

  State.Field(FPI, SizeOf(FPI));
  State.Field(FCP, SizeOf(FCP));
  State.Field(FPE, SizeOf(FPE));
  State.Field(FBP, SizeOf(FBP));
  State.Field(FVertex, SizeOf(FVertex));
  State.Field(FXF, SizeOf(FXF));
  State.Field(FGather.Burst, SizeOf(TGatherBurst));
  State.Field(FGatherCount, SizeOf(FGatherCount));
  State.Field(FOpcode, SizeOf(FOpcode));
  State.Field(FVertexIndex, SizeOf(FVertexIndex));
  State.Field(FPendingWord, SizeOf(FPendingWord));
  State.Field(FDisplayAddress, SizeOf(FDisplayAddress));
  State.Field(FXFAddress, SizeOf(FXFAddress));
  State.Field(FXFRemaining, SizeOf(FXFRemaining));
  State.Field(FBytesPending, SizeOf(FBytesPending));
  State.Field(FDisplayDepth, SizeOf(FDisplayDepth));
  State.Field(FToken, SizeOf(FToken));
  State.Field(FPipeMasks, SizeOf(FPipeMasks));
  State.Field(FTokenIRQ, SizeOf(FTokenIRQ));
  State.Field(FFinishIRQ, SizeOf(FFinishIRQ));
  State.Field(FDrawBuffer, SizeOf(FDrawBuffer));
  State.Field(FAttributes, SizeOf(FAttributes));
  State.Field(FMatrixFlags, SizeOf(FMatrixFlags));
  State.Field(FDrawPos, SizeOf(FDrawPos));
  State.Field(FDrawSize, SizeOf(FDrawSize));
  State.Field(FVerticesLeft, SizeOf(FVerticesLeft));
  var Count: Integer := Length(FDrawVertices);
  State.Field(Count, SizeOf(Count));
  if State.Loading then
  begin
    if (Count < 0) or (Count > High(Word)) or
      (FGatherCount < 0) or (FGatherCount >= SizeOf(TGatherBurst)) or
      (FBytesPending < 0) or (FBytesPending > 8) or (FDisplayDepth <> 0) or
      (FDrawSize < 0) or (FDrawSize > SizeOf(FDrawBuffer)) or
      (FDrawPos < 0) or (FDrawPos > FDrawSize) or
      (FVerticesLeft < 0) or (FVerticesLeft > High(Word)) or
      ((FOpcode in [$80..$BF]) and (FBytesPending = 0) and
      ((FVerticesLeft = 0) or (FVerticesLeft > Count) or (FDrawPos >= FDrawSize))) then
      raise EReadError.Create('Invalid GameCube GX snapshot state.');
    SetLength(FDrawVertices, Count);
    if (FOpcode in [$80..$BF]) and (FBytesPending = 0) then
      PrepareVertexFetch;
  end;
  if Count <> 0 then
    State.Field(FDrawVertices[0], Count * SizeOf(TGXRasterVertex));
  FRaster.SerializeState(State, FBP[$43] and 7);
  if State.Version >= 18 then
  begin
    var Balance: Int64 := 0;
    if not State.Loading then
    begin
      if FClockedWorker then
        Balance := TInterlocked.Read(FFifoWorker.FClockBalance)
      else if (State.Version >= 21) and FTimedFifo then
        Balance := FCPUClockBalance;
    end;
    var Clocked := FClockedWorker;
    State.Field(Clocked, SizeOf(Clocked));
    State.Field(Balance, SizeOf(Balance));
    State.Field(FWorkerClock, SizeOf(FWorkerClock));
    if State.Loading then
    begin
      FRestoredFifoBalance := 0;
      if Clocked or (State.Version >= 21) then
        FRestoredFifoBalance := Balance;
      FRestoredWorkerClocked := Clocked;
    end;
  end
  else if State.Loading then
    FRestoredFifoBalance := 0;
end;

end.

