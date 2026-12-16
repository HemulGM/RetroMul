unit GC.Raster;

interface

{$I ..\..\Core.Definitions.Inc}

uses
  Core.Storage.Types, System.Math, System.SysUtils, Core.Snapshots,
  GC.Memory.Types, GC.GX.Backend, GC.Video, GC.GX.Primitives;

const
  GXTevStages = 16;
  GXIndirectStages = 4;
  GXTextureStages = GXTevStages + GXIndirectStages;

type
  EGameCubeGX = GC.GX.Primitives.EGameCubeGX;

  TGXTexCoord = GC.GX.Backend.TGXTexCoord;

  TGXTexCoords = GC.GX.Backend.TGXTexCoords;

  TGXRasterVertex = GC.GX.Backend.TGXRasterVertex;

  TGXXFVector = GC.GX.Backend.TGXXFVector;

  TGXRawVertex = GC.GX.Backend.TGXRawVertex;

  TGXXFRegisters = GC.GX.Backend.TGXXFRegisters;

  PGXXFRegisters = GC.GX.Backend.PGXXFRegisters;

  TGXViewport = GC.GX.Backend.TGXViewport;

  PGXViewport = GC.GX.Backend.PGXViewport;

  TGXClipBounds = GC.GX.Backend.TGXClipBounds;

  PGXClipBounds = GC.GX.Backend.PGXClipBounds;

  TGXMaterializeVertices = GC.GX.Backend.TGXMaterializeVertices;

  TGXTextureLevel = record
    Base: Cardinal;
    Width, Height, TilesPerRow: Integer;
    SourceInRange: Boolean;
    Decoded: PCardinal;
  end;

  TGXMipFilter = (mfNone, mfNearest, mfLinear);

  TGXTexture = record
    Palette: Cardinal;
    Format, TileWidth, TileHeight, TileBytes, WrapS, WrapT: Integer;
    TileShiftX, TileShiftY, TileByteShift: Integer;
    LastLevel, MinLOD, MaxLOD, LODBias: Integer;
    MipFilter: TGXMipFilter;
    MagnifyLinear, MinifyLinear: Boolean;
    DiagonalLOD: Boolean;
    Levels: array[0..10] of TGXTextureLevel;
  end;

  TGXTextureStage = record
    UnitIndex, CoordIndex, ScaleS, ScaleT, SampleSource: Integer;
    ShiftS, ShiftT: Byte;
    Enabled: Boolean;
  end;

  TGXTextureFilter = record
    Level, Fraction: Byte;
    Linear: Boolean;
  end;

  TGXTextureFilters = array[0..GXTextureStages - 1] of TGXTextureFilter;

  PGXTextureFilters = ^TGXTextureFilters;

  TGXSamplerSet = set of 0..GXTextureStages - 1;

  TGXFixedCoord = record
    S, T: Integer;
  end;

  TGXIndirectCoord = record
    UV: TGXFixedCoord;
    Bump: Byte;
  end;

  TGXIndirectCoords = array[0..GXTevStages - 1] of TGXIndirectCoord;

  PGXIndirectCoords = ^TGXIndirectCoords;

  TGXIndirectMatrix = record
    S, T: array[0..2] of Integer;
    Shift: Integer;
  end;

  TGXTevRGB = array[0..2] of Integer;

  TGXTevColorInputs = array[0..15] of TGXTevRGB;

  TGXTevAlphaInputs = array[0..7] of Integer;

  TGXTevArithmetic = record
    Scale, Bias, Rounding, Sign, Minimum, Maximum: Integer;
    Half: Boolean;
  end;

  TGXTevOperation = record
    Control: Cardinal;
    A, B, C, D, Dest: Byte;
    Arithmetic: TGXTevArithmetic;
    MoveD: Boolean;
  end;

  TGXTevStage = record
    Color, Alpha: TGXTevOperation;
    KonstColor: TGXTevRGB;
    KonstAlpha: Integer;
    RasterChannel, TextureSwap, RasterSwap: Byte;
    WriteColor, WriteAlpha, UseTexture, UseRaster, UseKonstColor, UseKonstAlpha: Boolean;
    AlphaCompareColor: Boolean;
  end;

  TGXTevMode = (tmStages, tmRaster, tmTexture, tmModulate, tmModulateAdd);

  TGXFogQuad = record
    Row, Weight: Integer;
  end;

  TGXFogState = record
    Mode: Cardinal;
    Color: Cardinal;
    Scale, Offset: Double;
    Magnitude, Shift: Integer;
    Orthographic, AdjustRange: Boolean;
    Center: Integer;
    Range: array[0..10] of Word;
  end;

  TGXCMPRPalette = record
    Endpoints: Cardinal;
    Colors: array[0..3] of Cardinal;
    Valid: Boolean;
  end;

  PGXCMPRPalette = ^TGXCMPRPalette;

  TGXCMPRBlock = record
    Encoded: UInt64;
    Texels: array[0..15] of Cardinal;
    Valid: Boolean;
  end;

  PGXCMPRBlock = ^TGXCMPRBlock;

  TGXIndirectStage = record
    Sampler, Matrix, MatrixType, OffsetShift, BumpShift, WrapS, WrapT: Byte;
    BumpComponentShift: ShortInt;
    Bias: array[0..2] of SmallInt;
    AddPrevious: Boolean;
  end;

  TGXIndirectOffset = record
    Draw, Texel: Cardinal;
    Offset: TGXFixedCoord;
  end;

  TGXRaster = class(TGXBackend)
  private
    type
      TEFBTileRect = record
        Left, Top, Right, Bottom: Integer;
      end;

      TProjectedVertex = record
        Vertex: TGXRasterVertex;
        Inside: Boolean;
      end;

      TTriangle = record
        A, B, C: TGXRasterVertex;
        ApplyCull: Boolean;
      end;

      {$IFDEF GC_PARALLEL_RASTER}
      TPixelBounds = record
        Left, Top, Right, Bottom: Integer;
      end;
      {$ENDIF}
  private
    const
      {$IFDEF GC_PARALLEL_RASTER}
      MaxRasterBands = 4;
      {$ENDIF}
      MaxBatchTriangles = 4096;
      SmallBatchTriangles = 128;
      SmallBatchMinTriangles = 4;
      SmallBatchMinPixelWork = 1024;
      SmallBatchMaxTEVStages = 5;
      EFBTileWidth = 32;
      EFBTileHeight = 16;
      EFBTilesWide = GXMaxDrawWidth div EFBTileWidth;
      EFBTilesHigh = GXMaxDrawHeight div EFBTileHeight;
      EFBColorPlane = 1;
      EFBDepthPlane = 2;
      EFBDevicePlaneShift = 2;
  private
    FRAM: TGameCubeRAM;
    FColor, FDepth: TArray<Cardinal>;
    FProjectedVertices: TArray<TProjectedVertex>;
    FSoftwareEFBRead, FSmallBatchEFB: Boolean;
    // Each bit represents a horizontal tile. The four maps track host and device
    // writes to the color and depth planes independently.
    FEFBTiles: array[0..3, 0..EFBTilesHigh - 1] of Cardinal;
    FEFBRegions: TArray<TGXEFBRegion>;
    FTLUT: TBytes;
    FKonst: array[0..7] of Cardinal;
    FUsedTexCoords: Cardinal;
    FUsesColor0, FUsesColor1: Boolean;
    FTextures: array[0..7] of TGXTexture;
    FStages: array[0..GXTextureStages - 1] of TGXTextureStage;
    FStageCount, FSamplerCount, FTextureGenerators: Integer;
    FIndirectActive: Boolean;
    FIndirectReadMask: Cardinal;
    FIndirectCommands: array[0..GXTevStages - 1] of Cardinal;
    FIndirectStages: array[0..GXTevStages - 1] of TGXIndirectStage;
    FIndirectSamples: array[0..GXIndirectStages - 1] of Byte;
    FIndirectSampleCount: Integer;
    FIndirectMatrices: array[0..2] of TGXIndirectMatrix;
    FIndirectDraw: Cardinal;
    FIndirectCoordCount: Integer;
    FIndirectCoordStages: array[0..7] of Integer;
    FIndirectOffsets: array[0..GXTevStages - 1] of TGXIndirectOffset;
    FTevStages: array[0..15] of TGXTevStage;
    FTevMode: TGXTevMode;
    FTevSwap: Byte;
    FTevAddFactor: Cardinal;
    FDepthTextureOp, FDepthTextureFormat: Byte;
    FDepthTextureStage: Integer;
    FDepthTextureBias: Cardinal;
    FFog: TGXFogState;
    FFogQuads: array[0..GXMaxDrawWidth div 2 - 1] of TGXFogQuad;
    FInitialColorInputs: TGXTevColorInputs;
    FInitialAlphaInputs: TGXTevAlphaInputs;
    FCMPRPalettes: array[0..255] of TGXCMPRPalette;
    FCMPRBlocks: array[0..511] of TGXCMPRBlock;
    FDevice: TGXDevice;
    FDeferWarmup: Boolean;
    FPrimitive: UInt64;
    {$IFDEF VULKAN_PRESENT}
    FPendingMemoryCopy: PGameCubeRAMRange;
    FRAMVersions: PGameCubeRAMVersions;
    FDeferredTextureSource: Boolean;
    {$ENDIF}
    FBoundingBox: TGXBoundingBox;
    FTrackBounds: Boolean;
    FPixelMetrics: TGXPixelMetrics;
    FMeasurePixels: Boolean;
    FTexturesPrepared, FPreferDeviceEFB, FNeedsTextureFilters: Boolean;
    FPointPixels: TArray<Cardinal>;
    FPointCoords: TArray<Integer>;
    FCollectTriangles, FBandTracksTiles, FBatchSmallDraws: Boolean;
    FTriangleCount: Integer;
    FTriangles: TArray<TTriangle>;
    FCollectBands: Boolean;
    {$IFDEF GC_PARALLEL_RASTER}
    FTriangleBounds: TArray<TPixelBounds>;
    FBands: array[0..MaxRasterBands - 1] of TGXRaster;
    constructor CreateBand;
    procedure BindBand(const Source: TGXRaster);
    {$ENDIF}
    constructor CreateRaster(const RAM: TGameCubeRAM; Device: TGXDevice);
    procedure FlushTriangles(const BP: array of Cardinal);
    function DrawGeometry(const BP: array of Cardinal; const ClipVertices: TArray<TGXRasterVertex> = nil; Primitive: Integer = 0; TriangleCount: Integer = 0; Viewport: PGXViewport = nil; ClipBounds: PGXClipBounds = nil; const RawVertices: TArray<TGXRawVertex> = nil; Registers: PGXXFRegisters = nil): Boolean; virtual;
    function DrawBands(const BP: array of Cardinal): Boolean;
    procedure PrepareProjectedVertices(const Vertices: TArray<TGXRasterVertex>; const Viewport: TGXViewport);
    procedure DrawIndexedTriangle(const Vertices: TArray<TGXRasterVertex>; A, B, C: Integer; const Viewport: TGXViewport; const BP: array of Cardinal);
    procedure DrawClippedTriangle(const A, B, C: TGXRasterVertex; const Viewport: TGXViewport; const BP: array of Cardinal);
    procedure DrawLine(const A, B: TGXRasterVertex; const Viewport: TGXViewport; const BP: array of Cardinal);
    procedure DrawPoint(const Center: TGXRasterVertex; const Viewport: TGXViewport; const BP: array of Cardinal);
    procedure DrawTransformedPrimitive(Primitive: Integer; const Vertices: TArray<TGXRasterVertex>; const Viewport: TGXViewport; const BP: array of Cardinal; TriangleCount: Integer);
    procedure DrawRows(const A, B, C: TGXRasterVertex; const BP: array of Cardinal; ApplyCull: Boolean; FirstRow, LastRow, FirstColumn, LastColumn: Integer);
    {$IFDEF VULKAN_PRESENT}
    procedure ResolveTextureSource;
    {$ENDIF}
    function CMPRPalette(Address: Cardinal): PGXCMPRPalette;
    function CMPRBlock(Address: Cardinal): PGXCMPRBlock;
    function SampleCMPRRow(Block0, Block1: Cardinal; X0, X1, Y, Weight: Integer): Cardinal; inline;
    function ReadTileTexel(Data: PByte; P: Integer; const Texture: TGXTexture): Cardinal;
    function ReadTexel(X, Y: Integer; const Texture: TGXTexture; const Level: TGXTextureLevel): Cardinal;
    function SampleLevel(S, T: Integer; Linear: Boolean; const Texture: TGXTexture; const Level: TGXTextureLevel): Cardinal;
    function SampleTexture(const TexCoords: TGXTexCoords; Stage: Integer; const Filter: TGXTextureFilter): Cardinal;
    function SampleFixedTexture(const UV: TGXFixedCoord; Stage: Integer; const Filter: TGXTextureFilter): Cardinal;
    procedure PrepareIndirect(const BP: array of Cardinal);
    procedure IndirectCoordinates(const TexCoords: TGXTexCoords; const Filters: TGXTextureFilters; out Coordinates: TGXIndirectCoords);
    function DecodeTextureDepth(Reference, Texel: Cardinal): Cardinal;
    function TextureDepth(Reference: Cardinal; const TexCoords: TGXTexCoords; Stage: Integer; const Filters: TGXTextureFilters; Indirect: PGXIndirectCoords = nil): Cardinal;
    procedure PrepareFog(const BP: array of Cardinal);
    function FogWeight(Depth: Cardinal; SampleX: Integer): Integer;
    procedure PrepareTev(const BP: array of Cardinal);
    procedure PrepareDecodedTextures;
    function PreparePointDraw(const A, B, C: TGXRasterVertex; AX, AY, BX, BY, CX, CY: Integer; const Bounds: TGXPointBounds; out Draw: TGXPointDraw; var FragmentStages: array of Integer; const Filters: TGXTextureFilters; VariableFilters: TGXSamplerSet; AllowMip: Boolean; var FilterSamplers: array of Integer; out FilterSlots: Integer; Geometry: Boolean = False): Boolean;
    procedure FindTevInputs;
    function Shade(const TexCoords: TGXTexCoords; Color, Color1: Cardinal; const Filters: TGXTextureFilters; Indirect: PGXIndirectCoords = nil): Cardinal;
    procedure InvalidateDeviceEFB;
    function EFBTileRect(Left, Top, Right, Bottom: Integer): TEFBTileRect; inline;
    function PrepareEFBTransfer(const Tiles: TEFBTileRect; DirtyPlanes: Byte): TGXEFBTransfer;
    function HasEFBTiles(const Tiles: TEFBTileRect; PlaneMask: Byte): Boolean;
    function MostlyDeviceEFB(const Tiles: TEFBTileRect; Planes: Byte): Boolean;
    procedure MarkEFBTiles(const Tiles: TEFBTileRect; ClearPlanes, SetPlanes: Byte);
    procedure ResolveEFB(const Tiles: TEFBTileRect; Planes: Byte; SoftwareDraw: Boolean = False);
    procedure ChangeEFBOnCPU(const Tiles: TEFBTileRect; Planes: Byte);
    function Pixel(X, Y: Integer; PixelFormat: Cardinal): Cardinal; inline;
    function DepthPixel(X, Y: Integer): Cardinal;
    procedure Clear(X, Y, Width, Height: Integer; const BP: array of Cardinal);
    procedure CopyDisplay(X, Y, Width, Height: Integer; Destination, Stride, Flags: Cardinal; const BP: array of Cardinal);
    procedure CopyTexture(X, Y, Width, Height: Integer; Destination, Stride, Flags: Cardinal; const BP: array of Cardinal);
  public
    procedure SerializeState(State: TStateArchive; PixelFormat: Cardinal = 0); override;
    class function Create(const RAM: TGameCubeRAM; VulkanTextures: Boolean = False; const ShaderStorage: IStorage = nil; const ShaderTitle: string = ''; Device: TGXDevice = nil): TGXRaster; reintroduce; static;
    destructor Destroy; override;
    procedure ConfigureDisplay(const Display: IGXDisplayDevice; PendingMemoryCopy: PGameCubeRAMRange = nil; RAMVersions: PGameCubeRAMVersions = nil); override;
    procedure PrepareShaders; override;
    procedure ResolveMemoryCopy; override;
    procedure AccessRAM(Address, Count: Cardinal); override;
    function PendingCopyRanges(var Ranges: array of TGameCubeRAMRange): Integer; override;
    function PendingCopyTouches(Address, Count: Cardinal): Boolean; override;
    procedure NoteRAMWrite(Address, Count: Cardinal); override;
    function Statistics: TGXBackendStatistics; override;
    function VulkanTextureDecodes: UInt64;
    function VulkanPointDraws: UInt64;
    function VulkanEFBTextureHits: UInt64;
    function VulkanGeometryDraws: UInt64;
    function VulkanHardwareDraws: UInt64;
    function VulkanIndexedDraws: UInt64;
    function VulkanSpecializedTevDraws: UInt64;
    function VulkanRenderPasses: UInt64;
    function VulkanAttachmentDraws: UInt64;
    function VulkanAttachmentBlendDraws: UInt64;
    function VulkanVertexDraws: UInt64;
    function VulkanXFDraws: UInt64;
    procedure Reset(WarmShaders: Boolean = True); override;
    function ReadEFB(X, Y: Cardinal; Depth: Boolean; PixelFormat, AlphaMode: Cardinal; DepthFormat: Cardinal = 0): Cardinal; override;
    procedure WriteEFB(X, Y: Cardinal; Depth: Boolean; Value, PixelFormat, ZMode, BlendMode, DestAlpha, AlphaTest: Cardinal; DepthFormat: Cardinal = 0); override;
    function TLUTUploadRange(Source, Target: Cardinal; out Address, Offset, Count: Cardinal): Boolean; override;
    procedure LoadTLUT(Source, Target: Cardinal; Snapshot: PByte = nil); override;
    procedure WriteKonst(Index, Value: Cardinal); override;
    procedure CopyBuffer(const BP: array of Cardinal); override;
    procedure SetTextureMemoryScope(Active: Boolean); override;
    procedure WriteBoundingBox(Pair: Integer; Value: Cardinal); override;
    function ReadBoundingBox(Index: Integer): Word; override;
    function ReadPixelMetric(Metric: TGXPixelMetric): Cardinal; override;
    procedure ClearPixelMetrics; override;
    procedure BeginDraw(const BP: array of Cardinal); override;
    function SubmitPrimitive(Primitive: Integer; const Vertices: TArray<TGXRasterVertex>; const Raw: TArray<TGXRawVertex>; const Registers: TGXXFRegisters; const BP: array of Cardinal; DeferredXF, InDisplayList: Boolean; const Materialize: TGXMaterializeVertices): Boolean; override;
    function BuildDisplayFrame(const Layout: TGameCubeScanout; Direct: Boolean): TGXScanoutFrame; override;
    procedure BeginPrimitive(const BP: array of Cardinal; ExpectedTriangles: Integer = MaxInt; BatchSmallDraws: Boolean = False);
    procedure EndPrimitive(const BP: array of Cardinal);
    // End a display-list batch before changing BP or exposing GX memory to the CPU.
    procedure FlushSmallDraws(const BP: array of Cardinal); override;
    function CanSetupVertices(TriangleCount: Integer; const Viewport: TGXViewport; FullXF: Boolean = False): Boolean; virtual;
    function CanTransformVertices(TriangleCount, Stages, VertexCount: Integer; const Registers: TGXXFRegisters; Primitive: Integer = 0): Boolean; override;
    function DrawXFPrimitive(const Vertices: TArray<TGXRawVertex>; const Registers: TGXXFRegisters; const BP: array of Cardinal; Primitive, TriangleCount: Integer; const Viewport: TGXViewport): Boolean; virtual;
    function DrawHardwarePrimitive(const Vertices: TArray<TGXRasterVertex>; const BP: array of Cardinal; Primitive, TriangleCount: Integer; const Viewport: TGXViewport; const ClipBounds: TGXClipBounds): Boolean; virtual;
    procedure DrawTriangle(const A, B, C: TGXRasterVertex; const BP: array of Cardinal; ApplyCull: Boolean = True);
  end;

  TGXSoftwareBackend = class(TGXRaster)
  public
    constructor Create(const RAM: TGameCubeRAM); reintroduce;
  end;

  TGXVulkanBackend = class(TGXRaster)
  private
    FGeometryExpansion, FProgrammableGeometry: Boolean;
    {$IF Defined(GC_NATIVE_GEOMETRY) and not Defined(GC_DISABLE_GEOMETRY)}
    FGeometryPacket: TArray<Integer>;
    {$ENDIF}
    function SubmitTransformed(Primitive: Integer; const Vertices: TArray<TGXRasterVertex>; const Viewport: TGXViewport; const BP: array of Cardinal; TriangleCount: Integer): Boolean;
    function DrawGeometry(const BP: array of Cardinal; const ClipVertices: TArray<TGXRasterVertex>; Primitive, TriangleCount: Integer; Viewport: PGXViewport; ClipBounds: PGXClipBounds; const RawVertices: TArray<TGXRawVertex>; Registers: PGXXFRegisters): Boolean; override;
  public
    constructor Create(const RAM: TGameCubeRAM; Device: TGXDevice); reintroduce;
    function CanSetupVertices(TriangleCount: Integer; const Viewport: TGXViewport; FullXF: Boolean = False): Boolean; override;
    function CanTransformVertices(TriangleCount, Stages, VertexCount: Integer; const Registers: TGXXFRegisters; Primitive: Integer = 0): Boolean; override;
    function DrawXFPrimitive(const Vertices: TArray<TGXRawVertex>; const Registers: TGXXFRegisters; const BP: array of Cardinal; Primitive, TriangleCount: Integer; const Viewport: TGXViewport): Boolean; override;
    function DrawHardwarePrimitive(const Vertices: TArray<TGXRasterVertex>; const BP: array of Cardinal; Primitive, TriangleCount: Integer; const Viewport: TGXViewport; const ClipBounds: TGXClipBounds): Boolean; override;
    function SubmitPrimitive(Primitive: Integer; const Vertices: TArray<TGXRasterVertex>; const Raw: TArray<TGXRawVertex>; const Registers: TGXXFRegisters; const BP: array of Cardinal; DeferredXF, InDisplayList: Boolean; const Materialize: TGXMaterializeVertices): Boolean; override;
    function BuildDisplayFrame(const Layout: TGameCubeScanout; Direct: Boolean): TGXScanoutFrame; override;
  end;

function CreateGXBackend(const RAM: TGameCubeRAM; Vulkan: Boolean; const ShaderStorage: IStorage; const ShaderTitle: string): TGXBackend;

function GXTriangleCount(Primitive, VertexCount: Integer): Integer;

function GXTextureCopyLayout(Format: Integer; out BlockW, BlockH, BlockSize: Integer): Boolean;

implementation

uses
  System.Classes, GC.GX.Presenter, GC.GX.VulkanTextures
  {$IFDEF GC_PARALLEL_RASTER}, System.Threading
  {$ENDIF};

const
  EFBWidth = 640;
  EFBHeight = 528;
  GXSubpixel = 16;
  GXSampleCenter = 9;
  GXViewportOffset = 342;

function RGB(R, G, B: Integer): Cardinal; inline;
begin
  Result := $FF000000 or (Cardinal(R) shl 16) or (Cardinal(G) shl 8) or Cardinal(B);
end;

function Luma(Color: Cardinal): Integer; inline;
begin
  Result := ((Color shr 16 and $FF) * 66 + (Color shr 8 and $FF) * 129 +
    (Color and $FF) * 25 + 128) shr 8 + 16;
end;

function Pack565(Color: Cardinal): Word; inline;
begin
  Result := Word((Color shr 8 and $F800) or (Color shr 5 and $7E0) or (Color shr 3 and $1F));
end;

function Pack5A3(Color: Cardinal): Word; inline;
begin
  if Color shr 24 >= $E0 then
    Exit(Word($8000 or (Color shr 9 and $7C00) or (Color shr 6 and $03E0) or
        (Color shr 3 and $1F)));
  Result := Word((Color shr 17 and $7000) or (Color shr 8 and $0F00) or
    (Color shr 4 and $F0) or (Color shr 4 and $F));
end;

function PackEFBColor(Color, PixelFormat: Cardinal): Cardinal; inline;
begin
  // RGB8 and RGBA6 are two interpretations of the same 24 color bits in the EFB.
  case PixelFormat of
    1:
      Result := (Color and $FC0000) or (Color shl 2 and $3F000) or (Color shl 4 and $FC0) or (Color shr 26);
    2:
      Result := Color and $F8FCF8;
  else
    Result := Color and $FFFFFF;
  end;
end;

function UnpackEFBColor(Color, PixelFormat: Cardinal): Cardinal; inline;
begin
  case PixelFormat of
    1:
      begin
        Color := (Color and $FC0000) or (Color shr 2 and $FC00) or (Color shr 4 and $FC) or
          ((Color and $3F) shl 26);
        Result := Color or (Color shr 6 and $03030303);
      end;
    2:
      begin
        Color := Color and $F8FCF8;
        Result := $FF000000 or Color or (Color shr 5 and $070007) or (Color shr 6 and $000300);
      end;
  else
    Result := Color or $FF000000;
  end;
end;

function EFBColorMask(BlendMode, PixelFormat: Cardinal): Cardinal; inline;
begin
  Result := 0;
  if BlendMode and 8 <> 0 then
    Result := $FFFFFF;
  if PixelFormat = 1 then
  begin
    Result := Result and $FFFFC0;
    if BlendMode and 16 <> 0 then
      Result := Result or $3F;
  end;
end;

function PackEFBFragment(Color, PixelFormat: Cardinal; Dither: Boolean; X, Y: Integer): Cardinal; inline;
begin
  if Dither then
  begin
    // Apply the 2x2 Bayer threshold per RGB byte. The alpha byte bypasses dithering.
    var Threshold := ((X xor Y) and 1) * 2 + (Y and 1);
    Color := Color - (Color shr 6 and $030303) + Cardinal(Threshold) * $010101;
  end;
  Result := PackEFBColor(Color, PixelFormat);
end;

const
  DepthMask = $FFFFFF;
  MaxDepthExponent: array[1..3] of Integer = (3, 7, 12);

function EncodeZ16(Depth, Format: Cardinal): Cardinal;
begin
  Depth := Depth and DepthMask;
  if (Format < 1) or (Format > 3) then
    Exit(Depth shr 8);
  var MantissaBits := 15 - Integer(Format);
  var Limit := MaxDepthExponent[Format];
  var Exponent := 0;
  while (Exponent < Limit) and (Depth and ($800000 shr Exponent) <> 0) do
    Inc(Exponent);
  // The exponent counts leading ones. A terminating zero is implicit until the exponent saturates.
  var Shift := 24 - Exponent - MantissaBits - Ord(Exponent < Limit);
  var MantissaMask := (1 shl MantissaBits) - 1;
  Result := (Cardinal(Exponent) shl MantissaBits) or (Depth shr Shift and Cardinal(MantissaMask));
end;

function DecodeZ16(Code, Format: Cardinal): Cardinal;
begin
  Code := Code and $FFFF;
  if (Format < 1) or (Format > 3) then
    Exit(Code shl 8 or Code shr 8);
  var MantissaBits := 15 - Integer(Format);
  var Limit := MaxDepthExponent[Format];
  var Exponent := Min(Integer(Code shr MantissaBits), Limit);
  var Shift := 24 - Exponent - MantissaBits - Ord(Exponent < Limit);
  var Prefix := (DepthMask shl (24 - Exponent)) and DepthMask;
  var MantissaMask := (1 shl MantissaBits) - 1;
  Result := Prefix or ((Code and Cardinal(MantissaMask)) shl Shift);
end;

function CreateGXBackend(const RAM: TGameCubeRAM; Vulkan: Boolean; const ShaderStorage: IStorage; const ShaderTitle: string): TGXBackend;
begin
  Result := TGXRaster.Create(RAM, Vulkan, ShaderStorage, ShaderTitle);
end;

class function TGXRaster.Create(const RAM: TGameCubeRAM; VulkanTextures: Boolean; const ShaderStorage: IStorage; const ShaderTitle: string; Device: TGXDevice): TGXRaster;
begin
  if Device <> nil then
    Exit(TGXVulkanBackend.Create(RAM, Device));
  if VulkanTextures and GameCubeVulkanTexturesSupported then
    Exit(TGXVulkanBackend.Create(RAM, TGXVulkanTextureCache.Create(ShaderStorage, ShaderTitle)));
  Result := TGXSoftwareBackend.Create(RAM);
end;

constructor TGXSoftwareBackend.Create(const RAM: TGameCubeRAM);
begin
  inherited CreateRaster(RAM, nil);
end;

constructor TGXVulkanBackend.Create(const RAM: TGameCubeRAM; Device: TGXDevice);
begin
  inherited CreateRaster(RAM, Device);
end;

constructor TGXRaster.CreateRaster(const RAM: TGameCubeRAM; Device: TGXDevice);
begin
  inherited Create;
  FDevice := Device;
  FRAM := RAM;
  SetLength(FColor, EFBWidth * EFBHeight);
  SetLength(FDepth, EFBWidth * EFBHeight);
  SetLength(FTLUT, 512 * 1024);
  if FDevice <> nil then
  begin
    // Alternating dirty tiles give the maximum number of disjoint runs on a row.
    SetLength(FEFBRegions, 2 * GXMaxDrawHeight * ((EFBTilesWide + 1) div 2));
  end;
  Reset(False);
end;

function TGXRaster.BuildDisplayFrame(const Layout: TGameCubeScanout; Direct: Boolean): TGXScanoutFrame;
begin
  Result := BuildGXScanout(FRAM, Layout, nil);
end;

{$IFDEF GC_PARALLEL_RASTER}
constructor TGXRaster.CreateBand;
begin
  inherited Create;
end;
{$ENDIF}

destructor TGXRaster.Destroy;
begin
  {$IFDEF GC_PARALLEL_RASTER}
  for var Band in FBands do
    Band.Free;
  {$ENDIF}
  FDevice.Free;
  inherited;
end;

procedure TGXRaster.ConfigureDisplay(const Display: IGXDisplayDevice; PendingMemoryCopy: PGameCubeRAMRange; RAMVersions: PGameCubeRAMVersions);
begin
  if FDevice <> nil then
  begin
    {$IFDEF VULKAN_PRESENT}
    FPendingMemoryCopy := PendingMemoryCopy;
    FRAMVersions := RAMVersions;
    {$ENDIF}
    FDevice.ConfigureDisplay(Display, PendingMemoryCopy, RAMVersions);
    // A snapshot can replace the boot machine before its first VI.
    FDeferWarmup := Display <> nil;
  end;
end;

{$IFDEF VULKAN_PRESENT}
procedure TGXRaster.ResolveTextureSource;
begin
  if not FDeferredTextureSource then
    Exit;
  FDeferredTextureSource := False;
  var Checked := 0;
  for var Index := 0 to FSamplerCount - 1 do
  begin
    if not FStages[Index].Enabled then
      Continue;
    var UnitIndex := FStages[Index].UnitIndex;
    var Mask := 1 shl UnitIndex;
    if Checked and Mask <> 0 then
      Continue;
    Checked := Checked or Mask;
    var Texture: ^TGXTexture := @FTextures[UnitIndex];
    if Texture.TileHeight = 0 then
      Continue;
    var Last: ^TGXTextureLevel := @Texture.Levels[Texture.LastLevel];
    var TileRows := (Last.Height + Texture.TileHeight - 1) div Texture.TileHeight;
    var Base := Texture.Levels[0].Base;
    AccessRAM(Base, Last.Base - Base + Cardinal(Last.TilesPerRow * TileRows * Texture.TileBytes));
  end;
end;

{$ENDIF}

procedure TGXRaster.PrepareShaders;
begin
  FDeferWarmup := False;
  if FDevice <> nil then
    FDevice.PrepareDynamicMip;
end;

procedure TGXRaster.ResolveMemoryCopy;
begin
  {$IFDEF VULKAN_PRESENT}
  if (FPendingMemoryCopy <> nil) and (FPendingMemoryCopy^.Limit <> 0) then
    FDevice.ResolveMemoryCopy;
  {$ENDIF}
end;

function TGXVulkanBackend.BuildDisplayFrame(const Layout: TGameCubeScanout; Direct: Boolean): TGXScanoutFrame;
begin
  var ScanoutDevice: TGXDevice := nil;
  if FDeferWarmup then
    PrepareShaders;
  if Direct then
    ScanoutDevice := FDevice;
  {$IFDEF VULKAN_PRESENT}
  Result := BuildGXScanout(FRAM, Layout, ScanoutDevice, FPendingMemoryCopy, AccessRAM);
  {$ELSE}
  Result := BuildGXScanout(FRAM, Layout, ScanoutDevice);
  {$ENDIF}
end;

function TGXRaster.PendingCopyRanges(var Ranges: array of TGameCubeRAMRange): Integer;
begin
  if FDevice = nil then
    Exit(-1);
  Result := FDevice.PendingCopyRanges(Ranges);
end;

function TGXRaster.PendingCopyTouches(Address, Count: Cardinal): Boolean;
begin
  Result := (FDevice = nil) or FDevice.PendingCopyTouches(Address, Count);
end;

procedure TGXRaster.AccessRAM(Address, Count: Cardinal);
begin
  {$IFDEF VULKAN_PRESENT}
  if (FPendingMemoryCopy <> nil) and FPendingMemoryCopy^.Intersects(Address, Count) then
    FDevice.ResolveMemoryCopy(Address, Count);
  {$ENDIF}
end;

procedure TGXRaster.NoteRAMWrite(Address, Count: Cardinal);
begin
  {$IFDEF VULKAN_PRESENT}
  if FRAMVersions <> nil then
    FRAMVersions^.MarkRange(Address, Count);
  {$ENDIF}
end;

function TGXRaster.Statistics: TGXBackendStatistics;
begin
  Result.TextureDecodes := VulkanTextureDecodes;
  Result.PointDraws := VulkanPointDraws;
  Result.EFBTextureHits := VulkanEFBTextureHits;
  Result.GeometryDraws := VulkanGeometryDraws;
  Result.HardwareDraws := VulkanHardwareDraws;
  Result.IndexedDraws := VulkanIndexedDraws;
  Result.SpecializedTevDraws := VulkanSpecializedTevDraws;
  Result.RenderPasses := VulkanRenderPasses;
  Result.AttachmentDraws := VulkanAttachmentDraws;
  Result.AttachmentBlendDraws := VulkanAttachmentBlendDraws;
  Result.VertexDraws := VulkanVertexDraws;
  Result.XFDraws := VulkanXFDraws;
end;

function TGXRaster.VulkanTextureDecodes: UInt64;
begin
  Result := 0;
  if FDevice <> nil then
    Result := FDevice.DecodeCount;
end;

function TGXRaster.VulkanEFBTextureHits: UInt64;
begin
  Result := 0;
  if FDevice <> nil then
    Result := FDevice.ResidentEFBTextureHits;
end;

function TGXRaster.VulkanPointDraws: UInt64;
begin
  Result := 0;
  if FDevice <> nil then
    Result := FDevice.DrawCount;
end;

function TGXRaster.VulkanGeometryDraws: UInt64;
begin
  Result := 0;
  if FDevice <> nil then
    Result := FDevice.GeometryDrawCount;
end;

function TGXRaster.VulkanHardwareDraws: UInt64;
begin
  Result := 0;
  if FDevice <> nil then
    Result := FDevice.RasterDrawCount;
end;

function TGXRaster.VulkanSpecializedTevDraws: UInt64;
begin
  Result := 0;
  if FDevice <> nil then
    Result := FDevice.SpecializedTevDrawCount;
end;

function TGXRaster.VulkanIndexedDraws: UInt64;
begin
  Result := 0;
  if FDevice <> nil then
    Result := FDevice.IndexedDrawCount;
end;

function TGXRaster.VulkanRenderPasses: UInt64;
begin
  Result := 0;
  if FDevice <> nil then
    Result := FDevice.RenderPassCount;
end;

function TGXRaster.VulkanAttachmentDraws: UInt64;
begin
  Result := 0;
  if FDevice <> nil then
    Result := FDevice.AttachmentDrawCount;
end;

function TGXRaster.VulkanAttachmentBlendDraws: UInt64;
begin
  Result := 0;
  if FDevice <> nil then
    Result := FDevice.AttachmentBlendCount;
end;

function TGXRaster.VulkanVertexDraws: UInt64;
begin
  Result := 0;
  if FDevice <> nil then
    Result := FDevice.RasterSetupCount;
end;

function TGXRaster.VulkanXFDraws: UInt64;
begin
  Result := 0;
  if FDevice <> nil then
    Result := FDevice.FullXFDrawCount;
end;

procedure TGXRaster.InvalidateDeviceEFB;
begin
  if FDevice <> nil then
    FDevice.InvalidateTextureMemory;
  {$IFDEF VULKAN_PRESENT}
  if FDevice <> nil then
    FDevice.ResetDeviceCopies;
  {$ENDIF}
  FPreferDeviceEFB := False;
  FSoftwareEFBRead := False;
  FSmallBatchEFB := False;
  FillChar(FEFBTiles, SizeOf(FEFBTiles), 0);
  for var Y := 0 to EFBTilesHigh - 1 do
  begin
    FEFBTiles[0, Y] := (Cardinal(1) shl EFBTilesWide) - 1;
    FEFBTiles[1, Y] := (Cardinal(1) shl EFBTilesWide) - 1;
  end;
end;

function TGXRaster.EFBTileRect(Left, Top, Right, Bottom: Integer): TEFBTileRect;
begin
  Result.Left := Left div EFBTileWidth;
  Result.Right := Right div EFBTileWidth;
  Result.Top := Top div EFBTileHeight;
  Result.Bottom := Bottom div EFBTileHeight;
end;

function EFBTileColumns(Left, Right: Integer): Cardinal; inline;
begin
  Left := Max(0, Left);
  Right := Min(TGXRaster.EFBTilesWide - 1, Right);
  if Left > Right then
    Exit(0);
  Result := (High(Cardinal) shl Left) and (High(Cardinal) shr (31 - Right));
end;

function TGXRaster.PrepareEFBTransfer(const Tiles: TEFBTileRect; DirtyPlanes: Byte): TGXEFBTransfer;
begin
  Result.Color := @FColor[0];
  Result.Depth := @FDepth[0];
  Result.Regions := Pointer(FEFBRegions);
  Result.RegionCount := 0;
  var Columns := EFBTileColumns(Tiles.Left, Tiles.Right);
  for var Plane := 0 to 1 do
  begin
    var PlaneMask := Byte(5 shl Plane) and DirtyPlanes;
    if PlaneMask = 0 then
      Continue;
    var PlaneStart := Result.RegionCount;
    for var TileY := Tiles.Top to Tiles.Bottom do
    begin
      var Row := Cardinal(0);
      if PlaneMask and (1 shl Plane) <> 0 then
        Row := FEFBTiles[Plane, TileY];
      if PlaneMask and (4 shl Plane) <> 0 then
        Row := Row or FEFBTiles[Plane + EFBDevicePlaneShift, TileY];
      if Row and Columns = 0 then
        Continue;
      var TileX := Tiles.Left;
      while TileX <= Tiles.Right do
      begin
        if Row and (Cardinal(1) shl TileX) = 0 then
        begin
          Inc(TileX);
          Continue;
        end;
        var FirstTile := TileX;
        repeat
          Inc(TileX);
        until (TileX > Tiles.Right) or (Row and (Cardinal(1) shl TileX) = 0);
        var Size := (TileX - FirstTile) * EFBTileWidth * SizeOf(Cardinal);
        var FirstRow := TileY * EFBTileHeight;
        for var Y := FirstRow to FirstRow + EFBTileHeight - 1 do
        begin
          var Offset := ((Plane * GXMaxDrawHeight + Y) * GXMaxDrawWidth +
            FirstTile * EFBTileWidth) * SizeOf(Cardinal);
          var Last := Result.RegionCount - 1;
          if (Last >= PlaneStart) and (FEFBRegions[Last].Offset + FEFBRegions[Last].Size = Offset) then
            Inc(FEFBRegions[Last].Size, Size)
          else
          begin
            FEFBRegions[Result.RegionCount].Offset := Offset;
            FEFBRegions[Result.RegionCount].Size := Size;
            Inc(Result.RegionCount);
          end;
        end;
      end;
    end;
  end;
end;

function TGXRaster.HasEFBTiles(const Tiles: TEFBTileRect; PlaneMask: Byte): Boolean;
begin
  var Columns := EFBTileColumns(Tiles.Left, Tiles.Right);
  for var Plane := Low(FEFBTiles) to High(FEFBTiles) do
    if PlaneMask and (1 shl Plane) <> 0 then
      for var Y := Tiles.Top to Tiles.Bottom do
        if FEFBTiles[Plane, Y] and Columns <> 0 then
          Exit(True);
  Result := False;
end;

function TGXRaster.MostlyDeviceEFB(const Tiles: TEFBTileRect; Planes: Byte): Boolean;
begin
  if FDevice = nil then
    Exit(False);
  // A GPU copy or clear should not migrate a frame that was mostly rendered by the CPU.
  var Total := (Tiles.Right - Tiles.Left + 1) * (Tiles.Bottom - Tiles.Top + 1);
  var HostLimit := Total div 4;
  var Columns := EFBTileColumns(Tiles.Left, Tiles.Right);
  for var Y := Tiles.Top to Tiles.Bottom do
  begin
    var Device := Cardinal(0);
    if Planes and EFBColorPlane <> 0 then
      Device := FEFBTiles[EFBDevicePlaneShift, Y];
    if Planes and EFBDepthPlane <> 0 then
      Device := Device or FEFBTiles[EFBDevicePlaneShift + 1, Y];
    var Host := Columns and not Device;
    while Host <> 0 do
    begin
      Dec(HostLimit);
      if HostLimit < 0 then
        Exit(False);
      Host := Host and (Host - 1);
    end;
  end;
  Result := True;
end;

procedure TGXRaster.MarkEFBTiles(const Tiles: TEFBTileRect; ClearPlanes, SetPlanes: Byte);
begin
  if SetPlanes and ((EFBColorPlane or EFBDepthPlane) shl EFBDevicePlaneShift) <> 0 then
    FSoftwareEFBRead := False;
  var Columns := EFBTileColumns(Tiles.Left, Tiles.Right);
  for var Plane := Low(FEFBTiles) to High(FEFBTiles) do
  begin
    if SetPlanes and (1 shl Plane) <> 0 then
      for var Y := Tiles.Top to Tiles.Bottom do
        FEFBTiles[Plane, Y] := FEFBTiles[Plane, Y] or Columns
    else if ClearPlanes and (1 shl Plane) <> 0 then
      for var Y := Tiles.Top to Tiles.Bottom do
        FEFBTiles[Plane, Y] := FEFBTiles[Plane, Y] and not Columns;
  end;
end;

procedure TGXRaster.ResolveEFB(const Tiles: TEFBTileRect; Planes: Byte; SoftwareDraw: Boolean);
const
  DefaultReadbackMargin = 3;
  PackedReadbackMargin = 5;
begin
  if FDevice = nil then
    Exit;
  var ReadTiles := Tiles;
  if SoftwareDraw and (FSoftwareEFBRead or FSmallBatchEFB) then
  begin
    if not HasEFBTiles(Tiles, Planes shl EFBDevicePlaneShift) then
      Exit;
    // Adjacent software draws often reuse nearby tiles. After a small GPU
    // batch, read them together on the first overlapping software draw.
    var ReadbackMargin := DefaultReadbackMargin;
    if FDevice.UsesPackedEFBReadback then
      ReadbackMargin := PackedReadbackMargin;
    ReadTiles.Left := Max(Tiles.Left - ReadbackMargin, 0);
    ReadTiles.Top := Max(Tiles.Top - ReadbackMargin, 0);
    ReadTiles.Right := Min(Tiles.Right + ReadbackMargin, EFBTilesWide - 1);
    ReadTiles.Bottom := Min(Tiles.Bottom + ReadbackMargin, EFBTilesHigh - 1);
  end;
  var DevicePlanes := Planes shl EFBDevicePlaneShift;
  var Transfer := PrepareEFBTransfer(ReadTiles, DevicePlanes);
  if Transfer.RegionCount = 0 then
    Exit;
  FDevice.DownloadEFB(Transfer);
  MarkEFBTiles(ReadTiles, DevicePlanes, 0);
  if SoftwareDraw then
  begin
    FSoftwareEFBRead := True;
    FSmallBatchEFB := False;
  end;
end;

procedure TGXRaster.ChangeEFBOnCPU(const Tiles: TEFBTileRect; Planes: Byte);
begin
  if (FDevice = nil) or (Planes = 0) then
    Exit;
  ResolveEFB(Tiles, Planes);
  MarkEFBTiles(Tiles, 0, Planes);
end;

procedure TGXRaster.Reset(WarmShaders: Boolean);
begin
  FMeasurePixels := FDevice = nil;
  FillChar(FPixelMetrics, SizeOf(FPixelMetrics), 0);
  if FDevice <> nil then
    FDevice.DiscardPixelMetrics;
  FCollectTriangles := False;
  FBatchSmallDraws := False;
  FTriangleCount := 0;
  FillChar(FColor[0], Length(FColor) * SizeOf(Cardinal), 0);
  FillChar(FTLUT[0], Length(FTLUT), 0);
  FillChar(FDepth[0], Length(FDepth) * SizeOf(Cardinal), $FF);
  InvalidateDeviceEFB;
  FillChar(FKonst, SizeOf(FKonst), 0);
  FTrackBounds := False;
  FBoundingBox := Default(TGXBoundingBox);
  if FDevice <> nil then
  begin
    FDevice.DiscardBoundingBox;
    if WarmShaders and not FDeferWarmup then
      FDevice.PrepareDynamicMip;
  end;
end;

function TGXRaster.Pixel(X, Y: Integer; PixelFormat: Cardinal): Cardinal;
begin
  if (Cardinal(X) < EFBWidth) and (Cardinal(Y) < EFBHeight) then
    Result := UnpackEFBColor(FColor[Y * EFBWidth + X], PixelFormat)
  else
    Result := 0;
end;

function TGXRaster.DepthPixel(X, Y: Integer): Cardinal;
begin
  if (Cardinal(X) < EFBWidth) and (Cardinal(Y) < EFBHeight) then
    Result := FDepth[Y * EFBWidth + X] and DepthMask
  else
    Result := 0;
end;

procedure TGXRaster.Clear(X, Y, Width, Height: Integer; const BP: array of Cardinal);
begin
  var PixelFormat := BP[$43] and 7;
  var Mask := EFBColorMask(BP[$41], PixelFormat);
  var Color := ((BP[$4F] and $FF00) shl 16) or ((BP[$4F] and $FF) shl 16) or (BP[$50] and $FFFF);
  Color := PackEFBColor(Color, PixelFormat) and Mask;
  var Depth := BP[$51] and DepthMask;
  if PixelFormat = 2 then
  begin
    var Format := BP[$43] shr 3 and 7;
    Depth := DecodeZ16(EncodeZ16(Depth, Format), Format);
  end;
  var ClearDepth := BP[$40] and 16 <> 0;
  if (Mask = 0) and not ClearDepth then
    Exit;
  var Planes := Ord(Mask <> 0) * EFBColorPlane or Ord(ClearDepth) * EFBDepthPlane;
  var Tiles := EFBTileRect(X, Y, X + Width - 1, Y + Height - 1);
  if MostlyDeviceEFB(Tiles, EFBColorPlane shl Ord(Mask = 0)) then
  begin
    var Blit := Default(TGXEFBBlit);
    Blit.Mode := 1;
    Blit.X := X;
    Blit.Y := Y;
    Blit.Width := Width;
    Blit.Height := Height;
    Blit.ColorMask := Mask;
    Blit.Color := Color;
    Blit.ClearDepth := Ord(ClearDepth);
    Blit.Depth := Depth;
    var UploadPlanes := Planes;
    if ((X or Width) and (EFBTileWidth - 1) = 0) and ((Y or Height) and (EFBTileHeight - 1) = 0) then
    begin
      UploadPlanes := UploadPlanes and EFBColorPlane;
    end;
    var Transfer := PrepareEFBTransfer(Tiles, UploadPlanes);
    if FDevice.ClearEFB(Blit, Transfer) then
    begin
      MarkEFBTiles(Tiles, Planes, Planes shl EFBDevicePlaneShift);
      Exit;
    end;
  end;
  ChangeEFBOnCPU(Tiles, Planes);
  for var Row := Y to Y + Height - 1 do
  begin
    var Pos := Row * EFBWidth + X;
    for var Col := 0 to Width - 1 do
    begin
      FColor[Pos] := (FColor[Pos] and not Mask) or Color;
      if ClearDepth then
        FDepth[Pos] := Depth;
      Inc(Pos);
    end;
  end;
end;

function FilterCopyChannel(Above, Center, Below: Cardinal; UpperWeight, CenterWeight, LowerWeight: Integer): Integer; inline;
begin
  var Sum := Integer(Above and $FF) * UpperWeight + Integer(Center and $FF) * CenterWeight +
    Integer(Below and $FF) * LowerWeight;
  Result := Sum shr 6 and $1FF;
  if Result > 255 then
    Result := 255;
end;

function FilterCopyColor(Above, Center, Below: Cardinal; UpperWeight, CenterWeight, LowerWeight: Integer): Cardinal; inline;
begin
  Result := RGB(
    FilterCopyChannel(Above shr 16, Center shr 16, Below shr 16, UpperWeight, CenterWeight, LowerWeight),
    FilterCopyChannel(Above shr 8, Center shr 8, Below shr 8, UpperWeight, CenterWeight, LowerWeight),
    FilterCopyChannel(Above, Center, Below, UpperWeight, CenterWeight, LowerWeight));
end;

function CopyFilter(const BP: array of Cardinal; out Upper, Center, Lower: Integer): Boolean;
begin
  // With one sample per pixel, the seven filter taps address three EFB rows.
  var Lo := BP[$53];
  var Hi := BP[$54];
  Upper := Integer(Lo and 63) + Integer(Lo shr 6 and 63);
  Center := Integer(Lo shr 12 and 63) + Integer(Lo shr 18 and 63) + Integer(Hi and 63);
  Lower := Integer(Hi shr 6 and 63) + Integer(Hi shr 12 and 63);
  Result := (Upper <> 0) or (Center <> 64) or (Lower <> 0);
end;

function InterpolateCopyColor(A, B, Fraction: Cardinal): Cardinal; inline;
begin
  var Rest := GXCopyRowUnit - Fraction;
  var R := ((A shr 16 and $FF) * Rest + (B shr 16 and $FF) * Fraction) shr GXCopyRowFractionBits;
  var G := ((A shr 8 and $FF) * Rest + (B shr 8 and $FF) * Fraction) shr GXCopyRowFractionBits;
  var Bc := ((A and $FF) * Rest + (B and $FF) * Fraction) shr GXCopyRowFractionBits;
  Result := (R shl 16) or (G shl 8) or Bc;
end;

procedure TGXRaster.CopyDisplay(X, Y, Width, Height: Integer; Destination, Stride, Flags: Cardinal; const BP: array of Cardinal);
var
  UpperWeight, CenterWeight, LowerWeight: Integer;
  Top, Bottom: Integer;
  PixelFormat: Cardinal;
  Linear, Filter: Boolean;

  function ReadRow(Column, Position: Integer): Cardinal;
  begin
    if not Linear then
      Exit(UnpackEFBColor(FColor[EnsureRange(Position, Top, Bottom) * EFBWidth + Column], PixelFormat));
    var Clamped := EnsureRange(Position, Top * GXCopyRowUnit, Bottom * GXCopyRowUnit);
    var Row := Clamped shr GXCopyRowFractionBits;
    var Offset := Row * EFBWidth + Column;
    var A := UnpackEFBColor(FColor[Offset], PixelFormat);
    var Fraction := Clamped and (GXCopyRowUnit - 1);
    if Fraction = 0 then
      Exit(A);
    var B := UnpackEFBColor(FColor[Offset + EFBWidth], PixelFormat);
    Result := InterpolateCopyColor(A, B, Fraction);
  end;

  function SampleColor(Column, Position, Step: Integer): Cardinal;
  begin
    Result := ReadRow(Column, Position);
    if Filter then
      Result := FilterCopyColor(ReadRow(Column, Position - Step), Result, ReadRow(Column, Position + Step),
        UpperWeight, CenterWeight, LowerWeight);
  end;

begin
  var Scale: Single := 1;
  var ScaleRegister := BP[$4E] and $1FF;
  if ScaleRegister <> 0 then
    if Flags and $400 <> 0 then
      Scale := 256 / ScaleRegister
    else
      Scale := ScaleRegister / 256;
  var Rows := Min(1024, Trunc(1 + (Height - 1) * Scale));
  var Pairs := (Width + 1) div 2;
  if UInt64(Destination) + UInt64(Rows - 1) * Stride + Cardinal(Pairs * 4) > UInt64(FRAM.Size) then
    raise EGameCubeGX.Create('GameCube XFB copy exceeds MEM1');

  FPreferDeviceEFB := False;
  Filter := CopyFilter(BP, UpperWeight, CenterWeight, LowerWeight);
  PixelFormat := BP[$43] and 7;
  Top := 0;
  Bottom := EFBHeight - 1;
  if Flags and 1 <> 0 then
    Top := Y;
  if Flags and 2 <> 0 then
    Bottom := Y + Height - 1;

  Linear := Scale > 1;
  var Step := 1;
  if Linear then
    Step := GXCopyRowUnit;
  var SourceRows: array[0..1023] of Integer;
  for var Row := 0 to Rows - 1 do
    if Linear then
      // Map destination pixel centers back to EFB texel centers before sampling the filter taps.
      SourceRows[Row] := Y * Step + Trunc((Row + 0.5) * Step / Scale) - Step div 2
    else
      SourceRows[Row] := Y + Min(Height - 1, Trunc((Row + 0.5) / Scale));
  var FilterReach := Ord(Filter) + Ord(Linear);
  var Tiles := EFBTileRect(X, Max(Top, Y - FilterReach), X + Width - 1, Min(Bottom, Y + Height - 1 + FilterReach));
  if (Rows * Pairs >= 8192) and MostlyDeviceEFB(Tiles, EFBColorPlane) then
  begin
    var Blit := Default(TGXEFBBlit);
    Blit.X := X;
    Blit.Width := Width;
    Blit.Height := Rows;
    Blit.PixelFormat := PixelFormat;
    Blit.ClampTop := Top;
    Blit.ClampBottom := Bottom;
    Blit.UpperWeight := UpperWeight;
    Blit.CenterWeight := CenterWeight;
    Blit.LowerWeight := LowerWeight;
    Blit.Filter := Ord(Filter);
    Blit.LinearRows := Ord(Linear);
    var Transfer := PrepareEFBTransfer(Tiles, EFBColorPlane);
    if FDevice.CopyDisplay(Blit, Transfer, SourceRows, FRAM, Destination, Stride) then
    begin
      MarkEFBTiles(Tiles, EFBColorPlane, 0);
      Exit;
    end;
  end;
  var RAMBytes := Cardinal(Rows - 1) * Stride + Cardinal(Pairs * 4);
  AccessRAM(Destination, RAMBytes);
  NoteRAMWrite(Destination, RAMBytes);
  ResolveEFB(Tiles, EFBColorPlane);
  for var Row := 0 to Rows - 1 do
  begin
    var SourceY := SourceRows[Row];
    var Target := Destination + Cardinal(Row) * Stride;
    for var Pair := 0 to Pairs - 1 do
    begin
      var EvenPixel := Pair * 2;
      var OddPixel := Min(Width - 1, EvenPixel + 1);
      var A := SampleColor(X + EvenPixel, SourceY, Step);
      var B := SampleColor(X + OddPixel, SourceY, Step);
      var Red := Integer((A shr 16 and $FF) + (B shr 16 and $FF));
      var Green := Integer((A shr 8 and $FF) + (B shr 8 and $FF));
      var Blue := Integer((A and $FF) + (B and $FF));
      FRAM.Data[Target] := Byte(Luma(A));
      FRAM.Data[Target + 1] := Byte((128 * 512 + 256 - 38 * Red - 74 * Green + 112 * Blue) shr 9);
      FRAM.Data[Target + 2] := Byte(Luma(B));
      FRAM.Data[Target + 3] := Byte((128 * 512 + 256 + 112 * Red - 94 * Green - 18 * Blue) shr 9);
      Inc(Target, 4);
    end;
  end;
end;

// Half-size Z8 copies use only the high byte. Sum adjacent samples
// before averaging each tap, preserving the per-tap integer truncation.
function DepthPair(Row: PCardinal; X: Integer): Integer; inline;
begin
  var Data := PCardinal(PByte(Row) + X * SizeOf(Cardinal));
  Result := Integer((Data^ shr 16) and $FF) +
    Integer((PCardinal(PByte(Data) + SizeOf(Cardinal))^ shr 16) and $FF);
end;

function GXTextureCopyLayout(Format: Integer; out BlockW, BlockH, BlockSize: Integer): Boolean;
begin
  case Format of
    0:
      begin
        BlockW := 8;
        BlockH := 8;
        BlockSize := 32;
      end;
    1, 2, 7, 8, 9, 10:
      begin
        BlockW := 8;
        BlockH := 4;
        BlockSize := 32;
      end;
    3, 4, 5, 11, 12:
      begin
        BlockW := 4;
        BlockH := 4;
        BlockSize := 32;
      end;
    6:
      begin
        BlockW := 4;
        BlockH := 4;
        BlockSize := 64;
      end;
  else
    Exit(False);
  end;
  Result := True;
end;

procedure TGXRaster.CopyTexture(X, Y, Width, Height: Integer; Destination, Stride, Flags: Cardinal; const BP: array of Cardinal);
var
  Step, Top, Bottom: Integer;
  UpperWeight, CenterWeight, LowerWeight: Integer;

  function DepthRow(SampleX, SampleY: Integer): Cardinal;
  begin
    var NextY := EnsureRange(SampleY + 1, Top, Bottom);
    SampleY := EnsureRange(SampleY, Top, Bottom);
    var A := DepthPixel(SampleX, SampleY);
    if Step = 1 then
      Exit(A);
    var NextX := Min(SampleX + 1, EFBWidth - 1);
    var B := DepthPixel(NextX, SampleY);
    var C := DepthPixel(SampleX, NextY);
    var D := DepthPixel(NextX, NextY);
    // Two spare bits per sum prevent carries between the outer channels.
    // Mask after division to discard each channel's fractional bits.
    const Outer = $FF00FF;
    const Middle = $00FF00;
    var RB := (A and Outer) + (B and Outer) + (C and Outer) + (D and Outer);
    var G := (A and Middle) + (B and Middle) + (C and Middle) + (D and Middle);
    Result := ((RB shr 2) and Outer) or ((G shr 2) and Middle);
  end;

begin
  var Format := Integer(Flags shr 4 and 7) or Integer(Flags and 8);
  var PixelFormat := BP[$43] and 7;
  var CopyDepth := PixelFormat = 3;
  var Filter := CopyDepth and CopyFilter(BP, UpperWeight, CenterWeight, LowerWeight);
  Step := 1 + Ord(Flags and $200 <> 0);
  Top := 0;
  Bottom := EFBHeight - 1;
  if Flags and 1 <> 0 then
    Top := Y;
  if Flags and 2 <> 0 then
    Bottom := Y + Height - 1;
  var BlockW, BlockH, BlockSize: Integer;
  if not GXTextureCopyLayout(Format, BlockW, BlockH, BlockSize) then
    raise EGameCubeGX.CreateFmt('Unsupported GameCube EFB texture copy format %d', [Format]);
  var TilesX := (Width + BlockW * Step - 1) div (BlockW * Step);
  var TilesY := (Height + BlockH * Step - 1) div (BlockH * Step);
  if UInt64(Destination) + UInt64(TilesY - 1) * Stride + Cardinal(TilesX * BlockSize) > UInt64(FRAM.Size) then
    raise EGameCubeGX.Create('GameCube EFB texture copy exceeds MEM1');
  // Include padded texels and, for the depth path, each extra filter tap.
  var SampleRight := X + (TilesX * BlockW - 1) * Step;
  var SampleTop := Y;
  var SampleBottom := Y + (TilesY * BlockH - 1) * Step;
  if CopyDepth then
  begin
    Inc(SampleRight, Step - 1);
    SampleTop := EnsureRange(Y - Ord(Filter), Top, Bottom);
    SampleBottom := EnsureRange(SampleBottom + Step - 1 + Ord(Filter), Top, Bottom);
  end;
  var Tiles := EFBTileRect(X, SampleTop, Min(SampleRight, EFBWidth - 1), Min(SampleBottom, EFBHeight - 1));
  var SourcePlane := EFBColorPlane shl Ord(CopyDepth);
  // Z16 at native resolution uses the upper two depth bytes. Keep padded
  // columns outside the EFB and downsampled formats on the CPU.
  var DeviceFormat := not CopyDepth or ((SampleRight < EFBWidth) and (Format = 11) and (Step = 1));
  if DeviceFormat and (TilesX * TilesY * BlockW * BlockH >= 4096) and MostlyDeviceEFB(Tiles, SourcePlane) then
  begin
    var Blit := Default(TGXEFBBlit);
    Blit.Mode := 2;
    Blit.X := X;
    Blit.Y := Y;
    Blit.Width := TilesX * BlockSize div SizeOf(Cardinal);
    Blit.Height := TilesY;
    Blit.PixelFormat := PixelFormat;
    Blit.TextureFormat := Format;
    Blit.TextureStep := Step;
    if CopyDepth then
    begin
      Blit.ClampTop := Top;
      Blit.ClampBottom := Bottom;
      Blit.Filter := Ord(Filter);
      Blit.UpperWeight := UpperWeight;
      Blit.CenterWeight := CenterWeight;
      Blit.LowerWeight := LowerWeight;
    end
    else
      Blit.TextureLuma := Ord(Flags and $8000 <> 0);
    Blit.BlockWidth := BlockW;
    Blit.BlockHeight := BlockH;
    Blit.BlockWords := BlockSize div SizeOf(Cardinal);
    var Transfer := PrepareEFBTransfer(Tiles, SourcePlane);
    if FDevice.CopyTexture(Blit, Transfer, FRAM, Destination, Stride) then
    begin
      MarkEFBTiles(Tiles, SourcePlane, 0);
      Exit;
    end;
  end;
  var RAMBytes := Cardinal(TilesY - 1) * Stride + Cardinal(TilesX * BlockSize);
  AccessRAM(Destination, RAMBytes);
  NoteRAMWrite(Destination, RAMBytes);
  ResolveEFB(Tiles, SourcePlane);
  // SampleRight already includes the second column of the last pair.
  // Padded blocks extending beyond the EFB use the generic edge rules below.
  if CopyDepth and (Format in [1, 8]) and (Step = 2) and (SampleRight < EFBWidth) then
  begin
    for var TileY := 0 to TilesY - 1 do
      for var LocalY := 0 to 3 do
      begin
        var SampleY := Y + (TileY * 4 + LocalY) * 2;
        var Above := @FDepth[EnsureRange(SampleY - 1, Top, Bottom) * EFBWidth + X];
        var First := @FDepth[EnsureRange(SampleY, Top, Bottom) * EFBWidth + X];
        var Second := @FDepth[EnsureRange(SampleY + 1, Top, Bottom) * EFBWidth + X];
        var Below := @FDepth[EnsureRange(SampleY + 2, Top, Bottom) * EFBWidth + X];
        var Output: PByte := @FRAM.Data[Destination + Cardinal(TileY) * Stride + Cardinal(LocalY) * 8];
        for var TileX := 0 to TilesX - 1 do
        begin
          for var LocalX := 0 to 7 do
          begin
            var SampleX := (TileX * 8 + LocalX) * 2;
            var A := DepthPair(First, SampleX);
            var B := DepthPair(Second, SampleX);
            var Z := (A + B) shr 2;
            if Filter then
              Z := FilterCopyChannel((DepthPair(Above, SampleX) + A) shr 2, Z,
                (B + DepthPair(Below, SampleX)) shr 2, UpperWeight, CenterWeight, LowerWeight);
            Output[LocalX] := Byte(Z);
          end;
          Inc(Output, 32);
        end;
      end;
    Exit;
  end;
  for var TileY := 0 to TilesY - 1 do
    for var TileX := 0 to TilesX - 1 do
    begin
      var Base := Destination + Cardinal(TileY) * Stride + Cardinal(TileX * BlockSize);
      for var LocalY := 0 to BlockH - 1 do
        for var LocalX := 0 to BlockW - 1 do
        begin
          var SampleX := X + (TileX * BlockW + LocalX) * Step;
          var SampleY := Y + (TileY * BlockH + LocalY) * Step;
          var Color: Cardinal;
          if CopyDepth then
          begin
            Color := $FF000000 or DepthRow(SampleX, SampleY);
            if Filter then
              Color := FilterCopyColor(DepthRow(SampleX, SampleY - 1), Color, DepthRow(SampleX, SampleY + 1),
                UpperWeight, CenterWeight, LowerWeight);
          end
          else
            Color := Pixel(SampleX, SampleY, PixelFormat);
          var P := Cardinal(LocalY * BlockW + LocalX);
          var R := Byte(Color shr 16);
          var G := Byte(Color shr 8);
          var B := Byte(Color);
          var A := Byte(Color shr 24);
          var Intensity := R;
          if not CopyDepth and (Flags and $8000 <> 0) then
            Intensity := Byte(Luma(Color));
          case Format of
            0:
              if P and 1 = 0 then
                FRAM.Data[Base + P div 2] := Intensity and $F0
              else
                FRAM.Data[Base + P div 2] := FRAM.Data[Base + P div 2] or (Intensity shr 4);
            1:
              FRAM.Data[Base + P] := Intensity;
            2:
              FRAM.Data[Base + P] := (A and $F0) or (Intensity shr 4);
            7:
              FRAM.Data[Base + P] := A;
            8:
              FRAM.Data[Base + P] := R;
            9:
              FRAM.Data[Base + P] := G;
            10:
              FRAM.Data[Base + P] := B;
            3, 4, 5, 11, 12:
              begin
                var Texel: Word;
                case Format of
                  3:
                    Texel := (Word(A) shl 8) or Intensity;
                  4:
                    Texel := Pack565(Color);
                  5:
                    Texel := Pack5A3(Color);
                  11:
                    Texel := (Word(G) shl 8) or R;
                else
                  Texel := (Word(B) shl 8) or G;
                end;
                FRAM.Data[Base + 2 * P] := Byte(Texel shr 8);
                FRAM.Data[Base + 2 * P + 1] := Byte(Texel);
              end;
            6:
              begin
                FRAM.Data[Base + 2 * P] := A;
                FRAM.Data[Base + 2 * P + 1] := R;
                FRAM.Data[Base + 32 + 2 * P] := G;
                FRAM.Data[Base + 33 + 2 * P] := B;
              end;
          end;
        end;
    end;
end;

procedure TGXRaster.WriteBoundingBox(Pair: Integer; Value: Cardinal);
begin
  if FDevice <> nil then
    FDevice.MergeBoundingBox(FBoundingBox);
  FBoundingBox[Pair * 2] := Word(Value and $3FF);
  FBoundingBox[Pair * 2 + 1] := Word(Value shr 10 and $3FF);
  FTrackBounds := True;
end;

function TGXRaster.ReadBoundingBox(Index: Integer): Word;
begin
  if FDevice <> nil then
    FDevice.MergeBoundingBox(FBoundingBox);
  FTrackBounds := False;
  Result := FBoundingBox[Index];
end;

procedure TGXRaster.SetTextureMemoryScope(Active: Boolean);
begin
  if FDevice <> nil then
    FDevice.SetTextureMemoryScope(Active);
end;

function TGXRaster.ReadPixelMetric(Metric: TGXPixelMetric): Cardinal;
begin
  FMeasurePixels := True;
  if FDevice <> nil then
    FDevice.CollectPixelMetrics(FPixelMetrics);
  // Dolphin's software and Vulkan backends do not accumulate EFB copy clocks.
  // Keep the counter slot when loading older snapshots.
  if Metric = TGXPixelMetric.CopyClocks then
    Exit(0);
  Result := Cardinal(FPixelMetrics[Metric] shr 2);
end;

procedure TGXRaster.ClearPixelMetrics;
begin
  FMeasurePixels := True;
  if FDevice <> nil then
    FDevice.DiscardPixelMetrics;
  FillChar(FPixelMetrics, SizeOf(FPixelMetrics), 0);
end;

procedure TGXRaster.CopyBuffer(const BP: array of Cardinal);
begin
  var X := Integer(BP[$49] and $3FF);
  var Y := Integer(BP[$49] shr 10 and $3FF);
  var Width := Min(EFBWidth - X, Integer(BP[$4A] and $3FF) + 1);
  var Height := Min(EFBHeight - Y, Integer(BP[$4A] shr 10 and $3FF) + 1);
  if (Width <= 0) or (Height <= 0) then
    Exit;
  var Stride := (BP[$4D] and $3FF) shl 5;
  var Destination := (BP[$4B] and $1FFFFF) shl 5;
  var Flags := BP[$52];
  if Flags and $4000 <> 0 then
    FTrackBounds := False;
  if Stride <> 0 then
  begin
    if FDevice <> nil then
      FDevice.InvalidateTextureMemory;
    if Flags and $4000 <> 0 then
      CopyDisplay(X, Y, Width, Height, Destination, Stride, Flags, BP)
    else
      CopyTexture(X, Y, Width, Height, Destination, Stride, Flags, BP);
  end;
  if Flags and $800 <> 0 then
    Clear(X, Y, Width, Height, BP);
end;

function Expand5(Value: Cardinal): Cardinal; inline;
begin
  Result := (Value shl 3) or (Value shr 2);
end;

function Decode565(Value: Word): Cardinal; inline;
begin
  Result := RGB(Expand5(Value shr 11), ((Value shr 5 and 63) shl 2) or (Value shr 9 and 3),
    Expand5(Value and 31));
end;

function Decode5A3(Value: Word): Cardinal; inline;
begin
  if Value and $8000 <> 0 then
    Exit(RGB(Expand5(Value shr 10 and 31), Expand5(Value shr 5 and 31), Expand5(Value and 31)));
  var Alpha := Cardinal(Value shr 12 and 7) * 255 div 7;
  Result := Alpha shl 24 or (Cardinal(Value shr 8 and 15) * 17) shl 16 or
    (Cardinal(Value shr 4 and 15) * 17) shl 8 or Cardinal(Value and 15) * 17;
end;

function WrapPixel(Texel, Size, Mode: Integer): Integer;
begin
  if Cardinal(Texel) < Cardinal(Size) then
    Exit(Texel);
  if Mode = 0 then
    Result := EnsureRange(Texel, 0, Size - 1)
  else
  begin
    var Wrap := Size shl Ord(Mode = 2);
    if Wrap and (Wrap - 1) = 0 then
      Result := Texel and (Wrap - 1)
    else
    begin
      Result := Texel mod Wrap;
      if Result < 0 then
        Inc(Result, Wrap);
    end;
    if Result >= Size then
      Result := Wrap - 1 - Result;
  end;
end;

function TGXRaster.CMPRPalette(Address: Cardinal): PGXCMPRPalette;
begin
  // CMPR sub-blocks are eight-byte aligned. Keep the four endpoint bytes as the cache key.
  var Endpoints := PCardinal(@FRAM.Data[Address])^;
  var Entry: PGXCMPRPalette := @FCMPRPalettes[(Endpoints xor (Endpoints shr 8) xor (Endpoints shr 24)) and $FF];
  // The key contains both current endpoint values, so RAM writes need no cache invalidation.
  if not Entry.Valid or (Entry.Endpoints <> Endpoints) then
  begin
    var ColorA := Word((Endpoints and $FF) shl 8 or (Endpoints shr 8 and $FF));
    var ColorB := Word(Endpoints shr 8 and $FF00 or Endpoints shr 24);
    var C0 := Decode565(ColorA);
    var C1 := Decode565(ColorB);
    Entry.Endpoints := Endpoints;
    Entry.Colors[0] := C0;
    Entry.Colors[1] := C1;
    if ColorA <= ColorB then
    begin
      // Transparent texels still contribute their RGB to filtering and TEV.
      var Middle := ((C0 and $FEFEFE) shr 1) + ((C1 and $FEFEFE) shr 1) +
        (C0 and C1 and $010101);
      Entry.Colors[2] := $FF000000 or Middle;
      Entry.Colors[3] := Middle;
    end
    else
    begin
      Entry.Colors[2] := $FF000000;
      Entry.Colors[3] := $FF000000;
      for var Channel := 0 to 2 do
      begin
        var Shift := Channel * 8;
        var A := (C0 shr Shift) and $FF;
        var B := (C1 shr Shift) and $FF;
        Entry.Colors[2] := Entry.Colors[2] or (((5 * A + 3 * B) shr 3) shl Shift);
        Entry.Colors[3] := Entry.Colors[3] or (((3 * A + 5 * B) shr 3) shl Shift);
      end;
    end;
    Entry.Valid := True;
  end;
  Result := Entry;
end;

function TGXRaster.CMPRBlock(Address: Cardinal): PGXCMPRBlock;
begin
  // A block key includes the endpoints and selectors, so MEM1 writes and snapshot restores
  // are visible without invalidating the cache. Mix in the upper address bits for mip chains.
  var Encoded := PUInt64(@FRAM.Data[Address])^;
  var Entry: PGXCMPRBlock := @FCMPRBlocks[((Address shr 3) xor (Address shr 12)) and High(FCMPRBlocks)];
  if not Entry.Valid or (Entry.Encoded <> Encoded) then
  begin
    var Palette := CMPRPalette(Address);
    var Rows := Cardinal(Encoded shr 32);
    for var Y := 0 to 3 do
    begin
      var Selectors := Rows shr (Y * 8);
      var Offset := Y * 4;
      Entry.Texels[Offset] := Palette.Colors[Selectors shr 6 and 3];
      Entry.Texels[Offset + 1] := Palette.Colors[Selectors shr 4 and 3];
      Entry.Texels[Offset + 2] := Palette.Colors[Selectors shr 2 and 3];
      Entry.Texels[Offset + 3] := Palette.Colors[Selectors and 3];
    end;
    Entry.Encoded := Encoded;
    Entry.Valid := True;
  end;
  Result := Entry;
end;

{$POINTERMATH ON}
function TGXRaster.ReadTileTexel(Data: PByte; P: Integer; const Texture: TGXTexture): Cardinal;
begin
  Result := $FFFFFFFF;
  var Format := Texture.Format;
  var Intensity, Alpha, Index: Cardinal;
  Alpha := 255;
  Index := 0;
  case Format of
    0, 8:
      begin
        var V := Data[P shr 1];
        Index := (V shr ((1 - (P and 1)) * 4)) and 15;
        Intensity := Index * 17;
      end;
    1, 9:
      begin
        Index := Data[P];
        Intensity := Index;
      end;
    2:
      begin
        var V := Data[P];
        Alpha := (V shr 4) * 17;
        Intensity := (V and 15) * 17;
      end;
    3:
      begin
        Alpha := Data[P * 2];
        Intensity := Data[P * 2 + 1];
      end;
    4:
      Exit(Decode565(Word(Data[P * 2]) shl 8 or Data[P * 2 + 1]));
    5:
      Exit(Decode5A3(Word(Data[P * 2]) shl 8 or Data[P * 2 + 1]));
    6:
      Exit(Cardinal(Data[P * 2]) shl 24 or
        Cardinal(Data[P * 2 + 1]) shl 16 or
        Cardinal(Data[32 + P * 2]) shl 8 or Data[33 + P * 2]);
    10:
      begin
        Index := (Word(Data[P * 2]) shl 8 or Data[P * 2 + 1]) and $3FFF;
        Intensity := 0;
      end;
  else
    Exit;
  end;
  if Format in [8, 9, 10] then
  begin
    var Palette := Texture.Palette;
    var PaletteAddress := (Palette and $3FF) shl 9;
    Inc(PaletteAddress, Index * 2);
    if PaletteAddress > Cardinal(Length(FTLUT) - 2) then
      Exit;
    var Entry := Word(FTLUT[PaletteAddress]) shl 8 or FTLUT[PaletteAddress + 1];
    case Palette shr 10 and 3 of
      0:
        begin
          Alpha := Entry shr 8;
          Intensity := Entry and $FF;
        end;
      1:
        Exit(Decode565(Entry));
      2:
        Exit(Decode5A3(Entry));
    end;
  end
  else if Format in [0, 1] then
    Alpha := Intensity;
  Result := Alpha shl 24 or Intensity * $010101;
end;
{$POINTERMATH OFF}

function TGXRaster.ReadTexel(X, Y: Integer; const Texture: TGXTexture; const Level: TGXTextureLevel): Cardinal;
begin
  {$POINTERMATH ON}
  if Level.Decoded <> nil then
    Exit(Level.Decoded[Y * (Level.TilesPerRow shl Texture.TileShiftX) + X]);
  {$POINTERMATH OFF}
  Result := $FFFFFFFF;
  var Base := Level.Base + Cardinal(((Y shr Texture.TileShiftY) * Level.TilesPerRow +
    (X shr Texture.TileShiftX)) shl Texture.TileByteShift);
  if NativeInt(Base) > FRAM.Size - Texture.TileBytes then
    Exit;
  if Texture.Format = 14 then
  begin
    var BX := X and 7;
    var BY := Y and 7;
    Inc(Base, Cardinal(((BX shr 2) + (BY shr 2) * 2) * 8));
    Exit(CMPRBlock(Base).Texels[(BY and 3) * 4 + (BX and 3)]);
  end
  else
  begin
    var W := Texture.TileWidth;
    var H := Texture.TileHeight;
    Result := ReadTileTexel(@FRAM.Data[Base], (Y and (H - 1)) * W + (X and (W - 1)), Texture);
  end;
end;

function LerpTexels(A, B: Cardinal; Weight: Integer): Cardinal; inline;
const
  Channels = $00FF00FF;
begin
  var Left := Cardinal(128 - Weight);
  var Right := Cardinal(Weight);
  var RB := ((A and Channels) * Left + (B and Channels) * Right) shr 7 and Channels;
  var AG := ((A shr 8 and Channels) * Left + (B shr 8 and Channels) * Right) shr 7 and Channels;
  Result := RB or (AG shl 8);
end;

function TGXRaster.SampleCMPRRow(Block0, Block1: Cardinal; X0, X1, Y, Weight: Integer): Cardinal;
begin
  var Row := (Y and 3) * 4;
  var Block := CMPRBlock(Block0);
  Result := Block.Texels[Row + (X0 and 3)];
  if X0 = X1 then
    Exit;
  if Block0 <> Block1 then
    Block := CMPRBlock(Block1);
  Result := LerpTexels(Result, Block.Texels[Row + (X1 and 3)], Weight);
end;

procedure WrapTaps(Texel, Size, Mode: Integer; out First, Second: Integer); inline;
begin
  if Cardinal(Texel) < Cardinal(Size - 1) then
  begin
    First := Texel;
    Second := Texel + 1;
  end
  else if Mode = 0 then
  begin
    First := (Size - 1) * Ord(Texel >= 0);
    Second := First;
  end
  else
  begin
    First := WrapPixel(Texel, Size, Mode);
    Second := WrapPixel(Texel + 1, Size, Mode);
  end;
end;

function ShiftTexel(Value, Bits: Integer): Integer; inline;
begin
  // Delphi shr zero-fills. Translate the signed range before shifting and undo the bias.
  Result := Integer((Cardinal(Value) xor $80000000) shr Bits) - ($40000000 shr (Bits - 1));
end;

function FixedTexel(Value: Double): Integer; inline;
begin
  var Truncated := Integer(Trunc(Value));
  Result := Truncated - Ord(Value < Truncated);
end;

function TGXRaster.SampleLevel(S, T: Integer; Linear: Boolean; const Texture: TGXTexture; const Level: TGXTextureLevel): Cardinal;
begin
  if not Linear then
    Exit(ReadTexel(WrapPixel(ShiftTexel(S, 7), Level.Width, Texture.WrapS),
        WrapPixel(ShiftTexel(T, 7), Level.Height, Texture.WrapT), Texture, Level));
  var FixedS := S - 64;
  var FixedT := T - 64;
  var S0 := ShiftTexel(FixedS, 7);
  var T0 := ShiftTexel(FixedT, 7);
  var X0, X1, Y0, Y1: Integer;
  WrapTaps(S0, Level.Width, Texture.WrapS, X0, X1);
  WrapTaps(T0, Level.Height, Texture.WrapT, Y0, Y1);
  var WeightS := FixedS and 127;
  var WeightT := FixedT and 127;
  var Top, Bottom: Cardinal;
  {$POINTERMATH ON}
  if Level.Decoded <> nil then
  begin
    var Stride := Level.TilesPerRow shl Texture.TileShiftX;
    var Row := Level.Decoded + Y0 * Stride;
    Top := LerpTexels(Row[X0], Row[X1], WeightS);
    if Y0 = Y1 then
      Exit(Top);
    Row := Level.Decoded + Y1 * Stride;
    Bottom := LerpTexels(Row[X0], Row[X1], WeightS);
  end
  {$POINTERMATH OFF}
  else if (Texture.Format = 14) and (((X0 xor X1) or (Y0 xor Y1)) shr 2 = 0) then
  begin
    // Inside one CMPR sub-block, all four taps share the same decoded block.
    var Base := Level.Base + Cardinal(((Y0 shr 3) * Level.TilesPerRow + (X0 shr 3)) shl 5);
    if NativeInt(Base) > FRAM.Size - 32 then
      Exit($FFFFFFFF);
    Inc(Base, Cardinal(((X0 and 4) + (Y0 and 4) * 2) shl 1));
    var Block := CMPRBlock(Base);
    var Col0 := X0 and 3;
    var Col1 := X1 and 3;
    var Row := (Y0 and 3) * 4;
    Top := LerpTexels(Block.Texels[Row + Col0], Block.Texels[Row + Col1], WeightS);
    if Y0 = Y1 then
      Exit(Top);
    Row := (Y1 and 3) * 4;
    Bottom := LerpTexels(Block.Texels[Row + Col0], Block.Texels[Row + Col1], WeightS);
  end
  else if (Texture.Format = 14) and Level.SourceInRange then
  begin
    // At a CMPR boundary the two rows can still share sub-blocks horizontally.
    var BlockX0 := Cardinal((X0 shr 3) shl 5 or ((X0 and 4) shl 1));
    var BlockX1 := Cardinal((X1 shr 3) shl 5 or ((X1 and 4) shl 1));
    var Row := Level.Base + Cardinal((((Y0 shr 3) * Level.TilesPerRow) shl 5) or ((Y0 and 4) shl 2));
    Top := SampleCMPRRow(Row + BlockX0, Row + BlockX1, X0, X1, Y0, WeightS);
    if Y0 = Y1 then
      Exit(Top);
    Row := Level.Base + Cardinal((((Y1 shr 3) * Level.TilesPerRow) shl 5) or ((Y1 and 4) shl 2));
    Bottom := SampleCMPRRow(Row + BlockX0, Row + BlockX1, X0, X1, Y1, WeightS);
  end
  else if (Texture.Format <> 14) and (((X0 xor X1) shr Texture.TileShiftX) or
    ((Y0 xor Y1) shr Texture.TileShiftY) = 0) then
  begin
    // Uncompressed bilinear taps often share the same source tile.
    var Base := Level.Base + Cardinal(((Y0 shr Texture.TileShiftY) * Level.TilesPerRow +
      (X0 shr Texture.TileShiftX)) shl Texture.TileByteShift);
    if NativeInt(Base) > FRAM.Size - Texture.TileBytes then
      Exit($FFFFFFFF);
    var Tile := @FRAM.Data[Base];
    var Col0 := X0 and (Texture.TileWidth - 1);
    var Col1 := X1 and (Texture.TileWidth - 1);
    var YMask := Texture.TileHeight - 1;
    var Row := (Y0 and YMask) shl Texture.TileShiftX;
    Top := ReadTileTexel(Tile, Row + Col0, Texture);
    if X0 <> X1 then
      Top := LerpTexels(Top, ReadTileTexel(Tile, Row + Col1, Texture), WeightS);
    if Y0 = Y1 then
      Exit(Top);
    Row := (Y1 and YMask) shl Texture.TileShiftX;
    Bottom := ReadTileTexel(Tile, Row + Col0, Texture);
    if X0 <> X1 then
      Bottom := LerpTexels(Bottom, ReadTileTexel(Tile, Row + Col1, Texture), WeightS);
  end
  else
  begin
    Top := ReadTexel(X0, Y0, Texture, Level);
    if X0 <> X1 then
      Top := LerpTexels(Top, ReadTexel(X1, Y0, Texture, Level), WeightS);
    if Y0 = Y1 then
      Exit(Top);
    Bottom := ReadTexel(X0, Y1, Texture, Level);
    if X0 <> X1 then
      Bottom := LerpTexels(Bottom, ReadTexel(X1, Y1, Texture, Level), WeightS);
  end;
  Result := LerpTexels(Top, Bottom, WeightT);
end;

function FixedTexAxis(Coord: Single; Scale: Integer): Integer; inline;
begin
  var Value := Coord * Scale;
  if not (Abs(Value) < 10000000) then
    Value := 0;
  // Quantize once at the base level. Mip coordinates divide that fixed-point value by a power of two.
  Result := FixedTexel(Value * 128);
end;

{$IF Defined(CPUX64) and Defined(MSWINDOWS)}
procedure QuantizeTexturePair(const Coord: TGXTexCoord; ScaleS, ScaleT: Integer; out Fixed: TGXFixedCoord);
asm
        .       NOFRAME
  // Scale both coordinates in Double and keep the same validity limit as FixedTexAxis.
        cvtps2pd xmm0, qword ptr[rcx]
        movd    xmm1, edx
        movd    xmm2, r8d
        punpckldq xmm1, xmm2
        cvtdq2pd xmm1, xmm1
        mulpd   xmm0, xmm1
        pcmpeqd xmm1, xmm1
        psrlq   xmm1, 1
        andpd   xmm1, xmm0
        mov     rax, $416312D000000000  // 10000000.0
        movq    xmm2, rax
        unpcklpd xmm2, xmm2
        cmppd   xmm1, xmm2, 1
        andpd   xmm0, xmm1
  // Convert to fixed point with seven fractional bits. Subtract one when truncation was above the input.
        mov     rax, $4060000000000000  // 128.0
        movq    xmm1, rax
        unpcklpd xmm1, xmm1
        mulpd   xmm0, xmm1
        cvttpd2dq xmm1, xmm0
        cvtdq2pd xmm2, xmm1
        cmppd   xmm0, xmm2, 1
        pshufd  xmm0, xmm0, $08
        paddd   xmm1, xmm0
        movq    qword ptr[r9], xmm1
end;
{$ENDIF}

function FixedTexCoords(const Coord: TGXTexCoord; const Stage: TGXTextureStage): TGXFixedCoord; inline;
begin
  {$IF Defined(CPUX64) and Defined(MSWINDOWS)}
  QuantizeTexturePair(Coord, Stage.ScaleS, Stage.ScaleT, Result);
  {$ELSE}
  Result.S := FixedTexAxis(Coord.S, Stage.ScaleS);
  Result.T := FixedTexAxis(Coord.T, Stage.ScaleT);
  {$ENDIF}
end;

function TGXRaster.SampleTexture(const TexCoords: TGXTexCoords; Stage: Integer; const Filter: TGXTextureFilter): Cardinal;
begin
  var State: ^TGXTextureStage := @FStages[Stage];
  Result := SampleFixedTexture(FixedTexCoords(TexCoords[State.CoordIndex], State^), Stage, Filter);
end;

function TGXRaster.SampleFixedTexture(const UV: TGXFixedCoord; Stage: Integer; const Filter: TGXTextureFilter): Cardinal;
begin
  var Texture: ^TGXTexture := @FTextures[FStages[Stage].UnitIndex];
  if Texture.TileWidth = 0 then
    Exit($FFFFFFFF);
  var FixedS := UV.S;
  var FixedT := UV.T;
  var L := Filter.Level;
  if L <> 0 then
  begin
    FixedS := ShiftTexel(FixedS, L);
    FixedT := ShiftTexel(FixedT, L);
  end;
  Result := SampleLevel(FixedS, FixedT, Filter.Linear, Texture^, Texture.Levels[L]);
  if Filter.Fraction <> 0 then
    Result := LerpTexels(Result, SampleLevel(ShiftTexel(FixedS, 1), ShiftTexel(FixedT, 1), Filter.Linear,
        Texture^, Texture.Levels[L + 1]), Filter.Fraction shl 3);
end;

function TGXRaster.DecodeTextureDepth(Reference, Texel: Cardinal): Cardinal;
begin
  // The depth input taps the unswizzled texture before TEV register operations.
  case FDepthTextureFormat of
    0:
      Texel := Texel shr 24;
    1:
      Texel := Texel shr 16;
    2:
      Texel := Texel and DepthMask;
  end;
  Result := (Reference + Texel + FDepthTextureBias) and DepthMask;
end;

function TGXRaster.TextureDepth(Reference: Cardinal; const TexCoords: TGXTexCoords; Stage: Integer; const Filters: TGXTextureFilters; Indirect: PGXIndirectCoords): Cardinal;
begin
  var Texel: Cardinal := 0;
  if Stage >= 0 then
  begin
    if FIndirectActive then
    begin
      var Coordinates: TGXIndirectCoords;
      if Indirect = nil then
      begin
        IndirectCoordinates(TexCoords, Filters, Coordinates);
        Indirect := @Coordinates;
      end;
      if FTextureGenerators <> 0 then
        Texel := SampleFixedTexture(Indirect^[Stage].UV, Stage, Filters[Stage]);
    end
    else
      Texel := SampleTexture(TexCoords, Stage, Filters[Stage]);
  end;
  Result := DecodeTextureDepth(Reference, Texel);
end;

procedure TGXRaster.WriteKonst(Index, Value: Cardinal);
begin
  FKonst[Index] := Value;
end;

function TevSwapTable(TableIndex: Cardinal; const BP: array of Cardinal): Byte;
begin
  Result := Byte((BP[$F6 + TableIndex * 2] and 15) or ((BP[$F7 + TableIndex * 2] and 15) shl 4));
end;

function ApplySwap(Color: Cardinal; Table: Byte): Cardinal; inline;
const
  ChannelShift: array[0..3] of Byte = (16, 8, 0, 24);
begin
  if Table = $E4 then
    Exit(Color);
  Result := ((Color shr ChannelShift[Table and 3] and $FF) shl 16) or
    ((Color shr ChannelShift[Table shr 2 and 3] and $FF) shl 8) or
    (Color shr ChannelShift[Table shr 4 and 3] and $FF) or
    ((Color shr ChannelShift[Table shr 6] and $FF) shl 24);
end;

function TGXRaster.TLUTUploadRange(Source, Target: Cardinal; out Address, Offset, Count: Cardinal): Boolean;
begin
  Address := (Source and $1FFFFF) shl 5;
  Offset := (Target and $3FF) shl 9;
  Count := (Target shr 10 and $7FF) shl 5;
  Result := (Count <> 0) and (UInt64(Address) + Count <= UInt64(FRAM.Size)) and
    (UInt64(Offset) + Count <= UInt64(Length(FTLUT)));
end;

procedure TGXRaster.LoadTLUT(Source, Target: Cardinal; Snapshot: PByte);
begin
  var Address, Offset, Count: Cardinal;
  if not TLUTUploadRange(Source, Target, Address, Offset, Count) then
    Exit;
  if Snapshot = nil then
  begin
    AccessRAM(Address, Count);
    Snapshot := @FRAM.Data[Address];
  end;
  Move(Snapshot^, FTLUT[Offset], Count);
end;

function CompareTest(L, R: Cardinal; Rule: Integer): Boolean; inline;
begin
  case Rule of
    0:
      Result := False;
    1:
      Result := L < R;
    2:
      Result := L = R;
    3:
      Result := L <= R;
    4:
      Result := L > R;
    5:
      Result := L <> R;
    6:
      Result := L >= R;
  else
    Result := True;
  end;
end;

function DepthCompare(Value, Previous: Cardinal; Rule: Integer; Z16: Boolean; ZFormat: Cardinal): Boolean; inline;
begin
  if Z16 then
  begin
    Value := EncodeZ16(Value, ZFormat);
    Previous := EncodeZ16(Previous, ZFormat);
  end;
  Result := CompareTest(Value, Previous and DepthMask, Rule);
end;

function ClampTev(Value: Integer; Control: Cardinal): Integer; inline;
begin
  if Control and $80000 <> 0 then
    Result := EnsureRange(Value, 0, 255)
  else
    Result := EnsureRange(Value, -1024, 1023);
end;

function DecodeTevArithmetic(Control: Cardinal): TGXTevArithmetic; inline;
const
  Biases: array[0..3] of Integer = (0, 128, -128, 0);
  Multipliers: array[0..3] of Integer = (1, 2, 4, 1);
begin
  var Scale := Control shr 20 and 3;
  var Subtract := Control and $40000 <> 0;
  var ClampToByte := Control and $80000 <> 0;
  Result.Scale := Multipliers[Scale];
  Result.Bias := Biases[Control shr 16 and 3] * Result.Scale;
  Result.Half := Scale = 3;
  Result.Rounding := (128 - Ord(Subtract)) * Ord(not Result.Half);
  Result.Sign := 1 - 2 * Ord(Subtract);
  Result.Minimum := -1024 * Ord(not ClampToByte);
  Result.Maximum := 255 + 768 * Ord(not ClampToByte);
end;

function TevCalc(A, B, C, D: Integer; const Arithmetic: TGXTevArithmetic): Integer; inline;
begin
  var Weight := C + (C shr 7);
  var FixedBlend := ((A shl 8) + (B - A) * Weight) * Arithmetic.Scale + Arithmetic.Rounding;
  var Value := D * Arithmetic.Scale + Arithmetic.Bias + (FixedBlend shr 8) * Arithmetic.Sign;
  if Arithmetic.Half then
    Value := (Value - (Value and 1)) div 2;
  if Value < Arithmetic.Minimum then
    Exit(Arithmetic.Minimum);
  if Value > Arithmetic.Maximum then
    Exit(Arithmetic.Maximum);
  Result := Value;
end;

{$IF Defined(CPUX64) and Defined(MSWINDOWS)}
procedure TevCalcRGB(const A, B, C, D: TGXTevRGB; const Arithmetic: TGXTevArithmetic; out RGB: TGXTevRGB);
asm
        .       NOFRAME
  // Load exactly three signed channel values from each input, and keep the low byte of A, B and C.
        movq    xmm0, qword ptr[rcx]
        movd    xmm3, dword ptr[rcx + 8]
        punpcklqdq xmm0, xmm3
        packssdw xmm0, xmm0
        movq    xmm1, qword ptr[rdx]
        movd    xmm3, dword ptr[rdx + 8]
        punpcklqdq xmm1, xmm3
        packssdw xmm1, xmm1
        movq    xmm2, qword ptr[r8]
        movd    xmm3, dword ptr[r8 + 8]
        punpcklqdq xmm2, xmm3
        packssdw xmm2, xmm2
        pcmpeqw xmm5, xmm5
        psrlw   xmm5, 8
        pand    xmm0, xmm5
        pand    xmm1, xmm5
        pand    xmm2, xmm5
  // Multiply each (A, B) by (256 - Weight, Weight) and sum into a 32-bit lane.
        movdqa  xmm3, xmm2
        psrlw   xmm2, 7
        paddw   xmm3, xmm2
        pcmpeqw xmm2, xmm2
        psrlw   xmm2, 15
        psllw   xmm2, 8
        psubw   xmm2, xmm3
        punpcklwd xmm0, xmm1
        punpcklwd xmm2, xmm3
        pmaddwd xmm0, xmm2
  // Scale is a power of two. Keep all intermediate rounding in the same order as TevCalc.
        mov     r10, [rsp + 40]
        mov     eax, dword ptr[r10].TGXTevArithmetic.Scale
        bsf     eax, eax
        movd    xmm2, eax
        pslld   xmm0, xmm2
        movd    xmm3, dword ptr[r10].TGXTevArithmetic.Rounding
        pshufd  xmm3, xmm3, 0
        paddd   xmm0, xmm3
        psrld   xmm0, 8
        cmp     dword ptr[r10].TGXTevArithmetic.Sign, 0
        jge     @@Add
        pxor    xmm3, xmm3
        psubd   xmm3, xmm0
        movdqa  xmm0, xmm3

@@Add:
        movq    xmm1, qword ptr[r9]
        movd    xmm3, dword ptr[r9 + 8]
        punpcklqdq xmm1, xmm3
        pslld   xmm1, xmm2
        movd    xmm3, dword ptr[r10].TGXTevArithmetic.Bias
        pshufd  xmm3, xmm3, 0
        paddd   xmm1, xmm3
        paddd   xmm1, xmm0
        cmp     byte ptr[r10].TGXTevArithmetic.Half, 0
        je      @@Clamp
        psrad   xmm1, 1

@@Clamp:
  // The result fits in signed 16-bit lanes. SSE2 can clamp those lanes directly.
        packssdw xmm1, xmm1
        movd    xmm3, dword ptr[r10].TGXTevArithmetic.Minimum
        pshuflw xmm3, xmm3, 0
        pmaxsw  xmm1, xmm3
        movd    xmm3, dword ptr[r10].TGXTevArithmetic.Maximum
        pshuflw xmm3, xmm3, 0
        pminsw  xmm1, xmm3
        movdqa  xmm3, xmm1
        psraw   xmm3, 15
        punpcklwd xmm1, xmm3
        mov     rax, [rsp + 48]
        movq    qword ptr[rax], xmm1
        psrldq  xmm1, 8
        movd    dword ptr[rax + 8], xmm1
end;
{$ENDIF}

function TevCompare(A, B: Integer; Control: Cardinal): Boolean; inline;
begin
  if Control and $40000 <> 0 then
    Result := A = B
  else
    Result := A > B;
end;

function TevPackedCompare(const A, B: TGXTevRGB; Control: Cardinal): Boolean; inline;
begin
  // The packed modes compare red in the low byte, then green and blue in the higher bytes.
  var L := A[2] and $FF;
  var R := B[2] and $FF;
  var Mode := Control shr 20 and 3;
  if Mode >= 1 then
  begin
    L := L or ((A[1] and $FF) shl 8);
    R := R or ((B[1] and $FF) shl 8);
  end;
  if Mode >= 2 then
  begin
    L := L or ((A[0] and $FF) shl 16);
    R := R or ((B[0] and $FF) shl 16);
  end;
  Result := TevCompare(L, R, Control);
end;

function TevRegister(Value: Cardinal; Shift: Integer): Integer; inline;
begin
  Result := Integer(Value shr Shift and $7FF);
  if Result >= $400 then
    Dec(Result, $800);
end;

function FogFloat(Value: Cardinal): Single; inline;
begin
  var Bits := Value shl 12;
  // Keep guest NaNs and infinities out of the host arithmetic.
  if Bits and $7F800000 = $7F800000 then
    Bits := (Bits and $80000000) or $7F7FFFFF;
  Move(Bits, Result, SizeOf(Result));
end;

procedure TGXRaster.PrepareFog(const BP: array of Cardinal);
begin
  FFog.Mode := 0;
  var Mode := BP[$F1] shr 21 and 7;
  if (BP[$41] and 8 = 0) or not (Mode in [2, 4..7]) then
    Exit;

  FFog.Mode := Mode;
  FFog.Color := BP[$F2] and $FFFFFF;
  FFog.Orthographic := BP[$F1] and $100000 <> 0;
  FFog.Magnitude := Integer(BP[$EF] and DepthMask);
  FFog.Shift := Integer(BP[$F0] and 31);
  var A := BP[$EE];
  var C := BP[$F1];
  if (A and $7F800 = $7F800) and (C and $7F800 = $7F800) then
  begin
    // When both coefficients are nonfinite, the signs select the clamped end of the fog curve.
    FFog.Scale := 0;
    FFog.Offset := 2 - 4 * Ord((A or C) and $80000 = 0);
  end
  else
  begin
    FFog.Scale := FogFloat(A);
    if not FFog.Orthographic then
      FFog.Scale := FFog.Scale * $1000000;
    FFog.Offset := FogFloat(C);
  end;

  FFog.AdjustRange := BP[$E8] and $400 <> 0;
  if FFog.AdjustRange then
  begin
    FFog.Center := Integer(BP[$E8] and $3FF) - GXViewportOffset;
    FFog.Range[0] := 256;
    for var Index := 0 to 9 do
      FFog.Range[Index + 1] := Word(BP[$E9 + Index div 2] shr ((Index and 1) * 12) and $FFF);
  end;
end;

function TGXRaster.FogWeight(Depth: Cardinal; SampleX: Integer): Integer;
const
  RangeStep = GXSubpixel * 32;
  FogExponent = -5.5451774444795625; // -8 * ln(2)
begin
  var EyeZ: Double;
  if FFog.Orthographic then
    EyeZ := FFog.Scale * (Depth / $1000000)
  else
  begin
    var Denominator := FFog.Magnitude - Integer(Depth shr FFog.Shift);
    if Denominator <> 0 then
      EyeZ := FFog.Scale / Denominator
    else if FFog.Scale <> 0 then
      EyeZ := Sign(FFog.Scale) * 1.0E100
    else
      EyeZ := 0;
  end;
  if FFog.AdjustRange then
  begin
    var Distance := Min(Abs(SampleX - FFog.Center * GXSubpixel), 10 * RangeStep);
    var Index := Min(Distance div RangeStep, 9);
    var Fraction := Distance - Index * RangeStep;
    // The ten U4.8 coefficients are stored at distances of 32 through 320 pixels.
    var Adjustment := FFog.Range[Index] * (RangeStep - Fraction) + FFog.Range[Index + 1] * Fraction;
    EyeZ := EyeZ * (Adjustment / (RangeStep * 256));
  end;

  var Density := EnsureRange(EyeZ - FFog.Offset, 0.0, 1.0);
  case FFog.Mode of
    4:
      Density := 1 - Exp(FogExponent * Density);
    5:
      Density := 1 - Exp(FogExponent * Sqr(Density));
    6:
      Density := Exp(FogExponent * (1 - Density));
    7:
      Density := Exp(FogExponent * Sqr(1 - Density));
  end;
  Result := Round(Density * 256);
end;

function BlendFog(Color, FogColor: Cardinal; Weight: Integer): Cardinal; inline;
const
  RBMask = $00FF00FF;
  GreenMask = $0000FF00;
begin
  var W := Cardinal(Weight);
  var Inverse := 256 - W;
  var RB := ((Color and RBMask) * Inverse + (FogColor and RBMask) * W) shr 8 and RBMask;
  var G := ((Color and GreenMask) * Inverse + (FogColor and GreenMask) * W) shr 8 and GreenMask;
  Result := (Color and $FF000000) or RB or G;
end;

procedure TGXRaster.PrepareIndirect(const BP: array of Cardinal);
const
  SampleMask = $780;     // alpha selection and matrix number
  CoordinateMask = $17E000; // S/T wrapping and previous-stage feedback
  OffsetShift: array[0..3] of Byte = (0, 3, 4, 5);
  AlphaShift: array[0..3] of Byte = (0, 5, 4, 3);
  ComponentShift: array[0..2] of Byte = (24, 0, 8); // A, B, G in an ARGB texel
begin
  FIndirectActive := False;
  FIndirectReadMask := 0;
  FSamplerCount := FStageCount;
  var Count := Min(GXIndirectStages, Integer(BP[0] shr 16 and 7));
  for var Index := 0 to FStageCount - 1 do
  begin
    var Command := BP[$10 + Index] and $1FFFFF;
    FIndirectCommands[Index] := Command;
    var Sampler := Integer(Command and 3);
    if (Sampler < Count) and (Command and SampleMask <> 0) then
      FIndirectReadMask := FIndirectReadMask or (1 shl Sampler);
    FIndirectActive := FIndirectActive or (Command and CoordinateMask <> 0);
  end;
  FIndirectActive := FIndirectActive or (FIndirectReadMask <> 0);
  if not FIndirectActive then
    Exit;

  if FIndirectDraw = High(Cardinal) then
  begin
    FillChar(FIndirectOffsets, SizeOf(FIndirectOffsets), 0);
    FIndirectDraw := 1;
  end
  else
    Inc(FIndirectDraw);
  FSamplerCount := GXTevStages + Count;
  FTextureGenerators := Integer(BP[0] and 15);
  FIndirectSampleCount := 0;
  for var Index := 0 to Count - 1 do
    if FIndirectReadMask and (1 shl Index) <> 0 then
    begin
      FIndirectSamples[FIndirectSampleCount] := Index;
      Inc(FIndirectSampleCount);
    end;

  // Decode the software sampler's per-primitive controls once. The Vulkan
  // shader still receives the original GX command words.
  for var Index := 0 to FStageCount - 1 do
  begin
    var Stage: ^TGXIndirectStage := @FIndirectStages[Index];
    var Command := FIndirectCommands[Index];
    Stage.Sampler := Command and 3;
    Stage.MatrixType := Command shr 11 and 3;
    Stage.Matrix := 0;
    Stage.BumpComponentShift := -1;
    Stage.WrapS := Command shr 13 and 7;
    Stage.WrapT := Command shr 16 and 7;
    Stage.AddPrevious := Command and $100000 <> 0;
    if FIndirectReadMask and (1 shl Stage.Sampler) = 0 then
      Continue;
    var Format := Command shr 2 and 3;
    var BumpSelect := Command shr 7 and 3;
    if (Index <> 0) and (BumpSelect <> 0) then
    begin
      Stage.BumpComponentShift := ComponentShift[BumpSelect - 1];
      Stage.BumpShift := AlphaShift[Format];
    end;
    if Stage.MatrixType <> 3 then
      Stage.Matrix := Command shr 9 and 3;
    Stage.OffsetShift := OffsetShift[Format];
    var Bias := 1 - 129 * Ord(Format = 0);
    for var Component := 0 to 2 do
      Stage.Bias[Component] := Bias * Ord(Command and (1 shl (4 + Component)) <> 0);
  end;

  for var Index := FStageCount to GXTevStages - 1 do
    FStages[Index].Enabled := False;
  for var Index := 0 to High(FIndirectMatrices) do
  begin
    var Matrix: ^TGXIndirectMatrix := @FIndirectMatrices[Index];
    var Scale := 0;
    for var Column := 0 to 2 do
    begin
      var Value := BP[6 + Index * 3 + Column];
      Matrix.S[Column] := TevRegister(Value, 0);
      Matrix.T[Column] := TevRegister(Value, 11);
      Scale := Scale or (Integer(Value shr 22 and 3) shl (2 * Column));
    end;
    Matrix.Shift := 17 - Scale;
  end;
end;

procedure TGXRaster.BeginDraw(const BP: array of Cardinal);
const
  TileW: array[0..15] of Byte = (8, 8, 8, 4, 4, 4, 4, 0, 8, 8, 4, 0, 0, 0, 8, 0);
  TileH: array[0..15] of Byte = (8, 4, 4, 4, 4, 4, 4, 0, 8, 4, 4, 0, 0, 0, 8, 0);

  procedure SetSampler(Stage: Integer; Order: Cardinal; Enabled: Boolean; ShiftS, ShiftT: Byte);
  begin
    var State: ^TGXTextureStage := @FStages[Stage];
    State.Enabled := Enabled;
    State.UnitIndex := Order and 7;
    State.CoordIndex := Order shr 3 and 7;
    if FIndirectActive and (State.CoordIndex >= FTextureGenerators) then
      State.CoordIndex := 0;
    State.ScaleS := Integer(BP[$30 + 2 * State.CoordIndex] and $FFFF) + 1;
    State.ScaleT := Integer(BP[$31 + 2 * State.CoordIndex] and $FFFF) + 1;
    State.SampleSource := Stage;
    State.ShiftS := ShiftS;
    State.ShiftT := ShiftT;
  end;

begin
  {$IFDEF VULKAN_PRESENT}
  FDeferredTextureSource := False;
  {$ENDIF}
  FUsedTexCoords := 0;
  FUsesColor0 := False;
  FUsesColor1 := False;
  FStageCount := Integer(BP[0] shr 10 and 15) + 1;
  PrepareIndirect(BP);
  PrepareFog(BP);
  FDepthTextureOp := 0;
  FDepthTextureStage := -1;
  var Op := BP[$F5] shr 2 and 3;
  var Format := BP[$F5] and 3;
  if (Op in [1, 2]) and (Format < 3) and
    ((FFog.Mode <> 0) or ((BP[$40] and 1 <> 0) and (BP[$43] and $40 = 0))) then
  begin
    FDepthTextureOp := Byte(Op);
    FDepthTextureFormat := Byte(Format);
    FDepthTextureBias := BP[$F4] and DepthMask;
  end;
  for var Stage := 0 to FStageCount - 1 do
  begin
    var Order := BP[$28 + Stage div 2] shr ((Stage and 1) * 12);
    var Enabled := Order and $40 <> 0;
    if not Enabled and not FIndirectActive then
    begin
      FStages[Stage].Enabled := False;
      Continue;
    end;
    SetSampler(Stage, Order, Enabled, 0, 0);
    if Enabled and (FDepthTextureOp <> 0) then
      FDepthTextureStage := Stage;
  end;
  for var Stage := GXTevStages to FSamplerCount - 1 do
  begin
    var Index := Stage - GXTevStages;
    var Order := BP[$27] shr (Index * 6);
    var Scale := BP[$25 + Index div 2] shr ((Index and 1) * 8);
    SetSampler(Stage, Order, FIndirectReadMask and (1 shl Index) <> 0, Byte(Scale and 15), Byte(Scale shr 4 and 15));
  end;

  var Updated := 0;
  FNeedsTextureFilters := False;
  for var Index := 0 to FSamplerCount - 1 do
  begin
    var State: ^TGXTextureStage := @FStages[Index];
    if not State.Enabled then
      Continue;
    var Mask := 1 shl State.UnitIndex;
    if Updated and Mask <> 0 then
      Continue;
    Updated := Updated or Mask;
    var UnitOffset := (State.UnitIndex and 3) or ((State.UnitIndex and 4) shl 3);
    var Image := BP[$88 + UnitOffset];
    var Mode := BP[$80 + UnitOffset];
    var Limits := BP[$84 + UnitOffset];
    var Texture: ^TGXTexture := @FTextures[State.UnitIndex];
    Texture.Format := Image shr 20 and 15;
    Texture.TileWidth := TileW[Texture.Format];
    Texture.TileHeight := TileH[Texture.Format];
    if Texture.TileWidth = 0 then
      Continue;
    Texture.TileByteShift := 5 + Ord(Texture.Format = 6);
    Texture.TileBytes := 1 shl Texture.TileByteShift;
    Texture.TileShiftX := 2 + Ord(Texture.TileWidth = 8);
    Texture.TileShiftY := 2 + Ord(Texture.TileHeight = 8);
    Texture.Palette := BP[$98 + UnitOffset];
    Texture.WrapS := Mode and 3;
    Texture.WrapT := Mode shr 2 and 3;
    Texture.MagnifyLinear := Mode and $10 <> 0;
    Texture.MinifyLinear := Mode and $80 <> 0;
    case Mode shr 5 and 3 of
      1:
        Texture.MipFilter := mfNearest;
      2:
        Texture.MipFilter := mfLinear;
    else
      Texture.MipFilter := mfNone;
    end;
    Texture.DiagonalLOD := Mode and $100 <> 0;
    Texture.LODBias := Integer(Mode shr 10 and $7F);
    if Texture.LODBias >= $40 then
      Dec(Texture.LODBias, $80);
    Texture.MinLOD := Limits and $FF;
    Texture.MaxLOD := Limits shr 8 and $FF;
    var Base := (BP[$94 + UnitOffset] and $1FFFFF) shl 5;
    {$IFDEF VULKAN_PRESENT}
    var TextureBase := Base;
    {$ENDIF}
    var Width := Integer(Image and $3FF) + 1;
    var Height := Integer(Image shr 10 and $3FF) + 1;
    var Last := 0;
    if Texture.MipFilter <> mfNone then
      Last := Min(High(Texture.Levels), (Max(Texture.MinLOD, Texture.MaxLOD) + 15) shr 4);
    for var LevelIndex := 0 to Last do
    begin
      var Level: ^TGXTextureLevel := @Texture.Levels[LevelIndex];
      Level.Base := Base;
      Level.Width := Width;
      Level.Height := Height;
      Level.Decoded := nil;
      Level.TilesPerRow := (Width + Texture.TileWidth - 1) div Texture.TileWidth;
      var TileRows := (Height + Texture.TileHeight - 1) div Texture.TileHeight;
      var LevelBytes := Cardinal(Level.TilesPerRow * TileRows * Texture.TileBytes);
      Level.SourceInRange := UInt64(Base) + LevelBytes <= UInt64(FRAM.Size);
      Texture.LastLevel := LevelIndex;
      Inc(Base, LevelBytes);
      if (Width = 1) and (Height = 1) then
        Break;
      Width := Max(1, Width shr 1);
      Height := Max(1, Height shr 1);
    end;
    {$IFDEF VULKAN_PRESENT}
    var Bytes := Base - TextureBase;
    // The device can sample a packed EFB copy without first materializing MEM1.
    // Indirect and fog/depth preparation can read texels on the CPU.
    if (FPendingMemoryCopy <> nil) and FPendingMemoryCopy^.Intersects(TextureBase, Bytes) then
      if not FIndirectActive and (FDepthTextureOp = 0) and (FFog.Mode = 0) and
        FDevice.CanUseTextureCopy(TextureBase, Bytes) then
        FDeferredTextureSource := True
      else
        AccessRAM(TextureBase, Bytes);
    {$ENDIF}
    FNeedsTextureFilters := FNeedsTextureFilters or (Texture.LastLevel <> 0) or
      (Texture.MagnifyLinear <> Texture.MinifyLinear);
  end;
  PrepareTev(BP);
  FTexturesPrepared := False;
  Inc(FPrimitive);
end;

procedure TGXRaster.PrepareDecodedTextures;
begin
  {$IFDEF VULKAN_PRESENT}
  ResolveTextureSource;
  {$ENDIF}
  FTexturesPrepared := True;
  var Prepared := 0;
  for var Index := 0 to FSamplerCount - 1 do
  begin
    var Stage: ^TGXTextureStage := @FStages[Index];
    if not Stage.Enabled then
      Continue;
    var Mask := 1 shl Stage.UnitIndex;
    if Prepared and Mask <> 0 then
      Continue;
    Prepared := Prepared or Mask;
    var Texture: ^TGXTexture := @FTextures[Stage.UnitIndex];
    var Format: TGXTextureFormat;
    case Texture.Format of
      0:
        Format := vtI4;
      1:
        Format := vtI8;
      3:
        Format := vtIA8;
      4:
        Format := vtRGB565;
      5:
        Format := vtRGB5A3;
      14:
        Format := vtCMPR;
    else
      Continue;
    end;
    var Level: ^TGXTextureLevel := @Texture.Levels[0];
    Level.Decoded := FDevice.Decode(FRAM, Level.Base, Level.TilesPerRow,
      (Level.Height + Texture.TileHeight - 1) shr Texture.TileShiftY, Format);
  end;
end;

function SignedIndirectCoord(Value: Integer): Integer; inline;
begin
  Result := (Value and $7FFFFF) - (Value and $800000);
end;

function WrapIndirectCoord(Value, Mode: Integer): Integer; inline;
begin
  if Mode = 0 then
    Exit(Value);
  if Mode >= 6 then
    Exit(0);
  Result := Value and ((1 shl (16 - Mode)) - 1);
end;

function ScaleIndirectCoord(Value, Shift: Integer): Integer; inline;
begin
  if Shift > 0 then
    Exit(ShiftTexel(Value, Shift));
  if Shift <= -24 then
    Exit(0);
  Result := SignedIndirectCoord(Integer(Cardinal(Value) shl (-Shift)));
end;

procedure TGXRaster.IndirectCoordinates(const TexCoords: TGXTexCoords; const Filters: TGXTextureFilters; out Coordinates: TGXIndirectCoords);
var
  Samples: array[0..GXIndirectStages - 1] of Cardinal;
  FixedCoords: array[0..7] of TGXFixedCoord;
  Incoming, Offset, Previous: TGXFixedCoord;
begin
  // ScaleS/T depend on the coordinate index. Direct and indirect maps can
  // share this quantization even when they use different texture units.
  if FTextureGenerators = 0 then
    FillChar(FixedCoords, SizeOf(FixedCoords), 0)
  else
    for var Index := 0 to FIndirectCoordCount - 1 do
    begin
      var Stage: ^TGXTextureStage := @FStages[FIndirectCoordStages[Index]];
      FixedCoords[Stage.CoordIndex] := FixedTexCoords(TexCoords[Stage.CoordIndex], Stage^);
    end;
  for var Index := 0 to FIndirectSampleCount - 1 do
  begin
    var Sample := FIndirectSamples[Index];
    var Sampler := GXTevStages + Sample;
    var State: ^TGXTextureStage := @FStages[Sampler];
    Incoming := FixedCoords[State.CoordIndex];
    if State.ShiftS <> 0 then
      Incoming.S := ShiftTexel(Incoming.S, State.ShiftS);
    if State.ShiftT <> 0 then
      Incoming.T := ShiftTexel(Incoming.T, State.ShiftT);
    Samples[Sample] := SampleFixedTexture(Incoming, Sampler, Filters[Sampler]);
  end;
  Previous := Default(TGXFixedCoord);
  for var Index := 0 to FStageCount - 1 do
  begin
    var State: ^TGXTextureStage := @FStages[Index];
    Incoming := FixedCoords[State.CoordIndex];
    Incoming.S := SignedIndirectCoord(Incoming.S);
    Incoming.T := SignedIndirectCoord(Incoming.T);
    Offset := Default(TGXFixedCoord);
    var Stage: ^TGXIndirectStage := @FIndirectStages[Index];
    var Bump: Byte := 0;
    if Stage.BumpComponentShift >= 0 then
      Bump := Byte(((Samples[Stage.Sampler] shr Stage.BumpComponentShift and $FF) shl Stage.BumpShift) and $F8);
    if Stage.Matrix <> 0 then
    begin
      var Texel := Samples[Stage.Sampler];
      var Cache: ^TGXIndirectOffset := @FIndirectOffsets[Index];
      if (Stage.MatrixType = 0) and (Cache.Draw = FIndirectDraw) and (Cache.Texel = Texel) then
        Offset := Cache.Offset
      else
      begin
        var Matrix: ^TGXIndirectMatrix := @FIndirectMatrices[Stage.Matrix - 1];
        var Comp: array[0..2] of Integer;
        Comp[0] := Integer((Texel shr 24) shr Stage.OffsetShift) + Stage.Bias[0];
        Comp[1] := Integer((Texel and $FF) shr Stage.OffsetShift) + Stage.Bias[1];
        Comp[2] := Integer((Texel shr 8 and $FF) shr Stage.OffsetShift) + Stage.Bias[2];
        if Stage.MatrixType = 0 then
        begin
          Offset.S := ShiftTexel(Matrix.S[0] * Comp[0] + Matrix.S[1] * Comp[1] + Matrix.S[2] * Comp[2], 3);
          Offset.T := ShiftTexel(Matrix.T[0] * Comp[0] + Matrix.T[1] * Comp[1] + Matrix.T[2] * Comp[2], 3);
        end
        else
        begin
          Offset.S := ShiftTexel(Incoming.S * Comp[Stage.MatrixType - 1], 8);
          Offset.T := ShiftTexel(Incoming.T * Comp[Stage.MatrixType - 1], 8);
        end;
        Offset.S := ScaleIndirectCoord(Offset.S, Matrix.Shift);
        Offset.T := ScaleIndirectCoord(Offset.T, Matrix.Shift);
        if Stage.MatrixType = 0 then
        begin
          Cache.Draw := FIndirectDraw;
          Cache.Texel := Texel;
          Cache.Offset := Offset;
        end;
      end;
    end;
    Incoming.S := WrapIndirectCoord(Incoming.S, Stage.WrapS) + Offset.S;
    Incoming.T := WrapIndirectCoord(Incoming.T, Stage.WrapT) + Offset.T;
    if Stage.AddPrevious then
    begin
      Inc(Incoming.S, Previous.S);
      Inc(Incoming.T, Previous.T);
    end;
    Previous.S := SignedIndirectCoord(Incoming.S);
    Previous.T := SignedIndirectCoord(Incoming.T);
    Coordinates[Index].UV := Previous;
    Coordinates[Index].Bump := Bump;
  end;
end;

function PointTextureAxis(APixel, BPixel, CPixel: Integer; A, B, C: Double; out Origin, Step: Integer): Boolean;
begin
  if not ((Abs(A) < 4096) and (Abs(B) < 4096) and (Abs(C) < 4096)) then
    Exit(False);
  if Abs(BPixel - APixel) < Abs(CPixel - APixel) then
    Step := Round(2 * (C - A) / (CPixel - APixel))
  else
    Step := Round(2 * (B - A) / (BPixel - APixel));
  if (Abs(Step) < 1) or (Abs(Step) > 2) then
    Exit(False);
  Origin := Round(2 * A) - Step * APixel;
  // The axis is an exact half-texel grid within input rounding. At sample 9/16 the closest
  // point sample is 1/16 texel from a boundary, so interpolating to Single cannot change the tap.
  const Tolerance = 1 / 1024;
  Result := (Abs(A - (Origin + Step * APixel) * 0.5) <= Tolerance) and
    (Abs(B - (Origin + Step * BPixel) * 0.5) <= Tolerance) and
    (Abs(C - (Origin + Step * CPixel) * 0.5) <= Tolerance);
end;

function BuildAxisSamples(APixel, BPixel, CPixel: Integer; A, B, C: Single; Scale, First, Count: Integer; Center: Integer; var Values: array of Integer; Offset: Integer): Boolean;
begin
  if not ((Abs(Double(A) * Scale) < 8192) and (Abs(Double(B) * Scale) < 8192) and (Abs(Double(C) * Scale) < 8192)) then
    Exit(False);
  var Slope: Double := 0;
  if Abs(BPixel - APixel) < Abs(CPixel - APixel) then
    Slope := (Double(C) - A) / (CPixel - APixel)
  else if BPixel <> APixel then
    Slope := (Double(B) - A) / (BPixel - APixel);
  var ErrorB := Double(B) - (Double(A) + (BPixel - APixel) * Slope);
  var ErrorC := Double(C) - (Double(A) + (CPixel - APixel) * Slope);
  // Covered samples have nonnegative barycentric weights. The deviation from the axis is bounded
  // by the vertex residuals. Include host arithmetic error before the normalized Single conversion.
  var Start := First * GXSubpixel + Center;
  var Distance := Max(Abs(Start - APixel), Abs(Start + Count * GXSubpixel - APixel));
  var Margin := (Max(Abs(Double(A)), Max(Abs(Double(B)), Abs(Double(C)))) +
    Abs(Slope) * Distance) * 1.0E-12;
  var Lower := Min(0.0, Min(ErrorB, ErrorC)) - Margin;
  var Upper := Max(0.0, Max(ErrorB, ErrorC)) + Margin;
  for var I := 0 to Count - 1 do
  begin
    var Line := Double(A) + (Start + I * GXSubpixel - APixel) * Slope;
    var LowSample := Single(Line + Lower);
    var HighSample := Single(Line + Upper);
    if not ((Abs(Double(LowSample) * Scale) < 8192) and (Abs(Double(HighSample) * Scale) < 8192)) then
      Exit(False);
    var LowFixed := FixedTexAxis(LowSample, Scale);
    if LowFixed <> FixedTexAxis(HighSample, Scale) then
      Exit(False);
    Values[Offset + I] := LowFixed;
  end;
  Result := True;
end;

function TGXRaster.PreparePointDraw(const A, B, C: TGXRasterVertex; AX, AY, BX, BY, CX, CY: Integer; const Bounds: TGXPointBounds; out Draw: TGXPointDraw; var FragmentStages: array of Integer; const Filters: TGXTextureFilters; VariableFilters: TGXSamplerSet; AllowMip: Boolean; var FilterSamplers: array of Integer; out FilterSlots: Integer; Geometry: Boolean): Boolean;
begin
  FilterSlots := 0;
  var FilterSlot: array[0..GXTextureStages - 1] of Integer;
  FillChar(FilterSlot, SizeOf(FilterSlot), $FF);
  var VaryingColor0 := FUsesColor0 and (Geometry or (A.Color <> B.Color) or (A.Color <> C.Color));
  var VaryingColor1 := FUsesColor1 and (Geometry or (A.Color1 <> B.Color1) or (A.Color1 <> C.Color1));
  var AffineWeight := (A.W = B.W) and (A.W = C.W) and (A.W > 1.0E-10) and (A.W < 1.0E10);
  var WholePixels := ((AX or AY or BX or BY or CX or CY) and (GXSubpixel - 1)) = 0;

  FillChar(Draw.Stages, SizeOf(Draw.Stages), 0);
  Draw.AxisCount := 0;
  Draw.FragmentStride := 0;
  Draw.Color0Offset := -1;
  Draw.Color1Offset := -1;
  Draw.IndirectMode := 0;
  Draw.IndirectReadMask := FIndirectReadMask;
  if FIndirectActive then
  begin
    Draw.IndirectMode := 1 + Ord(FTextureGenerators = 0);
    Move(FIndirectCommands, Draw.IndirectCommands, SizeOf(FIndirectCommands));
    Move(FIndirectMatrices, Draw.IndirectMatrices, SizeOf(FIndirectMatrices));
  end
  else
  begin
    FillChar(Draw.IndirectCommands, SizeOf(Draw.IndirectCommands), 0);
    FillChar(Draw.IndirectMatrices, SizeOf(Draw.IndirectMatrices), 0);
  end;
  var FragmentOffsets: array[0..7] of Integer;
  FillChar(FragmentOffsets, SizeOf(FragmentOffsets), $FF);
  var AxisOffsets: array[0..7] of Integer;
  FillChar(AxisOffsets, SizeOf(AxisOffsets), $FF);
  Move(FInitialColorInputs, Draw.InitialColors, SizeOf(FInitialColorInputs));
  Move(FInitialAlphaInputs, Draw.InitialAlphas, SizeOf(FInitialAlphaInputs));
  for var Index := 0 to FSamplerCount - 1 do
  begin
    var PointStage: ^TGXPointStage := @Draw.Stages[Index];
    if Index >= GXTevStages then
    begin
      if not FStages[Index].Enabled then
        Continue;
      PointStage.StepS := FStages[Index].ShiftS;
      PointStage.StepT := FStages[Index].ShiftT;
    end
    else if Index >= FStageCount then
      Continue
    else if FTevMode = tmRaster then
    begin
      PointStage.ColorOp := $8FFFA;
      PointStage.AlphaOp := $8FFD0;
      PointStage.Raster := ApplySwap(A.Color, FTevSwap);
      PointStage.Flags := GXPointWriteColor or GXPointWriteAlpha or GXPointMoveColor or GXPointMoveAlpha or
        GXPointUseRaster;
      if VaryingColor0 then
      begin
        PointStage.Flags := PointStage.Flags or GXPointDynamicRaster;
        PointStage.Raster := FTevSwap;
      end;
      Continue;
    end
    else if FTevMode = tmTexture then
    begin
      PointStage.ColorOp := $8FFF8;
      PointStage.AlphaOp := $8FFC0;
      PointStage.Flags := Cardinal(GXPointWriteColor or GXPointWriteAlpha or GXPointUseTexture or
        GXPointMoveColor or GXPointMoveAlpha) or (Cardinal(FTevSwap) shl GXPointTextureSwapShift);
    end
    else
    begin
      var Tev: ^TGXTevStage := @FTevStages[Index];
      PointStage.ColorOp := Tev.Color.Control;
      PointStage.AlphaOp := Tev.Alpha.Control;
      PointStage.Flags := Cardinal(GXPointWriteColor * Ord(Tev.WriteColor) or GXPointWriteAlpha * Ord(Tev.WriteAlpha) or
        GXPointUseTexture * Ord(Tev.UseTexture) or GXPointMoveColor * Ord(Tev.Color.MoveD) or
        GXPointMoveAlpha * Ord(Tev.Alpha.MoveD) or GXPointKonstColor * Ord(Tev.UseKonstColor) or
        GXPointKonstAlpha * Ord(Tev.UseKonstAlpha)) or (Cardinal(Tev.TextureSwap) shl GXPointTextureSwapShift);
      PointStage.Konst := Cardinal(Tev.KonstColor[0]) or (Cardinal(Tev.KonstColor[1]) shl 8) or
        (Cardinal(Tev.KonstColor[2]) shl 16) or (Cardinal(Tev.KonstAlpha) shl 24);
      if Tev.UseRaster then
      begin
        var Raster: Cardinal := 0;
        case Tev.RasterChannel of
          0:
            Raster := A.Color;
          1:
            Raster := A.Color1;
        end;
        PointStage.Flags := PointStage.Flags or GXPointUseRaster;
        if ((Tev.RasterChannel = 0) and VaryingColor0) or ((Tev.RasterChannel = 1) and VaryingColor1) or
          (FIndirectActive and (Tev.RasterChannel in [5, 6])) then
        begin
          PointStage.Flags := PointStage.Flags or GXPointDynamicRaster;
          PointStage.Raster := Cardinal(Tev.RasterSwap) or (Cardinal(Tev.RasterChannel) shl 8);
        end
        else
          PointStage.Raster := ApplySwap(Raster, Tev.RasterSwap);
      end;
    end;

    var ReadTexture := FStages[Index].Enabled and
      (not FIndirectActive or (FTextureGenerators <> 0) or (Index >= GXTevStages));
    if not ReadTexture and not FIndirectActive then
      Continue;
    var Sampler := Index;
    if ReadTexture then
      Sampler := FStages[Index].SampleSource;
    var Stage: ^TGXTextureStage := @FStages[Sampler];
    var Texture: ^TGXTexture := @FTextures[Stage.UnitIndex];
    var Filter := Default(TGXTextureFilter);
    Filter.Linear := Texture.MagnifyLinear;
    var dynamic := False;
    if ReadTexture then
    begin
      if not (Texture.Format in [0..6, 8..10, 14]) then
        Exit(False);
      if not Geometry and ((Texture.LastLevel <> 0) or (Texture.MagnifyLinear <> Texture.MinifyLinear)) then
      begin
        if not AllowMip then
          Exit(False);
        dynamic := Sampler in VariableFilters;
        if not dynamic then
          Filter := Filters[Sampler];
      end;
      if not Texture.Levels[Filter.Level].SourceInRange or
        ((Filter.Fraction <> 0) and not Texture.Levels[Filter.Level + 1].SourceInRange) then
        Exit(False);
    end;
    var Coord := Stage.CoordIndex;
    var AxisReady := False;
    if Geometry then
    begin
      PointStage.OriginS := Coord or (Integer(Stage.ShiftS) shl 8) or (Integer(Stage.ShiftT) shl 12);
      PointStage.StepS := Stage.ScaleS;
      PointStage.StepT := Stage.ScaleT;
    end
    else if not FIndirectActive and AffineWeight and (A.TexCoords[Coord].Q = 1) and (B.TexCoords[Coord].Q = 1) and (C.TexCoords[Coord].Q = 1) then
    begin
      AxisReady := WholePixels and not Filter.Linear and
        (PointTextureAxis(AX div GXSubpixel, BX div GXSubpixel, CX div GXSubpixel, Double(A.TexCoords[Coord].S) * Stage.ScaleS,
        Double(B.TexCoords[Coord].S) * Stage.ScaleS, Double(C.TexCoords[Coord].S) * Stage.ScaleS,
        PointStage.OriginS, PointStage.StepS) and
        PointTextureAxis(AY div GXSubpixel, BY div GXSubpixel, CY div GXSubpixel, Double(A.TexCoords[Coord].T) * Stage.ScaleT,
          Double(B.TexCoords[Coord].T) * Stage.ScaleT, Double(C.TexCoords[Coord].T) * Stage.ScaleT,
          PointStage.OriginT, PointStage.StepT));
      if not AxisReady then
      begin
        var Axis := AxisOffsets[Coord];
        if Axis < 0 then
        begin
          Axis := Draw.AxisCount;
          if BuildAxisSamples(AX, BX, CX, A.TexCoords[Coord].S, B.TexCoords[Coord].S,
            C.TexCoords[Coord].S, Stage.ScaleS, Bounds.Left, Bounds.Width, Bounds.SampleCenter, Draw.Axes, Axis) and
            BuildAxisSamples(AY, BY, CY, A.TexCoords[Coord].T, B.TexCoords[Coord].T,
              C.TexCoords[Coord].T, Stage.ScaleT, Bounds.Top, Bounds.Height, Bounds.SampleCenter, Draw.Axes, Axis + Bounds.Width) then
          begin
            AxisOffsets[Coord] := Axis;
            Inc(Draw.AxisCount, Bounds.Width + Bounds.Height);
          end
          else
            Axis := -1;
        end;
        if Axis >= 0 then
        begin
          PointStage.OriginS := Axis;
          PointStage.OriginT := Axis + Bounds.Width;
          PointStage.Flags := PointStage.Flags or GXPointAxisTable;
          AxisReady := True;
        end;
      end;
    end;
    if not Geometry and not AxisReady and (not FIndirectActive or (FTextureGenerators <> 0)) then
    begin
      // Projective coordinates are resolved with the same arithmetic as software shading.
      var Offset := FragmentOffsets[Coord];
      if Offset < 0 then
      begin
        Offset := Draw.FragmentStride;
        FragmentOffsets[Coord] := Offset;
        FragmentStages[Offset div 2] := Sampler;
        Inc(Draw.FragmentStride, 2);
      end;
      PointStage.OriginS := Offset;
      PointStage.Flags := PointStage.Flags or GXPointFragmentCoords;
    end;
    if not ReadTexture then
      Continue;
    if Filter.Linear then
      PointStage.Flags := PointStage.Flags or GXPointLinearFilter;
    // Bits 0..3 retain the two wrap modes. The upper fields select the fixed mip levels.
    PointStage.WrapModes := Cardinal(Texture.WrapS) or (Cardinal(Texture.WrapT) shl 2) or
      (Cardinal(Filter.Level) shl GXPointMipLevelShift) or (Cardinal(Filter.Fraction) shl GXPointMipFractionShift);
    PointStage.Flags := PointStage.Flags or Cardinal(GXPointReadTexture) or (Cardinal(Texture.Format) shl GXPointTextureFormatShift);
    if Geometry and ((Texture.LastLevel <> 0) or (Texture.MinifyLinear <> Texture.MagnifyLinear)) then
    begin
      if FIndirectActive and (Index < FStageCount) then
      begin
        var Command := FIndirectCommands[Index];
        if (Command and $80000 = 0) and (Command and $17E600 <> 0) then
          PointStage.Flags := PointStage.Flags or GXPointGeometryModifiedLOD;
      end;
      var Last: ^TGXTextureLevel := @Texture.Levels[Texture.LastLevel];
      if not Last.SourceInRange then
        Exit(False);
      var TileRows := (Last.Height + Texture.TileHeight - 1) div Texture.TileHeight;
      PointStage.OriginT := Integer(Last.Base - Texture.Levels[0].Base) + Last.TilesPerRow * TileRows * Texture.TileBytes;
      PointStage.Flags := PointStage.Flags or GXPointGeometryLOD;
      if Texture.MinifyLinear then
        PointStage.Flags := PointStage.Flags or GXPointGeometryMinLinear;
      if Texture.MipFilter = mfNearest then
        PointStage.Flags := PointStage.Flags or GXPointGeometryNearestMip;
      PointStage.WrapModes := (PointStage.WrapModes and 15) or (Cardinal(Texture.LastLevel) shl 4) or
        (Cardinal(Texture.MinLOD) shl 8) or (Cardinal(Texture.MaxLOD) shl 16) or
        (Cardinal(Texture.LODBias and $7F) shl 24) or (Cardinal(Ord(Texture.DiagonalLOD)) shl 31);
    end;
    var Level: ^TGXTextureLevel := @Texture.Levels[Filter.Level];
    if dynamic then
    begin
      if FilterSlot[Sampler] < 0 then
      begin
        FilterSlot[Sampler] := FilterSlots;
        FilterSamplers[FilterSlots] := Sampler;
        Inc(FilterSlots);
      end;
      PointStage.Flags := PointStage.Flags or GXPointDynamicMip;
      PointStage.WrapModes := (PointStage.WrapModes and 15) or (Cardinal(FilterSlot[Sampler]) shl GXPointMipLevelShift);
    end;
    PointStage.Source := Level.Base;
    if Texture.Format in [8..10] then
    begin
      var PaletteEntries := 16;
      case Texture.Format of
        9:
          PaletteEntries := 256;
        10:
          PaletteEntries := 16384;
      end;
      PointStage.PaletteSource := (Texture.Palette and $3FF) shl 9;
      PaletteEntries := Min(PaletteEntries, (Length(FTLUT) - Integer(PointStage.PaletteSource)) div 2);
      PointStage.PaletteInfo := (Cardinal(PaletteEntries) shl 2) or (Texture.Palette shr 10 and 3);
    end;
    PointStage.TilesPerRow := Level.TilesPerRow;
    PointStage.Width := Level.Width;
    PointStage.Height := Level.Height;
  end;
  if VaryingColor0 then
  begin
    Draw.Color0Offset := Draw.FragmentStride;
    Inc(Draw.FragmentStride);
  end;
  if VaryingColor1 then
  begin
    Draw.Color1Offset := Draw.FragmentStride;
    Inc(Draw.FragmentStride);
  end;
  Result := True;
end;

procedure SelectTextureFilter(const Texture: TGXTexture; const Stage: TGXTextureStage; SX, TX, SY, TY: Double; out Filter: TGXTextureFilter; FixedCoordinates: Boolean = False);
begin
  var S, T: Double;
  if Texture.DiagonalLOD then
  begin
    S := Abs(SX) + Abs(SY);
    T := Abs(TX) + Abs(TY);
  end
  else
  begin
    S := Max(Abs(SX), Abs(SY));
    T := Max(Abs(TX), Abs(TY));
  end;
  var Footprint: Single;
  if FixedCoordinates then
    Footprint := Max(S, T) / 128
  else if (Stage.ShiftS <> 0) or (Stage.ShiftT <> 0) then
    Footprint := Max(S * Stage.ScaleS / (1 shl Stage.ShiftS), T * Stage.ScaleT / (1 shl Stage.ShiftT))
  else
    Footprint := Max(S * Stage.ScaleS, T * Stage.ScaleT);
  // The exponent gives the integer LOD. The leading fraction bits approximate log2's fractional part.
  var Bits: Cardinal;
  Move(Footprint, Bits, SizeOf(Bits));
  var LOD := Integer((Bits and $7FFFFFFF) shr 19) - 16 * 127 + Texture.LODBias;
  Filter := Default(TGXTextureFilter);
  if LOD > 0 then
    Filter.Linear := Texture.MinifyLinear
  else
    Filter.Linear := Texture.MagnifyLinear;
  if Texture.LastLevel = 0 then
    Exit;
  if LOD > Texture.MaxLOD then
    LOD := Texture.MaxLOD
  else if LOD < Texture.MinLOD then
    LOD := Texture.MinLOD;
  if Texture.MipFilter = mfNearest then
    Inc(LOD, 8);
  Filter.Level := Min(Texture.LastLevel, LOD shr 4);
  if (Texture.MipFilter = mfLinear) and (Filter.Level < Texture.LastLevel) then
    Filter.Fraction := LOD and 15;
end;

function TevRGB(Color: Cardinal): TGXTevRGB; inline;
begin
  Result[0] := Integer(Color and $FF);
  Result[1] := Integer(Color shr 8 and $FF);
  Result[2] := Integer(Color shr 16 and $FF);
end;

function TevSplat(Value: Integer): TGXTevRGB; inline;
begin
  Result[0] := Value;
  Result[1] := Value;
  Result[2] := Value;
end;

procedure TGXRaster.PrepareTev(const BP: array of Cardinal);
const
  KonstShift: array[0..3] of Byte = (16, 8, 0, 24);
  Fraction: array[0..7] of Byte = (255, 223, 191, 159, 128, 96, 64, 32);

  function KonstRegister(Index: Integer): Cardinal;
  begin
    var RedAlpha := FKonst[Index * 2];
    var GreenBlue := FKonst[Index * 2 + 1];
    Result := (RedAlpha shr 12 and $FF) shl 24 or (RedAlpha and $FF) shl 16 or
      (GreenBlue shr 12 and $FF) shl 8 or (GreenBlue and $FF);
  end;

begin
  FTevMode := tmStages;
  if (FStageCount = 1) and (FDepthTextureOp = 0) and not FIndirectActive then
  begin
    var Order := BP[$28];
    var ColorOp := BP[$C0];
    var AlphaOp := BP[$C1];
    if (Order shr 7 and 7 = 0) and (ColorOp = $8FFFA) and (AlphaOp = $8FFD0) then
    begin
      FTevMode := tmRaster;
      FTevSwap := TevSwapTable(0, BP);
      FUsesColor0 := True;
      Exit;
    end;
    if (Order and $40 <> 0) and (ColorOp = $8FFF8) and (AlphaOp and not Cardinal(15) = $8FFC0) then
    begin
      FTevMode := tmTexture;
      FTevSwap := TevSwapTable(AlphaOp shr 2 and 3, BP);
      FUsedTexCoords := 1 shl FStages[0].CoordIndex;
      Exit;
    end;
  end;

  for var Index := 0 to 3 do
  begin
    var RedAlpha := BP[$E0 + Index * 2];
    var GreenBlue := BP[$E1 + Index * 2];
    FInitialColorInputs[Index * 2, 0] := TevRegister(GreenBlue, 0);
    FInitialColorInputs[Index * 2, 1] := TevRegister(GreenBlue, 12);
    FInitialColorInputs[Index * 2, 2] := TevRegister(RedAlpha, 0);
    FInitialAlphaInputs[Index] := TevRegister(RedAlpha, 12);
    FInitialColorInputs[Index * 2 + 1] := TevSplat(FInitialAlphaInputs[Index]);
  end;
  FInitialColorInputs[12] := TevSplat(255);
  FInitialColorInputs[13] := TevSplat(128);
  FInitialColorInputs[15] := TevSplat(0);
  FInitialAlphaInputs[7] := 0;

  for var Index := 0 to FStageCount - 1 do
  begin
    var Stage: ^TGXTevStage := @FTevStages[Index];
    var Order := BP[$28 + Index div 2] shr ((Index and 1) * 12);
    var ColorOp := BP[$C0 + Index * 2];
    var AlphaOp := BP[$C1 + Index * 2];
    Stage.RasterChannel := Byte(Order shr 7 and 7);
    Stage.TextureSwap := TevSwapTable(AlphaOp shr 2 and 3, BP);
    Stage.RasterSwap := TevSwapTable(AlphaOp and 3, BP);
    Stage.Color.Control := ColorOp;
    Stage.Color.Arithmetic := DecodeTevArithmetic(ColorOp);
    Stage.Color.A := Byte(ColorOp shr 12 and 15);
    Stage.Color.B := Byte(ColorOp shr 8 and 15);
    Stage.Color.C := Byte(ColorOp shr 4 and 15);
    Stage.Color.D := Byte(ColorOp and 15);
    Stage.Color.Dest := Byte((ColorOp shr 22 and 3) * 2);
    Stage.Color.MoveD := (ColorOp and $330000 = 0) and (Stage.Color.A = 15) and
      ((Stage.Color.B = 15) or (Stage.Color.C = 15));
    Stage.Alpha.Control := AlphaOp;
    Stage.Alpha.Arithmetic := DecodeTevArithmetic(AlphaOp);
    Stage.Alpha.A := Byte(AlphaOp shr 13 and 7);
    Stage.Alpha.B := Byte(AlphaOp shr 10 and 7);
    Stage.Alpha.C := Byte(AlphaOp shr 7 and 7);
    Stage.Alpha.D := Byte(AlphaOp shr 4 and 7);
    Stage.Alpha.Dest := Byte(AlphaOp shr 22 and 3);
    Stage.Alpha.MoveD := (AlphaOp and $330000 = 0) and (Stage.Alpha.A = 7) and
      ((Stage.Alpha.B = 7) or (Stage.Alpha.C = 7));
    Stage.AlphaCompareColor := (AlphaOp and $30000 = $30000) and (AlphaOp and $300000 <> $300000);

    var Selection := BP[$F6 + Index div 2] shr ((Index and 1) * 10);
    var KColor := Integer(Selection shr 4 and 31);
    var KAlpha := Integer(Selection shr 9 and 31);
    if KColor < 8 then
      Stage.KonstColor := TevSplat(Fraction[KColor])
    else if KColor < 12 then
      Stage.KonstColor := TevSplat(0)
    else if KColor < 16 then
      Stage.KonstColor := TevRGB(KonstRegister(KColor and 3))
    else
      Stage.KonstColor := TevSplat(Integer(KonstRegister(KColor and 3) shr KonstShift[KColor div 4 - 4] and $FF));
    if KAlpha < 8 then
      Stage.KonstAlpha := Fraction[KAlpha]
    else if KAlpha >= 16 then
      Stage.KonstAlpha := Integer(KonstRegister(KAlpha and 3) shr KonstShift[KAlpha div 4 - 4] and $FF)
    else
      Stage.KonstAlpha := 0;
  end;
  FindTevInputs;

  // Stage zero modulates texture RGB by raster RGB, with raster or modulated alpha.
  // Vulkan still uses the prepared TEV stages.
  var AlphaOp := FTevStages[0].Alpha.Control and not Cardinal(15);
  if FIndirectActive or (FStageCount > 2) or not FStages[0].Enabled or
    (FTevStages[0].RasterChannel > 1) or (FTevStages[0].Color.Control <> $8F8AF) or
    ((AlphaOp <> $8FFD0) and (AlphaOp <> $8F2F0)) then
    Exit;
  if FStageCount = 1 then
  begin
    FTevMode := tmModulate;
    Exit;
  end;
  if not FStages[1].Enabled or (FTevStages[1].Alpha.Control and not Cardinal(15) <> $8FF80) then
    Exit;
  // The second stage adds texture multiplied by konst, or by the constant one.
  case FTevStages[1].Color.Control of
    $8F8C0:
      FTevAddFactor := $FFFFFF;
    $8F8E0:
      begin
        var Konst: ^TGXTevRGB := @FTevStages[1].KonstColor;
        FTevAddFactor := Cardinal(Konst^[0]) or (Cardinal(Konst^[1]) shl 8) or (Cardinal(Konst^[2]) shl 16);
      end;
  else
    Exit;
  end;
  FTevMode := tmModulateAdd;
end;

procedure TGXRaster.FindTevInputs;
var
  SampleSources: array[0..63] of ShortInt;
begin
  // Only the last stage's destinations reach the pixel pipeline. Scan backwards
  // to find every earlier register write that can contribute to those values.
  var LiveColor: Cardinal := 1 shl (FTevStages[FStageCount - 1].Color.Dest div 2);
  var LiveAlpha: Cardinal := 1 shl FTevStages[FStageCount - 1].Alpha.Dest;
  for var Index := FStageCount - 1 downto 0 do
  begin
    var Stage: ^TGXTevStage := @FTevStages[Index];
    var ColorDest: Cardinal := 1 shl (Stage.Color.Dest div 2);
    var AlphaDest: Cardinal := 1 shl Stage.Alpha.Dest;
    Stage.WriteColor := LiveColor and ColorDest <> 0;
    Stage.WriteAlpha := LiveAlpha and AlphaDest <> 0;
    LiveColor := LiveColor and not ColorDest;
    LiveAlpha := LiveAlpha and not AlphaDest;

    var ColorOperands: set of 0..15 := [];
    var AlphaOperands: set of 0..7 := [];
    if Stage.WriteColor then
    begin
      Include(ColorOperands, Stage.Color.D);
      if not Stage.Color.MoveD then
        ColorOperands := ColorOperands + [Stage.Color.A, Stage.Color.B, Stage.Color.C];
    end;
    if Stage.WriteAlpha then
    begin
      Include(AlphaOperands, Stage.Alpha.D);
      if Stage.AlphaCompareColor then
      begin
        ColorOperands := ColorOperands + [Stage.Color.A, Stage.Color.B];
        Include(AlphaOperands, Stage.Alpha.C);
      end
      else if not Stage.Alpha.MoveD then
        AlphaOperands := AlphaOperands + [Stage.Alpha.A, Stage.Alpha.B, Stage.Alpha.C];
    end;
    for var RegisterIndex := 0 to 3 do
    begin
      if RegisterIndex * 2 in ColorOperands then
        LiveColor := LiveColor or (1 shl RegisterIndex);
      if (RegisterIndex * 2 + 1 in ColorOperands) or (RegisterIndex in AlphaOperands) then
        LiveAlpha := LiveAlpha or (1 shl RegisterIndex);
    end;
    Stage.UseTexture := (8 in ColorOperands) or (9 in ColorOperands) or (4 in AlphaOperands);
    Stage.UseRaster := (10 in ColorOperands) or (11 in ColorOperands) or (5 in AlphaOperands);
    Stage.UseKonstColor := 14 in ColorOperands;
    Stage.UseKonstAlpha := 6 in AlphaOperands;
    if Stage.UseRaster then
    begin
      FUsesColor0 := FUsesColor0 or (Stage.RasterChannel = 0);
      FUsesColor1 := FUsesColor1 or (Stage.RasterChannel = 1);
    end;
  end;

  if FIndirectActive then
  begin
    // Every TEV stage can update coordinates consumed by a later stage, even without a color lookup.
    FIndirectCoordCount := 0;
    for var Index := 0 to FSamplerCount - 1 do
    begin
      var Sampler: ^TGXTextureStage := @FStages[Index];
      if Index < FStageCount then
        Sampler.Enabled := Sampler.Enabled and (FTevStages[Index].UseTexture or (Index = FDepthTextureStage))
      else if (Index < GXTevStages) or not Sampler.Enabled then
        Continue;
      var CoordMask := Cardinal(1) shl Sampler.CoordIndex;
      if FUsedTexCoords and CoordMask <> 0 then
        Continue;
      FUsedTexCoords := FUsedTexCoords or CoordMask;
      FIndirectCoordStages[FIndirectCoordCount] := Index;
      Inc(FIndirectCoordCount);
    end;
    Exit;
  end;

  FillChar(SampleSources, SizeOf(SampleSources), $FF);
  for var Index := 0 to FStageCount - 1 do
  begin
    var Sampler: ^TGXTextureStage := @FStages[Index];
    Sampler.Enabled := Sampler.Enabled and (FTevStages[Index].UseTexture or (Index = FDepthTextureStage));
    if not Sampler.Enabled then
      Continue;
    FUsedTexCoords := FUsedTexCoords or (1 shl Sampler.CoordIndex);
    var Key := Sampler.UnitIndex * 8 + Sampler.CoordIndex;
    if SampleSources[Key] < 0 then
      SampleSources[Key] := Index
    else
      Sampler.SampleSource := SampleSources[Key];
  end;
end;

function ClampTevByte(Value: Integer): Integer; inline;
begin
  if Value < 0 then
    Exit(0);
  if Value > 255 then
    Exit(255);
  Result := Value;
end;

function TevMultiplyChannel(Color, Factor: Cardinal): Cardinal; inline;
begin
  // Expanding the factor makes 255 represent unity before the TEV rounding step.
  Result := (Color * (Factor + (Factor shr 7)) + 128) shr 8;
end;

function TevMultiplyRGB(Color, Factor: Cardinal): Cardinal; inline;
begin
  Result := TevMultiplyChannel(Color and $FF, Factor and $FF) or
    (TevMultiplyChannel(Color shr 8 and $FF, Factor shr 8 and $FF) shl 8) or
    (TevMultiplyChannel(Color shr 16 and $FF, Factor shr 16 and $FF) shl 16);
end;

function TevAddRGB(Base, Overlay: Cardinal): Cardinal; inline;
begin
  Result := Cardinal(ClampTevByte((Base and $FF) + (Overlay and $FF))) or
    (Cardinal(ClampTevByte((Base shr 8 and $FF) + (Overlay shr 8 and $FF))) shl 8) or
    (Cardinal(ClampTevByte((Base shr 16 and $FF) + (Overlay shr 16 and $FF))) shl 16);
end;

function TGXRaster.Shade(const TexCoords: TGXTexCoords; Color, Color1: Cardinal; const Filters: TGXTextureFilters; Indirect: PGXIndirectCoords): Cardinal;
var
  ColorInputs: TGXTevColorInputs;
  AlphaInputs: TGXTevAlphaInputs;
  Samples: array[0..15] of Cardinal;
begin
  case FTevMode of
    tmRaster:
      Exit(ApplySwap(Color, FTevSwap));
    tmTexture:
      Exit(ApplySwap(SampleTexture(TexCoords, 0, Filters[0]), FTevSwap));
    tmModulate, tmModulateAdd:
      begin
        var Raster := Color;
        if FTevStages[0].RasterChannel = 1 then
          Raster := Color1;
        Raster := ApplySwap(Raster, FTevStages[0].RasterSwap);
        var FirstTexel := SampleTexture(TexCoords, 0, Filters[0]);
        var Texture := ApplySwap(FirstTexel, FTevStages[0].TextureSwap);
        var RGB := TevMultiplyRGB(Texture, Raster);
        var Alpha := Raster shr 24;
        if FTevStages[0].Alpha.Control and not Cardinal(15) = $8F2F0 then
          Alpha := TevMultiplyChannel(Texture shr 24, Alpha);
        if FTevMode = tmModulateAdd then
        begin
          var Texel := FirstTexel;
          if FStages[1].SampleSource = 1 then
            Texel := SampleTexture(TexCoords, 1, Filters[1]);
          Texel := ApplySwap(Texel, FTevStages[1].TextureSwap);
          RGB := TevAddRGB(RGB, TevMultiplyRGB(Texel, FTevAddFactor));
        end;
        Exit(Alpha shl 24 or RGB);
      end;
  end;

  ColorInputs := FInitialColorInputs;
  AlphaInputs := FInitialAlphaInputs;
  for var Index := 0 to FStageCount - 1 do
  begin
    var Stage: ^TGXTevStage := @FTevStages[Index];
    if Stage.UseTexture then
    begin
      var Texel: Cardinal := $FFFFFFFF;
      if Indirect <> nil then
      begin
        if FTextureGenerators = 0 then
          Texel := 0
        else if FStages[Index].Enabled then
          Texel := SampleFixedTexture(Indirect^[Index].UV, Index, Filters[Index]);
      end
      else if FStages[Index].Enabled then
      begin
        var Source := FStages[Index].SampleSource;
        if Source = Index then
          Samples[Index] := SampleTexture(TexCoords, Index, Filters[Index]);
        Texel := Samples[Source];
      end;
      Texel := ApplySwap(Texel, Stage.TextureSwap);
      AlphaInputs[4] := Integer(Texel shr 24);
      ColorInputs[8] := TevRGB(Texel);
      ColorInputs[9] := TevSplat(AlphaInputs[4]);
    end;
    if Stage.UseRaster then
    begin
      var Raster: Cardinal;
      case Stage.RasterChannel of
        0:
          Raster := Color;
        1:
          Raster := Color1;
        5, 6:
          begin
            Raster := 0;
            if Indirect <> nil then
            begin
              var Bump := Cardinal(Indirect^[Index].Bump);
              if Stage.RasterChannel = 6 then
                Bump := Bump or (Bump shr 5);
              Raster := Bump * $01010101;
            end;
          end;
      else
        Raster := 0;
      end;
      Raster := ApplySwap(Raster, Stage.RasterSwap);
      AlphaInputs[5] := Integer(Raster shr 24);
      ColorInputs[10] := TevRGB(Raster);
      ColorInputs[11] := TevSplat(AlphaInputs[5]);
    end;
    if Stage.UseKonstAlpha then
      AlphaInputs[6] := Stage.KonstAlpha;
    if Stage.UseKonstColor then
      ColorInputs[14] := Stage.KonstColor;

    var AlphaPass := False;
    if Stage.WriteAlpha and Stage.AlphaCompareColor then
      AlphaPass := TevPackedCompare(ColorInputs[Stage.Color.A], ColorInputs[Stage.Color.B], Stage.Alpha.Control);

    var RGB: TGXTevRGB;
    if Stage.WriteColor then
    begin
      var D: ^TGXTevRGB := @ColorInputs[Stage.Color.D];
      if Stage.Color.MoveD then
      begin
        RGB := D^;
        if Stage.Color.Control and $80000 <> 0 then
          for var Channel := 0 to 2 do
            RGB[Channel] := ClampTevByte(RGB[Channel]);
      end
      else
      begin
        var A: ^TGXTevRGB := @ColorInputs[Stage.Color.A];
        var B: ^TGXTevRGB := @ColorInputs[Stage.Color.B];
        var C: ^TGXTevRGB := @ColorInputs[Stage.Color.C];
        var Control := Stage.Color.Control;
        if Control and $30000 <> $30000 then
        begin
          {$IF Defined(CPUX64) and Defined(MSWINDOWS)}
          TevCalcRGB(A^, B^, C^, D^, Stage.Color.Arithmetic, RGB);
          {$ELSE}
          for var Channel := 0 to 2 do
            RGB[Channel] := TevCalc(A^[Channel] and $FF, B^[Channel] and $FF, C^[Channel] and $FF,
                D^[Channel], Stage.Color.Arithmetic);
          {$ENDIF}
        end
        else if Control and $300000 = $300000 then
        begin
          for var Channel := 0 to 2 do
            RGB[Channel] := ClampTev(D^[Channel] + (C^[Channel] and $FF) *
                Ord(TevCompare(A^[Channel] and $FF, B^[Channel] and $FF, Control)), Control);
        end
        else
        begin
          var Pass := Ord(TevPackedCompare(A^, B^, Control));
          for var Channel := 0 to 2 do
            RGB[Channel] := ClampTev(D^[Channel] + (C^[Channel] and $FF) * Pass, Control);
        end;
      end;
      ColorInputs[Stage.Color.Dest] := RGB;
    end;
    if Stage.WriteAlpha then
    begin
      var Alpha := AlphaInputs[Stage.Alpha.D];
      if Stage.Alpha.MoveD then
      begin
        if Stage.Alpha.Control and $80000 <> 0 then
          Alpha := ClampTevByte(Alpha);
      end
      else if Stage.Alpha.Control and $30000 = $30000 then
      begin
        if not Stage.AlphaCompareColor then
          AlphaPass := TevCompare(AlphaInputs[Stage.Alpha.A] and $FF, AlphaInputs[Stage.Alpha.B] and $FF,
            Stage.Alpha.Control);
        Alpha := ClampTev(Alpha + (AlphaInputs[Stage.Alpha.C] and $FF) * Ord(AlphaPass), Stage.Alpha.Control);
      end
      else
        Alpha := TevCalc(AlphaInputs[Stage.Alpha.A] and $FF, AlphaInputs[Stage.Alpha.B] and $FF,
          AlphaInputs[Stage.Alpha.C] and $FF, Alpha, Stage.Alpha.Arithmetic);
      AlphaInputs[Stage.Alpha.Dest] := Alpha;
      ColorInputs[Stage.Alpha.Dest * 2 + 1] := TevSplat(Alpha);
    end;
  end;

  var Output: ^TGXTevStage := @FTevStages[FStageCount - 1];
  var RGB: ^TGXTevRGB := @ColorInputs[Output.Color.Dest];
  // The pixel engine takes the low byte even when the last stage produced a signed result.
  Result := Cardinal(RGB^[0] and $FF) or (Cardinal(RGB^[1] and $FF) shl 8) or
    (Cardinal(RGB^[2] and $FF) shl 16) or (Cardinal(AlphaInputs[Output.Alpha.Dest] and $FF) shl 24);
end;

function ColorBlend(Source, Dest, Op: Cardinal): Cardinal;
const
  Channels = $00FF00FF;

  function Modulate(Color, Factor: Cardinal): Cardinal; inline;
  begin
    Result := (Color * (Factor + (Factor shr 7))) shr 8;
  end;

  function ModulateChannels(Color, Factor: Cardinal): Cardinal; inline;
  begin
    Result := Modulate(Color and $FF, Factor and $FF) or
      (Modulate(Color shr 8 and $FF, Factor shr 8 and $FF) shl 8) or
      (Modulate(Color shr 16 and $FF, Factor shr 16 and $FF) shl 16) or
      (Modulate(Color shr 24, Factor shr 24) shl 24);
  end;

  function SaturateBytePairs(Value: Cardinal): Cardinal; inline;
  begin
    // Each 16-bit lane is at most 510. Expand each carry bit to an 8-bit saturation mask.
    var Carry := Value and $01000100;
    Result := (Value or (Carry - (Carry shr 8))) and Channels;
  end;

begin
  if Op and 1 = 0 then
  begin
    if Op and 2 = 0 then
      Exit(Source);
    // Bits of the GX logic opcode form a truth table indexed by the two color bits.
    var Rules := Op shr 12;
    Result := 0;
    if Rules and 1 <> 0 then
      Result := Source and Dest;
    if Rules and 2 <> 0 then
      Result := Result or (Source and not Dest);
    if Rules and 4 <> 0 then
      Result := Result or (not Source and Dest);
    if Rules and 8 <> 0 then
      Result := Result or not (Source or Dest);
    Exit;
  end;
  var SourceAlpha := Integer(Source shr 24);
  var Factors := Op and $FE0;
  if (Factors = $4A0) or (Factors = $420) then
  begin
    var Weight := Cardinal(SourceAlpha + (SourceAlpha shr 7));
    var SourceRB := (Source and Channels) * Weight;
    var SourceAG := (Source shr 8 and Channels) * Weight;
    var DestRB := Dest and Channels;
    var DestAG := Dest shr 8 and Channels;
    if Factors = $4A0 then
    begin
      // The expanded alpha and its inverse add to 256, so neither lane can overflow.
      var Inverse := 256 - Weight;
      var RB := (SourceRB + DestRB * Inverse) shr 8 and Channels;
      var AG := (SourceAG + DestAG * Inverse) shr 8 and Channels;
      Exit(RB or (AG shl 8));
    end;
    // The destination factor is one. Add it after shifting so the products remain 16-bit.
    var RB := SaturateBytePairs((SourceRB shr 8 and Channels) + DestRB);
    var AG := SaturateBytePairs((SourceAG shr 8 and Channels) + DestAG);
    Exit(RB or (AG shl 8));
  end;

  case Factors of
    $040:
      Exit(ModulateChannels(Dest, Source));
    $100:
      Exit(Source);
    $120:
      Exit(SaturateBytePairs((Source and Channels) + (Dest and Channels)) or
        (SaturateBytePairs((Source shr 8 and Channels) + (Dest shr 8 and Channels)) shl 8));
    $200:
      Exit(ModulateChannels(Source, Dest));
  end;

  Result := 0;
  var DestAlpha := Integer(Dest shr 24);
  var Subtract := Op and $800 <> 0;
  for var Index := 0 to 3 do
  begin
    var S := Integer(Source shr (Index * 8) and $FF);
    var D := Integer(Dest shr (Index * 8) and $FF);
    if Subtract then
    begin
      Result := Result or (Cardinal(Max(0, D - S)) shl (Index * 8));
      Continue;
    end;
    var SF, DF: Integer;
    case Op shr 8 and 7 of
      0:
        SF := 0;
      1:
        SF := 255;
      2:
        SF := D;
      3:
        SF := 255 - D;
      4:
        SF := SourceAlpha;
      5:
        SF := 255 - SourceAlpha;
      6:
        SF := DestAlpha;
    else
      SF := 255 - DestAlpha;
    end;
    case Op shr 5 and 7 of
      0:
        DF := 0;
      1:
        DF := 255;
      2:
        DF := S;
      3:
        DF := 255 - S;
      4:
        DF := SourceAlpha;
      5:
        DF := 255 - SourceAlpha;
      6:
        DF := DestAlpha;
    else
      DF := 255 - DestAlpha;
    end;
    // Replicate each factor's high bit to extend the top of its range to 256.
    var Value := (S * (SF + (SF shr 7)) + D * (DF + (DF shr 7))) shr 8;
    Result := Result or (Cardinal(Min(Value, 255)) shl (Index * 8));
  end;
end;

function TGXRaster.ReadEFB(X, Y: Cardinal; Depth: Boolean; PixelFormat, AlphaMode, DepthFormat: Cardinal): Cardinal;
begin
  if (X >= EFBWidth) or (Y >= EFBHeight) then
    Exit(0);
  ResolveEFB(EFBTileRect(X, Y, X, Y), EFBColorPlane shl Ord(Depth));
  var Index := Y * EFBWidth + X;
  if Depth then
  begin
    Result := FDepth[Index] and DepthMask;
    if PixelFormat = 2 then
      Result := EncodeZ16(Result, DepthFormat);
    Exit;
  end;
  Result := UnpackEFBColor(FColor[Index], PixelFormat);
  case AlphaMode of
    0:
      Result := Result and $FFFFFF;
    1:
      Result := Result or $FF000000;
  end;
end;

procedure TGXRaster.WriteEFB(X, Y: Cardinal; Depth: Boolean; Value, PixelFormat, ZMode, BlendMode, DestAlpha, AlphaTest, DepthFormat: Cardinal);
begin
  if (X >= EFBWidth) or (Y >= EFBHeight) then
    Exit;
  var Mask: Cardinal := 0;
  if Depth then
  begin
    if ZMode and $10 = 0 then
      Exit;
  end
  else
  begin
    if not CompareTest(Value shr 24, AlphaTest and $FF, AlphaTest shr 8 and 7) then
      Exit;
    Mask := EFBColorMask(BlendMode, PixelFormat);
    if Mask = 0 then
      Exit;
  end;

  var Tile := EFBTileRect(X, Y, X, Y);
  var Plane := EFBColorPlane shl Ord(Depth);
  // A CPU-dirty tile may contain other pending pokes and stays with the host.
  if (FDevice <> nil) and not HasEFBTiles(Tile, Plane) and
    FDevice.PokeEFB(X, Y, Depth, Value, PixelFormat, Mask, ZMode, BlendMode, DestAlpha, DepthFormat) then
  begin
    MarkEFBTiles(Tile, 0, Plane shl EFBDevicePlaneShift);
    Exit;
  end;

  var Index := Y * EFBWidth + X;
  if Depth then
  begin
    var CompareValue := Value and DepthMask;
    ResolveEFB(Tile, EFBDepthPlane);
    var OldDepth := FDepth[Index] and DepthMask;
    if PixelFormat = 2 then
    begin
      CompareValue := CompareValue and $FFFF;
      OldDepth := EncodeZ16(OldDepth, DepthFormat);
      Value := DecodeZ16(CompareValue, DepthFormat);
    end
    else
      Value := CompareValue;
    if (ZMode and 1 = 0) or CompareTest(CompareValue, OldDepth, ZMode shr 1 and 7) then
    begin
      MarkEFBTiles(Tile, 0, EFBDepthPlane);
      FDepth[Index] := Value;
    end;
    Exit;
  end;
  ChangeEFBOnCPU(Tile, EFBColorPlane);
  var Old := FColor[Index];
  Value := ColorBlend(Value, UnpackEFBColor(Old, PixelFormat), BlendMode);
  if DestAlpha and $100 <> 0 then
    Value := (Value and $FFFFFF) or ((DestAlpha and $FF) shl 24);
  FColor[Index] := (Old and not Mask) or (PackEFBColor(Value, PixelFormat) and Mask);
end;

{$IF Defined(CPUX64) and Defined(MSWINDOWS)}
function InterpolateRGB(A, B, C: Cardinal; U, V, W: Single): Cardinal;
asm
        .       NOFRAME
  // Convert the weights to Double to match Delphi's scalar expression.
  // The fifth and sixth arguments are after the Win64 return address and shadow space.
        pxor    xmm5, xmm5
        cvtss2sd xmm3, xmm3
        unpcklpd xmm3, xmm3
        movd    xmm2, ecx
        punpcklbw xmm2, xmm5
        punpcklwd xmm2, xmm5
        cvtdq2pd xmm0, xmm2
        psrldq  xmm2, 8
        cvtdq2pd xmm1, xmm2
        mulpd   xmm0, xmm3
        mulpd   xmm1, xmm3
        cvtss2sd xmm3, dword ptr[rsp + 40]
        unpcklpd xmm3, xmm3
        movd    xmm2, edx
        punpcklbw xmm2, xmm5
        punpcklwd xmm2, xmm5
        cvtdq2pd xmm4, xmm2
        psrldq  xmm2, 8
        cvtdq2pd xmm2, xmm2
        mulpd   xmm4, xmm3
        mulpd   xmm2, xmm3
        addpd   xmm0, xmm4
        addpd   xmm1, xmm2
        cvtss2sd xmm3, dword ptr[rsp + 48]
        unpcklpd xmm3, xmm3
        movd    xmm2, r8d
        punpcklbw xmm2, xmm5
        punpcklwd xmm2, xmm5
        cvtdq2pd xmm4, xmm2
        psrldq  xmm2, 8
        cvtdq2pd xmm2, xmm2
        mulpd   xmm4, xmm3
        mulpd   xmm2, xmm3
        addpd   xmm0, xmm4
        addpd   xmm1, xmm2
        cvtpd2dq xmm0, xmm0
        cvtpd2dq xmm1, xmm1
        punpcklqdq xmm0, xmm1
        packssdw xmm0, xmm5
        packuswb xmm0, xmm5
        movd    eax, xmm0
end;
{$ELSE}

function InterpolateRGB(A, B, C: Cardinal; U, V, W: Single): Cardinal; inline;
begin
  Result := 0;
  for var I := 0 to 3 do
  begin
    var Shift := I * 8;
    var Channel := Round((A shr Shift and $FF) * U + (B shr Shift and $FF) * V +
      (C shr Shift and $FF) * W);
    Result := Result or (Cardinal(EnsureRange(Channel, 0, 255)) shl Shift);
  end;
end;
{$ENDIF}

type
  TGXDepthPlane = record
    Origin, StepB, StepC, HalfThreshold: Double;
    Numerator, FixedStepB, FixedStepC, Divisor: Int64;
  end;

procedure PrepareDepthPlane(A, B, C: Single; Area, BoundB, BoundC: Int64; out Plane: TGXDepthPlane);
begin
  Plane.Origin := A;
  Plane.StepB := Double(B) - Plane.Origin;
  Plane.StepC := Double(C) - Plane.Origin;
  Plane.Divisor := 0;
  if (Plane.StepB = 0) and (Plane.StepC = 0) then
    Exit;
  if not ((Abs(Plane.Origin) <= MaxInt) and (Abs(Plane.StepB) <= MaxInt) and
    (Abs(Plane.StepC) <= MaxInt)) then
    Exit;
  var Magnitude := Max(1.0, Max(Abs(Plane.Origin), Max(Abs(Plane.StepB), Abs(Plane.StepC))));
  var Budget := High(Int64) div (Area + BoundB + BoundC);
  if not (Magnitude < Budget) then
    Exit;
  // Use exact dyadic vertex depths when their scaled products fit in Int64 across the EFB.
  var Scale: Int64 := 256;
  while Magnitude * Scale >= Budget do
    Scale := Scale shr 1;
  var Origin := Plane.Origin * Scale;
  var StepB := Plane.StepB * Scale;
  var StepC := Plane.StepC * Scale;
  var FixedOrigin := Trunc(Origin);
  Plane.FixedStepB := Trunc(StepB);
  Plane.FixedStepC := Trunc(StepC);
  if (Origin <> FixedOrigin) or (StepB <> Plane.FixedStepB) or (StepC <> Plane.FixedStepC) then
    Exit;
  Plane.Numerator := FixedOrigin * Area;
  Plane.Divisor := Area * Scale;
  // The bound covers reciprocal and arithmetic rounding for weights in [-1, 1].
  Plane.HalfThreshold := 0.5 - Magnitude * 1.0E-14;
end;

function RoundDepthExact(const Plane: TGXDepthPlane; EdgeB, EdgeC: Int64): Cardinal;
begin
  var Numerator := Plane.Numerator + EdgeB * Plane.FixedStepB + EdgeC * Plane.FixedStepC;
  if Numerator <= 0 then
    Exit(0);
  var Integral := Numerator div Plane.Divisor;
  var Remainder := Numerator - Integral * Plane.Divisor;
  var Complement := Plane.Divisor - Remainder;
  if (Remainder > Complement) or ((Remainder = Complement) and Odd(Integral)) then
    Inc(Integral);
  Result := Cardinal(Min(Integral, Int64(DepthMask)));
end;

function InterpolateDepth(const Plane: TGXDepthPlane; V, W: Extended; EdgeB, EdgeC: Int64; Extrapolate: Boolean = False): Cardinal; inline;
begin
  // Anchor the interpolation at the first vertex so that a large common depth is added once.
  var Value := EnsureRange(Plane.Origin + V * Plane.StepB + W * Plane.StepC, 0, DepthMask);
  Result := Cardinal(Round(Value));
  // Keep the fast result away from rounding boundaries. Resolve half-steps with the exact plane.
  if (Plane.Divisor <> 0) and ((Abs(Value - Result) >= Plane.HalfThreshold) or
    (Extrapolate and ((Abs(V) > 1) or (Abs(W) > 1)))) then
    Result := RoundDepthExact(Plane, EdgeB, EdgeC);
end;

{$IF Defined(CPUX64) and Defined(MSWINDOWS)}
procedure InterpolateTextureCoordinate(const A, B, C: TGXTexCoord; PA, PB, PC: Extended; out Coord: TGXTexCoord);
asm
        .       NOFRAME
  // S and T share the divisor. Keep the scalar order of the three contributions in both lanes.
        movsd   xmm4, qword ptr[rsp + 40]
        movsd   xmm5, qword ptr[rsp + 48]
        cvtss2sd xmm0, dword ptr[rcx + 8]
        cvtss2sd xmm1, dword ptr[rdx + 8]
        cvtss2sd xmm2, dword ptr[r8 + 8]
        mulsd   xmm0, xmm3
        mulsd   xmm1, xmm4
        mulsd   xmm2, xmm5
        addsd   xmm0, xmm1
        addsd   xmm0, xmm2
        pxor    xmm1, xmm1
        ucomisd xmm0, xmm1
        jp      @@Divide
        jne     @@Divide
        mov     rax, $3FF0000000000000
        movq    xmm0, rax

@@Divide:
        unpcklpd xmm0, xmm0
        unpcklpd xmm3, xmm3
        unpcklpd xmm4, xmm4
        unpcklpd xmm5, xmm5
        cvtps2pd xmm1, qword ptr[rcx]
        cvtps2pd xmm2, qword ptr[rdx]
        mulpd   xmm1, xmm3
        mulpd   xmm2, xmm4
        addpd   xmm1, xmm2
        cvtps2pd xmm2, qword ptr[r8]
        mulpd   xmm2, xmm5
        addpd   xmm1, xmm2
        divpd   xmm1, xmm0
        cvtpd2ps xmm1, xmm1
        mov     rax, qword ptr[rsp + 56]
        movq    qword ptr[rax], xmm1
end;
{$ENDIF}

const
  TexelOffsets: array[0..7] of Single = (0, 0.0625, 0.125, 0.25, 0.5, 1, 1, 1);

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

function ProjectToEFB(var Vertex: TGXRasterVertex; const Viewport: TGXViewport): Boolean;
begin
  Result := Vertex.W > 0;
  if not Result then
    Exit;
  Vertex.W := 1 / Vertex.W;
  Vertex.X := Vertex.X * Vertex.W * Viewport[0] + Viewport[3] - 342;
  Vertex.Y := Vertex.Y * Vertex.W * Viewport[1] + Viewport[4] - 342;
  Vertex.Z := Vertex.Z * Vertex.W * Viewport[2] + Viewport[5];
end;

procedure TGXRaster.PrepareProjectedVertices(const Vertices: TArray<TGXRasterVertex>; const Viewport: TGXViewport);
begin
  // Shared vertices inside the frustum need projection only once. The clipper
  // still receives the original homogeneous coordinates on crossings.
  if Length(FProjectedVertices) < Length(Vertices) then
    SetLength(FProjectedVertices, Length(Vertices));
  for var Index := 0 to High(Vertices) do
  begin
    var Vertex: ^TGXRasterVertex := @Vertices[Index];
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
      Projected.Inside := ProjectToEFB(Projected.Vertex, Viewport);
    end;
  end;
end;

procedure TGXRaster.DrawIndexedTriangle(const Vertices: TArray<TGXRasterVertex>; A, B, C: Integer; const Viewport: TGXViewport; const BP: array of Cardinal);
begin
  if FProjectedVertices[A].Inside and FProjectedVertices[B].Inside and FProjectedVertices[C].Inside then
    DrawTriangle(FProjectedVertices[A].Vertex, FProjectedVertices[B].Vertex, FProjectedVertices[C].Vertex, BP)
  else
    DrawClippedTriangle(Vertices[A], Vertices[B], Vertices[C], Viewport, BP);
end;

procedure TGXRaster.DrawClippedTriangle(const A, B, C: TGXRasterVertex; const Viewport: TGXViewport; const BP: array of Cardinal);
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
    if not ProjectToEFB(Polygon[Index], Viewport) then
      Exit;
  for var Index := 2 to Count - 1 do
    DrawTriangle(Polygon[0], Polygon[Index - 1], Polygon[Index], BP);
end;

procedure TGXRaster.DrawLine(const A, B: TGXRasterVertex; const Viewport: TGXViewport; const BP: array of Cardinal);
begin
  var Radius := (BP[$22] and $FF) / 12;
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
  if not ProjectToEFB(Start, Viewport) or not ProjectToEFB(Finish, Viewport) then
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
  var Offset := TexelOffsets[BP[$22] shr 16 and 7];
  if Offset <> 0 then
    for var Index := 0 to 7 do
      if BP[$30 + Index * 2] and $40000 <> 0 then
      begin
        StartOpposite.TexCoords[Index].S := StartOpposite.TexCoords[Index].S + Offset;
        FinishOpposite.TexCoords[Index].S := FinishOpposite.TexCoords[Index].S + Offset;
      end;
  DrawTriangle(Start, Finish, FinishOpposite, BP, False);
  DrawTriangle(Start, FinishOpposite, StartOpposite, BP, False);
end;

procedure TGXRaster.DrawPoint(const Center: TGXRasterVertex; const Viewport: TGXViewport; const BP: array of Cardinal);
var
  Corners: array[0..3] of TGXRasterVertex;
begin
  var Radius := (BP[$22] shr 8 and $FF) / 12;
  if Radius = 0 then
    Exit;
  for var Plane := 0 to 5 do
    if ClipDistance(Center, Plane) < 0 then
      Exit;
  var Vertex := Center;
  if not ProjectToEFB(Vertex, Viewport) then
    Exit;
  var Offset := TexelOffsets[BP[$22] shr 19 and 7];
  for var I := 0 to 3 do
  begin
    var Right := I and 1 <> 0;
    var Bottom := I and 2 <> 0;
    Corners[I] := Vertex;
    Corners[I].X := Vertex.X + (2 * Ord(Right) - 1) * Radius;
    Corners[I].Y := Vertex.Y + (2 * Ord(Bottom) - 1) * Radius;
    if Offset <> 0 then
      for var Index := 0 to 7 do
        if BP[$30 + Index * 2] and $80000 <> 0 then
        begin
          Corners[I].TexCoords[Index].S := Vertex.TexCoords[Index].S + Ord(Right) * Offset;
          Corners[I].TexCoords[Index].T := Vertex.TexCoords[Index].T + Ord(Bottom) * Offset;
        end;
  end;
  DrawTriangle(Corners[0], Corners[1], Corners[3], BP, False);
  DrawTriangle(Corners[0], Corners[3], Corners[2], BP, False);
end;

function GXTriangleCount(Primitive, VertexCount: Integer): Integer;
begin
  Result := GC.GX.Primitives.GXTriangleCount(Primitive, VertexCount);
end;

procedure TGXRaster.DrawTransformedPrimitive(Primitive: Integer; const Vertices: TArray<TGXRasterVertex>; const Viewport: TGXViewport; const BP: array of Cardinal; TriangleCount: Integer);
begin
  if Primitive in [$80, $88, $98, $A0] then
    PrepareProjectedVertices(Vertices, Viewport);
  var Indices := TGXIndexGenerator.Create(Primitive, Length(Vertices));
  var A, B, C: Integer;
  case Indices.Kind of
    TGXPrimitiveKind.Triangles:
      if Primitive = $90 then
      begin
        while Indices.Next(A, B, C) do
          DrawClippedTriangle(Vertices[A], Vertices[B], Vertices[C], Viewport, BP);
      end
      else
        while Indices.Next(A, B, C) do
          DrawIndexedTriangle(Vertices, A, B, C, Viewport, BP);
    TGXPrimitiveKind.Lines:
      while Indices.Next(A, B, C) do
        DrawLine(Vertices[A], Vertices[B], Viewport, BP);
    TGXPrimitiveKind.Points:
      while Indices.Next(A, B, C) do
        DrawPoint(Vertices[A], Viewport, BP);
  end;
end;

function TGXVulkanBackend.SubmitTransformed(Primitive: Integer; const Vertices: TArray<TGXRasterVertex>; const Viewport: TGXViewport; const BP: array of Cardinal; TriangleCount: Integer): Boolean;
begin
  Result := False;
  if (Primitive in [$80, $88, $90, $98, $A0]) and CanSetupVertices(TriangleCount, Viewport) then
  begin
    var Inside := True;
    var ClipBounds: TGXClipBounds;
    ClipBounds.MinX := 1;
    ClipBounds.MinY := 1;
    ClipBounds.MaxX := -1;
    ClipBounds.MaxY := -1;
    for var Index := 0 to High(Vertices) do
    begin
      var Vertex: ^TGXRasterVertex := @Vertices[Index];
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
    Result := Inside and DrawHardwarePrimitive(Vertices, BP, Primitive, TriangleCount, Viewport, ClipBounds);
  end;
end;

function TGXVulkanBackend.SubmitPrimitive(Primitive: Integer; const Vertices: TArray<TGXRasterVertex>; const Raw: TArray<TGXRawVertex>; const Registers: TGXXFRegisters; const BP: array of Cardinal; DeferredXF, InDisplayList: Boolean; const Materialize: TGXMaterializeVertices): Boolean;
begin
  if FMeasurePixels and not FDevice.SupportsPixelMetrics then
    Exit(inherited SubmitPrimitive(Primitive, Vertices, Raw, Registers, BP, DeferredXF, InDisplayList, Materialize));
  var TriangleCount := GXTriangleCount(Primitive, Length(Vertices));
  var Expanded := Primitive in [$A8, $B0, $B8];
  var PixelFormat := BP[$43] and 7;
  var DepthOnly := (EFBColorMask(BP[$41], PixelFormat) = 0) and
    ((BP[$40] and 17 = 17) or FTrackBounds);
  var ProgrammableEFB := DepthOnly or (PixelFormat = 2) or (BP[$41] and $807 <> 0) or
    not (BP[$F3] shr 16 and $FF in [$3F, $7F, $FF, $C0]);
  // Display lists keep prepared textures stable. BP changes and EFB copies
  // flush the pending triangles before they change the state seen by a draw.
  BeginPrimitive(BP, TriangleCount, InDisplayList and not DeferredXF);
  FGeometryExpansion := Expanded;
  FProgrammableGeometry := ProgrammableEFB or FMeasurePixels or FIndirectActive or (FFog.Mode <> 0) or (FDepthTextureOp <> 0);
  if ((Expanded or FProgrammableGeometry) and (TriangleCount <> 0) and (FDevice <> nil) and FDevice.AcceptsGeometry) then
    FCollectTriangles := True;
  var Viewport: TGXViewport;
  Move(Registers[$101A], Viewport, SizeOf(Viewport));
  try
    Result := DeferredXF and DrawXFPrimitive(Raw, Registers, BP, Primitive, TriangleCount, Viewport);
    if not Result then
    begin
      if DeferredXF then
        Materialize(Length(Vertices), Registers);
      if not SubmitTransformed(Primitive, Vertices, Viewport, BP, TriangleCount) then
        DrawTransformedPrimitive(Primitive, Vertices, Viewport, BP, TriangleCount);
    end;
    EndPrimitive(BP);
  finally
    FGeometryExpansion := False;
    FProgrammableGeometry := False;
  end;
end;

function TGXRaster.SubmitPrimitive(Primitive: Integer; const Vertices: TArray<TGXRasterVertex>; const Raw: TArray<TGXRawVertex>; const Registers: TGXXFRegisters; const BP: array of Cardinal; DeferredXF, InDisplayList: Boolean; const Materialize: TGXMaterializeVertices): Boolean;
begin
  var TriangleCount := GXTriangleCount(Primitive, Length(Vertices));
  BeginPrimitive(BP, TriangleCount, False);
  var Viewport: TGXViewport;
  Move(Registers[$101A], Viewport, SizeOf(Viewport));
  if DeferredXF then
    Materialize(Length(Vertices), Registers);
  DrawTransformedPrimitive(Primitive, Vertices, Viewport, BP, TriangleCount);
  EndPrimitive(BP);
  Result := False;
end;

procedure TGXRaster.BeginPrimitive(const BP: array of Cardinal; ExpectedTriangles: Integer; BatchSmallDraws: Boolean);
begin
  {$IF Defined(GC_NATIVE_GEOMETRY) and not Defined(GC_DISABLE_GEOMETRY)}
  var Stages := Integer(BP[0] shr 10 and 15) + 1;
  // Large five-stage draws can use the direct raster setup. Retire the
  // pending triangles before they submit their own packet.
  BatchSmallDraws := BatchSmallDraws and (Stages <= SmallBatchMaxTEVStages) and
    ((Stages < 5) or (ExpectedTriangles < GXGeometryMinTriangles)) and
    (FDevice <> nil) and FDevice.AcceptsGeometry;
  if FBatchSmallDraws then
  begin
    if BatchSmallDraws then
      Exit;
    FlushSmallDraws(BP);
  end;
  {$ELSE}
  BatchSmallDraws := False;
  {$ENDIF}
  BeginDraw(BP);
  FBatchSmallDraws := BatchSmallDraws;
  FTriangleCount := 0;
  FCollectBands := False;
  {$IFDEF GC_PARALLEL_RASTER}
  // Leave device-resident draws in submission order on the Vulkan path.
  FCollectBands := (TThread.ProcessorCount >= 4) and ((FUsedTexCoords <> 0) or (FStageCount >= 4)) and
    ((FDevice = nil) or ((FStageCount >= 8) and not FPreferDeviceEFB));
  {$ENDIF}
  FCollectTriangles := FCollectBands;
  {$IF Defined(GC_NATIVE_GEOMETRY) and not Defined(GC_DISABLE_GEOMETRY)}
  FCollectTriangles := FCollectTriangles or FBatchSmallDraws or
    ((ExpectedTriangles >= GXGeometryMinTriangles) and (FDevice <> nil) and FDevice.AcceptsGeometry and
    (not FMeasurePixels or FDevice.SupportsPixelMetrics));
  {$IFDEF GC_DISABLE_GEOMETRY_EFFECTS}
  FCollectTriangles := FCollectBands or (FCollectTriangles and (FFog.Mode = 0) and
    not FIndirectActive and (FDepthTextureOp = 0));
  {$ENDIF}
  {$ENDIF}
end;

procedure TGXRaster.EndPrimitive(const BP: array of Cardinal);
begin
  if FBatchSmallDraws then
    Exit;
  FCollectTriangles := False;
  FlushTriangles(BP);
end;

procedure TGXRaster.FlushSmallDraws(const BP: array of Cardinal);
begin
  if not FBatchSmallDraws then
    Exit;
  FCollectTriangles := False;
  try
    FlushTriangles(BP);
  finally
    FBatchSmallDraws := False;
  end;
end;

procedure TGXRaster.FlushTriangles(const BP: array of Cardinal);
begin
  if (FTriangleCount > 0) and not DrawGeometry(BP) and not (FCollectBands and DrawBands(BP)) then
    for var Index := 0 to FTriangleCount - 1 do
    begin
      var Triangle: ^TTriangle := @FTriangles[Index];
      DrawRows(Triangle.A, Triangle.B, Triangle.C, BP, Triangle.ApplyCull, 0, EFBHeight - 1, 0, EFBWidth - 1);
    end;
  FTriangleCount := 0;
end;

function TGXRaster.CanSetupVertices(TriangleCount: Integer; const Viewport: TGXViewport; FullXF: Boolean): Boolean;
begin
  Result := False;
end;

function TGXRaster.CanTransformVertices(TriangleCount, Stages, VertexCount: Integer; const Registers: TGXXFRegisters; Primitive: Integer): Boolean;
begin
  Result := False;
end;

function TGXRaster.DrawXFPrimitive(const Vertices: TArray<TGXRawVertex>; const Registers: TGXXFRegisters; const BP: array of Cardinal; Primitive, TriangleCount: Integer; const Viewport: TGXViewport): Boolean;
begin
  Result := False;
end;

function TGXRaster.DrawHardwarePrimitive(const Vertices: TArray<TGXRasterVertex>; const BP: array of Cardinal; Primitive, TriangleCount: Integer; const Viewport: TGXViewport; const ClipBounds: TGXClipBounds): Boolean;
begin
  Result := False;
end;

function TGXRaster.DrawGeometry(const BP: array of Cardinal; const ClipVertices: TArray<TGXRasterVertex>; Primitive, TriangleCount: Integer; Viewport: PGXViewport; ClipBounds: PGXClipBounds; const RawVertices: TArray<TGXRawVertex>; Registers: PGXXFRegisters): Boolean;
begin
  Result := False;
end;

function TGXVulkanBackend.CanSetupVertices(TriangleCount: Integer; const Viewport: TGXViewport; FullXF: Boolean): Boolean;
begin
  {$IF Defined(GC_NATIVE_GEOMETRY) and not Defined(GC_DISABLE_GEOMETRY) and not Defined(GC_DISABLE_HARDWARE_RASTER)}
  Result := (TriangleCount > 0) and (TriangleCount <= MaxBatchTriangles) and
    ((TriangleCount >= GXGeometryMinTriangles) or (FullXF and FGeometryExpansion)) and
    (FDevice <> nil) and ((FullXF and FDevice.AcceptsFullXF) or
    (not FullXF and (FStageCount >= 5) and FDevice.AcceptsRasterSetup)) and
    (Abs(Double(Viewport[0])) + Abs(Double(Viewport[3]) - GXViewportOffset) <= 1024) and
    (Abs(Double(Viewport[1])) + Abs(Double(Viewport[4]) - GXViewportOffset) <= 1024) and
    (Abs(Double(Viewport[2])) + Abs(Double(Viewport[5])) < 1000000000);
  {$ELSE}
  Result := False;
  {$ENDIF}
end;

function TGXVulkanBackend.CanTransformVertices(TriangleCount, Stages, VertexCount: Integer; const Registers: TGXXFRegisters; Primitive: Integer): Boolean;
{$IF Defined(GC_NATIVE_GEOMETRY) and not Defined(GC_DISABLE_GEOMETRY) and not Defined(GC_DISABLE_HARDWARE_RASTER) and not Defined(GC_DISABLE_FULL_XF)}
const
  LightMask = $783C; // XF channel control light enables, low and high nibbles.

  function UsesLights(Control: Cardinal): Boolean; inline;
  begin
    Result := (Control and 2 <> 0) and (Control and LightMask <> 0);
  end;
{$ENDIF}



begin
  Result := False;
  {$IF Defined(GC_NATIVE_GEOMETRY) and not Defined(GC_DISABLE_GEOMETRY) and not Defined(GC_DISABLE_HARDWARE_RASTER) and not Defined(GC_DISABLE_FULL_XF)}
  if (TriangleCount <= 0) or (TriangleCount > MaxBatchTriangles) or
    (FDevice = nil) or not FDevice.AcceptsFullXF then
    Exit;
  if Primitive in [$A8, $B0, $B8] then
    Exit(True);
  if TriangleCount < GXGeometryMinTriangles then
    Exit;
  if (Stages >= 8) or ((Stages >= 5) and (TriangleCount >= 20)) then
    Exit(True);

  // For lighter materials, use the amount of vertex work to amortize
  // uploading XF state and dispatching transform, clip and compaction.
  var Channels := Registers[$1009] and 3;
  var Lit := (Channels <> 0) and (UsesLights(Registers[$100E]) or UsesLights(Registers[$1010]) or
    ((Channels > 1) and (UsesLights(Registers[$100F]) or UsesLights(Registers[$1011]))));
  var Generators := Registers[$103F] and 15;
  // A list of eight independent triangles already needs 24 transforms.
  // This includes expanded runs of small display-list fans and strips.
  Result := ((VertexCount >= 24) and (Lit or (Primitive = $90))) or
    ((VertexCount >= 48) and (Generators >= 2)) or ((Stages >= 4) and (VertexCount >= 64));
  {$ENDIF}
end;

function FullXFTevAlphaIsOpaque(const Draw: TGXPointDraw; StageCount: Integer; const Vertices: TArray<TGXRawVertex>; const Registers: TGXXFRegisters): Boolean;
var
  RasterOpacity: array[0..1] of ShortInt;

  function RasterAlphaIsOpaque(Channel: Integer): Boolean;
  begin
    if RasterOpacity[Channel] <> 0 then
      Exit(RasterOpacity[Channel] > 0);
    RasterOpacity[Channel] := -1;
    if Integer(Registers[$1009] and 3) > Channel then
    begin
      var Control := Registers[$1010 + Channel];
      // The unlit alpha channel selects the XF material or the vertex byte.
      if Control and 2 <> 0 then
        Exit(False);
      if Control and 1 = 0 then
      begin
        Result := Registers[$100C + Channel] and $FF = $FF;
        if Result then
          RasterOpacity[Channel] := 1;
        Exit;
      end;
    end;
    for var Index := 0 to High(Vertices) do
      if Vertices[Index].Colors[Channel] shr 24 <> $FF then
        Exit(False);
    RasterOpacity[Channel] := 1;
    Result := True;
  end;

begin
  // Only moves are tracked. An unproven TEV operation or texture alpha
  // invalidates its destination until another stage overwrites it.
  var Opaque: array[0..7] of Boolean;
  for var Index := 0 to High(Opaque) do
    Opaque[Index] := Draw.InitialAlphas[Index] = $FF;
  RasterOpacity[0] := 0;
  RasterOpacity[1] := 0;
  var Dest := 0;
  for var Index := 0 to StageCount - 1 do
  begin
    var Stage := Draw.Stages[Index];
    var Flags := Stage.Flags;
    if Flags and GXPointUseTexture <> 0 then
      Opaque[4] := False;
    if Flags and GXPointUseRaster <> 0 then
    begin
      if Flags and GXPointDynamicRaster = 0 then
        Opaque[5] := Stage.Raster shr 24 = $FF
      else
      begin
        var Selector := Stage.Raster shr 8;
        // A flat alpha byte is invariant under clipping and interpolation.
        Opaque[5] := (Selector <= 1) and (Stage.Raster shr 6 and 3 = 3) and RasterAlphaIsOpaque(Integer(Selector));
      end;
    end;
    if Flags and GXPointKonstAlpha <> 0 then
      Opaque[6] := Stage.Konst shr 24 = $FF;
    var AlphaOp := Stage.AlphaOp;
    Dest := AlphaOp shr 22 and 3;
    if Flags and GXPointWriteAlpha <> 0 then
      Opaque[Dest] := (Flags and GXPointMoveAlpha <> 0) and
        ((AlphaOp and $30000 <> $30000) or (AlphaOp and $300000 = $300000)) and
        Opaque[AlphaOp shr 4 and 7];
  end;
  Result := (StageCount <> 0) and Opaque[Dest];
end;

function TGXVulkanBackend.DrawXFPrimitive(const Vertices: TArray<TGXRawVertex>; const Registers: TGXXFRegisters; const BP: array of Cardinal; Primitive, TriangleCount: Integer; const Viewport: TGXViewport): Boolean;
begin
  Result := DrawGeometry(BP, nil, Primitive, TriangleCount, @Viewport, nil, Vertices, @Registers);
end;

function TGXVulkanBackend.DrawHardwarePrimitive(const Vertices: TArray<TGXRasterVertex>; const BP: array of Cardinal; Primitive, TriangleCount: Integer; const Viewport: TGXViewport; const ClipBounds: TGXClipBounds): Boolean;
begin
  Result := DrawGeometry(BP, Vertices, Primitive, TriangleCount, @Viewport, @ClipBounds, nil, nil);
end;

{$IF Defined(GC_NATIVE_GEOMETRY) and not Defined(GC_DISABLE_GEOMETRY)}
function TGXVulkanBackend.DrawGeometry(const BP: array of Cardinal; const ClipVertices: TArray<TGXRasterVertex>; Primitive, TriangleCount: Integer; Viewport: PGXViewport; ClipBounds: PGXClipBounds; const RawVertices: TArray<TGXRawVertex>; Registers: PGXXFRegisters): Boolean;
const
  TilesX = EFBWidth div GXGeometryTileWidth;
  TilesY = EFBHeight div GXGeometryTileHeight;
  TileCount = TilesX * TilesY;
  TileHeaderWords = 3;
type
  TTile = record
    Count, Next: Integer;
  end;

  TPacketHeader = packed record
    Tiles, FogMode, FogMagnitude, FogShift: Integer;
    FogScale, FogOffset: Double;
    FogCenter: Integer;
    FogRange: array[0..10] of Integer;
  end;

  TPacketEdge = packed record
    Origin, StepX, StepY, Minimum: Integer;
  end;
  // This is the word layout consumed by GCPointGeometry.pasm.

  TPacketTriangle = packed record
    Edges: array[0..2] of TPacketEdge;
    Left, Top, Right, Bottom: Integer;
    InvArea: Double;
    W, Z: array[0..2] of Single;
    Color, Color1: array[0..2] of Cardinal;
    DepthNumerator, DepthStepB, DepthStepC, DepthDivisor: Int64;
    AX, AY, BX, BY, CX, CY: Integer;
  end;
const
  TriangleHeaderWords = SizeOf(TPacketTriangle) div SizeOf(Integer);
var
  Bins: array[0..TileCount - 1] of TTile;
  ActiveTiles: array[0..TileCount - 1] of Integer;
  Draw: TGXPointDraw;
  ReadPlanes, WritePlanes: Byte;
  FragmentStages: array[0..7] of Integer;
  FilterSamplers: array[0..GXTevStages - 1] of Integer;
  FilterSlots: Integer;
  Filters: TGXTextureFilters;

  function PackEdge(out Edge: TPacketEdge; AX, AY, BX, BY, Winding: Integer; out Bound: Int64): Boolean;
  begin
    var DX := Int64(BX - AX) * Winding;
    var DY := Int64(BY - AY) * Winding;
    var Origin := DX * (AY - GXSampleCenter) - DY * (AX - GXSampleCenter);
    Bound := Abs(Origin) + Abs(DY) * (GXSubpixel * (EFBWidth + 1)) +
      Abs(DX) * (GXSubpixel * (EFBHeight + 1));
    Result := Bound <= MaxInt;
    if Result then
    begin
      Edge.Origin := Integer(Origin);
      Edge.StepX := Integer(DY * GXSubpixel);
      Edge.StepY := Integer(-DX * GXSubpixel);
      Edge.Minimum := Ord(not ((DY > 0) or ((DY = 0) and (DX < 0))));
    end;
  end;

  procedure PackCoordinates(const A, B, C: TGXRasterVertex; Offset: Integer);
  begin
    var Mask := FUsedTexCoords;
    var Index := 0;
    while Mask <> 0 do
    begin
      if Mask and 1 <> 0 then
      begin
        Move(A.TexCoords[Index], FGeometryPacket[Offset], SizeOf(TGXTexCoord));
        Move(B.TexCoords[Index], FGeometryPacket[Offset + 3], SizeOf(TGXTexCoord));
        Move(C.TexCoords[Index], FGeometryPacket[Offset + 6], SizeOf(TGXTexCoord));
        Inc(Offset, 9);
      end;
      Mask := Mask shr 1;
      Inc(Index);
    end;
  end;

  procedure PrepareWrite(ColorMask, DepthMode: Cardinal; out EFBWrite: TGXEFBWrite; const Tiles: TEFBTileRect);
  begin
    EFBWrite := Default(TGXEFBWrite);
    EFBWrite.State.ColorMask := ColorMask;
    EFBWrite.State.PixelFormat := BP[$43] and 7;
    EFBWrite.State.BlendMode := BP[$41];
    EFBWrite.State.DestAlpha := BP[$42];
    EFBWrite.State.AlphaTest := BP[$F3];
    EFBWrite.State.DepthMode := DepthMode;
    EFBWrite.State.DepthFormat := BP[$43] shr 3 and 7;
    EFBWrite.State.TrackBounds := Ord(FTrackBounds) * GXTrackBounds or Ord(FMeasurePixels) * GXTrackPixelMetrics;
    EFBWrite.State.EarlyDepth := Ord(BP[$43] and $40 <> 0);
    if FFog.Mode <> 0 then
      EFBWrite.State.FogColor := FFog.Color;
    if FDepthTextureOp <> 0 then
    begin
      EFBWrite.State.ZTextureControl := Cardinal(FDepthTextureOp) or (Cardinal(FDepthTextureFormat) shl 2) or
        (Cardinal(FDepthTextureStage + 1) shl 4);
      EFBWrite.State.ZTextureBias := FDepthTextureBias;
    end;
    EFBWrite.Upload := PrepareEFBTransfer(Tiles, ReadPlanes);
  end;

  procedure WritePacketHeader;
  begin
    var PacketHeader := Default(TPacketHeader);
    if FFog.Mode <> 0 then
    begin
      PacketHeader.FogMode := Integer(FFog.Mode) or (Ord(FFog.Orthographic) shl 3) or (Ord(FFog.AdjustRange) shl 4);
      PacketHeader.FogMagnitude := FFog.Magnitude;
      PacketHeader.FogShift := FFog.Shift;
      PacketHeader.FogScale := FFog.Scale;
      PacketHeader.FogOffset := FFog.Offset;
      PacketHeader.FogCenter := FFog.Center;
      if FFog.AdjustRange then
        for var Index := 0 to High(PacketHeader.FogRange) do
          PacketHeader.FogRange[Index] := FFog.Range[Index];
    end;
    Move(PacketHeader, FGeometryPacket[0], SizeOf(PacketHeader));
  end;

begin
  Result := False;
  var FullXF := RawVertices <> nil;
  var GPUSetup := (ClipVertices <> nil) or FullXF;
  if GPUSetup then
  begin
    if (Viewport = nil) or not CanSetupVertices(TriangleCount, Viewport^, FullXF) then
      Exit;
    if FullXF then
    begin
      if (Registers = nil) or not CanTransformVertices(TriangleCount, FStageCount, Length(RawVertices), Registers^, Primitive) then
        Exit;
    end
    else if ClipBounds = nil then
      Exit;
  end
  else
    TriangleCount := FTriangleCount;
  {$IFDEF GC_DISABLE_GEOMETRY_EFFECTS}
  if (FFog.Mode <> 0) or FIndirectActive or (FDepthTextureOp <> 0) then
    Exit;
  {$ENDIF}
  var PixelFormat := BP[$43] and 7;
  var BlendMode := BP[$41];
  var ColorMask := EFBColorMask(BlendMode, PixelFormat);
  var DepthMode := BP[$40];
  var DepthOnly := ColorMask = 0;
  var DeviceGeometry := FGeometryExpansion or FProgrammableGeometry or DepthOnly;
  if ((TriangleCount < GXGeometryMinTriangles) and not (FBatchSmallDraws or DeviceGeometry)) or
    (TriangleCount <= 0) or (FDevice = nil) or not FDevice.AcceptsGeometry then
    Exit;
  WritePlanes := (Ord(ColorMask <> 0) * EFBColorPlane) or (Ord(DepthMode and 17 = 17) * EFBDepthPlane);
  ReadPlanes := WritePlanes or (Ord((DepthMode and 1 <> 0) and
    ((DepthMode shr 1 and 7) in [1..6])) * EFBDepthPlane);
  if (WritePlanes = 0) and not FTrackBounds and not FMeasurePixels then
    Exit(True);
  var Scissor := Rect(0, 0, EFBWidth - 1, EFBHeight - 1);
  if BP[$21] <> 0 then
  begin
    var XOffset := Integer(BP[$59] and $1FF) * 2;
    var YOffset := Integer(BP[$59] shr 10 and $1FF) * 2;
    Scissor.Left := Max(0, Integer(BP[$20] shr 12 and $7FF) - XOffset);
    Scissor.Right := Min(EFBWidth - 1, Integer(BP[$21] shr 12 and $7FF) - XOffset);
    Scissor.Top := Max(0, Integer(BP[$20] and $7FF) - YOffset);
    Scissor.Bottom := Min(EFBHeight - 1, Integer(BP[$21] and $7FF) - YOffset);
  end;
  var Bounds := Default(TGXPointBounds);
  Bounds.StageCount := FStageCount;
  Bounds.SampleCenter := GXSampleCenter;
  FillChar(Filters, SizeOf(Filters), 0);
  var First: ^TGXRasterVertex;
  var EmptyVertex := Default(TGXRasterVertex);
  if FullXF then
    First := @EmptyVertex
  else if GPUSetup then
    First := @ClipVertices[0]
  else
    First := @FTriangles[0].A;
  if not PreparePointDraw(First^, First^, First^, 0, 0, 0, 0, 0, 0, Bounds, Draw, FragmentStages,
    Filters, [], False, FilterSamplers, FilterSlots, True) then
    Exit;
  var CoordinateCount := 0;
  var CoordinateOffsets: array[0..7] of Integer;
  for var Index := 0 to High(CoordinateOffsets) do
    if FUsedTexCoords and (1 shl Index) <> 0 then
    begin
      CoordinateOffsets[Index] := CoordinateCount;
      Inc(CoordinateCount);
    end;
  for var Index := 0 to FSamplerCount - 1 do
    if (Draw.Stages[Index].Flags and GXPointReadTexture <> 0) or
      (FIndirectActive and (FTextureGenerators <> 0) and (Index < FStageCount)) then
    begin
      var Stage: ^TGXPointStage := @Draw.Stages[Index];
      Stage.OriginS := CoordinateOffsets[Stage.OriginS and 7] or (Stage.OriginS and not 7);
    end;
  Draw.FragmentStride := 0;

  var TriangleWords := TriangleHeaderWords + CoordinateCount * 9;
  var TriangleStart := SizeOf(TPacketHeader) div SizeOf(Integer);
  if GPUSetup then
  begin
    // Input words 20..32 describe the command. The first 20 feed the fragment shader.
    const SetupHeaderWords = 33;
    var WordCount: Integer;
    var XOffset := Double(Viewport^[3]) - GXViewportOffset;
    var YOffset := Double(Viewport^[4]) - GXViewportOffset;
    var Limits: TGXClipBounds;
    var SourcePrimitiveCount := TriangleCount;
    var Margin := 1;
    if FullXF then
    begin
      WordCount := GXXFInputHeaderWords + (SizeOf(TGXXFRegisters) + Length(RawVertices) * SizeOf(TGXRawVertex)) div SizeOf(Integer);
      if Primitive in [$A8, $B0, $B8] then
      begin
        SourcePrimitiveCount := TriangleCount div 2;
        var Radius := Integer(BP[$22] and $FF);
        if Primitive = $B8 then
          Radius := Integer(BP[$22] shr 8 and $FF);
        Inc(Margin, (Radius + 11) div 12);
      end;
      var MaxRecords := SourcePrimitiveCount * GXClipFanSlots;
      if (TriangleStart + MaxRecords * (TriangleWords + 3) + SourcePrimitiveCount > GXDrawIndirectOffset) or
        (Length(RawVertices) * (SizeOf(TGXRasterVertex) div SizeOf(Integer)) > GXMaxDrawCoordinateCount) then
        Exit;
      Limits.MinX := -1;
      Limits.MinY := -1;
      Limits.MaxX := 1;
      Limits.MaxY := 1;
    end
    else
    begin
      WordCount := SetupHeaderWords + Length(ClipVertices) * (SizeOf(TGXRasterVertex) div SizeOf(Integer));
      Limits := ClipBounds^;
    end;
    if (WordCount > GXMaxDrawCoordinateCount) or (TriangleStart + TriangleCount * TriangleWords > GXMaxDrawCoordinateCount) then
      Exit;
    var X0 := Limits.MinX * Viewport^[0] + XOffset;
    var X1 := Limits.MaxX * Viewport^[0] + XOffset;
    var Y0 := Limits.MinY * Viewport^[1] + YOffset;
    var Y1 := Limits.MaxY * Viewport^[1] + YOffset;
    // Keep ownership conservative across CPU bounds and the device's single-precision projection.
    Scissor.Left := Max(Scissor.Left, Floor(Min(X0, X1)) - Margin);
    Scissor.Right := Min(Scissor.Right, Ceil(Max(X0, X1)) + Margin);
    Scissor.Top := Max(Scissor.Top, Floor(Min(Y0, Y1)) - Margin);
    Scissor.Bottom := Min(Scissor.Bottom, Ceil(Max(Y0, Y1)) + Margin);
    if (Scissor.Left > Scissor.Right) or (Scissor.Top > Scissor.Bottom) then
      Exit(True);
    // Small packets need enough shading work to amortize a setup dispatch.
    var ScreenArea := (Scissor.Right - Scissor.Left + 1) * (Scissor.Bottom - Scissor.Top + 1);
    if (FStageCount < 8) and (ScreenArea < 4096) and not DeviceGeometry then
      Exit;
    var HeaderWords := WordCount;
    if FullXF then
      HeaderWords := GXXFInputHeaderWords;
    if Length(FGeometryPacket) < HeaderWords then
      SetLength(FGeometryPacket, HeaderWords);
    WritePacketHeader;
    FGeometryPacket[0] := TriangleWords;
    FGeometryPacket[20] := SourcePrimitiveCount;
    FGeometryPacket[21] := Primitive;
    FGeometryPacket[22] := Integer(BP[0] shr 14 and 3);
    FGeometryPacket[23] := Ord((FFog.Mode <> 0) or (DepthMode and 1 <> 0));
    Move(Viewport^, FGeometryPacket[24], SizeOf(TGXViewport));
    FGeometryPacket[30] := Scissor.Left or (Scissor.Top shl 16);
    FGeometryPacket[31] := Scissor.Right or (Scissor.Bottom shl 16);
    FGeometryPacket[32] := Integer(FUsedTexCoords);
    if FullXF then
    begin
      FGeometryPacket[GXXFInputVertexCountWord] := Length(RawVertices);
      FGeometryPacket[34] := Integer(BP[$22]);
      FGeometryPacket[35] := 0;
      FGeometryPacket[36] := 0;
      for var Coord := 0 to 7 do
      begin
        if BP[$30 + Coord * 2] and $40000 <> 0 then
          FGeometryPacket[35] := FGeometryPacket[35] or (1 shl Coord);
        if BP[$30 + Coord * 2] and $80000 <> 0 then
          FGeometryPacket[36] := FGeometryPacket[36] or (1 shl Coord);
      end;
    end
    else
      Move(ClipVertices[0], FGeometryPacket[SetupHeaderWords], Length(ClipVertices) * SizeOf(TGXRasterVertex));

    Bounds.Left := Scissor.Left;
    Bounds.Top := Scissor.Top;
    Bounds.Width := Scissor.Right - Scissor.Left + 1;
    Bounds.Height := Scissor.Bottom - Scissor.Top + 1;
    var SetupWrite: TGXEFBWrite;
    var SetupTiles := EFBTileRect(Bounds.Left, Bounds.Top,
      Bounds.Left + Bounds.Width - 1, Bounds.Top + Bounds.Height - 1);
    PrepareWrite(ColorMask, DepthMode, SetupWrite, SetupTiles);
    // GX expands the two factors to 256 and 0 when source alpha is 255.
    // In that case the attachment can replace color exactly, including RGBA6 dithering.
    if FullXF and (Primitive in [$80, $88, $90, $98, $A0]) and
      (SetupWrite.State.BlendMode and GXBlendFactorsAndEquation = GXBlendSourceAlphaReplace) and
      FDevice.AcceptsAttachmentEFB then
      SetupWrite.OpaqueSource := FullXFTevAlphaIsOpaque(Draw, Bounds.StageCount, RawVertices, Registers^);
    var Batch := Default(TGXGeometryBatch);
    Batch.Pipeline := TGXGeometryPipeline.ClipCoordinates;
    var XFInput: TGXXFInput;
    if FullXF then
    begin
      Batch.Pipeline := TGXGeometryPipeline.TransformXF;
      XFInput.Registers := Registers;
      XFInput.Vertices := @RawVertices[0];
      Batch.XFInput := @XFInput;
    end;
    Batch.PacketWords := WordCount;
    Batch.TriangleVertices := SourcePrimitiveCount * 3;
    Batch.InputVertices := Length(RawVertices);
    Batch.Fog := FFog.Mode <> 0;
    Result := FDevice.SubmitGeometry(FRAM, Draw, Bounds, Batch, FGeometryPacket, FPointPixels, @SetupWrite, FTLUT, FPrimitive);
    if Result then
      MarkEFBTiles(SetupTiles, ReadPlanes, WritePlanes shl EFBDevicePlaneShift);
    Exit;
  end;

  var TriangleEnd := TriangleStart;
  var ListStart := TriangleStart + FTriangleCount * TriangleWords;
  if ListStart >= GXMaxDrawCoordinateCount then
    Exit;
  if Length(FGeometryPacket) < ListStart then
    SetLength(FGeometryPacket, ListStart);
  var TotalReferences := 0;
  var PixelWork := 0;
  var GroupCount := 0;
  var Cull := BP[0] shr 14 and 3;
  var Left := EFBWidth;
  var Top := EFBHeight;
  var Right := -1;
  var Bottom := -1;
  for var Index := 0 to FTriangleCount - 1 do
  begin
    var Triangle: ^TTriangle := @FTriangles[Index];
    var A: ^TGXRasterVertex := @Triangle.A;
    var B: ^TGXRasterVertex := @Triangle.B;
    var C: ^TGXRasterVertex := @Triangle.C;
    if (A.W = 0) or (B.W = 0) or (C.W = 0) or
      not ((Abs(A.X) + Abs(A.Y) + Abs(B.X) + Abs(B.Y) + Abs(C.X) + Abs(C.Y)) < 1000000) then
      Continue;
    var AX := Round(A.X * GXSubpixel);
    var AY := Round(A.Y * GXSubpixel);
    var BX := Round(B.X * GXSubpixel);
    var BY := Round(B.Y * GXSubpixel);
    var CX := Round(C.X * GXSubpixel);
    var CY := Round(C.Y * GXSubpixel);
    var Area := (CX - AX) * (BY - AY) - (CY - AY) * (BX - AX);
    if (Area = 0) or (Triangle.ApplyCull and
      ((Cull = 3) or ((Cull = 1) and (Area > 0)) or ((Cull = 2) and (Area < 0)))) then
      Continue;
    var X0 := Max(Scissor.Left, Floor(Min(A.X, Min(B.X, C.X))));
    var X1 := Min(Scissor.Right, Ceil(Max(A.X, Max(B.X, C.X))));
    var Y0 := Max(Scissor.Top, Floor(Min(A.Y, Min(B.Y, C.Y))));
    var Y1 := Min(Scissor.Bottom, Ceil(Max(A.Y, Max(B.Y, C.Y))));
    if (X0 > X1) or (Y0 > Y1) then
      Continue;
    var Packet: ^TPacketTriangle := @FGeometryPacket[TriangleEnd];
    var Winding := 1 - 2 * Ord(Area < 0);
    var BoundA, BoundB, BoundC: Int64;
    if not (PackEdge(Packet.Edges[0], Integer(BX), Integer(BY), Integer(CX), Integer(CY), Winding, BoundA) and
      PackEdge(Packet.Edges[1], Integer(CX), Integer(CY), Integer(AX), Integer(AY), Winding, BoundB) and
      PackEdge(Packet.Edges[2], Integer(AX), Integer(AY), Integer(BX), Integer(BY), Winding, BoundC)) then
      Exit;
    Packet.Left := X0;
    Packet.Top := Y0;
    Packet.Right := X1;
    Packet.Bottom := Y1;
    Packet.InvArea := 1 / Abs(Area);
    Packet.W[0] := A.W;
    Packet.W[1] := B.W;
    Packet.W[2] := C.W;
    Packet.Z[0] := A.Z;
    Packet.Z[1] := B.Z;
    Packet.Z[2] := C.Z;
    Packet.Color[0] := A.Color;
    Packet.Color[1] := B.Color;
    Packet.Color[2] := C.Color;
    Packet.Color1[0] := A.Color1;
    Packet.Color1[1] := B.Color1;
    Packet.Color1[2] := C.Color1;
    var Plane := Default(TGXDepthPlane);
    if (DepthMode and 1 <> 0) or (FFog.Mode <> 0) then
      PrepareDepthPlane(A.Z, B.Z, C.Z, Abs(Area), BoundB, BoundC, Plane);
    Packet.DepthNumerator := Plane.Numerator;
    Packet.DepthStepB := Plane.FixedStepB;
    Packet.DepthStepC := Plane.FixedStepC;
    Packet.DepthDivisor := Plane.Divisor;
    Packet.AX := Integer(AX);
    Packet.AY := Integer(AY);
    Packet.BX := Integer(BX);
    Packet.BY := Integer(BY);
    Packet.CX := Integer(CX);
    Packet.CY := Integer(CY);
    PackCoordinates(A^, B^, C^, TriangleEnd + TriangleHeaderWords);
    Inc(TriangleEnd, TriangleWords);
    Inc(PixelWork, (X1 - X0 + 1) * (Y1 - Y0 + 1));
    Left := Min(Left, X0);
    Right := Max(Right, X1);
    Top := Min(Top, Y0);
    Bottom := Max(Bottom, Y1);
  end;
  if TriangleEnd = TriangleStart then
    Exit(True);

  // Small materials need enough pixel work to amortize a separate packet dispatch.
  var MinimumWork := 12 * 1024;
  if FBatchSmallDraws then
    MinimumWork := SmallBatchMinPixelWork;
  var BelowWorkThreshold := (FBatchSmallDraws or (FStageCount < 5)) and (PixelWork < MinimumWork);
  var Tiles := EFBTileRect(Left, Top, Right, Bottom);
  if FBatchSmallDraws then
  begin
    // Even a single small triangle can otherwise force a fence and a device
    // readback. Keep the existing size cutoffs for host-owned EFB tiles.
    if (BelowWorkThreshold or (TriangleCount < SmallBatchMinTriangles)) and
      not HasEFBTiles(Tiles, ReadPlanes shl EFBDevicePlaneShift) then
      Exit;
  end
  else if BelowWorkThreshold and not DeviceGeometry then
    Exit;
  // The lists contain triangle offsets in the original submission order.
  Bounds.Left := Left;
  Bounds.Top := Top;
  Bounds.Width := Right - Left + 1;
  Bounds.Height := Bottom - Top + 1;
  var EFBWrite: TGXEFBWrite;
  PrepareWrite(ColorMask, DepthMode, EFBWrite, Tiles);
  WritePacketHeader;
  {$IFNDEF GC_DISABLE_HARDWARE_RASTER}
  // Prepared triangles can share the indexed arena with XF draws.
  // Leave unsupported pipeline states to the ordered tile path below.
  var Attachments := FDevice.AcceptsAttachmentEFB;
  var NativeSmall := FBatchSmallDraws and Attachments and
    (GXNativeAttachmentDepthRule(EFBWrite) >= 0);
  var PreferRaster := (FStageCount >= 8) or ((FStageCount >= 5) and (PixelWork >= 12 * 1024)) or NativeSmall;
  if (PreferRaster or (Attachments and not FTrackBounds and not FMeasurePixels)) and FDevice.AcceptsRaster then
  begin
    FGeometryPacket[0] := TriangleWords;
    var Vertices := (TriangleEnd - TriangleStart) div TriangleWords * 3;
    var HardwareDraw: TGXPointDraw;
    Move(Draw, HardwareDraw, NativeUInt(@Draw.Spans[0]) - NativeUInt(@Draw));
    HardwareDraw.AxisCount := 0;
    var Batch := Default(TGXGeometryBatch);
    Batch.Pipeline := TGXGeometryPipeline.RasterTriangles;
    Batch.PacketWords := TriangleEnd;
    Batch.TriangleVertices := Vertices;
    Batch.Fog := FFog.Mode <> 0;
    if FDevice.SubmitGeometry(FRAM, HardwareDraw, Bounds, Batch, FGeometryPacket, FPointPixels, @EFBWrite, FTLUT, FPrimitive) then
    begin
      if not PreferRaster and FBatchSmallDraws and (WritePlanes <> 0) then
      begin
        // Preserve sparse EFB ownership without building per-tile lists.
        MarkEFBTiles(Tiles, ReadPlanes, 0);
        FSmallBatchEFB := True;
        var Offset := TriangleStart;
        while Offset < TriangleEnd do
        begin
          var Packet: ^TPacketTriangle := @FGeometryPacket[Offset];
          MarkEFBTiles(EFBTileRect(Packet.Left, Packet.Top, Packet.Right, Packet.Bottom),
            0, WritePlanes shl EFBDevicePlaneShift);
          Inc(Offset, TriangleWords);
        end;
      end
      else
        MarkEFBTiles(Tiles, ReadPlanes, WritePlanes shl EFBDevicePlaneShift);
      Exit(True);
    end;
  end;
  {$ENDIF}

  FillChar(Bins, SizeOf(Bins), 0);
  var Offset := TriangleStart;
  while Offset < TriangleEnd do
  begin
    var Packet: ^TPacketTriangle := @FGeometryPacket[Offset];
    for var TileY := Packet.Top div GXGeometryTileHeight to Packet.Bottom div GXGeometryTileHeight do
      for var TileX := Packet.Left div GXGeometryTileWidth to Packet.Right div GXGeometryTileWidth do
      begin
        var Tile := TileY * TilesX + TileX;
        if Bins[Tile].Count = 0 then
        begin
          ActiveTiles[GroupCount] := Tile;
          Inc(GroupCount);
        end;
        Inc(Bins[Tile].Count);
        Inc(TotalReferences);
      end;
    if TotalReferences + GroupCount * TileHeaderWords > GXMaxDrawCoordinateCount - TriangleEnd then
      Exit;
    Inc(Offset, TriangleWords);
  end;
  FGeometryPacket[0] := TriangleEnd;
  ListStart := TriangleEnd + GroupCount * TileHeaderWords;
  if Length(FGeometryPacket) < ListStart + TotalReferences then
    SetLength(FGeometryPacket, ListStart + TotalReferences);
  var Next := ListStart;
  for var Index := 0 to GroupCount - 1 do
  begin
    var Tile := ActiveTiles[Index];
    var Header := TriangleEnd + Index * TileHeaderWords;
    FGeometryPacket[Header] := ((Tile div TilesX * GXGeometryTileHeight) shl 16) or
      (Tile mod TilesX * GXGeometryTileWidth);
    FGeometryPacket[Header + 1] := Next;
    Bins[Tile].Next := Next;
    Inc(Next, Bins[Tile].Count);
    FGeometryPacket[Header + 2] := Next;
  end;
  Offset := TriangleStart;
  while Offset < TriangleEnd do
  begin
    var Packet: ^TPacketTriangle := @FGeometryPacket[Offset];
    for var TileY := Packet.Top div GXGeometryTileHeight to Packet.Bottom div GXGeometryTileHeight do
      for var TileX := Packet.Left div GXGeometryTileWidth to Packet.Right div GXGeometryTileWidth do
      begin
        var Bin: ^TTile := @Bins[TileY * TilesX + TileX];
        FGeometryPacket[Bin.Next] := Offset;
        Inc(Bin.Next);
      end;
    Inc(Offset, TriangleWords);
  end;

  var Tiled := Default(TGXGeometryBatch);
  Tiled.Pipeline := TGXGeometryPipeline.Tiled;
  Tiled.PacketWords := Next;
  Tiled.TileGroups := GroupCount;
  Tiled.Fog := FFog.Mode <> 0;
  if not FDevice.SubmitGeometry(FRAM, Draw, Bounds, Tiled, FGeometryPacket, FPointPixels, @EFBWrite, FTLUT, FPrimitive) then
    Exit;
  if FBatchSmallDraws and (WritePlanes <> 0) then
  begin
    // The full rectangle was synchronized for shader reads, but the tiled
    // dispatch can only write the tiles listed in the geometry packet.
    MarkEFBTiles(Tiles, ReadPlanes, 0);
    FSoftwareEFBRead := False;
    FSmallBatchEFB := True;
    var DevicePlanes := WritePlanes shl EFBDevicePlaneShift;
    for var Index := 0 to GroupCount - 1 do
    begin
      var Tile := ActiveTiles[Index];
      var TileX := (Tile mod TilesX) div (EFBTileWidth div GXGeometryTileWidth);
      var TileY := (Tile div TilesX) div (EFBTileHeight div GXGeometryTileHeight);
      var Column := Cardinal(1) shl TileX;
      for var Plane := EFBDevicePlaneShift to High(FEFBTiles) do
        if DevicePlanes and (1 shl Plane) <> 0 then
          FEFBTiles[Plane, TileY] := FEFBTiles[Plane, TileY] or Column;
    end;
  end
  else
    MarkEFBTiles(Tiles, ReadPlanes, WritePlanes shl EFBDevicePlaneShift);
  Result := True;
end;
{$ELSE}

function TGXVulkanBackend.DrawGeometry(const BP: array of Cardinal; const ClipVertices: TArray<TGXRasterVertex>; Primitive, TriangleCount: Integer; Viewport: PGXViewport; ClipBounds: PGXClipBounds; const RawVertices: TArray<TGXRawVertex>; Registers: PGXXFRegisters): Boolean;
begin
  Result := False;
end;
{$ENDIF}

{$IFDEF GC_PARALLEL_RASTER}

procedure TGXRaster.BindBand(const Source: TGXRaster);
begin
  // Guest memory and prepared material inputs are immutable until all bands finish.
  // Color/depth are shared, but each band is the only writer to its rows.
  FRAM := Source.FRAM;
  FColor := Source.FColor;
  FDepth := Source.FDepth;
  FTLUT := Source.FTLUT;
  FUsedTexCoords := Source.FUsedTexCoords;
  FUsesColor0 := Source.FUsesColor0;
  FUsesColor1 := Source.FUsesColor1;
  FTextures := Source.FTextures;
  FStages := Source.FStages;
  FStageCount := Source.FStageCount;
  FSamplerCount := Source.FSamplerCount;
  FTextureGenerators := Source.FTextureGenerators;
  FIndirectActive := Source.FIndirectActive;
  FIndirectCommands := Source.FIndirectCommands;
  FIndirectStages := Source.FIndirectStages;
  FIndirectSamples := Source.FIndirectSamples;
  FIndirectSampleCount := Source.FIndirectSampleCount;
  FIndirectMatrices := Source.FIndirectMatrices;
  FIndirectDraw := Source.FIndirectDraw;
  FillChar(FIndirectOffsets, SizeOf(FIndirectOffsets), 0);
  FIndirectCoordCount := Source.FIndirectCoordCount;
  FIndirectCoordStages := Source.FIndirectCoordStages;
  FTevStages := Source.FTevStages;
  FTevMode := Source.FTevMode;
  FTevSwap := Source.FTevSwap;
  FTevAddFactor := Source.FTevAddFactor;
  FDepthTextureOp := Source.FDepthTextureOp;
  FDepthTextureFormat := Source.FDepthTextureFormat;
  FDepthTextureStage := Source.FDepthTextureStage;
  FDepthTextureBias := Source.FDepthTextureBias;
  FFog := Source.FFog;
  FInitialColorInputs := Source.FInitialColorInputs;
  FInitialAlphaInputs := Source.FInitialAlphaInputs;
  FNeedsTextureFilters := Source.FNeedsTextureFilters;
  FTrackBounds := Source.FTrackBounds;
  FMeasurePixels := Source.FMeasurePixels;
  FillChar(FPixelMetrics, SizeOf(FPixelMetrics), 0);
  FBoundingBox := Source.FBoundingBox;
  FBandTracksTiles := Source.FDevice <> nil;
  if FBandTracksTiles then
    FillChar(FEFBTiles, SizeOf(FEFBTiles), 0);
end;
{$ENDIF}

function TGXRaster.DrawBands(const BP: array of Cardinal): Boolean;
{$IFDEF GC_PARALLEL_RASTER}
const
  MinWork = 8192;
type
  TPixelWork = array[0..GXMaxDrawWidth] of Integer;
var
  RowWork, ColumnWork: TPixelWork;
  Bands: array[0..MaxRasterBands - 1] of TPixelBounds;
  DrawBP: array[0..255] of Cardinal;
{$ENDIF}
begin
  Result := False;
  {$IFDEF GC_PARALLEL_RASTER}
  if FPreferDeviceEFB then
    Exit;
  FillChar(RowWork, SizeOf(RowWork), 0);
  FillChar(ColumnWork, SizeOf(ColumnWork), 0);
  var ClipLeft := 0;
  var ClipRight := EFBWidth - 1;
  var ClipTop := 0;
  var ClipBottom := EFBHeight - 1;
  if BP[$21] <> 0 then
  begin
    var XOffset := Integer(BP[$59] and $1FF) * 2;
    var YOffset := Integer(BP[$59] shr 10 and $1FF) * 2;
    ClipLeft := Max(ClipLeft, Integer(BP[$20] shr 12 and $7FF) - XOffset);
    ClipRight := Min(ClipRight, Integer(BP[$21] shr 12 and $7FF) - XOffset);
    ClipTop := Max(ClipTop, Integer(BP[$20] and $7FF) - YOffset);
    ClipBottom := Min(ClipBottom, Integer(BP[$21] and $7FF) - YOffset);
  end;
  var FirstRow := ClipBottom + 1;
  var LastRow := ClipTop - 1;
  var LeftEdge := ClipRight + 1;
  var RightEdge := ClipLeft - 1;
  var Work: Int64 := 0;
  if Length(FTriangleBounds) < FTriangleCount then
    SetLength(FTriangleBounds, Length(FTriangles));
  for var Index := 0 to FTriangleCount - 1 do
  begin
    FTriangleBounds[Index].Top := EFBHeight;
    FTriangleBounds[Index].Bottom := -1;
    var Triangle: ^TTriangle := @FTriangles[Index];
    var A: ^TGXRasterVertex := @Triangle.A;
    var B: ^TGXRasterVertex := @Triangle.B;
    var C: ^TGXRasterVertex := @Triangle.C;
    if not ((Abs(A.X) + Abs(A.Y) + Abs(B.X) + Abs(B.Y) + Abs(C.X) + Abs(C.Y)) < 1000000) then
      Continue;
    var Left := Max(ClipLeft, Floor(Min(A.X, Min(B.X, C.X))));
    var Right := Min(ClipRight, Ceil(Max(A.X, Max(B.X, C.X))));
    var Top := Max(ClipTop, Floor(Min(A.Y, Min(B.Y, C.Y))));
    var Bottom := Min(ClipBottom, Ceil(Max(A.Y, Max(B.Y, C.Y))));
    if (Left > Right) or (Top > Bottom) then
      Continue;
    var Width := Right - Left + 1;
    var Height := Bottom - Top + 1;
    var Area := Width * Height;
    // Keep primitives with triangles eligible for device shading on their usual path.
    if (FDevice <> nil) and (((Width >= 17) and (Area >= 32768)) or
      (FIndirectActive and (Area >= 1024))) then
      Exit;
    FTriangleBounds[Index].Left := Left;
    FTriangleBounds[Index].Right := Right;
    FTriangleBounds[Index].Top := Top;
    FTriangleBounds[Index].Bottom := Bottom;
    FirstRow := Min(FirstRow, Top);
    LastRow := Max(LastRow, Bottom);
    LeftEdge := Min(LeftEdge, Left);
    RightEdge := Max(RightEdge, Right);
    Inc(RowWork[Top], Width);
    Dec(RowWork[Bottom + 1], Width);
    Inc(ColumnWork[Left], Height);
    Dec(ColumnWork[Right + 1], Height);
    Inc(Work, Area);
  end;
  var BandCount := Integer(Min(Work * FStageCount div MinWork, MaxRasterBands));
  var SplitColumns := RightEdge - LeftEdge > 2 * (LastRow - FirstRow);
  var First := FirstRow;
  var Last := LastRow;
  var PixelWork: ^TPixelWork := @RowWork;
  if SplitColumns then
  begin
    First := LeftEdge;
    Last := RightEdge;
    PixelWork := @ColumnWork;
  end;
  BandCount := Min(BandCount, (Last - First + 1) div 4);
  if BandCount < 2 then
    Exit;
  var Tiles := EFBTileRect(LeftEdge, FirstRow, RightEdge, LastRow);
  var Planes := EFBColorPlane or EFBDepthPlane;
  if FDevice <> nil then
  begin
    if HasEFBTiles(Tiles, Planes shl EFBDevicePlaneShift) then
      Exit;
    if not FTexturesPrepared and (FTevMode <> tmRaster) then
      PrepareDecodedTextures;
  end;

  // Split by projected pixel work, using whole 2x2 quad rows.
  var Band := 0;
  var LineWork := 0;
  var WorkDone: Int64 := 0;
  var Start := First;
  for var Position := First to Last do
  begin
    Inc(LineWork, PixelWork^[Position]);
    Inc(WorkDone, LineWork);
    if (Position <> Last) and ((Band + 1 >= BandCount) or not Odd(Position) or
      (WorkDone * BandCount < Work * (Band + 1))) then
      Continue;
    if SplitColumns then
    begin
      Bands[Band].Left := Start;
      Bands[Band].Right := Position;
      Bands[Band].Top := FirstRow;
      Bands[Band].Bottom := LastRow;
    end
    else
    begin
      Bands[Band].Left := LeftEdge;
      Bands[Band].Right := RightEdge;
      Bands[Band].Top := Start;
      Bands[Band].Bottom := Position;
    end;
    Inc(Band);
    Start := Position + 1;
  end;
  BandCount := Band;
  if BandCount < 2 then
    Exit;
  for var Index := 0 to BandCount - 1 do
  begin
    if FBands[Index] = nil then
      FBands[Index] := TGXRaster.CreateBand;
    FBands[Index].BindBand(Self);
  end;
  Move(BP[0], DrawBP[0], SizeOf(DrawBP));
  var ExceptionMask := GetExceptionMask;
  var RoundMode := GetRoundMode;
  var RenderBand: TProc<Integer> :=
    procedure(Index: Integer)
    begin
      var SavedMask := GetExceptionMask;
      var SavedRound := GetRoundMode;
      SetExceptionMask(ExceptionMask);
      SetRoundMode(RoundMode);
      try
        var Worker := FBands[Index];
        var Bounds := Bands[Index];
        for var Primitive := 0 to FTriangleCount - 1 do
        begin
          var TriangleBounds := FTriangleBounds[Primitive];
          if (TriangleBounds.Top <= Bounds.Bottom) and (TriangleBounds.Bottom >= Bounds.Top) and
            (TriangleBounds.Left <= Bounds.Right) and (TriangleBounds.Right >= Bounds.Left) then
          begin
            var Triangle: ^TTriangle := @FTriangles[Primitive];
            Worker.DrawRows(Triangle.A, Triangle.B, Triangle.C, DrawBP, Triangle.ApplyCull,
              Bounds.Top, Bounds.Bottom, Bounds.Left, Bounds.Right);
          end;
        end;
      finally
        SetRoundMode(SavedRound);
        SetExceptionMask(SavedMask);
      end;
    end;
  TParallel.for (0, BandCount - 1, RenderBand);
  if FMeasurePixels then
    for var Index := 0 to BandCount - 1 do
      for var Metric := Low(TGXPixelMetric) to High(TGXPixelMetric) do
        Inc(FPixelMetrics[Metric], FBands[Index].FPixelMetrics[Metric]);
  if FTrackBounds then
    for var Index := 0 to BandCount - 1 do
    begin
      var Bounds := FBands[Index].FBoundingBox;
      FBoundingBox[0] := Min(FBoundingBox[0], Bounds[0]);
      FBoundingBox[1] := Max(FBoundingBox[1], Bounds[1]);
      FBoundingBox[2] := Min(FBoundingBox[2], Bounds[2]);
      FBoundingBox[3] := Max(FBoundingBox[3], Bounds[3]);
    end;
  if FDevice <> nil then
  begin
    var Columns := EFBTileColumns(Tiles.Left, Tiles.Right);
    for var Index := 0 to BandCount - 1 do
      for var Plane := Low(FEFBTiles) to High(FEFBTiles) do
        for var Y := Tiles.Top to Tiles.Bottom do
          FEFBTiles[Plane, Y] := FEFBTiles[Plane, Y] or
            (FBands[Index].FEFBTiles[Plane, Y] and Columns);
  end;
  Result := True;
  {$ENDIF}
end;

procedure TGXRaster.DrawTriangle(const A, B, C: TGXRasterVertex; const BP: array of Cardinal; ApplyCull: Boolean);
begin
  if not FCollectTriangles then
  begin
    DrawRows(A, B, C, BP, ApplyCull, 0, EFBHeight - 1, 0, EFBWidth - 1);
    Exit;
  end;
  var TriangleLimit := MaxBatchTriangles;
  if FBatchSmallDraws then
    TriangleLimit := SmallBatchTriangles;
  if FTriangleCount = TriangleLimit then
    FlushTriangles(BP);
  if FTriangleCount = Length(FTriangles) then
    SetLength(FTriangles, Max(64, FTriangleCount * 2));
  var Triangle: ^TTriangle := @FTriangles[FTriangleCount];
  Triangle.A := A;
  Triangle.B := B;
  Triangle.C := C;
  Triangle.ApplyCull := ApplyCull;
  Inc(FTriangleCount);
end;

procedure TGXRaster.DrawRows(const A, B, C: TGXRasterVertex; const BP: array of Cardinal; ApplyCull: Boolean; FirstRow, LastRow, FirstColumn, LastColumn: Integer);
const
  Subpixel = GXSubpixel;
  SampleCenter = GXSampleCenter;
  MaxEFBEmptyCheckArea = 256;
  MinIndirectBoundsArea = 1024;
  MinPackedFragments = 128;
  MinIndirectFragments = 512;
  MinDynamicMipFragments = 8192;
  MinDynamicMipMigrationFragments = 32768;
  MinIndirectMigrationFragments = 2048;
type
  TEdge = record
    DX, DY: Int64;
    Origin: Int64;
    Bias: Integer;
  end;

  TProjectiveCoord = record
    S, T, Q: Double;
  end;

  TTexturePlane = record
    Origin, StepX, StepY: TProjectiveCoord;
    Affine: Boolean;
  end;

  TFootprint = record
    SX, TX, SY, TY: Double;
  end;
var
  TexCoords: TGXTexCoords;
  Edges: array[0..2] of TEdge;
  Draw: TGXPointDraw;
  Planes: array[0..7] of TTexturePlane;
  DefaultFilters: TGXTextureFilters;
  QuadFilters: array[0..EFBWidth div 2 - 1] of TGXTextureFilters;
  QuadRows: array[0..EFBWidth div 2 - 1] of SmallInt;
  DynamicStages: TGXSamplerSet;
  DynamicSamplers: array[0..GXTextureStages - 1] of Byte;
  ModifiedSamplers: array[0..GXTevStages - 1] of Byte;
  DynamicCount, ModifiedCount: Integer;
  FiltersPrepared: Boolean;
  Indirect: TGXIndirectCoords;
  InvArea: Extended;
  DepthPlane: TGXDepthPlane;
  AX, AY, BX, BY, CX, CY: Integer;
  OriginX, OriginY: Double;
  FogLeft, FogTop, FogRight, FogBottom, DepthSample: Integer;

  procedure SetEdge(out Edge: TEdge; AX, AY, BX, BY, Winding: Integer);
  begin
    Edge.DX := (Int64(BX) - AX) * Winding;
    Edge.DY := (Int64(BY) - AY) * Winding;
    Edge.Origin := Edge.DX * AY - Edge.DY * AX;
    Edge.Bias := -1;
    if (Edge.DY > 0) or ((Edge.DY = 0) and (Edge.DX < 0)) then
      Edge.Bias := 0;
  end;

  function ClipSpan(Value, Step: Int64; var First, Last: Integer): Boolean; inline;
  begin
    if Value + Step * First < 0 then
    begin
      if (Step <= 0) or (Value + Step * Last < 0) then
        Exit(False);
      First := Integer((Step - 1 - Value) div Step);
    end
    else if (Step < 0) and (Value + Step * Last < 0) then
      Last := Integer(Value div  - Step);
    Result := True;
  end;

  function SampleEdge(const Edge: TEdge; X, Y: Integer): Int64; inline;
  begin
    Result := Edge.Origin + Edge.DY * X - Edge.DX * Y;
  end;

  procedure InterpolateCoord(const VA, VB, VC: TGXRasterVertex; PA, PB, PC: Extended; Index: Integer; out Coord: TGXTexCoord); inline;
  begin
    {$IF Defined(CPUX64) and Defined(MSWINDOWS)}
    InterpolateTextureCoordinate(VA.TexCoords[Index], VB.TexCoords[Index], VC.TexCoords[Index], PA, PB, PC, Coord);
    {$ELSE}
    var Q := PA * VA.TexCoords[Index].Q + PB * VB.TexCoords[Index].Q + PC * VC.TexCoords[Index].Q;
    if Q = 0 then
      Q := 1;
    Coord.S := (PA * VA.TexCoords[Index].S + PB * VB.TexCoords[Index].S + PC * VC.TexCoords[Index].S) / Q;
    Coord.T := (PA * VA.TexCoords[Index].T + PB * VB.TexCoords[Index].T + PC * VC.TexCoords[Index].T) / Q;
    {$ENDIF}
  end;

  procedure InterpolateCoords(const VA, VB, VC: TGXRasterVertex; PA, PB, PC: Extended; Mask: Cardinal; var Coords: TGXTexCoords); inline;
  begin
    var Index := 0;
    while Mask <> 0 do
    begin
      if Mask and 1 <> 0 then
        InterpolateCoord(VA, VB, VC, PA, PB, PC, Index, Coords[Index]);
      Inc(Index);
      Mask := Mask shr 1;
    end;
  end;

  procedure SetGradient(Index: Integer; BX, CX, BY, CY: Double);
  begin
    var Plane: ^TTexturePlane := @Planes[Index];
    var SA := A.TexCoords[Index].S * A.W;
    var TA := A.TexCoords[Index].T * A.W;
    var QA := A.TexCoords[Index].Q * A.W;
    var SB := B.TexCoords[Index].S * B.W - SA;
    var TB := B.TexCoords[Index].T * B.W - TA;
    var QB := B.TexCoords[Index].Q * B.W - QA;
    var SC := C.TexCoords[Index].S * C.W - SA;
    var TC := C.TexCoords[Index].T * C.W - TA;
    var QC := C.TexCoords[Index].Q * C.W - QA;
    Plane.Origin.S := SA;
    Plane.Origin.T := TA;
    Plane.Origin.Q := QA;
    Plane.StepX.S := SB * BX + SC * CX;
    Plane.StepX.T := TB * BX + TC * CX;
    Plane.StepX.Q := QB * BX + QC * CX;
    Plane.StepY.S := SB * BY + SC * CY;
    Plane.StepY.T := TB * BY + TC * CY;
    Plane.StepY.Q := QB * BY + QC * CY;
    Plane.Affine := (QB = 0) and (QC = 0);
  end;

  function ReciprocalQ(Q: Double): Double; inline;
  begin
    if Q = 0 then
      Exit(1);
    Result := 1 / Q;
  end;

  procedure PrepareTextureFilters;
  begin
    if FiltersPrepared then
      Exit;
    FiltersPrepared := True;
    DefaultFilters := Default(TGXTextureFilters);
    DynamicStages := [];
    DynamicCount := 0;
    ModifiedCount := 0;
    var Prepared: set of 0..7 := [];
    for var Index := 0 to FSamplerCount - 1 do
    begin
      var Stage: ^TGXTextureStage := @FStages[Index];
      if not Stage.Enabled or (Stage.SampleSource <> Index) then
        Continue;
      var Texture: ^TGXTexture := @FTextures[Stage.UnitIndex];
      DefaultFilters[Index].Linear := Texture.MagnifyLinear;
      if (Texture.TileWidth = 0) or
        ((Texture.LastLevel = 0) and (Texture.MagnifyLinear = Texture.MinifyLinear)) then
        Continue;
      if FIndirectActive and (Index < FStageCount) then
      begin
        var Command := FIndirectCommands[Index];
        if (Command and $80000 = 0) and (Command and $17E600 <> 0) then
        begin
          ModifiedSamplers[ModifiedCount] := Index;
          Inc(ModifiedCount);
          Continue;
        end;
      end;
      if (Texture.LastLevel > 0) and (Texture.MinLOD = Texture.MaxLOD) and
        (Texture.MagnifyLinear = Texture.MinifyLinear) then
      begin
        SelectTextureFilter(Texture^, Stage^, 0, 0, 0, 0, DefaultFilters[Index]);
        Continue;
      end;
      var Coord := Stage.CoordIndex;
      if not (Coord in Prepared) then
      begin
        Include(Prepared, Coord);
        SetGradient(Coord, Edges[1].DY * Subpixel * InvArea, Edges[2].DY * Subpixel * InvArea,
          -Edges[1].DX * Subpixel * InvArea, -Edges[2].DX * Subpixel * InvArea);
      end;
      var Plane: ^TTexturePlane := @Planes[Coord];
      if Plane.Affine then
      begin
        var Scale := ReciprocalQ(Plane.Origin.Q);
        SelectTextureFilter(Texture^, Stage^, Plane.StepX.S * Scale, Plane.StepX.T * Scale,
          Plane.StepY.S * Scale, Plane.StepY.T * Scale, DefaultFilters[Index]);
      end
      else
      begin
        Include(DynamicStages, Index);
        DynamicSamplers[DynamicCount] := Index;
        Inc(DynamicCount);
      end;
    end;
  end;

  procedure SetQuadFilters(QuadX, QuadY: Integer; InvArea: Extended; out Filters: TGXTextureFilters);
  var
    Footprints: array[0..7] of TFootprint;
    BaseUV, RightUV, BelowUV: TGXIndirectCoords;

    procedure ModifiedUV(X, Y: Integer; out Coordinates: TGXIndirectCoords);
    var
      Coords: TGXTexCoords;
    begin
      var PX := X * Subpixel + SampleCenter;
      var PY := Y * Subpixel + SampleCenter;
      InterpolateCoords(A, B, C, SampleEdge(Edges[0], PX, PY) * InvArea * A.W,
        SampleEdge(Edges[1], PX, PY) * InvArea * B.W, SampleEdge(Edges[2], PX, PY) * InvArea * C.W,
        FUsedTexCoords, Coords);
      IndirectCoordinates(Coords, Filters, Coordinates);
    end;

  begin
    Filters := DefaultFilters;
    var Prepared: set of 0..7 := [];
    var X := QuadX + OriginX;
    var Y := QuadY + OriginY;
    for var Sampler := 0 to DynamicCount - 1 do
    begin
      var Index := DynamicSamplers[Sampler];
      var Stage: ^TGXTextureStage := @FStages[Index];
      var Coord := Stage.CoordIndex;
      var Delta: ^TFootprint := @Footprints[Coord];
      if not (Coord in Prepared) then
      begin
        Include(Prepared, Coord);
        var Plane: ^TTexturePlane := @Planes[Coord];
        var S := Plane.Origin.S + X * Plane.StepX.S + Y * Plane.StepY.S;
        var T := Plane.Origin.T + X * Plane.StepX.T + Y * Plane.StepY.T;
        var Q := Plane.Origin.Q + X * Plane.StepX.Q + Y * Plane.StepY.Q;
        var Base := ReciprocalQ(Q);
        var NextX := ReciprocalQ(Q + Plane.StepX.Q);
        var NextY := ReciprocalQ(Q + Plane.StepY.Q);
        Delta.SX := (S + Plane.StepX.S) * NextX - S * Base;
        Delta.TX := (T + Plane.StepX.T) * NextX - T * Base;
        Delta.SY := (S + Plane.StepY.S) * NextY - S * Base;
        Delta.TY := (T + Plane.StepY.T) * NextY - T * Base;
      end;
      SelectTextureFilter(FTextures[Stage.UnitIndex], Stage^, Delta.SX, Delta.TX, Delta.SY,
        Delta.TY, Filters[Index]);
    end;
    if ModifiedCount <> 0 then
    begin
      // The offset maps use the original footprint. Their three samples determine the direct LOD.
      ModifiedUV(QuadX, QuadY, BaseUV);
      ModifiedUV(QuadX + 1, QuadY, RightUV);
      ModifiedUV(QuadX, QuadY + 1, BelowUV);
      for var Sampler := 0 to ModifiedCount - 1 do
      begin
        var Index := ModifiedSamplers[Sampler];
        var Stage: ^TGXTextureStage := @FStages[Index];
        SelectTextureFilter(FTextures[Stage.UnitIndex], Stage^,
          RightUV[Index].UV.S - BaseUV[Index].UV.S, RightUV[Index].UV.T - BaseUV[Index].UV.T,
          BelowUV[Index].UV.S - BaseUV[Index].UV.S, BelowUV[Index].UV.T - BaseUV[Index].UV.T,
          Filters[Index], True);
      end;
    end;
  end;

  function ClipEdges(EdgeU, EdgeV, EdgeW, StepU, StepV, StepW: Int64; var First, Last: Integer): Boolean;
  begin
    Result := ClipSpan(EdgeU + Edges[0].Bias, StepU, First, Last) and
      ClipSpan(EdgeV + Edges[1].Bias, StepV, First, Last) and
      ClipSpan(EdgeW + Edges[2].Bias, StepW, First, Last);
  end;

  function HasCoveredSamples(Left, Top, Right, Bottom: Integer): Boolean;
  begin
    if Left > Right then
      Exit(False);
    var SampleX := Left * Subpixel + SampleCenter;
    var StepU := Edges[0].DY * Subpixel;
    var StepV := Edges[1].DY * Subpixel;
    var StepW := Edges[2].DY * Subpixel;
    for var Y := Top to Bottom do
    begin
      var SampleY := Y * Subpixel + SampleCenter;
      var First := 0;
      var Last := Right - Left;
      if ClipEdges(SampleEdge(Edges[0], SampleX, SampleY), SampleEdge(Edges[1], SampleX, SampleY),
        SampleEdge(Edges[2], SampleX, SampleY), StepU, StepV, StepW, First, Last) and (First <= Last) then
        Exit(True);
    end;
    Result := False;
  end;

  function DepthAt(X, Y: Integer; InvArea: Extended): Cardinal;
  begin
    var EdgeB := SampleEdge(Edges[1], X, Y);
    var EdgeC := SampleEdge(Edges[2], X, Y);
    Result := InterpolateDepth(DepthPlane, EdgeB * InvArea, EdgeC * InvArea, EdgeB, EdgeC, True);
  end;

  function DepthEdgeBound(const Edge: TEdge): Int64; inline;
  begin
    // Fog and Z-texture add may sample at the center of the outermost 2x2 quad.
    Result := Abs(Edge.Origin) + Abs(Edge.DY) * ((EFBWidth + 1) * Subpixel) +
      Abs(Edge.DX) * ((EFBHeight + 1) * Subpixel);
  end;

  function CoversPixel(X, Y: Integer): Boolean;
  begin
    if (X < FogLeft) or (X > FogRight) or (Y < FogTop) or (Y > FogBottom) then
      Exit(False);
    var SX := X * Subpixel + SampleCenter;
    var SY := Y * Subpixel + SampleCenter;
    for var Index := 0 to 2 do
      if SampleEdge(Edges[Index], SX, SY) + Edges[Index].Bias < 0 then
        Exit(False);
    Result := True;
  end;

  procedure FogSample(RefX, RefY, Coverage: Integer; out SX, SY: Integer); inline;
  const
    // Choose the first covered pixel, or the one adjoining both others for three covered pixels.
    // With four covered pixels the reference is the center of the quad.
    SamplePixel: array[0..15] of Byte = (0, 0, 1, 0, 2, 0, 1, 0, 3, 0, 1, 1, 2, 2, 3, 4);
  begin
    var Selected := SamplePixel[Coverage];
    if Selected = 4 then
    begin
      SX := RefX + Subpixel div 2;
      SY := RefY + Subpixel div 2;
    end
    else
    begin
      SX := RefX + (Selected and 1) * Subpixel;
      SY := RefY + (Selected shr 1) * Subpixel;
    end;
  end;

  function QuadFogWeight(X, Y, DepthStage: Integer; HasZTexture: Boolean; const Filters: TGXTextureFilters; InvArea: Extended): Integer;
  var
    DepthCoords: TGXTexCoords;
  begin
    var QuadX := X and not 1;
    var QuadY := Y and not 1;
    var Quad: ^TGXFogQuad := @FFogQuads[QuadX shr 1];
    if Quad.Row = QuadY then
      Exit(Quad.Weight);

    var Coverage := 0;
    for var Pixel := 0 to 3 do
      if CoversPixel(QuadX + (Pixel and 1), QuadY + (Pixel shr 1)) then
        Coverage := Coverage or (1 shl Pixel);
    var RefX := QuadX * Subpixel + SampleCenter;
    var RefY := QuadY * Subpixel + SampleCenter;
    var SX, SY: Integer;
    FogSample(RefX, RefY, Coverage, SX, SY);

    var Depth: Cardinal := DepthMask;
    if HasZTexture then
    begin
      var RefDepth: Cardinal := 0;
      if FDepthTextureOp = 1 then
        RefDepth := DepthAt(RefX + Subpixel div 2, RefY + Subpixel div 2, InvArea);
      // Fog takes the minimum modified depth in a textured Z quad.
      if DepthStage < 0 then
        Depth := TextureDepth(RefDepth, DepthCoords, DepthStage, Filters)
      else
      begin
        var Coord := FStages[DepthStage].CoordIndex;
        for var Pixel := 0 to 3 do
          if Coverage and (1 shl Pixel) <> 0 then
          begin
            var PX := RefX + (Pixel and 1) * Subpixel;
            var PY := RefY + (Pixel shr 1) * Subpixel;
            var PA := SampleEdge(Edges[0], PX, PY) * InvArea * A.W;
            var PB := SampleEdge(Edges[1], PX, PY) * InvArea * B.W;
            var PC := SampleEdge(Edges[2], PX, PY) * InvArea * C.W;
            if FIndirectActive then
              InterpolateCoords(A, B, C, PA, PB, PC, FUsedTexCoords, DepthCoords)
            else
              InterpolateCoord(A, B, C, PA, PB, PC, Coord, DepthCoords[Coord]);
            Depth := Min(Depth, TextureDepth(RefDepth, DepthCoords, DepthStage, Filters));
          end;
      end;
    end
    else
      Depth := DepthAt(SX, SY, InvArea);
    Result := FogWeight(Depth, SX);
    Quad.Weight := Result;
    Quad.Row := QuadY;
  end;

  function PrepareDeviceDepth(const Bounds: TGXPointBounds; out DevicePlane: TGXEFBDepthPlane): Boolean;
  begin
    if (DepthPlane.Divisor = 0) or (DepthPlane.Divisor > High(Int64) div (DepthMask + 1)) or
      not FDevice.SupportsDepthPlane then
      Exit(False);
    var X := Bounds.Left * Subpixel + SampleCenter;
    var Y := Bounds.Top * Subpixel + SampleCenter;
    var Origin := DepthPlane.Numerator + SampleEdge(Edges[1], X, Y) * DepthPlane.FixedStepB +
      SampleEdge(Edges[2], X, Y) * DepthPlane.FixedStepC;
    var StepX := Subpixel * (Edges[1].DY * DepthPlane.FixedStepB + Edges[2].DY * DepthPlane.FixedStepC);
    var StepY := -Subpixel * (Edges[1].DX * DepthPlane.FixedStepB + Edges[2].DX * DepthPlane.FixedStepC);
    // Keep the rebased plane within signed range even when its terms cancel.
    var Bound := Abs(Double(Origin)) + Abs(Double(StepX)) * (Bounds.Width - 1) +
      Abs(Double(StepY)) * (Bounds.Height - 1);
    if Bound >= 4611686018427387904.0 then
      Exit(False);
    DevicePlane.OriginLow := Cardinal(Origin);
    DevicePlane.OriginHigh := Cardinal(UInt64(Origin) shr 32);
    DevicePlane.StepXLow := Cardinal(StepX);
    DevicePlane.StepXHigh := Cardinal(UInt64(StepX) shr 32);
    DevicePlane.StepYLow := Cardinal(StepY);
    DevicePlane.StepYHigh := Cardinal(UInt64(StepY) shr 32);
    DevicePlane.DivisorLow := Cardinal(DepthPlane.Divisor);
    DevicePlane.DivisorHigh := Cardinal(UInt64(DepthPlane.Divisor) shr 32);
    var Reciprocal: Single := 1 / DepthPlane.Divisor;
    Move(Reciprocal, DevicePlane.ReciprocalBits, SizeOf(Reciprocal));
    Result := True;
  end;

  function TryVulkanShade(const Bounds: TGXPointBounds; const Tiles: TEFBTileRect; ReadPlanes: Byte; out Draw: TGXPointDraw; EFBWrite: PGXEFBWrite; out DynamicFiltering: Boolean; VaryingDepth: Boolean = False; AllowPacked: Boolean = True): Boolean;
  type
    TMipInterval = record
      First, Last, Filter: Integer;
      Uniform: Boolean;
    end;
  var
    FragmentStages: array[0..7] of Integer;
    FilterSamplers: array[0..GXTevStages - 1] of Integer;
    SamplerMip: array[0..GXTevStages - 1] of TMipInterval;
    Biases: array[0..7] of TGXFixedCoord;

    function EstimateBias(const Stage: TGXTextureStage; out Bias: TGXFixedCoord): Boolean;

      function VertexUV(const Vertex: TGXTexCoord; out UV: TGXFixedCoord): Boolean;
      begin
        var S := Double(Vertex.S) / Vertex.Q;
        var T := Double(Vertex.T) / Vertex.Q;
        Result := (Abs(S) < 10000000) and (Abs(T) < 10000000);
        if Result then
        begin
          UV.S := FixedTexAxis(Single(S), Stage.ScaleS);
          UV.T := FixedTexAxis(Single(T), Stage.ScaleT);
        end;
      end;

    begin
      var UV0 := A.TexCoords[Stage.CoordIndex];
      var UV1 := B.TexCoords[Stage.CoordIndex];
      var UV2 := C.TexCoords[Stage.CoordIndex];
      if not (((UV0.Q > 0) and (UV1.Q > 0) and (UV2.Q > 0)) or
        ((UV0.Q < 0) and (UV1.Q < 0) and (UV2.Q < 0))) then
        Exit(False);
      var P0, P1, P2: TGXFixedCoord;
      if not (VertexUV(UV0, P0) and VertexUV(UV1, P1) and VertexUV(UV2, P2)) then
        Exit(False);
      // The vertices give an initial bias. Check the actual interpolated values before uploading them.
      Bias.S := Min(P0.S, Min(P1.S, P2.S)) - 4;
      Bias.T := Min(P0.T, Min(P1.T, P2.T)) - 4;
      Result := (Int64(Max(P0.S, Max(P1.S, P2.S))) - Bias.S <= High(Word) - 4) and
        (Int64(Max(P0.T, Max(P1.T, P2.T))) - Bias.T <= High(Word) - 4);
    end;

  begin
    if EFBWrite <> nil then
      EFBWrite.State.FragmentDepthOffset := 0;
    DynamicFiltering := False;
    var FilterSlots := 0;
    var DepthOnly := Bounds.StageCount = 0;
    var TexturedFog := (EFBWrite <> nil) and (EFBWrite.State.ColorMask <> 0) and
      (FFog.Mode <> 0) and (FDepthTextureOp <> 0);
    var QuadDepth := VaryingDepth and (EFBWrite <> nil) and (EFBWrite.State.ZTextureControl and 3 = 1);
    if DepthOnly then
    begin
      // Zero TEV stages means the draw writes only depth or the PE bounding box.
      FillChar(Draw, NativeUInt(@Draw.Spans[0]) - NativeUInt(@Draw), 0);
      Draw.AxisCount := 0;
      Draw.Color0Offset := -1;
      Draw.Color1Offset := -1;
    end
    else
    begin
      var AllowMip := FNeedsTextureFilters and not FIndirectActive and (EFBWrite <> nil);
      if AllowMip or (TexturedFog and (FUsedTexCoords <> 0)) then
        PrepareTextureFilters;
      if AllowMip and (DynamicStages <> []) and (Bounds.Width * Bounds.Height < MinDynamicMipFragments) then
        Exit(False);
      if ((FUsedTexCoords = 0) and (EFBWrite = nil)) or
        not PreparePointDraw(A, B, C, AX, AY, BX, BY, CX, CY, Bounds, Draw, FragmentStages,
        DefaultFilters, DynamicStages, AllowMip, FilterSamplers, FilterSlots) then
        Exit(False);
    end;
    var SampleX := Bounds.Left * Subpixel + SampleCenter;
    var StepU := Edges[0].DY * Subpixel;
    var StepV := Edges[1].DY * Subpixel;
    var StepW := Edges[2].DY * Subpixel;
    var FragmentCount := 0;
    for var Row := 0 to Bounds.Height - 1 do
    begin
      var SampleY := (Bounds.Top + Row) * Subpixel + SampleCenter;
      var First := 0;
      var Last := Bounds.Width - 1;
      if ClipEdges(SampleEdge(Edges[0], SampleX, SampleY), SampleEdge(Edges[1], SampleX, SampleY),
        SampleEdge(Edges[2], SampleX, SampleY), StepU, StepV, StepW, First, Last) then
      begin
        Draw.Spans[Row].First := First;
        Draw.Spans[Row].Last := Last;
        Draw.Spans[Row].FragmentOffset := FragmentCount;
        Inc(FragmentCount, Last - First + 1);
      end
      else
      begin
        Draw.Spans[Row].First := 0;
        Draw.Spans[Row].Last := -1;
        Draw.Spans[Row].FragmentOffset := 0;
      end;
    end;
    if FIndirectActive and not DepthOnly then
    begin
      if FragmentCount < MinIndirectFragments then
        Exit(False);
      // A smaller indirect triangle should not pull a predominantly CPU-owned area onto the GPU.
      if (FragmentCount < MinIndirectMigrationFragments) and not MostlyDeviceEFB(Tiles, EFBColorPlane) and
        HasEFBTiles(Tiles, ReadPlanes) then
        Exit(False);
    end;
    DynamicFiltering := FilterSlots <> 0;
    if DynamicFiltering then
    begin
      if FragmentCount < MinDynamicMipFragments then
        Exit(False);
      // Avoid moving a small CPU-rendered region onto the device only to read it back again.
      if (FragmentCount < MinDynamicMipMigrationFragments) and HasEFBTiles(Tiles, ReadPlanes) then
        Exit(False);
    end;
    var SlotCount := (Draw.FragmentStride - Ord(Draw.Color0Offset >= 0) - Ord(Draw.Color1Offset >= 0)) div 2;
    var UsePacked := AllowPacked and (SlotCount <> 0) and (FragmentCount >= MinPackedFragments);
    if UsePacked then
      for var Slot := 0 to SlotCount - 1 do
        if not EstimateBias(FStages[FragmentStages[Slot]], Biases[Slot]) then
        begin
          UsePacked := False;
          Break;
        end;
    if UsePacked then
    begin
      Dec(Draw.FragmentStride, SlotCount);
      if Draw.Color0Offset >= 0 then
        Dec(Draw.Color0Offset, SlotCount);
      if Draw.Color1Offset >= 0 then
        Dec(Draw.Color1Offset, SlotCount);
    end;
    var TextureCoordinateCount := FragmentCount * Draw.FragmentStride;
    var FirstQuadX := Bounds.Left div 2;
    var FirstQuadY := Bounds.Top div 2;
    var QuadWidth := ((Bounds.Left + Bounds.Width - 1) div 2) - FirstQuadX + 1;
    var QuadHeight := ((Bounds.Top + Bounds.Height - 1) div 2) - FirstQuadY + 1;
    var QuadCount := QuadWidth * QuadHeight;
    var FragmentDepth := VaryingDepth and not QuadDepth;
    var BiasStart := TextureCoordinateCount + FragmentCount * Ord(FragmentDepth) + QuadCount * Ord(QuadDepth);
    var BiasCount := 2 * SlotCount * Ord(UsePacked);
    var FogStart := BiasStart + BiasCount;
    var FogCount := 0;
    if (EFBWrite <> nil) and (EFBWrite.State.ColorMask <> 0) and (FFog.Mode <> 0) then
    begin
      EFBWrite.State.FogColor := FFog.Color;
      if not TexturedFog and (A.Z = B.Z) and (A.Z = C.Z) and not FFog.AdjustRange then
        EFBWrite.State.FogWeight := FogWeight(InterpolateDepth(DepthPlane, 0, 0, 0, 0), 0)
      else
      begin
        EFBWrite.State.FogOffset := FogStart + 1;
        FogCount := QuadCount;
      end;
    end;
    var FilterStart := FogStart + FogCount;
    var FilterCount := QuadCount * FilterSlots;
    var CoordinateCount := FilterStart + FilterCount;
    if CoordinateCount <> 0 then
    begin
      if ((FragmentCount < 8192) and (EFBWrite = nil)) or (CoordinateCount > GXMaxDrawCoordinateCount) then
        Exit(False);
      if Length(FPointCoords) < CoordinateCount then
        SetLength(FPointCoords, Max(CoordinateCount, Length(FPointCoords) * 2));
    end;
    if QuadDepth then
      EFBWrite.State.FragmentDepthOffset := TextureCoordinateCount + 1;
    if (TextureCoordinateCount <> 0) or FragmentDepth then
    begin
      var Stages: array[0..7] of ^TGXTextureStage;
      for var Slot := 0 to SlotCount - 1 do
        Stages[Slot] := @FStages[FragmentStages[Slot]];
      var Target: PInteger := Pointer(FPointCoords);
      var DepthTarget: PInteger := nil;
      if FragmentDepth then
      begin
        EFBWrite.State.FragmentDepthOffset := TextureCoordinateCount + 1;
        DepthTarget := @FPointCoords[TextureCoordinateCount];
      end;
      for var Row := 0 to Bounds.Height - 1 do
      begin
        var Span := Draw.Spans[Row];
        if Span.First > Span.Last then
          Continue;
        var SampleY := (Bounds.Top + Row) * Subpixel + SampleCenter;
        var FirstX := SampleX + Span.First * Subpixel;
        var EdgeU := SampleEdge(Edges[0], FirstX, SampleY);
        var EdgeV := SampleEdge(Edges[1], FirstX, SampleY);
        var EdgeW := SampleEdge(Edges[2], FirstX, SampleY);
        for var X := Span.First to Span.Last do
        begin
          var V := EdgeV * InvArea;
          var W := EdgeW * InvArea;
          if FragmentDepth then
          begin
            DepthTarget^ := Integer(InterpolateDepth(DepthPlane, V, W, EdgeV, EdgeW));
            Inc(DepthTarget);
          end;
          var U := EdgeU * InvArea;
          if SlotCount <> 0 then
          begin
            var PA := U * A.W;
            var PB := V * B.W;
            var PC := W * C.W;
            for var Slot := 0 to SlotCount - 1 do
            begin
              var Stage := Stages[Slot];
              var Coord: TGXTexCoord;
              InterpolateCoord(A, B, C, PA, PB, PC, Stage.CoordIndex, Coord);
              var UV := FixedTexCoords(Coord, Stage^);
              if UsePacked then
              begin
                var S := Int64(UV.S) - Biases[Slot].S;
                var T := Int64(UV.T) - Biases[Slot].T;
                if (UInt64(S) > High(Word)) or (UInt64(T) > High(Word)) then
                  Exit(TryVulkanShade(Bounds, Tiles, ReadPlanes, Draw, EFBWrite, DynamicFiltering, VaryingDepth, False));
                Target^ := Integer(Cardinal(S) or (Cardinal(T) shl 16));
                Inc(Target);
              end
              else
              begin
                Target^ := UV.S;
                Inc(Target);
                Target^ := UV.T;
                Inc(Target);
              end;
            end;
          end;
          if Draw.Color0Offset >= 0 then
          begin
            Target^ := Integer(InterpolateRGB(A.Color, B.Color, C.Color, U, V, W));
            Inc(Target);
          end;
          if Draw.Color1Offset >= 0 then
          begin
            Target^ := Integer(InterpolateRGB(A.Color1, B.Color1, C.Color1, U, V, W));
            Inc(Target);
          end;
          Inc(EdgeU, StepU);
          Inc(EdgeV, StepV);
          Inc(EdgeW, StepW);
        end;
      end;
    end;
    if UsePacked then
    begin
      Move(Biases[0], FPointCoords[BiasStart], BiasCount * SizeOf(Integer));
      var SamplerCount := Bounds.StageCount;
      if FIndirectActive then
        SamplerCount := FSamplerCount;
      for var Index := 0 to SamplerCount - 1 do
      begin
        var Stage: ^TGXPointStage := @Draw.Stages[Index];
        if Stage.Flags and GXPointFragmentCoords = 0 then
          Continue;
        Stage.Flags := Stage.Flags or GXPointPackedCoords;
        Stage.OriginT := BiasStart + Stage.OriginS;
        Stage.OriginS := Stage.OriginS div 2;
      end;
    end;
    if (FilterSlots <> 0) or (FogCount <> 0) or QuadDepth then
    begin
      var FirstRow := Bounds.Top;
      var LastRow := Bounds.Top + Bounds.Height - 1;
      OriginX := (SampleCenter - AX) / Subpixel;
      OriginY := (SampleCenter - AY) / Subpixel;
      for var Slot := 0 to FilterSlots - 1 do
      begin
        SamplerMip[Slot].First := MaxInt;
        SamplerMip[Slot].Last := 0;
        SamplerMip[Slot].Filter := -1;
        SamplerMip[Slot].Uniform := True;
      end;
      for var QuadY := FirstQuadY to FirstQuadY + QuadHeight - 1 do
      begin
        var Left := Bounds.Width;
        var Right := -1;
        var SpanLeft: array[0..1] of Integer;
        var SpanRight: array[0..1] of Integer;
        SpanLeft[0] := Bounds.Width;
        SpanLeft[1] := Bounds.Width;
        SpanRight[0] := -1;
        SpanRight[1] := -1;
        for var Y := Max(FirstRow, QuadY * 2) to Min(LastRow, QuadY * 2 + 1) do
        begin
          var Span := Draw.Spans[Y - FirstRow];
          if Span.First <= Span.Last then
          begin
            SpanLeft[Y and 1] := Span.First;
            SpanRight[Y and 1] := Span.Last;
            Left := Min(Left, Span.First);
            Right := Max(Right, Span.Last);
          end;
        end;
        if Left > Right then
          Continue;
        for var QuadX := (Bounds.Left + Left) div 2 to (Bounds.Left + Right) div 2 do
        begin
          var Position := (QuadY - FirstQuadY) * QuadWidth + QuadX - FirstQuadX;
          if QuadDepth then
            FPointCoords[TextureCoordinateCount + Position] := DepthAt(QuadX * 2 * Subpixel + SampleCenter +
                Subpixel div 2, QuadY * 2 * Subpixel + SampleCenter + Subpixel div 2, InvArea);
          var Filters: TGXTextureFilters;
          if (FilterSlots <> 0) or (TexturedFog and ((DynamicCount <> 0) or (ModifiedCount <> 0))) then
            SetQuadFilters(QuadX * 2, QuadY * 2, InvArea, Filters)
          else if TexturedFog then
            Filters := DefaultFilters;
          if TexturedFog then
            FPointCoords[FogStart + Position] := QuadFogWeight(QuadX * 2, QuadY * 2,
                DepthSample, True, Filters, InvArea)
          else if FogCount <> 0 then
          begin
            // The two spans already contain the clipped triangle coverage.
            var X := QuadX * 2 - Bounds.Left;
            var Coverage := Ord((X >= SpanLeft[0]) and (X <= SpanRight[0])) or
              (Ord((X + 1 >= SpanLeft[0]) and (X + 1 <= SpanRight[0])) shl 1) or
              (Ord((X >= SpanLeft[1]) and (X <= SpanRight[1])) shl 2) or
              (Ord((X + 1 >= SpanLeft[1]) and (X + 1 <= SpanRight[1])) shl 3);
            var SX, SY: Integer;
            FogSample(QuadX * 2 * Subpixel + SampleCenter, QuadY * 2 * Subpixel + SampleCenter, Coverage, SX, SY);
            FPointCoords[FogStart + Position] := FogWeight(DepthAt(SX, SY, InvArea), SX);
          end;
          if FilterSlots = 0 then
            Continue;
          Inc(Position, FilterStart);
          for var Slot := 0 to FilterSlots - 1 do
          begin
            var Sampler := FilterSamplers[Slot];
            var Filter := Filters[Sampler];
            var Texture: ^TGXTexture := @FTextures[FStages[Sampler].UnitIndex];
            var OffsetWords := (Texture.Levels[Filter.Level].Base - Texture.Levels[0].Base) div SizeOf(Cardinal);
            var Flags := (Ord(Filter.Linear) * GXPointFilterLinear) or (Integer(Filter.Fraction) shl 4) or Filter.Level;
            FPointCoords[Position + Slot * QuadCount] := Integer(OffsetWords shl GXPointFilterOffsetShift) or Flags;
            var Mip: ^TMipInterval := @SamplerMip[Slot];
            if Mip^.Filter < 0 then
              Mip^.Filter := Flags
            else if Mip^.Filter <> Flags then
              Mip^.Uniform := False;
            Mip^.First := Min(Mip^.First, Filter.Level);
            Mip^.Last := Max(Mip^.Last, Filter.Level + Ord(Filter.Fraction <> 0));
          end;
        end;
      end;
      var NeedsFilterTable := False;
      for var StageIndex := 0 to Bounds.StageCount - 1 do
      begin
        var Stage: ^TGXPointStage := @Draw.Stages[StageIndex];
        if Stage.Flags and GXPointDynamicMip = 0 then
          Continue;
        var Slot := Integer(Stage.WrapModes shr GXPointMipLevelShift);
        var Texture: ^TGXTexture := @FTextures[FStages[FilterSamplers[Slot]].UnitIndex];
        var Mip := SamplerMip[Slot];
        var First: ^TGXTextureLevel := @Texture.Levels[Mip.First];
        var Last: ^TGXTextureLevel := @Texture.Levels[Mip.Last];
        if not Last^.SourceInRange then
          Exit(False);
        Stage.Source := First^.Base;
        if Mip.Uniform then
        begin
          Stage.Flags := (Stage.Flags and not (GXPointDynamicMip or GXPointLinearFilter)) or
            Cardinal(Ord(Mip.Filter and GXPointFilterLinear <> 0) * GXPointLinearFilter);
          Stage.WrapModes := (Stage.WrapModes and 15) or (Cardinal(Mip.Filter and $FF) shl GXPointMipLevelShift);
          Stage.TilesPerRow := First^.TilesPerRow;
          Stage.Width := First^.Width;
          Stage.Height := First^.Height;
        end
        else
        begin
          NeedsFilterTable := True;
          var TileRows := (Last^.Height + Texture.TileHeight - 1) div Texture.TileHeight;
          Stage.StepS := Integer(Last^.Base - First^.Base) + Last^.TilesPerRow * TileRows * Texture.TileBytes;
          Stage.StepT := Integer((First^.Base - Texture.Levels[0].Base) div SizeOf(Cardinal));
          Stage.WrapModes := (Stage.WrapModes and 15) or (Cardinal(FilterStart + Slot * QuadCount) shl GXPointMipLevelShift);
        end;
      end;
      if not NeedsFilterTable then
        FilterCount := 0;
    end;
    if EFBWrite <> nil then
      EFBWrite.Upload := PrepareEFBTransfer(Tiles, ReadPlanes);
    Result := FDevice.DrawPoints(FRAM, Draw, Bounds, FragmentCount, FPointCoords, FPointPixels,
      EFBWrite, BiasCount + FogCount + FilterCount, FTLUT, FPrimitive);
  end;

begin
  if (A.W = 0) or (B.W = 0) or (C.W = 0) or
    not ((Abs(A.X) + Abs(A.Y) + Abs(B.X) + Abs(B.Y) + Abs(C.X) + Abs(C.Y)) < 1000000) then
    Exit;
  AX := Round(A.X * Subpixel);
  AY := Round(A.Y * Subpixel);
  BX := Round(B.X * Subpixel);
  BY := Round(B.Y * Subpixel);
  CX := Round(C.X * Subpixel);
  CY := Round(C.Y * Subpixel);
  var Area := (Int64(CX) - AX) * (Int64(BY) - AY) - (Int64(CY) - AY) * (Int64(BX) - AX);
  if Area = 0 then
    Exit;
  var Cull := BP[0] shr 14 and 3;
  // Clockwise faces have a negative area in EFB coordinates, where Y grows downward.
  if ApplyCull and ((Cull = 3) or ((Cull = 1) and (Area > 0)) or ((Cull = 2) and (Area < 0))) then
    Exit;
  var Winding := 1 - 2 * Ord(Area < 0);
  SetEdge(Edges[0], BX, BY, CX, CY, Winding);
  SetEdge(Edges[1], CX, CY, AX, AY, Winding);
  SetEdge(Edges[2], AX, AY, BX, BY, Winding);
  var Left := Max(0, Floor(Min(A.X, Min(B.X, C.X))));
  var Right := Min(EFBWidth - 1, Ceil(Max(A.X, Max(B.X, C.X))));
  var Top := Max(0, Floor(Min(A.Y, Min(B.Y, C.Y))));
  var Bottom := Min(EFBHeight - 1, Ceil(Max(A.Y, Max(B.Y, C.Y))));
  if BP[$21] <> 0 then
  begin
    var XOffset := Integer(BP[$59] and $1FF) * 2;
    var YOffset := Integer(BP[$59] shr 10 and $1FF) * 2;
    Left := Max(Left, Integer(BP[$20] shr 12 and $7FF) - XOffset);
    Right := Min(Right, Integer(BP[$21] shr 12 and $7FF) - XOffset);
    Top := Max(Top, Integer(BP[$20] and $7FF) - YOffset);
    Bottom := Min(Bottom, Integer(BP[$21] and $7FF) - YOffset);
  end;
  if (Left > Right) or (Top > Bottom) then
    Exit;
  var PixelFormat := BP[$43] and 7;
  var BlendMode := BP[$41];
  var ColorMask := EFBColorMask(BlendMode, PixelFormat);
  var Dither := (PixelFormat = 1) and (BlendMode and 4 <> 0);
  var DepthMode := BP[$40];
  var EarlyDepth := BP[$43] and $40 <> 0;
  var TestDepth := DepthMode and 1 <> 0;
  var WriteDepth := DepthMode and 17 = 17;
  var DepthRule := Integer(DepthMode shr 1 and 7);
  var Z16 := PixelFormat = 2;
  var ZFormat := BP[$43] shr 3 and 7;
  var HasZTexture := FDepthTextureOp <> 0;
  var ZTextureTest := HasZTexture and not EarlyDepth;
  var LateZTexture := TestDepth and ZTextureTest;
  DepthSample := -1;
  if FDepthTextureStage >= 0 then
    DepthSample := FStages[FDepthTextureStage].SampleSource;
  if (ColorMask = 0) and (DepthMode and 16 = 0) and not FTrackBounds and not FMeasurePixels then
    Exit;
  var Fogged := FFog.Mode <> 0;
  if Fogged then
  begin
    FogLeft := Left;
    FogRight := Right;
    FogTop := Top;
    FogBottom := Bottom;
    FillChar(FFogQuads[Left shr 1], ((Right shr 1) - (Left shr 1) + 1) * SizeOf(TGXFogQuad), $FF);
  end;
  var AlphaTest := BP[$F3];
  var AlphaLogic := AlphaTest shr 16 and $FF;
  var AlphaAlways := AlphaLogic in [$3F, $7F, $FF, $C0];
  var Width := Right - Left + 1;
  var Height := Bottom - Top + 1;
  InvArea := 1 / Abs(Area);
  FiltersPrepared := False;
  DefaultFilters := Default(TGXTextureFilters);
  DynamicStages := [];
  DynamicCount := 0;
  ModifiedCount := 0;
  if TestDepth or Fogged then
    PrepareDepthPlane(A.Z, B.Z, C.Z, Abs(Area), DepthEdgeBound(Edges[1]), DepthEdgeBound(Edges[2]), DepthPlane);
  var Tiles := EFBTileRect(Left, Top, Right, Bottom);
  var ColorPlanes := Ord(ColorMask <> 0) * EFBColorPlane;
  var DepthReadPlanes := Ord(TestDepth and (DepthRule in [1..6])) * EFBDepthPlane;
  var WritePlanes := ColorPlanes or (Ord(WriteDepth) * EFBDepthPlane);
  var ReadPlanes := WritePlanes or DepthReadPlanes;
  if FBandTracksTiles then
    MarkEFBTiles(EFBTileRect(Max(FirstColumn, Left), Max(FirstRow, Top),
        Min(LastColumn, Right), Min(LastRow, Bottom)), 0, WritePlanes);
  var VulkanShaded := False;
  var DynamicFiltering: Boolean;
  var LargeDraw := (Width >= 17) and (Width * Height >= 32768);
  // Keep small draws on the device while a display interval already uses its EFB.
  var DeviceDrawPending := FPreferDeviceEFB;
  var IndirectDraw := FIndirectActive and (Width * Height >= MinIndirectBoundsArea);
  var DepthOnly := (ColorMask = 0) and (AlphaAlways or LateZTexture) and (WriteDepth or FTrackBounds or FMeasurePixels);
  if (FDevice <> nil) and (not FMeasurePixels or FDevice.SupportsPixelMetrics) and
    (((ColorMask <> 0) and (LargeDraw or DeviceDrawPending or IndirectDraw)) or
    (DepthOnly and (LargeDraw or HasEFBTiles(Tiles, ReadPlanes shl EFBDevicePlaneShift)))) then
  begin
    var Bounds: TGXPointBounds;
    Bounds.Left := Left;
    Bounds.Top := Top;
    Bounds.Width := Width;
    Bounds.Height := Height;
    Bounds.StageCount := FStageCount * Ord(not DepthOnly or LateZTexture);
    Bounds.SampleCenter := SampleCenter;
    var ConstantDepth := (A.Z = B.Z) and (A.Z = C.Z);
    var VaryingDepth := TestDepth and not ConstantDepth and ((DepthRule in [1..6]) or WriteDepth);
    // If the CPU already owns the relevant tiles, keep small varying-depth draws there.
    if DepthOnly or (not FIndirectActive and (not VaryingDepth or LargeDraw or
      HasEFBTiles(Tiles, ReadPlanes shl EFBDevicePlaneShift))) or IndirectDraw then
    begin
      var EFBWrite := Default(TGXEFBWrite);
      EFBWrite.State.ColorMask := ColorMask;
      EFBWrite.State.PixelFormat := PixelFormat;
      EFBWrite.State.BlendMode := BlendMode;
      EFBWrite.State.DestAlpha := BP[$42];
      EFBWrite.State.AlphaTest := AlphaTest;
      EFBWrite.State.DepthMode := DepthMode;
      EFBWrite.State.DepthFormat := ZFormat;
      EFBWrite.State.TrackBounds := Ord(FTrackBounds) * GXTrackBounds or Ord(FMeasurePixels) * GXTrackPixelMetrics;
      EFBWrite.State.EarlyDepth := Ord(EarlyDepth);
      if LateZTexture then
      begin
        EFBWrite.State.ZTextureControl := Cardinal(FDepthTextureOp) or (Cardinal(FDepthTextureFormat) shl 2) or
          (Cardinal(DepthSample + 1) shl 4);
        EFBWrite.State.ZTextureBias := FDepthTextureBias;
      end;
      if TestDepth and ConstantDepth then
      begin
        var Depth := InterpolateDepth(DepthPlane, 0, 0, 0, 0);
        EFBWrite.State.CompareDepth := Depth;
        EFBWrite.State.StoredDepth := Depth;
        if Z16 and not LateZTexture then
        begin
          EFBWrite.State.CompareDepth := EncodeZ16(Depth, ZFormat);
          EFBWrite.State.StoredDepth := DecodeZ16(EFBWrite.State.CompareDepth, ZFormat);
        end;
      end;
      var UploadDepth := VaryingDepth and ((LateZTexture and (FDepthTextureOp = 1)) or
        (not LateZTexture and not PrepareDeviceDepth(Bounds, EFBWrite.State.DepthPlane)));
      if TryVulkanShade(Bounds, Tiles, ReadPlanes, Draw, @EFBWrite, DynamicFiltering, UploadDepth) then
      begin
        if not FIndirectActive and not DepthOnly and not DynamicFiltering then
          FPreferDeviceEFB := True;
        MarkEFBTiles(Tiles, ReadPlanes, WritePlanes shl EFBDevicePlaneShift);
        Exit;
      end;
    end;
    if not HasZTexture and not DepthOnly and LargeDraw and not FIndirectActive and (Fogged or VaryingDepth) then
      VulkanShaded := TryVulkanShade(Bounds, Tiles, ReadPlanes, Draw, nil, DynamicFiltering);
  end;
  // A subpixel triangle can touch GPU-owned tiles without covering any samples.
  if (FDevice <> nil) and (Width * Height <= MaxEFBEmptyCheckArea) and
    HasEFBTiles(Tiles, ReadPlanes shl EFBDevicePlaneShift) and
    not HasCoveredSamples(Max(Left, FirstColumn), Max(Top, FirstRow),
      Min(Right, LastColumn), Min(Bottom, LastRow)) then
    Exit;
  if FDevice <> nil then
  begin
    ResolveEFB(Tiles, ReadPlanes, True);
    MarkEFBTiles(Tiles, 0, WritePlanes);
  end;
  {$IFDEF VULKAN_PRESENT}
  ResolveTextureSource;
  {$ENDIF}
  if not VulkanShaded and (FDevice <> nil) and not FTexturesPrepared and (FTevMode <> tmRaster) then
    PrepareDecodedTextures;
  var InterpolateColor := not VulkanShaded and FUsesColor0 and ((A.Color <> B.Color) or (A.Color <> C.Color));
  var InterpolateColor1 := not VulkanShaded and FUsesColor1 and ((A.Color1 <> B.Color1) or (A.Color1 <> C.Color1));
  var UsedTexCoords := FUsedTexCoords * Cardinal(Ord(not VulkanShaded));
  var ShadePerPixel := InterpolateColor or InterpolateColor1 or (UsedTexCoords <> 0);
  var FlatColor := A.Color;
  var StepU := Edges[0].DY * Subpixel;
  var StepV := Edges[1].DY * Subpixel;
  var StepW := Edges[2].DY * Subpixel;
  if UsedTexCoords <> 0 then
    PrepareTextureFilters;
  var NeedsQuadFilters := (DynamicCount <> 0) or (ModifiedCount <> 0);
  if NeedsQuadFilters then
  begin
    OriginX := (SampleCenter - AX) / Subpixel;
    OriginY := (SampleCenter - AY) / Subpixel;
    FillChar(QuadRows[Left shr 1], ((Right shr 1) - (Left shr 1) + 1) * SizeOf(QuadRows[0]), $FF);
  end;
  if not VulkanShaded and not ShadePerPixel then
    FlatColor := Shade(TexCoords, FlatColor, A.Color1, DefaultFilters);
  var StartX := Left * Subpixel + SampleCenter;
  var LastOffset := Right - Left;
  var UseSpans := LastOffset >= 16;
  // Only restrict pixel writes. Fog and texture derivatives still use the full triangle.
  var ClipColumns := (FirstColumn > Left) or (LastColumn < Right);
  for var Y := Max(FirstRow, Top) to Min(LastRow, Bottom) do
  begin
    var SampleY := Y * Subpixel + SampleCenter;
    var VulkanRow := 0;
    var EdgeU := Edges[0].Origin + Edges[0].DY * StartX - Edges[0].DX * SampleY;
    var EdgeV := Edges[1].Origin + Edges[1].DY * StartX - Edges[1].DX * SampleY;
    var EdgeW := Edges[2].Origin + Edges[2].DY * StartX - Edges[2].DX * SampleY;
    var First := 0;
    var Last := LastOffset;
    if UseSpans then
    begin
      if VulkanShaded then
      begin
        var Span := Draw.Spans[Y - Top];
        First := Span.First;
        Last := Span.Last;
        if First > Last then
          Continue;
        VulkanRow := Span.FragmentOffset - First - Left;
      end
      // Each edge is linear along the scanline, so covered samples form one interval.
      else if not ClipEdges(EdgeU, EdgeV, EdgeW, StepU, StepV, StepW, First, Last) then
        Continue;
    end;
    if ClipColumns then
    begin
      First := Max(First, FirstColumn - Left);
      Last := Min(Last, LastColumn - Left);
      if First > Last then
        Continue;
    end;
    Inc(EdgeU, StepU * First);
    Inc(EdgeV, StepV * First);
    Inc(EdgeW, StepW * First);
    Dec(EdgeU, StepU);
    Dec(EdgeV, StepV);
    Dec(EdgeW, StepW);
    for var X := Left + First to Left + Last do
    begin
      Inc(EdgeU, StepU);
      Inc(EdgeV, StepV);
      Inc(EdgeW, StepW);
      if not UseSpans and ((EdgeU + Edges[0].Bias < 0) or (EdgeV + Edges[1].Bias < 0) or
        (EdgeW + Edges[2].Bias < 0)) then
        Continue;
      var U := EdgeU * InvArea;
      var V := EdgeV * InvArea;
      var W := EdgeW * InvArea;
      var Addr := Y * EFBWidth + X;
      var Depth: Cardinal := 0;
      if FMeasurePixels and EarlyDepth then
        Inc(FPixelMetrics[TGXPixelMetric.EarlyDepthIn]);
      if TestDepth and not ZTextureTest and (EarlyDepth or not FMeasurePixels) then
      begin
        Depth := InterpolateDepth(DepthPlane, V, W, EdgeV, EdgeW);
        // A failed ordinary comparison can skip shading. A late write still waits for alpha.
        if not DepthCompare(Depth, FDepth[Addr], DepthRule, Z16, ZFormat) then
          Continue;
        if EarlyDepth and WriteDepth then
        begin
          if Z16 then
            Depth := DecodeZ16(EncodeZ16(Depth, ZFormat), ZFormat);
          FDepth[Addr] := Depth;
        end;
      end;
      if FMeasurePixels and EarlyDepth then
        Inc(FPixelMetrics[TGXPixelMetric.EarlyDepthOut]);
      var Color := FlatColor;
      if VulkanShaded then
        Color := FPointPixels[VulkanRow + X];
      if InterpolateColor then
        Color := InterpolateRGB(A.Color, B.Color, C.Color, U, V, W);
      if UsedTexCoords <> 0 then
        InterpolateCoords(A, B, C, U * A.W, V * B.W, W * C.W, UsedTexCoords, TexCoords);
      var Filters: PGXTextureFilters := @DefaultFilters;
      var Adjusted: PGXIndirectCoords := nil;
      if ShadePerPixel then
      begin
        var Color1 := A.Color1;
        if InterpolateColor1 then
          Color1 := InterpolateRGB(A.Color1, B.Color1, C.Color1, U, V, W);
        if NeedsQuadFilters then
        begin
          var QuadColumn := X shr 1;
          var QuadY := Y and not 1;
          if QuadRows[QuadColumn] <> QuadY then
          begin
            SetQuadFilters(X and not 1, QuadY, InvArea, QuadFilters[QuadColumn]);
            QuadRows[QuadColumn] := QuadY;
          end;
          Filters := @QuadFilters[QuadColumn];
        end;
        if FIndirectActive then
        begin
          IndirectCoordinates(TexCoords, Filters^, Indirect);
          Adjusted := @Indirect;
        end;
        Color := Shade(TexCoords, Color, Color1, Filters^, Adjusted);
      end;
      if not AlphaAlways then
      begin
        var Alpha := Color shr 24;
        var PassA := CompareTest(Alpha, AlphaTest and $FF, Integer(AlphaTest shr 16 and 7));
        var PassB := CompareTest(Alpha, AlphaTest shr 8 and $FF, Integer(AlphaTest shr 19 and 7));
        case AlphaTest shr 22 and 3 of
          0:
            if not (PassA and PassB) then
              Continue;
          1:
            if not (PassA or PassB) then
              Continue;
          2:
            if not (PassA xor PassB) then
              Continue;
          3:
            if PassA xor PassB then
              Continue;
        end;
      end;
      if FMeasurePixels and not EarlyDepth then
        Inc(FPixelMetrics[TGXPixelMetric.LateDepthIn]);
      if TestDepth and (ZTextureTest or (FMeasurePixels and not EarlyDepth)) then
      begin
        if not ZTextureTest then
          Depth := InterpolateDepth(DepthPlane, V, W, EdgeV, EdgeW)
        else if FDepthTextureOp = 1 then
        begin
          // Z add takes the polygon's reference depth shared by the four samples of this quad.
          var DX := Subpixel div 2 - (X and 1) * Subpixel;
          var DY := Subpixel div 2 - (Y and 1) * Subpixel;
          var QuadV := EdgeV + Edges[1].DY * DX - Edges[1].DX * DY;
          var QuadW := EdgeW + Edges[2].DY * DX - Edges[2].DX * DY;
          Depth := InterpolateDepth(DepthPlane, QuadV * InvArea, QuadW * InvArea, QuadV, QuadW, True);
        end;
        if ZTextureTest then
          Depth := TextureDepth(Depth, TexCoords, DepthSample, Filters^, Adjusted);
        if not DepthCompare(Depth, FDepth[Addr], DepthRule, Z16, ZFormat) then
          Continue;
      end;
      if FMeasurePixels then
      begin
        if not EarlyDepth then
          Inc(FPixelMetrics[TGXPixelMetric.LateDepthOut]);
        Inc(FPixelMetrics[TGXPixelMetric.BlendIn]);
      end;
      if FTrackBounds then
      begin
        if (X and not 1) < FBoundingBox[0] then
          FBoundingBox[0] := Word(X and not 1);
        if (X or 1) > FBoundingBox[1] then
          FBoundingBox[1] := Word(X or 1);
        if (Y and not 1) < FBoundingBox[2] then
          FBoundingBox[2] := Word(Y and not 1);
        if (Y or 1) > FBoundingBox[3] then
          FBoundingBox[3] := Word(Y or 1);
      end;
      if not EarlyDepth and WriteDepth then
      begin
        if Z16 then
          Depth := DecodeZ16(EncodeZ16(Depth, ZFormat), ZFormat);
        FDepth[Addr] := Depth;
      end;
      var Old := FColor[Addr];
      if Fogged then
        Color := BlendFog(Color, FFog.Color, QuadFogWeight(X, Y, DepthSample, HasZTexture, Filters^, InvArea));
      if BlendMode and 3 <> 0 then
        Color := ColorBlend(Color, UnpackEFBColor(Old, PixelFormat), BlendMode);
      if BP[$42] and $100 <> 0 then
        Color := (Color and $FFFFFF) or ((BP[$42] and $FF) shl 24);
      Color := PackEFBFragment(Color, PixelFormat, Dither, X, Y);
      FColor[Addr] := (Old and not ColorMask) or (Color and ColorMask);
    end;
  end;
end;

procedure TGXRaster.SerializeState(State: TStateArchive; PixelFormat: Cardinal);
begin
  if State.Loading then
  begin
    if FDevice <> nil then
      FDevice.Synchronize;
    InvalidateDeviceEFB;
  end
  else
  begin
    ResolveEFB(EFBTileRect(0, 0, EFBWidth - 1, EFBHeight - 1), EFBColorPlane or EFBDepthPlane);
    if FDevice <> nil then
      FDevice.Synchronize;
  end;
  State.Field(FKonst, SizeOf(FKonst));
  var ColorBytes := Length(FColor) * SizeOf(Cardinal);
  // Keep the existing snapshot color layout. RGBA6 expands to ARGB without losing any stored bits.
  if PixelFormat <> 1 then
    State.Field(FColor[0], ColorBytes)
  else if State.Loading then
  begin
    State.Field(FColor[0], ColorBytes);
    for var Index := 0 to High(FColor) do
      FColor[Index] := PackEFBColor(FColor[Index], PixelFormat);
  end
  else
  begin
    var Expanded: TArray<Cardinal>;
    SetLength(Expanded, Length(FColor));
    for var Index := 0 to High(Expanded) do
      Expanded[Index] := UnpackEFBColor(FColor[Index], PixelFormat);
    State.Field(Expanded[0], ColorBytes);
  end;
  State.Field(FDepth[0], Length(FDepth) * SizeOf(Cardinal));
  State.Field(FTLUT[0], Length(FTLUT));
  if State.Loading and (FDevice <> nil) then
    FDevice.DiscardBoundingBox;
  if (State.Version = 0) or (State.Version >= 8) then
  begin
    if not State.Loading and (FDevice <> nil) then
      FDevice.MergeBoundingBox(FBoundingBox);
    var Tracking := Byte(Ord(FTrackBounds));
    State.Field(Tracking, SizeOf(Tracking));
    State.Field(FBoundingBox, SizeOf(FBoundingBox));
    if State.Loading then
    begin
      if Tracking > 1 then
        raise EReadError.Create('Invalid GameCube bounding box state.');
      for var Edge in FBoundingBox do
        if Edge >= 1024 then
          raise EReadError.Create('Invalid GameCube bounding box edge.');
      FTrackBounds := Tracking <> 0;
    end;
  end
  else if State.Loading then
  begin
    FTrackBounds := False;
    FBoundingBox := Default(TGXBoundingBox);
  end;
  if State.Loading and (FDevice <> nil) then
    FDevice.DiscardPixelMetrics;
  if State.Version >= 17 then
  begin
    if not State.Loading and (FDevice <> nil) then
      FDevice.CollectPixelMetrics(FPixelMetrics);
    State.Field(FMeasurePixels, SizeOf(FMeasurePixels));
    State.Field(FPixelMetrics, SizeOf(FPixelMetrics));
  end
  else if State.Loading then
  begin
    FMeasurePixels := FDevice = nil;
    FillChar(FPixelMetrics, SizeOf(FPixelMetrics), 0);
  end;
  if State.Loading then
    PrepareShaders;
end;

end.

