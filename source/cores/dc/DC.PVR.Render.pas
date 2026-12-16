unit DC.PVR.Render;

// Software CORE (ISP/TSP) for PowerVR2: walks the region array, renders each
// 32x32 tile from the decoded display lists and writes it to the framebuffer.
// Per tile: opaque and punch-through lists with depth test and deferred
// shading, opaque modifier volumes, then translucent lists either presorted
// or sorted per pixel back to front (depth peeling), translucent modifier
// volumes, fog, blending and the framebuffer packing with optional dither.
// Tiles are independent; a render prepares textures first and triangles
// (on a worker, when the tiles run there) before the tiles, so tiles can run
// on worker threads.
// References: Marcus Comstedt's PowerVR pages, KallistiOS pvr headers.
{$IFDEF DC_CHECKED}{$Q+}{$R+}{$ELSE}{$O+}{$Q-}{$R-}{$ENDIF}
{$POINTERMATH ON}
{$TYPEDADDRESS ON}
{$EXCESSPRECISION OFF}

interface

{$IF Defined(CPUARM64) and Defined(ANDROID)}
{$DEFINE PVR_NEON}
{$ENDIF}

uses
  {$IFDEF PVR_NEON}
  HW.JIT,
  {$ENDIF}
  System.SysUtils, System.Math, System.Classes, System.SyncObjs, DC.Types,
  DC.Memory, DC.PVR, DC.PVR.TA, DC.PVR.Texture, DC.PVR.Scanout,
  Core.Emulation.Types;

const
  TileSize = 32;

type
  {$IFDEF PVR_NEON}
  // Fixed offsets for the leaf routine below. The texture cache owns
  // Texels until all workers have completed the current scene.
  TFilteredPixel = packed record
    EA, EB, EC: array[0..1] of Single;
    InvArea: Single;
    IgnoreAlpha: Cardinal;
    Z: array[0..2] of Double;
    UV: array[0..2, 0..1] of Single;
    Width, Height: Integer;
    Texels: PCardinal;
    Modulate, AddRGB, Flags, FogTSP: Cardinal;
    Channels: array[0..2] of Pointer; // PVertexChannels, valid until the scene completes
    FlipSize, ClampMask: array[0..1] of Cardinal;
    CompositeMode: Cardinal;
  end;

  PFilteredPixel = ^TFilteredPixel;

  TPack565 = procedure(Src: PCardinal; Dest: PWord; Noise: Cardinal); cdecl;

  TDepthSpan = procedure(Plane, Depth: PSingle; Tags: PInteger; Fresh: PByte; Index, Count, Mode: Integer; Offsets: PSingle; PX, ZY: Single); cdecl;

  TFilterProc = function(Params: PFilteredPixel; Dest, BlendMode: Cardinal; PX, PY: Single): Int64; cdecl;
  {$ENDIF}

  // A triangle ready for rasterization: edge and plane equations in pixel
  // space (pixel centres at +0.5).

  TRenderTri = record
    Poly: Integer;
    V0, V1, V2: Integer;          // vertex indices in the context
    EA, EB, EC: array[0..2] of Single;
    ZA, ZB, ZC: Single;           // 1/w plane: Z = ZC + ZA * (x - X0) + ZB * (y - Y0)
    X0, Y0: Single;
    InvArea: Single;
    MinX, MinY, MaxX, MaxY: Integer;
    // Modifier volume membership.
    Volume: Integer;
    // Edges owning the samples on them (left and top edges).
    TopLeft: array[0..2] of Boolean;
    // Mipmap level of the texture and of the second parameter set's.
    Level, Level1: SmallInt;
    UniformBase, UniformOffset, Solid, SimpleModulate: Boolean;
    ModulateColor: Cardinal;
    // For RowSpan, per edge with EA <> 0: the edge's X at Y = 0 and its
    // slope (EA * X + EB * Y + EC = 0).
    SpanBase, SpanSlope: array[0..2] of Double;
    {$IFDEF PVR_NEON}
    Filter: TFilteredPixel;
    {$ENDIF}
  end;

  PRenderTri = ^TRenderTri;

  TRenderPoly = record
    Texture, Texture1: TPVRTexture;
    Shadow: Boolean;              // affected by modifier volumes
    Translucent, PunchThrough: Boolean;
  end;

  PRenderPoly = ^TRenderPoly;

  // A Gouraud vertex's base and offset colour channels (B, G, R, A) as
  // floating point.
  TChannels = array[0..3] of Single;

  TVertexChannels = record
    Base, Offset: TChannels;
  end;

  PVertexChannels = ^TVertexChannels;

  TTileColors = array[0..TileSize * TileSize - 1] of Cardinal;

  PTileColors = ^TTileColors;

  TTileDraw = record
    Revision: Int64;
    A, B, C: TPVRVertex;
    ISP, TSP, PCW, TCW: Cardinal;
    Kind, List: Word;
  end;

  TCachedTile = record
    Draws: TArray<TTileDraw>;
    Count: Integer;
    Control, Background, Depth, PTRef: Cardinal;
    Colors: TTileColors;
  end;

  TFieldTile = record
    Colors: TTileColors;
    Written: Boolean;
  end;

  TTileBuffers = record
    Depth: array[0..TileSize * TileSize - 1] of Single;
    Tag: array[0..TileSize * TileSize - 1] of Integer;   // triangle index, -1 background
    Color: TTileColors;
    Modified: array[0..TileSize * TileSize - 1] of Byte; // modifier volume result
    Stencil: array[0..TileSize * TileSize - 1] of Byte;
    Fresh: array[0..TileSize * TileSize - 1] of Byte;    // shaded in this entry
    PeelDepth: array[0..TileSize * TileSize - 1] of Single;
    PeelTag: array[0..TileSize * TileSize - 1] of Integer;
    BestDepth: array[0..TileSize * TileSize - 1] of Single;
    BestTag: array[0..TileSize * TileSize - 1] of Integer;
  end;

  PTileBuffers = ^TTileBuffers;

  TFragment = record
    Z: Single;
    Tag, Prev: Integer;
  end;

  // Newest first. Prepending keeps a single index per pixel and writes
  // each fragment once without patching the previous fragment.
  TFragmentBuffer = record
    Head: array[0..TileSize * TileSize - 1] of Integer;
    Items: TArray<TFragment>;
    SortZ: array[0..255] of Single;
    SortTag: array[0..255] of Integer;
  end;

  PFragmentBuffer = ^TFragmentBuffer;

  TRegionEntry = record
    Control: Cardinal;
    Lists: array[0..4] of Cardinal;
    Pass: Integer;
  end;

  TDCRenderer = class;

  // Renders groups of region entries on its own tile buffers.
  TDCRenderWorker = class(TThread)
  private
    FOwner: TDCRenderer;
    FSlot: Integer;
    FStart: TEvent;
  protected
    procedure Execute; override;
  public
    constructor Create(Owner: TDCRenderer; Slot: Integer);
    destructor Destroy; override;
  end;

  TDCRenderer = class
  private
    FMemory: TDCMemory;
    FPVR: TDCPVR;
    FTA: TDCTA;
    FTextures: TPVRTextureCache;
    FOwnTextures: Boolean;
    FContext, FSnapshot: TPVRContext;
    FTris: TArray<TRenderTri>;
    FTriCount: Integer;
    FPolys: TArray<TRenderPoly>;
    // Per vertex of Gouraud strips.
    FChannels: TArray<TVertexChannels>;
    // Triangles per tile and list: Bins[tile][list] -> indices.
    FBinStart: TArray<Integer>;
    FBinCount: TArray<Integer>;
    FBinItems: TArray<Integer>;
    FTilesX, FTilesY: Integer;
    FEntries: TArray<TRegionEntry>;
    FBackground: Cardinal;
    FBackgroundDepth: Single;
    FPalette: array[0..1023] of Cardinal;
    FPaletteHash: UInt64;
    FConstantFog: Integer; // -1 when the table depends on depth
    FFogTable: array[0..127] of Word;
    FFogScale: Double;
    FFogColorRAM, FFogColorVert: Cardinal;
    // Registers the tile workers use, as they were at the render start.
    FShadowScale, FPTAlphaRef, FFBCtrl, FFBStride, FFBBase, FFBClipX, FFBClipY: Cardinal;
    FBusy: Boolean;
    FBuffers: TArray<TTileBuffers>;
    FFragments: TArray<TFragmentBuffer>;
    // Region entries grouped per tile (work items, in any order on the
    // workers) and whether an entry starts its tile from the background.
    FEntryTile, FItemStart, FItemEntries: TArray<Integer>;
    FEntryReset: TArray<Boolean>;
    FItemCount: Integer;
    FNextGroup: Integer;
    FPending: Integer;
    FWorkers: TArray<TDCRenderWorker>;
    FDone: TEvent;
    FThreads: Integer;
    // Closing instruction of each modifier volume (1 inside, 2 outside).
    FVolumeMode: TArray<Byte>;
    FScaleX: Integer;
    FFieldY: Integer;
    FFieldCenterWeight, FFieldNeighborWeight: Cardinal;
    FFieldTiles: TArray<TFieldTile>;
    FTileCache: TArray<TCachedTile>;
    FCacheEnabled, FFastRaster, FReduceLayers, FDenseScene, FReduce3D: Boolean;
    FSampleShift, FSampleMask, FXShift, FXMask: Integer;
    FCullValue: Single;
    // Triangles still to set up for the current render (by the first thread
    // rendering tiles).
    FSetupPending: Boolean;
    FDependency: TDCRenderer;
    FTextureStride: Integer;
    FPaletteFormat: Cardinal;
    FISP: IEmulationRasterBatch;
    FISPInput, FISPResult: TArray<Single>;
    FISPTile: TArray<Integer>;
    FISPReady: Boolean;
    FISPJob: IEmulationRasterJob;
    FISPData: PSingle;
    FISPWaiting: Integer;
    FItemOrder: TArray<Integer>;
    FSetupLock: TCriticalSection;
    {$IFDEF PVR_NEON}
    FFilterCode: TJitAsm;
    FDepthSpan: TDepthSpan;
    FPack565: TPack565;
    FFilter: TFilterProc;
    function ShadeGeneric(Tri: Integer; PX, PY: Single; Modified: Boolean; Dest: Cardinal; out Alpha: Integer): Cardinal;
    {$ENDIF}
    function RenderCached(N, Slot: Integer): Boolean;
    procedure OrderGroups;
    function ResolveISP: Boolean;
    procedure ReleaseISP;
    procedure SetThreads(Value: Integer);
    procedure Setup;
    procedure RasterOpaqueTiles;
    procedure PackShading(const P: TPVRISPParams; var Next: Integer);
    procedure InvalidateTarget;
    function CanQueueTexture: Boolean;
    procedure EnsureSetup;
    procedure RenderGroups(Slot: Integer);
    procedure PrepareEntries;
    procedure RenderEntry(N, Slot: Integer);
    procedure RenderTiles(First, Count, Slot: Integer);
    procedure Prepare;
    procedure AddTriangle(Poly: Integer; I0, I1, I2: Integer; Volume: Integer);
    procedure Bin;
    procedure ReadRegions;
    procedure ReadBackground;
    function ShadePixel(Tri: Integer; PX, PY: Single; Modified: Boolean; Dest: Cardinal; out Alpha: Integer): Cardinal;
    function Fog(Color: Cardinal; TSP: Cardinal; Z: Single; const V: TPVRVertex): Cardinal;
    procedure RasterOpaque(B: PTileBuffers; TileX, TileY, List, Pass: Integer; Sample: Integer = -1);
    procedure ApplyVolumes(B: PTileBuffers; TileX, TileY, List, Pass: Integer; Translucent: Boolean);
    procedure ShadeOpaque(B: PTileBuffers; TileX, TileY: Integer);
    function CompositeSlow(Tri: Integer; PX, PY: Single; Modified: Boolean; Dest: Cardinal): Cardinal;
    function Composite(Tri: Integer; PX, PY: Single; Modified: Boolean; Dest: Cardinal): Cardinal; inline;
    procedure RasterTranslucent(B: PTileBuffers; F: PFragmentBuffer; TileX, TileY, Pass: Integer; Presort: Boolean);
    procedure WriteTile(const Colors: TTileColors; TileX, TileY: Integer);
    procedure WriteField;
    function DepthPass(Mode: Cardinal; Z, Stored: Single): Boolean; inline;
  public
    PolygonsRendered: Integer;
    constructor Create(Memory: TDCMemory; PVR: TDCPVR; TA: TDCTA; Share: TDCRenderer = nil);
    destructor Destroy; override;
    // Renders the scene selected by PARAM_BASE/REGION_BASE; returns the
    // number of tiles drawn.
    function Render(Previous: TDCRenderer = nil): Integer;
    // Every tile of the current render, on Threads threads (the caller's
    // included). Tiles are independent, so the result does not depend on it.
    procedure RenderAll;
    // Returns True when the caller must protect the target until Wait.
    // The texture pass snapshots the TA. Its dependent display pass reads
    // textures on the worker, so the caller also protects the inputs.
    function RenderAsync: Boolean;
    function TextureSpan: Cardinal;
    procedure Wait;
    function FramebufferFirst: Cardinal;
    function FramebufferLast: Cardinal;
    property ISP: IEmulationRasterBatch read FISP write FISP;
    property Busy: Boolean read FBusy;
    property Context: TPVRContext read FContext;
    function TileCount: Integer;
    property DenseScene: Boolean read FDenseScene write FDenseScene;
    property ReduceLayers: Boolean read FReduceLayers write FReduceLayers;
    property Reduce3D: Boolean read FReduce3D write FReduce3D;
    property FastRaster: Boolean read FFastRaster write FFastRaster;
    property CacheTiles: Boolean read FCacheEnabled write FCacheEnabled;
    property Threads: Integer read FThreads write SetThreads;
  end;

implementation

uses
  System.Generics.Collections;

const
  // Match PVRISPShader's triangle layout and reserved edge-replay tag.
  ISPHeaderWords = 6;
  ISPEntryWords = ISPHeaderWords + 1 + 4; // head, link, optional continuation
  ISPTriWords = 20;
  ISPFinished = -2;
  ISPReplayColor = $0157CDEF;
  ISPReplayTag = 131072;
  PVRISPBackgndD = $088;
  PVRISPBackgndT = $08C;
  PVRFPUShadScale = $074;
  PVRFPUCullVal = $078;
  PVRFPUParamCfg = $07C;
  PVRHalfOffset = $080;
  PVRFogColRAM = $0B0;
  PVRFogColVert = $0B4;
  PVRFogDensity = $0B8;
  PVRTextControl = $0E4;
  PVRYCoeff = $118;
  PVRFogTable = $200;
  PVRPalette = $1000;
  DitherMatrix: array[0..15] of Byte = (0, 4, 1, 5, 6, 2, 7, 3, 1, 5, 0, 4, 7, 3, 6, 2);

function ARGB(A, R, G, B: Integer): Cardinal; inline;
begin
  Result := (Cardinal(A) shl 24) or (Cardinal(R) shl 16) or (Cardinal(G) shl 8) or Cardinal(B);
end;

function Clamp255(V: Integer): Integer; inline;
begin
  if V < 0 then
    Result := 0
  else if V > 255 then
    Result := 255
  else
    Result := V;
end;

function Lerp8(A, B, T: Integer): Integer; inline;
begin
  Result := A + ((B - A) * T + 127) div 255;
end;

// X div 255 for X >= 0 (unsigned: no sign correction).
function Div255(X: Integer): Integer; inline;
begin
  Result := Integer(Cardinal(X) div 255);
end;

{$IFDEF PVR_NEON}
type
  TFilterEmitter = class(TJitAsm);

function EmitPack565(Code: TJitAsm): TPack565;
begin
  var A := TFilterEmitter(Code);
  A.Align(16);
  Result := TPack565(Pointer(A.Here));
  // Two 16-pixel groups. The four horizontal dither values repeat.
  A.D($4E040C50); // dup v16.4s,w2
  A.D($6F0F0611); // ushr v17.16b,v16.16b,#1
  A.D($52800043); // mov w3,#2
  // pack16:
  A.D($4CDF0000); // ld4 {v0.16b,v1.16b,v2.16b,v3.16b},[x0],#64
  A.D($6E300C00); // uqadd v0.16b,v0.16b,v16.16b
  A.D($6E310C21); // uqadd v1.16b,v1.16b,v17.16b
  A.D($6E300C42); // uqadd v2.16b,v2.16b,v16.16b
  A.D($2E213844); // shll v4.8h,v2.8b,#8
  A.D($6E213845); // shll2 v5.8h,v2.16b,#8
  A.D($2E213826); // shll v6.8h,v1.8b,#8
  A.D($6E213827); // shll2 v7.8h,v1.16b,#8
  A.D($2E213812); // shll v18.8h,v0.8b,#8
  A.D($6E213813); // shll2 v19.8h,v0.16b,#8
  A.D($6F1B44C4); // sri v4.8h,v6.8h,#5
  A.D($6F1B44E5); // sri v5.8h,v7.8h,#5
  A.D($6F154644); // sri v4.8h,v18.8h,#11
  A.D($6F154665); // sri v5.8h,v19.8h,#11
  A.D($AC811424); // stp q4,q5,[x1],#32
  A.D($71000463); // subs w3,w3,#1
  A.D($54FFFE01); // b.ne pack16
  A.D($D65F03C0); // ret
  A.Flush;
end;

// Four adjacent opaque samples, with exactly the scalar sequence of
// single-precision operations. Only the two greater depth modes with
// depth writes use this path. No access outside the covered interval.
function EmitDepthSpan(Code: TJitAsm): TDepthSpan;
begin
  var A := TFilterEmitter(Code);
  A.Align(16);
  Result := TDepthSpan(Pointer(A.Here));
  // x0 points at ZA, ZB, ZC and X0. v2 holds the four pixel centres.
  A.D($3DC00003); // ldr q3,[x0]
  A.D($3DC000E2); // ldr q2,[x7]
  A.D($4E040400); // dup v0.4s,v0.s[0]
  A.D($4E040421); // dup v1.4s,v1.s[0]
  A.D($4E1C0464); // dup v4.4s,v3.s[3]
  A.D($4E140465); // dup v5.4s,v3.s[2]
  A.D($4E040C86); // dup v6.4s,w4
  A.D($710018DF); // cmp w6,#6
  A.D($5A9F13E6); // csetm w6,eq
  A.D($4E040CC7); // dup v7.4s,w6
  A.D($6F000430); // mvni v16.4s,#1
  A.D($4E20D442); // fadd v2.4s,v2.4s,v0.4s
  A.D($52800087); // mov w7,#4
  // pixel4:
  A.D($4EA4D451); // fsub v17.4s,v2.4s,v4.4s
  A.D($3DC00032); // ldr q18,[x1]
  A.D($3DC00053); // ldr q19,[x2]
  A.D($B9400069); // ldr w9,[x3]
  A.D($4F839231); // fmul v17.4s,v17.4s,v3.s[0]
  A.D($4EA0AA74); // cmlt v20.4s,v19.4s,#0
  A.D($6EB08E75); // cmeq v21.4s,v19.4s,v16.4s
  A.D($4E25D631); // fadd v17.4s,v17.4s,v5.4s
  A.D($4EA71E94); // orr v20.16b,v20.16b,v7.16b
  A.D($4E21D631); // fadd v17.4s,v17.4s,v1.4s
  // Strict depth, except for a background tie or mode 6. Preserve ISPFinished.
  A.D($4E32E636); // fcmeq v22.4s,v17.4s,v18.4s
  A.D($6EB2E637); // fcmgt v23.4s,v17.4s,v18.4s
  A.D($4E341ED6); // and v22.16b,v22.16b,v20.16b
  A.D($4EB71ED6); // orr v22.16b,v22.16b,v23.16b
  A.D($4E751ED6); // bic v22.16b,v22.16b,v21.16b
  A.D($6EB61E32); // bit v18.16b,v17.16b,v22.16b
  A.D($6EB61CD3); // bit v19.16b,v6.16b,v22.16b
  A.D($0E612AD6); // xtn v22.4h,v22.4s
  A.D($3D800032); // str q18,[x1]
  A.D($3D800053); // str q19,[x2]
  A.D($0E212AD6); // xtn v22.8b,v22.8h
  A.D($1E2602CA); // fmov w10,s22
  A.D($1200C14A); // and w10,w10,#0x01010101
  A.D($2A0A0129); // orr w9,w9,w10
  A.D($B9000069); // str w9,[x3]
  A.D($710010A5); // subs w5,w5,#4
  A.D($5400014D); // b.le done
  // The final vector may overlap. Repeating an identical opaque write is idempotent.
  A.D($710010BF); // cmp w5,#4
  A.D($1A87B0A8); // csel w8,w5,w7,lt
  A.D($4E040D18); // dup v24.4s,w8
  A.D($6E21DB18); // ucvtf v24.4s,v24.4s
  A.D($8B080821); // add x1,x1,x8,lsl #2
  A.D($8B080842); // add x2,x2,x8,lsl #2
  A.D($8B080063); // add x3,x3,x8
  A.D($4E38D442); // fadd v2.4s,v2.4s,v24.4s
  A.D($17FFFFDD); // b pixel4
  // done:
  A.D($D65F03C0); // ret
  A.Flush;
end;

function EmitFilter(Code: TJitAsm): TFilterProc;
begin
  // AArch64 leaf. Volatile registers only. Match ShadePixel's single
  // screen weights, double depth division and single texture coordinates.
  // Never contract the multiply/add pairs. A negative result leaves edge
  // wrapping, invalid coordinates and unusual weights to ShadeGeneric.
  var A := TFilterEmitter(Code);
  Result := TFilterProc(Pointer(A.Here));
  // Inputs x0 = TFilteredPixel, s0 = x, s1 = y. Return -1 for a scalar retry.
  // w1 = destination, w2 = blend instruction or zero for shading only.
  A.D($2A0103E7); // mov w7,w1
  A.D($2A0203E8); // mov w8,w2
  A.D($FD400002); // ldr d2,[x0]
  A.D($FD400403); // ldr d3,[x0,#8]
  A.D($FD400804); // ldr d4,[x0,#16]
  A.D($BD401805); // ldr s5,[x0,#24]
  A.D($0F809042); // fmul v2.2s,v2.2s,v0.s[0]
  A.D($0F819063); // fmul v3.2s,v3.2s,v1.s[0]
  A.D($6D424410); // ldp d16,d17,[x0,#32]
  A.D($FD401812); // ldr d18,[x0,#48]
  A.D($0E23D442); // fadd v2.2s,v2.2s,v3.2s
  A.D($1E6E1007); // fmov d7,#1.0
  A.D($0E24D442); // fadd v2.2s,v2.2s,v4.2s
  A.D($0F859042); // fmul v2.2s,v2.2s,v5.s[0]
  A.D($0E617842); // fcvtl v2.2d,v2.2s
  // Preserve the original precision and operation order (no FMA).
  A.D($5E180443); // dup d3,v2.d[1]
  A.D($1E6238E4); // fsub d4,d7,d2
  A.D($1E620A10); // fmul d16,d16,d2
  A.D($1E630A31); // fmul d17,d17,d3
  A.D($1E635846); // fmin d6,d2,d3
  A.D($1E633884); // fsub d4,d4,d3
  A.D($1E712A05); // fadd d5,d16,d17
  A.D($1E640A52); // fmul d18,d18,d4
  A.D($1E6458C6); // fmin d6,d6,d4
  A.D($1E7228A5); // fadd d5,d5,d18
  A.D($1E6020C8); // fcmp d6,#0.0
  A.D($5400176B); // b.lt fallback
  // Only non-negative weights and finite positive vertex depths.
  A.D($1E6240A6); // fcvt s6,d5
  A.D($1E2600C5); // fmov w5,s6
  A.D($1E651A10); // fdiv d16,d16,d5
  A.D($1E651A31); // fdiv d17,d17,d5
  A.D($1E651A52); // fdiv d18,d18,d5
  A.D($6D43D013); // ldp d19,d20,[x0,#56]
  A.D($FD402415); // ldr d21,[x0,#72]
  A.D($FD402816); // ldr d22,[x0,#80]
  A.D($2E21DAD7); // ucvtf v23.2s,v22.2s
  A.D($1E624210); // fcvt s16,d16
  A.D($1E624231); // fcvt s17,d17
  A.D($1E624252); // fcvt s18,d18
  A.D($0F909273); // fmul v19.2s,v19.2s,v16.s[0]
  A.D($0F919294); // fmul v20.2s,v20.2s,v17.s[0]
  A.D($0F9292B5); // fmul v21.2s,v21.2s,v18.s[0]
  A.D($0E34D673); // fadd v19.2s,v19.2s,v20.2s
  A.D($0E35D673); // fadd v19.2s,v19.2s,v21.2s
  // Repeat both axes by masking the integer coordinate after rounding.
  // Reject unbounded UVs before conversion. Clamp and mirror per tap.
  A.D($B9406806); // ldr w6,[x0,#104]
  A.D($2EB3A674); // umaxp v20.2s,v19.2s,v19.2s
  A.D($1E260281); // fmov w1,s20
  A.D($52A7F002); // mov w2,#0x3f800000
  A.D($6B02003F); // cmp w1,w2
  A.D($54000123); // b.lo in_range
  A.D($0EA0FA74); // fabs v20.2s,v19.2s
  A.D($2EB4A694); // umaxp v20.2s,v20.2s,v20.2s
  A.D($1E260281); // fmov w1,s20
  A.D($52A89002); // mov w2,#0x44800000
  A.D($6B02003F); // cmp w1,w2
  A.D($540013C2); // b.hs fallback
  A.D($36000046); // tbz w6,#0,in_range
  A.D($36201386); // tbz w6,#4,fallback
  // in_range:
  A.D($2E37DE73); // fmul v19.2s,v19.2s,v23.2s
  A.D($0F000438); // movi v24.2s,#1
  A.D($2EB886D8); // sub v24.2s,v22.2s,v24.2s
  A.D($36000166); // tbz w6,#0,linear
  A.D($0E21BA74); // fcvtms v20.2s,v19.2s
  A.D($0E381E94); // and v20.8b,v20.8b,v24.8b
  A.D($0E043E82); // umov w2,v20.s[0]
  A.D($0E0C3E83); // umov w3,v20.s[1]
  A.D($0E043EC4); // umov w4,v22.s[0]
  A.D($F9402C01); // ldr x1,[x0,#88]
  A.D($1B040862); // madd w2,w3,w4,w2
  A.D($BC625820); // ldr s0,[x1,w2,uxtw #2]
  A.D($2F08A400); // uxtl v0.8h,v0.8b
  A.D($1400004A); // b modulate
  // linear:
  A.D($0E617A73); // fcvtl v19.2d,v19.2s
  A.D($6F03F414); // fmov v20.2d,#0.5
  A.D($4EF4D673); // fsub v19.2d,v19.2d,v20.2d
  A.D($D2E80E01); // mov x1,#0x4070000000000000
  A.D($4E080C34); // dup v20.2d,x1
  A.D($6E74DE73); // fmul v19.2d,v19.2d,v20.2d
  A.D($4E61AA73); // fcvtns v19.2d,v19.2d
  // Fractional interpolation weights use 8 bits per axis.
  A.D($0EA12A73); // xtn v19.2s,v19.2d
  A.D($0F380674); // sshr v20.2s,v19.2s,#8
  A.D($0F000435); // movi v21.2s,#1
  A.D($0EB58695); // add v21.2s,v20.2s,v21.2s
  A.D($2EB466B5); // umax v21.2s,v21.2s,v20.2s
  A.D($2EB63EB5); // cmhs v21.2s,v21.2s,v22.2s
  A.D($9E6602A1); // fmov x1,d21
  A.D($B5000161); // cbnz x1,edges
  A.D($F9402C01); // ldr x1,[x0,#88]
  A.D($0E043E82); // umov w2,v20.s[0]
  A.D($0E0C3E83); // umov w3,v20.s[1]
  A.D($0E043EC4); // umov w4,v22.s[0]
  A.D($1B040862); // madd w2,w3,w4,w2
  A.D($8B224821); // add x1,x1,w2,uxtw #2
  A.D($FD400020); // ldr d0,[x1]
  A.D($8B244822); // add x2,x1,w4,uxtw #2
  A.D($FD400041); // ldr d1,[x2]
  A.D($14000020); // b taps
  // edges:
  // Four lanes x, y, x+1, y+1. Reflect before masking, or clamp
  // the unmodified signed coordinate. Handles 1x1 mip levels too.
  A.D($FD404419); // ldr d25,[x0,#136]
  A.D($FD40481A); // ldr d26,[x0,#144]
  A.D($0F000435); // movi v21.2s,#1
  A.D($0EB58695); // add v21.2s,v20.2s,v21.2s
  A.D($6E1806B4); // ins v20.d[1],v21.d[0]
  A.D($4E080739); // dup v25.2d,v25.d[0]
  A.D($4E08075A); // dup v26.2d,v26.d[0]
  A.D($4E080718); // dup v24.2d,v24.d[0]
  A.D($4F00041B); // movi v27.4s,#0
  A.D($4EB98E99); // cmtst v25.4s,v20.4s,v25.4s
  A.D($4EBB669B); // smax v27.4s,v20.4s,v27.4s
  A.D($6E391E99); // eor v25.16b,v20.16b,v25.16b
  A.D($4EB86F7B); // smin v27.4s,v27.4s,v24.4s
  A.D($4E381F39); // and v25.16b,v25.16b,v24.16b
  A.D($6E791F7A); // bsl v26.16b,v27.16b,v25.16b
  A.D($F9402C01); // ldr x1,[x0,#88]
  A.D($0E043F42); // umov w2,v26.s[0]
  A.D($0E0C3F43); // umov w3,v26.s[1]
  A.D($0E043EC4); // umov w4,v22.s[0]
  A.D($0E143F49); // umov w9,v26.s[2]
  A.D($0E1C3F4A); // umov w10,v26.s[3]
  A.D($1B047C63); // mul w3,w3,w4
  A.D($1B047D4A); // mul w10,w10,w4
  A.D($8B234823); // add x3,x1,w3,uxtw #2
  A.D($8B2A482A); // add x10,x1,w10,uxtw #2
  A.D($BC625860); // ldr s0,[x3,w2,uxtw #2]
  A.D($BC625941); // ldr s1,[x10,w2,uxtw #2]
  A.D($BC695862); // ldr s2,[x3,w9,uxtw #2]
  A.D($BC695943); // ldr s3,[x10,w9,uxtw #2]
  A.D($6E0C0440); // ins v0.s[1],v2.s[0]
  A.D($6E0C0461); // ins v1.s[1],v3.s[0]
  // taps:
  A.D($0F0707E3); // movi v3.2s,#255
  A.D($0E231E73); // and v19.8b,v19.8b,v3.8b
  A.D($4E020664); // dup v4.8h,v19.h[0]
  A.D($0E0A0665); // dup v5.4h,v19.h[2]
  A.D($4F00A426); // movi v6.8h,#1,lsl #8
  A.D($2E6584C7); // sub v7.4h,v6.4h,v5.4h
  A.D($6E6484C6); // sub v6.8h,v6.8h,v4.8h
  A.D($0E813802); // zip1 v2.2s,v0.2s,v1.2s
  A.D($0E817803); // zip2 v3.2s,v0.2s,v1.2s
  A.D($2F08A442); // uxtl v2.8h,v2.8b
  A.D($2F08A463); // uxtl v3.8h,v3.8b
  A.D($4E669C42); // mul v2.8h,v2.8h,v6.8h
  A.D($4E649462); // mla v2.8h,v3.8h,v4.8h
  A.D($2E67C040); // umull v0.4s,v2.4h,v7.4h
  A.D($6E024042); // ext v2.16b,v2.16b,v2.16b,#8
  A.D($2E658040); // umlal v0.4s,v2.4h,v5.4h
  A.D($0F108C00); // rshrn v0.4h,v0.4s,#16
  // modulate:
  // Modulation and saturating RGB offset in B,G,R,A order.
  A.D($FD403001); // ldr d1,[x0,#96]
  // v16..18 still contain the original single perspective weights.
  // Each vertex has a 16-byte BGRA vector and a 16-byte offset vector.
  A.D($721F08DF); // tst w6,#0xe
  A.D($54000420); // b.eq constant_color
  A.D($A9470801); // ldp x1,x2,[x0,#112]
  A.D($F9404003); // ldr x3,[x0,#128]
  A.D($36080206); // tbz w6,#1,offset_color
  A.D($3DC00022); // ldr q2,[x1]
  A.D($3DC00043); // ldr q3,[x2]
  A.D($3DC00064); // ldr q4,[x3]
  A.D($4F909042); // fmul v2.4s,v2.4s,v16.s[0]
  A.D($4F919063); // fmul v3.4s,v3.4s,v17.s[0]
  A.D($4F929084); // fmul v4.4s,v4.4s,v18.s[0]
  A.D($4E23D442); // fadd v2.4s,v2.4s,v3.4s
  A.D($4E24D442); // fadd v2.4s,v2.4s,v4.4s
  A.D($6E21A842); // fcvtnu v2.4s,v2.4s
  A.D($2E614842); // uqxtn v2.4h,v2.4s
  A.D($2E214842); // uqxtn v2.8b,v2.8h
  A.D($6E040441); // ins v1.s[0],v2.s[0]
  A.D($36100066); // tbz w6,#2,offset_color
  A.D($52801FE4); // mov w4,#255
  A.D($4E071C81); // ins v1.b[3],w4
  // offset_color:
  A.D($361801C6); // tbz w6,#3,constant_color
  A.D($3DC00422); // ldr q2,[x1,#16]
  A.D($3DC00443); // ldr q3,[x2,#16]
  A.D($3DC00464); // ldr q4,[x3,#16]
  A.D($4F909042); // fmul v2.4s,v2.4s,v16.s[0]
  A.D($4F919063); // fmul v3.4s,v3.4s,v17.s[0]
  A.D($4F929084); // fmul v4.4s,v4.4s,v18.s[0]
  A.D($4E23D442); // fadd v2.4s,v2.4s,v3.4s
  A.D($4E24D442); // fadd v2.4s,v2.4s,v4.4s
  A.D($6E21A842); // fcvtnu v2.4s,v2.4s
  A.D($2E614842); // uqxtn v2.4h,v2.4s
  A.D($2E214842); // uqxtn v2.8b,v2.8h
  A.D($4E071FE2); // ins v2.b[3],wzr
  A.D($6E0C0441); // ins v1.s[1],v2.s[0]
  // constant_color:
  A.D($B9401C01); // ldr w1,[x0,#28]
  A.D($34000061); // cbz w1,alpha
  A.D($52801FE1); // mov w1,#255
  A.D($4E0E1C20); // ins v0.h[3],w1
  // alpha:
  A.D($2F08A421); // uxtl v1.8h,v1.8b
  A.D($0E619C00); // mul v0.4h,v0.4h,v1.4h
  A.D($0F048402); // movi v2.4h,#128
  A.D($0E628400); // add v0.4h,v0.4h,v2.4h
  A.D($2F181400); // usra v0.4h,v0.4h,#8
  A.D($2F180400); // ushr v0.4h,v0.4h,#8
  A.D($6E014021); // ext v1.16b,v1.16b,v1.16b,#8
  A.D($0E618400); // add v0.4h,v0.4h,v1.4h
  A.D($0F0787E2); // movi v2.4h,#255
  A.D($2E626C00); // umin v0.4h,v0.4h,v2.4h
  A.D($0E212800); // xtn v0.8b,v0.8h
  A.D($340001E8); // cbz w8,store
  A.D($1E2700E1); // fmov s1,w7
  A.D($71006D1F); // cmp w8,#27
  A.D($54000080); // b.eq inverse
  // SrcAlpha and OneMinusSrcAlpha, including the alpha channel.
  A.D($0E070402); // dup v2.8b,v0.b[3]
  A.D($2E205843); // mvn v3.8b,v2.8b
  A.D($14000003); // b combine
  // inverse:
  // OneMinusDstColor and OneMinusSrcColor.
  A.D($2E205822); // mvn v2.8b,v1.8b
  A.D($2E205803); // mvn v3.8b,v0.8b
  // combine:
  A.D($2E22C004); // umull v4.8h,v0.8b,v2.8b
  A.D($2E238024); // umlal v4.8h,v1.8b,v3.8b
  // Both numerators are at most 65025. Exact rounded division by 255.
  A.D($0F048403); // movi v3.4h,#128
  A.D($0E638484); // add v4.4h,v4.4h,v3.4h
  A.D($2F181484); // usra v4.4h,v4.4h,#8
  A.D($0F088480); // shrn v0.8b,v4.8h,#8
  // store:
  A.D($1E260000); // fmov w0,s0
  A.D($AA058000); // orr x0,x0,x5,lsl #32
  A.D($D65F03C0); // ret
  // fallback:
  A.D($92800000); // mov x0,#-1
  A.D($D65F03C0); // ret
  A.Flush;
end;
{$ENDIF}

{ TDCRenderer }

constructor TDCRenderer.Create(Memory: TDCMemory; PVR: TDCPVR; TA: TDCTA; Share: TDCRenderer);
begin
  inherited Create;
  FMemory := Memory;
  FPVR := PVR;
  FTA := TA;
  FFastRaster := True;
  // Dependent passes never call Prepare concurrently. A shared cache
  // lets a feedback pass sample the same image as the display pass.
  FOwnTextures := Share = nil;
  if FOwnTextures then
    FTextures := TPVRTextureCache.Create(Memory)
  else
    FTextures := Share.FTextures;
  FDone := TEvent.Create(nil, False, False, '');
  FSetupLock := TCriticalSection.Create;
  {$IFDEF PVR_NEON}
  FFilterCode := CreateJitLeafAsm(4096);
  if FFilterCode <> nil then
  begin
    FFilter := EmitFilter(FFilterCode);
    FDepthSpan := EmitDepthSpan(FFilterCode);
    FPack565 := EmitPack565(FFilterCode);
  end;
  {$ENDIF}
  SetThreads(Min(8, Max(1, TThread.ProcessorCount - 1)));
end;

destructor TDCRenderer.Destroy;
begin
  SetThreads(1);
  {$IFDEF PVR_NEON}
  FFilterCode.Free;
  {$ENDIF}
  FSetupLock.Free;
  FDone.Free;
  FSnapshot.Free;
  if FOwnTextures then
    FTextures.Free;
  inherited;
end;

procedure TDCRenderer.SetThreads(Value: Integer);
begin
  Wait;
  Value := EnsureRange(Value, 1, 32);
  for var W in FWorkers do
  begin
    W.Terminate;
    W.FStart.SetEvent;
    W.WaitFor;
    W.Free;
  end;
  FWorkers := nil;
  FThreads := Value;
  SetLength(FBuffers, Value);
  SetLength(FFragments, Value);
  SetLength(FWorkers, Value - 1);
  for var I := 0 to Value - 2 do
    FWorkers[I] := TDCRenderWorker.Create(Self, I + 1);
end;

{ TDCRenderWorker }

constructor TDCRenderWorker.Create(Owner: TDCRenderer; Slot: Integer);
begin
  FOwner := Owner;
  FSlot := Slot;
  FStart := TEvent.Create(nil, False, False, '');
  inherited Create(False);
end;

destructor TDCRenderWorker.Destroy;
begin
  inherited;
  FStart.Free;
end;

procedure TDCRenderWorker.Execute;
begin
  // The rasterizer's floating point: nearest rounding, no traps.
  SetExceptionMask(exAllArithmeticExceptions);
  SetRoundMode(rmNearest);
  while True do
  begin
    FStart.WaitFor(INFINITE);
    if Terminated then
      Break;
    FOwner.RenderGroups(FSlot);
    if TInterlocked.Decrement(FOwner.FPending) = 0 then
      FOwner.FDone.SetEvent;
  end;
end;

procedure TDCRenderer.EnsureSetup;
begin
  FSetupLock.Enter;
  try
    if FDependency <> nil then
    begin
      FDependency.Wait;
      FDependency := nil;
      if FSetupPending then
        Prepare;
      InvalidateTarget;
    end;
    if FSetupPending then
    begin
      FSetupPending := False;
      Setup;
    end;
  finally
    FSetupLock.Leave;
  end;
end;

// While the ISP runs, claim groups without GPU dependencies first.
// Passes of one tile must stay together and in their original order.
procedure TDCRenderer.OrderGroups;
begin
  if Length(FItemOrder) < FItemCount then
    SetLength(FItemOrder, FItemCount);
  var Front := 0;
  var Back := FItemCount;
  for var G := 0 to FItemCount - 1 do
  begin
    var NeedsISP := False;
    for var K := FItemStart[G] to FItemStart[G + 1] - 1 do
      if FISPTile[FItemEntries[K]] >= 0 then
      begin
        NeedsISP := True;
        Break;
      end;
    if NeedsISP then
    begin
      Dec(Back);
      FItemOrder[Back] := G;
    end
    else
    begin
      FItemOrder[Front] := G;
      Inc(Front);
    end;
  end;
  // Restore traversal order within the GPU partition for spatial locality.
  var Last := FItemCount - 1;
  while Back < Last do
  begin
    var Item := FItemOrder[Back];
    FItemOrder[Back] := FItemOrder[Last];
    FItemOrder[Last] := Item;
    Inc(Back);
    Dec(Last);
  end;
end;

function TDCRenderer.ResolveISP: Boolean;
begin
  // Only the first dependent worker waits on the fence and invalidates
  // host memory. Publish either the mapped pointer or a CPU replay.
  if TInterlocked.CompareExchange(FISPWaiting, 0, 0) <> 0 then
  begin
    FSetupLock.Enter;
    try
      if FISPWaiting <> 0 then
      begin
        var Data: Pointer;
        if FISPJob.TryMap(True, Data) then
          FISPData := Data;
        TInterlocked.Exchange(FISPWaiting, 0);
      end;
    finally
      FSetupLock.Leave;
    end;
  end;
  Result := FISPData <> nil;
end;

procedure TDCRenderer.ReleaseISP;
begin
  FISPReady := False;
  FISPData := nil;
  FISPWaiting := 0;
  FISPJob := nil;
end;

// Only self-contained tiles with a single pass, no modifiers, no fog
// and no field filter. Compare actual inputs, including the texture
// decode serial, in draw order. Always transfer to the current VRAM.
function TDCRenderer.RenderCached(N, Slot: Integer): Boolean;
begin
  Result := False;
  var Tile := FEntryTile[N];
  var E := FEntries[N];
  if not FEntryReset[N] or ((E.Control and $10000000) <> 0) then
    Exit;
  var M := @FTileCache[Tile];
  var Same := (M.Control = E.Control) and (M.Background = FBackground) and
    (M.Depth = PCardinal(@FBackgroundDepth)^) and (M.PTRef = FPTAlphaRef);
  var Draws: array[0..31] of TTileDraw;
  var Count := 0;
  for var L := 0 to 4 do
  begin
    if (E.Lists[L] and $80000000) <> 0 then
      Continue;
    var Bin := Tile * 5 + L;
    if FBinCount[Bin] = 0 then
      Continue;
    if Odd(L) or (FBinCount[Bin] > Length(Draws) - Count) then
      Exit;
    for var K := FBinStart[Bin] to FBinStart[Bin] + FBinCount[Bin] - 1 do
    begin
      var T: PRenderTri := @FTris[FBinItems[K]];
      var P: PPVRPoly := @FContext.Polys[T.Poly];
      if P.Pass <> E.Pass then
        Continue;
      if (P.TSP and $C00000) <> $800000 then
        Exit;
      var D := @Draws[Count];
      var Tex := FPolys[T.Poly].Texture;
      D.Revision := 0;
      if Tex <> nil then
        D.Revision := Tex.Revision;
      D.A := FContext.Vertices[T.V0];
      D.B := FContext.Vertices[T.V1];
      D.C := FContext.Vertices[T.V2];
      D.ISP := P.ISP;
      D.TSP := P.TSP;
      D.PCW := P.PCW;
      D.TCW := P.TCW;
      D.Kind := P.Kind;
      D.List := L;
      Inc(Count);
    end;
  end;
  if Count = 0 then
    Exit;
  var Bytes := Count * SizeOf(TTileDraw);
  if Same and (Count = M.Count) and CompareMem(@Draws[0], @M.Draws[0], Bytes) then
  begin
    WriteTile(M.Colors, Tile mod FTilesX, Tile div FTilesX);
    Exit(True);
  end;
  RenderEntry(N, Slot);
  M.Control := E.Control;
  M.PTRef := FPTAlphaRef;
  M.Background := FBackground;
  M.Depth := PCardinal(@FBackgroundDepth)^;
  if Length(M.Draws) < Count then
    SetLength(M.Draws, Count);
  Move(Draws[0], M.Draws[0], Bytes);
  M.Count := Count;
  M.Colors := FBuffers[Slot].Color;
  Result := True;
end;

procedure TDCRenderer.RenderGroups(Slot: Integer);
begin
  // Only the lead worker is needed during the serial setup and while
  // waiting for an earlier render. Wake the tile workers once it's done.
  if FBusy and FReduce3D then
  begin
    if Slot = 1 then
    begin
      EnsureSetup;
      for var I := 1 to High(FWorkers) do
        FWorkers[I].FStart.SetEvent;
    end;
  end
  else
    EnsureSetup;
  while True do
  begin
    var G := TInterlocked.Increment(FNextGroup) - 1;
    if G >= FItemCount then
      Break;
    if FISPJob <> nil then
      G := FItemOrder[G];
    if (Length(FTileCache) <> 0) and not FISPReady and (FItemStart[G + 1] = FItemStart[G] + 1) and
      RenderCached(FItemEntries[FItemStart[G]], Slot) then
      Continue;
    for var K := FItemStart[G] to FItemStart[G + 1] - 1 do
      RenderEntry(FItemEntries[K], Slot);
  end;
end;

function TDCRenderer.FramebufferFirst: Cardinal;
begin
  Result := FFBBase and FMemory.VRAMMask;
end;

function TDCRenderer.FramebufferLast: Cardinal;
begin
  var Lines := FTilesY * TileSize;
  if FFieldY >= 0 then
    Lines := Lines div 2;
  Result := FramebufferFirst + FFBStride * Cardinal(Lines);
end;

// Do this after input decoding so a feedback texture is invalidated
// for the next scene, even when the generation pages overlap.
procedure TDCRenderer.InvalidateTarget;
begin
  var Base := FramebufferFirst;
  var Size := FramebufferLast - Base;
  if Size > 0 then
  begin
    if (FFBBase and $1000000) <> 0 then
    begin
      // Render to texture: the 64-bit range spreads over both banks.
      for var P := Integer(Base shr 13) to Integer((Base + Size - 1) shr 13) do
      begin
        var Page := FMemory.VRAM64(Cardinal(P) shl 13) shr 12;
        Inc(FMemory.VRAMGens[Page]);
        Inc(FMemory.VRAMGens[Page + 1024]);
      end;
    end
    else
      for var P := Integer(Base shr 12) to Integer((Base + Size - 1) shr 12) do
        Inc(FMemory.VRAMGens[P and High(FMemory.VRAMGens)]);
  end;
end;

function TDCRenderer.TextureSpan: Cardinal;
begin
  Result := FFBStride * Min(Cardinal(FTilesY * TileSize), ((FFBClipY shr 16) and $3FF) + 1);
end;

function TDCRenderer.CanQueueTexture: Boolean;
begin
  // Only the secondary renderer may outlive its TA buffer. Restrict
  // writes to disjoint RGB565 rows with a representable bank range.
  Result := not FOwnTextures and (FSampleShift = 2) and (FFBBase and $1000007 = $1000000) and
    (FFBCtrl and 7 = 1) and (FFBStride and 7 = 0) and
    (FFBStride >= 2 * Min(Cardinal(FTilesX * TileSize), ((FFBClipX shr 16) and $7FF) + 1)) and
    (FramebufferFirst + TextureSpan <= FMemory.VRAMMask + 1);
end;

function TDCRenderer.RenderAsync: Boolean;
begin
  Wait;
  if FDependency = nil then
    InvalidateTarget;
  if (Length(FWorkers) = 0) or (FItemCount < 2) or
    (((FFBBase and $1000000) <> 0) and not CanQueueTexture) then
  begin
    RenderAll;
    Exit(False);
  end;
  if (FFBBase and $1000000) <> 0 then
  begin
    // A composite pass releases this TA buffer before the workers finish.
    if FSnapshot = nil then
      FSnapshot := TPVRContext.Create;
    FSnapshot.PolyCount := FContext.PolyCount;
    FSnapshot.VertexCount := FContext.VertexCount;
    if Length(FSnapshot.Polys) < FContext.PolyCount then
      SetLength(FSnapshot.Polys, Length(FContext.Polys));
    if Length(FSnapshot.Vertices) < FContext.VertexCount then
      SetLength(FSnapshot.Vertices, Length(FContext.Vertices));
    if FContext.PolyCount > 0 then
      Move(FContext.Polys[0], FSnapshot.Polys[0], FContext.PolyCount * SizeOf(TPVRPoly));
    Move(FContext.Vertices[0], FSnapshot.Vertices[0], FContext.VertexCount * SizeOf(TPVRVertex));
    FContext := FSnapshot;
  end;
  FNextGroup := 0;
  FPending := Length(FWorkers);
  FDone.ResetEvent;
  FBusy := True;
  if FReduce3D then
    FWorkers[0].FStart.SetEvent
  else
    for var W in FWorkers do
      W.FStart.SetEvent;
  Result := True;
end;

procedure TDCRenderer.Wait;
begin
  if not FBusy then
    Exit;
  FDone.WaitFor(INFINITE);
  ReleaseISP;
  if FFieldY >= 0 then
    WriteField;
  FBusy := False;
end;

procedure TDCRenderer.RenderAll;
begin
  try
    if (Length(FWorkers) = 0) or (FItemCount < 2) then
    begin
      EnsureSetup;
      RenderTiles(0, Length(FEntries), 0);
    end
    else
    begin
      FNextGroup := 0;
      FPending := Length(FWorkers);
      FDone.ResetEvent;
      for var W in FWorkers do
        W.FStart.SetEvent;
      try
        RenderGroups(0);
      finally
        FDone.WaitFor(INFINITE);
      end;
    end;
  finally
    ReleaseISP;
  end;
  if FFieldY >= 0 then
    WriteField;
end;

function TDCRenderer.TileCount: Integer;
begin
  Result := Length(FEntries);
end;

// Mipmap level from the texel footprint of one pixel (constant over a
// triangle: the screen derivatives of the texture coordinates).
function MipLevel(const T: TRenderTri; const VA, VB, VC: TPVRVertex; Texture: TPVRTexture; TSP: Cardinal): Integer;
begin
  Result := 0;
  if (Texture = nil) or (Texture.Levels <= 1) then
    Exit;
  var DUX := (VA.U * T.EA[0] + VB.U * T.EA[1] - VC.U * (T.EA[0] + T.EA[1])) * T.InvArea * Texture.Width;
  var DVY := (VA.V * T.EB[0] + VB.V * T.EB[1] - VC.V * (T.EB[0] + T.EB[1])) * T.InvArea * Texture.Height;
  var Footprint := Max(Abs(DUX), Abs(DVY));
  var DAdjust := ((TSP shr 8) and 15) / 4.0;
  if DAdjust = 0 then
    DAdjust := 1;
  Footprint := Footprint * DAdjust;
  if Footprint > 1 then
    Result := EnsureRange(Floor(Log2(Footprint)), 0, Texture.Levels - 1);
end;

{$IF Defined(CPUARM64) and Defined(ANDROID)}
// Bounds are clipped to a small positive viewport. Raster workers use
// nearest-even, so the low bits give the nearest integer exactly.
function ClippedEdge(X: Single; Limit: Integer; Upper: Boolean): Integer; inline;
begin
  if not (X > 0) then
    Exit(0);
  if X >= Limit then
    Exit(Limit);
  var Rounded: Single := X + 12582912.0;
  Result := PCardinal(@Rounded)^ and $3FFFFF;
  if Upper then
    Inc(Result, Ord(Result < X))
  else
    Dec(Result, Ord(Result > X));
end;
{$ENDIF}

procedure TDCRenderer.AddTriangle(Poly: Integer; I0, I1, I2: Integer; Volume: Integer);
begin
  var V: PPVRVertex := @FContext.Vertices[0];
  var X0 := V[I0].X;
  var Y0 := V[I0].Y;
  var X1 := V[I1].X;
  var Y1 := V[I1].Y;
  var X2 := V[I2].X;
  var Y2 := V[I2].Y;
  var Area := (X1 - X0) * (Y2 - Y0) - (X2 - X0) * (Y1 - Y0);
  if IsNan(Area) or (Abs(Area) < 1E-12) then
    Exit;
  var P := FContext.Polys[Poly];
  // Culling: 2 culls counter-clockwise (screen, y down), 3 clockwise.
  if P.Kind <> PolyModifier then
  begin
    var Cull := (P.ISP shr 27) and 3;
    if (Cull = 1) and (Abs(Area) < FCullValue) then
      Exit;
    if (Cull = 2) and (Area < 0) then
      Exit;
    if (Cull = 3) and (Area > 0) then
      Exit;
  end;
  if FTriCount >= Length(FTris) then
    SetLength(FTris, Max(4096, Length(FTris) * 2));
  var T: PRenderTri := @FTris[FTriCount];
  T.Poly := Poly;
  T.V0 := I0;
  T.V1 := I1;
  T.V2 := I2;
  T.Volume := Volume;
  // Orient edges so inside is positive.
  var S: Single := 1;
  if Area < 0 then
    S := -1;
  T.EA[0] := (Y1 - Y2) * S;
  T.EB[0] := (X2 - X1) * S;
  T.EC[0] := (X1 * Y2 - X2 * Y1) * S;
  T.EA[1] := (Y2 - Y0) * S;
  T.EB[1] := (X0 - X2) * S;
  T.EC[1] := (X2 * Y0 - X0 * Y2) * S;
  T.EA[2] := (Y0 - Y1) * S;
  T.EB[2] := (X1 - X0) * S;
  T.EC[2] := (X0 * Y1 - X1 * Y0) * S;
  for var K := 0 to 2 do
  begin
    T.TopLeft[K] := (T.EA[K] > 0) or ((T.EA[K] = 0) and (T.EB[K] > 0));
    if T.EA[K] <> 0 then
    begin
      T.SpanBase[K] := -T.EC[K] / Double(T.EA[K]);
      T.SpanSlope[K] := -T.EB[K] / Double(T.EA[K]);
    end;
  end;
  T.InvArea := 1 / Abs(Area);
  // Z plane from the barycentric weights.
  var Z0 := V[I0].Z;
  var Z1 := V[I1].Z;
  var Z2 := V[I2].Z;
  // Relative to vertex 0, so a constant depth stays exact.
  T.ZA := ((Z1 - Z0) * (Y2 - Y0) - (Z2 - Z0) * (Y1 - Y0)) / Area;
  T.ZB := ((Z2 - Z0) * (X1 - X0) - (Z1 - Z0) * (X2 - X0)) / Area;
  T.ZC := Z0;
  T.X0 := X0;
  T.Y0 := Y0;
  var MinXF := Min(X0, Min(X1, X2));
  var MaxXF := Max(X0, Max(X1, X2));
  var MinYF := Min(Y0, Min(Y1, Y2));
  var MaxYF := Max(Y0, Max(Y1, Y2));
  var Width := FTilesX * TileSize;
  var Height := FTilesY * TileSize;
  if (MaxXF < 0) or (MaxYF < 0) or (MinXF > Width) or (MinYF > Height) then
    Exit;
  {$IF Defined(CPUARM64) and Defined(ANDROID)}
  T.MinX := ClippedEdge(MinXF, Width - 1, False);
  T.MaxX := ClippedEdge(MaxXF, Width - 1, True);
  T.MinY := ClippedEdge(MinYF, Height - 1, False);
  T.MaxY := ClippedEdge(MaxYF, Height - 1, True);
  {$ELSE}
  T.MinX := EnsureRange(Floor(MinXF), 0, Width - 1);
  T.MaxX := EnsureRange(Ceil(MaxXF), 0, Width - 1);
  T.MinY := EnsureRange(Floor(MinYF), 0, Height - 1);
  T.MaxY := EnsureRange(Ceil(MaxYF), 0, Height - 1);
  {$ENDIF}
  if FSampleMask <> 0 then
  begin
    // Reject triangles lying entirely between sampled columns or rows
    // before binning them and computing their texture parameters.
    T.MinX := (T.MinX + FXMask) and not FXMask;
    T.MinY := (T.MinY + FSampleMask) and not FSampleMask;
    if (T.MinX > T.MaxX) or (T.MinY > T.MaxY) then
      Exit;
  end;
  T.Level := MipLevel(T^, V[I0], V[I1], V[I2], FPolys[Poly].Texture, P.TSP);
  T.Level1 := MipLevel(T^, V[I0], V[I1], V[I2], FPolys[Poly].Texture1, P.TSP1);
  T.UniformBase := (V[I0].Base = V[I2].Base) and (V[I1].Base = V[I2].Base);
  T.UniformOffset := (V[I0].Offset = V[I2].Offset) and (V[I1].Offset = V[I2].Offset);
  // Common sprite modes: level zero, modulate RGB or RGBA, no fog
  // or offset. Keep the same perspective weights even for flat sprites.
  T.SimpleModulate := (FPolys[Poly].Texture <> nil) and (T.Level = 0) and
    (((P.TSP and $C00000) = $800000) or (((P.TSP and $C00000) = 0) and (FConstantFog = 0))) and
    ((P.TSP and $80040) = $40) and (((P.TCW shr 27) and 7) <> TexBump) and
    (T.UniformBase or ((P.ISP and $00800000) = 0) or (P.Kind <> PolyStrip)) and
    (((P.ISP and $01000000) = 0) or (T.UniformOffset and (V[I2].Offset = 0)));
  T.Solid := FReduce3D and (FPolys[Poly].Texture = nil) and
    ((P.TSP and $C00000) = $800000) and (T.UniformBase or
    ((P.ISP and $00800000) = 0) or (P.Kind <> PolyStrip));
  T.ModulateColor := V[I2].Base;
  if ((P.TSP and $100000) = 0) or (not T.Solid and ((P.TSP and $80) = 0)) then
    T.ModulateColor := T.ModulateColor or $FF000000;
  {$IFDEF PVR_NEON}
  // With positive finite depths and nonnegative screen weights, the
  // perspective weights are normalized. Constant colours then round
  // exactly as they do in ShadePixel. No shadow or second-volume pixels
  // are sent to the leaf.
  var Q: PFilteredPixel := @T.Filter;
  Q.Texels := nil;
  Q.CompositeMode := 0;
  var Image := FPolys[Poly].Texture;
  var Smooth := ((P.ISP and $00800000) <> 0) and (P.Kind = PolyStrip);
  var AddOffset := (P.ISP and $01000000) <> 0;
  if FFastRaster and Assigned(FFilter) and (Image <> nil) and
    ((P.TSP and $C0) <> $80) and (((P.TCW shr 27) and 7) <> TexBump) and
    (V[I0].Z > 0) and (V[I1].Z > 0) and (V[I2].Z > 0) and
    (((V[I0].Z < 1E30) and (V[I1].Z < 1E30) and (V[I2].Z < 1E30)) or
    (FReduce3D and (V[I0].Z = V[I1].Z) and (V[I0].Z = V[I2].Z) and (V[I0].Z < 1E35))) then
  begin
    for var K := 0 to 1 do
    begin
      Q.EA[K] := T.EA[K];
      Q.EB[K] := T.EB[K];
      Q.EC[K] := T.EC[K];
    end;
    Q.InvArea := T.InvArea;
    Q.IgnoreAlpha := P.TSP and $80000;
    // Flag bits 0..4 select nearest filtering, vertex modulation,
    // opaque vertex alpha, vertex offset and two-axis repeat.
    Q.Flags := Ord((P.TSP and $6000) = 0);
    if Smooth then
    begin
      if not T.UniformBase and ((P.TSP and $C0) <> 0) then
      begin
        Q.Flags := Q.Flags or 2;
        if (P.TSP and $100080) <> $100080 then
          Q.Flags := Q.Flags or 4;
      end;
      if AddOffset and not T.UniformOffset then
        Q.Flags := Q.Flags or 8;
      if (Q.Flags and $A) <> 0 then
      begin
        Q.Channels[0] := @FChannels[I0];
        Q.Channels[1] := @FChannels[I1];
        Q.Channels[2] := @FChannels[I2];
      end;
    end;
    if (P.TSP and $78000) = 0 then
      Q.Flags := Q.Flags or 16;
    Q.FogTSP := P.TSP;
    if ((P.TSP and $C00000) = 0) and (FConstantFog = 0) then
      Q.FogTSP := $800000;
    // A nonzero mode proves that the leaf can shade and blend in
    // one call. The modifier bit still has to be tested per sample.
    if ((Q.FogTSP and $C00000) = $800000) and ((P.TSP shr 26) in [27, 37]) then
      Q.CompositeMode := P.TSP shr 26;
    Q.Z[0] := V[I0].Z;
    Q.Z[1] := V[I1].Z;
    Q.Z[2] := V[I2].Z;
    Q.UV[0, 0] := V[I0].U;
    Q.UV[0, 1] := V[I0].V;
    Q.UV[1, 0] := V[I1].U;
    Q.UV[1, 1] := V[I1].V;
    Q.UV[2, 0] := V[I2].U;
    Q.UV[2, 1] := V[I2].V;
    var L := Min(Integer(T.Level), Image.Levels - 1);
    Q.Width := Max(1, Image.Width shr L);
    Q.Height := Max(1, Image.Height shr L);
    Q.FlipSize[0] := Ord((P.TSP and $40000) <> 0) * Q.Width;
    Q.FlipSize[1] := Ord((P.TSP and $20000) <> 0) * Q.Height;
    Q.ClampMask[0] := Cardinal(-Ord((P.TSP and $10000) <> 0));
    Q.ClampMask[1] := Cardinal(-Ord((P.TSP and $8000) <> 0));
    Q.Texels := @Image.Texels[Image.LevelOffset[L]];
    Q.Modulate := T.ModulateColor;
    if (P.TSP and $C0) = 0 then
      Q.Modulate := $FFFFFFFF;
    Q.AddRGB := 0;
    if AddOffset then
      Q.AddRGB := V[I2].Offset and $FFFFFF;
  end;
  {$ENDIF}
  Inc(FTriCount);
end;

procedure TDCRenderer.Prepare;

  procedure PrepareAtlas(T: TPVRTexture; const P: TPVRPoly);
  begin
    var W := T.Width;
    var H := T.Height;
    if P.TwoVolume or (P.Count < 3) then
    begin
      FTextures.PreparePal4(T, 0, 0, W - 1, H - 1);
      Exit;
    end;
    var U0: Single := 1;
    var V0: Single := 1;
    var U1: Single := 0;
    var V1: Single := 0;
    for var I := P.First to P.First + P.Count - 1 do
    begin
      var V: PPVRVertex := @FContext.Vertices[I];
      if not ((V.Z > 0) and (V.Z < 1E35) and (V.U >= 0) and (V.U <= 1) and
        (V.V >= 0) and (V.V <= 1)) then
      begin
        FTextures.PreparePal4(T, 0, 0, W - 1, H - 1);
        Exit;
      end;
      U0 := Min(U0, V.U);
      U1 := Max(U1, V.U);
      V0 := Min(V0, V.V);
      V1 := Max(V1, V.V);
    end;
    // Include a guard for the bilinear footprint and rounded weights.
    var X0 := Trunc(U0 * W) - 2;
    var X1 := Trunc(U1 * W) + 2;
    var Y0 := Trunc(V0 * H) - 2;
    var Y1 := Trunc(V1 * H) + 2;
    if (P.TSP and $10000) <> 0 then
    begin
      X0 := Max(0, X0);
      X1 := Min(W - 1, X1);
    end;
    if (P.TSP and $8000) <> 0 then
    begin
      Y0 := Max(0, Y0);
      Y1 := Min(H - 1, Y1);
    end;
    FTextures.PreparePal4(T, X0, Y0, X1, Y1);
  end;

begin
  var Mark := FTextures.Clock;
  FTextures.FastScanOrder := FFastRaster;
  FTextures.SparsePal4 := FReduce3D and (FISP = nil);
  FTextures.NewScene;
  var PaletteGen := FTextures.PaletteGeneration(FPaletteHash);
  SetLength(FPolys, FContext.PolyCount);
  var Stride := FTextureStride;
  var PalFormat := FPaletteFormat;
  for var I := 0 to FContext.PolyCount - 1 do
  begin
    var P := FContext.Polys[I];
    var RP := Default(TRenderPoly);
    RP.Translucent := P.List = TAListTranslucent;
    RP.PunchThrough := P.List = TAListPunchThrough;
    RP.Shadow := (P.PCW and $80) <> 0;
    if (P.Kind <> PolyModifier) and ((P.ISP and $02000000) <> 0) then
    begin
      RP.Texture := FTextures.Get(P.TCW, P.TSP, FPalette, PalFormat, PaletteGen, Stride);
      if RP.Texture.Blocks <> nil then
        PrepareAtlas(RP.Texture, P);
      if P.TwoVolume then
      begin
        RP.Texture1 := FTextures.Get(P.TCW1, P.TSP1, FPalette, PalFormat, PaletteGen, Stride);
        if RP.Texture1.Blocks <> nil then
          PrepareAtlas(RP.Texture1, P);
      end;
    end;
    FPolys[I] := RP;
  end;
  FTextures.Trim(4096, Mark);
end;

procedure TDCRenderer.Setup;
begin
  FTriCount := 0;
  var Volume := 0;
  for var I := 0 to FContext.PolyCount - 1 do
  begin
    var P: PPVRPoly := @FContext.Polys[I];
    if (P.Kind = PolyStrip) and ((P.ISP and $00800000) <> 0) then
    begin
      if Length(FChannels) < Length(FContext.Vertices) then
        SetLength(FChannels, Length(FContext.Vertices));
      for var K := P.First to P.First + P.Count - 1 do
        for var S := 0 to 3 do
        begin
          FChannels[K].Base[S] := (FContext.Vertices[K].Base shr (S * 8)) and $FF;
          FChannels[K].Offset[S] := (FContext.Vertices[K].Offset shr (S * 8)) and $FF;
        end;
    end;
    case P.Kind of
      PolyStrip:
        // Every other strip triangle is reversed to keep one winding;
        // the newest vertex stays last (flat shading uses it).
        for var K := 2 to P.Count - 1 do
          if Odd(K) then
            AddTriangle(I, P.First + K - 1, P.First + K - 2, P.First + K, 0)
          else
            AddTriangle(I, P.First + K - 2, P.First + K - 1, P.First + K, 0);
      PolySprite:
        begin
          AddTriangle(I, P.First, P.First + 1, P.First + 2, 0);
          AddTriangle(I, P.First, P.First + 2, P.First + 3, 0);
        end;
      PolyModifier:
        begin
          AddTriangle(I, P.First, P.First + 1, P.First + 2, Volume);
          if P.VolumeEnd <> 0 then
          begin
            if Volume >= Length(FVolumeMode) then
              SetLength(FVolumeMode, Volume * 2 + 16);
            FVolumeMode[Volume] := P.VolumeEnd;
            Inc(Volume);
          end;
        end;
    end;
  end;
  Bin;
  RasterOpaqueTiles;
end;

// Only the initial opaque pass starts from a known background. Later
// passes may depend on preserved Z, punch-through or modifier volumes.
procedure TDCRenderer.RasterOpaqueTiles;
const
  TilePixels = TileSize * TileSize;
var
  ConstantFog: Boolean;

  function AppendBin(Bin, Pass: Integer; var Next: Integer): Boolean;
  begin
    Result := True;
    for var K := FBinStart[Bin] to FBinStart[Bin] + FBinCount[Bin] - 1 do
    begin
      var Index := FBinItems[K];
      var Poly: PPVRPoly := @FContext.Polys[FTris[Index].Poly];
      if Poly.Pass <> Pass then
        Continue;
      // Variable table fog needs the host's double precision interpolation.
      var FogMode := (Poly.TSP shr 22) and 3;
      if (FogMode in [0, 3]) and not ConstantFog then
        Result := False;
      FISPInput[Next] := Index;
      Inc(Next);
    end;
  end;

  function CanResolve(Entry, B: Integer): Boolean;
  begin
    var E := FEntries[Entry];
    Result := (((E.Lists[1] and $80000000) <> 0) or (FBinCount[B + 1] = 0)) and
      (((E.Lists[3] and $80000000) <> 0) or (FBinCount[B + 3] = 0));
  end;

  // Links are signed word offsets. A negative link clears depth. Only
  // fuse passes with no intermediate framebuffer write visible to the guest.
  function AppendPasses(First, B, Link, Limit: Integer; var Next: Integer): Integer;
  begin
    Result := First;
    var Cursor := First + 1;
    var Passes := 1;
    var Budget := 1024;
    while Cursor < Length(FEntries) do
    begin
      if FEntryTile[Cursor] < 0 then
      begin
        Inc(Cursor);
        Continue;
      end;
      if FEntryReset[Cursor] then
        Break;
      if (Passes >= 16) or ((FEntries[Result].Control and $10000000) = 0) or
        not CanResolve(Cursor, B) then
        Exit(-1);
      var E := FEntries[Cursor];
      var Here := Length(FEntries) * (ISPHeaderWords + 1) + Cursor * 4;
      if (E.Control and $40000000) <> 0 then
        FISPInput[Link] := Here
      else
        FISPInput[Link] := -Here;
      var Start := Next;
      if (E.Lists[0] and $80000000) = 0 then
        if (Next + FBinCount[B] > Limit) or not AppendBin(B, E.Pass, Next) then
          Exit(-1);
      if (E.Lists[4] and $80000000) = 0 then
        if (Next + FBinCount[B + 4] > Limit) or not AppendBin(B + 4, E.Pass, Next) then
          Exit(-1);
      var Split := Next;
      if (E.Lists[2] and $80000000) = 0 then
        if (Next + FBinCount[B + 2] > Limit) or not AppendBin(B + 2, E.Pass, Next) then
          Exit(-1);
      Dec(Budget, Next - Start);
      if (Budget < 0) or (Next - Split > 128) then
        Exit(-1);
      var Layers := Next - Split + 1;
      if (E.Control and $20000000) <> 0 then
        Layers := -Layers;
      FISPInput[Here] := Start;
      FISPInput[Here + 1] := Split - Start;
      FISPInput[Here + 2] := Layers;
      Link := Here + 3;
      Result := Cursor;
      Inc(Passes);
      Inc(Cursor);
    end;
    FISPInput[Link] := 0;
  end;

begin
  FISPReady := False;
  if (FISP = nil) or (FTriCount = 0) or (FTriCount > ISPReplayTag) or
    (Length(FEntries) > 4096) or (Length(FBinItems) > 1048576) then
    Exit;
  var FogFactor := FFogTable[0] shr 8;
  ConstantFog := FConstantFog >= 0;
  var Headers := Integer(Length(FEntries)) * ISPEntryWords;
  var Next := Headers;
  var P: TPVRISPParams;
  P.Continuations := Length(FEntries) * ISPHeaderWords;
  P.Background := FBackgroundDepth;
  P.BackgroundColor := FBackground;
  P.VertexFog := FFogColorVert;
  P.TableFog := (FFogColorRAM and $FFFFFF) or (Cardinal(FogFactor) shl 24);
  P.PunchAlpha := FPTAlphaRef and $FF;
  var ResultWords := 0;
  P.Tiles := 0;
  SetLength(FISPTile, Length(FEntries));
  if Length(FISPTile) > 0 then
    FillChar(FISPTile[0], Length(FISPTile) * SizeOf(Integer), $FF);
  var Capacity := Headers + Length(FBinItems) + FTriCount * ISPTriWords;
  if Length(FISPInput) < Capacity then
    SetLength(FISPInput, Capacity);
  for var N := 0 to High(FEntries) do
  begin
    var Tile := FEntryTile[N];
    if (Tile < 0) or not FEntryReset[N] then
      Continue;
    var E := FEntries[N];
    var B := Tile * 5;
    var Opaque := FBinCount[B];
    if (E.Lists[0] and $80000000) <> 0 then
      Opaque := 0;
    var Punch := FBinCount[B + TAListPunchThrough];
    if (E.Lists[4] and $80000000) <> 0 then
      Punch := 0;
    var Trans := FBinCount[B + TAListTranslucent];
    if (E.Lists[2] and $80000000) <> 0 then
      Trans := 0;
    if (Opaque > 1024) or (Next + Opaque > Headers + Length(FBinItems)) then
      Continue;
    var Compact := (Opaque + Punch <= 1024) and (Trans <= 128) and
      (Next + Opaque + Punch + Trans <= Headers + Length(FBinItems)) and
      CanResolve(N, B);
    var Start := Next;
    if Opaque > 0 then
      if not AppendBin(B, E.Pass, Next) then
        Compact := False;
    // A partial result must stop before punch-through. The CPU then
    // sees the original opaque tag and can replay all remaining lists.
    var OpaqueEnd := Next;
    if Compact and (Punch > 0) then
      Compact := AppendBin(B + TAListPunchThrough, E.Pass, Next);
    var Split := Next;
    if Compact and (Trans > 0) then
      Compact := AppendBin(B + TAListTranslucent, E.Pass, Next);
    var Layers := Next - Split;
    var Link := P.Continuations + P.Tiles;
    var Last := N;
    if Compact then
      Last := AppendPasses(N, B, Link, Headers + Length(FBinItems), Next);
    if not Compact or (Last < 0) then
    begin
      Last := N;
      Compact := False;
      Split := OpaqueEnd;
      Next := Split;
      Layers := 0;
      FISPInput[Link] := 0;
    end;
    if (Layers = 0) and (Last = N) then
    begin
      var Eligible := (Split > OpaqueEnd) or (Split - Start >= 4);
      if not Eligible then
        for var K := Start to Split - 1 do
          if FPolys[FTris[Trunc(FISPInput[K])].Poly].Texture <> nil then
            Eligible := True;
      if not Eligible then
      begin
        Next := Start;
        Continue;
      end;
    end;
    // A nonzero signed count selects single-word output. The extra one
    // distinguishes opaque-only terminal tiles from the three-plane pass.
    if Compact then
      Inc(Layers);
    if (E.Control and $20000000) <> 0 then
      Layers := -Layers;
    var H := P.Tiles * ISPHeaderWords;
    for var K := N to Last do
      FISPTile[K] := H;
    FISPInput[H] := (Tile mod FTilesX) * TileSize;
    FISPInput[H + 1] := (Tile div FTilesX) * TileSize;
    FISPInput[H + 2] := Start;
    FISPInput[H + 3] := Split - Start;
    FISPInput[H + 4] := Layers;
    FISPInput[H + 5] := ResultWords;
    if Layers <> 0 then
      Inc(ResultWords, TilePixels)
    else
      Inc(ResultWords, TilePixels * 3);
    Inc(P.Tiles);
  end;
  if (P.Tiles < 8) or (P.Tiles > 1024) then
    Exit;
  P.Triangles := Next;
  for var I := 0 to FTriCount - 1 do
  begin
    var T := @FTris[I];
    var ISP := FContext.Polys[T.Poly].ISP;
    Move(T.EA[0], FISPInput[Next], 14 * SizeOf(Single));
    FISPInput[Next + 14] := T.MinX;
    FISPInput[Next + 15] := T.MinY;
    FISPInput[Next + 16] := T.MaxX + 1;
    FISPInput[Next + 17] := T.MaxY + 1;
    var Flags := (ISP shr 29) or ((ISP shr 23) and 8);
    if FPolys[T.Poly].PunchThrough then
      Flags := Flags or 16;
    // Interpolated table fog needs the host's perspective Z, which can
    // differ from the stored depth. Leave only these samples to ShadePixel.
    var FogMode := (FContext.Polys[T.Poly].TSP shr 22) and 3;
    if (FogMode in [0, 3]) and not ConstantFog then
      Flags := Flags or 32;
    FISPInput[Next + 18] := Flags;
    FISPInput[Next + 19] := 0;
    Inc(Next, ISPTriWords);
  end;
  PackShading(P, Next);
  var Queue: IEmulationRasterQueue;
  if Supports(FISP, IEmulationRasterQueue, Queue) then
  begin
    FISPJob := Queue.Submit(TileSize, P.Tiles * TileSize, P, SizeOf(P), FISPInput[0],
      Next * 4, Next * 4, Next * 4, [], ResultWords * 4, 0);
    if FISPJob <> nil then
    begin
      FISPWaiting := 1;
      FISPReady := True;
      OrderGroups;
    end;
    Exit;
  end;
  if Length(FISPResult) < ResultWords then
    SetLength(FISPResult, ResultWords);
  FISPReady := FISP.Run(TileSize, P.Tiles * TileSize, P, SizeOf(P), FISPInput[0], Next * 4,
    FISPResult[0], ResultWords * 4);
  if FISPReady then
    FISPData := @FISPResult[0];
end;

// Per-frame atlas of the decoded textures used by eligible opaque bins.
// Reuse the cache's mip levels, palette, VQ and VRAM invalidation rules.
// A zero descriptor leaves that triangle on the software TSP.
procedure TDCRenderer.PackShading(const P: TPVRISPParams; var Next: Integer);
const
  MaxWords = 16 * 1024 * 1024 div SizeOf(Single);
  DescriptorWords = 21;

  function Reserve(Count: Integer): Boolean;
  begin
    Result := Count <= MaxWords - Next;
    if Result and (Length(FISPInput) < Next + Count) then
      SetLength(FISPInput, Min(MaxWords, Max(Next + Count, Length(FISPInput) * 2)));
  end;

  procedure PutVertex(Index: Integer);
  begin
    var V: PPVRVertex := @FContext.Vertices[Index];
    FISPInput[Next] := V.Z;
    FISPInput[Next + 1] := V.U;
    FISPInput[Next + 2] := V.V;
    PCardinal(@FISPInput[Next + 3])^ := V.Base;
    PCardinal(@FISPInput[Next + 4])^ := V.Offset;
    Inc(Next, 5);
  end;

begin
  var Atlas: TDictionary<TPVRTexture, Integer>;
  Atlas := TDictionary<TPVRTexture, Integer>.Create;
  try
    for var K := Length(FEntries) * ISPEntryWords to P.Triangles - 1 do
    begin
      var Index := Integer(Trunc(FISPInput[K]));
      var Slot := P.Triangles + Index * ISPTriWords + 19;
      if FISPInput[Slot] <> 0 then
        Continue;
      var T := @FTris[Index];
      var Poly: PPVRPoly := @FContext.Polys[T.Poly];
      var Texture := FPolys[T.Poly].Texture;
      var Base := 0;
      var W := 0;
      var H := 0;
      if Texture <> nil then
      begin
        if Texture.Format = TexBump then
          Continue;
        if not Atlas.TryGetValue(Texture, Base) then
        begin
          var Count := Length(Texture.Texels);
          if (Count = 0) or not Reserve(Count + DescriptorWords) then
            Continue;
          Base := Next;
          Move(Texture.Texels[0], FISPInput[Next], Count * SizeOf(Cardinal));
          Inc(Next, Count);
          Atlas.Add(Texture, Base);
        end;
        var Level := Min(Integer(T.Level), Texture.Levels - 1);
        Inc(Base, Texture.LevelOffset[Level]);
        W := Max(1, Texture.Width shr Level);
        H := Max(1, Texture.Height shr Level);
      end;
      if not Reserve(DescriptorWords) then
        Break;
      var Flags := Poly.TSP and $FFFFFF;
      if (Poly.Kind = PolyStrip) and ((Poly.ISP and $00800000) <> 0) then
        Flags := Flags or $80000000;
      if (Poly.ISP and $01000000) <> 0 then
        Flags := Flags or $40000000;
      FISPInput[Slot] := Next;
      FISPInput[Next] := T.InvArea;
      PCardinal(@FISPInput[Next + 1])^ := Flags;
      FISPInput[Next + 2] := Base;
      FISPInput[Next + 3] := W;
      FISPInput[Next + 4] := H;
      Inc(Next, 5);
      PutVertex(T.V0);
      PutVertex(T.V1);
      PutVertex(T.V2);
      PCardinal(@FISPInput[Next])^ := Poly.TSP;
      Inc(Next);
    end;
  finally
    Atlas.Free;
  end;
end;

function TilePassesUserClip(const Poly: TPVRPoly; TileX, TileY: Integer): Boolean; inline;
begin
  if not (Poly.ClipMode in [2, 3]) then
    Exit(True);
  var Inside := (TileX >= Poly.ClipX0) and (TileX <= Poly.ClipX1) and
    (TileY >= Poly.ClipY0) and (TileY <= Poly.ClipY1);
  // Mode 2 keeps the rectangle, mode 3 keeps its complement.
  Result := Inside = (Poly.ClipMode = 2);
end;

procedure TDCRenderer.Bin;
begin
  // Counting sort of triangles into (tile, list) bins, in submission order.
  var Tiles := FTilesX * FTilesY;
  SetLength(FBinCount, Tiles * 5);
  SetLength(FBinStart, Tiles * 5 + 1);
  FillChar(FBinCount[0], Length(FBinCount) * SizeOf(Integer), 0);
  for var I := 0 to FTriCount - 1 do
  begin
    var T: PRenderTri := @FTris[I];
    var Poly: PPVRPoly := @FContext.Polys[T.Poly];
    for var TY := T.MinY div TileSize to T.MaxY div TileSize do
      for var TX := T.MinX div TileSize to T.MaxX div TileSize do
        if TilePassesUserClip(Poly^, TX, TY) then
          Inc(FBinCount[(TY * FTilesX + TX) * 5 + Poly.List]);
  end;
  var Sum := 0;
  for var I := 0 to High(FBinCount) do
  begin
    FBinStart[I] := Sum;
    Inc(Sum, FBinCount[I]);
    FBinCount[I] := 0;
  end;
  FBinStart[High(FBinStart)] := Sum;
  SetLength(FBinItems, Sum);
  for var I := 0 to FTriCount - 1 do
  begin
    var T: PRenderTri := @FTris[I];
    var Poly: PPVRPoly := @FContext.Polys[T.Poly];
    for var TY := T.MinY div TileSize to T.MaxY div TileSize do
      for var TX := T.MinX div TileSize to T.MaxX div TileSize do
        if TilePassesUserClip(Poly^, TX, TY) then
        begin
          var Bin := (TY * FTilesX + TX) * 5 + Poly.List;
          FBinItems[FBinStart[Bin] + FBinCount[Bin]] := I;
          Inc(FBinCount[Bin]);
        end;
  end;
end;

procedure TDCRenderer.ReadRegions;
begin
  // Region array (32-bit VRAM view): control plus four list pointers for
  // Type 1, or five (including punch-through) for Type 2. See Sega's
  // Dev.Box System Architecture, Region Array and FPU_PARAM_CFG.
  SetLength(FEntries, 0);
  var Address := FPVR.R[PVRRegionBase shr 2] and FMemory.VRAMMask and not Cardinal(3);
  var Words := 5;
  if (FPVR.R[PVRFPUParamCfg shr 2] and $200000) <> 0 then
    Words := 6;
  var Seen: TArray<Integer>;
  SetLength(Seen, 64 * 64);
  var Count := 0;
  for var Guard := 0 to 64 * 64 * 4 - 1 do
  begin
    var Control := FMemory.VRAMRead32(Address);
    var E: TRegionEntry;
    // Type 1 takes translucency sorting from ISP_FEED_CFG, whereas Type 2
    // selects it per tile. Normalize the mode for the tile workers.
    if Words = 5 then
      Control := (Control and not Cardinal($20000000)) or
        ((FPVR.R[$098 shr 2] and 1) shl 29);
    E.Control := Control;
    E.Lists[4] := $80000000;
    for var L := 0 to Words - 2 do
      E.Lists[L] := FMemory.VRAMRead32(Address + Cardinal(4 + L * 4));
    var TX := Integer((Control shr 2) and $3F);
    var TY := Integer((Control shr 8) and $3F);
    // Entries without lists (such as KallistiOS's initial tile) are not passes.
    E.Pass := Seen[TY * 64 + TX];
    var HasLists := False;
    for var L := 0 to 4 do
      if (E.Lists[L] and $80000000) = 0 then
        HasLists := True;
    if HasLists then
      Inc(Seen[TY * 64 + TX]);
    if Count >= Length(FEntries) then
      SetLength(FEntries, Count * 2 + 64);
    FEntries[Count] := E;
    Inc(Count);
    Inc(Address, Cardinal(Words) * 4);
    if (Control and $80000000) <> 0 then
      Break;
  end;
  SetLength(FEntries, Count);
end;

procedure TDCRenderer.ReadBackground;
begin
  // ISP_BACKGND_T: parameter word offset (bits 23..3) from PARAM_BASE. The
  // ISP, TSP and TCW words precede three vertices; the plane takes the colour
  // of the first, after X, Y, Z and the texture coordinates (one word when
  // packed as 16 bits).
  var Tag := FPVR.R[PVRISPBackgndT shr 2];
  var Base := (FPVR.R[PVRParamBase shr 2] and $F00000) + ((Tag shr 3) and $1FFFFF) * 4;
  var ISP := FMemory.VRAMRead32(Base);
  var ColorWord := 3;
  if (ISP and $02000000) <> 0 then
  begin
    Inc(ColorWord, 2);
    if (ISP and $00400000) <> 0 then
      Dec(ColorWord);
  end;
  FBackground := FMemory.VRAMRead32(Base + 12 + Cardinal(ColorWord) * 4);
  FBackgroundDepth := PSingle(@FPVR.R[PVRISPBackgndD shr 2])^;
end;

{$Q-}{$R-}
function HashStep(Hash: UInt64; Value: Cardinal): UInt64;
begin
  Result := Hash * UInt64(1099511628211) + Value;
end;
{$IFDEF DC_CHECKED}{$Q+}{$R+}{$ENDIF}

function HasPerspective(Context: TPVRContext): Boolean;
begin
  // Leave flat sprite lists and menus at their original resolution,
  // even when a game submits many sprites.
  for var I := 0 to Context.PolyCount - 1 do
  begin
    var P: PPVRPoly := @Context.Polys[I];
    if (P.Kind <> PolyStrip) or (P.Count < 3) then
      Continue;
    var Z := Context.Vertices[P.First].Z;
    for var K := P.First + 1 to P.First + P.Count - 1 do
      if Context.Vertices[K].Z <> Z then
        Exit(True);
  end;
  Result := False;
end;

function HeavyOverlay(Context: TPVRContext): Boolean;
begin
  // Estimate the translucent fill of flat effects. Small HUD elements
  // alone should not trigger a coarser grid. Count twice the area of
  // each triangle and stop after roughly 1.5 screens at VGA resolution.
  var Area: Single := 0;
  for var I := 0 to Context.PolyCount - 1 do
  begin
    var P: PPVRPoly := @Context.Polys[I];
    if P.List <> TAListTranslucent then
      Continue;
    for var K := P.First + 2 to P.First + P.Count - 1 do
    begin
      var A: PPVRVertex := @Context.Vertices[K - 2];
      var B: PPVRVertex := @Context.Vertices[K - 1];
      var C: PPVRVertex := @Context.Vertices[K];
      var D := Abs((A.X - C.X) * (B.Y - C.Y) - (A.Y - C.Y) * (B.X - C.X));
      if D > 512 then
        Area := Area + Min(D, Single(640 * 480 * 2));
      if Area >= 640 * 480 * 3 then
        Exit(True);
    end;
  end;
  Result := False;
end;

function TDCRenderer.Render(Previous: TDCRenderer): Integer;
begin
  PolygonsRendered := 0;
  FContext := FTA.Find(FPVR.R[PVRParamBase shr 2] and FMemory.VRAMMask);
  // Palette and fog table snapshots.
  var Hash: UInt64 := FPVR.R[PVRPalRamCtrl shr 2];
  for var I := 0 to 1023 do
  begin
    FPalette[I] := FPVR.R[(PVRPalette shr 2) + I];
    Hash := HashStep(Hash, FPalette[I]);
  end;
  FPaletteHash := Hash;
  for var I := 0 to 127 do
    FFogTable[I] := Word(FPVR.R[(PVRFogTable shr 2) + I]);
  // FOG_DENSITY: an 8-bit mantissa (1.7 fixed point) and a signed exponent.
  var Density := FPVR.R[PVRFogDensity shr 2];
  FFogScale := ((Density shr 8) and $FF) / 128.0 * IntPower(2, ShortInt(Density and $FF));
  // Zero density selects entry zero at fraction zero. A uniform table
  // has the same value at every index and interpolation fraction.
  FConstantFog := FFogTable[0] shr 8;
  if FFogScale <> 0 then
    for var Entry in FFogTable do
      if Entry <> FConstantFog * 257 then
      begin
        FConstantFog := -1;
        Break;
      end;
  FFogColorRAM := FPVR.R[PVRFogColRAM shr 2];
  FFogColorVert := FPVR.R[PVRFogColVert shr 2];
  FShadowScale := FPVR.R[PVRFPUShadScale shr 2];
  FPTAlphaRef := FPVR.R[PVRPTAlphaRef shr 2];
  FFBCtrl := FPVR.R[PVRFBWCtrl shr 2];
  FFBStride := (FPVR.R[PVRFBWLineStride shr 2] and $1FF) * 8;
  FFBBase := FPVR.R[PVRFBWSOF1 shr 2] and $1FFFFFF;
  FFBClipX := FPVR.R[PVRFBXClip shr 2];
  FFBClipY := FPVR.R[PVRFBYClip shr 2];
  FCullValue := PSingle(@FPVR.R[PVRFPUCullVal shr 2])^;
  var Scaler := FPVR.R[PVRScalerCtl shr 2];
  // The guest submits vertices in raster coordinates. The X scaler only
  // halves the width when transferring the rendered tiles to VRAM.
  FScaleX := 1 + Integer((Scaler shr 16) and 1);
  // Sega Dev.Box System Architecture §3.4.12.2: render a full picture,
  // then filter and store only the lines for the selected field.
  FFieldY := -1;
  if (Scaler and $2FFFF) = $20800 then
  begin
    FFieldY := Integer((Scaler shr 18) and 1);
    var Coeff := FPVR.R[PVRYCoeff shr 2];
    FFieldCenterWeight := (Coeff shr 8) and $FF;
    FFieldNeighborWeight := Coeff and $FF;
  end;
  ReadRegions;
  // Lists built for another parameter base (TA_ISP_BASE <> PARAM_BASE): by
  // where the regions point, when that context is newer than one built for
  // this base.
  for var E in FEntries do
  begin
    var Found := False;
    for var L := 0 to 4 do
      if (E.Lists[L] and $80000000) = 0 then
      begin
        var ByList := FTA.FindByObjectList(E.Lists[L] and FMemory.VRAMMask and not Cardinal(3));
        if (ByList <> nil) and ((FContext = nil) or (ByList.Used > FContext.Used)) then
          FContext := ByList;
        Found := True;
        Break;
      end;
    if Found then
      Break;
  end;
  ReadBackground;
  var MaxX := 0;
  var MaxY := 0;
  for var E in FEntries do
  begin
    MaxX := Max(MaxX, Integer((E.Control shr 2) and $3F));
    MaxY := Max(MaxY, Integer((E.Control shr 8) and $3F));
  end;
  FTilesX := MaxX + 1;
  FTilesY := MaxY + 1;
  if FFieldY >= 0 then
  begin
    SetLength(FFieldTiles, FTilesX * FTilesY);
    for var Tile := 0 to High(FFieldTiles) do
      FFieldTiles[Tile].Written := False;
  end;
  // Use one sample per 2x2 block in large 3D scenes, or per 4x4
  // block for render-to-texture passes. Keep guest
  // coordinates, texture footprints and framebuffer layout intact.
  var FullWidth := False;
  FSampleShift := 0;
  if FReduce3D and (FISP = nil) and (FContext <> nil) and
    (FFieldY < 0) and (FScaleX = 1) and
    (FTilesX >= 16) and (FTilesY >= 12) then
  begin
    if FContext.VertexCount < 1500 then
    begin
      if FReduceLayers and (FContext.VertexCount >= 800) and HeavyOverlay(FContext) then
        FSampleShift := 1;
    end
    else if HasPerspective(FContext) then
      FSampleShift := 1 + Ord(((FFBBase and $1000000) <> 0) or (FDenseScene and (FContext.VertexCount >= 16000)))
    else if FReduceLayers then
    begin
      // Keep every column of the playfield, including one-pixel lines.
      FullWidth := True;
      FSampleShift := 1;
    end;
  end;
  // Composition of a reduced offscreen image does not need a full
  // shading pass. Keep unrelated 2D scenes at native resolution.
  if (Previous <> nil) and (FFieldY < 0) and (FScaleX = 1) and (FContext <> nil) then
    for var I := 0 to FContext.PolyCount - 1 do
      if ((FContext.Polys[I].ISP and $02000000) <> 0) and
        ((FContext.Polys[I].TCW and $1FFFFF) shl 3 = Previous.FramebufferFirst) then
      begin
        FSampleShift := 1;
        Break;
      end;
  FSampleMask := (1 shl FSampleShift) - 1;
  FXShift := FSampleShift;
  if FullWidth then
    FXShift := 0;
  FXMask := (1 shl FXShift) - 1;
  if (FSampleShift = 0) and FFastRaster and FCacheEnabled and (FISP = nil) and (FContext <> nil) and (FFieldY < 0) and
    (FTilesX * FTilesY <= 512) then
    SetLength(FTileCache, FTilesX * FTilesY)
  else
    FTileCache := nil;
  PrepareEntries;
  FISPReady := False; // A background-only frame has no Setup pass.
  FSetupPending := False;
  FTextureStride := Integer(FPVR.R[PVRTextControl shr 2] and 31) * 32;
  FPaletteFormat := FPVR.R[PVRPalRamCtrl shr 2] and 3;
  FDependency := Previous;
  if FContext <> nil then
  begin
    if FDependency = nil then
      Prepare;
    FSetupPending := True;
    PolygonsRendered := FContext.PolyCount;
  end
  else
    FTriCount := 0;
  Result := Length(FEntries);
end;

{$IF Defined(CPUX64) and Defined(MSWINDOWS)}
// Conversions as Round and Floor give them under the rasterizer's nearest
// rounding, without calls into the runtime.
function RoundInt(X: Double): Int64;
asm
        cvtsd2si rax, xmm0
end;

function FloorInt(X: Double): Integer;
asm
        cvttsd2si eax, xmm0
        cvtsi2sd xmm1, eax
        comisd  xmm1, xmm0
        jbe     @Done
        dec     eax

@Done:
end;
{$ELSEIF Defined(CPUARM64)}

// The raster threads run in round-to-nearest/even. At 1.5 * 2^52
// successive doubles are exactly one unit apart, also for negative
// offsets. The texture path bounds its coordinates before scaling.

function RasterRound(X: Double): Int64; inline;
begin
  var D: Double := X + 6755399441055744.0;
  Result := PInt64(@D)^ - Int64($4338000000000000);
end;

function RoundInt(X: Double): Int64; inline;
begin
  if (X >= -2251799813685248.0) and (X <= 2251799813685248.0) then
    Result := RasterRound(X)
  else
    Result := Round(X);
end;

function FloorInt(X: Double): Integer; inline;
begin
  // Only called on bounded texture coordinates and in-tile spans.
  Result := Integer(RasterRound(X));
  if Result > X then
    Dec(Result);
end;
{$ELSE}

function RoundInt(X: Double): Int64; inline;
begin
  Result := Round(X);
end;

function FloorInt(X: Double): Integer; inline;
begin
  Result := Floor(X);
end;
{$ENDIF}

{$IF Defined(CPUX64) or Defined(CPUARM64)}

const
  RoundMagic: Single = 12582912; // 1.5 * 2^23: sums round to integers
  ChannelHigh: Single = 255;

// Clamp255(RoundInt(X)); between 0 and 255 by single-precision addition,
// which rounds as the conversion does (the current rounding mode): the sum
// is 1.5 * 2^23 + the integer, which its low mantissa bits hold.
function ChannelRound(X: Single): Cardinal; inline;
begin
  if (X >= 0) and (X <= ChannelHigh) then
  begin
    var S: Single := X + RoundMagic;
    Result := (PCardinal(@S)^ and $7FFFFF) - $400000;
  end
  else
    Result := Cardinal(Clamp255(RoundInt(X)));
end;
{$ELSE}

function ChannelRound(X: Single): Cardinal; inline;
begin
  Result := Cardinal(Clamp255(RoundInt(X)));
end;
{$ENDIF}

// Perspective-correct Gouraud colour from the vertices' channels.

function GouraudColor(const A, B, C: TChannels; P0, P1, P2: Single): Cardinal; inline;
begin
  // (Locals: inlined, ChannelRound would evaluate an expression per use.)
  var X0: Single := A[0] * P0 + B[0] * P1 + C[0] * P2;
  var X1: Single := A[1] * P0 + B[1] * P1 + C[1] * P2;
  var X2: Single := A[2] * P0 + B[2] * P1 + C[2] * P2;
  var X3: Single := A[3] * P0 + B[3] * P1 + C[3] * P2;
  Result := ChannelRound(X0) or (ChannelRound(X1) shl 8) or (ChannelRound(X2) shl 16) or (ChannelRound(X3) shl 24);
end;

function IsNaNSingle(const V: Single): Boolean; inline;
begin
  Result := (PCardinal(@V)^ and $7FFFFFFF) > $7F800000;
end;

function IsNaNDouble(const V: Double): Boolean; inline;
begin
  Result := (PUInt64(@V)^ and $7FFFFFFFFFFFFFFF) > $7FF0000000000000;
end;

// A sample on an edge belongs to the triangle only for left/top edges, so
// triangles sharing an edge cover each pixel once. The terms that depend on
// the row only (EB * PY per edge, ZB * (PY - Y0)) are computed per row.
const
  SingleZero: Single = 0;

// Conservative range of tile columns X0..X1 whose sample centres can be
// inside the triangle on the row at PY (Left: the tile's first column);
// coverage is still tested exactly per sample. The margin, 1 + (|EB * PY| +
// |EC|) * 1E-6 / |EA|, exceeds the rounding of the single-precision edge
// functions. Narrow ranges are left to the per-sample tests.
function RasterAbs(X: Double): Double; inline;
begin
{$IFDEF CPUARM64}
  PUInt64(@Result)^ := PUInt64(@X)^ and UInt64($7FFFFFFFFFFFFFFF);
{$ELSE}
  Result := Abs(X);
{$ENDIF}
end;

function RowSpan(const T: TRenderTri; PY: Single; Left: Integer; var X0, X1: Integer): Boolean;
begin
  if X1 - X0 < 4 then
    Exit(True);
  for var K := 0 to 2 do
  begin
    if T.EA[K] = 0 then
    begin
      var Magnitude := RasterAbs(Double(T.EB[K]) * PY) + RasterAbs(Double(T.EC[K]));
      var C := Double(T.EB[K]) * PY + T.EC[K];
      if C < -(Magnitude * 1E-6 + 1E-30) then
        Exit(False);
      Continue;
    end;
    var Along := T.SpanSlope[K] * PY;
    var Margin := 1 + (RasterAbs(Along) + RasterAbs(T.SpanBase[K])) * 1E-6;
    var Bound := Along + T.SpanBase[K] - Left - 0.5;
    // Within X0..X1 (0..TileSize-1) where rounded.
    if T.EA[K] > 0 then
    begin
      Bound := Bound - Margin;
      if Bound > X1 then
        Exit(False);
      if Bound > X0 then
        X0 := FloorInt(Bound);
    end
    else
    begin
      Bound := Bound + Margin;
      if Bound < X0 then
        Exit(False);
      if Bound < X1 then
        X1 := -FloorInt(-Bound);
    end;
  end;
  Result := X0 <= X1;
end;

// RowSpan is conservative. Each edge equation is monotone across a
// row, including after each of the single-precision roundings. Trim
// the failing end only: increasing edges own their boundary, decreasing
// ones do not. Horizontal edges either keep or reject the whole span.
function SpanEdge(A, B, C, PX: Single): Single; inline;
begin
  Result := A * PX + B + C;
end;

// On the sparse arcade grid intersect each edge directly at the
// sample centre. Increasing edges include a tie, decreasing ones do not.
function SampleSpan(const T: TRenderTri; PY: Single; Left: Integer; var X0, X1: Integer; out ZY: Single): Boolean;
begin
  var Origin := Left + 0.5;
  for var K := 0 to 2 do
    if T.EA[K] > 0 then
    begin
      var Bound := T.SpanSlope[K] * PY + T.SpanBase[K] - Origin;
      if Bound > X1 then
        Exit(False);
      if Bound > X0 then
        X0 := -FloorInt(-Bound);
    end
    else if T.EA[K] < 0 then
    begin
      var Bound := T.SpanSlope[K] * PY + T.SpanBase[K] - Origin;
      if Bound <= X0 then
        Exit(False);
      if Bound <= X1 then
        X1 := -FloorInt(-Bound) - 1;
    end
    else
    begin
      var E: Single := T.EB[K] * PY + T.EC[K];
      if (E < SingleZero) or ((E = SingleZero) and not T.TopLeft[K]) then
        Exit(False);
    end;
  ZY := T.ZB * (PY - T.Y0);
  Result := True;
end;

function CoveredSpan(const T: TRenderTri; PY: Single; Left: Integer; var X0, X1: Integer; out ZY: Single): Boolean;
begin
  if not RowSpan(T, PY, Left, X0, X1) then
    Exit(False);
  var Origin: Single := Left + 0.5;
  for var K := 0 to 2 do
  begin
    var A := T.EA[K];
    var B: Single := T.EB[K] * PY;
    var C := T.EC[K];
    if A > 0 then
    begin
      while SpanEdge(A, B, C, Origin + X0) < SingleZero do
      begin
        Inc(X0);
        if X0 > X1 then
          Exit(False);
      end;
    end
    else if A < 0 then
    begin
      while SpanEdge(A, B, C, Origin + X1) <= SingleZero do
      begin
        Dec(X1);
        if X0 > X1 then
          Exit(False);
      end;
    end
    else
    begin
      var E: Single := B + C;
      if (E < SingleZero) or ((E = SingleZero) and not T.TopLeft[K]) then
        Exit(False);
    end;
  end;
  ZY := T.ZB * (PY - T.Y0);
  Result := True;
end;

// Every edge equation is monotone in X and Y. If the first and last
// rows both cover the entire rectangle, the intermediate rows do too.
// Reuse the normal edge tests to retain their rounding and top-left rule.
function CoversRectangle(const T: TRenderTri; Left, Top, X0, X1, Y0, Y1: Integer): Boolean;
begin
  var X := X0;
  var Last := X1;
  var ZY: Single;
  if not CoveredSpan(T, Top + Y0 + 0.5, Left, X, Last, ZY) or (X <> X0) or (Last <> X1) then
    Exit(False);
  Result := CoveredSpan(T, Top + Y1 + 0.5, Left, X, Last, ZY) and (X = X0) and (Last = X1);
end;

function SpanDepth(const T: TRenderTri; PX, ZY: Single): Single; inline;
begin
  Result := T.ZC + T.ZA * (PX - T.X0) + ZY;
end;

function TDCRenderer.DepthPass(Mode: Cardinal; Z, Stored: Single): Boolean;
begin
  case Mode of
    0:
      Result := False;
    1:
      Result := Z < Stored;
    2:
      Result := Z = Stored;
    3:
      Result := Z <= Stored;
    4:
      Result := Z > Stored;
    5:
      Result := Z <> Stored;
    6:
      Result := Z >= Stored;
  else
    Result := True;
  end;
end;

function TDCRenderer.Fog(Color: Cardinal; TSP: Cardinal; Z: Single; const V: TPVRVertex): Cardinal;
begin
  Result := Color;
  case (TSP shr 22) and 3 of
    0, 3:
      begin
        var Factor := FConstantFog;
        if Factor < 0 then
        begin
          // Look-up table indexed by FOG_DENSITY * (1/w) on a log scale: for
          // X = 1.m * 2^E (X >= 1) the index is E * 16 plus the top four
          // mantissa bits; the bits below interpolate between the entry's
          // two values.
          var X: Double := FFogScale * Z;
          var Index := 0;
          var Fraction := 0;
          if X >= 1 then
          begin
            var Bits := PUInt64(@X)^;
            var E := Integer((Bits shr 52) and $7FF) - 1023;
            Index := E * 16 + Integer((Bits shr 48) and 15);
            if Index > 127 then
              Index := 127;
            Fraction := Integer(((Bits and UInt64($FFFFFFFFFFFF)) * UInt64(255) + UInt64($800000000000)) shr 48);
          end;
          var Entry := FFogTable[Index];
          Factor := Lerp8(Entry shr 8, Entry and $FF, Fraction);
        end;
        var FogColor := FFogColorRAM;
        if ((TSP shr 22) and 3) = 3 then
        begin
          Result := (Cardinal(Factor) shl 24) or (FogColor and $FFFFFF);
          Exit;
        end;
        // (Lerp8 by 0 keeps the colour.)
        if Factor = 0 then
          Exit;
        Result := ARGB(Color shr 24,
          Lerp8((Color shr 16) and $FF, (FogColor shr 16) and $FF, Factor),
          Lerp8((Color shr 8) and $FF, (FogColor shr 8) and $FF, Factor),
          Lerp8(Color and $FF, FogColor and $FF, Factor));
      end;
    1:
      begin
        // Per vertex: the offset colour's alpha blends towards FOG_COL_VERT.
        var Factor := Integer(V.Offset shr 24);
        var FogColor := FFogColorVert;
        if Factor = 0 then
          Exit;
        Result := ARGB(Color shr 24,
          Lerp8((Color shr 16) and $FF, (FogColor shr 16) and $FF, Factor),
          Lerp8((Color shr 8) and $FF, (FogColor shr 8) and $FF, Factor),
          Lerp8(Color and $FF, FogColor and $FF, Factor));
      end;
  end;
end;

function WrapCoord(C, Size: Integer; Clamp, Flip: Boolean): Integer; inline;
begin
  if Clamp then
  begin
    if C < 0 then
      Exit(0);
    if C > Size - 1 then
      Exit(Size - 1);
    Exit(C);
  end;
  // Power-of-two sizes: the remainders by masking.
  if (Size and (Size - 1)) = 0 then
  begin
    if Flip then
    begin
      Result := C and (Size * 2 - 1);
      if Result >= Size then
        Result := Size * 2 - 1 - Result;
    end
    else
      Result := C and (Size - 1);
    Exit;
  end;
  if Flip then
  begin
    var Period := C mod (Size * 2);
    if Period < 0 then
      Inc(Period, Size * 2);
    if Period >= Size then
      Result := Size * 2 - 1 - Period
    else
      Result := Period;
  end
  else
  begin
    Result := C mod Size;
    if Result < 0 then
      Inc(Result, Size);
  end;
end;

function SampleTexture(T: TPVRTexture; U, V: Single; TSP: Cardinal; Level: Integer): Cardinal;
begin
  if Level >= T.Levels then
    Level := T.Levels - 1;
  var W := Max(1, T.Width shr Level);
  var H := Max(1, T.Height shr Level);
  var ClampU := (TSP and $10000) <> 0;
  var FlipU := (TSP and $40000) <> 0;
  var ClampV := (TSP and $8000) <> 0;
  var FlipV := (TSP and $20000) <> 0;
  var Texels: PCardinal := @T.Texels[T.LevelOffset[Level]];
  var FU := U * W;
  var FV := V * H;
  if IsNaNDouble(FU) or IsNaNDouble(FV) or (RasterAbs(FU) > 1E8) or (RasterAbs(FV) > 1E8) then
    Exit(T.Texels[0]);
  // Texture dimensions at every mip level are powers of two.
  if (TSP and $7E000) = 0 then
    Exit(Texels[((FloorInt(FV) and (H - 1)) shl T.LevelShift[Level]) + (FloorInt(FU) and (W - 1))]);
  if ((TSP shr 13) and 3) = 0 then
    Exit(Texels[WrapCoord(FloorInt(FV), H, ClampV, FlipV) * W + WrapCoord(FloorInt(FU), W, ClampU, FlipU)]);
  // Bilinear (trilinear passes are treated as bilinear on one level).
  FU := FU - 0.5;
  FV := FV - 0.5;
  // Texel and weight from one rounding: X0 = Floor(FU), FX = Round((FU - X0)
  // * 256) except that FX = 256 becomes X0 + 1, FX = 0, the same blend.
  // (Bits 8..39 of the 64-bit product hold the integer part.)
  {$IFDEF CPUARM64}
  // Both coordinates were bounded to 1E8 before subtracting 0.5.
  var NU := RasterRound(FU * 256);
  var NV := RasterRound(FV * 256);
  {$ELSE}
  var NU := RoundInt(FU * 256);
  var NV := RoundInt(FV * 256);
  {$ENDIF}
  var X0 := Integer(NU shr 8);
  var Y0 := Integer(NV shr 8);
  var FX := Integer(NU and 255);
  var FY := Integer(NV and 255);
  var C00, C10, C01, C11: Cardinal;
  if (Cardinal(X0) < Cardinal(W - 1)) and (Cardinal(Y0) < Cardinal(H - 1)) then
  begin
    var Pos := Y0 * W + X0;
    C00 := Texels[Pos];
    C10 := Texels[Pos + 1];
    C01 := Texels[Pos + W];
    C11 := Texels[Pos + W + 1];
  end
  else
  begin
    var XA := WrapCoord(X0, W, ClampU, FlipU);
    var XB := WrapCoord(X0 + 1, W, ClampU, FlipU);
    var YA := WrapCoord(Y0, H, ClampV, FlipV) * W;
    var YB := WrapCoord(Y0 + 1, H, ClampV, FlipV) * W;
    C00 := Texels[YA + XA];
    C10 := Texels[YA + XB];
    C01 := Texels[YB + XA];
    C11 := Texels[YB + XB];
  end;
  if ((C00 xor C10) or (C00 xor C01) or (C00 xor C11)) = 0 then
    Exit(C00);
  // Per channel (A * (256 - FY) + B * FY + 32768) shr 16 of the row blends
  // A, B = C0 * (256 - FX) + C1 * FX (at most 255 * 256): two channels at a
  // time, 16-bit lanes for the rows, 32-bit lanes for the columns.
  var GX := Cardinal(256 - FX);
  var GY := UInt64(256 - FY);
  var AE := (C00 and $00FF00FF) * GX + (C10 and $00FF00FF) * Cardinal(FX);
  var AO := ((C00 shr 8) and $00FF00FF) * GX + ((C10 shr 8) and $00FF00FF) * Cardinal(FX);
  var BE := (C01 and $00FF00FF) * GX + (C11 and $00FF00FF) * Cardinal(FX);
  var BO := ((C01 shr 8) and $00FF00FF) * GX + ((C11 shr 8) and $00FF00FF) * Cardinal(FX);
  var E := ((UInt64(AE and $FFFF) or (UInt64(AE shr 16) shl 32)) * GY +
    (UInt64(BE and $FFFF) or (UInt64(BE shr 16) shl 32)) * UInt64(FY) + UInt64($0000800000008000));
  var O := ((UInt64(AO and $FFFF) or (UInt64(AO shr 16) shl 32)) * GY +
    (UInt64(BO and $FFFF) or (UInt64(BO shr 16) shl 32)) * UInt64(FY) + UInt64($0000800000008000));
  Result := Cardinal((E shr 16) and $FF) or Cardinal((E shr 32) and $FF0000) or
    (Cardinal((O shr 16) and $FF) shl 8) or (Cardinal((O shr 32) and $FF0000) shl 8);
end;

function TDCRenderer.ShadePixel(Tri: Integer; PX, PY: Single; Modified: Boolean; Dest: Cardinal; out Alpha: Integer): Cardinal;
{$IFDEF PVR_NEON}
begin
  var Q: PFilteredPixel := @FTris[Tri].Filter;
  if not Modified and (Q.Texels <> nil) then
  begin
    var C := FFilter(Q, 0, 0, PX, PY);
    if C >= 0 then
    begin
      Result := Cardinal(C);
      if (Q.FogTSP and $C00000) <> $800000 then
      begin
        // The high word is the same single-precision depth passed by
        // ShadeGeneric. Apply exactly the same table or vertex fog.
        var Depth := Cardinal(C shr 32);
        Result := Fog(Result, Q.FogTSP, PSingle(@Depth)^, FContext.Vertices[FTris[Tri].V2]);
      end;
      Alpha := Result shr 24;
      Exit;
    end;
  end;
  Result := ShadeGeneric(Tri, PX, PY, Modified, Dest, Alpha);
end;

function TDCRenderer.ShadeGeneric(Tri: Integer; PX, PY: Single; Modified: Boolean; Dest: Cardinal; out Alpha: Integer): Cardinal;
{$ENDIF}
begin
  var T: PRenderTri := @FTris[Tri];
  var P: PPVRPoly := @FContext.Polys[T.Poly];
  var RP: PRenderPoly := @FPolys[T.Poly];
  var Vs: PPVRVertex := @FContext.Vertices[0];
  var VA: PPVRVertex := @Vs[T.V0];
  var VB: PPVRVertex := @Vs[T.V1];
  var VC: PPVRVertex := @Vs[T.V2];
  // Perspective-correct barycentrics from screen weights and 1/w.
  var W0 := (T.EA[0] * PX + T.EB[0] * PY + T.EC[0]) * T.InvArea;
  var W1 := (T.EA[1] * PX + T.EB[1] * PY + T.EC[1]) * T.InvArea;
  var W2 := 1 - W0 - W1;
  var Z := W0 * VA.Z + W1 * VB.Z + W2 * VC.Z;
  var P0, P1, P2: Single;
  if (Z <> 0) and not IsNaNDouble(Z) and (VA.Z > 0) and (VB.Z > 0) and (VC.Z > 0) then
  begin
    P0 := W0 * VA.Z / Z;
    P1 := W1 * VB.Z / Z;
    P2 := W2 * VC.Z / Z;
  end
  else
  begin
    P0 := W0;
    P1 := W1;
    P2 := W2;
  end;
  // With non-negative normalized weights the interpolation error for
  // a constant channel is below 255*0.001 plus single rounding error,
  // safely short of the half-unit rounding threshold.
  var Sum := P0 + P1 + P2;
  var Normalized := (P0 >= 0) and (P1 >= 0) and (P2 >= 0) and (Sum > 0.999) and (Sum < 1.001);
  if T.SimpleModulate and not Modified and Normalized then
  begin
    var U: Single := VA.U * P0 + VB.U * P1 + VC.U * P2;
    var V: Single := VA.V * P0 + VB.V * P1 + VC.V * P2;
    if (U >= 0) and (U < 1) and (V >= 0) and (V < 1) then
    begin
      var Image := RP.Texture;
      var C: Cardinal;
      if (P.TSP and $6000) = 0 then
        C := Image.Texels[(FloorInt(V * Image.Height) shl Image.LevelShift[0]) + FloorInt(U * Image.Width)]
      else
        C := SampleTexture(Image, U, V, P.TSP, 0);
      var M := T.ModulateColor;
      if (M = $FFFFFFFF) or (C = 0) then
        Result := C
      else
        Result := Cardinal(Div255((M and 255) * (C and 255) + 127)) or
          (Cardinal(Div255(((M shr 8) and 255) * ((C shr 8) and 255) + 127)) shl 8) or
          (Cardinal(Div255(((M shr 16) and 255) * ((C shr 16) and 255) + 127)) shl 16) or
          (Cardinal(Div255((M shr 24) * (C shr 24) + 127)) shl 24);
      Alpha := Result shr 24;
      Exit;
    end;
  end;
  // Second parameter set inside a modifier volume (two-volume polygons).
  var UseSecond := Modified and RP.Shadow and P.TwoVolume;
  var TSP := P.TSP;
  var Texture := RP.Texture;
  if UseSecond then
  begin
    TSP := P.TSP1;
    Texture := RP.Texture1;
  end;
  var Base, Offset: Cardinal;
  var Gouraud := (P.ISP and $00800000) <> 0;
  if UseSecond then
  begin
    if Gouraud then
    begin
      Base := 0;
      Offset := 0;
      for var S := 0 to 3 do
      begin
        var Sh := S * 8;
        Base := Base or (Cardinal(Clamp255(RoundInt(((VA.Base1 shr Sh) and $FF) * P0 + ((VB.Base1 shr Sh) and $FF) * P1 +
              ((VC.Base1 shr Sh) and $FF) * P2))) shl Sh);
        Offset := Offset or (Cardinal(Clamp255(RoundInt(((VA.Offset1 shr Sh) and $FF) * P0 + ((VB.Offset1 shr Sh) and $FF) * P1 +
              ((VC.Offset1 shr Sh) and $FF) * P2))) shl Sh);
      end;
    end
    else
    begin
      Base := VC.Base1;
      Offset := VC.Offset1;
    end;
  end
  else if Gouraud and (P.Kind = PolyStrip) then
  begin
    var CA: PVertexChannels := @FChannels[T.V0];
    var CB: PVertexChannels := @FChannels[T.V1];
    var CC: PVertexChannels := @FChannels[T.V2];
    if T.UniformBase and Normalized then
      Base := VC.Base
    else
      Base := GouraudColor(CA.Base, CB.Base, CC.Base, P0, P1, P2);
    Offset := 0;
    if (Texture <> nil) and (((P.ISP and $01000000) <> 0) or (((P.TCW shr 27) and 7) = TexBump)) then
    begin
      if T.UniformOffset and Normalized then
        Offset := VC.Offset
      else
        Offset := GouraudColor(CA.Offset, CB.Offset, CC.Offset, P0, P1, P2);
    end;
  end
  else
  begin
    Base := VC.Base;
    Offset := VC.Offset;
  end;
  // Use Alpha (TSP bit 20) clear: the vertex colour counts as opaque; the
  // texture's alpha still takes part in the shading instruction.
  if (TSP and $100000) = 0 then
    Base := Base or $FF000000;
  var Color := Base;
  if Texture <> nil then
  begin
    var U, V: Single;
    if UseSecond then
    begin
      U := VA.U1 * P0 + VB.U1 * P1 + VC.U1 * P2;
      V := VA.V1 * P0 + VB.V1 * P1 + VC.V1 * P2;
    end
    else
    begin
      U := VA.U * P0 + VB.U * P1 + VC.U * P2;
      V := VA.V * P0 + VB.V * P1 + VC.V * P2;
    end;
    var Level: Integer := T.Level;
    if UseSecond then
      Level := T.Level1;
    var Tex: Cardinal;
    // On the base level, in-range coordinates need neither wrapping nor
    // clamping. Scaling a normalized single by a power of two is exact.
    if (Level = 0) and ((TSP and $6000) = 0) and (U >= 0) and (U < 1) and (V >= 0) and (V < 1) then
      Tex := Texture.Texels[(FloorInt(V * Texture.Height) shl Texture.LevelShift[0]) + FloorInt(U * Texture.Width)]
    else
      Tex := SampleTexture(Texture, U, V, TSP, Level);
    // Bump maps: texels hold an elevation S (high byte, 0..pi/2) and a
    // rotation R (low byte, 0..2pi) of the surface normal; the offset colour
    // gives K1 (alpha), K2 (red), K3 (green) and the light rotation Q (blue).
    // The intensity K1 + K2 sin S + K3 cos S cos(R - Q) becomes the alpha of
    // a white texel, and the offset colour is not added.
    var TCW := P.TCW;
    if UseSecond then
      TCW := P.TCW1;
    var Bump := ((TCW shr 27) and 7) = TexBump;
    if Bump then
    begin
      var S := ((Tex shr 8) and $FF) * (Pi / 2 / 255);
      var R := (Tex and $FF) * (2 * Pi / 255);
      var Q := (Offset and $FF) * (2 * Pi / 255);
      var I := ((Offset shr 24) + ((Offset shr 16) and $FF) * Sin(S) + ((Offset shr 8) and $FF) * Cos(S) * Cos(R - Q));
      Tex := (Cardinal(EnsureRange(Round(I), 0, 255)) shl 24) or $FFFFFF;
    end
    else if (TSP and $80000) <> 0 then
      Tex := Tex or $FF000000;
    // With no offset, decal and white modulation both copy the texel.
    if (((P.ISP and $01000000) = 0) or (Offset = 0)) and (((TSP and $C0) = 0) or
      ((Base = $FFFFFFFF) and ((TSP and $40) <> 0))) then
      Color := Tex
    else
    begin
      var TA_ := Integer(Tex shr 24);
      var TR := Integer((Tex shr 16) and $FF);
      var TG := Integer((Tex shr 8) and $FF);
      var TB := Integer(Tex and $FF);
      var CA := Integer(Base shr 24);
      var CR := Integer((Base shr 16) and $FF);
      var CG := Integer((Base shr 8) and $FF);
      var CB := Integer(Base and $FF);
      var A, R, G, B: Integer;
      case (TSP shr 6) and 3 of
        0:
          begin
            R := TR;
            G := TG;
            B := TB;
            A := TA_;
          end;
        1:
          begin
            R := Div255(CR * TR + 127);
            G := Div255(CG * TG + 127);
            B := Div255(CB * TB + 127);
            A := TA_;
          end;
        2:
          begin
            R := Div255(TR * TA_ + CR * (255 - TA_) + 127);
            G := Div255(TG * TA_ + CG * (255 - TA_) + 127);
            B := Div255(TB * TA_ + CB * (255 - TA_) + 127);
            A := CA;
          end;
      else
        begin
          R := Div255(CR * TR + 127);
          G := Div255(CG * TG + 127);
          B := Div255(CB * TB + 127);
          A := Div255(CA * TA_ + 127);
        end;
      end;
      if ((P.ISP and $01000000) <> 0) and not Bump then
      begin
        R := Clamp255(R + Integer((Offset shr 16) and $FF));
        G := Clamp255(G + Integer((Offset shr 8) and $FF));
        B := Clamp255(B + Integer(Offset and $FF));
      end;
      Color := ARGB(A, R, G, B);
    end;
  end;
  // Cheap shadow: polygons with the shadow bit are darkened inside volumes.
  if Modified and RP.Shadow and not P.TwoVolume then
  begin
    var Scale := FShadowScale;
    if (Scale and $100) <> 0 then
    begin
      var F := Scale and $FF;
      Color := ARGB(Color shr 24, ((Color shr 16) and $FF) * F div 256, ((Color shr 8) and $FF) * F div 256,
        (Color and $FF) * F div 256);
    end;
  end;
  if ((TSP and $C00000) <> $800000) and (((TSP and $C00000) <> 0) or (FConstantFog <> 0)) then
    Color := Fog(Color, TSP, Z, VC^);
  Alpha := Integer(Color shr 24);
  Result := Color;
end;

procedure TDCRenderer.RasterOpaque(B: PTileBuffers; TileX, TileY, List, Pass, Sample: Integer);
{$IFDEF PVR_NEON}
const
  LaneX: array[0..3] of Single = (0, 1, 2, 3);
{$ENDIF}
begin
  var Bin := (TileY * FTilesX + TileX) * 5 + List;
  var PTRef := Integer(FPTAlphaRef and $FF);
  for var K := FBinStart[Bin] to FBinStart[Bin] + FBinCount[Bin] - 1 do
  begin
    var Index := FBinItems[K];
    var T: PRenderTri := @FTris[Index];
    var P: PPVRPoly := @FContext.Polys[T.Poly];
    if P.Pass <> Pass then
      Continue;
    var Mode := P.ISP shr 29;
    var ZWrite := (P.ISP and $04000000) = 0;
    var X0 := Max(T.MinX - TileX * TileSize, 0);
    var X1 := Min(T.MaxX - TileX * TileSize, TileSize - 1);
    var Y0 := Max(T.MinY - TileY * TileSize, 0);
    var Y1 := Min(T.MaxY - TileY * TileSize, TileSize - 1);
    if Sample >= 0 then
    begin
      var SX := Sample mod TileSize;
      var SY := Sample div TileSize;
      if (SX < X0) or (SX > X1) or (SY < Y0) or (SY > Y1) then
        Continue;
      X0 := SX;
      X1 := SX;
      Y0 := SY;
      Y1 := SY;
    end;
    var Full := FFastRaster and (Y1 - Y0 >= 7) and
      CoversRectangle(T^, TileX * TileSize, TileY * TileSize, X0, X1, Y0, Y1);
    if Y1 < Y0 then
      Continue;
    for var GridY := ((Y0 + FSampleMask) shr FSampleShift) to (Y1 shr FSampleShift) do
    begin
      var Y := GridY shl FSampleShift;
      var PY: Single := TileY * TileSize + Y + 0.5;
      var SX0 := X0;
      var SX1 := X1;
      var ZY: Single;
      if Full then
        ZY := T.ZB * (PY - T.Y0)
      else if FSampleShift <> 0 then
      begin
        if not SampleSpan(T^, PY, TileX * TileSize, SX0, SX1, ZY) then
          Continue;
      end
      else if not CoveredSpan(T^, PY, TileX * TileSize, SX0, SX1, ZY) then
        Continue;
      {$IFDEF PVR_NEON}
      if (SX1 - SX0 >= 3) and (List = TAListOpaque) and ZWrite and
        (Mode in [4, 6]) and FFastRaster and Assigned(FDepthSpan) then
      begin
        var First := Y * TileSize + SX0;
        FDepthSpan(@T.ZA, @B.Depth[First], @B.Tag[First], @B.Fresh[First],
          Index, SX1 - SX0 + 1, Mode, @LaneX[0], TileX * TileSize + SX0 + 0.5, ZY);
        Continue;
      end;
      {$ENDIF}
      if SX1 < SX0 then
        Continue;
      for var GridX := ((SX0 + FXMask) shr FXShift) to (SX1 shr FXShift) do
      begin
        var X := GridX shl FXShift;
        var PX: Single := TileX * TileSize + X + 0.5;
        var Z := SpanDepth(T^, PX, ZY);
        var I := Y * TileSize + X;
        if B.Tag[I] = ISPFinished then
          Continue;
        // Depth equal to the background plane passes greater-than tests.
        if not DepthPass(Mode, Z, B.Depth[I]) and not ((B.Tag[I] < 0) and (Mode in [4, 6]) and (Z = B.Depth[I])) then
          Continue;
        if (List = TAListPunchThrough) and (PTRef <> 0) then
        begin
          var Alpha: Integer;
          var Color := ShadePixel(Index, PX, PY, False, 0, Alpha);
          if Alpha < PTRef then
            Continue;
          // ShadePixel does not depend on the destination. Only shadow
          // receivers may need re-shading after the modifier pass.
          B.Color[I] := Color;
          B.Fresh[I] := Ord(FPolys[T.Poly].Shadow);
        end
        else
          B.Fresh[I] := 1;
        if ZWrite then
          B.Depth[I] := Z;
        B.Tag[I] := Index;
      end;
    end;
  end;
end;

procedure TDCRenderer.ApplyVolumes(B: PTileBuffers; TileX, TileY, List, Pass: Integer; Translucent: Boolean);
begin
  // Parity of volume faces in front of the stored depth marks pixels inside;
  // the closing triangle's instruction decides inside/outside modification.
  var Bin := (TileY * FTilesX + TileX) * 5 + List;
  if FBinCount[Bin] = 0 then
    Exit;
  // A volume closes with its last triangle, which may lie outside the tile:
  // close when the volume number changes or the bin ends.
  FillChar(B.Stencil, SizeOf(B.Stencil), 0);
  var Current := -1;
  for var K := FBinStart[Bin] to FBinStart[Bin] + FBinCount[Bin] do
  begin
    var Volume := -2;
    var Index := -1;
    if K < FBinStart[Bin] + FBinCount[Bin] then
    begin
      Index := FBinItems[K];
      if FContext.Polys[FTris[Index].Poly].Pass <> Pass then
        Continue;
      Volume := FTris[Index].Volume;
    end;
    if (Current >= 0) and (Volume <> Current) then
    begin
      var Mode := 0;
      if Current < Length(FVolumeMode) then
        Mode := FVolumeMode[Current];
      for var I := 0 to TileSize * TileSize - 1 do
      begin
        var Inside := B.Stencil[I] <> 0;
        if ((Mode = 1) and Inside) or ((Mode = 2) and not Inside) then
          B.Modified[I] := 1;
      end;
      FillChar(B.Stencil, SizeOf(B.Stencil), 0);
    end;
    Current := Volume;
    if Index < 0 then
      Break;
    var T: PRenderTri := @FTris[Index];
    var X0 := Max(T.MinX - TileX * TileSize, 0);
    var X1 := Min(T.MaxX - TileX * TileSize, TileSize - 1);
    var Y0 := Max(T.MinY - TileY * TileSize, 0);
    var Y1 := Min(T.MaxY - TileY * TileSize, TileSize - 1);
    var Full := FFastRaster and (Y1 - Y0 >= 7) and
      CoversRectangle(T^, TileX * TileSize, TileY * TileSize, X0, X1, Y0, Y1);
    if Y1 < Y0 then
      Continue;
    for var GridY := ((Y0 + FSampleMask) shr FSampleShift) to (Y1 shr FSampleShift) do
    begin
      var Y := GridY shl FSampleShift;
      var PY: Single := TileY * TileSize + Y + 0.5;
      var SX0 := X0;
      var SX1 := X1;
      var ZY: Single;
      if Full then
        ZY := T.ZB * (PY - T.Y0)
      else if FSampleShift <> 0 then
      begin
        if not SampleSpan(T^, PY, TileX * TileSize, SX0, SX1, ZY) then
          Continue;
      end
      else if not CoveredSpan(T^, PY, TileX * TileSize, SX0, SX1, ZY) then
        Continue;
      if SX1 < SX0 then
        Continue;
      for var GridX := ((SX0 + FXMask) shr FXShift) to (SX1 shr FXShift) do
      begin
        var X := GridX shl FXShift;
        var Z := SpanDepth(T^, TileX * TileSize + X + 0.5, ZY);
        var I := Y * TileSize + X;
        if Z > B.Depth[I] then
          B.Stencil[I] := B.Stencil[I] xor 1;
      end;
    end;
  end;
end;

procedure TDCRenderer.ShadeOpaque(B: PTileBuffers; TileX, TileY: Integer);
begin
  var Shift := FSampleShift;
  for var Row := 0 to (TileSize shr Shift) - 1 do
    for var Col := 0 to (TileSize shr FXShift) - 1 do
    begin
      var Y := Row shl Shift;
      var X := Col shl FXShift;
      var I := Y * TileSize + X;
      if B.Fresh[I] = 0 then
        Continue;
      B.Fresh[I] := 0;
      var Tag := B.Tag[I];
      if Tag < 0 then
      begin
        B.Color[I] := FBackground;
        Continue;
      end;
      var Alpha: Integer;
      B.Color[I] := ShadePixel(Tag, TileX * TileSize + X + 0.5, TileY * TileSize + Y + 0.5, B.Modified[I] <> 0, B.Color[I], Alpha);
    end;
end;

function BlendFactor(Instr: Cardinal; Src, Dst: Cardinal; Channel: Integer; Other: Cardinal): Integer; inline;
begin
  case Instr of
    0:
      Result := 0;
    1:
      Result := 255;
    2:
      Result := Integer((Other shr Channel) and $FF);
    3:
      Result := 255 - Integer((Other shr Channel) and $FF);
    4:
      Result := Integer(Src shr 24);
    5:
      Result := 255 - Integer(Src shr 24);
    6:
      Result := Integer(Dst shr 24);
  else
    Result := 255 - Integer(Dst shr 24);
  end;
end;

function BlendChannel(Src, Dst: Cardinal; Sh, FS, FD: Integer): Cardinal; inline;
begin
  var V := Div255(Integer((Src shr Sh) and $FF) * FS + Integer((Dst shr Sh) and $FF) * FD + 127);
  if V > 255 then
    V := 255;
  Result := Cardinal(V) shl Sh;
end;

function Blend(Src, Dst, TSP: Cardinal): Cardinal;
begin
  if TSP shr 26 = 37 then
  begin
    // SrcAlpha / (1 - SrcAlpha). Each 16-bit lane fits 255*255+127.
    var A := Src shr 24;
    if A = 0 then
      Exit(Dst);
    if A = 255 then
      Exit(Src);
    var B := 255 - A;
    var RB := (Src and $00FF00FF) * A + (Dst and $00FF00FF) * B + $007F007F;
    var AG := ((Src shr 8) and $00FF00FF) * A + ((Dst shr 8) and $00FF00FF) * B + $007F007F;
    RB := RB + $00010001 + ((RB shr 8) and $00FF00FF);
    AG := AG + $00010001 + ((AG shr 8) and $00FF00FF);
    Exit(((RB shr 8) and $00FF00FF) or (AG and $FF00FF00));
  end;
  var SrcInstr := TSP shr 29;
  var DstInstr := (TSP shr 26) and 7;
  // The source factor's "other" colour is the destination and vice versa;
  // only those two instructions differ per channel.
  if (SrcInstr in [2, 3]) or (DstInstr in [2, 3]) then
  begin
    Result := 0;
    for var S := 0 to 3 do
    begin
      var Sh := S * 8;
      var FS := BlendFactor(SrcInstr, Src, Dst, Sh, Dst);
      var FD := BlendFactor(DstInstr, Src, Dst, Sh, Src);
      Result := Result or BlendChannel(Src, Dst, Sh, FS, FD);
    end;
    Exit;
  end;
  var FS := BlendFactor(SrcInstr, Src, Dst, 0, Dst);
  var FD := BlendFactor(DstInstr, Src, Dst, 0, Src);
  Result := BlendChannel(Src, Dst, 0, FS, FD) or BlendChannel(Src, Dst, 8, FS, FD) or
    BlendChannel(Src, Dst, 16, FS, FD) or BlendChannel(Src, Dst, 24, FS, FD);
end;

function TDCRenderer.CompositeSlow(Tri: Integer; PX, PY: Single; Modified: Boolean; Dest: Cardinal): Cardinal;
begin
  var TSP := FContext.Polys[FTris[Tri].Poly].TSP;
  var Alpha: Integer;
  {$IFDEF PVR_NEON}
  if not Modified and FTris[Tri].Solid then
    Exit(Blend(FTris[Tri].ModulateColor, Dest, FContext.Polys[FTris[Tri].Poly].TSP));
  if not Modified and (FTris[Tri].Filter.CompositeMode <> 0) then
    Exit(Blend(ShadeGeneric(Tri, PX, PY, False, Dest, Alpha), Dest, TSP));
  {$ENDIF}
  Result := Blend(ShadePixel(Tri, PX, PY, Modified, Dest, Alpha), Dest, TSP);
end;

function TDCRenderer.Composite(Tri: Integer; PX, PY: Single; Modified: Boolean; Dest: Cardinal): Cardinal;
begin
  {$IFDEF PVR_NEON}
  var Q := @FTris[Tri].Filter;
  if not Modified and (Q.CompositeMode <> 0) then
  begin
    var C := FFilter(Q, Dest, Q.CompositeMode, PX, PY);
    if C >= 0 then
      Exit(Cardinal(C));
  end;
  {$ENDIF}
  Result := CompositeSlow(Tri, PX, PY, Modified, Dest);
end;

procedure TDCRenderer.RasterTranslucent(B: PTileBuffers; F: PFragmentBuffer; TileX, TileY, Pass: Integer; Presort: Boolean);
begin
  var Bin := (TileY * FTilesX + TileX) * 5 + TAListTranslucent;
  if FBinCount[Bin] = 0 then
    Exit;
  // For a stack of flat sprites the stable order is the same at every
  // sample. Only bypass the fragment lists when their 256-layer limit
  // cannot discard anything and every depth plane is constant.
  var Order: array[0..255] of Integer;
  var CountInBin := FBinCount[Bin];
  var Flat := not Presort and (CountInBin <= Length(Order));
  if Flat then
    for var K := 0 to CountInBin - 1 do
    begin
      var Index := FBinItems[FBinStart[Bin] + K];
      var T: PRenderTri := @FTris[Index];
      if (T.ZA <> 0) or (T.ZB <> 0) or IsNaNSingle(T.ZC) or
        not ((T.X0 >= -1E30) and (T.X0 <= 1E30) and (T.Y0 >= -1E30) and (T.Y0 <= 1E30)) then
      begin
        Flat := False;
        Break;
      end;
      var J := K;
      while (J > 0) and (FTris[Order[J - 1]].ZC > T.ZC) do
      begin
        Order[J] := Order[J - 1];
        Dec(J);
      end;
      Order[J] := Index;
    end;
  if Presort or Flat then
  begin
    for var K := 0 to CountInBin - 1 do
    begin
      var Index := FBinItems[FBinStart[Bin] + K];
      if Flat then
        Index := Order[K];
      var T: PRenderTri := @FTris[Index];
      var P: PPVRPoly := @FContext.Polys[T.Poly];
      if P.Pass <> Pass then
        Continue;
      var Mode := P.ISP shr 29;
      var ZWrite := (P.ISP and $04000000) = 0;
      var X0 := Max(T.MinX - TileX * TileSize, 0);
      var X1 := Min(T.MaxX - TileX * TileSize, TileSize - 1);
      var Y0 := Max(T.MinY - TileY * TileSize, 0);
      var Y1 := Min(T.MaxY - TileY * TileSize, TileSize - 1);
      var Full := FFastRaster and (Y1 - Y0 >= 7) and
        CoversRectangle(T^, TileX * TileSize, TileY * TileSize, X0, X1, Y0, Y1);
      if Y1 < Y0 then
        Continue;
      for var GridY := ((Y0 + FSampleMask) shr FSampleShift) to (Y1 shr FSampleShift) do
      begin
        var Y := GridY shl FSampleShift;
        var PY: Single := TileY * TileSize + Y + 0.5;
        var SX0 := X0;
        var SX1 := X1;
        var ZY: Single;
        if Full then
          ZY := T.ZB * (PY - T.Y0)
        else if FSampleShift <> 0 then
        begin
          if not SampleSpan(T^, PY, TileX * TileSize, SX0, SX1, ZY) then
            Continue;
        end
        else if not CoveredSpan(T^, PY, TileX * TileSize, SX0, SX1, ZY) then
          Continue;
        if SX1 < SX0 then
          Continue;
        for var GridX := ((SX0 + FXMask) shr FXShift) to (SX1 shr FXShift) do
        begin
          var X := GridX shl FXShift;
          var PX: Single := TileX * TileSize + X + 0.5;
          var Z := SpanDepth(T^, PX, ZY);
          var I := Y * TileSize + X;
          if B.Tag[I] = ISPFinished then
            Continue;
          if Flat then
          begin
            if (Z < B.Depth[I]) or (Z < -1E30) or IsNaNSingle(Z) then
              Continue;
          end
          else
          begin
            if not DepthPass(Mode, Z, B.Depth[I]) then
              Continue;
            if ZWrite then
              B.Depth[I] := Z;
          end;
          B.Color[I] := Composite(Index, PX, PY, B.Modified[I] <> 0, B.Color[I]);
        end;
      end;
    end;
    Exit;
  end;
  // Autosort: per pixel, the fragments behind the opaque surface blend from
  // the farthest (smaller 1/w) to the nearest; ties follow submission order.
  // At most 256 layers, as the hardware's sorting depth.
  FillChar(F.Head, SizeOf(F.Head), $FF);
  var Used := 0;
  var Capacity := Length(F.Items);
  for var K := FBinStart[Bin] to FBinStart[Bin] + FBinCount[Bin] - 1 do
  begin
    var Index := FBinItems[K];
    var T: PRenderTri := @FTris[Index];
    if FContext.Polys[T.Poly].Pass <> Pass then
      Continue;
    var X0 := Max(T.MinX - TileX * TileSize, 0);
    var X1 := Min(T.MaxX - TileX * TileSize, TileSize - 1);
    var Y0 := Max(T.MinY - TileY * TileSize, 0);
    var Y1 := Min(T.MaxY - TileY * TileSize, TileSize - 1);
    var Full := FFastRaster and (Y1 - Y0 >= 7) and
      CoversRectangle(T^, TileX * TileSize, TileY * TileSize, X0, X1, Y0, Y1);
    if Y1 < Y0 then
      Continue;
    for var GridY := ((Y0 + FSampleMask) shr FSampleShift) to (Y1 shr FSampleShift) do
    begin
      var Y := GridY shl FSampleShift;
      var PY: Single := TileY * TileSize + Y + 0.5;
      var SX0 := X0;
      var SX1 := X1;
      var ZY: Single;
      if Full then
        ZY := T.ZB * (PY - T.Y0)
      else if FSampleShift <> 0 then
      begin
        if not SampleSpan(T^, PY, TileX * TileSize, SX0, SX1, ZY) then
          Continue;
      end
      else if not CoveredSpan(T^, PY, TileX * TileSize, SX0, SX1, ZY) then
        Continue;
      if SX1 < SX0 then
        Continue;
      for var GridX := ((SX0 + FXMask) shr FXShift) to (SX1 shr FXShift) do
      begin
        var X := GridX shl FXShift;
        var Z := SpanDepth(T^, TileX * TileSize + X + 0.5, ZY);
        var I := Y * TileSize + X;
        if B.Tag[I] = ISPFinished then
          Continue;
        // In front of the opaque surface.
        if (Z < B.Depth[I]) or (Z < -1E30) or IsNaNSingle(Z) then
          Continue;
        if Used >= Capacity then
        begin
          Capacity := Max(4096, Capacity * 2);
          SetLength(F.Items, Capacity);
        end;
        var Frag := @F.Items[Used];
        Frag.Z := Z;
        Frag.Tag := Index;
        Frag.Prev := F.Head[I];
        F.Head[I] := Used;
        Inc(Used);
      end;
    end;
  end;
  if Used = 0 then
    Exit;
  var Left := TileX * TileSize;
  var Top := TileY * TileSize;
  for var I := 0 to TileSize * TileSize - 1 do
  begin
    var Link := F.Head[I];
    if Link < 0 then
      Continue;
    var PX: Single := Left + (I mod TileSize) + 0.5;
    var PY: Single := Top + (I div TileSize) + 0.5;
    var Modified := B.Modified[I] <> 0;
    var Color := B.Color[I];
    var Latest := @F.Items[Link];
    var Next := Latest.Prev;
    if Next < 0 then
    begin
      B.Color[I] := Composite(Latest.Tag, PX, PY, Modified, Color);
      Continue;
    end;
    var Earlier := @F.Items[Next];
    if Earlier.Prev < 0 then
    begin
      var Back := Earlier.Tag;
      var Front := Latest.Tag;
      if Earlier.Z > Latest.Z then
      begin
        Back := Latest.Tag;
        Front := Earlier.Tag;
      end;
      Color := Composite(Back, PX, PY, Modified, Color);
      B.Color[I] := Composite(Front, PX, PY, Modified, Color);
      Continue;
    end;
    // Reverse traversal inserts before equal depths, preserving the
    // original submission order. Only the lowest 256 depths contribute.
    var Count := 0;
    while Link >= 0 do
    begin
      var Frag := @F.Items[Link];
      Link := Frag.Prev;
      var Z := Frag.Z;
      var J := Count;
      if Count < Length(F.SortZ) then
        Inc(Count)
      else
      begin
        Dec(J);
        if Z > F.SortZ[J] then
          Continue;
      end;
      while (J > 0) and (F.SortZ[J - 1] >= Z) do
      begin
        F.SortZ[J] := F.SortZ[J - 1];
        F.SortTag[J] := F.SortTag[J - 1];
        Dec(J);
      end;
      F.SortZ[J] := Z;
      F.SortTag[J] := Frag.Tag;
    end;
    for var L := 0 to Count - 1 do
      Color := Composite(F.SortTag[L], PX, PY, Modified, Color);
    B.Color[I] := Color;
  end;
end;

function ScaledTileColor(Row: PCardinal; X, ScaleX: Integer): Cardinal; inline;
begin
  if ScaleX = 1 then
    Exit(Row[X]);
  // Horizontal 2x supersampling: average neighbouring samples.
  Result := ((Row[X * 2] shr 1) and $7F7F7F7F) + ((Row[X * 2 + 1] shr 1) and $7F7F7F7F);
end;

function FilterFieldColor(Above, Center, Below, SideWeight, CenterWeight: Cardinal): Cardinal; inline;
begin
  Result := 0;
  for var Channel := 0 to 3 do
  begin
    var Sum := ((Above and $FF) + (Below and $FF)) * SideWeight + (Center and $FF) * CenterWeight;
    Result := Result or (Min(Cardinal(255), Sum shr 8) shl (Channel * 8));
    Above := Above shr 8;
    Center := Center shr 8;
    Below := Below shr 8;
  end;
end;

procedure TDCRenderer.WriteField;
begin
  // Wait for all tiles so the three-line filter can read across tile seams.
  for var Tile := 0 to High(FFieldTiles) do
    if FFieldTiles[Tile].Written then
      WriteTile(FFieldTiles[Tile].Colors, Tile mod FTilesX, Tile div FTilesX);
end;

procedure TDCRenderer.WriteTile(const Colors: TTileColors; TileX, TileY: Integer);
begin
  var Ctrl := FFBCtrl;
  var Pack := Ctrl and 7;
  var Dither := (Ctrl and 8) <> 0;
  var KVal := (Ctrl shr 8) and $FF;
  var AlphaThreshold := (Ctrl shr 16) and $FF;
  var Stride := FFBStride;
  var Base := FFBBase;
  var ToTexture := (Base and $1000000) <> 0;
  var ClipX := FFBClipX;
  var ClipY := FFBClipY;
  var MinX := Integer(ClipX and $7FF);
  var MaxX := Integer((ClipX shr 16) and $7FF);
  var MinY := Integer(ClipY and $3FF);
  var MaxY := Integer((ClipY shr 16) and $3FF);
  var Bytes: Integer;
  case Pack of
    0..3:
      Bytes := 2;
    4:
      Bytes := 3;
  else
    Bytes := 4;
  end;
  var Width := TileSize div FScaleX;
  var TileAbove, TileBelow: PTileColors;
  TileAbove := nil;
  TileBelow := nil;
  if FFieldY >= 0 then
  begin
    var Tile := TileY * FTilesX + TileX;
    if (TileY > 0) and FFieldTiles[Tile - FTilesX].Written then
      TileAbove := @FFieldTiles[Tile - FTilesX].Colors;
    if (TileY + 1 < FTilesY) and FFieldTiles[Tile + FTilesX].Written then
      TileBelow := @FFieldTiles[Tile + FTilesX].Colors;
  end;
  for var Y := 0 to TileSize - 1 do
  begin
    var SY := TileY * TileSize + Y;
    if (SY < MinY) or (SY > MaxY) then
      Continue;
    var DestY := SY;
    var Row := @Colors[Y * TileSize];
    var Above := Row;
    var Below := Row;
    if FFieldY >= 0 then
    begin
      // Both fields start on line zero. Field 1 continues with 3, 5, ...
      // while field 0 continues with 2, 4, ... (Sega Fig. 3-35).
      if (SY > 0) and (((SY and 1) <> FFieldY) or (SY = 1)) then
        Continue;
      DestY := SY div 2;
      Above := @Colors[Max(Y - 1, 0) * TileSize];
      Below := @Colors[Min(Y + 1, TileSize - 1) * TileSize];
      if (Y = 0) and (TileAbove <> nil) then
        Above := @TileAbove^[(TileSize - 1) * TileSize];
      if (Y = TileSize - 1) and (TileBelow <> nil) then
        Below := @TileBelow^[0];
    end;
    // Full, unscaled RGB565 rows can be packed straight into linear
    // VRAM. Leave clipped, filtered and wrapping rows to the general path.
    var Left := TileX * Width;
    if (Pack = 1) and (FFieldY < 0) and (FScaleX = 1) and
      (Left >= MinX) and (Left + TileSize - 1 <= MaxX) then
    begin
      var Addr := (Base + Cardinal(SY) * Stride + Cardinal(Left * 2)) and FMemory.VRAMMask and not Cardinal(1);
      if (Addr + TileSize * 2 <= FMemory.VRAMMask + 1) and
        (not ToTexture or (FFastRaster and ((Base and 7) = 0) and
        ((Addr and $1FFF) <= $2000 - TileSize * 2))) then
      begin
        var PackedRow: array[0..TileSize div 2 - 1] of Cardinal;
        var Dest := PWord(FMemory.VRAM + Addr);
        if ToTexture then
          Dest := PWord(@PackedRow[0]);
        {$IFDEF PVR_NEON}
        if FFastRaster and Assigned(FPack565) then
        begin
          var Noise: Cardinal := 0;
          if Dither then
            Noise := PCardinal(@DitherMatrix[(SY and 3) * 4])^;
          FPack565(Row, Dest, Noise);
        end
        else
        {$ENDIF}
          if Dither then
          for var X := 0 to TileSize - 1 do
          begin
            var C := Row[X];
            var D := DitherMatrix[(SY and 3) * 4 + (X and 3)];
            var R := Min(255, Integer((C shr 16) and 255) + D);
            var G := Min(255, Integer((C shr 8) and 255) + (D shr 1));
            var B := Min(255, Integer(C and 255) + D);
            Dest[X] := Word(((R shr 3) shl 11) or ((G shr 2) shl 5) or (B shr 3));
          end
        else
          for var X := 0 to TileSize - 1 do
          begin
            var C := Row[X];
            Dest[X] := Word(((C shr 8) and $F800) or ((C shr 5) and $7E0) or ((C shr 3) and $1F));
          end;
        if ToTexture then
        begin
          // The same 32 RGB565 pixels, interleaved by 32-bit words.
          // Count all writes once per bank instead of once per pixel.
          var Linear := FMemory.VRAM64(Addr);
          var First := PCardinal(FMemory.VRAM + Linear);
          var Second := PCardinal(FMemory.VRAM + Linear + $400000);
          for var K := 0 to TileSize div 4 - 1 do
          begin
            First[K] := PackedRow[K * 2];
            Second[K] := PackedRow[K * 2 + 1];
          end;
          if not FBusy then
          begin
            TInterlocked.Add(PInteger(@FMemory.VRAMGens[Linear shr 12])^, TileSize div 2);
            TInterlocked.Add(PInteger(@FMemory.VRAMGens[(Linear shr 12) + 1024])^, TileSize div 2);
          end;
        end;
        Continue;
      end;
    end;
    for var X := 0 to Width - 1 do
    begin
      var SX := TileX * Width + X;
      if (SX < MinX) or (SX > MaxX) then
        Continue;
      var C := ScaledTileColor(Row, X, FScaleX);
      if FFieldY >= 0 then
        C := FilterFieldColor(ScaledTileColor(Above, X, FScaleX), C, ScaledTileColor(Below, X, FScaleX),
          FFieldNeighborWeight, FFieldCenterWeight);
      var A := Integer(C shr 24);
      var R := Integer((C shr 16) and $FF);
      var G := Integer((C shr 8) and $FF);
      var BB := Integer(C and $FF);
      if Dither and (Bytes = 2) then
      begin
        // 4x4 ordered dither before truncation to 5/6 bits.
        var D := DitherMatrix[(SY and 3) * 4 + (SX and 3)];
        R := Min(255, R + D);
        G := Min(255, G + D shr 1);
        BB := Min(255, BB + D);
      end;
      var V: Cardinal;
      case Pack of
        0:
          V := (Cardinal(R shr 3) shl 10) or (Cardinal(G shr 3) shl 5) or Cardinal(BB shr 3) or ((KVal shr 7) shl 15);
        1:
          V := (Cardinal(R shr 3) shl 11) or (Cardinal(G shr 2) shl 5) or Cardinal(BB shr 3);
        2:
          V := (Cardinal(A shr 4) shl 12) or (Cardinal(R shr 4) shl 8) or (Cardinal(G shr 4) shl 4) or Cardinal(BB shr 4);
        3:
          begin
            V := (Cardinal(R shr 3) shl 10) or (Cardinal(G shr 3) shl 5) or Cardinal(BB shr 3);
            if Cardinal(A) >= AlphaThreshold then
              V := V or $8000;
          end;
        4, 5:
          V := (Cardinal(R) shl 16) or (Cardinal(G) shl 8) or Cardinal(BB) or (KVal shl 24);
      else
        V := C;
      end;
      var Offset := Base + Cardinal(DestY) * Stride + Cardinal(SX * Bytes);
      if ToTexture then
      begin
        if Bytes = 2 then
        begin
          // The renderer owns the pending destination. Do not enter
          // the CPU-side barrier for a row spanning a generation page.
          var Linear := FMemory.VRAM64(Offset and FMemory.VRAMMask);
          PWord(FMemory.VRAM + Linear)^ := Word(V);
          if not FBusy then
            TInterlocked.Increment(PInteger(@FMemory.VRAMGens[Linear shr 12])^);
        end
        else
          FMemory.VRAMWrite64Path(Offset and FMemory.VRAMMask, V, 4);
        Continue;
      end;
      var P := FMemory.VRAM + (Offset and FMemory.VRAMMask);
      case Bytes of
        2:
          PWord(FMemory.VRAM + (Offset and FMemory.VRAMMask and not Cardinal(1)))^ := Word(V);
        3:
          begin
            P^ := Byte(V);
            (FMemory.VRAM + ((Offset + 1) and FMemory.VRAMMask))^ := Byte(V shr 8);
            (FMemory.VRAM + ((Offset + 2) and FMemory.VRAMMask))^ := Byte(V shr 16);
          end;
      else
        PCardinal(FMemory.VRAM + (Offset and FMemory.VRAMMask and not Cardinal(3)))^ := V;
      end;
    end;
  end;
end;

procedure TDCRenderer.PrepareEntries;
begin
  // A tile starts from the background (colour and depth) unless it follows
  // its own previous entry; entries are then grouped per tile, in order, as
  // independent work items.
  var Count := Length(FEntries);
  SetLength(FEntryReset, Count);
  SetLength(FEntryTile, Count);
  var Last := -1;
  for var N := 0 to Count - 1 do
  begin
    var TX := Integer((FEntries[N].Control shr 2) and $3F);
    var TY := Integer((FEntries[N].Control shr 8) and $3F);
    if (TX >= FTilesX) or (TY >= FTilesY) then
    begin
      FEntryTile[N] := -1;
      Continue;
    end;
    var Tile := TY * FTilesX + TX;
    FEntryTile[N] := Tile;
    FEntryReset[N] := Tile <> Last;
    Last := Tile;
  end;
  var Tiles := FTilesX * FTilesY;
  var Counts: TArray<Integer>;
  SetLength(Counts, Tiles + 1);
  for var N := 0 to Count - 1 do
    if FEntryTile[N] >= 0 then
      Inc(Counts[FEntryTile[N]]);
  SetLength(FItemStart, Tiles + 1);
  SetLength(FItemEntries, Count);
  FItemCount := 0;
  var Sum := 0;
  var Slot: TArray<Integer>;
  SetLength(Slot, Tiles);
  for var T := 0 to Tiles - 1 do
    if Counts[T] > 0 then
    begin
      FItemStart[FItemCount] := Sum;
      Slot[T] := Sum;
      Inc(Sum, Counts[T]);
      Inc(FItemCount);
    end;
  FItemStart[FItemCount] := Sum;
  for var N := 0 to Count - 1 do
    if FEntryTile[N] >= 0 then
    begin
      FItemEntries[Slot[FEntryTile[N]]] := N;
      Inc(Slot[FEntryTile[N]]);
    end;
end;

procedure TDCRenderer.RenderEntry(N, Slot: Integer);
begin
  var B: PTileBuffers := @FBuffers[Slot];
  var E := FEntries[N];
  var TX := FEntryTile[N] mod FTilesX;
  var TY := FEntryTile[N] div FTilesX;
  if FEntryReset[N] then
    for var I := 0 to TileSize * TileSize - 1 do
    begin
      B.Color[I] := FBackground;
      B.Depth[I] := FBackgroundDepth;
      B.Tag[I] := -1;
      B.Fresh[I] := 1;
    end
  else if (E.Control and $40000000) = 0 then
    // Depth clears unless z_keep (bit 30); colour persists within a tile.
    for var I := 0 to TileSize * TileSize - 1 do
    begin
      B.Depth[I] := FBackgroundDepth;
      B.Tag[I] := -1;
      B.Fresh[I] := 1;
    end;
  FillChar(B.Modified, SizeOf(B.Modified), 0);
  var Complete := False;
  var Header := -1;
  if FISPReady then
    Header := FISPTile[N];
  if (Header >= 0) and not ResolveISP then
    Header := -1;
  if (Header >= 0) and (FISPInput[Header + 4] <> 0) then
  begin
    var Start := Integer(Trunc(FISPInput[Header + 5]));
    Complete := True;
    for var I := 0 to TileSize * TileSize - 1 do
    begin
      var C := PCardinal(@FISPData[Start + I])^;
      if C = ISPReplayColor then
        Complete := False
      else
      begin
        B.Tag[I] := ISPFinished;
        B.Fresh[I] := 0;
        B.Color[I] := C;
      end;
    end;
    Header := -1;
  end;
  if (FContext <> nil) and not Complete then
  begin
    if (E.Lists[0] and $80000000) = 0 then
      if Header >= 0 then
      begin
        var Start := Integer(Trunc(FISPInput[Header + 5]));
        Move(FISPData[Start + TileSize * TileSize], B.Depth[0], SizeOf(B.Depth));
        for var I := 0 to TileSize * TileSize - 1 do
        begin
          var Tag := Integer(Trunc(FISPData[Start + I]));
          if Tag = ISPReplayTag then
          begin
            B.Depth[I] := FBackgroundDepth;
            RasterOpaque(B, TX, TY, TAListOpaque, E.Pass, I);
            Continue;
          end;
          if Tag < -1 then
          begin
            Tag := -2 - Tag;
            var T := @FTris[Tag];
            // Punch-through writes set Fresh again. Modifier-sensitive
            // polygons need the volume result before choosing their colour.
            if not (FPolys[T.Poly].Shadow and ((E.Lists[1] and $80000000) = 0)) then
            begin
              B.Color[I] := PCardinal(@FISPData[Start + 2 * TileSize * TileSize + I])^;
              B.Fresh[I] := 0;
            end;
          end;
          B.Tag[I] := Tag;
        end;
      end
      else
        RasterOpaque(B, TX, TY, TAListOpaque, E.Pass);
    if (E.Lists[4] and $80000000) = 0 then
      RasterOpaque(B, TX, TY, TAListPunchThrough, E.Pass);
    if (E.Lists[1] and $80000000) = 0 then
      ApplyVolumes(B, TX, TY, TAListOpaqueMod, E.Pass, False);
  end;
  if not Complete then
    ShadeOpaque(B, TX, TY);
  if not Complete and (FContext <> nil) and ((E.Lists[2] and $80000000) = 0) then
  begin
    FillChar(B.Modified, SizeOf(B.Modified), 0);
    if (E.Lists[3] and $80000000) = 0 then
      ApplyVolumes(B, TX, TY, TAListTranslucentMod, E.Pass, True);
    RasterTranslucent(B, @FFragments[Slot], TX, TY, E.Pass, (E.Control and $20000000) <> 0);
  end;
  // no_writeout (bit 28) keeps the tile for a following pass.
  if (E.Control and $10000000) = 0 then
  begin
    if FSampleShift = 2 then
      for var Row := 0 to TileSize div 4 - 1 do
      begin
        var Base := Row * 4 * TileSize;
        for var Col := 0 to TileSize div 4 - 1 do
        begin
          var Index := Base + 4 * Col;
          var C := B.Color[Index];
          B.Color[Index + 1] := C;
          B.Color[Index + 2] := C;
          B.Color[Index + 3] := C;
        end;
        Move(B.Color[Base], B.Color[Base + TileSize], TileSize * SizeOf(Cardinal));
        Move(B.Color[Base], B.Color[Base + 2 * TileSize], 2 * TileSize * SizeOf(Cardinal));
      end
    else if FSampleShift = 1 then
      for var Row := 0 to TileSize div 2 - 1 do
      begin
        var Base := Row * 2 * TileSize;
        if FXShift <> 0 then
          for var Col := 0 to TileSize div 2 - 1 do
            B.Color[Base + 2 * Col + 1] := B.Color[Base + 2 * Col];
        Move(B.Color[Base], B.Color[Base + TileSize], TileSize * SizeOf(Cardinal));
      end;
    if FFieldY >= 0 then
    begin
      var Tile := FEntryTile[N];
      FFieldTiles[Tile].Colors := B.Color;
      FFieldTiles[Tile].Written := True;
    end
    else
      WriteTile(B.Color, TX, TY);
  end;
end;

procedure TDCRenderer.RenderTiles(First, Count, Slot: Integer);
begin
  if Slot >= Length(FBuffers) then
    Exit;
  for var N := First to First + Count - 1 do
    if FEntryTile[N] >= 0 then
      RenderEntry(N, Slot);
end;

end.

