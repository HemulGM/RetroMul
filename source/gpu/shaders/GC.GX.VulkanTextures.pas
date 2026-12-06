unit GC.GX.VulkanTextures;

interface

{$IF Defined(MSWINDOWS) or Defined(LINUX) or Defined(ANDROID)}
  {$DEFINE GC_VULKAN_TEXTURES}
{$ENDIF}

uses
  System.SysUtils, Core.Storage.Types{$IFDEF MSWINDOWS}, GC.Video, GC.Interfaces
  {$ENDIF}{$IFDEF GC_VULKAN_TEXTURES}, RM.Vulkan.Compute{$ENDIF};

const
  {$IFDEF GC_VULKAN_TEXTURES}
  GameCubeVulkanTexturesSupported = True;
  {$ELSE}
  GameCubeVulkanTexturesSupported = False;
  {$ENDIF}
  GXMaxDrawWidth = 640;
  GXMaxDrawHeight = 528;
  GXMaxDrawCoordinateCount = 1024 * 1024;
  GXPointTevStages = 16;
  GXPointIndirectStages = 4;
  GXPointSamplers = GXPointTevStages + GXPointIndirectStages;
  GXMaxDrawAxisValues = 8 * (GXMaxDrawWidth + GXMaxDrawHeight);

type
  TGXVulkanTextureFormat = (vtCMPR, vtI4, vtI8, vtIA8, vtRGB565, vtRGB5A3);

  TGXVulkanSpan = record
    First, Last, FragmentOffset: Integer;
  end;

  TGXVulkanPointStage = record
    ColorOp, AlphaOp, Flags, Konst, Raster, WrapModes: Cardinal;
    Source: Cardinal;
    TilesPerRow, Width, Height, OriginS, OriginT, StepS, StepT: Integer;
    // PaletteInfo packs the TLUT entry format in bits 0..1 and the available entry count above it.
    PaletteSource, PaletteInfo: Cardinal;
  end;

  TGXVulkanPointMatrix = record
    S, T: array[0..2] of Integer;
    Shift: Integer;
  end;

  TGXVulkanPointDraw = record
    InitialColors: array[0..15, 0..2] of Integer;
    InitialAlphas: array[0..7] of Integer;
    Stages: array[0..GXPointSamplers - 1] of TGXVulkanPointStage;
    IndirectCommands: array[0..GXPointTevStages - 1] of Cardinal;
    IndirectMatrices: array[0..2] of TGXVulkanPointMatrix;
    IndirectMode, IndirectReadMask: Cardinal;
    Color0Offset, Color1Offset, FragmentStride: Integer;
    Spans: array[0..GXMaxDrawHeight - 1] of TGXVulkanSpan;
    AxisCount: Integer;
    Axes: array[0..GXMaxDrawAxisValues - 1] of Integer;
  end;

  TGXVulkanPointBounds = record
    Left, Top, Width, Height, StageCount, SampleCenter: Integer;
  end;

  TGXVulkanEFBDepthPlane = record
    OriginLow, OriginHigh, StepXLow, StepXHigh, StepYLow, StepYHigh, DivisorLow, DivisorHigh, ReciprocalBits: Cardinal;
  end;

  TGXVulkanEFBPointState = record
    ColorMask, PixelFormat, BlendMode, DestAlpha, AlphaTest: Cardinal;
    DepthMode, DepthFormat, EarlyDepth, CompareDepth, StoredDepth: Cardinal;
    FragmentDepthOffset, TrackBounds: Cardinal;
    FogColor, FogWeight, FogOffset: Cardinal;
    // Operation in bits 0..1, format in bits 2..3, source stage plus one in bits 4..8.
    ZTextureControl, ZTextureBias: Cardinal;
    DepthPlane: TGXVulkanEFBDepthPlane;
  end;

  TGXVulkanEFBRegion = record
    Offset, Size: Integer;
  end;

  PGXVulkanEFBRegion = ^TGXVulkanEFBRegion;

  TGXVulkanBoundingBox = array[0..3] of Word;

  TGXVulkanEFBTransfer = record
    Color, Depth: PCardinal;
    Regions: PGXVulkanEFBRegion;
    RegionCount: Integer;
  end;

  TGXVulkanEFBWrite = record
    State: TGXVulkanEFBPointState;
    Upload: TGXVulkanEFBTransfer;
  end;

  PGXVulkanEFBWrite = ^TGXVulkanEFBWrite;

  TGXVulkanEFBBlit = record
    X, Y, Width, Height: Integer;
    Mode, PixelFormat, ColorMask, Color, ClearDepth, Depth: Cardinal;
    ClampTop, ClampBottom, UpperWeight, CenterWeight, LowerWeight, Filter: Integer;
  end;

const
  GXPointWriteColor = 1;
  GXPointWriteAlpha = 2;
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
  GXPointFilterLinear = 1 shl 8;
  GXPointFilterOffsetShift = 9;
  GXPointMipLevelShift = 4;
  GXPointMipFractionShift = 8;

{$IFDEF GC_VULKAN_TEXTURES}
const
  GXSmallDrawLimit = 8;
  GXSmallCoordinateLimit = 64 * 1024;
{$ENDIF}

type
{$IFDEF GC_VULKAN_TEXTURES}
  TGXShaderKind = (gsCMPR, gsIntensity, gsEFBTransfer, gsRaster, gsIndirect, gsMip, gsDynamicMip,
    gsGrouped, gsGroupedMip{$IFDEF MSWINDOWS}, gsVI{$ENDIF});

  {$IFDEF MSWINDOWS}
  IGameCubeDisplayDevice = interface
    ['{F41740D0-17EF-4A51-8474-95763425D6F1}']
    function GetCompute: TVulkanCompute;
    procedure Enter;
    function TryEnter: Boolean;
    procedure Leave;
    property Compute: TVulkanCompute read GetCompute;
  end;
  {$ENDIF}

  TPointPush = record
    Bounds: TGXVulkanPointBounds;
    EFB: TGXVulkanEFBPointState;
  end;

  TGroupedPoint = record
    Push: TPointPush;
    CoordinateBase: Integer;
  end;

  TGXVulkanTextures = class
  private
    FCompute: TVulkanCompute;
    {$IFDEF MSWINDOWS}
    FDisplay: IGameCubeDisplayDevice;
    FXFB, FXFBReadback, FDisplayPixels: TVulkanBuffer;
    FDisplayCommands, FXFBSubmission: TVulkanCommands;
    FXFBRAM: TBytes;
    FPendingXFB: PGameCubeRAMRange;
    FDisplayKernel: TVulkanKernel;
    FXFBAddress, FXFBStride, FXFBRowBytes, FXFBRows: Cardinal;
    FDisplayFailed: Boolean;
    {$ENDIF}
    FShaderStorage: IStorage;
    FPipelineCacheFile: string;
    FPipelineCacheKey: TBytes;
    FInput, FOutput, FReadback, FDrawInput, FDrawCoordinates: TVulkanBuffer;
    FEFB, FDeviceInput, FDeviceDraw, FDeviceCoordinates: TVulkanBuffer;
    FDrawBatchSize, FDrawBatchCount: Integer;
    FSubmittedSinceReadback: Boolean;
    FDeviceEFBFailed, FBlitFailed, FMipFailed, FDynamicMipFailed, FDeviceBoundsPending: Boolean;
    FDeviceTextureShadow: TBytes;
    FDeviceTextures: array[0..255] of record
      Address: Cardinal;
      Size, Offset: Integer;
      IsPalette: Boolean;
    end;
    FDeviceTextureCount, FDeviceTextureBytes: Integer;
    FCMPRKernel, FIntensityKernel, FDrawKernel, FIndirectKernel, FMipKernel, FBlitKernel: TVulkanKernel;
    FCommands, FSubmittedDraws: TVulkanCommands;
    FDynamicMipKernel: TVulkanKernel;
    FGroupKernels: array[Boolean] of TVulkanKernel;
    FGroupSingleKernels: array[0..GXSmallDrawLimit - 1] of TVulkanKernel;
    FGroupParamsBuffer, FGroupDrawBuffer, FGroupCoordBuffer: TVulkanBuffer;
    FGroupCoordinates: TArray<Integer>;
    FGroupDraws: TArray<TGXVulkanPointDraw>;
    FGroupParams: array[0..GXSmallDrawLimit - 1] of TGroupedPoint;
    FGroupDrawBytes, FGroupAxisBytes: array[0..GXSmallDrawLimit - 1] of Integer;
    FGroupCount, FGroupCoordinateCount: Integer;
    FGroupFailed: array[Boolean] of Boolean;
    FGroupUsesMip: Boolean;
    {$IFDEF MSWINDOWS}
    function CaptureXFB(RowBytes, Rows, Stride: Cardinal): Boolean;
    {$ENDIF}
    function PrepareSmallDraws(UsesMip: Boolean): Boolean;
    procedure RecordSmallDraws;
    procedure UploadSmallDraw(Index: Integer; Buffer: TVulkanBuffer; Offset: Integer);
    procedure QueueSmallDraw(const Draw: TGXVulkanPointDraw; const Push: TPointPush; DrawBytes, AxisBytes: Integer; const Coordinates: array of Integer; CoordinateCount: Integer; SingleKernel: TVulkanKernel; UsesMip: Boolean);
    function ShaderCode(Kind: TGXShaderKind): TArray<Cardinal>;
    procedure LoadPipelineCache;
    procedure SavePipelineCache;
    procedure BindDeviceKernel(Kernel: TVulkanKernel);
    procedure PrepareDeviceKernel(var Kernel: TVulkanKernel; Kind: TGXShaderKind);
    procedure WaitSubmittedDraws;
    procedure SubmitDraws(WaitForCompletion: Boolean);
    procedure SubmitFullBatch;
    procedure FlushDraws;
    function BeginEFBBlit: Boolean;
    procedure DispatchEFBBlit(const Blit: TGXVulkanEFBBlit; Columns: Integer);
    function CacheDeviceTexture(const Data: TBytes; Address: Cardinal; Size: Integer; IsPalette: Boolean; var UploadedBytes: Integer): Integer;
    procedure UpdateDeviceBuffer(Buffer: TVulkanBuffer; Offset: Integer; const Data; Size: Integer);
    function UploadEFB(const Transfer: TGXVulkanEFBTransfer): Integer;
    function GetDeviceName: string;
    function GetKernel(TextureFormat: TGXVulkanTextureFormat): TVulkanKernel;
  public
    constructor Create(const ShaderStorage: IStorage = nil{$IFDEF MSWINDOWS}; const Display: IGameCubeDisplayDevice = nil; PendingXFB: PGameCubeRAMRange = nil{$ENDIF});
    destructor Destroy; override;
    {$IFDEF MSWINDOWS}
    procedure ResolveXFB;
    procedure DiscardXFB;
    function BuildDisplayFrame(const Layout: TGameCubeScanout; const RAM: TBytes): TVulkanBuffer;
    {$ENDIF}
    procedure DecodeCMPR(const Source; TilesX, TilesY: Integer; var Pixels: TArray<Cardinal>);
    procedure Decode(const Source; TilesX, TilesY: Integer; TextureFormat: TGXVulkanTextureFormat; var Pixels: TArray<Cardinal>);
    procedure PrepareDynamicMip;
    function DrawPoints(const RAM: TBytes; var Draw: TGXVulkanPointDraw; const Bounds: TGXVulkanPointBounds; FragmentCount: Integer; const Coordinates: array of Integer; var Pixels: TArray<Cardinal>; EFBWrite: PGXVulkanEFBWrite = nil; ExtraCoordinateCount: Integer = 0; const TLUT: TBytes = nil): Boolean;
    function CopyDisplay(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer; const SourceRows: array of Integer; const RAM: TBytes; Destination, Stride: Cardinal): Boolean;
    function ClearEFB(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer): Boolean;
    procedure DownloadEFB(const Transfer: TGXVulkanEFBTransfer);
    procedure MergeBoundingBox(var Bounds: TGXVulkanBoundingBox);
    procedure DiscardBoundingBox;
    function SupportsDepthPlane: Boolean;
    property DeviceName: string read GetDeviceName;
  end;
{$ENDIF}

  TGXVulkanTextureCache = class
  {$IFDEF GC_VULKAN_TEXTURES}
  private
    type
      TEntry = record
        Address: Cardinal;
        TilesX, TilesY: Integer;
        TextureFormat: TGXVulkanTextureFormat;
        Source: TBytes;
        Pixels: TArray<Cardinal>;
        LastUse: UInt64;
      end;
  private
    FDecoder: TGXVulkanTextures;
    FShaderStorage: IStorage;
    {$IFDEF MSWINDOWS}
    FDisplay: IGameCubeDisplayDevice;
    FPendingXFB: PGameCubeRAMRange;
    {$ENDIF}
    FEntries: array[0..63] of TEntry;
    FUseCounter: UInt64;
    FBytes: Integer;
    FFailed, FDrawFailed, FIndirectDrawFailed, FDynamicMipPrepared: Boolean;
    procedure Reserve(Index, ExtraBytes: Integer);
  {$ENDIF}
  private
    FDecodeCount, FDrawCount: UInt64;
  public
    constructor Create(const ShaderStorage: IStorage = nil);
    {$IFDEF MSWINDOWS}
    procedure ConfigureDisplay(const Display: IGameCubeDisplayDevice; PendingXFB: PGameCubeRAMRange = nil);
    procedure ResolveXFB;
    procedure DiscardXFB;
    function BuildDisplayFrame(const Layout: TGameCubeScanout; const RAM: TBytes): TVulkanBuffer;
    {$ENDIF}
    {$IFDEF GC_VULKAN_TEXTURES}
    destructor Destroy; override;
    {$ENDIF}
    function Decode(const RAM: TBytes; Address: Cardinal; TilesX, TilesY: Integer; TextureFormat: TGXVulkanTextureFormat = vtCMPR): PCardinal;
    procedure PrepareDynamicMip;
    function DrawPoints(const RAM: TBytes; var Draw: TGXVulkanPointDraw; const Bounds: TGXVulkanPointBounds; FragmentCount: Integer; const Coordinates: array of Integer; var Pixels: TArray<Cardinal>; EFBWrite: PGXVulkanEFBWrite = nil; ExtraCoordinateCount: Integer = 0; const TLUT: TBytes = nil): Boolean;
    function CopyDisplay(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer; const SourceRows: array of Integer; const RAM: TBytes; Destination, Stride: Cardinal): Boolean;
    function ClearEFB(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer): Boolean;
    procedure DownloadEFB(const Transfer: TGXVulkanEFBTransfer);
    procedure MergeBoundingBox(var Bounds: TGXVulkanBoundingBox);
    procedure DiscardBoundingBox;
    function SupportsDepthPlane: Boolean;
    property DecodeCount: UInt64 read FDecodeCount;
    property DrawCount: UInt64 read FDrawCount;
  end;

implementation

{$IFDEF GC_VULKAN_TEXTURES}
uses
  System.Classes, System.Math, System.SyncObjs, System.Hash, System.IOUtils,
  PTS.Component, PTS.Compiler, PTS.Source, PTS.Diagnostics, RM.Vulkan.Loader,
  RM.Vulkan.Bindings;

{$R 'GCTextures.Pascal.res' 'GCTextures.Pascal.rc'}

const
  // Binding 1 is the CPU color output in the single path and the per-draw parameters in a batch.
  SingleDispatchVars =
    '[Binding(0, 1), WriteOnly] Pixels: array of Cardinal; [PushConstant] DispatchParams: TPointParams;';
  GroupDispatchVars = '[Binding(0, 1), ReadOnly] Grouped: array of TGroupedPoint;';
  SingleDispatchSource =
    'function ReadPointParams: TPointParams; begin Result := DispatchParams; end;' +
    'function PointDrawIndex: Integer; begin Result := 0; end;' +
    'function PointCoordinateBase: Integer; begin Result := 0; end;' +
    'procedure WritePointColor(Index: Integer; Color: Cardinal); begin Pixels[Index] := Color; end;';
  GroupDispatchSource =
    'function PointDrawIndex: Integer; begin Result := Integer(GlobalInvocationID.Z); end;' +
    'function ReadPointParams: TPointParams; begin Result := Grouped[PointDrawIndex()].Push; end;' +
    'function PointCoordinateBase: Integer; begin Result := Grouped[PointDrawIndex()].CoordinateBase; end;' +
    'procedure WritePointColor(Index: Integer; Color: Cardinal); begin end;';
  MaxTexelsPerSide = 1024;
  HostTextureBudget = MaxTexelsPerSide * MaxTexelsPerSide * SizeOf(Word);
  DeviceTextureBudget = 16 * 1024 * 1024;
  TileWidth: array[TGXVulkanTextureFormat] of Integer = (8, 8, 8, 4, 4, 4);
  TileHeight: array[TGXVulkanTextureFormat] of Integer = (8, 8, 4, 4, 4, 4);
  WorkItemsPerTile: array[TGXVulkanTextureFormat] of Integer = (4, 8, 8, 8, 8, 8);
  LocalSize = 64;
  EntryPoint = 'main';
  EFBPlaneBytes = GXMaxDrawWidth * GXMaxDrawHeight * SizeOf(Cardinal);
  BoundsXWords = ( GXMaxDrawWidth + 63) div 64;
  BoundsYWords = ( GXMaxDrawHeight + 63) div 64;
  BoundsBytes = ( BoundsXWords + BoundsYWords) * SizeOf(Cardinal);

type
  TTexturePush = record
    WorkItems, TilesPerRow, Format: Cardinal;
  end;

function LoadTextureShader(const ResourceName, SourceName: string): string;
const
  ResourceType = PChar(10);
begin
  if FindResource(HInstance, PChar(ResourceName), ResourceType) = 0 then
    raise EVulkanError.Create('Missing Pascal shader resource: ' + SourceName);
  var Stream := TResourceStream.Create(HInstance, ResourceName, ResourceType);
  try
    var Source: TBytes;
    SetLength(Source, Stream.Size);
    if Length(Source) = 0 then
      raise EVulkanError.Create('Empty Pascal shader resource: ' + SourceName);
    Stream.ReadBuffer(Source[0], Length(Source));
    Result := TEncoding.UTF8.GetString(Source);
  finally
    Stream.Free;
  end;
end;

const
  ShaderResources: array[TGXShaderKind] of string =
    ('GC_CMPR_DECODE', 'GC_INTENSITY_DECODE', 'GC_EFB_TRANSFER', 'GC_POINT_RASTER',
    'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_POINT_RASTER'
    {$IFDEF MSWINDOWS}
    , 'GC_VI_CONVERT'
    {$ENDIF});
  ShaderSources: array[TGXShaderKind] of string =
    ('GCCMPRDecode.pasm', 'GCIntensityDecode.pasm', 'GCEFBTransfer.pasm', 'GCPointRaster.pasm',
    'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCPointRaster.pasm'
    {$IFDEF MSWINDOWS}
    , 'GCVIConvert.pasm'
    {$ENDIF});
  ShaderNames: array[TGXShaderKind] of string = ('cmpr', 'intensity', 'efb-transfer', 'raster', 'indirect',
    'mip', 'dynamic-mip', 'grouped', 'grouped-mip'{$IFDEF MSWINDOWS}, 'vi'{$ENDIF});
  ShaderCacheSchema = 'RetroMul GameCube SPIR-V cache v1';
  OptimizeShaders = True;
  ShaderDigestSize = 32;
  MaxShaderCodeSize = 4 * 1024 * 1024;
  MaxDriverCacheSize = 32 * 1024 * 1024;
  SpirvMagic = $07230203;

var
  ShaderCacheLock: TCriticalSection;
  CompiledShaders: array[TGXShaderKind, Boolean] of TArray<Cardinal>;

function IsShaderCode(const Bytes: TBytes): Boolean;
begin
  if (Length(Bytes) < 5 * SizeOf(Cardinal)) or (Length(Bytes) mod SizeOf(Cardinal) <> 0) then
    Exit(False);
  Result := PCardinal(@Bytes[0])^ = SpirvMagic;
end;

function ShaderWords(const Bytes: TBytes): TArray<Cardinal>;
begin
  SetLength(Result, Length(Bytes) div SizeOf(Cardinal));
  Move(Bytes[0], Result[0], Length(Bytes));
end;

function ShaderDigest(const Bytes: TBytes): TBytes;
begin
  var Digest := THashSHA2.Create;
  Digest.Update(Bytes);
  Result := Digest.HashAsBytes;
end;

function CompileShader(const Source, SourceName: string; const Includes: TArray<TSourceText>): TBytes;
begin
  var Compiler := TShaderCompilerComponent.Create(nil);
  try
    Compiler.SourceName := SourceName;
    Compiler.EntryPointName := EntryPoint;
    Compiler.Optimize := OptimizeShaders;
    try
      Result := Compiler.Compile(Source, Includes).SPIRV;
    except
      on E: EShaderError do
        raise EVulkanError.CreateFmt('%s(%d,%d): %s', [E.Position.FileName, E.Position.Line, E.Position.Column, E.Message]);
    end;
    if not IsShaderCode(Result) then
      raise EVulkanError.Create('Invalid SPIR-V from Pascal shader: ' + SourceName);
  finally
    Compiler.Free;
  end;
end;

function ShaderCacheKey(const Source, SourceName: string; const Includes: TArray<TSourceText>): TBytes;
var
  Digest: THashSHA2;

  procedure AddText(const Value: string);
  begin
    var Encoded := TEncoding.UTF8.GetBytes(Value);
    var Count := Cardinal(Length(Encoded));
    Digest.Update(Count, SizeOf(Count));
    if Count <> 0 then
      Digest.Update(Encoded);
  end;

begin
  Result := nil;
  try
    // The compiler is linked into this application. Discard compiled code when its build changes.
    var Executable := ParamStr(0);
    var BuildTime := TFile.GetLastWriteTimeUtc(Executable);
    var BuildSize := TFile.GetSize(Executable);
    Digest := THashSHA2.Create;
    Digest.Update(BuildTime, SizeOf(BuildTime));
    Digest.Update(BuildSize, SizeOf(BuildSize));
    AddText(ShaderCacheSchema);
    AddText(CompilerVersion);
    AddText(EntryPoint);
    AddText(BoolToStr(OptimizeShaders, True));
    AddText(SourceName);
    AddText(Source);
    for var Include in Includes do
    begin
      AddText(Include.FileName);
      AddText(Include.Text);
    end;
    Result := Digest.HashAsBytes;
  except
    on E: Exception do
      if E is EOutOfMemory then
        raise;
  end;
end;

function ReadCachePayload(const Storage: IStorage; const FileName: string; const Key: TBytes; MaxSize: Integer; out Bytes: TBytes): Boolean;
var
  SavedKey, SavedDigest: array[0..ShaderDigestSize - 1] of Byte;
begin
  Result := False;
  if (FileName = '') or (Length(Key) <> ShaderDigestSize) then
    Exit;
  try
    if not Storage.Exists(FileName) then
      Exit;
    var Stream := Storage.OpenRead(FileName);
    try
      var Size := Stream.Size - SizeOf(SavedKey) - SizeOf(SavedDigest);
      if (Size <= 0) or (Size > MaxSize) then
        Exit;
      Stream.ReadBuffer(SavedKey, SizeOf(SavedKey));
      if not CompareMem(@SavedKey[0], @Key[0], SizeOf(SavedKey)) then
        Exit;
      Stream.ReadBuffer(SavedDigest, SizeOf(SavedDigest));
      SetLength(Bytes, Integer(Size));
      Stream.ReadBuffer(Bytes[0], Length(Bytes));
      var Digest := ShaderDigest(Bytes);
      Result := CompareMem(@SavedDigest[0], @Digest[0], SizeOf(SavedDigest));
    finally
      Stream.Free;
    end;
  except
    on E: Exception do
      if E is EOutOfMemory then
        raise;
  end;
end;

procedure WriteCachePayload(const Storage: IStorage; const FileName: string; const Key, Bytes: TBytes; MaxSize: Integer);
begin
  if (FileName = '') or (Length(Key) <> ShaderDigestSize) or (Length(Bytes) = 0) or (Length(Bytes) > MaxSize) then
    Exit;
  try
    var Digest := ShaderDigest(Bytes);
    var Data: TBytes;
    SetLength(Data, 2 * ShaderDigestSize + Length(Bytes));
    Move(Key[0], Data[0], ShaderDigestSize);
    Move(Digest[0], Data[ShaderDigestSize], ShaderDigestSize);
    Move(Bytes[0], Data[2 * ShaderDigestSize], Length(Bytes));
    Storage.WriteBytes(FileName, Data);
  except
    on E: Exception do
      if E is EOutOfMemory then
        raise;
  end;
end;

function ShaderCacheLocation(const Storage: IStorage; const Name: string): string;
begin
  Result := '';
  try
    var Root := Storage.Root;
    if Root <> '' then
      Result := TPath.Combine(TPath.Combine(TPath.Combine(Root, 'cache'), 'gamecube-shaders'),
        Name);
  except
    on E: Exception do
      if E is EOutOfMemory then
        raise;
  end;
end;

function TGXVulkanTextures.ShaderCode(Kind: TGXShaderKind): TArray<Cardinal>;
begin
  var PointShader := Kind in [gsRaster..gsGroupedMip];
  var NativeDepth := PointShader and SupportsDepthPlane;
  // Embedded sources and compiler options are immutable within the process.
  ShaderCacheLock.Acquire;
  try
    var Code: ^TArray<Cardinal> := @CompiledShaders[Kind, NativeDepth];
    if Length(Code^) <> 0 then
      Exit(Code^);
    var Source := LoadTextureShader(ShaderResources[Kind], ShaderSources[Kind]);
    var Includes: TArray<TSourceText>;
    if PointShader then
    begin
      var DepthSource := 'function InterpolatePlaneDepth(X, Y: Integer): Cardinal; begin Result := 0; end;';
      if NativeDepth then
        DepthSource := LoadTextureShader('GC_POINT_DEPTH', 'GCPointDepth.pasm');
      var Mode := '  ComputeIndirect: Boolean = ' + BoolToStr(Kind = gsIndirect, True) +
        '; ComputeFixedMip: Boolean = ' + BoolToStr(Kind in [gsMip, gsDynamicMip, gsGroupedMip], True) +
        '; ComputeDynamicMip: Boolean = ' + BoolToStr(Kind in [gsDynamicMip, gsGroupedMip], True) + ';';
      var DispatchSource := SingleDispatchSource;
      var DispatchVars := SingleDispatchVars;
      if Kind in [gsGrouped, gsGroupedMip] then
      begin
        DispatchSource := GroupDispatchSource;
        DispatchVars := GroupDispatchVars;
      end;
      Includes := [TSourceText.Create('GCPointDepth.pasm', DepthSource),
          TSourceText.Create('GCPointDispatch.pasm', DispatchSource),
          TSourceText.Create('GCPointDispatchVars.pasm', DispatchVars),
          TSourceText.Create('GCPointMode.pasm', Mode),
          TSourceText.Create('GCPointIndirect.pasm', LoadTextureShader('GC_POINT_INDIRECT', 'GCPointIndirect.pasm'))];
    end;
    var Key: TBytes;
    var CacheFile: string;
    if FShaderStorage <> nil then
    begin
      Key := ShaderCacheKey(Source, ShaderSources[Kind], Includes);
      if Length(Key) <> 0 then
        CacheFile := ShaderCacheLocation(FShaderStorage, ShaderNames[Kind] +
          Format('-%d-%d.spv', [SizeOf(Pointer) * 8, Ord(NativeDepth)]));
    end;
    var Bytes: TBytes;
    if ReadCachePayload(FShaderStorage, CacheFile, Key, MaxShaderCodeSize, Bytes) and IsShaderCode(Bytes) then
      Code^ := ShaderWords(Bytes)
    else
    begin
      Bytes := CompileShader(Source, ShaderSources[Kind], Includes);
      Code^ := ShaderWords(Bytes);
      WriteCachePayload(FShaderStorage, CacheFile, Key, Bytes, MaxShaderCodeSize);
    end;
    Result := Code^;
  finally
    ShaderCacheLock.Release;
  end;
end;

procedure TGXVulkanTextures.LoadPipelineCache;
begin
  var Data: TBytes;
  if FShaderStorage <> nil then
  begin
    var Device := FCompute.Properties;
    var Digest := THashSHA2.Create;
    Digest.Update('RetroMul GameCube Vulkan driver cache v1');
    Digest.Update(Device.vendorID, SizeOf(Device.vendorID));
    Digest.Update(Device.deviceID, SizeOf(Device.deviceID));
    Digest.Update(Device.driverVersion, SizeOf(Device.driverVersion));
    Digest.Update(Device.pipelineCacheUUID, SizeOf(Device.pipelineCacheUUID));
    FPipelineCacheKey := Digest.HashAsBytes;
    FPipelineCacheFile := ShaderCacheLocation(FShaderStorage, Format('driver-%s-%s-%d.bin',
        [IntToHex(Device.vendorID, 4), IntToHex(Device.deviceID, 4), SizeOf(Pointer) * 8]));
    if not ReadCachePayload(FShaderStorage, FPipelineCacheFile, FPipelineCacheKey, MaxDriverCacheSize, Data) then
      Data := nil;
  end;
  FCompute.InitPipelineCache(Data);
end;

procedure TGXVulkanTextures.SavePipelineCache;
begin
  if (FPipelineCacheFile = '') or (FCompute = nil) then
    Exit;
  // Cache export is optional, including when there is too little memory at shutdown.
  try
    var Data := FCompute.PipelineCacheData;
    if Length(Data) > 32 then
      WriteCachePayload(FShaderStorage, FPipelineCacheFile, FPipelineCacheKey, Data, MaxDriverCacheSize);
  except
    on E: EOutOfMemory do
      Exit;
  end;
end;

constructor TGXVulkanTextures.Create(const ShaderStorage: IStorage{$IFDEF MSWINDOWS}; const Display: IGameCubeDisplayDevice; PendingXFB: PGameCubeRAMRange{$ENDIF});
begin
  inherited Create;
  FShaderStorage := ShaderStorage;
  {$IFDEF MSWINDOWS}
  FDisplay := Display;
  FPendingXFB := PendingXFB;
  if FDisplay <> nil then
    FCompute := FDisplay.Compute
  else
  {$ENDIF}
    FCompute := TVulkanCompute.Create;
  if FCompute.Properties.deviceType = VK_PHYSICAL_DEVICE_TYPE_CPU then
    raise EVulkanError.Create('A hardware Vulkan device is required for GameCube texture decoding');
  LoadPipelineCache;
  FInput := FCompute.CreateBuffer(HostTextureBudget, vbkUpload);
  var MaxOutputSize := MaxTexelsPerSide * MaxTexelsPerSide * SizeOf(Cardinal);
  FOutput := FCompute.CreateBuffer(MaxOutputSize, vbkDevice);
  FReadback := FCompute.CreateBuffer(MaxOutputSize, vbkReadback);
  FCommands := FCompute.CreateCommands;
  FSubmittedDraws := FCompute.CreateCommands;
end;

destructor TGXVulkanTextures.Destroy;
begin
  FCommands.Free;
  FSubmittedDraws.Free;
  {$IFDEF MSWINDOWS}
  FDisplayCommands.Free;
  FDisplayKernel.Free;
  FDisplayPixels.Free;
  FXFBReadback.Free;
  FXFB.Free;
  {$ENDIF}
  for var Kernel in FGroupKernels do
    Kernel.Free;
  FGroupParamsBuffer.Free;
  FGroupDrawBuffer.Free;
  FGroupCoordBuffer.Free;
  FDrawKernel.Free;
  FIndirectKernel.Free;
  FMipKernel.Free;
  FDynamicMipKernel.Free;
  FBlitKernel.Free;
  FDeviceCoordinates.Free;
  FDeviceDraw.Free;
  FDeviceInput.Free;
  FEFB.Free;
  FDrawCoordinates.Free;
  FDrawInput.Free;
  FIntensityKernel.Free;
  FCMPRKernel.Free;
  FReadback.Free;
  FOutput.Free;
  FInput.Free;
  SavePipelineCache;
  {$IFDEF MSWINDOWS}
  if FDisplay = nil then
  {$ENDIF}
    FCompute.Free;
  inherited;
end;

function TGXVulkanTextures.SupportsDepthPlane: Boolean;
begin
  Result := FCompute.Features.Int64;
end;

function TGXVulkanTextures.GetDeviceName: string;
begin
  Result := FCompute.Name;
end;

function TGXVulkanTextures.GetKernel(TextureFormat: TGXVulkanTextureFormat): TVulkanKernel;
begin
  if TextureFormat = vtCMPR then
  begin
    if FCMPRKernel = nil then
    begin
      FCMPRKernel := FCompute.CreateKernel(ShaderCode(gsCMPR),
        2, SizeOf(TTexturePush), EntryPoint);
      FCMPRKernel.Bind(0, FInput);
      FCMPRKernel.Bind(1, FOutput);
    end;
    Result := FCMPRKernel;
  end
  else
  begin
    if FIntensityKernel = nil then
    begin
      FIntensityKernel := FCompute.CreateKernel(ShaderCode(gsIntensity),
        2, SizeOf(TTexturePush), EntryPoint);
      FIntensityKernel.Bind(0, FInput);
      FIntensityKernel.Bind(1, FOutput);
    end;
    Result := FIntensityKernel;
  end;
end;

procedure TGXVulkanTextures.DecodeCMPR(const Source; TilesX, TilesY: Integer; var Pixels: TArray<Cardinal>);
begin
  Decode(Source, TilesX, TilesY, vtCMPR, Pixels);
end;

procedure TGXVulkanTextures.Decode(const Source; TilesX, TilesY: Integer; TextureFormat: TGXVulkanTextureFormat; var Pixels: TArray<Cardinal>);
begin
  if (TilesX < 1) or (TilesX > MaxTexelsPerSide div TileWidth[TextureFormat]) or
    (TilesY < 1) or (TilesY > MaxTexelsPerSide div TileHeight[TextureFormat]) then
    raise EArgumentOutOfRangeException.Create('GameCube texture tile count is out of range');
  var Kernel := GetKernel(TextureFormat);
  var Tiles := TilesX * TilesY;
  var PixelCount := Tiles * TileWidth[TextureFormat] * TileHeight[TextureFormat];
  var OutputBytes := PixelCount * SizeOf(Cardinal);
  var Push: TTexturePush;
  Push.WorkItems := Tiles * WorkItemsPerTile[TextureFormat];
  Push.TilesPerRow := TilesX;
  Push.Format := Ord(TextureFormat);
  FlushDraws;
  FInput.Write(0, Source, Tiles * 32);
  FCommands.Start;
  FCommands.Dispatch(Kernel, (Push.WorkItems + LocalSize - 1) div LocalSize, 1, 1, Push, SizeOf(Push));
  FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT,
    VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_READ_BIT);
  FCommands.Copy(FOutput, FReadback, 0, 0, OutputBytes);
  FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
    VK_PIPELINE_STAGE_HOST_BIT, VK_ACCESS_HOST_READ_BIT);
  FCommands.Run;
  SetLength(Pixels, PixelCount);
  FReadback.Read(0, Pixels[0], OutputBytes);
end;

procedure TGXVulkanTextures.BindDeviceKernel(Kernel: TVulkanKernel);
begin
  Kernel.Bind(0, FDeviceInput);
  Kernel.Bind(1, FOutput);
  Kernel.Bind(2, FDeviceDraw);
  Kernel.Bind(3, FDeviceCoordinates);
  Kernel.Bind(4, FEFB);
end;

procedure TGXVulkanTextures.PrepareDeviceKernel(var Kernel: TVulkanKernel; Kind: TGXShaderKind);
begin
  if Kernel <> nil then
    Exit;
  var Candidate := FCompute.CreateKernel(
    ShaderCode(Kind),
    5, SizeOf(TPointPush), [], 1, EntryPoint);
  try
    if FEFB <> nil then
      BindDeviceKernel(Candidate);
    Kernel := Candidate;
  except
    Candidate.Free;
    raise;
  end;
end;

procedure TGXVulkanTextures.PrepareDynamicMip;
begin
  if FDynamicMipFailed then
    Exit;
  try
    PrepareDeviceKernel(FDynamicMipKernel, gsDynamicMip);
  except
    on E: EVulkanError do
      FDynamicMipFailed := True;
  end;
end;

function TGXVulkanTextures.PrepareSmallDraws(UsesMip: Boolean): Boolean;
begin
  if FGroupKernels[UsesMip] <> nil then
    Exit(True);
  if FGroupFailed[UsesMip] then
    Exit(False);
  try
    if FGroupParamsBuffer = nil then
    begin
      FGroupParamsBuffer := FCompute.CreateBuffer(SizeOf(FGroupParams), vbkDevice);
      FGroupDrawBuffer := FCompute.CreateBuffer(GXSmallDrawLimit * SizeOf(TGXVulkanPointDraw), vbkDevice);
      FGroupCoordBuffer := FCompute.CreateBuffer(GXSmallCoordinateLimit * SizeOf(Integer), vbkDevice);
    end;
    var Kind := gsGrouped;
    if UsesMip then
      Kind := gsGroupedMip;
    var Kernel := FCompute.CreateKernel(ShaderCode(Kind), 5, 0, EntryPoint);
    try
      Kernel.Bind(0, FDeviceInput);
      Kernel.Bind(1, FGroupParamsBuffer);
      Kernel.Bind(2, FGroupDrawBuffer);
      Kernel.Bind(3, FGroupCoordBuffer);
      Kernel.Bind(4, FEFB);
    except
      Kernel.Free;
      raise;
    end;
    FGroupKernels[UsesMip] := Kernel;
    Result := True;
  except
    on E: EVulkanError do
    begin
      if (FGroupKernels[False] = nil) and (FGroupKernels[True] = nil) then
      begin
        FreeAndNil(FGroupParamsBuffer);
        FreeAndNil(FGroupDrawBuffer);
        FreeAndNil(FGroupCoordBuffer);
      end;
      FGroupFailed[UsesMip] := True;
      Result := False;
    end;
  end;
end;

procedure TGXVulkanTextures.QueueSmallDraw(const Draw: TGXVulkanPointDraw; const Push: TPointPush; DrawBytes, AxisBytes: Integer; const Coordinates: array of Integer; CoordinateCount: Integer; SingleKernel: TVulkanKernel; UsesMip: Boolean);

  function Overlaps(Index: Integer): Boolean;
  begin
    var Prior := FGroupParams[Index].Push.Bounds;
    var Current := Push.Bounds;
    if (Current.Left >= Prior.Left + Prior.Width) or (Prior.Left >= Current.Left + Current.Width) then
      Exit(False);
    // Adjacent triangles can have overlapping bounds while their covered pixels are disjoint.
    for var Y := Max(Current.Top, Prior.Top) to Min(Current.Top + Current.Height, Prior.Top + Prior.Height) - 1 do
    begin
      var A := FGroupDraws[Index].Spans[Y - Prior.Top];
      var B := Draw.Spans[Y - Current.Top];
      if (A.First <= A.Last) and (B.First <= B.Last) and
        (Prior.Left + A.First <= Current.Left + B.Last) and (Current.Left + B.First <= Prior.Left + A.Last) then
        Exit(True);
    end;
    Result := False;
  end;

begin
  if Length(FGroupDraws) = 0 then
  begin
    SetLength(FGroupDraws, GXSmallDrawLimit);
    SetLength(FGroupCoordinates, GXSmallCoordinateLimit);
  end;
  if (FGroupCount = GXSmallDrawLimit) or (FGroupCoordinateCount + CoordinateCount > GXSmallCoordinateLimit) then
    RecordSmallDraws;
  for var Index := 0 to FGroupCount - 1 do
    if Overlaps(Index) then
    begin
      RecordSmallDraws;
      Break;
    end;
  // Mixed batches use the mip-capable shader. Keep the original kernel for individual dispatches.
  FGroupSingleKernels[FGroupCount] := SingleKernel;
  FGroupUsesMip := FGroupUsesMip or UsesMip;
  FGroupParams[FGroupCount].Push := Push;
  FGroupParams[FGroupCount].CoordinateBase := FGroupCoordinateCount;
  if CoordinateCount <> 0 then
    Move(Coordinates[0], FGroupCoordinates[FGroupCoordinateCount], CoordinateCount * SizeOf(Integer));
  Inc(FGroupCoordinateCount, CoordinateCount);
  FGroupDrawBytes[FGroupCount] := DrawBytes;
  FGroupAxisBytes[FGroupCount] := AxisBytes;
  Move(Draw, FGroupDraws[FGroupCount], DrawBytes);
  if AxisBytes <> 0 then
    Move(Draw.Axes[0], FGroupDraws[FGroupCount].Axes[0], AxisBytes);
  Inc(FGroupCount);
end;

procedure TGXVulkanTextures.UploadSmallDraw(Index: Integer; Buffer: TVulkanBuffer; Offset: Integer);
begin
  var Draw: ^TGXVulkanPointDraw := @FGroupDraws[Index];
  UpdateDeviceBuffer(Buffer, Offset, Draw^, FGroupDrawBytes[Index]);
  var AxisBytes := FGroupAxisBytes[Index];
  if AxisBytes <> 0 then
  begin
    var AxisOffset := NativeUInt(@Draw.Axes[0]) - NativeUInt(Draw);
    UpdateDeviceBuffer(Buffer, Offset + Integer(AxisOffset), Draw.Axes[0], AxisBytes);
  end;
end;

procedure TGXVulkanTextures.RecordSmallDraws;

  procedure BeforeUpload;
  begin
    FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT,
      VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT);
  end;

  procedure BeforeDispatch;
  begin
    FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT or VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
      VK_ACCESS_TRANSFER_WRITE_BIT or VK_ACCESS_SHADER_WRITE_BIT,
      VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT);
  end;

begin
  if FGroupCount = 0 then
    Exit;
  if (FGroupCount > 1) and PrepareSmallDraws(FGroupUsesMip) then
  begin
    BeforeUpload;
    UpdateDeviceBuffer(FGroupParamsBuffer, 0, FGroupParams[0], FGroupCount * SizeOf(TGroupedPoint));
    if FGroupCoordinateCount <> 0 then
      UpdateDeviceBuffer(FGroupCoordBuffer, 0, FGroupCoordinates[0], FGroupCoordinateCount * SizeOf(Integer));
    var MaxWidth := 0;
    var MaxHeight := 0;
    for var Index := 0 to FGroupCount - 1 do
    begin
      UploadSmallDraw(Index, FGroupDrawBuffer, Index * SizeOf(TGXVulkanPointDraw));
      MaxWidth := Max(MaxWidth, FGroupParams[Index].Push.Bounds.Width);
      MaxHeight := Max(MaxHeight, FGroupParams[Index].Push.Bounds.Height);
    end;
    BeforeDispatch;
    FCommands.Dispatch(FGroupKernels[FGroupUsesMip], (MaxWidth + 15) div 16, (MaxHeight + 7) div 8, FGroupCount);
  end
  else
  begin
    for var Index := 0 to FGroupCount - 1 do
    begin
      var Kernel := FGroupSingleKernels[Index];
      if Kernel = FDrawKernel then
        Kernel.ActiveSet := 1;
      BeforeUpload;
      var First := FGroupParams[Index].CoordinateBase;
      var Last := FGroupCoordinateCount;
      if Index + 1 < FGroupCount then
        Last := FGroupParams[Index + 1].CoordinateBase;
      if Last > First then
        UpdateDeviceBuffer(FDeviceCoordinates, 0, FGroupCoordinates[First], (Last - First) * SizeOf(Integer));
      UploadSmallDraw(Index, FDeviceDraw, 0);
      BeforeDispatch;
      var Push := FGroupParams[Index].Push;
      FCommands.Dispatch(Kernel, (Push.Bounds.Width + 15) div 16,
        (Push.Bounds.Height + 7) div 8, 1, Push, SizeOf(Push));
    end;
  end;
  FGroupCount := 0;
  FGroupCoordinateCount := 0;
  FGroupUsesMip := False;
end;

function TGXVulkanTextures.DrawPoints(const RAM: TBytes; var Draw: TGXVulkanPointDraw; const Bounds: TGXVulkanPointBounds; FragmentCount: Integer; const Coordinates: array of Integer; var Pixels: TArray<Cardinal>; EFBWrite: PGXVulkanEFBWrite; ExtraCoordinateCount: Integer; const TLUT: TBytes): Boolean;
const
  TileHeight: array[0..15] of Integer = (8, 4, 4, 4, 4, 4, 4, 0, 8, 4, 4, 0, 0, 0, 8, 0);
  PaletteEntries: array[8..10] of Integer = (16, 256, 16384);
var
  Uploads: array[0..2 * GXPointSamplers - 1] of record
    Address: Cardinal;
    Offset, Size: Integer;
    IsPalette: Boolean;
  end;
  SamplerCount, UploadCount, EndOffset, UploadLimit: Integer;

  function AddUpload(const Bytes: TBytes; Address: Cardinal; Size: Integer; IsPalette: Boolean; out Slot: Cardinal): Boolean;
  begin
    for var Index := 0 to UploadCount - 1 do
      if (Uploads[Index].Address = Address) and (Uploads[Index].Size = Size) and
        (Uploads[Index].IsPalette = IsPalette) then
      begin
        Slot := Index;
        Exit(True);
      end;
    if (Size <= 0) or (UInt64(Address) + Cardinal(Size) > UInt64(Length(Bytes))) or
      (Size > UploadLimit - EndOffset) then
      Exit(False);
    Slot := UploadCount;
    Uploads[Slot].Address := Address;
    Uploads[Slot].Offset := EndOffset;
    Uploads[Slot].Size := Size;
    Uploads[Slot].IsPalette := IsPalette;
    Inc(UploadCount);
    Inc(EndOffset, Size);
    Result := True;
  end;

  procedure SetTextureOffsets(var Data: TGXVulkanPointDraw);
  begin
    for var Index := 0 to SamplerCount - 1 do
    begin
      var Stage: ^TGXVulkanPointStage := @Data.Stages[Index];
      if Stage.Flags and GXPointReadTexture <> 0 then
      begin
        Stage.Source := Uploads[Stage.Source].Offset div SizeOf(Cardinal);
        if Stage.PaletteSource <> 0 then
          Stage.PaletteSource := Uploads[Stage.PaletteSource - 1].Offset div SizeOf(Cardinal);
      end;
    end;
  end;

begin
  if (Bounds.Width <= 0) or (Bounds.Width > GXMaxDrawWidth) or
    (Bounds.Height <= 0) or (Bounds.Height > GXMaxDrawHeight) or
    (Draw.AxisCount < 0) or (Draw.AxisCount > Length(Draw.Axes)) or
    (Bounds.StageCount < 0) or (Bounds.StageCount > GXPointTevStages) or
    ((Bounds.StageCount = 0) and ((EFBWrite = nil) or (EFBWrite.State.ColorMask <> 0))) or
    (FragmentCount < 1) or (FragmentCount > Bounds.Width * Bounds.Height) or
    (Draw.FragmentStride < 0) or (Draw.FragmentStride > 18) or
    ((Draw.IndirectMode <> 0) and (EFBWrite = nil)) then
    Exit(False);
  var QuadCount := ((Bounds.Left mod 2 + Bounds.Width + 1) div 2) *
    ((Bounds.Top mod 2 + Bounds.Height + 1) div 2);
  var CoordinateCount := FragmentCount * Draw.FragmentStride;
  if (EFBWrite <> nil) and (EFBWrite.State.FragmentDepthOffset <> 0) then
  begin
    if EFBWrite.State.FragmentDepthOffset <> Cardinal(CoordinateCount + 1) then
      Exit(False);
    // Z add shares the reference depth within a quad. Ordinary depth uploads one value per fragment.
    if EFBWrite.State.ZTextureControl and 3 = 1 then
      Inc(CoordinateCount, QuadCount)
    else
      Inc(CoordinateCount, FragmentCount);
  end;
  var ExtrasStart := CoordinateCount;
  if (ExtraCoordinateCount < 0) or (ExtraCoordinateCount > GXMaxDrawCoordinateCount - CoordinateCount) then
    Exit(False);
  Inc(CoordinateCount, ExtraCoordinateCount);
  if CoordinateCount > Length(Coordinates) then
    Exit(False);
  SamplerCount := Bounds.StageCount;
  if Draw.IndirectMode <> 0 then
    SamplerCount := GXPointSamplers;
  UploadCount := 0;
  EndOffset := 0;
  UploadLimit := HostTextureBudget;
  if EFBWrite <> nil then
    UploadLimit := DeviceTextureBudget;
  var HasMip := False;
  var HasDynamicMip := False;
  if EFBWrite <> nil then
  begin
    var ZTexture := EFBWrite.State.ZTextureControl;
    if (ZTexture <> 0) and (((ZTexture and 3) in [0, 3]) or ((ZTexture shr 2 and 3) = 3) or
      (ZTexture shr 4 > Cardinal(Bounds.StageCount)) or (EFBWrite.State.DepthMode and 1 = 0) or
      (EFBWrite.State.EarlyDepth <> 0)) then
      Exit(False);
    var FogOffset := EFBWrite.State.FogOffset;
    if (EFBWrite.State.FogWeight > 256) or
      ((FogOffset <> 0) and ((FogOffset <= Cardinal(ExtrasStart)) or
      (UInt64(FogOffset) + Cardinal(QuadCount) - 1 > Cardinal(CoordinateCount)))) then
      Exit(False);
  end;
  for var Index := 0 to SamplerCount - 1 do
  begin
    var Stage: ^TGXVulkanPointStage := @Draw.Stages[Index];
    if Stage.Flags and GXPointReadTexture = 0 then
      Continue;
    if Stage.Flags and GXPointPackedCoords <> 0 then
    begin
      if (Stage.Flags and GXPointFragmentCoords = 0) or (Stage.OriginS < 0) or
        (Stage.OriginS >= Draw.FragmentStride) or (Stage.OriginT < ExtrasStart) or
        (Stage.OriginT > CoordinateCount - 2) then
        Exit(False);
    end;
    var dynamic := Stage.Flags and GXPointDynamicMip <> 0;
    HasDynamicMip := HasDynamicMip or dynamic;
    HasMip := HasMip or (not dynamic and (Stage.WrapModes shr GXPointMipLevelShift <> 0));
    var Format := Stage.Flags shr GXPointTextureFormatShift and 15;
    var Height := TileHeight[Format];
    if Height = 0 then
      Exit(False);
    var TileBytes := 32 shl Ord(Format = 6);
    var Size := ((Stage.Height + Height - 1) div Height) * Stage.TilesPerRow * TileBytes;
    if dynamic then
    begin
      var FilterOffset := Integer(Stage.WrapModes shr GXPointMipLevelShift);
      // With fragment UVs, the unused axis steps describe the uploaded mip interval.
      if (Stage.Flags and GXPointFragmentCoords = 0) or (Stage.StepS <= 0) or (Stage.StepT < 0) or
        (FilterOffset < ExtrasStart) or (FilterOffset > CoordinateCount - QuadCount) then
        Exit(False);
      Size := Stage.StepS;
    end
    else if Stage.WrapModes shr GXPointMipFractionShift and $F <> 0 then
    begin
      var Width := 8 - 4 * Ord(Format in [3..6, 10]);
      var NextRows := (Max(1, Stage.Height shr 1) + Height - 1) div Height;
      var NextColumns := (Max(1, Stage.Width shr 1) + Width - 1) div Width;
      Inc(Size, NextRows * NextColumns * TileBytes);
    end;
    var Slot: Cardinal;
    if not AddUpload(RAM, Stage.Source, Size, False, Slot) then
      Exit(False);
    Stage.Source := Slot;
    if Format in [8..10] then
    begin
      var Entries := Integer(Stage.PaletteInfo shr 2);
      if (Entries > PaletteEntries[Format]) or Odd(Entries) then
        Exit(False);
      if (Entries <> 0) and (Stage.PaletteInfo and 3 <> 3) then
      begin
        if not AddUpload(TLUT, Stage.PaletteSource, Entries * SizeOf(Word), True, Slot) then
          Exit(False);
        Stage.PaletteSource := Slot + 1;
        Continue;
      end;
    end;
    Stage.PaletteSource := 0;
  end;
  if (HasMip or HasDynamicMip) and ((EFBWrite = nil) or (Draw.IndirectMode <> 0)) then
    Exit(False);
  if (HasDynamicMip and FDynamicMipFailed) or (HasMip and not HasDynamicMip and FMipFailed) then
    Exit(False);
  if FDrawKernel = nil then
  begin
    FDrawInput := FCompute.CreateBuffer(SizeOf(Draw), vbkUpload);
    FDrawKernel := FCompute.CreateKernel(ShaderCode(gsRaster),
      5, SizeOf(TPointPush), [], 2, EntryPoint);
    FDrawKernel.Bind(0, FInput);
    FDrawKernel.Bind(1, FOutput);
    FDrawKernel.Bind(2, FDrawInput);
    FDrawKernel.Bind(3, FDrawInput);
    // The raw-color path leaves the EFB descriptor unused.
    FDrawKernel.Bind(4, FOutput);
  end;
  var DrawBytes := Integer(NativeUInt(@Draw.Spans[Bounds.Height - 1]) - NativeUInt(@Draw)) + SizeOf(TGXVulkanSpan);
  var AxisOffset := Integer(NativeUInt(@Draw.Axes[0]) - NativeUInt(@Draw));
  var AxisBytes := Draw.AxisCount * SizeOf(Integer);
  var CoordinateBytes := CoordinateCount * SizeOf(Integer);
  var Push := Default(TPointPush);
  Push.Bounds := Bounds;
  if EFBWrite <> nil then
  begin
    if FDeviceEFBFailed then
      raise EVulkanError.Create('GameCube Vulkan EFB data is unavailable after a submission failure');
    if FEFB = nil then
    begin
      if FDeviceInput = nil then
      begin
        SetLength(FDeviceTextureShadow, DeviceTextureBudget);
        FDeviceInput := FCompute.CreateBuffer(DeviceTextureBudget, vbkDevice);
      end;
      if FDeviceDraw = nil then
        FDeviceDraw := FCompute.CreateBuffer(SizeOf(Draw), vbkDevice);
      if FDeviceCoordinates = nil then
        FDeviceCoordinates := FCompute.CreateBuffer(GXMaxDrawCoordinateCount * SizeOf(Integer), vbkDevice);
      FEFB := FCompute.CreateBuffer(2 * EFBPlaneBytes + BoundsBytes, vbkDevice);
      FDrawKernel.Bind(1, 0, FDeviceInput);
      FDrawKernel.Bind(1, 1, FOutput);
      FDrawKernel.Bind(1, 2, FDeviceDraw);
      FDrawKernel.Bind(1, 3, FDeviceCoordinates);
      FDrawKernel.Bind(1, 4, FEFB);
      if FDynamicMipKernel <> nil then
        BindDeviceKernel(FDynamicMipKernel);
    end;

    var Kernel := FDrawKernel;
    if Draw.IndirectMode <> 0 then
    begin
      PrepareDeviceKernel(FIndirectKernel, gsIndirect);
      Kernel := FIndirectKernel;
    end
    else if HasDynamicMip then
    begin
      PrepareDynamicMip;
      if FDynamicMipFailed then
        Exit(False);
      Kernel := FDynamicMipKernel;
    end
    else if HasMip then
    begin
      try
        PrepareDeviceKernel(FMipKernel, gsMip);
      except
        on E: EVulkanError do
        begin
          FMipFailed := True;
          Exit(False);
        end;
      end;
      Kernel := FMipKernel;
    end
    else
      Kernel.ActiveSet := 1;

    if not FCommands.Recording then
      FCommands.Start;
    // Reserve room for every source before assigning offsets for this draw.
    if (FDeviceTextureCount + UploadCount > Length(FDeviceTextures)) or
      (FDeviceTextureBytes + EndOffset > DeviceTextureBudget) then
    begin
      FDeviceTextureCount := 0;
      FDeviceTextureBytes := 0;
    end;
    var TextureBytes := 0;
    for var Index := 0 to UploadCount - 1 do
      if Uploads[Index].IsPalette then
        Uploads[Index].Offset := CacheDeviceTexture(TLUT, Uploads[Index].Address, Uploads[Index].Size, True, TextureBytes)
      else
        Uploads[Index].Offset := CacheDeviceTexture(RAM, Uploads[Index].Address, Uploads[Index].Size, False, TextureBytes);
    SetTextureOffsets(Draw);
    Push.EFB := EFBWrite.State;
    var UsesMip := HasMip or HasDynamicMip;
    if (Draw.IndirectMode = 0) and (EFBWrite.Upload.RegionCount = 0) and
      (Push.EFB.TrackBounds = 0) and (Bounds.Width <= 64) and (Bounds.Height <= 64) and
      (Bounds.Width * Bounds.Height <= 2048) and (CoordinateCount <= GXSmallCoordinateLimit) and
      not FGroupFailed[UsesMip] then
    begin
      QueueSmallDraw(Draw, Push, DrawBytes, AxisBytes, Coordinates, CoordinateCount, Kernel, UsesMip);
      Inc(FDrawBatchSize, TextureBytes + CoordinateBytes + DrawBytes + AxisBytes + SizeOf(TGroupedPoint));
      Inc(FDrawBatchCount);
      if (FDrawBatchCount >= 32) or (FDrawBatchSize >= 8 * 1024 * 1024) then
        SubmitFullBatch;
      Exit(True);
    end;

    RecordSmallDraws;
    // Earlier draws must finish reading the draw data before the next update overwrites it.
    FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT,
      VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT);
    if CoordinateBytes <> 0 then
      UpdateDeviceBuffer(FDeviceCoordinates, 0, Coordinates[0], CoordinateBytes);
    UpdateDeviceBuffer(FDeviceDraw, 0, Draw, DrawBytes);
    if AxisBytes <> 0 then
      UpdateDeviceBuffer(FDeviceDraw, AxisOffset, Draw.Axes[0], AxisBytes);
    var EFBBytes := UploadEFB(EFBWrite.Upload);
    if (EFBWrite.State.TrackBounds <> 0) and not FDeviceBoundsPending then
    begin
      FCommands.Fill(FEFB, 2 * EFBPlaneBytes, BoundsBytes, 0);
      FDeviceBoundsPending := True;
    end;
    Inc(FDrawBatchSize, EFBBytes + TextureBytes + CoordinateBytes + DrawBytes + AxisBytes);

    FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT or VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
      VK_ACCESS_TRANSFER_WRITE_BIT or VK_ACCESS_SHADER_WRITE_BIT,
      VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT);
    FCommands.Dispatch(Kernel, (Bounds.Width + 15) div 16, (Bounds.Height + 7) div 8, 1, Push, SizeOf(Push));
    Inc(FDrawBatchCount);
    if (FDrawBatchCount >= 32) or (FDrawBatchSize >= 8 * 1024 * 1024) then
      SubmitFullBatch;
    Exit(True);
  end;

  FlushDraws;
  FDrawKernel.ActiveSet := 0;
  for var Index := 0 to UploadCount - 1 do
    if Uploads[Index].IsPalette then
      FInput.Write(Uploads[Index].Offset, TLUT[Uploads[Index].Address], Uploads[Index].Size)
    else
      FInput.Write(Uploads[Index].Offset, RAM[Uploads[Index].Address], Uploads[Index].Size);
  SetTextureOffsets(Draw);
  if CoordinateBytes <> 0 then
  begin
    if FDrawCoordinates = nil then
    begin
      FDrawCoordinates := FCompute.CreateBuffer(GXMaxDrawCoordinateCount * SizeOf(Integer), vbkUpload);
      FDrawKernel.Bind(3, FDrawCoordinates);
    end;
    FDrawCoordinates.Write(0, Coordinates[0], CoordinateBytes);
  end;
  FDrawInput.Write(0, Draw, DrawBytes);
  if AxisBytes <> 0 then
    FDrawInput.Write(AxisOffset, Draw.Axes[0], AxisBytes);
  var OutputBytes := FragmentCount * SizeOf(Cardinal);
  FCommands.Start;
  FCommands.Dispatch(FDrawKernel, (Bounds.Width + 15) div 16, (Bounds.Height + 7) div 8, 1, Push, SizeOf(Push));
  FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT,
    VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_READ_BIT);
  FCommands.Copy(FOutput, FReadback, 0, 0, OutputBytes);
  FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
    VK_PIPELINE_STAGE_HOST_BIT, VK_ACCESS_HOST_READ_BIT);
  FCommands.Run;
  if Length(Pixels) < FragmentCount then
    SetLength(Pixels, FragmentCount);
  FReadback.Read(0, Pixels[0], OutputBytes);
  Result := True;
end;

function TGXVulkanTextures.BeginEFBBlit: Boolean;
const
  {$IFDEF MSWINDOWS}
  BlitSets = 2;
  {$ELSE}
  BlitSets = 1;
  {$ENDIF}
begin
  Result := False;
  if (FEFB = nil) or FBlitFailed or FDeviceEFBFailed then
    Exit;
  if FBlitKernel = nil then
  begin
    try
      FBlitKernel := FCompute.CreateKernel(ShaderCode(gsEFBTransfer),
        3, SizeOf(TGXVulkanEFBBlit), [], BlitSets, EntryPoint);
      FBlitKernel.Bind(0, FEFB);
      FBlitKernel.Bind(1, FDeviceDraw);
      FBlitKernel.Bind(2, FOutput);
    except
      on E: EVulkanError do
      begin
        FBlitFailed := True;
        Exit;
      end;
    end;
  end;
  if not FCommands.Recording then
    FCommands.Start;
  RecordSmallDraws;
  FBlitKernel.ActiveSet := 0;
  FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT,
    VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT);
  Result := True;
end;

procedure TGXVulkanTextures.DispatchEFBBlit(const Blit: TGXVulkanEFBBlit; Columns: Integer);
begin
  FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT or VK_PIPELINE_STAGE_TRANSFER_BIT,
    VK_ACCESS_SHADER_WRITE_BIT or VK_ACCESS_TRANSFER_WRITE_BIT,
    VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT);
  FCommands.Dispatch(FBlitKernel, (Columns + 15) div 16, (Blit.Height + 7) div 8, 1, Blit, SizeOf(Blit));
end;

procedure ReadXFB(Readback: TVulkanBuffer; const RAM: TBytes; Destination, Stride, RowBytes, Rows: Cardinal);
begin
  Readback.Invalidate;
  if RowBytes = Stride then
    Move(Readback.Data^, RAM[Destination], RowBytes * Rows)
  else
    for var Y := 0 to Rows - 1 do
      Move(Readback.Data[Y * RowBytes], RAM[Destination + Y * Stride], RowBytes);
end;

function TGXVulkanTextures.CopyDisplay(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer; const SourceRows: array of Integer; const RAM: TBytes; Destination, Stride: Cardinal): Boolean;
begin
  {$IFDEF MSWINDOWS}
  ResolveXFB;
  {$ENDIF}
  if not BeginEFBBlit then
    Exit(False);
  UploadEFB(Transfer);
  UpdateDeviceBuffer(FDeviceDraw, 0, SourceRows[0], Blit.Height * SizeOf(Integer));
  var Pairs := (Blit.Width + 1) div 2;
  var RowBytes := Pairs * SizeOf(Cardinal);
  var OutputBytes := RowBytes * Blit.Height;
  var Output := FOutput;
  var Readback := FReadback;
  {$IFDEF MSWINDOWS}
  var Captured := CaptureXFB(RowBytes, Blit.Height, Stride);
  if Captured then
  begin
    FBlitKernel.ActiveSet := 1;
    Output := FXFB;
    Readback := FXFBReadback;
  end;
  {$ENDIF}
  DispatchEFBBlit(Blit, Pairs);
  FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT,
    VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_READ_BIT);
  FCommands.Copy(Output, Readback, 0, 0, OutputBytes);
  FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
    VK_PIPELINE_STAGE_HOST_BIT, VK_ACCESS_HOST_READ_BIT);
  {$IFDEF MSWINDOWS}
  if Captured then
  begin
    FXFBAddress := Destination;
    FXFBStride := Stride;
    FXFBRowBytes := RowBytes;
    FXFBRows := Blit.Height;
    if FPendingXFB <> nil then
    begin
      var Submission := FCommands;
      SubmitDraws(False);
      FSubmittedSinceReadback := False;
      FXFBSubmission := Submission;
      FXFBRAM := RAM;
      FPendingXFB^.First := Destination;
      FPendingXFB^.Limit := Cardinal(UInt64(Destination) + (UInt64(FXFBRows) - 1) * Stride + FXFBRowBytes);
      Exit(True);
    end;
  end;
  {$ENDIF}
  FlushDraws;
  ReadXFB(Readback, RAM, Destination, Stride, RowBytes, Blit.Height);
  Result := True;
end;

{$IFDEF MSWINDOWS}
procedure TGXVulkanTextures.ResolveXFB;
begin
  if FXFBSubmission = nil then
    Exit;
  FXFBSubmission.Wait;
  ReadXFB(FXFBReadback, FXFBRAM, FXFBAddress, FXFBStride, FXFBRowBytes, FXFBRows);
  FXFBRAM := nil;
  FXFBSubmission := nil;
  FPendingXFB^.Limit := 0;
end;

procedure TGXVulkanTextures.DiscardXFB;
begin
  ResolveXFB;
  FXFBStride := 0;
end;

function TGXVulkanTextures.CaptureXFB(RowBytes, Rows, Stride: Cardinal): Boolean;
const
  MaxXFBBytes = 640 * 2 * 1024;
begin
  Result := False;
  if (FDisplay = nil) or FDisplayFailed or (RowBytes > Stride) or
    (RowBytes * Rows > MaxXFBBytes) then
    Exit;
  try
    if FXFB = nil then
    begin
      FXFB := FCompute.CreateBuffer(MaxXFBBytes, vbkDevice);
      FXFBReadback := FCompute.CreateBuffer(MaxXFBBytes, vbkReadback);
      FBlitKernel.Bind(1, 0, FEFB);
      FBlitKernel.Bind(1, 1, FDeviceDraw);
      FBlitKernel.Bind(1, 2, FXFB);
    end;
    Result := True;
  except
    on E: EVulkanError do
    begin
      FDisplayFailed := True;
      DiscardXFB;
    end;
  end;
end;

function TGXVulkanTextures.BuildDisplayFrame(const Layout: TGameCubeScanout; const RAM: TBytes): TVulkanBuffer;
type
  TVIPush = record
    Top, Bottom, Stride, XOffset, Width, Height, Interlaced: Cardinal;
  end;
var
  Top, Bottom: Cardinal;

  function FindRow(Address: Cardinal; out Row: Cardinal): Boolean;
  begin
    if Address < FXFBAddress then
      Exit(False);
    var Delta := Address - FXFBAddress;
    Row := Delta div FXFBStride;
    Result := (Row < FXFBRows) and (Delta mod FXFBStride = 0);
  end;

begin
  Result := nil;
  if FDisplayFailed or (FXFBStride = 0) or (Cardinal(Layout.Stride) mod FXFBStride <> 0) or
    (Cardinal(Layout.Width + Layout.XOffset) * 2 > FXFBRowBytes) or not FindRow(Layout.Top, Top) then
    Exit;
  Bottom := Top;
  if Layout.Interlaced and not FindRow(Layout.Bottom, Bottom) then
    Exit;
  var Step := Cardinal(Layout.Stride) div FXFBStride;
  var Last := Cardinal((Layout.Height shr Ord(Layout.Interlaced)) - 1) * Step;
  if (Top + Last >= FXFBRows) or (Bottom + Last >= FXFBRows) then
    Exit;

  // A pending copy is authoritative for the covered rows. Any overlapping
  // guest RAM access resolves it before the guest or software GX can change it.
  if FXFBSubmission = nil then
    for var Line := 0 to Layout.Height - 1 do
    begin
      var Row := Top + Cardinal(Line shr Ord(Layout.Interlaced)) * Step;
      if Layout.Interlaced and Odd(Line) then
        Row := Bottom + Cardinal(Line shr 1) * Step;
      if not CompareMem(@RAM[FXFBAddress + Row * FXFBStride], @FXFBReadback.Data[Row * FXFBRowBytes],
        (Layout.Width + Layout.XOffset) * 2) then
        Exit;
    end;

  try
    if FDisplayKernel = nil then
    begin
      FDisplayPixels := FCompute.CreateBuffer(720 * 1152 * SizeOf(Cardinal), vbkDevice);
      FDisplayCommands := FCompute.CreateCommands;
      FDisplayKernel := FCompute.CreateKernel(ShaderCode(gsVI), 2, SizeOf(TVIPush), EntryPoint);
      FDisplayKernel.Bind(0, FXFB);
      FDisplayKernel.Bind(1, FDisplayPixels);
    end;
    var Push: TVIPush;
    Push.Top := Top * FXFBRowBytes;
    Push.Bottom := Bottom * FXFBRowBytes;
    Push.Stride := Step * FXFBRowBytes;
    Push.XOffset := Layout.XOffset;
    Push.Width := Layout.Width;
    Push.Height := Layout.Height;
    Push.Interlaced := Ord(Layout.Interlaced);
    FDisplayCommands.Start;
    FDisplayCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT or VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
      VK_ACCESS_TRANSFER_WRITE_BIT or VK_ACCESS_TRANSFER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT,
      VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT);
    FDisplayCommands.Dispatch(FDisplayKernel, (Push.Width + 15) div 16, (Push.Height + 7) div 8, 1, Push, SizeOf(Push));
    FDisplayCommands.Submit;
    Result := FDisplayPixels;
  except
    on E: EVulkanError do
    begin
      FDisplayFailed := True;
      DiscardXFB;
    end;
  end;
end;
{$ENDIF}

function TGXVulkanTextures.ClearEFB(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer): Boolean;
begin
  if not BeginEFBBlit then
    Exit(False);
  Inc(FDrawBatchSize, UploadEFB(Transfer));
  DispatchEFBBlit(Blit, Blit.Width);
  Inc(FDrawBatchCount);
  if (FDrawBatchCount >= 32) or (FDrawBatchSize >= 8 * 1024 * 1024) then
    SubmitFullBatch;
  Result := True;
end;

function EFBHostAddress(const Transfer: TGXVulkanEFBTransfer; Offset: Integer): PByte; inline;
begin
  if Offset < EFBPlaneBytes then
    Result := PByte(Transfer.Color) + Offset
  else
    Result := PByte(Transfer.Depth) + (Offset - EFBPlaneBytes);
end;

function TGXVulkanTextures.CacheDeviceTexture(const Data: TBytes; Address: Cardinal; Size: Integer; IsPalette: Boolean; var UploadedBytes: Integer): Integer;
begin
  var Slot := 0;
  while Slot < FDeviceTextureCount do
  begin
    if (FDeviceTextures[Slot].Address = Address) and (FDeviceTextures[Slot].Size = Size) and
      (FDeviceTextures[Slot].IsPalette = IsPalette) then
      Break;
    Inc(Slot);
  end;
  if Slot = FDeviceTextureCount then
  begin
    Result := FDeviceTextureBytes;
    FDeviceTextures[Slot].Address := Address;
    FDeviceTextures[Slot].Size := Size;
    FDeviceTextures[Slot].IsPalette := IsPalette;
    FDeviceTextures[Slot].Offset := Result;
    Inc(FDeviceTextureCount);
    Inc(FDeviceTextureBytes, Size);
  end
  else
  begin
    Result := FDeviceTextures[Slot].Offset;
    // Guest writes can replace image bytes in RAM or palette bytes in TLUT.
    if CompareMem(@FDeviceTextureShadow[Result], @Data[Address], Size) then
      Exit;
  end;
  if UploadedBytes = 0 then
  begin
    // Pending draws still sample the old texture bytes.
    RecordSmallDraws;
    FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT,
      VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT);
  end;
  UpdateDeviceBuffer(FDeviceInput, Result, Data[Address], Size);
  Move(Data[Address], FDeviceTextureShadow[Result], Size);
  Inc(UploadedBytes, Size);
end;

procedure TGXVulkanTextures.SubmitFullBatch;
begin
  // Start overlapping work after two full batches without a CPU consumer.
  SubmitDraws(not FSubmittedSinceReadback);
  FSubmittedSinceReadback := True;
end;

procedure TGXVulkanTextures.FlushDraws;
begin
  SubmitDraws(True);
  FSubmittedSinceReadback := False;
end;

procedure TGXVulkanTextures.WaitSubmittedDraws;
begin
  {$IFDEF MSWINDOWS}
  // Commit a pending copy before recycling the command buffer that owns its fence.
  if FSubmittedDraws = FXFBSubmission then
  begin
    ResolveXFB;
    Exit;
  end;
  {$ENDIF}
  FSubmittedDraws.Wait;
end;

procedure TGXVulkanTextures.SubmitDraws(WaitForCompletion: Boolean);
begin
  var HasDeviceWork := (FDrawBatchCount <> 0) or FSubmittedDraws.Pending;
  try
    RecordSmallDraws;
    if WaitForCompletion then
    begin
      // Readback needs this batch and the preceding submission on the same queue.
      if FCommands.Recording then
        FCommands.Run;
      WaitSubmittedDraws;
    end
    else
    begin
      WaitSubmittedDraws;
      FCommands.Submit;
      // Keep at most one submitted batch while the CPU records into the other buffer.
      var Next := FSubmittedDraws;
      FSubmittedDraws := FCommands;
      FCommands := Next;
    end;
  except
    on E: EVulkanError do
    begin
      if HasDeviceWork then
        FDeviceEFBFailed := True;
      raise;
    end;
  end;
  FDrawBatchSize := 0;
  FDrawBatchCount := 0;
end;

procedure TGXVulkanTextures.UpdateDeviceBuffer(Buffer: TVulkanBuffer; Offset: Integer; const Data; Size: Integer);
begin
  var Source := PByte(@Data);
  while Size > 0 do
  begin
    var Part := Size;
    if Part > 65536 then
      Part := 65536;
    FCommands.Update(Buffer, Offset, Source^, Part);
    Inc(Source, Part);
    Inc(Offset, Part);
    Dec(Size, Part);
  end;
end;

function TGXVulkanTextures.UploadEFB(const Transfer: TGXVulkanEFBTransfer): Integer;
begin
  Result := 0;
  var Region := Transfer.Regions;
  for var Index := 1 to Transfer.RegionCount do
  begin
    UpdateDeviceBuffer(FEFB, Region.Offset, EFBHostAddress(Transfer, Region.Offset)^, Region.Size);
    Inc(Result, Region.Size);
    Inc(Region);
  end;
end;

procedure TGXVulkanTextures.DownloadEFB(const Transfer: TGXVulkanEFBTransfer);
var
  Copies: array[0..127] of VkBufferCopy;
begin
  if FDeviceEFBFailed then
    raise EVulkanError.Create('GameCube Vulkan EFB data is unavailable after a submission failure');
  if not FCommands.Recording then
    FCommands.Start;
  RecordSmallDraws;
  FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT or VK_PIPELINE_STAGE_TRANSFER_BIT,
    VK_ACCESS_SHADER_WRITE_BIT or VK_ACCESS_TRANSFER_WRITE_BIT,
    VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_READ_BIT);
  var Region := Transfer.Regions;
  var Remaining := Transfer.RegionCount;
  while Remaining <> 0 do
  begin
    var Count := Remaining;
    if Count > Length(Copies) then
      Count := Length(Copies);
    for var Index := 0 to Count - 1 do
    begin
      Copies[Index].srcOffset := Region.Offset;
      Copies[Index].dstOffset := Region.Offset;
      Copies[Index].Size := Region.Size;
      Inc(Region);
    end;
    FCommands.Copy(FEFB, FReadback, Slice(Copies, Count));
    Dec(Remaining, Count);
  end;
  FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
    VK_PIPELINE_STAGE_HOST_BIT, VK_ACCESS_HOST_READ_BIT);
  FlushDraws;
  FReadback.Invalidate;
  Region := Transfer.Regions;
  for var Index := 1 to Transfer.RegionCount do
  begin
    Move(FReadback.Data[Region.Offset], EFBHostAddress(Transfer, Region.Offset)^, Region.Size);
    Inc(Region);
  end;
end;

procedure TGXVulkanTextures.MergeBoundingBox(var Bounds: TGXVulkanBoundingBox);
var
  Occupied: array[0..BoundsXWords + BoundsYWords - 1] of Cardinal;
begin
  if not FDeviceBoundsPending then
    Exit;
  if FDeviceEFBFailed then
    raise EVulkanError.Create('GameCube Vulkan bounding box is unavailable after a submission failure');
  if not FCommands.Recording then
    FCommands.Start;
  RecordSmallDraws;
  FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT or VK_PIPELINE_STAGE_TRANSFER_BIT,
    VK_ACCESS_SHADER_WRITE_BIT or VK_ACCESS_TRANSFER_WRITE_BIT,
    VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_READ_BIT);
  FCommands.Copy(FEFB, FReadback, 2 * EFBPlaneBytes, 0, BoundsBytes);
  FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
    VK_PIPELINE_STAGE_HOST_BIT, VK_ACCESS_HOST_READ_BIT);
  FlushDraws;
  FReadback.Read(0, Occupied, SizeOf(Occupied));
  FDeviceBoundsPending := False;
  for var Index := 0 to High(Occupied) do
  begin
    var Bits := Occupied[Index];
    if Bits = 0 then
      Continue;
    var Base := Index * 64;
    var Axis := 0;
    if Index >= BoundsXWords then
    begin
      Dec(Base, BoundsXWords * 64);
      Axis := 2;
    end;
    var First := 0;
    while Bits shr First and 1 = 0 do
      Inc(First);
    var Last := 31;
    while Bits shr Last and 1 = 0 do
      Dec(Last);
    var LowEdge := Word(Base + 2 * First);
    var HighEdge := Word(Base + 2 * Last + 1);
    if LowEdge < Bounds[Axis] then
      Bounds[Axis] := LowEdge;
    if HighEdge > Bounds[Axis + 1] then
      Bounds[Axis + 1] := HighEdge;
  end;
end;

procedure TGXVulkanTextures.DiscardBoundingBox;
begin
  FDeviceBoundsPending := False;
end;

destructor TGXVulkanTextureCache.Destroy;
begin
  FDecoder.Free;
  inherited;
end;

procedure TGXVulkanTextureCache.Reserve(Index, ExtraBytes: Integer);
const
  // The draw being prepared can borrow eight 1024x1024 16-bit textures (48 MiB with decoded pixels).
  CacheBudget = 48 * 1024 * 1024;
begin
  while FBytes + ExtraBytes > CacheBudget do
  begin
    var Oldest := -1;
    for var Slot := Low(FEntries) to High(FEntries) do
      if (Slot <> Index) and (FEntries[Slot].LastUse <> 0) and
        ((Oldest < 0) or (FEntries[Slot].LastUse < FEntries[Oldest].LastUse)) then
        Oldest := Slot;
    // LRU keeps the textures already borrowed by this draw valid.
    var Entry: ^TEntry := @FEntries[Oldest];
    Dec(FBytes, Length(Entry.Source) + Length(Entry.Pixels) * SizeOf(Cardinal));
    Entry^ := Default(TEntry);
  end;
end;

function TGXVulkanTextureCache.Decode(const RAM: TBytes; Address: Cardinal; TilesX, TilesY: Integer; TextureFormat: TGXVulkanTextureFormat): PCardinal;
const
  MinimumTiles: array[TGXVulkanTextureFormat] of Integer = (512, 256, 512, 1024, 1024, 1024);
begin
  Result := nil;
  if FFailed or (TilesX < 1) or (TilesX > MaxTexelsPerSide div TileWidth[TextureFormat]) or
    (TilesY < 1) or (TilesY > MaxTexelsPerSide div TileHeight[TextureFormat]) then
    Exit;
  var Tiles := TilesX * TilesY;
  if Tiles < MinimumTiles[TextureFormat] then
    Exit;
  var Size := Tiles * 32;
  if UInt64(Address) + Cardinal(Size) > UInt64(Length(RAM)) then
    Exit;

  Inc(FUseCounter);
  var Slot := 0;
  for var Index := Low(FEntries) to High(FEntries) do
  begin
    var Entry: ^TEntry := @FEntries[Index];
    if (Length(Entry.Source) = Size) and (Entry.Address = Address) and (Entry.TextureFormat = TextureFormat) and
      (Entry.TilesX = TilesX) and (Entry.TilesY = TilesY) then
    begin
      // Guest CPU, DMA and EFB copies all write to the same MEM1 array.
      if CompareMem(@Entry.Source[0], @RAM[Address], Size) then
      begin
        Entry.LastUse := FUseCounter;
        Exit(@Entry.Pixels[0]);
      end;
      Slot := Index;
      Break;
    end;
    if Entry.LastUse < FEntries[Slot].LastUse then
      Slot := Index;
  end;

  try
    if FDecoder = nil then
      FDecoder := TGXVulkanTextures.Create(FShaderStorage{$IFDEF MSWINDOWS}, FDisplay, FPendingXFB{$ENDIF});
    var Entry: ^TEntry := @FEntries[Slot];
    var ExtraBytes := Size + Tiles * TileWidth[TextureFormat] * TileHeight[TextureFormat] * SizeOf(Cardinal) -
      Length(Entry.Source) - Length(Entry.Pixels) * SizeOf(Cardinal);
    Reserve(Slot, ExtraBytes);
    FDecoder.Decode(RAM[Address], TilesX, TilesY, TextureFormat, Entry.Pixels);
    SetLength(Entry.Source, Size);
    Move(RAM[Address], Entry.Source[0], Size);
    Entry.Address := Address;
    Entry.TextureFormat := TextureFormat;
    Entry.TilesX := TilesX;
    Entry.TilesY := TilesY;
    Entry.LastUse := FUseCounter;
    Inc(FBytes, ExtraBytes);
    Inc(FDecodeCount);
    Result := @Entry.Pixels[0];
  except
    on E: EVulkanError do
    begin
      // An earlier draw can still own the framebuffer on this device.
      FFailed := True;
    end;
  end;
end;

{$ELSE}

function TGXVulkanTextureCache.Decode(const RAM: TBytes; Address: Cardinal; TilesX, TilesY: Integer; TextureFormat: TGXVulkanTextureFormat): PCardinal;
begin
  Result := nil;
end;

{$ENDIF}

constructor TGXVulkanTextureCache.Create(const ShaderStorage: IStorage);
begin
  inherited Create;
  {$IFDEF GC_VULKAN_TEXTURES}
  FShaderStorage := ShaderStorage;
  {$ENDIF}
end;

procedure TGXVulkanTextureCache.PrepareDynamicMip;
begin
  {$IFDEF GC_VULKAN_TEXTURES}
  if FDynamicMipPrepared or FFailed then
    Exit;
  FDynamicMipPrepared := True;
  try
    if FDecoder = nil then
      FDecoder := TGXVulkanTextures.Create(FShaderStorage{$IFDEF MSWINDOWS}, FDisplay, FPendingXFB{$ENDIF});
    FDecoder.PrepareDynamicMip;
  except
    on E: EVulkanError do
      Exit;
  end;
  {$ENDIF}
end;

function TGXVulkanTextureCache.DrawPoints(const RAM: TBytes; var Draw: TGXVulkanPointDraw; const Bounds: TGXVulkanPointBounds; FragmentCount: Integer; const Coordinates: array of Integer; var Pixels: TArray<Cardinal>; EFBWrite: PGXVulkanEFBWrite; ExtraCoordinateCount: Integer; const TLUT: TBytes): Boolean;
begin
  Result := False;
  {$IFDEF GC_VULKAN_TEXTURES}
  if FFailed or FDrawFailed or ((Draw.IndirectMode <> 0) and FIndirectDrawFailed) then
    Exit;
  try
    if FDecoder = nil then
      FDecoder := TGXVulkanTextures.Create(FShaderStorage{$IFDEF MSWINDOWS}, FDisplay, FPendingXFB{$ENDIF});
    Result := FDecoder.DrawPoints(RAM, Draw, Bounds, FragmentCount, Coordinates, Pixels, EFBWrite, ExtraCoordinateCount, TLUT);
    if Result then
      Inc(FDrawCount);
  except
    on E: EVulkanError do
    begin
      if Draw.IndirectMode <> 0 then
        FIndirectDrawFailed := True
      else
        FDrawFailed := True;
    end;
  end;
  {$ENDIF}
end;

function TGXVulkanTextureCache.CopyDisplay(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer; const SourceRows: array of Integer; const RAM: TBytes; Destination, Stride: Cardinal): Boolean;
begin
  Result := False;
  {$IFDEF GC_VULKAN_TEXTURES}
  if FDecoder <> nil then
    Result := FDecoder.CopyDisplay(Blit, Transfer, SourceRows, RAM, Destination, Stride);
  {$ENDIF}
end;

function TGXVulkanTextureCache.ClearEFB(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer): Boolean;
begin
  Result := False;
  {$IFDEF GC_VULKAN_TEXTURES}
  if FDecoder <> nil then
    Result := FDecoder.ClearEFB(Blit, Transfer);
  {$ENDIF}
end;

function TGXVulkanTextureCache.SupportsDepthPlane: Boolean;
begin
  {$IFDEF GC_VULKAN_TEXTURES}
  Result := (FDecoder <> nil) and FDecoder.SupportsDepthPlane;
  {$ELSE}
  Result := False;
  {$ENDIF}
end;

procedure TGXVulkanTextureCache.MergeBoundingBox(var Bounds: TGXVulkanBoundingBox);
begin
  {$IFDEF GC_VULKAN_TEXTURES}
  if FDecoder <> nil then
    FDecoder.MergeBoundingBox(Bounds);
  {$ENDIF}
end;

procedure TGXVulkanTextureCache.DiscardBoundingBox;
begin
  {$IFDEF GC_VULKAN_TEXTURES}
  if FDecoder <> nil then
    FDecoder.DiscardBoundingBox;
  {$ENDIF}
end;

{$IFDEF MSWINDOWS}
procedure TGXVulkanTextureCache.ConfigureDisplay(const Display: IGameCubeDisplayDevice; PendingXFB: PGameCubeRAMRange);
begin
  if FDecoder = nil then
  begin
    FDisplay := Display;
    FPendingXFB := PendingXFB;
  end;
end;

procedure TGXVulkanTextureCache.ResolveXFB;
begin
  if FDecoder <> nil then
    FDecoder.ResolveXFB;
end;

procedure TGXVulkanTextureCache.DiscardXFB;
begin
  if FDecoder <> nil then
    FDecoder.DiscardXFB;
end;

function TGXVulkanTextureCache.BuildDisplayFrame(const Layout: TGameCubeScanout; const RAM: TBytes): TVulkanBuffer;
begin
  if FDecoder <> nil then
    Exit(FDecoder.BuildDisplayFrame(Layout, RAM));
  Result := nil;
end;
{$ENDIF}

procedure TGXVulkanTextureCache.DownloadEFB(const Transfer: TGXVulkanEFBTransfer);
begin
  {$IFDEF GC_VULKAN_TEXTURES}
  if FDecoder = nil then
    raise EVulkanError.Create('GameCube Vulkan EFB is unavailable');
  FDecoder.DownloadEFB(Transfer);
  {$ENDIF}
end;

{$IFDEF GC_VULKAN_TEXTURES}
initialization
  ShaderCacheLock := TCriticalSection.Create;

finalization
  ShaderCacheLock.Free;
{$ENDIF}

end.

