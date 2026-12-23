unit GC.GX.VulkanTextures;

interface

{$I ..\..\Core.Definitions.Inc}

uses
  System.SysUtils, Core.Storage.Types, GC.GX.Backend, GC.Memory.Types
  {$IFDEF GC_VULKAN_TEXTURES}, GC.Video, System.Classes, System.SyncObjs,
  RM.Vulkan.Compute, RM.Vulkan.Bindings{$ENDIF};

const
  {$IFDEF GC_VULKAN_TEXTURES}
  GameCubeVulkanTexturesSupported = True;
  {$ELSE}
  GameCubeVulkanTexturesSupported = False;
  {$ENDIF}
  GXMaxDrawWidth = GC.GX.Backend.GXMaxDrawWidth;
  GXMaxDrawHeight = GC.GX.Backend.GXMaxDrawHeight;
  GXGeometryTileWidth = GC.GX.Backend.GXGeometryTileWidth;
  GXGeometryTileHeight = GC.GX.Backend.GXGeometryTileHeight;
  GXGeometryMinTriangles = GC.GX.Backend.GXGeometryMinTriangles;
  GXMaxDrawCoordinateCount = GC.GX.Backend.GXMaxDrawCoordinateCount;
  GXClipFanSlots = GC.GX.Backend.GXClipFanSlots;
  GXXFInputHeaderWords = GC.GX.Backend.GXXFInputHeaderWords;
  GXXFInputVertexCountWord = GC.GX.Backend.GXXFInputVertexCountWord;
  GXXFRegisterCount = GC.GX.Backend.GXXFRegisterCount;
  GXDrawIndirectWords = GC.GX.Backend.GXDrawIndirectWords;
  GXDrawIndirectOffset = GC.GX.Backend.GXDrawIndirectOffset;
  GXPointTevStages = GC.GX.Backend.GXPointTevStages;
  GXPointIndirectStages = GC.GX.Backend.GXPointIndirectStages;
  GXPointSamplers = GC.GX.Backend.GXPointSamplers;
  GXMaxDrawAxisValues = GC.GX.Backend.GXMaxDrawAxisValues;
  GXPointWriteColor = GC.GX.Backend.GXPointWriteColor;
  GXPointWriteAlpha = GC.GX.Backend.GXPointWriteAlpha;
  GXBlendFactorsAndEquation = GC.GX.Backend.GXBlendFactorsAndEquation;
  GXBlendSourceAlphaReplace = GC.GX.Backend.GXBlendSourceAlphaReplace;
  GXPointUseTexture = GC.GX.Backend.GXPointUseTexture;
  GXPointUseRaster = GC.GX.Backend.GXPointUseRaster;
  GXPointReadTexture = GC.GX.Backend.GXPointReadTexture;
  GXPointMoveColor = GC.GX.Backend.GXPointMoveColor;
  GXPointMoveAlpha = GC.GX.Backend.GXPointMoveAlpha;
  GXPointKonstColor = GC.GX.Backend.GXPointKonstColor;
  GXPointKonstAlpha = GC.GX.Backend.GXPointKonstAlpha;
  GXPointLinearFilter = GC.GX.Backend.GXPointLinearFilter;
  GXPointAxisTable = GC.GX.Backend.GXPointAxisTable;
  GXPointFragmentCoords = GC.GX.Backend.GXPointFragmentCoords;
  GXPointTextureFormatShift = GC.GX.Backend.GXPointTextureFormatShift;
  GXPointTextureSwapShift = GC.GX.Backend.GXPointTextureSwapShift;
  GXPointDynamicRaster = GC.GX.Backend.GXPointDynamicRaster;
  GXPointDynamicMip = GC.GX.Backend.GXPointDynamicMip;
  GXPointPackedCoords = GC.GX.Backend.GXPointPackedCoords;
  GXPointGeometryLOD = GC.GX.Backend.GXPointGeometryLOD;
  GXPointGeometryMinLinear = GC.GX.Backend.GXPointGeometryMinLinear;
  GXPointGeometryNearestMip = GC.GX.Backend.GXPointGeometryNearestMip;
  GXPointGeometryModifiedLOD = GC.GX.Backend.GXPointGeometryModifiedLOD;
  GXPointFilterLinear = GC.GX.Backend.GXPointFilterLinear;
  GXPointFilterOffsetShift = GC.GX.Backend.GXPointFilterOffsetShift;
  GXPointMipLevelShift = GC.GX.Backend.GXPointMipLevelShift;
  GXPointMipFractionShift = GC.GX.Backend.GXPointMipFractionShift;
  GXGeometryMaxTiles = ( GXMaxDrawWidth div GXGeometryTileWidth) * (GXMaxDrawHeight div GXGeometryTileHeight);
  GXGeometryHeaderWords = 20;
  {$IF Defined(GC_PARALLEL_GX) and not Defined(GC_SYNC_VULKAN_RECORDING)}
  // Submit smaller packets while the worker records ahead of the next
  // CPU readback. Extra slots avoid waiting to reuse the oldest packet.
  GXDrawBatchLimit = 64;
  GXDrawCommandCount = 5;
  {$ELSE}
  GXDrawBatchLimit = 32;
  GXDrawCommandCount = 3;
  {$ENDIF}
  GXDrawUploadBudget = 8 * 1024 * 1024;
  GXHardwareDrawDataBudget = 4 * 1024 * 1024;
  GXHardwareInputWords = 2 * GXMaxDrawCoordinateCount;
  GXResidentVertexWords = 24 * 1024 * 1024 div SizeOf(Integer);
  GXVertexCacheSlots = 8192;
  GXVertexCacheProbes = 4;
  GXXFClipVertexWords = 30;
  GXDirectVaryingGroups = 14; // 44 triangle words plus one STQ triplet per vertex.
  GXDirectCachedVaryingGroups = 12; // 44 triangle words, three vertex offsets and the STQ map.
  // Larger runs use the batch clip test and its exact clipped-index fallback.
  GXMaxCPUClipCheckVertices = 48;
  GXHardwareCoordinateWords = 4 * GXMaxDrawCoordinateCount;
  // The vertex shader receives signed IDs: 3 * (packet * arena size + record) + corner.
  GXHardwareEncodedPackets = ( High(Integer) div 3 + 1) div GXHardwareCoordinateWords;
  GXBatchVertexOffsets = 3;
  // The XF vertex programs address these four windows. Matrix rows can
  // extend up to eight words beyond the last selectable matrix index.
  GXBatchNormalBase = $108;
  GXBatchPostBase = GXBatchNormalBase + $68;
  GXBatchControlBase = GXBatchPostBase + $180;
  GXBatchRegisterWords = GXBatchControlBase + $58;
  GXBatchInputStart = GXBatchRegisterWords + GXHardwareEncodedPackets * GXBatchVertexOffsets;
  GXHardwareIndexWords = ( GXHardwareCoordinateWords div 44) * 3;
  GXHardwareClipFlagWord = GXHardwareIndexWords + GXHardwareEncodedPackets * GXDrawIndirectWords;
  GXHardwareDirectCommandWord = GXHardwareClipFlagWord + GXHardwareEncodedPackets;

type
  TGXVulkanTextureFormat = GC.GX.Backend.TGXTextureFormat;

  TGXVulkanSpan = GC.GX.Backend.TGXSpan;

  TGXVulkanPointStage = GC.GX.Backend.TGXPointStage;

  TGXVulkanPointMatrix = GC.GX.Backend.TGXPointMatrix;

  TGXVulkanPointDraw = GC.GX.Backend.TGXPointDraw;

  TGXVulkanPointBounds = GC.GX.Backend.TGXPointBounds;

  TGXVulkanEFBDepthPlane = GC.GX.Backend.TGXEFBDepthPlane;

  TGXVulkanEFBPointState = GC.GX.Backend.TGXEFBPointState;

  TGXVulkanEFBRegion = GC.GX.Backend.TGXEFBRegion;

  PGXVulkanEFBRegion = GC.GX.Backend.PGXEFBRegion;

  TGXVulkanBoundingBox = GC.GX.Backend.TGXBoundingBox;

  TGXVulkanEFBTransfer = GC.GX.Backend.TGXEFBTransfer;

  TGXVulkanEFBWrite = GC.GX.Backend.TGXEFBWrite;

  PGXVulkanEFBWrite = GC.GX.Backend.PGXEFBWrite;

  TGXVulkanEFBBlit = GC.GX.Backend.TGXEFBBlit;

  TGXAttachmentTransferPush = record
    Left, Top, Width, Height: Integer;
    Mode, ColorMask, Color, Depth: Cardinal;
    PixelFormat, BlendMode, DestAlpha, ZMode, DepthFormat: Cardinal;
  end;

  TGXVulkanEFBReadbackSpan = record
    SourceWord, DestWord, RowWords, Rows: Integer;
  end;


{$IFDEF GC_VULKAN_TEXTURES}
const
  GXSmallDrawLimit = 8;
  GXSmallCoordinateLimit = 64 * 1024;
{$ENDIF}

type
{$IFDEF GC_VULKAN_TEXTURES}
  TGXShaderKind = (gsCMPR, gsIntensity, gsEFBTransfer, gsRaster, gsIndirect, gsMip, gsDynamicMip,
    gsGrouped, gsGroupedMip, gsGeometry, gsGeometryMip, gsGeometryFog, gsGeometryFogMip, gsGeometryIndirect, gsGeometryIndirectMip,
    gsGeometryIndirectFog, gsGeometryIndirectFogMip, gsGeometryFogZ, gsGeometryFogZMip,
    gsGeometryIndirectFogZ, gsGeometryIndirectFogZMip, gsGeometryZ, gsGeometryZMip, gsGeometryIndirectZ,
    gsGeometryIndirectZMip, gsRasterVertex, gsRasterSetup, gsVertexXF, gsRasterClip, gsRasterCompact, gsRasterBatchCompact, gsAttachmentTransfer, gsAttachmentImageTransfer, gsVI);

  TGXGeometryShaderKind = gsGeometry..gsGeometryIndirectZMip;

const
  EFBAttachmentProgrammable = 9;
  GXTevHotUses = 12;
  GXTevVariantLimit = 64;
  GXTevObservationSlots = 256;
  GXTevQueueLimit = 4;
  GXTevProfileLimit = 16;
  MaxPendingEFBCopies = 8;
  EFBTextureSlots = 8;
  EFBTextureSlotBytes = 2 * 1024 * 1024;
  // VI can still be scanning the previous XFB while GX draws the next one.
  XFBSlots = 3;
  EFBTextureSetBase = 1 + XFBSlots;
  MaxXFBBytes = 640 * 2 * 1024;

type
  TGXEFBImage = record
    Image: VkImage;
    View: VkImageView;
    Memory: VkDeviceMemory;
  end;

  PGXEFBImage = ^TGXEFBImage;

  IGameCubeDisplayDevice = interface(IGXDisplayDevice)
    ['{F41740D0-17EF-4A51-8474-95763425D6F1}']
    function GetCompute: TVulkanCompute;
    property Compute: TVulkanCompute read GetCompute;
  end;

  IGXVulkanFrame = interface(IGXDeviceFrame)
    ['{584FA418-B786-4A80-B37E-3503D939D6D1}']
    function GetBuffer: TVulkanBuffer;
    property Buffer: TVulkanBuffer read GetBuffer;
  end;

  PGXCapturedXFB = ^TGXCapturedXFB;

  TGXCapturedXFB = record
    Address, Stride, RowBytes, Rows: Cardinal;
    Readback: TVulkanBuffer;
  end;

  PGXResidentEFBTexture = ^TGXResidentEFBTexture;

  TGXResidentEFBTexture = record
    Range, Overwritten: TGameCubeRAMRange;
    Readback: TVulkanBuffer;
    Shadow: TBytes;
    LastUse: UInt64;
    RAMPublished: Boolean;
  end;

  TPointPush = record
    Bounds: TGXVulkanPointBounds;
    EFB: TGXVulkanEFBPointState;
  end;

  // The storage layout is shared with the XF, clip and compact shaders.
  TRasterBatchEntry = record
    Triangles, Stride, RunLength, CoordinateBase, IndexBase: Integer;
    HeaderBase, RegisterBase, VertexBase, ClipBase, XFGroupsEnd, ClipGroupsEnd, DenseIndexBase, ClipFlagWord, DirectIndexBase: Integer;
  end;

  PGXDeviceTexture = ^TGXDeviceTexture;

  TGXDeviceTexture = record
    Address: Cardinal;
    Size, Offset: Integer;
    Primitive, ValidationEpoch, RAMVersion: UInt64;
    IsPalette, ShadowValid: Boolean;
    OverlayEpoch: UInt64;
    Overlay: TGameCubeRAMRange;
  end;

  TGroupedPoint = record
    Push: TPointPush;
    CoordinateBase: Integer;
  end;

  PGXPendingEFBCopy = ^TGXPendingEFBCopy;

  TGXPendingEFBCopy = record
    Range: TGameCubeRAMRange;
    Submission: TVulkanCommands;
    Readback: TVulkanBuffer;
    RAM: TGameCubeRAM;
    Stride, RowBytes, Rows: Cardinal;
    Sequence: UInt64;
    DeviceOffset: Integer; // Nonnegative while the staging readback is still deferred.
    IsTexture: Boolean;
    function TouchesRAM(Address, Count: Cardinal): Boolean;
  end;

  PGXTevProgram = ^TGXTevProgram;

  TGXTevProgram = packed record
    Count: Cardinal;
    Stages: array[0..GXPointTevStages - 1] of record
      ColorOp, AlphaOp, Flags: Cardinal;
    end;
  end;

  TGXRasterPath = (rpBase, rpDirect, rpCached, rpInterpolated, rpCachedInterpolated);

  TGXTevKey = packed record
    Kind: TGXGeometryShaderKind;
    DepthRule: ShortInt;
    Batched: Boolean;
    Path: TGXRasterPath;
    ProgramState: TGXTevProgram;
  end;

  TGXTevVariant = record
    Key: TGXTevKey;
    Vertex: VkShaderModule;
    Pipeline: Int64; // published by the compiler worker
    BindCount: Cardinal;
  end;

  TGXVulkanTextures = class;

  // One immutable request per kernel or graphics pipeline. Only the GX thread
  // touches descriptors and command buffers. Workers publish completed
  // objects, which stay owned by the job until the next matching draw.
  TGXPipelineJob = record
    Kind: TGXShaderKind;
    DepthRule: Integer;
    Graphics, resident, Batched: Boolean;
    Path: TGXRasterPath;
    Vertex: VkShaderModule;
    Kernel: TVulkanKernel;
    Pipeline: VkPipeline;
    Submitted: Boolean;
    Done: Integer;
  end;

  PGXPipelineJob = ^TGXPipelineJob;

  TGXPipelineCompiler = class(TThread)
  private
    const
      MaxStartupJobs = 40;
      DepthRules = EFBAttachmentProgrammable + 1;
      LastSlot = DepthRules * (2 + Ord(High(TGXRasterPath))) - 1;
      // Vertex XF paths never use programmable attachments. Reserve their
      // last unused slot for indexed draws to the storage-buffer EFB.
      BufferBatchSlot = LastSlot;
  private
    FOwner: TGXVulkanTextures;
    FWake: TSemaphore;
    FNext, FCompleted: Integer;
    FProfileFile: string;
    FProfileKey, FPrevious, FRequested: TBytes;
    FHelpers: array[0..6] of TThread;
    FReady: TEvent;
    FJobs: array[gsEFBTransfer..gsAttachmentImageTransfer, -3..LastSlot] of TGXPipelineJob;
    FQueue: array[0..(Ord(gsAttachmentImageTransfer) - Ord(gsEFBTransfer) + 1) * (LastSlot + 4) - 1] of PGXPipelineJob;
    FCount: Integer;
    function ProfileIndex(Kind: TGXShaderKind; Slot: Integer): Integer; inline;
    {$IFDEF GC_PARALLEL_GX}
    procedure LoadProfile(const Title: string);
    procedure PrimeDirect(Kind: TGXGeometryShaderKind; Rule: Integer);
    procedure Prime(Kind: TGXShaderKind; Slot: Integer; Vertex: VkShaderModule = 0);
    procedure FinishStartup;
    {$ENDIF}
    function Enqueue(Kind: TGXShaderKind; Slot: Integer; Vertex: VkShaderModule = 0; Path: TGXRasterPath = rpBase): PGXPipelineJob;
    function Request(Kind: TGXShaderKind; Slot: Integer; Vertex: VkShaderModule = 0; Path: TGXRasterPath = rpBase): PGXPipelineJob;
    function RequestKernel(Kind: TGXShaderKind; Alternate: Boolean): PGXPipelineJob;
    function KernelPending(Kind: TGXShaderKind): Boolean;
    procedure QueueVertexSetup;
    function TakeRaster(Kind: TGXShaderKind; DepthRule: Integer; Batched: Boolean; Vertex: VkShaderModule; Path: TGXRasterPath = rpBase): VkPipeline;
  protected
    procedure Execute; override;
  public
    constructor Create(Owner: TGXVulkanTextures);
    destructor Destroy; override;
  end;

  TGXTevCompiler = class(TThread)
  private
    FOwner: TGXVulkanTextures;
    FWake: TEvent;
    FSubmitted, FCompleted: Integer;
  protected
    procedure Execute; override;
  public
    constructor Create(Owner: TGXVulkanTextures);
    destructor Destroy; override;
    function HasRoom(Reserve: Integer = 0): Boolean;
    procedure Submit(Count: Integer);
  end;

  TGXVulkanTextures = class
  private
    FCompute: TVulkanCompute;
    FDisplay: IGameCubeDisplayDevice;
    FXFB, FDisplayUpload: TVulkanBuffer;
    FDisplayPixels, FDisplaySource: array[0..1] of TVulkanBuffer;
    FDisplaySlot: Integer;
    FXFBSyncReadbacks: array[0..XFBSlots - 1] of TVulkanBuffer;
    FXFBCaptures: array[0..XFBSlots - 1] of TGXCapturedXFB;
    FXFBNext: Integer;
    FDisplayCommands: TVulkanCommands;
    FMemoryCopies: array[0..MaxPendingEFBCopies - 1] of TGXPendingEFBCopy;
    FMemoryCopyCount: Integer;
    // The shader reads packed GX bytes, so views with different formats can
    // share a slot. The ordinary upload arena never overwrites these slots.
    FResidentEFBTextures: array[0..EFBTextureSlots - 1] of TGXResidentEFBTexture;
    FResidentEFBEnabled: Boolean;
    FResidentEFBRange: TGameCubeRAMRange;
    FResidentEFBClock, FResidentEFBHits, FCopyEpoch: UInt64;
    // The scanout may hold on to the last XFB after it has left the queue.
    FMemoryReadbacks: array[0..MaxPendingEFBCopies + XFBSlots - 1] of TVulkanBuffer;
    FPendingMemoryCopy: PGameCubeRAMRange;
    FRAMVersions: PGameCubeRAMVersions;
    FDisplayKernel: TVulkanKernel;
    FDisplayFailed: Boolean;
    FShaderStorage: IStorage;
    FPipelineCacheFile: string;
    FPipelineCacheKey: TBytes;
    FInput, FOutput, FReadback, FDrawInput, FDrawCoordinates: TVulkanBuffer;
    FEFB, FDeviceInput, FDeviceDraw, FDeviceCoordinates: TVulkanBuffer;
    FTextureReadback: TVulkanBuffer;
    FDrawBatchSize, FDrawBatchCount: Integer;
    FHardwareBatchReady, FProgrammableBatchRequested, FBufferBatchFailed: Boolean;
    FHardwareBatchFailed: array[Boolean] of Boolean;
    FDirectRequested: Boolean;
    FDirectLargeRequested, FDirectLargeFailed, FDirectInterpolationFailed: Boolean;
    FNativeInterpolation, FNativeInterpolationFailed: Boolean;
    FNativeVertex: VkShaderModule;
    FNativePipelines: array[gsGeometry..gsGeometryIndirectFogMip, 0..EFBAttachmentNoDepth] of VkPipeline;
    FDirectFailed: Boolean;
    FHardwareDirect: TArray<ShortInt>; // Candidates: -1 full clip, 0 vertex XF, 1 dense compute setup.
    FDirectIndexBuffer: TVulkanBuffer;
    FDirectIndices: TArray<Integer>;
    FDirectIndexCount: Integer;
    FDirectSets: array[Boolean] of VkDescriptorSet;
    FDirectVertex: array[Boolean, Boolean] of VkShaderModule;
    FDirectPipelines: array[TGXGeometryShaderKind, 0..EFBAttachmentNoDepth, Boolean, Boolean] of VkPipeline;
    FHardwareBatchCount, FHardwareCoordinateCount, FHardwareIndexCount: Integer;
    FHardwareCoordinates, FHardwareDrawData, FHardwareParams, FHardwareIndices, FHardwarePlanBuffer: TVulkanBuffer;
    FHardwarePool: array[Boolean] of VkDescriptorPool;
    FHardwareSet: array[Boolean] of VkDescriptorSet;
    FHardwareDraws, FHardwareRunDraws: TArray<TVulkanStorageDraw>;
    FHardwareRunPushes: TArray<TPointPush>;
    FHardwarePointParams: TArray<TGroupedPoint>;
    FHardwarePlan: TArray<TRasterBatchEntry>;
    FBatchInput, FBatchClipVertices: TVulkanBuffer;
    FBatchXFKernel, FBatchClipKernel: TVulkanKernel;
    FBatchInputWords: TArray<Integer>;
    FVertexCache: array[0..GXVertexCacheSlots - 1] of record
      Base, Words: Integer;
    end;
    FVertexEnd, FVertexUploaded: Integer;
    FVertexCacheFull: Boolean;
    FBatchRegistersValid, FBatchRegistersDirty: Boolean;
    FBatchInputCount, FBatchClipCount, FBatchRegisterBase, FBatchXFGroups, FBatchClipGroups: Integer;
    FHardwareTev: TArray<TGXTevKey>;
    FTevEnabled: Boolean;
    FPipelineCompiler: TGXPipelineCompiler;
    FGeometryPrimed, FGeometryPending: Boolean;
    FTevCompiler: TGXTevCompiler;
    FTevProfileFile: string;
    FTevProfileKey: TBytes;
    FTevKnownKeys: TArray<TGXTevKey>;
    FTevVariants: array[0..GXTevVariantLimit - 1] of TGXTevVariant;
    FTevVariantCount: Integer;
    FTevObservations: array[0..GXTevObservationSlots - 1] of record
      Key: TGXTevKey;
      Hash: Cardinal;
      Hits, VariantIndex: Integer;
    end;
    FSpecializedTevDraws: UInt64;
    FIndexedDrawCount, FRenderPassCount, FSpanDrawCount: UInt64;
    FDeviceEFBFailed, FBlitFailed, FMipFailed, FDynamicMipFailed, FDeviceBoundsPending, FPixelMetricsPending: Boolean;
    FDeviceTextureShadow: TBytes;
    FTextureMemoryScoped: Boolean;
    FTextureValidationEpoch: UInt64;
    FDeviceTextureSlots: array[0..511] of Word;
    FDeviceTextures: array[0..255] of TGXDeviceTexture;
    FDeviceTextureCount, FDeviceTextureBytes: Integer;
    FCMPRKernel, FIntensityKernel, FDrawKernel, FIndirectKernel, FMipKernel, FBlitKernel, FResidentBlitKernel: TVulkanKernel;
    FResidentBlitFailed: Boolean;
    FReadbackSpans: TArray<TGXVulkanEFBReadbackSpan>;
    FPackedEFBReadback: Boolean;
    FCommands: TVulkanCommands;
    FCommandWorker: TVulkanCommandWorker;
    FDrawCommands: array[0..GXDrawCommandCount - 1] of TVulkanCommands;
    FDrawCommandIndex: Integer;
    FDynamicMipKernel: TVulkanKernel;
    FGroupKernels: array[Boolean, Boolean] of TVulkanKernel;
    FGroupSingleKernels: array[0..GXSmallDrawLimit - 1] of TVulkanKernel;
    FGroupParamsBuffer, FGroupDrawBuffer, FGroupCoordBuffer: TVulkanBuffer;
    FGroupCoordinates: TArray<Integer>;
    FGroupDraws: TArray<TGXVulkanPointDraw>;
    FGroupParams: array[0..GXSmallDrawLimit - 1] of TGroupedPoint;
    FGroupDrawBytes, FGroupAxisBytes: array[0..GXSmallDrawLimit - 1] of Integer;
    FGroupCount, FGroupCoordinateCount: Integer;
    FGroupFailed: array[Boolean, Boolean] of Boolean;
    FGroupUsesMip, FGroupResident, FGroupUsesDepth: Boolean;
    FGeometryKernels: array[TGXGeometryShaderKind] of TVulkanKernel;
    FResidentDrawKernels: array[gsRaster..gsGeometryIndirectZMip] of TVulkanKernel;
    FGeometryFailed: array[TGXGeometryShaderKind] of Boolean;
    FResidentDrawFailed: array[gsRaster..gsGeometryIndirectZMip] of Boolean;
    FRasterPass: VkRenderPass;
    FAttachmentPass: array[Boolean] of VkRenderPass;
    FAttachmentFramebuffer: array[Boolean] of VkFramebuffer;
    FAttachmentBounds, FAttachmentDepthChanges: TGXVulkanPointBounds;
    // While an attachment region is resident, FEFB may hold a copy of it for reads.
    FAttachmentShadowValid: Boolean;
    FAttachmentDirty, FAttachmentHasDepth, FAttachmentDepthInImage, FAttachmentLastProgrammable: Boolean;
    FAttachmentStorageView: VkImageView;
    FAttachmentBlendFailed: Boolean;
    FAttachments: array[0..1] of TGXEFBImage;
    FAttachmentPipelines: array[TGXGeometryShaderKind, 0..EFBAttachmentProgrammable] of VkPipeline;
    FAttachmentBatchPipelines: array[TGXGeometryShaderKind, EFBAttachmentUnavailable..EFBAttachmentProgrammable] of VkPipeline;
    FAttachmentTransferKernel: TVulkanKernel;
    FAttachmentColor, FAttachmentDepth: TVulkanBuffer;
    FAttachmentRequested, FAttachmentFailed, FAttachmentInitialized: Boolean;
    FAttachmentDrawCount, FAttachmentBlendCount: UInt64;
    FRasterFramebuffer: VkFramebuffer;
    FRasterSetLayout: array[Boolean] of VkDescriptorSetLayout;
    FRasterLayout: array[Boolean] of VkPipelineLayout;
    FRasterSet: array[Boolean] of VkDescriptorSet;
    FRasterPool: array[Boolean] of VkDescriptorPool;
    FRasterVertex, FSpanVertex: VkShaderModule;
    FSpanPipelines: array[TGXShaderKind] of VkPipeline;
    FSpanPipelineFailed: array[TGXShaderKind] of Boolean;
    FRasterSetup: TVulkanKernel;
    FRasterSetupBatchBound: Boolean;
    FRasterSetupInput: TVulkanBuffer;
    FRasterSetupFailed: Boolean;
    FXFKernel, FClipKernel, FCompactKernel, FBatchCompactKernel: TVulkanKernel;
    FClipVertices: TVulkanBuffer;
    FXFInputValid: Boolean;
    FXFInputShadow: array[0..GXXFRegisterCount - 1] of Cardinal;
    FFullXFFailed: Boolean;
    FRasterPipelines: array[TGXGeometryShaderKind] of VkPipeline;
    FRasterFailed: Boolean;
    procedure BindXFB(Kernel: TVulkanKernel);
    function CaptureXFB(Destination, RowBytes, Rows, Stride: Cardinal): Integer;
    function PrepareSmallDraws(UsesMip, resident: Boolean): Boolean;
    procedure BeginResidentDispatch(UsesDepth: Boolean);
    procedure EndResidentDispatch;
    procedure RecordSmallDraws;
    procedure UploadSmallDraw(Index: Integer; Buffer: TVulkanBuffer; Offset: Integer);
    procedure QueueSmallDraw(const Draw: TGXVulkanPointDraw; const Push: TPointPush; DrawBytes, AxisBytes: Integer; const Coordinates: array of Integer; CoordinateCount: Integer; SingleKernel: TVulkanKernel; UsesMip, resident: Boolean);
    function BuildShaderCode(Kind: TGXShaderKind; Raster, Attachments, Programmable, Batched: Boolean; Tev: PGXTevProgram; Direct: Boolean = False; Interpolate: Boolean = False; CachedXF: Boolean = False): TArray<Cardinal>;
    function ShaderCode(Kind: TGXShaderKind; Raster: Boolean = False; Attachments: Boolean = False; Programmable: Boolean = False; Batched: Boolean = False): TArray<Cardinal>;
    procedure PrepareRasterResources(Programmable: Boolean = False);
    procedure PrepareDisplay;
    procedure PrepareDeviceEFB;
    {$IFDEF GC_PARALLEL_GX}
    procedure PrimePipelines(const Title: string);
    {$ENDIF}
    procedure PrimeGeometry;
    procedure FinishGeometryPrep;
    function PrepareSpanPipeline(Kind: TGXShaderKind): Boolean;
    procedure RecordSpan(Kind: TGXShaderKind; const Push: TPointPush; const Bounds: TGXVulkanPointBounds);
    procedure BindRasterDescriptors(Descriptors: VkDescriptorSet; Programmable: Boolean; Batched: Boolean = False; Direct: Boolean = False; CachedXF: Boolean = False);
    function PrepareDirectRaster(Kind: TGXGeometryShaderKind; DepthRule: Integer; CachedXF: Boolean = False; Interpolate: Boolean = False): Boolean;
    function PrepareInterpolatedRaster(Kind: TGXGeometryShaderKind; DepthRule: Integer): Boolean;
    procedure QueueDirectIndices(Slot, Primitive, Triangles: Integer);
    procedure PrepareHardwareBatch;
    procedure PrepareHardwareBatchSet(Programmable: Boolean);
    procedure PrepareBatchGeometry;
    function CacheBatchVertices(const Input: TGXXFInput; Words: Integer): Integer;
    procedure QueueBatchGeometry(Slot: Integer; const Coordinates: array of Integer; Count, Vertices: Integer; const Input: TGXXFInput);
    procedure FlushHardwareBatch;
    function CanQueueHardwareDraw(HasDepth, Programmable: Boolean; CoordinateWords, IndexWords: Integer): Boolean;
    function CreateRasterPipeline(DepthRule: Integer; const Code: TArray<Cardinal>; Cache: VkPipelineCache = 0; VertexModule: VkShaderModule = 0): VkPipeline;
    function FindTevObservation(const Key: TGXTevKey): Integer;
    function QueueTev(Index: Integer; Reserve: Integer = 0; Vertex: VkShaderModule = 0): Boolean;
    function SpecializeTev(const Key: TGXTevKey; Universal: VkPipeline; Vertex: VkShaderModule = 0): VkPipeline;
    procedure LoadTevProfile(const Title: string);
    procedure SaveTevProfile;
    procedure PrewarmTev(DepthRule: Integer; Batched: Boolean; Path: TGXRasterPath = rpBase; Vertex: VkShaderModule = 0);
    function PrepareRasterPipeline(Kind: TGXGeometryShaderKind; DepthRule: Integer = -1; Batched: Boolean = False): Boolean;
    procedure PrepareAttachmentImages;
    procedure PrepareAttachments;
    procedure FlushAttachments(KeepResident: Boolean = False);
    procedure ExtendAttachments(const Bounds: TGXVulkanPointBounds);
    function AttachmentContains(X, Y, Width, Height: Integer): Boolean; inline;
    function UploadTouchesAttachments(const Transfer: TGXVulkanEFBTransfer): Boolean;
    procedure TrackResidentDepth(X, Y, Width, Height: Integer);
    procedure CopyResidentDepth(ToImage: Boolean);
    procedure MoveResidentDepth(ToImage: Boolean);
    procedure TransferAttachments(const Bounds: TGXVulkanPointBounds; ToAttachments, HasDepth, DepthInImage: Boolean);
    procedure RecordRaster(Kind: TGXGeometryShaderKind; Vertices: Integer; const Push: TPointPush; const Bounds: TGXVulkanPointBounds; DepthRule, Slot, IndexWord: Integer; const Tev: TGXTevProgram; DirectMode: ShortInt = -1);
    function PrepareFullXF: Boolean;
    function DeviceShaderStages: Cardinal;
    procedure LoadPipelineCache;
    procedure SavePipelineCache;
    procedure BindPointDeviceSet;
    procedure BindDeviceKernel(Kernel: TVulkanKernel);
    function CreateSetupKernel(Kind: TGXShaderKind; Batched: Boolean): TVulkanKernel;
    function TakeSetupKernel(Kind: TGXShaderKind; Batched: Boolean): TVulkanKernel;
    function CreateDrawKernel(Kind: TGXShaderKind; resident: Boolean): TVulkanKernel;
    function TakeDrawKernel(Kind: TGXShaderKind; resident: Boolean): TVulkanKernel;
    function PrepareDeviceKernel(var Kernel: TVulkanKernel; Kind: TGXShaderKind; resident: Boolean = False): Boolean;
    procedure WaitDrawCommands(Commands: TVulkanCommands);
    procedure SubmitDraws(WaitForCompletion: Boolean; RetireAll: Boolean = True);
    procedure SubmitFullBatch;
    procedure FlushDraws;
    function CreateBlitKernel(resident: Boolean): TVulkanKernel;
    procedure PrepareEFBBlitKernel(var Kernel: TVulkanKernel; resident: Boolean);
    procedure BindBlitOutput(Kernel: TVulkanKernel; SetIndex: Integer; Buffer: TVulkanBuffer; Offset: UInt64 = 0; Size: UInt64 = VK_WHOLE_SIZE);
    function BeginEFBBlit(out Kernel: TVulkanKernel; KeepResident: Boolean = False): Boolean;
    function AcquireMemoryReadback(ReplacesAddress: Cardinal = 0; ReplacesBytes: Cardinal = 0): TVulkanBuffer;
    function SelectEFBTextureSlot(Address, Size: Cardinal): Integer;
    function FindEFBTexture(const RAM: TGameCubeRAM; Address, Size: Cardinal): Integer;
    procedure QueueMemoryCopy(Readback: TVulkanBuffer; const RAM: TGameCubeRAM; Destination, Stride, RowBytes, Rows: Cardinal; IsTexture: Boolean; TextureSlot: Integer = -1);
    procedure StageMemoryCopy(Index: Integer);
    procedure CommitMemoryCopies(Selected: Cardinal);
    function TextureCopySequence(Address, Count: Cardinal): UInt64;
    procedure UploadTextureCopy(Address: Cardinal; Size, Offset: Integer);
    procedure DispatchEFBBlit(Kernel: TVulkanKernel; const Blit: TGXVulkanEFBBlit; Columns: Integer);
    function ClearResidentEFB(const Blit: TGXVulkanEFBBlit): Boolean;
    function CacheDeviceTexture(const Data: TGameCubeRAM; Address: Cardinal; Size: Integer; IsPalette: Boolean; Primitive: UInt64; var UploadedBytes: Integer): Integer;
    procedure BeginTextureUpload(UploadedBytes: Integer);
    procedure UpdateDeviceBuffer(Buffer: TVulkanBuffer; Offset: Integer; const Data; Size: Integer);
    function UploadEFB(const Transfer: TGXVulkanEFBTransfer): Integer;
    function DownloadPackedEFB(const Transfer: TGXVulkanEFBTransfer): Boolean;
    function GetDeviceName: string;
    function GetKernel(TextureFormat: TGXVulkanTextureFormat): TVulkanKernel;
  public
    constructor Create(const ShaderStorage: IStorage = nil; const Display: IGameCubeDisplayDevice = nil; PendingMemoryCopy: PGameCubeRAMRange = nil; RAMVersions: PGameCubeRAMVersions = nil; const ShaderTitle: string = '');
    destructor Destroy; override;
    procedure ResolveMemoryCopy; overload;
    procedure ResolveMemoryCopy(Address, Count: Cardinal); overload;
    function CanUseTextureCopy(Address, Count: Cardinal): Boolean;
    procedure DiscardXFB;
    function BuildDisplayFrame(const Layout: TGameCubeScanout; const RAM: TGameCubeRAM): TVulkanBuffer;
    function ConvertDisplay(const Layout: TGameCubeScanout; const Bytes: TBytes; PendingCapture: Boolean): TVulkanBuffer;
    procedure DecodeCMPR(const Source; TilesX, TilesY: Integer; var Pixels: TArray<Cardinal>);
    procedure Decode(const Source; TilesX, TilesY: Integer; TextureFormat: TGXVulkanTextureFormat; var Pixels: TArray<Cardinal>);
    procedure PrepareDynamicMip;
    function DrawPoints(const RAM: TGameCubeRAM; var Draw: TGXVulkanPointDraw; const Bounds: TGXVulkanPointBounds; FragmentCount: Integer; const Coordinates: array of Integer; var Pixels: TArray<Cardinal>; EFBWrite: PGXVulkanEFBWrite = nil; ExtraCoordinateCount: Integer = 0; const TLUT: TBytes = nil; Primitive: UInt64 = 0; GeometryGroups: Integer = 0; GeometryFog: Boolean = False; GeometryVertices: Integer = 0; GeometrySetup: Boolean = False; XFVertexCount: Integer = 0; XFInput: PGXXFInput = nil): Boolean;
    function CopyDisplay(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer; const SourceRows: array of Integer; const RAM: TGameCubeRAM; Destination, Stride: Cardinal): Boolean;
    function CopyTexture(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer; const RAM: TGameCubeRAM; Destination, Stride: Cardinal): Boolean;
    function PokeEFB(X, Y: Integer; Depth: Boolean; Value, PixelFormat, ColorMask, ZMode, BlendMode, DestAlpha, DepthFormat: Cardinal): Boolean;
    function ClearEFB(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer): Boolean;
    procedure DownloadEFB(const Transfer: TGXVulkanEFBTransfer);
    procedure MergeBoundingBox(var Bounds: TGXVulkanBoundingBox);
    procedure DiscardBoundingBox;
    procedure CollectPixelMetrics(var Metrics: TGXPixelMetrics);
    procedure DiscardPixelMetrics;
    property DeviceName: string read GetDeviceName;
  end;
{$ENDIF}

  TGXVulkanTextureCache = class(TGXDevice)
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
    FShaderTitle: string;
    FDisplay: IGameCubeDisplayDevice;
    FPendingMemoryCopy: PGameCubeRAMRange;
    FRAMVersions: PGameCubeRAMVersions;
    FEntries: array[0..63] of TEntry;
    FUseCounter: UInt64;
    FBytes: Integer;
    FFailed, FDrawFailed, FIndirectDrawFailed, FDynamicMipPrepared, FTextureMemoryScoped: Boolean;
    procedure Reserve(Index, ExtraBytes: Integer);
  {$ENDIF}
  public
    constructor Create(const ShaderStorage: IStorage = nil; const ShaderTitle: string = '');
    {$IFDEF GC_VULKAN_TEXTURES}
    procedure ConfigureDisplay(const Display: IGXDisplayDevice; PendingMemoryCopy: PGameCubeRAMRange = nil; RAMVersions: PGameCubeRAMVersions = nil); override;
    procedure ResolveMemoryCopy; overload; override;
    function PendingCopyRanges(var Ranges: array of TGameCubeRAMRange): Integer; override;
    function PendingCopyTouches(Address, Count: Cardinal): Boolean; override;
    procedure ResolveMemoryCopy(Address, Count: Cardinal); overload; override;
    function CanUseTextureCopy(Address, Count: Cardinal): Boolean; override;
    procedure ResetDeviceCopies; override;
    function BuildDisplayFrame(const Layout: TGameCubeScanout; const RAM: TGameCubeRAM): IGXDeviceFrame; override;
    function UploadDisplayFrame(const Frame: TGameCubeXFBFrame): IGXDeviceFrame; override;
    destructor Destroy; override;
    {$ENDIF}
    procedure Synchronize; override;
    procedure SetTextureMemoryScope(Active: Boolean); override;
    procedure InvalidateTextureMemory; override;
    function UsesPackedEFBReadback: Boolean; override;
    function Decode(const RAM: TGameCubeRAM; Address: Cardinal; TilesX, TilesY: Integer; TextureFormat: TGXVulkanTextureFormat = vtCMPR): PCardinal; override;
    procedure PrepareDynamicMip; override;
  private
    function DrawPacket(const RAM: TGameCubeRAM; var Draw: TGXVulkanPointDraw; const Bounds: TGXVulkanPointBounds; FragmentCount: Integer; const Coordinates: array of Integer; var Pixels: TArray<Cardinal>; EFBWrite: PGXVulkanEFBWrite; ExtraCoordinateCount: Integer; const TLUT: TBytes; Primitive: UInt64; GeometryGroups: Integer; GeometryFog: Boolean; GeometryVertices: Integer; GeometrySetup: Boolean; XFVertexCount: Integer; XFInput: PGXXFInput): Boolean;
  public
    function SubmitGeometry(const RAM: TGameCubeRAM; var Draw: TGXPointDraw; const Bounds: TGXPointBounds; const Batch: TGXGeometryBatch; const Packet: array of Integer; var Pixels: TArray<Cardinal>; EFBWrite: PGXEFBWrite; const TLUT: TBytes; Primitive: UInt64): Boolean; override;
    function DrawPoints(const RAM: TGameCubeRAM; var Draw: TGXVulkanPointDraw; const Bounds: TGXVulkanPointBounds; FragmentCount: Integer; const Coordinates: array of Integer; var Pixels: TArray<Cardinal>; EFBWrite: PGXVulkanEFBWrite = nil; ExtraCoordinateCount: Integer = 0; const TLUT: TBytes = nil; Primitive: UInt64 = 0; GeometryGroups: Integer = 0; GeometryFog: Boolean = False; GeometryVertices: Integer = 0; GeometrySetup: Boolean = False; XFVertexCount: Integer = 0): Boolean; override;
    function CopyDisplay(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer; const SourceRows: array of Integer; const RAM: TGameCubeRAM; Destination, Stride: Cardinal): Boolean; override;
    function CopyTexture(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer; const RAM: TGameCubeRAM; Destination, Stride: Cardinal): Boolean; override;
    function PokeEFB(X, Y: Integer; Depth: Boolean; Value, PixelFormat, ColorMask, ZMode, BlendMode, DestAlpha, DepthFormat: Cardinal): Boolean; override;
    function ClearEFB(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer): Boolean; override;
    procedure DownloadEFB(const Transfer: TGXVulkanEFBTransfer); override;
    procedure MergeBoundingBox(var Bounds: TGXVulkanBoundingBox); override;
    procedure DiscardBoundingBox; override;
    function SupportsPixelMetrics: Boolean; override;
    procedure CollectPixelMetrics(var Metrics: TGXPixelMetrics); override;
    procedure DiscardPixelMetrics; override;
    function SupportsDepthPlane: Boolean; override;
    function AcceptsGeometry: Boolean; override;
    function AttachmentDrawCount: UInt64; override;
    function AttachmentBlendCount: UInt64; override;
    function IndexedDrawCount: UInt64; override;
    function SpecializedTevDrawCount: UInt64; override;
    function ResidentEFBTextureHits: UInt64; override;
    function RenderPassCount: UInt64; override;
    function AcceptsRaster: Boolean; override;
    function AcceptsRasterSetup: Boolean; override;
    function AcceptsAttachmentEFB: Boolean; override;
    function AcceptsFullXF: Boolean; override;
  end;

implementation

{$IFDEF GC_VULKAN_TEXTURES}
uses
  System.Math, System.Hash, System.IOUtils, System.RegularExpressions,
  PTS.Component, PTS.Compiler, PTS.Source, PTS.Diagnostics, RM.Vulkan.Loader;

{$R 'GCTextures.Pascal.res' 'GCTextures.Pascal.rc'}

const
  // Binding 1 is the CPU color output in the single path and the per-draw parameters in a batch.
  SingleDispatchVars =
        '[Binding(0, 1), WriteOnly] Pixels: array of Cardinal; [PushConstant] DispatchParams: TPointParams;';
  GroupDispatchVars = '[Binding(0, 1), ReadOnly] Grouped: array of TGroupedPoint;';
  RasterBatchDispatchVars =
    '[Binding(0, 1), ReadOnly] BatchParams: array of TGroupedPoint; [PushConstant] DispatchParams: TPointParams;';
  RasterBatchDispatchSource =
    'function PointDrawIndex: Integer; begin Result := Integer(Cardinal(HardwareTriangle) shr 22); end;' +
    'function ReadPointParams: TPointParams; begin if DispatchParams.Width <> 0 then Result := DispatchParams ' +
    'else Result := BatchParams[PointDrawIndex()].Push; end;' +
    'function PointCoordinateBase: Integer; begin Result := BatchParams[PointDrawIndex()].CoordinateBase; end;' +
    'procedure WritePointColor(Index: Integer; Color: Cardinal); begin end;';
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
  EFBAttachmentStages = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT or VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT or
    VK_PIPELINE_STAGE_LATE_FRAGMENT_TESTS_BIT;
  EFBAttachmentReads = VK_ACCESS_COLOR_ATTACHMENT_READ_BIT or VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT;
  EFBAttachmentWrites = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT or VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT;
  EFBResidentStages = EFBAttachmentStages or VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT;
  EFBResidentReads = EFBAttachmentReads or VK_ACCESS_SHADER_READ_BIT;
  EFBResidentWrites = EFBAttachmentWrites or VK_ACCESS_SHADER_WRITE_BIT;
  EFBPlaneBytes = GXMaxDrawWidth * GXMaxDrawHeight * SizeOf(Cardinal);
  EFBBlitGroupWidth = 16;
  EFBBlitGroupHeight = 8;
  EFBReadbackMode = 3;
  EFBAttachmentPokeColor = 5;
  EFBAttachmentPokeDepth = 6;
  BoundsXWords = ( GXMaxDrawWidth + 63) div 64;
  BoundsYWords = ( GXMaxDrawHeight + 63) div 64;
  BoundsBytes = ( BoundsXWords + BoundsYWords) * SizeOf(Cardinal);
  PixelMetricOffset = 2 * EFBPlaneBytes + BoundsBytes;
  PixelMetricBytes = Ord(TGXPixelMetric.CopyClocks) * SizeOf(UInt64);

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
    var Offset := 0;
    if (Length(Source) >= 3) and (Source[0] = $EF) and (Source[1] = $BB) and (Source[2] = $BF) then
      Offset := 3;
    Result := TEncoding.UTF8.GetString(Source, Offset, Length(Source) - Offset);
  finally
    Stream.Free;
  end;
end;

const
  ShaderResources: array[TGXShaderKind] of string =
    ('GC_CMPR_DECODE', 'GC_INTENSITY_DECODE', 'GC_EFB_TRANSFER', 'GC_POINT_RASTER',
    'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_POINT_RASTER',
    'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_POINT_RASTER',
    'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_POINT_RASTER', 'GC_GEOMETRY_VERT', 'GC_GEOMETRY_SETUP', 'GC_VERTEX_XF', 'GC_GEOMETRY_CLIP', 'GC_GEOMETRY_COMPACT', 'GC_GEOMETRY_BATCH_COMPACT', 'GC_EFB_ATTACHMENT_TRANSFER', 'GC_EFB_ATTACHMENT_TRANSFER', 'GC_VI_CONVERT');
  ShaderSources: array[TGXShaderKind] of string =
    ('GCCMPRDecode.pasm', 'GCIntensityDecode.pasm', 'GCEFBTransfer.pasm', 'GCPointRaster.pasm',
    'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCPointRaster.pasm',
    'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCPointRaster.pasm',
    'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCPointRaster.pasm', 'GCGeometryVert.pasm', 'GCGeometrySetup.pasm', 'GCVertexXF.pasm', 'GCGeometryClip.pasm', 'GCGeometryCompact.pasm', 'GCGeometryBatchCompact.pasm', 'GCEFBAttachmentTransfer.pasm', 'GCEFBAttachmentTransfer.pasm', 'GCVIConvert.pasm');
  ShaderNames: array[TGXShaderKind] of string = ('cmpr', 'intensity', 'efb-transfer', 'raster', 'indirect',
    'mip', 'dynamic-mip', 'grouped', 'grouped-mip', 'geometry', 'geometry-mip', 'geometry-fog', 'geometry-fog-mip', 'geometry-indirect',
    'geometry-indirect-mip', 'geometry-indirect-fog', 'geometry-indirect-fog-mip',
    'geometry-fog-z', 'geometry-fog-z-mip', 'geometry-indirect-fog-z', 'geometry-indirect-fog-z-mip',
    'geometry-z', 'geometry-z-mip', 'geometry-indirect-z', 'geometry-indirect-z-mip', 'geometry-vertex', 'geometry-setup', 'vertex-xf', 'geometry-clip', 'geometry-compact', 'geometry-batch-compact', 'efb-attachment-transfer', 'efb-attachment-image-transfer', 'vi');
  ShaderCacheSchema = 'RetroMul GameCube SPIR-V cache v1';
  OptimizeShaders = True;
  ShaderDigestSize = 32;
  MaxShaderCodeSize = 4 * 1024 * 1024;
  TevDiskSlots = 256;
  MaxDriverCacheSize = 32 * 1024 * 1024;
  SpirvMagic = $07230203;

var
  ShaderCacheLock: TCriticalSection;
  CompiledShaders: array[TGXShaderKind, Boolean, Boolean, Boolean, Boolean, Boolean] of TArray<Cardinal>;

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

procedure DecorateCoherentBuffer(var Bytes: TBytes; Binding: Cardinal);
const
  OpDecorate = 71;
  DecorationCoherent = 23;
  DecorationBinding = 33;
begin
  // PasToSPIRV currently accepts Coherent on storage images only. The ordered
  // read/modify/write of the EFB storage buffer needs the same decoration.
  var Words := ShaderWords(Bytes);
  var Offset := 5; // SPIR-V header
  while Offset < Length(Words) do
  begin
    var Size := Integer(Words[Offset] shr 16);
    if (Size < 1) or (Size > Length(Words) - Offset) then
      Break;
    if (Size = 4) and (Words[Offset] and $FFFF = OpDecorate) and
      (Words[Offset + 2] = DecorationBinding) and (Words[Offset + 3] = Binding) then
    begin
      var Target := Words[Offset + 1];
      Inc(Offset, Size);
      var Tail := Length(Words) - Offset;
      SetLength(Words, Length(Words) + 3);
      if Tail <> 0 then
        Move(Words[Offset], Words[Offset + 3], Tail * SizeOf(Cardinal));
      Words[Offset] := (3 shl 16) or OpDecorate;
      Words[Offset + 1] := Target;
      Words[Offset + 2] := DecorationCoherent;
      SetLength(Bytes, Length(Words) * SizeOf(Cardinal));
      Move(Words[0], Bytes[0], Length(Bytes));
      Exit;
    end;
    Inc(Offset, Size);
  end;
  raise EVulkanError.Create('Missing GameCube raster EFB binding');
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
    // These are disposable, digest-checked artifacts. Publish a complete
    // file atomically without forcing a disk flush per compiled shader.
    var Temporary := TPath.Combine(ExtractFilePath(FileName), TGUID.NewGuid.ToString + '.tmp');
    try
      var Output := Storage.OpenWrite(Temporary);
      try
        Output.WriteBuffer(Data[0], Length(Data));
      finally
        Output.Free;
      end;
      Storage.Replace(Temporary, FileName);
    except
      Storage.Delete(Temporary);
      raise;
    end;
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

function TevShaderProgram(Tev: PGXTevProgram): string;
const
  StageSource = 'var Stage := Draws[PointDrawIndex()].Stages[I];';
begin
  var Body := LoadTextureShader('GC_TEV_STAGE', 'GCTEVStage.pasm');
  if Tev = nil then
    Exit('for var I := 0 to Params.StageCount - 1 do begin' + sLineBreak + StageSource +
      'var ColorOp := Stage.ColorOp; var AlphaOp := Stage.AlphaOp; var Flags := Stage.Flags;' + sLineBreak +
      Body + sLineBreak + 'end;');
  Result := '';
  for var Index := 0 to Integer(Tev.Count) - 1 do
  begin
    // Keep addresses, Konst, sampling parameters and all fragment inputs live.
    var Stage := Tev.Stages[Index];
    Result := Result + 'begin const I = ' + IntToStr(Index) + '; const ColorOp: Cardinal = $' +
      IntToHex(Stage.ColorOp, 8) + '; const AlphaOp: Cardinal = $' + IntToHex(Stage.AlphaOp, 8) +
      '; const Flags: Cardinal = $' + IntToHex(Stage.Flags, 8) + ';' + sLineBreak + StageSource +
      sLineBreak + Body + sLineBreak + 'end;' + sLineBreak;
  end;
end;

function PortableGeometrySource(const Source: string): string;
begin
  Result := StringReplace(Source, '1.0E100d', '1.0E30', [rfReplaceAll]);
  Result := TRegEx.Replace(Result, '\bDouble\b', 'Single');
  Result := TRegEx.Replace(Result, '(\d\.\d+(?:[Ee][+-]?\d+)?)d\b', '$1');
end;

function TGXVulkanTextures.BuildShaderCode(Kind: TGXShaderKind; Raster, Attachments, Programmable, Batched: Boolean; Tev: PGXTevProgram; Direct, Interpolate, CachedXF: Boolean): TArray<Cardinal>;
begin
  var PointShader := Kind in [gsRaster..gsGeometryIndirectZMip];
  var Source := LoadTextureShader(ShaderResources[Kind], ShaderSources[Kind]);
  if (Kind = gsVertexXF) and (Batched or (Direct and Raster)) then
    Source := StringReplace(Source, 'InputWords[RegisterBase + Index]', Format(
        'InputWords[RegisterBase + (if Index >= $1000 then Index - %d else if Index >= $500 then Index - %d ' +
        'else if Index >= $400 then Index - %d else Index)]',
        [$1000 - GXBatchControlBase, $500 - GXBatchPostBase, $400 - GXBatchNormalBase]), []);
  var Includes: TArray<TSourceText>;
  var Portable := not (FCompute.Features.Float64 and FCompute.Features.Int64);
  var TriangleSource := '';
  var TriangleBindings := '';
  var DirectGroups := GXDirectVaryingGroups;
  if CachedXF then
    DirectGroups := GXDirectCachedVaryingGroups;
  if Direct and Raster then
  begin
    var Direction := 'Input';
    if Kind = gsVertexXF then
      Direction := 'Output';
    for var Group := 0 to DirectGroups - 1 do
      TriangleBindings := TriangleBindings + Format('[%s, Location(%d), Flat] TriangleWords%d: Integer4; ',
        [Direction, Group, Group]);
    TriangleBindings := TriangleBindings + Format('[%s, Location(%d), Flat] PacketValid: Integer; ' +
      '[%s, Location(%d), Flat] HardwareTriangle: Integer;',
      [Direction, DirectGroups, Direction, DirectGroups + 1]);
  end;
  var InterpolantBindings := '';
  if Interpolate then
  begin
    var Direction := 'Input';
    if Kind in [gsRasterVertex, gsVertexXF] then
      Direction := 'Output';
    var FirstLocation := 1;
    if Direct then
      FirstLocation := DirectGroups + 2;
    InterpolantBindings := Format('[%s, Location(%d), NoPerspective] NativeColor0: Single4; ' +
      '[%s, Location(%d), NoPerspective] NativeColor1: Single4; ',
      [Direction, FirstLocation, Direction, FirstLocation + 1]);
    for var Coord := 0 to 7 do
      InterpolantBindings := InterpolantBindings + Format('[%s, Location(%d), NoPerspective] NativeSTQ%d: Single3; ',
        [Direction, FirstLocation + 2 + Coord, Coord]);
  end;
  if PointShader then
  begin
    var DepthSource := LoadTextureShader('GC_POINT_DEPTH', 'GCPointDepth.pasm');
    var Geometry := Kind in [Low(TGXGeometryShaderKind)..High(TGXGeometryShaderKind)];
    var Mode := '  ComputeRasterBatch: Boolean = ' + BoolToStr(Batched, True) + ';' +
      '  ComputeResidentEFB: Boolean = ' + BoolToStr(Programmable, True) +
      '; ComputeIndirect: Boolean = ' + BoolToStr(Kind in [gsIndirect, gsGeometryIndirect..gsGeometryIndirectFogMip,
          gsGeometryIndirectFogZ, gsGeometryIndirectFogZMip, gsGeometryIndirectZ, gsGeometryIndirectZMip], True) +
      '; ComputeFixedMip: Boolean = ' + BoolToStr(Kind in [gsMip, gsDynamicMip, gsGroupedMip], True) +
      '; ComputeDynamicMip: Boolean = ' + BoolToStr(Kind in [gsDynamicMip, gsGroupedMip], True) +
      '; ComputeGeometry: Boolean = ' + BoolToStr(Geometry, True) +
      '; ComputeInterpolatedGeometry: Boolean = ' + BoolToStr(Interpolate, True) +
      '; ComputeGeometryFog: Boolean = ' + BoolToStr(Kind in [gsGeometryFog, gsGeometryFogMip,
          gsGeometryIndirectFog, gsGeometryIndirectFogMip, gsGeometryFogZ..gsGeometryIndirectFogZMip], True) +
      '; ComputeGeometryFogZ: Boolean = ' + BoolToStr(Kind in [gsGeometryFogZ..gsGeometryIndirectFogZMip], True) +
      '; ComputeGeometryZ: Boolean = ' + BoolToStr(Kind in [gsGeometryFogZ..gsGeometryIndirectZMip], True) +
      '; ComputeGeometryMip: Boolean = ' + BoolToStr(Kind in [gsGeometryMip, gsGeometryFogMip, gsGeometryIndirectMip,
          gsGeometryIndirectFogMip, gsGeometryFogZMip, gsGeometryIndirectFogZMip, gsGeometryZMip, gsGeometryIndirectZMip], True) + ';';
    if Geometry and not Portable then
      Mode := Mode + 'type TGeometryWeights = record X, Y, Z: Double; end;'
    else
      Mode := Mode + 'type TGeometryWeights = record X, Y, Z: Single; end;';
    var DispatchSource := SingleDispatchSource;
    var DispatchVars := SingleDispatchVars;
    if Kind in [gsGrouped, gsGroupedMip] then
    begin
      DispatchSource := GroupDispatchSource;
      DispatchVars := GroupDispatchVars;
    end;
    if Batched then
    begin
      DispatchVars := RasterBatchDispatchVars;
      DispatchSource := RasterBatchDispatchSource;
      // Direct draws bind the input arena at slot 3. Fog still needs the
      // packet header, even though the triangle itself arrives as flat varyings.
      if Direct then
        DispatchSource := StringReplace(DispatchSource, 'BatchParams[PointDrawIndex()].CoordinateBase',
          Format('Coordinates[%d + PointDrawIndex() * %d]', [GXBatchRegisterWords, GXBatchVertexOffsets]), []);
    end;
    var GeometrySource :=
      'function GeometryUV(Stage: TPointStage; X, Y, Triangle: Integer): Integer2; begin Result := Integer2(0, 0); end;' +
      'function GeometryTextureWeights(X, Y, Triangle: Integer): TGeometryWeights; begin Result := Default(TGeometryWeights); end;' +
      'function GeometryProjectUV(Triangle, Coordinate: Integer; Weights: TGeometryWeights): Single2; ' +
      'begin Result := Single2(0, 0); end;' +
      'function GeometryUVWeighted(Stage: TPointStage; Triangle: Integer; Weights: TGeometryWeights): Integer2; ' +
      'begin Result := Integer2(0, 0); end;' +
      'function GeometryScaleUV(Stage: TPointStage; UV: Single2): Integer2; begin Result := Integer2(0, 0); end;' +
      'function GeometryFilter(Stage: TPointStage; X, Y, Triangle: Integer): Cardinal; begin Result := 0; end;' +
      'function GeometryLODEntry(Stage: TPointStage; Footprint: Single): Cardinal; begin Result := 0; end;' +
      'function GeometryDepthSample(X, Y, Triangle: Integer; Center, Extrapolate: Boolean): Cardinal; begin Result := 0; end;' +
      'function GeometryFogWeight(Depth: Cardinal; SampleX: Integer): Cardinal; begin Result := 0; end;' +
      'function GeometryColor(X, Y, Triangle, Channel: Integer): Cardinal; begin Result := 0; end;' +
      'function GeometryDepth(X, Y, Triangle: Integer): Cardinal; begin Result := 0; end;' +
      'function GeometryCovers(X, Y, Triangle: Integer): Boolean; begin Result := False; end;';
    if Geometry then
    begin
      TriangleSource := 'function TriangleWord(Index: Integer): Integer; begin Result := Coordinates[Index]; end;';
      if Direct then
      begin
        TriangleSource := 'function TriangleWord(Index: Integer): Integer; begin ';
        if CachedXF then
          TriangleSource := TriangleSource +
            'if Index >= 44 then begin var At := Index - 44; var Coord := At div 9; var Lane := At mod 9; ' +
            'var Vertex := if Lane < 3 then TriangleWords11.X else if Lane < 6 then TriangleWords11.Y else TriangleWords11.Z; ' +
            'var TexCoord := TriangleWords11.W shr (Coord * 3) and 7; ' +
            'Exit(Integer(Framebuffer[Vertex + 4 + TexCoord * 3 + Lane mod 3])); end; ';
        TriangleSource := TriangleSource + 'var Words := Integer4(0); case Index div 4 of ';
        for var Group := 0 to DirectGroups - 1 do
          TriangleSource := TriangleSource + Format('%d: Words := TriangleWords%d; ', [Group, Group]);
        TriangleSource := TriangleSource + 'end; case Index and 3 of 0: Result := Words.X; 1: Result := Words.Y; ' +
          '2: Result := Words.Z; else Result := Words.W; end; end;';
      end;
      var Quantization := 'function GeometryRoundColor(Value: Double; Candidate: Single): Cardinal; ' +
        'begin Result := Cardinal(Clamp(RoundEven(Value), 0.0, 255.0)); end;' +
        'function GeometryNativeColor(Channel: Integer): Single4; begin Result := Single4(0); end;' +
        'function GeometryNativeSTQ(Coordinate: Integer): Single3; begin Result := Single3(0); end;' +
        'function GeometryRoundUV(Numerator, Q: Double; Estimate: Single; Scale: Integer): Integer; ' +
        'begin Result := GeometryQuantize(Single(Numerator / Q), Scale); end;';
      if Interpolate then
        Quantization := LoadTextureShader('GC_GEOMETRY_INTERPOLATED', 'GCGeometryInterpolated.pasm');
      GeometrySource := Quantization + TriangleSource + LoadTextureShader('GC_POINT_GEOMETRY', 'GCPointGeometry.pasm');
      GeometrySource :=
        'function GeometryQuantize(Value: Single; Scale: Integer): Integer; ' +
        'begin var Scaled := Double(Value) * Double(Scale); if not (Abs(Scaled) < 10000000.0) then Exit(0); ' +
        'Result := Integer(Floor(Scaled * 128.0)); end;' +
        'function GeometryScaleUV(Stage: TPointStage; UV: Single2): Integer2; ' +
        'begin Result := Integer2(GeometryQuantize(UV.X, Stage.StepS), GeometryQuantize(UV.Y, Stage.StepT)); end;' +
        GeometrySource;
    end;
    var Entry := LoadTextureShader('GC_POINT_MAIN', 'GCPointMain.pasm');
    if Raster then
    begin
      DispatchVars := DispatchVars + '[Input, Builtin(FragCoord)] FragmentPosition: Single4;';
      if Geometry then
        DispatchVars := DispatchVars + '[Input, Location(0), Flat] HardwareTriangle: Integer;';
      DispatchVars := DispatchVars + InterpolantBindings;
      if Direct then
        DispatchVars := StringReplace(DispatchVars, '[Input, Location(0), Flat] HardwareTriangle: Integer;',
          TriangleBindings, []);
      if Attachments then
      begin
        Entry := LoadTextureShader('GC_EFB_FRAGMENT', 'GCEFBFragment.pasm');
        if Direct then
          Entry := StringReplace(Entry, 'var Triangle := HardwareTriangle;', 'if PacketValid = 0 then Discard; var Triangle := 0;', []);
        DispatchVars := DispatchVars + '[Output, Location(0)] AttachmentColor: Cardinal4;' +
          '[Output, Builtin(FragDepth)] AttachmentDepth: Single;';
      end
      else if Geometry then
        Entry := LoadTextureShader('GC_GEOMETRY_FRAG', 'GCGeometryFrag.pasm')
      else
        Entry := '[Fragment, Vulkan11, EarlyFragmentTests] procedure Main; begin ' +
          'var Params := ReadPointParams(); DrawSpan(Integer(FragmentPosition.X) - Params.Left, ' +
          'Integer(FragmentPosition.Y) - Params.Top); end;';
    end;
    var EFBSource :=
      'function ReadEFBColor(X, Y, Address: Integer): Cardinal; begin Result := Framebuffer[Address]; end;' +
      'procedure WriteEFBColor(X, Y, Address: Integer; Value: Cardinal; DepthWritten: Boolean); ' +
      'begin Framebuffer[Address] := Value; end;' +
      'function ReadEFBDepth(Address: Integer): Cardinal; begin Result := Framebuffer[Address]; end;' +
      'procedure WriteEFBDepth(Address: Integer; Value: Cardinal); begin Framebuffer[Address] := Value; end;' +
      'procedure MarkEFBDepth(X, Y: Integer); begin end;';
    if Programmable then
    begin
      EFBSource := LoadTextureShader('GC_EFB_RESIDENT', 'GCEFBResident.pasm');
      DispatchVars := DispatchVars + '[Binding(0, 5)] ResidentDepth: array of Cardinal;' +
        '[Binding(0, 6), Coherent] ResidentColor: Image2D_R32UInt;';
    end;
    Includes := [TSourceText.Create('GCTEVProgram.pasm', TevShaderProgram(Tev)),
        TSourceText.Create('GCPointMain.pasm', Entry),
        TSourceText.Create('GCPointEFB.pasm', EFBSource),
        TSourceText.Create('GCPointDepth.pasm', DepthSource),
        TSourceText.Create('GCPointGeometry.pasm', GeometrySource),
        TSourceText.Create('GCPointDispatch.pasm', DispatchSource),
        TSourceText.Create('GCPointDispatchVars.pasm', DispatchVars),
        TSourceText.Create('GCPointMode.pasm', Mode),
        TSourceText.Create('GCPointIndirect.pasm', LoadTextureShader('GC_POINT_INDIRECT', 'GCPointIndirect.pasm'))];
    if Geometry then
      if Portable then
        Includes := Includes + [TSourceText.Create('GCGeometryDepth.pasm',
          LoadTextureShader('GC_GEOMETRY_DEPTH_32', 'GCGeometryDepth32.pasm'))]
      else
        Includes := Includes + [TSourceText.Create('GCGeometryDepth.pasm',
          LoadTextureShader('GC_GEOMETRY_DEPTH', 'GCGeometryDepth.pasm'))];
  end
  else if Kind in [gsRasterSetup, gsRasterClip] then
    Includes := [TSourceText.Create('GCGeometryPlanes.pasm', LoadTextureShader('GC_GEOMETRY_PLANES', 'GCGeometryPlanes.pasm')),
        TSourceText.Create('GCGeometryPacket.pasm', LoadTextureShader('GC_GEOMETRY_PACKET', 'GCGeometryPacket.pasm')),
        TSourceText.Create('GCGeometryTriangle.pasm', LoadTextureShader('GC_GEOMETRY_TRIANGLE', 'GCGeometryTriangle.pasm')),
        TSourceText.Create('GCGeometryReadVertex.pasm', LoadTextureShader('GC_GEOMETRY_READ_VERTEX', 'GCGeometryReadVertex.pasm'))]
  else if Interpolate and (Kind = gsRasterVertex) then
  begin
    Source := 'type TInterpolatedTexCoords = array[0..7] of Single3; ' +
      'TInterpolants = record Color0, Color1: Single4; STQ: TInterpolatedTexCoords; end;' + sLineBreak +
      Format('const PointPushWords = %d;', [SizeOf(TPointPush) div SizeOf(Cardinal)]) + sLineBreak + Source;
    Source := StringReplace(Source, '[Vertex, Vulkan11]', InterpolantBindings + sLineBreak +
      LoadTextureShader('GC_GEOMETRY_INTERPOLATED_VERT', 'GCGeometryInterpolatedVert.pasm') + sLineBreak +
      '[Vertex, Vulkan11]', []);
    var EmptyInterpolants := 'NativeColor0 := Single4(0); NativeColor1 := Single4(0); ';
    var ExportInterpolants := 'var Varyings := ReadInterpolants(RecordStart, Index mod 3); ' +
      'NativeColor0 := Varyings.Color0; NativeColor1 := Varyings.Color1; ';
    for var Coordinate := 0 to 7 do
    begin
      EmptyInterpolants := EmptyInterpolants + Format('NativeSTQ%d := Single3(0); ', [Coordinate]);
      ExportInterpolants := ExportInterpolants + Format('NativeSTQ%d := Varyings.STQ[%d]; ', [Coordinate, Coordinate]);
    end;
    Source := StringReplace(Source, '    Triangle := 0;', '    Triangle := 0; ' + EmptyInterpolants, []);
    Source := StringReplace(Source, '  Triangle := RecordStart;', '  Triangle := RecordStart; ' + ExportInterpolants, []);
  end
  else if Direct and Raster and (Kind = gsVertexXF) then
  begin
    Source := Copy(Source, 1, Pos('// Compute output.', Source) - 1);
    Source := StringReplace(Source, 'TNativeTriangleWords = array[0..55]',
      Format('TNativeTriangleWords = array[0..%d]', [DirectGroups * 4 - 1]), []);
    Source := StringReplace(Source, '[Binding(0, 0), ReadOnly]', '[Binding(0, 3), ReadOnly]', []);
    Source := StringReplace(Source, '[Binding(0, 1), WriteOnly] ClipWordsOut: array of Integer;',
      '[Input, Builtin(VertexIndex)] NativeIndex: Integer; [Output, Builtin(Position)] NativePosition: Single4;' +
      TriangleBindings + InterpolantBindings, []);
    Source := Source + LoadTextureShader('GC_GEOMETRY_DIRECT_VERT', 'GCGeometryDirectVert.pasm');
    Source := StringReplace(Source, '$1100 + Slot * 3',
      Format('%d + Slot * %d', [GXBatchRegisterWords, GXBatchVertexOffsets]), []);
    var ExportWords := '';
    for var Group := 0 to DirectGroups - 1 do
      ExportWords := ExportWords + Format('TriangleWords%d := Integer4(OutputWords[%d], OutputWords[%d], OutputWords[%d], OutputWords[%d]); ',
        [Group, Group * 4, Group * 4 + 1, Group * 4 + 2, Group * 4 + 3]);
    var DirectTexCoords := 'StoreTriangleTexCoords(0, A, B, Vertex);';
    var DirectInput := 'function ReadDirectVertex(Index, VertexDataBase, VertexBase: Integer): TClipVertex; ' +
      'begin Result := TransformVertex(Index, VertexDataBase, VertexBase); end;';
    if CachedXF then
    begin
      // Read the shared XF records in both stages of the cached attachment pipeline.
      Source := StringReplace(Source, '[Input, Builtin(VertexIndex)] NativeIndex: Integer;',
        '[Binding(0, 4), ReadOnly] ClipInput: array of Integer; [Input, Builtin(VertexIndex)] NativeIndex: Integer;', []);
      DirectInput := LoadTextureShader('GC_GEOMETRY_READ_VERTEX', 'GCGeometryReadVertex.pasm') + sLineBreak +
        'function ReadDirectVertex(Index, VertexDataBase, VertexBase: Integer): TClipVertex; ' +
        'begin Result := ReadClipVertexHeader(Index, VertexDataBase); end;';
      DirectTexCoords :=
        'OutputWords[44] := VertexDataBase + Siblings.X * ClipWords; ' +
        'OutputWords[45] := VertexDataBase + Siblings.Y * ClipWords; ' +
        'OutputWords[46] := VertexDataBase + VertexIndex * ClipWords; ' +
        'var Mask := InputWords[HeaderBase + 32]; var Component := 0; var Mapping := 0; ' +
        'for var Coord := 0 to 7 do if Mask and (1 shl Coord) <> 0 then ' +
        'begin Mapping := Mapping or (Coord shl Component); Component := Component + 3; end; ' +
        'OutputWords[47] := Mapping;';
    end;
    var ExportInterpolants := '';
    if Interpolate then
    begin
      ExportInterpolants :=
        'NativeColor0 := DirectRasterColor(Vertex.Color0); NativeColor1 := DirectRasterColor(Vertex.Color1); ' +
        'var NativeCoords := Default(TGeneratedCoords); var NativeIndexAt := 0; ' +
        'var NativeMask := InputWords[HeaderBase + 32]; var NativeBase := VertexDataBase + VertexIndex * ClipWords + 4; ' +
        'for var NativeCoord := 0 to 7 do if NativeMask and (1 shl NativeCoord) <> 0 then begin ' +
        'var NativeOffset := NativeBase + NativeCoord * 3; NativeCoords[NativeIndexAt] := Single3(ClipFloat(NativeOffset), ClipFloat(NativeOffset + 1), ' +
        'ClipFloat(NativeOffset + 2)) * Screen.W; NativeIndexAt := NativeIndexAt + 1; end; ';
      for var Coord := 0 to 7 do
        ExportInterpolants := ExportInterpolants + Format('NativeSTQ%d := NativeCoords[%d]; ', [Coord, Coord]);
      DirectInput := DirectInput +
        'function DirectRasterColor(Color: Cardinal): Single4; begin Result := Single4(Single(Color and 255), ' +
        'Single(Color shr 8 and 255), Single(Color shr 16 and 255), Single(Color shr 24)); end;';
    end;
    Includes := [TSourceText.Create('GCGeometryPacket.pasm', LoadTextureShader('GC_GEOMETRY_PACKET', 'GCGeometryPacket.pasm')),
        TSourceText.Create('GCGeometryTriangle.pasm', LoadTextureShader('GC_GEOMETRY_TRIANGLE', 'GCGeometryTriangle.pasm')),
        TSourceText.Create('GCGeometryDirectInput.pasm', DirectInput),
        TSourceText.Create('GCGeometryDirectTexCoords.pasm', DirectTexCoords),
        TSourceText.Create('GCGeometryDirectInterpolants.pasm', ExportInterpolants + sLineBreak),
        TSourceText.Create('GCGeometryDirectVaryings.pasm', ExportWords)];
  end;
  if Batched and (Kind in [gsVertexXF, gsRasterClip]) then
  begin
    var Binding := '3';
    var Groups := 'ClipGroupsEnd';
    var Count := 'OutputBase.WordOffset';
    var Call := '';
    var GroupSize := '32';
    var Push := '';
    if Kind = gsRasterClip then
    begin
      Push := '[Binding(0, 4)] DenseIndices: array of Integer; ';
      Source := StringReplace(Source, '// Dense index stores.',
        'DenseIndices[Dest] := Corner; DenseIndices[Dest + 1] := Corner + Ord(Corner <> 0); ' +
        'DenseIndices[Dest + 2] := Corner + 2 * Ord(Corner <> 0);', []);
      Source := StringReplace(Source, '// Direct index stores.',
        'DenseIndices[Dest] := A; DenseIndices[Dest + 1] := B; DenseIndices[Dest + 2] := C;', []);
      Call := 'var DenseBase := Packet.DenseIndexBase; var DirectBase := Packet.DirectIndexBase; ' +
        'if Packet.ClipFlagWord >= 0 then if DenseIndices[Packet.ClipFlagWord] <> 0 then ' +
        'begin DenseBase := -1; DirectBase := -1; end; ' +
        'ClipPrimitive(Index, Packet.HeaderBase, Packet.ClipBase, Packet.CoordinateBase, DenseBase, DirectBase, First);';
    end;
    if Kind = gsVertexXF then
    begin
      Binding := '2';
      Groups := 'XFGroupsEnd';
      Count := 'Batch.PacketCount';
      GroupSize := '64';
      Call := 'StoreVertex(Index, Packet.HeaderBase, Packet.RegisterBase, Packet.VertexBase, Packet.ClipBase, Packet.ClipFlagWord);';
      Push := '[Binding(0, 3)] IndexWords: array of Cardinal; [PushConstant] Batch: record PacketCount: Integer; end; ';
      Source := StringReplace(Source, '// Batch clip proof.',
        'if ClipFlagWord >= 0 then ' +
        'if not ContainsClipVertex(Vertex.Position) then AtomicOr(IndexWords[ClipFlagWord], Cardinal(1));', []);
      Source := StringReplace(Source, '// Batch clip planes.', '{$I GCGeometryPlanes.pasm}', []);
      Includes := [TSourceText.Create('GCGeometryPlanes.pasm', LoadTextureShader('GC_GEOMETRY_PLANES', 'GCGeometryPlanes.pasm'))];
    end;
    Source := StringReplace(Source, '// Batch dispatch bindings.',
      '[Binding(0, ' + Binding + '), ReadOnly] Packets: array of TPacket; ' + Push, []);
    // Find the packet that owns this workgroup. Each packet starts on a workgroup boundary.
    var Entry := 'var GroupIndex := Integer(WorkgroupID.X); ' +
      'var First := 0; var Last := ' + Count + ' - 1; ' +
      'while First < Last do begin ' +
      'var Mid := (First + Last) div 2; ' +
      'if GroupIndex < Packets[Mid].' + Groups + ' then Last := Mid else First := Mid + 1; end; ' +
      'var StartGroup := 0; if First > 0 then StartGroup := Packets[First - 1].' + Groups + '; ' +
      'var Packet := Packets[First]; ' +
      'var Index := (GroupIndex - StartGroup) * ' + GroupSize + ' + Integer(LocalInvocationID.X); ' + Call;
    var Start := Pos('// Batch dispatch entry.', Source);
    var Finish := Pos('end;', Source, Start);
    Delete(Source, Start, Finish - Start);
    Insert(Entry + sLineBreak, Source, Start);
  end;
  if (Kind = gsEFBTransfer) and Attachments then
  begin
    Source := StringReplace(Source, '  [PushConstant]',
      '  [Binding(0, 3), ReadOnly] ResidentDepth: array of Cardinal;' + sLineBreak +
      '  [Binding(0, 4), ReadOnly] ResidentColor: Image2D_R32UInt;' +
      sLineBreak + '  [PushConstant]', []);
    Source := StringReplace(Source, '    LinearRows: Integer;',
      '    LinearRows: Integer;' + sLineBreak +
      '    ResidentLeft, ResidentTop, ResidentRight, ResidentBottom, ResidentHasDepth: Integer;', []);
    Source := StringReplace(Source, '  Result := Framebuffer[Y * EFBWidth + X];',
      '  if (X >= Params.ResidentLeft) and (X < Params.ResidentRight) and ' +
      '(Y >= Params.ResidentTop) and (Y < Params.ResidentBottom) then ' +
      '    Exit(ImageLoad(ResidentColor, Integer2(X, Y)).X and $FFFFFF);' + sLineBreak +
      '  Result := Framebuffer[Y * EFBWidth + X];', []);
    Source := StringReplace(Source, '  Result := Framebuffer[Address];',
      '  Result := ReadResidentWord(Address);', []);
    var ReadbackWord := 'Framebuffer[Source + Row * EFBWidth + Column]';
    Source := StringReplace(Source, ReadbackWord,
      'ReadResidentWord(Source + Row * EFBWidth + Column)', []);
    Source := StringReplace(Source, 'function ReadEFBCopyColor(X, Y: Integer): Cardinal;',
      'function ReadResidentWord(Address: Integer): Cardinal;' + sLineBreak +
      'begin' + sLineBreak +
      '  const PlaneWords = EFBWidth * EFBHeight;' + sLineBreak +
      '  var Depth := Address >= PlaneWords;' + sLineBreak +
      '  var Pixel := Address mod PlaneWords;' + sLineBreak +
      '  var X := Pixel mod EFBWidth;' + sLineBreak +
      '  var Y := Pixel div EFBWidth;' + sLineBreak +
      '  if (X >= Params.ResidentLeft) and (X < Params.ResidentRight) and ' +
      '(Y >= Params.ResidentTop) and (Y < Params.ResidentBottom) then' + sLineBreak +
      '  begin' + sLineBreak +
      '    var Color := ImageLoad(ResidentColor, Integer2(X, Y)).X;' + sLineBreak +
      '    if not Depth then' + sLineBreak +
      '    begin' + sLineBreak +
      '      if Params.ResidentHasDepth <> 0 then' + sLineBreak +
      '        Color := (Color and $FFFFFF) or (Framebuffer[Address] and $FF000000);' + sLineBreak +
      '      Exit(Color);' + sLineBreak +
      '    end;' + sLineBreak +
      '    if (Params.ResidentHasDepth <> 0) and (Color shr 24 <> 0) then' + sLineBreak +
      '      Exit(ResidentDepth[Pixel] - $3E800000);' + sLineBreak +
      '  end;' + sLineBreak +
      '  Result := Framebuffer[Address];' + sLineBreak +
      'end;' + sLineBreak +
      'function ReadEFBCopyColor(X, Y: Integer): Cardinal;', []);
  end
  else if Kind = gsAttachmentTransfer then
    Includes := [TSourceText.Create('GCEFBAttachmentColor.pasm',
      '[Binding(0, 2)] ColorWithWriteMask: array of Cardinal;' +
      'function ReadAttachmentColor(Pixel: Integer2; Address: Integer): Cardinal; ' +
      'begin Result := ColorWithWriteMask[Address]; end;' +
      'procedure WriteAttachmentColor(Pixel: Integer2; Address: Integer; Value: Cardinal); ' +
      'begin ColorWithWriteMask[Address] := Value; end;')]
  else if Kind = gsAttachmentImageTransfer then
    Includes := [TSourceText.Create('GCEFBAttachmentColor.pasm',
      '[Binding(0, 2)] ColorWithWriteMask: Image2D_R32UInt;' +
      'function ReadAttachmentColor(Pixel: Integer2; Address: Integer): Cardinal; ' +
      'begin Result := ImageLoad(ColorWithWriteMask, Pixel).X; end;' +
      'procedure WriteAttachmentColor(Pixel: Integer2; Address: Integer; Value: Cardinal); ' +
      'begin ImageStore(ColorWithWriteMask, Pixel, Cardinal4(Value, 0, 0, 0)); end;')];
  if PointShader or (Kind in [gsAttachmentTransfer, gsAttachmentImageTransfer]) then
    Includes := Includes + [TSourceText.Create('GCEFBPixelOps.pasm', LoadTextureShader('GC_EFB_PIXEL_OPS', 'GCEFBPixelOps.pasm'))];
  Includes := Includes + [TSourceText.Create('GCWideArithmetic.pasm',
    LoadTextureShader('GC_WIDE_ARITHMETIC', 'GCWideArithmetic.pasm'))];
  if (Kind in [gsRasterSetup, gsRasterClip]) or (Direct and Raster and (Kind = gsVertexXF)) then
  begin
    var AreaType := 'Int64';
    if Portable then
      AreaType := 'Cardinal2';
    Source := 'type TGeometryArea = ' + AreaType + ';' + sLineBreak + Source;
  end;
  if Portable then
  begin
    Source := PortableGeometrySource(Source);
    for var Index := 0 to High(Includes) do
      if Includes[Index].FileName = 'GCGeometryPacket.pasm' then
        Includes[Index].Text := LoadTextureShader('GC_GEOMETRY_PACKET_32', 'GCGeometryPacket32.pasm')
      else
        Includes[Index].Text := PortableGeometrySource(Includes[Index].Text);
  end;
  var Key: TBytes;
  var CacheFile: string;
  if FShaderStorage <> nil then
  begin
    Key := ShaderCacheKey(Source, ShaderSources[Kind], Includes);
    if Length(Key) <> 0 then
    begin
      var Name := ShaderNames[Kind];
      if Portable then
        Name := Name + '-portable';
      if Attachments then
        Name := Name + '-attachment';
      if Programmable then
        Name := Name + '-resident-blend';
      if Batched then
        Name := Name + '-shared-indices';
      if Direct then
        Name := Name + '-direct-xf';
      if CachedXF then
        Name := Name + '-cached-xf';
      if Interpolate then
        Name := Name + '-verified-interpolation';
      if Tev <> nil then
        Name := 'tev-' + IntToHex(PCardinal(@Key[0])^ and (TevDiskSlots - 1), 2);
      CacheFile := ShaderCacheLocation(FShaderStorage, Name +
        Format('-%d-%d-%d.spv', [SizeOf(Pointer) * 8, Ord(PointShader), Ord(Raster)]));
    end;
  end;
  var Bytes: TBytes;
  if ReadCachePayload(FShaderStorage, CacheFile, Key, MaxShaderCodeSize, Bytes) and IsShaderCode(Bytes) then
    Result := ShaderWords(Bytes)
  else
  begin
    Bytes := CompileShader(Source, ShaderSources[Kind], Includes);
    if Programmable then
      DecorateCoherentBuffer(Bytes, 5)
    else if Raster and not Attachments then
      DecorateCoherentBuffer(Bytes, 4);
    Result := ShaderWords(Bytes);
    WriteCachePayload(FShaderStorage, CacheFile, Key, Bytes, MaxShaderCodeSize);
  end;
end;

function TGXVulkanTextures.ShaderCode(Kind: TGXShaderKind; Raster, Attachments, Programmable, Batched: Boolean): TArray<Cardinal>;
begin
  var Portable := not (FCompute.Features.Float64 and FCompute.Features.Int64);
  var Code: ^TArray<Cardinal> := @CompiledShaders[Kind, Raster, Attachments, Programmable, Batched, Portable];
  ShaderCacheLock.Acquire;
  try
    if Length(Code^) <> 0 then
      Exit(Code^);
  finally
    ShaderCacheLock.Release;
  end;
  // Do not block VI or texture decoding while a draw variant is compiling.
  var Compiled := BuildShaderCode(Kind, Raster, Attachments, Programmable, Batched, nil);
  ShaderCacheLock.Acquire;
  try
    if Length(Code^) = 0 then
      Code^ := Compiled;
    Result := Code^;
  finally
    ShaderCacheLock.Release;
  end;
end;

constructor TGXPipelineCompiler.Create(Owner: TGXVulkanTextures);
begin
  FOwner := Owner;
  FReady := TEvent.Create(nil, False, False, '');
  FWake := TSemaphore.Create(nil, 0, Length(FQueue) + Length(FHelpers) + 1, '');
  inherited Create(False);
  {$IFDEF MSWINDOWS}
  Priority := tpLower;
  {$ENDIF}
  {$IFDEF GC_PARALLEL_GX}
  for var Index := 0 to Min(Length(FHelpers), TThread.ProcessorCount div 2 - 1) - 1 do
  try
    var Helper := TThread.CreateAnonymousThread(
      procedure
      begin
        Self.Execute;
      end);
    Helper.FreeOnTerminate := False;
    FHelpers[Index] := Helper;
    {$IFDEF MSWINDOWS}
    Helper.Priority := tpLower;
    {$ENDIF}
    Helper.Start;
  except
    on E: EThread do
      Break;
  end;
  {$ENDIF}
end;

destructor TGXPipelineCompiler.Destroy;
begin
  Terminate;
  if FWake <> nil then
    for var Index := 0 to Length(FHelpers) do
      FWake.Release;
  for var Worker in FHelpers do
    Worker.Free;
  inherited;
  FReady.Free;
  FWake.Free;
  if (FProfileFile <> '') and ((FPrevious = nil) or
    not CompareMem(@FPrevious[0], @FRequested[0], Length(FRequested))) then
    for var Value in FRequested do
      if Value <> 0 then
      begin
        try
          WriteCachePayload(FOwner.FShaderStorage, FProfileFile, FProfileKey, FRequested, Length(FRequested));
        except
          on E: EOutOfMemory do
            ;
        end;
        Break;
      end;
  for var Index := 0 to FCount - 1 do
  begin
    var Job := FQueue[Index];
    Job.Kernel.Free;
    if Job.Pipeline <> 0 then
      FOwner.FCompute.API.vkDestroyPipeline(FOwner.FCompute.Device, Job.Pipeline, nil);
  end;
end;

function TGXPipelineCompiler.ProfileIndex(Kind: TGXShaderKind; Slot: Integer): Integer;
begin
  Result := (Ord(Kind) - Ord(gsEFBTransfer)) * (LastSlot + 4) + Slot + 3;
end;

{$IFDEF GC_PARALLEL_GX}
procedure TGXPipelineCompiler.LoadProfile(const Title: string);
begin
  if (Title = '') or (FOwner.FShaderStorage = nil) then
    Exit;
  var Digest := THashSHA2.Create;
  Digest.Update('RetroMul GameCube pipeline usage v1');
  Digest.Update(Title);
  FProfileKey := Digest.HashAsBytes;
  FProfileFile := ShaderCacheLocation(FOwner.FShaderStorage, 'pipelines-' + Digest.HashAsString + '.bin');
  SetLength(FRequested, Length(FQueue));
  if not ReadCachePayload(FOwner.FShaderStorage, FProfileFile, FProfileKey, Length(FRequested), FPrevious) or
    (Length(FPrevious) <> Length(FRequested)) then
    FPrevious := nil;
end;

procedure TGXPipelineCompiler.Prime(Kind: TGXShaderKind; Slot: Integer; Vertex: VkShaderModule);
begin
  // A profile may only narrow the built-in list. Never use disk data as
  // an index, pipeline description, shader or Vulkan handle.
  if (FCount < MaxStartupJobs) and ((FPrevious = nil) or (FPrevious[ProfileIndex(Kind, Slot)] <> 0)) then
    Enqueue(Kind, Slot, Vertex);
end;

procedure TGXPipelineCompiler.PrimeDirect(Kind: TGXGeometryShaderKind; Rule: Integer);
const
  VaryingWords = GXDirectVaryingGroups * 4 + 2;
begin
  var Slot := (1 + Ord(rpDirect)) * DepthRules + Rule;
  if not FOwner.FDirectRequested or FOwner.FDirectFailed or (FCount >= MaxStartupJobs) or
    ((FPrevious <> nil) and (FPrevious[ProfileIndex(Kind, Slot)] = 0)) or
    (FOwner.FCompute.Properties.limits.maxVertexOutputComponents < VaryingWords + 4) or
    (FOwner.FCompute.Properties.limits.maxFragmentInputComponents < VaryingWords) then
    Exit;
  try
    if FOwner.FDirectVertex[False, False] = 0 then
      FOwner.FDirectVertex[False, False] := FOwner.FCompute.CreateShaderModule(
          FOwner.BuildShaderCode(gsVertexXF, True, True, False, False, nil, True));
    Enqueue(Kind, Slot, FOwner.FDirectVertex[False, False], rpDirect);
  except
    on E: EVulkanError do
      FOwner.FDirectFailed := True;
  end;
end;

procedure TGXPipelineCompiler.FinishStartup;
begin
  // Interactive scanout can fall back while shaders compile. Offline
  // rendering must select the same path independent of thread scheduling.
  if FOwner.FDisplay <> nil then
    Exit;
  while TInterlocked.CompareExchange(FCompleted, 0, 0) < FCount do
    if FReady.WaitFor(INFINITE) <> wrSignaled then
      raise EVulkanError.Create('GameCube pipeline warmup wait failed');
end;
{$ENDIF}

function TGXPipelineCompiler.KernelPending(Kind: TGXShaderKind): Boolean;
begin
  var Job := Enqueue(Kind, -2);
  Result := TInterlocked.CompareExchange(Job.Done, 0, 0) = 0;
end;

procedure TGXPipelineCompiler.QueueVertexSetup;
begin
  Enqueue(gsVertexXF, -2);
  Enqueue(gsRasterClip, -2);
  Enqueue(gsRasterCompact, -2);
  if FOwner.FAttachmentRequested then
  begin
    Enqueue(gsRasterBatchCompact, -2);
    {$IFNDEF GC_DISABLE_GX_BATCH_PREP}
    Enqueue(gsVertexXF, -3);
    Enqueue(gsRasterClip, -3);
    {$ENDIF}
  end;
end;

function TGXPipelineCompiler.RequestKernel(Kind: TGXShaderKind; Alternate: Boolean): PGXPipelineJob;
begin
  // Compute slots -2 and -3 are single/batched for vertex setup and
  // ordinary/resident for drawing.
  Result := Request(Kind, -2 - Ord(Alternate));
end;

function TGXPipelineCompiler.TakeRaster(Kind: TGXShaderKind; DepthRule: Integer; Batched: Boolean; Vertex: VkShaderModule; Path: TGXRasterPath): VkPipeline;
begin
  // Slot -1 has no attachments. Each block after the single-draw rules
  // represents the attachment rules for one batched vertex path.
  var Slot := DepthRule;
  if Batched and (DepthRule < 0) then
    Slot := BufferBatchSlot
  else if Batched then
    Inc(Slot, (1 + Ord(Path)) * DepthRules);
  var Job := Request(Kind, Slot, Vertex, Path);
  if Job = nil then
    Exit(0);
  Result := Job.Pipeline;
  Job.Pipeline := 0;
end;

function TGXPipelineCompiler.Enqueue(Kind: TGXShaderKind; Slot: Integer; Vertex: VkShaderModule; Path: TGXRasterPath): PGXPipelineJob;
begin
  Result := @FJobs[Kind, Slot];
  if not Result.Submitted then
  begin
    Result.Kind := Kind;
    Result.resident := (Slot = -3) and (Kind < gsRasterVertex);
    Result.Graphics := Slot >= -1;
    Result.Batched := (Slot >= DepthRules) or ((Slot = -3) and (Kind >= gsRasterVertex));
    if Slot = BufferBatchSlot then
      Result.DepthRule := EFBAttachmentUnavailable
    else
      Result.DepthRule := Slot mod DepthRules;
    Result.Path := Path;
    Result.Vertex := Vertex;
    Result.Submitted := True;
    // Only the GX decoder publishes jobs. One semaphore credit transfers
    // ownership of exactly one immutable queue entry to a compiler.
    FQueue[FCount] := Result;
    Inc(FCount);
    FWake.Release;
  end;
end;

function TGXPipelineCompiler.Request(Kind: TGXShaderKind; Slot: Integer; Vertex: VkShaderModule; Path: TGXRasterPath): PGXPipelineJob;
begin
  if FRequested <> nil then
    FRequested[ProfileIndex(Kind, Slot)] := 1;
  Result := Enqueue(Kind, Slot, Vertex, Path);
  // Direct presentation has a software fallback. Offline scanout must keep
  // its deterministic raster path regardless of compiler scheduling.
  while TInterlocked.CompareExchange(Result.Done, 0, 0) = 0 do
  begin
    if FOwner.FDisplay <> nil then
      Exit(nil);
    if FReady.WaitFor(INFINITE) <> wrSignaled then
      raise EVulkanError.Create('GameCube pipeline completion wait failed');
  end;
  if (Result.Kernel = nil) and (Result.Pipeline = 0) then
    raise EVulkanError.Create('GameCube pipeline creation failed');
end;

procedure TGXPipelineCompiler.Execute;
begin
  while not Terminated do
  begin
    if (FWake.WaitFor(INFINITE) <> wrSignaled) or Terminated then
      Exit;
    var Job := FQueue[TInterlocked.Increment(FNext) - 1];
    try
      if Job.Graphics then
      begin
        var Programmable := Job.DepthRule = EFBAttachmentProgrammable;
        var Code: TArray<Cardinal>;
        if Job.Path = rpBase then
          Code := FOwner.ShaderCode(Job.Kind, True, (Job.DepthRule >= 0) and not Programmable,
            Programmable, Job.Batched)
        else
          Code := FOwner.BuildShaderCode(Job.Kind, True, True, False, True, nil,
            Job.Path in [rpDirect, rpCached, rpCachedInterpolated], Job.Path in [rpInterpolated, rpCachedInterpolated],
            Job.Path in [rpCached, rpCachedInterpolated]);
        if not Terminated then
          Job.Pipeline := FOwner.CreateRasterPipeline(Job.DepthRule, Code, 0, Job.Vertex);
      end
      else if Job.Kind = gsEFBTransfer then
        Job.Kernel := FOwner.CreateBlitKernel(Job.resident)
      else if Job.Kind >= gsRasterVertex then
      begin
        if Job.Kind = gsAttachmentImageTransfer then
          FOwner.ShaderCode(gsRasterVertex);
        Job.Kernel := FOwner.CreateSetupKernel(Job.Kind, Job.Batched);
      end
      else
        Job.Kernel := FOwner.CreateDrawKernel(Job.Kind, Job.resident);
    except
      // An empty completed job goes through the normal per-variant failure path.
      on E: Exception do
        ;
    end;
    TInterlocked.Exchange(Job.Done, 1);
    TInterlocked.Increment(FCompleted);
    FReady.SetEvent;
  end;
end;

constructor TGXTevCompiler.Create(Owner: TGXVulkanTextures);
begin
  FOwner := Owner;
  FWake := TEvent.Create(nil, False, False, '');
  inherited Create(False);
  {$IFDEF MSWINDOWS}
  Priority := tpLower;
  {$ENDIF}
end;

destructor TGXTevCompiler.Destroy;
begin
  Terminate;
  if FWake <> nil then
    FWake.SetEvent;
  inherited;
  FWake.Free;
end;

function TGXTevCompiler.HasRoom(Reserve: Integer): Boolean;
begin
  Result := FSubmitted - TInterlocked.CompareExchange(FCompleted, 0, 0) < GXTevQueueLimit - Reserve;
end;

procedure TGXTevCompiler.Submit(Count: Integer);
begin
  TInterlocked.Exchange(FSubmitted, Count);
  FWake.SetEvent;
end;

procedure TGXTevCompiler.Execute;
begin
  // Keep the worker's driver cache separate from synchronous pipeline creation.
  var FileName := '';
  var Storage := FOwner.FShaderStorage;
  var Initial: TBytes;
  if FOwner.FPipelineCacheFile <> '' then
  begin
    FileName := TPath.Combine(ExtractFilePath(FOwner.FPipelineCacheFile),
      'tev-' + ExtractFileName(FOwner.FPipelineCacheFile));
    if not ReadCachePayload(Storage, FileName, FOwner.FPipelineCacheKey, MaxDriverCacheSize, Initial) then
      Initial := nil;
  end;
  var Cache := FOwner.FCompute.CreatePipelineCache(Initial);
  try
    var Next := 0;
    while not Terminated do
    begin
      if Next = TInterlocked.CompareExchange(FSubmitted, 0, 0) then
      begin
        FWake.WaitFor(INFINITE);
        Continue;
      end;
      var Job := FOwner.FTevVariants[Next].Key;
      try
        var Code := FOwner.BuildShaderCode(Job.Kind, True,
          (Job.DepthRule >= 0) and (Job.DepthRule <> EFBAttachmentProgrammable),
          Job.DepthRule = EFBAttachmentProgrammable, Job.Batched, @Job.ProgramState,
          Job.Path in [rpDirect, rpCached, rpCachedInterpolated], Job.Path in [rpInterpolated, rpCachedInterpolated],
          Job.Path in [rpCached, rpCachedInterpolated]);
        if not Terminated then
        begin
          var Pipeline := FOwner.CreateRasterPipeline(Job.DepthRule, Code, Cache, FOwner.FTevVariants[Next].Vertex);
          TInterlocked.Exchange(FOwner.FTevVariants[Next].Pipeline, Int64(Pipeline));
        end;
      except
        // A variant failure leaves the matching universal pipeline available.
        on E: Exception do
          ;
      end;
      Inc(Next);
      TInterlocked.Exchange(FCompleted, Next);
    end;
  finally
    if Cache <> 0 then
    try
      try
        if FileName <> '' then
        begin
          var Data := FOwner.FCompute.PipelineCacheData(Cache);
          if Length(Data) > 32 then
            WriteCachePayload(Storage, FileName, FOwner.FPipelineCacheKey, Data, MaxDriverCacheSize);
        end;
      except
        on E: EOutOfMemory do
          ;
      end;
    finally
      FOwner.FCompute.API.vkDestroyPipelineCache(FOwner.FCompute.Device, Cache, nil);
    end;
  end;
end;

function TGXVulkanTextures.FindTevObservation(const Key: TGXTevKey): Integer;
begin
  var Hash := Key.ProgramState.Count xor (Cardinal(Ord(Key.Kind)) shl 8) xor
    (Cardinal(Key.DepthRule + 1) shl 16) xor (Cardinal(Ord(Key.Batched)) shl 24) xor (Cardinal(Ord(Key.Path)) shl 26);
  for var StageIndex := 0 to Integer(Key.ProgramState.Count) - 1 do
  begin
    var Stage := Key.ProgramState.Stages[StageIndex];
    Hash := Cardinal((UInt64(Hash xor Stage.ColorOp) * $01000193) and $FFFFFFFF);
    Hash := Cardinal((UInt64(Hash xor Stage.AlphaOp) * $01000193) and $FFFFFFFF);
    Hash := Cardinal((UInt64(Hash xor Stage.Flags) * $01000193) and $FFFFFFFF);
  end;
  const BucketSize = 4;
  var First := Integer((Hash xor (Hash shr 16)) and (GXTevObservationSlots div BucketSize - 1)) * BucketSize;
  var Index := -1;
  var Cold := -1;
  for var Slot := First to First + BucketSize - 1 do
  begin
    if (FTevObservations[Slot].Hits <> 0) and (FTevObservations[Slot].Hash = Hash) and
      CompareMem(@Key, @FTevObservations[Slot].Key, SizeOf(Key)) then
    begin
      Index := Slot;
      Break;
    end;
    if (FTevObservations[Slot].Hits = 0) or (FTevObservations[Slot].VariantIndex < 0) then
      if (Cold < 0) or (FTevObservations[Slot].Hits < FTevObservations[Cold].Hits) then
        Cold := Slot;
  end;
  if Index >= 0 then
    Exit(Index);
  if (Cold < 0) or (FTevVariantCount = GXTevVariantLimit) then
    Exit(-1);
  FTevObservations[Cold].Key := Key;
  FTevObservations[Cold].Hash := Hash;
  FTevObservations[Cold].Hits := 0;
  FTevObservations[Cold].VariantIndex := -1;
  Result := Cold;
end;

function TGXVulkanTextures.QueueTev(Index, Reserve: Integer; Vertex: VkShaderModule): Boolean;
begin
  Result := False;
  if (FTevVariantCount = GXTevVariantLimit) or (FTevObservations[Index].VariantIndex >= 0) then
    Exit;
  if FTevCompiler = nil then
  try
    FTevCompiler := TGXTevCompiler.Create(Self);
  except
    on E: EThread do
    begin
      FTevEnabled := False;
      Exit;
    end;
  end;
  if not FTevCompiler.HasRoom(Reserve) then
    Exit;
  FTevVariants[FTevVariantCount].Key := FTevObservations[Index].Key;
  FTevVariants[FTevVariantCount].Vertex := Vertex;
  FTevObservations[Index].Hits := GXTevHotUses;
  FTevObservations[Index].VariantIndex := FTevVariantCount;
  Inc(FTevVariantCount);
  FTevCompiler.Submit(FTevVariantCount);
  Result := True;
end;

function CanSpecializeTev(const Key: TGXTevKey): Boolean; inline;
begin
  // Both single and batched specializations can take tens of seconds in the
  // driver, even delaying shutdown. Keep the universal indirect mip sampler.
  Result := not (Key.Kind in [gsGeometryIndirectMip, gsGeometryIndirectFogMip,
      gsGeometryIndirectFogZMip, gsGeometryIndirectZMip]);
end;

function TGXVulkanTextures.SpecializeTev(const Key: TGXTevKey; Universal: VkPipeline; Vertex: VkShaderModule): VkPipeline;
begin
  Result := Universal;
  if not FTevEnabled or (Key.ProgramState.Count = 0) or not CanSpecializeTev(Key) then
    Exit;
  var Index := FindTevObservation(Key);
  if Index < 0 then
    Exit;
  var VariantIndex := FTevObservations[Index].VariantIndex;
  if VariantIndex >= 0 then
  begin
    var Pipeline := VkPipeline(TInterlocked.CompareExchange(FTevVariants[VariantIndex].Pipeline, 0, 0));
    if Pipeline <> 0 then
    begin
      Inc(FSpecializedTevDraws);
      if FTevVariants[VariantIndex].BindCount < High(Cardinal) then
        Inc(FTevVariants[VariantIndex].BindCount);
      Exit(Pipeline);
    end;
    Exit;
  end;
  if FTevObservations[Index].Hits = 0 then
    for var Known in FTevKnownKeys do
      if CompareMem(@Known, @Key, SizeOf(Key)) then
      begin
        FTevObservations[Index].Hits := GXTevHotUses;
        Break;
      end;
  if FTevObservations[Index].Hits < GXTevHotUses then
    Inc(FTevObservations[Index].Hits);
  if FTevObservations[Index].Hits >= GXTevHotUses then
    QueueTev(Index, 0, Vertex);
end;

function ValidTevKey(const Key: TGXTevKey): Boolean;
begin
  Result := (Ord(Key.Kind) >= Ord(Low(TGXGeometryShaderKind))) and
    (Ord(Key.Kind) <= Ord(High(TGXGeometryShaderKind))) and
    (Key.DepthRule >= -1) and (Key.DepthRule <= EFBAttachmentProgrammable) and
    (PByte(@Key.Batched)^ <= 1) and (Ord(Key.Path) <= Ord(High(TGXRasterPath))) and
    (not Key.Batched or (Key.DepthRule >= 0) or (Key.Path = rpBase)) and
    (Key.ProgramState.Count > 0) and (Key.ProgramState.Count <= GXPointTevStages) and CanSpecializeTev(Key);
end;

procedure TGXVulkanTextures.LoadTevProfile(const Title: string);
begin
  if not FTevEnabled or (FShaderStorage = nil) or (Title = '') then
    Exit;
  var Digest := THashSHA2.Create;
  Digest.Update('RetroMul GameCube TEV profile v2');
  Digest.Update(Title);
  FTevProfileKey := Digest.HashAsBytes;
  FTevProfileFile := ShaderCacheLocation(FShaderStorage, 'tev-profile-' + Digest.HashAsString + '.bin');
  var Data: TBytes;
  if not ReadCachePayload(FShaderStorage, FTevProfileFile, FTevProfileKey,
    GXTevProfileLimit * SizeOf(TGXTevKey), Data) or (Length(Data) mod SizeOf(TGXTevKey) <> 0) then
    Exit;
  var Key: TGXTevKey;
  for var Index := 0 to Length(Data) div SizeOf(Key) - 1 do
  begin
    Move(Data[Index * SizeOf(Key)], Key, SizeOf(Key));
    if ValidTevKey(Key) then
      FTevKnownKeys := FTevKnownKeys + [Key];
  end;
end;

procedure TGXVulkanTextures.SaveTevProfile;
var
  Keys: array[0..GXTevProfileLimit - 1] of TGXTevKey;
  Used: array[0..GXTevVariantLimit - 1] of Boolean;
begin
  if (FTevProfileFile = '') or (FSpecializedTevDraws = 0) then
    Exit;
  try
    FillChar(Used, SizeOf(Used), 0);
    var Count := 0;
    while Count < Length(Keys) do
    begin
      var Best := -1;
      for var Index := 0 to FTevVariantCount - 1 do
        if not Used[Index] and (FTevVariants[Index].BindCount <> 0) and
          ((Best < 0) or (FTevVariants[Index].BindCount > FTevVariants[Best].BindCount)) then
          Best := Index;
      if Best < 0 then
        Break;
      Used[Best] := True;
      Keys[Count] := FTevVariants[Best].Key;
      Inc(Count);
    end;
    for var Key in FTevKnownKeys do
    begin
      if Count = Length(Keys) then
        Break;
      var Index := 0;
      while (Index < Count) and not CompareMem(@Keys[Index], @Key, SizeOf(Key)) do
        Inc(Index);
      if Index = Count then
      begin
        Keys[Count] := Key;
        Inc(Count);
      end;
    end;
    var Data: TBytes;
    SetLength(Data, Count * SizeOf(TGXTevKey));
    Move(Keys[0], Data[0], Length(Data));
    WriteCachePayload(FShaderStorage, FTevProfileFile, FTevProfileKey, Data, SizeOf(Keys));
  except
    on E: EOutOfMemory do
      ;
  end;
end;

procedure TGXVulkanTextures.PrewarmTev(DepthRule: Integer; Batched: Boolean; Path: TGXRasterPath; Vertex: VkShaderModule);
begin
  if not FTevEnabled then
    Exit;
  for var Key in FTevKnownKeys do
    if (Key.Path = Path) and (Key.DepthRule = DepthRule) and (Key.Batched = Batched) then
    begin
      var Index := FindTevObservation(Key);
      if (Index >= 0) and (FTevObservations[Index].VariantIndex < 0) and not QueueTev(Index, 1, Vertex) then
        Break;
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

constructor TGXVulkanTextures.Create(const ShaderStorage: IStorage; const Display: IGameCubeDisplayDevice; PendingMemoryCopy: PGameCubeRAMRange; RAMVersions: PGameCubeRAMVersions; const ShaderTitle: string);
begin
  inherited Create;
  FShaderStorage := ShaderStorage;
  FAttachmentRequested := GetEnvironmentVariable('RETROMUL_GC_EFB_ATTACHMENTS') <> '0';
  {$IF ((Defined(MSWINDOWS) or Defined(LINUX)) and Defined(CPUX64)) or
    (Defined(ANDROID) and Defined(CPUARM64))}
  FProgrammableBatchRequested := GetEnvironmentVariable('RETROMUL_GC_PROGRAMMABLE_BATCH') = '1';
  FDirectRequested := GetEnvironmentVariable('RETROMUL_GC_DIRECT_XF') <> '0';
  FDirectLargeRequested := FDirectRequested and (GetEnvironmentVariable('RETROMUL_GC_DIRECT_LARGE') = '1');
  FNativeInterpolation := GetEnvironmentVariable('RETROMUL_GC_NATIVE_INTERPOLATION') = '1';
  FTevEnabled := GetEnvironmentVariable('RETROMUL_GC_TEV_SPECIALIZATION') <> '0';
  {$ENDIF}
  FDisplay := Display;
  FPendingMemoryCopy := PendingMemoryCopy;
  FRAMVersions := RAMVersions;
  if FDisplay <> nil then
    FCompute := FDisplay.Compute
  else
  try
    FCompute := TVulkanCompute.Create('', False, True);
  except
    on E: EVulkanError do
      FCompute := TVulkanCompute.Create;
  end;
  FAttachmentRequested := FAttachmentRequested and FCompute.Graphics;
  if FCompute.Properties.deviceType = VK_PHYSICAL_DEVICE_TYPE_CPU then
    raise EVulkanError.Create('A hardware Vulkan device is required for GameCube texture decoding');
  LoadPipelineCache;
  LoadTevProfile(ShaderTitle);
  FInput := FCompute.CreateBuffer(HostTextureBudget, vbkUpload);
  var MaxOutputSize := MaxTexelsPerSide * MaxTexelsPerSide * SizeOf(Cardinal);
  FOutput := FCompute.CreateBuffer(MaxOutputSize, vbkDevice);
  FReadback := FCompute.CreateBuffer(MaxOutputSize, vbkReadback);
  {$IF Defined(GC_PARALLEL_GX) and not Defined(GC_SYNC_VULKAN_RECORDING)}
  try
    FCommandWorker := TVulkanCommandWorker.Create;
  except
    on E: EThread do
      FCommandWorker := nil;
  end;
  {$ENDIF}
  for var Index := 0 to High(FDrawCommands) do
    FDrawCommands[Index] := TVulkanCommands.Create(FCompute, 0, False, FCommandWorker);
  FCommands := FDrawCommands[0];
  if FDisplay <> nil then
  try
    FPipelineCompiler := TGXPipelineCompiler.Create(Self);
  except
    on E: EThread do
      FPipelineCompiler := nil;
  end;
end;

destructor TGXVulkanTextures.Destroy;
begin
  FPipelineCompiler.Free;
  FTevCompiler.Free;
  SaveTevProfile;
  for var Commands in FDrawCommands do
    Commands.Free;
  FCommandWorker.Free;
  FDisplayCommands.Free;
  FDisplayKernel.Free;
  for var Pixels in FDisplayPixels do
    Pixels.Free;
  FDisplayUpload.Free;
  for var Readback in FXFBSyncReadbacks do
    Readback.Free;
  for var Readback in FMemoryReadbacks do
    Readback.Free;
  FXFB.Free;
  FDirectIndexBuffer.Free;
  FBatchClipKernel.Free;
  FBatchXFKernel.Free;
  FBatchClipVertices.Free;
  FBatchInput.Free;
  FBatchCompactKernel.Free;
  FHardwarePlanBuffer.Free;
  FHardwareIndices.Free;
  FHardwareParams.Free;
  FHardwareDrawData.Free;
  FHardwareCoordinates.Free;
  if FCompute <> nil then
    for var Pool in FHardwarePool do
      if Pool <> 0 then
        FCompute.API.vkDestroyDescriptorPool(FCompute.Device, Pool, nil);
  FAttachmentTransferKernel.Free;
  FAttachmentDepth.Free;
  FAttachmentColor.Free;
  if FCompute <> nil then
  begin
    var API := FCompute.API;
    var Device := FCompute.Device;
    for var Index := 0 to FTevVariantCount - 1 do
      if FTevVariants[Index].Pipeline <> 0 then
        API.vkDestroyPipeline(Device, VkPipeline(FTevVariants[Index].Pipeline), nil);
    for var Kind := Low(TGXGeometryShaderKind) to High(TGXGeometryShaderKind) do
      for var Rule := 0 to EFBAttachmentProgrammable do
        if FAttachmentPipelines[Kind, Rule] <> 0 then
          API.vkDestroyPipeline(Device, FAttachmentPipelines[Kind, Rule], nil);
    for var Kind := Low(TGXGeometryShaderKind) to High(TGXGeometryShaderKind) do
      for var Rule := EFBAttachmentUnavailable to EFBAttachmentProgrammable do
        if FAttachmentBatchPipelines[Kind, Rule] <> 0 then
          API.vkDestroyPipeline(Device, FAttachmentBatchPipelines[Kind, Rule], nil);
    for var HasDepth := False to True do
    begin
      if FAttachmentFramebuffer[HasDepth] <> 0 then
        API.vkDestroyFramebuffer(Device, FAttachmentFramebuffer[HasDepth], nil);
      if FAttachmentPass[HasDepth] <> 0 then
        API.vkDestroyRenderPass(Device, FAttachmentPass[HasDepth], nil);
    end;
    if FAttachmentStorageView <> 0 then
      API.vkDestroyImageView(Device, FAttachmentStorageView, nil);
    for var Target in FAttachments do
    begin
      if Target.View <> 0 then
        API.vkDestroyImageView(Device, Target.View, nil);
      if Target.Image <> 0 then
        API.vkDestroyImage(Device, Target.Image, nil);
      if Target.Memory <> 0 then
        API.vkFreeMemory(Device, Target.Memory, nil);
    end;
  end;
  if (FCompute <> nil) and (FRasterPass <> 0) then
  begin
    var API := FCompute.API;
    var Device := FCompute.Device;
    for var Pipeline in FRasterPipelines do
      if Pipeline <> 0 then
        API.vkDestroyPipeline(Device, Pipeline, nil);
    for var Kind := Low(TGXGeometryShaderKind) to High(TGXGeometryShaderKind) do
      for var Rule := 0 to EFBAttachmentNoDepth do
        for var Cached := False to True do
          for var Interpolate := False to True do
            if FDirectPipelines[Kind, Rule, Cached, Interpolate] <> 0 then
              API.vkDestroyPipeline(Device, FDirectPipelines[Kind, Rule, Cached, Interpolate], nil);
    for var Kind := gsGeometry to gsGeometryIndirectFogMip do
      for var Rule := 0 to EFBAttachmentNoDepth do
        if FNativePipelines[Kind, Rule] <> 0 then
          API.vkDestroyPipeline(Device, FNativePipelines[Kind, Rule], nil);
    if FNativeVertex <> 0 then
      API.vkDestroyShaderModule(Device, FNativeVertex, nil);
    for var Cached := False to True do
      for var Interpolate := False to True do
        if FDirectVertex[Cached, Interpolate] <> 0 then
          API.vkDestroyShaderModule(Device, FDirectVertex[Cached, Interpolate], nil);
    if FRasterVertex <> 0 then
      API.vkDestroyShaderModule(Device, FRasterVertex, nil);
    if FSpanVertex <> 0 then
      API.vkDestroyShaderModule(Device, FSpanVertex, nil);
    for var Pipeline in FSpanPipelines do
      if Pipeline <> 0 then
        API.vkDestroyPipeline(Device, Pipeline, nil);
    for var Programmable := False to True do
    begin
      if FRasterPool[Programmable] <> 0 then
        API.vkDestroyDescriptorPool(Device, FRasterPool[Programmable], nil);
      if FRasterLayout[Programmable] <> 0 then
        API.vkDestroyPipelineLayout(Device, FRasterLayout[Programmable], nil);
      if FRasterSetLayout[Programmable] <> 0 then
        API.vkDestroyDescriptorSetLayout(Device, FRasterSetLayout[Programmable], nil);
    end;
    if FRasterFramebuffer <> 0 then
      API.vkDestroyFramebuffer(Device, FRasterFramebuffer, nil);
    API.vkDestroyRenderPass(Device, FRasterPass, nil);
  end;
  for var UsesMip := False to True do
    for var resident := False to True do
      FGroupKernels[UsesMip, resident].Free;
  FGroupParamsBuffer.Free;
  FGroupDrawBuffer.Free;
  FGroupCoordBuffer.Free;
  FDrawKernel.Free;
  FIndirectKernel.Free;
  FMipKernel.Free;
  FDynamicMipKernel.Free;
  for var Kernel in FResidentDrawKernels do
    Kernel.Free;
  for var Kind := Low(TGXGeometryShaderKind) to High(TGXGeometryShaderKind) do
    FGeometryKernels[Kind].Free;
  FCompactKernel.Free;
  FClipKernel.Free;
  FXFKernel.Free;
  FClipVertices.Free;
  FRasterSetup.Free;
  FRasterSetupInput.Free;
  FResidentBlitKernel.Free;
  FBlitKernel.Free;
  FTextureReadback.Free;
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
  if FDisplay = nil then
    FCompute.Free;
  inherited;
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
  FCommands.Start(False);
  FCommands.Dispatch(Kernel, (Push.WorkItems + LocalSize - 1) div LocalSize, 1, 1, Push, SizeOf(Push));
  FCommands.Barrier(DeviceShaderStages, VK_ACCESS_SHADER_WRITE_BIT,
    VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_READ_BIT);
  FCommands.Copy(FOutput, FReadback, 0, 0, OutputBytes);
  FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
    VK_PIPELINE_STAGE_HOST_BIT, VK_ACCESS_HOST_READ_BIT);
  FCommands.Run;
  SetLength(Pixels, PixelCount);
  FReadback.Read(0, Pixels[0], OutputBytes);
end;

procedure TGXVulkanTextures.BindPointDeviceSet;
begin
  FDrawKernel.Bind(1, 0, FDeviceInput);
  FDrawKernel.Bind(1, 1, FOutput);
  FDrawKernel.Bind(1, 2, FDeviceDraw);
  FDrawKernel.Bind(1, 3, FDeviceCoordinates);
  FDrawKernel.Bind(1, 4, FEFB);
end;

procedure TGXVulkanTextures.BindDeviceKernel(Kernel: TVulkanKernel);
begin
  Kernel.Bind(0, FDeviceInput);
  Kernel.Bind(1, FOutput);
  Kernel.Bind(2, FDeviceDraw);
  Kernel.Bind(3, FDeviceCoordinates);
  Kernel.Bind(4, FEFB);
end;

function TGXVulkanTextures.CreateDrawKernel(Kind: TGXShaderKind; resident: Boolean): TVulkanKernel;
begin
  var PushSize := SizeOf(TPointPush);
  if Kind in [gsGrouped, gsGroupedMip] then
    PushSize := 0;
  var Sets := 1;
  if (Kind = gsRaster) and not resident then
    Sets := 2;
  Result := TVulkanKernel.Create(FCompute, ShaderCode(Kind, False, False, resident),
    5 + Ord(resident), PushSize, [], Sets, EntryPoint, Ord(resident));
end;

function TGXVulkanTextures.TakeDrawKernel(Kind: TGXShaderKind; resident: Boolean): TVulkanKernel;
begin
  // Consume prebuilt kernels once. Offline misses can still compile directly.
  if (FPipelineCompiler = nil) or ((FDisplay = nil) and not resident and
    (FPipelineCompiler.FRequested = nil) and not FPipelineCompiler.FJobs[Kind, -2].Submitted) then
    Exit(CreateDrawKernel(Kind, resident));
  var Job := FPipelineCompiler.RequestKernel(Kind, resident);
  if Job = nil then
    Exit(nil);
  Result := Job.Kernel;
  Job.Kernel := nil;
end;

function TGXVulkanTextures.PrepareDeviceKernel(var Kernel: TVulkanKernel; Kind: TGXShaderKind; resident: Boolean): Boolean;
begin
  if Kernel <> nil then
    Exit(True);
  var Candidate := TakeDrawKernel(Kind, resident);
  if Candidate = nil then
    Exit(False);
  Result := True;
  try
    if FEFB <> nil then
      BindDeviceKernel(Candidate);
    if resident then
    begin
      Candidate.Bind(5, FAttachmentDepth);
      Candidate.BindImage(0, 0, FAttachmentStorageView);
    end;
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

function TGXVulkanTextures.PrepareSmallDraws(UsesMip, resident: Boolean): Boolean;
begin
  if FGroupKernels[UsesMip, resident] <> nil then
    Exit(True);
  if FGroupFailed[UsesMip, resident] then
    Exit(False);
  var Allocating := FGroupParamsBuffer = nil;
  try
    if Allocating then
    begin
      FGroupParamsBuffer := FCompute.CreateBuffer(SizeOf(FGroupParams), vbkDevice);
      FGroupDrawBuffer := FCompute.CreateBuffer(GXSmallDrawLimit * SizeOf(TGXVulkanPointDraw), vbkDevice);
      FGroupCoordBuffer := FCompute.CreateBuffer(GXSmallCoordinateLimit * SizeOf(Integer), vbkDevice);
    end;
    var Kind := gsGrouped;
    if UsesMip then
      Kind := gsGroupedMip;
    var Kernel := TakeDrawKernel(Kind, resident);
    if Kernel = nil then
      Exit(False);
    try
      Kernel.Bind(0, FDeviceInput);
      Kernel.Bind(1, FGroupParamsBuffer);
      Kernel.Bind(2, FGroupDrawBuffer);
      Kernel.Bind(3, FGroupCoordBuffer);
      Kernel.Bind(4, FEFB);
      if resident then
      begin
        Kernel.Bind(5, FAttachmentDepth);
        Kernel.BindImage(0, 0, FAttachmentStorageView);
      end;
    except
      Kernel.Free;
      raise;
    end;
    FGroupKernels[UsesMip, resident] := Kernel;
    Result := True;
  except
    on E: EVulkanError do
    begin
      if Allocating then
      begin
        FreeAndNil(FGroupParamsBuffer);
        FreeAndNil(FGroupDrawBuffer);
        FreeAndNil(FGroupCoordBuffer);
      end;
      FGroupFailed[UsesMip, resident] := True;
      Result := False;
    end;
  end;
end;

procedure TGXVulkanTextures.QueueSmallDraw(const Draw: TGXVulkanPointDraw; const Push: TPointPush; DrawBytes, AxisBytes: Integer; const Coordinates: array of Integer; CoordinateCount: Integer; SingleKernel: TVulkanKernel; UsesMip, resident: Boolean);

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
  if ((FGroupCount <> 0) and (FGroupResident <> resident)) or
    (FGroupCount = GXSmallDrawLimit) or (FGroupCoordinateCount + CoordinateCount > GXSmallCoordinateLimit) then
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
  FGroupResident := resident;
  FGroupUsesDepth := FGroupUsesDepth or (Push.EFB.DepthMode and 1 <> 0);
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

procedure TGXVulkanTextures.BeginResidentDispatch(UsesDepth: Boolean);
begin
  if FAttachmentDepthInImage and UsesDepth then
    MoveResidentDepth(False);
  FCommands.Barrier(EFBResidentStages or VK_PIPELINE_STAGE_TRANSFER_BIT or VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
    EFBResidentWrites or VK_ACCESS_TRANSFER_WRITE_BIT, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
    VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT);
end;

procedure TGXVulkanTextures.EndResidentDispatch;
begin
  FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT,
    EFBResidentStages or VK_PIPELINE_STAGE_TRANSFER_BIT or VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
    EFBResidentReads or EFBResidentWrites or VK_ACCESS_TRANSFER_READ_BIT);
  FAttachmentShadowValid := False;
end;

procedure TGXVulkanTextures.RecordSmallDraws;

  procedure BeforeUpload;
  begin
    FCommands.Barrier(DeviceShaderStages, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT,
      VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT);
  end;

  procedure BeforeDispatch;
  begin
    FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT or DeviceShaderStages,
      VK_ACCESS_TRANSFER_WRITE_BIT or VK_ACCESS_SHADER_WRITE_BIT,
      VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT);
  end;

begin
  if FGroupCount = 0 then
    Exit;
  if FGroupResident then
    BeginResidentDispatch(FGroupUsesDepth);
  if (FGroupCount > 1) and PrepareSmallDraws(FGroupUsesMip, FGroupResident) then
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
    FCommands.Dispatch(FGroupKernels[FGroupUsesMip, FGroupResident], (MaxWidth + 15) div 16, (MaxHeight + 7) div 8, FGroupCount);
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
  if FGroupResident then
  begin
    if FGroupUsesDepth then
      for var Index := 0 to FGroupCount - 1 do
      begin
        var Push := FGroupParams[Index].Push;
        if Push.EFB.DepthMode and 17 = 17 then
          TrackResidentDepth(Push.Bounds.Left, Push.Bounds.Top, Push.Bounds.Width, Push.Bounds.Height);
      end;
    EndResidentDispatch;
  end;
  FGroupCount := 0;
  FGroupCoordinateCount := 0;
  FGroupUsesMip := False;
  FGroupResident := False;
  FGroupUsesDepth := False;
end;

procedure TGXVulkanTextures.PrepareRasterResources(Programmable: Boolean);
begin
  if FRasterSet[Programmable] <> 0 then
    Exit;
  var API := FCompute.API;
  var Device := FCompute.Device;
  if FRasterPass = 0 then
  begin
    var Subpass := Default(VkSubpassDescription);
    Subpass.pipelineBindPoint := VK_PIPELINE_BIND_POINT_GRAPHICS;
    var Pass := Default(VkRenderPassCreateInfo);
    Pass.sType := VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO;
    Pass.subpassCount := 1;
    Pass.pSubpasses := @Subpass;
    CheckVulkan(API.vkCreateRenderPass(Device, @Pass, nil, @FRasterPass), 'GameCube raster render pass');
    var Frame := Default(VkFramebufferCreateInfo);
    Frame.sType := VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO;
    Frame.renderPass := FRasterPass;
    Frame.width := GXMaxDrawWidth;
    Frame.height := GXMaxDrawHeight;
    Frame.layers := 1;
    CheckVulkan(API.vkCreateFramebuffer(Device, @Frame, nil, @FRasterFramebuffer), 'GameCube raster framebuffer');
  end;
  var Bindings: array[0..6] of VkDescriptorSetLayoutBinding;
  var BindingCount := 5 + Ord(Programmable) * 2;
  for var Index := 0 to BindingCount - 1 do
  begin
    Bindings[Index] := Default(VkDescriptorSetLayoutBinding);
    Bindings[Index].Binding := Index;
    Bindings[Index].descriptorType := VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
    Bindings[Index].descriptorCount := 1;
    Bindings[Index].stageFlags := VK_SHADER_STAGE_FRAGMENT_BIT;
  end;
  Bindings[6].descriptorType := VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
  Bindings[3].stageFlags := VK_SHADER_STAGE_VERTEX_BIT or VK_SHADER_STAGE_FRAGMENT_BIT;
  if FDirectLargeRequested and not Programmable then
    Bindings[4].stageFlags := Bindings[3].stageFlags;
  if FNativeInterpolation then
    Bindings[1].stageFlags := Bindings[3].stageFlags;
  var Sets := Default(VkDescriptorSetLayoutCreateInfo);
  Sets.sType := VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO;
  Sets.bindingCount := BindingCount;
  Sets.pBindings := @Bindings[0];
  CheckVulkan(API.vkCreateDescriptorSetLayout(Device, @Sets, nil, @FRasterSetLayout[Programmable]), 'GameCube raster descriptor layout');
  var Range := Default(VkPushConstantRange);
  Range.stageFlags := VK_SHADER_STAGE_FRAGMENT_BIT;
  Range.size := SizeOf(TPointPush);
  var Layout := Default(VkPipelineLayoutCreateInfo);
  Layout.sType := VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
  Layout.setLayoutCount := 1;
  Layout.pSetLayouts := @FRasterSetLayout[Programmable];
  Layout.pushConstantRangeCount := 1;
  Layout.pPushConstantRanges := @Range;
  CheckVulkan(API.vkCreatePipelineLayout(Device, @Layout, nil, @FRasterLayout[Programmable]), 'GameCube raster pipeline layout');
  var PoolSize: array[0..1] of VkDescriptorPoolSize;
  PoolSize[0].&type := VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
  var HasCachedDirectSet := FDirectLargeRequested and not Programmable;
  PoolSize[0].descriptorCount := 6 + 4 * Ord(not Programmable) + 5 * Ord(HasCachedDirectSet);
  PoolSize[1].&type := VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
  PoolSize[1].descriptorCount := 1;
  var Pool := Default(VkDescriptorPoolCreateInfo);
  Pool.sType := VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO;
  Pool.maxSets := 1 + Ord(not Programmable) + Ord(HasCachedDirectSet);
  Pool.poolSizeCount := 1 + Ord(Programmable);
  Pool.pPoolSizes := @PoolSize[0];
  CheckVulkan(API.vkCreateDescriptorPool(Device, @Pool, nil, @FRasterPool[Programmable]), 'GameCube raster descriptor pool');
  var Allocate := Default(VkDescriptorSetAllocateInfo);
  Allocate.sType := VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO;
  Allocate.descriptorPool := FRasterPool[Programmable];
  Allocate.descriptorSetCount := 1;
  Allocate.pSetLayouts := @FRasterSetLayout[Programmable];
  CheckVulkan(API.vkAllocateDescriptorSets(Device, @Allocate, @FRasterSet[Programmable]), 'GameCube raster descriptor set');
  BindRasterDescriptors(FRasterSet[Programmable], Programmable);
end;

procedure TGXVulkanTextures.BindRasterDescriptors(Descriptors: VkDescriptorSet; Programmable, Batched, Direct, CachedXF: Boolean);
begin
  var API := FCompute.API;
  var Device := FCompute.Device;
  var Buffers: array[0..5] of TVulkanBuffer;
  Buffers[0] := FDeviceInput;
  Buffers[1] := FOutput;
  Buffers[2] := FDeviceDraw;
  Buffers[3] := FDeviceCoordinates;
  Buffers[4] := FEFB;
  Buffers[5] := FAttachmentDepth;
  if Batched then
  begin
    Buffers[1] := FHardwareParams;
    Buffers[2] := FHardwareDrawData;
    Buffers[3] := FHardwareCoordinates;
  end;
  if Direct then
    Buffers[3] := FBatchInput;
  if CachedXF then
    Buffers[4] := FBatchClipVertices;
  var BuffInfos: array[0..5] of VkDescriptorBufferInfo;
  var Writes: array[0..6] of VkWriteDescriptorSet;
  for var Index := 0 to 4 + Ord(Programmable) do
  begin
    BuffInfos[Index] := Default(VkDescriptorBufferInfo);
    BuffInfos[Index].Buffer := Buffers[Index].Handle;
    BuffInfos[Index].Range := VK_WHOLE_SIZE;
    Writes[Index] := Default(VkWriteDescriptorSet);
    Writes[Index].sType := VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
    Writes[Index].dstSet := Descriptors;
    Writes[Index].dstBinding := Index;
    Writes[Index].descriptorCount := 1;
    Writes[Index].descriptorType := VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
    Writes[Index].pBufferInfo := @BuffInfos[Index];
  end;
  var Image := Default(VkDescriptorImageInfo);
  if Programmable then
  begin
    Image.imageView := FAttachmentStorageView;
    Image.imageLayout := VK_IMAGE_LAYOUT_GENERAL;
    Writes[6] := Default(VkWriteDescriptorSet);
    Writes[6].sType := VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
    Writes[6].dstSet := Descriptors;
    Writes[6].dstBinding := 6;
    Writes[6].descriptorCount := 1;
    Writes[6].descriptorType := VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
    Writes[6].pImageInfo := @Image;
  end;
  API.vkUpdateDescriptorSets(Device, 5 + Ord(Programmable) * 2, @Writes[0], 0, nil);
end;

function TGXVulkanTextures.PrepareSpanPipeline(Kind: TGXShaderKind): Boolean;
const
  VertexSource = 'var [Input, Builtin(VertexIndex)] Index: Integer; [Output, Builtin(Position)] Position: Single4;' +
    '[Vertex, Vulkan11] procedure Main; begin var X := if Index = 1 then 3.0 else -1.0; ' +
    'var Y := if Index = 2 then 3.0 else -1.0; Position := Single4(X, Y, 0.0, 1.0); end;';
begin
  if FSpanPipelineFailed[Kind] then
    Exit(False);
  if FSpanPipelines[Kind] = 0 then
  try
    PrepareRasterResources;
    if FSpanVertex = 0 then
      FSpanVertex := FCompute.CreateShaderModule(ShaderWords(CompileShader(VertexSource, 'GCSpanVertex.pasm', nil)));
    if FPipelineCompiler = nil then
      FSpanPipelines[Kind] := CreateRasterPipeline(-1, ShaderCode(Kind, True), 0, FSpanVertex)
    else
    begin
      FSpanPipelines[Kind] := FPipelineCompiler.TakeRaster(Kind, -1, False, FSpanVertex);
      if FSpanPipelines[Kind] = 0 then
        Exit(False);
    end;
  except
    on E: EVulkanError do
    begin
      FSpanPipelineFailed[Kind] := True;
      Exit(False);
    end;
  end;
  Result := True;
end;

procedure TGXVulkanTextures.RecordSpan(Kind: TGXShaderKind; const Push: TPointPush; const Bounds: TGXVulkanPointBounds);
begin
  // Each rectangle is one primitive and one fragment per covered pixel.
  // The draw barrier orders changes to the shared color and depth planes.
  var Draw := Default(TVulkanStorageDraw);
  Draw.RenderPass := FRasterPass;
  Draw.Framebuffer := FRasterFramebuffer;
  Draw.Pipeline := FSpanPipelines[Kind];
  Draw.Layout := FRasterLayout[False];
  Draw.Descriptors := FRasterSet[False];
  Draw.Left := Bounds.Left;
  Draw.Top := Bounds.Top;
  Draw.Width := Bounds.Width;
  Draw.Height := Bounds.Height;
  Draw.Vertices := 3;
  FCommands.DrawStorage(Draw, Push, SizeOf(Push));
  Inc(FRenderPassCount);
  Inc(FSpanDrawCount);
end;

procedure TGXVulkanTextures.PrepareDeviceEFB;
begin
  if FEFB = nil then
  begin
    if FDeviceInput = nil then
    begin
      SetLength(FDeviceTextureShadow, DeviceTextureBudget);
      const CachedBytes = DeviceTextureBudget + EFBTextureSlots * EFBTextureSlotBytes;
      if (FPendingMemoryCopy <> nil) and (FCompute.Properties.limits.maxStorageBufferRange >= CachedBytes) and
        (EFBTextureSlotBytes mod FCompute.Properties.limits.minStorageBufferOffsetAlignment = 0) then
      try
        FDeviceInput := FCompute.CreateBuffer(CachedBytes, vbkDevice);
        FResidentEFBEnabled := True;
      except
        on E: EVulkanError do
          FResidentEFBEnabled := False;
      end;
      if FDeviceInput = nil then
        FDeviceInput := FCompute.CreateBuffer(DeviceTextureBudget, vbkDevice);
    end;
    if FDeviceDraw = nil then
      FDeviceDraw := FCompute.CreateBuffer(SizeOf(TGXVulkanPointDraw), vbkDevice);
    if FDeviceCoordinates = nil then
      FDeviceCoordinates := FCompute.CreateBuffer(GXMaxDrawCoordinateCount * SizeOf(Integer), vbkDevice,
        VK_BUFFER_USAGE_STORAGE_BUFFER_BIT or VK_BUFFER_USAGE_TRANSFER_SRC_BIT or VK_BUFFER_USAGE_TRANSFER_DST_BIT or
        VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT or VK_BUFFER_USAGE_INDEX_BUFFER_BIT);
    FEFB := FCompute.CreateBuffer(PixelMetricOffset + PixelMetricBytes, vbkDevice);
    if FDrawKernel <> nil then
      BindPointDeviceSet;
    if FDynamicMipKernel <> nil then
      BindDeviceKernel(FDynamicMipKernel);
  end;
end;

{$IFDEF GC_PARALLEL_GX}
procedure TGXVulkanTextures.PrimePipelines(const Title: string);
const
  LessOrEqual = 3;
begin
  if FGeometryPrimed or (FEFB <> nil) or not FAttachmentRequested or FAttachmentFailed or FRasterFailed or
    (FCompute.Properties.limits.subPixelPrecisionBits < 4) or
    (FCompute.Properties.limits.standardSampleLocations = 0) then
    Exit;
  if FPipelineCompiler = nil then
  try
    FPipelineCompiler := TGXPipelineCompiler.Create(Self);
  except
    on E: EThread do
      Exit;
  end;
  // The actual device allocation determines the EFB descriptor count.
  // Publish neither blit variant before that decision is final.
  PrepareDeviceEFB;
  FGeometryPrimed := True;
  try
    PrepareRasterResources;
  except
    on E: EVulkanError do
    begin
      FRasterFailed := True;
      Exit;
    end;
  end;
  try
    PrepareAttachmentImages;
  except
    on E: EVulkanError do
    begin
      FAttachmentFailed := True;
      Exit;
    end;
  end;
  if FRasterVertex = 0 then
    FRasterVertex := FCompute.CreateShaderModule(ShaderCode(gsRasterVertex));
  var Compiler := FPipelineCompiler;
  Compiler.LoadProfile(Title);
  Compiler.Prime(gsGeometry, -2);
  Compiler.Prime(gsEFBTransfer, -2);
  Compiler.Prime(gsAttachmentImageTransfer, -2);
  if FAttachmentStorageView <> 0 then
  begin
    if FCompute.Features.PixelInterlock then
    try
      PrepareRasterResources(True);
      Compiler.Prime(gsGeometry, EFBAttachmentProgrammable, FRasterVertex);
    except
      on E: EVulkanError do
        FAttachmentBlendFailed := True;
    end;
    Compiler.Prime(gsGeometry, -3);
    Compiler.Prime(gsEFBTransfer, -3);
  end;
  for var Kind := gsGeometry to gsGeometryMip do
  begin
    Compiler.Prime(Kind, LessOrEqual, FRasterVertex);
    Compiler.Prime(Kind, TGXPipelineCompiler.DepthRules + LessOrEqual, FRasterVertex);
  end;
  Compiler.Prime(gsVertexXF, -2);
  Compiler.Prime(gsRasterClip, -2);
  Compiler.Prime(gsRasterCompact, -2);
  Compiler.Prime(gsRasterBatchCompact, -2);
  {$IFNDEF GC_DISABLE_GX_BATCH_PREP}
  Compiler.Prime(gsVertexXF, -3);
  Compiler.Prime(gsRasterClip, -3);
  {$ENDIF}
  Compiler.Prime(gsRasterSetup, -2);
  Compiler.Prime(gsRaster, -2);
  Compiler.Prime(gsGeometryMip, -2);
  if FCompute.Features.PixelInterlock then
  begin
    Compiler.Prime(gsGeometryMip, -1, FRasterVertex);
    Compiler.Prime(gsGeometry, -1, FRasterVertex);
    if (FAttachmentStorageView <> 0) and not FAttachmentBlendFailed then
      Compiler.Prime(gsGeometryMip, EFBAttachmentProgrammable, FRasterVertex);
  end;
  if FAttachmentStorageView <> 0 then
    Compiler.Prime(gsGeometryMip, -3);
  // Direct XF uses a different vertex module and pipeline slot.
  // Queue its first draws together with the corresponding geometry path.
  for var Kind in [gsGeometry, gsGeometryMip, gsGeometryFogMip] do
    Compiler.PrimeDirect(Kind, LessOrEqual);
  if (Compiler.FPrevious = nil) and (FDisplay = nil) then
  begin
    // A switch from attachment rendering to pixel interlock can occur
    // mid-scene, well after the first textured triangles.
    if FCompute.Features.PixelInterlock then
      for var Kind in [gsGeometryFogMip, gsGeometryIndirectFogMip] do
        Compiler.Prime(Kind, -1, FRasterVertex);
    for var Kind in [gsGeometryFog, gsGeometryFogMip, gsGeometryIndirectFogMip] do
    begin
      Compiler.Prime(Kind, LessOrEqual, FRasterVertex);
      Compiler.Prime(Kind, TGXPipelineCompiler.DepthRules + LessOrEqual, FRasterVertex);
      Compiler.Prime(Kind, -2);
      if FAttachmentStorageView <> 0 then
        Compiler.Prime(Kind, -3);
    end;
  end;
  // Replay only observed rules from the remaining allowlisted variants.
  if Compiler.FPrevious <> nil then
    for var Kind := Low(TGXGeometryShaderKind) to High(TGXGeometryShaderKind) do
    begin
      Compiler.Prime(Kind, -2);
      if FAttachmentStorageView <> 0 then
        Compiler.Prime(Kind, -3);
      if FCompute.Features.PixelInterlock then
      begin
        Compiler.Prime(Kind, -1, FRasterVertex);
        if FAttachmentRequested then
          Compiler.Prime(Kind, TGXPipelineCompiler.BufferBatchSlot, FRasterVertex);
        if (FAttachmentStorageView <> 0) and not FAttachmentBlendFailed then
          Compiler.Prime(Kind, EFBAttachmentProgrammable, FRasterVertex);
      end;
      for var Rule := 0 to EFBAttachmentNoDepth do
      begin
        Compiler.Prime(Kind, Rule, FRasterVertex);
        Compiler.Prime(Kind, TGXPipelineCompiler.DepthRules + Rule, FRasterVertex);
        if not (Kind in [gsGeometryIndirectFogZ, gsGeometryIndirectFogZMip]) then
          Compiler.PrimeDirect(Kind, Rule);
      end;
    end;
  // Older profiles only recorded the tiled kernels for these packets.
  // Warm the corresponding indexed variants within the existing job cap.
  if (Compiler.FPrevious <> nil) and FAttachmentRequested then
    for var Kind := gsGeometry to gsGeometryFogMip do
    begin
      if (Compiler.FCount < TGXPipelineCompiler.MaxStartupJobs) and FCompute.Features.PixelInterlock and
        (Compiler.FPrevious[Compiler.ProfileIndex(Kind, -2)] <> 0) then
        Compiler.Enqueue(Kind, TGXPipelineCompiler.BufferBatchSlot, FRasterVertex);
      if (Compiler.FCount < TGXPipelineCompiler.MaxStartupJobs) and
        (Compiler.FPrevious[Compiler.ProfileIndex(Kind, -3)] <> 0) then
        Compiler.Enqueue(Kind, TGXPipelineCompiler.DepthRules + EFBAttachmentNoDepth, FRasterVertex);
    end;
  if FDisplay <> nil then
  try
    PrepareDisplay;
  except
    on E: EVulkanError do
      FDisplayFailed := True;
  end;
  Compiler.FinishStartup;
end;
{$ENDIF}

procedure TGXVulkanTextures.PrimeGeometry;
begin
  if not FAttachmentRequested or FAttachmentFailed or FRasterFailed or
    (FCompute.Properties.limits.subPixelPrecisionBits < 4) or
    (FCompute.Properties.limits.standardSampleLocations = 0) then
    Exit;
  if FPipelineCompiler = nil then
  try
    FPipelineCompiler := TGXPipelineCompiler.Create(Self);
  except
    on E: EThread do
      Exit;
  end;

  // Do not wait on speculative work, even during offline scanout.
  FPipelineCompiler.Enqueue(gsAttachmentImageTransfer, -2);
  FGeometryPending := True;
end;

procedure TGXVulkanTextures.FinishGeometryPrep;
const
  LessOrEqual = 3;
begin
  if FPipelineCompiler.KernelPending(gsAttachmentImageTransfer) then
    Exit;
  FGeometryPending := False;
  if FAttachmentFailed then
    Exit;
  // A tiled geometry pass often precedes hardware triangles. Only the GX
  // thread creates render passes and binds descriptors to the finished jobs.
  try
    PrepareRasterResources;
    PrepareAttachments;
    if FRasterVertex = 0 then
      FRasterVertex := FCompute.CreateShaderModule(ShaderCode(gsRasterVertex));
  except
    on E: EVulkanError do
    begin
      FAttachmentFailed := True;
      Exit;
    end;
  end;
  FPipelineCompiler.Enqueue(gsGeometry, LessOrEqual, FRasterVertex);
  FPipelineCompiler.Enqueue(gsRasterSetup, -2);
  FPipelineCompiler.QueueVertexSetup;
  FPipelineCompiler.Enqueue(gsGeometry, TGXPipelineCompiler.DepthRules + LessOrEqual, FRasterVertex);
  if FAttachmentStorageView <> 0 then
  begin
    FPipelineCompiler.Enqueue(gsEFBTransfer, -3);
    if FCompute.Features.PixelInterlock then
    try
      PrepareRasterResources(True);
      FPipelineCompiler.Enqueue(gsGeometry, EFBAttachmentProgrammable, FRasterVertex);
    except
      on E: EVulkanError do
        FAttachmentBlendFailed := True;
    end;
    FPipelineCompiler.Enqueue(gsGeometry, -3);
  end;
end;

function TGXVulkanTextures.PrepareRasterPipeline(Kind: TGXGeometryShaderKind; DepthRule: Integer; Batched: Boolean): Boolean;
begin
  Result := True;
  var Programmable := DepthRule = EFBAttachmentProgrammable;
  var Attachments := (DepthRule >= 0) and not Programmable;
  var Pipeline: PVkPipeline := @FRasterPipelines[Kind];
  if Batched then
    Pipeline := @FAttachmentBatchPipelines[Kind, DepthRule]
  else if DepthRule >= 0 then
    Pipeline := @FAttachmentPipelines[Kind, DepthRule];
  if Pipeline^ <> 0 then
    Exit;
  if DepthRule >= 0 then
  try
    if (FAttachmentTransferKernel = nil) and (FDisplay <> nil) and
      (FPipelineCompiler <> nil) and FPipelineCompiler.KernelPending(gsAttachmentImageTransfer) then
      Exit(False);
    PrepareAttachments;
  except
    on E: EVulkanError do
    begin
      FAttachmentFailed := True;
      raise;
    end;
  end;
  if Programmable and (FAttachmentStorageView = 0) then
    raise EVulkanError.Create('GameCube EFB storage view unavailable');
  PrepareRasterResources(Programmable);
  if Batched then
    PrepareHardwareBatchSet(Programmable);
  if FRasterVertex = 0 then
    FRasterVertex := FCompute.CreateShaderModule(ShaderCode(gsRasterVertex));
  if FPipelineCompiler = nil then
    Pipeline^ := CreateRasterPipeline(DepthRule, ShaderCode(Kind, True, Attachments, Programmable, Batched))
  else
  begin
    Pipeline^ := FPipelineCompiler.TakeRaster(Kind, DepthRule, Batched, FRasterVertex);
    if Pipeline^ = 0 then
      Exit(False);
  end;
  PrewarmTev(DepthRule, Batched);
end;

function TGXVulkanTextures.CreateRasterPipeline(DepthRule: Integer; const Code: TArray<Cardinal>; Cache: VkPipelineCache; VertexModule: VkShaderModule): VkPipeline;
begin
  var Programmable := DepthRule = EFBAttachmentProgrammable;
  var Attachments := (DepthRule >= 0) and not Programmable;
  var HasDepth := Attachments and (DepthRule <> EFBAttachmentNoDepth);
  var API := FCompute.API;
  var Device := FCompute.Device;
  var Fragment := FCompute.CreateShaderModule(Code);
  Result := 0;
  try
    var Stages: array[0..1] of VkPipelineShaderStageCreateInfo;
    for var Index := 0 to High(Stages) do
    begin
      Stages[Index] := Default(VkPipelineShaderStageCreateInfo);
      Stages[Index].sType := VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
      Stages[Index].pName := PAnsiChar(EntryPoint);
    end;
    Stages[0].Stage := VK_SHADER_STAGE_VERTEX_BIT;
    Stages[0].module := VertexModule;
    if VertexModule = 0 then
      Stages[0].module := FRasterVertex;
    Stages[1].Stage := VK_SHADER_STAGE_FRAGMENT_BIT;
    Stages[1].module := Fragment;

    var VertexInput := Default(VkPipelineVertexInputStateCreateInfo);
    VertexInput.sType := VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO;
    var Assembly := Default(VkPipelineInputAssemblyStateCreateInfo);
    Assembly.sType := VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO;
    Assembly.topology := VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;
    // A power-of-two viewport makes the subpixel-to-NDC conversion exact.
    var View := Default(VkViewport);
    View.width := 1024;
    View.height := 1024;
    View.maxDepth := 1;
    var Scissor := Default(VkRect2D);
    Scissor.extent.width := GXMaxDrawWidth;
    Scissor.extent.height := GXMaxDrawHeight;
    var Viewport := Default(VkPipelineViewportStateCreateInfo);
    Viewport.sType := VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO;
    Viewport.viewportCount := 1;
    Viewport.pViewports := @View;
    Viewport.scissorCount := 1;
    Viewport.pScissors := @Scissor;
    var Raster := Default(VkPipelineRasterizationStateCreateInfo);
    Raster.sType := VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO;
    Raster.lineWidth := 1;
    var Multisample := Default(VkPipelineMultisampleStateCreateInfo);
    Multisample.sType := VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO;
    Multisample.rasterizationSamples := VK_SAMPLE_COUNT_1_BIT;
    var Blend := Default(VkPipelineColorBlendStateCreateInfo);
    Blend.sType := VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO;
    var Depth := Default(VkPipelineDepthStencilStateCreateInfo);
    Depth.sType := VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO;
    var Color := Default(VkPipelineColorBlendAttachmentState);
    if Attachments then
    begin
      // Depth draws use alpha in the scratch image as a depth write mask.
      Color.colorWriteMask := VK_COLOR_COMPONENT_R_BIT or VK_COLOR_COMPONENT_G_BIT or VK_COLOR_COMPONENT_B_BIT;
      if HasDepth then
        Color.colorWriteMask := Color.colorWriteMask or VK_COLOR_COMPONENT_A_BIT;
      Blend.attachmentCount := 1;
      Blend.pAttachments := @Color;
      if HasDepth then
      begin
        Depth.depthTestEnable := 1;
        Depth.depthWriteEnable := 1;
        Depth.depthCompareOp := DepthRule;
      end;
    end;
    var Info := Default(VkGraphicsPipelineCreateInfo);
    Info.sType := VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO;
    Info.stageCount := Length(Stages);
    Info.pStages := @Stages[0];
    Info.pVertexInputState := @VertexInput;
    Info.pInputAssemblyState := @Assembly;
    Info.pViewportState := @Viewport;
    Info.pRasterizationState := @Raster;
    Info.pMultisampleState := @Multisample;
    Info.pColorBlendState := @Blend;
    Info.pDepthStencilState := @Depth;
    Info.layout := FRasterLayout[Programmable];
    Info.renderPass := FRasterPass;
    if Attachments then
      Info.renderPass := FAttachmentPass[HasDepth];
    Info.basePipelineIndex := -1;
    if Cache = 0 then
      Cache := FCompute.PipelineCacheForCreation;
    CheckVulkan(API.vkCreateGraphicsPipelines(Device, Cache, 1, @Info, nil, @Result), 'GameCube raster pipeline');
  finally
    API.vkDestroyShaderModule(Device, Fragment, nil);
  end;
end;

function TGXVulkanTextures.PrepareInterpolatedRaster(Kind: TGXGeometryShaderKind; DepthRule: Integer): Boolean;
begin
  Result := True;
  if FNativePipelines[Kind, DepthRule] <> 0 then
    Exit;
  if FNativeVertex = 0 then
    FNativeVertex := FCompute.CreateShaderModule(BuildShaderCode(gsRasterVertex, False, False, False, False, nil, False, True));
  if FPipelineCompiler = nil then
    FNativePipelines[Kind, DepthRule] := CreateRasterPipeline(DepthRule,
        BuildShaderCode(Kind, True, True, False, True, nil, False, True), 0, FNativeVertex)
  else
  begin
    FNativePipelines[Kind, DepthRule] := FPipelineCompiler.TakeRaster(Kind, DepthRule, True, FNativeVertex, rpInterpolated);
    if FNativePipelines[Kind, DepthRule] = 0 then
      Exit(False);
  end;
  PrewarmTev(DepthRule, True, rpInterpolated, FNativeVertex);
end;

function TGXVulkanTextures.PrepareDirectRaster(Kind: TGXGeometryShaderKind; DepthRule: Integer; CachedXF, Interpolate: Boolean): Boolean;
begin
  Result := True;
  if FDirectPipelines[Kind, DepthRule, CachedXF, Interpolate] <> 0 then
    Exit;
  if FDirectVertex[CachedXF, Interpolate] = 0 then
    FDirectVertex[CachedXF, Interpolate] := FCompute.CreateShaderModule(
        BuildShaderCode(gsVertexXF, True, True, False, False, nil, True, Interpolate, CachedXF));
  if FDirectSets[CachedXF] = 0 then
  begin
    if not CachedXF and (FDirectIndexBuffer = nil) then
      FDirectIndexBuffer := FCompute.CreateBuffer(GXHardwareIndexWords * SizeOf(Integer), vbkDevice,
        VK_BUFFER_USAGE_TRANSFER_DST_BIT or VK_BUFFER_USAGE_INDEX_BUFFER_BIT);
    var Allocate := Default(VkDescriptorSetAllocateInfo);
    Allocate.sType := VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO;
    Allocate.descriptorPool := FRasterPool[False];
    Allocate.descriptorSetCount := 1;
    Allocate.pSetLayouts := @FRasterSetLayout[False];
    CheckVulkan(FCompute.API.vkAllocateDescriptorSets(FCompute.Device, @Allocate, @FDirectSets[CachedXF]),
      'GameCube direct XF descriptor set');
    BindRasterDescriptors(FDirectSets[CachedXF], False, True, True, CachedXF);
  end;
  var Path := rpDirect;
  if Interpolate then
    Path := rpCachedInterpolated
  else if CachedXF then
    Path := rpCached;
  var Pipeline: PVkPipeline := @FDirectPipelines[Kind, DepthRule, CachedXF, Interpolate];
  if FPipelineCompiler = nil then
    Pipeline^ := CreateRasterPipeline(DepthRule,
      BuildShaderCode(Kind, True, True, False, True, nil, True, Interpolate, CachedXF), 0, FDirectVertex[CachedXF, Interpolate])
  else
  begin
    Pipeline^ := FPipelineCompiler.TakeRaster(Kind, DepthRule, True, FDirectVertex[CachedXF, Interpolate], Path);
    if Pipeline^ = 0 then
      Exit(False);
  end;
  PrewarmTev(DepthRule, True, Path, FDirectVertex[CachedXF, Interpolate]);
end;

procedure TGXVulkanTextures.QueueDirectIndices(Slot, Primitive, Triangles: Integer);
begin
  var Count := Triangles * 3;
  if Length(FDirectIndices) < FDirectIndexCount + Count then
    SetLength(FDirectIndices, Max(FDirectIndexCount + Count, Length(FDirectIndices) * 2));
  var PacketBase := Slot * GXHardwareCoordinateWords;
  for var Triangle := 0 to Triangles - 1 do
  begin
    var A, B, C: Integer;
    case Primitive of
      $80, $88:
        begin
          A := (Triangle div 2) * 4;
          B := A + 1 + (Triangle and 1);
          C := B + 1;
        end;
      $90:
        begin
          A := Triangle * 3;
          B := A + 1;
          C := A + 2;
        end;
      $98:
        begin
          A := Triangle + (Triangle and 1);
          B := Triangle + 1 - (Triangle and 1);
          C := Triangle + 2;
        end;
    else
      A := 0;
      B := Triangle + 1;
      C := Triangle + 2;
    end;
    var Offset := FDirectIndexCount + Triangle * 3;
    FDirectIndices[Offset] := PacketBase + C; // The first provoking vertex owns the GX triangle record.
    FDirectIndices[Offset + 1] := PacketBase + A;
    FDirectIndices[Offset + 2] := PacketBase + B;
  end;
  Inc(FDirectIndexCount, Count);
end;

procedure TGXVulkanTextures.PrepareHardwareBatch;
begin
  if FHardwareBatchReady or not FAttachmentRequested then
    Exit;
  {$IFDEF GC_DISABLE_GX_RASTER_BATCH}
  Exit;
  {$ENDIF}
  var StorageRange := FCompute.Properties.limits.maxStorageBufferRange;
  if StorageRange < GXHardwareCoordinateWords * SizeOf(Integer) then
    Exit;
  var PacketCapacity := Min(GXHardwareEncodedPackets, GXHardwareDrawDataBudget div SizeOf(TGXVulkanPointDraw));
  SetLength(FHardwareDraws, PacketCapacity);
  SetLength(FHardwareDirect, PacketCapacity);
  SetLength(FHardwareRunDraws, PacketCapacity * 2);
  SetLength(FHardwareRunPushes, PacketCapacity * 2);
  SetLength(FHardwarePointParams, PacketCapacity);
  SetLength(FHardwarePlan, PacketCapacity);
  SetLength(FHardwareTev, PacketCapacity);
  FHardwareDrawData := FCompute.CreateBuffer(PacketCapacity * SizeOf(TGXVulkanPointDraw), vbkDevice);
  FHardwareCoordinates := FCompute.CreateBuffer(UInt64(GXHardwareCoordinateWords) * SizeOf(Integer), vbkDevice);
  FHardwareParams := FCompute.CreateBuffer(PacketCapacity * SizeOf(TGroupedPoint), vbkDevice);
  FHardwareIndices := FCompute.CreateBuffer((GXHardwareDirectCommandWord + PacketCapacity * GXDrawIndirectWords) * SizeOf(Integer), vbkDevice,
    VK_BUFFER_USAGE_STORAGE_BUFFER_BIT or VK_BUFFER_USAGE_INDEX_BUFFER_BIT or
    VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT or VK_BUFFER_USAGE_TRANSFER_DST_BIT);
  FHardwarePlanBuffer := FCompute.CreateBuffer(PacketCapacity * SizeOf(TRasterBatchEntry), vbkDevice);
  FBatchCompactKernel := TakeSetupKernel(gsRasterBatchCompact, False);
  FBatchCompactKernel.Bind(0, FHardwareCoordinates);
  FBatchCompactKernel.Bind(1, FHardwareIndices);
  FBatchCompactKernel.Bind(2, FHardwarePlanBuffer);
  FHardwareBatchReady := True;
end;

procedure TGXVulkanTextures.PrepareHardwareBatchSet(Programmable: Boolean);
begin
  if FHardwareSet[Programmable] <> 0 then
    Exit;
  var API := FCompute.API;
  var Device := FCompute.Device;
  var Sizes: array[0..1] of VkDescriptorPoolSize;
  Sizes[0].&type := VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
  Sizes[0].descriptorCount := 5 + Ord(Programmable);
  Sizes[1].&type := VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
  Sizes[1].descriptorCount := 1;
  var Pool := Default(VkDescriptorPoolCreateInfo);
  Pool.sType := VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO;
  Pool.maxSets := 1;
  Pool.poolSizeCount := 1 + Ord(Programmable);
  Pool.pPoolSizes := @Sizes[0];
  CheckVulkan(API.vkCreateDescriptorPool(Device, @Pool, nil, @FHardwarePool[Programmable]), 'GameCube batch descriptor pool');
  var Allocate := Default(VkDescriptorSetAllocateInfo);
  Allocate.sType := VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO;
  Allocate.descriptorPool := FHardwarePool[Programmable];
  Allocate.descriptorSetCount := 1;
  Allocate.pSetLayouts := @FRasterSetLayout[Programmable];
  CheckVulkan(API.vkAllocateDescriptorSets(Device, @Allocate, @FHardwareSet[Programmable]), 'GameCube batch descriptor set');
  BindRasterDescriptors(FHardwareSet[Programmable], Programmable, True);
end;

procedure TGXVulkanTextures.PrepareBatchGeometry;
begin
  {$IFDEF GC_DISABLE_GX_BATCH_PREP}
  Exit;
  {$ENDIF}
  if not FHardwareBatchReady then
    Exit;
  // Reserve the tail for immutable vertex streams. Shader offsets are in
  // words within the same buffer as the transient headers and XF registers.
  try
    SetLength(FBatchInputWords, GXHardwareInputWords + GXResidentVertexWords);
    FBatchInput := FCompute.CreateBuffer(Length(FBatchInputWords) * SizeOf(Integer), vbkDevice);
  except
    on E: EVulkanError do
      SetLength(FBatchInputWords, GXHardwareInputWords);
    on E: EOutOfMemory do
      SetLength(FBatchInputWords, GXHardwareInputWords);
  end;
  if FBatchInput = nil then
    FBatchInput := FCompute.CreateBuffer(GXHardwareInputWords * SizeOf(Integer), vbkDevice);
  FVertexEnd := GXHardwareInputWords;
  FVertexUploaded := FVertexEnd;
  FVertexCacheFull := False;
  FillChar(FVertexCache, SizeOf(FVertexCache), 0);
  FBatchClipVertices := FCompute.CreateBuffer(GXHardwareInputWords * SizeOf(Integer), vbkDevice);
  FBatchXFKernel := TakeSetupKernel(gsVertexXF, True);
  FBatchXFKernel.Bind(0, FBatchInput);
  FBatchXFKernel.Bind(1, FBatchClipVertices);
  FBatchXFKernel.Bind(2, FHardwarePlanBuffer);
  FBatchXFKernel.Bind(3, FHardwareIndices);
  FBatchClipKernel := TakeSetupKernel(gsRasterClip, True);
  FBatchClipKernel.Bind(0, FBatchInput);
  FBatchClipKernel.Bind(1, FBatchClipVertices);
  FBatchClipKernel.Bind(2, FHardwareCoordinates);
  FBatchClipKernel.Bind(3, FHardwarePlanBuffer);
  FBatchClipKernel.Bind(4, FHardwareIndices);
  FBatchInputCount := GXBatchInputStart;
end;

{$IF Defined(MSWINDOWS) and Defined(CPUX64)}
function EqualGeometry64(A, B: Pointer; Bytes: NativeInt): Boolean;
asm
        .       NOFRAME
  // Compare whole cache lines with SSE2. End the last comparison exactly
  // at the stream boundary, overlapping the preceding block if necessary.
        SUB     R8, 64
        XOR     R9D, R9D

@@Compare:
        MOVDQU  XMM0, [RCX + R9]
        MOVDQU  XMM1, [RDX + R9]
        MOVDQU  XMM2, [RCX + R9 + 16]
        MOVDQU  XMM3, [RDX + R9 + 16]
        PCMPEQB XMM0, XMM1
        PCMPEQB XMM2, XMM3
        MOVDQU  XMM1, [RCX + R9 + 32]
        MOVDQU  XMM3, [RDX + R9 + 32]
        PAND    XMM0, XMM2
        PCMPEQB XMM1, XMM3
        MOVDQU  XMM2, [RCX + R9 + 48]
        MOVDQU  XMM3, [RDX + R9 + 48]
        PCMPEQB XMM2, XMM3
        PAND    XMM0, XMM1
        PAND    XMM0, XMM2
        PMOVMSKB EAX, XMM0
        CMP     EAX, $FFFF
        JNE     @@Different
        CMP     R9, R8
        JAE     @@Equal
        ADD     R9, 64
        CMP     R9, R8
        CMOVA   R9, R8
        JMP     @@Compare

@@Equal:
        MOV     EAX, 1
        RET

@@Different:
        XOR     EAX, EAX
end;
{$ENDIF}

function EqualGeometry(A, B: Pointer; Bytes: NativeInt): Boolean; inline;
begin
  {$IF Defined(MSWINDOWS) and Defined(CPUX64)}
  if Bytes >= 64 then
    Exit(EqualGeometry64(A, B, Bytes));
  {$ENDIF}
  Result := CompareMem(A, B, Bytes);
end;

function TGXVulkanTextures.CacheBatchVertices(const Input: TGXXFInput; Words: Integer): Integer;
const
  VertexWords = SizeOf(TGXRawVertex) div SizeOf(Integer);
begin
  var Bytes := Words * SizeOf(Integer);
  var Data := PByte(Input.Vertices);
  if (Length(FBatchInputWords) > GXHardwareInputWords) and (Words >= VertexWords) then
  begin
    // Sample positions only to choose a bucket. Compare the entire decoded
    // stream, including attributes and matrix indices, before reusing it.
    var Middle := Data + (Words div (2 * VertexWords)) * SizeOf(TGXRawVertex);
    var Last := Data + Bytes - SizeOf(TGXRawVertex);
    var Key := PCardinal(Data)^ xor (PCardinal(Data + 4)^ shr 7) xor (PCardinal(Data + 8)^ shl 5) xor Cardinal(Words);
    Key := Key xor (PCardinal(Last)^ shl 3) xor (PCardinal(Last + 4)^ shr 3) xor PCardinal(Last + 8)^;
    Key := Key xor PCardinal(Middle)^ xor (PCardinal(Middle + 4)^ shr 2);
    Key := Cardinal((UInt64(Key xor (Key shr 16)) * $9E3779B1) and $FFFFFFFF);
    var First := Integer((Key xor (Key shr 16)) and (GXVertexCacheSlots - 1));
    var Slot: Integer;
    for var Probe := 0 to GXVertexCacheProbes - 1 do
    begin
      Slot := (First + Probe) and (GXVertexCacheSlots - 1);
      if FVertexCache[Slot].Words = 0 then
        Break;
      if (FVertexCache[Slot].Words = Words) and EqualGeometry(@FBatchInputWords[FVertexCache[Slot].Base], Data, Bytes) then
        Exit(FVertexCache[Slot].Base);
    end;

    // Append even on a hash collision. Earlier packets in this batch may
    // still reference the old range through their own VertexBase.
    if Words <= Length(FBatchInputWords) - FVertexEnd then
    begin
      Result := FVertexEnd;
      Move(Data^, FBatchInputWords[Result], Bytes);
      Inc(FVertexEnd, Words);
      FVertexCache[Slot].Base := Result;
      FVertexCache[Slot].Words := Words;
      Exit;
    end;
    FVertexCacheFull := True;
  end;

  Result := FBatchInputCount;
  Move(Data^, FBatchInputWords[Result], Bytes);
  Inc(FBatchInputCount, Words);
end;

procedure TGXVulkanTextures.QueueBatchGeometry(Slot: Integer; const Coordinates: array of Integer; Count, Vertices: Integer; const Input: TGXXFInput);

  function RegistersEqual(Base: Integer): Boolean;
  begin
    Result := EqualGeometry(@FBatchInputWords[Base], @Input.Registers^[0], GXBatchNormalBase * SizeOf(Integer)) and
      EqualGeometry(@FBatchInputWords[Base + GXBatchNormalBase], @Input.Registers^[$400], $68 * SizeOf(Integer)) and
      EqualGeometry(@FBatchInputWords[Base + GXBatchPostBase], @Input.Registers^[$500], $180 * SizeOf(Integer)) and
      EqualGeometry(@FBatchInputWords[Base + GXBatchControlBase], @Input.Registers^[$1000], $58 * SizeOf(Integer));
  end;

  procedure CopyRegisters(Base: Integer);
  begin
    Move(Input.Registers^[0], FBatchInputWords[Base], GXBatchNormalBase * SizeOf(Integer));
    Move(Input.Registers^[$400], FBatchInputWords[Base + GXBatchNormalBase], $68 * SizeOf(Integer));
    Move(Input.Registers^[$500], FBatchInputWords[Base + GXBatchPostBase], $180 * SizeOf(Integer));
    Move(Input.Registers^[$1000], FBatchInputWords[Base + GXBatchControlBase], $58 * SizeOf(Integer));
  end;

begin
  const RegisterEnd = GXXFInputHeaderWords + GXXFRegisterCount;
  var Packet: ^TRasterBatchEntry := @FHardwarePlan[Slot];
  var FirstXFPacket := FBatchInputCount = GXBatchInputStart;
  Packet.HeaderBase := FBatchInputCount;
  Move(Coordinates[0], FBatchInputWords[FBatchInputCount], GXXFInputHeaderWords * SizeOf(Integer));
  Inc(FBatchInputCount, GXXFInputHeaderWords);
  if FirstXFPacket then
  begin
    // Keep the first register snapshot at a stable offset across batches.
    FBatchRegisterBase := 0;
    FBatchRegistersDirty := not FBatchRegistersValid or not RegistersEqual(0);
    if FBatchRegistersDirty then
      CopyRegisters(0);
  end
  else if not RegistersEqual(FBatchRegisterBase) then
  begin
    FBatchRegisterBase := FBatchInputCount;
    CopyRegisters(FBatchInputCount);
    Inc(FBatchInputCount, GXBatchRegisterWords);
  end;
  Packet.RegisterBase := FBatchRegisterBase;
  Packet.VertexBase := CacheBatchVertices(Input, Count - RegisterEnd);
  Packet.ClipBase := FBatchClipCount;
  Inc(FBatchClipCount, Vertices * GXXFClipVertexWords);
end;

function CanDrawDirectTriangles(const InputWords: TArray<Integer>; const Packet: TRasterBatchEntry): Boolean;
const
  RawWords = 41;
type
  TXFFloats = array[0..GXBatchRegisterWords - 1] of Single;

  PXFFloats = ^TXFFloats;

  function TransformRow(Registers: PXFFloats; Row: Integer; X, Y, Z: Single): Single; inline;
  begin
    Result := Double(X) * Double(Registers^[Row]) + Double(Y) * Double(Registers^[Row + 1]) +
      Double(Z) * Double(Registers^[Row + 2]) + Double(Registers^[Row + 3]);
  end;

begin
  var Vertices := InputWords[Packet.HeaderBase + GXXFInputVertexCountWord];
  if Vertices > (Length(InputWords) - Packet.VertexBase) div RawWords then
    Exit(False);
  var Registers: PXFFloats := @InputWords[Packet.RegisterBase];
  var Ortho := InputWords[Packet.RegisterBase + GXBatchControlBase + $26] <> 0;
  var ProjectionX := Registers^[GXBatchControlBase + $20];
  var ProjectionY := Registers^[GXBatchControlBase + $22];
  var ProjectionZ := Registers^[GXBatchControlBase + $24];
  var BiasX := Registers^[GXBatchControlBase + $21];
  var BiasY := Registers^[GXBatchControlBase + $23];
  var BiasZ := Registers^[GXBatchControlBase + $25];
  for var Index := 0 to Vertices - 1 do
  begin
    var Source := Packet.VertexBase + Index * RawWords;
    var Matrix := InputWords[Source + 38];
    if (Matrix < 0) or (Matrix > 63) then
      Exit(False);
    var X := PSingle(@InputWords[Source])^;
    var Y := PSingle(@InputWords[Source + 1])^;
    var Z := PSingle(@InputWords[Source + 2])^;
    var Row := Matrix * 4;
    var EyeZ := TransformRow(Registers, Row + 8, X, Y, Z);
    var ClipZ := Single(Double(EyeZ) * Double(ProjectionZ) + Double(BiasZ));
    var W := Single(1);
    if not Ortho then
      W := -EyeZ;
    // Match the rounded near-plane equation in GCGeometryClip, including vertices on the plane.
    if not ((W >= 1.0E-30) and (Single(Double(ClipZ) * 0.9999999 + Double(W)) >= 0) and (ClipZ <= 0)) then
      Exit(False);
    var ClipX := Single(TransformRow(Registers, Row, X, Y, Z) * ProjectionX);
    var ClipY := Single(TransformRow(Registers, Row + 4, X, Y, Z) * ProjectionY);
    if Ortho then
    begin
      ClipX := ClipX + BiasX;
      ClipY := ClipY + BiasY;
    end
    else
    begin
      ClipX := Double(ClipX) + Double(EyeZ) * Double(BiasX);
      ClipY := Double(ClipY) + Double(EyeZ) * Double(BiasY);
    end;
    if not ((Abs(ClipX) <= W) and (Abs(ClipY) <= W)) then
      Exit(False);
  end;
  Result := True;
end;

procedure TGXVulkanTextures.FlushHardwareBatch;
begin
  if FHardwareBatchCount = 0 then
    Exit;
  // Fixed-function state is shared within a run. Keep adjacent runs in submission order.
  var RunCount := 0;
  var HasComputeRun := False;
  var HasDenseRun := False;
  var HasGPUClipCheck := False;
  var First := 0;
  while First < FHardwareBatchCount do
  begin
    var Next := First + 1;
    var UniformParams := True;
    var UniformTev := FTevEnabled;
    var HasPreparedTriangles := FHardwarePlan[First].HeaderBase < 0;
    var DirectMode := FHardwareDirect[First];
    while (Next < FHardwareBatchCount) and (FHardwareDraws[Next].Pipeline = FHardwareDraws[First].Pipeline) do
    begin
      if UniformParams then
        UniformParams := CompareMem(@FHardwarePointParams[First].Push, @FHardwarePointParams[Next].Push, SizeOf(TPointPush));
      if UniformTev then
        UniformTev := CompareMem(@FHardwareTev[First], @FHardwareTev[Next], SizeOf(TGXTevKey));
      if (DirectMode < 0) or (FHardwareDirect[Next] < 0) then
        DirectMode := -1
      else
        DirectMode := Max(DirectMode, FHardwareDirect[Next]);
      HasPreparedTriangles := HasPreparedTriangles or (FHardwarePlan[Next].HeaderBase < 0);
      FHardwarePlan[Next].RunLength := 0;
      Inc(Next);
    end;
    // Small runs can use a direct draw immediately. Large runs select dense or clipped indices on the GPU.
    var GPUClipCheck := False;
    if DirectMode >= 0 then
    begin
      var Vertices := 0;
      for var Slot := First to Next - 1 do
      begin
        Inc(Vertices, FBatchInputWords[FHardwarePlan[Slot].HeaderBase + GXXFInputVertexCountWord]);
        if Vertices > GXMaxCPUClipCheckVertices then
        begin
          GPUClipCheck := True;
          Break;
        end;
      end;
    end;
    if (DirectMode >= 0) and not GPUClipCheck then
      for var Slot := First to Next - 1 do
        if not CanDrawDirectTriangles(FBatchInputWords, FHardwarePlan[Slot]) then
        begin
          DirectMode := -1;
          Break;
        end;
    var Key := FHardwareTev[First];
    var LargeVertexXF := GPUClipCheck and (DirectMode >= 0) and FDirectLargeRequested and
      not FDirectLargeFailed and (FBatchClipKernel <> nil);
    var LargeInterpolated := False;
    if LargeVertexXF then
    begin
      // Packet and validity occupy two locations. Their unused components also cover Position.
      const Components: Cardinal = GXDirectCachedVaryingGroups * 4 + 8;
      LargeVertexXF := (FCompute.Properties.limits.maxVertexOutputComponents >= Components) and
        (FCompute.Properties.limits.maxFragmentInputComponents >= Components);
      LargeInterpolated := LargeVertexXF and FNativeInterpolation and not FDirectInterpolationFailed and
        (FCompute.Properties.limits.maxVertexOutputComponents >= Components + 40) and
        (FCompute.Properties.limits.maxFragmentInputComponents >= Components + 40);
    end;
    if LargeVertexXF then
    try
      if LargeInterpolated then
      try
        LargeInterpolated := PrepareDirectRaster(Key.Kind, Key.DepthRule, True, True);
      except
        on E: EVulkanError do
        begin
          LargeInterpolated := False;
          FDirectInterpolationFailed := True;
        end;
      end;
      if not LargeInterpolated then
        LargeVertexXF := PrepareDirectRaster(Key.Kind, Key.DepthRule, True);
    except
      on E: EVulkanError do
      begin
        FDirectLargeFailed := True;
        LargeVertexXF := False;
      end;
    end;
    const InterpolantWords: Cardinal = 32;
    var Interpolate := not HasPreparedTriangles and not LargeVertexXF and FNativeInterpolation and not FNativeInterpolationFailed and
      (FBatchClipKernel <> nil) and (Key.Kind <= gsGeometryIndirectFogMip) and
      (Key.DepthRule >= 0) and (Key.DepthRule <= EFBAttachmentNoDepth) and
      (FCompute.Properties.limits.maxVertexOutputComponents >= InterpolantWords + 5) and
      (FCompute.Properties.limits.maxFragmentInputComponents >= InterpolantWords + 1);
    if Interpolate then
    try
      Interpolate := PrepareInterpolatedRaster(Key.Kind, Key.DepthRule);
    except
      on E: EVulkanError do
      begin
        FNativeInterpolationFailed := True;
        Interpolate := False;
      end;
    end;
    var VertexXF := not Interpolate and not GPUClipCheck and (DirectMode = 0) and not FDirectFailed;
    var Dense := not LargeVertexXF and ((DirectMode = 1) or GPUClipCheck or (Interpolate and (DirectMode = 0)));
    if VertexXF then
    try
      VertexXF := PrepareDirectRaster(Key.Kind, Key.DepthRule);
    except
      on E: EVulkanError do
      begin
        FDirectFailed := True;
        VertexXF := False;
      end;
    end;
    var Draw: PVulkanStorageDraw := @FHardwareRunDraws[RunCount];
    Draw^ := FHardwareDraws[First];
    FHardwarePlan[First].RunLength := 0;
    if VertexXF then
    begin
      Draw^.Pipeline := FDirectPipelines[Key.Kind, Key.DepthRule, False, False];
      if UniformTev then
      begin
        var Variant := Key;
        Variant.Path := rpDirect;
        Draw^.Pipeline := SpecializeTev(Variant, Draw^.Pipeline, FDirectVertex[False, False]);
      end;
      Draw^.Descriptors := FDirectSets[False];
      Draw^.IndexBuffer := FDirectIndexBuffer.Handle;
      Draw^.IndirectBuffer := 0;
      var StartIndex := FDirectIndexCount;
      Draw^.IndexOffset := UInt64(StartIndex) * SizeOf(Integer);
      for var Slot := First to Next - 1 do
      begin
        var Packet: ^TRasterBatchEntry := @FHardwarePlan[Slot];
        var Offsets := GXBatchRegisterWords + Slot * GXBatchVertexOffsets;
        FBatchInputWords[Offsets] := Packet.HeaderBase;
        FBatchInputWords[Offsets + 1] := Packet.RegisterBase;
        FBatchInputWords[Offsets + 2] := Packet.VertexBase;
        QueueDirectIndices(Slot, FBatchInputWords[Packet.HeaderBase + 21], Packet.Triangles);
        Packet.XFGroupsEnd := FBatchXFGroups;
        Packet.ClipGroupsEnd := FBatchClipGroups;
      end;
      Draw^.Vertices := FDirectIndexCount - StartIndex;
    end
    else
    begin
      var StartIndex := FHardwarePlan[First].IndexBase;
      var DenseIndex := StartIndex;
      if Dense and not GPUClipCheck then
      begin
        HasDenseRun := True;
        Draw^.IndirectBuffer := 0;
        Draw^.IndexOffset := UInt64(StartIndex) * SizeOf(Integer);
      end
      else
      begin
        HasGPUClipCheck := HasGPUClipCheck or GPUClipCheck;
        HasComputeRun := True;
        FHardwarePlan[First].RunLength := Next - First;
      end;
      if FBatchClipKernel <> nil then
        for var Slot := First to Next - 1 do
        begin
          var Packet: ^TRasterBatchEntry := @FHardwarePlan[Slot];
          Packet.XFGroupsEnd := FBatchXFGroups;
          Packet.ClipGroupsEnd := FBatchClipGroups;
          if Packet.HeaderBase < 0 then
            Continue;
          var Vertices := FBatchInputWords[Packet.HeaderBase + GXXFInputVertexCountWord];
          Packet.DenseIndexBase := -1;
          if LargeVertexXF then
          begin
            Packet.ClipFlagWord := GXHardwareClipFlagWord + First;
            Packet.DirectIndexBase := DenseIndex;
            Inc(DenseIndex, Packet.Triangles * 3);
            var Offsets := GXBatchRegisterWords + Slot * GXBatchVertexOffsets;
            FBatchInputWords[Offsets] := Packet.HeaderBase;
            // The cached vertex shader consumes the XF output base, not the register base.
            FBatchInputWords[Offsets + 1] := Packet.ClipBase;
          end
          else if Dense then
          begin
            Packet.DenseIndexBase := DenseIndex;
            if GPUClipCheck then
              Packet.ClipFlagWord := GXHardwareClipFlagWord + First;
            Inc(DenseIndex, Packet.Triangles * 3);
          end;
          Inc(FBatchXFGroups, (Vertices + 63) div 64);
          Inc(FBatchClipGroups, (Packet.Triangles + 31) div 32);
          Packet.XFGroupsEnd := FBatchXFGroups;
          Packet.ClipGroupsEnd := FBatchClipGroups;
        end;
      if Dense and not GPUClipCheck then
        Draw^.Vertices := DenseIndex - StartIndex;
      if Interpolate then
      begin
        Draw^.Pipeline := FNativePipelines[Key.Kind, Key.DepthRule];
        if UniformTev then
        begin
          var Variant := Key;
          Variant.Path := rpInterpolated;
          Draw^.Pipeline := SpecializeTev(Variant, Draw^.Pipeline, FNativeVertex);
        end;
      end
      else if UniformTev then
        Draw^.Pipeline := SpecializeTev(Key, Draw^.Pipeline);
    end;
    FHardwareRunPushes[RunCount] := FHardwarePointParams[First].Push;
    if not UniformParams then
      FHardwareRunPushes[RunCount].Bounds.Width := 0;
    Inc(RunCount);
    if LargeVertexXF then
    begin
      // The compact pass writes complementary counts. Keep both commands
      // adjacent so a fallback never changes GX draw order.
      var DirectDraw: PVulkanStorageDraw := @FHardwareRunDraws[RunCount];
      DirectDraw^ := Draw^;
      DirectDraw^.Pipeline := FDirectPipelines[Key.Kind, Key.DepthRule, True, LargeInterpolated];
      if UniformTev then
      begin
        var Variant := Key;
        Variant.Path := rpCached;
        if LargeInterpolated then
          Variant.Path := rpCachedInterpolated;
        DirectDraw^.Pipeline := SpecializeTev(Variant, DirectDraw^.Pipeline, FDirectVertex[True, LargeInterpolated]);
      end;
      DirectDraw^.Descriptors := FDirectSets[True];
      DirectDraw^.IndexBuffer := FHardwareIndices.Handle;
      DirectDraw^.IndexOffset := 0;
      DirectDraw^.IndirectOffset := UInt64(GXHardwareDirectCommandWord + First * GXDrawIndirectWords) * SizeOf(Integer);
      FHardwareRunPushes[RunCount] := FHardwareRunPushes[RunCount - 1];
      Inc(RunCount);
    end;
    First := Next;
  end;
  FCommands.Barrier(DeviceShaderStages or VK_PIPELINE_STAGE_VERTEX_INPUT_BIT or VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT,
    VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT or VK_ACCESS_INDEX_READ_BIT or VK_ACCESS_INDIRECT_COMMAND_READ_BIT,
    VK_PIPELINE_STAGE_TRANSFER_BIT or VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
    VK_ACCESS_TRANSFER_WRITE_BIT or VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT);
  if FBatchClipKernel <> nil then
  begin
    var FirstWord := GXBatchRegisterWords;
    if FBatchRegistersDirty then
      FirstWord := 0;
    UpdateDeviceBuffer(FBatchInput, FirstWord * SizeOf(Integer), FBatchInputWords[FirstWord],
      (FBatchInputCount - FirstWord) * SizeOf(Integer));
    if FVertexUploaded < FVertexEnd then
    begin
      UpdateDeviceBuffer(FBatchInput, FVertexUploaded * SizeOf(Integer), FBatchInputWords[FVertexUploaded],
        (FVertexEnd - FVertexUploaded) * SizeOf(Integer));
      FVertexUploaded := FVertexEnd;
    end;
    FBatchRegistersValid := True;
  end;
  if FDirectIndexCount <> 0 then
    UpdateDeviceBuffer(FDirectIndexBuffer, 0, FDirectIndices[0], FDirectIndexCount * SizeOf(Integer));
  UpdateDeviceBuffer(FHardwareParams, 0, FHardwarePointParams[0], FHardwareBatchCount * SizeOf(TGroupedPoint));
  UpdateDeviceBuffer(FHardwarePlanBuffer, 0, FHardwarePlan[0], FHardwareBatchCount * SizeOf(TRasterBatchEntry));
  if HasGPUClipCheck then
    FCommands.Fill(FHardwareIndices, UInt64(GXHardwareClipFlagWord) * SizeOf(Cardinal), FHardwareBatchCount * SizeOf(Cardinal), 0);
  FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
    VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT);
  if FBatchXFGroups <> 0 then
    FCommands.Dispatch(FBatchXFKernel, FBatchXFGroups, 1, 1, FHardwareBatchCount, SizeOf(Integer));
  if FBatchClipGroups <> 0 then
  begin
    FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT,
      VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT);
    FCommands.Dispatch(FBatchClipKernel, FBatchClipGroups, 1, 1, FHardwareBatchCount, SizeOf(Integer));
    FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT,
      VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT);
  end;
  if HasComputeRun then
    FCommands.Dispatch(FBatchCompactKernel, FHardwareBatchCount, 1, 1)
  else if HasDenseRun then
    FCommands.Fill(FHardwareCoordinates, 0, SizeOf(Integer), High(Cardinal));
  FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT or VK_PIPELINE_STAGE_TRANSFER_BIT,
    VK_ACCESS_SHADER_WRITE_BIT or VK_ACCESS_TRANSFER_WRITE_BIT,
    VK_PIPELINE_STAGE_VERTEX_SHADER_BIT or VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT or VK_PIPELINE_STAGE_VERTEX_INPUT_BIT or
    VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT,
    VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_INDEX_READ_BIT or VK_ACCESS_INDIRECT_COMMAND_READ_BIT);
  // The XF and clip barriers above cover geometry. The storage EFB also
  // needs visibility of fragment writes from the previous render pass.
  if FHardwareTev[0].DepthRule < 0 then
    FCommands.Barrier(DeviceShaderStages or VK_PIPELINE_STAGE_TRANSFER_BIT,
      VK_ACCESS_SHADER_WRITE_BIT or VK_ACCESS_TRANSFER_WRITE_BIT,
      VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT);
  if RunCount = 1 then
    FCommands.DrawStorage(FHardwareRunDraws[0], FHardwareRunPushes[0], SizeOf(TPointPush))
  else
    FCommands.DrawStorageBatch(@FHardwareRunDraws[0], RunCount, FHardwareRunPushes[0], SizeOf(TPointPush));
  Inc(FIndexedDrawCount, RunCount);
  Inc(FRenderPassCount);
  // Recycle only after recording the entire batch. The next upload follows
  // the same shader-read to transfer-write barrier as the transient stream.
  if FVertexCacheFull then
  begin
    FillChar(FVertexCache, SizeOf(FVertexCache), 0);
    FVertexCacheFull := False;
    FVertexEnd := GXHardwareInputWords;
    FVertexUploaded := FVertexEnd;
  end;
  FHardwareBatchCount := 0;
  FHardwareCoordinateCount := 0;
  FHardwareIndexCount := 0;
  FBatchInputCount := GXBatchInputStart;
  FBatchClipCount := 0;
  FBatchXFGroups := 0;
  FBatchClipGroups := 0;
  FDirectIndexCount := 0;
end;

function TGXVulkanTextures.CanQueueHardwareDraw(HasDepth, Programmable: Boolean; CoordinateWords, IndexWords: Integer): Boolean;
begin
  if FHardwareBatchCount = 0 then
    Exit(True);
  var First: PVulkanStorageDraw := @FHardwareDraws[0];
  var RenderPass := FAttachmentPass[HasDepth];
  if Programmable then
    RenderPass := FRasterPass;
  Result := (FHardwareBatchCount < Length(FHardwareDraws)) and
    (CoordinateWords < GXHardwareCoordinateWords - FHardwareCoordinateCount) and
    (IndexWords <= GXHardwareIndexWords - FHardwareIndexCount) and (First^.RenderPass = RenderPass) and
    ((FHardwarePointParams[0].Push.EFB.DepthMode and 1 <> 0) = HasDepth);
end;

procedure TGXVulkanTextures.RecordRaster(Kind: TGXGeometryShaderKind; Vertices: Integer; const Push: TPointPush; const Bounds: TGXVulkanPointBounds; DepthRule, Slot, IndexWord: Integer; const Tev: TGXTevProgram; DirectMode: ShortInt);
begin
  var Draw := Default(TVulkanStorageDraw);
  Draw.RenderPass := FRasterPass;
  Draw.Framebuffer := FRasterFramebuffer;
  Draw.Pipeline := FRasterPipelines[Kind];
  var Programmable := DepthRule = EFBAttachmentProgrammable;
  Draw.Layout := FRasterLayout[Programmable];
  Draw.Descriptors := FRasterSet[Programmable];
  Draw.Width := GXMaxDrawWidth;
  Draw.Height := GXMaxDrawHeight;
  Draw.Vertices := Vertices;
  if DepthRule >= 0 then
  begin
    var HasDepth := Push.EFB.DepthMode and 1 <> 0;
    var DepthInImage := HasDepth and not Programmable;
    if not FAttachmentDirty then
    begin
      TransferAttachments(Bounds, True, HasDepth, DepthInImage);
      FAttachmentBounds := Bounds;
      FAttachmentHasDepth := HasDepth;
      FAttachmentDepthInImage := DepthInImage;
      FAttachmentDepthChanges.Width := 0;
      if HasDepth and not DepthInImage then
        FAttachmentDepthChanges := Bounds;
      FAttachmentDirty := True;
    end
    else if FHardwareBatchCount = 0 then
    begin
      if HasDepth and (DepthInImage <> FAttachmentDepthInImage) then
        MoveResidentDepth(DepthInImage);
      // Within one path only order the stages that actually load or write the resident EFB.
      // A change of path still needs visibility between attachments and shader storage.
      if Programmable <> FAttachmentLastProgrammable then
        FCommands.Barrier(EFBResidentStages, EFBResidentWrites, EFBResidentStages,
          EFBResidentReads or EFBResidentWrites)
      else if Programmable then
        FCommands.Barrier(VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT,
          VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT)
      else if FAttachmentHasDepth then
        FCommands.Barrier(EFBAttachmentStages, EFBAttachmentWrites, EFBAttachmentStages,
          EFBAttachmentReads or EFBAttachmentWrites)
      else
        FCommands.Barrier(VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
          VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
          VK_ACCESS_COLOR_ATTACHMENT_READ_BIT or VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT);
    end;
    if Push.EFB.DepthMode and 17 = 17 then
      TrackResidentDepth(Bounds.Left, Bounds.Top, Bounds.Width, Bounds.Height);
    FAttachmentLastProgrammable := Programmable;
    FAttachmentShadowValid := False;
    if not Programmable then
    begin
      Draw.RenderPass := FAttachmentPass[HasDepth];
      Draw.Framebuffer := FAttachmentFramebuffer[HasDepth];
    end;
    Draw.Pipeline := FAttachmentPipelines[Kind, DepthRule];
    Draw.Left := Bounds.Left;
    Draw.Top := Bounds.Top;
    Draw.Width := Bounds.Width;
    Draw.Height := Bounds.Height;
  end;
  if Slot >= 0 then
  begin
    Draw.Pipeline := FAttachmentBatchPipelines[Kind, DepthRule];
    Draw.Descriptors := FHardwareSet[Programmable];
    Draw.IndirectBuffer := FHardwareIndices.Handle;
    Draw.IndirectOffset := UInt64(GXHardwareIndexWords + Slot * GXDrawIndirectWords) * SizeOf(Integer);
    Draw.IndexBuffer := FHardwareIndices.Handle;
  end
  else if IndexWord >= 0 then
  begin
    Draw.IndirectBuffer := FDeviceCoordinates.Handle;
    Draw.IndirectOffset := UInt64(GXDrawIndirectOffset) * SizeOf(Integer);
    Draw.IndexBuffer := FDeviceCoordinates.Handle;
    Draw.IndexOffset := UInt64(IndexWord) * SizeOf(Integer);
    Inc(FIndexedDrawCount);
  end;
  var TevKey := Default(TGXTevKey);
  TevKey.Kind := Kind;
  TevKey.DepthRule := DepthRule;
  TevKey.Batched := Slot >= 0;
  if FTevEnabled then
    TevKey.ProgramState := Tev;
  if Slot >= 0 then
  begin
    FHardwareTev[Slot] := TevKey;
    FHardwareDirect[Slot] := DirectMode;
    FHardwareDraws[Slot] := Draw;
    // The render pass covers the queued rectangles. Clip records keep each draw's GX scissor.
    if Slot <> 0 then
    begin
      var First: PVulkanStorageDraw := @FHardwareDraws[0];
      var Right := Max(First^.Left + Integer(First^.Width), Bounds.Left + Bounds.Width);
      var Bottom := Max(First^.Top + Integer(First^.Height), Bounds.Top + Bounds.Height);
      First^.Left := Min(First^.Left, Bounds.Left);
      First^.Top := Min(First^.Top, Bounds.Top);
      First^.Width := Right - First^.Left;
      First^.Height := Bottom - First^.Top;
    end;
    FHardwarePointParams[Slot].Push := Push;
    Inc(FHardwareBatchCount);
  end
  else
  begin
    Draw.Pipeline := SpecializeTev(TevKey, Draw.Pipeline);
    FCommands.DrawStorage(Draw, Push, SizeOf(Push));
    Inc(FRenderPassCount);
  end;
  if DepthRule >= 0 then
    Inc(FAttachmentDrawCount);
  if Programmable then
    Inc(FAttachmentBlendCount);
end;

procedure TGXVulkanTextures.PrepareAttachmentImages;
const
  Formats: array[0..1] of VkFormat = (VK_FORMAT_R8G8B8A8_UINT, VK_FORMAT_D32_SFLOAT);
  ColorViews: array[0..1] of VkFormat = (VK_FORMAT_R8G8B8A8_UINT, VK_FORMAT_R32_UINT);
  Aspects: array[0..1] of Cardinal = (VK_IMAGE_ASPECT_COLOR_BIT, VK_IMAGE_ASPECT_DEPTH_BIT);
  Usages: array[0..1] of Cardinal = (VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT, VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT);
begin
  if FAttachmentFramebuffer[True] <> 0 then
    Exit;
  var API := FCompute.API;
  if not Assigned(API.vkGetPhysicalDeviceImageFormatProperties2) then
    raise EVulkanError.Create('GameCube EFB attachment format query unavailable');
  var Device := FCompute.Device;
  var Descriptions: array[0..1] of VkAttachmentDescription;
  var References: array[0..1] of VkAttachmentReference;
  var Views: array[0..1] of VkImageView;
  for var Index := 0 to High(FAttachments) do
  begin
    var FormatInfo := Default(VkPhysicalDeviceImageFormatInfo2);
    FormatInfo.sType := VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_IMAGE_FORMAT_INFO_2;
    FormatInfo.format := Formats[Index];
    FormatInfo.&type := VK_IMAGE_TYPE_2D;
    FormatInfo.tiling := VK_IMAGE_TILING_OPTIMAL;
    FormatInfo.usage := Usages[Index] or VK_IMAGE_USAGE_TRANSFER_SRC_BIT or VK_IMAGE_USAGE_TRANSFER_DST_BIT;
    var Properties := Default(VkImageFormatProperties2);
    Properties.sType := VK_STRUCTURE_TYPE_IMAGE_FORMAT_PROPERTIES_2;
    var ViewFormats := Default(VkImageFormatListCreateInfo);
    ViewFormats.sType := VK_STRUCTURE_TYPE_IMAGE_FORMAT_LIST_CREATE_INFO;
    ViewFormats.viewFormatCount := Length(ColorViews);
    ViewFormats.pViewFormats := @ColorViews[0];
    // The RGBA attachment and the packed R32 storage view share one 32-bit image.
    if (Index = 0) and not FAttachmentBlendFailed then
    begin
      var StorageFormat: VkFormatProperties;
      API.vkGetPhysicalDeviceFormatProperties(FCompute.PhysicalDevice, VK_FORMAT_R32_UINT, @StorageFormat);
      if StorageFormat.optimalTilingFeatures and VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT <> 0 then
      begin
        FormatInfo.flags := VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT;
        if FCompute.APIVersion >= VK_API_VERSION_1_2 then
          FormatInfo.pNext := @ViewFormats;
        FormatInfo.usage := FormatInfo.usage or VK_IMAGE_USAGE_STORAGE_BIT;
        if API.vkGetPhysicalDeviceImageFormatProperties2(FCompute.PhysicalDevice, @FormatInfo, @Properties) <> VK_SUCCESS then
        begin
          FormatInfo.flags := 0;
          FormatInfo.pNext := nil;
          FormatInfo.usage := FormatInfo.usage and not VK_IMAGE_USAGE_STORAGE_BIT;
        end;
      end;
    end;
    CheckVulkan(API.vkGetPhysicalDeviceImageFormatProperties2(FCompute.PhysicalDevice, @FormatInfo, @Properties),
      'GameCube EFB attachment format');
    if (Properties.imageFormatProperties.maxExtent.width < GXMaxDrawWidth) or
      (Properties.imageFormatProperties.maxExtent.height < GXMaxDrawHeight) then
      raise EVulkanError.Create('GameCube EFB attachment size unavailable');
    var Target: PGXEFBImage := @FAttachments[Index];
    var Image := Default(VkImageCreateInfo);
    Image.sType := VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO;
    Image.imageType := VK_IMAGE_TYPE_2D;
    Image.format := Formats[Index];
    Image.extent.width := GXMaxDrawWidth;
    Image.extent.height := GXMaxDrawHeight;
    Image.extent.depth := 1;
    Image.mipLevels := 1;
    Image.arrayLayers := 1;
    Image.samples := VK_SAMPLE_COUNT_1_BIT;
    Image.flags := FormatInfo.flags;
    Image.pNext := FormatInfo.pNext;
    Image.usage := FormatInfo.usage;
    CheckVulkan(API.vkCreateImage(Device, @Image, nil, @Target^.Image), 'GameCube EFB attachment image');
    var Requirements: VkMemoryRequirements;
    API.vkGetImageMemoryRequirements(Device, Target^.Image, @Requirements);
    var MemoryType := FCompute.FindMemory(Requirements.memoryTypeBits, 0, [VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT]);
    if MemoryType < 0 then
      raise EVulkanError.Create('GameCube EFB attachment memory unavailable');
    var Memory := Default(VkMemoryAllocateInfo);
    Memory.sType := VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
    Memory.allocationSize := Requirements.size;
    Memory.memoryTypeIndex := MemoryType;
    CheckVulkan(API.vkAllocateMemory(Device, @Memory, nil, @Target^.Memory), 'GameCube EFB attachment memory');
    CheckVulkan(API.vkBindImageMemory(Device, Target^.Image, Target^.Memory, 0), 'GameCube EFB attachment binding');
    var View := Default(VkImageViewCreateInfo);
    View.sType := VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO;
    View.image := Target^.Image;
    View.viewType := VK_IMAGE_VIEW_TYPE_2D;
    View.format := Formats[Index];
    View.subresourceRange.aspectMask := Aspects[Index];
    View.subresourceRange.levelCount := 1;
    View.subresourceRange.layerCount := 1;
    CheckVulkan(API.vkCreateImageView(Device, @View, nil, @Target^.View), 'GameCube EFB attachment view');
    if FormatInfo.flags and VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT <> 0 then
    begin
      View.format := VK_FORMAT_R32_UINT;
      if API.vkCreateImageView(Device, @View, nil, @FAttachmentStorageView) <> VK_SUCCESS then
        FAttachmentStorageView := 0;
    end;
    Views[Index] := Target^.View;
    Descriptions[Index] := Default(VkAttachmentDescription);
    Descriptions[Index].format := Formats[Index];
    Descriptions[Index].samples := VK_SAMPLE_COUNT_1_BIT;
    Descriptions[Index].loadOp := VK_ATTACHMENT_LOAD_OP_LOAD;
    Descriptions[Index].storeOp := VK_ATTACHMENT_STORE_OP_STORE;
    Descriptions[Index].initialLayout := VK_IMAGE_LAYOUT_GENERAL;
    Descriptions[Index].finalLayout := VK_IMAGE_LAYOUT_GENERAL;
    References[Index].attachment := Index;
    References[Index].Layout := VK_IMAGE_LAYOUT_GENERAL;
  end;
  for var HasDepth := False to True do
  begin
    var Subpass := Default(VkSubpassDescription);
    Subpass.pipelineBindPoint := VK_PIPELINE_BIND_POINT_GRAPHICS;
    Subpass.colorAttachmentCount := 1;
    Subpass.pColorAttachments := @References[0];
    if HasDepth then
      Subpass.pDepthStencilAttachment := @References[1];
    var Pass := Default(VkRenderPassCreateInfo);
    Pass.sType := VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO;
    Pass.attachmentCount := 1 + Ord(HasDepth);
    Pass.pAttachments := @Descriptions[0];
    Pass.subpassCount := 1;
    Pass.pSubpasses := @Subpass;
    CheckVulkan(API.vkCreateRenderPass(Device, @Pass, nil, @FAttachmentPass[HasDepth]), 'GameCube EFB attachment pass');
    var Frame := Default(VkFramebufferCreateInfo);
    Frame.sType := VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO;
    Frame.renderPass := FAttachmentPass[HasDepth];
    Frame.attachmentCount := Pass.attachmentCount;
    Frame.pAttachments := @Views[0];
    Frame.width := GXMaxDrawWidth;
    Frame.height := GXMaxDrawHeight;
    Frame.layers := 1;
    CheckVulkan(API.vkCreateFramebuffer(Device, @Frame, nil, @FAttachmentFramebuffer[HasDepth]), 'GameCube EFB framebuffer');
  end;
  FAttachmentDepth := FCompute.CreateBuffer(EFBPlaneBytes, vbkDevice);
end;

procedure TGXVulkanTextures.PrepareAttachments;
begin
  if FAttachmentTransferKernel <> nil then
    Exit;
  PrepareAttachmentImages;
  if FAttachmentStorageView <> 0 then
  try
    FAttachmentTransferKernel := TakeSetupKernel(gsAttachmentImageTransfer, False);
    FAttachmentTransferKernel.BindImage(0, 0, FAttachmentStorageView);
  except
    on E: EVulkanError do
      FreeAndNil(FAttachmentTransferKernel);
  end;
  if FAttachmentTransferKernel = nil then
  begin
    FAttachmentColor := FCompute.CreateBuffer(EFBPlaneBytes, vbkDevice);
    FAttachmentTransferKernel := FCompute.CreateKernel(ShaderCode(gsAttachmentTransfer), 3, SizeOf(TGXAttachmentTransferPush), EntryPoint);
    FAttachmentTransferKernel.Bind(2, FAttachmentColor);
  end;
  FAttachmentTransferKernel.Bind(0, FEFB);
  FAttachmentTransferKernel.Bind(1, FAttachmentDepth);
end;

function AttachmentCopyRegion(const Bounds: TGXVulkanPointBounds; Aspect: Cardinal): VkBufferImageCopy;
begin
  Result := Default(VkBufferImageCopy);
  Result.bufferOffset := (Bounds.Top * GXMaxDrawWidth + Bounds.Left) * SizeOf(Cardinal);
  Result.bufferRowLength := GXMaxDrawWidth;
  Result.imageOffset.x := Bounds.Left;
  Result.imageOffset.y := Bounds.Top;
  Result.imageExtent.width := Bounds.Width;
  Result.imageExtent.height := Bounds.Height;
  Result.imageExtent.depth := 1;
  Result.imageSubresource.aspectMask := Aspect;
  Result.imageSubresource.layerCount := 1;
end;

procedure TGXVulkanTextures.TrackResidentDepth(X, Y, Width, Height: Integer);
begin
  var Changed: ^TGXVulkanPointBounds := @FAttachmentDepthChanges;
  var Right := X + Width;
  var Bottom := Y + Height;
  if Changed^.Width <> 0 then
  begin
    Right := Max(Right, Changed^.Left + Changed^.Width);
    Bottom := Max(Bottom, Changed^.Top + Changed^.Height);
    X := Min(X, Changed^.Left);
    Y := Min(Y, Changed^.Top);
  end;
  Changed^.Left := X;
  Changed^.Top := Y;
  Changed^.Width := Right - X;
  Changed^.Height := Bottom - Y;
end;

procedure TGXVulkanTextures.CopyResidentDepth(ToImage: Boolean);
begin
  // Only depth writes since the last synchronization can differ between the two representations.
  if FAttachmentDepthChanges.Width = 0 then
    Exit;
  FCommands.Barrier(EFBResidentStages or VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT or VK_PIPELINE_STAGE_TRANSFER_BIT,
    EFBResidentReads or EFBResidentWrites or VK_ACCESS_TRANSFER_WRITE_BIT,
    VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_READ_BIT or VK_ACCESS_TRANSFER_WRITE_BIT);
  var Region := AttachmentCopyRegion(FAttachmentDepthChanges, VK_IMAGE_ASPECT_DEPTH_BIT);
  FCommands.CopyTransferImage(FAttachmentDepth, FAttachments[1].Image, Region, ToImage);
  FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
    EFBResidentStages or DeviceShaderStages or VK_PIPELINE_STAGE_TRANSFER_BIT,
    EFBResidentReads or EFBResidentWrites or VK_ACCESS_TRANSFER_READ_BIT);
  FAttachmentDepthChanges.Width := 0;
end;

procedure TGXVulkanTextures.MoveResidentDepth(ToImage: Boolean);
begin
  CopyResidentDepth(ToImage);
  FAttachmentDepthInImage := ToImage;
end;

procedure TGXVulkanTextures.TransferAttachments(const Bounds: TGXVulkanPointBounds; ToAttachments, HasDepth, DepthInImage: Boolean);
begin
  if not FAttachmentInitialized then
  begin
    FCommands.InitTransferImage(FAttachments[0].Image, VK_IMAGE_ASPECT_COLOR_BIT);
    FCommands.InitTransferImage(FAttachments[1].Image, VK_IMAGE_ASPECT_DEPTH_BIT);
    FAttachmentInitialized := True;
  end;
  var Region := AttachmentCopyRegion(Bounds, VK_IMAGE_ASPECT_COLOR_BIT);
  var Push := Default(TGXAttachmentTransferPush);
  Push.Left := Bounds.Left;
  Push.Top := Bounds.Top;
  Push.Width := Bounds.Width;
  Push.Height := Bounds.Height;
  Push.Mode := Ord(ToAttachments);
  var GroupsX := (Bounds.Width + 15) div 16;
  var GroupsY := (Bounds.Height + 7) div 8;
  var CopyColor := not HasDepth or (FAttachmentColor <> nil);
  if ToAttachments and HasDepth then
  begin
    FCommands.Barrier(EFBResidentStages or DeviceShaderStages or VK_PIPELINE_STAGE_TRANSFER_BIT,
      EFBResidentReads or EFBResidentWrites or VK_ACCESS_TRANSFER_WRITE_BIT or VK_ACCESS_TRANSFER_READ_BIT,
      VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT);
    FCommands.Dispatch(FAttachmentTransferKernel, GroupsX, GroupsY, 1, Push, SizeOf(Push));
  end;
  if CopyColor or DepthInImage then
  begin
    FCommands.Barrier(EFBResidentStages or DeviceShaderStages or VK_PIPELINE_STAGE_TRANSFER_BIT,
      EFBResidentReads or EFBResidentWrites or VK_ACCESS_TRANSFER_WRITE_BIT or VK_ACCESS_TRANSFER_READ_BIT,
      VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_READ_BIT or VK_ACCESS_TRANSFER_WRITE_BIT);
    if CopyColor then
    begin
      var Buffer := FEFB;
      if HasDepth then
        Buffer := FAttachmentColor;
      FCommands.CopyTransferImage(Buffer, FAttachments[0].Image, Region, ToAttachments);
    end;
    if DepthInImage then
    begin
      Region.imageSubresource.aspectMask := VK_IMAGE_ASPECT_DEPTH_BIT;
      FCommands.CopyTransferImage(FAttachmentDepth, FAttachments[1].Image, Region, ToAttachments);
    end;
  end;
  if ToAttachments then
    FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT or VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
      VK_ACCESS_TRANSFER_WRITE_BIT or VK_ACCESS_SHADER_WRITE_BIT, EFBResidentStages, EFBResidentReads or EFBResidentWrites)
  else if HasDepth then
  begin
    FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT or EFBResidentStages,
      VK_ACCESS_TRANSFER_WRITE_BIT or EFBResidentWrites, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
      VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT);
    FCommands.Dispatch(FAttachmentTransferKernel, GroupsX, GroupsY, 1, Push, SizeOf(Push));
  end;
end;

function TGXVulkanTextures.AttachmentContains(X, Y, Width, Height: Integer): Boolean;
begin
  Result := (X >= FAttachmentBounds.Left) and (Y >= FAttachmentBounds.Top) and
    (X + Width <= FAttachmentBounds.Left + FAttachmentBounds.Width) and
    (Y + Height <= FAttachmentBounds.Top + FAttachmentBounds.Height);
end;

function TGXVulkanTextures.UploadTouchesAttachments(const Transfer: TGXVulkanEFBTransfer): Boolean;
const
  Pitch = GXMaxDrawWidth * SizeOf(Cardinal);
begin
  if not FAttachmentDirty then
    Exit(False);
  var Right := (FAttachmentBounds.Left + FAttachmentBounds.Width) * SizeOf(Cardinal);
  var Left := FAttachmentBounds.Left * SizeOf(Cardinal);
  var Bottom := FAttachmentBounds.Top + FAttachmentBounds.Height;
  var Region := Transfer.Regions;
  for var Index := 1 to Transfer.RegionCount do
  begin
    var Start := Region.Offset mod EFBPlaneBytes;
    var Limit := Start + Region.Size;
    var Row := Max(FAttachmentBounds.Top, Start div Pitch);
    if Row * Pitch + Right <= Start then
      Inc(Row);
    if (Row < Bottom) and (Row * Pitch + Left < Limit) then
      Exit(True);
    Inc(Region);
  end;
  Result := False;
end;

procedure TGXVulkanTextures.ExtendAttachments(const Bounds: TGXVulkanPointBounds);
var
  Expanded: TGXVulkanPointBounds;
  OldRight, OldBottom, NewRight, NewBottom: Integer;

  procedure UploadStrip(Left, Top, Right, Bottom: Integer);
  begin
    if (Right <= Left) or (Bottom <= Top) then
      Exit;
    var Strip := Default(TGXVulkanPointBounds);
    Strip.Left := Left;
    Strip.Top := Top;
    Strip.Width := Right - Left;
    Strip.Height := Bottom - Top;
    TransferAttachments(Strip, True, FAttachmentHasDepth, FAttachmentDepthInImage);
    if FAttachmentHasDepth and not FAttachmentDepthInImage then
      TrackResidentDepth(Strip.Left, Strip.Top, Strip.Width, Strip.Height);
  end;

begin
  OldRight := FAttachmentBounds.Left + FAttachmentBounds.Width;
  OldBottom := FAttachmentBounds.Top + FAttachmentBounds.Height;
  Expanded := FAttachmentBounds;
  Expanded.Left := Min(Expanded.Left, Bounds.Left);
  Expanded.Top := Min(Expanded.Top, Bounds.Top);
  NewRight := Max(OldRight, Bounds.Left + Bounds.Width);
  NewBottom := Max(OldBottom, Bounds.Top + Bounds.Height);
  Expanded.Width := NewRight - Expanded.Left;
  Expanded.Height := NewBottom - Expanded.Top;
  var AddedArea := Expanded.Width * Expanded.Height - FAttachmentBounds.Width * FAttachmentBounds.Height;
  if AddedArea = 0 then
    Exit;
  if AddedArea > Bounds.Width * Bounds.Height then
  begin
    // Avoid uploading a large gap between unrelated draw regions.
    FlushAttachments;
    Exit;
  end;

  FlushHardwareBatch;
  if FGroupResident then
    RecordSmallDraws;
  // The packed backing is current outside the active rectangle. Bring in just
  // those pixels and preserve the resident color and depth inside it.
  UploadStrip(Expanded.Left, Expanded.Top, NewRight, FAttachmentBounds.Top);
  UploadStrip(Expanded.Left, OldBottom, NewRight, NewBottom);
  UploadStrip(Expanded.Left, FAttachmentBounds.Top, FAttachmentBounds.Left, OldBottom);
  UploadStrip(OldRight, FAttachmentBounds.Top, NewRight, OldBottom);
  FAttachmentBounds := Expanded;
end;

procedure TGXVulkanTextures.FlushAttachments(KeepResident: Boolean);
begin
  if not FAttachmentDirty then
    Exit;
  FlushHardwareBatch;
  if FGroupResident then
    RecordSmallDraws;
  if not FAttachmentShadowValid then
  begin
    if not FCommands.Recording then
      FCommands.Start;
    if FAttachmentDepthInImage then
      CopyResidentDepth(False);
    TransferAttachments(FAttachmentBounds, False, FAttachmentHasDepth, False);
    FCommands.Barrier(DeviceShaderStages or VK_PIPELINE_STAGE_TRANSFER_BIT,
      VK_ACCESS_SHADER_WRITE_BIT or VK_ACCESS_TRANSFER_WRITE_BIT,
      DeviceShaderStages or VK_PIPELINE_STAGE_TRANSFER_BIT,
      VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT or VK_ACCESS_TRANSFER_READ_BIT or VK_ACCESS_TRANSFER_WRITE_BIT);
    FAttachmentShadowValid := True;
  end;
  FAttachmentDirty := KeepResident;
end;

function TGXVulkanTextures.CreateSetupKernel(Kind: TGXShaderKind; Batched: Boolean): TVulkanKernel;
begin
  var Code := ShaderCode(Kind, False, False, False, Batched);
  case Kind of
    gsAttachmentImageTransfer:
      Exit(TVulkanKernel.Create(FCompute, Code, 2, SizeOf(TGXAttachmentTransferPush), [], 1, EntryPoint, 1));
    gsRasterSetup:
      Exit(FCompute.CreateKernel(Code, 2, SizeOf(Integer), [], 2, EntryPoint));
    gsRasterCompact:
      Exit(FCompute.CreateKernel(Code, 2, 0, EntryPoint));
    gsRasterBatchCompact:
      Exit(FCompute.CreateKernel(Code, 3, 0, EntryPoint));
  end;
  if Kind = gsVertexXF then
    Result := FCompute.CreateKernel(Code, 2 + 2 * Ord(Batched), SizeOf(Integer) * Ord(Batched), EntryPoint)
  else
    Result := FCompute.CreateKernel(Code, 3 + 2 * Ord(Batched), SizeOf(Integer), [], 2 - Ord(Batched), EntryPoint);
end;

function TGXVulkanTextures.TakeSetupKernel(Kind: TGXShaderKind; Batched: Boolean): TVulkanKernel;
begin
  if FPipelineCompiler = nil then
    Exit(CreateSetupKernel(Kind, Batched));
  var Job := FPipelineCompiler.RequestKernel(Kind, Batched);
  if Job = nil then
    Exit(nil);
  Result := Job.Kernel;
  Job.Kernel := nil;
end;

function TGXVulkanTextures.PrepareFullXF: Boolean;
begin
  Result := True;
  if FCompactKernel <> nil then
    Exit;
  if FPipelineCompiler <> nil then
  begin
    // Submit independent steps together instead of waiting for each
    // preceding draw to discover the next missing kernel.
    FPipelineCompiler.QueueVertexSetup;
    if FAttachmentRequested and not FHardwareBatchReady and (FDisplay <> nil) and
      FPipelineCompiler.KernelPending(gsRasterBatchCompact) then
      Exit(False);
    if FPipelineCompiler.RequestKernel(gsRasterCompact, False) = nil then
      Exit(False);
  end;
  try
    PrepareHardwareBatch;
  except
    on E: EVulkanError do
    begin
      FreeAndNil(FBatchCompactKernel);
      FreeAndNil(FHardwarePlanBuffer);
      FreeAndNil(FHardwareIndices);
      FreeAndNil(FHardwareParams);
      FreeAndNil(FHardwareCoordinates);
      FreeAndNil(FHardwareDrawData);
    end;
  end;
  if FPipelineCompiler <> nil then
  begin
    var XF := FPipelineCompiler.RequestKernel(gsVertexXF, False);
    var Clip := FPipelineCompiler.RequestKernel(gsRasterClip, False);
    if (XF = nil) or (Clip = nil) then
      Exit(False);
  end;
  try
    {$IFNDEF GC_DISABLE_GX_BATCH_PREP}
    if FHardwareBatchReady and (FPipelineCompiler <> nil) then
    begin
      var BatchXF := FPipelineCompiler.RequestKernel(gsVertexXF, True);
      var BatchClip := FPipelineCompiler.RequestKernel(gsRasterClip, True);
      if (BatchXF = nil) or (BatchClip = nil) then
        Exit(False);
    end;
    {$ENDIF}
    PrepareBatchGeometry;
  except
    on E: EVulkanError do
    begin
      FreeAndNil(FBatchClipKernel);
      FreeAndNil(FBatchXFKernel);
      FreeAndNil(FBatchClipVertices);
      FreeAndNil(FBatchInput);
    end;
  end;
  var Sets := 1 + Ord(FHardwareBatchReady);
  FClipVertices := FCompute.CreateBuffer(GXMaxDrawCoordinateCount * SizeOf(Integer), vbkDevice);
  FXFKernel := TakeSetupKernel(gsVertexXF, False);
  FXFKernel.Bind(0, FRasterSetupInput);
  FXFKernel.Bind(1, FClipVertices);
  FClipKernel := TakeSetupKernel(gsRasterClip, False);
  FCompactKernel := TakeSetupKernel(gsRasterCompact, False);
  FCompactKernel.Bind(0, FRasterSetupInput);
  FCompactKernel.Bind(1, FDeviceCoordinates);
  for var Index := 0 to Sets - 1 do
  begin
    var Buffer := FDeviceCoordinates;
    if Index <> 0 then
      Buffer := FHardwareCoordinates;
    FClipKernel.Bind(Index, 0, FRasterSetupInput);
    FClipKernel.Bind(Index, 1, FClipVertices);
    FClipKernel.Bind(Index, 2, Buffer);
  end;
end;

function TGXVulkanTextures.DeviceShaderStages: Cardinal;
begin
  Result := VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT;
  if FCompute.Graphics then
    Result := Result or VK_PIPELINE_STAGE_VERTEX_SHADER_BIT or VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT;
end;

function TGXVulkanTextures.DrawPoints(const RAM: TGameCubeRAM; var Draw: TGXVulkanPointDraw; const Bounds: TGXVulkanPointBounds; FragmentCount: Integer; const Coordinates: array of Integer; var Pixels: TArray<Cardinal>; EFBWrite: PGXVulkanEFBWrite; ExtraCoordinateCount: Integer; const TLUT: TBytes; Primitive: UInt64; GeometryGroups: Integer; GeometryFog: Boolean; GeometryVertices: Integer; GeometrySetup: Boolean; XFVertexCount: Integer; XFInput: PGXXFInput): Boolean;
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

  function AddUpload(SourceBytes: Integer; Address: Cardinal; Size: Integer; IsPalette: Boolean; out Slot: Cardinal): Boolean;
  begin
    for var Index := 0 to UploadCount - 1 do
      if (Uploads[Index].Address = Address) and (Uploads[Index].Size = Size) and (Uploads[Index].IsPalette = IsPalette) then
      begin
        Slot := Index;
        Exit(True);
      end;
    if (Size <= 0) or (UInt64(Address) + Cardinal(Size) > UInt64(SourceBytes)) or (Size > UploadLimit - EndOffset) then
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
  var HardwareRaster := GeometryVertices <> 0;
  var FullXF := XFVertexCount <> 0;
  if FullXF and ((XFVertexCount < 1) or not GeometrySetup or FFullXFFailed) then
    Exit(False);
  if GeometrySetup and (not HardwareRaster or FRasterSetupFailed) then
    Exit(False);
  var Geometry := (GeometryGroups <> 0) or HardwareRaster;
  if HardwareRaster and ((GeometryVertices < 0) or (GeometryVertices mod 3 <> 0)) then
    Exit(False);
  if HardwareRaster and (FRasterFailed or not FCompute.Graphics or
    (FCompute.Properties.limits.subPixelPrecisionBits < 4) or
    (FCompute.Properties.limits.standardSampleLocations = 0)) then
  begin
    if not GeometrySetup then
      Exit(False);
    HardwareRaster := False;
  end;
  if Geometry and ((EFBWrite = nil) or (GeometryGroups < 0) or (GeometryGroups > GXGeometryMaxTiles)) then
    Exit(False);
  var NativeAttachment := EFBAttachmentUnavailable;
  if HardwareRaster and FAttachmentRequested and not FAttachmentFailed and
    (Bounds.Left >= 0) and (Bounds.Left <= GXMaxDrawWidth - Bounds.Width) and
    (Bounds.Top >= 0) and (Bounds.Top <= GXMaxDrawHeight - Bounds.Height) then
    NativeAttachment := GXNativeAttachmentDepthRule(EFBWrite^);
  if HardwareRaster and not FCompute.Features.PixelInterlock and (NativeAttachment < 0) then
  begin
    if not GeometrySetup then
      Exit(False);
    HardwareRaster := False;
  end;
  var ComputeSetup := GeometrySetup and not HardwareRaster;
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
  if XFInput <> nil then
  begin
    if not FullXF or (Length(Coordinates) < GXXFInputHeaderWords) or
      (XFInput^.Registers = nil) or (XFInput^.Vertices = nil) or
      (CoordinateCount <> GXXFInputHeaderWords + GXXFRegisterCount +
      Int64(XFVertexCount) * (SizeOf(TGXRawVertex) div SizeOf(Integer))) then
      Exit(False);
  end
  else if CoordinateCount > Length(Coordinates) then
    Exit(False);
  var Input: TGXXFInput;
  var IndexWord := -1;
  if FullXF then
  begin
    if (CoordinateCount <= GXXFInputHeaderWords + GXXFRegisterCount) or
      (Coordinates[GXXFInputVertexCountWord] <> XFVertexCount) then
      Exit(False);
    if XFInput <> nil then
      Input := XFInput^
    else
    begin
      Input.Registers := @Coordinates[GXXFInputHeaderWords];
      Input.Vertices := @Coordinates[GXXFInputHeaderWords + GXXFRegisterCount];
    end;
    var Triangles := Coordinates[20];
    var Stride := Coordinates[0];
    if (Triangles <= 0) or (Triangles > GXMaxDrawCoordinateCount) or (Stride < 44) or
      (Stride > GXMaxDrawCoordinateCount) or (Int64(Triangles) * 3 <> GeometryVertices) then
      Exit(False);
    var Records := Int64(Triangles) * GXClipFanSlots;
    var Start := GXGeometryHeaderWords + Records * Stride + Triangles;
    if (Start >= GXDrawIndirectOffset) or (Start + Records * 3 > GXDrawIndirectOffset) then
      Exit(False);
    IndexWord := Integer(Start);
  end;
  SamplerCount := Bounds.StageCount;
  if Draw.IndirectMode <> 0 then
    SamplerCount := GXPointSamplers;
  UploadCount := 0;
  EndOffset := 0;
  UploadLimit := HostTextureBudget;
  if EFBWrite <> nil then
    UploadLimit := DeviceTextureBudget;
  var GeometryMip := False;
  var HasMip := False;
  var HasDynamicMip := False;
  if EFBWrite <> nil then
  begin
    var ZTexture := EFBWrite.State.ZTextureControl;
    if (ZTexture <> 0) and (((ZTexture and 3) in [0, 3]) or ((ZTexture shr 2 and 3) = 3) or
      (ZTexture shr 4 > Cardinal(Bounds.StageCount)) or (not Geometry and
      ((EFBWrite.State.DepthMode and 1 = 0) or (EFBWrite.State.EarlyDepth <> 0)))) then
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
    var GeometryLOD := Geometry and (Stage.Flags and GXPointGeometryLOD <> 0);
    GeometryMip := GeometryMip or GeometryLOD;
    HasMip := HasMip or (not GeometryLOD and not dynamic and (Stage.WrapModes shr GXPointMipLevelShift <> 0));
    var Format := Stage.Flags shr GXPointTextureFormatShift and 15;
    var Height := TileHeight[Format];
    if Height = 0 then
      Exit(False);
    var TileBytes := 32 shl Ord(Format = 6);
    var Size := ((Stage.Height + Height - 1) div Height) * Stage.TilesPerRow * TileBytes;
    if GeometryLOD then
    begin
      if Stage.OriginT < Size then
        Exit(False);
      Size := Stage.OriginT;
    end
    else if dynamic then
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
    if not AddUpload(RAM.Size, Stage.Source, Size, False, Slot) then
      Exit(False);
    Stage.Source := Slot;
    if Format in [8..10] then
    begin
      var Entries := Integer(Stage.PaletteInfo shr 2);
      if (Entries > PaletteEntries[Format]) or Odd(Entries) then
        Exit(False);
      if (Entries <> 0) and (Stage.PaletteInfo and 3 <> 3) then
      begin
        if not AddUpload(Length(TLUT), Stage.PaletteSource, Entries * SizeOf(Word), True, Slot) then
          Exit(False);
        Stage.PaletteSource := Slot + 1;
        Continue;
      end;
    end;
    Stage.PaletteSource := 0;
  end;
  if (HasMip or HasDynamicMip) and ((EFBWrite = nil) or (Draw.IndirectMode <> 0)) then
    Exit(False);
  var GeometryKind: TGXGeometryShaderKind := gsGeometry;
  if Geometry then
  begin
    var Indirect := Ord(Draw.IndirectMode <> 0);
    if EFBWrite.State.ZTextureControl <> 0 then
    begin
      var ZKind := gsGeometryZ;
      if GeometryFog then
        ZKind := gsGeometryFogZ;
      GeometryKind := TGXGeometryShaderKind(Ord(ZKind) + Ord(GeometryMip) + 2 * Indirect);
    end
    else
      GeometryKind := TGXGeometryShaderKind(Ord(gsGeometry) + Ord(GeometryMip) + 2 * Ord(GeometryFog) + 4 * Indirect);
    if not HardwareRaster and FGeometryFailed[GeometryKind] then
      Exit(False);
  end;
  if (HasDynamicMip and FDynamicMipFailed) or (HasMip and not HasDynamicMip and FMipFailed) then
    Exit(False);
  if FMemoryCopyCount <> 0 then
    for var Index := 0 to UploadCount - 1 do
      if not Uploads[Index].IsPalette and
        FPendingMemoryCopy^.Intersects(Uploads[Index].Address, Uploads[Index].Size) and
        ((EFBWrite = nil) or not CanUseTextureCopy(Uploads[Index].Address, Uploads[Index].Size)) then
        ResolveMemoryCopy(Uploads[Index].Address, Uploads[Index].Size);
  if not Geometry and (FDrawKernel = nil) then
  begin
    FDrawKernel := TakeDrawKernel(gsRaster, False);
    if FDrawKernel = nil then
      Exit(False);
    FDrawInput := FCompute.CreateBuffer(SizeOf(Draw), vbkUpload);
    FDrawKernel.Bind(0, FInput);
    FDrawKernel.Bind(1, FOutput);
    FDrawKernel.Bind(2, FDrawInput);
    FDrawKernel.Bind(3, FDrawInput);
    // The raw-color path leaves the EFB descriptor unused.
    FDrawKernel.Bind(4, FOutput);
    if FEFB <> nil then
      BindPointDeviceSet;
  end;
  var DrawBytes := Integer(NativeUInt(@Draw.Spans[0]) - NativeUInt(@Draw));
  if not Geometry then
    Inc(DrawBytes, Bounds.Height * SizeOf(TGXVulkanSpan));
  var AxisOffset := Integer(NativeUInt(@Draw.Axes[0]) - NativeUInt(@Draw));
  var AxisBytes := Draw.AxisCount * SizeOf(Integer);
  var CoordinateBytes := CoordinateCount * SizeOf(Integer);
  var Push := Default(TPointPush);
  Push.Bounds := Bounds;
  if EFBWrite <> nil then
  begin
    if FDeviceEFBFailed then
      raise EVulkanError.Create('GameCube Vulkan EFB data is unavailable after a submission failure');
    PrepareDeviceEFB;

    if FGeometryPending then
      FinishGeometryPrep
    else if not FGeometryPrimed and Geometry then
    begin
      FGeometryPrimed := True;
      if not HardwareRaster and (GeometryKind = gsGeometry) then
        PrimeGeometry;
    end;
    // Keep ownership on the CPU until the first GPU draw can also be
    // resolved or copied to XFB without compiling on the presenting thread.
    if (FDisplay <> nil) and (FBlitKernel = nil) and (FPipelineCompiler <> nil) and
      FPipelineCompiler.KernelPending(gsEFBTransfer) then
      Exit(False);
    var Kernel := FDrawKernel;
    var ResidentDraw := False;
    var UsesMip := HasMip or HasDynamicMip;
    var RasterKind := gsRaster;
    if Geometry then
      RasterKind := GeometryKind
    else if Draw.IndirectMode <> 0 then
      RasterKind := gsIndirect
    else if HasDynamicMip then
      RasterKind := gsDynamicMip
    else if HasMip then
      RasterKind := gsMip;
    var SpanRaster := not Geometry and FCompute.Graphics and FCompute.Features.FragmentStores and
      (not FCompute.Features.PixelInterlock or not FCompute.Features.Float64 or not FCompute.Features.Int64) and
      ((Bounds.StageCount = 0) or (EFBWrite.State.ColorMask <> 0) or (EFBWrite.State.ZTextureControl <> 0)) and
      (Bounds.Left >= 0) and (Bounds.Left <= GXMaxDrawWidth - Bounds.Width) and
      (Bounds.Top >= 0) and (Bounds.Top <= GXMaxDrawHeight - Bounds.Height) and PrepareSpanPipeline(RasterKind);
    var SmallDraw := not Geometry and not SpanRaster and (Draw.IndirectMode = 0) and (EFBWrite.Upload.RegionCount = 0) and
      (EFBWrite.State.TrackBounds = 0) and (Bounds.Width <= 64) and (Bounds.Height <= 64) and
      (Bounds.Width * Bounds.Height <= 2048) and (CoordinateCount <= GXSmallCoordinateLimit) and
      not FGroupFailed[UsesMip, False];
    var PreparedTriangles := HardwareRaster and not GeometrySetup and (CoordinateCount >= GXGeometryHeaderWords) and
      (Coordinates[0] >= 44) and (GeometryVertices mod 3 = 0) and
      (Int64(GXGeometryHeaderWords) + Int64(GeometryVertices div 3) * Coordinates[0] = CoordinateCount);
    // Prepared triangles have a tiled fallback. Request only the indexed
    // pipeline when the packet fits, including the first draw in the arena.
    var BatchOnly := PreparedTriangles and FAttachmentRequested and not FHardwareBatchFailed[False] and
      (FCompute.Properties.limits.maxStorageBufferRange >= GXHardwareCoordinateWords * SizeOf(Integer)) and
      (CoordinateCount < GXHardwareCoordinateWords) and (GeometryVertices <= GXHardwareIndexWords);
    {$IFDEF GC_DISABLE_GX_RASTER_BATCH}
    BatchOnly := False;
    {$ENDIF}
    var AttachmentDepthRule := -1;
    if HardwareRaster then
    begin
      try
        PrepareRasterResources;
        var State := EFBWrite.State;
        if FAttachmentRequested and not FAttachmentFailed and
          (Bounds.Left >= 0) and (Bounds.Left <= GXMaxDrawWidth - Bounds.Width) and
          (Bounds.Top >= 0) and (Bounds.Top <= GXMaxDrawHeight - Bounds.Height) then
        begin
          if NativeAttachment >= 0 then
            AttachmentDepthRule := NativeAttachment
          else if FCompute.Features.PixelInterlock and not FAttachmentBlendFailed and (State.PixelFormat <= 1) and
            ((State.TrackBounds <> 0) or (State.ZTextureControl <> 0) or
            ((State.PixelFormat = 1) and (State.BlendMode and 1 <> 0))) then
            AttachmentDepthRule := EFBAttachmentProgrammable;
          BatchOnly := BatchOnly and (AttachmentDepthRule <> EFBAttachmentProgrammable);
          if (AttachmentDepthRule >= 0) and not BatchOnly then
          try
            if not PrepareRasterPipeline(GeometryKind, AttachmentDepthRule) then
              Exit(False);
          except
            on E: EVulkanError do
            begin
              if AttachmentDepthRule = EFBAttachmentProgrammable then
                FAttachmentBlendFailed := True
              else
                FAttachmentFailed := True;
              AttachmentDepthRule := -1;
            end;
          end;
        end;
        if AttachmentDepthRule < 0 then
        begin
          if not FCompute.Features.PixelInterlock then
            Exit(False);
          BatchOnly := BatchOnly and not FBufferBatchFailed and (EFBWrite.State.TrackBounds = 0);
          if not BatchOnly and not PrepareRasterPipeline(GeometryKind) then
            Exit(False);
        end;
      except
        on E: EVulkanError do
        begin
          FRasterFailed := True;
          Exit(False);
        end;
      end;
    end
    else if not SpanRaster then
    begin
      var Kind := RasterKind;
      if FAttachmentDirty and (FAttachmentStorageView <> 0) and
        (FAttachmentHasDepth or (EFBWrite.State.DepthMode and 1 = 0)) and
        AttachmentContains(Bounds.Left, Bounds.Top, Bounds.Width, Bounds.Height) and
        not UploadTouchesAttachments(EFBWrite.Upload) and not FResidentDrawFailed[Kind] then
      try
        if PrepareDeviceKernel(FResidentDrawKernels[Kind], Kind, True) then
        begin
          Kernel := FResidentDrawKernels[Kind];
          ResidentDraw := True;
        end;
      except
        on E: EVulkanError do
          FResidentDrawFailed[Kind] := True;
      end;

      if not ResidentDraw then
        case Kind of
          gsRaster:
            Kernel.ActiveSet := 1;
          gsIndirect:
            begin
              if not PrepareDeviceKernel(FIndirectKernel, gsIndirect) then
                Exit(False);
              Kernel := FIndirectKernel;
            end;
          gsDynamicMip:
            begin
              PrepareDynamicMip;
              if FDynamicMipFailed or (FDynamicMipKernel = nil) then
                Exit(False);
              Kernel := FDynamicMipKernel;
            end;
          gsMip:
            begin
              try
                if not PrepareDeviceKernel(FMipKernel, gsMip) then
                  Exit(False);
              except
                on E: EVulkanError do
                begin
                  FMipFailed := True;
                  Exit(False);
                end;
              end;
              Kernel := FMipKernel;
            end;
        else
          begin
            try
              if not PrepareDeviceKernel(FGeometryKernels[GeometryKind], GeometryKind) then
                Exit(False);
            except
              on E: EVulkanError do
              begin
                FGeometryFailed[GeometryKind] := True;
                Exit(False);
              end;
            end;
            Kernel := FGeometryKernels[GeometryKind];
          end;
        end;
    end;

    if GeometrySetup then
    begin
      try
        if FRasterSetupInput = nil then
          FRasterSetupInput := FCompute.CreateBuffer(GXMaxDrawCoordinateCount * SizeOf(Integer), vbkDevice);
        if FullXF then
        begin
          if not PrepareFullXF then
            Exit(False);
        end
        else if FRasterSetup = nil then
        begin
          FRasterSetup := TakeSetupKernel(gsRasterSetup, False);
          if FRasterSetup = nil then
            Exit(False);
          FRasterSetup.Bind(0, FRasterSetupInput);
          FRasterSetup.Bind(1, FDeviceCoordinates);
          FRasterSetup.ActiveSet := 1;
          FRasterSetup.Bind(0, FRasterSetupInput);
          FRasterSetup.ActiveSet := 0;
        end;
      except
        on E: EVulkanError do
        begin
          if FullXF then
            FFullXFFailed := True
          else
            FRasterSetupFailed := True;
          Exit(False);
        end;
      end;
    end;
    if not FCommands.Recording then
      // Hardware draws and larger tiled draws are worth encoding on the worker.
      // Short batches often end at an immediate readback and can be recorded here.
      FCommands.Start(HardwareRaster or SpanRaster or (GeometryGroups >= 64));
    // Keep an attachment region resident across compatible draws. Legacy draws
    // and CPU uploads must see the latest contents in the shared EFB buffer.
    if FAttachmentDirty and not ResidentDraw then
    begin
      if (AttachmentDepthRule < 0) or ((EFBWrite.State.DepthMode and 1 <> 0) and not FAttachmentHasDepth) or
        ((EFBWrite.Upload.RegionCount <> 0) and
        (not AttachmentContains(Bounds.Left, Bounds.Top, Bounds.Width, Bounds.Height) or
        UploadTouchesAttachments(EFBWrite.Upload))) then
        FlushAttachments
      else
        ExtendAttachments(Bounds);
    end;
    var SetupTriangles := HardwareRaster and GeometrySetup and not FullXF;
    var ProgrammableBatch := AttachmentDepthRule = EFBAttachmentProgrammable;
    // The fragment shader orders overlapping pixels with ordered interlock.
    // Keep counters and bounding-box side effects on the individual path.
    var BufferBatch := (FullXF or PreparedTriangles) and (AttachmentDepthRule < 0) and FCompute.Features.PixelInterlock and
      (PreparedTriangles or (FBatchClipKernel <> nil)) and not FBufferBatchFailed and (EFBWrite.State.TrackBounds = 0);
    var BatchRaster := (FullXF or PreparedTriangles or SetupTriangles) and not FHardwareBatchFailed[ProgrammableBatch] and
      (not ProgrammableBatch or FProgrammableBatchRequested) and ((AttachmentDepthRule >= 0) or BufferBatch);
    if BatchRaster then
    try
      if not FHardwareBatchReady and (PreparedTriangles or SetupTriangles) and
        ((FPipelineCompiler = nil) or (FPipelineCompiler.RequestKernel(gsRasterBatchCompact, False) <> nil)) then
        PrepareHardwareBatch;
      BatchRaster := FHardwareBatchReady;
      if BatchRaster then
      begin
        BatchRaster := PrepareRasterPipeline(GeometryKind, AttachmentDepthRule, True);
        if SetupTriangles and not FRasterSetupBatchBound then
        begin
          FRasterSetup.ActiveSet := 1;
          FRasterSetup.Bind(1, FHardwareCoordinates);
          FRasterSetup.ActiveSet := 0;
          FRasterSetupBatchBound := True;
        end;
      end;
    except
      on E: EVulkanError do
      begin
        if BufferBatch then
          FBufferBatchFailed := True
        else
          FHardwareBatchFailed[ProgrammableBatch] := True;
        BatchRaster := False;
      end;
    end;
    var ClipTriangles := GeometryVertices div 3;
    var IndexWords := 0;
    var CoordinateWords := 0;
    if BatchRaster then
    begin
      if PreparedTriangles then
      begin
        IndexWords := GeometryVertices;
        CoordinateWords := CoordinateCount;
      end
      else if SetupTriangles then
      begin
        IndexWords := GeometryVertices;
        CoordinateWords := GXGeometryHeaderWords + ClipTriangles * Coordinates[0];
      end
      else
      begin
        IndexWords := ClipTriangles * GXClipFanSlots * 3;
        CoordinateWords := GXGeometryHeaderWords + ClipTriangles * (GXClipFanSlots * Coordinates[0] + 1);
      end;
      BatchRaster := (CoordinateWords < GXHardwareCoordinateWords) and (IndexWords <= GXHardwareIndexWords);
    end;
    if BatchOnly and not BatchRaster then
      Exit(False); // No texture offsets or EFB uploads have been committed yet.
    var BatchGeometry := BatchRaster and FullXF and (FBatchClipKernel <> nil);
    var DirectMode: ShortInt := -1;
    // The indirect quad Z-fog shader expands all taps. Use indexed triangle
    // records for this variant to avoid a long synchronous driver compile.
    if FDirectRequested and BatchGeometry and not ProgrammableBatch and not BufferBatch and
      not (GeometryKind in [gsGeometryIndirectFogZ, gsGeometryIndirectFogZMip]) and
      (Coordinates[21] in [$80, $88, $90, $98, $A0]) then
    begin
      var Mask := Coordinates[32];
      const VaryingWords: Cardinal = GXDirectVaryingGroups * 4 + 2;
      DirectMode := 1;
      if (Mask and (Mask - 1) = 0) and not FDirectFailed and
        (FCompute.Properties.limits.maxVertexOutputComponents >= VaryingWords + 4) and
        (FCompute.Properties.limits.maxFragmentInputComponents >= VaryingWords) then
        DirectMode := 0;
    end;
    // A programmable image and a storage-buffer draw share a render pass
    // handle, but not the EFB backing. Do not mix them or cross a CPU upload.
    if not BatchRaster or (BufferBatch and (EFBWrite.Upload.RegionCount <> 0)) or
      ((FHardwareBatchCount <> 0) and ((FHardwareTev[0].DepthRule < 0) <> BufferBatch)) or
      not CanQueueHardwareDraw(EFBWrite.State.DepthMode and 1 <> 0,
        ProgrammableBatch or BufferBatch, CoordinateWords, IndexWords) or
      (BatchGeometry and ((CoordinateCount > GXHardwareInputWords - FBatchInputCount) or
      (XFVertexCount * GXXFClipVertexWords > GXHardwareInputWords - FBatchClipCount))) then
      FlushHardwareBatch;
    // Reserve room for every source before assigning offsets for this draw.
    if (FDeviceTextureCount + UploadCount > Length(FDeviceTextures)) or
      (FDeviceTextureBytes + EndOffset > DeviceTextureBudget) then
    begin
      FDeviceTextureCount := 0;
      FDeviceTextureBytes := 0;
      FillChar(FDeviceTextureSlots, SizeOf(FDeviceTextureSlots), 0);
    end;
    var TextureBytes := 0;
    for var Index := 0 to UploadCount - 1 do
      if Uploads[Index].IsPalette then
        Uploads[Index].Offset := CacheDeviceTexture(TLUT, Uploads[Index].Address, Uploads[Index].Size, True, Primitive, TextureBytes)
      else
        Uploads[Index].Offset := CacheDeviceTexture(RAM, Uploads[Index].Address, Uploads[Index].Size, False, Primitive, TextureBytes);
    SetTextureOffsets(Draw);
    Push.EFB := EFBWrite.State;
    if ComputeSetup then
      Push.EFB.FragmentDepthOffset := Cardinal(ClipTriangles) or (Cardinal(Ord(FullXF)) shl 31);
    if SmallDraw then
    begin
      QueueSmallDraw(Draw, Push, DrawBytes, AxisBytes, Coordinates, CoordinateCount, Kernel, UsesMip, ResidentDraw);
      Inc(FDrawBatchSize, TextureBytes + CoordinateBytes + DrawBytes + AxisBytes + SizeOf(TGroupedPoint));
      Inc(FDrawBatchCount);
      if (FDrawBatchCount >= GXDrawBatchLimit) or (FDrawBatchSize >= GXDrawUploadBudget) then
        SubmitFullBatch;
      Exit(True);
    end;

    RecordSmallDraws;
    // Prepared packets write disjoint coordinate ranges and use no XF
    // scratch. FlushHardwareBatch publishes all transfers in one barrier.
    var BatchUpload := BatchGeometry or (BatchRaster and PreparedTriangles);
    if (FHardwareBatchCount <> 0) and not BatchUpload then
    begin
      // The per-packet path reuses its XF and clip scratch.
      FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
        VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT,
        VK_PIPELINE_STAGE_TRANSFER_BIT or VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
        VK_ACCESS_TRANSFER_WRITE_BIT or VK_ACCESS_SHADER_WRITE_BIT);
    end
    else if FHardwareBatchCount = 0 then
    begin
      // Before reusing the arena, an earlier draw may still be reading it.
      FCommands.Barrier(DeviceShaderStages or VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT or VK_PIPELINE_STAGE_VERTEX_INPUT_BIT,
        VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT or VK_ACCESS_INDIRECT_COMMAND_READ_BIT or VK_ACCESS_INDEX_READ_BIT,
        VK_PIPELINE_STAGE_TRANSFER_BIT or VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
        VK_ACCESS_TRANSFER_WRITE_BIT or VK_ACCESS_SHADER_WRITE_BIT);
    end;
    var Slot := -1;
    var CoordinateBase := 0;
    var DrawData := FDeviceDraw;
    var DrawOffset := 0;
    if BatchRaster then
    begin
      Slot := FHardwareBatchCount;
      DrawData := FHardwareDrawData;
      DrawOffset := Slot * SizeOf(TGXVulkanPointDraw);
      CoordinateBase := FHardwareCoordinateCount + 1; // Word zero identifies an indexed stream.
      FHardwarePlan[Slot] := Default(TRasterBatchEntry);
      if PreparedTriangles or SetupTriangles then
        FHardwarePlan[Slot].HeaderBase := -1;
      FHardwarePlan[Slot].Triangles := ClipTriangles;
      FHardwarePlan[Slot].ClipFlagWord := -1;
      FHardwarePlan[Slot].DirectIndexBase := -1;
      FHardwarePlan[Slot].Stride := Coordinates[0];
      FHardwarePlan[Slot].CoordinateBase := CoordinateBase;
      FHardwarePlan[Slot].IndexBase := FHardwareIndexCount;
      FHardwarePointParams[Slot].CoordinateBase := CoordinateBase;
      Inc(FHardwareCoordinateCount, CoordinateWords);
      Inc(FHardwareIndexCount, IndexWords);
    end;
    if BatchGeometry then
      QueueBatchGeometry(Slot, Coordinates, CoordinateCount, XFVertexCount, Input)
    else if BatchRaster and PreparedTriangles then
      UpdateDeviceBuffer(FHardwareCoordinates, CoordinateBase * SizeOf(Integer), Coordinates[0], CoordinateBytes)
    else if FullXF then
    begin
      var HeaderBytes := GXXFInputHeaderWords * SizeOf(Integer);
      var XFBytes := SizeOf(FXFInputShadow);
      var VertexOffset := HeaderBytes + XFBytes;
      UpdateDeviceBuffer(FRasterSetupInput, 0, Coordinates[0], HeaderBytes);
      if not FXFInputValid or not CompareMem(@FXFInputShadow[0], Input.Registers, XFBytes) then
      begin
        UpdateDeviceBuffer(FRasterSetupInput, HeaderBytes, Input.Registers^, XFBytes);
        Move(Input.Registers^, FXFInputShadow[0], XFBytes);
        FXFInputValid := True;
      end;
      UpdateDeviceBuffer(FRasterSetupInput, VertexOffset, Input.Vertices^,
        CoordinateBytes - VertexOffset);
    end
    else if GeometrySetup then
    begin
      UpdateDeviceBuffer(FRasterSetupInput, 0, Coordinates[0], CoordinateBytes);
      FXFInputValid := False;
    end
    else if CoordinateBytes <> 0 then
      UpdateDeviceBuffer(FDeviceCoordinates, 0, Coordinates[0], CoordinateBytes);
    UpdateDeviceBuffer(DrawData, DrawOffset, Draw, DrawBytes);
    if AxisBytes <> 0 then
      UpdateDeviceBuffer(DrawData, DrawOffset + AxisOffset, Draw.Axes[0], AxisBytes);
    var EFBBytes := UploadEFB(EFBWrite.Upload);
    if (EFBWrite.State.TrackBounds and GXTrackPixelMetrics <> 0) and not FPixelMetricsPending then
    begin
      FCommands.Barrier(DeviceShaderStages, VK_ACCESS_SHADER_WRITE_BIT,
        VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT);
      FCommands.Fill(FEFB, PixelMetricOffset, PixelMetricBytes, 0);
      FPixelMetricsPending := True;
    end;
    if (EFBWrite.State.TrackBounds and GXTrackBounds <> 0) and not FDeviceBoundsPending then
    begin
      FCommands.Fill(FEFB, 2 * EFBPlaneBytes, BoundsBytes, 0);
      FDeviceBoundsPending := True;
    end;
    Inc(FDrawBatchSize, EFBBytes + TextureBytes + CoordinateBytes + DrawBytes + AxisBytes);

    if not BatchUpload then
    begin
      var DestinationStages := Cardinal(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT);
      if HardwareRaster or SpanRaster then
        DestinationStages := DeviceShaderStages;
      FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT or DeviceShaderStages,
        VK_ACCESS_TRANSFER_WRITE_BIT or VK_ACCESS_SHADER_WRITE_BIT,
        DestinationStages, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT);
      if FullXF then
      begin
        FClipKernel.ActiveSet := Ord(BatchRaster);
        FCommands.Dispatch(FXFKernel, (XFVertexCount + 63) div 64, 1, 1);
        FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT,
          VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT);
        FCommands.Dispatch(FClipKernel, (ClipTriangles + 31) div 32, 1, 1, CoordinateBase, SizeOf(CoordinateBase));
        if ComputeSetup then
          FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT,
            VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT)
        else if not BatchRaster then
        begin
          FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT,
            VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT);
          FCommands.Dispatch(FCompactKernel, 1, 1, 1);
          FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT,
            VK_PIPELINE_STAGE_VERTEX_SHADER_BIT or VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT or VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT or
            VK_PIPELINE_STAGE_VERTEX_INPUT_BIT,
            VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_INDIRECT_COMMAND_READ_BIT or VK_ACCESS_INDEX_READ_BIT);
        end;
      end
      else if GeometrySetup then
      begin
        FRasterSetup.ActiveSet := Ord(BatchRaster);
        FCommands.Dispatch(FRasterSetup, (GeometryVertices div 3 + 63) div 64, 1, 1, CoordinateBase, SizeOf(CoordinateBase));
        FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT,
          DestinationStages, VK_ACCESS_SHADER_READ_BIT);
      end;
    end;
    if HardwareRaster then
    begin
      var Tev := Default(TGXTevProgram);
      if FTevEnabled then
      begin
        Tev.Count := Bounds.StageCount;
        for var Stage := 0 to Bounds.StageCount - 1 do
        begin
          Tev.Stages[Stage].ColorOp := Draw.Stages[Stage].ColorOp;
          Tev.Stages[Stage].AlphaOp := Draw.Stages[Stage].AlphaOp;
          Tev.Stages[Stage].Flags := Draw.Stages[Stage].Flags;
        end;
      end;
      RecordRaster(GeometryKind, GeometryVertices, Push, Bounds, AttachmentDepthRule, Slot, IndexWord, Tev, DirectMode);
    end
    else if SpanRaster then
      RecordSpan(RasterKind, Push, Bounds)
    else
    begin
      if ResidentDraw then
        BeginResidentDispatch(EFBWrite.State.DepthMode and 1 <> 0);
      if Geometry and not ComputeSetup then
        FCommands.Dispatch(Kernel, GeometryGroups, 1, 1, Push, SizeOf(Push))
      else
        FCommands.Dispatch(Kernel, (Bounds.Width + 15) div 16, (Bounds.Height + 7) div 8, 1, Push, SizeOf(Push));
      if ResidentDraw then
      begin
        if EFBWrite.State.DepthMode and 17 = 17 then
          TrackResidentDepth(Bounds.Left, Bounds.Top, Bounds.Width, Bounds.Height);
        EndResidentDispatch;
      end;
    end;
    Inc(FDrawBatchCount);
    if BatchRaster then
      Inc(FDrawBatchSize, SizeOf(TGroupedPoint) + SizeOf(TRasterBatchEntry));
    if (FDrawBatchSize >= GXDrawUploadBudget) or (not BatchRaster and (FDrawBatchCount >= GXDrawBatchLimit)) then
      SubmitFullBatch;
    Exit(True);
  end;

  FlushDraws;
  FDrawKernel.ActiveSet := 0;
  for var Index := 0 to UploadCount - 1 do
    if Uploads[Index].IsPalette then
      FInput.Write(Uploads[Index].Offset, TLUT[Uploads[Index].Address], Uploads[Index].Size)
    else
      FInput.Write(Uploads[Index].Offset, RAM.Data[Uploads[Index].Address], Uploads[Index].Size);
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
  FCommands.Start(False);
  FCommands.Dispatch(FDrawKernel, (Bounds.Width + 15) div 16, (Bounds.Height + 7) div 8, 1, Push, SizeOf(Push));
  FCommands.Barrier(DeviceShaderStages, VK_ACCESS_SHADER_WRITE_BIT,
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

function EFBTextureSlotOffset(Slot: Integer): Integer; inline;
begin
  Result := DeviceTextureBudget + Slot * EFBTextureSlotBytes;
end;

procedure TGXVulkanTextures.BindBlitOutput(Kernel: TVulkanKernel; SetIndex: Integer; Buffer: TVulkanBuffer; Offset, Size: UInt64);
begin
  Kernel.Bind(SetIndex, 0, FEFB);
  Kernel.Bind(SetIndex, 1, FDeviceDraw);
  Kernel.Bind(SetIndex, 2, Buffer, Offset, Size);
end;

function TGXVulkanTextures.CreateBlitKernel(resident: Boolean): TVulkanKernel;
begin
  var BlitSets := EFBTextureSetBase + EFBTextureSlots * Ord(FResidentEFBEnabled);
  var Code := ShaderCode(gsEFBTransfer, False, resident);
  if resident then
    Result := TVulkanKernel.Create(FCompute, Code, 4, SizeOf(TGXVulkanEFBBlit) + 5 * SizeOf(Integer), [], BlitSets, EntryPoint, 1)
  else
    Result := FCompute.CreateKernel(Code, 3, SizeOf(TGXVulkanEFBBlit), [], BlitSets, EntryPoint);
end;

procedure TGXVulkanTextures.PrepareEFBBlitKernel(var Kernel: TVulkanKernel; resident: Boolean);
begin
  if Kernel <> nil then
    Exit;
  var BlitSets := EFBTextureSetBase + EFBTextureSlots * Ord(FResidentEFBEnabled);
  if (FPipelineCompiler = nil) or ((FDisplay = nil) and not resident and
    (FPipelineCompiler.FRequested = nil) and not FPipelineCompiler.FJobs[gsEFBTransfer, -2].Submitted) then
    Kernel := CreateBlitKernel(resident)
  else
  begin
    var Job := FPipelineCompiler.RequestKernel(gsEFBTransfer, resident);
    if Job = nil then
      Exit;
    Kernel := Job.Kernel;
    Job.Kernel := nil;
  end;
  try
    BindBlitOutput(Kernel, 0, FOutput);
    BindXFB(Kernel);
    if FResidentEFBEnabled then
      for var Slot := 0 to High(FResidentEFBTextures) do
        BindBlitOutput(Kernel, EFBTextureSetBase + Slot, FDeviceInput, EFBTextureSlotOffset(Slot), EFBTextureSlotBytes);
    if resident then
      for var SetIndex := 0 to BlitSets - 1 do
      begin
        Kernel.Bind(SetIndex, 3, FAttachmentDepth);
        Kernel.BindImage(SetIndex, 0, FAttachmentStorageView);
      end;
  except
    FreeAndNil(Kernel);
    raise;
  end;
end;

function TGXVulkanTextures.BeginEFBBlit(out Kernel: TVulkanKernel; KeepResident: Boolean): Boolean;
begin
  Kernel := nil;
  if (FEFB = nil) or FBlitFailed or FDeviceEFBFailed then
    Exit(False);
  if not FCommands.Recording then
    FCommands.Start(False);
  if FGeometryPending then
    FinishGeometryPrep;
  RecordSmallDraws;
  FlushHardwareBatch;
  if KeepResident and FAttachmentDirty and not FAttachmentShadowValid and (FAttachmentStorageView <> 0) and
    not FResidentBlitFailed then
  try
    PrepareEFBBlitKernel(FResidentBlitKernel, True);
    Kernel := FResidentBlitKernel;
  except
    on E: EVulkanError do
      FResidentBlitFailed := True;
  end;
  if Kernel = nil then
  begin
    try
      PrepareEFBBlitKernel(FBlitKernel, False);
      if FBlitKernel = nil then
        Exit(False);
    except
      on E: EVulkanError do
      begin
        FBlitFailed := True;
        Exit(False);
      end;
    end;
    FlushAttachments(KeepResident);
    Kernel := FBlitKernel;
  end;
  Kernel.ActiveSet := 0;
  FCommands.Barrier(DeviceShaderStages, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT,
    VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT);
  Result := True;
end;

procedure TGXVulkanTextures.DispatchEFBBlit(Kernel: TVulkanKernel; const Blit: TGXVulkanEFBBlit; Columns: Integer);
var
  Push: record
    Blit: TGXVulkanEFBBlit;
    Left, Top, Right, Bottom, HasDepth: Integer;
  end;
begin
  var GroupsX := (Columns + EFBBlitGroupWidth - 1) div EFBBlitGroupWidth;
  var GroupsY := (Blit.Height + EFBBlitGroupHeight - 1) div EFBBlitGroupHeight;
  FCommands.Barrier(DeviceShaderStages or VK_PIPELINE_STAGE_TRANSFER_BIT,
    VK_ACCESS_SHADER_WRITE_BIT or VK_ACCESS_TRANSFER_WRITE_BIT or VK_ACCESS_TRANSFER_READ_BIT,
    DeviceShaderStages, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT);
  if Kernel = FResidentBlitKernel then
  begin
    Push.Blit := Blit;
    Push.Left := FAttachmentBounds.Left;
    Push.Top := FAttachmentBounds.Top;
    Push.Right := Push.Left + FAttachmentBounds.Width;
    Push.Bottom := Push.Top + FAttachmentBounds.Height;
    Push.HasDepth := Ord(FAttachmentHasDepth);
    FCommands.Barrier(EFBResidentStages, EFBResidentWrites,
      VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT);
    FCommands.Dispatch(Kernel, GroupsX, GroupsY, 1, Push, SizeOf(Push));
    FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT,
      EFBResidentStages, EFBResidentWrites);
  end
  else
    FCommands.Dispatch(Kernel, GroupsX, GroupsY, 1, Blit, SizeOf(Blit));
end;

procedure ReadCopyRows(Readback: TVulkanBuffer; const RAM: TGameCubeRAM; Destination, Stride, RowBytes, Rows: Cardinal);
begin
  Readback.Invalidate;
  if RowBytes = Stride then
    Move(Readback.Data^, RAM.Data[Destination], RowBytes * Rows)
  else
    for var Y := 0 to Rows - 1 do
      Move(Readback.Data[Y * RowBytes], RAM.Data[Destination + Y * Stride], RowBytes);
end;

function TGXVulkanTextures.CopyDisplay(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer; const SourceRows: array of Integer; const RAM: TGameCubeRAM; Destination, Stride: Cardinal): Boolean;
begin
  var Pairs := (Blit.Width + 1) div 2;
  var RowBytes := Pairs * SizeOf(Cardinal);
  var OutputBytes := RowBytes * Blit.Height;
  var Output := FOutput;
  var OutputOffset := 0;
  var Readback := FReadback;
  if FPendingMemoryCopy <> nil then
  begin
    Readback := AcquireMemoryReadback;
    if Readback = nil then
      Exit(False);
  end;
  var Kernel: TVulkanKernel;
  if not BeginEFBBlit(Kernel, not UploadTouchesAttachments(Transfer)) then
    Exit(False);
  UploadEFB(Transfer);
  UpdateDeviceBuffer(FDeviceDraw, 0, SourceRows[0], Blit.Height * SizeOf(Integer));
  var Slot := CaptureXFB(Destination, RowBytes, Blit.Height, Stride);
  if Slot >= 0 then
  begin
    Kernel.ActiveSet := 1 + Slot;
    Output := FXFB;
    OutputOffset := Slot * MaxXFBBytes;
    if FPendingMemoryCopy = nil then
      Readback := FXFBSyncReadbacks[Slot];
  end;
  DispatchEFBBlit(Kernel, Blit, Pairs);
  FCommands.Barrier(DeviceShaderStages or VK_PIPELINE_STAGE_TRANSFER_BIT,
    VK_ACCESS_SHADER_WRITE_BIT or VK_ACCESS_TRANSFER_READ_BIT,
    VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_READ_BIT or VK_ACCESS_TRANSFER_WRITE_BIT);
  FCommands.Copy(Output, Readback, OutputOffset, 0, OutputBytes);
  FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
    VK_PIPELINE_STAGE_HOST_BIT, VK_ACCESS_HOST_READ_BIT);
  if Slot >= 0 then
  begin
    var Capture: PGXCapturedXFB := @FXFBCaptures[Slot];
    Capture.Address := Destination;
    Capture.Stride := Stride;
    Capture.RowBytes := RowBytes;
    Capture.Rows := Blit.Height;
    Capture.Readback := Readback;
  end;
  if FPendingMemoryCopy <> nil then
  begin
    QueueMemoryCopy(Readback, RAM, Destination, Stride, RowBytes, Blit.Height, False);
    Exit(True);
  end;
  FlushDraws;
  ReadCopyRows(Readback, RAM, Destination, Stride, RowBytes, Blit.Height);
  Result := True;
end;

function TGXPendingEFBCopy.TouchesRAM(Address, Count: Cardinal): Boolean;
begin
  if not Range.Intersects(Address, Count) then
    Exit(False);
  if (Stride <= RowBytes) or (Address <= Range.First) then
    Exit(True);
  var Offset := Address - Range.First;
  if Offset mod Stride < RowBytes then
    Exit(True);
  var NextRow := Offset div Stride + 1;
  Result := (NextRow < Rows) and (UInt64(Address) + Count > UInt64(Range.First) + UInt64(NextRow) * Stride);
end;

function TGXVulkanTextures.AcquireMemoryReadback(ReplacesAddress, ReplacesBytes: Cardinal): TVulkanBuffer;
begin
  if FMemoryCopyCount = MaxPendingEFBCopies then
    CommitMemoryCopies(1);
  var Empty := -1;
  var Borrowed: PGXResidentEFBTexture := nil;
  for var Slot := 0 to High(FMemoryReadbacks) do
  begin
    Result := FMemoryReadbacks[Slot];
    if Result = nil then
    begin
      if Empty < 0 then
        Empty := Slot;
      Continue;
    end;
    // Published XFBs still need their original bytes to detect CPU writes.
    var Pinned := False;
    for var Capture in FXFBCaptures do
      if Capture.Readback = Result then
      begin
        Pinned := True;
        Break;
      end;
    if Pinned then
      Continue;
    var Index := 0;
    while (Index < FMemoryCopyCount) and (Result <> FMemoryCopies[Index].Readback) do
      Inc(Index);
    if Index < FMemoryCopyCount then
      Continue;
    var Owner: PGXResidentEFBTexture := nil;
    if FResidentEFBRange.Limit <> 0 then
      for var TextureSlot := 0 to High(FResidentEFBTextures) do
        if FResidentEFBTextures[TextureSlot].Readback = Result then
        begin
          Owner := @FResidentEFBTextures[TextureSlot];
          Break;
        end;
    if Owner = nil then
      Exit;
    if (ReplacesBytes <> 0) and (Owner.Range.First = ReplacesAddress) and
      (Owner.Range.Limit = ReplacesAddress + ReplacesBytes) then
    begin
      // An exact replacement can reclaim its completed staging allocation.
      Owner.Range.Limit := 0;
      Owner.Readback := nil;
      Exit;
    end;
    if Borrowed = nil then
      Borrowed := Owner;
  end;

  Result := nil;
  if Empty >= 0 then
  try
    Result := FCompute.CreateBuffer(Max(FOutput.Size, UInt64(MaxXFBBytes)), vbkReadback);
    FMemoryReadbacks[Empty] := Result;
    Exit;
  except
    on E: EVulkanError do
      Result := nil;
  end;
  if Borrowed <> nil then
  begin
    // Completed readbacks provide the byte-exact MEM1 shadow in place.
    // Materialize the shadow only when the staging pool needs this buffer.
    var Bytes := Integer(Borrowed.Range.Limit - Borrowed.Range.First);
    if Length(Borrowed.Shadow) < Bytes then
      SetLength(Borrowed.Shadow, Bytes);
    Result := Borrowed.Readback;
    Move(Result.Data^, Borrowed.Shadow[0], Bytes);
    Borrowed.Readback := nil;
  end;
end;

function TGXVulkanTextures.SelectEFBTextureSlot(Address, Size: Cardinal): Integer;
begin
  var Empty := -1;
  Result := 0;
  for var Slot := 0 to High(FResidentEFBTextures) do
  begin
    var Range := FResidentEFBTextures[Slot].Range;
    if (Range.First = Address) and (Range.Limit = Address + Size) then
      Exit(Slot);
    if (Range.Limit = 0) and (Empty < 0) then
      Empty := Slot;
    if FResidentEFBTextures[Slot].LastUse < FResidentEFBTextures[Result].LastUse then
      Result := Slot;
  end;
  if Empty >= 0 then
    Result := Empty;
end;

function TGXVulkanTextures.FindEFBTexture(const RAM: TGameCubeRAM; Address, Size: Cardinal): Integer;
begin
  for var Slot := 0 to High(FResidentEFBTextures) do
  begin
    var Texture: PGXResidentEFBTexture := @FResidentEFBTextures[Slot];
    if (Texture.Range.First > Address) or (UInt64(Address) + Size > Texture.Range.Limit) or
      Texture.Overwritten.Intersects(Address, Size) then
      Continue;
    var Delta := Address - Texture.Range.First;
    // Pending copies own the guest bytes until a RAM access publishes them.
    // Afterwards check the exact sampled bytes, including direct JIT stores.
    if Texture.RAMPublished then
    begin
      var Ref: PByte;
      if Texture.Readback <> nil then
        Ref := Texture.Readback.Data + Delta
      else
        Ref := @Texture.Shadow[Delta];
      if not CompareMem(Ref, @RAM.Data[Address], Size) then
        Continue;
    end;
    Inc(FResidentEFBClock);
    Texture.LastUse := FResidentEFBClock;
    Inc(FResidentEFBHits);
    Exit(EFBTextureSlotOffset(Slot) + Integer(Delta));
  end;
  Result := -1;
end;

procedure TGXVulkanTextures.QueueMemoryCopy(Readback: TVulkanBuffer; const RAM: TGameCubeRAM; Destination, Stride, RowBytes, Rows: Cardinal; IsTexture: Boolean; TextureSlot: Integer);
begin
  var Entry: PGXPendingEFBCopy := @FMemoryCopies[FMemoryCopyCount];
  Entry.Submission := FCommands;
  Entry.Readback := Readback;
  Entry.DeviceOffset := -1;
  if TextureSlot >= 0 then
    Entry.DeviceOffset := EFBTextureSlotOffset(TextureSlot);
  Entry.RAM := RAM;
  Entry.Stride := Stride;
  Entry.RowBytes := RowBytes;
  Entry.Rows := Rows;
  Entry.IsTexture := IsTexture;
  Entry.Range.First := Destination;
  Entry.Range.Limit := Cardinal(UInt64(Destination) + (UInt64(Rows) - 1) * Stride + RowBytes);
  Inc(FCopyEpoch);
  Entry.Sequence := FCopyEpoch;
  var CacheChanged := TextureSlot >= 0;
  if FResidentEFBRange.Intersects(Destination, Entry.Range.Limit - Destination) then
    for var Slot := 0 to High(FResidentEFBTextures) do
    begin
      var Texture: PGXResidentEFBTexture := @FResidentEFBTextures[Slot];
      if (Texture.Range.Limit <> 0) and
        Entry.TouchesRAM(Texture.Range.First, Texture.Range.Limit - Texture.Range.First) then
      begin
        var First := Max(Destination, Texture.Range.First);
        var Limit := Min(Entry.Range.Limit, Texture.Range.Limit);
        if Texture.Overwritten.Limit <> 0 then
        begin
          First := Min(First, Texture.Overwritten.First);
          Limit := Max(Limit, Texture.Overwritten.Limit);
        end;
        Texture.Overwritten.First := First;
        Texture.Overwritten.Limit := Limit;
        if (First = Texture.Range.First) and (Limit = Texture.Range.Limit) then
        begin
          Texture.Range.Limit := 0;
          Texture.Readback := nil;
          CacheChanged := True;
        end;
      end;
    end;
  if TextureSlot >= 0 then
  begin
    Inc(FResidentEFBClock);
    FResidentEFBTextures[TextureSlot].Range := Entry.Range;
    FResidentEFBTextures[TextureSlot].Overwritten := Default(TGameCubeRAMRange);
    FResidentEFBTextures[TextureSlot].Readback := Readback;
    FResidentEFBTextures[TextureSlot].RAMPublished := False;
    FResidentEFBTextures[TextureSlot].LastUse := FResidentEFBClock;
  end;
  if CacheChanged then
  begin
    FResidentEFBRange.First := High(Cardinal);
    FResidentEFBRange.Limit := 0;
    for var Slot := 0 to High(FResidentEFBTextures) do
    begin
      var Range := FResidentEFBTextures[Slot].Range;
      if Range.Limit <> 0 then
      begin
        FResidentEFBRange.First := Min(FResidentEFBRange.First, Range.First);
        FResidentEFBRange.Limit := Max(FResidentEFBRange.Limit, Range.Limit);
      end;
    end;
  end;
  if FMemoryCopyCount = 0 then
    FPendingMemoryCopy^ := Entry.Range
  else
  begin
    FPendingMemoryCopy^.First := Min(FPendingMemoryCopy^.First, Entry.Range.First);
    FPendingMemoryCopy^.Limit := Max(FPendingMemoryCopy^.Limit, Entry.Range.Limit);
  end;
  Inc(FMemoryCopyCount);
  Inc(FDrawBatchCount);
  Inc(FDrawBatchSize, RowBytes * Rows);
  if (FDrawBatchCount >= GXDrawBatchLimit) or (FDrawBatchSize >= GXDrawUploadBudget) then
    SubmitFullBatch;
end;

procedure TGXVulkanTextures.StageMemoryCopy(Index: Integer);
begin
  var Entry: PGXPendingEFBCopy := @FMemoryCopies[Index];
  if Entry.DeviceOffset < 0 then
    Exit;
  if not FCommands.Recording then
    FCommands.Start;
  FCommands.Barrier(DeviceShaderStages or VK_PIPELINE_STAGE_TRANSFER_BIT,
    VK_ACCESS_SHADER_WRITE_BIT or VK_ACCESS_TRANSFER_WRITE_BIT,
    VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_READ_BIT or VK_ACCESS_TRANSFER_WRITE_BIT);
  FCommands.Copy(FDeviceInput, Entry.Readback, Entry.DeviceOffset, 0, UInt64(Entry.RowBytes) * Entry.Rows);
  FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
    VK_PIPELINE_STAGE_HOST_BIT or VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_HOST_READ_BIT or VK_ACCESS_TRANSFER_READ_BIT);
  Entry.Submission := FCommands;
  Entry.DeviceOffset := -1;
end;

procedure TGXVulkanTextures.CommitMemoryCopies(Selected: Cardinal);
begin
  if Selected = 0 then
    Exit;
  // Publication may change bytes that a previous draw checked in this list.
  if FTextureMemoryScoped then
    Inc(FTextureValidationEpoch);
  // Record all selected transfers together at the first access to the guest bytes.
  for var Index := 0 to FMemoryCopyCount - 1 do
    if Selected and (Cardinal(1) shl Index) <> 0 then
      StageMemoryCopy(Index);

  // Wait before moving entries so a submission failure leaves the RAM barrier intact.
  for var Index := 0 to FMemoryCopyCount - 1 do
    if Selected and (Cardinal(1) shl Index) <> 0 then
    begin
      var Submission := FMemoryCopies[Index].Submission;
      if Submission <> nil then
      begin
        if Submission.Recording then
          SubmitDraws(True, False)
        else
          WaitDrawCommands(Submission);
      end;
    end;

  var Remaining := 0;
  var Pending := Default(TGameCubeRAMRange);
  Pending.First := High(Cardinal);
  for var Index := 0 to FMemoryCopyCount - 1 do
  begin
    var Entry: PGXPendingEFBCopy := @FMemoryCopies[Index];
    if Selected and (Cardinal(1) shl Index) <> 0 then
    begin
      if FRAMVersions <> nil then
        FRAMVersions^.MarkRange(Entry.Range.First, Entry.Range.Limit - Entry.Range.First);
      ReadCopyRows(Entry.Readback, Entry.RAM, Entry.Range.First, Entry.Stride, Entry.RowBytes, Entry.Rows);
      if Entry.IsTexture then
        for var Slot := 0 to High(FResidentEFBTextures) do
        begin
          var Texture: PGXResidentEFBTexture := @FResidentEFBTextures[Slot];
          if (Texture.Range.Limit <> 0) and (Texture.Readback = Entry.Readback) then
          begin
            Texture.RAMPublished := True;
            Break;
          end;
        end;
    end
    else
    begin
      Pending.First := Min(Pending.First, Entry.Range.First);
      Pending.Limit := Max(Pending.Limit, Entry.Range.Limit);
      if Remaining <> Index then
        FMemoryCopies[Remaining] := Entry^;
      Inc(Remaining);
    end;
  end;
  for var Index := Remaining to FMemoryCopyCount - 1 do
    FMemoryCopies[Index] := Default(TGXPendingEFBCopy);
  FMemoryCopyCount := Remaining;
  FPendingMemoryCopy^ := Pending;
end;

procedure TGXVulkanTextures.ResolveMemoryCopy;
begin
  CommitMemoryCopies((Cardinal(1) shl FMemoryCopyCount) - 1);
end;

procedure TGXVulkanTextures.ResolveMemoryCopy(Address, Count: Cardinal);
begin
  var Selected := Cardinal(0);
  for var Index := FMemoryCopyCount - 1 downto 0 do
  begin
    var Range := FMemoryCopies[Index].Range;
    if FMemoryCopies[Index].TouchesRAM(Address, Count) then
      Selected := Selected or (Cardinal(1) shl Index)
    else
      // Committing a newer copy must also publish older writes that it covers.
      for var Later := Index + 1 to FMemoryCopyCount - 1 do
        if (Selected and (Cardinal(1) shl Later) <> 0) and
          Range.Intersects(FMemoryCopies[Later].Range.First,
            FMemoryCopies[Later].Range.Limit - FMemoryCopies[Later].Range.First) then
        begin
          Selected := Selected or (Cardinal(1) shl Index);
          Break;
        end;
  end;
  CommitMemoryCopies(Selected);
end;

function TGXVulkanTextures.CanUseTextureCopy(Address, Count: Cardinal): Boolean;
begin
  Result := TextureCopySequence(Address, Count) <> 0;
end;

function TGXVulkanTextures.TextureCopySequence(Address, Count: Cardinal): UInt64;
begin
  Result := 0;
  if (FMemoryCopyCount = 0) or ((Address or Count) and 3 <> 0) or
    not FPendingMemoryCopy^.Intersects(Address, Count) then
    Exit;
  for var Index := 0 to FMemoryCopyCount - 1 do
  begin
    var Entry: PGXPendingEFBCopy := @FMemoryCopies[Index];
    if Entry.TouchesRAM(Address, Count) then
    begin
      if not Entry.IsTexture or (Entry.Stride < Entry.RowBytes) then
        Exit(0);
      Result := Entry.Sequence;
    end;
  end;
end;

procedure TGXVulkanTextures.UploadTextureCopy(Address: Cardinal; Size, Offset: Integer);
var
  Regions: array[0..63] of VkBufferCopy;
begin
  var Limit := UInt64(Address) + Cardinal(Size);
  // Later EFB copies override earlier rows. A complete copy makes any
  // earlier copy redundant for this texture view.
  var FirstCopy := 0;
  for var Index := FMemoryCopyCount - 1 downto 0 do
  begin
    var Entry: PGXPendingEFBCopy := @FMemoryCopies[Index];
    if (Entry.Stride = Entry.RowBytes) and (Entry.Range.First <= Address) and (Entry.Range.Limit >= Limit) then
    begin
      FirstCopy := Index;
      Break;
    end;
  end;
  for var Index := FirstCopy to FMemoryCopyCount - 1 do
  begin
    var Entry: PGXPendingEFBCopy := @FMemoryCopies[Index];
    if not Entry.TouchesRAM(Address, Size) then
      Continue;
    var Source := Entry.Readback;
    var SourceOffset: UInt64 := 0;
    if Entry.DeviceOffset >= 0 then
    begin
      Source := FDeviceInput;
      SourceOffset := UInt64(Entry.DeviceOffset);
    end;
    var First := Max(UInt64(Address), UInt64(Entry.Range.First));
    var Last := Min(Limit, UInt64(Entry.Range.Limit));
    FCommands.Barrier(DeviceShaderStages or VK_PIPELINE_STAGE_TRANSFER_BIT,
      VK_ACCESS_SHADER_WRITE_BIT or VK_ACCESS_TRANSFER_WRITE_BIT,
      VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_READ_BIT or VK_ACCESS_TRANSFER_WRITE_BIT);
    if Entry.Stride = Entry.RowBytes then
    begin
      FCommands.Copy(Source, FDeviceInput, SourceOffset + First - Entry.Range.First,
        UInt64(Offset) + First - Address, Last - First);
      Continue;
    end;
    var Count := 0;
    var FirstRow := (First - Entry.Range.First) div Entry.Stride;
    var LastRow := (Last - 1 - Entry.Range.First) div Entry.Stride;
    for var Row := FirstRow to LastRow do
    begin
      var RowAddress := UInt64(Entry.Range.First) + Row * Entry.Stride;
      var Left := Max(First, RowAddress);
      var Right := Min(Last, RowAddress + Entry.RowBytes);
      if Left >= Right then
        Continue;
      Regions[Count].srcOffset := SourceOffset + Row * Entry.RowBytes + Left - RowAddress;
      Regions[Count].dstOffset := UInt64(Offset) + Left - Address;
      Regions[Count].Size := Right - Left;
      Inc(Count);
      if Count = Length(Regions) then
      begin
        FCommands.Copy(Source, FDeviceInput, Regions);
        Count := 0;
      end;
    end;
    if Count <> 0 then
      FCommands.Copy(Source, FDeviceInput, Slice(Regions, Count));
  end;
end;

procedure TGXVulkanTextures.DiscardXFB;
begin
  ResolveMemoryCopy;
  FillChar(FXFBCaptures, SizeOf(FXFBCaptures), 0);
  FXFBNext := 0;
end;

procedure TGXVulkanTextures.BindXFB(Kernel: TVulkanKernel);
begin
  if (Kernel = nil) or (FXFB = nil) then
    Exit;
  // Separate descriptor sets keep already recorded copies bound to their slot.
  for var Slot := 0 to High(FXFBCaptures) do
    BindBlitOutput(Kernel, 1 + Slot, FXFB, Slot * MaxXFBBytes, MaxXFBBytes);
end;

function TGXVulkanTextures.CaptureXFB(Destination, RowBytes, Rows, Stride: Cardinal): Integer;
begin
  Result := -1;
  if (FDisplay = nil) or FDisplayFailed or (RowBytes = 0) or (Rows = 0) or
    (RowBytes > Stride) or (UInt64(RowBytes) * Rows > MaxXFBBytes) then
    Exit;
  try
    if FXFB = nil then
    begin
      FXFB := FCompute.CreateBuffer(XFBSlots * MaxXFBBytes, vbkDevice);
      BindXFB(FBlitKernel);
      BindXFB(FResidentBlitKernel);
    end;
    for var Slot := 0 to High(FXFBCaptures) do
    begin
      var Capture: PGXCapturedXFB := @FXFBCaptures[Slot];
      if Capture.Readback = nil then
        Continue;
      if Capture.Address = Destination then
        Result := Slot
      else if (Capture.Address < Destination + (Rows - 1) * Stride + RowBytes) and
        (Destination < Capture.Address + (Capture.Rows - 1) * Capture.Stride + Capture.RowBytes) then
        Capture.Readback := nil;
    end;
    if Result < 0 then
    begin
      Result := FXFBNext;
      FXFBNext := (FXFBNext + 1) mod XFBSlots;
    end;
    if (FPendingMemoryCopy = nil) and (FXFBSyncReadbacks[Result] = nil) then
      FXFBSyncReadbacks[Result] := FCompute.CreateBuffer(MaxXFBBytes, vbkReadback);
  except
    on E: EVulkanError do
    begin
      FDisplayFailed := True;
      Result := -1;
    end;
  end;
end;

function TGXVulkanTextures.BuildDisplayFrame(const Layout: TGameCubeScanout; const RAM: TGameCubeRAM): TVulkanBuffer;
var
  Capture: PGXCapturedXFB;
  Top, Bottom, Step: Cardinal;

  function FindRow(Address: Cardinal; out Row: Cardinal): Boolean;
  begin
    if Address < Capture.Address then
      Exit(False);
    var Delta := Address - Capture.Address;
    Row := Delta div Capture.Stride;
    Result := (Row < Capture.Rows) and (Delta mod Capture.Stride = 0);
  end;

  function MatchesLayout: Boolean;
  begin
    if (Capture.Readback = nil) or (Cardinal(Layout.Stride) mod Capture.Stride <> 0) or
      (Cardinal(Layout.Width + Layout.XOffset) * 2 > Capture.RowBytes) or not FindRow(Layout.Top, Top) then
      Exit(False);
    Bottom := Top;
    if Layout.Interlaced and not FindRow(Layout.Bottom, Bottom) then
      Exit(False);
    Step := Cardinal(Layout.Stride) div Capture.Stride;
    var Last := Cardinal((Layout.Height shr Ord(Layout.Interlaced)) - 1) * Step;
    Result := (Top + Last < Capture.Rows) and (Bottom + Last < Capture.Rows);
  end;

begin
  Result := nil;
  if FDisplayFailed then
    Exit;
  var Slot := 0;
  while Slot < XFBSlots do
  begin
    Capture := @FXFBCaptures[Slot];
    if MatchesLayout then
      Break;
    Inc(Slot);
  end;
  if Slot = XFBSlots then
    Exit;

  // A later copy can overwrite the captured XFB before scanout.
  var PendingCapture := False;
  var CopyBytes := (Capture.Rows - 1) * Capture.Stride + Capture.RowBytes;
  for var Index := FMemoryCopyCount - 1 downto 0 do
  begin
    var Entry: PGXPendingEFBCopy := @FMemoryCopies[Index];
    if Entry.Readback = Capture.Readback then
    begin
      PendingCapture := True;
      if (Entry.Submission <> nil) and Entry.Submission.Recording then
        SubmitDraws(False);
      Break;
    end;
    if Entry.Range.Intersects(Capture.Address, CopyBytes) then
    begin
      ResolveMemoryCopy(Capture.Address, CopyBytes);
      Break;
    end;
  end;
  if not PendingCapture then
  begin
    var LineBytes := Cardinal(Layout.Width + Layout.XOffset) * 2;
    if (LineBytes = Capture.Stride) and (Step = Cardinal(1 shl Ord(Layout.Interlaced))) and
      (not Layout.Interlaced or (Bottom = Top + 1)) then
    begin
      if not CompareMem(@RAM.Data[Layout.Top], @Capture.Readback.Data[Top * LineBytes],
        Cardinal(Layout.Height) * LineBytes) then
        Exit;
    end
    else
      for var Line := 0 to Layout.Height - 1 do
      begin
        var Row := Top + Cardinal(Line shr Ord(Layout.Interlaced)) * Step;
        if Layout.Interlaced and Odd(Line) then
          Row := Bottom + Cardinal(Line shr 1) * Step;
        if not CompareMem(@RAM.Data[Capture.Address + Row * Capture.Stride], @Capture.Readback.Data[Row * Capture.RowBytes],
          LineBytes) then
          Exit;
      end;
  end;

  var Source := Layout;
  Source.Top := Cardinal(Slot) * MaxXFBBytes + Top * Capture.RowBytes;
  Source.Bottom := Cardinal(Slot) * MaxXFBBytes + Bottom * Capture.RowBytes;
  Source.Stride := Step * Capture.RowBytes;
  Result := ConvertDisplay(Source, nil, PendingCapture);
end;

type
  TVIPush = record
    Top, Bottom, Stride, XOffset, Width, Height, Interlaced: Cardinal;
  end;

procedure TGXVulkanTextures.PrepareDisplay;
begin
  if FDisplayKernel = nil then
  begin
    FDisplayCommands := FCompute.CreateCommands(0, True);
    FDisplayKernel := FCompute.CreateKernel(ShaderCode(gsVI), 2, SizeOf(TVIPush), [], Length(FDisplayPixels), EntryPoint);
    for var Slot := 0 to High(FDisplayPixels) do
    begin
      FDisplayPixels[Slot] := FCompute.CreateBuffer(720 * 1152 * SizeOf(Cardinal), vbkDevice);
      FDisplayKernel.Bind(Slot, 1, FDisplayPixels[Slot]);
    end;
  end;
end;

function TGXVulkanTextures.ConvertDisplay(const Layout: TGameCubeScanout; const Bytes: TBytes; PendingCapture: Boolean): TVulkanBuffer;
begin
  Result := nil;
  if FDisplayFailed or (FDisplay = nil) then
    Exit;
  try
    PrepareDisplay;
    // Wait for the previous VI dispatch before rewriting its source or descriptor.
    FDisplayCommands.Wait;
    var Source := FXFB;
    if Length(Bytes) <> 0 then
    begin
      if FDisplayUpload = nil then
        FDisplayUpload := FCompute.CreateBuffer(720 * 1152 * 2, vbkUpload);
      FDisplayUpload.Write(0, Bytes[0], Length(Bytes));
      Source := FDisplayUpload;
    end;
    // The adapter publishes one surface at a time under the display gate.
    // The other slot is free for VI while the consumer copies this field.
    var Next := FDisplaySlot xor 1;
    FDisplayKernel.ActiveSet := Next;
    if Source <> FDisplaySource[Next] then
    begin
      FDisplayKernel.Bind(Next, 0, Source);
      FDisplaySource[Next] := Source;
    end;
    var Push: TVIPush;
    Push.Top := Layout.Top;
    Push.Bottom := Layout.Bottom;
    Push.Stride := Layout.Stride;
    Push.XOffset := Layout.XOffset;
    Push.Width := Layout.Width;
    Push.Height := Layout.Height;
    Push.Interlaced := Ord(Layout.Interlaced);
    FDisplayCommands.Start;
    FDisplayCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT or DeviceShaderStages,
      VK_ACCESS_TRANSFER_WRITE_BIT or VK_ACCESS_TRANSFER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT,
      VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT);
    FDisplayCommands.Dispatch(FDisplayKernel, (Push.Width + 15) div 16, (Push.Height + 7) div 8, 1, Push, SizeOf(Push));
    // A published XFB has already passed its copy fence. Only an outstanding
    // producer must reach the queue before VI, not draws for the next field.
    if PendingCapture and (FCommandWorker <> nil) then
      FCommandWorker.Drain;
    FDisplayCommands.Submit;
    FDisplaySlot := Next;
    Result := FDisplayPixels[Next];
  except
    on E: EVulkanError do
    begin
      FDisplayFailed := True;
      DiscardXFB;
    end;
  end;
end;

function TGXVulkanTextures.CopyTexture(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer; const RAM: TGameCubeRAM; Destination, Stride: Cardinal): Boolean;
begin
  var RowBytes: Cardinal := Blit.Width * SizeOf(Cardinal);
  var OutputBytes: Cardinal := RowBytes * Cardinal(Blit.Height);
  if (FEFB = nil) or FBlitFailed or FDeviceEFBFailed or (UInt64(OutputBytes) > FOutput.Size) then
    Exit(False);
  var Readback: TVulkanBuffer;
  var CacheCopy := FResidentEFBEnabled and (Stride = RowBytes) and (OutputBytes <= Cardinal(EFBTextureSlotBytes));
  if FPendingMemoryCopy <> nil then
  begin
    if CacheCopy then
      Readback := AcquireMemoryReadback(Destination, OutputBytes)
    else
      Readback := AcquireMemoryReadback;
  end
  else
  begin
    if FTextureReadback = nil then
    begin
      try
        FTextureReadback := FCompute.CreateBuffer(FOutput.Size, vbkReadback);
      except
        on E: EVulkanError do
          Exit(False);
      end;
    end;
    Readback := FTextureReadback;
  end;
  var Kernel: TVulkanKernel;
  if (Readback = nil) or not BeginEFBBlit(Kernel, not UploadTouchesAttachments(Transfer)) then
    Exit(False);
  if (Blit.PixelFormat = 3) and (Kernel = FResidentBlitKernel) and FAttachmentDepthInImage then
    CopyResidentDepth(False);
  UploadEFB(Transfer);
  var Output := FOutput;
  var OutputOffset := 0;
  var TextureSlot := -1;
  // A strided result is not a contiguous texture view of MEM1. Keep the
  // row-by-row composition path for those copies and for overlap fallbacks.
  if CacheCopy then
  begin
    TextureSlot := SelectEFBTextureSlot(Destination, OutputBytes);
    Kernel.ActiveSet := EFBTextureSetBase + TextureSlot;
    Output := FDeviceInput;
    OutputOffset := EFBTextureSlotOffset(TextureSlot);
    for var Index := 0 to FMemoryCopyCount - 1 do
      if FMemoryCopies[Index].DeviceOffset = OutputOffset then
      begin
        StageMemoryCopy(Index);
        // Finish reading the old resident data before the replacement dispatch.
        FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_READ_BIT,
          VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT);
        Break;
      end;
  end;
  DispatchEFBBlit(Kernel, Blit, Blit.Width);
  FCommands.Barrier(DeviceShaderStages or VK_PIPELINE_STAGE_TRANSFER_BIT,
    VK_ACCESS_SHADER_WRITE_BIT or VK_ACCESS_TRANSFER_READ_BIT,
    VK_PIPELINE_STAGE_TRANSFER_BIT or DeviceShaderStages,
    VK_ACCESS_TRANSFER_READ_BIT or VK_ACCESS_TRANSFER_WRITE_BIT or VK_ACCESS_SHADER_READ_BIT);
  // Resident texture slots can be sampled directly. Other copies need
  // a staging buffer even if publication to MEM1 is deferred.
  if (TextureSlot < 0) or (FPendingMemoryCopy = nil) then
  begin
    FCommands.Copy(Output, Readback, OutputOffset, 0, OutputBytes);
    FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
      VK_PIPELINE_STAGE_HOST_BIT, VK_ACCESS_HOST_READ_BIT);
  end;
  if FPendingMemoryCopy <> nil then
  begin
    QueueMemoryCopy(Readback, RAM, Destination, Stride, RowBytes, Blit.Height, True, TextureSlot);
    // Start the depth conversion before a subsequent CPU access forces
    // synchronization. QueueMemoryCopy may already have submitted this batch.
    if (Blit.PixelFormat = 3) and FCommands.Recording then
      SubmitFullBatch;
    Exit(True);
  end;
  FlushDraws;
  ReadCopyRows(Readback, RAM, Destination, Stride, RowBytes, Blit.Height);
  Result := True;
end;

function TGXVulkanTextures.PokeEFB(X, Y: Integer; Depth: Boolean; Value, PixelFormat, ColorMask, ZMode, BlendMode, DestAlpha, DepthFormat: Cardinal): Boolean;
begin
  if FDeviceEFBFailed or not FAttachmentDirty or (FAttachmentStorageView = 0) or
    (FAttachmentColor <> nil) or (Depth and not FAttachmentHasDepth) or
    not AttachmentContains(X, Y, 1, 1) then
    Exit(False);

  FlushHardwareBatch;
  if not FCommands.Recording then
    FCommands.Start;
  RecordSmallDraws;
  BeginResidentDispatch(Depth);

  var Push := Default(TGXAttachmentTransferPush);
  Push.Left := X;
  Push.Top := Y;
  Push.Width := 1;
  Push.Height := 1;
  Push.Mode := if Depth then EFBAttachmentPokeDepth else EFBAttachmentPokeColor;
  Push.ColorMask := ColorMask;
  Push.Color := Value;
  Push.Depth := Value;
  Push.PixelFormat := PixelFormat;
  Push.BlendMode := BlendMode;
  Push.DestAlpha := DestAlpha;
  Push.ZMode := ZMode;
  Push.DepthFormat := DepthFormat;
  FCommands.Dispatch(FAttachmentTransferKernel, 1, 1, 1, Push, SizeOf(Push));
  if Depth then
    TrackResidentDepth(X, Y, 1, 1);
  EndResidentDispatch;
  Inc(FDrawBatchCount);
  if FDrawBatchCount >= GXDrawBatchLimit then
    SubmitFullBatch;
  Result := True;
end;

function TGXVulkanTextures.ClearResidentEFB(const Blit: TGXVulkanEFBBlit): Boolean;
var
  Clears: array[0..1] of VkClearAttachment;
begin
  var ClearDepth := Blit.ClearDepth <> 0;
  if not FAttachmentDirty or (ClearDepth and not FAttachmentHasDepth) or
    not AttachmentContains(Blit.X, Blit.Y, Blit.Width, Blit.Height) then
    Exit(False);

  var NativeDepth := ClearDepth and FAttachmentDepthInImage;
  var NativeColor := (Blit.ColorMask = $FFFFFF) and (not ClearDepth or NativeDepth);
  var MaskedClear := not NativeColor;
  if (NativeColor or NativeDepth) and not Assigned(FCompute.API.vkCmdClearAttachments) then
    Exit(False);
  // A buffer-backed attachment transfer cannot update the live image in place.
  if MaskedClear and ((FAttachmentStorageView = 0) or (FAttachmentColor <> nil)) then
    Exit(False);

  FlushHardwareBatch;
  if not FCommands.Recording then
    FCommands.Start;
  RecordSmallDraws;

  if NativeColor or NativeDepth then
  begin
    var Area := Default(VkRect2D);
    Area.offset.x := Blit.X;
    Area.offset.y := Blit.Y;
    Area.extent.width := Blit.Width;
    Area.extent.height := Blit.Height;
    var Count := 0;
    if NativeColor then
    begin
      Clears[0] := Default(VkClearAttachment);
      Clears[0].aspectMask := VK_IMAGE_ASPECT_COLOR_BIT;
      for var Channel := 0 to 2 do
        PCardinal(@Clears[0].clearValue.color.float32[Channel])^ := Blit.Color shr (8 * Channel) and $FF;
      PCardinal(@Clears[0].clearValue.color.float32[3])^ := Ord(FAttachmentHasDepth);
      Inc(Count);
    end;
    if NativeDepth then
    begin
      Clears[Count] := Default(VkClearAttachment);
      Clears[Count].aspectMask := VK_IMAGE_ASPECT_DEPTH_BIT;
      PCardinal(@Clears[Count].clearValue.color.float32[0])^ := $3E800000 + Blit.Depth;
      Inc(Count);
    end;
    FCommands.Barrier(EFBResidentStages or VK_PIPELINE_STAGE_TRANSFER_BIT,
      EFBResidentWrites or VK_ACCESS_TRANSFER_WRITE_BIT, EFBAttachmentStages, EFBAttachmentReads or EFBAttachmentWrites);
    FCommands.ClearAttachments(FAttachmentPass[NativeDepth], FAttachmentFramebuffer[NativeDepth], Area, Slice(Clears, Count));
    FAttachmentLastProgrammable := False;
  end;

  if MaskedClear then
  begin
    var Push := Default(TGXAttachmentTransferPush);
    Push.Left := Blit.X;
    Push.Top := Blit.Y;
    Push.Width := Blit.Width;
    Push.Height := Blit.Height;
    // The alpha byte records pending depth updates even for a depth-only clear.
    Push.Mode := 2;
    if ClearDepth then
      Push.Mode := 3 + Ord(NativeDepth);
    Push.ColorMask := Blit.ColorMask;
    Push.Color := Blit.Color;
    Push.Depth := Blit.Depth;
    FCommands.Barrier(EFBResidentStages or VK_PIPELINE_STAGE_TRANSFER_BIT or VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
      EFBResidentWrites or VK_ACCESS_TRANSFER_WRITE_BIT or VK_ACCESS_SHADER_WRITE_BIT,
      VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT);
    FCommands.Dispatch(FAttachmentTransferKernel, (Blit.Width + 15) div 16, (Blit.Height + 7) div 8, 1, Push, SizeOf(Push));
    FCommands.Barrier(VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_SHADER_WRITE_BIT,
      EFBResidentStages or VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT or VK_PIPELINE_STAGE_TRANSFER_BIT,
      EFBResidentReads or EFBResidentWrites or VK_ACCESS_TRANSFER_READ_BIT or VK_ACCESS_TRANSFER_WRITE_BIT);
  end;
  if ClearDepth then
    TrackResidentDepth(Blit.X, Blit.Y, Blit.Width, Blit.Height);
  FAttachmentShadowValid := False;
  Result := True;
end;

function TGXVulkanTextures.ClearEFB(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer): Boolean;
begin
  if FDeviceEFBFailed then
    Exit(False);
  if (Transfer.RegionCount <> 0) or not ClearResidentEFB(Blit) then
  begin
    var Kernel: TVulkanKernel;
    if not BeginEFBBlit(Kernel) then
      Exit(False);
    Inc(FDrawBatchSize, UploadEFB(Transfer));
    DispatchEFBBlit(Kernel, Blit, Blit.Width);
  end;
  Inc(FDrawBatchCount);
  if (FDrawBatchCount >= GXDrawBatchLimit) or (FDrawBatchSize >= GXDrawUploadBudget) then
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

procedure TGXVulkanTextures.BeginTextureUpload(UploadedBytes: Integer);
begin
  if UploadedBytes <> 0 then
    Exit;
  // Pending draws still sample the old texture bytes.
  FlushHardwareBatch;
  RecordSmallDraws;
  FCommands.Barrier(DeviceShaderStages, VK_ACCESS_SHADER_READ_BIT or VK_ACCESS_SHADER_WRITE_BIT,
    VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT);
end;

function TGXVulkanTextures.CacheDeviceTexture(const Data: TGameCubeRAM; Address: Cardinal; Size: Integer; IsPalette: Boolean; Primitive: UInt64; var UploadedBytes: Integer): Integer;
begin
  if not IsPalette and FResidentEFBRange.Intersects(Address, Size) then
  begin
    Result := FindEFBTexture(Data, Address, Size);
    if Result >= 0 then
      Exit;
  end;
  var OverlayEpoch: UInt64 := 0;
  if not IsPalette then
    OverlayEpoch := TextureCopySequence(Address, Size);
  var FromDevice := OverlayEpoch <> 0;
  var TrackWrites := (FRAMVersions <> nil) and not IsPalette;
  var Version: UInt64 := 0;
  const SlotMask = High(FDeviceTextureSlots);
  var Hash := ((Address shr 5) xor (Address shr 14) xor (Cardinal(Size) shr 5) xor
    (Cardinal(Ord(IsPalette)) shl 8)) and SlotMask;
  var Slot := Integer(FDeviceTextureSlots[Hash]) - 1;
  while Slot >= 0 do
  begin
    if (FDeviceTextures[Slot].Address = Address) and (FDeviceTextures[Slot].Size = Size) and
      (FDeviceTextures[Slot].IsPalette = IsPalette) then
      Break;
    Hash := (Hash + 1) and SlotMask;
    Slot := Integer(FDeviceTextureSlots[Hash]) - 1;
  end;
  if Slot < 0 then
  begin
    Slot := FDeviceTextureCount;
    FDeviceTextures[Slot] := Default(TGXDeviceTexture);
    FDeviceTextureSlots[Hash] := Slot + 1;
    FDeviceTextures[Slot].Address := Address;
    FDeviceTextures[Slot].Size := Size;
    FDeviceTextures[Slot].IsPalette := IsPalette;
    FDeviceTextures[Slot].Offset := FDeviceTextureBytes;
    Inc(FDeviceTextureCount);
    Inc(FDeviceTextureBytes, Size);
  end;
  var Entry: PGXDeviceTexture := @FDeviceTextures[Slot];
  Result := Entry.Offset;
  var SameOverlay := Entry.OverlayEpoch = OverlayEpoch;
  if Entry.ShadowValid and SameOverlay and
    (((Primitive <> 0) and (Entry.Primitive = Primitive)) or
    (FTextureMemoryScoped and not IsPalette and (Entry.ValidationEpoch = FTextureValidationEpoch))) then
  begin
    Entry.Primitive := Primitive;
    Exit;
  end;
  if TrackWrites then
    Version := FRAMVersions^.TextureVersion(Address, Size);
  var SameRAM := Entry.ShadowValid and TrackWrites and (Entry.RAMVersion = Version);
  var Source := Data.Data + Address;
  var Shadow := PByte(@FDeviceTextureShadow[Result]);
  var Patched := False;
  var Restore := Default(TGameCubeRAMRange);
  // The host shadow contains the original MEM1 bytes. Restore the old
  // overlay's span before applying the new queue, even if MEM1 is unchanged.
  if not SameOverlay then
    Restore := Entry.Overlay;
  if not Entry.ShadowValid then
  begin
    BeginTextureUpload(UploadedBytes);
    UpdateDeviceBuffer(FDeviceInput, Result, Source^, Size);
    Move(Source^, Shadow^, Size);
    Inc(UploadedBytes, Size);
    Patched := True;
  end
  else if (Restore.Limit <> 0) or (not SameRAM and not CompareMem(Source, Shadow, Size)) then
  begin
    const ChunkBytes = 128;
    var Cursor := 0;
    while Cursor < Size do
    begin
      var Start := Cursor;
      repeat
        var Bytes := Min(ChunkBytes, Size - Cursor);
        var Dirty := Restore.Intersects(Address + Cardinal(Cursor), Bytes) or
          (not SameRAM and not CompareMem(Source + Cursor, Shadow + Cursor, Bytes));
        if not Dirty then
          Break;
        Inc(Cursor, Bytes);
      until Cursor >= Size;
      if Cursor = Start then
        Inc(Cursor, ChunkBytes)
      else
      begin
        var Bytes := Cursor - Start;
        BeginTextureUpload(UploadedBytes);
        UpdateDeviceBuffer(FDeviceInput, Result + Start, (Source + Start)^, Bytes);
        Move((Source + Start)^, (Shadow + Start)^, Bytes);
        Inc(UploadedBytes, Bytes);
        Patched := True;
      end;
    end;
  end;
  if FromDevice and (Patched or not SameOverlay) then
  begin
    BeginTextureUpload(UploadedBytes);
    UploadTextureCopy(Address, Size, Result);
    Inc(UploadedBytes, Size);
    Entry.Overlay.First := High(Cardinal);
    Entry.Overlay.Limit := 0;
    for var Index := 0 to FMemoryCopyCount - 1 do
      if FMemoryCopies[Index].TouchesRAM(Address, Size) then
      begin
        var Range := FMemoryCopies[Index].Range;
        Entry.Overlay.First := Min(Entry.Overlay.First, Max(Address, Range.First));
        Entry.Overlay.Limit := Max(Entry.Overlay.Limit, Min(Address + Cardinal(Size), Range.Limit));
      end;
  end
  else if not FromDevice then
    Entry.Overlay := Default(TGameCubeRAMRange);
  Entry.OverlayEpoch := OverlayEpoch;
  Entry.RAMVersion := Version;
  Entry.ShadowValid := True;
  Entry.ValidationEpoch := FTextureValidationEpoch;
  Entry.Primitive := Primitive;
end;

procedure TGXVulkanTextures.SubmitFullBatch;
begin
  SubmitDraws(False);
end;

procedure TGXVulkanTextures.FlushDraws;
begin
  SubmitDraws(True);
end;

procedure TGXVulkanTextures.WaitDrawCommands(Commands: TVulkanCommands);
begin
  Commands.Wait;
  // The mapped buffers remain queued after the command buffer becomes reusable.
  for var Index := 0 to FMemoryCopyCount - 1 do
    if FMemoryCopies[Index].Submission = Commands then
      FMemoryCopies[Index].Submission := nil;
end;

procedure TGXVulkanTextures.SubmitDraws(WaitForCompletion, RetireAll: Boolean);
begin
  var HasDeviceWork := FDrawBatchCount <> 0;
  for var Commands in FDrawCommands do
    HasDeviceWork := HasDeviceWork or Commands.Pending;
  try
    FlushHardwareBatch;
    RecordSmallDraws;
    if WaitForCompletion then
    begin
      // A readback's fence covers earlier submissions to the same queue.
      var SubmittedDraws := FCommands.Recording;
      if SubmittedDraws then
      begin
        FCommands.Run;
        WaitDrawCommands(FCommands);
      end;
      if RetireAll or not SubmittedDraws then
        for var Commands in FDrawCommands do
          WaitDrawCommands(Commands);
    end
    else
    begin
      // The queue and transfer/compute barriers preserve EFB ordering. Only wait
      // when the CPU reaches a command buffer it needs to reuse.
      FCommands.Submit;
      FDrawCommandIndex := (FDrawCommandIndex + 1) mod Length(FDrawCommands);
      FCommands := FDrawCommands[FDrawCommandIndex];
      WaitDrawCommands(FCommands);
    end;
  except
    on E: EVulkanError do
    begin
      FXFInputValid := False;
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
  if FCommands.TryStage(Buffer, Offset, Data, Size) then
    Exit;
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

function TGXVulkanTextures.DownloadPackedEFB(const Transfer: TGXVulkanEFBTransfer): Boolean;
const
  EFBPitch = GXMaxDrawWidth * SizeOf(Cardinal);
  MinPackedRegions = 32;
begin
  Result := False;
  if (Transfer.RegionCount = 0) or (FDeviceDraw = nil) then
    Exit;
  if (Transfer.RegionCount < MinPackedRegions) and
    (not FAttachmentDirty or FAttachmentShadowValid or
    (FAttachmentStorageView = 0) or FResidentBlitFailed) then
    Exit;
  if Length(FReadbackSpans) < Transfer.RegionCount then
    SetLength(FReadbackSpans, Transfer.RegionCount);

  // The host transfer lists each strip's rows consecutively. Repack the strips
  // on the device so one buffer copy brings back only the requested words.
  var Region := Transfer.Regions;
  var Remaining := Transfer.RegionCount;
  var GroupCount := 0;
  var Bytes := 0;
  var ReadDepth := False;
  while Remaining > 0 do
  begin
    var First := Region.Offset;
    var RowBytes := Region.Size;
    if RowBytes > EFBPitch then
      Exit;
    var Rows := 1;
    Inc(Region);
    Dec(Remaining);
    while (Remaining > 0) and (Region.Offset = First + Rows * EFBPitch) and (Region.Size = RowBytes) do
    begin
      Inc(Rows);
      Inc(Region);
      Dec(Remaining);
    end;
    var Span: ^TGXVulkanEFBReadbackSpan := @FReadbackSpans[GroupCount];
    Span^.SourceWord := First div SizeOf(Cardinal);
    Span^.DestWord := Bytes div SizeOf(Cardinal);
    Span^.RowWords := RowBytes div SizeOf(Cardinal);
    Span^.Rows := Rows;
    ReadDepth := ReadDepth or (First + (Rows - 1) * EFBPitch + RowBytes > EFBPlaneBytes);
    Inc(Bytes, Rows * RowBytes);
    Inc(GroupCount);
  end;
  var PlanBytes := GroupCount * SizeOf(TGXVulkanEFBReadbackSpan);
  var Kernel: TVulkanKernel;
  if (UInt64(PlanBytes) > FDeviceDraw.Size) or (UInt64(Bytes) > FOutput.Size) or
    not BeginEFBBlit(Kernel, True) then
    Exit;
  if (Kernel = FResidentBlitKernel) and ReadDepth and FAttachmentDepthInImage then
    CopyResidentDepth(False);
  UpdateDeviceBuffer(FDeviceDraw, 0, FReadbackSpans[0], PlanBytes);
  var Blit := Default(TGXVulkanEFBBlit);
  Blit.Mode := EFBReadbackMode;
  Blit.Height := GroupCount * EFBBlitGroupHeight;
  DispatchEFBBlit(Kernel, Blit, EFBBlitGroupWidth);
  FCommands.Barrier(DeviceShaderStages, VK_ACCESS_SHADER_WRITE_BIT,
    VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_READ_BIT);
  FCommands.Copy(FOutput, FReadback, 0, 0, Bytes);
  FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
    VK_PIPELINE_STAGE_HOST_BIT, VK_ACCESS_HOST_READ_BIT);
  // Leave deferred MEM1 copies for guest access or command-buffer reuse.
  SubmitDraws(True, False);
  FReadback.Invalidate(0, Bytes);
  Region := Transfer.Regions;
  var PackedOffset := 0;
  for var Index := 1 to Transfer.RegionCount do
  begin
    Move(FReadback.Data[PackedOffset], EFBHostAddress(Transfer, Region.Offset)^, Region.Size);
    Inc(PackedOffset, Region.Size);
    Inc(Region);
  end;
  FPackedEFBReadback := FPackedEFBReadback or (Transfer.RegionCount >= MinPackedRegions);
  Result := True;
end;

procedure TGXVulkanTextures.DownloadEFB(const Transfer: TGXVulkanEFBTransfer);
var
  Copies: array[0..127] of VkBufferCopy;
begin
  if FDeviceEFBFailed then
    raise EVulkanError.Create('GameCube Vulkan EFB data is unavailable after a submission failure');
  if DownloadPackedEFB(Transfer) then
    Exit;
  FlushAttachments(True);
  if not FCommands.Recording then
    FCommands.Start(False);
  RecordSmallDraws;
  FCommands.Barrier(DeviceShaderStages or VK_PIPELINE_STAGE_TRANSFER_BIT,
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
  // Leave deferred MEM1 copies for guest access or command-buffer reuse.
  SubmitDraws(True, False);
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
  FlushHardwareBatch;
  if FDeviceEFBFailed then
    raise EVulkanError.Create('GameCube Vulkan bounding box is unavailable after a submission failure');
  if not FCommands.Recording then
    FCommands.Start(False);
  RecordSmallDraws;
  FCommands.Barrier(DeviceShaderStages or VK_PIPELINE_STAGE_TRANSFER_BIT,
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

procedure TGXVulkanTextures.CollectPixelMetrics(var Metrics: TGXPixelMetrics);
var
  Counts: array[TGXPixelMetric.EarlyDepthIn..TGXPixelMetric.BlendIn] of UInt64;
begin
  if not FPixelMetricsPending then
    Exit;
  FlushHardwareBatch;
  if FDeviceEFBFailed then
    raise EVulkanError.Create('GameCube Vulkan pixel metrics are unavailable after a submission failure');
  if not FCommands.Recording then
    FCommands.Start(False);
  RecordSmallDraws;
  FCommands.Barrier(DeviceShaderStages or VK_PIPELINE_STAGE_TRANSFER_BIT,
    VK_ACCESS_SHADER_WRITE_BIT or VK_ACCESS_TRANSFER_WRITE_BIT,
    VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_READ_BIT);
  FCommands.Copy(FEFB, FReadback, PixelMetricOffset, 0, PixelMetricBytes);
  FCommands.Barrier(VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT,
    VK_PIPELINE_STAGE_HOST_BIT, VK_ACCESS_HOST_READ_BIT);
  FlushDraws;
  FReadback.Read(0, Counts, SizeOf(Counts));
  for var Metric := Low(Counts) to High(Counts) do
    Inc(Metrics[Metric], Counts[Metric]);
  FPixelMetricsPending := False;
end;

procedure TGXVulkanTextures.DiscardPixelMetrics;
begin
  if not FPixelMetricsPending then
    Exit;
  FlushHardwareBatch;
  if FCommands.Recording then
    RecordSmallDraws;
  FPixelMetricsPending := False;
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

function TGXVulkanTextureCache.Decode(const RAM: TGameCubeRAM; Address: Cardinal; TilesX, TilesY: Integer; TextureFormat: TGXVulkanTextureFormat): PCardinal;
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
  if UInt64(Address) + Cardinal(Size) > UInt64(RAM.Size) then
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
      if CompareMem(@Entry.Source[0], @RAM.Data[Address], Size) then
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
      FDecoder := TGXVulkanTextures.Create(FShaderStorage, FDisplay, FPendingMemoryCopy, FRAMVersions, FShaderTitle);
    var Entry: ^TEntry := @FEntries[Slot];
    var ExtraBytes := Size + Tiles * TileWidth[TextureFormat] * TileHeight[TextureFormat] * SizeOf(Cardinal) -
      Length(Entry.Source) - Length(Entry.Pixels) * SizeOf(Cardinal);
    Reserve(Slot, ExtraBytes);
    FDecoder.Decode(RAM.Data[Address], TilesX, TilesY, TextureFormat, Entry.Pixels);
    SetLength(Entry.Source, Size);
    Move(RAM.Data[Address], Entry.Source[0], Size);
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

function TGXVulkanTextureCache.Decode(const RAM: TGameCubeRAM; Address: Cardinal; TilesX, TilesY: Integer; TextureFormat: TGXVulkanTextureFormat): PCardinal;
begin
  Result := nil;
end;

{$ENDIF}

constructor TGXVulkanTextureCache.Create(const ShaderStorage: IStorage; const ShaderTitle: string);
begin
  inherited Create;
  {$IFDEF GC_VULKAN_TEXTURES}
  FShaderStorage := ShaderStorage;
  FShaderTitle := ShaderTitle;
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
      FDecoder := TGXVulkanTextures.Create(FShaderStorage, FDisplay, FPendingMemoryCopy, FRAMVersions, FShaderTitle);
    {$IFDEF GC_PARALLEL_GX}
    if (FShaderStorage <> nil) and (GetEnvironmentVariable('RETROMUL_GC_PREWARM') <> '0') then
      FDecoder.PrimePipelines(FShaderTitle);
    {$ENDIF}
    // Do not compile a speculative mip variant during boot or state restore.
    if FDecoder.FPipelineCompiler = nil then
      FDecoder.PrepareDynamicMip;
  except
    on E: EVulkanError do
      Exit;
  end;
  {$ENDIF}
end;

function TGXVulkanTextureCache.DrawPoints(const RAM: TGameCubeRAM; var Draw: TGXVulkanPointDraw; const Bounds: TGXVulkanPointBounds; FragmentCount: Integer; const Coordinates: array of Integer; var Pixels: TArray<Cardinal>; EFBWrite: PGXVulkanEFBWrite; ExtraCoordinateCount: Integer; const TLUT: TBytes; Primitive: UInt64; GeometryGroups: Integer; GeometryFog: Boolean; GeometryVertices: Integer; GeometrySetup: Boolean; XFVertexCount: Integer): Boolean;
begin
  Result := DrawPacket(RAM, Draw, Bounds, FragmentCount, Coordinates, Pixels, EFBWrite, ExtraCoordinateCount, TLUT, Primitive, GeometryGroups, GeometryFog, GeometryVertices, GeometrySetup, XFVertexCount, nil);
end;

function TGXVulkanTextureCache.SubmitGeometry(const RAM: TGameCubeRAM; var Draw: TGXPointDraw; const Bounds: TGXPointBounds; const Batch: TGXGeometryBatch; const Packet: array of Integer; var Pixels: TArray<Cardinal>; EFBWrite: PGXEFBWrite; const TLUT: TBytes; Primitive: UInt64): Boolean;
begin
  Result := DrawPacket(RAM, Draw, Bounds, 1, Packet, Pixels, EFBWrite, Batch.PacketWords, TLUT, Primitive, Batch.TileGroups, Batch.Fog, Batch.TriangleVertices,
    Batch.Pipeline in [TGXGeometryPipeline.ClipCoordinates, TGXGeometryPipeline.TransformXF], Batch.InputVertices, Batch.XFInput);
end;

function TGXVulkanTextureCache.DrawPacket(const RAM: TGameCubeRAM; var Draw: TGXVulkanPointDraw; const Bounds: TGXVulkanPointBounds; FragmentCount: Integer; const Coordinates: array of Integer; var Pixels: TArray<Cardinal>; EFBWrite: PGXVulkanEFBWrite; ExtraCoordinateCount: Integer; const TLUT: TBytes; Primitive: UInt64; GeometryGroups: Integer; GeometryFog: Boolean; GeometryVertices: Integer; GeometrySetup: Boolean; XFVertexCount: Integer; XFInput: PGXXFInput): Boolean;
begin
  Result := False;
  {$IFDEF GC_VULKAN_TEXTURES}
  if FFailed or FDrawFailed or ((GeometryGroups = 0) and (GeometryVertices = 0) and (Draw.IndirectMode <> 0) and FIndirectDrawFailed) then
    Exit;
  try
    if FDecoder = nil then
      FDecoder := TGXVulkanTextures.Create(FShaderStorage, FDisplay, FPendingMemoryCopy, FRAMVersions, FShaderTitle);
    FDecoder.FTextureMemoryScoped := FTextureMemoryScoped;
    var PreviousSpans := FDecoder.FSpanDrawCount;
    Result := FDecoder.DrawPoints(RAM, Draw, Bounds, FragmentCount, Coordinates, Pixels, EFBWrite, ExtraCoordinateCount, TLUT, Primitive, GeometryGroups, GeometryFog, GeometryVertices, GeometrySetup, XFVertexCount, XFInput);
    if Result then
    begin
      Inc(FDrawCount);
      Inc(FGeometryDrawCount, Ord((GeometryGroups <> 0) or (GeometryVertices <> 0)));
      Inc(FRasterDrawCount, Ord((GeometryVertices <> 0) or (FDecoder.FSpanDrawCount <> PreviousSpans)));
      Inc(FRasterSetupCount, Ord(GeometrySetup));
      Inc(FFullXFDrawCount, Ord(XFVertexCount <> 0));
    end;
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

function TGXVulkanTextureCache.CopyDisplay(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer; const SourceRows: array of Integer; const RAM: TGameCubeRAM; Destination, Stride: Cardinal): Boolean;
begin
  Result := False;
  {$IFDEF GC_VULKAN_TEXTURES}
  if FDecoder <> nil then
    Result := FDecoder.CopyDisplay(Blit, Transfer, SourceRows, RAM, Destination, Stride);
  {$ENDIF}
end;

function TGXVulkanTextureCache.CopyTexture(const Blit: TGXVulkanEFBBlit; const Transfer: TGXVulkanEFBTransfer; const RAM: TGameCubeRAM; Destination, Stride: Cardinal): Boolean;
begin
  Result := False;
  {$IFDEF GC_VULKAN_TEXTURES}
  if FDecoder <> nil then
    Result := FDecoder.CopyTexture(Blit, Transfer, RAM, Destination, Stride);
  {$ENDIF}
end;

function TGXVulkanTextureCache.PokeEFB(X, Y: Integer; Depth: Boolean; Value, PixelFormat, ColorMask, ZMode, BlendMode, DestAlpha, DepthFormat: Cardinal): Boolean;
begin
  Result := False;
  {$IFDEF GC_VULKAN_TEXTURES}
  if FDecoder <> nil then
    Result := FDecoder.PokeEFB(X, Y, Depth, Value, PixelFormat, ColorMask, ZMode, BlendMode, DestAlpha, DepthFormat);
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

procedure TGXVulkanTextureCache.SetTextureMemoryScope(Active: Boolean);
begin
  {$IFDEF GC_VULKAN_TEXTURES}
  FTextureMemoryScoped := Active;
  if FDecoder <> nil then
  begin
    FDecoder.FTextureMemoryScoped := Active;
    if Active then
      Inc(FDecoder.FTextureValidationEpoch);
  end;
  {$ENDIF}
end;

procedure TGXVulkanTextureCache.InvalidateTextureMemory;
begin
  {$IFDEF GC_VULKAN_TEXTURES}
  if (FDecoder <> nil) and FTextureMemoryScoped then
    Inc(FDecoder.FTextureValidationEpoch);
  {$ENDIF}
end;

procedure TGXVulkanTextureCache.Synchronize;
begin
  {$IFDEF GC_VULKAN_TEXTURES}
  if (FDecoder <> nil) and ((FDecoder.FCommandWorker <> nil) or FDecoder.FAttachmentDirty) then
  begin
    FDecoder.FlushAttachments;
    FDecoder.FlushDraws;
  end;
  {$ENDIF}
end;

function TGXVulkanTextureCache.UsesPackedEFBReadback: Boolean;
begin
  {$IFDEF GC_VULKAN_TEXTURES}
  Result := (FDecoder <> nil) and FDecoder.FPackedEFBReadback;
  {$ELSE}
  Result := False;
  {$ENDIF}
end;

function TGXVulkanTextureCache.SupportsDepthPlane: Boolean;
begin
  {$IFDEF GC_VULKAN_TEXTURES}
  Result := FDecoder <> nil;
  {$ELSE}
  Result := False;
  {$ENDIF}
end;

function TGXVulkanTextureCache.AcceptsFullXF: Boolean;
begin
  {$IFDEF GC_VULKAN_TEXTURES}
  Result := AcceptsGeometry and ((FDecoder = nil) or not FDecoder.FFullXFFailed);
  {$ELSE}
  Result := False;
  {$ENDIF}
end;

function TGXVulkanTextureCache.AcceptsAttachmentEFB: Boolean;
begin
  {$IFDEF GC_VULKAN_TEXTURES}
  Result := (FDecoder <> nil) and FDecoder.FAttachmentRequested and not FDecoder.FAttachmentFailed;
  {$ELSE}
  Result := False;
  {$ENDIF}
end;

function TGXVulkanTextureCache.AcceptsRasterSetup: Boolean;
begin
  {$IFDEF GC_VULKAN_TEXTURES}
  Result := AcceptsGeometry and ((FDecoder = nil) or not FDecoder.FRasterSetupFailed);
  {$ELSE}
  Result := False;
  {$ENDIF}
end;

function TGXVulkanTextureCache.AcceptsRaster: Boolean;
begin
  {$IFDEF GC_VULKAN_TEXTURES}
  Result := AcceptsGeometry and ((FDecoder = nil) or
    (FDecoder.FCompute.Graphics and not FDecoder.FRasterFailed and
    (FDecoder.FCompute.Features.PixelInterlock or (FDecoder.FAttachmentRequested and not FDecoder.FAttachmentFailed)) and
    (FDecoder.FCompute.Properties.limits.subPixelPrecisionBits >= 4) and
    (FDecoder.FCompute.Properties.limits.standardSampleLocations <> 0)));
  {$ELSE}
  Result := False;
  {$ENDIF}
end;

function TGXVulkanTextureCache.AcceptsGeometry: Boolean;
begin
  {$IFDEF GC_VULKAN_TEXTURES}
  Result := not FFailed and not FDrawFailed;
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

function TGXVulkanTextureCache.SupportsPixelMetrics: Boolean;
begin
  {$IFDEF GC_VULKAN_TEXTURES}
  Result := not FFailed and not FDrawFailed;
  {$ELSE}
  Result := False;
  {$ENDIF}
end;

procedure TGXVulkanTextureCache.CollectPixelMetrics(var Metrics: TGXPixelMetrics);
begin
  {$IFDEF GC_VULKAN_TEXTURES}
  if FDecoder <> nil then
    FDecoder.CollectPixelMetrics(Metrics);
  {$ENDIF}
end;

procedure TGXVulkanTextureCache.DiscardPixelMetrics;
begin
  {$IFDEF GC_VULKAN_TEXTURES}
  if FDecoder <> nil then
    FDecoder.DiscardPixelMetrics;
  {$ENDIF}
end;

{$IFDEF GC_VULKAN_TEXTURES}
type
  TGXVulkanFrame = class(TInterfacedObject, IGXVulkanFrame)
  private
    FBuffer: TVulkanBuffer;
    function GetBuffer: TVulkanBuffer;
  public
    constructor Create(Buffer: TVulkanBuffer);
  end;

constructor TGXVulkanFrame.Create(Buffer: TVulkanBuffer);
begin
  inherited Create;
  FBuffer := Buffer;
end;

function TGXVulkanFrame.GetBuffer: TVulkanBuffer;
begin
  Result := FBuffer;
end;

procedure TGXVulkanTextureCache.ConfigureDisplay(const Display: IGXDisplayDevice; PendingMemoryCopy: PGameCubeRAMRange; RAMVersions: PGameCubeRAMVersions);
begin
  if FDecoder = nil then
  begin
    Supports(Display, IGameCubeDisplayDevice, FDisplay);
    FPendingMemoryCopy := PendingMemoryCopy;
    FRAMVersions := RAMVersions;
  end;
end;

function TGXVulkanTextureCache.PendingCopyRanges(var Ranges: array of TGameCubeRAMRange): Integer;
begin
  if (FDecoder = nil) or (FDecoder.FMemoryCopyCount > Length(Ranges)) then
    Exit(-1);
  Result := FDecoder.FMemoryCopyCount;
  for var Index := 0 to Result - 1 do
    Ranges[Index] := FDecoder.FMemoryCopies[Index].Range;
end;

function TGXVulkanTextureCache.PendingCopyTouches(Address, Count: Cardinal): Boolean;
begin
  if FDecoder = nil then
    Exit(True);
  for var Index := 0 to FDecoder.FMemoryCopyCount - 1 do
    if FDecoder.FMemoryCopies[Index].TouchesRAM(Address, Count) then
      Exit(True);
  Result := False;
end;

procedure TGXVulkanTextureCache.ResolveMemoryCopy;
begin
  if FDecoder <> nil then
    FDecoder.ResolveMemoryCopy;
end;

procedure TGXVulkanTextureCache.ResolveMemoryCopy(Address, Count: Cardinal);
begin
  if FDecoder <> nil then
    FDecoder.ResolveMemoryCopy(Address, Count);
end;

function TGXVulkanTextureCache.CanUseTextureCopy(Address, Count: Cardinal): Boolean;
begin
  Result := (FDecoder <> nil) and FDecoder.CanUseTextureCopy(Address, Count);
end;

procedure TGXVulkanTextureCache.ResetDeviceCopies;
begin
  if FDecoder <> nil then
  begin
    FDecoder.DiscardXFB;
    for var Slot := 0 to High(FDecoder.FResidentEFBTextures) do
    begin
      FDecoder.FResidentEFBTextures[Slot].Range.Limit := 0;
      FDecoder.FResidentEFBTextures[Slot].Readback := nil;
    end;
    FDecoder.FResidentEFBRange := Default(TGameCubeRAMRange);
    FDecoder.FResidentEFBClock := 0;
  end;
end;

function TGXVulkanTextureCache.UploadDisplayFrame(const Frame: TGameCubeXFBFrame): IGXDeviceFrame;
begin
  Result := nil;
  if FFailed or (FDisplay = nil) or Frame.IsEmpty then
    Exit;
  try
    if FDecoder = nil then
      FDecoder := TGXVulkanTextures.Create(FShaderStorage, FDisplay, FPendingMemoryCopy, FRAMVersions, FShaderTitle);
    var Buffer := FDecoder.ConvertDisplay(Frame.Layout, Frame.YUYV, False);
    if Buffer <> nil then
    begin
      var Surface: IGXVulkanFrame := TGXVulkanFrame.Create(Buffer);
      Result := Surface;
    end;
  except
    on E: EVulkanError do
      FFailed := True;
  end;
end;

function TGXVulkanTextureCache.BuildDisplayFrame(const Layout: TGameCubeScanout; const RAM: TGameCubeRAM): IGXDeviceFrame;
begin
  Result := nil;
  if FDecoder <> nil then
  begin
    var Buffer := FDecoder.BuildDisplayFrame(Layout, RAM);
    if Buffer <> nil then
    begin
      var Frame: IGXVulkanFrame := TGXVulkanFrame.Create(Buffer);
      Result := Frame;
    end;
  end;
end;
{$ENDIF}

function TGXVulkanTextureCache.AttachmentDrawCount: UInt64;
begin
  Result := 0;
  {$IFDEF GC_VULKAN_TEXTURES}
  if FDecoder <> nil then
    Result := FDecoder.FAttachmentDrawCount;
  {$ENDIF}
end;

function TGXVulkanTextureCache.AttachmentBlendCount: UInt64;
begin
  Result := 0;
  {$IFDEF GC_VULKAN_TEXTURES}
  if FDecoder <> nil then
    Result := FDecoder.FAttachmentBlendCount;
  {$ENDIF}
end;

function TGXVulkanTextureCache.ResidentEFBTextureHits: UInt64;
begin
  Result := 0;
  {$IFDEF GC_VULKAN_TEXTURES}
  if FDecoder <> nil then
    Result := FDecoder.FResidentEFBHits;
  {$ENDIF}
end;

function TGXVulkanTextureCache.SpecializedTevDrawCount: UInt64;
begin
  Result := 0;
  {$IFDEF GC_VULKAN_TEXTURES}
  if FDecoder <> nil then
    Result := FDecoder.FSpecializedTevDraws;
  {$ENDIF}
end;

function TGXVulkanTextureCache.IndexedDrawCount: UInt64;
begin
  Result := 0;
  {$IFDEF GC_VULKAN_TEXTURES}
  if FDecoder <> nil then
    Result := FDecoder.FIndexedDrawCount;
  {$ENDIF}
end;

function TGXVulkanTextureCache.RenderPassCount: UInt64;
begin
  Result := 0;
  {$IFDEF GC_VULKAN_TEXTURES}
  if FDecoder <> nil then
    Result := FDecoder.FRenderPassCount;
  {$ENDIF}
end;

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

