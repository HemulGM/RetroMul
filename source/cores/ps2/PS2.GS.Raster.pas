unit PS2.GS.Raster;

// GS drawing: the general registers, vertex queue and primitive assembly
// (points, lines, strips, triangles, fans, sprites), the pixel pipeline
// (texture with CLUT and filtering, fog, alpha/destination-alpha/depth tests,
// blending, FBA, masks, colour clamp) and host/local transfers.
// Triangles use edge functions over the scissored bounding box with plane
// equations for the attributes; sprites step their UV linearly.
// References: GS User's Manual (PS2 Linux Kit), ps2tek.
{$IFDEF PS2_CHECKED}
  {$Q+}
  {$R+}
{$ELSE}
  {$O+}
  {$Q-}
  {$R-}
{$ENDIF}
{$POINTERMATH ON}
{$EXCESSPRECISION OFF}

{$I ..\..\Core.Definitions.Inc}

interface

uses
  {$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  Core.PerformanceHints,
  {$ENDIF}
  Core.Emulation.Types, PS2.GS.Scanout, System.SysUtils, System.Classes,
  System.Math, System.SyncObjs, Core.Snapshots, PS2.Types, PS2.GS.Memory,
  RM.Vulkan.TexScale;

const
  {$IFDEF PS2_VULKAN}
  PS2VulkanSupported = True;
  PS2DefaultRenderer = 'vulkan-hle';
  {$ELSE}
  PS2VulkanSupported = False;
  PS2DefaultRenderer = 'threads';
  {$ENDIF}

  GSRegPRIM = $00;
  GSRegRGBAQ = $01;
  GSRegST = $02;
  GSRegUV = $03;
  GSRegXYZF2 = $04;
  GSRegXYZ2 = $05;
  GSRegTEX0_1 = $06;
  GSRegTEX0_2 = $07;
  GSRegCLAMP_1 = $08;
  GSRegCLAMP_2 = $09;
  GSRegFOG = $0A;
  GSRegXYZF3 = $0C;
  GSRegXYZ3 = $0D;
  GSRegTEX1_1 = $14;
  GSRegTEX1_2 = $15;
  GSRegMIPTBP1_1 = $34;
  GSRegMIPTBP2_1 = $36;
  GSRegTEX2_1 = $16;
  GSRegTEX2_2 = $17;
  GSRegXYOFFSET_1 = $18;
  GSRegXYOFFSET_2 = $19;
  GSRegPRMODECONT = $1A;
  GSRegPRMODE = $1B;
  GSRegTEXCLUT = $1C;
  GSRegSCANMSK = $22;
  GSRegTEXA = $3B;
  GSRegFOGCOL = $3D;
  GSRegTEXFLUSH = $3F;
  GSRegSCISSOR_1 = $40;
  GSRegSCISSOR_2 = $41;
  GSRegALPHA_1 = $42;
  GSRegALPHA_2 = $43;
  GSRegDIMX = $44;
  GSRegDTHE = $45;
  GSRegCOLCLAMP = $46;
  GSRegTEST_1 = $47;
  GSRegTEST_2 = $48;
  GSRegPABE = $49;
  GSRegFBA_1 = $4A;
  GSRegFBA_2 = $4B;
  GSRegFRAME_1 = $4C;
  GSRegFRAME_2 = $4D;
  GSRegZBUF_1 = $4E;
  GSRegZBUF_2 = $4F;
  GSRegBITBLTBUF = $50;
  GSRegTRXPOS = $51;
  GSRegTRXREG = $52;
  GSRegTRXDIR = $53;
  GSRegHWREG = $54;
  GSRegSIGNAL = $60;
  GSRegFINISH = $61;
  GSRegLABEL = $62;

type
  TPS2GSVertex = record
    X, Y: Integer; // 12.4 fixed, offset applied
    Z: Cardinal;
    F: Integer;
    R, G, B, A: Integer;
    S, T, Q: Single;
    U, V: Integer; // 10.4 fixed
  end;

  // Everything one primitive needs, resolved from the registers.
  TPS2GSDraw = record
    Ctx: Integer;
    IIP, TME, FGE, ABE, FST: Boolean;
    FBP, FBW, FPSM: Cardinal;
    FBMSK: Cardinal;
    ZBP, ZPSM: Cardinal;
    ZMSK: Boolean;
    SX0, SX1, SY0, SY1: Integer;
    ATE: Boolean;
    ATST, AREF, AFAIL: Integer;
    DATE, DATM: Boolean;
    ZTE: Boolean;
    ZTST: Integer;
    BlendA, BlendB, BlendC, BlendD, BlendFix: Integer;
    PABE, FBA, ColClamp: Boolean;
    TBP, TBW, TPSM, TW, TH: Cardinal;
    TCC: Boolean;
    TFX: Integer;
    WMS, WMT: Integer;
    MINU, MAXU, MINV, MAXV: Integer;
    // TEX1: filter when magnifying (MMAG) and minifying (MMIN 0..5), the
    // last mipmap level (MXL), LOD from K only (LCM), L and K.
    Linear: Boolean;
    MMIN, MXL: Integer;
    LCM: Boolean;
    LShift: Integer;
    K: Single;
    // The LOD decides between MMAG and MMIN, or picks levels.
    UseLod: Boolean;
    // Base pointers and widths of levels 0..6 (TEX0, MIPTBP1, MIPTBP2).
    LevelTBP, LevelTBW: array[0..6] of Cardinal;
    TA0, TA1: Integer;
    AEM: Boolean;
    FogR, FogG, FogB: Integer;
    // Worked out once: the largest depth of ZPSM, a 16- or 24-bit frame,
    // whether a pixel reads the frame's colour (when its alpha is written),
    // the CLUT format and the 4-bit formats' CSA offset.
    ZMax: Cardinal;
    FB16, FB24: Boolean;
    DstRead: Boolean;
    Clut32: Boolean;
    ClutOffset: Integer;
  end;

  PPS2GSDraw = ^TPS2GSDraw;

  TPS2GSPrimitive = (gpPoint, gpLine, gpTriangle, gpSprite);

  // How the band threads take a command: each draws its own rows (Draw);
  // the same once every band has finished the earlier commands (Barrier);
  // or, once they have, the first band does the whole job alone while the
  // others wait for it (SoloDraw: a primitive reading its own target;
  // SoloWrite: pixels of a host-to-local transfer; SoloCopy: a local-to-local
  // transfer; SoloClut: a CLUT load). Clut: the first band loads a CLUT while
  // the others wait for it, without waiting for the earlier commands.
  TPS2GSCommandOp = (coDraw, coBarrier, coSoloDraw, coSoloWrite, coSoloCopy, coSoloClut, coClut);

  TPS2GSClut = array[0..511] of Word;

  // A set of the 512 pages (8 KiB) of GS memory.
  TPS2GSPages = array[0..15] of Cardinal;

  // The pages a primitive draws in (frame; depth when it tests or writes it)
  // and reads as texture; whether it may read what it draws.
  TPS2GSFootprint = record
    Frame, Depth, Texture: TPS2GSPages;
    UsesZ, WritesZ, Feedback: Boolean;
  end;

  // A primitive to draw: its kind, the drawing state and its vertices; the
  // host rounding it was queued with (the EE runs with truncation), which
  // the drawing's arithmetic follows wherever it is drawn.
  TPS2GSCommand = record
    Kind: TPS2GSPrimitive;
    Op: TPS2GSCommandOp;
    Rounding: TRoundingMode;
    // The CLUT: a slot of the raster's ring (-1: its current one).
    Clut: Integer;
    D: TPS2GSDraw;
    V: array[0..2] of TPS2GSVertex;
    // SoloWrite: XferCount pixels of the raster's transfer ring from
    // XferStart, the first at (XferX, XferY) of the area. SoloWrite and
    // SoloCopy: the transfer's BITBLTBUF, TRXPOS and TRXREG.
    XferStart: Int64;
    XferCount, XferX, XferY: Integer;
    XferRegs: array[0..2] of UInt64;
  end;

  PPS2GSCommand = ^TPS2GSCommand;

  // Called before an accelerated draw with the pages it reads and writes
  // and whether it takes the current CLUT.
  TPS2GSBeforeDraw = reference to function(const Reads, Writes: TPS2GSPages; Palette: Boolean; Area: Int64): Boolean;
  // Asked when an accelerated draw's texture pages meet its targets':
  // whether it may take the primitive being drawn.

  TPS2GSOverlapAllowed = reference to function: Boolean;
  // Reads GS memory (QueueRead).

  TPS2GSRead = reference to procedure(Memory: TPS2GSMemory);

  TPS2GSAccelerator = class abstract
  protected
    FPending: Boolean;
    // Staged writes are open (CommitStaged hands them over).
    FStaging: Boolean;
    // The rounding of the thread it draws on, when that thread keeps it
    // known (the GS worker: SetHostRounding); else GetRoundMode.
    FRoundingKnown: Boolean;
    FRounding: TRoundingMode;
    FRevision: Int64;
    FBeforeDraw: TPS2GSBeforeDraw;
    FOverlapAllowed: TPS2GSOverlapAllowed;
  public
    // The raster's reads of GS memory (the display, local copies and reads)
    // need only the pages they touch (AccessPages), not a Sync.
    PageReads: Boolean;
    procedure Sync; virtual; abstract;
    // CPU access to wrapped 8 KiB GS pages; unknown accelerators sync fully.
    procedure ReadPages(First, Last: Integer); virtual;
    procedure WritePages(First, Last: Integer); virtual;
    // The same for sets of pages read and written.
    procedure AccessPages(const Reads, Writes: TPS2GSPages); virtual;
    // Something it drew is not in GS memory yet (Pending by default).
    function Newer: Boolean; virtual;
    property Pending: Boolean read FPending;
    // Incremented when work is queued; zero disables CPU write-barrier caching.
    property Revision: Int64 read FRevision;
    // Host software queues must publish before an accepted GPU draw reads
    // their targets, textures or the current palette snapshot.
    property BeforeDraw: TPS2GSBeforeDraw read FBeforeDraw write FBeforeDraw;
    // Unassigned: such draws are declined.
    property OverlapAllowed: TPS2GSOverlapAllowed read FOverlapAllowed write FOverlapAllowed;
    function Sprite(const D: TPS2GSDraw; const V0, V: TPS2GSVertex; X0, Y0, X1, Y1: Integer; Lod: Single): Boolean; virtual; abstract;
    // Optional full coverage/interpolation; False retains the fragment path.
    function Triangle(const D: TPS2GSDraw; const V0, V1, V2: TPS2GSVertex; X0, Y0, X1, Y1: Integer): Boolean; virtual;
    function BeginTriangle(const D: TPS2GSDraw; X0, Y0, X1, Y1: Integer): Boolean; virtual; abstract;
    // A point or line (V1 unused for points) drawn by the accelerator; False
    // (the default) leaves it to the software renderer after a Sync.
    function PointOrLine(const D: TPS2GSDraw; Kind: TPS2GSPrimitive; const V0, V1: TPS2GSVertex): Boolean; virtual;
    procedure Fragment(X, Y: Integer; Z: Cardinal; R, G, B, A, F, U, V: Integer; Lod: Single); virtual; abstract;
    procedure EndTriangle; virtual; abstract;
    // A host-to-local transfer writes Pages: the memory to write them in
    // while pending draws still read them (the accelerator copies them over
    // after those, CommitStaged), or nil (AccessPages decides).
    function StageWrites(const Pages: TPS2GSPages): TPS2GSMemory; virtual;
    // Whether StageWrites would take a transfer to Pages (pending draws only
    // read them).
    function WouldStage(const Pages: TPS2GSPages): Boolean; virtual;
    // Staged writes are open; CommitStaged hands them to the accelerator.
    property Staging: Boolean read FStaging;
    procedure CommitStaged; virtual;
    procedure SetHostRounding(Value: TRoundingMode);
    function HostRounding: TRoundingMode; inline;
    // Pages First..Last (wrapped) as everything queued leaves them, read
    // without a Sync: True with the memory holding them (nil: GS memory).
    function StagedRead(First, Last: Integer; out Memory: TPS2GSMemory): Boolean; virtual;
  end;

  TPS2GSCoverageMemo = record
    XY0, XY1, XY2, ClipX, ClipY: UInt64;
    Pixels: Int64;
    X0, Y0, X1, Y1: Integer;
    RGBX0, RGBY0, RGBX1, RGBY1: Integer;
  end;

  PPS2GSCoverageMemo = ^TPS2GSCoverageMemo;

  TPS2GSRaster = class;

  TPS2HighCut = reference to procedure(Owner: TPS2GSRaster; Memory: TPS2GSMemory; Certified: Boolean);

  // A texture level of the primitive being drawn: its addresses, size and
  // clamp region, in its own texels.
  TPS2GSTexLevel = record
    Addr: TPS2GSAddressing;
    W, H, MinU, MaxU, MinV, MaxV: Integer;
  end;

  PPS2GSTexLevel = ^TPS2GSTexLevel;

  // A sprite column's texels (TPS2GSDrawer.SpriteTexel): the column parts of
  // their addresses (page, offset index) and the filter's weight.
  TPS2GSSpriteColumn = record
    A0, A1, O0, O1, FU: Cardinal;
  end;

  // A triangle's attributes for TPS2GSDrawer.FillTriangle: per vertex as
  // doubles, the inverse of its doubled signed area and the texture size
  // (in 1/16 texels) for S and T.
  TPS2GSTriangle = record
    InvArea: Double;
    R, G, B, A, F, Z, U, V, S, T, Q: array[0..2] of Double;
    SW, TH: Double;
    NeedZ: Boolean;
    // The depth test is done before the other attributes (and not again).
    EarlyZ: Boolean;
  end;

  // The pixel pipeline of one thread: draws primitives into GS memory. With
  // bands (BandCount > 1) only the rows of its band (8-row stripes taken in
  // turn); counting only (CountOnly), it finds which pixels a primitive
  // covers and draws none. PixelsDrawn counts the pixels inside the scissor.
  TPS2GSDrawer = class
  private
    FOwner: TPS2GSRaster;
    FFeedbackCopy: TArray<Cardinal>;
    FFeedbackPages: TPS2GSPages;
    FReadFeedback: Boolean;
    FMemory: TPS2GSMemory;
    FD: TPS2GSDraw;
    FClut: PWord;
    FBand, FBandCount: Integer;
    FCountOnly: Boolean;
    FAccelerating: Boolean;
    FPixels: Int64;
    // LOD of the pixel being drawn (K when LCM is set).
    FLod: Single;
    // The primitive's frame and depth buffer addresses, and its texture
    // levels (prepared when first sampled: a bit per level in LevelsReady).
    FFrameAddr, FDepthAddr: TPS2GSAddressing;
    FLevels: array[0..6] of TPS2GSTexLevel;
    FLevelsReady: Cardinal;
    // The pixel passed the depth test already (FillTriangle's early test).
    FZPassed: Boolean;
    // DrawSprite's texture U by column.
    FSpriteU: TArray<Integer>;
    // DrawSprite's texels where it samples one level (SpriteFast): their
    // addresses (TPS2GSAddressing.Addr) as column parts (from SpriteX0) and
    // the row's, which DrawSprite sets for each row.
    FSpriteFast, FSpriteLinear: Boolean;
    FSpriteX0: Integer;
    FSpriteColumns: TArray<TPS2GSSpriteColumn>;
    FSpriteOffsets: PWord;
    FSpriteMask, FRowA0, FRowA1, FRowO0, FRowO1, FRowFV: Cardinal;
    // A pixel is watched (the raster's WatchX, WatchY).
    FWatch: Boolean;
    function InBand(Y: Integer): Boolean; inline;
    procedure DrawPoint(const V: TPS2GSVertex);
    procedure DrawLine(const V0, V1: TPS2GSVertex);
    procedure CaptureFeedback(X0, Y0, X1, Y1: Integer);
    procedure DrawTriangle(const V0, V1, V2: TPS2GSVertex; AlreadyOffered: Boolean);
    procedure FillTriangle(const T: TPS2GSTriangle; Y, X0, X1: Integer; E0, E1, Step0, Step1: Int64);
    procedure PrepareLevel(Level: Integer);
    procedure DrawSprite(const V0, V1: TPS2GSVertex; AlreadyOffered: Boolean);
    procedure LogWatch(X, Y: Integer; WriteFB, WriteZ: Boolean; R, G, B, A: Integer; Z: Cardinal);
    procedure LogSprite(const V0, V1: TPS2GSVertex);
    procedure LogTriangle(const V0, V1, V2: TPS2GSVertex);
    procedure Pixel(X, Y: Integer; Z: Cardinal; R, G, B, A, F: Integer; U, V: Integer);
    procedure Shade(X, Y: Integer; Z: Cardinal; R, G, B, A, F: Integer; U, V: Integer);
    function Texel(U, V: Integer): Cardinal;
    function SampleLevel(Level, U, V: Integer; Linear: Boolean): Cardinal;
    function TexelAt(const L: TPS2GSTexLevel; TU, TV: Integer): Cardinal; inline;
    function TexelFrom(Address: Cardinal): Cardinal; inline;
    function SingleLevel(out Level: Integer; out Linear: Boolean): Boolean;
    procedure PrepareSprite(Level, X0, X1: Integer);
    procedure PrepareSpriteRow(Level, V: Integer);
    function SpriteTexel(I: Integer): Cardinal; inline;
    function SpriteRowsFit: Boolean;
    procedure ShadeSpriteRow(Y, X0, X1: Integer; Z: Cardinal; R0, G0, B0, A0, F: Integer);
    procedure ShadeSpriteRowPlain(Y, X0, X1: Integer; Z: Cardinal; R0, G0, B0, A0: Integer);
    procedure SetLod(Q: Single); inline;
    function ClampCoord(C, Size, Mode, MinC, MaxC: Integer): Integer; inline;
  public
    constructor Create(Owner: TPS2GSRaster; Band, BandCount: Integer; CountOnly: Boolean);
    procedure Draw(const Command: TPS2GSCommand; AlreadyOffered: Boolean = False);
    property PixelsDrawn: Int64 read FPixels;
  end;

  TPS2GSBands = class;

  TPS2GSWorker = class;

  TPS2GSRaster = class
  private
    FMemory: TPS2GSMemory;
    // Async: the worker whose raster draws (this one, Shadow, counts the
    // pixels and transfers and takes the events); whether the memory is this
    // raster's (the worker's raster shares its front's).
    FWorker: TPS2GSWorker;
    FShadow: Boolean;
    // The worker's raster: its pixel count times nothing (the front raster
    // counts them); queued primitives are weighed by their rectangles.
    FUncounted: Boolean;
    FOwnsMemory: Boolean;
    // Async (this raster): for each page, the worker's entry count after the
    // last entry that may write it; the pages of the host-to-local transfer
    // last started and the entry count after its last data.
    FPageWritten: array[0..511] of Int64;
    FScanNeed: TPS2PageQueueTimes;
    FRGBDirty, FRGBScan: TPS2GSPages;
    FRGBFrom, FRGBPrevious: Int64;
    FTransferRGB: TPS2PageQueueTimes;
    FRGBGroup: record
      Valid, Color, Depth: Boolean;
      BP, BW, Fmt, ZBP, ZFmt: Cardinal;
      X0, Y0, X1, Y1: Integer;
    end;
    FScanWrite: Int64;
    FXferArea: TPS2GSPages;
    FXferAreaEntry: Int64;
    // The primitives queued since the last FlushMarks drew through one frame
    // buffer (and depth buffer, MarkZ) within this pixel rectangle; the
    // entry count after the last of them.
    FMarking, FMarkZ: Boolean;
    FMarkFBP, FMarkFBW, FMarkFPSM, FMarkZBP, FMarkZPSM: Cardinal;
    FMarkX0, FMarkY0, FMarkX1, FMarkY1: Integer;
    FMarkEntry: Int64;
    FCoverageMemo: TArray<TPS2GSCoverageMemo>;
    FCoverageIndex: TArray<UInt64>;
    FCoverageNext, FCoverageWrite, FCoverageUsed: Integer;
    // FD is not what the registers say any more (SetupDraw works it out).
    FDrawDirty: Boolean;
    FScopedFresh: Boolean;
    FOnSignal, FOnFinish: TProc;
    FSignal, FFinish: Boolean;
    FQueue: array[0..2] of TPS2GSVertex;
    FQueueCount: Integer;
    FStripIndex: Integer;
    FCurrent: TPS2GSVertex;
    FQ: Single;
    FClut: TPS2GSClut;
    FCBP0, FCBP1: Cardinal;
    FD: TPS2GSDraw;
    // Host-to-local transfer.
    FXferActive: Boolean;
    FXferX, FXferY: Integer;
    FXferBits: UInt64;
    FXferBitCount: Integer;
    FXferGPURevision: Int64;
    // Where host-to-local pixels written here go: the accelerator's staged
    // copy (StageWrites), or nil for GS memory.
    FXferMemory: TPS2GSMemory;
    // The transfer is staged here although the band threads have work
    // queued (none of it on its pages): its pixels skip their queue.
    FXferDirect: Boolean;
    // The worker's raster: the rounding its thread draws with (the control
    // word of the last kick), known without reading MXCSR.
    FRoundingKnown: Boolean;
    FRounding: TRoundingMode;
    FReadBuffer: TArray<Cardinal>;
    FReadPos: Integer;
    FPrimitives, FPixels, FXferPixels: Int64;
    // Drawing on this thread, and counting the pixels of what the band
    // threads draw (their timing is the same).
    FDrawer, FCounter: TPS2GSDrawer;
    FCommand: TPS2GSCommand;
    FThreads: Integer;
    FBands: TPS2GSBands;
    FAccelerator: TPS2GSAccelerator;
    FVulkan, FHLE: Boolean;
    FHLEResolution, FHLETextureScale: Integer;
    FNativeBounds: UInt64;
    FDisplayLUID: UInt64;
    FHLETextureFilter: TTexScaleFilter;
    FVulkanError: string;
    // Something queued since the last Sync; the 8 KiB pages queued
    // primitives write and read as texture, and the buffer (base, width,
    // format) each written page is drawn through. These only cover what the
    // next command may overlap (a barrier orders everything before it);
    // FPendingWrites has every page written since the last Sync, for reads
    // of GS memory on this thread.
    FPending: Boolean;
    FWritten, FRead, FPendingWrites: TPS2GSPages;
    // The pages queued commands read (textures, depth, CLUTs, copy sources)
    // until the next Sync, for accelerated draws writing them.
    FPendingReads: TPS2GSPages;
    FPageOwner: array[0..511] of UInt64;
    // Host-to-local pixels for the band threads (with FQueueXfer): the ring,
    // its next position, the run not queued yet (its start, length and first
    // pixel in the area), and the ring and queue positions of the queued
    // runs, oldest first.
    FQueueXfer: Boolean;
    FXferRing: TArray<Cardinal>;
    FXferRingPos, FXferRunStart: Int64;
    FXferRunCount, FXferRunX, FXferRunY: Integer;
    FXferRuns: array[0..31] of record
      StartPos, Position: Int64;
    end;
    FXferRunHead, FXferRunTail: Integer;
    // CLUTs of queued primitives (the current one copied when it changed),
    // and the queue position after the last primitive using each.
    FClutRing: array of TPS2GSClut;
    FClutUse: array of Int64;
    // The queue position after the load of each slot's CLUT (0: none).
    FClutLoaded: array of Int64;
    FClutSlot: Integer;
    FClutChanged: Boolean;
    // The pixels of the primitive being queued (the counter's).
    FCommandPixels: Int64;
    // Where the accelerator's recent primitives went: ones it can take (taken
    // or declined), or to the band threads as it cannot draw them (halved
    // every 4096).
    FRecentAccepted, FRecentFallbacks: Integer;
    FRoute: (rtNone, rtAccelerated, rtDeclined, rtUnsupported);
    function OwnedElsewhere(const Pages: TPS2GSPages; Key: UInt64): Boolean;
    function Hazard(const C: TPS2GSCommand; const F: TPS2GSFootprint): Boolean;
    procedure MarkQueued(const C: TPS2GSCommand; const F: TPS2GSFootprint);
    procedure MarkPendingDraw(const F: TPS2GSFootprint);
    procedure MarkPendingArea(const Regs: array of UInt64);
    procedure ClearOverlap;
    function Queueing: Boolean; inline;
    procedure FlushTransfer;
    procedure RunSolo(const C: TPS2GSCommand; Drawer: TPS2GSDrawer);
    procedure CopyLocal(Buf, Pos, Reg: UInt64);
    procedure Kick(DrawingKick: Boolean; EmptyNative: Boolean = False);
    function VertexOffset: UInt64; inline;
    procedure StripVertex(const Vertex: TPS2GSVertex; DrawingKick, EmptyNative: Boolean; Off: UInt64);
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
    procedure WritePackedStrip(Data: PPS2Reg128; Count: Integer);
{$ENDIF}
    procedure SetupDraw;
    procedure DrawSpriteList(Data: PPS2Reg128; Count: Integer);
    function ShadowTriangle(const V0, V1, V2: TPS2GSVertex): PPS2GSCoverageMemo;
    procedure Draw(Kind: TPS2GSPrimitive; const V0, V1, V2: TPS2GSVertex; var EmptyNative: Boolean);
    procedure QueueDraw(const F: TPS2GSFootprint);
    procedure WeighCommand;
    function BorrowTriangle(const V0, V1, V2: TPS2GSVertex): Boolean;
    procedure NoteRoute;
    {$IFDEF PS2_VULKAN}
    function BeforeAccelerated(const Reads, Writes: TPS2GSPages; Palette: Boolean; Area: Int64): Boolean;
    function CommandOverlapAllowed: Boolean;
    {$ENDIF}
    function QueueFallback(Drawer: TPS2GSDrawer): Boolean;
    procedure SyncSoftware;
    procedure CheckPrimLogBreak;
    procedure LogRegister(Index: Integer; Value: UInt64);
    procedure LoadClut(Tex0: UInt64);
    procedure ReadClut(Tex0, TexClut: UInt64; var Clut: TPS2GSClut; Memory: TPS2GSMemory = nil);
    function GetMemory: TPS2GSMemory;
    procedure SetThreads(Value: Integer);
    procedure SetVulkan(Value: Boolean);
    procedure SetHLE(Value: Boolean);
    function GetHLEReport: string;
    function GetVulkanDraws: Int64;
    function GetVulkanSubmissions: Int64;
    function GetVulkanTexturedDraws: Int64;
    function GetVulkanTriangles: Int64;
    function GetVulkanRasterizedTriangles: Int64;
    function GetVulkanNativeTriangles: Boolean;
    function GetVulkanTriangleDispatches: Int64;
    procedure StartTransfer;
    procedure FeedWord(W: Cardinal);
    procedure CheckGPUTransfer;
    procedure SetHostRounding(Value: TRoundingMode);
    procedure BeginTransferRun;
    function ConsumeImageQuads(Data: PByte; Stride, Count: Integer; PrivateRun: Boolean): Integer;
    procedure TransferPixel(Value: Cardinal);
    procedure LocalToLocal;
    procedure LocalToHost;
    // The worker's raster: Front's memory and state, no threads or GPU yet.
    constructor CreateInner(Front: TPS2GSRaster);
    // The state a snapshot holds, but the memory (shared).
    procedure CopyStateFrom(Source: TPS2GSRaster);
    // The raster that draws: the worker's (its queue taken; Synced: and
    // drawn) or this one.
    function Drawing(Synced: Boolean = False): TPS2GSRaster;
    function GetAsync: Boolean;
    procedure SetAsync(Value: Boolean);
    // Async: the pages may be written by the worker's entries up to Entry.
    procedure MarkWritten(BP, BW, PSM: Cardinal; X0, Y0, X1, Y1: Integer; Entry: Int64);
    procedure MarkAreaWritten(Buf, Pos, Reg: UInt64; var Pages: TPS2GSPages);
    procedure FlushMarks;
    procedure FlushRGB;
    procedure MarkRGB(AX, AY, BX, BY: Integer);
    // GS memory holds what is drawn in Pages (everything, unless the
    // accelerator takes reads by pages).
    procedure SyncPages(const Pages: TPS2GSPages);
  public
    // Diagnostics: commands queued for the band threads by operation (next
    // to Regs: what the emulation thread writes, away from what bands read).
    QueuedOps: array[0..7] of Int64;
    Regs: array[0..$7F] of UInt64;
    SigLblId: UInt64;
    // Diagnostics: transfers started (BITBLTBUF, TRXPOS, TRXREG, TRXDIR) when assigned.
    TransferLog: TStrings;
    PrimLog: TStrings;
    // Diagnostics: OnPrimLogBreak runs before the next sprite, triangle or
    // transfer once PrimLog holds PrimLogBreak lines (then PrimLogBreak is 0).
    PrimLogBreak: Integer;
    OnPrimLogBreak: TProc;
    // Diagnostics: writes to this pixel go to PrimLog (WatchX -1: none).
    WatchX, WatchY: Integer;
    constructor Create;
    destructor Destroy; override;
    procedure Reset;
    procedure WriteRegister(Index: Integer; Value: UInt64);
    function WritePackedVertices(Data: PPS2Reg128; Count: Integer): Boolean;
    function WriteSpriteList(Data: PPS2Reg128; Count: Integer): Boolean;
    procedure WriteImage(const Data: TPS2Reg128);
    // Image quadwords Data, Data + Stride, ... (Count of them) as WriteImage
    // writes them, at once where it would write them here (not queued for
    // the band threads) whole: how many it took (the rest: WriteImage).
    function WriteImageQuads(Data: PByte; Stride, Count: Integer): Integer;
    // Only the shadow progress is combined; the worker retains every quad.
    function WriteImageRun(Data: PByte; Count: Integer): Integer;
    function ReadImage(out Data: TPS2Reg128): Boolean;
    procedure ClearSignal;
    procedure ClearFinish;
    // The FINISH event reaches CSR (after the drawing time, see OnFinish).
    procedure SetFinish;
    procedure SerializeState(State: TStateArchive);
    // Waits until the band threads have drawn everything queued.
    procedure Sync;
    // GS memory as drawn so far (waits for the band threads).
    property Memory: TPS2GSMemory read GetMemory;
    // The same where only Pages are read (the display): Async, it waits for
    // the worker only when what it has not finished drawing may write them.
    // With DeferDisplay, try the device image first and request any
    // missing native pages with MemoryFor before using the CPU pointer.
    function MemoryFor(const Pages: TPS2GSPages; ForDisplay: Boolean = False; DeferDisplay: Boolean = False): TPS2GSMemory;
    function PagesNeed(const Pages: TPS2GSPages): Int64;
    // Whether MemoryFor(Pages) would not wait.
    function PagesDrawn(const Pages: TPS2GSPages): Boolean;
    // Read with GS memory as everything queued so far draws Pages: Async, on
    // the worker's thread once it gets there, in order (syncing its band
    // threads and GPU first only where MemoryFor would wait), else at once.
    procedure QueueRead(const Pages: TPS2GSPages; const Read: TPS2GSRead);
    // Waits until the reads queued have run.
    procedure QueueHighCut(const Pages: TPS2GSPages; const Capture: TPS2HighCut);
    function HighCutPixels(Circuit: Integer; BP, BW, PSM: Cardinal; X, Y, W, H: Integer; out Pixels: TArray<Cardinal>; Certified: Boolean; Direct: PEmulationVideoSurface = nil): Boolean;
    procedure FinishReads;
    // Host-only HLE options: never serialized into guest snapshots.
    procedure ConfigureHLE(Resolution, TextureScale: Integer; TextureFilter: TTexScaleFilter);
    {$IFDEF PS2_VULKAN}
    function CreateDisplayScanout(const Source: string; PushSize: Integer): IEmulationScanout;
    {$ENDIF}
    property DisplayLUID: UInt64 read FDisplayLUID write FDisplayLUID;
    function FrameScale: Integer;
    function ReadHLECircuit(Circuit: Integer; BP, BW, PSM: Cardinal; X, Y, W, H: Integer; out Pixels: TArray<Cardinal>; Direct: PEmulationVideoSurface = nil): Boolean;
    // Band threads drawing (0 or 1: none, everything drawn at once on the
    // caller's thread). The memory and timing are the same either way.
    property Threads: Integer read FThreads write SetThreads;
    // Drawing on a thread of its own (TPS2GSWorker; x64 Windows, no
    // diagnostics logs): this thread only counts what the timing needs. The
    // memory, timing and snapshots are the same either way.
    property Async: Boolean read GetAsync write SetAsync;
    property Vulkan: Boolean read FVulkan write SetVulkan;
    // Drawing with the Vulkan HLE renderer (TPS2GSHLE, PS2.GS.VulkanHLE): not
    // the software renderer's pixels, the timing the same. On the drawing
    // raster's thread (the worker's when Async), without band threads or
    // Vulkan LLE; VulkanError says why it could not start.
    property HLE: Boolean read FHLE write SetHLE;
    // Its counts, for diagnostics.
    property HLEReport: string read GetHLEReport;
    property VulkanError: string read FVulkanError;
    property VulkanDraws: Int64 read GetVulkanDraws;
    property VulkanSubmissions: Int64 read GetVulkanSubmissions;
    property VulkanTexturedDraws: Int64 read GetVulkanTexturedDraws;
    property VulkanTriangles: Int64 read GetVulkanTriangles;
    property VulkanRasterizedTriangles: Int64 read GetVulkanRasterizedTriangles;
    property VulkanNativeTriangles: Boolean read GetVulkanNativeTriangles;
    property VulkanTriangleDispatches: Int64 read GetVulkanTriangleDispatches;
    property SignalPending: Boolean read FSignal;
    property FinishPending: Boolean read FFinish;
    property OnSignal: TProc read FOnSignal write FOnSignal;
    // When assigned, a FINISH write calls it instead of raising the event now.
    property OnFinish: TProc read FOnFinish write FOnFinish;
    property Primitives: Int64 read FPrimitives;
    property PixelsDrawn: Int64 read FPixels;
    property PixelsTransferred: Int64 read FXferPixels;
  end;

  // Band threads. Each draws every queued primitive, in queue order, with a
  // drawer of its own band; a pixel's primitives are all drawn by one thread,
  // so the memory ends up as drawn on one thread.
  TPS2GSBands = class
  private
    const
      RingBits = 12;
      RingSize = 1 shl RingBits;
      RingMask = RingSize - 1;
      SpinRounds = 4000;
  public
    const
      WakeWeight = 2048;
  private
  private
    type
      TBand = class(TThread)
      private
        FOwner: TPS2GSBands;
        FIndex: Integer;
        FDrawer: TPS2GSDrawer;
        // The first band's drawer for whole primitives (SoloDraw).
        FSolo: TPS2GSDrawer;
      protected
        procedure Execute; override;
      public
        constructor Create(Owner: TPS2GSBands; Index: Integer; Drawer: TPS2GSDrawer);
        destructor Destroy; override;
      end;

      // What one band thread writes, a cache line apart from the others.
      TSlot = record
        Consumed: Int64;
        Sleeping: Integer;
        Wake: TEvent;
        Pad: array[0..4] of Int64;
      end;
  private
    FRaster: TPS2GSRaster;
    FRing: TArray<TPS2GSCommand>;
    FWrite, FPublished: Int64;
    FSlots: TArray<TSlot>;
    FBands: TArray<TBand>;
    FProgress: TEvent;
    FMainWaiting, FFailed, FBandsWaiting: Integer;
    FUnwoken: Integer;
    FFailure: string;
    function published: Int64; inline;
    function Slowest: Int64;
    procedure WaitConsumed(Value: Int64);
    // A band thread waits until every band (or the first one) has taken the
    // commands before Value.
    procedure BandWait(Index: Integer; Value: Int64; FirstOnly: Boolean);
    procedure WakeWaitingBands;
    procedure Fail(const Message: string);
    procedure CheckFailed;
  public
    constructor Create(Raster: TPS2GSRaster; Count: Integer);
    destructor Destroy; override;
    // Room for the next primitive (waits for it); Publish hands it over. Bands
    // asleep for want of work are woken once the commands since the last wake
    // weigh WakeWeight (about pixels: a wake costs the emulation thread a
    // system call), or this thread waits for them.
    function Next: PPS2GSCommand;
    procedure Publish(Weight: Integer = WakeWeight);
    procedure Sync;
    // Primitives queued so far; waits until the first Position are drawn.
    property Position: Int64 read FWrite;
    procedure WaitFor(Position: Int64);
    // Waits until the first band thread has taken the commands before Value.
    procedure WaitFirst(Value: Int64);
  end;

  // The drawing of an Async raster, on a thread of its own: the register
  // writes, image quadwords and assembled vertices the front raster took, in order,
  // for a raster of its own (Inner) sharing the GS memory. A drawing kick
  // carries the emulation thread's SSE control word (rounding, flush and
  // denormal modes), which this thread takes for it, so the arithmetic is
  // the same as on the emulation thread.
  TPS2GSWorker = class(TThread)
  private
    const
      // Leave space for a burst of register and image writes while the
      // previous field finishes. This is the asynchronous GS worker only.
      RingBits = 19;
      RingSize = 1 shl RingBits;
      RingMask = RingSize - 1;
      SpinRounds = 4000;
      // Entry kinds besides register numbers (0..127).
      EntryImage = 128;
      EntrySync = 129;
      EntryFence = 130;
      // A queued read (Value: its slot).
      EntryRead = 131;
      EntryVertex = 132;
      EntryVertexOnly = 133;
      EntryEmptyTriangle = 134;
      EntrySprites = 135;
      EntryNativeBounds = 136;
      ReadSlots = 8;
  private
    type
      TEntry = record
        Csr: Cardinal;
        Value: UInt64;
      end;

      PEntry = ^TEntry;
  private
    FInner: TPS2GSRaster;
    DisplayFence, QueueId: Int64;
    // The device can already display a prefix that is still newer than
    // CPU memory. Only the worker or the drained producer reads this.
    FDisplayDone: Int64;
    FRing: TArray<TEntry>;
    // Three arrays share the original logical entry number, ownership and
    // release/acquire boundary. IMAGE bytes can be copied contiguously.
    FKinds: TBytes;
    FImageQuads: TArray<TPS2Reg128>;
    // Indexed by the entry's ring position, with the same lifetime as that
    // entry. IMAGE entries stay small instead of carrying vertex-sized data.
    FVertices: TArray<TPS2GSVertex>;
    // The emulation thread's: entries written, published, consumed as last
    // seen; nothing queued since the last Drain (2: and Inner synced).
    FWrite, FPublishedHere, FConsumedSeen: Int64;
    FDrained: Integer;
    // Entries published (Ready, by the emulation thread) and consumed (Done,
    // by the worker), each in a cache line of its own.
    FLines: record
      Pad0: array[0..7] of Int64;
      Ready: Int64;
      Pad1: array[0..7] of Int64;
      Done: Int64;
      // Entries whose drawing is all in GS memory (no band or GPU work of
      // theirs left).
      Synced: Int64;
      Pad2: array[0..7] of Int64;
    end;
    FSleeping, FMainWaiting, FFailed: Integer;
    // The entry count the emulation thread waits for (FMainWaiting).
    FWaitTarget: Int64;
    FWake, FProgress: TEvent;
    FFailure: string;
    // Queued reads by slot: what each runs, the entries drawn before it that
    // write its pages (it syncs Inner unless they are in memory), and the
    // entry each was queued as (the slot is not taken again before then).
    FReads: array[0..ReadSlots - 1] of TPS2GSRead;
    FReadPages: array[0..ReadSlots - 1] of TPS2GSPages;
    FReadNeed, FReadAt: array[0..ReadSlots - 1] of Int64;
    FReadCount: Int64;
    function Slot: PEntry;
    procedure Publish;
    procedure WaitConsumed(Value: Int64);
    procedure Fail(const Message: string);
    procedure CheckFailed;
  protected
    procedure ExecuteWorker;
    procedure Execute; override;
  public
    constructor Create(Inner: TPS2GSRaster);
    destructor Destroy; override;
    procedure PutRegister(Index: Integer; Value: UInt64);
    procedure PutVertex(const Vertex: TPS2GSVertex; DrawingKick: Boolean);
    procedure CompleteVertex(EmptyNative: Boolean; Bounds: UInt64 = 0); inline;
    procedure PutImage(const Data: TPS2Reg128);
    procedure PutImages(Data: PByte; Count: Integer);
    // Read after what is queued (Need: see FReadNeed), handed over at once.
    procedure PutRead(const Read: TPS2GSRead; Need: Int64; const Pages: TPS2GSPages);
    // Waits until Inner has taken everything queued (Synced: and drawn it,
    // its Sync).
    procedure Drain(Synced: Boolean; ForDisplay: Boolean = False);
    // Whether the first Count entries are drawn (Lines.Synced).
    function DrawnThrough(Count: Int64): Boolean;
    function DisplayThrough(Count: Int64): Boolean;
    property Inner: TPS2GSRaster read FInner;
    // Entries queued so far.
    property Written: Int64 read FWrite;
  end;

threadvar
  // A scheduling hint only. The worker still consumes exactly the
  // prefix acquired at the start of its current run.
  GSQueuedEntries: Int64;

var
  // Software sprites sampling one texture level take their texels' addresses
  // from per-column and per-row parts (tests compare both ways).
  SpriteTexels: Boolean = True;
  // Such sprites of 32-bit frames and textures and 32/24-bit depth are
  // shaded a row at a time (ShadeSpriteRow; tests compare both ways).
  SpriteRows: Boolean = True;
  // Local-to-local transfers take their pixels' addresses from row and
  // column parts (TPS2GSAddressing; tests compare both ways).
  CopyRows: Boolean = True;

// A pixel's LOD from its Q (as the host rounds): log2(1/Q) * 2^L + K (GS
// User's Manual, texture mapping), or K alone with LCM.
function PixelLod(const D: TPS2GSDraw; Q: Single): Single;
// Adds the pages holding pixels X0..X1, Y0..Y1 (not negative) of buffer BP
// (blocks), BW (64 pixels) in format PSM, as TPS2GSAddressing places them.

procedure AddRectPages(var Pages: TPS2GSPages; BP, BW, PSM: Cardinal; X0, Y0, X1, Y1: Integer);

const
  GpuStageEnabled = True;
  GpuXferApart = True;
  GsVertexQueue = True;
  GsWorkerLoop = True;
  GpuXferBandSync = True;

const
  GsEmptyHints = True;

const
  FastHLEFront = True;

implementation

{$IF Defined(PS2_VULKAN)}
uses
  PS2.GS.Gpu, PS2.GS.VulkanHLE
  {$IFDEF PS2_VULKAN}, RM.Vulkan.Scanout{$ENDIF}
  {$IFDEF GS_RACECHECK}, PS2.GS.RaceCheck{$ENDIF};
{$ELSEIF Defined(GS_RACECHECK)}

uses
  PS2.GS.RaceCheck;
{$ENDIF}

function TriangleCoverage(X0, Y0, X1, Y1, X2, Y2: Int64; SX0, SY0, SX1, SY1: Integer): Int64; forward;

{$IF SizeOf(TPS2GSVertex) <> 52}
  {$MESSAGE FATAL 'CopyVertex copies 13 words'}
{$IFEND}

// Non-overlapping stores let the next copy forward each load from one store.
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
procedure CopyVertex(const Source: TPS2GSVertex; var Dest: TPS2GSVertex);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rcx + 16]
        movdqu  xmm2, [rcx + 32]
        mov     eax, [rcx + 48]
        movdqu  [rdx], xmm0
        movdqu  [rdx + 16], xmm1
        movdqu  [rdx + 32], xmm2
        mov     [rdx + 48], eax
end;
{$ELSE}
procedure CopyVertex(const Source: TPS2GSVertex; var Dest: TPS2GSVertex); inline;
begin
  var S := PCardinal(@Source);
  var D := PCardinal(@Dest);
  D[0] := S[0];
  D[1] := S[1];
  D[2] := S[2];
  D[3] := S[3];
  D[4] := S[4];
  D[5] := S[5];
  D[6] := S[6];
  D[7] := S[7];
  D[8] := S[8];
  D[9] := S[9];
  D[10] := S[10];
  D[11] := S[11];
  D[12] := S[12];
end;
{$ENDIF}

function SpriteCoverage(X0, Y0, X1, Y1: Integer; SX0, SY0, SX1, SY1: Integer): Int64; forward;

const
  // Transferred pixels queued for the band threads: the ring, and the most
  // one run (one queued command) takes.
  XferRingSize = 1 shl 20;
  XferRingMask = XferRingSize - 1;
  XferRunMax = 1 shl 16;

{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
// The RTL setter stores DefaultMXCSR globally before loading it. Concurrent
// callers can therefore load each other's rounding mode. GS workers must
// change only their own hardware state, never that shared default.
procedure SetDrawerRounding(Mode: TRoundingMode);
asm
        .       NOFRAME
        stmxcsr [rsp + 8]
        mov     eax, [rsp + 8]
        AND     eax, $FFFF9FC0                 // clear rounding and status flags
        OR      eax, $1F80                      // mask arithmetic exceptions
        AND     ecx, 3
        SHL     ecx, 13
        OR      eax, ecx
        mov     [rsp + 8], eax
        ldmxcsr [rsp + 8]
end;
{$ELSE}

procedure SetDrawerRounding(Mode: TRoundingMode);
begin
  SetExceptionMask(exAllArithmeticExceptions);
  SetRoundMode(Mode);
end;
{$ENDIF}

{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}

const
  GSAsyncSupported = True;

// This thread's SSE control word: MXCSR without its status flags.
function HostControlWord: Cardinal;
asm
        .       NOFRAME
        stmxcsr [rsp + 8]
        mov     eax, [rsp + 8]
        AND     eax, $FFC0
end;

// Loads Value into this thread's MXCSR only (not the RTL's DefaultMXCSR).
procedure LoadHostControlWord(Value: Cardinal);
asm
        .       NOFRAME
        mov     [rsp + 8], ecx
        ldmxcsr [rsp + 8]
end;
{$ELSE}

const
  GSAsyncSupported = False;

function HostControlWord: Cardinal;
begin
  Result := 0;
end;

procedure LoadHostControlWord(Value: Cardinal);
begin
end;
{$ENDIF}

// Arithmetic shift right (rounds toward minus infinity); Delphi's shr is a
// logical shift, wrong for negative values.

function Sar(V: Int64; N: Integer): Int64; inline;
begin
  if V >= 0 then
    Result := V shr N
  else
    Result := not ((not V) shr N);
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

// Round (to nearest, ties to even) without the RTL call: after adding
// 1.5 * 2^52 the double's low 32 bits are the rounded value; exact for
// |D| < 2^31.
function FastRound(D: Double): Integer; inline;
begin
  var T: Double := D + 6755399441055744.0;
  Result := PInteger(@T)^;
end;


// Trunc for 0 <= D < 2^32 (depth): the low 52 bits after adding 1.5 * 2^52
// are 2^51 plus the rounded value.
function TruncDepth(D: Double): Cardinal; inline;
begin
  var T: Double := D + 6755399441055744.0;
  var R := (PInt64(@T)^ and $FFFFFFFFFFFFF) - $8000000000000;
  if R > D then
    Dec(R);
  Result := Cardinal(R);
end;

// A texel coordinate in 1/16 texels, clamped (degenerate S/T/Q give huge or NaN values).
function TexCoord(D: Double): Integer;
begin
  if not (D > -$1000000) then
    Exit(-$1000000);
  if D > $1000000 then
    Exit($1000000);
  Result := Trunc(D);
end;

// TexCoord without the run-time library's Trunc: the rounded value (one of the
// integers around D, whatever the rounding) moved toward zero. Pass a variable
// (an inlined expression argument is worked out at each use).
function TexCoordOf(D: Double): Integer; inline;
begin
  if not (D > -$1000000) then
    Exit(-$1000000);
  if D > $1000000 then
    Exit($1000000);
  Result := FastRound(D);
  if D >= 0 then
  begin
    if Result > D then
      Dec(Result);
  end
  else if Result < D then
    Inc(Result);
end;

constructor TPS2GSRaster.Create;
begin
  inherited Create;
  FHLEResolution := 1;
  FMemory := TPS2GSMemory.Create;
  FOwnsMemory := True;
  FDrawer := TPS2GSDrawer.Create(Self, 0, 1, False);
  FCounter := TPS2GSDrawer.Create(Self, 0, 1, True);
  FClutSlot := -1;
  WatchX := -1;
  Reset;
end;

constructor TPS2GSRaster.CreateInner(Front: TPS2GSRaster);
begin
  inherited Create;
  FUncounted := True;
  FMemory := Front.FMemory;
  FDrawer := TPS2GSDrawer.Create(Self, 0, 1, False);
  FCounter := TPS2GSDrawer.Create(Self, 0, 1, True);
  FClutSlot := -1;
  WatchX := -1;
  CopyStateFrom(Front);
end;

procedure TPS2GSRaster.CopyStateFrom(Source: TPS2GSRaster);
begin
  FHLEResolution := Source.FHLEResolution;
  FDisplayLUID := Source.FDisplayLUID;
  FHLETextureScale := Source.FHLETextureScale;
  FHLETextureFilter := Source.FHLETextureFilter;
  Regs := Source.Regs;
  SigLblId := Source.SigLblId;
  FSignal := Source.FSignal;
  FFinish := Source.FFinish;
  FQueue := Source.FQueue;
  FQueueCount := Source.FQueueCount;
  // The front stores the queue in logical order, including on restore.
  FStripIndex := 0;
  FCurrent := Source.FCurrent;
  FQ := Source.FQ;
  FScopedFresh := False;
  FClut := Source.FClut;
  FCBP0 := Source.FCBP0;
  FCBP1 := Source.FCBP1;
  FXferActive := Source.FXferActive;
  FXferX := Source.FXferX;
  FXferY := Source.FXferY;
  FXferBits := Source.FXferBits;
  FXferBitCount := Source.FXferBitCount;
  FReadBuffer := Copy(Source.FReadBuffer);
  FReadPos := Source.FReadPos;
  FClutChanged := True;
  FXferGPURevision := -1;
  FDrawDirty := True;
end;

function TPS2GSRaster.Drawing(Synced: Boolean): TPS2GSRaster;
begin
  Result := Self;
  if FWorker <> nil then
  begin
    FWorker.Drain(Synced);
    Result := FWorker.Inner;
  end;
end;

function TPS2GSRaster.GetAsync: Boolean;
begin
  Result := FWorker <> nil;
end;

procedure TPS2GSRaster.SetAsync(Value: Boolean);
begin
  if not GSAsyncSupported or (PrimLog <> nil) or (TransferLog <> nil) or (WatchX >= 0) then
    Value := False;
  if Value = (FWorker <> nil) then
    Exit;
  var Threads := FThreads;
  var Vulkan := FVulkan;
  var HLE := FHLE;
  if Value then
  begin
    // The worker's raster takes over the drawing (the state, the band
    // threads and the GPU as set here, which this raster lets go).
    Sync;
    SetVulkan(False);
    SetHLE(False);
    SetThreads(0);
    var Inner := TPS2GSRaster.CreateInner(Self);
    Inner.HLE := HLE;
    Inner.Threads := Threads;
    Inner.Vulkan := Vulkan;
    FWorker := TPS2GSWorker.Create(Inner);
    FShadow := True;
    FThreads := Threads;
    FVulkan := Vulkan;
    FHLE := Inner.FHLE;
    FVulkanError := Inner.FVulkanError;
  end
  else
  begin
    // Back here: the CLUT the worker's raster loaded (the rest is the same
    // on both, or this raster's).
    var Inner := Drawing(True);
    FScopedFresh := False;
    FClut := Inner.FClut;
    FCBP0 := Inner.FCBP0;
    FCBP1 := Inner.FCBP1;
    FClutChanged := True;
    FreeAndNil(FWorker);
    FShadow := False;
    FThreads := 0;
    FVulkan := False;
    FHLE := False;
    SetHLE(HLE);
    SetThreads(Threads);
    SetVulkan(Vulkan);
  end;
end;

function TPS2GSAccelerator.Triangle(const D: TPS2GSDraw; const V0, V1, V2: TPS2GSVertex; X0, Y0, X1, Y1: Integer): Boolean;
begin
  Result := False;
end;

function TPS2GSAccelerator.PointOrLine(const D: TPS2GSDraw; Kind: TPS2GSPrimitive; const V0, V1: TPS2GSVertex): Boolean;
begin
  Result := False;
end;

procedure TPS2GSAccelerator.ReadPages(First, Last: Integer);
begin
  Sync;
end;

procedure TPS2GSAccelerator.WritePages(First, Last: Integer);
begin
  Sync;
end;

function TPS2GSAccelerator.StageWrites(const Pages: TPS2GSPages): TPS2GSMemory;
begin
  Result := nil;
end;

function TPS2GSAccelerator.WouldStage(const Pages: TPS2GSPages): Boolean;
begin
  Result := False;
end;

procedure TPS2GSAccelerator.SetHostRounding(Value: TRoundingMode);
begin
  FRoundingKnown := True;
  FRounding := Value;
end;

function TPS2GSAccelerator.HostRounding: TRoundingMode;
begin
  if FRoundingKnown then
    Result := FRounding
  else
    Result := GetRoundMode;
end;

procedure TPS2GSAccelerator.CommitStaged;
begin
end;

function TPS2GSAccelerator.StagedRead(First, Last: Integer; out Memory: TPS2GSMemory): Boolean;
begin
  Memory := nil;
  Result := False;
end;

function TPS2GSAccelerator.Newer: Boolean;
begin
  Result := FPending;
end;

procedure TPS2GSAccelerator.AccessPages(const Reads, Writes: TPS2GSPages);
begin
  if FPending then
    Sync;
end;

destructor TPS2GSRaster.Destroy;
begin
  FWorker.Free;
  FBands.Free;
  FAccelerator.Free;
  FCounter.Free;
  FDrawer.Free;
  if FOwnsMemory then
    FMemory.Free;
  inherited;
end;

function TPS2GSRaster.GetVulkanDraws: Int64;
begin
  Result := 0;
{$IFDEF PS2_VULKAN}
  var R := Drawing;
  if R.FAccelerator <> nil then
    Result := TPS2GSGpu(R.FAccelerator).Draws;
{$ENDIF}
end;

function TPS2GSRaster.GetVulkanSubmissions: Int64;
begin
  Result := 0;
{$IFDEF PS2_VULKAN}
  var R := Drawing;
  if R.FAccelerator <> nil then
    Result := TPS2GSGpu(R.FAccelerator).Submissions;
{$ENDIF}
end;

function TPS2GSRaster.GetVulkanTexturedDraws: Int64;
begin
  Result := 0;
{$IFDEF PS2_VULKAN}
  var R := Drawing;
  if R.FAccelerator <> nil then
    Result := TPS2GSGpu(R.FAccelerator).TexturedDraws;
{$ENDIF}
end;

function TPS2GSRaster.GetVulkanTriangles: Int64;
begin
  Result := 0;
{$IFDEF PS2_VULKAN}
  var R := Drawing;
  if R.FAccelerator <> nil then
    Result := TPS2GSGpu(R.FAccelerator).Triangles;
{$ENDIF}
end;

function TPS2GSRaster.GetVulkanRasterizedTriangles: Int64;
begin
  Result := 0;
{$IFDEF PS2_VULKAN}
  var R := Drawing;
  if R.FAccelerator <> nil then
    Result := TPS2GSGpu(R.FAccelerator).RasterizedTriangles;
{$ENDIF}
end;

function TPS2GSRaster.GetVulkanNativeTriangles: Boolean;
begin
{$IFDEF PS2_VULKAN}
  var R := Drawing;
  Result := (R.FAccelerator <> nil) and TPS2GSGpu(R.FAccelerator).NativeTriangles;
{$ELSE}
  Result := False;
{$ENDIF}
end;

function TPS2GSRaster.GetVulkanTriangleDispatches: Int64;
begin
  Result := 0;
{$IFDEF PS2_VULKAN}
  var R := Drawing;
  if R.FAccelerator <> nil then
    Result := TPS2GSGpu(R.FAccelerator).TriangleDispatches;
{$ENDIF}
end;

procedure TPS2GSRaster.SetHLE(Value: Boolean);
begin
{$IFDEF PS2_VULKAN}
  if Value = FHLE then
    Exit;
  if FWorker <> nil then
  begin
    // (The worker's raster draws: no band threads or Vulkan LLE there.)
    var Inner := Drawing;
    Inner.HLE := Value;
    FHLE := Inner.FHLE;
    FVulkanError := Inner.FVulkanError;
    if FHLE then
    begin
      FVulkan := False;
      FThreads := 0;
    end;
    Exit;
  end;
  // It draws on this raster's thread, with nothing else drawing.
  if Value then
  begin
    SetVulkan(False);
    SetThreads(0);
  end;
  Sync;
  FreeAndNil(FAccelerator);
  FHLE := Value;
  FVulkanError := '';
  FXferGPURevision := -1;
  if Value then
  try
    FAccelerator := TPS2GSHLE.Create(FMemory, @FClut[0], FHLEResolution, FHLETextureScale, FHLETextureFilter, FDisplayLUID);
    if FUncounted then
      TPS2GSHLE(FAccelerator).Renderer.BindWorkerState(@FD, @FScopedFresh, @FPending, @FXferRunCount);
    if FRoundingKnown then
      FAccelerator.SetHostRounding(FRounding);
  except
    on E: Exception do
    begin
      FVulkanError := E.Message;
      FHLE := False;
    end;
  end;
{$ELSE}
  if Value then
    FVulkanError := 'Vulkan rendering is unavailable on this platform';
{$ENDIF}
end;

function TPS2GSRaster.GetHLEReport: string;
begin
  Result := '';
{$IFDEF PS2_VULKAN}
  var R := Drawing;
  if R.FHLE and (R.FAccelerator <> nil) then
    Result := TPS2GSHLE(R.FAccelerator).Renderer.Describe;
{$ENDIF}
end;

procedure TPS2GSRaster.ConfigureHLE(Resolution, TextureScale: Integer; TextureFilter: TTexScaleFilter);
begin
  Resolution := EnsureRange(Resolution, 1, 8);
  TextureScale := EnsureRange(TextureScale, 0, TexScaleMax);
  if TextureScale = 1 then
    TextureScale := 0;
  if (FHLEResolution = Resolution) and (FHLETextureScale = TextureScale) and
    (FHLETextureFilter = TextureFilter) then
    Exit;
  if FWorker <> nil then
  begin
    var Inner := Drawing(True);
    Inner.ConfigureHLE(Resolution, TextureScale, TextureFilter);
    FHLEResolution := Resolution;
    FHLETextureScale := TextureScale;
    FHLETextureFilter := TextureFilter;
    FHLE := Inner.FHLE;
    FVulkanError := Inner.FVulkanError;
    Exit;
  end;
  var Active := FHLE;
  SetHLE(False);
  FHLEResolution := Resolution;
  FHLETextureScale := TextureScale;
  FHLETextureFilter := TextureFilter;
  if Active then
    SetHLE(True);
end;

function TPS2GSRaster.FrameScale: Integer;
begin
  Result := 1;
  if FHLE then
    Result := FHLEResolution;
end;

{$IFDEF PS2_VULKAN}
function TPS2GSRaster.CreateDisplayScanout(const Source: string; PushSize: Integer): IEmulationScanout;
begin
  var Shared: TVulkanScanout := nil;
  if FHLE then
  begin
    var R := Drawing;
    if R.FHLE and (R.FAccelerator <> nil) then
      Shared := TPS2GSHLE(R.FAccelerator).Renderer.Scanout;
  end;
  Result := CreatePackedScanout(FDisplayLUID, Source, PushSize, Shared);
end;
{$ENDIF}

function TPS2GSRaster.ReadHLECircuit(Circuit: Integer; BP, BW, PSM: Cardinal; X, Y, W, H: Integer; out Pixels: TArray<Cardinal>; Direct: PEmulationVideoSurface): Boolean;
begin
  Result := False;
  Pixels := nil;
{$IFDEF PS2_VULKAN}
  var FrontVerified := (FWorker <> nil) and (FWorker.Written = FScanWrite);
  var R := Drawing;
  GSDisplayPageTimes := nil;
  // Drawing may append one read-only fence. Check the producer position at
  // the start of this call, before that fence is appended.
  if FrontVerified then
  begin
    GSReaderQueueId := FWorker.QueueId;
    GSDisplayPageTimes := @FScanNeed;
    if TrackDisplayRGB then
    begin
      ChannelDamage := @FRGBScan;
      ChannelFrom := FRGBPrevious;
      ChannelTo := FScanWrite;
    end;
  end;
  try
    if R.FHLE and (R.FAccelerator <> nil) then
      Result :=
        TPS2GSHLE(R.FAccelerator)
        .Renderer
        .ReadCircuit(
          Circuit,
          BP,
          BW,
          PSM,
          X,
          Y,
          W,
          H,
          Pixels,
          (FWorker <> nil) and (FWorker.DisplayFence = FWorker.Written), Direct);
  finally
    ChannelDamage := nil;
    GSDisplayPageTimes := nil;
    GSReaderQueueId := 0;
  end;
{$ENDIF}
end;

procedure TPS2GSRaster.SetVulkan(Value: Boolean);
begin
{$IFDEF PS2_VULKAN}
  if Value = FVulkan then
    Exit;
  if Value and FHLE then
    SetHLE(False);
  if FWorker <> nil then
  begin
    var Inner := Drawing;
    Inner.Vulkan := Value;
    FVulkan := Value;
    FVulkanError := Inner.FVulkanError;
    Exit;
  end;
  Sync;
  FreeAndNil(FAccelerator);
  FVulkan := Value;
  FVulkanError := '';
  FXferGPURevision := -1;
  if Value then
  begin
    try
      FAccelerator := TPS2GSGpu.Create(FMemory.Data, @FClut[0]);
      if FRoundingKnown then
        FAccelerator.SetHostRounding(FRounding);
      FAccelerator.BeforeDraw :=
        function(const Reads, Writes: TPS2GSPages; Palette: Boolean; Area: Int64): Boolean
        begin
          Result := BeforeAccelerated(Reads, Writes, Palette, Area);
        end;
      FAccelerator.OverlapAllowed :=
        function: Boolean
        begin
          Result := CommandOverlapAllowed;
        end;
    except
      on E: Exception do
        FVulkanError := E.Message;
    end;
  end;
{$ELSE}
  if Value then
    FVulkanError := 'Vulkan rendering is unavailable on this platform';
{$ENDIF}
end;

procedure TPS2GSRaster.SetThreads(Value: Integer);
begin
  // (The HLE renderer draws everything on this thread.)
  if (Value <= 1) or FHLE then
    Value := 0;
  if Value = FThreads then
    Exit;
  if FWorker <> nil then
  begin
    Drawing.Threads := Value;
    FThreads := Value;
    Exit;
  end;
  Sync;
  FreeAndNil(FBands);
  FThreads := Value;
  FClutRing := nil;
  FClutUse := nil;
  FClutLoaded := nil;
  FClutSlot := -1;
  FXferRing := nil;
  FQueueXfer := False;
  FXferRunHead := 0;
  FXferRunTail := 0;
  if Value > 1 then
  begin
    FBands := TPS2GSBands.Create(Self, Value);
    // Room for the CLUTs of a long queue (a load waits for the slot's last
    // user to be drawn).
    SetLength(FClutRing, 256);
    SetLength(FClutUse, 256);
    SetLength(FClutLoaded, 256);
    SetLength(FXferRing, XferRingSize);
  end;
end;

procedure TPS2GSRaster.SetHostRounding(Value: TRoundingMode);
begin
  FRoundingKnown := True;
  FRounding := Value;
  if FAccelerator <> nil then
    FAccelerator.SetHostRounding(Value);
end;

procedure TPS2GSRaster.Sync;
begin
  if FWorker <> nil then
  begin
    // (And the worker's diagnostics counts, here.)
    QueuedOps := Drawing(True).QueuedOps;
    Exit;
  end;
  if (FAccelerator <> nil) and FAccelerator.Pending then
    FAccelerator.Sync;
  SyncSoftware;
end;

procedure TPS2GSRaster.SyncSoftware;
begin
  FlushTransfer;
  if not FPending then
    Exit;
  FPending := False;
  ClearOverlap;
  FillChar(FPendingWrites, SizeOf(FPendingWrites), 0);
  FillChar(FPendingReads, SizeOf(FPendingReads), 0);
  FBands.Sync;
  {$IFDEF GS_RACECHECK}
  RaceBarrier(FBands.Position);
  {$ENDIF}
  // CLUTs loaded on the band threads.
  if (FClutSlot >= 0) and not FClutChanged then
  begin
    FScopedFresh := False;
    FClut := FClutRing[FClutSlot];
  end;
  FXferRunHead := 0;
  FXferRunTail := 0;
end;

procedure TPS2GSRaster.ClearOverlap;
begin
  FillChar(FWritten, SizeOf(FWritten), 0);
  FillChar(FRead, SizeOf(FRead), 0);
end;

// Commands go to the band threads (diagnostics draw everything here, in order).
function TPS2GSRaster.Queueing: Boolean;
begin
  Result := (FBands <> nil) and (PrimLog = nil) and (WatchX < 0);
end;

// Queues the transferred pixels not queued yet (one SoloWrite).
procedure TPS2GSRaster.FlushTransfer;
begin
  if FXferRunCount = 0 then
    Exit;
  {$IFDEF GS_RACECHECK}
  RaceBarrier(FBands.Position);
  RaceBarrier(FBands.Position + 1);
  RaceDescribe(FBands.Position, 'xfer');
  {$ENDIF}
  var C := FBands.Next;
  C.Op := coSoloWrite;
  C.Rounding := GetRoundMode;
  C.Clut := -1;
  C.XferStart := FXferRunStart;
  C.XferCount := FXferRunCount;
  C.XferX := FXferRunX;
  C.XferY := FXferRunY;
  C.XferRegs[0] := Regs[GSRegBITBLTBUF];
  C.XferRegs[1] := Regs[GSRegTRXPOS];
  C.XferRegs[2] := Regs[GSRegTRXREG];
  MarkPendingArea(C.XferRegs);
  FBands.Publish;
  FXferRuns[FXferRunTail and High(FXferRuns)].StartPos := FXferRunStart;
  FXferRuns[FXferRunTail and High(FXferRuns)].Position := FBands.Position;
  Inc(FXferRunTail);
  ClearOverlap;
  FPending := True;
  FXferRunCount := 0;
end;

// A whole command on the first band thread (SoloDraw, SoloWrite, SoloCopy).
procedure TPS2GSRaster.RunSolo(const C: TPS2GSCommand; Drawer: TPS2GSDrawer);
begin
  case C.Op of
    coSoloDraw:
      Drawer.Draw(C);
    coSoloWrite:
      begin
        var Buf := C.XferRegs[0];
        var Pos := C.XferRegs[1];
        var Reg := C.XferRegs[2];
        var DBP := Cardinal((Buf shr 32) and $3FFF);
        var DBW := Cardinal((Buf shr 48) and $3F);
        var DPSM := Integer((Buf shr 56) and $3F);
        var DSAX := Integer((Pos shr 32) and $7FF);
        var DSAY := Integer((Pos shr 48) and $7FF);
        var RRW := Integer(Reg and $FFF);
        var X := C.XferX;
        var Y := C.XferY;
        var Head := C.XferStart;
        var Remaining := C.XferCount;
        while Remaining > 0 do
        begin
          var Count := Min(Remaining, Max(1, RRW - X));
          Count := Min(Count, XferRingSize - Integer(Head and XferRingMask));
          FMemory.WriteRow(DPSM, DBP, DBW, Cardinal((DSAX + X) and $7FF), Cardinal((DSAY + Y) and $7FF),
            @FXferRing[Head and XferRingMask], Count);
          Inc(Head, Count);
          Dec(Remaining, Count);
          Inc(X, Count);
          if X >= RRW then
          begin
            X := 0;
            Inc(Y);
          end;
        end;
      end;
    coSoloCopy:
      CopyLocal(C.XferRegs[0], C.XferRegs[1], C.XferRegs[2]);
    coSoloClut, coClut:
      begin
        // The CLUT before the load (XferX's slot), then what it loads.
        FClutRing[C.Clut] := FClutRing[C.XferX];
        ReadClut(C.XferRegs[0], C.XferRegs[1], FClutRing[C.Clut]);
      end;
  end;
end;

function TPS2GSRaster.GetMemory: TPS2GSMemory;
begin
  FRGBFrom := -1;
  FRGBPrevious := -1;
  Sync;
  Result := FMemory;
end;

// The pages (8 KiB, 2048 words; numbered from 0, 512 in all) of buffer BP
// (blocks), BW (64 pixels) in format PSM, rows Y0..Y1, columns 0..X1.
procedure PageSpan(BP, BW, PSM: Cardinal; X1, Y0, Y1: Integer; out First, Last: Integer);
begin
  var PW := 64;
  var PH := 32;
  case PSM of
    PSMCT16, PSMCT16S, PSMZ16, PSMZ16S:
      PH := 64;
    PSMT8:
      begin
        PW := 128;
        PH := 64;
      end;
    PSMT4:
      begin
        PW := 128;
        PH := 128;
      end;
  end;
  var Cols := Integer(BW);
  if PW = 128 then
    Cols := (Cols + 1) shr 1;
  Cols := Max(Cols, X1 div PW + 1);
  First := Integer(BP shr 5) + (Y0 div PH) * Cols;
  Last := Integer((BP + 31) shr 5) + (Y1 div PH) * Cols + Cols - 1;
end;

function PagesMeet(const Bits: array of Cardinal; First, Last: Integer): Boolean;
begin
  if Last - First >= 511 then
    Exit(True);
  for var P := First to Last do
    if (Bits[(P and 511) shr 5] and (Cardinal(1) shl (P and 31))) <> 0 then
      Exit(True);
  Result := False;
end;

procedure MarkPages(var Bits: array of Cardinal; First, Last: Integer);
begin
  if Last - First >= 511 then
    Last := First + 511;
  for var P := First to Last do
    Bits[(P and 511) shr 5] := Bits[(P and 511) shr 5] or (Cardinal(1) shl (P and 31));
end;

// The pixels a primitive may draw (inclusive), inside the scissor: as
// TPS2GSDrawer draws sprites and triangles, around the vertices for points
// and lines. False when it draws none.
function PrimRect(Kind: TPS2GSPrimitive; const V0, V1, V2: TPS2GSVertex; SX0, SY0, SX1, SY1: Integer; out X0, Y0, X1, Y1: Integer): Boolean;
begin
  var MinX := V0.X;
  var MaxX := MinX;
  var MinY := V0.Y;
  var MaxY := MinY;
  if Kind <> gpPoint then
  begin
    MinX := Min(MinX, V1.X);
    MaxX := Max(MaxX, V1.X);
    MinY := Min(MinY, V1.Y);
    MaxY := Max(MaxY, V1.Y);
  end;
  if Kind = gpTriangle then
  begin
    MinX := Min(MinX, V2.X);
    MaxX := Max(MaxX, V2.X);
    MinY := Min(MinY, V2.Y);
    MaxY := Max(MaxY, V2.Y);
  end;
  case Kind of
    gpSprite:
      begin
        X0 := Integer(Sar(MinX + 15, 4));
        X1 := Integer(Sar(MaxX + 15, 4)) - 1;
        Y0 := Integer(Sar(MinY + 15, 4));
        Y1 := Integer(Sar(MaxY + 15, 4)) - 1;
      end;
    gpTriangle:
      begin
        X0 := Integer(Sar(MinX + 15, 4));
        X1 := Integer(Sar(MaxX, 4));
        Y0 := Integer(Sar(MinY + 15, 4));
        Y1 := Integer(Sar(MaxY, 4));
      end;
  else
    X0 := Integer(Sar(MinX, 4)) - 1;
    X1 := Integer(Sar(MaxX, 4)) + 2;
    Y0 := Integer(Sar(MinY, 4)) - 1;
    Y1 := Integer(Sar(MaxY, 4)) + 2;
  end;
  X0 := Max(X0, SX0);
  X1 := Min(X1, SX1);
  Y0 := Max(Y0, SY0);
  Y1 := Min(Y1, SY1);
  Result := (X0 <= X1) and (Y0 <= Y1);
end;

function PixelRect(const C: TPS2GSCommand; out X0, Y0, X1, Y1: Integer): Boolean;
begin
  Result := PrimRect(C.Kind, C.V[0], C.V[1], C.V[2], C.D.SX0, C.D.SY0, C.D.SX1, C.D.SY1, X0, Y0, X1, Y1);
end;

procedure AddPages(var Pages: TPS2GSPages; First, Last: Integer);
begin
  if Last - First >= 511 then
  begin
    FillChar(Pages, SizeOf(Pages), $FF);
    Exit;
  end;
  while First <= Last do
  begin
    var I := (First and 511) shr 5;
    var Stop := Min(First or 31, Last);
    var Mask := (High(Cardinal) shl (First and 31)) and (High(Cardinal) shr (31 - (Stop and 31)));
    Pages[I] := Pages[I] or Mask;
    First := Stop + 1;
  end;
end;

// The pages holding pixels X0..X1, Y0..Y1 (not negative) of buffer BP
// (blocks), BW (64 pixels) in format PSM, as TPS2GSAddressing places them.
procedure AddRectPages(var Pages: TPS2GSPages; BP, BW, PSM: Cardinal; X0, Y0, X1, Y1: Integer);
begin
  var PX0, PX1, PY0, PY1: Integer;
  var Cols := Integer(BW);
  if PSM in [PSMT8, PSMT4] then
  begin
    PX0 := X0 div 128;
    PX1 := X1 div 128;
    Cols := (Cols + 1) shr 1;
  end
  else
  begin
    PX0 := X0 div 64;
    PX1 := X1 div 64;
  end;
  case PSM of
    PSMCT16, PSMCT16S, PSMZ16, PSMZ16S, PSMT8:
      begin
        PY0 := Y0 div 64;
        PY1 := Y1 div 64;
      end;
    PSMT4:
      begin
        PY0 := Y0 div 128;
        PY1 := Y1 div 128;
      end;
  else
    PY0 := Y0 div 32;
    PY1 := Y1 div 32;
  end;
  if (PX1 - PX0 + 1) * (PY1 - PY0 + 1) >= 512 then
  begin
    FillChar(Pages, SizeOf(Pages), $FF);
    Exit;
  end;
  // A base inside a page puts each page of the buffer across two.
  var Base := Integer(BP shr 5);
  var Extra := Ord((BP and 31) <> 0);
  // Adjacent or overlapping page rows form one inclusive range.
  if (PY0 <= PY1) and (Cols >= 0) and (PX1 + Extra - PX0 + 1 >= Cols) then
  begin
    AddPages(Pages, Base + PY0 * Cols + PX0, Base + PY1 * Cols + PX1 + Extra);
    Exit;
  end;
  for var PY := PY0 to PY1 do
    AddPages(Pages, Base + PY * Cols + PX0, Base + PY * Cols + PX1 + Extra);
end;

function PagesOverlap(const A, B: TPS2GSPages): Boolean;
begin
  var PA := PUInt64(@A);
  var PB := PUInt64(@B);
  for var I := 0 to SizeOf(A) div 8 - 1 do
    if (PA[I] and PB[I]) <> 0 then
      Exit(True);
  Result := False;
end;

// Formats whose pixels share one arrangement and address unit
// (TPS2GSMemory.Locate).
function AddressClass(PSM: Cardinal): Integer;
begin
  case PSM of
    PSMZ32, PSMZ24:
      Result := 1;
    PSMCT16:
      Result := 2;
    PSMCT16S:
      Result := 3;
    PSMZ16:
      Result := 4;
    PSMZ16S:
      Result := 5;
    PSMT8:
      Result := 6;
    PSMT4:
      Result := 7;
  else
    Result := 0;
  end;
end;

// The range of sprite pixels P0..P1's value, interpolated from A at vertex
// coordinate C0 to B at C1 (12.4) as TPS2GSDrawer.DrawSprite steps it.
procedure SpriteSpan(A, B: Double; C0, C1, P0, P1: Integer; out Lo, Hi: Double);
begin
  var First := A;
  var Last := A;
  if C1 <> C0 then
  begin
    var Slope := (B - A) / (C1 - C0);
    First := A + (P0 * 16 - C0) * Slope;
    Last := A + (P1 * 16 - C0) * Slope;
  end;
  if First < Last then
  begin
    Lo := First;
    Hi := Last;
  end
  else
  begin
    Lo := Last;
    Hi := First;
  end;
end;

// One axis of TexelRect: Lo..Hi in 1/16 texels of level 0 to the texels of
// level Level that SampleLevel fetches for them.
procedure TexelAxis(Lo, Hi, Level: Integer; Linear: Boolean; Size, Mode, MinC, MaxC: Integer; out C0, C1: Integer);
begin
  Lo := Integer(Sar(Lo, Level));
  Hi := Integer(Sar(Hi, Level));
  if Linear then
  begin
    C0 := Integer(Sar(Lo - 8, 4));
    C1 := Integer(Sar(Hi - 8, 4)) + 1;
  end
  else
  begin
    C0 := Integer(Sar(Lo, 4));
    C1 := Integer(Sar(Hi, 4));
  end;
  case Mode of
    0:
      if (C1 - C0 >= Size - 1) or ((C0 and (Size - 1)) > (C1 and (Size - 1))) then
      begin
        C0 := 0;
        C1 := Size - 1;
      end
      else
      begin
        C0 := C0 and (Size - 1);
        C1 := C1 and (Size - 1);
      end;
    1:
      begin
        C0 := EnsureRange(C0, 0, Size - 1);
        C1 := EnsureRange(C1, 0, Size - 1);
      end;
    2:
      if MinC <= MaxC then
      begin
        C0 := EnsureRange(C0, MinC, MaxC);
        C1 := EnsureRange(C1, MinC, MaxC);
      end
      else
      begin
        C0 := MaxC;
        C1 := MinC;
      end;
  else
    // (C and MinC) or MaxC
    C0 := MaxC;
    C1 := MinC or MaxC;
  end;
end;

// The texels of mipmap level Level a sprite or triangle may sample
// (inclusive): from the coordinates at its vertices (a triangle's pixels
// interpolate between them, perspective too when the Qs share a sign) or
// its first and last pixels (sprites), with a margin for the rounding.
// False when any texel may be (points, lines, unbounded coordinates).
function TexelRect(const C: TPS2GSCommand; Level: Integer; out U0, V0, U1, V1: Integer): Boolean;
var
  ULo, UHi, VLo, VHi: Double;
begin
  Result := False;
  case C.Kind of
    gpSprite:
      begin
        var X0, Y0, X1, Y1: Integer;
        if not PixelRect(C, X0, Y0, X1, Y1) then
          Exit;
        var A, B, TA, TB: Double;
        if C.D.FST then
        begin
          A := C.V[0].U;
          B := C.V[1].U;
          TA := C.V[0].V;
          TB := C.V[1].V;
        end
        else
        begin
          var Q0 := C.V[0].Q;
          var Q1 := C.V[1].Q;
          if Q0 = 0 then
            Q0 := 1;
          if Q1 = 0 then
            Q1 := 1;
          A := C.V[0].S / Q0 * (1 shl C.D.TW) * 16;
          B := C.V[1].S / Q1 * (1 shl C.D.TW) * 16;
          TA := C.V[0].T / Q0 * (1 shl C.D.TH) * 16;
          TB := C.V[1].T / Q1 * (1 shl C.D.TH) * 16;
        end;
        SpriteSpan(A, B, C.V[0].X, C.V[1].X, X0, X1, ULo, UHi);
        SpriteSpan(TA, TB, C.V[0].Y, C.V[1].Y, Y0, Y1, VLo, VHi);
      end;
    gpTriangle:
      begin
        var SW := Double(1 shl C.D.TW) * 16;
        var TH := Double(1 shl C.D.TH) * 16;
        if not C.D.FST and not (((C.V[0].Q > 0) and (C.V[1].Q > 0) and (C.V[2].Q > 0)) or
          ((C.V[0].Q < 0) and (C.V[1].Q < 0) and (C.V[2].Q < 0))) then
          Exit;
        for var K := 0 to 2 do
        begin
          var U, V: Double;
          if C.D.FST then
          begin
            U := C.V[K].U;
            V := C.V[K].V;
          end
          else
          begin
            U := C.V[K].S / C.V[K].Q * SW;
            V := C.V[K].T / C.V[K].Q * TH;
          end;
          // Also false for NaNs.
          if not ((Abs(U) < 4194304) and (Abs(V) < 4194304)) then
            Exit;
          if K = 0 then
          begin
            ULo := U;
            UHi := U;
            VLo := V;
            VHi := V;
          end
          else
          begin
            if U < ULo then
              ULo := U;
            if U > UHi then
              UHi := U;
            if V < VLo then
              VLo := V;
            if V > VHi then
              VHi := V;
          end;
        end;
      end;
  else
    Exit;
  end;
  // Also false for NaNs.
  if not ((ULo > -4194304) and (UHi < 4194304) and (VLo > -4194304) and (VHi < 4194304)) then
    Exit;
  var W := Max(1, (1 shl C.D.TW) shr Level);
  var H := Max(1, (1 shl C.D.TH) shr Level);
  var MinU := C.D.MINU shr Level;
  var MaxU := C.D.MAXU shr Level;
  var MinV := C.D.MINV shr Level;
  var MaxV := C.D.MAXV shr Level;
  if C.D.WMS = 3 then
  begin
    MinU := C.D.MINU;
    MaxU := C.D.MAXU;
  end;
  if C.D.WMT = 3 then
  begin
    MinV := C.D.MINV;
    MaxV := C.D.MAXV;
  end;
  var Linear := C.D.Linear or (C.D.UseLod and (C.D.MMIN in [1, 4, 5]));
  // FastRound is within one of the value, whatever the rounding.
  TexelAxis(FastRound(ULo) - 3, FastRound(UHi) + 3, Level, Linear, W, C.D.WMS, MinU, MaxU, U0, U1);
  TexelAxis(FastRound(VLo) - 3, FastRound(VHi) + 3, Level, Linear, H, C.D.WMT, MinV, MaxV, V0, V1);
  Result := True;
end;
// The pages a primitive's texture levels may be read from.

procedure TexturePages(const D: TPS2GSDraw; Level: Integer; out First, Last: Integer);
begin
  var W := Max(1, (1 shl D.TW) shr Level);
  var H := Max(1, (1 shl D.TH) shr Level);
  if D.WMS >= 2 then
    W := Max(W, D.MAXU + 1);
  if D.WMS = 3 then
    W := 1024;
  if D.WMT >= 2 then
    H := Max(H, D.MAXV + 1);
  if D.WMT = 3 then
    H := 1024;
  PageSpan(D.LevelTBP[Level], D.LevelTBW[Level], D.TPSM, W - 1, 0, H - 1, First, Last);
end;

// The mipmap levels a primitive may sample: from the LOD of its vertices'
// Q (pixels interpolate between them; one level more each side for edge
// pixels), as TPS2GSDrawer.Texel picks them.
procedure TextureLevels(const C: TPS2GSCommand; out First, Last: Integer);
begin
  First := 0;
  Last := 0;
  if not C.D.UseLod or (C.D.MMIN < 2) or (C.D.MXL = 0) then
    Exit;
  var D: PPS2GSDraw := @C.D;
  var LodMin, LodMax: Double;
  if D.LCM or D.FST then
  begin
    LodMin := D.K;
    LodMax := D.K;
  end
  else
  begin
    var N := 1;
    var Q0 := C.V[0].Q;
    case C.Kind of
      gpLine, gpSprite:
        Q0 := C.V[1].Q;
      gpTriangle:
        N := 3;
    end;
    var QMin := Q0;
    var QMax := Q0;
    for var K := 1 to N - 1 do
    begin
      QMin := Min(QMin, C.V[K].Q);
      QMax := Max(QMax, C.V[K].Q);
    end;
    if not ((QMin > 0) or (QMax < 0)) then
    begin
      // Q crosses zero (or is NaN): any level.
      First := 0;
      Last := D.MXL;
      Exit;
    end;
    var AMin := Max(Min(Abs(QMin), Abs(QMax)), 1E-30);
    var AMax := Max(Max(Abs(QMin), Abs(QMax)), 1E-30);
    LodMin := -Log2(AMax) * (1 shl D.LShift) + D.K;
    LodMax := -Log2(AMin) * (1 shl D.LShift) + D.K;
  end;
  if LodMax < 0 then
    Exit;
  First := Max(0, Trunc(Max(LodMin, 0)) - 1);
  if LodMax >= D.MXL then
    Last := D.MXL
  else
    Last := Min(D.MXL, Trunc(LodMax) + 2);
end;

// Whether pixels X0..X1 (from 0) of rows up to Y1 of a buffer in format
// PSM, width BW, are all at different addresses (no column beyond the
// width, no page twice around the memory).
function Distinct(PSM, BW: Cardinal; X1, Y1: Integer): Boolean;
begin
  var PW := 64;
  var PH := 32;
  var Cols := Integer(BW);
  case PSM of
    PSMCT16, PSMCT16S, PSMZ16, PSMZ16S:
      PH := 64;
    PSMT8:
      begin
        PW := 128;
        PH := 64;
        Cols := (Cols + 1) shr 1;
      end;
    PSMT4:
      begin
        PW := 128;
        PH := 128;
        Cols := (Cols + 1) shr 1;
      end;
  end;
  Result := (X1 < PW * Cols) and ((Y1 div PH + 1) * Cols <= 512);
end;

// Whether the wrap mode leaves texels P0..P1 (of a texture Size wide) alone.
function IdentityRange(P0, P1, Size, Mode, MinC, MaxC: Integer): Boolean;
begin
  case Mode of
    0, 1:
      Result := P1 < Size;
    2:
      Result := (P0 >= MinC) and (P1 <= MaxC);
  else
    Result := False;
  end;
end;

// One axis of SpriteIdentity: every sampled pixel reads its own texel,
// and the wrap mode leaves that coordinate alone.
function IdentityAxis(A, B: Double; C0, C1, P0, P1, Size, Mode, MinC, MaxC: Integer; AllowBounds: Boolean): Boolean;
begin
  if C1 = C0 then
    Exit(False);
  if B - A <> C1 - C0 then
  begin
    if not AllowBounds then
      Exit(False);
    if (C0 < -65535) or (C0 > 65535) or (C1 < -65535) or (C1 > 65535) or (P0 < 0) or (P1 < P0) or (P1 > 2047) then
      Exit(False);
    if (P0 * 16 < Min(C0, C1)) or (P1 * 16 > Max(C0, C1)) then
      Exit(False);
    // Inside the segment, the texture-minus-pixel offset is a convex
    // combination of these endpoints. As in TriangleIdentity, a 1/100-texel
    // margin exceeds the bounded interpolation error; point sampling stays
    // on the pixel itself. Neither coordinates nor rounding are replaced.
    var DA: Double := A - C0;
    var DB: Double := B - C1;
    if not ((DA >= 0.16) and (DA <= 15.84) and (DB >= 0.16) and (DB <= 15.84)) then
      Exit(False);
    Exit(IdentityRange(P0, P1, Size, Mode, MinC, MaxC));
  end;
  // The coordinate (1/16 texels) at pixel P is D + 16 P; the drawer's
  // stepping rounds it by less than 1/1000 unless it is whole.
  var D := A - C0;
  if not ((D >= 0) and (D <= 15.999) and ((D = Int(D)) or (D >= 0.001))) then
    Exit(False);
  Result := IdentityRange(P0, P1, Size, Mode, MinC, MaxC);
end;

// Whether each pixel of a point-sampled sprite (pixels X0..X1, Y0..Y1)
// reads the texel at its own coordinates.
function SpriteIdentity(const C: TPS2GSCommand; X0, Y0, X1, Y1: Integer): Boolean;
begin
  if (C.Kind <> gpSprite) or C.D.Linear or C.D.UseLod then
    Exit(False);
  var A, B, TA, TB: Double;
  if C.D.FST then
  begin
    A := C.V[0].U;
    B := C.V[1].U;
    TA := C.V[0].V;
    TB := C.V[1].V;
  end
  else
  begin
    var Q0 := C.V[0].Q;
    var Q1 := C.V[1].Q;
    if Q0 = 0 then
      Q0 := 1;
    if Q1 = 0 then
      Q1 := 1;
    A := C.V[0].S / Q0 * (1 shl C.D.TW) * 16;
    B := C.V[1].S / Q1 * (1 shl C.D.TW) * 16;
    TA := C.V[0].T / Q0 * (1 shl C.D.TH) * 16;
    TB := C.V[1].T / Q1 * (1 shl C.D.TH) * 16;
  end;
  // The new bound covers fixed UV and unprojected ST. Other Q values keep
  // the original exact-slope proof, avoiding a new quotient-error contract.
  var AllowBounds := C.D.FST or ((PCardinal(@C.V[0].Q)^ = $3F800000) and (PCardinal(@C.V[1].Q)^ = $3F800000));
  Result :=
    IdentityAxis(A, B, C.V[0].X, C.V[1].X, X0, X1, 1 shl C.D.TW, C.D.WMS, C.D.MINU, C.D.MAXU, AllowBounds)
    and IdentityAxis(TA, TB, C.V[0].Y, C.V[1].Y, Y0, Y1, 1 shl C.D.TH, C.D.WMT, C.D.MINV, C.D.MAXV, AllowBounds);
end;

// Whether each pixel of a point-sampled triangle (pixels X0..X1, Y0..Y1)
// reads the texel at its own coordinates. A pixel's texture coordinate (UV,
// or STQ with one Q) less its position is a convex combination of the
// vertices' (its weights): with all of theirs within 1/100 of a texel of
// [0, 1) (in 1/16), every pixel's truncates to its own texel (the drawer's
// arithmetic errs by far less); and the wrap mode leaves those alone.
function TriangleIdentity(const C: TPS2GSCommand; X0, Y0, X1, Y1: Integer): Boolean;
begin
  if (C.Kind <> gpTriangle) or C.D.Linear or C.D.UseLod then
    Exit(False);
  for var K := 0 to 2 do
  begin
    var U, V: Double;
    if C.D.FST then
    begin
      U := C.V[K].U;
      V := C.V[K].V;
    end
    else
    begin
      if (C.V[K].Q <> C.V[0].Q) or (C.V[K].Q = 0) then
        Exit(False);
      U := C.V[K].S / C.V[K].Q * (1 shl C.D.TW) * 16;
      V := C.V[K].T / C.V[K].Q * (1 shl C.D.TH) * 16;
    end;
    var DU := U - C.V[K].X;
    var DV := V - C.V[K].Y;
    // (Also false for NaNs.)
    if not ((DU >= 0.16) and (DU <= 15.84) and (DV >= 0.16) and (DV <= 15.84)) then
      Exit(False);
  end;
  Result :=
    IdentityRange(X0, X1, 1 shl C.D.TW, C.D.WMS, C.D.MINU, C.D.MAXU)
    and IdentityRange(Y0, Y1, 1 shl C.D.TH, C.D.WMT, C.D.MINV, C.D.MAXV);
end;

// PSMCT32/24 map each aligned 8x8 square to one 256-byte block. A small
// target need not read itself merely because its texture shares an 8 KiB
// page. Keep this proof bounded; uncertain cases retain the page hazard.
function DisjointColorBlock(const D: TPS2GSDraw; TBP, TBW: Cardinal; X0, Y0, X1, Y1, U0, V0, U1, V1: Integer): Boolean;
begin
  Result := False;
  if not (D.FPSM in [PSMCT32, PSMCT24])
    or not (D.TPSM in [PSMCT32, PSMCT24])
    or (D.FBP > $3FFF)
    or (TBP > $3FFF)
    or (D.FBW = 0)
    or (D.FBW > 63)
    or (TBW = 0)
    or (TBW > 63) then
    Exit;
  if (X0 < 0)
    or (Y0 < 0)
    or (X1 < X0)
    or (Y1 < Y0)
    or (X1 > 2047)
    or (Y1 > 2047)
    or (U0 < 0)
    or (V0 < 0)
    or (U1 < U0)
    or (V1 < V0)
    or (U1 > 2047)
    or (V1 > 2047) then
    Exit;
  if (X0 shr 3 <> X1 shr 3) or (Y0 shr 3 <> Y1 shr 3) then
    Exit;
  var FirstX := U0 shr 3;
  var LastX := U1 shr 3;
  var FirstY := V0 shr 3;
  var LastY := V1 shr 3;
  if (LastX - FirstX + 1) * (LastY - FirstY + 1) > 16 then
    Exit;
  var Target := TPS2GSMemory.Addr32(D.FBP, D.FBW, Cardinal(X0), Cardinal(Y0)) shr 6;
  for var Y := FirstY to LastY do
    for var X := FirstX to LastX do
      if TPS2GSMemory.Addr32(TBP, TBW, Cardinal(X * 8), Cardinal(Y * 8)) shr 6 = Target then
        Exit;
  Result := True;
end;

// The memory a primitive touches: the pages it draws in (frame, and depth// when tested or written) and reads as texture; Feedback when what it reads
// may be what it draws (another band's rows, or a pixel drawn before).
procedure Footprint(const C: TPS2GSCommand; out F: TPS2GSFootprint);
begin
  FillChar(F, SizeOf(F), 0);
  F.WritesZ := not C.D.ZMSK;
  // The depth test reads the depth buffer.
  F.UsesZ := F.WritesZ or (C.D.ZTST >= 2);
  var X0, Y0, X1, Y1: Integer;
  if not PixelRect(C, X0, Y0, X1, Y1) then
    Exit;
  AddRectPages(F.Frame, C.D.FBP, C.D.FBW, C.D.FPSM, X0, Y0, X1, Y1);
  if F.UsesZ then
    AddRectPages(F.Depth, C.D.ZBP, C.D.FBW, C.D.ZPSM, X0, Y0, X1, Y1);
  // Depth over the frame's own memory: a word may hold one pixel's colour
  // and another row's depth.
  if F.UsesZ and PagesOverlap(F.Depth, F.Frame) then
    F.Feedback := True;
  if not C.D.TME then
    Exit;
  var L0, L1: Integer;
  TextureLevels(C, L0, L1);
  for var L := L0 to L1 do
  begin
    var Pages: TPS2GSPages;
    FillChar(Pages, SizeOf(Pages), 0);
    var TBP := C.D.LevelTBP[L];
    var TBW := C.D.LevelTBW[L];
    var U0, V0, U1, V1: Integer;
    var Bounded := TexelRect(C, L, U0, V0, U1, V1);
    if Bounded then
      AddRectPages(Pages, TBP, TBW, C.D.TPSM, U0, V0, U1, V1)
    else
    begin
      var T0, T1: Integer;
      TexturePages(C.D, L, T0, T1);
      AddPages(Pages, T0, T1);
    end;
    for var I := 0 to High(Pages) do
      F.Texture[I] := F.Texture[I] or Pages[I];
    // Texels of the very buffer it draws, all at different addresses: only
    // those of its own pixels' rectangle are drawn, and a pixel reading its
    // own place reads it before drawing it.
    var Meet :=
      Bounded
      and (U0 <= X1)
      and (U1 >= X0)
      and (V0 <= Y1)
      and (V1 >= Y0)
      and not SpriteIdentity(C, X0, Y0, X1, Y1)
      and not TriangleIdentity(C, X0, Y0, X1, Y1);
    // The high byte of words (8H, 4HL, 4HH) the 24-bit formats keep.
    var HighByte := C.D.TPSM in [PSMT8H, PSMT4HL, PSMT4HH];
    if Bounded
      and (TBP = C.D.FBP)
      and (TBW = C.D.FBW)
      and (AddressClass(C.D.TPSM) = AddressClass(C.D.FPSM))
      and Distinct(C.D.FPSM, TBW, Max(X1, U1), Max(Y1, V1)) then
      F.Feedback := F.Feedback or Meet
    else if PagesOverlap(Pages, F.Frame) and not (HighByte and (C.D.FPSM in [PSMCT24, PSMZ24])) then
    begin
      var Separated := False;
      if Bounded then
        Separated := DisjointColorBlock(C.D, TBP, TBW, X0, Y0, X1, Y1, U0, V0, U1, V1);
      if not Separated then
        F.Feedback := True;
    end;
    if F.WritesZ then
      if Bounded
        and (TBP = C.D.ZBP)
        and (TBW = C.D.FBW)
        and (AddressClass(C.D.TPSM) = AddressClass(C.D.ZPSM))
        and Distinct(C.D.ZPSM, TBW, Max(X1, U1), Max(Y1, V1)) then
        F.Feedback := F.Feedback or Meet
      else if PagesOverlap(Pages, F.Depth) and not (HighByte and (C.D.ZPSM = PSMZ24)) then
        F.Feedback := True;
  end;
end;

// The pages a primitive reads (texture, frame, depth) and writes.
procedure FootprintAccess(const F: TPS2GSFootprint; out Reads, Writes: TPS2GSPages);
begin
  for var I := 0 to High(Reads) do
  begin
    Reads[I] := F.Texture[I] or F.Frame[I] or F.Depth[I];
    Writes[I] := F.Frame[I];
    if F.WritesZ then
      Writes[I] := Writes[I] or F.Depth[I];
  end;
end;

{$IFDEF PS2_VULKAN}
// Whether the accelerator may take the primitive being drawn (FCommand),
// whose texture may be read from its targets' pages: where it reads none
// of the pixels it draws but its own (as the band threads judge it). A
// small one meeting queued host drawing joins that instead: such
// primitives come between self-reading ones the host draws, and the GPU
// and the band threads would wait for each other at each.
function TPS2GSRaster.CommandOverlapAllowed: Boolean;
var
  F: TPS2GSFootprint;
begin
  Footprint(FCommand, F);
  Result := not F.Feedback;
  if Result and FPending then
  begin
    var X0, Y0, X1, Y1: Integer;
    var Reads, Writes: TPS2GSPages;
    FootprintAccess(F, Reads, Writes);
    if (PagesOverlap(Reads, FPendingWrites) or PagesOverlap(Writes, FPendingWrites) or
      PagesOverlap(Writes, FPendingReads)) and PixelRect(FCommand, X0, Y0, X1, Y1) and
      (Int64(X1 - X0 + 1) * (Y1 - Y0 + 1) < 1024) then
      Result := False;
  end;
end;
{$ENDIF}

function BufferKey(BP, BW, PSM: Cardinal): UInt64; inline;
begin
  Result := UInt64(BP) or (UInt64(BW) shl 20) or (UInt64(PSM) shl 32) or (UInt64(1) shl 40);
end;

procedure TPS2GSRaster.SyncPages(const Pages: TPS2GSPages);
begin
  if (FWorker = nil) and (FAccelerator <> nil) and FAccelerator.PageReads then
  begin
    if FAccelerator.Pending then
    begin
      var None: TPS2GSPages;
      FillChar(None, SizeOf(None), 0);

      FAccelerator.AccessPages(Pages, None);
    end;
    SyncSoftware;
  end
  else
    Sync;
end;

function TPS2GSRaster.MemoryFor(const Pages: TPS2GSPages; ForDisplay, DeferDisplay: Boolean): TPS2GSMemory;
begin
  if FWorker = nil then
  begin
    {$IFDEF PS2_VULKAN}
    if FHLE and ForDisplay and DeferDisplay and (FAccelerator <> nil) then
      TPS2GSHLE(FAccelerator).SyncDisplay
    else
    {$ENDIF}
      SyncPages(Pages);
    Exit(FMemory);
  end;
  FWorker.DisplayFence := -1;
  FlushMarks;
  var Need: Int64 := 0;
  FScanWrite := -1;
  if ForDisplay then
    FillChar(FScanNeed, SizeOf(FScanNeed), $7F);
  for var P := 0 to 511 do
    if (Pages[P shr 5] and (Cardinal(1) shl (P and 31))) <> 0 then
    begin
      if ForDisplay then
      begin
        FScanNeed[P] := FPageWritten[P];
        if FXferArea[P shr 5] and (Cardinal(1) shl (P and 31)) <> 0 then
          FScanNeed[P] := Max(FScanNeed[P], FXferAreaEntry);
      end;
      if FPageWritten[P] > Need then
        Need := FPageWritten[P];
      if ((FXferArea[P shr 5] and (Cardinal(1) shl (P and 31))) <> 0) and (FXferAreaEntry > Need) then
        Need := FXferAreaEntry;
    end;
  // (What the worker has still to draw writes other pages: it goes on.)
  if ForDisplay and FHLE and (FHLEResolution > 1) then
  begin
    // Decide from a consumed prefix, not the worker's incidental progress
    // when the emulation thread first requests the scaled scanout.
    FWorker.Drain(False);
    if not FWorker.DisplayThrough(Need) then
      FWorker.Drain(True, True);
  end
  else if not FWorker.DrawnThrough(Need) then
  begin
    if FHLE and not ForDisplay then
      Drawing.SyncPages(Pages)
    else
      FWorker.Drain(True, ForDisplay);
  end;
  if ForDisplay and FHLE and not DeferDisplay then
    Drawing.SyncPages(Pages);
  if ForDisplay then
    FScanWrite := FWorker.Written;
  if ForDisplay and TrackDisplayRGB then
  begin
    FlushRGB;
    FRGBScan := FRGBDirty;
    FRGBPrevious := FRGBFrom;
    for var P := 0 to 511 do
      if (FTransferRGB[P] > FRGBFrom)
        or ((FXferAreaEntry > FRGBFrom) and ((FXferArea[P shr 5] and (Cardinal(1) shl (P and 31))) <> 0)) then
        FRGBScan[P shr 5] := FRGBScan[P shr 5] or (Cardinal(1) shl (P and 31));
    FRGBFrom := FScanWrite;
    FillChar(FRGBDirty, SizeOf(FRGBDirty), 0);
  end;
  Result := FMemory;
end;

// The last queued entry that writes Pages (MemoryFor's).
function TPS2GSRaster.PagesNeed(const Pages: TPS2GSPages): Int64;
begin
  FlushMarks;
  Result := 0;
  for var P := 0 to 511 do
    if (Pages[P shr 5] and (Cardinal(1) shl (P and 31))) <> 0 then
    begin
      if FPageWritten[P] > Result then
        Result := FPageWritten[P];
      if ((FXferArea[P shr 5] and (Cardinal(1) shl (P and 31))) <> 0) and (FXferAreaEntry > Result) then
        Result := FXferAreaEntry;
    end;
end;

function TPS2GSRaster.PagesDrawn(const Pages: TPS2GSPages): Boolean;
begin
  Result := (FWorker = nil) or FWorker.DrawnThrough(PagesNeed(Pages));
end;

procedure TPS2GSRaster.QueueRead(const Pages: TPS2GSPages; const Read: TPS2GSRead);
begin
  if FWorker = nil then
  begin
    Read(MemoryFor(Pages));
    Exit;
  end;
  FWorker.PutRead(Read, PagesNeed(Pages), Pages);
end;

function TPS2GSRaster.HighCutPixels(Circuit: Integer; BP, BW, PSM: Cardinal; X, Y, W, H: Integer; out Pixels: TArray<Cardinal>; Certified: Boolean; Direct: PEmulationVideoSurface): Boolean;
begin
  Pixels := nil;
{$IFDEF PS2_VULKAN}
  Result :=
    FHLE
    and (FAccelerator <> nil)
    and TPS2GSHLE(FAccelerator).Renderer.ReadCircuit(Circuit, BP, BW, PSM, X, Y, W, H, Pixels, Certified, Direct);
{$ELSE}
  Result := False;
{$ENDIF}
end;

procedure TPS2GSRaster.QueueHighCut(const Pages: TPS2GSPages; const Capture: TPS2HighCut);
begin
  if FWorker = nil then
    raise Exception.Create('No ordered GS worker');
  var Need := PagesNeed(Pages);
  var Required: TPS2PageQueueTimes;
  FillChar(Required, SizeOf(Required), $7F);
  for var P := 0 to 511 do
    if (Pages[P shr 5] and (Cardinal(1) shl (P and 31))) <> 0 then
    begin
      Required[P] := FPageWritten[P];
      if (FXferArea[P shr 5] and (Cardinal(1) shl (P and 31))) <> 0 then
        Required[P] := Max(Required[P], FXferAreaEntry);
    end;
  var Worker := FWorker;
  var Owner := FWorker.Inner;
  var Id := FWorker.QueueId;
  // The work item occupies exactly one position in this queue. Freeze the
  // producer's RGB damage at that cut, before the following field can draw.
  FlushRGB;
  var Damage: TRGBDamage;
  Move(FRGBDirty, Damage, SizeOf(Damage));
  var FromCut := FRGBFrom;
  var ToCut := FWorker.Written + 1;
  for var P := 0 to 511 do
    if (FTransferRGB[P] > FromCut)
      or ((FXferAreaEntry > FromCut) and ((FXferArea[P shr 5] and (Cardinal(1) shl (P and 31))) <> 0)) then
      Damage[P shr 5] := Damage[P shr 5] or (Cardinal(1) shl (P and 31));
  FillChar(FRGBDirty, SizeOf(FRGBDirty), 0);
  FRGBFrom := ToCut;
  var Call: TPS2HighCut := Capture;
  FWorker.PutRead(
    procedure(M: TPS2GSMemory)
    begin
      if (GSWriterQueueId <> Id) or (GSCompletedPrefix = nil) then
        raise Exception.Create('GS queue identity changed');
      var ForceSync := not Worker.DisplayThrough(Need);
      if ForceSync then
      begin
{$IFDEF PS2_VULKAN}
        var R: TPS2GSVulkanHLE := nil;
        if Owner.FHLE and (Owner.FAccelerator <> nil) then
        begin
          R := TPS2GSHLE(Owner.FAccelerator).Renderer;
          R.BeginDisplayFence;
          if Owner.FPending or (Owner.FXferRunCount <> 0) then
          begin
            R.EndDisplayFence;
            R := nil;
          end;
        end;
        try
          if R <> nil then
            TPS2GSHLE(Owner.FAccelerator).SyncDisplay
          else
            Owner.Sync;
        finally
          if R <> nil then
            R.EndDisplayFence;
        end;
{$ELSE}
        Owner.Sync;
{$ENDIF}
      end;
      GSReaderQueueId := Id;
      GSDisplayPageTimes := @Required;
      ChannelDamage := @Damage;
      ChannelFrom := FromCut;
      ChannelTo := ToCut;
      try
        Call(Owner, M, ForceSync);
      finally
        ChannelDamage := nil;
        GSDisplayPageTimes := nil;
        GSReaderQueueId := 0;
      end;
    end,
          0,
          Pages
        );
end;

procedure TPS2GSRaster.FinishReads;
begin
  if FWorker <> nil then
    FWorker.Drain(False);
end;

procedure TPS2GSRaster.FlushRGB;
begin
  if not FRGBGroup.Valid then
    Exit;
  with FRGBGroup do
  begin
    if Color then
      AddRectPages(FRGBDirty, BP, BW, Fmt, X0, Y0, X1, Y1);
    if Depth then
      AddRectPages(FRGBDirty, ZBP, BW, ZFmt, X0, Y0, X1, Y1);
    Valid := False;
  end;
end;

procedure TPS2GSRaster.MarkRGB(AX, AY, BX, BY: Integer);
begin
  var Color := not ((FD.FPSM in [PSMCT32, PSMCT24]) and ((FD.FBMSK and $FFFFFF) = $FFFFFF));
  var Depth := not FD.ZMSK;
  if not Color and not Depth then
    Exit;
  if (AX > BX) or (AY > BY) then
    Exit;
  if not FRGBGroup.Valid
    or (FRGBGroup.Color <> Color)
    or (FRGBGroup.Depth <> Depth)
    or (FRGBGroup.BP <> FD.FBP)
    or (FRGBGroup.BW <> FD.FBW)
    or (FRGBGroup.Fmt <> FD.FPSM)
    or (FRGBGroup.ZBP <> FD.ZBP)
    or (FRGBGroup.ZFmt <> FD.ZPSM) then
  begin
    FlushRGB;
    FRGBGroup.Valid := True;
    FRGBGroup.Color := Color;
    FRGBGroup.Depth := Depth;
    FRGBGroup.BP := FD.FBP;
    FRGBGroup.BW := FD.FBW;
    FRGBGroup.Fmt := FD.FPSM;
    FRGBGroup.ZBP := FD.ZBP;
    FRGBGroup.ZFmt := FD.ZPSM;
    FRGBGroup.X0 := AX;
    FRGBGroup.Y0 := AY;
    FRGBGroup.X1 := BX;
    FRGBGroup.Y1 := BY;
  end
  else
  begin
    FRGBGroup.X0 := Min(FRGBGroup.X0, AX);
    FRGBGroup.Y0 := Min(FRGBGroup.Y0, AY);
    FRGBGroup.X1 := Max(FRGBGroup.X1, BX);
    FRGBGroup.Y1 := Max(FRGBGroup.Y1, BY);
  end;
end;

procedure TPS2GSRaster.FlushMarks;
begin
  if not FMarking then
    Exit;
  FMarking := False;
  MarkWritten(FMarkFBP, FMarkFBW, FMarkFPSM, FMarkX0, FMarkY0, FMarkX1, FMarkY1, FMarkEntry);
  if FMarkZ then
    MarkWritten(FMarkZBP, FMarkFBW, FMarkZPSM, FMarkX0, FMarkY0, FMarkX1, FMarkY1, FMarkEntry);
end;

procedure TPS2GSRaster.MarkWritten(BP, BW, PSM: Cardinal; X0, Y0, X1, Y1: Integer; Entry: Int64);
var
  Pages: TPS2GSPages;
begin
  FillChar(Pages, SizeOf(Pages), 0);
  AddRectPages(Pages, BP, BW, PSM, X0, Y0, X1, Y1);
  for var I := 0 to High(Pages) do
  begin
    var Bits := Pages[I];
    var P := I * 32;
    while Bits <> 0 do
    begin
      if (Bits and $FF) = 0 then
      begin
        Bits := Bits shr 8;
        Inc(P, 8);
        Continue;
      end;
      if ((Bits and 1) <> 0) and (FPageWritten[P] < Entry) then
        FPageWritten[P] := Entry;
      Bits := Bits shr 1;
      Inc(P);
    end;
  end;
end;

// Adds the pages a transfer's or local copy's destination area (BITBLTBUF,
// TRXPOS, TRXREG) may cover: its rectangle's, all where its coordinates
// wrap.
procedure AddAreaPages(var Pages: TPS2GSPages; Buf, Pos, Reg: UInt64);
begin
  var X := Integer((Pos shr 32) and $7FF);
  var Y := Integer((Pos shr 48) and $7FF);
  var W := Integer(Reg and $FFF);
  var H := Integer((Reg shr 32) and $FFF);
  if (X + W > 2048) or (Y + H > 2048) then
  begin
    FillChar(Pages, SizeOf(Pages), $FF);
    Exit;
  end;
  AddRectPages(Pages, Cardinal((Buf shr 32) and $3FFF), Cardinal((Buf shr 48) and $3F), Cardinal((Buf shr 56) and $3F),
    X, Y, X + Max(W, 1) - 1, Y + Max(H, 1) - 1);
end;

// The pages a transfer's destination area may cover (AddAreaPages).
procedure TPS2GSRaster.MarkAreaWritten(Buf, Pos, Reg: UInt64; var Pages: TPS2GSPages);
begin
  FillChar(Pages, SizeOf(Pages), 0);
  AddAreaPages(Pages, Buf, Pos, Reg);
end;

// Whether a page of Pages that the queued primitives wrote they drew
// through another buffer than Key.
function TPS2GSRaster.OwnedElsewhere(const Pages: TPS2GSPages; Key: UInt64): Boolean;
begin
  for var I := 0 to High(Pages) do
  begin
    var Bits := Pages[I] and FWritten[I];
    var P := I * 32;
    while Bits <> 0 do
    begin
      if (Bits and $FF) = 0 then
      begin
        Bits := Bits shr 8;
        Inc(P, 8);
        Continue;
      end;
      if ((Bits and 1) <> 0) and (FPageOwner[P] <> Key) then
        Exit(True);
      Bits := Bits shr 1;
      Inc(P);
    end;
  end;
  Result := False;
end;

// Whether a primitive must wait for the queued ones: it reads as texture a
// page they write, writes a page they read as texture, or writes a page they
// draw through another buffer (another band's rows). (Reading its own
// target, F.Feedback, it is drawn alone.)
function TPS2GSRaster.Hazard(const C: TPS2GSCommand; const F: TPS2GSFootprint): Boolean;
begin
  if PagesOverlap(F.Texture, FWritten) or PagesOverlap(F.Frame, FRead) or
    (F.WritesZ and PagesOverlap(F.Depth, FRead)) then
    Exit(True);
  // Depth tested or written through another buffer than the queued
  // primitives wrote those pages through: another band's rows.
  Result := OwnedElsewhere(F.Frame, BufferKey(C.D.FBP, C.D.FBW, C.D.FPSM)) or
    (F.UsesZ and OwnedElsewhere(F.Depth, BufferKey(C.D.ZBP, C.D.FBW, C.D.ZPSM)));
end;

procedure TPS2GSRaster.MarkQueued(const C: TPS2GSCommand; const F: TPS2GSFootprint);
begin
  var FKey := BufferKey(C.D.FBP, C.D.FBW, C.D.FPSM);
  var ZKey := BufferKey(C.D.ZBP, C.D.FBW, C.D.ZPSM);
  for var I := 0 to High(FWritten) do
  begin
    var Bits := F.Frame[I];
    var P := I * 32;
    while Bits <> 0 do
    begin
      if (Bits and $FF) = 0 then
      begin
        Bits := Bits shr 8;
        Inc(P, 8);
        Continue;
      end;
      if (Bits and 1) <> 0 then
        FPageOwner[P] := FKey;
      Bits := Bits shr 1;
      Inc(P);
    end;
    FWritten[I] := FWritten[I] or F.Frame[I];
    if F.WritesZ then
    begin
      Bits := F.Depth[I];
      P := I * 32;
      while Bits <> 0 do
      begin
        if (Bits and $FF) = 0 then
        begin
          Bits := Bits shr 8;
          Inc(P, 8);
          Continue;
        end;
        if (Bits and 1) <> 0 then
          FPageOwner[P] := ZKey;
        Bits := Bits shr 1;
        Inc(P);
      end;
      FWritten[I] := FWritten[I] or F.Depth[I];
    end;
    FRead[I] := FRead[I] or F.Texture[I];
  end;
end;

// Before an accelerated draw: the band threads finish the queued commands
// when it reads what they write or writes what they touch (or, a small one,
// it is declined: False); a palettized one takes the CLUT the first band
// thread loaded last.
procedure TPS2GSRaster.NoteRoute;
begin
  case FRoute of
    // A declined primitive is one it could take.
    rtAccelerated, rtDeclined:
      Inc(FRecentAccepted);
    rtUnsupported:
      Inc(FRecentFallbacks);
  end;
  if FRecentAccepted + FRecentFallbacks >= 4096 then
  begin
    FRecentAccepted := FRecentAccepted div 2;
    FRecentFallbacks := FRecentFallbacks div 2;
  end;
end;

{$IFDEF PS2_VULKAN}
function TPS2GSRaster.BeforeAccelerated(const Reads, Writes: TPS2GSPages; Palette: Boolean; Area: Int64): Boolean;
begin
  FlushTransfer;
  Result := True;
  FRoute := rtAccelerated;
  if not FPending then
    Exit;
  if PagesOverlap(Reads, FPendingWrites)
    or PagesOverlap(Writes, FPendingWrites)
    or PagesOverlap(Writes, FPendingReads) then
  begin
    // In a software-heavy stream, draining all bands for an overlapping
    // LLE draw can cost more than keeping it in the same queue. Budget
    // 32K pixels per band (the original 64K for two), up to 512 x 512.
    const PixelsPerBand = 32 * 1024;
    if (FRecentFallbacks > 3 * FRecentAccepted) and
      (Area < PixelsPerBand * Min(FThreads, 8)) then
    begin
      FRoute := rtDeclined;
      Exit(False);
    end;
    SyncSoftware;
    Exit;
  end;
  if Palette and (FClutSlot >= 0) and not FClutChanged then
  begin
    FBands.WaitFirst(FClutLoaded[FClutSlot]);
    FScopedFresh := False;
    FClut := FClutRing[FClutSlot];
  end;
end;
{$ENDIF}

// The pages a queued primitive writes, until the next Sync.

procedure TPS2GSRaster.MarkPendingDraw(const F: TPS2GSFootprint);
begin
  for var I := 0 to High(FPendingWrites) do
  begin
    FPendingReads[I] := FPendingReads[I] or F.Texture[I] or F.Depth[I];
    FPendingWrites[I] := FPendingWrites[I] or F.Frame[I];
    if F.WritesZ then
      FPendingWrites[I] := FPendingWrites[I] or F.Depth[I];
  end;
end;
// The pages a queued transfer's destination area may cover, until the next
// Sync.

procedure TPS2GSRaster.MarkPendingArea(const Regs: array of UInt64);
begin
  AddAreaPages(FPendingWrites, Regs[0], Regs[1], Regs[2]);
end;

// Sum ceil(X / 16) along an edge, including its top row but not its
// bottom. Opposite directions cancel the common X bias and leave exactly
// the distance from the inclusive left end to the exclusive right end.
function CoverageEdgeSum(XA, YA, XB, YB, First, Last: Integer): Int64;
const
  Scale = Int64(1) shl 32;
begin
  if YA = YB then
    Exit(0);
  var Reverse := YA > YB;
  if Reverse then
  begin
    var T := XA;
    XA := XB;
    XB := T;
    T := YA;
    YA := YB;
    YB := T;
  end;
  First := Max(First, Integer(Sar(YA + 15, 4)));
  Last := Min(Last, Integer(Sar(YB - 1, 4)));
  if First > Last then
    Exit(0);

  // Round the slope down by at most one unit in 2^32. With D < 65536
  // the error at every sampled row is less than D / 2^32 < 1 / D,
  // the smallest nonzero distance to a sample boundary. Exact ties
  // still round up to the same integer. Bias X to keep the shift unsigned.
  var D := YB - YA;
  var Step: Int64 := (Int64(XB - XA) * Scale) div D;
  if XB < XA then
    Dec(Step);
  var X: Int64 := (Int64(XA) + 65536) * Scale + (First * 16 - YA) * Step + (16 * Scale - 1);
  Step := Step * 16;
  Result := 0;
  for var Y := First to Last do
  begin
    Inc(Result, X shr 36);
    Inc(X, Step);
  end;
  if Reverse then
    Result := -Result;
end;

// Signed GS 16.4 coordinates. The display footprint includes high-only
// cells, extrusion, viewport rounding and both sprite edges, even when
// the native sample rectangle is empty.
procedure DisplayBounds(const D: TPS2GSDraw; MinX, MinY, MaxX, MaxY: Integer;
  out X0, Y0, X1, Y1: Integer); inline;
begin
  X0 := Max(D.SX0, Integer(Sar(Int64(MinX), 4)) - 3);
  Y0 := Max(D.SY0, Integer(Sar(Int64(MinY), 4)) - 3);
  X1 := Min(D.SX1, Integer(Sar(Int64(MaxX), 4)) + 3);
  Y1 := Min(D.SY1, Integer(Sar(Int64(MaxY), 4)) + 3);
end;

procedure ShadowCoverage(const V0, V1, V2: TPS2GSVertex; const D: TPS2GSDraw; var E: TPS2GSCoverageMemo);
begin
  var MinX := Min(V0.X, Min(V1.X, V2.X));
  var MaxX := Max(V0.X, Max(V1.X, V2.X));
  var MinY := Min(V0.Y, Min(V1.Y, V2.Y));
  var MaxY := Max(V0.Y, Max(V1.Y, V2.Y));
  DisplayBounds(D, MinX, MinY, MaxX, MaxY, E.RGBX0, E.RGBY0, E.RGBX1, E.RGBY1);
  if (MinX >= -65535) and (MaxX <= 65535) and (MinY >= -65535) and (MaxY <= 65535) then
  begin
    var Left := Integer(Sar(MinX + 15, 4));
    var Right := Integer(Sar(MaxX, 4));
    E.X0 := Max(Left, D.SX0);
    E.X1 := Min(Right, D.SX1);
    E.Y0 := Max(Integer(Sar(MinY + 15, 4)), D.SY0);
    E.Y1 := Min(Integer(Sar(MaxY, 4)), D.SY1);
    E.Pixels := 0;
    if (E.X0 > E.X1) or (E.Y0 > E.Y1) then
      Exit;
    // Y clipping only shortens the edge intervals. X clipping needs
    // the original per-row span intersection.
    if (Left >= D.SX0) and (Right <= D.SX1) and (MaxY - MinY < 65536) then
    begin
      E.Pixels := Abs(CoverageEdgeSum(V0.X, V0.Y, V1.X, V1.Y, E.Y0, E.Y1)
        + CoverageEdgeSum(V1.X, V1.Y, V2.X, V2.Y, E.Y0, E.Y1)
        + CoverageEdgeSum(V2.X, V2.Y, V0.X, V0.Y, E.Y0, E.Y1));
      Exit;
    end;
  end
  else
    PrimRect(gpTriangle, V0, V1, V2, D.SX0, D.SY0, D.SX1, D.SY1, E.X0, E.Y0, E.X1, E.Y1);
  E.Pixels := TriangleCoverage(V0.X, V0.Y, V1.X, V1.Y, V2.X, V2.Y, D.SX0, D.SY0, D.SX1, D.SY1);
end;

// Memoize integer geometry only. The hash locates a candidate; every hit
// compares all vertex coordinates and both scissor ranges. A sequential hit
// touches no index. The shadow still marks its current buffers on every draw.
function TPS2GSRaster.ShadowTriangle(const V0, V1, V2: TPS2GSVertex): PPS2GSCoverageMemo;
const
  Capacity = 1 shl 18;
  // Two 18-bit ring positions and their 14-bit tags per bucket.
  IndexCount = 1 shl 15;
  TagMask = not Cardinal(Capacity - 1);
var
  K0, K1, K2, ClipX, ClipY: UInt64;
begin
  if Length(FCoverageMemo) = 0 then
  begin
    SetLength(FCoverageIndex, IndexCount);
    SetLength(FCoverageMemo, Capacity);
  end;
{$IF DEFINED(CPUX64)}
  K0 := PUInt64(@V0.X)^;
  K1 := PUInt64(@V1.X)^;
  K2 := PUInt64(@V2.X)^;
  ClipX := PUInt64(@FD.SX0)^;
  ClipY := PUInt64(@FD.SY0)^;
{$ELSE}
  Move(V0.X, K0, SizeOf(K0));
  Move(V1.X, K1, SizeOf(K1));
  Move(V2.X, K2, SizeOf(K2));
  Move(FD.SX0, ClipX, SizeOf(ClipX));
  Move(FD.SY0, ClipY, SizeOf(ClipY));
{$ENDIF}
  var I := FCoverageNext;
  Result := @FCoverageMemo[I];
  if (I < FCoverageUsed)
    and ((Result.XY0 = K0)
    and (Result.XY1 = K1)
    and (Result.XY2 = K2)
    and (Result.ClipX = ClipX)
    and (Result.ClipY = ClipY)) then
  begin
    FCoverageNext := (I + 1) and (Capacity - 1);

    Exit;
  end;
  var Hash :=
    Cardinal(UInt64(Cardinal(V0.X)) * $7FEB352D)
    xor Cardinal(UInt64(Cardinal(V0.Y)) * $846CA68B)
    xor Cardinal(UInt64(Cardinal(V1.X)) * $9E3779B1)
    xor Cardinal(UInt64(Cardinal(V1.Y)) * $C2B2AE3D)
    xor Cardinal(UInt64(Cardinal(V2.X)) * $27D4EB2F)
    xor Cardinal(UInt64(Cardinal(V2.Y)) * $85EBCA77);
  var Tag := Hash and TagMask;
  var Index := (Hash xor (Hash shr 16)) and (IndexCount - 1);
  var Bucket := FCoverageIndex[Index];
  var Entry := Cardinal(Bucket);
  for var Way := 0 to 1 do
  begin
    // Test the tag before fetching a cold ring row. A recycled row or
    // a tag collision still has to match the complete geometry key.
    if (Entry and TagMask) = Tag then
    begin
      I := Integer(Entry and (Capacity - 1));
      Result := @FCoverageMemo[I];
      if (I < FCoverageUsed) and (Result.XY0 = K0) and (Result.XY1 = K1)
        and (Result.XY2 = K2) and (Result.ClipX = ClipX) and (Result.ClipY = ClipY) then
      begin
        FCoverageNext := (I + 1) and (Capacity - 1);
        Exit;
      end;
    end;
    Entry := Cardinal(Bucket shr 32);
  end;
  // Once full, replace the predicted row on a miss. The next triangle
  // can still follow the old sequence, with the entire key checked.
  if FCoverageUsed = Capacity then
    I := FCoverageNext
  else
    I := FCoverageWrite;
  Result := @FCoverageMemo[I];
  Result.XY0 := K0;
  Result.XY1 := K1;
  Result.XY2 := K2;
  Result.ClipX := ClipX;
  Result.ClipY := ClipY;
  ShadowCoverage(V0, V1, V2, FD, Result^);
  FCoverageIndex[Index] := (Bucket shl 32) or Tag or Cardinal(I);
  FCoverageWrite := (I + 1) and (Capacity - 1);
  FCoverageNext := FCoverageWrite;
  if FCoverageUsed < Capacity then
    Inc(FCoverageUsed);
end;

function ClipSprite(const FD: TPS2GSDraw; X0, Y0, X1, Y1: Integer; out PX0, PY0, PX1, PY1: Integer): Boolean; inline;
begin
  PX0 := Integer(Sar(Min(X0, X1) + 15, 4));
  PX1 := Integer(Sar(Max(X0, X1) + 15, 4));
  PY0 := Integer(Sar(Min(Y0, Y1) + 15, 4));
  PY1 := Integer(Sar(Max(Y0, Y1) + 15, 4));
  if PX0 < FD.SX0 then
    PX0 := FD.SX0;
  if PY0 < FD.SY0 then
    PY0 := FD.SY0;
  if PX1 > FD.SX1 + 1 then
    PX1 := FD.SX1 + 1;
  if PY1 > FD.SY1 + 1 then
    PY1 := FD.SY1 + 1;
  Result := (PX0 < PX1) and (PY0 < PY1);
end;

// (The state goes into FCommand with Move, the vertices with CopyVertex: a
// record copy compiles to REP MOVSQ, slow here.)
// The asynchronous worker does not count pixels; its front raster already
// did so. Materialize a band command and initialize a software drawer only
// when an accelerator actually declines this primitive. Vertices belong to
// the caller for the duration of Triangle, exactly as on the drawer path.
function TPS2GSRaster.BorrowTriangle(const V0, V1, V2: TPS2GSVertex): Boolean;
begin
  Result := True;
  var Area := (Int64(V1.X) - V0.X) * (Int64(V2.Y) - V0.Y) - (Int64(V2.X) - V0.X) * (Int64(V1.Y) - V0.Y);
  if Area = 0 then
  begin
    Exit;
  end;
  var LoAdjust := 15;
  var HiAdjust := 0;
  if FrameScale > 1 then
  begin
    LoAdjust := 8;
    HiAdjust := 8;
  end;
  var X0 := Max(Int64(FD.SX0), Sar(Int64(Min(V0.X, Min(V1.X, V2.X))) + LoAdjust, 4));
  var Y0 := Max(Int64(FD.SY0), Sar(Int64(Min(V0.Y, Min(V1.Y, V2.Y))) + LoAdjust, 4));
  var X1 := Min(Int64(FD.SX1), Sar(Int64(Max(V0.X, Max(V1.X, V2.X))) + HiAdjust, 4));
  var Y1 := Min(Int64(FD.SY1), Sar(Int64(Max(V0.Y, Max(V1.Y, V2.Y))) + HiAdjust, 4));
  if (X0 > X1) or (Y0 > Y1) then
  begin
    Exit;
  end;
  Result := FAccelerator.Triangle(FD, V0, V1, V2, Integer(X0), Integer(Y0), Integer(X1 + 1), Integer(Y1 + 1));
end;

procedure TPS2GSRaster.Draw(Kind: TPS2GSPrimitive; const V0, V1, V2: TPS2GSVertex; var EmptyNative: Boolean);
begin
  if FShadow then
  begin
    // The worker's raster draws it; here only its pixels, for the timing.
    var X0, Y0, X1, Y1: Integer;
    var Track := TrackDisplayRGB and FHLE and (FHLEResolution = 2);
    if Track and (Kind <> gpTriangle) then
    begin
      // Points pass the same vertex twice.
      DisplayBounds(FD, Min(V0.X, V1.X), Min(V0.Y, V1.Y), Max(V0.X, V1.X), Max(V0.Y, V1.Y), X0, Y0, X1, Y1);
      MarkRGB(X0, Y0, X1, Y1);
    end;
    var HasRect: Boolean := False;
    Inc(FPrimitives);
    case Kind of
      gpTriangle:
        begin
          var E := ShadowTriangle(V0, V1, V2);
          if Track then
            MarkRGB(E.RGBX0, E.RGBY0, E.RGBX1, E.RGBY1);
          var Covered := E.Pixels;
          X0 := E.X0;
          Y0 := E.Y0;
          X1 := E.X1;
          Y1 := E.Y1;
          HasRect := (X0 <= X1) and (Y0 <= Y1);

          Inc(FPixels, Covered);
          if GsEmptyHints and FHLE and (FHLEResolution = 1) and (FWorker <> nil) then
          begin
            // Only a positive count proves nonzero area. A valid box with
            // no native samples still goes through the usual Vulkan checks.
            if Covered > 0 then
              FNativeBounds := UInt64(X0) or (UInt64(Y0) shl 16) or (UInt64(X1 + 1) shl 32) or (UInt64(Y1 + 1) shl 48)
            else if not HasRect then
              FNativeBounds := High(UInt64);
          end;
          if GsEmptyHints then
            EmptyNative := Covered = 0;
        end;
      gpSprite:
        begin
          // The clipped inclusive rectangle is also the exact GS sample count.
          HasRect := PrimRect(Kind, V0, V1, V2, FD.SX0, FD.SY0, FD.SX1, FD.SY1, X0, Y0, X1, Y1);
          if HasRect then
            Inc(FPixels, Int64(X1 - X0 + 1) * (Y1 - Y0 + 1));
        end;
    else
      begin
        FCommand.Kind := Kind;
        FCommand.Clut := -1;
        Move(FD, FCommand.D, SizeOf(FCommand.D));
        CopyVertex(V0, FCommand.V[0]);
        CopyVertex(V1, FCommand.V[1]);
        CopyVertex(V2, FCommand.V[2]);
        var Counted := FCounter.PixelsDrawn;
        FCounter.Draw(FCommand);
        Inc(FPixels, FCounter.PixelsDrawn - Counted);
      end;
    end;
    // The pages it may write, gathered while it draws through the same
    // buffers as the ones before.
    if not (Kind in [gpTriangle, gpSprite]) then
      HasRect := PrimRect(Kind, V0, V1, V2, FD.SX0, FD.SY0, FD.SX1, FD.SY1, X0, Y0, X1, Y1);
    if HasRect then
    begin
      if not FMarking
        or (FMarkFBP <> FD.FBP)
        or (FMarkFBW <> FD.FBW)
        or (FMarkFPSM <> FD.FPSM)
        or (FMarkZ <> not FD.ZMSK)
        or (FMarkZ and ((FMarkZBP <> FD.ZBP) or (FMarkZPSM <> FD.ZPSM))) then
      begin
        FlushMarks;
        FMarking := True;
        FMarkFBP := FD.FBP;
        FMarkFBW := FD.FBW;
        FMarkFPSM := FD.FPSM;
        FMarkZ := not FD.ZMSK;
        FMarkZBP := FD.ZBP;
        FMarkZPSM := FD.ZPSM;
        FMarkX0 := X0;
        FMarkY0 := Y0;
        FMarkX1 := X1;
        FMarkY1 := Y1;
      end
      else
      begin
        if X0 < FMarkX0 then
          FMarkX0 := X0;
        if Y0 < FMarkY0 then
          FMarkY0 := Y0;
        if X1 > FMarkX1 then
          FMarkX1 := X1;
        if Y1 > FMarkY1 then
          FMarkY1 := Y1;
      end;
      FMarkEntry := FWorker.Written;
    end;
    Exit;
  end;
  if EmptyNative and (Kind = gpTriangle) then
  begin

    // HLE can cover scaled cells without a native GS sample.
    if not FHLE and (PrimLog = nil) and (WatchX < 0) then
    begin
{$IFDEF PS2_CHECKED}
      if TriangleCoverage(V0.X, V0.Y, V1.X, V1.Y, V2.X, V2.Y, FD.SX0, FD.SY0, FD.SX1, FD.SY1) <> 0 then
        raise Exception.Create('GS empty triangle certificate does not match worker state');
{$ENDIF}

      Inc(FPrimitives);
      Exit;
    end;
  end;
  // CPU primitives must see all earlier GPU writes. Sprites decide after
  // clipping whether they can join the batch or need the software path.
  if (FAccelerator <> nil) and (not (Kind in [gpSprite, gpTriangle]) or (PrimLog <> nil) or (WatchX >= 0)) then
  begin
    // An accelerator drawing points and lines itself takes them here (their
    // pixels are counted as the software renderer would draw them).
    if (Kind in [gpPoint, gpLine])
      and (PrimLog = nil)
      and (WatchX < 0)
      and FAccelerator.PointOrLine(FD, Kind, V0, V1) then
    begin
      Inc(FPrimitives);
      FCommand.Kind := Kind;
      FCommand.Clut := -1;
      Move(FD, FCommand.D, SizeOf(FCommand.D));
      CopyVertex(V0, FCommand.V[0]);
      CopyVertex(V1, FCommand.V[1]);
      CopyVertex(V2, FCommand.V[2]);
      // (The worker's raster: the front raster counts them.)
      if not FUncounted then
      begin
        var Counted := FCounter.PixelsDrawn;
        FCounter.Draw(FCommand);
        Inc(FPixels, FCounter.PixelsDrawn - Counted);
      end;
      Exit;
    end;
    if (Kind in [gpPoint, gpLine]) and (PrimLog = nil) and (WatchX < 0) and FAccelerator.PageReads then
    begin
      // Drawn here: the band threads' work first, and the GPU's on the
      // pages it reads or writes (not all of it).
      SyncSoftware;
      if FAccelerator.Pending then
      begin
        var C: TPS2GSCommand;
        C.Kind := Kind;
        C.D := FD;
        C.V[0] := V0;
        C.V[1] := V1;
        C.V[2] := V2;
        var F: TPS2GSFootprint;
        Footprint(C, F);
        var Reads, Writes: TPS2GSPages;
        FootprintAccess(F, Reads, Writes);

        FAccelerator.AccessPages(Reads, Writes);
      end;
    end
    else
      Sync;
  end;
  Inc(FPrimitives);
  var Declined := False;
  // The LLE overlap callback inspects the complete current FCommand.
  if FastHLEFront
    and FHLE
    and FUncounted
    and (Kind in [gpTriangle, gpSprite])
    and (FAccelerator <> nil)
    and (PrimLog = nil)
    and (WatchX < 0) then
  begin
    FRoute := rtNone;
    var Accepted: Boolean;
    if Kind = gpSprite then
    begin
      // The HLE builds LOD from the vertices. Keep the worker's original
      // state so a sprite strip can reuse its bindings and CLUT check.
      var X0, Y0, X1, Y1: Integer;
      if not ClipSprite(FD, V0.X, V0.Y, V1.X, V1.Y, X0, Y0, X1, Y1) then
        Exit;
      Accepted := FAccelerator.Sprite(FD, V0, V1, X0, Y0, X1, Y1, 0);
    end
    else
    begin
      var Box := FNativeBounds;
      if (Box = 0) or (FHLEResolution <> 1) then
        Accepted := BorrowTriangle(V0, V1, V2)
      else if Box = High(UInt64) then
        Accepted := True
      else
        Accepted := FAccelerator.Triangle(FD, V0, V1, V2, Word(Box), Word(Box shr 16), Word(Box shr 32), Word(Box shr 48));
    end;
    if Accepted then
    begin
      NoteRoute;
      Exit;
    end;
    Declined := True;
  end;
  FCommand.Kind := Kind;
  if FRoundingKnown then
    FCommand.Rounding := FRounding
  else
    FCommand.Rounding := GetRoundMode;
  FCommand.Clut := -1;
  Move(FD, FCommand.D, SizeOf(FCommand.D));
  CopyVertex(V0, FCommand.V[0]);
  CopyVertex(V1, FCommand.V[1]);
  CopyVertex(V2, FCommand.V[2]);
  // Diagnostics see the primitives drawn in order, here.
  if (FBands = nil) or (FAccelerator <> nil) or (PrimLog <> nil) or (WatchX >= 0) then
  begin
    // GPU acceptance publishes CPU bands first. A fallback can instead
    // join the software queue after publishing pending GPU writes.
    if FPending and (FAccelerator = nil) then
      Sync;
    var Before := FDrawer.PixelsDrawn;
    if not Declined then
      FRoute := rtNone;
    FDrawer.Draw(FCommand, Declined);
    Inc(FPixels, FDrawer.PixelsDrawn - Before);
    if FAccelerator <> nil then
      NoteRoute;
    Exit;
  end;
  WeighCommand;
  Inc(FPixels, FCommandPixels);
  var F: TPS2GSFootprint;
  Footprint(FCommand, F);
  QueueDraw(F);
end;

function TPS2GSRaster.QueueFallback(Drawer: TPS2GSDrawer): Boolean;
begin
  Result := (Drawer = FDrawer) and (FAccelerator <> nil) and Queueing;
  if not Result then
    Exit;
  if FRoute = rtNone then
    FRoute := rtUnsupported;
  // Only the emulation thread touches the GPU. Workers receive ordinary
  // software commands; queued GPU work on pages they touch finishes first.
  var F: TPS2GSFootprint;
  Footprint(FCommand, F);
  if FAccelerator.Pending then
  begin
    var Reads, Writes: TPS2GSPages;
    FootprintAccess(F, Reads, Writes);

    FAccelerator.AccessPages(Reads, Writes);
  end;
  WeighCommand;
  Inc(Drawer.FPixels, FCommandPixels);
  QueueDraw(F);
end;

// The pixels of FCommand for the band threads' wake weight: counted, or (the
// worker's raster) its rectangle's.
procedure TPS2GSRaster.WeighCommand;
begin
  if FUncounted then
  begin
    var X0, Y0, X1, Y1: Integer;
    FCommandPixels := 0;
    if PixelRect(FCommand, X0, Y0, X1, Y1) then
      FCommandPixels := Int64(X1 - X0 + 1) * (Y1 - Y0 + 1);
    Exit;
  end;
  var Before := FCounter.PixelsDrawn;
  FCounter.Draw(FCommand);
  FCommandPixels := FCounter.PixelsDrawn - Before;
end;

procedure TPS2GSRaster.QueueDraw(const F: TPS2GSFootprint);
begin
  FlushTransfer;
  // Overlapping the queued primitives: the band threads first finish them;
  // reading its own target: the first band thread draws it alone.
  var Feedback := F.Feedback;
  FCommand.Op := coDraw;
  if Hazard(FCommand, F) then
    FCommand.Op := coBarrier;
  if Feedback then
    FCommand.Op := coSoloDraw;
  if FCommand.D.TME and (FCommand.D.TPSM in [PSMT8, PSMT4, PSMT8H, PSMT4HL, PSMT4HH]) then
  begin
    // A palettized texture: its CLUT as it is now, in a slot of the ring.
    if FClutChanged or (FClutSlot < 0) then
    begin
      FClutSlot := (FClutSlot + 1) mod Length(FClutRing);
      FBands.WaitFor(FClutUse[FClutSlot]);
      Move(FClut, FClutRing[FClutSlot], SizeOf(FClut));
      FClutLoaded[FClutSlot] := 0;
      FClutChanged := False;
    end;
    FCommand.Clut := FClutSlot;
    FClutUse[FClutSlot] := FBands.Position + 1;
  end;
  {$IFDEF GS_RACECHECK}
  if FCommand.Op <> coDraw then
    RaceBarrier(FBands.Position);
  if FCommand.Op = coSoloDraw then
    RaceBarrier(FBands.Position + 1);
  RaceDescribe(FBands.Position, Format('%d op%d fbp %x/%d/%x tbp %x/%d/%x tme %d zbp %x/%x zmsk %d', [Ord(FCommand.Kind), Ord(FCommand.Op), FCommand.D.FBP, FCommand.D.FBW, FCommand.D.FPSM, FCommand.D.TBP, FCommand.D.TBW, FCommand.D.TPSM, Ord(FCommand.D.TME), FCommand.D.ZBP, FCommand.D.ZPSM, Ord(FCommand.D.ZMSK)]));
  {$ENDIF}
  Inc(QueuedOps[Ord(FCommand.Op)]);
  FBands.Next^ := FCommand;
  if FCommand.Op = coDraw then
    FBands.Publish(16 + Integer(Min(FCommandPixels, TPS2GSBands.WakeWeight)))
  else
    FBands.Publish;
  MarkPendingDraw(F);
  if FCommand.Op <> coDraw then
    ClearOverlap;
  if FCommand.Op <> coSoloDraw then
    MarkQueued(FCommand, F);
  FPending := True;
end;

procedure TPS2GSRaster.Reset;
begin
  FRGBFrom := -1;
  FRGBPrevious := -1;
  Sync;
  if FWorker <> nil then
    FWorker.Inner.Reset;
  FXferGPURevision := -1;
  FillChar(Regs, SizeOf(Regs), 0);
  FSignal := False;
  FFinish := False;
  SigLblId := 0;
  FQueueCount := 0;
  FStripIndex := 0;
  FCurrent := Default(TPS2GSVertex);
  FQ := 1;
  FScopedFresh := False;
  FillChar(FClut, SizeOf(FClut), 0);
  FClutChanged := True;
  FCBP0 := 0;
  FCBP1 := 0;
  FXferActive := False;
  FXferBits := 0;
  FXferBitCount := 0;
  FReadBuffer := nil;
  FReadPos := 0;
  Regs[GSRegPRMODECONT] := 1;
  FDrawDirty := True;
  FMemory.Clear;
end;

procedure TPS2GSRaster.ClearSignal;
begin
  FSignal := False;
end;

procedure TPS2GSRaster.SetFinish;
begin
  FFinish := True;
  if Assigned(FOnSignal) then
    FOnSignal();
end;

procedure TPS2GSRaster.ClearFinish;
begin
  FFinish := False;
end;

function SingleOf(V: Cardinal): Single; inline;
begin
  Result := PSingle(@V)^;
end;

// Owned PATH1 triples on the async shadow only. Each vertex goes through
// Kick, including ADC and the coverage memo. No transfer or worker register
// entries occur between these attributes. Keep the packed register image
// as well as FCurrent, including the last value of each XYZF register.
// A detached REGLIST run has no intermediate register or memory
// observers. Publish it atomically, reserving one ring slot per sprite:
// the final attributes occupy the first slot and the original packet
// fits in the remaining vertex storage (32*N <= 52*(N-1) for N >= 3).
function TPS2GSRaster.WriteSpriteList(Data: PPS2Reg128; Count: Integer): Boolean;
begin
  Result := False;
  if (Count < 3) or (Count > $7FFF) or not GsVertexQueue or not FShadow
    or (FWorker = nil) or not FHLE or (FQueueCount <> 0) or (Regs[GSRegPRIM] and 7 <> 6)
    or (PrimLog <> nil) or (WatchX >= 0) then
    Exit;
  var Index := Integer(FWorker.FWrite and TPS2GSWorker.RingMask);
  if (Index + Count > TPS2GSWorker.RingSize) or
    (FWorker.FWrite - FWorker.FConsumedSeen + Count > TPS2GSWorker.RingSize) then
    Exit;
  var Last := Data + 2 * Count - 1;
  Regs[GSRegUV] := Last.Lo;
  Regs[GSRegXYZ2] := Last.Hi;
  FCurrent.X := Integer(Last.UW[2] and $FFFF);
  FCurrent.Y := Integer(Last.UW[2] shr 16);
  FCurrent.U := Integer(Last.UW[0] and $3FFF);
  FCurrent.V := Integer((Last.UW[0] shr 16) and $3FFF);
  FCurrent.Z := Last.UW[3];
  FWorker.FKinds[Index] := TPS2GSWorker.EntrySprites;
  FWorker.FRing[Index].Csr := HostControlWord;
  FWorker.FRing[Index].Value := Count;
  CopyVertex(FCurrent, FWorker.FVertices[Index]);
  Move(Data^, FWorker.FVertices[Index + 1], Count * 2 * SizeOf(TPS2Reg128));
  Inc(FWorker.FWrite, Count);
  FWorker.FDrained := 0;
  DrawSpriteList(Data, Count);
  FWorker.CompleteVertex(False);
  Result := True;
end;

procedure TPS2GSRaster.DrawSpriteList(Data: PPS2Reg128; Count: Integer);
begin
  SetupDraw;
  var Off := Regs[GSRegXYOFFSET_1 + FD.Ctx];
  var OX := Integer(Off and $FFFF);
  var OY := Integer((Off shr 32) and $FFFF);
  var A: ^TPS2GSVertex := @FQueue[0];
  var B: ^TPS2GSVertex := @FQueue[1];
  CopyVertex(FCurrent, A^);
  CopyVertex(FCurrent, B^);
  for var I := 1 to Count do
  begin
    A.X := Integer(Data.UW[2] and $FFFF) - OX;
    A.Y := Integer(Data.UW[2] shr 16) - OY;
    A.U := Integer(Data.UW[0] and $3FFF);
    A.V := Integer((Data.UW[0] shr 16) and $3FFF);
    A.Z := Data.UW[3];
    Inc(Data);
    B.X := Integer(Data.UW[2] and $FFFF) - OX;
    B.Y := Integer(Data.UW[2] shr 16) - OY;
    B.U := Integer(Data.UW[0] and $3FFF);
    B.V := Integer((Data.UW[0] shr 16) and $3FFF);
    B.Z := Data.UW[3];
    Inc(Data);
    var Empty := False;
    Draw(gpSprite, A^, B^, B^, Empty);
  end;
end;

{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
var
  ClutVectorEnabled: Boolean;

const
  PackedColors: array[0..3] of Cardinal = ($FF, $FF, $FF, $FF);
  PackedCoords: array[0..3] of Cardinal = ($FFFF, $FFFF, $FFFFFF, $FF);
  PackedShift: array[0..3] of Cardinal = (0, 0, 4, 4);

// Store the raw vertex in the worker ring and its offset position in
// the front queue. UV survives this tag. All STQ bits are copied verbatim.
procedure DecodeStripVertex(Data: PPS2Reg128; var Raw, Front: TPS2GSVertex; Off, UV: UInt64);
asm
        .       NOFRAME
        vmovdqu xmm0, [rcx + 32]
        vmovdqu xmm1, [rcx + 16]
        vmovq   xmm2, [rcx]
        vmovd   xmm3, [rcx + 8]
        vmovq   xmm4, [rsp + 40]
        vmovq   xmm5, r9
        vpsrlvd xmm0, xmm0, [rip + PackedShift]
        vpand   xmm1, xmm1, [rip + PackedColors]
        vpand   xmm0, xmm0, [rip + PackedCoords]
        vmovdqu [rdx], xmm0
        vpsubd  xmm0, xmm0, xmm5
        vmovdqu [r8], xmm0
        vmovdqu [rdx + 16], xmm1
        vmovdqu [r8 + 16], xmm1
        vmovq   [rdx + 32], xmm2
        vmovq   [r8 + 32], xmm2
        vmovd   [rdx + 40], xmm3
        vmovd   [r8 + 40], xmm3
        vmovq   [rdx + 44], xmm4
        vmovq   [r8 + 44], xmm4
end;

procedure TPS2GSRaster.WritePackedStrip(Data: PPS2Reg128; Count: Integer);
begin
  var Worker := FWorker;
  var Off := VertexOffset and UInt64($0000FFFF0000FFFF);
  var UV := PUInt64(@FCurrent.U)^;
  var CSR := HostControlWord;
  var A, B, C: ^TPS2GSVertex;
  A := @FQueue[0];
  B := @FQueue[1];
  C := @FQueue[2];
  for var I := 1 to Count do
  begin
    var At := Integer(Worker.FWrite and TPS2GSWorker.RingMask);
    var Raw: ^TPS2GSVertex := @Worker.FVertices[At];
    var Target := C;
    if FQueueCount < 2 then
      Target := @FQueue[FQueueCount];
    DecodeStripVertex(Data, Raw^, Target^, Off, UV);
    var Drawing := (Data[2].UW[3] and $8000) = 0;
    if Drawing then
      Worker.FKinds[At] := TPS2GSWorker.EntryVertex
    else
      Worker.FKinds[At] := TPS2GSWorker.EntryVertexOnly;
    Worker.FRing[At].Csr := CSR;
    Inc(Worker.FWrite);
    Worker.FDrained := 0;
    // Both ADC states have their own final register image.
    var Reg := GSRegXYZF2;
    if not Drawing then
      Reg := GSRegXYZF3;
    Regs[Reg] := Cardinal(Raw.X or (Raw.Y shl 16)) or (UInt64(Raw.Z) shl 32) or (UInt64(Raw.F) shl 56);
    if I = Count then
    begin
      Regs[GSRegST] := Data.Lo;
      Regs[GSRegRGBAQ] := (UInt64(Data.UW[2]) shl 32) or Cardinal(Raw.R or (Raw.G shl 8) or
        (Raw.B shl 16) or (Raw.A shl 24));
      CopyVertex(Raw^, FCurrent);
    end;
    FNativeBounds := 0;
    var Empty := False;
    if FQueueCount < 2 then
      Inc(FQueueCount)
    else
    begin
      if Drawing then
      begin
        if FDrawDirty then
          SetupDraw;
        Draw(gpTriangle, A^, B^, C^, Empty);
      end;
      C := A;
      A := B;
      B := Target;
    end;
    Worker.CompleteVertex(Empty, FNativeBounds);
    Inc(Data, 3);
  end;
  // Count >= 3 always finishes with two retained vertices. The spare
  // slot is serialized as well and duplicates the most recent vertex.
  if A = @FQueue[2] then
    CopyVertex(FQueue[0], FQueue[1]);
  if A <> @FQueue[0] then
    CopyVertex(A^, FQueue[0]);
  if B = @FQueue[2] then
    CopyVertex(FQueue[2], FQueue[1])
  else
    CopyVertex(FQueue[1], FQueue[2]);
end;
{$ENDIF}

function TPS2GSRaster.WritePackedVertices(Data: PPS2Reg128; Count: Integer): Boolean;
begin
  Result := GsVertexQueue and FShadow and (FWorker <> nil) and
    (FAccelerator = nil) and (PrimLog = nil);
  if not Result then
    Exit;
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
  // Only detached input with space for the complete strip. Retain every
  // original 64-entry publication and the pending write cursor per draw.
  if ClutVectorEnabled and GsEmptyHints and (Count >= 3) and (Count <= $7FFF)
    and (Regs[GSRegPRIM] and 7 = 4) and (FQueueCount in [0..2]) and (WatchX < 0) and not FUncounted
    and (FWorker.FWrite - FWorker.FConsumedSeen + Count <= TPS2GSWorker.RingSize)
    and ((NativeUInt(Data) >= NativeUInt(Self) + NativeUInt(InstanceSize))
      or (NativeUInt(Data) + NativeUInt(Count) * 48 <= NativeUInt(Self))) then
  begin
    WritePackedStrip(Data, Count);
    Exit;
  end;
{$ENDIF}
  for var I := 1 to Count do
  begin
    Regs[GSRegST] := Data.Lo;
    FCurrent.S := SingleOf(Data.UW[0]);
    FCurrent.T := SingleOf(Data.UW[1]);
    FCurrent.Q := SingleOf(Data.UW[2]);
    var RGBA := UInt64(Data.UW[2]) shl 32;
    Inc(Data);
    FCurrent.R := Data.UW[0] and $FF;
    FCurrent.G := Data.UW[1] and $FF;
    FCurrent.B := Data.UW[2] and $FF;
    FCurrent.A := Data.UW[3] and $FF;
    Regs[GSRegRGBAQ] := RGBA or Cardinal(FCurrent.R or (FCurrent.G shl 8) or
        (FCurrent.B shl 16) or (FCurrent.A shl 24));
    Inc(Data);
    FCurrent.X := Data.UW[0] and $FFFF;
    FCurrent.Y := Data.UW[1] and $FFFF;
    FCurrent.Z := (Data.UW[2] shr 4) and $FFFFFF;
    FCurrent.F := (Data.UW[3] shr 4) and $FF;
    var Drawing := (Data.UW[3] and $8000) = 0;
    var Reg := GSRegXYZF2;
    if not Drawing then
      Reg := GSRegXYZF3;
    Regs[Reg] := Cardinal(FCurrent.X or (FCurrent.Y shl 16)) or
      (UInt64(FCurrent.Z) shl 32) or (UInt64(FCurrent.F) shl 56);
    Kick(Drawing);
    Inc(Data);
  end;
end;

procedure TPS2GSRaster.WriteRegister(Index: Integer; Value: UInt64);
begin
  Index := Index and $7F;
  // (Transfer data aside, the GS goes on after staged transfer writes.)
  if (FAccelerator <> nil) and (Index <> GSRegHWREG) and FAccelerator.Staging then
    FAccelerator.CommitStaged;
  if FWorker <> nil then
  begin
    if not GsVertexQueue
      or not (Index in [GSRegRGBAQ, GSRegST, GSRegUV, GSRegFOG, GSRegXYZF2, GSRegXYZ2, GSRegXYZF3, GSRegXYZ3]) then
      FWorker.PutRegister(Index, Value);
    if Index = GSRegHWREG then
      FXferAreaEntry := FWorker.Written;
  end;
  if PrimLog <> nil then
    LogRegister(Index, Value);
  // Queued transferred pixels go with the transfer registers they came with.
  if (FXferRunCount > 0) and ((Index = GSRegBITBLTBUF) or (Index = GSRegTRXPOS) or (Index = GSRegTRXREG)) then
    FlushTransfer;
  if Index in [GSRegBITBLTBUF, GSRegTRXPOS, GSRegTRXREG, GSRegTRXDIR] then
    FXferGPURevision := -1;
  if not (Index
    in [GSRegRGBAQ, GSRegST, GSRegUV, GSRegFOG, GSRegXYZF2, GSRegXYZ2, GSRegXYZF3, GSRegXYZ3, GSRegHWREG]) then
  begin
    // Repeated register writes still restart strips and reload palettes.
    // TEX2 also replaces fields of TEX0 even if TEX2 itself is unchanged.
    // PRIM also restarts the primitive queue below. With unchanged
    // attributes it leaves the decoded state and the palette intact.
    if (Index <> GSRegPRIM) or (Regs[Index] <> Value) then
      FScopedFresh := False;
    if (Regs[Index] <> Value) or (Index in [GSRegTEX2_1, GSRegTEX2_2]) then
      FDrawDirty := True;
  end;
  Regs[Index] := Value;
  case Index of
    GSRegPRIM:
      begin
        FQueueCount := 0;
        FStripIndex := 0;
      end;
    GSRegRGBAQ:
      begin
        FCurrent.R := Integer(Value and $FF);
        FCurrent.G := Integer((Value shr 8) and $FF);
        FCurrent.B := Integer((Value shr 16) and $FF);
        FCurrent.A := Integer((Value shr 24) and $FF);
        FCurrent.Q := SingleOf(Cardinal(Value shr 32));
      end;
    GSRegST:
      begin
        FCurrent.S := SingleOf(Cardinal(Value));
        FCurrent.T := SingleOf(Cardinal(Value shr 32));
      end;
    GSRegUV:
      begin
        FCurrent.U := Integer(Value and $3FFF);
        FCurrent.V := Integer((Value shr 16) and $3FFF);
      end;
    GSRegFOG:
      FCurrent.F := Integer((Value shr 56) and $FF);
    GSRegXYZF2, GSRegXYZF3:
      begin
        FCurrent.X := Integer(Value and $FFFF);
        FCurrent.Y := Integer((Value shr 16) and $FFFF);
        FCurrent.Z := Cardinal((Value shr 32) and $FFFFFF);
        FCurrent.F := Integer((Value shr 56) and $FF);
        Kick(Index = GSRegXYZF2);
      end;
    GSRegXYZ2, GSRegXYZ3:
      begin
        FCurrent.X := Integer(Value and $FFFF);
        FCurrent.Y := Integer((Value shr 16) and $FFFF);
        FCurrent.Z := Cardinal(Value shr 32);
        Kick(Index = GSRegXYZ2);
      end;
    GSRegTEX0_1, GSRegTEX0_2:
      LoadClut(Value);
    GSRegTEX2_1, GSRegTEX2_2:
      begin
      // TEX2 replaces the CLUT/format fields of TEX0.
        var T := GSRegTEX0_1 + (Index - GSRegTEX2_1);
        var Mask: UInt64 := (UInt64($3F) shl 20) or (UInt64($FFFFFFF) shl 37);
        Regs[T] := (Regs[T] and not Mask) or (Value and Mask);
        LoadClut(Regs[T]);
      end;
    GSRegTRXDIR:
      StartTransfer;
    GSRegHWREG:
      begin
        FeedWord(Cardinal(Value));
        FeedWord(Cardinal(Value shr 32));
      end;
    GSRegSIGNAL:
      begin
        var Mask := Value shr 32;
        SigLblId := (SigLblId and not Mask) or (Value and Mask and $FFFFFFFF);
        FSignal := True;
        if Assigned(FOnSignal) then
          FOnSignal();
      end;
    GSRegFINISH:
      if Assigned(FOnFinish) then
        FOnFinish()
      else
        SetFinish;
    GSRegLABEL:
      begin
        var Mask := (Value shr 32) shl 32;
        SigLblId := (SigLblId and not Mask) or ((Value shl 32) and Mask);
      end;
  end;
end;

{ Primitives }

procedure TPS2GSRaster.SetupDraw;
begin
  // (Only after registers other than a vertex's changed.)
  if not FDrawDirty then
    Exit;
  FDrawDirty := False;
  var Attr := Regs[GSRegPRIM];
  if (Regs[GSRegPRMODECONT] and 1) = 0 then
    Attr := (Attr and 7) or (Regs[GSRegPRMODE] and not UInt64(7));
  var D := Default(TPS2GSDraw);
  D.IIP := (Attr and $8) <> 0;
  D.TME := (Attr and $10) <> 0;
  D.FGE := (Attr and $20) <> 0;
  D.ABE := (Attr and $40) <> 0;
  D.FST := (Attr and $100) <> 0;
  D.Ctx := Integer((Attr shr 9) and 1);
  var C := D.Ctx;
  var Frame := Regs[GSRegFRAME_1 + C];
  D.FBP := Cardinal(Frame and $1FF) * 32;
  D.FBW := Cardinal((Frame shr 16) and $3F);
  D.FPSM := Cardinal((Frame shr 24) and $3F);
  D.FBMSK := Cardinal(Frame shr 32);
  var ZBuf := Regs[GSRegZBUF_1 + C];
  D.ZBP := Cardinal(ZBuf and $1FF) * 32;
  D.ZPSM := Cardinal((ZBuf shr 24) and $F) or $30;
  D.ZMSK := (ZBuf and (UInt64(1) shl 32)) <> 0;
  var Sc := Regs[GSRegSCISSOR_1 + C];
  D.SX0 := Integer(Sc and $7FF);
  D.SX1 := Integer((Sc shr 16) and $7FF);
  D.SY0 := Integer((Sc shr 32) and $7FF);
  D.SY1 := Integer((Sc shr 48) and $7FF);
  var Test := Regs[GSRegTEST_1 + C];
  D.ATE := (Test and 1) <> 0;
  D.ATST := Integer((Test shr 1) and 7);
  D.AREF := Integer((Test shr 4) and $FF);
  D.AFAIL := Integer((Test shr 12) and 3);
  D.DATE := (Test and $4000) <> 0;
  D.DATM := (Test and $8000) <> 0;
  D.ZTE := (Test and $10000) <> 0;
  D.ZTST := Integer((Test shr 17) and 3);
  if not D.ZTE then
  begin
    // Disabling the depth test also suppresses depth writes. The same
    // GS pages may be used for colour while ZBUF still points at them.
    D.ZTST := 1;
    D.ZMSK := True;
  end;
  var Alpha := Regs[GSRegALPHA_1 + C];
  D.BlendA := Integer(Alpha and 3);
  D.BlendB := Integer((Alpha shr 2) and 3);
  D.BlendC := Integer((Alpha shr 4) and 3);
  D.BlendD := Integer((Alpha shr 6) and 3);
  D.BlendFix := Integer((Alpha shr 32) and $FF);
  D.PABE := (Regs[GSRegPABE] and 1) <> 0;
  D.FBA := (Regs[GSRegFBA_1 + C] and 1) <> 0;
  D.ColClamp := (Regs[GSRegCOLCLAMP] and 1) <> 0;
  var Tex0 := Regs[GSRegTEX0_1 + C];
  D.TBP := Cardinal(Tex0 and $3FFF);
  D.TBW := Cardinal((Tex0 shr 14) and $3F);
  D.TPSM := Cardinal((Tex0 shr 20) and $3F);
  D.TW := Cardinal((Tex0 shr 26) and $F);
  D.TH := Cardinal((Tex0 shr 30) and $F);
  if D.TW > 10 then
    D.TW := 10;
  if D.TH > 10 then
    D.TH := 10;
  D.TCC := (Tex0 and (UInt64(1) shl 34)) <> 0;
  D.TFX := Integer((Tex0 shr 35) and 3);
  var Clamp := Regs[GSRegCLAMP_1 + C];
  D.WMS := Integer(Clamp and 3);
  D.WMT := Integer((Clamp shr 2) and 3);
  D.MINU := Integer((Clamp shr 4) and $3FF);
  D.MAXU := Integer((Clamp shr 14) and $3FF);
  D.MINV := Integer((Clamp shr 24) and $3FF);
  D.MAXV := Integer((Clamp shr 34) and $3FF);
  var Tex1 := Regs[GSRegTEX1_1 + C];
  D.Linear := (Tex1 and $20) <> 0;
  D.MMIN := Integer((Tex1 shr 6) and 7);
  if D.MMIN > 5 then
    D.MMIN := 5;
  D.MXL := Integer((Tex1 shr 2) and 7);
  if D.MXL > 6 then
    D.MXL := 6;
  D.LCM := (Tex1 and 1) <> 0;
  D.LShift := Integer((Tex1 shr 19) and 3);
  // K: signed, 4 fraction bits.
  var KRaw := Integer((Tex1 shr 32) and $FFF);
  if KRaw >= $800 then
    Dec(KRaw, $1000);
  D.K := KRaw / 16;
  D.UseLod := (D.MMIN >= 2) or ((D.MMIN = 1) <> D.Linear);
  D.LevelTBP[0] := D.TBP;
  D.LevelTBW[0] := D.TBW;
  var Mip1 := Regs[GSRegMIPTBP1_1 + C];
  var Mip2 := Regs[GSRegMIPTBP2_1 + C];
  for var L := 0 to 2 do
  begin
    D.LevelTBP[1 + L] := Cardinal((Mip1 shr (L * 20)) and $3FFF);
    D.LevelTBW[1 + L] := Cardinal((Mip1 shr (L * 20 + 14)) and $3F);
    D.LevelTBP[4 + L] := Cardinal((Mip2 shr (L * 20)) and $3FFF);
    D.LevelTBW[4 + L] := Cardinal((Mip2 shr (L * 20 + 14)) and $3F);
  end;
  var TexA := Regs[GSRegTEXA];
  D.TA0 := Integer(TexA and $FF);
  D.AEM := (TexA and $8000) <> 0;
  D.TA1 := Integer((TexA shr 32) and $FF);
  var FogCol := Regs[GSRegFOGCOL];
  D.FogR := Integer(FogCol and $FF);
  D.FogG := Integer((FogCol shr 8) and $FF);
  D.FogB := Integer((FogCol shr 16) and $FF);
  case D.ZPSM of
    PSMZ24:
      D.ZMax := $FFFFFF;
    PSMZ16, PSMZ16S:
      D.ZMax := $FFFF;
  else
    D.ZMax := $FFFFFFFF;
  end;
  D.FB16 := (D.FPSM = PSMCT16) or (D.FPSM = PSMCT16S) or (D.FPSM = PSMZ16) or (D.FPSM = PSMZ16S);
  D.FB24 := (D.FPSM = PSMCT24) or (D.FPSM = PSMZ24);
  D.DstRead :=
    D.DATE or (D.ABE and ((D.BlendA = 1) or (D.BlendB = 1) or (D.BlendC = 1) or (D.BlendD = 1))) or (D.FBMSK <> 0);
  D.Clut32 := Integer((Tex0 shr 51) and $F) = PSMCT32;
  if (D.TPSM = PSMT4) or (D.TPSM = PSMT4HL) or (D.TPSM = PSMT4HH) then
    D.ClutOffset := Integer((Tex0 shr 56) and $1F) * 16;
  FScopedFresh := False;
  FD := D;
end;

function TPS2GSRaster.VertexOffset: UInt64;
begin
  var Attr := Regs[GSRegPRIM];
  if (Regs[GSRegPRMODECONT] and 1) = 0 then
    Attr := Regs[GSRegPRMODE];
  Result := Regs[GSRegXYOFFSET_1 + Integer((Attr shr 9) and 1)];
end;

procedure TPS2GSRaster.StripVertex(const Vertex: TPS2GSVertex; DrawingKick, EmptyNative: Boolean; Off: UInt64);
begin
  // Only the worker rotates slots. The front keeps the serialized order.
  var Next := FStripIndex + FQueueCount;
  if Next >= 3 then
    Dec(Next, 3);
  var Target: ^TPS2GSVertex := @FQueue[Next];
  CopyVertex(Vertex, Target^);
  Target.X := Vertex.X - Integer(Off and $FFFF);
  Target.Y := Vertex.Y - Integer((Off shr 32) and $FFFF);
  if FQueueCount < 2 then
    Inc(FQueueCount)
  else
  begin
    var First := FStripIndex;
    Inc(FStripIndex);
    if FStripIndex = 3 then
      FStripIndex := 0;
    if DrawingKick then
    begin
      // A clipped strip still advances the queue. No draw state is
      // needed until a subsequent primitive can reach the renderer.
      if (FNativeBounds = High(UInt64)) and FastHLEFront and FHLE and (FHLEResolution = 1)
        and (FAccelerator <> nil) and (PrimLog = nil) and (WatchX < 0) then
      begin
        Inc(FPrimitives);
        FRoute := rtNone;
        NoteRoute;
        Exit;
      end;
      if FDrawDirty then
        SetupDraw;
      Draw(gpTriangle, FQueue[First], FQueue[FStripIndex], Target^, EmptyNative);
    end;
  end;
end;

procedure TPS2GSRaster.Kick(DrawingKick: Boolean; EmptyNative: Boolean);
begin
  var Queued := (FWorker <> nil) and GsVertexQueue;
  if Queued then
  begin
    EmptyNative := False;
    FNativeBounds := 0;
    FWorker.PutVertex(FCurrent, DrawingKick);
  end;
  var Off := VertexOffset;
  var Prim := Integer(Regs[GSRegPRIM] and 7);
  var V: TPS2GSVertex;
  if (Prim = 4) and FUncounted then
  begin
    StripVertex(FCurrent, DrawingKick, EmptyNative, Off);
    Exit;
  end;
  if Prim = 4 then
  begin
    var Dest: ^TPS2GSVertex;
    Dest := @FQueue[FQueueCount];
    CopyVertex(FCurrent, Dest^);
    Dest.X := FCurrent.X - Integer(Off and $FFFF);
    Dest.Y := FCurrent.Y - Integer((Off shr 32) and $FFFF);
  end
  else
  begin
    CopyVertex(FCurrent, V);
    V.X := FCurrent.X - Integer(Off and $FFFF);
    V.Y := FCurrent.Y - Integer((Off shr 32) and $FFFF);
  end;
  case Prim of
    0:
      begin
        if DrawingKick then
        begin
          SetupDraw;
          Draw(gpPoint, V, V, V, EmptyNative);
        end;
      end;
    1, 6:
      begin
        CopyVertex(V, FQueue[FQueueCount]);
        Inc(FQueueCount);
        if FQueueCount = 2 then
        begin
          FQueueCount := 0;
          if DrawingKick then
          begin
            SetupDraw;
            if Prim = 1 then
              Draw(gpLine, FQueue[0], FQueue[1], FQueue[1], EmptyNative)
            else
              Draw(gpSprite, FQueue[0], FQueue[1], FQueue[1], EmptyNative);
          end;
        end;
      end;
    2:
      begin
        CopyVertex(V, FQueue[FQueueCount]);
        Inc(FQueueCount);
        if FQueueCount = 2 then
        begin
          if DrawingKick then
          begin
            SetupDraw;
            Draw(gpLine, FQueue[0], FQueue[1], FQueue[1], EmptyNative);
          end;
          CopyVertex(FQueue[1], FQueue[0]);
          FQueueCount := 1;
        end;
      end;
    3:
      begin
        CopyVertex(V, FQueue[FQueueCount]);
        Inc(FQueueCount);
        if FQueueCount = 3 then
        begin
          FQueueCount := 0;
          if DrawingKick then
          begin
            SetupDraw;
            Draw(gpTriangle, FQueue[0], FQueue[1], FQueue[2], EmptyNative);
          end;
        end;
      end;
    4:
      begin
        Inc(FQueueCount);
        if FQueueCount = 3 then
        begin
          if DrawingKick then
          begin
            SetupDraw;
            Draw(gpTriangle, FQueue[0], FQueue[1], FQueue[2], EmptyNative);
          end;
          CopyVertex(FQueue[1], FQueue[0]);
          CopyVertex(FQueue[2], FQueue[1]);
          FQueueCount := 2;
        end;
      end;
    5:
      begin
        CopyVertex(V, FQueue[FQueueCount]);
        Inc(FQueueCount);
        if FQueueCount = 3 then
        begin
          if DrawingKick then
          begin
            SetupDraw;
            Draw(gpTriangle, FQueue[0], FQueue[1], FQueue[2], EmptyNative);
          end;
          CopyVertex(FQueue[2], FQueue[1]);
          FQueueCount := 2;
        end;
      end;
  end;
  if Queued and GsEmptyHints then
    FWorker.CompleteVertex(EmptyNative, FNativeBounds);
end;

{ TPS2GSDrawer }

constructor TPS2GSDrawer.Create(Owner: TPS2GSRaster; Band, BandCount: Integer; CountOnly: Boolean);
begin
  inherited Create;
  FOwner := Owner;
  FMemory := Owner.FMemory;
  FBand := Band;
  FBandCount := BandCount;
  FCountOnly := CountOnly;
end;

// An in-place textured triangle can sample pixels already covered by
// earlier scanlines. Keep the pre-draw contents of the destination pages
// so the filter does not feed its own output back across the whole screen.
// Only these pages belong to this draw. Other pages can be in flight.
procedure TPS2GSDrawer.CaptureFeedback(X0, Y0, X1, Y1: Integer);
begin
  if FFeedbackCopy = nil then
    SetLength(FFeedbackCopy, PS2GSMemorySize div SizeOf(Cardinal));
  FillChar(FFeedbackPages, SizeOf(FFeedbackPages), 0);
  AddRectPages(FFeedbackPages, FD.FBP, FD.FBW, FD.FPSM, X0, Y0, X1, Y1);
  for var I := 0 to High(FFeedbackPages) do
    if FFeedbackPages[I] <> 0 then
      for var J := 0 to 31 do
        if (FFeedbackPages[I] and (Cardinal(1) shl J)) <> 0 then
        begin
          var Page := I * 32 + J;
          Move(FMemory.Data[Page * 8192], FFeedbackCopy[Page * 2048], 8192);
        end;
  FReadFeedback := True;
end;

function TPS2GSDrawer.InBand(Y: Integer): Boolean;
begin
  Result := (FBandCount <= 1) or ((Cardinal(Y) shr 3) mod Cardinal(FBandCount) = Cardinal(FBand));
end;

procedure TPS2GSDrawer.Draw(const Command: TPS2GSCommand; AlreadyOffered: Boolean);
begin
  FD := Command.D;
  FReadFeedback := False;
  FWatch := (FOwner.WatchX >= 0) and (FOwner.PrimLog <> nil);
  if not FCountOnly then
  begin
    FFrameAddr.Init(Integer(FD.FPSM), FD.FBP, FD.FBW);
    FDepthAddr.Init(Integer(FD.ZPSM), FD.ZBP, FD.FBW);
    FLevelsReady := 0;
  end;
  if Command.Clut < 0 then
    FClut := @FOwner.FClut[0]
  else
    FClut := @FOwner.FClutRing[Command.Clut][0];
  case Command.Kind of
    gpPoint:
      DrawPoint(Command.V[0]);
    gpLine:
      DrawLine(Command.V[0], Command.V[1]);
    gpTriangle:
      DrawTriangle(Command.V[0], Command.V[1], Command.V[2], AlreadyOffered);
    gpSprite:
      DrawSprite(Command.V[0], Command.V[1], AlreadyOffered);
  end;
end;

function TPS2GSDrawer.ClampCoord(C, Size, Mode, MinC, MaxC: Integer): Integer;
begin
  case Mode of
    0:
      Result := C and (Size - 1);
    1:
      if C < 0 then
        Result := 0
      else if C >= Size then
        Result := Size - 1
      else
        Result := C;
    2:
      if C < MinC then
        Result := MinC
      else if C > MaxC then
        Result := MaxC
      else
        Result := C;
  else
    Result := (C and MinC) or MaxC;
  end;
end;

function ExpandTexA(V: Cardinal; TA0, TA1: Integer; AEM: Boolean): Cardinal; inline;
begin
  // 16-bit RGBA5551 to 32-bit with TEXA alpha.
  Result := ((V and $1F) shl 3) or (((V shr 5) and $1F) shl 11) or (((V shr 10) and $1F) shl 19);
  var A: Integer;
  if (V and $8000) <> 0 then
    A := TA1
  else if AEM and ((V and $7FFF) = 0) then
    A := 0
  else
    A := TA0;
  Result := Result or (Cardinal(A) shl 24);
end;

// The texel at GS address Address (in the texture format's units).
function TPS2GSDrawer.TexelFrom(Address: Cardinal): Cardinal;
begin
  if FReadFeedback then
  begin
    var Page := Address shr 11;
    if (FFeedbackPages[Page shr 5] and (Cardinal(1) shl (Page and 31))) <> 0 then
      Exit(FFeedbackCopy[Address]);
  end;
  var Raw := FMemory.ReadAt(Integer(FD.TPSM), Address);
  case FD.TPSM of
    PSMCT32, PSMZ32:
      Result := Raw;
    PSMCT24, PSMZ24:
      begin
        var A := FD.TA0;
        if FD.AEM and ((Raw and $FFFFFF) = 0) then
          A := 0;
        Result := (Raw and $FFFFFF) or (Cardinal(A) shl 24);
      end;
    PSMCT16, PSMCT16S, PSMZ16, PSMZ16S:
      Result := ExpandTexA(Raw, FD.TA0, FD.TA1, FD.AEM);
  else
    begin
      // Palettized: CLUT entry.
      var Index := Integer(Raw) + FD.ClutOffset;
      if FD.Clut32 then
      begin
        Index := Index and 255;
        Result := Cardinal(FClut[Index]) or (Cardinal(FClut[Index + 256]) shl 16);
      end
      else
        Result := ExpandTexA(FClut[Index and 511], FD.TA0, FD.TA1, FD.AEM);
    end;
  end;
end;

function TPS2GSDrawer.TexelAt(const L: TPS2GSTexLevel; TU, TV: Integer): Cardinal;
begin
  Result := TexelFrom(L.Addr.Addr(Cardinal(TU), Cardinal(TV)));
end;

// LOD = log2(1/Q) * 2^L + K (GS User's Manual, texture mapping), or K
// alone with LCM.
function PixelLod(const D: TPS2GSDraw; Q: Single): Single;
begin
  if D.LCM then
    Exit(D.K);
  if Q < 0 then
    Q := -Q;
  if Q < 1E-30 then
    Q := 1E-30;
  Result := -Log2(Q) * (1 shl D.LShift) + D.K;
end;

procedure TPS2GSDrawer.SetLod(Q: Single);
begin
  FLod := PixelLod(FD, Q);
end;

// One texel of mipmap level Level (U, V in level-0 texels, 4 fraction
// bits), point sampled or bilinear.
procedure TPS2GSDrawer.PrepareLevel(Level: Integer);
begin
  var L: PPS2GSTexLevel := @FLevels[Level];
  L.Addr.Init(Integer(FD.TPSM), FD.LevelTBP[Level], FD.LevelTBW[Level]);
  L.W := Max(1, (1 shl FD.TW) shr Level);
  L.H := Max(1, (1 shl FD.TH) shr Level);
  L.MinU := FD.MINU shr Level;
  L.MaxU := FD.MAXU shr Level;
  L.MinV := FD.MINV shr Level;
  L.MaxV := FD.MAXV shr Level;
  if FD.WMS = 3 then
  begin
    L.MinU := FD.MINU;
    L.MaxU := FD.MAXU;
  end;
  if FD.WMT = 3 then
  begin
    L.MinV := FD.MINV;
    L.MaxV := FD.MAXV;
  end;
  FLevelsReady := FLevelsReady or (Cardinal(1) shl Level);
end;

function TPS2GSDrawer.SampleLevel(Level, U, V: Integer; Linear: Boolean): Cardinal;
begin
  if (FLevelsReady and (Cardinal(1) shl Level)) = 0 then
    PrepareLevel(Level);
  var L: PPS2GSTexLevel := @FLevels[Level];
  U := Integer(Sar(U, Level));
  V := Integer(Sar(V, Level));
  if not Linear then
  begin
    var TU := ClampCoord(Integer(Sar(U, 4)), L.W, FD.WMS, L.MinU, L.MaxU);
    var TV := ClampCoord(Integer(Sar(V, 4)), L.H, FD.WMT, L.MinV, L.MaxV);
    Exit(TexelAt(L^, TU, TV));
  end;
  var U0 := Integer(Sar(U - 8, 4));
  var V0 := Integer(Sar(V - 8, 4));
  var FU := Cardinal((U - 8) and 15);
  var FV := Cardinal((V - 8) and 15);
  var CU0 := ClampCoord(U0, L.W, FD.WMS, L.MinU, L.MaxU);
  var CV0 := ClampCoord(V0, L.H, FD.WMT, L.MinV, L.MaxV);
  var A := TexelAt(L^, CU0, CV0);
  // On a texel's centre (no fraction) the next column or row weighs nothing.
  if (FU or FV) = 0 then
    Exit(A);
  var B := A;
  var C := A;
  var D := A;
  if FU <> 0 then
  begin
    var CU1 := ClampCoord(U0 + 1, L.W, FD.WMS, L.MinU, L.MaxU);
    B := TexelAt(L^, CU1, CV0);
    if FV <> 0 then
    begin
      var CV1 := ClampCoord(V0 + 1, L.H, FD.WMT, L.MinV, L.MaxV);
      C := TexelAt(L^, CU0, CV1);
      D := TexelAt(L^, CU1, CV1);
    end;
  end
  else
  begin
    var CV1 := ClampCoord(V0 + 1, L.H, FD.WMT, L.MinV, L.MaxV);
    C := TexelAt(L^, CU0, CV1);
  end;
  // Two channels at a time (R and B, G and A): no channel's sum carries
  // past its 16 bits.
  var TopRB := (A and $00FF00FF) * (16 - FU) + (B and $00FF00FF) * FU;
  var BottomRB := (C and $00FF00FF) * (16 - FU) + (D and $00FF00FF) * FU;
  var TopGA := ((A shr 8) and $00FF00FF) * (16 - FU) + ((B shr 8) and $00FF00FF) * FU;
  var BottomGA := ((C shr 8) and $00FF00FF) * (16 - FU) + ((D shr 8) and $00FF00FF) * FU;
  Result := (((TopRB * (16 - FV) + BottomRB * FV) shr 8) and $00FF00FF) or
    ((((TopGA * (16 - FV) + BottomGA * FV) shr 8) and $00FF00FF) shl 8);
end;

// A negative LOD magnifies (MMAG); otherwise MMIN filters level 0 or picks
// mipmap levels up to MXL: the nearest one, or the two around the LOD
// blended by its fraction.
function TPS2GSDrawer.Texel(U, V: Integer): Cardinal;
begin
  if not FD.UseLod then
    Exit(SampleLevel(0, U, V, FD.Linear));
  var Lod := FLod;
  if Lod < 0 then
    Exit(SampleLevel(0, U, V, FD.Linear));
  var Bilinear := FD.MMIN in [1, 4, 5];
  if (FD.MMIN <= 1) or (FD.MXL = 0) then
    Exit(SampleLevel(0, U, V, Bilinear));
  if FD.MMIN in [2, 4] then
    Exit(SampleLevel(Min(Trunc(Lod + 0.5), FD.MXL), U, V, Bilinear));
  var L0 := Trunc(Lod);
  if L0 >= FD.MXL then
    Exit(SampleLevel(FD.MXL, U, V, Bilinear));
  var Frac := Round((Lod - L0) * 16);
  var A := SampleLevel(L0, U, V, Bilinear);
  if Frac <= 0 then
    Exit(A);
  var B := SampleLevel(L0 + 1, U, V, Bilinear);
  // Frac is 1..16; two channels at a time as in SampleLevel.
  var W := Cardinal(Frac);
  Result := ((((A and $00FF00FF) * (16 - W) + (B and $00FF00FF) * W) shr 4) and $00FF00FF) or
    ((((((A shr 8) and $00FF00FF) * (16 - W) + ((B shr 8) and $00FF00FF) * W) shr 4) and $00FF00FF) shl 8);
end;

// Whether Texel samples one level, for the LOD of the primitive (FLod): which
// one, and whether bilinear (as Texel decides).
function TPS2GSDrawer.SingleLevel(out Level: Integer; out Linear: Boolean): Boolean;
begin
  Result := True;
  Level := 0;
  Linear := FD.Linear;
  if not FD.UseLod then
    Exit;
  var Lod := FLod;
  if Lod < 0 then
    Exit;
  Linear := FD.MMIN in [1, 4, 5];
  if (FD.MMIN <= 1) or (FD.MXL = 0) then
    Exit;
  if FD.MMIN in [2, 4] then
  begin
    Level := Min(Trunc(Lod + 0.5), FD.MXL);
    Exit;
  end;
  var L0 := Trunc(Lod);
  if L0 >= FD.MXL then
  begin
    Level := FD.MXL;
    Exit;
  end;
  Level := L0;
  Result := Round((Lod - L0) * 16) <= 0;
end;

// The columns X0..X1 - 1 of a sprite sampling level Level, U by column in
// FSpriteU: the column parts of their texels' addresses, as SampleLevel
// finds the texels (TPS2GSAddressing.Addr: Base + (X div W + Y div H *
// Width) * page + Offsets[Y mod H, X mod W], all modulo the memory).
procedure TPS2GSDrawer.PrepareSprite(Level, X0, X1: Integer);
begin
  if (FLevelsReady and (Cardinal(1) shl Level)) = 0 then
    PrepareLevel(Level);
  var L: PPS2GSTexLevel := @FLevels[Level];
  FSpriteX0 := X0;
  FSpriteOffsets := L.Addr.Offsets;
  FSpriteMask := L.Addr.Mask;
  if Length(FSpriteColumns) < X1 - X0 then
    SetLength(FSpriteColumns, X1 - X0);
  for var X := X0 to X1 - 1 do
  begin
    var C: ^TPS2GSSpriteColumn := @FSpriteColumns[X - X0];
    var U := Integer(Sar(FSpriteU[X - X0], Level));
    var U0, U1: Integer;
    C.FU := 0;
    if FSpriteLinear then
    begin
      U0 := ClampCoord(Integer(Sar(U - 8, 4)), L.W, FD.WMS, L.MinU, L.MaxU);
      U1 := ClampCoord(Integer(Sar(U - 8, 4)) + 1, L.W, FD.WMS, L.MinU, L.MaxU);
      C.FU := Cardinal((U - 8) and 15);
    end
    else
    begin
      U0 := ClampCoord(Integer(Sar(U, 4)), L.W, FD.WMS, L.MinU, L.MaxU);
      U1 := U0;
    end;
    C.A0 := (Cardinal(U0) shr L.Addr.WShift) shl L.Addr.PageShift;
    C.O0 := Cardinal(U0) and L.Addr.WMask;
    C.A1 := (Cardinal(U1) shr L.Addr.WShift) shl L.Addr.PageShift;
    C.O1 := Cardinal(U1) and L.Addr.WMask;
  end;
end;

// A sprite row's parts of its texels' addresses (PrepareSprite), for its V.
procedure TPS2GSDrawer.PrepareSpriteRow(Level, V: Integer);
begin
  var L: PPS2GSTexLevel := @FLevels[Level];
  V := Integer(Sar(V, Level));
  var V0, V1: Integer;
  FRowFV := 0;
  if FSpriteLinear then
  begin
    V0 := ClampCoord(Integer(Sar(V - 8, 4)), L.H, FD.WMT, L.MinV, L.MaxV);
    V1 := ClampCoord(Integer(Sar(V - 8, 4)) + 1, L.H, FD.WMT, L.MinV, L.MaxV);
    FRowFV := Cardinal((V - 8) and 15);
  end
  else
  begin
    V0 := ClampCoord(Integer(Sar(V, 4)), L.H, FD.WMT, L.MinV, L.MaxV);
    V1 := V0;
  end;
  FRowA0 := L.Addr.Base + ((Cardinal(V0) shr L.Addr.HShift) * L.Addr.Width) shl L.Addr.PageShift;
  FRowO0 := (Cardinal(V0) and L.Addr.HMask) shl L.Addr.WShift;
  FRowA1 := L.Addr.Base + ((Cardinal(V1) shr L.Addr.HShift) * L.Addr.Width) shl L.Addr.PageShift;
  FRowO1 := (Cardinal(V1) and L.Addr.HMask) shl L.Addr.WShift;
end;

// The texel of sprite column I (from SpriteX0) in the current row, as
// SampleLevel takes it.
function TPS2GSDrawer.SpriteTexel(I: Integer): Cardinal;
begin
  var C: ^TPS2GSSpriteColumn := @FSpriteColumns[I];
  var A := TexelFrom((C.A0 + FRowA0 + FSpriteOffsets[FRowO0 + C.O0]) and FSpriteMask);
  if not FSpriteLinear then
    Exit(A);
  var FU := C.FU;
  var FV := FRowFV;
  if (FU or FV) = 0 then
    Exit(A);
  var B := A;
  var CC := A;
  var D := A;
  if FU <> 0 then
  begin
    B := TexelFrom((C.A1 + FRowA0 + FSpriteOffsets[FRowO0 + C.O1]) and FSpriteMask);
    if FV <> 0 then
    begin
      CC := TexelFrom((C.A0 + FRowA1 + FSpriteOffsets[FRowO1 + C.O0]) and FSpriteMask);
      D := TexelFrom((C.A1 + FRowA1 + FSpriteOffsets[FRowO1 + C.O1]) and FSpriteMask);
    end;
  end
  else
    CC := TexelFrom((C.A0 + FRowA1 + FSpriteOffsets[FRowO1 + C.O0]) and FSpriteMask);
  var TopRB := (A and $00FF00FF) * (16 - FU) + (B and $00FF00FF) * FU;
  var BottomRB := (CC and $00FF00FF) * (16 - FU) + (D and $00FF00FF) * FU;
  var TopGA := ((A shr 8) and $00FF00FF) * (16 - FU) + ((B shr 8) and $00FF00FF) * FU;
  var BottomGA := ((CC shr 8) and $00FF00FF) * (16 - FU) + ((D shr 8) and $00FF00FF) * FU;
  Result := (((TopRB * (16 - FV) + BottomRB * FV) shr 8) and $00FF00FF) or
    ((((TopGA * (16 - FV) + BottomGA * FV) shr 8) and $00FF00FF) shl 8);
end;

// ShadeSpriteRow where the colour is the texture function's (modulate or
// decal) alone and every pixel passing the depth test is written (as its
// steps leave the rest: the values of 0..255 the clamp keeps).
procedure TPS2GSDrawer.ShadeSpriteRowPlain(Y, X0, X1: Integer; Z: Cardinal; R0, G0, B0, A0: Integer);
begin
  var Data := PCardinal(FMemory.Data);
  if Z > FD.ZMax then
    Z := FD.ZMax;
  var ZTest := FD.ZTST;
  if ZTest = 0 then
    Exit;
  var ZKeep: Cardinal := 0;
  if FD.ZPSM = PSMZ24 then
    ZKeep := $FF000000;
  var WriteZ := not FD.ZMSK;
  var Modulate := FD.TFX = 0;
  var TCC := FD.TCC;
  var Linear := FSpriteLinear;
  var Offsets := FSpriteOffsets;
  var TexMask := FSpriteMask;
  var RowA0 := FRowA0;
  var RowA1 := FRowA1;
  var RowO0 := FRowO0;
  var RowO1 := FRowO1;
  var FV := FRowFV;
  var FRowA := FFrameAddr.Base + ((Cardinal(Y) shr FFrameAddr.HShift) * FFrameAddr.Width) shl FFrameAddr.PageShift;
  var FRowO := (Cardinal(Y) and FFrameAddr.HMask) shl FFrameAddr.WShift;
  var ZRowA := FDepthAddr.Base + ((Cardinal(Y) shr FDepthAddr.HShift) * FDepthAddr.Width) shl FDepthAddr.PageShift;
  var ZRowO := (Cardinal(Y) and FDepthAddr.HMask) shl FDepthAddr.WShift;
  var FOffsets := FFrameAddr.Offsets;
  var ZOffsets := FDepthAddr.Offsets;
  var FWShift := FFrameAddr.WShift;
  var FPageShift := FFrameAddr.PageShift;
  var FWMask := FFrameAddr.WMask;
  var FMask := FFrameAddr.Mask;
  var ZWShift := FDepthAddr.WShift;
  var ZPageShift := FDepthAddr.PageShift;
  var ZWMask := FDepthAddr.WMask;
  var ZMask := FDepthAddr.Mask;
  var C: ^TPS2GSSpriteColumn := @FSpriteColumns[X0 - FSpriteX0];
  for var X := X0 to X1 - 1 do
  begin
    var CX := Cardinal(X);
    var ZA := (ZRowA + (CX shr ZWShift) shl ZPageShift + ZOffsets[ZRowO + (CX and ZWMask)]) and ZMask;
    if ZTest <> 1 then
    begin
      var Old := Data[ZA] and not ZKeep;
      if (Z < Old) or ((ZTest = 3) and (Z = Old)) then
      begin
        Inc(C);
        Continue;
      end;
    end;
    var T := Data[(C.A0 + RowA0 + Offsets[RowO0 + C.O0]) and TexMask];
    if Linear and ((C.FU or FV) <> 0) then
    begin
      var FU := C.FU;
      var TB := T;
      var TC := T;
      var TD := T;
      if FU <> 0 then
      begin
        TB := Data[(C.A1 + RowA0 + Offsets[RowO0 + C.O1]) and TexMask];
        if FV <> 0 then
        begin
          TC := Data[(C.A0 + RowA1 + Offsets[RowO1 + C.O0]) and TexMask];
          TD := Data[(C.A1 + RowA1 + Offsets[RowO1 + C.O1]) and TexMask];
        end;
      end
      else
        TC := Data[(C.A0 + RowA1 + Offsets[RowO1 + C.O0]) and TexMask];
      var TopRB := (T and $00FF00FF) * (16 - FU) + (TB and $00FF00FF) * FU;
      var BottomRB := (TC and $00FF00FF) * (16 - FU) + (TD and $00FF00FF) * FU;
      var TopGA := ((T shr 8) and $00FF00FF) * (16 - FU) + ((TB shr 8) and $00FF00FF) * FU;
      var BottomGA := ((TC shr 8) and $00FF00FF) * (16 - FU) + ((TD shr 8) and $00FF00FF) * FU;
      T := (((TopRB * (16 - FV) + BottomRB * FV) shr 8) and $00FF00FF) or
        ((((TopGA * (16 - FV) + BottomGA * FV) shr 8) and $00FF00FF) shl 8);
    end;
    var R, G, B, A: Integer;
    A := A0;
    if Modulate then
    begin
      R := (R0 * Integer(T and $FF)) shr 7;
      G := (G0 * Integer((T shr 8) and $FF)) shr 7;
      B := (B0 * Integer((T shr 16) and $FF)) shr 7;
      if TCC then
        A := (A0 * Integer(T shr 24)) shr 7;
      if R > 255 then
        R := 255;
      if G > 255 then
        G := 255;
      if B > 255 then
        B := 255;
      if A > 255 then
        A := 255;
    end
    else
    begin
      R := Integer(T and $FF);
      G := Integer((T shr 8) and $FF);
      B := Integer((T shr 16) and $FF);
      if TCC then
        A := Integer(T shr 24);
    end;
    var FA := (FRowA + (CX shr FWShift) shl FPageShift + FOffsets[FRowO + (CX and FWMask)]) and FMask;
    Data[FA] := Cardinal(R) or (Cardinal(G) shl 8) or (Cardinal(B) shl 16) or (Cardinal(A and $FF) shl 24);
    if WriteZ then
      Data[ZA] := (Data[ZA] and ZKeep) or (Z and not ZKeep);
    Inc(C);
  end;
end;

// One channel of the blend (A - B) * C / 128 + D; A, B and D select the
// source colour S (0), the destination colour D (1) or zero.
function BlendTerm(SelA, S, D, SelB, C, SelD: Integer): Integer; inline;
begin
  var VA := 0;
  if SelA = 0 then
    VA := S
  else if SelA = 1 then
    VA := D;
  var VB := 0;
  if SelB = 0 then
    VB := S
  else if SelB = 1 then
    VB := D;
  var VD := 0;
  if SelD = 0 then
    VD := S
  else if SelD = 1 then
    VD := D;
  Result := Integer(Sar((VA - VB) * C, 7)) + VD;
end;

// Whether a sprite taking its texels by parts (FSpriteFast) may be shaded a
// row at a time: 32-bit frame and texture, 32/24-bit depth, no diagnostics.
function TPS2GSDrawer.SpriteRowsFit: Boolean;
begin
  {$IFDEF GS_RACECHECK}
  Result := False;
  {$ELSE}
  Result := SpriteRows and not FAccelerating and not FWatch and (FD.FPSM = PSMCT32) and (FD.TPSM = PSMCT32) and
    ((FD.ZPSM = PSMZ32) or (FD.ZPSM = PSMZ24));
  {$ENDIF}
end;

// Shade for pixels X0..X1 - 1 of row Y of such a sprite (its texels by
// column and row parts, PrepareSpriteRow done), the same steps in the same
// order a pixel at a time (each may read the texel the one before wrote):
// the frame's and depth buffer's addresses from parts as the texels', the
// 32-bit reads and writes without the format's case.
procedure TPS2GSDrawer.ShadeSpriteRow(Y, X0, X1: Integer; Z: Cardinal; R0, G0, B0, A0, F: Integer);
var
  Mask: Cardinal;
begin
  // (Without an alpha test that can fail, fog, blending, destination alpha
  // test, mask or FBA: the plain loop.)
  if (not FD.ATE or (FD.ATST = 1)) and not FD.FGE and not FD.ABE and not FD.DATE and (FD.FBMSK = 0) and
    not FD.FBA and (FD.TFX <= 1) then
  begin
    ShadeSpriteRowPlain(Y, X0, X1, Z, R0, G0, B0, A0);
    Exit;
  end;
  var Data := PCardinal(FMemory.Data);
  if Z > FD.ZMax then
    Z := FD.ZMax;
  if FD.ZTST = 0 then
    Exit;
  var ZKeep: Cardinal := 0;
  if FD.ZPSM = PSMZ24 then
    ZKeep := $FF000000;
  // The rows' parts of the frame's and depth buffer's addresses.
  var FRowA := FFrameAddr.Base + ((Cardinal(Y) shr FFrameAddr.HShift) * FFrameAddr.Width) shl FFrameAddr.PageShift;
  var FRowO := (Cardinal(Y) and FFrameAddr.HMask) shl FFrameAddr.WShift;
  var ZRowA := FDepthAddr.Base + ((Cardinal(Y) shr FDepthAddr.HShift) * FDepthAddr.Width) shl FDepthAddr.PageShift;
  var ZRowO := (Cardinal(Y) and FDepthAddr.HMask) shl FDepthAddr.WShift;
  for var X := X0 to X1 - 1 do
  begin
    var R := R0;
    var G := G0;
    var B := B0;
    var A := A0;
    var CX := Cardinal(X);
    var ZA := (ZRowA + (CX shr FDepthAddr.WShift) shl FDepthAddr.PageShift +
      FDepthAddr.Offsets[ZRowO + (CX and FDepthAddr.WMask)]) and FDepthAddr.Mask;
    if FD.ZTST <> 1 then
    begin
      var Old := Data[ZA] and not ZKeep;
      if (FD.ZTST = 2) and (Z < Old) then
        Continue;
      if (FD.ZTST = 3) and (Z <= Old) then
        Continue;
    end;
    // SpriteTexel for 32-bit texels.
    var C: ^TPS2GSSpriteColumn := @FSpriteColumns[X - FSpriteX0];
    var T := Data[(C.A0 + FRowA0 + FSpriteOffsets[FRowO0 + C.O0]) and FSpriteMask];
    if FSpriteLinear and ((C.FU or FRowFV) <> 0) then
    begin
      var FU := C.FU;
      var FV := FRowFV;
      var TB := T;
      var TC := T;
      var TD := T;
      if FU <> 0 then
      begin
        TB := Data[(C.A1 + FRowA0 + FSpriteOffsets[FRowO0 + C.O1]) and FSpriteMask];
        if FV <> 0 then
        begin
          TC := Data[(C.A0 + FRowA1 + FSpriteOffsets[FRowO1 + C.O0]) and FSpriteMask];
          TD := Data[(C.A1 + FRowA1 + FSpriteOffsets[FRowO1 + C.O1]) and FSpriteMask];
        end;
      end
      else
        TC := Data[(C.A0 + FRowA1 + FSpriteOffsets[FRowO1 + C.O0]) and FSpriteMask];
      var TopRB := (T and $00FF00FF) * (16 - FU) + (TB and $00FF00FF) * FU;
      var BottomRB := (TC and $00FF00FF) * (16 - FU) + (TD and $00FF00FF) * FU;
      var TopGA := ((T shr 8) and $00FF00FF) * (16 - FU) + ((TB shr 8) and $00FF00FF) * FU;
      var BottomGA := ((TC shr 8) and $00FF00FF) * (16 - FU) + ((TD shr 8) and $00FF00FF) * FU;
      T := (((TopRB * (16 - FV) + BottomRB * FV) shr 8) and $00FF00FF) or
        ((((TopGA * (16 - FV) + BottomGA * FV) shr 8) and $00FF00FF) shl 8);
    end;
    var TR := Integer(T and $FF);
    var TG := Integer((T shr 8) and $FF);
    var TBl := Integer((T shr 16) and $FF);
    var TA := Integer(T shr 24);
    case FD.TFX of
      0:
        begin
          R := (R * TR) shr 7;
          G := (G * TG) shr 7;
          B := (B * TBl) shr 7;
          if FD.TCC then
            A := (A * TA) shr 7;
        end;
      1:
        begin
          R := TR;
          G := TG;
          B := TBl;
          if FD.TCC then
            A := TA;
        end;
      2, 3:
        begin
          R := ((R * TR) shr 7) + A;
          G := ((G * TG) shr 7) + A;
          B := ((B * TBl) shr 7) + A;
          if FD.TCC then
          begin
            if FD.TFX = 2 then
              A := TA + A
            else
              A := TA;
          end;
        end;
    end;
    if R > 255 then
      R := 255;
    if G > 255 then
      G := 255;
    if B > 255 then
      B := 255;
    if A > 255 then
      A := 255;
    if FD.FGE then
    begin
      R := (F * R + (255 - F) * FD.FogR) shr 8;
      G := (F * G + (255 - F) * FD.FogG) shr 8;
      B := (F * B + (255 - F) * FD.FogB) shr 8;
    end;
    var WriteFB := True;
    var WriteZ := not FD.ZMSK;
    var WriteAlpha := True;
    if FD.ATE then
    begin
      var Pass: Boolean;
      case FD.ATST of
        0:
          Pass := False;
        1:
          Pass := True;
        2:
          Pass := A < FD.AREF;
        3:
          Pass := A <= FD.AREF;
        4:
          Pass := A = FD.AREF;
        5:
          Pass := A >= FD.AREF;
        6:
          Pass := A > FD.AREF;
      else
        Pass := A <> FD.AREF;
      end;
      if not Pass then
        case FD.AFAIL of
          0:
            Continue;
          1:
            WriteZ := False;
          2:
            WriteFB := False;
        else
          begin
            WriteZ := False;
            WriteAlpha := False;
          end;
        end;
    end;
    var FA := (FRowA + (CX shr FFrameAddr.WShift) shl FFrameAddr.PageShift +
      FFrameAddr.Offsets[FRowO + (CX and FFrameAddr.WMask)]) and FFrameAddr.Mask;
    var Dst: Cardinal := 0;
    if FD.DstRead or not WriteAlpha then
      Dst := Data[FA];
    if FD.DATE and (((Dst shr 31) <> 0) <> FD.DATM) then
      Continue;
    if FD.ABE and (not FD.PABE or (A >= 128)) then
    begin
      var DR := Integer(Dst and $FF);
      var DG := Integer((Dst shr 8) and $FF);
      var DB := Integer((Dst shr 16) and $FF);
      var CC: Integer;
      case FD.BlendC of
        0:
          CC := A;
        1:
          CC := Integer(Dst shr 24);
      else
        CC := FD.BlendFix;
      end;
      var NR := BlendTerm(FD.BlendA, R, DR, FD.BlendB, CC, FD.BlendD);
      var NG := BlendTerm(FD.BlendA, G, DG, FD.BlendB, CC, FD.BlendD);
      B := BlendTerm(FD.BlendA, B, DB, FD.BlendB, CC, FD.BlendD);
      R := NR;
      G := NG;
    end;
    if FD.ColClamp then
    begin
      R := Clamp255(R);
      G := Clamp255(G);
      B := Clamp255(B);
    end
    else
    begin
      R := R and $FF;
      G := G and $FF;
      B := B and $FF;
    end;
    if FD.FBA then
      A := A or $80;
    if WriteFB then
    begin
      var Color := Cardinal(R) or (Cardinal(G) shl 8) or (Cardinal(B) shl 16) or (Cardinal(A and $FF) shl 24);
      Mask := FD.FBMSK;
      if not WriteAlpha then
        Mask := Mask or $FF000000;
      if Mask <> 0 then
        Color := (Color and not Mask) or (Dst and Mask);
      Data[FA] := Color;
    end;
    if WriteZ and WriteFB or (WriteZ and (FD.AFAIL = 2)) then
      Data[ZA] := (Data[ZA] and ZKeep) or (Z and not ZKeep);
  end;
end;

procedure TPS2GSDrawer.Pixel(X, Y: Integer; Z: Cardinal; R, G, B, A, F: Integer; U, V: Integer);
begin
  if (X < FD.SX0) or (X > FD.SX1) or (Y < FD.SY0) or (Y > FD.SY1) then
    Exit;
  Inc(FPixels);
  if FCountOnly then
    Exit;
  Shade(X, Y, Z, R, G, B, A, F, U, V);
end;

// A pixel inside the scissor, counted already.
procedure TPS2GSDrawer.Shade(X, Y: Integer; Z: Cardinal; R, G, B, A, F: Integer; U, V: Integer);
var
  Mask: Cardinal;
begin
  if FAccelerating then
  begin
    FOwner.FAccelerator.Fragment(X, Y, Z, R, G, B, A, F, U, V, FLod);
    Exit;
  end;
  // A failed depth test cannot write either colour or depth, regardless
  // of the texture/alpha test. Reject it before expensive texture reads.
  // Coverage counters above still include every scissored pixel (GS timing).
  if Z > FD.ZMax then
    Z := FD.ZMax;
  var ZA: Cardinal := 0;
  if FD.ZTST <> 1 then
  begin
    if FD.ZTST = 0 then
      Exit;
    ZA := FDepthAddr.Addr(Cardinal(X), Cardinal(Y));
    if not FZPassed then
    begin
      var Old := FMemory.ReadAt(Integer(FD.ZPSM), ZA);
      if (FD.ZTST = 2) and (Z < Old) then
        Exit;
      if (FD.ZTST = 3) and (Z <= Old) then
        Exit;
    end;
  end;
  if FD.TME then
  begin
    var T: Cardinal;
    if FSpriteFast then
      T := SpriteTexel(X - FSpriteX0)
    else
      T := Texel(U, V);
    var TR := Integer(T and $FF);
    var TG := Integer((T shr 8) and $FF);
    var TB := Integer((T shr 16) and $FF);
    var TA := Integer(T shr 24);
    case FD.TFX of
      0:
        begin
          R := (R * TR) shr 7;
          G := (G * TG) shr 7;
          B := (B * TB) shr 7;
          if FD.TCC then
            A := (A * TA) shr 7;
        end;
      1:
        begin
          R := TR;
          G := TG;
          B := TB;
          if FD.TCC then
            A := TA;
        end;
      2, 3:
        begin
          R := ((R * TR) shr 7) + A;
          G := ((G * TG) shr 7) + A;
          B := ((B * TB) shr 7) + A;
          if FD.TCC then
          begin
            if FD.TFX = 2 then
              A := TA + A
            else
              A := TA;
          end;
        end;
    end;
    if R > 255 then
      R := 255;
    if G > 255 then
      G := 255;
    if B > 255 then
      B := 255;
    if A > 255 then
      A := 255;
  end;
  if FD.FGE then
  begin
    R := (F * R + (255 - F) * FD.FogR) shr 8;
    G := (F * G + (255 - F) * FD.FogG) shr 8;
    B := (F * B + (255 - F) * FD.FogB) shr 8;
  end;
  var WriteFB := True;
  var WriteZ := not FD.ZMSK;
  var WriteAlpha := True;
  if FD.ATE then
  begin
    var Pass: Boolean;
    case FD.ATST of
      0:
        Pass := False;
      1:
        Pass := True;
      2:
        Pass := A < FD.AREF;
      3:
        Pass := A <= FD.AREF;
      4:
        Pass := A = FD.AREF;
      5:
        Pass := A >= FD.AREF;
      6:
        Pass := A > FD.AREF;
    else
      Pass := A <> FD.AREF;
    end;
    if not Pass then
      case FD.AFAIL of
        0:
          Exit;
        1:
          WriteZ := False;
        2:
          WriteFB := False;
      else
        begin
          WriteZ := False;
          WriteAlpha := False;
        end;
      end;
  end;
  // With an always-passing test, locate depth only when alpha permits a
  // write; a rejecting alpha test may have disabled it.
  if (FD.ZTST = 1) and WriteZ then
    ZA := FDepthAddr.Addr(Cardinal(X), Cardinal(Y));
  // Destination colour.
  var Dst: Cardinal := 0;
  var FA := FFrameAddr.Addr(Cardinal(X), Cardinal(Y));
  if FD.DstRead or not WriteAlpha then
  begin
    var Raw := FMemory.ReadAt(Integer(FD.FPSM), FA);
    if FD.FB16 then
      Dst := ((Raw and $1F) shl 3) or (((Raw shr 5) and $1F) shl 11) or (((Raw shr 10) and $1F) shl 19) or
        (((Raw shr 15) and 1) shl 31)
    else if FD.FB24 then
      Dst := (Raw and $FFFFFF) or $80000000
    else
      Dst := Raw;
  end;
  if FD.DATE then
  begin
    var Bit := (Dst shr 31) <> 0;
    if Bit <> FD.DATM then
      Exit;
  end;
  if FD.ABE and (not FD.PABE or (A >= 128)) then
  begin
    var DR := Integer(Dst and $FF);
    var DG := Integer((Dst shr 8) and $FF);
    var DB := Integer((Dst shr 16) and $FF);
    var CC: Integer;
    case FD.BlendC of
      0:
        CC := A;
      1:
        CC := Integer(Dst shr 24);
    else
      CC := FD.BlendFix;
    end;
    var NR := BlendTerm(FD.BlendA, R, DR, FD.BlendB, CC, FD.BlendD);
    var NG := BlendTerm(FD.BlendA, G, DG, FD.BlendB, CC, FD.BlendD);
    B := BlendTerm(FD.BlendA, B, DB, FD.BlendB, CC, FD.BlendD);
    R := NR;
    G := NG;
  end;
  if FD.ColClamp then
  begin
    R := Clamp255(R);
    G := Clamp255(G);
    B := Clamp255(B);
  end
  else
  begin
    R := R and $FF;
    G := G and $FF;
    B := B and $FF;
  end;
  if FD.FBA then
    A := A or $80;
  if FWatch and (X = FOwner.WatchX) and (Y = FOwner.WatchY) then
    LogWatch(X, Y, WriteFB, WriteZ and WriteFB or (WriteZ and (FD.AFAIL = 2)), R, G, B, A, Z);
  if WriteFB then
  begin
    var Color := Cardinal(R) or (Cardinal(G) shl 8) or (Cardinal(B) shl 16) or (Cardinal(A and $FF) shl 24);
    Mask := FD.FBMSK;
    if not WriteAlpha then
      Mask := Mask or $FF000000;
    if Mask <> 0 then
      Color := (Color and not Mask) or (Dst and Mask);
    if FD.FB16 then
      FMemory.WriteAt(Integer(FD.FPSM), FA, Color32To16(Color))
    else
      FMemory.WriteAt(Integer(FD.FPSM), FA, Color);
  end;
  if WriteZ and WriteFB or (WriteZ and (FD.AFAIL = 2)) then
    FMemory.WriteAt(Integer(FD.ZPSM), ZA, Z);
end;

// The diagnostics' lines are written apart, so that the drawing routines keep
// no string temporaries.
procedure TPS2GSRaster.LogRegister(Index: Integer; Value: UInt64);
begin
  if (PrimLog.Count < 200000) and (Index in [6, 7, $14, $15, $16, $17, $18, $19, $1C, $3B, $40, $41, $42, $43, $47, $48, $4C,
      $4D, $4E, $4F, $50, $51, $52, $53]) then
    PrimLog.Add(Format('reg %.2x = %.16x', [Index, Value]));
end;

procedure TPS2GSDrawer.LogWatch(X, Y: Integer; WriteFB, WriteZ: Boolean; R, G, B, A: Integer; Z: Cardinal);
begin
  FOwner.PrimLog.Add(Format('watch %d,%d fb=%s z=%s rgba=%d,%d,%d,%d zval=%x fbp=%x zbp=%x', [X, Y, BoolToStr(WriteFB, True),
        BoolToStr(WriteZ, True), R, G, B, A, Z, FD.FBP, FD.ZBP]));
end;

procedure TPS2GSDrawer.LogSprite(const V0, V1: TPS2GSVertex);
begin
  FOwner.PrimLog.Add(Format('sprite %d,%d-%d,%d uv=%d,%d-%d,%d st=%g,%g q=%g rgba=%d,%d,%d,%d tme=%s fst=%s abe=%s fbp=%x fbw=%d fpsm=%x msk=%x tbp=%x tbw=%d tpsm=%x tw=%d th=%d tcc=%s tfx=%d ate=%s atst=%d aref=%d afail=%d zte=%s ztst=%d blend=%d%d%d%d fix=%d z=%x zbp=%x zpsm=%x zmsk=%s',
      [V0.X div 16, V0.Y div 16, V1.X div 16, V1.Y div 16, V0.U div 16, V0.V div 16, V1.U div 16, V1.V div 16, V0.S, V0.T, V0.Q,
        V1.R, V1.G, V1.B, V1.A, BoolToStr(FD.TME, True), BoolToStr(FD.FST, True), BoolToStr(FD.ABE, True), FD.FBP, FD.FBW, FD.FPSM,
        FD.FBMSK, FD.TBP, FD.TBW, FD.TPSM, FD.TW, FD.TH, BoolToStr(FD.TCC, True), FD.TFX, BoolToStr(FD.ATE, True), FD.ATST, FD.AREF,
        FD.AFAIL, BoolToStr(FD.ZTE, True), FD.ZTST, FD.BlendA, FD.BlendB, FD.BlendC, FD.BlendD, FD.BlendFix, V1.Z, FD.ZBP, FD.ZPSM,
        BoolToStr(FD.ZMSK, True)]));
end;

procedure TPS2GSDrawer.LogTriangle(const V0, V1, V2: TPS2GSVertex);
begin
  FOwner.PrimLog.Add(Format('tri %d,%d %d,%d %d,%d uv=%d,%d %d,%d st=%g,%g,%g q=%g rgba=%d,%d,%d,%d tme=%s fge=%s fog=%d,%d,%d z=%x,%x,%x fst=%s abe=%s fbp=%x fbw=%d fpsm=%x tbp=%x tbw=%d tpsm=%x tw=%d th=%d tcc=%s tfx=%d ate=%s atst=%d aref=%d zte=%s ztst=%d blend=%d%d%d%d fix=%d iip=%s',
      [V0.X div 16, V0.Y div 16, V1.X div 16, V1.Y div 16, V2.X div 16, V2.Y div 16, V0.U div 16, V0.V div 16, V2.U div 16, V2.V div 16,
        V0.S, V0.T, V2.S, V0.Q, V0.R, V0.G, V0.B, V0.A, BoolToStr(FD.TME, True), BoolToStr(FD.FGE, True), V0.F, V1.F, V2.F, V0.Z, V1.Z, V2.Z,
        BoolToStr(FD.FST, True), BoolToStr(FD.ABE, True), FD.FBP, FD.FBW, FD.FPSM,
        FD.TBP, FD.TBW, FD.TPSM, FD.TW, FD.TH, BoolToStr(FD.TCC, True), FD.TFX, BoolToStr(FD.ATE, True), FD.ATST, FD.AREF,
        BoolToStr(FD.ZTE, True), FD.ZTST, FD.BlendA, FD.BlendB, FD.BlendC, FD.BlendD, FD.BlendFix, BoolToStr(FD.IIP, True)]));
end;

procedure TPS2GSRaster.CheckPrimLogBreak;
begin
  PrimLogBreak := 0;
  if Assigned(OnPrimLogBreak) then
    OnPrimLogBreak();
end;

procedure TPS2GSDrawer.DrawPoint(const V: TPS2GSVertex);
begin
  if FD.UseLod then
    if FD.FST then
      SetLod(1)
    else
      SetLod(V.Q);
  var U := V.U;
  var TV := V.V;
  if FD.TME and not FD.FST then
  begin
    var Q := V.Q;
    if Q = 0 then
      Q := 1;
    U := TexCoord(V.S / Q * (1 shl FD.TW) * 16);
    TV := TexCoord(V.T / Q * (1 shl FD.TH) * 16);
  end;
  var Y := Integer(Sar(V.Y + 8, 4));
  if InBand(Y) then
    Pixel(Integer(Sar(V.X + 8, 4)), Y, V.Z, V.R, V.G, V.B, V.A, V.F, U, TV);
end;

procedure TPS2GSDrawer.DrawLine(const V0, V1: TPS2GSVertex);
begin
  if FD.UseLod then
    if FD.FST then
      SetLod(1)
    else
      SetLod(V1.Q);
  var DX := V1.X - V0.X;
  var DY := V1.Y - V0.Y;
  var Steps := Max(Abs(DX), Abs(DY)) shr 4;
  // Lines longer than the 2048x2048 drawing space come from garbage vertices.
  if Steps > 4096 then
    Exit;
  if Steps = 0 then
    Steps := 1;
  for var K := 0 to Steps do
  begin
    var T := K / Steps;
    var X := Integer(EnsureRange((Int64(V0.X) + Round(DX * T) + 8) div 16, -1, 4096));
    var Y := Integer(EnsureRange((Int64(V0.Y) + Round(DY * T) + 8) div 16, -1, 4096));
    if not InBand(Y) then
      Continue;
    var R := V1.R;
    var G := V1.G;
    var B := V1.B;
    var A := V1.A;
    if FD.IIP then
    begin
      R := V0.R + Round((V1.R - V0.R) * T);
      G := V0.G + Round((V1.G - V0.G) * T);
      B := V0.B + Round((V1.B - V0.B) * T);
      A := V0.A + Round((V1.A - V0.A) * T);
    end;
    var Z := Cardinal(EnsureRange(Round(V0.Z + (Double(V1.Z) - V0.Z) * T), 0, Int64($FFFFFFFF)));
    var F := V0.F + Round((V1.F - V0.F) * T);
    var U := V0.U + Round((V1.U - V0.U) * T);
    var TV := V0.V + Round((V1.V - V0.V) * T);
    if FD.TME and not FD.FST then
    begin
      var S := V0.S + (V1.S - V0.S) * T;
      var TT := V0.T + (V1.T - V0.T) * T;
      var Q := V0.Q + (V1.Q - V0.Q) * T;
      if Q = 0 then
        Q := 1;
      U := TexCoord(S / Q * (1 shl FD.TW) * 16);
      TV := TexCoord(TT / Q * (1 shl FD.TH) * 16);
    end;
    Pixel(X, Y, Z, EnsureRange(R, 0, 255), EnsureRange(G, 0, 255), EnsureRange(B, 0, 255), EnsureRange(A, 0, 255),
      EnsureRange(F, 0, 255), U, TV);
  end;
end;

procedure TPS2GSDrawer.DrawSprite(const V0, V1: TPS2GSVertex; AlreadyOffered: Boolean);
begin
  if not FCountOnly and FD.UseLod then
    if FD.FST then
      SetLod(1)
    else
      SetLod(V1.Q);
  if (FOwner.PrimLogBreak > 0) and (FOwner.PrimLog <> nil) and (FOwner.PrimLog.Count >= FOwner.PrimLogBreak) then
    FOwner.CheckPrimLogBreak;
  if (FOwner.PrimLog <> nil) and (FOwner.PrimLog.Count < 200000) then
    LogSprite(V0, V1);
  var X0 := V0.X;
  var X1 := V1.X;
  var Y0 := V0.Y;
  var Y1 := V1.Y;
  var PX0, PY0, PX1, PY1: Integer;
  if not ClipSprite(FD, X0, Y0, X1, Y1, PX0, PY0, PX1, PY1) then
    Exit;
  if FCountOnly then
  begin
    Inc(FPixels, Int64(PX1 - PX0) * (PY1 - PY0));
    Exit;
  end;
  if not AlreadyOffered and (Self = FOwner.FDrawer) and (FOwner.FAccelerator <> nil) and
    (FOwner.PrimLog = nil) and (FOwner.WatchX < 0) then
    if FOwner.FAccelerator.Sprite(FD, V0, V1, PX0, PY0, PX1, PY1, FLod) then
    begin
      Inc(FPixels, Int64(PX1 - PX0) * (PY1 - PY0));
      Exit;
    end;
  if Self = FOwner.FDrawer then
  begin
    if FOwner.QueueFallback(Self) then
      Exit;

    if FOwner.FAccelerator <> nil then
      FOwner.Sync;
  end;
  // Texture coordinates along the edges (in 1/16 texels).
  var U0, U1, TV0, TV1: Double;
  if FD.FST then
  begin
    U0 := V0.U;
    U1 := V1.U;
    TV0 := V0.V;
    TV1 := V1.V;
  end
  else
  begin
    var Q0 := V0.Q;
    var Q1 := V1.Q;
    if Q0 = 0 then
      Q0 := 1;
    if Q1 = 0 then
      Q1 := 1;
    U0 := V0.S / Q0 * (1 shl FD.TW) * 16;
    U1 := V1.S / Q1 * (1 shl FD.TW) * 16;
    TV0 := V0.T / Q0 * (1 shl FD.TH) * 16;
    TV1 := V1.T / Q1 * (1 shl FD.TH) * 16;
  end;
  var DUDX := 0.0;
  if X1 <> X0 then
    DUDX := (U1 - U0) / (X1 - X0) * 16;
  var DVDY := 0.0;
  if Y1 <> Y0 then
    DVDY := (TV1 - TV0) / (Y1 - Y0) * 16;
  var ColumnsReady := False;
  var Level: Integer;
  try
    for var Y := PY0 to PY1 - 1 do
    begin
      if not InBand(Y) then
        Continue;
      var VV := TexCoord(TV0 + (Y * 16 - Y0) * DVDY / 16);
      if not ColumnsReady then
      begin
        // The columns' U, the same on every row.
        if Length(FSpriteU) < PX1 - PX0 then
          SetLength(FSpriteU, PX1 - PX0);
        var UStart := U0 + (PX0 * 16 - X0) * DUDX / 16;
        for var X := PX0 to PX1 - 1 do
          FSpriteU[X - PX0] := TexCoord(UStart + (X - PX0) * DUDX);
        // Their texels' addresses, where one level is sampled.
        FSpriteFast := FD.TME and SpriteTexels and SingleLevel(Level, FSpriteLinear);
        if FSpriteFast then
          PrepareSprite(Level, PX0, PX1);
        ColumnsReady := True;
      end;
      if FSpriteFast then
        PrepareSpriteRow(Level, VV);
      // All inside the scissor.
      Inc(FPixels, PX1 - PX0);
      if FSpriteFast and SpriteRowsFit then
        ShadeSpriteRow(Y, PX0, PX1, V1.Z, V1.R, V1.G, V1.B, V1.A, V1.F)
      else
        for var X := PX0 to PX1 - 1 do
          Shade(X, Y, V1.Z, V1.R, V1.G, V1.B, V1.A, V1.F, FSpriteU[X - PX0], VV);
    end;
  finally
    FSpriteFast := False;
  end;
end;

// Narrows [KL, KR] (steps from the row start) to where E + Step * K >= 0;
// False when no step qualifies.
function EdgeSpan(E, Step: Int64; var KL, KR: Int64): Boolean;
begin
  Result := True;
  if Step > 0 then
  begin
    // K >= ceil(-E / Step)
    var N := -E;
    var K: Int64;
    if N <= 0 then
      K := -((-N) div Step)
    else
      K := (N + Step - 1) div Step;
    if K > KL then
      KL := K;
  end
  else if Step < 0 then
  begin
    // K <= floor(E / -Step)
    var D := -Step;
    var K: Int64;
    if E >= 0 then
      K := E div D
    else
      K := -((-E + D - 1) div D);
    if K < KR then
      KR := K;
  end
  else if E < 0 then
    Result := False;
end;

// Floor division of N by D (D > 0), with its remainder in 0..D - 1.
procedure FloorDivMod(N, D: Int64; out Q, R: Int64); inline;
begin
  Q := N div D;
  R := N - Q * D;
  if R < 0 then
  begin
    Inc(R, D);
    Dec(Q);
  end;
end;

// An edge of TriangleCoverage: which bound it gives a row's span (1 the
// first pixel, -1 the last, 0 every pixel or none), floor(E / |Step|) as Q
// with remainder R, and their changes from row to row; E itself for a 0.
type
  TCoverageEdge = record
    Kind: Integer;
    Q, R, DQ, DR, D, E, DE: Int64;
  end;

procedure InitCoverageEdge(var C: TCoverageEdge; A, B, XA, YA, PX, PY: Int64);
begin
  var Bias: Int64 := 0;
  if not ((A > 0) or ((A = 0) and (B > 0))) then
    Bias := -1;
  C.E := A * (PX - XA) + B * (PY - YA) + Bias;
  C.DE := B * 16;
  var Step := A * 16;
  C.Kind := 0;
  if Step = 0 then
    Exit;
  if Step > 0 then
    C.Kind := 1
  else
    C.Kind := -1;
  C.D := Abs(Step);
  FloorDivMod(C.E, C.D, C.Q, C.R);
  FloorDivMod(C.DE, C.D, C.DQ, C.DR);
end;

// The pixels a triangle covers inside the scissor, as DrawTriangle counts
// them: each row's span from the edge functions as EdgeSpan narrows it
// (Step > 0: from -floor(E / Step); Step < 0: up to floor(E / -Step);
// Step = 0: all or none), the quotients stepped from row to row rather than
// divided again.
function TriangleCoverage(X0, Y0, X1, Y1, X2, Y2: Int64; SX0, SY0, SX1, SY1: Integer): Int64;
var
  C0, C1, C2: TCoverageEdge;
begin
  Result := 0;
  var Area := (X1 - X0) * (Y2 - Y0) - (X2 - X0) * (Y1 - Y0);
  if Area = 0 then
    Exit;
  var MinX := Sar(Min(X0, Min(X1, X2)) + 15, 4);
  var MaxX := Sar(Max(X0, Max(X1, X2)), 4);
  var MinY := Sar(Min(Y0, Min(Y1, Y2)) + 15, 4);
  var MaxY := Sar(Max(Y0, Max(Y1, Y2)), 4);
  if MinX < SX0 then
    MinX := SX0;
  if MinY < SY0 then
    MinY := SY0;
  if MaxX > SX1 then
    MaxX := SX1;
  if MaxY > SY1 then
    MaxY := SY1;
  if (MinX > MaxX) or (MinY > MaxY) then
    Exit;
  var Sign: Int64 := 1;
  if Area < 0 then
    Sign := -1;
  var PX := MinX * 16;
  var PY := MinY * 16;
  // Edge K: opposite vertex K, through the next two (as DrawTriangle).
  InitCoverageEdge(C0, (Y1 - Y2) * Sign, (X2 - X1) * Sign, X1, Y1, PX, PY);
  InitCoverageEdge(C1, (Y2 - Y0) * Sign, (X0 - X2) * Sign, X2, Y2, PX, PY);
  InitCoverageEdge(C2, (Y0 - Y1) * Sign, (X1 - X0) * Sign, X0, Y0, PX, PY);
  var Width := MaxX - MinX;
  var Q0 := C0.Q;
  var R0 := C0.R;
  var Q1 := C1.Q;
  var R1 := C1.R;
  var Q2 := C2.Q;
  var R2 := C2.R;
  var Rows := MaxY - MinY + 1;
  while Rows > 0 do
  begin
    var KL: Int64 := 0;
    var KR := Width;
    var Inside := True;
    case C0.Kind of
      1:
        if -Q0 > KL then
          KL := -Q0;
      -1:
        if Q0 < KR then
          KR := Q0;
    else
      if C0.E < 0 then
        Inside := False;
    end;
    case C1.Kind of
      1:
        if -Q1 > KL then
          KL := -Q1;
      -1:
        if Q1 < KR then
          KR := Q1;
    else
      if C1.E < 0 then
        Inside := False;
    end;
    case C2.Kind of
      1:
        if -Q2 > KL then
          KL := -Q2;
      -1:
        if Q2 < KR then
          KR := Q2;
    else
      if C2.E < 0 then
        Inside := False;
    end;
    if Inside and (KL <= KR) then
      Inc(Result, KR - KL + 1);
    if C0.Kind <> 0 then
    begin
      // (The carry without a branch: it follows the slope's fraction.)
      Inc(R0, C0.DR);
      var Carry0 := Int64(Ord(R0 >= C0.D));
      Inc(Q0, C0.DQ + Carry0);
      Dec(R0, C0.D and  - Carry0);
    end
    else
      Inc(C0.E, C0.DE);
    if C1.Kind <> 0 then
    begin
      // (The carry without a branch: it follows the slope's fraction.)
      Inc(R1, C1.DR);
      var Carry1 := Int64(Ord(R1 >= C1.D));
      Inc(Q1, C1.DQ + Carry1);
      Dec(R1, C1.D and  - Carry1);
    end
    else
      Inc(C1.E, C1.DE);
    if C2.Kind <> 0 then
    begin
      // (The carry without a branch: it follows the slope's fraction.)
      Inc(R2, C2.DR);
      var Carry2 := Int64(Ord(R2 >= C2.D));
      Inc(Q2, C2.DQ + Carry2);
      Dec(R2, C2.D and  - Carry2);
    end
    else
      Inc(C2.E, C2.DE);
    Dec(Rows);
  end;
end;
// The pixels a sprite covers inside the scissor, as DrawSprite counts them.

function SpriteCoverage(X0, Y0, X1, Y1: Integer; SX0, SY0, SX1, SY1: Integer): Int64;
begin
  var PX0 := Integer(Sar(Min(X0, X1) + 15, 4));
  var PX1 := Integer(Sar(Max(X0, X1) + 15, 4));
  var PY0 := Integer(Sar(Min(Y0, Y1) + 15, 4));
  var PY1 := Integer(Sar(Max(Y0, Y1) + 15, 4));
  if PX0 < SX0 then
    PX0 := SX0;
  if PY0 < SY0 then
    PY0 := SY0;
  if PX1 > SX1 + 1 then
    PX1 := SX1 + 1;
  if PY1 > SY1 + 1 then
    PY1 := SY1 + 1;
  if (PX0 >= PX1) or (PY0 >= PY1) then
    Exit(0);
  Result := Int64(PX1 - PX0) * (PY1 - PY0);
end;
// Pixels X0..X1 of row Y, all inside the triangle: E0 and E1 are the edge
// functions of vertices 0 and 1 at X0 (positive inside), stepping by Step0
// and Step1 per pixel.

procedure TPS2GSDrawer.FillTriangle(const T: TPS2GSTriangle; Y, X0, X1: Integer; E0, E1, Step0, Step1: Int64);
begin
  // All inside the scissor.
  Inc(FPixels, X1 - X0 + 1);
  for var X := X0 to X1 do
  begin
    var W0 := E0 * T.InvArea;
    var W1 := E1 * T.InvArea;
    var W2 := 1.0 - W0 - W1;
    // The depth goes through a Currency (in 1/10000, rounded as the host
    // rounds), as it always has; truncating that is its units div 10000
    // (an integer part cannot be reached by the rounding of the division).
    var Depth: Cardinal := 0;
    if T.NeedZ then
    begin
      var ZD: Currency := W0 * T.Z[0] + W1 * T.Z[1] + W2 * T.Z[2];
      if ZD < 0 then
        ZD := 0;
      if ZD > 4294967295.0 then
        ZD := 4294967295.0;
      Depth := Cardinal(PInt64(@ZD)^ div 10000);
    end;
    if T.EarlyZ then
    begin
      // Pixel's depth test, before working out the rest: a pixel failing
      // it is only counted.
      var Z := Depth;
      if Z > FD.ZMax then
        Z := FD.ZMax;
      var Old := FMemory.ReadAt(Integer(FD.ZPSM), FDepthAddr.Addr(Cardinal(X), Cardinal(Y)));
      if (Z < Old) or ((FD.ZTST = 3) and (Z = Old)) then
      begin
        Inc(E0, Step0);
        Inc(E1, Step1);
        Continue;
      end;
    end;
    var R := FastRound(W0 * T.R[0] + W1 * T.R[1] + W2 * T.R[2]);
    var G := FastRound(W0 * T.G[0] + W1 * T.G[1] + W2 * T.G[2]);
    var B := FastRound(W0 * T.B[0] + W1 * T.B[1] + W2 * T.B[2]);
    var A := FastRound(W0 * T.A[0] + W1 * T.A[1] + W2 * T.A[2]);
    var F := 0;
    if FD.FGE then
      F := FastRound(W0 * T.F[0] + W1 * T.F[1] + W2 * T.F[2]);
    var U, TV: Integer;
    if FD.TME then
    begin
      if FD.FST then
      begin
        var UD := W0 * T.U[0] + W1 * T.U[1] + W2 * T.U[2];
        var VD := W0 * T.V[0] + W1 * T.V[1] + W2 * T.V[2];
        U := TexCoordOf(UD);
        TV := TexCoordOf(VD);
      end
      else
      begin
        var Q := W0 * T.Q[0] + W1 * T.Q[1] + W2 * T.Q[2];
        if FD.UseLod then
          SetLod(Q);
        if Q = 0 then
          Q := 1;
        var UD := (W0 * T.S[0] + W1 * T.S[1] + W2 * T.S[2]) / Q * T.SW;
        var VD := (W0 * T.T[0] + W1 * T.T[1] + W2 * T.T[2]) / Q * T.TH;
        U := TexCoordOf(UD);
        TV := TexCoordOf(VD);
      end;
    end
    else
    begin
      U := 0;
      TV := 0;
    end;
    Shade(X, Y, Depth, Clamp255(R), Clamp255(G), Clamp255(B), Clamp255(A), Clamp255(F), U, TV);
    Inc(E0, Step0);
    Inc(E1, Step1);
  end;
end;

procedure TPS2GSDrawer.DrawTriangle(const V0, V1, V2: TPS2GSVertex; AlreadyOffered: Boolean);
begin
  // (A triangle the accelerator takes needs no LOD here: it is set after
  // the accelerator declines one.)
  var Offered :=
    not FCountOnly
    and (Self = FOwner.FDrawer)
    and (FOwner.FAccelerator <> nil)
    and (FOwner.PrimLog = nil)
    and (FOwner.WatchX < 0);
  if not FCountOnly and FD.UseLod and not Offered then
    if FD.FST then
      SetLod(1)
    else
      SetLod(V2.Q);
  if (FOwner.PrimLogBreak > 0) and (FOwner.PrimLog <> nil) and (FOwner.PrimLog.Count >= FOwner.PrimLogBreak) then
    FOwner.CheckPrimLogBreak;
  if (FOwner.PrimLog <> nil) and (FOwner.PrimLog.Count < 200000) then
    LogTriangle(V0, V1, V2);
  var X0 := Int64(V0.X);
  var Y0 := Int64(V0.Y);
  var X1 := Int64(V1.X);
  var Y1 := Int64(V1.Y);
  var X2 := Int64(V2.X);
  var Y2 := Int64(V2.Y);
  var Area := (X1 - X0) * (Y2 - Y0) - (X2 - X0) * (Y1 - Y0);
  if Area = 0 then
    Exit;
  // Bounding box in pixels (sample points at integer pixel coordinates).
  var MinX := Sar(Min(X0, Min(X1, X2)) + 15, 4);
  var MaxX := Sar(Max(X0, Max(X1, X2)), 4);
  var MinY := Sar(Min(Y0, Min(Y1, Y2)) + 15, 4);
  var MaxY := Sar(Max(Y0, Max(Y1, Y2)), 4);
  if not FCountOnly
    and (Self = FOwner.FDrawer)
    and (FOwner.FAccelerator <> nil)
    and (FOwner.FrameScale > 1)
    and (FOwner.PrimLog = nil)
    and (FOwner.WatchX < 0) then
  begin
    // Scaled triangles cover pixel cells even when no native samples lie inside.
    MinX := Sar(Min(X0, Min(X1, X2)) + 8, 4);
    MaxX := Sar(Max(X0, Max(X1, X2)) + 8, 4);
    MinY := Sar(Min(Y0, Min(Y1, Y2)) + 8, 4);
    MaxY := Sar(Max(Y0, Max(Y1, Y2)) + 8, 4);
  end;
  if MinX < FD.SX0 then
    MinX := FD.SX0;
  if MinY < FD.SY0 then
    MinY := FD.SY0;
  if MaxX > FD.SX1 then
    MaxX := FD.SX1;
  if MaxY > FD.SY1 then
    MaxY := FD.SY1;
  if (MinX > MaxX) or (MinY > MaxY) then
    Exit;
  var Sign: Int64 := 1;
  if Area < 0 then
    Sign := -1;
  // Edge functions E_i (opposite vertex i), positive inside (times Sign).
  // Top-left rule: an edge that is not top or left needs E > 0.
  var A0 := (Y1 - Y2) * Sign;
  var B0 := (X2 - X1) * Sign;
  var A1 := (Y2 - Y0) * Sign;
  var B1 := (X0 - X2) * Sign;
  var A2 := (Y0 - Y1) * Sign;
  var B2 := (X1 - X0) * Sign;
  var Bias0: Int64 := 0;
  var Bias1: Int64 := 0;
  var Bias2: Int64 := 0;
  if not ((A0 > 0) or ((A0 = 0) and (B0 > 0))) then
    Bias0 := -1;
  if not ((A1 > 0) or ((A1 = 0) and (B1 > 0))) then
    Bias1 := -1;
  if not ((A2 > 0) or ((A2 = 0) and (B2 > 0))) then
    Bias2 := -1;
  var CountCoverage := FCountOnly;
  if not CountCoverage and Offered and not AlreadyOffered then
    CountCoverage :=
      FOwner.FAccelerator.Triangle(FD, V0, V1, V2, Integer(MinX), Integer(MinY), Integer(MaxX + 1), Integer(MaxY + 1));
  if Offered and not CountCoverage and FD.UseLod then
    if FD.FST then
      SetLod(1)
    else
      SetLod(V2.Q);
  if CountCoverage and (FBandCount <= 1) then
  begin
    // (Taken by the accelerator in the worker's raster: nobody reads its count.)
    if not FCountOnly and FOwner.FUncounted then
      Exit;
    // Count the exact scissored coverage, not a second pixel/render walk.
    // No LOD, attribute interpolation, depth or texture work is needed for
    // the timing counter on the emulation thread.
    Inc(FPixels, TriangleCoverage(X0, Y0, X1, Y1, X2, Y2, FD.SX0, FD.SY0, FD.SX1, FD.SY1));
    Exit;
  end;
  if CountCoverage then
  begin
    var PX := Int64(MinX) * 16;
    for var Y := MinY to MaxY do
    begin
      if not InBand(Y) then
        Continue;
      var PY := Int64(Y) * 16;
      var E0 := A0 * (PX - X1) + B0 * (PY - Y1) + Bias0;
      var E1 := A1 * (PX - X2) + B1 * (PY - Y2) + Bias1;
      var E2 := A2 * (PX - X0) + B2 * (PY - Y0) + Bias2;
      var KL: Int64 := 0;
      var KR: Int64 := MaxX - MinX;
      if EdgeSpan(E0, A0 * 16, KL, KR)
        and EdgeSpan(E1, A1 * 16, KL, KR)
        and EdgeSpan(E2, A2 * 16, KL, KR)
        and (KL <= KR) then
        Inc(FPixels, KR - KL + 1);
    end;
    Exit;
  end;
  if FD.TME and (FD.TBP = FD.FBP) and (FD.TPSM = PSMCT32) and (FD.FPSM = PSMCT32)
    and (FBandCount <= 1) then
    CaptureFeedback(MinX, MinY, MaxX, MaxY);
  var T: TPS2GSTriangle;
  T.InvArea := 1.0 / Area;
  // Attribute values per vertex.
  T.R[0] := V0.R;
  T.G[0] := V0.G;
  T.B[0] := V0.B;
  T.A[0] := V0.A;
  T.R[1] := V1.R;
  T.G[1] := V1.G;
  T.B[1] := V1.B;
  T.A[1] := V1.A;
  T.R[2] := V2.R;
  T.G[2] := V2.G;
  T.B[2] := V2.B;
  T.A[2] := V2.A;
  if not FD.IIP then
  begin
    T.R[0] := V2.R;
    T.R[1] := V2.R;
    T.G[0] := V2.G;
    T.G[1] := V2.G;
    T.B[0] := V2.B;
    T.B[1] := V2.B;
    T.A[0] := V2.A;
    T.A[1] := V2.A;
  end;
  T.F[0] := V0.F;
  T.F[1] := V1.F;
  T.F[2] := V2.F;
  T.Z[0] := V0.Z;
  T.Z[1] := V1.Z;
  T.Z[2] := V2.Z;
  T.U[0] := V0.U;
  T.U[1] := V1.U;
  T.U[2] := V2.U;
  T.V[0] := V0.V;
  T.V[1] := V1.V;
  T.V[2] := V2.V;
  T.S[0] := V0.S;
  T.S[1] := V1.S;
  T.S[2] := V2.S;
  T.T[0] := V0.T;
  T.T[1] := V1.T;
  T.T[2] := V2.T;
  T.Q[0] := V0.Q;
  T.Q[1] := V1.Q;
  T.Q[2] := V2.Q;
  T.SW := Double(1 shl FD.TW) * 16;
  T.TH := Double(1 shl FD.TH) * 16;
  // Depth is only read by the test and written unless masked (the watched
  // pixel's line shows it too).
  T.NeedZ := (FD.ZTST >= 2) or not FD.ZMSK or (FOwner.WatchX >= 0);
  var Accelerated := False;
  if not FCountOnly and (Self = FOwner.FDrawer) and (FOwner.FAccelerator <> nil) then
  begin
    if (FOwner.PrimLog = nil) and (FOwner.WatchX < 0) then
      Accelerated :=
        FOwner.FAccelerator.BeginTriangle(FD, Integer(MinX), Integer(MinY), Integer(MaxX + 1), Integer(MaxY + 1));
    if not Accelerated then
    begin
      if FOwner.QueueFallback(Self) then
        Exit;

      FOwner.Sync;
    end;
  end;
  T.EarlyZ := (FD.ZTST >= 2) and not Accelerated;
  FAccelerating := Accelerated;
  FZPassed := T.EarlyZ;
  try
    for var Y := MinY to MaxY do
    begin
      if not InBand(Y) then
        Continue;
      var PY := Int64(Y) * 16;
      var PX := Int64(MinX) * 16;
      var E0 := A0 * (PX - X1) + B0 * (PY - Y1);
      var E1 := A1 * (PX - X2) + B1 * (PY - Y2);
      var E2 := A2 * (PX - X0) + B2 * (PY - Y0);
      // The covered span of the row from the edge equations (no scan over the
      // whole bounding box for thin or mostly clipped triangles); every pixel
      // in it passes all three edge tests.
      var KL: Int64 := 0;
      var KR: Int64 := MaxX - MinX;
      if not EdgeSpan(E0 + Bias0, A0 * 16, KL, KR)
        or not EdgeSpan(E1 + Bias1, A1 * 16, KL, KR)
        or not EdgeSpan(E2 + Bias2, A2 * 16, KL, KR)
        or (KL > KR) then
        Continue;
      Inc(E0, A0 * 16 * KL);
      Inc(E1, A1 * 16 * KL);
      FillTriangle(
        T,
        Integer(Y),
        Integer(MinX + KL),
        Integer(MinX + KR),
        E0 * Sign,
        E1 * Sign,
        A0 * 16 * Sign,
        A1 * 16 * Sign
      );
    end;
  finally
    FAccelerating := False;
    FZPassed := False;
    if Accelerated then
      FOwner.FAccelerator.EndTriangle;
  end;
end;

{ CLUT }

procedure TPS2GSRaster.LoadClut(Tex0: UInt64);
var
  ClutMemory: TPS2GSMemory;
begin
  ClutMemory := nil;
  // (Async: the worker's raster loads it.)
  if FShadow then
    Exit;
  var CLD := Integer((Tex0 shr 61) and 7);
  var CBP := Cardinal((Tex0 shr 37) and $3FFF);
  case CLD of
    0:
      Exit;
    1:
      ;
    2:
      FCBP0 := CBP;
    3:
      FCBP1 := CBP;
    4:
      begin
        if CBP = FCBP0 then
          Exit;
        FCBP0 := CBP;
      end;
    5:
      begin
        if CBP = FCBP1 then
          Exit;
        FCBP1 := CBP;
      end;
  else
    Exit;
  end;
  var PSM := Integer((Tex0 shr 20) and $3F);
  if not ((PSM = PSMT8) or (PSM = PSMT8H) or (PSM = PSMT4) or (PSM = PSMT4HL) or (PSM = PSMT4HH)) then
    Exit;
  var CPSM := Integer((Tex0 shr 51) and $F);
  var CSM := Integer((Tex0 shr 55) and 1);
  FlushTransfer;
  var P0, P1: Integer;
  if CSM = 0 then
    PageSpan(CBP, 1, Cardinal(CPSM), 15, 0, 15, P0, P1)
  else
  begin
    var TexClut := Regs[GSRegTEXCLUT];
    var CY := Integer((TexClut shr 12) and $3FF);
    PageSpan(
      CBP,
      Cardinal(TexClut and $3F),
      Cardinal(CPSM),
      Integer((TexClut shr 6) and $3F) * 16 + 255,
      CY,
      CY,
      P0,
      P1
    );
  end;
  // Palettes are snapshotted per GPU draw. Reading unrelated palette RAM
  // need not drain geometry whose targets are on other pages.
  if (FAccelerator <> nil) and FAccelerator.Pending then
  begin
    var GPUFirst := P0;
    var GPULast := P1;
    if CSM <> 0 then
    begin
      var TexClut := Regs[GSRegTEXCLUT];
      var CY := Integer((TexClut shr 12) and $3FF);
      var PH := 32;
      if CPSM in [PSMCT16, PSMCT16S] then
        PH := 64;
      var BW := Integer(TexClut and $3F);
      GPUFirst := Integer(CBP shr 5) + (CY div PH) * BW;
      GPULast := Integer((CBP + 31) shr 5) + (CY div PH) * BW + (Integer((TexClut shr 6) and $3F) * 16 + 255) div 64;
    end;
    // (Read here, pages only staged transfers wrote are read from their
    // staged copy.)
    if (Queueing and FPending) or not FAccelerator.StagedRead(GPUFirst, GPULast, ClutMemory) then
    begin
      ClutMemory := nil;

      FAccelerator.ReadPages(GPUFirst, GPULast);
    end;
  end;
  if Queueing and ((FAccelerator = nil) or FPending) then
  begin
    // The first band thread loads it into a new slot of the ring, after the
    // queued primitives that write its pages; the others wait for it.
    if FClutChanged or (FClutSlot < 0) then
    begin
      FClutSlot := (FClutSlot + 1) mod Length(FClutRing);
      FBands.WaitFor(FClutUse[FClutSlot]);
      Move(FClut, FClutRing[FClutSlot], SizeOf(FClut));
      FClutUse[FClutSlot] := FBands.Position;
      FClutLoaded[FClutSlot] := 0;
      FClutChanged := False;
    end;
    var Prev := FClutSlot;
    FClutSlot := (FClutSlot + 1) mod Length(FClutRing);
    FBands.WaitFor(FClutUse[FClutSlot]);
    var C := FBands.Next;
    C.Op := coClut;
    if PagesMeet(FWritten, P0, P1) then
      C.Op := coSoloClut;
    C.Rounding := GetRoundMode;
    C.Clut := FClutSlot;
    C.XferX := Prev;
    C.XferRegs[0] := Tex0;
    C.XferRegs[1] := Regs[GSRegTEXCLUT];
{$IFDEF GS_RACECHECK}
    if C.Op = coSoloClut then
      RaceBarrier(FBands.Position);
    RaceBarrier(FBands.Position + 1);
    RaceDescribe(FBands.Position, Format('clut p%d-%d w%x cbp %x csm %d', [P0, P1, FWritten[0], CBP, CSM]));
{$ENDIF}
    var Solo := C.Op = coSoloClut;
    FBands.Publish;
    FClutUse[FClutSlot] := FBands.Position;
    if FClutUse[Prev] < FBands.Position then
      FClutUse[Prev] := FBands.Position;
    if Solo then
      ClearOverlap;
    // Later primitives writing these pages wait for the load.
    MarkPages(FRead, P0, P1);
    AddPages(FPendingReads, P0, P1);
    FClutLoaded[FClutSlot] := FBands.Position;
    FPending := True;
    Exit;
  end;
  // Queued primitives keep the CLUT they were queued with; only wait for
  // them when they draw (or transfers write) where this one is read from.
  if FPending and PagesMeet(FPendingWrites, P0, P1) then
  begin
    Sync;
    ClutMemory := nil;
  end;
  FClutChanged := True;
  FScopedFresh := False;
  ReadClut(Tex0, Regs[GSRegTEXCLUT], FClut, ClutMemory);
end;

var
  // CSM1 CLUTs: the word (PSMCT32) or halfword (PSMCT16, PSMCT16S) offsets
  // of their entries from CBP 0, for 16 entries (False) and 256 (True).
  ClutOffsets: array[0..2, Boolean, 0..255] of Cardinal;

// A CSM1 CLUT's entry I of Count: where it lies in the CLUT's area.
procedure ClutPlace(I, Count: Integer; out X, Y: Integer);
begin
  if Count = 256 then
  begin
    var J := (I and $E7) or ((I and 8) shl 1) or ((I and $10) shr 1);
    X := J and 15;
    Y := J shr 4;
  end
  else
  begin
    X := I and 7;
    Y := I shr 3;
  end;
end;

procedure InitClutOffsets;
{$IFDEF PS2_CHECKED}
const
  Order: array[0..15] of Cardinal = (0, 1, 4, 5, 8, 9, 12, 13, 2, 3, 6, 7, 10, 11, 14, 15);
{$ENDIF}
begin
  for var Big := False to True do
  begin
    var Count := 16;
    if Big then
      Count := 256;
    for var I := 0 to Count - 1 do
    begin
      var X, Y: Integer;
      ClutPlace(I, Count, X, Y);
      ClutOffsets[0, Big, I] := TPS2GSMemory.Addr32(0, 1, Cardinal(X), Cardinal(Y));
      ClutOffsets[1, Big, I] := TPS2GSMemory.Addr16(0, 1, Cardinal(X), Cardinal(Y));
      ClutOffsets[2, Big, I] := TPS2GSMemory.Addr16S(0, 1, Cardinal(X), Cardinal(Y));
    end;
{$IFDEF PS2_CHECKED}
    // Check the vector permutation against the scalar address generator.
    for var Group := 0 to Count div 16 - 1 do
      for var K := 0 to 15 do
        if ClutOffsets[0, Big, Group * 16 + K] <> ClutOffsets[0, Big, Group * 16] + Order[K] then
          raise Exception.Create('GS CLUT vector permutation differs from scalar addresses');
{$ENDIF}
  end;
end;

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
function HostClutAVX2: Boolean;
asm
        .       NOFRAME
        mov     r10, rbx
        XOR     eax, eax
        cpuid
        cmp     eax, 7
        jb      @@No
        mov     eax, 1
        cpuid
        AND     ecx, $1C000000
        cmp     ecx, $1C000000
        jne     @@No
        XOR     ecx, ecx
        xgetbv
        AND     eax, 6
        cmp     eax, 6
        jne     @@No
        mov     eax, 7
        XOR     ecx, ecx
        cpuid
        SHR     ebx, 5
        AND     ebx, 1
        mov     eax, ebx
        jmp     @@Done

@@No:
        XOR     eax, eax

@@Done:
        mov     rbx, r10
end;

// Source is non-wrapping and disjoint from Dest's whole CLUT. Offsets points
// at the existing scalar table, advancing 16 entries (64 bytes) per group.
procedure ReadClut32AVX2(Source: PCardinal; Offsets: PCardinal; Dest: PWord; Count: Integer);
asm
        .       NOFRAME
        vpcmpeqd ymm5, ymm5, ymm5
        vpsrld  ymm5, ymm5, 16

@@Group:
        mov     eax, [rdx]
        lea     r10, [rcx + rax * 4]
        vmovdqu ymm0, [r10]
        vmovdqu ymm1, [r10 + 32]
        vpermq  ymm0, ymm0, $D8
        vpermq  ymm1, ymm1, $D8
        vperm2i128 ymm2, ymm0, ymm1, $20
        vperm2i128 ymm3, ymm0, ymm1, $31
        vpand   ymm0, ymm2, ymm5
        vpand   ymm1, ymm3, ymm5
        vpackusdw ymm0, ymm0, ymm1
        vpermq  ymm0, ymm0, $D8
        vmovdqu [r8], ymm0
        vpsrld  ymm2, ymm2, 16
        vpsrld  ymm3, ymm3, 16
        vpackusdw ymm2, ymm2, ymm3
        vpermq  ymm2, ymm2, $D8
        vmovdqu [r8 + 512], ymm2
        add     rdx, 64
        add     r8, 32
        sub     r9d, 16
        jnz     @@Group
        vzeroupper
end;
{$ENDIF}

// The entries a CLUT load (TEX0, TEXCLUT) reads from GS memory, into Clut.

procedure TPS2GSRaster.ReadClut(Tex0, TexClut: UInt64; var Clut: TPS2GSClut; Memory: TPS2GSMemory);
begin
  if Memory = nil then
    Memory := FMemory;
  var CBP := Cardinal((Tex0 shr 37) and $3FFF);
  var PSM := Integer((Tex0 shr 20) and $3F);
  var CPSM := Integer((Tex0 shr 51) and $F);
  var CSM := Integer((Tex0 shr 55) and 1);
  var CSA := Integer((Tex0 shr 56) and $1F);
  var Count := 16;
  if (PSM = PSMT8) or (PSM = PSMT8H) then
    Count := 256
  else if not ((PSM = PSMT4) or (PSM = PSMT4HL) or (PSM = PSMT4HH)) then
    Exit;
  var Is32 := CPSM = PSMCT32;
  var Base := 0;
  if Count = 16 then
    Base := CSA * 16;
{$IFNDEF GS_RACECHECK}
  // CSM1 in the CLUT formats: the offsets worked out once (the address is
  // CBP's plus the entry's offset, wrapped as Addr32/Addr16/Addr16S wrap it).
  if (CSM = 0) and ((CPSM = PSMCT32) or (CPSM = PSMCT16) or (CPSM = PSMCT16S)) then
  begin
    if Is32 then
    begin
      var Words := PCardinal(Memory.Data);
      var Start := CBP shl 6;
  {$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
      if ClutVectorEnabled and (Start <= $100000 - Cardinal(Count)) then
      begin
        var Source := NativeUInt(Words + Start);
        var Target := NativeUInt(@Clut[0]);
        var Bytes := NativeUInt(Count * SizeOf(Cardinal));
        if (Source + Bytes <= Target) or (Target + SizeOf(Clut) <= Source) then
        begin
          ReadClut32AVX2(Words + Start, @ClutOffsets[0, Count = 256, 0], @Clut[Base and 255], Count);
          Exit;
        end;
      end;
  {$ENDIF}
      for var I := 0 to Count - 1 do
      begin
        var V := Words[(Start + ClutOffsets[0, Count = 256, I]) and $FFFFF];
        var Slot := (Base + I) and 255;
        Clut[Slot] := Word(V);
        Clut[Slot + 256] := Word(V shr 16);
      end;
    end
    else
    begin
      var Halves := PWord(Memory.Data);
      var Start := CBP shl 7;
      var Kind := 1;
      if CPSM = PSMCT16S then
        Kind := 2;
      for var I := 0 to Count - 1 do
        Clut[(Base + I) and 511] := Halves[(Start + ClutOffsets[Kind, Count = 256, I]) and $1FFFFF];
    end;
    Exit;
  end;
{$ENDIF}
  for var I := 0 to Count - 1 do
  begin
    var X, Y: Integer;
    if CSM = 0 then
      ClutPlace(I, Count, X, Y)
    else
    begin
      X := Integer((TexClut shr 6) and $3F) * 16 + I;
      Y := Integer((TexClut shr 12) and $3FF);
    end;
    var BW: Cardinal := 1;
    if CSM <> 0 then
      BW := Cardinal(TexClut and $3F);
    if Is32 then
    begin
      var V := Memory.ReadRaw(PSMCT32, CBP, BW, Cardinal(X), Cardinal(Y));
      var Slot := (Base + I) and 255;
      Clut[Slot] := Word(V);
      Clut[Slot + 256] := Word(V shr 16);
    end
    else
    begin
      var V := Memory.ReadRaw(CPSM, CBP, BW, Cardinal(X), Cardinal(Y));
      Clut[(Base + I) and 511] := Word(V);
    end;
  end;
end;

{ Transfers }

function TransferBits(PSM: Cardinal): Integer;
begin
  case PSM of
    PSMCT32, PSMZ32:
      Result := 32;
    PSMCT24, PSMZ24:
      Result := 24;
    PSMCT16, PSMCT16S, PSMZ16, PSMZ16S:
      Result := 16;
    PSMT8, PSMT8H:
      Result := 8;
    PSMT4, PSMT4HL, PSMT4HH:
      Result := 4;
  else
    Result := 32;
  end;
end;

procedure TPS2GSRaster.StartTransfer;
begin
  var Dir := Integer(Regs[GSRegTRXDIR] and 3);
  if (PrimLogBreak > 0) and (PrimLog <> nil) and (PrimLog.Count >= PrimLogBreak) then
  begin
    Sync;
    CheckPrimLogBreak;
  end;
  if (TransferLog <> nil) and (TransferLog.Count < 100000) then
    TransferLog.Add(
      Format('buf=%.16x pos=%.16x reg=%.16x dir=%d', [Regs[GSRegBITBLTBUF], Regs[GSRegTRXPOS], Regs[GSRegTRXREG], Dir])
    );
  FlushTransfer;
  FXferActive := False;
  FXferDirect := False;
  FXferMemory := nil;
  FXferX := 0;
  FXferY := 0;
  FXferBits := 0;
  FXferBitCount := 0;
  FQueueXfer := Queueing;
  if FShadow and (Dir = 0) then
  begin
    // (The last transfer's pages, as written by its last data so far.)
    for var P := 0 to 511 do
      if (FXferArea[P shr 5] and (Cardinal(1) shl (P and 31))) <> 0 then
      begin
        FPageWritten[P] := Max(FPageWritten[P], FXferAreaEntry);
        FTransferRGB[P] := Max(FTransferRGB[P], FXferAreaEntry);
      end;
    MarkAreaWritten(Regs[GSRegBITBLTBUF], Regs[GSRegTRXPOS], Regs[GSRegTRXREG], FXferArea);
    FXferAreaEntry := FWorker.Written;
  end;
  case Dir of
    0:
      FXferActive := True;
    1:
      LocalToHost;
    2:
      LocalToLocal;
  end;
end;

procedure TPS2GSRaster.BeginTransferRun;
begin
  // Reserve space for a whole run, once rather than for every input pixel.
  while (FXferRunHead < FXferRunTail) and
        (FXferRingPos + XferRunMax - FXferRuns[FXferRunHead and High(FXferRuns)].StartPos > XferRingSize) do
  begin
    FBands.WaitFor(FXferRuns[FXferRunHead and High(FXferRuns)].Position);
    Inc(FXferRunHead);
  end;
  if FXferRunTail - FXferRunHead > High(FXferRuns) then
  begin
    FBands.WaitFor(FXferRuns[FXferRunHead and High(FXferRuns)].Position);
    Inc(FXferRunHead);
  end;
  FXferRunStart := FXferRingPos;
  FXferRunX := FXferX;
  FXferRunY := FXferY;
end;

procedure TPS2GSRaster.TransferPixel(Value: Cardinal);
begin
  var Reg := Regs[GSRegTRXREG];
  var RRW := Integer(Reg and $FFF);
  var RRH := Integer((Reg shr 32) and $FFF);
  if (RRW = 0) or (RRH = 0) then
  begin
    FXferActive := False;
    Exit;
  end;
  if FShadow then
    // (Written by the worker's raster.)

  else if FQueueXfer and (FPending or (FXferRunCount > 0)) and not FXferDirect then
  begin
    // Drawing is queued: the pixels follow it, through the ring.
    if FXferRunCount = 0 then
      BeginTransferRun;
    FXferRing[FXferRingPos and XferRingMask] := Value;
    Inc(FXferRingPos);
    Inc(FXferRunCount);
  end
  else
  begin
    if FPending and not FXferDirect then
    begin
      Sync;
      CheckGPUTransfer;
    end;
    var Target := FMemory;
    if FXferMemory <> nil then
      Target := FXferMemory;
    var Buf := Regs[GSRegBITBLTBUF];
    var Pos := Regs[GSRegTRXPOS];
    Target.WriteRaw(
      Integer((Buf shr 56) and $3F),
      Cardinal((Buf shr 32) and $3FFF),
      Cardinal((Buf shr 48) and $3F),
      Cardinal((Integer((Pos shr 32) and $7FF) + FXferX) and $7FF),
      Cardinal((Integer((Pos shr 48) and $7FF) + FXferY) and $7FF),
      Value
    );
  end;
  Inc(FXferPixels);
  Inc(FXferX);
  if FXferX >= RRW then
  begin
    FXferX := 0;
    Inc(FXferY);
    if FXferY >= RRH then
      FXferActive := False;
  end;
  if (FXferRunCount > 0) and (not FXferActive or (FXferRunCount >= XferRunMax)) then
    FlushTransfer;
end;

procedure TPS2GSRaster.CheckGPUTransfer;
begin
  if (FAccelerator = nil) or not FAccelerator.Pending then
  begin
    FXferMemory := nil;
    FXferDirect := False;
    Exit;
  end;
  if (FAccelerator.Revision <> 0) and (FXferGPURevision = FAccelerator.Revision) then
    Exit;
  FXferMemory := nil;
  FXferDirect := False;
  var Buf := Regs[GSRegBITBLTBUF];
  var Pos := Regs[GSRegTRXPOS];
  var Reg := Regs[GSRegTRXREG];
  var X := Integer((Pos shr 32) and $7FF);
  var Y := Integer((Pos shr 48) and $7FF);
  var W := Integer(Reg and $FFF);
  var H := Integer((Reg shr 32) and $FFF);
  if (W <= 0) or (H <= 0) then
    Exit;

  if (X + W > 2048) or (Y + H > 2048) then
  begin

    FAccelerator.WritePages(0, 511);
  end
  else
  begin
    // The pages of the area (with the actual stride, zero/undersized widths
    // and aliases included; wrapping past the end of VRAM).
    var Pages, None: TPS2GSPages;
    FillChar(Pages, SizeOf(Pages), 0);
    FillChar(None, SizeOf(None), 0);
    AddAreaPages(Pages, Buf, Pos, Reg);
    // Pixels written here (not by the band threads) may go to a staged copy
    // the accelerator takes after the draws still reading these pages; so
    // may a transfer the band threads' queued work does not meet.
    var Queued := FQueueXfer and (FPending or (FXferRunCount > 0));
    var Apart := GpuXferApart and Queued and (FXferRunCount = 0);
    if Apart then
      for var K := 0 to 15 do
        if ((FPendingWrites[K] or FPendingReads[K] or FWritten[K] or FRead[K]) and Pages[K]) <> 0 then
          Apart := False;
    // Queued behind band work on its pages while pending draws only read
    // them: the band threads' work first (not the GPU's), then staged here.
    if Queued and not Apart and GpuXferBandSync and (FXferRunCount = 0) and FAccelerator.WouldStage(Pages) then
    begin
      SyncSoftware;
      Queued := False;
    end;
    if not Queued or Apart then
    begin
      FXferMemory := FAccelerator.StageWrites(Pages);
      FXferDirect := Queued and (FXferMemory <> nil);
    end;
    if FXferMemory = nil then
      FAccelerator.AccessPages(None, Pages);
  end;
  FXferGPURevision := FAccelerator.Revision;
end;

procedure TPS2GSRaster.FeedWord(W: Cardinal);
begin
  if not FXferActive then
    Exit;
  CheckGPUTransfer;
  var Bits := TransferBits(Cardinal((Regs[GSRegBITBLTBUF] shr 56) and $3F));
  FXferBits := FXferBits or (UInt64(W) shl FXferBitCount);
  Inc(FXferBitCount, 32);
  var Mask := (UInt64(1) shl Bits) - 1;
  while (FXferBitCount >= Bits) and FXferActive do
  begin
    TransferPixel(Cardinal(FXferBits and Mask));
    FXferBits := FXferBits shr Bits;
    Dec(FXferBitCount, Bits);
  end;
end;

function TPS2GSRaster.WriteImageRun(Data: PByte; Count: Integer): Integer;
begin
  Result := 0;
  if (Count < 2) or (FWorker = nil) then
    Exit;
  if not FXferActive then
  begin
    FWorker.PutImages(Data, Count);
    FXferAreaEntry := FWorker.Written;
    Exit(Count);
  end;
  var Bits := TransferBits(Cardinal((Regs[GSRegBITBLTBUF] shr 56) and $3F));
  var Width := Integer(Regs[GSRegTRXREG] and $FFF);
  var Height := Integer((Regs[GSRegTRXREG] shr 32) and $FFF);
  if (Width <= 0) or (Height <= 0) or (FXferX < 0) or (FXferX >= Width) or
    (FXferY < 0) or (FXferY >= Height) then
    Exit;
  var Remaining := Int64(Height - FXferY) * Width - FXferX;
  var Available: Int64;
  if Bits = 24 then
  begin
    if not (FXferBitCount in [0, 8, 16]) or (FXferBits shr FXferBitCount <> 0) then
      Exit;
    // Only complete input words: a partial final word keeps FeedWord.
    Available := (Remaining * 24 + 23 - FXferBitCount) div 128;
  end
  else
  begin
    if (FXferBitCount <> 0) or (FXferBits <> 0) then
      Exit;
    Available := Remaining div (128 div Bits);
  end;
  if Available < 2 then
    Exit;
  Result := Count;
  if Available < Result then
    Result := Integer(Available);
  var Pixels: Integer;
  var TailCount := 0;
  var Tail: UInt64 := 0;
  if Bits = 24 then
  begin
    var InputBits := FXferBitCount + Result * 128;
    Pixels := InputBits div 24;
    TailCount := InputBits mod 24;
    if TailCount <> 0 then
      Tail := PPS2Reg128(Data)[Result - 1].UW[3] shr (32 - TailCount);
  end
  else
    Pixels := Result * (128 div Bits);
  FWorker.PutImages(Data, Result);
  FXferAreaEntry := FWorker.Written;
  FXferBitCount := TailCount;
  FXferBits := Tail;
  Inc(FXferPixels, Pixels);
  Inc(FXferX, Pixels);
  Inc(FXferY, FXferX div Width);
  FXferX := FXferX mod Width;
  FXferActive := FXferY < Height;
end;

procedure TPS2GSRaster.WriteImage(const Data: TPS2Reg128);
begin
  if FWorker <> nil then
  begin
    FWorker.PutImage(Data);
    FXferAreaEntry := FWorker.Written;
    // Where the transfer is, for whole quadwords of the common formats at
    // once (as FeedWord would leave it); the rest below.
    if FXferActive and (FXferBitCount = 0) and (FXferBits = 0) then
    begin
      var Bits := TransferBits(Cardinal((Regs[GSRegBITBLTBUF] shr 56) and $3F));
      var Width := Integer(Regs[GSRegTRXREG] and $FFF);
      var Height := Integer((Regs[GSRegTRXREG] shr 32) and $FFF);
      if (Bits <> 24)
        and (Width > 0)
        and (Height > 0)
        and (FXferX >= 0)
        and (FXferX < Width)
        and (FXferY >= 0)
        and (FXferY < Height)
        and (Int64(Height - FXferY) * Width - FXferX >= 128 div Bits) then
      begin
        Inc(FXferPixels, 128 div Bits);
        Inc(FXferX, 128 div Bits);
        Inc(FXferY, FXferX div Width);
        FXferX := FXferX mod Width;
        FXferActive := FXferY < Height;
        Exit;
      end;
    end;
  end;
  // (Where the pixels go: queued for the band threads, or written here.)
  if FXferActive and not FShadow then
    CheckGPUTransfer;
  // IMAGE supplies a complete quadword. Unpack ordinary integer formats
  // directly into the software ring, keeping reservation, row progression
  // and barriers per chunk instead of repeating them for 4..32 pixels.
  // Partial final quads, 24-bit bitstreams and unusual state retain FeedWord.
  if FXferActive
    and FQueueXfer
    and (FPending or (FXferRunCount > 0))
    and not FXferDirect
    and (FXferBitCount = 0)
    and (FXferBits = 0) then
  begin
    var Bits := TransferBits(Cardinal((Regs[GSRegBITBLTBUF] shr 56) and $3F));
    if Bits <> 24 then
    begin
      var Count := 128 div Bits;
      var Reg := Regs[GSRegTRXREG];
      var Width := Integer(Reg and $FFF);
      var Height := Integer((Reg shr 32) and $FFF);
      if (Width > 0)
        and (Height > 0)
        and (FXferX >= 0)
        and (FXferX < Width)
        and (FXferY >= 0)
        and (FXferY < Height)
        and (Int64(Height - FXferY) * Width - FXferX >= Count)
        and (FXferRunCount + Count <= XferRunMax) then
      begin
        CheckGPUTransfer;
        if FXferRunCount = 0 then
          BeginTransferRun;
        case Bits of
          32:
            for var K := 0 to 3 do
              FXferRing[(FXferRingPos + K) and XferRingMask] := Data.UW[K];
          16:
            for var K := 0 to 7 do
              FXferRing[(FXferRingPos + K) and XferRingMask] := Data.UH[K];
          8:
            for var K := 0 to 15 do
              FXferRing[(FXferRingPos + K) and XferRingMask] := Data.UB[K];
          4:
            for var K := 0 to 31 do
              FXferRing[(FXferRingPos + K) and XferRingMask] := (Data.UB[K shr 1] shr ((K and 1) * 4)) and 15;
        end;
        Inc(FXferRingPos, Count);
        Inc(FXferRunCount, Count);
        Inc(FXferPixels, Count);
        Inc(FXferX, Count);
        Inc(FXferY, FXferX div Width);
        FXferX := FXferX mod Width;
        FXferActive := FXferY < Height;
        if not FXferActive or (FXferRunCount = XferRunMax) then
          FlushTransfer;
        Exit;
      end;
    end;
  end;
  // Written at once (nothing queued for it to follow): a whole quadword of
  // the same formats a row at a time, as TransferPixel writes its pixels.
  if FXferActive
    and not FShadow
    and (FXferDirect or not (FQueueXfer and (FPending or (FXferRunCount > 0))))
    and (FXferBitCount = 0)
    and (FXferBits = 0) then
  begin
    var Buf := Regs[GSRegBITBLTBUF];
    var PSM := Integer((Buf shr 56) and $3F);
    var Bits := TransferBits(Cardinal(PSM));
    var Count := 128 div Bits;
    var Reg := Regs[GSRegTRXREG];
    var Width := Integer(Reg and $FFF);
    var Height := Integer((Reg shr 32) and $FFF);
    if (Bits <> 24)
      and (Width > 0)
      and (Height > 0)
      and (FXferX >= 0)
      and (FXferX < Width)
      and (FXferY >= 0)
      and (FXferY < Height)
      and (Int64(Height - FXferY) * Width - FXferX >= Count) then
    begin
      CheckGPUTransfer;
      if FPending and not FXferDirect then
      begin
        Sync;
        CheckGPUTransfer;
      end;
      var Target := FMemory;
      if FXferMemory <> nil then
        Target := FXferMemory;
      var Values: array[0..31] of Cardinal;
      case Bits of
        32:
          for var K := 0 to 3 do
            Values[K] := Data.UW[K];
        16:
          for var K := 0 to 7 do
            Values[K] := Data.UH[K];
        8:
          for var K := 0 to 15 do
            Values[K] := Data.UB[K];
        4:
          for var K := 0 to 31 do
            Values[K] := (Data.UB[K shr 1] shr ((K and 1) * 4)) and 15;
      end;
      var Pos := Regs[GSRegTRXPOS];
      var DBP := Cardinal((Buf shr 32) and $3FFF);
      var DBW := Cardinal((Buf shr 48) and $3F);
      var DSAX := Integer((Pos shr 32) and $7FF);
      var DSAY := Integer((Pos shr 48) and $7FF);
      var I := 0;
      while I < Count do
      begin
        var N := Min(Count - I, Width - FXferX);
        Target.WriteRow(
          PSM,
          DBP,
          DBW,
          Cardinal((DSAX + FXferX) and $7FF),
          Cardinal((DSAY + FXferY) and $7FF),
          @Values[I],
          N
        );
        Inc(I, N);
        Inc(FXferX, N);
        if FXferX >= Width then
        begin
          FXferX := 0;
          Inc(FXferY);
        end;
      end;
      Inc(FXferPixels, Count);
      FXferActive := FXferY < Height;
      Exit;
    end;
  end;
  for var K := 0 to 3 do
    FeedWord(Data.UW[K]);
end;

function TPS2GSRaster.WriteImageQuads(Data: PByte; Stride, Count: Integer): Integer;
begin
  Result := ConsumeImageQuads(Data, Stride, Count, False);
end;

function TPS2GSRaster.ConsumeImageQuads(Data: PByte; Stride, Count: Integer; PrivateRun: Boolean): Integer;
var
  Values: array[0..2047] of Cardinal;
begin
  Result := 0;
  if not FXferActive or FShadow then
    Exit;
  CheckGPUTransfer;
  if (FQueueXfer and (FPending or (FXferRunCount > 0)) and not FXferDirect)
    or (FXferBitCount <> 0)
    or (FXferBits <> 0) then
    Exit;
  var Buf := Regs[GSRegBITBLTBUF];
  var PSM := Integer((Buf shr 56) and $3F);
  var Bits := TransferBits(Cardinal(PSM));
  if Bits = 24 then
    Exit;
  var PerQuad := 128 div Bits;
  var Reg := Regs[GSRegTRXREG];
  var Width := Integer(Reg and $FFF);
  var Height := Integer((Reg shr 32) and $FFF);
  if (Width <= 0) or (Height <= 0) or (FXferX < 0) or (FXferX >= Width) or (FXferY < 0) or (FXferY >= Height) then
    Exit;
  // (Whole quadwords inside the area only.)
  var Quads :=
    Integer(Min(Int64(Min(Count, Length(Values) div PerQuad)), (Int64(Height - FXferY) * Width - FXferX) div PerQuad));
  if Quads <= 0 then
    Exit;
  if FPending and not FXferDirect then
  begin
    Sync;
    CheckGPUTransfer;
  end;
  var Target := FMemory;
  if FXferMemory <> nil then
    Target := FXferMemory;
  var Total := Quads * PerQuad;
  var Pixels := PCardinal(@Values[0]);
  // Only the consumer's private ring prefix stays immutable until the
  // last row is written. Other callers can alias the destination VRAM.
  var Contiguous := PrivateRun and (Stride = SizeOf(TPS2Reg128));
  var Packed16 := Contiguous and (PSM = PSMCT16);
  var Packed8 := Contiguous and (PSM = PSMT8);
  if Contiguous and ((Bits = 32) or Packed16 or Packed8) then
    Pixels := PCardinal(Data)
  else
    for var Q := 0 to Quads - 1 do
    begin
      var D := PPS2Reg128(Data + Q * Stride);
      var At := Q * PerQuad;
      case Bits of
        32:
          for var K := 0 to 3 do
            Values[At + K] := D.UW[K];
        16:
          for var K := 0 to 7 do
            Values[At + K] := D.UH[K];
        8:
          for var K := 0 to 15 do
            Values[At + K] := D.UB[K];
        4:
          for var K := 0 to 31 do
            Values[At + K] := (D.UB[K shr 1] shr ((K and 1) * 4)) and 15;
      end;
    end;
  var Pos := Regs[GSRegTRXPOS];
  var DBP := Cardinal((Buf shr 32) and $3FFF);
  var DBW := Cardinal((Buf shr 48) and $3F);
  var DSAX := Integer((Pos shr 32) and $7FF);
  var DSAY := Integer((Pos shr 48) and $7FF);
  var I := 0;
  while I < Total do
  begin
    var N := Min(Total - I, Width - FXferX);
    var X := Cardinal((DSAX + FXferX) and $7FF);
    var Y := Cardinal((DSAY + FXferY) and $7FF);
    if Packed8 then
      Target.WriteRowT8(DBP, DBW, X, Y, Data + I, N)
    else if Packed16 then
      Target.WriteRowCT16(DBP, DBW, X, Y, System.PWord(Data) + I, N)
    else
      Target.WriteRow(PSM, DBP, DBW, X, Y, @Pixels[I], N);
    Inc(I, N);
    Inc(FXferX, N);
    if FXferX >= Width then
    begin
      FXferX := 0;
      Inc(FXferY);
    end;
  end;
  Inc(FXferPixels, Total);
  FXferActive := FXferY < Height;
  Result := Quads;
end;

procedure TPS2GSRaster.LocalToLocal;
begin
  if FShadow then
  begin
    var Pages: TPS2GSPages;
    MarkAreaWritten(Regs[GSRegBITBLTBUF], Regs[GSRegTRXPOS], Regs[GSRegTRXREG], Pages);
    for var P := 0 to 511 do
      if (Pages[P shr 5] and (Cardinal(1) shl (P and 31))) <> 0 then
      begin
        FPageWritten[P] := Max(FPageWritten[P], FWorker.Written);
        FTransferRGB[P] := Max(FTransferRGB[P], FWorker.Written);
      end;
    Exit;
  end;
{$IF Defined(PS2_VULKAN) and not Defined(GS_RACECHECK)}
  if FHLE and not Queueing and (FAccelerator <> nil) then
  begin
    var Buf := Regs[GSRegBITBLTBUF];
    var Pos := Regs[GSRegTRXPOS];
    var Reg := Regs[GSRegTRXREG];
    var Src := Default(TPS2GSPages);
    var Dst := Default(TPS2GSPages);
    AddAreaPages(Src, Buf shl 32, Pos shl 32, Reg);
    AddAreaPages(Dst, Buf, Pos, Reg);
    SyncSoftware;
    if TPS2GSHLE(FAccelerator).CopyLocal(Buf, Pos, Reg, Src, Dst) then
      Exit;
  end;
{$ENDIF}
  // The first CPU worker can start the copy as soon as it is published.
  // Its source/destination may alias deferred GPU work, so finish that work
  // even when ordinary software drawing remains queued on the workers.
  if (FAccelerator <> nil) and FAccelerator.Pending then
    if FAccelerator.PageReads then
    begin
      // The source's and destination's pages (the source's fields moved to
      // where AddAreaPages takes the destination's).
      var Reads, Writes: TPS2GSPages;
      FillChar(Reads, SizeOf(Reads), 0);
      FillChar(Writes, SizeOf(Writes), 0);
      AddAreaPages(Reads, Regs[GSRegBITBLTBUF] shl 32, Regs[GSRegTRXPOS] shl 32, Regs[GSRegTRXREG]);
      AddAreaPages(Writes, Regs[GSRegBITBLTBUF], Regs[GSRegTRXPOS], Regs[GSRegTRXREG]);

      FAccelerator.AccessPages(Reads, Writes);
    end
    else
    begin

      FAccelerator.Sync;
    end;
  if Queueing then
  begin
    // After the queued drawing, on the first band thread.
{$IFDEF GS_RACECHECK}
    RaceBarrier(FBands.Position);
    RaceBarrier(FBands.Position + 1);
    RaceDescribe(FBands.Position, 'copy');
{$ENDIF}
    var C := FBands.Next;
    C.Op := coSoloCopy;
    C.Rounding := GetRoundMode;
    C.Clut := -1;
    C.XferRegs[0] := Regs[GSRegBITBLTBUF];
    C.XferRegs[1] := Regs[GSRegTRXPOS];
    C.XferRegs[2] := Regs[GSRegTRXREG];
    MarkPendingArea(C.XferRegs);
    FillChar(FPendingReads, SizeOf(FPendingReads), $FF);
    FBands.Publish;
    ClearOverlap;
    FPending := True;
    Exit;
  end;
  if (FAccelerator <> nil) and FAccelerator.PageReads then
    SyncSoftware
  else
    Sync;
  CopyLocal(Regs[GSRegBITBLTBUF], Regs[GSRegTRXPOS], Regs[GSRegTRXREG]);
end;

procedure TPS2GSRaster.CopyLocal(Buf, Pos, Reg: UInt64);
begin
  var SBP := Cardinal(Buf and $3FFF);
  var SBW := Cardinal((Buf shr 16) and $3F);
  var SPSM := Integer((Buf shr 24) and $3F);
  var DBP := Cardinal((Buf shr 32) and $3FFF);
  var DBW := Cardinal((Buf shr 48) and $3F);
  var DPSM := Integer((Buf shr 56) and $3F);
  var SSAX := Integer(Pos and $7FF);
  var SSAY := Integer((Pos shr 16) and $7FF);
  var DSAX := Integer((Pos shr 32) and $7FF);
  var DSAY := Integer((Pos shr 48) and $7FF);
  var RRW := Integer(Reg and $FFF);
  var RRH := Integer((Reg shr 32) and $FFF);
  {$IFNDEF GS_RACECHECK}
  if CopyRows then
  begin
    // The same pixels in the same order (source and destination may
    // overlap), their addresses as Locate gives them; 32-bit to 32-bit
    // words moved as they are.
    var SA, DA: TPS2GSAddressing;
    SA.Init(SPSM, SBP, SBW);
    DA.Init(DPSM, DBP, DBW);
    var Words := ((SPSM = PSMCT32) or (SPSM = PSMZ32)) and ((DPSM = PSMCT32) or (DPSM = PSMZ32));
    var Data := PCardinal(FMemory.Data);
    for var Y := 0 to RRH - 1 do
    begin
      var SY := Cardinal((SSAY + Y) and $7FF);
      var DY := Cardinal((DSAY + Y) and $7FF);
      var SRowA := SA.Base + ((SY shr SA.HShift) * SA.Width) shl SA.PageShift;
      var SRowO := (SY and SA.HMask) shl SA.WShift;
      var DRowA := DA.Base + ((DY shr DA.HShift) * DA.Width) shl DA.PageShift;
      var DRowO := (DY and DA.HMask) shl DA.WShift;
      for var X := 0 to RRW - 1 do
      begin
        var SX := Cardinal((SSAX + X) and $7FF);
        var DX := Cardinal((DSAX + X) and $7FF);
        var S := (SRowA + (SX shr SA.WShift) shl SA.PageShift + SA.Offsets[SRowO + (SX and SA.WMask)]) and SA.Mask;
        var D := (DRowA + (DX shr DA.WShift) shl DA.PageShift + DA.Offsets[DRowO + (DX and DA.WMask)]) and DA.Mask;
        if Words then
          Data[D] := Data[S]
        else
          FMemory.WriteAt(DPSM, D, FMemory.ReadAt(SPSM, S));
      end;
    end;
    Exit;
  end;
  {$ENDIF}
  for var Y := 0 to RRH - 1 do
    for var X := 0 to RRW - 1 do
    begin
      var V := FMemory.ReadRaw(SPSM, SBP, SBW, Cardinal((SSAX + X) and $7FF), Cardinal((SSAY + Y) and $7FF));
      FMemory.WriteRaw(DPSM, DBP, DBW, Cardinal((DSAX + X) and $7FF), Cardinal((DSAY + Y) and $7FF), V);
    end;
end;

procedure TPS2GSRaster.LocalToHost;
begin
  if FShadow then
  begin
    // The worker's raster read it, after drawing everything before.
    FReadBuffer := Drawing.FReadBuffer;
    FReadPos := 0;
    Exit;
  end;
  if (FAccelerator <> nil) and FAccelerator.PageReads then
  begin
    if FAccelerator.Pending then
    begin
      var Reads, None: TPS2GSPages;
      FillChar(Reads, SizeOf(Reads), 0);
      FillChar(None, SizeOf(None), 0);
      AddAreaPages(Reads, Regs[GSRegBITBLTBUF] shl 32, Regs[GSRegTRXPOS] shl 32, Regs[GSRegTRXREG]);

      FAccelerator.AccessPages(Reads, None);
    end;
    SyncSoftware;
  end
  else
    Sync;
  var Buf := Regs[GSRegBITBLTBUF];
  var Pos := Regs[GSRegTRXPOS];
  var Reg := Regs[GSRegTRXREG];
  var SBP := Cardinal(Buf and $3FFF);
  var SBW := Cardinal((Buf shr 16) and $3F);
  var SPSM := Integer((Buf shr 24) and $3F);
  var SSAX := Integer(Pos and $7FF);
  var SSAY := Integer((Pos shr 16) and $7FF);
  var RRW := Integer(Reg and $FFF);
  var RRH := Integer((Reg shr 32) and $FFF);
  var Bits := TransferBits(Cardinal(SPSM));
  var Acc: UInt64 := 0;
  var Count := 0;
  FReadBuffer := nil;
  SetLength(FReadBuffer, (RRW * RRH * Bits + 31) div 32 + 4);
  var N := 0;
  for var Y := 0 to RRH - 1 do
    for var X := 0 to RRW - 1 do
    begin
      var V := FMemory.ReadRaw(SPSM, SBP, SBW, Cardinal((SSAX + X) and $7FF), Cardinal((SSAY + Y) and $7FF));
      Acc := Acc or (UInt64(V and ((UInt64(1) shl Bits) - 1)) shl Count);
      Inc(Count, Bits);
      while Count >= 32 do
      begin
        FReadBuffer[N] := Cardinal(Acc);
        Inc(N);
        Acc := Acc shr 32;
        Dec(Count, 32);
      end;
    end;
  if Count > 0 then
  begin
    FReadBuffer[N] := Cardinal(Acc);
    Inc(N);
  end;
  SetLength(FReadBuffer, (N + 3) and not 3);
  FReadPos := 0;
end;

function TPS2GSRaster.ReadImage(out Data: TPS2Reg128): Boolean;
begin
  Data := Default(TPS2Reg128);
  if FReadPos + 4 > Length(FReadBuffer) then
    Exit(False);
  for var K := 0 to 3 do
    Data.UW[K] := FReadBuffer[FReadPos + K];
  Inc(FReadPos, 4);
  Result := True;
end;

procedure TPS2GSRaster.SerializeState(State: TStateArchive);
begin
  FRGBFrom := -1;
  FRGBPrevious := -1;
  Sync;
  if (FWorker <> nil) and not State.Loading then
  begin
    // The CLUT is the worker's raster's (as its Sync left it).
    FScopedFresh := False;
    FClut := FWorker.Inner.FClut;
    FCBP0 := FWorker.Inner.FCBP0;
    FCBP1 := FWorker.Inner.FCBP1;
    FWorker.Inner.FClutChanged := True;
  end;
  State.Field(Regs, SizeOf(Regs));
  State.Field(SigLblId, SizeOf(SigLblId));
  State.Field(FSignal, SizeOf(FSignal));
  State.Field(FFinish, SizeOf(FFinish));
  State.Field(FQueue, SizeOf(FQueue));
  State.Field(FQueueCount, SizeOf(FQueueCount));
  State.Field(FStripIndex, SizeOf(FStripIndex));
  State.Field(FCurrent, SizeOf(FCurrent));
  State.Field(FQ, SizeOf(FQ));
  FScopedFresh := False;
  State.Field(FClut, SizeOf(FClut));
  State.Field(FCBP0, SizeOf(FCBP0));
  State.Field(FCBP1, SizeOf(FCBP1));
  State.Field(FXferActive, SizeOf(FXferActive));
  State.Field(FXferX, SizeOf(FXferX));
  State.Field(FXferY, SizeOf(FXferY));
  State.Field(FXferBits, SizeOf(FXferBits));
  State.Field(FXferBitCount, SizeOf(FXferBitCount));
  var N: NativeInt := Length(FReadBuffer);
  State.NativeCount(N);
  if State.Loading then
    SetLength(FReadBuffer, N);
  if N > 0 then
    State.Field(FReadBuffer[0], N * 4);
  State.Field(FReadPos, SizeOf(FReadPos));
  State.Field(FMemory.Data^, PS2GSMemorySize);
  FClutChanged := True;
  FDrawDirty := True;
  if (FWorker <> nil) and State.Loading then
    FWorker.Inner.CopyStateFrom(Self);
end;

{ TPS2GSBands }

constructor TPS2GSBands.TBand.Create(Owner: TPS2GSBands; Index: Integer; Drawer: TPS2GSDrawer);
begin
  FOwner := Owner;
  FIndex := Index;
  FDrawer := Drawer;
  if Index = 0 then
    FSolo := TPS2GSDrawer.Create(Owner.FRaster, 0, 1, False);
  inherited Create(False);
end;

destructor TPS2GSBands.TBand.Destroy;
begin
  inherited;
  FDrawer.Free;
  FSolo.Free;
end;

procedure TPS2GSBands.TBand.Execute;
begin
  SetDrawerRounding(GetRoundMode);
  var Rounding := GetRoundMode;
  var Position: Int64 := 0;
  while not Terminated do
  begin
    var Spins := 0;
    while (FOwner.published <= Position) and not Terminated do
    begin
      if Spins < SpinRounds then
      begin
        Inc(Spins);
        YieldProcessor;
        Continue;
      end;
      TInterlocked.Exchange(FOwner.FSlots[FIndex].Sleeping, 1);
      if (FOwner.published <= Position) and not Terminated then
        FOwner.FSlots[FIndex].Wake.WaitFor(INFINITE);
      TInterlocked.Exchange(FOwner.FSlots[FIndex].Sleeping, 0);
      Spins := 0;
    end;
    if Terminated then
      Break;
    var Last := FOwner.published;
    while Position < Last do
    begin
      try
        var Command: PPS2GSCommand := @FOwner.FRing[Position and RingMask];
        if Command.Rounding <> Rounding then
        begin
          Rounding := Command.Rounding;
          SetDrawerRounding(Rounding);
        end;
        {$IFDEF PS2_CHECKED}
        if GetRoundMode <> Rounding then
          raise Exception.Create('GS band rounding state changed');
        {$ENDIF}
        {$IFDEF GS_RACECHECK}
        RaceBandPlus1 := FIndex + 1;
        RaceCmd := Position;
        {$ENDIF}
        case Command.Op of
          coDraw:
            FDrawer.Draw(Command^);
          coBarrier:
            begin
              FOwner.BandWait(FIndex, Position, False);
              FDrawer.Draw(Command^);
            end;
          coClut:
            if FIndex = 0 then
              FOwner.FRaster.RunSolo(Command^, FSolo)
            else
              FOwner.BandWait(FIndex, Position + 1, True);
        else
          FOwner.BandWait(FIndex, Position, False);
          if FIndex = 0 then
            FOwner.FRaster.RunSolo(Command^, FSolo)
          else
            FOwner.BandWait(FIndex, Position + 1, True);
        end;
        {$IFDEF PS2_CHECKED}
        if GetRoundMode <> Rounding then
          raise Exception.Create('GS drawer changed host rounding state');
        {$ENDIF}
      except
        on E: Exception do
          FOwner.Fail(E.Message);
      end;
      Inc(Position);
      TInterlocked.Exchange(FOwner.FSlots[FIndex].Consumed, Position);
      if FOwner.FMainWaiting <> 0 then
        FOwner.FProgress.SetEvent;
      if FOwner.FBandsWaiting <> 0 then
        FOwner.WakeWaitingBands;
    end;
  end;
end;

constructor TPS2GSBands.Create(Raster: TPS2GSRaster; Count: Integer);
begin
  inherited Create;
  FRaster := Raster;
  SetLength(FRing, RingSize);
  SetLength(FSlots, Count);
  for var I := 0 to Count - 1 do
    FSlots[I].Wake := TEvent.Create(nil, False, False, '');
  FProgress := TEvent.Create(nil, False, False, '');
  SetLength(FBands, Count);
  for var I := 0 to Count - 1 do
    FBands[I] := TBand.Create(Self, I, TPS2GSDrawer.Create(Raster, I, Count, False));
end;

destructor TPS2GSBands.Destroy;
begin
  for var Band in FBands do
    Band.Terminate;
  for var I := 0 to High(FSlots) do
    FSlots[I].Wake.SetEvent;
  for var Band in FBands do
    Band.Free;
  for var I := 0 to High(FSlots) do
    FSlots[I].Wake.Free;
  FProgress.Free;
  inherited;
end;

function TPS2GSBands.published: Int64;
begin
  {$IFDEF CPUX64}
  // Aligned 64-bit loads are atomic and ordered on x64 (written by Exchange).
  Result := FPublished;
  {$ELSE}
  Result := TInterlocked.Read(FPublished);
  {$ENDIF}
end;

function TPS2GSBands.Slowest: Int64;
begin
  // (Plain aligned reads: a locked one takes each band's line from it.)
  Result := FSlots[0].Consumed;
  for var I := 1 to High(FSlots) do
  begin
    var Value := FSlots[I].Consumed;
    if Value < Result then
      Result := Value;
  end;
end;

procedure TPS2GSBands.Fail(const Message: string);
begin
  if TInterlocked.CompareExchange(FFailed, 2, 0) = 0 then
  begin
    FFailure := Message;
    TInterlocked.Exchange(FFailed, 1);
  end;
end;

procedure RaiseBandFailure(const Failure: string);
begin
  raise Exception.Create('GS band thread: ' + Failure);
end;

procedure TPS2GSBands.CheckFailed;
begin
  if FFailed = 1 then
    RaiseBandFailure(FFailure);
end;

procedure TPS2GSBands.WaitConsumed(Value: Int64);
begin
  if FUnwoken > 0 then
  begin
    FUnwoken := 0;
    WakeWaitingBands;
  end;
  var Spins := 0;
  while Slowest < Value do
  begin
    if Spins < SpinRounds then
    begin
      Inc(Spins);
      YieldProcessor;
      Continue;
    end;
    TInterlocked.Exchange(FMainWaiting, 1);
    if Slowest < Value then
      FProgress.WaitFor(5);
    TInterlocked.Exchange(FMainWaiting, 0);
  end;
  CheckFailed;
end;

procedure TPS2GSBands.WaitFirst(Value: Int64);
begin
  if FUnwoken > 0 then
  begin
    FUnwoken := 0;
    WakeWaitingBands;
  end;
  var Spins := 0;
  while TInterlocked.Read(FSlots[0].Consumed) < Value do
  begin
    if Spins < SpinRounds then
    begin
      Inc(Spins);
      YieldProcessor;
      Continue;
    end;
    TInterlocked.Exchange(FMainWaiting, 1);
    if TInterlocked.Read(FSlots[0].Consumed) < Value then
      FProgress.WaitFor(5);
    TInterlocked.Exchange(FMainWaiting, 0);
  end;
  CheckFailed;
end;

procedure TPS2GSBands.BandWait(Index: Integer; Value: Int64; FirstOnly: Boolean);
begin
  var Spins := 0;
  while not TThread.CheckTerminated do
  begin
    if FirstOnly then
    begin
      if TInterlocked.Read(FSlots[0].Consumed) >= Value then
        Exit;
    end
    else if Slowest >= Value then
      Exit;
    if Spins < SpinRounds then
    begin
      Inc(Spins);
      YieldProcessor;
      Continue;
    end;
    // Asleep until a band finishes a command (a band that finishes one after
    // the check below sees this one waiting and wakes it).
    TInterlocked.Exchange(FSlots[Index].Sleeping, 1);
    TInterlocked.Increment(FBandsWaiting);
    var Reached: Boolean;
    if FirstOnly then
      Reached := TInterlocked.Read(FSlots[0].Consumed) >= Value
    else
      Reached := Slowest >= Value;
    if not Reached then
      FSlots[Index].Wake.WaitFor(1);
    TInterlocked.Decrement(FBandsWaiting);
    TInterlocked.Exchange(FSlots[Index].Sleeping, 0);
  end;
end;

procedure TPS2GSBands.WakeWaitingBands;
begin
  for var I := 0 to High(FSlots) do
    if FSlots[I].Sleeping <> 0 then
      FSlots[I].Wake.SetEvent;
end;

function TPS2GSBands.Next: PPS2GSCommand;
begin
  if FWrite - RingSize >= 0 then
    WaitConsumed(FWrite + 1 - RingSize);
  Result := @FRing[FWrite and RingMask];
end;

procedure TPS2GSBands.Publish(Weight: Integer);
begin
  Inc(FWrite);
  TInterlocked.Exchange(FPublished, FWrite);
  Inc(FUnwoken, Weight);
  if FUnwoken >= WakeWeight then
  begin
    FUnwoken := 0;
    WakeWaitingBands;
  end;
end;

procedure TPS2GSBands.Sync;
begin
  WaitConsumed(FWrite);
end;

procedure TPS2GSBands.WaitFor(Position: Int64);
begin
  WaitConsumed(Position);
end;

{ TPS2GSWorker }

constructor TPS2GSWorker.Create(Inner: TPS2GSRaster);
begin
  FInner := Inner;
  SetLength(FRing, RingSize);
  SetLength(FKinds, RingSize);
  SetLength(FImageQuads, RingSize);
  if GsVertexQueue then
    SetLength(FVertices, RingSize);
  FWake := TEvent.Create(nil, False, False, '');
  FProgress := TEvent.Create(nil, False, False, '');
  FDrained := 2;
  QueueId := TInterlocked.Increment(NextGSQueueId);
  inherited Create(False);
end;

destructor TPS2GSWorker.Destroy;
begin
  Terminate;
  FWake.SetEvent;
  inherited;
  FInner.Free;
  FWake.Free;
  FProgress.Free;
end;

procedure TPS2GSWorker.Execute;
begin
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  var Hints := TEmulationPerformanceHints.Create(16683333, 'PS2 GSWorker', True, 2);
  try
    Hints.PrioritizeWorker := True;
    Hints.BeginWork;
{$ENDIF}
    ExecuteWorker;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  finally
    Hints.Free;
  end;
{$ENDIF}
end;

procedure TPS2GSWorker.ExecuteWorker;
begin
  var Csr := HostControlWord;
  if GsWorkerLoop then
    FInner.SetHostRounding(TRoundingMode((Csr shr 13) and 3));
  var Position: Int64 := 0;
  GSWriterQueueId := QueueId;
  GSCompletedPrefix := @Position;
  var BandsDone: Int64 := 0;
  var GpuDone: Int64 := 0;
  var Synced: Int64 := 0;
  while not Terminated do
  begin
    var Spins := 0;
    while (FLines.Ready <= Position) and not Terminated do
    begin
      if Spins < SpinRounds then
      begin
        Inc(Spins);
        YieldProcessor;
        Continue;
      end;
      TInterlocked.Exchange(FSleeping, 1);
      if (FLines.Ready <= Position) and not Terminated then
        FWake.WaitFor(INFINITE);
      TInterlocked.Exchange(FSleeping, 0);
      Spins := 0;
    end;
    if Terminated then
      Break;
    var Last := FLines.Ready;
    while Position < Last do
    begin
{$IF DEFINED(PS2_VULKAN) AND DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
      if (Position and 63) = 0 then
        GSQueuedEntries := FLines.Ready - Position;
{$ENDIF}
      var E: PEntry := @FRing[Position and RingMask];
      var Kind := FKinds[Position and RingMask];
      try
        case Kind of
          EntryImage:
            begin
            // (With the image quadwords after it up to the next count
            // published below: no bookkeeping between them, and written
            // together where they can be. A run ends before a multiple of
            // 64 entries, so not past the end of the ring.)
              var Run := 1;
              if GsWorkerLoop then
                while (Position + Run < Last)
                and (((Position + Run) and 63) <> 0)
                and (FKinds[(Position + Run) and RingMask] = EntryImage) do
                  Inc(Run);
              var Taken := 0;
              if Run > 1 then
                Taken :=
                  FInner.ConsumeImageQuads(PByte(@FImageQuads[Position and RingMask]), SizeOf(TPS2Reg128), Run, True);
              for var K := Taken to Run - 1 do
                FInner.WriteImage(FImageQuads[(Position + K) and RingMask]);
              Inc(Position, Run - 1);
            end;
          EntrySync:
            begin
{$IFDEF PS2_VULKAN}
              var R: TPS2GSVulkanHLE := nil;
              if (E.Value = 1) and FInner.FHLE and (FInner.FAccelerator <> nil) then
              begin
                R := TPS2GSHLE(FInner.FAccelerator).Renderer;
                R.BeginDisplayFence;
                if FInner.FPending or (FInner.FXferRunCount <> 0) then
                begin
                  R.EndDisplayFence;
                  R := nil;
                end;
              end;
              try
                if R <> nil then
                  TPS2GSHLE(FInner.FAccelerator).SyncDisplay
                else
                  FInner.Sync;
              finally
                if R <> nil then
                  R.EndDisplayFence;
                if FInner.FHLE and (FInner.FAccelerator <> nil) then
                  TPS2GSHLE(FInner.FAccelerator).Renderer.DrainJobs;
              end;
{$ELSE}
              FInner.Sync;
{$ENDIF}
            end;
          EntryFence:
            begin
{$IFDEF PS2_VULKAN}
              // Drain(False) can hand Inner to the caller without a sync.
              if FInner.FHLE and (FInner.FAccelerator <> nil) then
                TPS2GSHLE(FInner.FAccelerator).Renderer.DrainJobs;
{$ENDIF}
            end;
          EntryRead:
            begin
              var K := Integer(E.Value);
              try
{$IFDEF PS2_VULKAN}
                // A read can enter the renderer without a page sync.
                if FInner.FHLE and (FInner.FAccelerator <> nil) then
                  TPS2GSHLE(FInner.FAccelerator).Renderer.DrainJobs;
{$ENDIF}
                if Synced < FReadNeed[K] then
                  FInner.SyncPages(FReadPages[K]);
                FReads[K](FInner.FMemory);
              finally
                FReads[K] := nil;
              end;
            end;
          EntryVertex, EntryVertexOnly, EntryEmptyTriangle, EntrySprites, EntryNativeBounds:
            begin
              if E.Csr <> Csr then
              begin
                Csr := E.Csr;
                LoadHostControlWord(Csr);
                if GsWorkerLoop then
                  FInner.SetHostRounding(TRoundingMode((Csr shr 13) and 3));
              end;
            // Vertex attributes have no memory side effects. Transfer
            // writes must be recorded before this vertex can draw.
              if (FInner.FAccelerator <> nil) and FInner.FAccelerator.Staging then
                FInner.FAccelerator.CommitStaged;
              var Vertex: ^TPS2GSVertex := @FVertices[Position and RingMask];
              if Kind = EntrySprites then
              begin
                CopyVertex(Vertex^, FInner.FCurrent);
                var Packet := @FVertices[(Position and RingMask) + 1];
                Inc(Position, Integer(E.Value) - 1);
                FInner.DrawSpriteList(PPS2Reg128(Packet), Integer(E.Value));
              end
              else
              begin
                if Kind = EntryNativeBounds then
                  FInner.FNativeBounds := E.Value
                else
                  FInner.FNativeBounds := 0;
                // Each vertex in this published run replaces the complete
                // current register. Keep the final one at every boundary.
                if (Position + 1 < Last) and (FInner.Regs[GSRegPRIM] and 7 = 4) and
                  (FKinds[(Position + 1) and RingMask] in [EntryVertex, EntryVertexOnly, EntryEmptyTriangle, EntryNativeBounds]) then
                begin
                  var Off := FInner.VertexOffset;
                  while True do
                  begin
                    FInner.StripVertex(Vertex^, Kind <> EntryVertexOnly, Kind = EntryEmptyTriangle, Off);
{$IFDEF PS2_VULKAN}
                    // While both GPU flags remain pending and GpuDone is
                    // the earlier cursor, only BandsDone can advance. Stop
                    // before every publication and keep the last vertex.
                    if not GsWorkerLoop or (Position + 2 >= Last) or ((Position + 1) and 63 = 0)
                      or (FMainWaiting <> 0) or not FInner.FHLE or (FInner.FAccelerator = nil)
                      or not FInner.FAccelerator.Pending or FInner.FAccelerator.Staging
                      or not TPS2GSHLE(FInner.FAccelerator).DisplayPending or (BandsDone < GpuDone)
                      or not (FKinds[(Position + 2) and RingMask] in
                        [EntryVertex, EntryVertexOnly, EntryEmptyTriangle, EntryNativeBounds])
                      or (FRing[(Position + 1) and RingMask].Csr <> Csr) then
                      Break;
{$IFDEF PS2_CHECKED}
                    if HostControlWord <> Csr then
                      raise Exception.Create('GS strip host control word changed');
{$ENDIF}
                    Inc(Position);
                    if not FInner.FPending then
                      BandsDone := Position;
                    Kind := FKinds[Position and RingMask];
                    if Kind = EntryNativeBounds then
                      FInner.FNativeBounds := FRing[Position and RingMask].Value
                    else
                      FInner.FNativeBounds := 0;
                    Vertex := @FVertices[Position and RingMask];
{$ELSE}
                    Break;
{$ENDIF}
                  end;
                end
                else
                begin
                  CopyVertex(Vertex^, FInner.FCurrent);
                  FInner.Kick(Kind <> EntryVertexOnly, Kind = EntryEmptyTriangle);
                end;
              end;
            end;
          GSRegXYZF2, GSRegXYZ2, GSRegXYZF3, GSRegXYZ3:
            begin
              if E.Csr <> Csr then
              begin
                Csr := E.Csr;
                LoadHostControlWord(Csr);
                if GsWorkerLoop then
                  FInner.SetHostRounding(TRoundingMode((Csr shr 13) and 3));
              end;
              FInner.WriteRegister(Kind, E.Value);
            end;
        else
          FInner.WriteRegister(Kind, E.Value);
        end;
{$IFDEF PS2_CHECKED}
        if HostControlWord <> Csr then
          raise Exception.Create('GS worker host control word changed');
{$ENDIF}
      except
        on X: Exception do
          Fail(X.Message);
      end;
      Inc(Position);
      // Nothing queued for the band threads or the GPU: everything so far is
      // in memory on that side.
      if not FInner.FPending then
        BandsDone := Position;
      var Renderer := FInner.FAccelerator;
      {$IFDEF PS2_VULKAN}
      if FInner.FHLE and (Renderer <> nil) then
      begin
        // HLE publishes both pending flags on each page transition.
        if not Renderer.Pending then
          GpuDone := Position;
        if not TPS2GSHLE(Renderer).DisplayPending then
          FDisplayDone := BandsDone;
      end
      else
      {$ENDIF}
        if (Renderer = nil) or not Renderer.Newer then
          GpuDone := Position;
      if Min(BandsDone, GpuDone) <> Synced then
      begin
        Synced := Min(BandsDone, GpuDone);
        TInterlocked.Exchange(FLines.Synced, Synced);
      end;
      // Drain transfers access to Inner/its accelerator to the caller.
      // Publish Done only after this entry's final renderer-state queries.
      // The count goes out every 64 entries, after the last one ready and at
      // every entry while the emulation thread waits (each locked write moves
      // the cache line between the threads). After the last one ready, this
      // write and the read of FMainWaiting below pair with WaitConsumed's
      // write of it and read of the count: it sees the count or this thread
      // sees it waiting.
      if not GsWorkerLoop then
      begin
        if ((Position and 63) = 0) or (Position = Last) or (FMainWaiting <> 0) then
          TInterlocked.Exchange(FLines.Done, Position);
      end
      // (While it waits, from where it waits for: plain reads of what it
      // set before FMainWaiting, no locked operation for each entry.)
      else if ((Position and 63) = 0) or (Position = Last) or ((FMainWaiting <> 0) and (Position >= FWaitTarget)) then
        TInterlocked.Exchange(FLines.Done, Position);
      // (Woken once what it waits for is done, not at every entry.)
      if (FMainWaiting <> 0) and (Position >= FWaitTarget) then
        FProgress.SetEvent;
    end;
  end;
  GSCompletedPrefix := nil;
  GSWriterQueueId := 0;
end;

procedure TPS2GSWorker.Fail(const Message: string);
begin
  if TInterlocked.CompareExchange(FFailed, 2, 0) = 0 then
  begin
    FFailure := Message;
    TInterlocked.Exchange(FFailed, 1);
  end;
end;

procedure TPS2GSWorker.CheckFailed;
begin
  if TInterlocked.CompareExchange(FFailed, 0, 0) = 1 then
    raise Exception.Create('GS worker thread: ' + FFailure);
end;

// The next entry (waits for room; published entries only are drawn). A full
// ring waits for a sixteenth of it, not an entry: one at a time, both threads
// would hand the counters' cache lines to each other for every entry.
function TPS2GSWorker.Slot: PEntry;
begin
  if FWrite - FConsumedSeen >= RingSize then
  begin
    Publish;
    WaitConsumed(FWrite + 1 - RingSize + RingSize div 16);
  end;
  Result := @FRing[FWrite and RingMask];
end;

procedure TPS2GSWorker.Publish;
begin
  if FPublishedHere = FWrite then
    Exit;
  FPublishedHere := FWrite;
  TInterlocked.Exchange(FLines.Ready, FWrite);
  if FSleeping <> 0 then
    FWake.SetEvent;
end;

procedure TPS2GSWorker.WaitConsumed(Value: Int64);
begin
  var Spins := 0;
  // (Spinning on a plain read, an aligned 64-bit one: a locked one would take
  // the cache line from the worker each round.)
  while FLines.Done < Value do
  begin
    if Spins < SpinRounds then
    begin
      Inc(Spins);
      YieldProcessor;
      Continue;
    end;
    TInterlocked.Exchange(FWaitTarget, Value);
    TInterlocked.Exchange(FMainWaiting, 1);
    if TInterlocked.Read(FLines.Done) < Value then
      FProgress.WaitFor(5);
    TInterlocked.Exchange(FMainWaiting, 0);
  end;
  FConsumedSeen := TInterlocked.Read(FLines.Done);
  CheckFailed;
end;

procedure TPS2GSWorker.PutRegister(Index: Integer; Value: UInt64);
begin
  var E := Slot;
  FKinds[FWrite and RingMask] := Index;
  E.Value := Value;
  Inc(FWrite);
  FDrained := 0;
  // A kick may draw: with this thread's control word. (Entries are handed
  // over in groups; Drain hands over the rest.)
  if (Index = GSRegXYZF2) or (Index = GSRegXYZ2) or (Index = GSRegXYZF3) or (Index = GSRegXYZ3) then
    E.Csr := HostControlWord;
  if FWrite - FPublishedHere >= 64 then
    Publish;
end;

procedure TPS2GSWorker.PutVertex(const Vertex: TPS2GSVertex; DrawingKick: Boolean);
begin
  var E := Slot;
  FKinds[FWrite and RingMask] := EntryVertexOnly;
  if DrawingKick then
    FKinds[FWrite and RingMask] := EntryVertex;
  E.Csr := HostControlWord;
  CopyVertex(Vertex, FVertices[FWrite and RingMask]);
  Inc(FWrite);
  FDrained := 0;
  if not GsEmptyHints and (FWrite - FPublishedHere >= 64) then
    Publish;
end;

// The reservation is already a complete ordinary vertex if a producer fails.
// Attach the proof before publication; Written/page marks keep their old order.
procedure TPS2GSWorker.CompleteVertex(EmptyNative: Boolean; Bounds: UInt64);
begin
  if Bounds <> 0 then
  begin
    FRing[(FWrite - 1) and RingMask].Value := Bounds;
    FKinds[(FWrite - 1) and RingMask] := EntryNativeBounds;
  end
  else if EmptyNative then
    FKinds[(FWrite - 1) and RingMask] := EntryEmptyTriangle;
  if FWrite - FPublishedHere >= 64 then
    Publish;
end;

procedure TPS2GSWorker.PutImage(const Data: TPS2Reg128);
begin
  Slot;
  FKinds[FWrite and RingMask] := EntryImage;
  FImageQuads[FWrite and RingMask] := Data;
  Inc(FWrite);
  FDrained := 0;
  if FWrite - FPublishedHere >= 64 then
    Publish;
end;

procedure TPS2GSWorker.PutImages(Data: PByte; Count: Integer);
begin
  // The same entries and publication boundaries as repeated PutImage.
  while Count > 0 do
  begin
    Slot;
    var N := Min(Count, 64 - Integer(FWrite - FPublishedHere));
    N := Min(N, RingSize - Integer(FWrite and RingMask));
    N := Min(N, RingSize - Integer(FWrite - FConsumedSeen));
    FillChar(FKinds[FWrite and RingMask], N, EntryImage);
    Move(Data^, FImageQuads[FWrite and RingMask], N * SizeOf(TPS2Reg128));
    Inc(FWrite, N);
    FDrained := 0;
    if FWrite - FPublishedHere >= 64 then
      Publish;
    Inc(Data, N * SizeOf(TPS2Reg128));
    Dec(Count, N);
  end;
end;

procedure TPS2GSWorker.PutRead(const Read: TPS2GSRead; Need: Int64; const Pages: TPS2GSPages);
begin
  var K := Integer(FReadCount mod ReadSlots);
  if FReadCount >= ReadSlots then
  begin
    Publish;
    WaitConsumed(FReadAt[K] + 1);
  end;
  var E := Slot;
  FReads[K] := Read;
  FReadNeed[K] := Need;
  FReadPages[K] := Pages;
  FReadAt[K] := FWrite;
  FKinds[FWrite and RingMask] := EntryRead;
  E.Value := UInt64(K);
  Inc(FWrite);
  Inc(FReadCount);
  FDrained := 0;
  Publish;
end;

function TPS2GSWorker.DisplayThrough(Count: Int64): Boolean;
begin
  Result := (FDisplayDone >= Count) or (TInterlocked.Read(FLines.Synced) >= Count);
end;

function TPS2GSWorker.DrawnThrough(Count: Int64): Boolean;
begin
  Result := (FDrained = 2) or (TInterlocked.Read(FLines.Synced) >= Count);
end;

procedure TPS2GSWorker.Drain(Synced: Boolean; ForDisplay: Boolean);
begin
  if FDrained >= 1 + Ord(Synced) then
    Exit;
  var E := Slot;
  E.Value := Ord(ForDisplay);
  FKinds[FWrite and RingMask] := EntryFence;
  if Synced then
    FKinds[FWrite and RingMask] := EntrySync;
  Inc(FWrite);
  Publish;
  WaitConsumed(FWrite);
  if Synced and ForDisplay then
    DisplayFence := FWrite;
  // A display resolve can leave pages newer on the device. A following
  // snapshot or renderer switch must still issue a full synchronization.
  if Synced and not (ForDisplay and FInner.FHLE) then
    FDrained := 2
  else if FDrained = 0 then
    FDrained := 1;
end;

initialization
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
  ClutVectorEnabled := HostClutAVX2;
{$ENDIF}
  InitClutOffsets;

end.

