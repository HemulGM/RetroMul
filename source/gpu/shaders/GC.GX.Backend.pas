unit GC.GX.Backend;

interface

uses
  System.SysUtils, System.UITypes, Core.Snapshots, GC.Memory.Types, GC.Video;

const
  GXMaxDrawWidth = 640;
  GXMaxDrawHeight = 528;
  GXGeometryTileWidth = 16;
  GXGeometryTileHeight = 8;
  GXGeometryMinTriangles = 8;
  GXMaxDrawCoordinateCount = 1024 * 1024;
  GXClipFanSlots = 7;
  GXXFInputHeaderWords = 37;
  GXXFInputVertexCountWord = 33;
  GXXFRegisterCount = $1100;
  GXDrawIndirectWords = 5;
  GXDrawIndirectOffset = GXMaxDrawCoordinateCount - GXDrawIndirectWords;
  GXPointTevStages = 16;
  GXPointIndirectStages = 4;
  GXPointSamplers = GXPointTevStages + GXPointIndirectStages;
  GXMaxDrawAxisValues = 8 * (GXMaxDrawWidth + GXMaxDrawHeight);
  GXCopyRowFractionBits = 8;
  GXCopyRowUnit = 1 shl GXCopyRowFractionBits;

type
  TGXTextureFormat = (vtCMPR, vtI4, vtI8, vtIA8, vtRGB565, vtRGB5A3);

  TGXSpan = record
    First, Last, FragmentOffset: Integer;
  end;

  TGXPointStage = record
    ColorOp, AlphaOp, Flags, Konst, Raster, WrapModes: Cardinal;
    Source: Cardinal;
    TilesPerRow, Width, Height, OriginS, OriginT, StepS, StepT: Integer;
    // PaletteInfo packs the TLUT entry format in bits 0..1 and the available entry count above it.
    PaletteSource, PaletteInfo: Cardinal;
  end;

  TGXPointMatrix = record
    S, T: array[0..2] of Integer;
    Shift: Integer;
  end;

  TGXPointDraw = record
    InitialColors: array[0..15, 0..2] of Integer;
    InitialAlphas: array[0..7] of Integer;
    Stages: array[0..GXPointSamplers - 1] of TGXPointStage;
    IndirectCommands: array[0..GXPointTevStages - 1] of Cardinal;
    IndirectMatrices: array[0..2] of TGXPointMatrix;
    IndirectMode, IndirectReadMask: Cardinal;
    Color0Offset, Color1Offset, FragmentStride: Integer;
    Spans: array[0..GXMaxDrawHeight - 1] of TGXSpan;
    AxisCount: Integer;
    Axes: array[0..GXMaxDrawAxisValues - 1] of Integer;
  end;

  TGXPointBounds = record
    Left, Top, Width, Height, StageCount, SampleCenter: Integer;
  end;

  TGXEFBDepthPlane = record
    OriginLow, OriginHigh, StepXLow, StepXHigh, StepYLow, StepYHigh, DivisorLow, DivisorHigh, ReciprocalBits: Cardinal;
  end;

  TGXEFBPointState = record
    ColorMask, PixelFormat, BlendMode, DestAlpha, AlphaTest: Cardinal;
    DepthMode, DepthFormat, EarlyDepth, CompareDepth, StoredDepth: Cardinal;
    FragmentDepthOffset, TrackBounds: Cardinal;
    FogColor, FogWeight, FogOffset: Cardinal;
    // Operation in bits 0..1, format in bits 2..3, source stage plus one in bits 4..8.
    ZTextureControl, ZTextureBias: Cardinal;
    DepthPlane: TGXEFBDepthPlane;
  end;

  TGXEFBRegion = record
    Offset, Size: Integer;
  end;

  PGXEFBRegion = ^TGXEFBRegion;

  TGXBoundingBox = array[0..3] of Word;

  TGXPixelMetric = (EarlyDepthIn, EarlyDepthOut, LateDepthIn, LateDepthOut, BlendIn, CopyClocks);

  TGXPixelMetrics = array[TGXPixelMetric] of UInt64;

  TGXEFBTransfer = record
    Color, Depth: PCardinal;
    Regions: PGXEFBRegion;
    RegionCount: Integer;
  end;

  TGXEFBWrite = record
    State: TGXEFBPointState;
    Upload: TGXEFBTransfer;
    OpaqueSource: Boolean;
  end;

  PGXEFBWrite = ^TGXEFBWrite;

  TGXEFBBlit = record
    X, Y, Width, Height: Integer;
    Mode, PixelFormat, ColorMask, Color, ClearDepth, Depth: Cardinal;
    ClampTop, ClampBottom, UpperWeight, CenterWeight, LowerWeight, Filter: Integer;
    TextureFormat, TextureStep, TextureLuma, BlockWidth, BlockHeight, BlockWords: Integer;
    LinearRows: Integer; // CopyDisplay source rows carry eight fractional bits when set.
  end;

const
  EFBAttachmentUnavailable = -1;
  EFBAttachmentNoDepth = 8;
  GXTrackBounds = 1;
  GXTrackPixelMetrics = 2;
  GXPointWriteColor = 1;
  GXPointWriteAlpha = 2;
  GXBlendFactorsAndEquation = $FE1;
  GXBlendSourceAlphaReplace = $4A1;
  GXPointUseTexture = 4;
  GXPointUseRaster = 8;
  GXPointReadTexture = 16;
  GXPointMoveColor = 32;
  GXPointMoveAlpha = 64;
  GXPointKonstColor = 128;
  GXPointKonstAlpha = 256;
  GXPointLinearFilter = 512;
  GXPointAxisTable = 1024;
  GXPointFragmentCoords = 2048;
  GXPointTextureFormatShift = 12;
  GXPointTextureSwapShift = 16;
  GXPointDynamicRaster = 1 shl 24;
  GXPointDynamicMip = 1 shl 25;
  GXPointPackedCoords = 1 shl 26;
  GXPointGeometryLOD = 1 shl 27;
  GXPointGeometryMinLinear = 1 shl 28;
  GXPointGeometryNearestMip = 1 shl 29;
  GXPointGeometryModifiedLOD = 1 shl 30;
  GXPointFilterLinear = 1 shl 8;
  GXPointFilterOffsetShift = 9;
  GXPointMipLevelShift = 4;
  GXPointMipFractionShift = 8;

type
  IGXDisplayDevice = interface
    ['{92671B40-D574-4D31-B296-48FC835C5584}']
    procedure Enter;
    function TryEnter: Boolean;
    procedure Leave;
  end;

  // Native frames borrow a backend surface. Access is serialized by the display device.
  IGXDeviceFrame = interface
    ['{CAD17F60-0F22-4F62-BEAE-4A59CCA8443D}']
  end;

  TGXScanoutFrame = record
    Pixels: TArray<TAlphaColor>;
    PackedXFB: TGameCubeXFBFrame;
    Surface: IGXDeviceFrame;
  end;

  TGXTexCoord = record
    S, T, Q: Single;
  end;

  TGXTexCoords = array[0..7] of TGXTexCoord;

  TGXRasterVertex = record
    X, Y, Z, W: Single;
    TexCoords: TGXTexCoords;
    Color, Color1: Cardinal;
  end;

  TGXXFVector = record
    X, Y, Z: Single;
  end;

  // CPU fetch decodes the FIFO format. XF consumes this packed word layout.
  TGXRawVertex = packed record
    Position: TGXXFVector;
    Normals: array[0..2] of TGXXFVector;
    TexCoords: TGXTexCoords;
    Colors: array[0..1] of Cardinal;
    PositionMatrix: Integer;
    TextureMatrices: array[0..7] of Byte;
  end;

  TGXXFRegisters = array[0..GXXFRegisterCount - 1] of Cardinal;

  PGXXFRegisters = ^TGXXFRegisters;

  TGXViewport = array[0..5] of Single;

  PGXViewport = ^TGXViewport;

  TGXClipBounds = record
    MinX, MinY, MaxX, MaxY: Double;
  end;

  PGXClipBounds = ^TGXClipBounds;

  TGXMaterializeVertices = procedure(Count: Integer; const Registers: TGXXFRegisters) of object;

  TGXBackendStatistics = record
    TextureDecodes: UInt64;
    PointDraws: UInt64;
    EFBTextureHits: UInt64;
    GeometryDraws: UInt64;
    HardwareDraws: UInt64;
    IndexedDraws: UInt64;
    SpecializedTevDraws: UInt64;
    RenderPasses: UInt64;
    AttachmentDraws: UInt64;
    AttachmentBlendDraws: UInt64;
    VertexDraws: UInt64;
    XFDraws: UInt64;
  end;

  TGXGeometryPipeline = (Tiled, RasterTriangles, ClipCoordinates, TransformXF);

  // Both spans are borrowed for the synchronous SubmitGeometry call.
  TGXXFInput = record
    Registers: PGXXFRegisters;
    Vertices: ^TGXRawVertex;
  end;

  PGXXFInput = ^TGXXFInput;

  TGXGeometryBatch = record
    XFInput: PGXXFInput;
    Pipeline: TGXGeometryPipeline;
    PacketWords, TileGroups, TriangleVertices, InputVertices: Integer;
    Fog: Boolean;
  end;

  // The FIFO, BP and XF frontend submits GX operations through this contract.
  TGXBackend = class abstract
  public
    procedure SerializeState(State: TStateArchive; PixelFormat: Cardinal = 0); virtual; abstract;
    procedure ConfigureDisplay(const Display: IGXDisplayDevice; PendingMemoryCopy: PGameCubeRAMRange = nil; RAMVersions: PGameCubeRAMVersions = nil); virtual; abstract;
    procedure PrepareShaders; virtual;
    procedure ResolveMemoryCopy; virtual; abstract;
    // Refine a possible overlap with the aggregate pending range. Backends
    // without exact copy information conservatively retain the barrier.
    function PendingCopyRanges(var Ranges: array of TGameCubeRAMRange): Integer; virtual;
    function PendingCopyTouches(Address, Count: Cardinal): Boolean; virtual;
    procedure AccessRAM(Address, Count: Cardinal); virtual; abstract;
    procedure NoteRAMWrite(Address, Count: Cardinal); virtual; abstract;
    function Statistics: TGXBackendStatistics; virtual; abstract;
    procedure Reset(WarmShaders: Boolean = True); virtual; abstract;
    function ReadEFB(X, Y: Cardinal; Depth: Boolean; PixelFormat, AlphaMode: Cardinal; DepthFormat: Cardinal = 0): Cardinal; virtual; abstract;
    procedure WriteEFB(X, Y: Cardinal; Depth: Boolean; Value, PixelFormat, ZMode, BlendMode, DestAlpha, AlphaTest: Cardinal; DepthFormat: Cardinal = 0); virtual; abstract;
    function TLUTUploadRange(Source, Target: Cardinal; out Address, Offset, Count: Cardinal): Boolean; virtual; abstract;
    procedure LoadTLUT(Source, Target: Cardinal; Snapshot: PByte = nil); virtual; abstract;
    procedure WriteKonst(Index, Value: Cardinal); virtual; abstract;
    procedure CopyBuffer(const BP: array of Cardinal); virtual; abstract;
    procedure SetTextureMemoryScope(Active: Boolean); virtual; abstract;
    procedure WriteBoundingBox(Pair: Integer; Value: Cardinal); virtual; abstract;
    function ReadBoundingBox(Index: Integer): Word; virtual; abstract;
    function ReadPixelMetric(Metric: TGXPixelMetric): Cardinal; virtual; abstract;
    procedure ClearPixelMetrics; virtual; abstract;
    procedure BeginDraw(const BP: array of Cardinal); virtual; abstract;
    procedure FlushSmallDraws(const BP: array of Cardinal); virtual; abstract;
    function CanTransformVertices(TriangleCount, Stages, VertexCount: Integer; const Registers: TGXXFRegisters; Primitive: Integer = 0): Boolean; virtual; abstract;
    function SubmitPrimitive(Primitive: Integer; const Vertices: TArray<TGXRasterVertex>; const Raw: TArray<TGXRawVertex>; const Registers: TGXXFRegisters; const BP: array of Cardinal; DeferredXF, InDisplayList: Boolean; const Materialize: TGXMaterializeVertices): Boolean; virtual; abstract;
    function BuildDisplayFrame(const Layout: TGameCubeScanout; Direct: Boolean): TGXScanoutFrame; virtual; abstract;
  end;

  // Optional device operations used by the raster backend.
  TGXDevice = class abstract
  protected
    FDecodeCount, FDrawCount, FGeometryDrawCount, FRasterDrawCount, FRasterSetupCount, FFullXFDrawCount: UInt64;
  public
    procedure ConfigureDisplay(const Display: IGXDisplayDevice; PendingMemoryCopy: PGameCubeRAMRange = nil; RAMVersions: PGameCubeRAMVersions = nil); virtual;
    function BuildDisplayFrame(const Layout: TGameCubeScanout; const RAM: TGameCubeRAM): IGXDeviceFrame; virtual;
    function UploadDisplayFrame(const Frame: TGameCubeXFBFrame): IGXDeviceFrame; virtual;
    procedure ResolveMemoryCopy; overload; virtual;
    function PendingCopyRanges(var Ranges: array of TGameCubeRAMRange): Integer; virtual;
    function PendingCopyTouches(Address, Count: Cardinal): Boolean; virtual;
    procedure ResolveMemoryCopy(Address, Count: Cardinal); overload; virtual;
    function CanUseTextureCopy(Address, Count: Cardinal): Boolean; virtual;
    procedure ResetDeviceCopies; virtual;
    procedure Synchronize; virtual; abstract;
    procedure SetTextureMemoryScope(Active: Boolean); virtual; abstract;
    procedure InvalidateTextureMemory; virtual; abstract;
    function UsesPackedEFBReadback: Boolean; virtual; abstract;
    function Decode(const RAM: TGameCubeRAM; Address: Cardinal; TilesX, TilesY: Integer; TextureFormat: TGXTextureFormat = vtCMPR): PCardinal; virtual; abstract;
    procedure PrepareDynamicMip; virtual; abstract;
    function DrawPoints(const RAM: TGameCubeRAM; var Draw: TGXPointDraw; const Bounds: TGXPointBounds; FragmentCount: Integer; const Coordinates: array of Integer; var Pixels: TArray<Cardinal>; EFBWrite: PGXEFBWrite = nil; ExtraCoordinateCount: Integer = 0; const TLUT: TBytes = nil; Primitive: UInt64 = 0; GeometryGroups: Integer = 0; GeometryFog: Boolean = False; GeometryVertices: Integer = 0; GeometrySetup: Boolean = False; XFVertexCount: Integer = 0): Boolean; virtual; abstract;
    function SubmitGeometry(const RAM: TGameCubeRAM; var Draw: TGXPointDraw; const Bounds: TGXPointBounds; const Batch: TGXGeometryBatch; const Packet: array of Integer; var Pixels: TArray<Cardinal>; EFBWrite: PGXEFBWrite; const TLUT: TBytes; Primitive: UInt64): Boolean; virtual;
    function CopyDisplay(const Blit: TGXEFBBlit; const Transfer: TGXEFBTransfer; const SourceRows: array of Integer; const RAM: TGameCubeRAM; Destination, Stride: Cardinal): Boolean; virtual; abstract;
    function CopyTexture(const Blit: TGXEFBBlit; const Transfer: TGXEFBTransfer; const RAM: TGameCubeRAM; Destination, Stride: Cardinal): Boolean; virtual; abstract;
    function PokeEFB(X, Y: Integer; Depth: Boolean; Value, PixelFormat, ColorMask, ZMode, BlendMode, DestAlpha, DepthFormat: Cardinal): Boolean; virtual; abstract;
    function ClearEFB(const Blit: TGXEFBBlit; const Transfer: TGXEFBTransfer): Boolean; virtual; abstract;
    procedure DownloadEFB(const Transfer: TGXEFBTransfer); virtual; abstract;
    procedure MergeBoundingBox(var Bounds: TGXBoundingBox); virtual; abstract;
    procedure DiscardBoundingBox; virtual; abstract;
    function SupportsPixelMetrics: Boolean; virtual;
    procedure CollectPixelMetrics(var Metrics: TGXPixelMetrics); virtual;
    procedure DiscardPixelMetrics; virtual;
    function SupportsDepthPlane: Boolean; virtual; abstract;
    function AcceptsGeometry: Boolean; virtual; abstract;
    property DecodeCount: UInt64 read FDecodeCount;
    property DrawCount: UInt64 read FDrawCount;
    property GeometryDrawCount: UInt64 read FGeometryDrawCount;
    property RasterDrawCount: UInt64 read FRasterDrawCount;
    property RasterSetupCount: UInt64 read FRasterSetupCount;
    function AttachmentDrawCount: UInt64; virtual; abstract;
    function AttachmentBlendCount: UInt64; virtual; abstract;
    function IndexedDrawCount: UInt64; virtual; abstract;
    function SpecializedTevDrawCount: UInt64; virtual; abstract;
    function ResidentEFBTextureHits: UInt64; virtual; abstract;
    function RenderPassCount: UInt64; virtual; abstract;
    property FullXFDrawCount: UInt64 read FFullXFDrawCount;
    function AcceptsRaster: Boolean; virtual; abstract;
    function AcceptsRasterSetup: Boolean; virtual; abstract;
    function AcceptsAttachmentEFB: Boolean; virtual; abstract;
    function AcceptsFullXF: Boolean; virtual; abstract;
  end;

function GXNativeAttachmentDepthRule(const Draw: TGXEFBWrite): Integer;

implementation

function GXNativeAttachmentDepthRule(const Draw: TGXEFBWrite): Integer;
begin
  var State := Draw.State;
  var DepthDisabled := State.DepthMode and 1 = 0;
  var ReplacesColor := (State.BlendMode and 3 = 0) or
    (State.BlendMode and GXBlendFactorsAndEquation = $101) or
    (State.BlendMode and $F003 = $3002) or
    (Draw.OpaqueSource and (State.BlendMode and GXBlendFactorsAndEquation = GXBlendSourceAlphaReplace));
  if (State.PixelFormat > 1) or (State.TrackBounds <> 0) or (State.ColorMask <> $FFFFFF) or not ReplacesColor then
    Exit(EFBAttachmentUnavailable);
  if DepthDisabled then
    Exit(EFBAttachmentNoDepth);
  if (State.DepthMode and 16 <> 0) and
    ((State.EarlyDepth = 0) or (State.AlphaTest shr 16 and $FF in [$3F, $7F, $FF, $C0])) then
    Exit(State.DepthMode shr 1 and 7);
  Result := EFBAttachmentUnavailable;
end;

procedure TGXDevice.ConfigureDisplay(const Display: IGXDisplayDevice; PendingMemoryCopy: PGameCubeRAMRange; RAMVersions: PGameCubeRAMVersions);
begin
end;

function TGXDevice.BuildDisplayFrame(const Layout: TGameCubeScanout; const RAM: TGameCubeRAM): IGXDeviceFrame;
begin
  Result := nil;
end;

function TGXDevice.UploadDisplayFrame(const Frame: TGameCubeXFBFrame): IGXDeviceFrame;
begin
  Result := nil;
end;

procedure TGXBackend.PrepareShaders;
begin
end;

function TGXBackend.PendingCopyRanges(var Ranges: array of TGameCubeRAMRange): Integer;
begin
  Result := -1;
end;

function TGXBackend.PendingCopyTouches(Address, Count: Cardinal): Boolean;
begin
  Result := True;
end;

function TGXDevice.PendingCopyRanges(var Ranges: array of TGameCubeRAMRange): Integer;
begin
  Result := -1;
end;

function TGXDevice.PendingCopyTouches(Address, Count: Cardinal): Boolean;
begin
  Result := True;
end;

procedure TGXDevice.ResolveMemoryCopy;
begin
end;

function TGXDevice.SubmitGeometry(const RAM: TGameCubeRAM; var Draw: TGXPointDraw; const Bounds: TGXPointBounds; const Batch: TGXGeometryBatch; const Packet: array of Integer; var Pixels: TArray<Cardinal>; EFBWrite: PGXEFBWrite; const TLUT: TBytes; Primitive: UInt64): Boolean;
begin
  if Batch.XFInput <> nil then
  begin
    if (Batch.InputVertices <= 0) or (Batch.XFInput^.Registers = nil) or
      (Batch.XFInput^.Vertices = nil) or (Length(Packet) < GXXFInputHeaderWords) or
      (GXXFInputHeaderWords + GXXFRegisterCount + Int64(Batch.InputVertices) *
      (SizeOf(TGXRawVertex) div SizeOf(Integer)) <> Batch.PacketWords) then
      Exit(False);
    var Words: TArray<Integer>;
    SetLength(Words, Batch.PacketWords);
    Move(Packet[0], Words[0], GXXFInputHeaderWords * SizeOf(Integer));
    Move(Batch.XFInput^.Registers^, Words[GXXFInputHeaderWords], SizeOf(TGXXFRegisters));
    Move(Batch.XFInput^.Vertices^, Words[GXXFInputHeaderWords + GXXFRegisterCount], Batch.InputVertices * SizeOf(TGXRawVertex));
    Exit(DrawPoints(RAM, Draw, Bounds, 1, Words, Pixels, EFBWrite, Batch.PacketWords, TLUT, Primitive,
        Batch.TileGroups, Batch.Fog, Batch.TriangleVertices, True, Batch.InputVertices));
  end;
  Result := DrawPoints(RAM, Draw, Bounds, 1, Packet, Pixels, EFBWrite, Batch.PacketWords, TLUT,
    Primitive, Batch.TileGroups, Batch.Fog, Batch.TriangleVertices,
    Batch.Pipeline in [TGXGeometryPipeline.ClipCoordinates, TGXGeometryPipeline.TransformXF], Batch.InputVertices);
end;

procedure TGXDevice.ResolveMemoryCopy(Address, Count: Cardinal);
begin
end;

function TGXDevice.CanUseTextureCopy(Address, Count: Cardinal): Boolean;
begin
  Result := False;
end;

function TGXDevice.SupportsPixelMetrics: Boolean;
begin
  Result := False;
end;

procedure TGXDevice.CollectPixelMetrics(var Metrics: TGXPixelMetrics);
begin
end;

procedure TGXDevice.DiscardPixelMetrics;
begin
end;

procedure TGXDevice.ResetDeviceCopies;
begin
end;

end.

