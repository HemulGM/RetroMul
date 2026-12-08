unit GC.Graphics;

interface

uses
  Core.Storage.Types, System.Classes, System.Generics.Collections, System.Math,
  System.SyncObjs, System.SysUtils, GC.Raster, Core.Snapshots, HW.JIT
  {$IFDEF MSWINDOWS}, GC.Video, GC.Interfaces, GC.GX.VulkanTextures,
  RM.Vulkan.Compute{$ENDIF};

type
  EGameCubeGX = GC.Raster.EGameCubeGX;

  PGXAttribute = ^TGXAttribute;

  TGXAttribute = record
    Mode, Count, Kind, ElementSize, Fraction, Indices: Integer;
  end;

  TGXVector = TGXXFVector;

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
        Pending, VertexBytes, XFBytes: Integer;
        InlineVertices: Boolean;
      end;

      TFifoWorker = class(TThread)
      private
        type
          TFifoInput = record
            Publish, DecodeOnly: Boolean;
            ExceptionMask: TArithmeticExceptionMask;
            RoundMode: TRoundingMode;
            Burst: TGatherBurst;
            Prepared, Snapshot: TBytes;
          end;
      private
        FOwner: TGameCubeGX;
        FWake, FDone: TEvent;
        FProduced: Int64;
        FProducerWaiting: Integer;
        FQueue: array[0..63] of TFifoInput;
        FConsumed: Int64;
        FWorkerWaiting: Integer;
        FError: TObject;
        FStarted: Boolean;
        procedure WaitForConsumption(Ticket: Int64);
        procedure Drain;
      protected
        procedure Execute; override;
      public
        constructor Create(Owner: TGameCubeGX);
        destructor Destroy; override;
        procedure Enqueue(Burst: PByte; const Prepared, Snapshot: TBytes; DecodeOnly: Boolean = False);
        function CaughtUp: Boolean; inline;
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

      PGXRawVertex = ^TGXRawVertex;

      TVertexLoadContext = record
        Input, Output, RAM: Pointer;
        Count: Integer;
        RAMSize: Cardinal;
        ArrayBase, ArrayStride: array[0..11] of Cardinal;
        PositionMatrix: Integer;
        Defaults: TGXRawVertex;
      end;

      TProjectedVertex = record
        Vertex: TGXRasterVertex;
        Inside: Boolean;
      end;
  private
    FRAM: TBytes;
    FRaster: TGXRaster;
    FPI: array[0..2] of Cardinal;
    FCP: array[0..63] of Word;
    FPE: array[0..63] of Word;
    FBP: array[0..255] of Cardinal;
    FVertex: TVertexRegisters;
    FXF: TGXXFRegisters;
    FGather: TGatherBurst;
    FGatherCount: Integer;
    FFifoWorker: TFifoWorker;
    FFifoDeterministic, FFifoProducerActive: Boolean;
    FFifoProducerParser: TFifoParser;
    FFifoProducerRegisters: TVertexRegisters;
    FFifoSnapshot: TBytes;
    FFifoSnapshotOffset: Integer;
    FFifoInFlight: Boolean;
    FQueuedVertexBytes: Integer;
    FFifoRAMFirst, FFifoRAMLimit: Cardinal;
    {$IFDEF MSWINDOWS}
    FPendingEFBCopy: PGameCubeRAMRange;
    {$ENDIF}
    FOpcode, FVertexIndex: Byte;
    FPendingWord, FDisplayAddress, FXFAddress, FXFRemaining: Cardinal;
    FBytesPending, FDisplayDepth: Integer;
    FToken, FPipeMasks: Word;
    FTokenIRQ, FFinishIRQ: Boolean;
    FDrawVertices: TArray<TGXRasterVertex>;
    FRawVertices: TArray<TGXRawVertex>;
    FDeferredXF: TGXXFRegisters;
    FDeferredVertexCount: Integer;
    FDeferXF: Boolean;
    FProjectedVertices: TArray<TProjectedVertex>;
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
    FVertexLoad: TVertexLoadContext;
    class function VertexLayout(const Registers: TVertexRegisters; VATIndex: Integer; out Attributes: TVertexAttributes; out MatrixFlags: Cardinal): Integer; static;
    procedure StartDraw;
    procedure PrepareVertexFetch;
    procedure PrepareVertexLoader(const Format: TVertexFormat);
    function CompileVertexLoader: Pointer;
    function LoadNativeVertices(Data: PByte; Count: Integer; ReadAddress: Cardinal): Integer;
    {$IFDEF MSWINDOWS}
    function VertexReadsPendingEFB(ReadAddress, Count: Cardinal): Boolean;
    {$ENDIF}
    function LightGain(const Registers: TGXXFRegisters; Control: Cardinal; Index: Integer; const Position, Normal: TGXVector): Single;
    function LitColor(const Registers: TGXXFRegisters; Channel: Integer; VertexColor: Cardinal; const Position, Normal: TGXVector): Cardinal;
    function DecodeVertex: TGXRawVertex;
    function TransformVertex(const Raw: TGXRawVertex; const Registers: TGXXFRegisters): TGXRasterVertex;
    procedure MaterializeVertices(Count: Integer; const Registers: TGXXFRegisters);
    function TriangleCountFor(Primitive, VertexCount: Integer): Integer;
    function ProjectToEFB(var Vertex: TGXRasterVertex): Boolean;
    procedure PrepareProjectedVertices;
    procedure DrawIndexedTriangle(A, B, C: Integer);
    procedure DrawClippedTriangle(const A, B, C: TGXRasterVertex);
    procedure DrawLine(const A, B: TGXRasterVertex);
    procedure DrawPoint(const Center: TGXRasterVertex);
    procedure FinishDraw;
    procedure CompleteDrawVertex;
    function FifoRegister(Offset: Cardinal): Cardinal; inline;
    procedure SetFifoRegister(Offset, Value: Cardinal); inline;
    function FifoAtBreakpoint: Boolean;
    function NextPointer(Address, First, Last: Cardinal): Cardinal;
    procedure ConsumeFifo(Latched: PByte = nil; LatchedAddress: Cardinal = 0; const Prepared: TBytes = nil);
    function VertexFifoSpan(ReadAddress, MaxBytes: Cardinal): Cardinal; inline;
    procedure FlushGather;
    procedure PublishGather(const Burst: TGatherBurst; Decode: Boolean = True);
    procedure QueueFifoInput(Burst: PByte);
    procedure PreprocessFifo(out Prepared, Snapshot: TBytes);
    function FifoParser: TFifoParser;
    function ScanFifo(Data: PByte; Size, Depth: Integer; var State: TFifoParser; var Registers: TVertexRegisters; var Snapshot: TBytes; var Used: Integer; PublishAhead: Boolean): Boolean;
    function TryPublishPreparedBurst: Boolean;
    function CanAdvanceFifoProducer: Boolean;
    procedure DecodePreparedBurst(const Burst: TGatherBurst);
    function TakeFifoSnapshot(Size: Cardinal): PByte;
    procedure UpdateFifoReadAllowance;
    procedure StartCommand(Opcode: Byte);
    procedure ConsumeCommands(Data: PByte; Count: Integer; ReadAddress: Cardinal);
    procedure ParseWord(Value: Cardinal);
    procedure LoadIndexedXF(Value: Cardinal);
    procedure WriteBP(Value: Cardinal);
  public
    procedure SerializeState(State: TStateArchive);
    constructor Create(const RAM: TBytes; VulkanTextures: Boolean = False; const ShaderStorage: IStorage = nil; const ShaderTitle: string = '');
    destructor Destroy; override;
    {$IFDEF MSWINDOWS}
    procedure ConfigureDisplay(const Display: IGameCubeDisplayDevice; PendingMemoryCopy: PGameCubeRAMRange = nil; RAMVersions: PGameCubeRAMVersions = nil);
    procedure ResolveMemoryCopy;
    procedure AccessRAM(Address, Count: Cardinal);
    function BuildDisplayFrame(const Layout: TGameCubeScanout): TVulkanBuffer;
    {$ENDIF}
    function VulkanTextureDecodes: UInt64;
    function VulkanPointDraws: UInt64;
    function VulkanEFBTextureHits: UInt64;
    function VulkanGeometryDraws: UInt64;
    function VulkanHardwareDraws: UInt64;
    function VulkanVertexDraws: UInt64;
    function VulkanXFDraws: UInt64;
    procedure Reset;
    procedure SynchronizeFifo; inline;
    procedure ResetWriteGatherPipe;
    procedure AbortFIFO;
    function ReadPI(Index: Integer): Cardinal;
    procedure WritePI(Index: Integer; Value: Cardinal);
    function ReadCP(Offset: Cardinal): Word;
    procedure WriteCP(Offset: Cardinal; Value: Word);
    function ReadPE(Offset: Cardinal): Word;
    procedure WritePE(Offset: Cardinal; Value: Word);
    function ReadEFB(Address: Cardinal): Cardinal;
    procedure WriteEFB(Address, Value: Cardinal);
    procedure WritePipe(Value: Cardinal; Size: Integer);
    function Interrupts: Cardinal;
    function TrySynchronizeFifo(ForRAMAccess: Boolean = False): Boolean; inline;
    procedure SynchronizeFifoRead(Address, Count: Cardinal); inline;
    procedure SynchronizeFifoWrite; inline;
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
  TexelOffsets: array[0..7] of Single = (0, 0.0625, 0.125, 0.25, 0.5, 1, 1, 1);

constructor TGameCubeGX.TFifoWorker.Create(Owner: TGameCubeGX);
begin
  FOwner := Owner;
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

procedure TGameCubeGX.TFifoWorker.Enqueue(Burst: PByte; const Prepared, Snapshot: TBytes; DecodeOnly: Boolean);
begin
  var Ticket := FProduced;
  if Ticket - TInterlocked.Read(FConsumed) >= Length(FQueue) then
    WaitForConsumption(Ticket - Length(FQueue) + 1);
  var Slot := Integer(Ticket and High(FQueue));
  FQueue[Slot].Publish := Burst <> nil;
  FQueue[Slot].DecodeOnly := DecodeOnly;
  FQueue[Slot].Prepared := Prepared;
  FQueue[Slot].Snapshot := Snapshot;
  FQueue[Slot].ExceptionMask := GetExceptionMask;
  FQueue[Slot].RoundMode := GetRoundMode;
  if Burst <> nil then
    Move(Burst^, FQueue[Slot].Burst[0], SizeOf(TGatherBurst));
  TInterlocked.Exchange(FProduced, Ticket + 1);
  if (FWorkerWaiting <> 0) and (TInterlocked.Exchange(FWorkerWaiting, 0) <> 0) then
    FWake.SetEvent;
end;

procedure TGameCubeGX.TFifoWorker.WaitForConsumption(Ticket: Int64);
begin
  // Short bursts often retire before a kernel wait is needed.
  for var Spin := 0 to 15 do
  begin
    if TInterlocked.Read(FConsumed) >= Ticket then
      Exit;
    TThread.SpinWait(1);
  end;
  TInterlocked.Exchange(FProducerWaiting, 1);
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

procedure TGameCubeGX.TFifoWorker.Drain;
begin
  var ReadTicket := FConsumed;
  repeat
    var Ready := TInterlocked.Read(FProduced);
    if ReadTicket = Ready then
      Exit;
    while (ReadTicket < Ready) and not Terminated do
    begin
      var Slot := Integer(ReadTicket and High(FQueue));
      // A failure is surfaced at the next fence. Discard later inputs so
      // they cannot change guest state after the failing transaction.
      if FError = nil then
      try
        SetExceptionMask(FQueue[Slot].ExceptionMask);
        SetRoundMode(FQueue[Slot].RoundMode);
        if FQueue[Slot].Publish and not FQueue[Slot].DecodeOnly then
          FOwner.PublishGather(FQueue[Slot].Burst)
        else
        begin
          FOwner.FFifoSnapshot := FQueue[Slot].Snapshot;
          FOwner.FFifoSnapshotOffset := 0;
          try
            if FQueue[Slot].DecodeOnly then
              FOwner.DecodePreparedBurst(FQueue[Slot].Burst)
            else
              FOwner.ConsumeFifo(nil, 0, FQueue[Slot].Prepared);
          finally
            FOwner.FFifoSnapshot := nil;
            FOwner.FFifoSnapshotOffset := 0;
          end;
        end;
      except
        FError := AcquireExceptionObject;
      end;
      FQueue[Slot].Prepared := nil;
      FQueue[Slot].Snapshot := nil;
      Inc(ReadTicket);
      TInterlocked.Exchange(FConsumed, ReadTicket);
      if FProducerWaiting <> 0 then
        FDone.SetEvent;
    end;
  until Terminated;
end;

procedure TGameCubeGX.TFifoWorker.Execute;
begin
  while not Terminated do
  begin
    Drain;
    // Keep the worker available briefly across adjacent write-gather bursts.
    for var Spin := 0 to 63 do
    begin
      if FConsumed <> TInterlocked.Read(FProduced) then
        Break;
      TThread.SpinWait(1);
    end;
    if FConsumed = TInterlocked.Read(FProduced) then
    begin
      TInterlocked.Exchange(FWorkerWaiting, 1);
      // The producer may have filled the queue between Drain and the wait.
      if not Terminated and (FConsumed = TInterlocked.Read(FProduced)) then
        FWake.WaitFor(INFINITE);
      TInterlocked.Exchange(FWorkerWaiting, 0);
    end;
  end;
end;

procedure TGameCubeGX.QueueFifoInput(Burst: PByte);
begin
  var Prepared, Snapshot: TBytes;
  if (Burst = nil) and FFifoDeterministic and (FQueuedVertexBytes < SizeOf(TGatherBurst)) then
    PreprocessFifo(Prepared, Snapshot);
  // Only a continuation strictly inside the same draw can avoid the RAM
  // fence. Its only MEM1 write is the publication of this FIFO burst.
  if (Burst <> nil) and (FQueuedVertexBytes > SizeOf(TGatherBurst)) then
    Dec(FQueuedVertexBytes, SizeOf(TGatherBurst))
  else
    FQueuedVertexBytes := 0;
  FFifoWorker.Enqueue(Burst, Prepared, Snapshot);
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
  if (First > Last) or (UInt64(Last) + SizeOf(TGatherBurst) > UInt64(Length(FRAM))) or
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
  {$IFDEF MSWINDOWS}
  // A continuation that fetches indexed vertices can publish a pending copy.
  if (FPendingEFBCopy <> nil) and (FPendingEFBCopy^.Limit <> 0) then
    Exit;
  {$ENDIF}
  if (FOpcode in [$80..$BF]) and (FBytesPending = 0) and (FVerticesLeft <> 0) and CanAdvanceFifoProducer then
    FQueuedVertexBytes := FVerticesLeft * FDrawSize - FDrawPos;
end;

procedure TGameCubeGX.SynchronizeFifoRead(Address, Count: Cardinal);
begin
  if FFifoInFlight and not FFifoProducerActive and ((FQueuedVertexBytes = 0) or
    ((Address < FFifoRAMLimit) and (UInt64(Address) + Count > FFifoRAMFirst))) then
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
      FFifoWorker.Finish;
    finally
      FFifoProducerActive := False;
      FFifoInFlight := False;
    end;
    UpdateFifoReadAllowance;
  end;
end;

function TGameCubeGX.TrySynchronizeFifo(ForRAMAccess: Boolean): Boolean;
begin
  if not FFifoInFlight or (ForRAMAccess and FFifoProducerActive) then
    Exit(True);
  Result := FFifoWorker.CaughtUp;
  if Result then
    SynchronizeFifo;
end;

constructor TGameCubeGX.Create(const RAM: TBytes; VulkanTextures: Boolean; const ShaderStorage: IStorage; const ShaderTitle: string);
begin
  inherited Create;
  FRAM := RAM;
  FRaster := TGXRaster.Create(RAM, VulkanTextures, ShaderStorage, ShaderTitle);
  FVertexJitEnabled := JitSupported and
    (GetEnvironmentVariable('RETROMUL_GC_VERTEX_LOADER') <> '0');
  if Length(RAM) <> 0 then
    FVertexLoad.RAM := @FRAM[0];
  FVertexLoad.RAMSize := Length(RAM);
  FFifoDeterministic := GetEnvironmentVariable('RETROMUL_GC_FIFO_DETERMINISTIC') = '1';
  if GetEnvironmentVariable('RETROMUL_GC_FIFO_WORKER') <> '0' then
  try
    FFifoWorker := TFifoWorker.Create(Self);
  except
    on E: EThread do
      FFifoWorker := nil;
  end;
end;

destructor TGameCubeGX.Destroy;
begin
  FFifoWorker.Free;
  FVertexLoaders.Free;
  FVertexJit.Free;
  FRaster.Free;
  inherited;
end;

procedure TGameCubeGX.Reset;
begin
  SynchronizeFifo;
  FQueuedVertexBytes := 0;
  FVertexCode := nil;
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

function TGameCubeGX.ReadPI(Index: Integer): Cardinal;
begin
  SynchronizeFifo;
  Result := FPI[Index];
end;

{$IFDEF MSWINDOWS}
procedure TGameCubeGX.ConfigureDisplay(const Display: IGameCubeDisplayDevice; PendingMemoryCopy: PGameCubeRAMRange; RAMVersions: PGameCubeRAMVersions);
begin
  SynchronizeFifo;
  FQueuedVertexBytes := 0;
  FPendingEFBCopy := PendingMemoryCopy;
  FRaster.ConfigureDisplay(Display, PendingMemoryCopy, RAMVersions);
end;

procedure TGameCubeGX.ResolveMemoryCopy;
begin
  SynchronizeFifo;
  FRaster.ResolveMemoryCopy;
end;

procedure TGameCubeGX.AccessRAM(Address, Count: Cardinal);
begin
  SynchronizeFifo;
  FRaster.AccessRAM(Address, Count);
end;

function TGameCubeGX.BuildDisplayFrame(const Layout: TGameCubeScanout): TVulkanBuffer;
begin
  SynchronizeFifo;
  Result := FRaster.BuildDisplayFrame(Layout);
end;
{$ENDIF}

function TGameCubeGX.VulkanTextureDecodes: UInt64;
begin
  SynchronizeFifo;
  Result := FRaster.VulkanTextureDecodes;
end;

function TGameCubeGX.VulkanEFBTextureHits: UInt64;
begin
  SynchronizeFifo;
  Result := FRaster.VulkanEFBTextureHits;
end;

function TGameCubeGX.VulkanPointDraws: UInt64;
begin
  SynchronizeFifo;
  Result := FRaster.VulkanPointDraws;
end;

function TGameCubeGX.VulkanGeometryDraws: UInt64;
begin
  SynchronizeFifo;
  Result := FRaster.VulkanGeometryDraws;
end;

function TGameCubeGX.VulkanHardwareDraws: UInt64;
begin
  SynchronizeFifo;
  Result := FRaster.VulkanHardwareDraws;
end;

function TGameCubeGX.VulkanVertexDraws: UInt64;
begin
  SynchronizeFifo;
  Result := FRaster.VulkanVertexDraws;
end;

function TGameCubeGX.VulkanXFDraws: UInt64;
begin
  SynchronizeFifo;
  Result := FRaster.VulkanXFDraws;
end;

procedure TGameCubeGX.WritePI(Index: Integer; Value: Cardinal);
begin
  SynchronizeFifo;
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
  SynchronizeFifo;
  FQueuedVertexBytes := 0;
  FGatherCount := 0;
end;

procedure TGameCubeGX.AbortFIFO;
begin
  ResetWriteGatherPipe;
  FVertexCode := nil;
  FOpcode := 0;
  FBytesPending := 0;
  FXFRemaining := 0;
  FVerticesLeft := 0;
  FDeferXF := False;
  FDeferredVertexCount := 0;
  FDrawPos := 0;
  FCP[0] := FCP[0] and not Word(CPOver or CPUnder);
  FCP[1] := CPLink;
  FCP[8 shr 1] := 0;
  FCP[$0A shr 1] := 0;
  SetFifoRegister(FIFOHighWater, $03FFFFE0);
  SetFifoRegister(FIFOLowWater, 0);
end;

function TGameCubeGX.ReadCP(Offset: Cardinal): Word;
begin
  SynchronizeFifo;
  if Offset = 0 then
  begin
    Result := FCP[0];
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

procedure TGameCubeGX.WriteCP(Offset: Cardinal; Value: Word);
begin
  SynchronizeFifo;
  FQueuedVertexBytes := 0;
  case Offset of
    0:
      ;
    2:
      begin
        FCP[1] := Value and $3F;
        if (Value and CPReadEnable <> 0) and (FifoRegister(FIFODistance) >= 32) then
        begin
          if FFifoWorker <> nil then
            QueueFifoInput(nil)
          else
            ConsumeFifo;
        end;
      end;
    4:
      FCP[0] := FCP[0] and not (Value and 3);
  else
    FCP[Offset shr 1] := Value;
  end;
end;

function TGameCubeGX.ReadPE(Offset: Cardinal): Word;
begin
  SynchronizeFifo;
  case Offset of
    $0A:
      Result := FPipeMasks; // The interrupt acknowledge bits are write-only.
      $0E:
      Result := FToken;
    $10, $12, $14, $16:
      Result := FRaster.ReadBoundingBox((Offset - $10) shr 1);
  else
    Result := FPE[Offset shr 1];
  end;
end;

procedure TGameCubeGX.WritePE(Offset: Cardinal; Value: Word);
begin
  SynchronizeFifo;
  if Offset = $0A then
  begin
    FPipeMasks := Value and 3;
    if Value and PEIRQToken <> 0 then
      FTokenIRQ := False;
    if Value and PEIRQFinish <> 0 then
      FFinishIRQ := False;
  end
  else if not (Offset in [$10, $12, $14, $16]) then
    FPE[Offset shr 1] := Value;
end;

function TGameCubeGX.Interrupts: Cardinal;
begin
  SynchronizeFifo;
  Result := 0;
  if (FCP[0] and (FCP[1] shr 2) and 3 <> 0) or
    ((FCP[1] and (CPReadEnable or CPBreakpointInterrupt) = (CPReadEnable or CPBreakpointInterrupt)) and
    FifoAtBreakpoint) then
    Result := $800;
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

procedure TGameCubeGX.WritePipe(Value: Cardinal; Size: Integer);
begin
  var Offset := FGatherCount;
  if (Size in [1, 2, 4]) and (Offset + Size <= SizeOf(FGather)) then
  begin
    case Size of
      1:
        FGather[Offset] := Byte(Value);
      2:
        begin
          FGather[Offset] := Byte(Value shr 8);
          FGather[Offset + 1] := Byte(Value);
        end;
      4:
        begin
          FGather[Offset] := Byte(Value shr 24);
          FGather[Offset + 1] := Byte(Value shr 16);
          FGather[Offset + 2] := Byte(Value shr 8);
          FGather[Offset + 3] := Byte(Value);
        end;
    end;
    Inc(Offset, Size);
    FGatherCount := Offset;
    if Offset = SizeOf(FGather) then
    begin
      FGatherCount := 0;
      FlushGather;
    end;
    Exit;
  end;

  // A store may straddle bursts. Publish the first before accepting the tail.
  for var Index := Size - 1 downto 0 do
  begin
    FGather[FGatherCount] := Byte(Value shr (Index * 8));
    Inc(FGatherCount);
    if FGatherCount = SizeOf(FGather) then
    begin
      FGatherCount := 0;
      FlushGather;
    end;
  end;
end;

procedure TGameCubeGX.FlushGather;
begin
  var StartAfterFence := FFifoInFlight and not FFifoProducerActive;
  if (FFifoWorker <> nil) and TryPublishPreparedBurst then
    Exit;
  if FFifoDeterministic and (FFifoWorker <> nil) then
  begin
    // A continuation that cannot reach the end of the primitive has no
    // command side effects. Let the worker publish these bursts in order.
    if FQueuedVertexBytes > SizeOf(FGather) then
    begin
      QueueFifoInput(@FGather[0]);
      Exit;
    end;
    SynchronizeFifo;
    if StartAfterFence and TryPublishPreparedBurst then
      Exit;
    PublishGather(FGather, False);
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
    PublishGather(FGather)
  else
    QueueFifoInput(@FGather[0]);
end;

procedure TGameCubeGX.PublishGather(const Burst: TGatherBurst; Decode: Boolean);
begin
  var Address := FPI[2];
  if Address > Cardinal(Length(FRAM) - SizeOf(Burst)) then
    raise EGameCubeGX.Create('Invalid GameCube GX FIFO write pointer');
  FRaster.AccessRAM(Address, SizeOf(Burst));
  FRaster.NoteRAMWrite(Address, SizeOf(Burst));
  Move(Burst[0], FRAM[Address], SizeOf(Burst));
  // Display list recording can redirect the unlinked PI pointer above its wrap address.
  FPI[2] := NextPointer(Address, FPI[0], FPI[1]);
  if FCP[1] and CPLink <> 0 then
  begin
    SetFifoRegister(FIFOWrite, FPI[2]);
    var Distance := FifoRegister(FIFODistance) + SizeOf(Burst);
    SetFifoRegister(FIFODistance, Distance);
    if Distance > FifoRegister(FIFOHighWater) then
      FCP[0] := FCP[0] or CPOver;
    if not Decode then
      Exit;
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
  if (MaxBytes < 2 * SizeOf(TGatherBurst)) or not FDeferXF or (FVertexCode = nil) or not FVertexSpanSafe or
    not (FOpcode in [$80..$BF]) or (FBytesPending <> 0) or (FVerticesLeft = 0) then
    Exit;
  // Do not fetch past the last vertex of a draw. Commands or an EFB write
  // can change the next unread FIFO burst there.
  var VertexBytes := FVerticesLeft * FDrawSize - FDrawPos - 1;
  if VertexBytes > 0 then
    Result := Min(MaxBytes, Cardinal(VertexBytes)) and not Cardinal(SizeOf(TGatherBurst) - 1);
  {$IFDEF MSWINDOWS}
  if (Result <> 0) and VertexReadsPendingEFB(ReadAddress, Result) then
    Result := 0;
  {$ENDIF}
end;

procedure TGameCubeGX.ConsumeFifo(Latched: PByte; LatchedAddress: Cardinal; const Prepared: TBytes);
var
  Burst: array[0..31] of Byte;
begin
  if FCP[1] and CPReadEnable = 0 then
    Exit;
  var First := FifoRegister(FIFOBase) and FIFOAddressMask;
  var Last := FifoRegister(FIFOEnd) and FIFOAddressMask;
  var Remaining := FifoRegister(FIFODistance);
  if Remaining < 32 then
    Exit;
  if (First > Last) or (Last > Cardinal(Length(FRAM) - 32)) or
    (Remaining > Last - First + 32) then
    raise EGameCubeGX.Create('Invalid GameCube GX FIFO range');
  var Address := FifoRegister(FIFORead) and FIFOAddressMask;
  var StopAddress := High(Cardinal);
  if FCP[1] and CPBreakpointEnable <> 0 then
    StopAddress := FifoRegister(FIFOBreakpoint) and FIFOAddressMask;
  var PreparedOffset := 0;
  while (Remaining >= 32) and (Address <> StopAddress) do
  begin
    if (Address < First) or (Address > Last) then
      raise EGameCubeGX.Create('Invalid GameCube GX FIFO read pointer');
    var Bytes := Cardinal(SizeOf(Burst));
    if (Latched = nil) and (PreparedOffset = Length(Prepared)) then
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
      end;
    end
    else if Bytes > SizeOf(Burst) then
      ConsumeCommands(@FRAM[Address], Bytes, Address)
    else if (Latched <> nil) and (Address = LatchedAddress) then
    begin
      ConsumeCommands(Latched, SizeOf(Burst), FIFOLatched);
      Latched := nil;
    end
    else
    begin
      // An EFB copy can modify FIFO RAM, including the next unread burst.
      FRaster.AccessRAM(Address, SizeOf(Burst));
      Move(FRAM[Address], Burst[0], SizeOf(Burst));
      ConsumeCommands(@Burst[0], SizeOf(Burst), FIFOLatched);
    end;
    Dec(Remaining, Bytes);
    Address := NextPointer(Address + Bytes - SizeOf(Burst), First, Last);
    SetFifoRegister(FIFORead, Address);
    SetFifoRegister(FIFODistance, Remaining);
  end;
  if Remaining < FifoRegister(FIFOLowWater) then
    FCP[0] := FCP[0] or CPUnder;
end;

function GXFloat(Bits: Cardinal): Single; inline;
begin
  Move(Bits, Result, SizeOf(Result));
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
  FDrawSize := VertexLayout(FVertex, VATIndex, FAttributes, FMatrixFlags);
  if FDrawSize = 0 then
  begin
    FOpcode := 0;
    Exit;
  end;
  if FDrawSize > SizeOf(FDrawBuffer) then
    raise EGameCubeGX.Create('Invalid GameCube GX vertex descriptor');
  SetLength(FDrawVertices, FVerticesLeft);
  FDrawPos := 0;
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
  FDeferredVertexCount := 0;
  var Primitive := FOpcode and $F8;
  FDeferXF := (Primitive in [$80, $88, $90, $98, $A0, $A8, $B0, $B8]) and
    FRaster.CanTransformVertices(TriangleCountFor(Primitive, FVerticesLeft), Integer(FBP[0] shr 10 and 15) + 1,
    FVerticesLeft, FXF);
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

{$IFDEF MSWINDOWS}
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
  Result := 0;
  {$IFDEF MSWINDOWS}
  // An overlapping array read can publish a copy into another vertex.
  // Keep the interpreter's per-read ordering when either input can overlap.
  if VertexReadsPendingEFB(ReadAddress, Cardinal(Count * FDrawSize)) then
    Exit;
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

function TGameCubeGX.LightGain(const Registers: TGXXFRegisters; Control: Cardinal; Index: Integer; const Position, Normal: TGXVector): Single;
var
  Direction, Axis, Distance, Cosine: TGXVector;
begin
  var Base := $600 + Index * 16;
  Direction.X := GXFloat(Registers[Base + 10]) - Position.X;
  Direction.Y := GXFloat(Registers[Base + 11]) - Position.Y;
  Direction.Z := GXFloat(Registers[Base + 12]) - Position.Z;
  var DistanceSquared := Dot(Direction, Direction);
  Direction := UnitVector(Direction);
  var Diffuse := Control shr 7 and 3;
  var Attenuation := Control shr 9 and 3;
  if (DistanceSquared = 0) and (Attenuation in [0, 2]) then
    Direction := Normal;
  var NormalDot := Dot(Normal, Direction);
  Result := 1;
  if Attenuation in [1, 3] then
  begin
    Axis.X := GXFloat(Registers[Base + 13]);
    Axis.Y := GXFloat(Registers[Base + 14]);
    Axis.Z := GXFloat(Registers[Base + 15]);
    Cosine.X := GXFloat(Registers[Base + 4]);
    Cosine.Y := GXFloat(Registers[Base + 5]);
    Cosine.Z := GXFloat(Registers[Base + 6]);
    Distance.X := GXFloat(Registers[Base + 7]);
    Distance.Y := GXFloat(Registers[Base + 8]);
    Distance.Z := GXFloat(Registers[Base + 9]);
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
  Result := 0;
  for var Portion := 0 to 1 do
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
    var HighShift := 16 + Portion * 8;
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
      if UInt64(Address) + Cardinal(Required) > UInt64(Length(FRAM)) then
        raise EGameCubeGX.Create('GameCube GX vertex array exceeds MEM1');
      FRaster.AccessRAM(Address, Required);
      Data := @FRAM[Address];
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
          if UInt64(Address) + Cardinal(3 * Size) > UInt64(Length(FRAM)) then
            raise EGameCubeGX.Create('GameCube GX normal array exceeds MEM1');
          FRaster.AccessRAM(Address, 3 * Size);
          Data := @FRAM[Address];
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

function TGameCubeGX.TransformVertex(const Raw: TGXRawVertex; const Registers: TGXXFRegisters): TGXRasterVertex;
var
  Normals: array[0..2] of TGXVector;

  function XF(Index: Integer): Single;
  begin
    Result := GXFloat(Registers[Index]);
  end;

  function Transform(Row: Integer; X, Y, Z: Single): Single;
  begin
    Result := X * XF(Row) + Y * XF(Row + 1) + Z * XF(Row + 2) + XF(Row + 3);
  end;

begin
  Result := Default(TGXRasterVertex);
  if Raw.PositionMatrix < 0 then
    Exit;
  var X := Raw.Position.X;
  var Y := Raw.Position.Y;
  var Z := Raw.Position.Z;
  var Position: TGXVector;
  var M := Raw.PositionMatrix * 4;
  Position.X := Transform(M, X, Y, Z);
  Position.Y := Transform(M + 4, X, Y, Z);
  Position.Z := Transform(M + 8, X, Y, Z);
  Result.Color := Raw.Colors[0];
  Result.Color1 := Raw.Colors[1];
  if (FVertexColorCount <> 0) or FNeedsEmbossNormals then
  begin
    var N := $400 + (Raw.PositionMatrix and 31) * 3;
    for var Index := Ord(FVertexColorCount = 0) to 2 * Ord(FNeedsEmbossNormals) do
    begin
      var Input := Raw.Normals[Index];
      Normals[Index].X := Input.X * XF(N) + Input.Y * XF(N + 1) + Input.Z * XF(N + 2);
      Normals[Index].Y := Input.X * XF(N + 3) + Input.Y * XF(N + 4) + Input.Z * XF(N + 5);
      Normals[Index].Z := Input.X * XF(N + 6) + Input.Y * XF(N + 7) + Input.Z * XF(N + 8);
    end;
    if FVertexColorCount > 0 then
    begin
      Normals[0] := UnitVector(Normals[0]);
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
          Direction.X := XF(Light) - Position.X;
          Direction.Y := XF(Light + 1) - Position.Y;
          Direction.Z := XF(Light + 2) - Position.Z;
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
    Coord.S := Transform(U, A, B, C);
    Coord.T := Transform(U + 4, A, B, C);
    Coord.Q := 1;
    if Specification and 2 <> 0 then
      Coord.Q := Transform(U + 8, A, B, C);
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
      Coord.S := Transform(U, A, B, C);
      Coord.T := Transform(U + 4, A, B, C);
      Coord.Q := Transform(U + 8, A, B, C);
    end;
    Result.TexCoords[Index] := Coord;
  end;

  var VX := Position.X;
  var VY := Position.Y;
  var VZ := Position.Z;
  var PX := VX * XF($1020);
  var PY := VY * XF($1022);
  var PZ := VZ * XF($1024) + XF($1025);
  var W: Single := 1;
  if Registers[$1026] = 0 then
  begin
    W := -VZ;
    PX := PX + VZ * XF($1021);
    PY := PY + VZ * XF($1023);
  end
  else
  begin
    PX := PX + XF($1021);
    PY := PY + XF($1023);
  end;
  Result.X := PX;
  Result.Y := PY;
  Result.Z := PZ;
  Result.W := W;
end;

function ClipDistance(const Vertex: TGXRasterVertex; Plane: Integer): Single;
begin
  case Plane of
    0:
      Result := Vertex.X + Vertex.W;
    1:
      Result := Vertex.W - Vertex.X;
    2:
      Result := Vertex.Y + Vertex.W;
    3:
      Result := Vertex.W - Vertex.Y;
    4:
      Result := Vertex.Z * 0.9999999 + Vertex.W;
  else
    Result := -Vertex.Z;
  end;
end;

function ClipCrossing(const FromVertex, ToVertex: TGXRasterVertex; Ratio: Single): TGXRasterVertex;
begin
  Result.X := FromVertex.X + (ToVertex.X - FromVertex.X) * Ratio;
  Result.Y := FromVertex.Y + (ToVertex.Y - FromVertex.Y) * Ratio;
  Result.Z := FromVertex.Z + (ToVertex.Z - FromVertex.Z) * Ratio;
  Result.W := FromVertex.W + (ToVertex.W - FromVertex.W) * Ratio;
  Result.Color := 0;
  Result.Color1 := 0;
  for var Channel := 0 to 3 do
  begin
    var Shift := Channel * 8;
    var Start := Integer(FromVertex.Color shr Shift and $FF);
    var Finish := Integer(ToVertex.Color shr Shift and $FF);
    Result.Color := Result.Color or (Cardinal(Round(Start + (Finish - Start) * Ratio)) shl Shift);
    Start := Integer(FromVertex.Color1 shr Shift and $FF);
    Finish := Integer(ToVertex.Color1 shr Shift and $FF);
    Result.Color1 := Result.Color1 or (Cardinal(Round(Start + (Finish - Start) * Ratio)) shl Shift);
  end;
  for var Index := 0 to 7 do
  begin
    var FromCoord := FromVertex.TexCoords[Index];
    var ToCoord := ToVertex.TexCoords[Index];
    Result.TexCoords[Index].S := FromCoord.S + (ToCoord.S - FromCoord.S) * Ratio;
    Result.TexCoords[Index].T := FromCoord.T + (ToCoord.T - FromCoord.T) * Ratio;
    Result.TexCoords[Index].Q := FromCoord.Q + (ToCoord.Q - FromCoord.Q) * Ratio;
  end;
end;

function TGameCubeGX.ProjectToEFB(var Vertex: TGXRasterVertex): Boolean;
begin
  Result := Vertex.W > 0;
  if not Result then
    Exit;
  Vertex.W := 1 / Vertex.W;
  Vertex.X := Vertex.X * Vertex.W * GXFloat(FXF[$101A]) + GXFloat(FXF[$101D]) - 342;
  Vertex.Y := Vertex.Y * Vertex.W * GXFloat(FXF[$101B]) + GXFloat(FXF[$101E]) - 342;
  Vertex.Z := Vertex.Z * Vertex.W * GXFloat(FXF[$101C]) + GXFloat(FXF[$101F]);
end;

procedure TGameCubeGX.PrepareProjectedVertices;
begin
  // Shared vertices inside the frustum need projection only once. The clipper
  // still receives the original homogeneous coordinates on crossings.
  if Length(FProjectedVertices) < Length(FDrawVertices) then
    SetLength(FProjectedVertices, Length(FDrawVertices));
  for var Index := 0 to High(FDrawVertices) do
  begin
    var Vertex: ^TGXRasterVertex := @FDrawVertices[Index];
    var Projected: ^TProjectedVertex := @FProjectedVertices[Index];
    Projected.Inside := False;
    if not (Vertex.W > 0) then
      Continue;
    var Plane := 0;
    while (Plane < 6) and (ClipDistance(Vertex^, Plane) >= 0) do
      Inc(Plane);
    if Plane = 6 then
    begin
      Projected.Vertex := Vertex^;
      Projected.Inside := ProjectToEFB(Projected.Vertex);
    end;
  end;
end;

procedure TGameCubeGX.DrawIndexedTriangle(A, B, C: Integer);
begin
  if FProjectedVertices[A].Inside and FProjectedVertices[B].Inside and FProjectedVertices[C].Inside then
    FRaster.DrawTriangle(FProjectedVertices[A].Vertex, FProjectedVertices[B].Vertex, FProjectedVertices[C].Vertex, FBP)
  else
    DrawClippedTriangle(FDrawVertices[A], FDrawVertices[B], FDrawVertices[C]);
end;

procedure TGameCubeGX.DrawClippedTriangle(const A, B, C: TGXRasterVertex);
type
  TPolygon = array[0..9] of TGXRasterVertex;
var
  Polygon, Clipped: TPolygon;
begin
  if (A.W = 0) or (B.W = 0) or (C.W = 0) then
    Exit;
  Polygon[0] := A;
  Polygon[1] := B;
  Polygon[2] := C;
  var Count := 3;
  for var Plane := 0 to 5 do
  begin
    var Inside := 0;
    for var Index := 0 to Count - 1 do
      if ClipDistance(Polygon[Index], Plane) >= 0 then
        Inc(Inside);
    if Inside = Count then
      Continue;
    if Inside = 0 then
      Exit;
    var NewCount := 0;
    var Last := Count - 1;
    var Before := ClipDistance(Polygon[Last], Plane);
    for var Index := 0 to Count - 1 do
    begin
      var After := ClipDistance(Polygon[Index], Plane);
      if ((Before < 0) and (After > 0)) or ((Before > 0) and (After < 0)) then
      begin
        Clipped[NewCount] := ClipCrossing(Polygon[Last], Polygon[Index], Before / (Before - After));
        Inc(NewCount);
      end;
      if After >= 0 then
      begin
        Clipped[NewCount] := Polygon[Index];
        Inc(NewCount);
      end;
      Last := Index;
      Before := After;
    end;
    Count := NewCount;
    Move(Clipped[0], Polygon[0], Count * SizeOf(TGXRasterVertex));
  end;
  for var Index := 0 to Count - 1 do
    if not ProjectToEFB(Polygon[Index]) then
      Exit;
  for var Index := 2 to Count - 1 do
    FRaster.DrawTriangle(Polygon[0], Polygon[Index - 1], Polygon[Index], FBP);
end;

procedure TGameCubeGX.DrawLine(const A, B: TGXRasterVertex);
begin
  var Radius := (FBP[$22] and $FF) / 12;
  if (A.W = 0) or (B.W = 0) or (Radius = 0) then
    Exit;
  var Start := A;
  var Finish := B;
  for var Plane := 0 to 5 do
  begin
    var AtStart := ClipDistance(Start, Plane);
    var AtEnd := ClipDistance(Finish, Plane);
    if (AtStart < 0) and (AtEnd < 0) then
      Exit;
    if AtStart < 0 then
      Start := ClipCrossing(Start, Finish, AtStart / (AtStart - AtEnd))
    else if AtEnd < 0 then
      Finish := ClipCrossing(Start, Finish, AtStart / (AtStart - AtEnd));
  end;
  if not ProjectToEFB(Start) or not ProjectToEFB(Finish) then
    Exit;
  var DX: Single := 0;
  var DY: Single := 0;
  if Abs(Finish.X - Start.X) > Abs(Finish.Y - Start.Y) then
    DY := Radius * (2 * Ord(Finish.X > Start.X) - 1)
  else
    DX := Radius * (2 * Ord(Finish.Y < Start.Y) - 1);
  var StartOpposite := Start;
  var FinishOpposite := Finish;
  Start.X := Start.X - DX;
  Start.Y := Start.Y - DY;
  Finish.X := Finish.X - DX;
  Finish.Y := Finish.Y - DY;
  StartOpposite.X := StartOpposite.X + DX;
  StartOpposite.Y := StartOpposite.Y + DY;
  FinishOpposite.X := FinishOpposite.X + DX;
  FinishOpposite.Y := FinishOpposite.Y + DY;
  var Offset := TexelOffsets[FBP[$22] shr 16 and 7];
  if Offset <> 0 then
    for var Index := 0 to 7 do
      if FBP[$30 + Index * 2] and $40000 <> 0 then
      begin
        StartOpposite.TexCoords[Index].S := StartOpposite.TexCoords[Index].S + Offset;
        FinishOpposite.TexCoords[Index].S := FinishOpposite.TexCoords[Index].S + Offset;
      end;
  FRaster.DrawTriangle(Start, Finish, FinishOpposite, FBP, False);
  FRaster.DrawTriangle(Start, FinishOpposite, StartOpposite, FBP, False);
end;

procedure TGameCubeGX.DrawPoint(const Center: TGXRasterVertex);
var
  Corners: array[0..3] of TGXRasterVertex;
begin
  var Radius := (FBP[$22] shr 8 and $FF) / 12;
  if Radius = 0 then
    Exit;
  for var Plane := 0 to 5 do
    if ClipDistance(Center, Plane) < 0 then
      Exit;
  var Vertex := Center;
  if not ProjectToEFB(Vertex) then
    Exit;
  var Offset := TexelOffsets[FBP[$22] shr 19 and 7];
  for var I := 0 to 3 do
  begin
    var Right := I and 1 <> 0;
    var Bottom := I and 2 <> 0;
    Corners[I] := Vertex;
    Corners[I].X := Vertex.X + (2 * Ord(Right) - 1) * Radius;
    Corners[I].Y := Vertex.Y + (2 * Ord(Bottom) - 1) * Radius;
    if Offset <> 0 then
      for var Index := 0 to 7 do
        if FBP[$30 + Index * 2] and $80000 <> 0 then
        begin
          Corners[I].TexCoords[Index].S := Vertex.TexCoords[Index].S + Ord(Right) * Offset;
          Corners[I].TexCoords[Index].T := Vertex.TexCoords[Index].T + Ord(Bottom) * Offset;
        end;
  end;
  FRaster.DrawTriangle(Corners[0], Corners[1], Corners[3], FBP, False);
  FRaster.DrawTriangle(Corners[0], Corners[3], Corners[2], FBP, False);
end;

function TGameCubeGX.TriangleCountFor(Primitive, VertexCount: Integer): Integer;
begin
  Result := 0;
  case Primitive of
    $80, $88:
      Result := VertexCount div 4 * 2;
    $90:
      Result := VertexCount div 3;
    $98, $A0:
      Result := VertexCount - 2;
    $A8:
      Result := VertexCount div 2 * 2;
    $B0:
      Result := (VertexCount - 1) * 2;
    $B8:
      Result := VertexCount * 2;
  end;
end;

procedure TGameCubeGX.MaterializeVertices(Count: Integer; const Registers: TGXXFRegisters);
begin
  for var Index := 0 to Count - 1 do
    FDrawVertices[Index] := TransformVertex(FRawVertices[Index], Registers);
end;

procedure TGameCubeGX.FinishDraw;
begin
  var Primitive := FOpcode and $F8;
  var TriangleCount := TriangleCountFor(Primitive, Length(FDrawVertices));
  // CPU execution cannot change texture memory while a display list is running.
  FRaster.BeginPrimitive(FBP, TriangleCount, (FDisplayDepth <> 0) and not FDeferXF);
  if Primitive in [$80, $88, $90, $98, $A0, $A8, $B0, $B8] then
  begin
    var Viewport: TGXViewport;
    for var Index := 0 to High(Viewport) do
      Viewport[Index] := GXFloat(FXF[$101A + Index]);
    if FDeferXF then
    begin
      FDeferXF := False;
      if FRaster.DrawXFPrimitive(FRawVertices, FXF, FBP, Primitive, TriangleCount, Viewport) then
      begin
        FDeferredVertexCount := Length(FRawVertices);
        FDeferredXF := FXF;
        FRaster.EndPrimitive(FBP);
        FOpcode := 0;
        Exit;
      end;
      MaterializeVertices(Length(FDrawVertices), FXF);
    end;
    if (Primitive in [$80, $88, $90, $98, $A0]) and FRaster.CanSetupVertices(TriangleCount, Viewport) then
    begin
      var Inside := True;
      var ClipBounds: TGXClipBounds;
      ClipBounds.MinX := 1;
      ClipBounds.MinY := 1;
      ClipBounds.MaxX := -1;
      ClipBounds.MaxY := -1;
      for var Index := 0 to High(FDrawVertices) do
      begin
        var Vertex: ^TGXRasterVertex := @FDrawVertices[Index];
        var W := Vertex.W;
        if not ((W >= 1.0E-30) and (Abs(Vertex.X) <= W) and (Abs(Vertex.Y) <= W) and
          (ClipDistance(Vertex^, 4) >= 0) and (Vertex.Z <= 0)) then
        begin
          Inside := False;
          Break;
        end;
        var InverseW := 1 / Double(W);
        var X := Double(Vertex.X) * InverseW;
        var Y := Double(Vertex.Y) * InverseW;
        ClipBounds.MinX := Min(ClipBounds.MinX, X);
        ClipBounds.MinY := Min(ClipBounds.MinY, Y);
        ClipBounds.MaxX := Max(ClipBounds.MaxX, X);
        ClipBounds.MaxY := Max(ClipBounds.MaxY, Y);
      end;
      if Inside and FRaster.DrawHardwarePrimitive(FDrawVertices, FBP, Primitive, TriangleCount, Viewport, ClipBounds) then
      begin
        FRaster.EndPrimitive(FBP);
        FOpcode := 0;
        Exit;
      end;
    end;
  end;
  if Primitive in [$80, $88, $98, $A0] then
    PrepareProjectedVertices;
  case Primitive of
    $80, $88:
      for var I := 0 to Length(FDrawVertices) div 4 - 1 do
      begin
        var J := I * 4;
        DrawIndexedTriangle(J, J + 1, J + 2);
        DrawIndexedTriangle(J, J + 2, J + 3);
      end;
    $90:
      for var I := 0 to Length(FDrawVertices) div 3 - 1 do
      begin
        var J := I * 3;
        DrawClippedTriangle(FDrawVertices[J], FDrawVertices[J + 1], FDrawVertices[J + 2]);
      end;
    $98:
      for var J := 2 to High(FDrawVertices) do
        if Odd(J) then
          DrawIndexedTriangle(J - 1, J - 2, J)
        else
          DrawIndexedTriangle(J - 2, J - 1, J);
    $A0:
      for var J := 2 to High(FDrawVertices) do
        DrawIndexedTriangle(0, J - 1, J);
    $A8:
      for var I := 0 to Length(FDrawVertices) div 2 - 1 do
        DrawLine(FDrawVertices[I * 2], FDrawVertices[I * 2 + 1]);
    $B0:
      for var I := 1 to High(FDrawVertices) do
        DrawLine(FDrawVertices[I - 1], FDrawVertices[I]);
    $B8:
      for var Vertex in FDrawVertices do
        DrawPoint(Vertex);
  else
    raise EGameCubeGX.CreateFmt('Unsupported GameCube GX primitive %.2x', [FOpcode]);
  end;
  FRaster.EndPrimitive(FBP);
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
    $00, $48:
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
    Exit;
  if Bytes < 0 then
    raise EGameCubeGX.CreateFmt('Unsupported GameCube GX FIFO command %.2x', [Opcode]);
  FBytesPending := Bytes;
  FOpcode := Opcode;
  FPendingWord := 0;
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
        end;
      if Data = Tail then
        Break;
      StartCommand(Data^);
      Inc(Data);
      Continue;
    end;

    var Available := Integer(Tail - Data);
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
  {$IFDEF MSWINDOWS}
  // Publishing a burst must not resolve an EFB copy on the CPU producer.
  if (FPendingEFBCopy <> nil) and FPendingEFBCopy^.Intersects(FPI[2], SizeOf(FGather)) then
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
  try
    if not ScanFifo(@FGather[0], SizeOf(FGather), 0, FFifoProducerParser, FFifoProducerRegisters, Snapshot, Used, True) then
      Exit;
  except
    on E: EGameCubeGX do
      Exit;
  end;
  SetLength(Snapshot, Used);

  // The queued decoder uses the latched command bytes and the indexed XF
  // snapshot. PI and CP stay on the producer until a command needs live RAM.
  PublishGather(FGather, False);
  SetFifoRegister(FIFORead, FPI[2]);
  SetFifoRegister(FIFODistance, 0);
  if FifoRegister(FIFOLowWater) <> 0 then
    FCP[0] := FCP[0] or CPUnder;
  FFifoWorker.Enqueue(@FGather[0], nil, Snapshot, True);
  FQueuedVertexBytes := 0;
  FFifoProducerActive := True;
  FFifoInFlight := True;
  Result := True;
end;

procedure TGameCubeGX.DecodePreparedBurst(const Burst: TGatherBurst);
begin
  ConsumeCommands(@Burst[0], SizeOf(Burst), FIFOLatched);
  if FFifoSnapshotOffset <> Length(FFifoSnapshot) then
    raise EGameCubeGX.Create('GameCube GX FIFO snapshot was not fully consumed');
end;

function TGameCubeGX.ScanFifo(Data: PByte; Size, Depth: Integer; var State: TFifoParser; var Registers: TVertexRegisters; var Snapshot: TBytes; var Used: Integer; PublishAhead: Boolean): Boolean;
const
  MaxSnapshot = 1024 * 1024;

  function Capture(Address, Size: Cardinal): Boolean;
  begin
    if (Address > Cardinal(Length(FRAM))) or (Size > Cardinal(Length(FRAM)) - Address) or
      (Size > Cardinal(MaxSnapshot - Used)) then
      Exit(False);
    // The producer has not yet written the current burst. A dependency on the
    // ring must be read by the ordered execution path after publication.
    if PublishAhead and (Size <> 0) and
      (Address < FFifoRAMLimit) and (UInt64(Address) + Size > FFifoRAMFirst) then
      Exit(False);
    if Size <> 0 then
    begin
      {$IFDEF MSWINDOWS}
      if PublishAhead and (FPendingEFBCopy <> nil) and FPendingEFBCopy^.Intersects(Address, Size) then
        Exit(False);
      {$ENDIF}
      if not PublishAhead then
        FRaster.AccessRAM(Address, Size);
      if Used + Integer(Size) > Length(Snapshot) then
        SetLength(Snapshot, Max(Used + Integer(Size), Min(MaxSnapshot, Max(256, Length(Snapshot) * 2))));
      Move(FRAM[Address], Snapshot[Used], Size);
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
        Registers[State.VertexIndex] := Value;
      $10:
        State.XFBytes := (Integer(Value shr 16 and 15) + 1) * 4;
      $20, $28, $30, $38:
        begin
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
          {$IFDEF MSWINDOWS}
          // Leaving a nested list may flush queued raster work.
          if PublishAhead and (FPendingEFBCopy <> nil) and (FPendingEFBCopy^.Limit <> 0) then
            Exit(False);
          {$ENDIF}
          if (Depth = 8) or not Capture(State.ListAddress, Value) then
            Exit(False);
          if Value <> 0 then
          begin
            var List := Default(TFifoParser);
            List.BPMask := State.BPMask;
            List.TLUTSource := State.TLUTSource;
            List.TLUTLoad := State.TLUTLoad;
            // Recursion may grow Snapshot. Walk MEM1 on the producer; earlier
            // prepared bursts cannot write it, and the ring is excluded.
            if not ScanFifo(@FRAM[State.ListAddress], Integer(Value), Depth + 1, List, Registers, Snapshot, Used, PublishAhead) then
              Exit(False);
            State.BPMask := List.BPMask;
            State.TLUTSource := List.TLUTSource;
            State.TLUTLoad := List.TLUTLoad;
          end;
        end;
      $61:
        begin
          var RegisterIndex := Value shr 24;
          // An EFB copy can change the bytes a later command will fetch.
          if (RegisterIndex = $52) or (PublishAhead and (RegisterIndex in [$55, $56, $E0..$E7])) then
            Exit(False);
          case RegisterIndex of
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
          var Attributes: TVertexAttributes;
          var Flags: Cardinal;
          State.VertexBytes := Integer(Value) * VertexLayout(Registers, State.Opcode and 7, Attributes, Flags);
          if PublishAhead then
          begin
            State.InlineVertices := InlineVertexAttributes(Attributes);
            if (State.VertexBytes = 0) or not State.InlineVertices then
              Exit(False);
          end;
        end;
    end;
    State.Opcode := 0;
  end;
  Result := (Depth = 0) or ((State.Opcode = 0) and (State.VertexBytes = 0) and (State.XFBytes = 0));
end;

procedure TGameCubeGX.PreprocessFifo(out Prepared, Snapshot: TBytes);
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
  var First := FifoRegister(FIFOBase) and FIFOAddressMask;
  var Last := FifoRegister(FIFOEnd) and FIFOAddressMask;
  var Address := FifoRegister(FIFORead) and FIFOAddressMask;
  var Distance := FifoRegister(FIFODistance);
  if (First > Last) or (Address < First) or (Address > Last) or
    (UInt64(Last) + SizeOf(TGatherBurst) > UInt64(Length(FRAM))) or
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
    try
      FRaster.AccessRAM(Address, SizeOf(TGatherBurst));
      Move(FRAM[Address], Input[Index - 1][0], SizeOf(TGatherBurst));
      if not ScanFifo(@Input[Index - 1][0], SizeOf(TGatherBurst), 0, Parser, Registers, SnapshotData, Used, False) then
      begin
        Used := OldUsed;
        Break;
      end;
    except
      // Only the execution parser reports malformed commands to the guest.
      on E: EGameCubeGX do
      begin
        Used := OldUsed;
        Break;
      end;
    end;
    Inc(Offset, SizeOf(TGatherBurst));
    Address := NextPointer(Address, First, Last);
  end;
  // Without external data the worker can retain its contiguous vertex fetch.
  if Used = 0 then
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
  if (Address > Cardinal(Length(FRAM)) - Count * 4) or (Dest + Count > Cardinal(Length(FXF))) then
    raise EGameCubeGX.Create('Invalid GameCube indexed XF load');
  if FFifoSnapshot = nil then
  begin
    FRaster.AccessRAM(Address, Count * 4);
    for var Index: Cardinal := 0 to Count - 1 do
      FXF[Dest + Index] := GameCubeBE32(FRAM, Address + Index * 4);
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
      FVertex[FVertexIndex] := Value;
    $10:
      begin
        FXFRemaining := (Value shr 16 and 15) + 1;
        FXFAddress := Value and $FFFF;
        FOpcode := $11;
        FBytesPending := 4;
        Exit;
      end;
    $11:
      begin
        if FXFAddress < Cardinal(Length(FXF)) then
          FXF[FXFAddress] := Value;
        Inc(FXFAddress);
        Dec(FXFRemaining);
        if FXFRemaining <> 0 then
        begin
          FBytesPending := 4;
          Exit;
        end;
      end;
    $20, $28, $30, $38:
      LoadIndexedXF(Value);
    $40:
      begin
        FDisplayAddress := Value and $03FFFFFF;
        FOpcode := $41;
        FBytesPending := 4;
        Exit;
      end;
    $41:
      begin
        var Address := FDisplayAddress;
        if (FDisplayDepth = 8) or (Address > Cardinal(Length(FRAM))) or
          (Value > Cardinal(Length(FRAM)) - Address) then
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
              ConsumeCommands(@FRAM[Address], Integer(Value), Address);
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
      WriteBP(Value);
  end;
  FOpcode := 0;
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
    (RegisterIndex in [$45, $47, $48, $52, $55, $56, $65, $E0..$E7])) then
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
    $45:
      if NewValue and 2 <> 0 then
        FFinishIRQ := True;
    $47:
      FToken := Word(NewValue);
    $48:
      begin
        FToken := Word(NewValue);
        FTokenIRQ := True;
      end;
    $52:
      FRaster.CopyBuffer(FBP);
    $55, $56:
      FRaster.WriteBoundingBox(RegisterIndex - $55, NewValue);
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
    MaterializeVertices(FDeferredVertexCount, FDeferredXF);
    FDeferredVertexCount := 0;
  end;

  State.Field(FPI, SizeOf(FPI));
  State.Field(FCP, SizeOf(FCP));
  State.Field(FPE, SizeOf(FPE));
  State.Field(FBP, SizeOf(FBP));
  State.Field(FVertex, SizeOf(FVertex));
  State.Field(FXF, SizeOf(FXF));
  State.Field(FGather, SizeOf(FGather));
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
      (FGatherCount < 0) or (FGatherCount >= SizeOf(FGather)) or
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
end;

end.

